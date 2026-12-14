# Windows port progress

This document tracks implementation status. It is not a verification report. The read-only v1 freeze did not run tests or benchmarks; later phases added the test, build, scanner, compatibility and packaging checks recorded in the scanner documentation.

## Repository audit

- Located separate `fix-storage` and `fix-storage-windows` repositories.
- The original repository remains unchanged.
- No Git metadata was copied from the original repository.

## Product freeze

- [x] v1 scope changed to read-only storage analysis and cleanup recommendations.
- [x] Automated cleanup execution removed from Windows, Linux and macOS runtime paths.
- [x] Cleanup execution converted to informational recommendation generation.
- [x] Native Recycle Bin bridge archived and excluded from v1 runtime/package paths.
- [x] CLI cleanup-implying options rejected safely.
- [x] UI controls changed to analysis, details, recommendation and refresh actions.
- [x] Accounting terminology changed to estimates and potential savings.
- [x] Documentation updated for the v1 read-only contract.

## Analysis capabilities implemented

- [x] Platform detection and Windows path semantics.
- [x] Volume and multi-drive discovery.
- [x] Drive layouts and protected locations.
- [x] Recursive scanning and culprit discovery.
- [x] Windows-aware classification and modification-time metadata.
- [x] Large-file, cache, temporary-file, developer and gaming identification.
- [x] Possible duplicate-candidate grouping by name and byte size.
- [x] JSON, plain-text and Ink terminal reports.
- [x] Explorer reveal.

## Phase 12 scanner migration

- [x] Rust-first selection on Windows x64 with bundled executable.
- [x] Explicit `auto`, `typescript` and `rust` selections.
- [x] One-time TypeScript fallback for missing, invalid, crashed, partial or incompatible Rust runs.
- [x] Cancellation preserved without fallback.
- [x] Engine/fallback metadata in the UI, plain text and JSON.
- [x] Bundled binary manifest, SHA-256, PE architecture and version verification.
- [x] GNU and MSVC CI build matrix; release workflow bundles the GNU executable.
- [x] Default Rust CLI scans validated on Node.js 22, 24 and 26.
- [x] Real CLI fallback from invalid Rust executable to TypeScript validated.
- [ ] Clean Windows 10/11 VM, MSVC runtime, real volume mounts and full interactive Rust session still require validation.

## Archived non-v1 work

The following earlier cleanup implementation is retained only for future review and is not reachable from v1:

- `scripts/windows-recycle-bin.ps1`
- `scripts/RecycleBin.Native.cs`
- previous `recycleWindows`, `cleanWindows`, `deleteForGood` and `moveToTrash` workflows

No part of this archived work may be activated in v1.

## Outstanding validation

Runtime validation remains required:

- dependency installation with scripts disabled;
- typecheck and build;
- CLI safe-option and cleanup-rejection behavior;
- drive discovery and reporting;
- scanning, classification, large files, duplicate candidates and recommendations;
- JSON/plain output;
- terminal UI and navigation;
- static confirmation that no cleanup API is reachable from v1 runtime paths.

No Windows runtime behavior has been verified.
