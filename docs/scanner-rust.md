# Rust scanner and TypeScript fallback

## Status

Windows 10/11 x64 now uses the bundled Rust scanner by default. TypeScript
remains the fallback and the explicit override. The application layer is still
TypeScript: CLI, Ink terminal UI, application state, categories, classification,
recommendations, JSON reporting, and plain-text reporting.

The bundled executable is:

```text
bin/rust/fix-storage-scanner-rust.exe
bin/rust/manifest.json
```

Normal installation does not require a Rust toolchain and does not download a
binary at runtime.

## Selection policy

| Situation | Engine |
| --- | --- |
| Windows x64, bundled executable present, no override | Rust |
| Windows x64, bundled executable missing | TypeScript, `rust-unavailable` fallback notice |
| Windows x64, `--scanner typescript` | TypeScript, selected manually |
| Windows x64, `--scanner rust` | Rust if available; otherwise one TypeScript fallback |
| Linux or macOS | TypeScript |
| macOS/Linux with explicit `--scanner rust` | Rejected; Rust is Windows x64 only |
| `--demo` | TypeScript demo data; explicit Rust is rejected |

There is no file-count threshold and no automatic engine switching based on
workload size.

Supported forms:

```powershell
fix-storage                       # auto: Rust-first on Windows x64
fix-storage --scanner auto
fix-storage --scanner typescript
fix-storage --scanner rust
fix-storage --scanner rust --scanner-rust-path C:\diagnostic\scanner.exe
```

`FIX_STORAGE_RUST_SCANNER` remains a diagnostic environment override.

## Rust-first execution path

1. Resolve the scanner plan with `resolveScannerPlan`.
2. Use the explicit path, environment override, or bundled executable.
3. Start `startRustScan`, which converts NDJSON batches into the existing
   `ScanSnapshot` contract.
4. If Rust completes validly, return its snapshot.
5. If Rust fails, classify the failure and start one fresh TypeScript scan.
6. Never merge Rust and TypeScript entries, bytes, errors, or categories.

## Fallback state machine

| Case | Behavior | Metadata reason |
| --- | --- | --- |
| A. Rust executable unavailable | Select TypeScript before starting Rust | `rust-unavailable` |
| B. Rust fails before `scan_started` | Start fresh TypeScript | `rust-start-failed` |
| C. Rust fails after partial batches | Discard Rust snapshot, reset UI, start fresh TypeScript | `rust-partial-failure` |
| D. Malformed/incompatible protocol | Reject Rust result, start fresh TypeScript | `rust-protocol-error` |
| E. Valid completed Rust result | Use Rust result | no fallback |
| F. User cancels | Keep cancellation and partial results; never start fallback | no fallback |
| G. TypeScript fallback fails | Report both Rust and TypeScript errors; phase stays `failed` | combined error |

Fallback is guarded by a single boolean and can happen at most once per scan.
There is no retry loop.

A fallback reset clears Rust entries, sizes, blocked paths, and measured bytes.
The previous volume information is retained only to keep the normal scanning
state readable. The reset is emitted before TypeScript starts.

## Snapshot consistency

Both engines produce the existing `ScanSnapshot` contract:

- `scanning`, `completed`, `cancelled`, or `failed`
- measured bytes and category sizes
- bounded display items
- directory aggregates
- unmeasured bytes
- blocked/unreadable paths
- volume capacity, used, and available bytes
- layout hidden-category overrides for dot-prefixed children

No partial Rust snapshot is merged with TypeScript. Rust failures do not become
successful scans. Cancellation is not converted into a fallback.

Hidden dot-folder classification now matches the existing `Layout.Root.hidden`
behavior. A home-directory comparison produced Rust 59.029 GB Developer /
217.523 GB Documents and TypeScript 59.030 GB Developer / 217.552 GB Documents,
with measured totals of 276.552 GB and 276.582 GB respectively. A full `C:`
comparison after the fix produced Rust 72.89 GB Developer / 24.32 GB Documents
and TypeScript 72.88 GB / 24.31 GB. The remaining full-volume measured-total and
blocked-path differences are listed as an accounting blocker.

## UI and CLI metadata

The terminal UI prefixes the status line with the active engine:

- `Rust scanner — Windows x64`
- `TypeScript scanner — fallback active`
- `TypeScript scanner — selected manually`
- `TypeScript scanner — platform fallback`
- `TypeScript scanner — demo`

Fallback reasons appear in the existing note line. JSON reports add:

```json
{
  "scanner": {
    "requested": "auto",
    "engine": "rust",
    "executable": "C:\\...\\bin\\rust\\fix-storage-scanner-rust.exe",
    "bundled": true,
    "fallback": null,
    "notice": null,
    "error": null
  }
}
```

Plain-text reports include a `Scanner:` line. A failed fallback exits with code
1 while still printing partial diagnostic output.

