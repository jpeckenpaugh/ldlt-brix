//! Thin adapter over `ldlt_fiveseven::smooth` with a fast local 2x mask cache.
//!
//! The upstream generator divides by a small variable denominator in every
//! averaging pass. On the ARM32 guest that lowers to `__aeabi_uidiv`; the
//! resulting one-time mask generation is a large part of a first menu paint.
//! We keep the exact same mask algorithm and pixels here, replacing only the
//! small divisions with a constant reciprocal table.

pub use ldlt_fiveseven::smooth::*;

use core::cell::UnsafeCell;

const MISSING_INDEX: u16 = u16::MAX;
const COUNT: usize = ldlt_fiveseven::FIVESEVEN_GLYPH_COUNT;
const MAX_W: usize = 42;
const MAX_H: usize = 74;

const fn make_recip() -> [u32; 64] {
    let mut table = [0u32; 64];
    let mut d = 2usize;
    while d < table.len() {
        let d32 = d as u32;
        // Exact for x <= 8200 and d < 64 with a 19-bit fixed-point reciprocal.
        table[d] = ((1u32 << 19) + d32 - 1) / d32;
        d += 1;
    }
    table
}

static RECIP19: [u32; 64] = make_recip();

#[inline]
fn div_small(x: u32, d: u32) -> u32 {
    if d <= 1 {
        x
    } else {
        (x * RECIP19[d as usize]) >> 19
    }
}

fn avg_pass(
    levels: &mut [[u8; MAX_W]; MAX_H],
    w: usize,
    h: usize,
    threshold: u8,
    num: u32,
    den: u32,
) {
    let mut out = *levels;
    for y in 0..h {
        for x in 0..w {
            if levels[y][x] != 0 {
                continue;
            }
            let mut sum = 0u32;
            let mut n = 0u32;
            if y > 0 && levels[y - 1][x] != 0 {
                sum += levels[y - 1][x] as u32;
                n += 1;
            }
            if y + 1 < h && levels[y + 1][x] != 0 {
                sum += levels[y + 1][x] as u32;
                n += 1;
            }
            if x > 0 && levels[y][x - 1] != 0 {
                sum += levels[y][x - 1] as u32;
                n += 1;
            }
            if x + 1 < w && levels[y][x + 1] != 0 {
                sum += levels[y][x + 1] as u32;
                n += 1;
            }
            if n > threshold as u32 {
                let denom = n * den;
                out[y][x] = div_small(sum * num + denom / 2, denom) as u8;
            }
        }
    }
    *levels = out;
}

fn seed_avg(rows: &[u8; 7], dy: u8, mag: i32, ring: i32, levels: &mut [[u8; MAX_W]; MAX_H]) {
    let oy = ring + dy as i32 * mag;
    for r in 0..7i32 {
        for c in 0..5i32 {
            if rows[r as usize] & (1 << (4 - c)) == 0 {
                continue;
            }
            let x0 = ring + c * mag;
            let y0 = oy + r * mag;
            for sy in 0..mag {
                for sx in 0..mag {
                    let y = (y0 + sy) as usize;
                    let x = (x0 + sx) as usize;
                    if y < MAX_H && x < MAX_W {
                        levels[y][x] = 255;
                    }
                }
            }
        }
    }
}

fn generate_avg2(rows: &[u8; 7], dy: u8) -> [u8; AVG_LEN] {
    let mut levels = [[0u8; MAX_W]; MAX_H];
    seed_avg(rows, dy, 2, 1, &mut levels);
    avg_pass(&mut levels, AVG_W, AVG_H, 1, 1, 1);
    avg_pass(&mut levels, AVG_W, AVG_H, 1, 2, 3);
    avg_pass(&mut levels, AVG_W, AVG_H, 0, 1, 3);
    let mut flat = [0u8; AVG_LEN];
    for y in 0..AVG_H {
        for x in 0..AVG_W {
            flat[y * AVG_W + x] = levels[y][x];
        }
    }
    flat
}

struct Avg2Cache {
    masks: UnsafeCell<[[u8; AVG_LEN]; COUNT]>,
    valid: UnsafeCell<[bool; COUNT]>,
}

unsafe impl Sync for Avg2Cache {}

static AVG2: Avg2Cache = Avg2Cache {
    masks: UnsafeCell::new([[0u8; AVG_LEN]; COUNT]),
    valid: UnsafeCell::new([false; COUNT]),
};

static EMPTY_AVG: [u8; AVG_LEN] = [0u8; AVG_LEN];

/// 8-bit 2x mask for the averaging renderer, cached per glyph.
pub fn glyph_avg2(_font: u8, index: u16, rows: &[u8; 7], dy: u8) -> &'static [u8; AVG_LEN] {
    let i = index as usize;
    if index == MISSING_INDEX || i >= COUNT {
        return &EMPTY_AVG;
    }
    unsafe {
        if !(*AVG2.valid.get())[i] {
            (*AVG2.masks.get())[i] = generate_avg2(rows, dy);
            (*AVG2.valid.get())[i] = true;
        }
        &(*AVG2.masks.get())[i]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::glyph;

    #[test]
    fn local_avg2_matches_upstream_for_all_glyphs() {
        let mut checked = 0usize;
        for cp in 0u32..0x2000 {
            let Some(g) = glyph::lookup_fiveseven(cp) else {
                continue;
            };
            let fast = glyph_avg2(0, g.index, &g.rows, g.dy);
            let upstream = ldlt_fiveseven::smooth::glyph_avg2(0, g.index, &g.rows, g.dy);
            assert_eq!(fast, upstream, "U+{cp:04X} glyph {}", g.index);
            checked += 1;
        }
        assert!(checked > 200);
    }
}
