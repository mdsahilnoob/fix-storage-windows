# Rust scanner prototype

## Status

This is a read-only Windows x64 prototype. TypeScript remains the production
scanner and the default. Rust requires explicit development selection and an
absolute executable path:

```powershell
fix-storage --scanner rust --scanner-rust-path C:\path\to\fix-storage-scanner-rust.exe
```

There is no automatic file-count threshold or engine switching. Linux and macOS
continue to use TypeScript. The Rust path is not part of the published npm
package and is not production-enabled.

Phase 10 added canonical entry accumulation, runtime/worker metrics, randomized
benchmarks, real ACL/reparse/concurrency checks, a native-enumeration comparison,
and binary/package validation. Remaining gaps are listed at the end.

## Build environment

- Windows 11 x64, build 26300
- Intel Core i7-1255U, 10 cores / 12 logical processors
- SAMSUNG MZVL2512HCJQ-00BL2 NVMe SSD
- Rust `1.100.1`, GNU Windows target `x86_64-pc-windows-gnu`
- Rust toolchain installed in a temporary toolchain directory, not in the repo
- Visual Studio 2022 Community is installed, but its C++/MSVC build tools are not
- The test process is not elevated

Build and test commands:

```powershell
cargo build --release
cargo test
cargo fmt -- --check
```

The local binary is `scanner-rust/target/release/fix-storage-scanner-rust.exe`.
`scanner-rust/target/` is ignored by Git.

## Architecture

- `src/main.rs`: standalone CLI, NDJSON protocol, cancellation reader, version.
- `src/protocol.rs`: versioned request/result types, bounded event writer.
- `src/scanner.rs`: scan state, phases, summaries, event batches.
- `src/traversal.rs`: recursive directory aggregation, boundary filtering,
  bounded workers, queue/worker metrics.
- `src/metadata.rs`: logical size and file/directory/reparse classification.
- `src/errors.rs`: permission/I/O issue construction.
- `src/windows/enumeration.rs`: read-only standard-library wrappers and extended
  paths.
- `src/windows/native.rs`: `FindFirstFileExW` / `FindNextFileW` enumeration with
  `FIND_FIRST_EX_LARGE_FETCH`, attributes, sizes, and reparse detection.
- `src/windows/reparse.rs`: reparse attribute and reparse file-type detection.
- `src/windows/paths.rs`: normalized/comparison paths and long-path conversion.
- `src/windows/volume.rs`: request volume validation.

The scanner uses native enumeration and bounded standard-library threads. It
does not use jwalk or Rayon. No filesystem mutation API is used.

Rust emits directory aggregates for nested directories, matching the existing
TypeScript `ScanSnapshot` contract. A flat directory with 10,000 files has
10,000 file entries; a tree with 100 child directories has about 100 directory
aggregate entries plus loose files.

## Protocol

Requests are one JSON line on stdin:

```json
{
  "type": "scan_request",
  "schemaVersion": "1.0",
  "requestId": "request-1",
  "roots": [{ "path": "C:\\corpus", "category": "documents" }],
  "skipPaths": [],
  "foreignPaths": [],
  "volume": {
    "id": "volume-id",
    "mount": "C:\\",
    "totalBytes": 510000000000,
    "usedBytes": 469000000000,
    "availableBytes": 40500000000
  },
  "options": { "batchSize": 200, "threads": 6, "collectEntries": true }
}
```

Cancellation is a second line:

```json
{ "type": "cancel", "schemaVersion": "1.0", "requestId": "request-1" }
```

Events are newline-delimited JSON on stdout: `scan_started`, `progress`,
`entries_batch`, `scan_warning`, `scan_error`, `scan_completed`,
`scan_cancelled`, and `scan_failed`. Entries are emitted in bounded batches.
`collectEntries: false` keeps the full Rust entry list out of memory; report mode
retains entries because the normalized report requires them.

The terminal event includes runtime metrics: peak RSS, user/system CPU, maximum
directories submitted to one worker batch, maximum concurrently active workers,
and the configured worker limit.

The scanner exits with code `3` if cancellation does not finish within five
seconds. An abruptly terminated process is treated by the caller as an uncertain
failed scan, never as success.

`--report` is a standalone reporting mode used for differential testing and
benchmarks. `--version` prints the package version.