## Tests

- TypeScript suite: **82 passed, 0 failed** across 9 files.
- Rust suite: **10 passed, 0 failed**.
- Read-only check: passed for **77 source and compiled files**.
- Rust formatting: `cargo fmt -- --check` passed.

Fallback tests use fake executable processes and cover:

- Rust default on supported Windows x64.
- TypeScript fallback when the executable is missing.
- Invalid Rust binary.
- Failure before `scan_started`.
- Crash after partial entries.
- Malformed NDJSON.
- Invalid schema version.
- Cancellation without fallback.
- Fallback exactly once.
- No Rust entries after fallback.
- Both engines failing with both errors reported.
- Explicit TypeScript selection.
- Explicit Rust selection.
- JSON/plain engine and fallback metadata.

Application smoke checks also verify the bundled Rust executable is selected by
`auto` and that JSON/plain reporting remains intact.

## Performance evidence

Randomized order, ten repetitions. Values are median / p95 / variance in ms / ms /
ms².

### 10,000-entry flat directory

| Implementation | Median | p95 | Variance |
| --- | ---: | ---: | ---: |
| TypeScript c1 | 4,227.47 | 4,691.62 | 126,496.65 |
| TypeScript c6 | 4,108.83 | 4,193.58 | 266,543.92 |
| Rust standalone report | 297.56 | 331.46 | 508.65 |
| Rust through adapter | 160.17 | 183.31 | 309.56 |

The adapter was about **25.7x** faster than TypeScript c6.

### 100,000 files in 100 directories

This produces about 100 directory aggregate entries.

| Implementation | Median | p95 | Variance |
| --- | ---: | ---: | ---: |
| TypeScript c1 | 11,075.70 | 11,797.36 | 1,035,301.00 |
| TypeScript c6 | 8,801.51 | 10,164.55 | 1,971,399.42 |
| Rust standalone report | 96.09 | 107.62 | 175.52 |
| Rust through adapter | 112.83 | 168.64 | 638.92 |

Rust standalone was about **91.6x** faster and the adapter about **78.0x**
faster than TypeScript c6.

### Native enumeration

Complete recursive traversal of 10,000 files in 10 directories, randomized
method order, ten repetitions:

| Method | Median | p95 | Equivalent totals |
| --- | ---: | ---: | --- |
| `read_dir` + metadata | 406.72 ms | 482.45 ms | yes |
| `FindFirstFileExW` with large fetch | 8.84 ms | 11.47 ms | yes |
| `read_dir` names only | 4.26 ms | 7.14 ms | counts only |

Native enumeration remains the scanner's implementation.

### Memory

| Corpus | Mode | Parent peak RSS | Sampled combined peak | Rust peak RSS |
| --- | --- | ---: | ---: | ---: |
| 10,000 flat | legacy adapter + snapshot | 219.3 MB | 198.7 MB | 7.5 MB |
| 10,000 flat | canonical accumulator | 205.0 MB | 200.4 MB | 7.5 MB |
| 100,000 flat | legacy adapter + snapshot | 274.4 MB | 275.2 MB | 32.0 MB |
| 100,000 flat | canonical accumulator | 253.7 MB | 267.5 MB | 32.0 MB |

Canonical accumulation reduced 100,000-entry parent peak RSS by about **20.7 MB
(7.5%)**. Combined peak sampling is at ~50 ms and can undercount.

## Node.js and application validation

Default CLI scans of `C:` completed through the bundled Rust executable with:

| Node.js | Phase | Engine | Bundled | Measured | Blocked paths |
| --- | --- | --- | --- | ---: | ---: |
| 22.23.5 | completed | rust | yes | 417.37 GB | 759 |
| 24.14.0 | completed | rust | yes | 417.63 GB | 759 |
| 26.13.1 | completed | rust | yes | 417.63 GB | 759 |

Node 22 and Node 26 demo JSON runs also completed through TypeScript, as
expected. The Ink interactive UI was compiled and the existing demo-state tests
passed; a full interactive Rust session on a small disposable volume was not
available on this host.

A real CLI fallback was exercised with a non-PE file supplied through
`--scanner rust --scanner-rust-path`, scanning all of `C:`. The Rust child failed
with `spawn UNKNOWN` before `scan_started`; the application ran one fresh
TypeScript scan, exited 0, reported `engine: "typescript"`, reason
`rust-start-failed`, phase `completed`, 389.28 GB measured, and 187 blocked
paths. That run took 318.73 seconds, showing that a fallback to the slower
TypeScript scanner is safe but expensive on a full system volume.

