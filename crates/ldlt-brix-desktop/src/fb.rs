//! Minimal RGBA8888 software framebuffer with sub-viewport (`stride`) support.
//!
//! Byte order in memory is R,G,B,A (what HTML Canvas ImageData expects).
//! On little-endian wasm32, a `u32` word is `0xAABBGGRR`, which [`rgba`] builds.
//! Theme sentinel colors are resolved here so every draw call sees the active
//! palette without threading a palette reference through every widget.

use crate::theme;

pub const DEFAULT_W: i32 = 1280;
pub const DEFAULT_H: i32 = 720;
pub const MAX_DIM: i32 = 1920;
pub const MAX_PIXELS: usize = 1920 * 1080; // 2,073,600 px (supports 1080p landscape & portrait)

#[inline]
pub const fn rgba(r: u8, g: u8, b: u8, a: u8) -> u32 {
    ((a as u32) << 24) | ((b as u32) << 16) | ((g as u32) << 8) | (r as u32)
}

/// Exact `x / 255` for the blend numerator range (`0..=65152`). On the ARM
/// guest LLVM emits a software `__aeabi_uidiv` call for the literal `/ 255`;
/// this shift-add form is a few instructions and keeps per-pixel blending cheap.
#[inline]
const fn div255(x: u32) -> u32 {
    (x + 1 + (x >> 8)) >> 8
}

#[inline]
pub const fn rgb(r: u8, g: u8, b: u8) -> u32 {
    rgba(r, g, b, 255)
}

pub struct Framebuffer<'a> {
    pub px: &'a mut [u32],
    pub w: i32,
    pub h: i32,
    pub stride: usize,
}

impl<'a> Framebuffer<'a> {
    pub fn new(px: &'a mut [u32], w: i32, h: i32) -> Self {
        Self {
            px,
            w,
            h,
            stride: w as usize,
        }
    }

