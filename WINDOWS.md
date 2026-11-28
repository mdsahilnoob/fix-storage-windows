# Windows guide

## v1 product scope

fix-storage v1 is **READ-ONLY**. It analyzes storage, estimates potential cleanup opportunities, and presents recommendations. It never deletes, recycles, moves, renames, empties, or modifies files.

**Do not expect cleanup functionality.** v1 has no hidden cleanup mode.

## Implemented read-only functionality

- CIM-based drive and volume discovery.
- Drive letters, folder-mounted volumes, volume GUIDs and volume types.
- Disk-capacity, used and available reporting.
- Rust filesystem scanning by default on Windows x64, with a bundled executable and automatic one-time TypeScript fallback.
- Recursive directory scanning with progress and cancellation.
- Unicode and long-path handling for inspected paths.
- Permission-denied and unreadable-path reporting.
- Category classification, large-item reporting and culprit discovery.
- Temporary/cache/developer/game/storage category identification.
- Possible duplicate candidates grouped by name and byte size; file contents are not read.
- Recommendations with reasons and measured storage estimates; these are not recovery amounts.
- Explicit scan states: scanning, completed, cancelled and failed.
- JSON and plain-text reports, including partial-analysis status and unmeasured bytes.
- Responsive Ink terminal UI with a heatmap meter, category heat dots, fixed-viewport scrolling, drive selection, browsing, filtering and refresh.
- Explorer reveal for selected paths.

## Explicitly not implemented in v1

- File or directory deletion.
- Recycle Bin or Trash operations.
- Moving, renaming, emptying, permission or attribute changes.
- Registry or system-policy changes.
- PowerShell cleanup helpers.
- IFileOperation deletion methods.
- Package-manager or system cleanup commands.
- Automatic application of recommendations.

The earlier Recycle Bin native bridge remains in the repository as archived source for future review. It is not imported by v1 runtime paths and is excluded from the published package.

## Requirements

- Windows 10 or Windows 11, x64
- Node.js 22 or newer
- pnpm 11 or newer
- Windows PowerShell 5.1 (`powershell.exe`) for read-only CIM volume discovery
- No Rust toolchain is required for normal installation; the x64 scanner is bundled
- Windows Terminal, PowerShell, PowerShell 7, or Windows Console

## Installation and setup

```powershell
Set-Location C:\path\to\fix-storage-windows
pnpm install --frozen-lockfile
pnpm run build
```

Run directly:

```powershell
node bin/fix-storage.cjs --demo
node bin/fix-storage.cjs --plain
```

Install a user-level pnpm command:

```powershell
pnpm add --global .
fix-storage --help
```

If pnpm reports that its global bin directory is not on `PATH`, run `pnpm setup` once and restart the terminal. No administrator PowerShell is required or recommended.

## CLI behavior

Safe options:

```powershell
fix-storage --help
fix-storage --demo
fix-storage --plain
fix-storage --json
fix-storage --drives
fix-storage --drive C:\
fix-storage --scanner auto
fix-storage --scanner typescript
fix-storage --scanner rust
```

`--scanner auto` is the default. On Windows x64 it selects the bundled Rust executable; if that executable is unavailable or fails, one fresh TypeScript scan runs. `--scanner typescript` forces TypeScript. `--scanner rust` forces Rust for diagnostics and still falls back through the same state machine. `--scanner-rust-path` is a diagnostic override.

Cleanup-implying options are rejected before any application module is loaded:

```text
--clean --cleanup --delete --remove --recycle --trash
--apply --execute --empty-trash --empty-recycle-bin --purge --dry-run
```

They print an explanation that automated cleanup is not supported in v1.

## Scan states and accounting

A scan is `scanning`, `completed`, `cancelled` or `failed`. Cancelled and failed scans preserve partial measurements, report remaining unmeasured bytes separately, and do not add those bytes to System data. Complete-category recommendations require a `completed` scan.

When Rust fails, its partial snapshot is discarded and a fresh TypeScript scan starts at most once. Cancellation never starts a fallback. If both engines fail, both errors are reported and the scan remains `failed`. JSON reports include `scanner.requested`, `scanner.engine`, `scanner.fallback`, and `scanner.notice`.

`movedToRecycleBinBytes` and reclaimed-byte accounting have been removed from v1. Reports and the UI show:

- `category storage estimate`
- `measured storage to review`
- `estimated category size`
- `recommended review`

Possible duplicate groups show conditional logical size only. Same name and size do not prove identical contents; hard links, sparse files and compression can change physical savings. No successful cleanup count or guaranteed recovery amount is displayed.

## Troubleshooting

### `Get-CimInstance` or volume discovery fails

Confirm `powershell.exe` is available and CIM/WMI services are working. A restricted enterprise policy may block CIM. There is no `/proc` or `lsblk` fallback on Windows.

### The interactive UI does not start

Build first and use a real terminal. Use `node bin/fix-storage.cjs --plain` for noninteractive analysis.

### Rust scanner falls back to TypeScript

The application reports the fallback reason and continues with a fresh TypeScript scan. This is expected if the bundled executable is missing, blocked by policy, fails to start, or emits incompatible protocol data. Partial Rust results are not merged. Use `--scanner typescript` to skip the Rust attempt, or `--scanner rust --scanner-rust-path <path>` to diagnose a specific executable.

### Permission errors during scanning

Unreadable paths are reported. After a completed scan, remaining unmeasured space is accounted as System data; after cancellation or failure it remains separately `unmeasured`. Run as the normal user; do not elevate to force access.

### Sizes differ from Explorer

Category values are logical-size estimates. NTFS cluster rounding, compression, sparse files, hard links, ACL-denied paths, and overlapping roots can produce different totals.

### Garbled symbols

Use a current Windows Terminal with a UTF-8 capable monospace font.

## Known limitations

- Not allocated-cluster accounting or alternate-stream accounting.
- Not every third-party cache or launcher is recognized.
- Network, offline, BitLocker-locked and unusual filesystem states are reported conservatively.
- No Known Folder API integration; standard profile names and environment variables are used.
- Windows Terminal, PowerShell 5.1/7 and legacy Windows Console rendering remain to be validated on supported builds.
- Partial runtime validation has been performed on Windows 11 x64; the full matrix below remains required before a release claim.

## Validation still required

A later disposable Windows 10/11 x64 VM phase should validate:

1. Dependency installation with `--ignore-scripts`, typecheck and build.
2. CLI help, safe options, rejection of cleanup flags, JSON and plain output.
3. Drive discovery on fixed, removable, folder-mounted and disconnected volumes.
4. Scanning deep, long, Unicode and permission-denied paths.
5. Classification, large-file reporting, duplicate-candidate generation and recommendation text.
6. Progress, cancellation and rescan behavior.
7. UI rendering, keyboard navigation and Explorer reveal.
8. Static confirmation that no cleanup API is reachable from v1 runtime paths.

Do not run cleanup or deletion tests against v1. There is no cleanup operation to validate.

### Safe read-only commands for that phase

```powershell
Set-Location C:\path\to\fix-storage-windows
pnpm install --frozen-lockfile --ignore-scripts
pnpm run typecheck
pnpm run build
node bin/fix-storage.cjs --help
node bin/fix-storage.cjs --demo --plain
node bin/fix-storage.cjs --demo --json
node bin/fix-storage.cjs --drives --json
```

No fixture creation or filesystem mutation is required for these checks.
