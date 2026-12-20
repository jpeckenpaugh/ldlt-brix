#!/usr/bin/env python3
"""Boot the Linux 3.19.8 appliance and start the OpenCode oc.sh client."""

from __future__ import annotations

import argparse
import os
import select
import subprocess
import sys
import time
import urllib.request
from urllib.parse import urlparse


def relay_ready(oc_url: str) -> tuple[bool, str]:
    parsed = urlparse(oc_url)
    port = parsed.port or 80
    health = f"http://127.0.0.1:{port}/health"
    try:
        with urllib.request.urlopen(health, timeout=3) as resp:
            return resp.status == 200, health
    except Exception as err:
        return False, f"{health}: {err}"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--rbrix", required=True)
    parser.add_argument("--image", required=True)
    parser.add_argument("--dtb", required=True)
    parser.add_argument("--initramfs", required=True)
    parser.add_argument("--initramfs-base", required=True)
    parser.add_argument("--9p", dest="share", default=None)
    parser.add_argument("--9p-tag", dest="tag", default="share")
    parser.add_argument("--net", default="user")
    parser.add_argument(
        "--oc-url", default="http://10.0.2.2:8765/oc.sh",
        help="URL the guest should fetch oc.sh from",
    )
    parser.add_argument(
        "--oc-transport", choices=["stream", "http"], default="stream",
        help="guest oc.sh transport (default stream; http is one-shot)",
    )
    parser.add_argument(
        "--oc-ui", choices=["tui", "plain"], default="tui",
        help="guest oc.sh interface (default tui; plain is linear output)",
    )
    parser.add_argument(
        "--oc-agent", choices=["1", "0"], default="1",
        help="guest oc.sh agent mode with trusted shell/file tools (default 1)",
    )
    parser.add_argument("extra", nargs=argparse.REMAINDER)
    args = parser.parse_args()

    ok, health = relay_ready(args.oc_url)
    if not ok:
        print(
            f"opencode-boot: relay is not reachable ({health}).\n"
            "  Start it first in another terminal with: make opencode-relay",
            file=sys.stderr,
        )
        return 2

    argv = [
        args.rbrix,
        "--boot",
        "--image",
        args.image,
        "--dtb",
        args.dtb,
        "--initramfs",
        args.initramfs,
        "--initramfs-base",
        args.initramfs_base,
        "--max-steps",
        "0",
        "--net",
        args.net,
    ]
    if args.share is not None:
        argv += ["--9p", args.share, "--9p-tag", args.tag]
    extra = args.extra
    if extra and extra[0] == "--":
        extra = extra[1:]
    argv += extra

    try:
        child = subprocess.Popen(
            argv,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
    except OSError as err:
        print(f"opencode-boot: failed to start rbrix: {err}", file=sys.stderr)
        return 2

    child_fd = child.stdout.fileno()
    out = sys.stdout.buffer
    tail = bytearray()

    def pump(pred, timeout: float) -> bool:
        deadline = time.monotonic() + timeout
        while True:
            if pred is not None and pred(bytes(tail)):
                return True
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return False
            ready, _, _ = select.select([child_fd], [], [], min(0.1, remaining))
            if not ready:
                if child.poll() is not None:
                    return pred is not None and pred(bytes(tail))
                continue
            data = os.read(child_fd, 4096)
            if not data:
                return pred is not None and pred(bytes(tail))
            out.write(data)
            out.flush()
            tail.extend(data)
            if len(tail) > 65536:
                del tail[:-32768]

    try:
        if not pump(lambda b: b"~ #" in b, 45):
            print("opencode-boot: timed out waiting for guest shell prompt", file=sys.stderr)
            return 1

        def send_command(command: str, wait_prompt: bool) -> bool:
            tail.clear()
            child.stdin.write((command + "\n").encode())
            child.stdin.flush()
            if not wait_prompt:
                return True
            return pump(lambda b: b"~ #" in b, 15)

        if not send_command("ifconfig eth0 10.0.2.15 netmask 255.255.255.0 up", True):
            print("opencode-boot: ifconfig did not complete", file=sys.stderr)
            return 1
        if not send_command("route add default gw 10.0.2.2", True):
            print("opencode-boot: route did not complete", file=sys.stderr)
            return 1

        tail.clear()
        startup = (
            f"wget -q -T 900 -O /tmp/oc.sh {args.oc_url} && "
            "chmod +x /tmp/oc.sh && "
            f"OC_AGENT={args.oc_agent} OC_UI={args.oc_ui} "
            f"OC_TRANSPORT={args.oc_transport} /tmp/oc.sh "
            "|| echo OC_FETCH_FAILED"
        )
        child.stdin.write((startup + "\n").encode())
        child.stdin.flush()
        started = pump(
            lambda b: b"you> " in b or b"OC_FETCH_FAILED" in b,
            30,
        )
        if not started or b"OC_FETCH_FAILED" in bytes(tail):
            print(
                "opencode-boot: could not fetch/start oc.sh from the host relay; "
                "leaving the guest shell attached",
                file=sys.stderr,
            )

        # Hand the terminal over to the guest (oc.sh or the fallback shell).
        stdin_fd = sys.stdin.fileno()
        stdin_open = True
        while child.poll() is None:
            fds = [child_fd] + ([stdin_fd] if stdin_open else [])
            ready, _, _ = select.select(fds, [], [], 0.2)
            if child_fd in ready:
                data = os.read(child_fd, 4096)
                if not data:
                    break
                out.write(data)
                out.flush()
            if stdin_open and stdin_fd in ready:
                data = os.read(stdin_fd, 4096)
                if not data:
                    stdin_open = False
                    try:
                        child.stdin.close()
                    except Exception:
                        pass
                    break
                child.stdin.write(data)
                child.stdin.flush()
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=5)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()
        return child.returncode or 0
    except KeyboardInterrupt:
        try:
            child.terminate()
            try:
                child.wait(timeout=5)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()
        except Exception:
            pass
        return 130
    finally:
        try:
            if child.poll() is None:
                child.terminate()
                child.wait(timeout=5)
        except Exception:
            pass


if __name__ == "__main__":
    raise SystemExit(main())
