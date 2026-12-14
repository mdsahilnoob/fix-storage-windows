# fix-storage-windows

**READ-ONLY MODE — NO FILES WILL BE MODIFIED.**

`fix-storage-windows` v1 is a native Windows 10/11 storage analysis and cleanup recommendation tool. It measures disk usage, scans directories, classifies storage, identifies large files and caches, estimates potential cleanup opportunities, and presents recommendations. It **never** deletes, recycles, moves, renames, empties, or modifies files.

Cleanup recommendations are informational only. You decide whether to act on them yourself, outside this application.

## Demo

![fix-storage Windows terminal UI showing the read-only storage heatmap, category sidebar, and item list](public/images/windows-demo.jpg)

<video src="public/images/fix-storage-promo-1080p.mp4" controls muted playsinline width="100%"></video>

[Watch the promo video (1080p)](public/images/fix-storage-promo-1080p.mp4)

## Product scope

- **Included:** drive discovery, volume information, disk-space reporting, directory scanning, file-size analysis, category classification, large-file identification, temporary and cache identification, possible duplicate candidates, protected-path recognition, permission-error reporting, scan progress, CLI reports, JSON output, plain-text output, terminal UI.
- **Not included:** automated cleanup of any kind. There is no hidden cleanup mode and no activation flag.

## Requirements

- Windows 10 or Windows 11, x64
- Node.js 22 or newer
- pnpm 11 or newer
- Windows PowerShell 5.1 (`powershell.exe`) for read-only CIM volume discovery
- Windows Terminal, PowerShell, PowerShell 7, or Windows Console

Runtime validation is still partial. See [WINDOWS.md](WINDOWS.md) and the [progress and validation notes](public/windows-progress.md) before treating output as release-verified.

The native Recycle Bin bridge from earlier development is archived source only. It is not reached by v1 runtime paths and is not included in the published package.

## Scanner selection

On Windows 10/11 x64, the bundled **Rust scanner** is the default. It performs filesystem enumeration and measurement only. TypeScript remains responsible for the CLI, terminal UI, categories, classification, recommendations and reports.

If the Rust executable is missing, cannot start, crashes after partial results, or emits malformed/incompatible protocol data, the application discards incomplete Rust progress and runs one fresh TypeScript scan. Partial Rust and TypeScript results are never merged.

```powershell
fix-storage                       # Rust by default on Windows x64
fix-storage --scanner typescript  # force TypeScript
fix-storage --scanner rust        # force Rust for diagnostics
fix-storage --scanner auto        # explicit default policy
```

The terminal status line tells you which engine ran:

- `Rust scanner — Windows x64`: Rust completed the scan.
- `TypeScript scanner — fallback active`: Rust was unavailable or failed, and one fresh TypeScript scan ran.
- `TypeScript scanner — selected manually`: `--scanner typescript` was used.
- `TypeScript scanner — demo`: synthetic demo data was used.

JSON output includes the same information under `scanner.engine`, `scanner.fallback`, and `scanner.notice`. The published package targets Windows x64 only. Shared TypeScript sources retain Linux/macOS reference paths, but the launcher exits on those platforms; use the original project there. The bundled scanner path and fallback state are shown in the UI and in JSON `scanner` metadata.

## Quick start (PowerShell)

Run from a checkout:

```powershell
Set-Location C:\path\to\fix-storage-windows
pnpm install --frozen-lockfile
pnpm run build
node bin/fix-storage.cjs
```

The interactive view needs a real terminal: Windows Terminal, PowerShell,
PowerShell 7, or Windows Console. If output is redirected or the terminal has no
TTY, use `--plain` or `--json`.

Try it without scanning the real disk:

```powershell
node bin/fix-storage.cjs --demo
```

No Rust toolchain is required. Windows x64 uses the bundled Rust scanner by
default and falls back to TypeScript if it is missing or fails.

To install the `fix-storage` command for your user:

```powershell
pnpm add --global .
fix-storage --help
```

If pnpm reports that its global bin directory is not on `PATH`, run `pnpm setup` once and restart the terminal. No administrator PowerShell is required or recommended.

## Usage

The examples below assume `fix-storage` is on `PATH` after
`pnpm add --global .`. From a checkout, use `node bin/fix-storage.cjs` in
place of `fix-storage`.

```powershell
fix-storage                    # interactive read-only analysis
fix-storage --demo             # synthetic data; reads and changes nothing
fix-storage --plain            # text storage report
fix-storage --json             # JSON storage report
fix-storage --drives           # discovered volumes, capacities, and volumes without drive letters
fix-storage --drives --json    # machine-readable volume report
fix-storage --drive C:\        # select by drive path
fix-storage --drive 2          # select the second reported drive
fix-storage --plain --drive "D:\Games"
fix-storage --scanner typescript --json
fix-storage --scanner rust --plain
```

Convenience scripts from the checkout:

```powershell
pnpm run start                  # build, then open the interactive view
pnpm run demo                   # build, then run the synthetic demo
pnpm run plain                  # build, then print the plain report
```

### Command reference

These commands assume you are in the project directory. After
`pnpm add --global .`, omit `node bin/fix-storage.cjs` and use `fix-storage`.

