//! Wire contract between the Linux guest runner and the host 9P bridge.
//!
//! `.brix-input` yields one 16-byte little-endian record per read:
//!
//! | bytes  | field                                      |
//! |--------|--------------------------------------------|
//! | 0      | kind: 1=key, 2=pointer move, 3=click, 4=leave |
//! | 1      | modifier bitmask (Shift=1, Ctrl=2, Alt=4, Meta=8) |
//! | 2..=3  | i16 Brix key/button code (little endian)   |
//! | 4..=7  | i32 x in framebuffer pixels (little endian) |
//! | 8..=11 | i32 y in framebuffer pixels (little endian) |
//! | 12..=15| reserved, zero                             |
//!
//! An all-zero record means "no event".

pub const KIND_KEY: u8 = 1;
pub const KIND_POINTER_MOVE: u8 = 2;
pub const KIND_POINTER_CLICK: u8 = 3;
pub const KIND_POINTER_LEAVE: u8 = 4;

pub const RECORD_LEN: usize = 16;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum InputEvent {
    Key { code: i16, mods: u8 },
    PointerMove { x: i32, y: i32 },
    PointerClick { x: i32, y: i32 },
    PointerLeave,
}

/// Decode one record. Short buffers, all-zero "no event" records, and unknown
/// kinds are ignored.
pub fn decode_input_record(bytes: &[u8]) -> Option<InputEvent> {
    let rec = bytes.get(..RECORD_LEN)?;
    if rec.iter().all(|&b| b == 0) {
        return None;
    }
    let kind = rec[0];
    match kind {
        KIND_KEY => {
            let mods = rec[1];
            let code = i16::from_le_bytes([rec[2], rec[3]]);
            Some(InputEvent::Key { code, mods })
        }
        KIND_POINTER_MOVE => Some(InputEvent::PointerMove {
            x: read_i32(rec, 4),
            y: read_i32(rec, 8),
        }),
        KIND_POINTER_CLICK => Some(InputEvent::PointerClick {
            x: read_i32(rec, 4),
            y: read_i32(rec, 8),
        }),
        KIND_POINTER_LEAVE => Some(InputEvent::PointerLeave),
        _ => None,
    }
}

fn read_i32(rec: &[u8], offset: usize) -> i32 {
    i32::from_le_bytes([
        rec[offset],
        rec[offset + 1],
        rec[offset + 2],
        rec[offset + 3],
    ])
}

/// Sink for decoded events; implemented by the desktop C-ABI adapter and by
/// host-side test doubles.
pub trait InputSink {
    /// Returns true when the desktop reports a changed framebuffer.
    fn key_mods(&mut self, code: i32, mods: i32) -> bool;
    fn pointer_move(&mut self, x: i32, y: i32) -> bool;
    fn pointer_click(&mut self, x: i32, y: i32) -> bool;
    fn pointer_leave(&mut self) -> bool;
}

/// Dispatch one event to `sink`, returning whether the framebuffer changed.
pub fn dispatch_input(event: InputEvent, sink: &mut impl InputSink) -> bool {
    match event {
        InputEvent::Key { code, mods } => sink.key_mods(code as i32, mods as i32),
        InputEvent::PointerMove { x, y } => sink.pointer_move(x, y),
        InputEvent::PointerClick { x, y } => sink.pointer_click(x, y),
        InputEvent::PointerLeave => sink.pointer_leave(),
    }
}

/// `InputResult` values that `ldlt-brix-desktop` considers framebuffer changes
/// (`Changed`, `Snapshot`, `Tts`, `Open`; see `desktop::input::InputResult`).
pub fn result_changed(rc: i32) -> bool {
    matches!(rc, 1 | 2 | 3 | 5)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn record(kind: u8, mods: u8, code: i16, x: i32, y: i32) -> [u8; 16] {
        let mut r = [0u8; 16];
        r[0] = kind;
        r[1] = mods;
        r[2..4].copy_from_slice(&code.to_le_bytes());
        r[4..8].copy_from_slice(&x.to_le_bytes());
        r[8..12].copy_from_slice(&y.to_le_bytes());
        r
    }

    #[test]
    fn decodes_key_with_mods_and_little_endian_code() {
        let r = record(KIND_KEY, 0b0101, 33, 0, 0);
        assert_eq!(
            decode_input_record(&r),
            Some(InputEvent::Key { code: 33, mods: 5 })
        );
        assert_eq!(r[2], 33);
        assert_eq!(r[3], 0);
    }

    #[test]
    fn decodes_pointer_events() {
        let move_rec = record(KIND_POINTER_MOVE, 0, 0, 123, -45);
        assert_eq!(
            decode_input_record(&move_rec),
            Some(InputEvent::PointerMove { x: 123, y: -45 })
        );

        let click_rec = record(KIND_POINTER_CLICK, 2, 0, 799, 599);
        assert_eq!(
            decode_input_record(&click_rec),
            Some(InputEvent::PointerClick { x: 799, y: 599 })
        );

        let leave_rec = record(KIND_POINTER_LEAVE, 0, 0, 0, 0);
        assert_eq!(
            decode_input_record(&leave_rec),
            Some(InputEvent::PointerLeave)
        );
    }

    #[test]
    fn ignores_zero_short_and_unknown_records() {
        assert_eq!(decode_input_record(&[0u8; 16]), None);
        assert_eq!(decode_input_record(&[]), None);
        assert_eq!(decode_input_record(&[1u8; 15]), None);
        let unknown = record(99, 0, 0, 0, 0);
        assert_eq!(decode_input_record(&unknown), None);
        let kind_zero_but_nonzero = record(0, 0, 5, 0, 0);
        assert_eq!(decode_input_record(&kind_zero_but_nonzero), None);
    }

    #[derive(Default)]
    struct MockSink {
        calls: Vec<String>,
    }

    impl InputSink for MockSink {
        fn key_mods(&mut self, code: i32, mods: i32) -> bool {
            self.calls.push(format!("key {code} mods {mods}"));
            true
        }
        fn pointer_move(&mut self, x: i32, y: i32) -> bool {
            self.calls.push(format!("move {x} {y}"));
            false
        }
        fn pointer_click(&mut self, x: i32, y: i32) -> bool {
            self.calls.push(format!("click {x} {y}"));
            true
        }
        fn pointer_leave(&mut self) -> bool {
            self.calls.push("leave".to_string());
            false
        }
    }

    #[test]
    fn dispatches_to_matching_sink_methods() {
        let mut sink = MockSink::default();
        assert!(dispatch_input(
            InputEvent::Key { code: 44, mods: 2 },
            &mut sink
        ));
        assert!(!dispatch_input(
            InputEvent::PointerMove { x: 10, y: 20 },
            &mut sink
        ));
        assert!(dispatch_input(
            InputEvent::PointerClick { x: 30, y: 40 },
            &mut sink
        ));
        assert!(!dispatch_input(InputEvent::PointerLeave, &mut sink));
        assert_eq!(
            sink.calls,
            vec![
                "key 44 mods 2".to_string(),
                "move 10 20".to_string(),
                "click 30 40".to_string(),
                "leave".to_string(),
            ]
        );
    }

    #[test]
    fn changed_results_match_desktop_contract() {
        assert!(!result_changed(0));
        assert!(result_changed(1));
        assert!(result_changed(2));
        assert!(result_changed(3));
        assert!(!result_changed(4));
        assert!(result_changed(5));
    }
}
