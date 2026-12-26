# fix-storage-windows

**READ-ONLY MODE — NO FILES WILL BE MODIFIED.**

`fix-storage-windows` v1 is a native Windows 10/11 storage analysis and cleanup recommendation tool. It measures disk usage, scans directories, classifies storage, identifies large files and caches, estimates potential cleanup opportunities, and presents recommendations. It **never** deletes, recycles, moves, renames, empties, or modifies files.

Cleanup recommendations are informational only. You decide whether to act on them yourself, outside this application.

## Install on Windows

Runtime requirements: **Windows 10 or Windows 11 x64**, **Node.js 22 or newer** (which includes npm), Windows PowerShell 5.1 or PowerShell 7, and internet access. You do **not** need administrator rights, pnpm, Rust, or Cargo to install or use fix-storage-windows.

Official one-line install (also used for updates):

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex
```

Then run:

```powershell
fix-storage
```

Other commands:

```powershell
fix-storage --version
fix-storage --doctor
fix-storage --help
fix-storage --demo
fix-storage --plain
fix-storage --json
fix-storage --drives
```

Start with `--demo` if you want to see the interface without scanning your real disks. It uses synthetic data and changes nothing.

The installer:

1. Checks for 64-bit Windows and Node.js 22+ with npm. It never installs or upgrades Node.js automatically.
2. Resolves the latest published stable GitHub Release for `mdsahilnoob/fix-storage-windows`, retrying transient network/HTTP 5xx failures up to three attempts.
3. Downloads `fix-storage-windows.tgz` and `fix-storage-windows.tgz.sha256`.
4. Verifies the archive size, SHA-256 checksum, package name and package version.
5. Installs the package for the current user with npm into `%LOCALAPPDATA%\Programs\FixStorageWindows`. If npm fails while creating a new installation directory, the installer removes that new directory and leaves PATH unchanged.
6. Adds that directory to the current user PATH and verifies `fix-storage --help`, `fix-storage --demo`, `fix-storage --version` and `fix-storage --doctor`.

No administrator rights are requested. Machine-wide PATH and settings are not changed. If another `fix-storage` command already exists (for example from a pnpm or npm global install), the installer reports it, does not remove it, and explains which command takes precedence.

### Inspecting the installer first

The one-line command downloads and runs a remote PowerShell script. If you prefer to review it first:

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 -OutFile .\install.ps1
notepad .\install.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

SHA-256 verification detects corrupted or mismatched downloads. It is not independent proof of publisher identity if both release assets were compromised. The installer downloads only from the fixed GitHub repository `mdsahilnoob/fix-storage-windows` and validates release asset URLs before downloading.

The release archive is also covered by a GitHub build-provenance attestation created by the release workflow. After manually downloading `fix-storage-windows.tgz`, you can verify it with the GitHub CLI (`gh`):

```powershell
gh attestation verify fix-storage-windows.tgz --repo mdsahilnoob/fix-storage-windows
```

The attestation covers the release archive built by the tagged workflow; it does not cover the `install.ps1` or `uninstall.ps1` script text fetched from `main`.

### Update, pinned version, and uninstall

Re-run the same install command at any time to update to the latest stable release. Existing installations are upgraded in place without adding duplicate PATH entries:

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex
```

Pin a specific published version:

```powershell
$env:FIX_STORAGE_VERSION = "0.1.1"
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex
```

