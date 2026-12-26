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

### Installed app and installer

- Windows 10 or Windows 11, x64
- Node.js 22 or newer (normally includes npm; the installer requires both)
- Windows PowerShell 5.1 (`powershell.exe`) or PowerShell 7+ to run the installer; Windows PowerShell 5.1 is also used for read-only CIM volume discovery
- Windows Terminal, PowerShell, PowerShell 7, or Windows Console for the interactive view
- Internet access during installation (GitHub Releases and npm registry)
- Optional: GitHub CLI (`gh`) to verify the release archive's build-provenance attestation
- No administrator rights, pnpm, Rust, or Cargo are required for installed users

### Development

- pnpm 11.29.0
- Bun for the test suite and validation scripts
- Rust toolchain and MinGW linker only when rebuilding the bundled Rust scanner

## Installation and setup

### Official one-line installer (Windows PowerShell 5.1+ or PowerShell 7+)

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex
```

Then run:

```powershell
fix-storage
```

Try synthetic demo data first (no disk scan and no file changes):

```powershell
fix-storage --demo
```

The installer:

1. Detects Windows x64 and checks Node.js 22+ and npm. It never installs or upgrades Node.js automatically.
2. Resolves the latest published stable GitHub Release at `https://api.github.com/repos/mdsahilnoob/fix-storage-windows/releases/latest`, retrying transient network errors and HTTP 5xx failures up to three attempts.
3. Downloads the exact release assets `fix-storage-windows.tgz` and `fix-storage-windows.tgz.sha256` from that release.
4. Validates release metadata, asset upload state and size, download URLs, checksum format, SHA-256, and the package name/version inside the archive.
5. Installs the package with npm into `%LOCALAPPDATA%\Programs\FixStorageWindows`:

   ```powershell
   npm install --global --prefix "$env:LOCALAPPDATA%\Programs\FixStorageWindows" --no-audit --no-fund <tarball>
   ```

   The installer prints a progress notice while npm runs. If npm fails while creating a new installation directory, that newly created directory is removed and PATH is left unchanged. If an existing package directory is incomplete or unrecognized, the installer warns before npm replaces it.
6. Adds only `%LOCALAPPDATA%\Programs\FixStorageWindows` to the current user PATH so `fix-storage` resolves to this installation. Existing user PATH entries keep their relative order; machine-wide PATH is never modified.
7. Verifies `fix-storage --help`, `fix-storage --demo` (synthetic data only), `fix-storage --version`, `fix-storage --doctor` (diagnostics only, no scan), the installed version, the npm command shim, and the bundled Rust scanner manifest (SHA-256, size and `--version`). If Rust verification fails, the installer warns and the app falls back to TypeScript.

The installation does not request administrator rights, create services or scheduled tasks, modify Windows Defender/SmartScreen, or run a real drive scan.

### PATH and existing installations

- The installation directory is placed at the front of the current user PATH. Existing entries are preserved in their relative order and duplicates of the exact directory are not added.
- npm normally generates `fix-storage.ps1` and `fix-storage.cmd` shims. PowerShell prefers the `.ps1` file when both are in the same directory, and Windows blocks unsigned local scripts when the execution policy is `Restricted` (the default on many Windows client systems). The installer removes only the npm-generated `fix-storage.ps1` shim so PowerShell resolves `fix-storage.cmd` instead; this works without changing your execution policy. Other owned shims are left intact, and the uninstaller removes them if present.
- The current PowerShell session PATH is updated so `fix-storage` works immediately where possible. Other already-open terminals may need a new terminal window.
- If another `fix-storage` command exists outside the dedicated install directory (pnpm/npm/global or manual), the installer reports its path, does not remove or modify it, and explains which command takes precedence in the current session and in new terminals. The extensionless npm shell shim inside the install directory is not treated as a competing command.
- Re-running the installer updates the existing package in place without adding another PATH entry or installation directory.

### Update and pinned versions

