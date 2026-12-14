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
and TypeScript 72.88 GB / 24.31 GB. The System-root and home-level path
differentials are exact; a later separate full-volume run differed because the
scans were not simultaneous and app/cache data changed. A same-process all-root
differential remains a blocker.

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

- TypeScript suite: **85 passed, 0 failed** across 10 files.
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
- Duplicate protocol sequence/batch rejection without duplicated entries.
- Locked pagefile metadata fallback.
- Cancellation without fallback.
- Fallback exactly once.
- No Rust entries after fallback.
- Both engines failing with both errors reported.
- Explicit TypeScript selection.
- Explicit Rust selection.
- JSON/plain engine and fallback metadata.

Application smoke checks also verify the bundled Rust executable is selected by
`auto` and that JSON/plain reporting remains intact.

## Accounting reconciliation

The original full-volume difference was **28.45 GB** (Rust 417.73 GB,
TypeScript 389.28 GB). A normalized differential on the ten System roots found
`28,834,360,905` bytes of difference, entirely attributable to files whose
directory metadata Node could not read:

| Path | Difference | Cause |
| --- | ---: | --- |
| `C:\pagefile.sys` | 21,632,622,592 | Node `lstat` returns `EPERM`; native directory metadata is readable |
| `C:\hiberfil.sys` | 6,749,650,944 | Same |
| `C:\swapfile.sys` | 16,777,216 | Same |
| `C:\Windows\System32\winevt` | 413,503,488 | Locked event-log children |
| `C:\Windows\Logs\MeasuredBoot` | 14,068,747 | Locked boot-log children |
| `C:\Windows\System32\spp` | 7,737,918 | Locked child metadata |

Rust uses `FindFirstFileExW` directory metadata and measured these paths.
TypeScript previously used `lstat`, failed, and silently moved the bytes into
unmeasured System data. The fallback now performs a read-only `dir /a /-c`
metadata lookup for locked root/child files, caches one listing per parent
directory, rejects cmd metacharacters, and does not open or hash file contents.

After the fix, the System-root differential is exact:

- Rust: `76,514,308,861` bytes, 113 entries.
- TypeScript: `76,514,308,861` bytes, 113 entries.
- Rust-only: 0; TypeScript-only: 0; size mismatches: 0; category mismatches: 0;
  kind mismatches: 0.
- Rust reports 57 unreadable System directories; TypeScript suppresses System
  error entries, so its blocked list is 0 for this subset. This is error-reporting
  policy, not measured-byte disagreement.

A separate full TypeScript scan after the fix measured 410.94 GB; the Rust full
scan measured 417.73 GB. Those runs were not simultaneous and volatile app/cache
categories changed between them, so the remaining cross-run difference is not a
path-level System-root mismatch. A same-process all-root differential was
attempted but did not complete in a practical time; the complete System-root
differential and the home-directory differential are the authoritative
path-level checks.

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

### Controlled synthetic metrics

- 100 directories × 100 files (10,000 files, 100 directories, 640,000 logical
  bytes), six workers: 277 ms wall time including adapter/process startup,
  78.125 ms user + 31.25 ms system Rust CPU, 5,304,320 bytes Rust peak RSS,
  `maxQueueDepth = 100`, `maxActiveWorkers = 6`, 100 entries, one IPC batch.
  Approximate throughput: 36,000 files/s and 360 directories/s.
- 100,000 flat files, canonical adapter: 835 ms wall time and 100,000 entries,
  approximately 119,000 files/s. No directories were submitted to the worker
  queue, so queue depth was 0.
- These fixtures had zero scan errors; the full `C:` scans reported 759 Rust
  blocked paths versus 185-187 TypeScript blocked paths.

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
417.73 GB measured and 759 blocked paths. A full TypeScript scan after the
locked-file accounting fix took **619.15 seconds** and measured 410.94 GB with
185 blocked paths; an earlier pre-fix fallback took 318.73 seconds. The
full-volume advantage therefore ranged from about **1.12x to 2.17x**, far below
and much noisier than the synthetic 25-78x corpus results; the 619-second
TypeScript run also included additional locked-file metadata work and ran under
different system load. A cache-enabled full TypeScript rerun was stopped after
more than ten minutes without producing a result, so fallback timing remains
unverified.

