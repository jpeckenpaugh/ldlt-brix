#![cfg_attr(target_arch = "wasm32", no_std)]

//! WASM C-ABI Checkers appliance for Lodolite Brix.

use core::cell::UnsafeCell;
use ldlt_brix_core::CanonicalHasher;
use ldlt_brix_fb::{Color, Framebuffer};

#[cfg(target_arch = "wasm32")]
#[panic_handler]
fn panic(_info: &core::panic::PanicInfo) -> ! {
    loop {}
}

const WIDTH: u32 = 320;
const HEIGHT: u32 = 240;
const STRIDE: u32 = WIDTH * 4;
const FB_LEN: usize = (WIDTH as usize) * (HEIGHT as usize) * 4;

// Piece encodings
const EMPTY: u8 = 0;
const P1_MAN: u8 = 1;
const P1_KING: u8 = 2;
const P2_MAN: u8 = 3;
const P2_KING: u8 = 4;

#[derive(Clone, Copy)]
struct CheckersState {
    initialized: bool,
    seed: u64,
    tick: u64,
    turn: u32,
    move_count: u32,
    seat: u8,
    board: [u8; 64],
}

impl CheckersState {
    const fn uninit() -> Self {
        Self {
            initialized: false,
            seed: 0,
            tick: 0,
            turn: 0,
            move_count: 0,
            seat: 0,
            board: [EMPTY; 64],
        }
    }

    fn reset(&mut self, seed: u64) {
        self.initialized = true;
        self.seed = seed;
        self.tick = 0;
        self.turn = 1;
        self.move_count = 0;
        self.seat = 0;
        self.board = [EMPTY; 64];
        for row in 0..8usize {
            for col in 0..8usize {
                if (row + col) % 2 == 1 {
                    if row < 3 {
                        self.board[row * 8 + col] = P2_MAN;
                    } else if row > 4 {
                        self.board[row * 8 + col] = P1_MAN;
                    }
                }
            }
        }
    }

    fn digest(&self) -> u64 {
        let mut h = CanonicalHasher::new();
        h.write_u64(self.seed);
        h.write_u64(self.tick);
        h.write_u32(self.turn);
        h.write_u32(self.move_count);
        h.write_bytes(&[self.seat]);
        h.write_bytes(&self.board);
        h.finish().0
    }

    fn step(&mut self, seat: u8, from_row: u8, from_col: u8, to_row: u8, to_col: u8) -> i32 {
        if !self.initialized {
            return -1;
        }
        if seat != self.seat {
            return -2;
        }
        if from_row >= 8 || from_col >= 8 || to_row >= 8 || to_col >= 8 {
            return -3;
        }
        let from_idx = (from_row as usize) * 8 + (from_col as usize);
        let to_idx = (to_row as usize) * 8 + (to_col as usize);
        let piece = self.board[from_idx];
        if !piece_belongs_to(piece, seat) || self.board[to_idx] != EMPTY {
            return -4;
        }

        let dr = (to_row as i8) - (from_row as i8);
        let dc = (to_col as i8) - (from_col as i8);
        let abs_dr = dr.unsigned_abs();
        let abs_dc = dc.unsigned_abs();
        if abs_dr != abs_dc || (abs_dr != 1 && abs_dr != 2) {
            return -5;
        }

        let is_king = piece == P1_KING || piece == P2_KING;
        if !is_king {
            // P1 (seat 0) moves up (-row), P2 (seat 1) moves down (+row)
            if (seat == 0 && dr > 0) || (seat == 1 && dr < 0) {
                return -6;
            }
        }

        if abs_dr == 2 {
            let mid_row = ((from_row as i8) + dr / 2) as usize;
            let mid_col = ((from_col as i8) + dc / 2) as usize;
            let mid_idx = mid_row * 8 + mid_col;
            let mid_piece = self.board[mid_idx];
            if mid_piece == EMPTY || piece_belongs_to(mid_piece, seat) {
                return -7;
            }
            self.board[mid_idx] = EMPTY;
        }

        self.board[from_idx] = EMPTY;
        let promoted = match (piece, to_row) {
            (P1_MAN, 0) => P1_KING,
            (P2_MAN, 7) => P2_KING,
            _ => piece,
        };
        self.board[to_idx] = promoted;

        self.move_count = self.move_count.wrapping_add(1);
        self.turn = self.turn.wrapping_add(1);
        self.seat = 1 - self.seat;
        0
    }
}

