//! Guest Linux runner for Brix on Linux, a subset/build of Lodolite Brix
//! (not a replacement for the full web appliance at brix.lodolite.studio).
//!
//! The guest maps the virtual GPU display window through `/dev/mem`, renders
//! the 800x600 desktop directly into its VRAM, bumps the frame commit
//! sequence, and polls the device's host-to-guest input ring. The 9P share at
//! `/mnt/share` is only an artifact/files mount; it is not a framebuffer bus.
//!
//! The JS hypervisor owns presentation: it reads the VRAM pointer exported by
//! the wasm machine and blits changed frames to `<canvas>` at a 10 fps target.
//!
//! `mod gpu` defines the device window layout; `mod protocol` decodes the
//! 16-byte input ring records.

mod gpu;
mod protocol;

use gpu::Gpu;
use ldlt_brix_desktop::{
    app_checkers_ai_pending, app_checkers_step_ai, app_chess_ai_pending, app_chess_step_ai,
    app_click, app_height, app_init, app_key_mods, app_pointer_leave, app_pointer_move, app_render,
    app_set_framebuffer, app_width,
};
use protocol::{decode_input_record, dispatch_input, result_changed, InputSink};
use std::thread;
use std::time::Duration;

const WIDTH: i32 = 800;
const HEIGHT: i32 = 600;
const POLL_INTERVAL: Duration = Duration::from_millis(16);
/// Keep the human move visible before the AI replies. The delay is measured
/// against the JS hypervisor's wall clock (`host_ms`), because the emulated
/// guest clock runs much faster than real time.
const AI_REPLY_DELAY_MS: u32 = 260;

struct DesktopSink;

impl InputSink for DesktopSink {
    fn key_mods(&mut self, code: i32, mods: i32) -> bool {
        result_changed(app_key_mods(code, mods))
    }

    fn pointer_move(&mut self, x: i32, y: i32) -> bool {
        result_changed(app_pointer_move(x, y))
    }

    fn pointer_click(&mut self, x: i32, y: i32) -> bool {
        result_changed(app_click(x, y))
    }

    fn pointer_leave(&mut self) -> bool {
        result_changed(app_pointer_leave())
    }
}

fn main() {
    let gpu = match Gpu::open() {
        Ok(gpu) => gpu,
        Err(err) => {
            eprintln!("brix: virtual GPU display unavailable: {err}");
            std::process::exit(1);
        }
    };

    // Render directly into the virtual GPU VRAM so a frame needs no copy to a
    // 9P file or separate host framebuffer.
    app_set_framebuffer(gpu.framebuffer_ptr());
    if app_init(WIDTH, HEIGHT) != 1 || app_width() != WIDTH || app_height() != HEIGHT {
        eprintln!("brix: desktop init failed");
        std::process::exit(1);
    }
    // app_init already renders; call app_render explicitly so the initial
    // frame is always committed even if that ever changes.
    app_render();
    gpu.commit();

    let mut sink = DesktopSink;
    let mut ai_wait_start: Option<u32> = None;
    loop {
        let mut changed = false;
        // Drain a bounded batch of queued events. Each changed desktop call
        // has already repainted VRAM; commit once after the batch so the
        // player's move is presented on its own frame.
        for _ in 0..16 {
            let Some(record) = gpu.poll_input() else {
                break;
            };
            if let Some(event) = decode_input_record(&record) {
                if dispatch_input(event, &mut sink) {
                    changed = true;
                }
            }
        }
        if changed {
            gpu.commit();
        }

        // The desktop is a host-paced state machine: game AI turns only
        // advance when the host calls the pending step entry point. Wait a
        // short visible interval against host wall time so the player's move
        // renders before the AI reply instead of collapsing into one frame.
        let checkers_pending = app_checkers_ai_pending() > 0;
        let chess_pending = app_chess_ai_pending() > 0;
        if checkers_pending || chess_pending {
            let now = gpu.host_time_ms();
            let due = match ai_wait_start {
                Some(start) => now.wrapping_sub(start) >= AI_REPLY_DELAY_MS,
                None => {
                    ai_wait_start = Some(now);
                    false
                }
            };
            if due {
                ai_wait_start = None;
                let mut moved = false;
                if checkers_pending && app_checkers_step_ai() > 0 {
                    moved = true;
                }
                if chess_pending && app_chess_step_ai() > 0 {
                    moved = true;
                }
                if moved {
                    gpu.commit();
                }
            }
        } else {
            ai_wait_start = None;
        }

        thread::sleep(POLL_INTERVAL);
    }
}
