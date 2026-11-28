# fix-storage-windows

**READ-ONLY MODE — NO FILES WILL BE MODIFIED.**

`fix-storage-windows` v1 is a native Windows 10/11 storage analysis and cleanup recommendation tool. It measures disk usage, scans directories, classifies storage, identifies large files and caches, estimates potential cleanup opportunities, and presents recommendations. It **never** deletes, recycles, moves, renames, empties, or modifies files.

Cleanup recommendations are informational only. You decide whether to act on them yourself, outside this application.

## Demo

![fix-storage Windows terminal UI showing the read-only storage heatmap, category sidebar, and item list](docs/images/windows-demo.jpg)

## Product scope

- **Included:** drive discovery, volume information, disk-space reporting, directory scanning, file-size analysis, category classification, large-file identification, temporary and cache identification, possible duplicate candidates, protected-path recognition, permission-error reporting, scan progress, CLI reports, JSON output, plain-text output, terminal UI.
- **Not included:** automated cleanup of any kind. There is no hidden cleanup mode and no activation flag.

## Requirements

- Windows 10 or Windows 11, x64
- Node.js 22 or newer, including npm
- Windows Terminal, PowerShell, PowerShell 7, or Windows Console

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

Linux and macOS remain TypeScript-only. The bundled scanner path and fallback state are shown in the UI and in JSON `scanner` metadata.

## Quick start (PowerShell)

Run from a checkout:

```powershell
Set-Location C:\path\to\fix-storage-windows
npm install
npm run build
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
npm install --global .
fix-storage --help
```

No administrator PowerShell is required or recommended.

## Usage

The examples below assume `fix-storage` is on `PATH` after
`npm install --global .`. From a checkout, use `node bin/fix-storage.cjs` in
place of `fix-storage`.

```powershell
fix-storage                    # interactive read-only analysis
fix-storage --demo             # synthetic data; reads and changes nothing
fix-storage --plain            # text storage report
fix-storage --json             # JSON storage report
fix-storage --drives           # volumes, capacities and unassigned volumes
fix-storage --drives --json    # machine-readable volume report
fix-storage --drive C:\        # select by drive path
fix-storage --drive 2          # select the second reported drive
fix-storage --plain --drive "D:\Games"
fix-storage --scanner typescript --json
fix-storage --scanner rust --plain
```

Convenience scripts from the checkout:

```powershell
npm run start                  # build, then open the interactive view
npm run demo                   # build, then run the synthetic demo
npm run plain                  # build, then print the plain report
```

Cleanup-related options such as `--clean`, `--delete`, `--recycle`, `--apply`, `--execute`, and `--dry-run` are rejected with an explanation. They are never passed to any native backend.

Drive selectors accept a one-based number, displayed name, volume label, mount point, volume GUID, or an absolute path on the volume.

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

Normal application use only needs Node.js. The test and validation scripts use
Bun as well as Node.

```powershell
npm run typecheck              # TypeScript type check
npm test                       # Bun test suite
npm run check:readonly         # read-only AST and command safety check
npm run verify:rust            # bundled Rust architecture/version/SHA-256
npm run check:app              # application smoke checks
npm run check:compat           # disposable Windows compatibility fixtures
```

The bundled Rust executable can be rebuilt from source when developing the
scanner:

```powershell
cargo build --release --manifest-path scanner-rust/Cargo.toml
node tools/verify-rust-binary.cjs --binary scanner-rust/target/release/fix-storage-scanner-rust.exe --update
```

Do not replace the bundled executable in a release package without rerunning
`npm run verify:rust` and the package checks.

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
- [Architecture](docs/windows-architecture.md)
- [Cleanup security](docs/windows-security.md)
- [Storage categories](docs/windows-storage-categories.md)
- [Compatibility audit](docs/windows-compatibility.md)
- [Scanner contract](docs/scanner-contract.md)
- [Scanner benchmark baseline](docs/scanner-benchmark.md)
- [Rust scanner, fallback and binary delivery](docs/scanner-rust.md)
- [Progress and implementation status](docs/windows-progress.md)
- [Changelog](CHANGELOG.md)

## License

MIT, matching the original project. The original `fix-storage` repository is unchanged; this directory contains the independent Windows port.
