#![no_std]
#![forbid(unsafe_code)]
#![deny(missing_docs)]

//! Minimal `#![no_std]` RGBA8888 software framebuffer for Lodolite Brix.

/// An RGBA8888 color value.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Color {
    /// Red channel.
    pub r: u8,
    /// Green channel.
    pub g: u8,
    /// Blue channel.
    pub b: u8,
    /// Alpha channel.
    pub a: u8,
}

impl Color {
    /// Creates a new [`Color`] from RGBA components.
    pub const fn rgba(r: u8, g: u8, b: u8, a: u8) -> Self {
        Self { r, g, b, a }
    }

    /// Creates an opaque [`Color`] (`a = 255`) from RGB components.
    pub const fn rgb(r: u8, g: u8, b: u8) -> Self {
        Self { r, g, b, a: 255 }
    }

    /// Returns the color as `[r, g, b, a]`.
    pub const fn to_bytes(self) -> [u8; 4] {
        [self.r, self.g, self.b, self.a]
    }
}

/// Software RGBA8888 framebuffer over a caller-provided mutable byte slice.
pub struct Framebuffer<'a> {
    buf: &'a mut [u8],
    width: u32,
    height: u32,
    stride: u32,
}

impl<'a> Framebuffer<'a> {
    /// Creates a new [`Framebuffer`] over `buf`.
    ///
    /// `stride` is in bytes per row. Returns `None` if `width * 4` overflows,
    /// `stride < width * 4`, or `buf.len() < height * stride`.
    pub fn new(buf: &'a mut [u8], width: u32, height: u32, stride: u32) -> Option<Self> {
        let min_stride = width.checked_mul(4)?;
        if stride < min_stride {
            return None;
        }
        let required_bytes = (height as usize).checked_mul(stride as usize)?;
        if buf.len() < required_bytes {
            return None;
        }
        Some(Self {
            buf,
            width,
            height,
            stride,
        })
    }

    /// Returns the framebuffer width in pixels.
    pub const fn width(&self) -> u32 {
        self.width
    }

    /// Returns the framebuffer height in pixels.
    pub const fn height(&self) -> u32 {
        self.height
    }

    /// Returns the framebuffer row stride in bytes.
    pub const fn stride(&self) -> u32 {
        self.stride
    }

    /// Clears the entire framebuffer to `color`.
    pub fn clear(&mut self, color: Color) {
        let bytes = color.to_bytes();
        let row_bytes = (self.width as usize) * 4;
        for y in 0..self.height as usize {
            let row_start = y * (self.stride as usize);
            let row = &mut self.buf[row_start..row_start + row_bytes];
            for px in row.chunks_exact_mut(4) {
                px.copy_from_slice(&bytes);
            }
        }
    }

    /// Sets a single pixel at `(x, y)` to `color`, clipping out-of-bounds coordinates.
    pub fn set_pixel(&mut self, x: i32, y: i32, color: Color) {
        if x < 0 || y < 0 {
            return;
        }
        let ux = x as u32;
        let uy = y as u32;
        if ux >= self.width || uy >= self.height {
            return;
        }
        let offset = (uy as usize) * (self.stride as usize) + (ux as usize) * 4;
        self.buf[offset..offset + 4].copy_from_slice(&color.to_bytes());
    }

    /// Fills a rectangle at `(x, y)` with size `(w, h)` using `color`, clipping to bounds.
    pub fn fill_rect(&mut self, x: i32, y: i32, w: u32, h: u32, color: Color) {
        if w == 0 || h == 0 || self.width == 0 || self.height == 0 {
            return;
        }
        let x0 = x.max(0) as i64;
        let y0 = y.max(0) as i64;
        let x1 = (x as i64).saturating_add(w as i64).min(self.width as i64);
        let y1 = (y as i64).saturating_add(h as i64).min(self.height as i64);
        if x0 >= x1 || y0 >= y1 {
            return;
        }
        let bytes = color.to_bytes();
        let start_x = x0 as usize;
        let end_x = x1 as usize;
        for py in (y0 as usize)..(y1 as usize) {
            let row_start = py * (self.stride as usize);
            let slice = &mut self.buf[row_start + start_x * 4..row_start + end_x * 4];
            for px in slice.chunks_exact_mut(4) {
                px.copy_from_slice(&bytes);
            }
        }
    }

    /// Draws a 1-pixel-thick rectangle outline at `(x, y)` with size `(w, h)`.
    pub fn draw_rect(&mut self, x: i32, y: i32, w: u32, h: u32, color: Color) {
        if w == 0 || h == 0 {
            return;
        }
        // Top and bottom edges
        self.fill_rect(x, y, w, 1, color);
        if h > 1 {
            let bottom_y = (y as i64).saturating_add((h - 1) as i64);
            if bottom_y <= i32::MAX as i64 {
                self.fill_rect(x, bottom_y as i32, w, 1, color);
            }
        }
        // Left and right edges
        if h > 2 {
            let inner_h = h - 2;
            let inner_y = y.saturating_add(1);
            self.fill_rect(x, inner_y, 1, inner_h, color);
            if w > 1 {
                let right_x = (x as i64).saturating_add((w - 1) as i64);
                if right_x <= i32::MAX as i64 {
                    self.fill_rect(right_x as i32, inner_y, 1, inner_h, color);
                }
            }
        }
    }