## Tests and parity

- TypeScript suite: **62 passed, 0 failed** across 8 files.
- Rust suite: **9 passed, 0 failed**.
- `npm run check:readonly`: passed for **75 source and compiled files**.
- Rust formatting: `cargo fmt -- --check` passed.

The Rust tests cover traversal and directory aggregation, logical file sizes and
zero-byte omission, nested-root precedence, skip/foreign boundaries,
cancellation and unmeasured separation, missing-root errors, Unicode paths,
long paths with extended I/O, bounded batches and protocol terminal events, and
junction/reparse classification without traversal.

Differential comparison passed on the project source corpus, a Unicode fixture,
a junction fixture, and a missing-root fixture. The randomized benchmark also
checks normalized entries, measured bytes, and measured category bytes against
TypeScript; the adapter and standalone Rust report matched for the tested
10,000-entry flat corpus.

`system` category bytes include filesystem-wide unmeasured space. Sequential
scans can see different free-space values, so the parity check compares measured
categories and entries exactly and exposes the system delta separately.

## Performance

Randomized implementation order, ten repetitions per shape. Values are median /
p95 / variance in ms / ms / ms². Rust standalone includes process startup and a
complete normalized report; the adapter includes process startup and NDJSON
streaming.

### Small and directory-heavy shapes

| Shape | Files | Entries | TS c1 | TS c6 | Rust standalone | Rust adapter |
| --- | ---: | ---: | --- | --- | --- | --- |
| flat-1000 (one subdirectory) | 1,000 | ~1 | 61.34 / 83.20 / 477.36 | 54.35 / 77.67 / 166.50 | 15.40 / 20.20 / 8.84 | 38.19 / 48.60 / 47.68 |
| nested-20x20 | 400 | ~20 | 36.50 / 51.57 / 85.56 | 19.82 / 27.68 / 15.64 | 17.57 / 21.54 / 10.45 | 40.80 / 44.41 / 39.92 |
| mixed-10x50 | 500 | ~10 | 39.51 / 55.59 / 189.24 | 24.99 / 26.91 / 3.92 | 16.06 / 23.76 / 14.80 | 37.43 / 50.72 / 41.97 |
| large-100x100 | 10,000 | ~100 | 657.07 / 780.61 / 7,419.65 | 545.15 / 640.49 / 3,254.39 | 28.95 / 34.52 / 11.45 | 50.26 / 55.27 / 63.92 |

The adapter's extra process/stream overhead is visible on tiny workloads; Rust
standalone is faster than TypeScript on these shapes. On the 10,000-file
directory-heavy case the adapter was about **10.8x** faster than TypeScript c6.

### 10,000-entry flat directory

| Implementation | Median | p95 | Variance |
| --- | ---: | ---: | ---: |
| TypeScript c1 | 4,227.47 ms | 4,691.62 ms | 126,496.65 |
| TypeScript c6 | 4,108.83 ms | 4,193.58 ms | 266,543.92 |
| Rust standalone report | 297.56 ms | 331.46 ms | 508.65 |
| Rust through adapter | 160.17 ms | 183.31 ms | 309.56 |

The adapter was about **25.7x** faster than TypeScript c6 and the standalone
report about **13.8x** faster. The adapter is faster here because it streams
entries instead of producing the full pretty JSON report.

### 100,000 files in 100 directories

| Implementation | Median | p95 | Variance |
| --- | ---: | ---: | ---: |
| TypeScript c1 | 11,075.70 ms | 11,797.36 ms | 1,035,301.00 |
| TypeScript c6 | 8,801.51 ms | 10,164.55 ms | 1,971,399.42 |
| Rust standalone report | 96.09 ms | 107.62 ms | 175.52 |
| Rust through adapter | 112.83 ms | 168.64 ms | 638.92 |

Rust standalone was about **91.6x** faster and the adapter about **78.0x** faster
than TypeScript c6. This workload produces about 100 directory aggregate entries,
not 100,000 entries.

### Entry-heavy 100,000 result

A ten-repetition 100,000-entry flat distribution was not completed. Single
memory-benchmark observations on a 100,000-entry flat corpus were:

