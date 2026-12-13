#![cfg_attr(target_arch = "wasm32", no_std)]

//! WASM C-ABI Desktop appliance for Lodolite Brix, wrapping `ldlt-brix-desktop`.

pub use ldlt_brix_desktop::*;

use ldlt_brix_core::CanonicalHasher;

#[no_mangle]
pub extern "C" fn app_fb_ptr() -> *const u8 {
    ldlt_brix_desktop::app_framebuffer()
}

#[no_mangle]
pub extern "C" fn app_fb_len() -> usize {
    let w = ldlt_brix_desktop::app_width().max(0) as usize;
    let h = ldlt_brix_desktop::app_height().max(0) as usize;
    w.saturating_mul(h).saturating_mul(4)
}

#[no_mangle]
pub extern "C" fn app_state_digest() -> u64 {
    let mut h = CanonicalHasher::new();
    h.write_u32(ldlt_brix_desktop::app_fb_hash());
    h.write_u32(ldlt_brix_desktop::app_width() as u32);
    h.write_u32(ldlt_brix_desktop::app_height() as u32);
    h.write_u32(ldlt_brix_desktop::app_active_page() as u32);
    h.write_u32(ldlt_brix_desktop::app_selected() as u32);
    h.write_u32(ldlt_brix_desktop::app_count() as u32);
    h.finish().0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn desktop_boots_renders_and_hashes() {
        let rc = app_init(800, 600);
        assert_eq!(rc, 1);
        assert_eq!(app_width(), 800);
        assert_eq!(app_height(), 600);
        assert_eq!(app_fb_len(), 800 * 600 * 4);
        assert!(!app_fb_ptr().is_null());

        app_render();
        let d1 = app_state_digest();
        assert_ne!(d1, 0);

        app_tick();
        app_render();
        let _d2 = app_state_digest();
    }
}
