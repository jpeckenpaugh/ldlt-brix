//! Memory-mapped Brix virtual GPU display window for Linux guests.
//!
//! The window is a physical memory-mapped device at [`BRIX_GPU_BASE`]. The
//! host hypervisor (`ldlt-arm`'s wasm machine) exposes the same bytes to the
//! browser's JS presentation loop. Brix maps `/dev/mem`, renders directly into
//! the VRAM region, and reads host input records from the header ring.

use std::ffi::c_void;
use std::fs::OpenOptions;
use std::io;
use std::os::unix::io::AsRawFd;
use std::ptr::{null_mut, read_volatile, write_volatile};

/// Physical base of the memory-mapped device window.
pub const BRIX_GPU_BASE: u32 = 0x1002_0000;
/// Size of the mapped device window (2 MiB).
pub const BRIX_GPU_SIZE: usize = 0x0020_0000;

/// `"BRIX"` as a little-endian `u32`.
pub const BRIX_GPU_MAGIC: u32 = 0x5849_5242;
pub const BRIX_GPU_VERSION: u32 = 1;
pub const BRIX_GPU_FB_WIDTH: u32 = 800;
pub const BRIX_GPU_FB_HEIGHT: u32 = 600;
pub const BRIX_GPU_FB_STRIDE: usize = BRIX_GPU_FB_WIDTH as usize * 4;
pub const BRIX_GPU_FB_SIZE: usize = BRIX_GPU_FB_STRIDE * BRIX_GPU_FB_HEIGHT as usize;
pub const BRIX_GPU_FORMAT_RGBA8888: u32 = 1;

const MAGIC_OFFSET: usize = 0x0000;
const VERSION_OFFSET: usize = 0x0004;
const WIDTH_OFFSET: usize = 0x0008;
const HEIGHT_OFFSET: usize = 0x000c;
const STRIDE_OFFSET: usize = 0x0010;
const FORMAT_OFFSET: usize = 0x0014;
const FB_OFFSET_FIELD: usize = 0x0018;
const FB_SIZE_FIELD: usize = 0x001c;
const COMMIT_SEQ_OFFSET: usize = 0x0020;
const HOST_TIME_OFFSET: usize = 0x0024;
const INPUT_HEAD_OFFSET: usize = 0x0100;
const INPUT_TAIL_OFFSET: usize = 0x0104;
const INPUT_RING_OFFSET: usize = 0x0200;

pub const BRIX_GPU_FB_OFFSET: usize = 0x2000;
const INPUT_CAP: usize = 64;
const INPUT_RECORD_LEN: usize = 16;

const PROT_READ: i32 = 1;
const PROT_WRITE: i32 = 2;
const MAP_SHARED: i32 = 1;
const EEXIST: i32 = 17;

extern "C" {
    fn mknod(pathname: *const i8, mode: u32, dev: u32) -> i32;
    fn mmap(
        addr: *mut c_void,
        len: usize,
        prot: i32,
        flags: i32,
        fd: i32,
        offset: i64,
    ) -> *mut c_void;
}

fn ensure_devmem() -> io::Result<()> {
    // The committed initramfs only has devtmpfs nodes for devices registered
    // on a bus; /dev/mem is a misc char device, so create it like a rootfs
    // startup script would. Ignore EEXIST when it already exists.
    let path = b"/dev/mem\0";
    let rc = unsafe { mknod(path.as_ptr() as *const i8, 0o020600, (1 << 8) | 1) };
    if rc != 0 {
        let err = io::Error::last_os_error();
        if err.raw_os_error() != Some(EEXIST) {
            return Err(err);
        }
    }
    Ok(())
}

/// A mapped Brix virtual GPU window.
pub struct Gpu {
    ptr: *mut u8,
}

impl Gpu {
    /// Create `/dev/mem` if necessary, map the device window and validate its
    /// header.
    pub fn open() -> io::Result<Self> {
        ensure_devmem()?;
        let file = OpenOptions::new().read(true).write(true).open("/dev/mem")?;
        let ptr = unsafe {
            mmap(
                null_mut(),
                BRIX_GPU_SIZE,
                PROT_READ | PROT_WRITE,
                MAP_SHARED,
                file.as_raw_fd(),
                i64::from(BRIX_GPU_BASE),
            )
        };
        if ptr as isize == -1 {
            return Err(io::Error::last_os_error());
        }
        let gpu = Self {
            ptr: ptr.cast::<u8>(),
        };
        gpu.validate()?;
        Ok(gpu)
    }

