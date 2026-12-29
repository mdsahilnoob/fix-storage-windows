use std::collections::HashSet;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::mpsc;

static MAX_QUEUE_DEPTH: AtomicUsize = AtomicUsize::new(0);
static MAX_ACTIVE_WORKERS: AtomicUsize = AtomicUsize::new(0);
static ACTIVE_WORKERS: AtomicUsize = AtomicUsize::new(0);
static WORKER_LIMIT: AtomicUsize = AtomicUsize::new(0);

pub fn reset_worker_metrics() {
    MAX_QUEUE_DEPTH.store(0, Ordering::Relaxed);
    MAX_ACTIVE_WORKERS.store(0, Ordering::Relaxed);
    ACTIVE_WORKERS.store(0, Ordering::Relaxed);
    WORKER_LIMIT.store(0, Ordering::Relaxed);
}

/// (maximum directories submitted to one worker batch, maximum concurrently
/// active workers, configured worker limit) for the most recent scan.
pub fn worker_metrics() -> (usize, usize, usize) {
    (
        MAX_QUEUE_DEPTH.load(Ordering::Relaxed),
        MAX_ACTIVE_WORKERS.load(Ordering::Relaxed),
        WORKER_LIMIT.load(Ordering::Relaxed),
    )
}

use crate::errors::io_issue;
use crate::protocol::{ScanIssue, ScanRequest};
use crate::windows::native::read_entries;
use crate::windows::paths::normalize_path;

pub struct DirMeasurement {
    pub bytes: u64,
    pub errors: Vec<ScanIssue>,
}

pub struct Traversal<'a> {
    pub root_keys: HashSet<String>,
    skip_keys: HashSet<String>,
    foreign_keys: HashSet<String>,
    cancel: &'a AtomicBool,
}

impl<'a> Traversal<'a> {
    pub fn new(request: &ScanRequest, cancel: &'a AtomicBool) -> Self {
        Self {
            root_keys: request
                .roots
                .iter()
                .map(|root| normalize_path(Path::new(&root.path)))
                .collect(),
            skip_keys: request
                .skip_paths
                .iter()
                .map(|path| normalize_path(Path::new(path)))
                .collect(),
            foreign_keys: request
                .foreign_paths
                .iter()
                .map(|path| normalize_path(Path::new(path)))
                .collect(),
            cancel,
        }
    }

    pub fn cancelled(&self) -> bool {
        self.cancel.load(Ordering::Relaxed)
    }

    pub fn should_skip(&self, path: &Path) -> bool {
        let key = normalize_path(path);
        self.root_keys.contains(&key)
            || self.skip_keys.contains(&key)
            || self.foreign_keys.contains(&key)
    }

    pub fn is_foreign_root(&self, path: &Path) -> bool {
        self.foreign_keys.contains(&normalize_path(path))
    }

    pub fn measure_dir(&self, path: &Path) -> DirMeasurement {
        let mut result = DirMeasurement {
            bytes: 0,
            errors: Vec::new(),
        };
        if self.cancelled() {
            return result;
        }
        let entries = match read_entries(path) {
            Ok(entries) => entries,
            Err(error) => {
                result.errors.push(io_issue(path, &error));
                return result;
            }
        };
        for entry in entries {
            if self.cancelled() {
                break;
            }
            if self.should_skip(&entry.path) {
                continue;
            }
            if entry.is_dir {
                let nested = self.measure_dir(&entry.path);
                result.bytes = result.bytes.saturating_add(nested.bytes);
                result.errors.extend(nested.errors);
            } else {
                result.bytes = result.bytes.saturating_add(entry.logical_bytes);
            }
        }
        result
    }

    /// Measure direct child directories with a bounded worker pool and invoke
    /// `on_result` on the calling thread as each directory finishes. Streaming
    /// completed directories keeps the scan responsive while workers never
    /// share mutable state.
    pub fn measure_dirs_streaming<F>(
        &self,
        paths: &[PathBuf],
        threads: usize,
        mut on_result: F,
    ) -> io::Result<()>
    where
        F: FnMut(usize, DirMeasurement) -> io::Result<()>,
    {
        if paths.is_empty() {
            return Ok(());
        }
        let workers = threads.clamp(1, paths.len());
        MAX_QUEUE_DEPTH.fetch_max(paths.len(), Ordering::Relaxed);
        WORKER_LIMIT.fetch_max(workers, Ordering::Relaxed);
        if workers == 1 {
            MAX_ACTIVE_WORKERS.fetch_max(1, Ordering::Relaxed);
            for (index, path) in paths.iter().enumerate() {
                if self.cancelled() {
                    break;
                }
                let measured = self.measure_dir(path);
                on_result(index, measured)?;
            }
            return Ok(());
        }
        let next = AtomicUsize::new(0);
        let (tx, rx) = mpsc::channel::<(usize, DirMeasurement)>();
        std::thread::scope(|scope| -> io::Result<()> {
            for _ in 0..workers {
                let tx = tx.clone();
                let next = &next;
                scope.spawn(move || loop {
                    let index = next.fetch_add(1, Ordering::Relaxed);
                    if index >= paths.len() || self.cancelled() {
                        break;
                    }
                    let active = ACTIVE_WORKERS.fetch_add(1, Ordering::Relaxed).saturating_add(1);
                    MAX_ACTIVE_WORKERS.fetch_max(active, Ordering::Relaxed);
                    let measured = self.measure_dir(&paths[index]);
                    ACTIVE_WORKERS.fetch_sub(1, Ordering::Relaxed);
                    if tx.send((index, measured)).is_err() {
                        break;
                    }
                });
            }
            drop(tx);
            let mut first_error: Option<io::Error> = None;
            for (index, measured) in rx {
                if first_error.is_some() {
                    continue;
                }
                if let Err(error) = on_result(index, measured) {
                    first_error = Some(error);
                }
            }
            match first_error {
                Some(error) => Err(error),
                None => Ok(()),
            }
        })
    }
}