A focused Rust scan of the ten System roots took **27.57 seconds**, used
23,810,048 bytes peak RSS, 2,093.75 ms user CPU, 23,906.25 ms system CPU,
reported `maxQueueDepth = 86`, and used six workers. A same-process accounting
run recorded a 1,210-second Rust outlier for the same roots under load, versus
27-62 seconds in isolated runs. Full-volume performance is therefore not stable
enough for a production performance claim. The fixed TypeScript fallback also
does more metadata work for locked files; its cache reduces command spawns, but
it remains slower than Rust. One earlier Rust child consumed about 252
CPU seconds over 283 seconds of wall clock time; the runs were not isolated from
other build/benchmark activity.

After the hidden-dot-folder protocol fix, full-volume category classification
matched: Rust 72.89 GB Developer / 24.32 GB Documents versus TypeScript 72.88
GB / 24.31 GB. Non-system categories were aligned in that comparison. A later
separate full TypeScript scan after the locked-file fix measured 410.94 GB
against a Rust scan of 417.73 GB, with differing apps/developer/system categories
and 185 versus 759 blocked paths. Those scans were not simultaneous and volatile
cache/app data changed between them; the complete System-root differential is
exact. A same-process all-root differential remains a release blocker.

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

The pushed commit `e1e57b9` completed CI successfully at
`https://github.com/mdsahilnoob/fix-storage-windows/actions/runs/46202751851`:
Node 22, 24, and 26 builds; GNU and MSVC Rust builds; Rust and TypeScript tests;
read-only checks; package verification; and both scanner artifacts. The Phase 13
accounting changes in this working tree are newer than that run and are not
covered by it yet.

The bundled GNU executable also started successfully from an isolated temporary
directory with `PATH` restricted to `C:\Windows\System32;C:\Windows`, supporting
the import-inspection result that no MinGW runtime DLL is required. This is not a
clean-machine VM test.

The MSVC artifact is built in CI but is not the bundled executable. Clean
Windows 10/11 VM execution and MSVC runtime behavior remain unvalidated.

## Packaging

`pnpm pack --dry-run --config.ignore-scripts=true`:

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
- Bundled GNU startup from an isolated temp directory with a system-only PATH.
- GNU and MSVC CI builds both succeeded.

Still unvalidated:

- Actual Windows 10 x64 execution.
- Clean Windows 10/11 VM execution.
- Real volume mount points and disconnected volumes.
- Uncommon reparse tags beyond junctions and symlinks.
- Full interactive Rust terminal UI.
- MSVC runtime execution and DLL requirements.
- Antivirus/EDR blocking behavior for the bundled executable.

## Security

- Scans remain strictly read-only.
- No deletion, recycling, move, rename, create, truncate, permission, attribute,
  registry, or Recycle Bin operations in scanner runtime paths.
- No file-content reads or hashing by either scanner.
- Reparse entries are reported, not followed.
- The adapter uses `shell: false`.
- The TypeScript locked-metadata fallback runs only a fixed `dir /a /-c` command,
  rejects paths containing cmd metacharacters, and never opens or hashes content.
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
7. Full-volume performance is unstable: Rust scans ranged from 146.74 to 284.18
   seconds, and one same-process System-root run recorded a 1,210-second outlier.
   Deep-tree worker scheduling is not globally queued.
8. A same-process all-root differential did not complete; the complete System
   roots and home directory are exact, but a full simultaneous path-level
   comparison is still required.
9. The TypeScript locked-metadata fallback performs extra `dir` metadata work
   and remains slower; it must be re-benchmarked after cache tuning.
10. Antivirus/EDR and enterprise application-control behavior.
11. No commit, push, tag, or publish without explicit approval.
