//! Glyph adapter for the appliance.
//!
//! Text glyphs and smooth masks come from `ldlt-fiveseven`; the appliance keeps
//! only its Icons32 private-use glyphs and framebuffer drawing glue.

use crate::fb::Framebuffer;

include!(concat!(env!("OUT_DIR"), "/glyph_tables.rs"));

pub use ldlt_fiveseven::{
    derive_metrics, font, lookup_fiveseven, unpack_glyph, Font, TextGlyph, FIVESEVEN_GLYPH_COUNT,
    MISSING_ROWS,
};

/// The appliance has exactly one text font and no mutable font switch.
pub fn set_font(_font: Font) -> bool {
    true
}

/// First Private Use Area codepoint assigned to Icons32.
pub const ICON_PUA_BASE: u32 = 0xE000;
pub const ICON_SIZE: i32 = 32;

/// A resolved glyph: FiveSeven text, appliance icon, or missing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Glyph {
    Text(TextGlyph),
    /// Index into the Icons32 table.
    Icon(u16),
    Missing,
}

/// Resolve a Unicode scalar value using the FiveSeven table first, then icons.
pub fn resolve(cp: u32) -> Glyph {
    resolve_for(font(), cp)
}

pub fn resolve_for(_font: Font, cp: u32) -> Glyph {
    if let Some(t) = lookup_fiveseven(cp) {
        return Glyph::Text(t);
    }
    if let Some(i) = icon_index_for_cp(cp) {
        return Glyph::Icon(i);
    }
    Glyph::Missing
}

/// Real Unicode symbols that render with an Icons32 glyph when FiveSeven has no
/// glyph of its own. Sorted by codepoint for binary search.
static ICON_ALIASES: [(u32, u16); 55] = [
    (0x2139, 29),  // ℹ info
    (0x2190, 1),   // ← back
    (0x2191, 3),   // ↑ up
    (0x2192, 2),   // → forward
    (0x22EF, 7),   // ⋯ more
    (0x2302, 0),   // ⌂ home
    (0x23F8, 25),  // ⏸ pause
    (0x23F9, 26),  // ⏹ stop
    (0x25B6, 24),  // ▶ play
    (0x2605, 45),  // ★ star black
    (0x2606, 45),  // ☆ star white
    (0x2630, 6),   // ☰ menu
    (0x2654, 37),  // ♔ white king
    (0x2655, 36),  // ♕ white queen
    (0x2656, 35),  // ♖ white rook
    (0x2657, 34),  // ♗ white bishop
    (0x2658, 33),  // ♘ white knight
    (0x2659, 32),  // ♙ white pawn
    (0x265A, 37),  // ♚ black king
    (0x265B, 36),  // ♛ black queen
    (0x265C, 35),  // ♜ black rook
    (0x265D, 34),  // ♝ black bishop
    (0x265E, 33),  // ♞ black knight
    (0x265F, 32),  // ♟ black pawn
    (0x2691, 39),  // ⚑ black flag
    (0x2699, 12),  // ⚙ settings
    (0x26A0, 30),  // ⚠ warning
    (0x270E, 14),  // ✎ edit
    (0x2713, 5),   // ✓ check
    (0x2715, 4),   // ✕ close
    (0x2795, 8),   // ➕ plus
    (0x2796, 9),   // ➖ minus
    (0x2B50, 45),  // ⭐ star
    (0x1F3AE, 21), // 🎮 games
    (0x1F3C6, 40), // 🏆 trophy
    (0x1F3F3, 39), // 🏳 flag
    (0x1F44D, 41), // 👍 thumbs up
    (0x1F44E, 42), // 👎 thumbs down
    (0x1F451, 38), // 👑 crown
    (0x1F464, 43), // 👤 user
    (0x1F4BE, 15), // 💾 save
    (0x1F4C1, 17), // 📁 folder
    (0x1F4C4, 18), // 📄 document
    (0x1F504, 11), // 🔄 refresh
    (0x1F507, 28), // 🔇 mute
    (0x1F50A, 27), // 🔊 speaker
    (0x1F50D, 10), // 🔍 search
    (0x1F512, 31), // 🔒 lock
    (0x1F552, 23), // 🕒 clock
    (0x1F5A5, 22), // 🖥 system
    (0x1F5A9, 20), // 🖩 calculator
    (0x1F5BC, 19), // 🖼 image
    (0x1F5C2, 16), // 🗂 files
    (0x1F5D1, 13), // 🗑 trash
    (0x1F916, 44), // 🤖 robot
];

