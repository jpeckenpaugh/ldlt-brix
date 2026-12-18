//! Guest Linux runner for the Lodolite Brix desktop appliance.
//!
//! The guest kernel has no display/input driver stack yet, so this runner uses
//! the existing virtio-9P share mounted at `/mnt/share` as a simple bridge:
//!
//! - polls one 16-byte input record at a time from `.brix-input` (pread at
//!   offset 0, so it stays fresh under `cache=none`);
//! - renders the 800x600 desktop in memory with `ldlt-brix-desktop`;
//! - writes the full RGBA8888 frame to `.brix-fb` only when `app_fb_hash()`
//!   changes.
//!
//! The host side is the `BrixFs` layer in `ldlt-arm-linux-wasm`.

mod protocol;

use ldlt_brix_desktop::{
    app_click, app_fb_hash, app_framebuffer, app_height, app_init, app_key_mods, app_pointer_leave,
    app_pointer_move, app_render, app_width,
};
use protocol::{decode_input_record, dispatch_input, result_changed, InputSink, RECORD_LEN};
use std::fs::{File, OpenOptions};
use std::io;
use std::os::unix::fs::FileExt;
use std::thread;
use std::time::{Duration, Instant};

const WIDTH: i32 = 800;
const HEIGHT: i32 = 600;
const FB_PATH: &str = "/mnt/share/.brix-fb";
const INPUT_PATH: &str = "/mnt/share/.brix-input";
const POLL_INTERVAL: Duration = Duration::from_millis(16);
const FB_RETRY_INTERVAL: Duration = Duration::from_millis(250);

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

fn open_output() -> Option<File> {
    OpenOptions::new().write(true).open(FB_PATH).ok()
}

fn open_input() -> Option<File> {
    OpenOptions::new().read(true).open(INPUT_PATH).ok()
}

fn read_input_record(file: &File) -> io::Result<Option<[u8; RECORD_LEN]>> {
    let mut buf = [0u8; RECORD_LEN];
    let n = file.read_at(&mut buf, 0)?;
    if n == RECORD_LEN {
        Ok(Some(buf))
    } else {
        Ok(None)
    }
}

/// Write `buf` starting at offset 0, retrying interrupted and short writes.
fn write_all_at_zero(file: &File, mut buf: &[u8]) -> io::Result<()> {
    let mut offset: u64 = 0;
    while !buf.is_empty() {
        match file.write_at(buf, offset) {
            Ok(0) => {
                return Err(io::Error::new(
                    io::ErrorKind::WriteZero,
                    "short write to framebuffer file",
                ))
            }
            Ok(n) => {
                offset += n as u64;
                buf = &buf[n..];
            }
            Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e),
        }
    }
    Ok(())
}

fn write_framebuffer(file: &File) -> io::Result<()> {
    let w = app_width();
    let h = app_height();
    if w <= 0 || h <= 0 {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "invalid desktop dimensions",
        ));
    }
    let len = (w as usize)
        .checked_mul(h as usize)
        .and_then(|n| n.checked_mul(4))
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "framebuffer too large"))?;
    let ptr = app_framebuffer();
    if ptr.is_null() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "null desktop framebuffer",
        ));
    }
    // The desktop owns the pixels; the slice is only live for this write and
    // no desktop function is called while it is borrowed.
    let bytes = unsafe { std::slice::from_raw_parts(ptr, len) };
    write_all_at_zero(file, bytes)
}

fn main() {
    if app_init(WIDTH, HEIGHT) != 1 || app_width() != WIDTH || app_height() != HEIGHT {
        eprintln!("brix: desktop init failed");
        std::process::exit(1);
    }
    // app_init already renders, but call app_render explicitly so the initial
    // frame is always presented even if that ever changes.
    app_render();

    let mut fb_file: Option<File> = None;
    let mut input_file: Option<File> = None;
    let mut sink = DesktopSink;
    let mut last_written_hash: Option<u32> = None;
    let mut pending_hash: Option<u32> = Some(app_fb_hash());
    let mut fb_error_logged = false;
    let mut fb_retry_at = Instant::now();
    let mut input_open_error_logged = false;
    let mut input_read_error_logged = false;

    loop {
        if input_file.is_none() {
            input_file = open_input();
            if input_file.is_none() && !input_open_error_logged {
                eprintln!("brix: waiting for {INPUT_PATH}");
                input_open_error_logged = true;
            }
        }

        if let Some(file) = input_file.as_ref() {
            match read_input_record(file) {
                Ok(maybe_record) => {
                    input_read_error_logged = false;
                    if let Some(rec) = maybe_record {
                        if let Some(event) = decode_input_record(&rec) {
                            if dispatch_input(event, &mut sink) {
                                let hash = app_fb_hash();
                                pending_hash = if last_written_hash == Some(hash) {
                                    None
                                } else {
                                    Some(hash)
                                };
                            }
                        }
                    }
                }
                Err(e) => {
                    if !input_read_error_logged {
                        eprintln!("brix: input read error: {e}");
                        input_read_error_logged = true;
                    }
                    // Drop the handle and retry opening on the next poll.
                    input_file = None;
                }
            }
        }

        if let Some(hash) = pending_hash {
            if Instant::now() >= fb_retry_at {
                if fb_file.is_none() {
                    fb_file = open_output();
                }
                match fb_file.as_ref() {
                    Some(file) => match write_framebuffer(file) {
                        Ok(()) => {
                            pending_hash = None;
                            last_written_hash = Some(hash);
                            fb_error_logged = false;
                        }
                        Err(e) => {
                            if !fb_error_logged {
                                eprintln!("brix: framebuffer write error: {e}");
                                fb_error_logged = true;
                            }
                            // Reopen on a later poll and retry the full frame.
                            fb_file = None;
                            fb_retry_at = Instant::now() + FB_RETRY_INTERVAL;
                        }
                    },
                    None => {
                        if !fb_error_logged {
                            eprintln!("brix: waiting for {FB_PATH}");
                            fb_error_logged = true;
                        }
                        fb_retry_at = Instant::now() + FB_RETRY_INTERVAL;
                    }
                }
            }
        }

        thread::sleep(POLL_INTERVAL);
    }
}