const fn piece_belongs_to(piece: u8, seat: u8) -> bool {
    match seat {
        0 => piece == P1_MAN || piece == P1_KING,
        1 => piece == P2_MAN || piece == P2_KING,
        _ => false,
    }
}

struct SyncCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for SyncCell<T> {}

static STATE: SyncCell<CheckersState> = SyncCell(UnsafeCell::new(CheckersState::uninit()));
static FRAMEBUFFER: SyncCell<[u8; FB_LEN]> = SyncCell(UnsafeCell::new([0u8; FB_LEN]));

/// Initializes the Checkers appliance with `seed`.
#[no_mangle]
pub extern "C" fn app_init(seed: u64) -> i32 {
    unsafe {
        (*STATE.0.get()).reset(seed);
    }
    app_render()
}

/// Resets the Checkers appliance using its current seed.
#[no_mangle]
pub extern "C" fn app_reset() -> i32 {
    unsafe {
        let state = &mut *STATE.0.get();
        if !state.initialized {
            return -1;
        }
        let seed = state.seed;
        state.reset(seed);
    }
    app_render()
}

/// Advances the logical simulation tick by 1.
#[no_mangle]
pub extern "C" fn app_tick() -> i32 {
    unsafe {
        let state = &mut *STATE.0.get();
        if !state.initialized {
            return -1;
        }
        state.tick = state.tick.wrapping_add(1);
    }
    0
}

/// Executes a Checkers move for `seat` from `(from_row, from_col)` to `(to_row, to_col)`.
#[no_mangle]
pub extern "C" fn app_step(seat: u8, from_row: u8, from_col: u8, to_row: u8, to_col: u8) -> i32 {
    let rc = unsafe { (*STATE.0.get()).step(seat, from_row, from_col, to_row, to_col) };
    if rc == 0 {
        let _ = app_render();
    }
    rc
}

/// Returns a pointer to the static RGBA8888 framebuffer.
#[no_mangle]
pub extern "C" fn app_fb_ptr() -> *const u8 {
    unsafe { (*FRAMEBUFFER.0.get()).as_ptr() }
}

/// Returns the byte length of the static RGBA8888 framebuffer.
#[no_mangle]
pub extern "C" fn app_fb_len() -> usize {
    FB_LEN
}

/// Returns the framebuffer width in pixels.
#[no_mangle]
pub extern "C" fn app_width() -> u32 {
    WIDTH
}

/// Returns the framebuffer height in pixels.
#[no_mangle]
pub extern "C" fn app_height() -> u32 {
    HEIGHT
}

/// Returns the canonical 64-bit state digest.
#[no_mangle]
pub extern "C" fn app_state_digest() -> u64 {
    unsafe { (*STATE.0.get()).digest() }
}