| Command | What it does |
| --- | --- |
| `pnpm install` | Installs Node dependencies. |
| `pnpm run build` | Compiles the TypeScript application into `dist/`. |
| `node bin/fix-storage.cjs` | Opens the interactive read-only UI and scans the default drive (normally `C:`). |
| `node bin/fix-storage.cjs --drive "C:\"` | Scans `C:` explicitly. |
| `node bin/fix-storage.cjs --drive 2` | Scans the second drive reported by `--drives`. |
| `node bin/fix-storage.cjs --drive "D:\Games"` | Scans the drive containing that path. |
| `node bin/fix-storage.cjs --drives` | Lists mounted drives, capacities, labels, and volumes without access paths. |
| `node bin/fix-storage.cjs --drives --json` | Lists drives as JSON. |
| `node bin/fix-storage.cjs --plain` | Prints a text storage report and exits. |
| `node bin/fix-storage.cjs --plain --drive "C:\"` | Prints a text report for `C:`. |
| `node bin/fix-storage.cjs --json` | Prints a JSON storage report and exits, including `scanner` metadata. |
| `node bin/fix-storage.cjs --json --drive "C:\"` | Prints a JSON report for `C:`. |
| `node bin/fix-storage.cjs --scanner typescript --json` | Forces TypeScript and prints JSON. |
| `node bin/fix-storage.cjs --scanner rust --plain` | Forces Rust and prints a plain report. |
| `node bin/fix-storage.cjs --demo` | Runs the synthetic demo; does not scan or modify real files. |
| `node bin/fix-storage.cjs --scanner auto` | Uses the default policy: bundled Rust on Windows x64, otherwise TypeScript. |
| `node bin/fix-storage.cjs --scanner rust` | Forces the Rust scanner for diagnostics; falls back to TypeScript if it cannot run. |
| `node bin/fix-storage.cjs --scanner typescript` | Forces the TypeScript scanner and skips Rust. |
| `node bin/fix-storage.cjs --scanner-rust-path "C:\path\scanner.exe"` | Uses a specific Rust executable for diagnostics and fallback testing. |
| `pnpm add --global .` | Installs the `fix-storage` command for the current user. |
| `fix-storage` | Runs the globally installed command; remaining options are the same. |
| `pnpm run start` | Builds, then opens the interactive view. |
| `pnpm run demo` | Builds, then runs the demo. |
| `pnpm run plain` | Builds, then prints the plain report. |

A scan is read-only and runs as the normal user. A full `C:` scan can take
several minutes and may report protected Windows paths as unreadable. Run the
command again with a different `--drive` value to scan another volume.

Cleanup-related options such as `--clean`, `--delete`, `--recycle`, `--apply`, `--execute`, and `--dry-run` are rejected with an explanation. They are never passed to any native backend.

Drive selectors accept a one-based number, displayed name, volume label, a drive-letter root, a volume GUID, or an absolute path on a discovered volume. Volumes mounted only inside a folder, without a drive letter, are not currently selectable.

### Interactive keys

| Key | Action |
| --- | --- |
| Up/Down or `j`/`k` | Move through categories or items |
| Right/Enter | Enter the item pane or open a folder |
| Left/Escape | Go back |
| Tab | Switch panes |
| PageUp/PageDown | Move ten rows |
| `g` | Jump to the dominant storage culprit |
| `f` | Show only junk/unused, or show everything |
| `c` | Show an informational recommendation |
| `o`/Space | Open a folder or reveal a file in Explorer |
| `v`/`V` | Next/previous drive |
| `1`–`9` | Select a drive |
| `r` | Refresh analysis |
| `q`/Ctrl+C | Quit |

No key triggers filesystem modification.

## Development checks

Normal application use only needs Node.js. Building from source and the
validation scripts also need pnpm; the test suite uses Bun.

```powershell
pnpm run typecheck              # TypeScript type check
pnpm test                      # Bun test suite
pnpm run check:readonly         # read-only AST and command safety check
pnpm run verify:rust            # bundled Rust architecture/version/SHA-256
pnpm run check:app              # application smoke checks
pnpm run check:compat           # disposable Windows compatibility fixtures
```

The bundled Rust executable can be rebuilt from source when developing the
scanner:

```powershell
cargo build --release --manifest-path scanner-rust/Cargo.toml
node tools/verify-rust-binary.cjs --binary scanner-rust/target/release/fix-storage-scanner-rust.exe --update
```

Do not replace the bundled executable in a release package without rerunning
`pnpm run verify:rust` and the package checks.

## Reports and accounting

Category values are estimates based on logical file sizes, not allocated-cluster totals. Independent category estimates can overlap and exceed filesystem usage, so they must not be added together as unique storage. Unmeasured and unreadable space is assigned to System data.

Reports use read-only terminology:

- potentially recoverable space
- measured storage to review
- estimated category size
- recommended review
- storage currently occupied

No report displays actual freed space or a successful cleanup count.

Windows access timestamps are not treated as last-opened dates. The interface displays modification time and never recommends deletion solely because a file has an old timestamp.

## Documentation

- [WINDOWS.md](WINDOWS.md): installation, behavior, limitations, troubleshooting, and validation requirements
- [Architecture](public/windows-architecture.md)
- [Cleanup security](public/windows-security.md)
- [Storage categories](public/windows-storage-categories.md)
- [Compatibility audit](public/windows-compatibility.md)
- [Scanner contract](public/scanner-contract.md)
- [Scanner benchmark baseline](public/scanner-benchmark.md)
- [Rust scanner, fallback and binary delivery](public/scanner-rust.md)
- [Progress and implementation status](public/windows-progress.md)
- [Changelog](CHANGELOG.md)

## License

MIT, matching the original project. The original `fix-storage` repository is unchanged; this directory contains the independent Windows port.