- Rust through canonical adapter: 835.15 ms.
- Retained legacy adapter plus snapshot conversion: 853.12 ms.
- Earlier 100,000-entry adapter measurement: 1,037.95 ms.
- Earlier TypeScript complete scan: 36.27 s, but that was an uncontrolled run
  and is not directly comparable.

The 10,000-entry distribution above and the 100,000-file traversal distribution
are the reliable performance evidence.

### Native enumeration comparison

Complete recursive traversal of 10,000 files in 10 directories, randomized
method order, ten repetitions:

| Method | Median | p95 | Variance | Equivalent summary |
| --- | ---: | ---: | ---: | --- |
| `read_dir` + per-entry metadata | 406.72 ms | 482.45 ms | 2,823.25 | yes |
| `FindFirstFileExW` with large fetch | 8.84 ms | 11.47 ms | 4.42 | yes |
| `read_dir` names only (no sizes) | 4.26 ms | 7.14 ms | 1.69 | files/directories only |

Native enumeration was about **46x** faster than complete standard-library
traversal while producing identical file, directory, reparse, and byte totals.
The names-only walker is an enumeration-only baseline; it does not provide
logical sizes.

This supersedes the earlier flat-directory API probe where native looked slower;
that probe did not retain equivalent structures or perform a complete traversal.
The native path should remain the scanner's enumeration implementation.

### Memory

Each mode ran in a fresh Bun process. Parent peak RSS is
`process.resourceUsage().maxRSS`; combined peak is sampled from the Bun process
and its Rust child every ~50 ms. The combined sampler is coarse and can miss a
short peak.

| Corpus | Mode | Retained entries | Parent peak RSS | Sampled combined peak | Rust peak RSS |
| --- | --- | ---: | ---: | ---: | ---: |
| 10,000 flat | legacy adapter + snapshot | 10,000 + 10,000 | 219,279,360 | 198,713,344 | 7,516,160 |
| 10,000 flat | canonical accumulator | 10,000 | 204,955,648 | 200,368,128 | 7,532,544 |
| 100,000 flat | legacy adapter + snapshot | 100,000 + 100,000 | 274,419,712 | 275,234,816 | 31,985,664 |
| 100,000 flat | canonical accumulator | 100,000 | 253,743,104 | 267,526,144 | 32,014,336 |

The canonical path removed the duplicate adapter-level entry list and reduced
100,000-entry parent peak RSS by about **20.7 MB (7.5%)**. An earlier run showed a
larger 34.4 MB difference, so the exact saving is workload/GC-sensitive. The
combined samples differ by about 7.7 MB because sampling is coarse.

IPC for 100,000 entries was about 26.76 MB, with a maximum buffered stdout line
of 115,241 characters. Maximum pending batches was 1. Complete accounting was
preserved; no entries were truncated.

A 100,000-file tree with 100 child directories reported:
`maxQueueDepth = 100`, `maxActiveWorkers = 6`, `workerLimit = 6`, Rust peak RSS
5,304,320 bytes, and one 100-entry adapter batch. A flat directory reports queue
depth 0 because no child directories are submitted to the worker pool.

A 500,000-entry run was not practical on this host: 16 GB RAM with about 2 GB
free, plus roughly 2 GB of NTFS cluster overhead for 500,000 tiny files. A
200,000-entry run was started but interrupted; it is not reported as measured.

## Windows compatibility

Tested in disposable temporary directories. The scanner remained read-only.

| Case | Result |
| --- | --- |
| Unicode names | Completed; entries preserved. |
| Extended-length path (>260 chars) | Completed with extended I/O; no path error. |
| Junction | Created; classified `reparse`; target not traversed twice. |
| Directory symlink | Created; classified `reparse`; not traversed. |
| File symlink | Created; classified `reparse`; target not traversed. |
| ACL-denied directory | `scan_error` reported; scan completed with the directory blocked. |
| ACL-denied file | Metadata still listed because Windows exposes it from the parent directory enumeration; read-data denial does not block metadata-only scanning. |
| Concurrent changes | 200 files created and 100 removed during a scan; completed without crash or negative totals. |
| Cancellation | Adapter observed 200 entries, resolved `cancelled`; request-to-terminal latency about 5.0 ms in the final run (6.98 ms in an earlier run). |
| Abrupt termination | Rejected as `exited before a valid terminal event`, about 64.3 ms in the final run (72.7 ms earlier). |
| Actual volume mount point | Not tested; requires administrator elevation and a disposable volume. |
| Disconnected volume | Not tested; same elevation/volume limitation. |
| Uncommon reparse tags | Not tested beyond junction and symlinks. |
| Clean Windows VM | Not tested. |