Uninstall:

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/uninstall.ps1 | iex
```

The uninstaller removes only the `fix-storage-windows` package and its owned command shims (`fix-storage.cmd`, `fix-storage.ps1` if present, and the extensionless sh shim). It preserves unrelated npm packages and your files, and removes the exact installation entry from the current user PATH only when the installation directory is no longer needed. It does not require Node.js or npm.

### Installation details and troubleshooting

- **Install location:** `%LOCALAPPDATA%\Programs\FixStorageWindows` (package under `node_modules\fix-storage-windows`, command shims in the install root).
- **PATH:** only the current user's PATH is updated. The installer places the installation directory at the front of the user PATH so the new `fix-storage` resolves first, and updates the current PowerShell session where possible. Open a new terminal if another already-open window does not recognize the command.
- **PowerShell execution policy:** npm generates a `fix-storage.ps1` shim that PowerShell prefers over `fix-storage.cmd` when both are in the same directory. That script can be blocked under restrictive execution policies, so the installer removes only that npm-generated `.ps1` shim and uses `fix-storage.cmd`, which works without changing your execution policy. If you install the tarball manually with npm, run `fix-storage.cmd` under a restrictive policy or remove the `.ps1` shim yourself.
- **More than one fix-storage:** the installer never uninstalls competing pnpm/npm/global installations. It prints their paths and explains which one takes precedence in the current session and in new terminals. Only commands outside the dedicated install directory are treated as competitors.
- **Check installed version and diagnostics:** run `fix-storage --version` for the installed version, or `fix-storage --doctor` for version, install directory, Node.js, platform and bundled scanner location.
- **No published release / 404:** the installer stops and points to the GitHub Releases page. Nothing is installed.
- **GitHub API rate limit:** wait for the reset time or set `FIX_STORAGE_VERSION` to a specific published version and try again.
- **Transient API or network failure:** the installer retries network errors and HTTP 5xx responses up to three attempts before stopping.
- **Failed npm install:** a newly created installation directory is removed and PATH is left unchanged; run the installer again to retry. If an older installation directory was incomplete or unrecognized, the installer warns and npm replaces it.
- **Checksum mismatch:** the installer stops before running npm; do not bypass this check. Retry the download; if it persists, the release assets may be inconsistent.
- **Network:** the installer uses `api.github.com`, `github.com` (release downloads may redirect to GitHub's asset CDN) and `registry.npmjs.org` for the package's production dependencies.
- **Node.js or npm missing/outdated:** install Node.js 22+ from <https://nodejs.org/> (npm is included), open a new terminal, and re-run the installer.
- **`install.sh` is not the Windows installer:** it is the upstream macOS/Linux installer for the original project. On Windows use `install.ps1` as shown above.
- **Rust scanner:** the bundled x64 scanner is included in the package and verified against its manifest after installation; no Rust toolchain is required. If it is blocked or unavailable, the application falls back once to the TypeScript scanner and reports that in the UI/JSON.

## Demo

![fix-storage Windows terminal UI showing the read-only storage heatmap, category sidebar, and item list](https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/public/images/windows-demo.jpg)

<video src="https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/public/images/fix-storage-promo-1080p.mp4" controls muted playsinline width="100%"></video>

[Watch the promo video (1080p)](https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/public/images/fix-storage-promo-1080p.mp4)

## Product scope

- **Included:** drive discovery, volume information, disk-space reporting, directory scanning, file-size analysis, category classification, large-file identification, temporary and cache identification, possible duplicate candidates, protected-path recognition, permission-error reporting, scan progress, CLI reports, JSON output, plain-text output, terminal UI.
- **Not included:** automated cleanup of any kind. There is no hidden cleanup mode and no activation flag.

## Requirements

### Running the installed app

- Windows 10 or Windows 11, x64
- Node.js 22 or newer (normally includes npm; required by the installer)
- Windows PowerShell 5.1 (`powershell.exe`) for read-only CIM volume discovery; the installer supports Windows PowerShell 5.1 or PowerShell 7+
- Windows Terminal, PowerShell, PowerShell 7, or Windows Console
- Internet access during installation (GitHub Releases and npm registry)
- Optional: GitHub CLI (`gh`) to verify the release archive's build-provenance attestation
- No administrator rights, pnpm, Rust, or Cargo are required for installed users

### Building from source or contributing

- pnpm 11.29.0
- Bun for the test suite and validation scripts
- Rust toolchain with the MinGW linker only when rebuilding the bundled Rust scanner

Runtime validation is still partial. See [WINDOWS.md](WINDOWS.md) and the [progress and validation notes](https://github.com/mdsahilnoob/fix-storage-windows/blob/main/public/windows-progress.md) before treating output as release-verified.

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

## Run from source (contributors)

For normal use on Windows, use the [installer](#install-on-windows) above. Running from a checkout is for development:

```powershell
Set-Location C:\path\to\fix-storage-windows
pnpm install --frozen-lockfile
pnpm run build
node bin/fix-storage.cjs
```

The interactive view needs a real terminal: Windows Terminal, PowerShell, PowerShell 7, or Windows Console. If output is redirected or the terminal has no TTY, use `--plain` or `--json`. Try it without scanning the real disk:

```powershell
node bin/fix-storage.cjs --demo
```

No Rust toolchain is required to run the bundled scanner. Windows x64 uses the bundled Rust scanner by default and falls back to TypeScript if it is missing or fails. Rebuilding the scanner from source requires Rust/Cargo; see [Development checks](#development-checks).

## Usage

The examples below assume `fix-storage` is on `PATH` after running the installer.
From a source checkout, use `node bin/fix-storage.cjs` in place of `fix-storage`.

```powershell
fix-storage                    # interactive read-only analysis
fix-storage --version          # installed version
fix-storage --doctor           # version, install path, Node.js, platform, scanner location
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

