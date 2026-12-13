use ldlt_brix_desktop::{app_checkers_begin, app_checkers_move, app_checkers_state_digest};
use std::io::{self, BufRead};

fn parse_move(line: &str) -> Result<(i32, i32, i32, i32), String> {
    let mut parts = line.split(',');
    let next_i32 = |parts: &mut core::str::Split<'_, char>| -> Result<i32, String> {
        let s = parts
            .next()
            .ok_or_else(|| format!("expected 4 comma-separated integers in '{line}'"))?;
        s.trim()
            .parse::<i32>()
            .map_err(|e| format!("invalid integer '{s}' in '{line}': {e}"))
    };
    let fr = next_i32(&mut parts)?;
    let fc = next_i32(&mut parts)?;
    let tr = next_i32(&mut parts)?;
    let tc = next_i32(&mut parts)?;
    if parts.next().is_some() {
        return Err(format!("too many fields in '{line}'"));
    }
    Ok((fr, fc, tr, tc))
}

fn main() {
    let rc = app_checkers_begin();
    if rc != 0 {
        eprintln!("app_checkers_begin failed with {rc}");
        std::process::exit(1);
    }

    let args: Vec<String> = std::env::args().skip(1).collect();
    let lines: Vec<String> = if !args.is_empty() {
        args
    } else {
        io::stdin().lock().lines().map_while(Result::ok).collect()
    };

    for raw in lines {
        let trimmed = raw.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let (fr, fc, tr, tc) = match parse_move(trimmed) {
            Ok(m) => m,
            Err(e) => {
                eprintln!("{e}");
                std::process::exit(1);
            }
        };
        if app_checkers_move(fr, fc, tr, tc) != 0 {
            eprintln!("illegal move: {fr},{fc},{tr},{tc}");
            std::process::exit(1);
        }
        println!("step_digest:{:016x}", app_checkers_state_digest());
    }

    println!("final_digest:{:016x}", app_checkers_state_digest());
}