## Binary distribution

Current GNU-target release binary:

- Size: **673,769 bytes**
- SHA-256: `6DFBD59CDD561B719393518794C11018768472DA0F7A1A93E2D151631F6037A5`
- Architecture: `coff-x86-64`
- Startup (`--version`, including PowerShell process launch overhead, 20 runs):
  median **18.28 ms**, p95 **35.03 ms**
- Observable DLL imports: `bcryptprimitives.dll`, `KERNEL32.dll`,
  `msvcrt.dll`, `ntdll.dll`, `PSAPI.DLL`,
  `api-ms-win-core-synch-l1-2-0.dll`
- No MinGW-specific runtime DLL reported by `llvm-objdump`

The binary has not been executed on a clean Windows installation without a
developer toolchain. The local environment has MinGW but no working MSVC C++
build tools, so only the GNU target was built locally.

CI contains a Windows matrix for `x86_64-pc-windows-gnu` and
`x86_64-pc-windows-msvc`; each job runs Rust tests, builds the release binary,
prints SHA-256, and uploads its own artifact. The workflow has not been executed
because no commit/push was authorized. No release is published.

## Packaging

`npm pack --dry-run --ignore-scripts`:

- 44 files
- Tarball: about 854 KB
- Unpacked: about 1.14 MB
- `scanner-rust/`, `bench/`, `tools/`, `test/`, and `scripts/` excluded
- `dist/core/rust-scan.js`, `dist/core/rust-scanner.js`, and
  `dist/core/scanner-selection.js` included
- `docs/scanner-rust.md` included

The Rust executable is a CI artifact, not part of the npm package. Do not publish
a binary until clean-machine validation passes.

## Safety

- `npm run check:readonly` passed for 75 source and compiled files.
- No deletion, recycle, move, rename, create, truncate, permission, attribute,
  registry, or Recycle Bin APIs in scanner runtime paths.
- No shell execution in the Rust scanner.
- No content reads or hashing.
- Reparse entries are reported, not followed.
- Long-path calls use `\\?\` conversion.
- ACL denials were applied only to disposable temp fixtures and restored before
  cleanup.
- No cleanup mode was introduced.

## Integration status

- TypeScript owns CLI, UI, categories, classification, recommendations,
  reporting, and application state.
- Rust owns enumeration, metadata, traversal, logical-size aggregation, and scan
  statistics.
- `startRustScan` converts Rust results into the existing `ScanSnapshot`.
- The canonical accumulator builds one `items` structure used for progress,
  cancellation, failed partial state, and the final snapshot.
- Progress totals are incremental; batches no longer re-sum every retained item.
- Adapter can stream validated entries with `retainEntries: false`.
- Cancellation, failure, and abrupt termination are not treated as completed.
- Plain/JSON failed scans now exit with code 1 while still printing partial
  diagnostic output.
- Demo mode rejects Rust selection.
- Empty or missing scanner paths are rejected before scanning.

Application smoke checks passed for Rust plain/JSON reporting, failed process
handling, cancellation with partial state, and the TypeScript fallback. CLI demo
plain/JSON output passed. The full interactive Rust UI was not exercised because
the host has no small disposable volume; interactive navigation and
recommendations are covered by the TypeScript demo UI tests.

## Remaining gaps

1. No ten-repetition 100,000-entry flat distribution.
2. No 200,000- or 500,000-entry memory measurements.
3. Combined peak RSS is sampled at 50 ms and can undercount.
4. Queue metrics cover only directories submitted to one worker batch.
5. MSVC binary and clean Windows VM were not executed locally.
6. Real volume mount points, disconnected volumes, and uncommon reparse tags were
   not tested.
7. The full interactive terminal UI with Rust selected was not exercised.
8. Adapter startup overhead still makes it slower than standalone Rust on tiny
   workloads.
9. No 100,000-entry standalone full-report differential.
10. CI matrix has not run because no push was authorized.
