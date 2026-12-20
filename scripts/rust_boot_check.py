#!/usr/bin/env python3
"""Boot a Linux image on the ldlt-arm rbrix runner and prove it reached a shell.

This is the check gate behind the `linux-*-check` make targets. It runs
`rbrix --boot`, waits for the guest shell prompt, sends a marker command, and
requires the marker back. Any guest trap, panic, or timeout is a failure.

    python3 scripts/rust_boot_check.py --rbrix ../ldlt-arm/target/release/rbrix ...
"""

from __future__ import annotations

import argparse
import os
import selectors
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_RBRIX = ROOT.parent / "ldlt-arm" / "target" / "release" / "rbrix"
DEFAULT_TIMEOUT = 240.0
MARKER = b"RUST_BOOT_OK"


def run(
    timeout: float,
    root: Path,
    share: Path | None,
    verbose: bool,
    rbrix: Path,
    image: Path | None = None,
    dtb: Path | None = None,
    initramfs: Path | None = None,
    initramfs_base: int | None = None,
    max_steps: int | None = None,
    tag: str | None = None,
    prompt: bytes = b"~ #",
    atags: bool = False,
    cmdline: str | None = None,
) -> int:
    rbrix = Path(rbrix).resolve()
    if not rbrix.is_file():
        print(
            f"linux-check: missing rbrix binary: {rbrix} "
            "(run 'cargo build --release -p rbrix' in ldlt-arm)",
            file=sys.stderr,
        )
        return 1

    argv = [str(rbrix), "--boot", "--root", str(root)]
    if share is not None:
        argv += ["--9p", str(share)]
    if image is not None:
        argv += ["--image", str(image)]
    if dtb is not None:
        argv += ["--dtb", str(dtb)]
    if initramfs is not None:
        argv += ["--initramfs", str(initramfs)]
    if initramfs_base is not None:
        argv += ["--initramfs-base", str(initramfs_base)]
    if max_steps is not None:
        argv += ["--max-steps", str(max_steps)]
    if tag is not None:
        argv += ["--9p-tag", tag]
    if atags:
        argv += ["--atags"]
    if cmdline is not None:
        argv += ["--cmdline", cmdline]

    env = dict(os.environ)
    env.setdefault("HEADLESS_DETERMINISTIC_TIME", "1")

    proc = subprocess.Popen(
        argv,
        cwd=str(ROOT),
        env=env,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        bufsize=0,
    )
    assert proc.stdout is not None and proc.stdin is not None

    sel = selectors.DefaultSelector()
    sel.register(proc.stdout, selectors.EVENT_READ)
    buf = bytearray()
    started = time.time()
    sent_marker = False
    saw_prompt = False
    deadline = started + timeout

    def note(data: bytes) -> None:
        if verbose:
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()

    try:
        while time.time() < deadline:
            remaining = max(0.0, deadline - time.time())
            events = sel.select(min(0.25, remaining))
            if not events:
                if proc.poll() is not None:
                    break
                continue
            chunk = os.read(proc.stdout.fileno(), 4096)
            if not chunk:
                break
            buf.extend(chunk)
            note(chunk)

            if not saw_prompt and prompt in buf:
                saw_prompt = True
                proc.stdin.write(b"echo " + MARKER + b"\n")
                proc.stdin.flush()
                sent_marker = True

            if sent_marker and MARKER in buf:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                print("linux-check: reached the guest shell and echoed the marker")
                return 0

            if b"rbrix: guest trap" in buf or b"panicked at" in buf:
                break
    finally:
        sel.close()

    try:
        proc.terminate()
        proc.wait(timeout=5)
    except Exception:
        proc.kill()

    text = bytes(buf).decode("utf-8", "replace")
    print("linux-check: FAILED", file=sys.stderr)
    if not saw_prompt:
        print(f"  did not reach the shell prompt within {timeout:.0f}s", file=sys.stderr)
    elif not sent_marker:
        print("  reached the shell but could not send the marker", file=sys.stderr)
    else:
        print("  marker was not echoed back", file=sys.stderr)
    for line in text.splitlines()[-40:]:
        print("  | " + line, file=sys.stderr)
    return 1


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument(
        "--rbrix",
        type=Path,
        default=Path(os.environ.get("RBRIX", DEFAULT_RBRIX)),
        help="path to the ldlt-arm rbrix executable",
    )
    parser.add_argument("--9p", dest="share", type=Path, default=None)
    parser.add_argument("--image", type=Path, default=None, help="raw kernel Image")
    parser.add_argument("--dtb", type=Path, default=None, help="device tree blob")
    parser.add_argument(
        "--initramfs", type=Path, default=None, help="initramfs blob"
    )
    parser.add_argument(
        "--initramfs-base",
        type=lambda value: int(value, 0),
        default=None,
        help="initramfs load address",
    )
    parser.add_argument(
        "--max-steps",
        type=int,
        default=None,
        help="instruction cap (0 = unlimited)",
    )
    parser.add_argument(
        "--9p-tag",
        default=None,
        help="9P tag for --9p (default share)",
    )
    parser.add_argument(
        "--prompt",
        default="~ #",
        help="guest shell prompt to wait for (default: '~ #')",
    )
    parser.add_argument("--atags", action="store_true", help="boot with ATAGS (pre-DT kernel)")
    parser.add_argument("--cmdline", default=None, help="ATAGS command line")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()
    return run(
        args.timeout,
        args.root,
        args.share,
        args.verbose,
        args.rbrix,
        image=args.image,
        dtb=args.dtb,
        initramfs=args.initramfs,
        initramfs_base=args.initramfs_base,
        max_steps=args.max_steps,
        tag=args.__dict__.get("9p_tag"),
        prompt=args.prompt.encode(),
        atags=args.atags,
        cmdline=args.cmdline,
    )


if __name__ == "__main__":
    raise SystemExit(main())