/// Renders the current Checkers board and status bar into the RGBA8888 framebuffer.
#[no_mangle]
pub extern "C" fn app_render() -> i32 {
    let (state, buf) = unsafe { (&*STATE.0.get(), &mut *FRAMEBUFFER.0.get()) };
    let Some(mut fb) = Framebuffer::new(buf, WIDTH, HEIGHT, STRIDE) else {
        return -1;
    };

    let bg = Color::rgb(20, 24, 30);
    let light_sq = Color::rgb(232, 216, 184);
    let dark_sq = Color::rgb(78, 92, 68);
    let p1_color = Color::rgb(208, 64, 56);
    let p2_color = Color::rgb(240, 240, 236);
    let king_trim = Color::rgb(248, 204, 70);
    let panel_bg = Color::rgb(30, 36, 46);
    let text_fg = Color::rgb(228, 234, 242);
    let accent = Color::rgb(120, 196, 255);

    fb.clear(bg);

    // 8x8 board: 28x28 px per square -> 224x224 at (8, 8)
    let board_x = 8i32;
    let board_y = 8i32;
    let sq = 28i32;
    fb.draw_rect(board_x - 1, board_y - 1, 226, 226, Color::rgb(90, 100, 114));

    for row in 0..8i32 {
        for col in 0..8i32 {
            let sx = board_x + col * sq;
            let sy = board_y + row * sq;
            let is_dark = (row + col) % 2 == 1;
            fb.fill_rect(
                sx,
                sy,
                sq as u32,
                sq as u32,
                if is_dark { dark_sq } else { light_sq },
            );

            let piece = state.board[(row as usize) * 8 + (col as usize)];
            if piece != EMPTY {
                let color = if piece == P1_MAN || piece == P1_KING {
                    p1_color
                } else {
                    p2_color
                };
                fb.fill_rect(sx + 5, sy + 5, 18, 18, color);
                fb.draw_rect(sx + 5, sy + 5, 18, 18, Color::rgb(24, 24, 24));
                if piece == P1_KING || piece == P2_KING {
                    fb.fill_rect(sx + 10, sy + 10, 8, 8, king_trim);
                }
            }
        }
    }

    // Status bar / side panel at x = 240..312, y = 8..232
    let px = 240i32;
    fb.fill_rect(px, 8, 72, 224, panel_bg);
    fb.draw_rect(px, 8, 72, 224, Color::rgb(64, 76, 92));

    fb.draw_text(px + 6, 16, "CHECKERS", accent, 1);

    let mut line_buf = [0u8; 16];
    let turn_str = fmt_label_u32(&mut line_buf, b"TRN:", state.turn);
    fb.draw_text(px + 6, 36, turn_str, text_fg, 1);

    let seat_str = if state.seat == 0 {
        "SEAT:P1"
    } else {
        "SEAT:P2"
    };
    fb.draw_text(px + 6, 52, seat_str, text_fg, 1);

    let mov_str = fmt_label_u32(&mut line_buf, b"MOV:", state.move_count);
    fb.draw_text(px + 6, 68, mov_str, text_fg, 1);

    fb.draw_text(px + 6, 92, "DIGEST:", accent, 1);
    let mut hex_buf = [0u8; 16];
    let digest_str = fmt_hex_u64(&mut hex_buf, state.digest());
    fb.draw_text(px + 6, 104, &digest_str[..8], text_fg, 1);
    fb.draw_text(px + 6, 116, &digest_str[8..], text_fg, 1);

    0
}

fn fmt_label_u32<'a>(buf: &'a mut [u8; 16], prefix: &[u8], val: u32) -> &'a str {
    let mut i = 0;
    for &b in prefix {
        if i < buf.len() {
            buf[i] = b;
            i += 1;
        }
    }
    let mut digits = [0u8; 10];
    let mut d_len = 0;
    let mut n = val;
    if n == 0 {
        digits[0] = b'0';
        d_len = 1;
    } else {
        while n > 0 {
            digits[d_len] = b'0' + (n % 10) as u8;
            d_len += 1;
            n /= 10;
        }
    }
    while d_len > 0 && i < buf.len() {
        d_len -= 1;
        buf[i] = digits[d_len];
        i += 1;
    }
    core::str::from_utf8(&buf[..i]).unwrap_or("")
}

fn fmt_hex_u64(buf: &mut [u8; 16], val: u64) -> &str {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    for (idx, slot) in buf.iter_mut().enumerate() {
        let shift = (15 - idx) * 4;
        *slot = HEX[((val >> shift) & 0xF) as usize];
    }
    core::str::from_utf8(buf).unwrap_or("")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn checkers_init_step_and_digest() {
        assert_eq!(app_init(42), 0);
        let d0 = app_state_digest();
        // P1 moves (5,0) -> (4,1)
        assert_eq!(app_step(0, 5, 0, 4, 1), 0);
        let d1 = app_state_digest();
        assert_ne!(d0, d1);
        // Wrong seat rejected
        assert_ne!(app_step(0, 5, 2, 4, 3), 0);
        // P2 moves (2,1) -> (3,0)
        assert_eq!(app_step(1, 2, 1, 3, 0), 0);
        assert_eq!(app_tick(), 0);
        assert_eq!(app_width(), 320);
        assert_eq!(app_height(), 240);
        assert_eq!(app_fb_len(), 320 * 240 * 4);
        assert!(!app_fb_ptr().is_null());
        assert_eq!(app_reset(), 0);
        assert_eq!(app_state_digest(), d0);
    }
}