pub fn icon_index_for_cp(cp: u32) -> Option<u16> {
    if cp >= ICON_PUA_BASE && cp < ICON_PUA_BASE + ICON32_COUNT as u32 {
        return Some((cp - ICON_PUA_BASE) as u16);
    }
    ICON_ALIASES
        .binary_search_by_key(&cp, |&(c, _)| c)
        .ok()
        .map(|i| ICON_ALIASES[i].1)
}

/// 2-bit level (0..=3) of icon pixel `(x, y)`.
#[inline]
pub fn icon_level(index: u16, x: i32, y: i32) -> u32 {
    let d = &ICON32_DATA[index as usize];
    let b = d[(y * 8 + x / 4) as usize];
    ((b >> (6 - 2 * (x % 4))) & 0x3) as u32
}

/// Draw Icons32 glyph `index` into a `size x size` pixel box at `(x, y)` in `color`.
///
/// - `size == 32 * k`: each source pixel becomes a `k x k` block (exact 4-step levels).
/// - any other size: area-averaged (box filter) resampling, so downscaled icons keep
///   smooth edges instead of dropping pixels.
pub fn draw_icon_index(fb: &mut Framebuffer, x: i32, y: i32, index: u16, size: i32, color: u32) {
    if size <= 0 || index as usize >= ICON32_COUNT {
        return;
    }
    // Clip early: skip icons entirely outside the framebuffer.
    if x >= fb.w || y >= fb.h || x + size <= 0 || y + size <= 0 {
        return;
    }
    let color = crate::theme::resolve(color);
    if size % ICON_SIZE == 0 {
        let k = size / ICON_SIZE;
        for sy in 0..ICON_SIZE {
            for sx in 0..ICON_SIZE {
                let lv = icon_level(index, sx, sy);
                if lv == 0 {
                    continue;
                }
                if k == 1 {
                    fb.blend_px_resolved(x + sx, y + sy, color, lv * 85);
                } else {
                    fb.blend_resolved(x + sx * k, y + sy * k, k, k, color, lv * 85);
                }
            }
        }
        return;
    }
    for dy in 0..size {
        let sy0 = dy * ICON_SIZE / size;
        let sy1 = ((dy + 1) * ICON_SIZE / size).max(sy0 + 1);
        for dx in 0..size {
            let sx0 = dx * ICON_SIZE / size;
            let sx1 = ((dx + 1) * ICON_SIZE / size).max(sx0 + 1);
            let mut sum = 0u32;
            for sy in sy0..sy1 {
                for sx in sx0..sx1 {
                    sum += icon_level(index, sx, sy);
                }
            }
            let n = ((sy1 - sy0) * (sx1 - sx0)) as u32;
            let alpha = (sum * 85 + n / 2) / n; // level 3 -> 255
            if alpha != 0 {
                fb.blend_px_resolved(x + dx, y + dy, color, alpha);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn packed_glyphs_decode() {
        let a = lookup_fiveseven(0x41).unwrap();
        assert_eq!(a.rows, [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]);
        assert_eq!(a.dy, 0);

        let g = lookup_fiveseven(0x67).unwrap();
        assert_eq!(g.rows, [0x0F, 0x11, 0x11, 0x11, 0x0F, 0x01, 0x0E]);
        assert_eq!(g.dy, 2);

        let x = lookup_fiveseven(0x58).unwrap();
        assert_eq!(x.rows, [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11]);
    }

    #[test]
    fn metrics_are_derived_from_rows() {
        // single stroke in column 2
        assert_eq!(
            derive_metrics(&[0x04, 0x04, 0x04, 0x04, 0x04, 0x00, 0x04]),
            (2, 1)
        );
        // all five columns inked
        assert_eq!(
            derive_metrics(&[0x1E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]),
            (0, 5)
        );
        // blank (SPACE)
        assert_eq!(derive_metrics(&[0; 7]), (0, 0));
    }

    #[test]
    fn unpack_round_trips_dy() {
        // rows all 0x1F (bits 0..34), dy = 2 (bits 35..36)
        let (rows, dy) = unpack_glyph(&[0xFF, 0xFF, 0xFF, 0xFF, 0x17]);
        assert_eq!(dy, 2);
        assert_eq!(rows, [0x1F; 7]);
    }
}