Update by running the same command again:

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex
```

Install a specific published version:

```powershell
$env:FIX_STORAGE_VERSION = "0.1.1"
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex
```

Pinned versions must be valid version strings and the release tag must exist and match. Draft releases are rejected; latest-release lookup rejects prereleases.

### Uninstall

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/uninstall.ps1 | iex
```

The uninstaller removes only the `fix-storage-windows` npm package and its owned `fix-storage` command shims. It works without Node.js or npm if necessary by removing the verified package directory directly. It does not delete user files or analysis reports. If the installation directory contains other packages or unexpected files, it removes only our package/shims, preserves the directory and PATH entry, and tells you what remains. When the directory is empty, it removes the directory and the exact installation entry from the current user PATH. No administrator rights are required.

### Inspecting the remote script, checksum and attestation scope

The one-line install/uninstall commands download and execute a remote PowerShell script. To inspect first:

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 -OutFile .\install.ps1
notepad .\install.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

SHA-256 verification detects corrupted or mismatched downloads; it is not independent proof of publisher identity if both release assets were compromised. The installer validates that asset download URLs belong to the fixed repository and release tag before downloading.

Each release archive is also covered by a GitHub build-provenance attestation created by the release workflow. With GitHub CLI installed (`gh`), verify a manually downloaded archive:

```powershell
gh attestation verify .\fix-storage-windows.tgz --repo mdsahilnoob/fix-storage-windows
```

The attestation verifies which repository and tagged workflow built the archive. It does not cover the text of `install.ps1` or `uninstall.ps1` fetched from `main`. The release workflow downloads and re-checks the published archive and checksum after publishing, and verifies the attestation.

### Manual installation from a GitHub Release

Each release also keeps the verified archive assets for offline or inspected installation:

1. Download `fix-storage-windows.tgz` and `fix-storage-windows.tgz.sha256` from the release.
2. Compare `(Get-FileHash .\fix-storage-windows.tgz -Algorithm SHA256).Hash.ToLowerInvariant()` with the hash in the checksum file. Optionally run `gh attestation verify .\fix-storage-windows.tgz --repo mdsahilnoob/fix-storage-windows`.
3. Install for the current user:

   ```powershell
   $prefix = "$env:LOCALAPPDATA\Programs\FixStorageWindows"
   npm install --global --prefix $prefix --no-audit --no-fund .\fix-storage-windows.tgz
   [Environment]::SetEnvironmentVariable("Path", "$prefix;" + [Environment]::GetEnvironmentVariable("Path", "User"), "User")
   ```

The installer command above is recommended because it automates release lookup, verification, PATH deduplication, shim compatibility and post-install checks. If you install the tarball manually, run `fix-storage.cmd` when your PowerShell execution policy is restrictive, or delete `%LOCALAPPDATA%\Programs\FixStorageWindows\fix-storage.ps1` so PowerShell resolves `fix-storage.cmd`.

### Run from source (development)

```powershell
Set-Location C:\path\to\fix-storage-windows
pnpm install --frozen-lockfile
pnpm run build
node bin/fix-storage.cjs --demo
node bin/fix-storage.cjs --plain
```

## CLI behavior

Safe options:

```powershell
fix-storage --version
fix-storage --doctor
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

`--version` prints the installed fix-storage-windows version. `--doctor` prints the version, install directory, Node.js version, platform/architecture, bundled scanner location and read-only mode; neither option loads the UI or scans disks.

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

### Checking the installed version and diagnostics

Run `fix-storage --version` for the installed version. Run `fix-storage --doctor` for the install directory, Node.js, platform, bundled scanner location and read-only mode. Both commands are read-only and exit without scanning disks.

### Installation fails or network errors occur

The installer retries transient network errors and GitHub API HTTP 5xx responses up to three attempts. If npm fails while creating a new installation directory, the installer removes that new directory and leaves PATH unchanged; re-run the installer to retry. If an existing package directory is incomplete or unrecognized, the installer warns and npm replaces it. For an existing installation, a failed update keeps the installed directory in place for diagnosis/retry.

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