    /// Carve out a full-width horizontal band starting at `y0` with height `sub_h`.
    /// Because it spans the full stride, zero coordinate translation is needed inside
    /// the child view.
    pub fn sub_rows(&mut self, y0: i32, sub_h: i32) -> Framebuffer<'_> {
        let y_clamped = y0.clamp(0, self.h) as usize;
        let h_clamped = sub_h.clamp(0, self.h - y_clamped as i32);
        let offset = y_clamped * self.stride;
        let len = (h_clamped as usize) * self.stride;
        Framebuffer {
            px: &mut self.px[offset..offset + len],
            w: self.w,
            h: h_clamped,
            stride: self.stride,
        }
    }

    pub fn clear(&mut self, color: u32) {
        self.fill(0, 0, self.w, self.h, color);
    }

    #[inline]
    pub fn fill(&mut self, x: i32, y: i32, w: i32, h: i32, color: u32) {
        if w <= 0 || h <= 0 {
            return;
        }
        let color = theme::resolve(color);
        let x0 = x.max(0);
        let y0 = y.max(0);
        let x1 = (x + w).min(self.w);
        let y1 = (y + h).min(self.h);
        if x0 >= x1 || y0 >= y1 {
            return;
        }
        let run = (x1 - x0) as usize;
        let stride = self.stride;
        let px = self.px.as_mut_ptr();
        for row in y0..y1 {
            let start = unsafe { px.add((row as usize) * stride + x0 as usize) };
            let mut i = 0;
            while i + 4 <= run {
                unsafe {
                    start.add(i).write(color);
                    start.add(i + 1).write(color);
                    start.add(i + 2).write(color);
                    start.add(i + 3).write(color);
                }
                i += 4;
            }
            while i < run {
                unsafe { start.add(i).write(color) };
                i += 1;
            }
        }
    }

    pub fn border(&mut self, x: i32, y: i32, w: i32, h: i32, thickness: i32, color: u32) {
        if w <= 0 || h <= 0 || thickness <= 0 {
            return;
        }
        let t = thickness.min(w).min(h);
        self.fill(x, y, w, t, color);
        self.fill(x, y + h - t, w, t, color);
        self.fill(x, y + t, t, h - 2 * t, color);
        self.fill(x + w - t, y + t, t, h - 2 * t, color);
    }

    /// Multiply RGB channels in region by `shade / 255` (0..=255), leaving alpha=255.
    #[inline]
    pub fn shade(&mut self, x: i32, y: i32, w: i32, h: i32, shade: u32) {
        if w <= 0 || h <= 0 {
            return;
        }
        let x0 = x.max(0);
        let y0 = y.max(0);
        let x1 = (x + w).min(self.w);
        let y1 = (y + h).min(self.h);
        if x0 >= x1 || y0 >= y1 {
            return;
        }
        let s = shade.min(255);
        let run = (x1 - x0) as usize;
        let stride = self.stride;
        let px = self.px.as_mut_ptr();
        for row in y0..y1 {
            let start = unsafe { px.add((row as usize) * stride + x0 as usize) };
            for i in 0..run {
                let ptr = unsafe { start.add(i) };
                let p = unsafe { ptr.read() };
                let out = if s == 64 {
                    0xff00_0000 | ((p & 0x00fc_fcfc) >> 2)
                } else if s == 128 {
                    0xff00_0000 | ((p & 0x00fe_fefe) >> 1)
                } else if s == 0 {
                    0xff00_0000
                } else {
                    // Two 16-bit lanes for R/B: no byte carry between lanes,
                    // and mask after >>8 keeps each channel in its lane.
                    let rb = (((p & 0x00ff_00ff) * s) >> 8) & 0x00ff_00ff;
                    let g = ((((p >> 8) & 0xff) * s) >> 8) << 8;
                    0xff00_0000 | rb | g
                };
                unsafe { ptr.write(out) };
            }
        }
    }

    /// Blend `color` over the region with coverage `alpha` (0 = untouched, 255 = opaque fill).
    /// Used for 2-bit (4-step) icon glyphs and box-filtered downscaling.
    #[inline]
    pub fn blend(&mut self, x: i32, y: i32, w: i32, h: i32, color: u32, alpha: u32) {
        let color = theme::resolve(color);
        self.blend_resolved(x, y, w, h, color, alpha);
    }

    /// Single-pixel blend of an already-resolved color. Text masks and icon
    /// pixels call this per lit sample; keeping it tiny and inlined avoids
    /// region-clipping setup on every glyph pixel.
    #[inline(always)]
    pub(crate) fn blend_px_resolved(&mut self, x: i32, y: i32, color: u32, alpha: u32) {
        let a = alpha.min(255);
        if a == 0 || x < 0 || y < 0 || x >= self.w || y >= self.h {
            return;
        }
        let offset = (y as usize) * self.stride + x as usize;
        let ptr = unsafe { self.px.as_mut_ptr().add(offset) };
        if a == 255 {
            unsafe { ptr.write(color) };
            return;
        }
        let inv = 255 - a;
        let p = unsafe { ptr.read() };
        let cr = color & 0xff;
        let cg = (color >> 8) & 0xff;
        let cb = (color >> 16) & 0xff;
        let r = div255((p & 0xff) * inv + cr * a + 127);
        let g = div255(((p >> 8) & 0xff) * inv + cg * a + 127);
        let b = div255(((p >> 16) & 0xff) * inv + cb * a + 127);
        unsafe { ptr.write(0xff00_0000 | (b << 16) | (g << 8) | r) };
    }

    /// Blend an already-resolved RGBA color. Text and icon blitters resolve the
    /// token once per string/glyph instead of once per pixel.
    #[inline]
    pub(crate) fn blend_resolved(
        &mut self,
        x: i32,
        y: i32,
        w: i32,
        h: i32,
        color: u32,
        alpha: u32,
    ) {
        let a = alpha.min(255);
        if a == 0 {
            return;
        }
        if a == 255 {
            self.fill(x, y, w, h, color);
            return;
        }
        if w <= 0 || h <= 0 {
            return;
        }
        let x0 = x.max(0);
        let y0 = y.max(0);
        let x1 = (x + w).min(self.w);
        let y1 = (y + h).min(self.h);
        if x0 >= x1 || y0 >= y1 {
            return;
        }
        let inv = 255 - a;
        let (cr, cg, cb) = (color & 0xff, (color >> 8) & 0xff, (color >> 16) & 0xff);
        let stride = self.stride;
        let px = self.px.as_mut_ptr();
        let run = (x1 - x0) as usize;
        for row in y0..y1 {
            let start = unsafe { px.add((row as usize) * stride + x0 as usize) };
            for i in 0..run {
                let ptr = unsafe { start.add(i) };
                let p = unsafe { ptr.read() };
                let r = div255((p & 0xff) * inv + cr * a + 127);
                let g = div255(((p >> 8) & 0xff) * inv + cg * a + 127);
                let b = div255(((p >> 16) & 0xff) * inv + cb * a + 127);
                unsafe { ptr.write(0xff00_0000 | (b << 16) | (g << 8) | r) };
            }
        }
    }

    /// Compute 32-bit FNV-1a checksum over the RGBA bytes of the framebuffer.
    pub fn fnv1a_32(&self) -> u32 {
        self.fnv1a_32_sub(0, self.h)
    }

    /// Compute 32-bit FNV-1a checksum over rows `y_start .. y_start + h`.
    pub fn fnv1a_32_sub(&self, y_start: i32, h: i32) -> u32 {
        let y0 = y_start.clamp(0, self.h) as usize;
        let y1 = (y_start + h).clamp(0, self.h) as usize;
        let mut hash: u32 = 0x811c_9dc5;
        if y0 >= y1 {
            return hash;
        }
        for row in y0..y1 {
            let base = row * self.stride;
            for col in 0..(self.w as usize) {
                let word = self.px[base + col].to_le_bytes();
                for &b in &word {
                    hash ^= b as u32;
                    hash = hash.wrapping_mul(0x0100_0193);
                }
            }
        }
        hash
    }

    /// Blit a tightly packed `sw x sh` `u32` (RGBA8888) buffer at `(x, y)`.
    pub fn blit(&mut self, x: i32, y: i32, src: &[u32], sw: i32, sh: i32) {
        if sw <= 0 || sh <= 0 {
            return;
        }
        let x0 = x.max(0);
        let y0 = y.max(0);
        let x1 = (x + sw).min(self.w);
        let y1 = (y + sh).min(self.h);
        if x0 >= x1 || y0 >= y1 {
            return;
        }
        let copy_w = (x1 - x0) as usize;
        for row in y0..y1 {
            let sy = (row - y) as usize;
            let sx = (x0 - x) as usize;
            let src_off = sy * (sw as usize) + sx;
            let dst_off = (row as usize) * self.stride + (x0 as usize);
            if src_off + copy_w <= src.len() && dst_off + copy_w <= self.px.len() {
                self.px[dst_off..dst_off + copy_w].copy_from_slice(&src[src_off..src_off + copy_w]);
            }
        }
    }

    /// Nearest-neighbor scaled blit of a `sw x sh` `u32` buffer into `(x, y, dw, dh)`.
    #[allow(clippy::too_many_arguments)]
    pub fn blit_scaled(&mut self, x: i32, y: i32, dw: i32, dh: i32, src: &[u32], sw: i32, sh: i32) {
        if dw <= 0 || dh <= 0 || sw <= 0 || sh <= 0 {
            return;
        }
        let x0 = x.max(0);
        let y0 = y.max(0);
        let x1 = (x + dw).min(self.w);
        let y1 = (y + dh).min(self.h);
        if x0 >= x1 || y0 >= y1 {
            return;
        }
        for row in y0..y1 {
            let sy =
                (((row - y) as i64 * sh as i64) / dh as i64).clamp(0, (sh - 1) as i64) as usize;
            let src_row = sy * (sw as usize);
            let dst_row = (row as usize) * self.stride;
            for col in x0..x1 {
                let sx =
                    (((col - x) as i64 * sw as i64) / dw as i64).clamp(0, (sw - 1) as i64) as usize;
                let s_idx = src_row + sx;
                if s_idx < src.len() {
                    self.px[dst_row + (col as usize)] = src[s_idx];
                }
            }
        }
    }
}
