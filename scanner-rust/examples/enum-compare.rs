use std::io;
use std::path::{Path, PathBuf};
use std::time::Instant;

use fix_storage_scanner_rust::windows::enumeration::{entry_path, read_dir, symlink_metadata};
use fix_storage_scanner_rust::windows::native::read_entries;
use fix_storage_scanner_rust::windows::reparse::is_reparse;

#[derive(Default, Clone, PartialEq, Eq)]
struct Summary {
    files: u64,
    directories: u64,
    reparse: u64,
    bytes: u64,
}

fn walk_std(path: &Path, summary: &mut Summary) -> io::Result<()> {
    for entry in read_dir(path)? {
        let entry = entry?;
        let child = entry_path(&entry);
        let metadata = symlink_metadata(&child)?;
        if is_reparse(&metadata) {
            summary.reparse += 1;
        } else if metadata.is_dir() {
            summary.directories += 1;
            walk_std(&child, summary)?;
        } else {
            summary.files += 1;
            summary.bytes = summary.bytes.saturating_add(metadata.len());
        }
    }
    Ok(())
}

fn walk_native(path: &Path, summary: &mut Summary) -> io::Result<()> {
    for entry in read_entries(path)? {
        if entry.is_reparse {
            summary.reparse += 1;
        } else if entry.is_dir {
            summary.directories += 1;
            walk_native(&entry.path, summary)?;
        } else {
            summary.files += 1;
            summary.bytes = summary.bytes.saturating_add(entry.logical_bytes);
        }
    }
    Ok(())
}

fn walk_names(path: &Path, summary: &mut Summary) -> io::Result<()> {
    for entry in read_dir(path)? {
        let entry = entry?;
        let file_type = entry.file_type()?;
        if file_type.is_symlink() {
            summary.reparse += 1;
        } else if file_type.is_dir() {
            summary.directories += 1;
            walk_names(&entry_path(&entry), summary)?;
        } else {
            summary.files += 1;
        }
    }
    Ok(())
}

fn percentile(values: &[f64], p: f64) -> f64 {
    let mut sorted = values.to_vec();
    sorted.sort_by(|left, right| left.partial_cmp(right).unwrap());
    sorted[((sorted.len() - 1) as f64 * p).floor() as usize]
}

fn variance(values: &[f64]) -> f64 {
    let mean = values.iter().sum::<f64>() / values.len() as f64;
    values
        .iter()
        .map(|value| (value - mean).powi(2))
        .sum::<f64>()
        / values.len() as f64
}

fn shuffled(values: &mut [usize]) {
    let mut state = 0x9e37_79b9_u64;
    for index in (1..values.len()).rev() {
        state = state
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1);
        let swap = (state as usize) % (index + 1);
        values.swap(index, swap);
    }
}

fn main() {
    let mut args = std::env::args().skip(1);
    let path = PathBuf::from(args.next().expect("usage: enum-compare <directory> [reps]"));
    let reps: usize = args
        .next()
        .and_then(|value| value.parse().ok())
        .unwrap_or(10);
    if !path.is_dir() {
        eprintln!("not a directory: {}", path.display());
        std::process::exit(2);
    }

    let methods: [(&str, fn(&Path, &mut Summary) -> io::Result<()>); 3] = [
        ("read_dir+metadata", walk_std),
        ("FindFirstFileExW", walk_native),
        ("read_dir names only", walk_names),
    ];
    let mut times: [Vec<f64>; 3] = [
        Vec::with_capacity(reps),
        Vec::with_capacity(reps),
        Vec::with_capacity(reps),
    ];
    let mut summaries: [Summary; 3] = [Summary::default(), Summary::default(), Summary::default()];
    let mut order = [0usize, 1, 2];
    for _ in 0..reps {
        shuffled(&mut order);
        for &index in &order {
            let started = Instant::now();
            let mut summary = Summary::default();
            if let Err(error) = (methods[index].1)(&path, &mut summary) {
                eprintln!("{} failed: {error}", methods[index].0);
                std::process::exit(1);
            }
            times[index].push(started.elapsed().as_secs_f64() * 1000.0);
            summaries[index] = summary;
        }
    }

    let results: Vec<serde_json::Value> = methods
        .iter()
        .enumerate()
        .map(|(index, (name, _))| {
            serde_json::json!({
                "method": name,
                "reps": reps,
                "medianMs": percentile(&times[index], 0.5),
                "p95Ms": percentile(&times[index], 0.95),
                "varianceMs2": variance(&times[index]),
                "samplesMs": times[index],
                "summary": {
                    "files": summaries[index].files,
                    "directories": summaries[index].directories,
                    "reparse": summaries[index].reparse,
                    "bytes": summaries[index].bytes,
                }
            })
        })
        .collect();
    let equivalent = summaries[0] == summaries[1];
    println!(
        "{}",
        serde_json::json!({
            "path": path,
            "reps": reps,
            "randomizedOrder": true,
            "equivalent": equivalent,
            "results": results,
        })
    );
}