    /// Draws a single 5x7 bitmap character at `(x, y)` scaled by `scale`.
    pub fn draw_char(&mut self, x: i32, y: i32, ch: char, color: Color, scale: u32) {
        if scale == 0 {
            return;
        }
        let glyph = glyph_5x7(ch);
        let s = scale as i32;
        for (row_idx, &row_bits) in glyph.iter().enumerate() {
            for col_idx in 0..5i32 {
                if (row_bits >> (4 - col_idx)) & 1 != 0 {
                    let px = x.saturating_add(col_idx.saturating_mul(s));
                    let py = y.saturating_add((row_idx as i32).saturating_mul(s));
                    self.fill_rect(px, py, scale, scale, color);
                }
            }
        }
    }

    /// Draws a string of 5x7 bitmap characters at `(x, y)` with 1-pixel (scaled) spacing.
    pub fn draw_text(&mut self, x: i32, y: i32, text: &str, color: Color, scale: u32) {
        if scale == 0 {
            return;
        }
        let advance = (6i32).saturating_mul(scale as i32);
        let mut cursor_x = x;
        for ch in text.chars() {
            self.draw_char(cursor_x, y, ch, color, scale);
            cursor_x = cursor_x.saturating_add(advance);
        }
    }
}

/// Returns a 5x7 bitmap (7 rows, 5 LSBs per row, MSB = leftmost pixel).
fn glyph_5x7(ch: char) -> [u8; 7] {
    match ch.to_ascii_uppercase() {
        '0' => [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E],
        '1' => [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E],
        '2' => [0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F],
        '3' => [0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E],
        '4' => [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02],
        '5' => [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E],
        '6' => [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E],
        '7' => [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
        '8' => [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E],
        '9' => [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C],
        'A' => [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'B' => [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E],
        'C' => [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E],
        'D' => [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C],
        'E' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F],
        'F' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10],
        'G' => [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F],
        'H' => [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'I' => [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E],
        'J' => [0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C],
        'K' => [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11],
        'L' => [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F],
        'M' => [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11],
        'N' => [0x11, 0x11, 0x19, 0x15, 0x13, 0x11, 0x11],
        'O' => [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'P' => [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10],
        'Q' => [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D],
        'R' => [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11],
        'S' => [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E],
        'T' => [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        'U' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'V' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04],
        'W' => [0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11],
        'X' => [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11],
        'Y' => [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04],
        'Z' => [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F],
        ':' => [0x00, 0x04, 0x04, 0x00, 0x04, 0x04, 0x00],
        '-' => [0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00],
        '/' => [0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10],
        '.' => [0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C],
        '#' => [0x0A, 0x0A, 0x1F, 0x0A, 0x1F, 0x0A, 0x0A],
        ' ' => [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
        _ => [0x1F, 0x11, 0x11, 0x11, 0x11, 0x11, 0x1F],
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn new_validates_bounds_and_overflow() {
        let mut buf = [0u8; 64];
        assert!(Framebuffer::new(&mut buf, 4, 4, 16).is_some());
        // Stride too small
        assert!(Framebuffer::new(&mut buf, 4, 4, 12).is_none());
        // Buffer too small
        assert!(Framebuffer::new(&mut buf, 5, 4, 20).is_none());
        // Width * 4 overflow
        assert!(Framebuffer::new(&mut buf, u32::MAX, 1, u32::MAX).is_none());
    }

    #[test]
    fn set_pixel_clips_safely() {
        let mut buf = [0u8; 16];
        let red = Color::rgb(255, 0, 0);
        {
            let mut fb = Framebuffer::new(&mut buf, 2, 2, 8).unwrap();
            fb.set_pixel(-1, 0, red);
            fb.set_pixel(0, -1, red);
            fb.set_pixel(2, 0, red);
            fb.set_pixel(0, 2, red);
        }
        assert!(buf.iter().all(|&b| b == 0));

        {
            let mut fb = Framebuffer::new(&mut buf, 2, 2, 8).unwrap();
            fb.set_pixel(1, 1, red);
        }
        assert_eq!(&buf[12..16], &[255, 0, 0, 255]);
    }

    #[test]
    fn fill_rect_clips_and_handles_overflow() {
        let mut buf = [0u8; 64];
        let blue = Color::rgb(0, 0, 255);
        {
            let mut fb = Framebuffer::new(&mut buf, 4, 4, 16).unwrap();
            fb.fill_rect(-2, -2, 4, 4, blue);
        }
        // Only (0,0), (1,0), (0,1), (1,1) should be blue
        assert_eq!(&buf[0..4], &[0, 0, 255, 255]);
        assert_eq!(&buf[4..8], &[0, 0, 255, 255]);
        assert_eq!(&buf[8..12], &[0, 0, 0, 0]);
        assert_eq!(&buf[16..20], &[0, 0, 255, 255]);
        assert_eq!(&buf[20..24], &[0, 0, 255, 255]);

        // Huge width/height should not panic or overflow
        {
            let mut fb = Framebuffer::new(&mut buf, 4, 4, 16).unwrap();
            fb.fill_rect(2, 2, u32::MAX, u32::MAX, Color::rgb(1, 2, 3));
        }
        assert_eq!(&buf[3 * 16 + 3 * 4..3 * 16 + 4 * 4], &[1, 2, 3, 255]);
    }

    #[test]
    fn draw_rect_and_text_clip_safely() {
        let mut buf = [0u8; 32 * 32 * 4];
        {
            let mut fb = Framebuffer::new(&mut buf, 32, 32, 128).unwrap();
            fb.clear(Color::rgb(0, 0, 0));
            fb.draw_rect(1, 1, 4, 4, Color::rgb(255, 255, 255));
            // Text partially off-screen should not panic
            fb.draw_text(-3, 28, "AB01", Color::rgb(255, 255, 0), 1);
        }
        // Inside of 4x4 rect at (2,2) should still be black
        let inner = 2 * 128 + 2 * 4;
        assert_eq!(&buf[inner..inner + 4], &[0, 0, 0, 255]);
    }
}
