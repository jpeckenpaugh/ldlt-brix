#!/usr/bin/env python3
"""Stdlib-only provenance check for the Brix Lean specification starter.

Pins the SHA-256 and byte counts of the two Rust sources modelled by lean/,
requires critical contract/protocol excerpts to remain present, and emits or
checks a deterministic JSON report.  Use ``--check`` in CI / make targets.
"""

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REPORT_PATH = Path(__file__).resolve().parent / "provenance_report.json"

SOURCES = {
    "crates/ldlt-brix-core/src/lib.rs": {
        "sha256": "beb139f17590c35805d0f92c69ee6d31a15267f2ee4227427d7622d5e95c596d",
        "bytes": 11577,
        "excerpts": [
            "pub const CONTRACT_VERSION: (u16, u16, u16) = (0, 1, 0);",
            "const OFFSET_BASIS: u64 = 0xcbf2_9ce4_8422_2325;",
            "const PRIME: u64 = 0x0100_0000_01b3;",
            "self.state ^= b as u64;",
            "self.state = self.state.wrapping_mul(Self::PRIME);",
            "h = h.with_u16(CONTRACT_VERSION.0);",
            "h = h.with_u16(CONTRACT_VERSION.1);",
            "h = h.with_u16(CONTRACT_VERSION.2);",
            "self.value = self.value.checked_add(delta).ok_or(Fault::MalformedInput)?;",
            "CounterAction::RejectZero => Err(Fault::MalformedInput),",
            "self.tick = self.tick.checked_add(1).ok_or(Fault::InvalidState)?;",
            "h.write_u64(self.config.seed);",
            "h.write_u32(self.config.tick_hz);",
            "h.write_u64(self.tick);",
            "h.write_i64(self.value);",
            "Err(Fault::UnsupportedOperation)",
            "fn deterministic_step_and_digest()",
            "fn invalid_input_does_not_mutate_state()",
            "fn reset_restores_initial_state()",
        ],
    },
    "crates/ldlt-brix-linux/src/protocol.rs": {
        "sha256": "eb1901662226b9d8c7aef4dfb3f83cc741ed97cd1d7a0da7c2b914b933b7f5d1",
        "bytes": 6708,
        "excerpts": [
            "pub const KIND_KEY: u8 = 1;",
            "pub const KIND_POINTER_MOVE: u8 = 2;",
            "pub const KIND_POINTER_CLICK: u8 = 3;",
            "pub const KIND_POINTER_LEAVE: u8 = 4;",
            "pub const RECORD_LEN: usize = 16;",
            "let rec = bytes.get(..RECORD_LEN)?;",
            "if rec.iter().all(|&b| b == 0) {",
            "let code = i16::from_le_bytes([rec[2], rec[3]]);",
            "x: read_i32(rec, 4),",
            "y: read_i32(rec, 8),",
            "pub fn dispatch_input(event: InputEvent, sink: &mut impl InputSink) -> bool {",
            "matches!(rc, 1 | 2 | 3 | 5)",
            "fn decodes_key_with_mods_and_little_endian_code()",
            "fn decodes_pointer_events()",
            "fn ignores_zero_short_and_unknown_records()",
            "fn dispatches_to_matching_sink_methods()",
            "fn changed_results_match_desktop_contract()",
        ],
    },
}

LEAN_CONSTANTS = {
    "contract_version": [0, 1, 0],
    "offset_basis": "0xcbf29ce484222325",
    "prime": "0x0100000001b3",
    "record_len": 16,
    "kinds": {
        "key": 1,
        "pointer_move": 2,
        "pointer_click": 3,
        "pointer_leave": 4,
    },
}


def render_report() -> str:
    targets = []
    for rel, meta in sorted(SOURCES.items()):
        target = {
            "path": rel,
            "sha256": meta["sha256"],
            "bytes": meta["bytes"],
            "required_excerpts": len(meta["excerpts"]),
        }
        targets.append(target)
    report = {
        "schema_version": 1,
        "toolchain": "leanprover/lean4:v4.37.1",
        "lean_constants": LEAN_CONSTANTS,
        "sources": targets,
    }
    return json.dumps(report, indent=2, sort_keys=True) + "\n"


def fail(message: str) -> None:
    print(f"brix provenance check FAILED: {message}", file=sys.stderr)
    raise SystemExit(1)


def validate_sources() -> int:
    excerpt_count = 0
    for rel, meta in sorted(SOURCES.items()):
        path = ROOT / rel
        if not path.is_file():
            fail(f"missing source {rel}")
        data = path.read_bytes()
        actual_hash = hashlib.sha256(data).hexdigest()
        if len(data) != meta["bytes"]:
            fail(f"{rel}: byte count {len(data)} != pinned {meta['bytes']}")
        if actual_hash != meta["sha256"]:
            fail(f"{rel}: sha256 {actual_hash} != pinned {meta['sha256']}")
        text = data.decode("utf-8")
        for excerpt in meta["excerpts"]:
            if excerpt not in text:
                fail(f"{rel}: missing required excerpt {excerpt!r}")
            excerpt_count += 1
    return excerpt_count


def main(argv: list[str]) -> int:
    mode = argv[1] if len(argv) == 2 else None
    if len(argv) > 2 or (mode not in (None, "--check")):
        print("usage: check_brix_provenance.py [--check]", file=sys.stderr)
        return 2
    excerpt_count = validate_sources()
    expected = render_report()
    if mode == "--check":
        if not REPORT_PATH.is_file():
            fail(f"missing report {REPORT_PATH}")
        actual = REPORT_PATH.read_text(encoding="utf-8")
        if actual != expected:
            fail("provenance_report.json is out of date; regenerate it")
        print(
            f"brix provenance check OK: {len(SOURCES)} pinned sources, "
            f"{excerpt_count} excerpts, report matches"
        )
        return 0
    REPORT_PATH.write_text(expected, encoding="utf-8")
    print(
        f"brix provenance: wrote {REPORT_PATH.relative_to(ROOT)} "
        f"({len(SOURCES)} sources, {excerpt_count} excerpts)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
