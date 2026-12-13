use std::process::Command;

fn cmd_out(cmd: &str, args: &[&str]) -> Option<String> {
    let out = Command::new(cmd).args(args).output().ok()?;
    if !out.status.success() {
        return None;
    }
    let s = String::from_utf8(out.stdout).ok()?;
    let trimmed = s.trim();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.to_string())
    }
}

fn fnv1a_64(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for &b in bytes {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed=src/lib.rs");
    println!("cargo:rerun-if-changed=src/wm.rs");
    println!("cargo:rerun-if-changed=src/system.rs");
    println!("cargo:rerun-if-changed=src/calc.rs");
    println!("cargo:rerun-if-changed=src/files.rs");
    println!("cargo:rerun-if-changed=src/fb.rs");
    println!("cargo:rerun-if-changed=src/font.rs");
    println!("cargo:rerun-if-changed=src/glyph.rs");
    println!("cargo:rerun-if-changed=src/icon.rs");
    println!("cargo:rerun-if-changed=src/theme.rs");
    println!("cargo:rerun-if-changed=src/layout.rs");
    println!("cargo:rerun-if-changed=src/input.rs");
    println!("cargo:rerun-if-changed=src/ui.rs");
    println!("cargo:rerun-if-changed=src/fmt.rs");
    println!("cargo:rerun-if-changed=Cargo.lock");
    println!("cargo:rerun-if-changed=glyphs");
    println!("cargo:rerun-if-changed=glyphs/icons32");

    let glyph_sources = generate_glyph_tables();

    let rustc_ver = cmd_out("rustc", &["--version"]).unwrap_or_else(|| "rustc".to_string());
    let target = std::env::var("TARGET").unwrap_or_else(|_| "wasm32-unknown-unknown".to_string());
    let profile = std::env::var("PROFILE").unwrap_or_else(|_| "release".to_string());

    // Deterministic FNV-1a 64-bit digest across the v2 source tree.
    let mut combined = Vec::new();
    for path in &[
        "build.rs",
        "Cargo.toml",
        "Cargo.lock",
        "src/lib.rs",
        "src/smooth.rs",
        "src/checkers.rs",
        "src/chess.rs",
        "src/mines.rs",
        "src/folded.rs",
        "src/fb.rs",
        "src/font.rs",
        "src/wm.rs",
        "src/system.rs",
        "src/calc.rs",
        "src/files.rs",
        "src/glyph.rs",
        "src/icon.rs",
        "src/theme.rs",
        "src/layout.rs",
        "src/input.rs",
        "src/ui.rs",
        "src/fmt.rs",
    ] {
        if let Ok(bytes) = std::fs::read(path) {
            combined.extend_from_slice(bytes.as_slice());
        }
    }
    for path in &glyph_sources {
        if let Ok(bytes) = std::fs::read(path) {
            combined.extend_from_slice(bytes.as_slice());
        }
    }
    if let Ok(bytes) = std::fs::read("glyphs/fiveseven.fold") {
        combined.extend_from_slice(bytes.as_slice());
    }
    let src_hash = format!("{:016x}", fnv1a_64(&combined));

    println!("cargo:rustc-env=APPLIANCE_RUSTC={}", rustc_ver);
    println!("cargo:rustc-env=APPLIANCE_TARGET={}", target);
    println!("cargo:rustc-env=APPLIANCE_PROFILE={}", profile);
    println!("cargo:rustc-env=APPLIANCE_SRC_HASH={}", src_hash);
}

// ---------------------------------------------------------------------------
// Glyph table generation: glyphs/**/*.txt (ASCII art) -> $OUT_DIR/glyph_tables.rs
// ---------------------------------------------------------------------------

fn sorted_txt_files(dir: &str) -> Vec<String> {
    let mut v: Vec<String> = std::fs::read_dir(dir)
        .unwrap_or_else(|e| panic!("glyph dir {}: {}", dir, e))
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| p.extension().map(|x| x == "txt").unwrap_or(false))
        .map(|p| p.to_string_lossy().into_owned())
        .collect();
    v.sort();
    v
}

/// Parse one 32x32 2-bit icon file into 256 bytes (8 bytes per row, MSB-first pixels).
fn parse_icon(path: &str) -> [u8; 256] {
    let text = std::fs::read_to_string(path).unwrap();
    let rows: Vec<&str> = text
        .lines()
        .map(|l| l.trim_end())
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .collect();
    assert!(
        rows.len() == 32,
        "{}: expected 32 rows, got {}",
        path,
        rows.len()
    );
    let mut out = [0u8; 256];
    for (y, row) in rows.iter().enumerate() {
        assert!(
            row.chars().count() == 32,
            "{}: row {} must be 32 cells",
            path,
            y
        );
        for (x, c) in row.chars().enumerate() {
            let v: u8 = match c {
                '.' => 0,
                '-' => 1,
                '+' => 2,
                '#' => 3,
                _ => panic!("{}: row {}: bad cell {:?}", path, y, c),
            };
            out[y * 8 + x / 4] |= v << (6 - 2 * (x % 4));
        }
    }
    out
}

fn generate_glyph_tables() -> Vec<String> {
    use std::fmt::Write;
    let mut sources = Vec::new();
    let mut o = String::new();
    writeln!(
        o,
        "// @generated by build.rs from glyphs/icons32 -- do not edit."
    )
    .unwrap();

    // --- Icons32 (2 bits per pixel)
    let icon_files = sorted_txt_files("glyphs/icons32");
    writeln!(o, "pub const ICON32_COUNT: usize = {};", icon_files.len()).unwrap();
    writeln!(
        o,
        "pub static ICON32_NAMES: [&str; {}] = [",
        icon_files.len()
    )
    .unwrap();
    for f in &icon_files {
        let stem = std::path::Path::new(f)
            .file_stem()
            .unwrap()
            .to_string_lossy()
            .into_owned();
        let name = stem
            .split_once('_')
            .map(|(_, suffix)| suffix)
            .unwrap_or(&stem)
            .to_string();
        writeln!(o, "    {:?},", name).unwrap();
    }
    writeln!(o, "];").unwrap();
    writeln!(
        o,
        "pub static ICON32_DATA: [[u8; 256]; {}] = [",
        icon_files.len()
    )
    .unwrap();
    for f in &icon_files {
        let d = parse_icon(f);
        write!(o, "    [").unwrap();
        for b in d.iter() {
            write!(o, "{},", b).unwrap();
        }
        writeln!(o, "],").unwrap();
        sources.push(f.clone());
    }
    writeln!(o, "];").unwrap();

    let out_dir = std::env::var("OUT_DIR").unwrap();
    std::fs::write(format!("{}/glyph_tables.rs", out_dir), o).unwrap();
    sources
}