Three timed Rust scans of all of `C:` took **282.95**, **284.18**, and **146.74
seconds**. The latest run followed the hidden-category fix and completed with
417.73 GB measured and 759 blocked paths. The TypeScript fallback took 318.73
seconds and measured 389.28 GB with 187 blocked paths. The full-volume advantage
therefore ranged from about **1.12x to 2.17x**, far below and much noisier than
the synthetic 25-78x corpus results. One earlier Rust child consumed about 252
CPU seconds over 283 seconds of wall clock time; the runs were not isolated from
other build/benchmark activity.

After the hidden-dot-folder protocol fix, full-volume category classification
matched: Rust 72.89 GB Developer / 24.32 GB Documents versus TypeScript 72.88
GB / 24.31 GB. Non-system categories are now aligned. The remaining measured
total difference (417.73 vs 389.28 GB) and blocked-path difference (759 vs 187)
are permission/accounting differences and remain a reconciliation blocker.
Deep-tree worker scheduling is also still a performance optimization target.

## Binary distribution

Bundled GNU-target release:

- Path: `bin/rust/fix-storage-scanner-rust.exe`
- Manifest: `bin/rust/manifest.json`
- Size: **677,298 bytes**
- SHA-256: `8AF27B5E4CBFEE9CD3D418CADE734708DAEB88B4176A9203374B8D6A8FB86C8F`
- Architecture: `coff-x86-64`
- Version: `0.1.0`
- Startup (`--version`, 20 runs including PowerShell launch overhead): median
  **22.59 ms**, p95 **29.58 ms**
- Imports: `bcryptprimitives.dll`, `KERNEL32.dll`, `msvcrt.dll`, `ntdll.dll`,
  `PSAPI.DLL`, `api-ms-win-core-synch-l1-2-0.dll`
- No MinGW-specific runtime DLL reported

`pnpm run verify:rust` checks the PE architecture, `--version` output, size, and
SHA-256 against the manifest. `prepack` runs that verification, so a package
cannot be built without a valid bundled executable.

CI has GNU and MSVC Windows Rust matrix jobs. The release workflow rebuilds the
GNU executable, updates the bundled binary and manifest, verifies them, and then
packs the release tarball. No binary is downloaded at runtime and no release was
published during this phase.

The MSVC artifact is built in CI but is not the bundled executable. Clean
Windows 10/11 VM execution and MSVC runtime behavior remain unvalidated.

## Packaging

`pnpm pack --dry-run --ignore-scripts`:

- 47 files
- Tarball: about **1.15 MB**
- Unpacked: about **1.83 MB**
- Bundled executable and manifest included under `bin/rust/`
- `scanner-rust/`, `bench/`, `tools/`, `test/`, and `scripts/` excluded
- Compiled `dist/core` scanner modules included
- Documentation included

`prepack` runs TypeScript build and `verify:rust`, so a release tarball cannot be
created with a missing or mismatched bundled scanner.

## Windows compatibility

Previously validated:

- Unicode names and extended-length paths.
- Junction, directory symlink, and file symlink exclusion.
- ACL-denied directory reporting and metadata-only ACL-denied file handling.
- Concurrent creation/deletion during a scan.
- Cooperative cancellation and abrupt process termination.
- Volume boundaries and nested roots in Rust tests.

Still unvalidated:

- Clean Windows 10 x64 and Windows 11 x64 machines.
- Real volume mount points and disconnected volumes.
- Uncommon reparse tags beyond junctions and symlinks.
- Antivirus/EDR blocking behavior for the bundled executable.

## Security

- Scans remain strictly read-only.
- No deletion, recycling, move, rename, create, truncate, permission, attribute,
  registry, or Recycle Bin operations in scanner runtime paths.
- No file-content reads or hashing by either scanner.
- Reparse entries are reported, not followed.
- The adapter uses `shell: false`.
- The Rust child receives only the versioned NDJSON request and cancellation
  messages.
- ACL testing is confined to disposable temp fixtures and restored before cleanup.

## Remaining blockers

1. Clean Windows 10/11 VM validation of the bundled GNU executable.
2. MSVC bundled-binary decision and runtime validation.
3. Full interactive Rust UI session on a disposable volume.
4. Real volume mount points, disconnected volumes, and uncommon reparse tags.
5. Ten-repetition 100,000-entry flat distribution and 500,000-entry memory run.
6. Fallback after partial Rust batches on a real filesystem (unit-tested with
   fake processes, not a real crash mid-volume).
7. Deep-tree worker scheduling: full-volume Rust time ranged from 146.74 to
   284.18 seconds, so the advantage over TypeScript is not stable. Nested
   subtrees are not queued globally.
8. Full-volume accounting reconciliation: after hidden-category parity, Rust
   measured 417.73 GB versus 389.28 GB for the TypeScript fallback, with 759
   versus 187 blocked paths. Non-system categories match; the permission/path
   accounting difference is not yet explained.
9. Antivirus/EDR and enterprise application-control behavior.
10. No commit, push, tag, or publish without explicit approval.