    fn read_u32(&self, offset: usize) -> u32 {
        unsafe { read_volatile(self.ptr.add(offset).cast::<u32>()) }
    }

    fn write_u32(&self, offset: usize, value: u32) {
        unsafe { write_volatile(self.ptr.add(offset).cast::<u32>(), value) }
    }

    fn validate(&self) -> io::Result<()> {
        let bad = |field: &str, got: u32, want: u32| {
            io::Error::new(
                io::ErrorKind::InvalidData,
                format!("virtual GPU {field} is {got:#x}, expected {want:#x}"),
            )
        };
        let magic = self.read_u32(MAGIC_OFFSET);
        if magic != BRIX_GPU_MAGIC {
            return Err(bad("magic", magic, BRIX_GPU_MAGIC));
        }
        let version = self.read_u32(VERSION_OFFSET);
        if version != BRIX_GPU_VERSION {
            return Err(bad("version", version, BRIX_GPU_VERSION));
        }
        let width = self.read_u32(WIDTH_OFFSET);
        if width != BRIX_GPU_FB_WIDTH {
            return Err(bad("width", width, BRIX_GPU_FB_WIDTH));
        }
        let height = self.read_u32(HEIGHT_OFFSET);
        if height != BRIX_GPU_FB_HEIGHT {
            return Err(bad("height", height, BRIX_GPU_FB_HEIGHT));
        }
        let stride = self.read_u32(STRIDE_OFFSET);
        if stride != BRIX_GPU_FB_STRIDE as u32 {
            return Err(bad("stride", stride, BRIX_GPU_FB_STRIDE as u32));
        }
        let format = self.read_u32(FORMAT_OFFSET);
        if format != BRIX_GPU_FORMAT_RGBA8888 {
            return Err(bad("format", format, BRIX_GPU_FORMAT_RGBA8888));
        }
        let fb_offset = self.read_u32(FB_OFFSET_FIELD);
        if fb_offset != BRIX_GPU_FB_OFFSET as u32 {
            return Err(bad(
                "framebuffer offset",
                fb_offset,
                BRIX_GPU_FB_OFFSET as u32,
            ));
        }
        let fb_size = self.read_u32(FB_SIZE_FIELD);
        if fb_size != BRIX_GPU_FB_SIZE as u32 {
            return Err(bad("framebuffer size", fb_size, BRIX_GPU_FB_SIZE as u32));
        }
        Ok(())
    }

    /// Pointer to the 800x600 RGBA8888 VRAM, suitable for
    /// `ldlt_brix_desktop::app_set_framebuffer`.
    pub fn framebuffer_ptr(&self) -> *mut u8 {
        unsafe { self.ptr.add(BRIX_GPU_FB_OFFSET) }
    }

    /// Host wall-clock milliseconds (wrapping `u32`), written by the JS
    /// hypervisor each animation frame.
    pub fn host_time_ms(&self) -> u32 {
        self.read_u32(HOST_TIME_OFFSET)
    }

    /// Publish the current VRAM contents to the host hypervisor.
    pub fn commit(&self) {
        let next = self.read_u32(COMMIT_SEQ_OFFSET).wrapping_add(1);
        self.write_u32(COMMIT_SEQ_OFFSET, next);
    }

    /// Pop one queued host input record, if any.
    pub fn poll_input(&self) -> Option<[u8; INPUT_RECORD_LEN]> {
        let head = self.read_u32(INPUT_HEAD_OFFSET);
        let tail = self.read_u32(INPUT_TAIL_OFFSET);
        if head == tail {
            return None;
        }
        let slot = (head as usize) % INPUT_CAP;
        let base = unsafe { self.ptr.add(INPUT_RING_OFFSET + slot * INPUT_RECORD_LEN) };
        let mut record = [0u8; INPUT_RECORD_LEN];
        for (i, byte) in record.iter_mut().enumerate() {
            *byte = unsafe { read_volatile(base.add(i)) };
        }
        self.write_u32(INPUT_HEAD_OFFSET, head.wrapping_add(1));
        Some(record)
    }
}