These commands assume you are in the project directory. After running the installer, omit `node bin/fix-storage.cjs` and use `fix-storage`. The installer command is shown first for reference.

| Command | What it does |
| --- | --- |
| `irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 \| iex` | Installs or updates fix-storage-windows for the current user (Windows PowerShell 5.1+ or PowerShell 7+). |
| `irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/uninstall.ps1 \| iex` | Uninstalls fix-storage-windows for the current user. |
| `pnpm install` | Installs Node dependencies for development. |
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
| `node bin/fix-storage.cjs --version` | Prints the installed fix-storage-windows version and exits. |
| `node bin/fix-storage.cjs --doctor` | Prints version, install path, Node.js, platform, bundled scanner location and read-only mode diagnostics. |
| `fix-storage` | Runs the installed command; remaining options are the same. |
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
pnpm run test:installer         # installer/uninstaller tests (Windows PowerShell 5.1)
pwsh -NoProfile -File test/installer-tests.ps1   # same tests under PowerShell 7
```

The installer tests use mocked GitHub API/download responses and disposable directories. Live installation cases temporarily replace the current user's PATH with a controlled value and restore the original PATH in `finally`. They also install the release archive with npm into a temporary prefix; no real drive scan is performed. `tools/smoke-installed-package.ps1 -TarballPath <tgz> -ExpectedVersion <version>` runs the standalone package smoke test used by the release workflow.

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
- [Architecture](https://github.com/mdsahilnoob/fix-storage-windows/blob/main/public/windows-architecture.md)
- [Cleanup security](https://github.com/mdsahilnoob/fix-storage-windows/blob/main/public/windows-security.md)
- [Storage categories](https://github.com/mdsahilnoob/fix-storage-windows/blob/main/public/windows-storage-categories.md)
- [Compatibility audit](https://github.com/mdsahilnoob/fix-storage-windows/blob/main/public/windows-compatibility.md)
- [Scanner contract](https://github.com/mdsahilnoob/fix-storage-windows/blob/main/public/scanner-contract.md)
- [Scanner benchmark baseline](https://github.com/mdsahilnoob/fix-storage-windows/blob/main/public/scanner-benchmark.md)
- [Rust scanner, fallback and binary delivery](https://github.com/mdsahilnoob/fix-storage-windows/blob/main/public/scanner-rust.md)
- [Progress and implementation status](https://github.com/mdsahilnoob/fix-storage-windows/blob/main/public/windows-progress.md)
- [Changelog](CHANGELOG.md)

## License

MIT, matching the original project. The original `fix-storage` repository is unchanged; this directory contains the independent Windows port.
