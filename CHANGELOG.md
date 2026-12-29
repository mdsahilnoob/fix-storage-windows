# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [0.1.2] - 2026-12-29

**Windows port public beta. Runtime validation remains partial (see [WINDOWS.md](WINDOWS.md)).**

**v1 is a read-only storage analysis and cleanup recommendation application. Automated cleanup is no longer supported on any platform. No hidden cleanup mode or activation flag exists.**

### Fixed

- The Rust scanner now streams root-level entries and each completed top-level directory immediately instead of buffering an entire root. On a full system-drive scan, the first measured data and Apps entries now appear within milliseconds rather than waiting for `C:\Windows` (tens of seconds) to finish.
- The Rust scanner emits progress events at root start and completion, and `rust-scan.ts` refreshes the UI snapshot on progress so the current path and measured storage update live during scanning.
- Rust scans now process roots in category order (Apps first), matching the TypeScript scanner, so the initially selected Apps view starts populating immediately.
- Added Rust scanner streaming tests and TypeScript adapter tests for progress snapshots and category-ordered root processing.

### Changed

- Rebuilt the bundled Windows x64 Rust scanner (`bin/rust/fix-storage-scanner-rust.exe`) and updated its manifest SHA-256/size. The scanner still imports only Windows system DLLs and remains version `0.1.0`.

## [0.1.1] - 2026-12-27

**Windows port public beta. Runtime validation remains partial (see [WINDOWS.md](WINDOWS.md)).**

**v1 is a read-only storage analysis and cleanup recommendation application. Automated cleanup is no longer supported on any platform. No hidden cleanup mode or activation flag exists.**

### Added

- `fix-storage --version` prints the installed fix-storage-windows version and exits without loading application modules.
- `fix-storage --doctor` prints version, install directory, Node.js, platform, bundled scanner location and read-only mode diagnostics for bug reports.
- Help output now includes `--version`, `--doctor` and update/uninstall guidance.
- The installer retries transient GitHub Releases API failures (network errors and HTTP 5xx) up to three attempts before stopping.
- The release workflow creates a GitHub build-provenance attestation for `fix-storage-windows.tgz` and verifies the published archive, checksum file and attestation after publishing.
- CI runs installer/uninstaller tests in a dedicated Windows job once instead of repeating them in every Node build-matrix job.

### Fixed

- The installer no longer prints an empty “Other fix-storage commands detected” section on clean installs; only commands outside the dedicated installation prefix are treated as competitors.
- The uninstaller now counts owned shims removed by `npm uninstall` and reports the accurate removed-shim total instead of showing `0`.
- Release notes substitute the current release version into the pinned-version command instead of always showing `0.1.0`.

### Changed

- The installer prints a progress notice during npm dependency installation, rolls back a newly created dedicated prefix if npm installation fails, warns about incomplete or unrecognized pre-existing package directories, and verifies `fix-storage --version` after installation.
- README documentation assets and progress links use absolute GitHub URLs so they render from the npm package page, and release verification documents GitHub artifact attestations alongside SHA-256 checksums.
- Installer tests cover transient API retry, persistent API failure, incomplete existing package warnings, prefix rollback on npm failure, clean-install competing-command output, version checks, and uninstaller shim summaries.

## [0.1.0] - 2026-12-15

**Windows port public beta. Runtime validation remains partial (see [WINDOWS.md](WINDOWS.md)).**

**v1 is a read-only storage analysis and cleanup recommendation application. Automated cleanup is no longer supported on any platform. No hidden cleanup mode or activation flag exists.**

### Added

- Windows 10/11 x64 platform detection, PowerShell/CIM volume discovery, drive letters, folder mount points, volume GUIDs, removable drives, capacity reporting and multi-drive selection.
- Asynchronous recursive scanning with bounded I/O, cancellation, long-path/Unicode handling, permission reporting and reparse-point avoidance.
- Windows storage layouts for temporary files, AppData, application caches, developer tools/caches/stores, game storage, personal folders, secondary drives, system data and existing Recycle Bin usage reporting.
- Windows-aware classification and modification-time metadata that is never presented as reliable last-opened evidence.
- Informational recommendations with exact paths, reasons and measured storage estimates; these are not recovery amounts.
- Possible duplicate-file candidates grouped by name and byte size; contents are never read or hashed.
- Native Explorer open/reveal integration without shell-interpolated filenames.
- Interactive Ink/React terminal UI with drive selection, category browsing, culprit discovery, filtering, recommendations and refresh.
- `--plain`, `--json`, `--drives`, `--drive`, `--demo`, `--scanner` and `--help` analysis modes.
- Bundled Windows x64 Rust scanner used by default, with one-time automatic TypeScript fallback and engine/fallback metadata in JSON and the terminal UI.
- One-line per-user PowerShell installer (`install.ps1`) for Windows PowerShell 5.1+ and PowerShell 7+: resolves the latest stable GitHub Release, downloads `fix-storage-windows.tgz` and its published SHA-256 checksum, validates release metadata and archive identity, installs with npm into `%LOCALAPPDATA%\Programs\FixStorageWindows`, adds only that directory to the current user PATH, and verifies `fix-storage --help` and `fix-storage --demo`. Supports re-running for updates and pinning with `FIX_STORAGE_VERSION`. No administrator rights, pnpm, Rust, or Cargo are required for installed users.
- One-line per-user uninstaller (`uninstall.ps1`) that removes only the `fix-storage-windows` package and owned command shims, preserves unrelated packages and user files, and removes the exact PATH entry only when the directory is no longer needed.
- The installer removes only npm's generated `fix-storage.ps1` shim so `fix-storage.cmd` resolves and the command works under restrictive PowerShell execution policies without changing policy settings.

### Removed

- All automated file and directory cleanup, deletion and recycling.
- Permanent cache/Trash deletion and Recycle Bin-only cleanup workflows.
- Two-step cleanup confirmation and cleanup progress indicators.
- `--dry-run` and all cleanup-implying CLI options, which are now rejected before application modules load.
- Reclaimed-byte and successful-cleanup accounting.

### Changed

- Scans now report `scanning`, `completed`, `cancelled` or `failed`; cancelled and failed scans preserve partial results, keep unmeasured bytes separate, and cannot produce complete-category recommendations.
- Category estimates use the complete measured category; only displayed paths are bounded. Category verdicts use the neutral `review` state.
- Duplicate warnings distinguish conditional logical size from physical disk-space recovery and call out hard links, sparse files and compression.
- Reports use read-only terminology and identify `mode: read-only-analysis-and-recommendations`.
- The archived native Recycle Bin bridge is excluded from runtime paths and the published package.
- The Windows UI uses Ink because Pixel 0.3.1 has no Windows runtime.
- Supported Node.js versions are 22, 24 and 26.
- Dependency management moved from npm to pnpm 11; `package-lock.json` was replaced with `pnpm-lock.yaml`, and CI, release packaging, and contributor docs now use pnpm. Installed users do not need pnpm.
- Windows x64 selects Rust by default; TypeScript remains the fallback and explicit override. Incomplete Rust results are never merged into a fallback scan.
- Release workflow now runs the application test suite, read-only checks, application and compatibility checks, Rust binary verification, package-content checks, checksum verification, an npm package-installation smoke test, and installer tests under Windows PowerShell 5.1 and PowerShell 7 before publishing a release.
- Release notes are extracted from dated CHANGELOG headings and include install, update, pinned-version, and uninstall commands.

### Documentation

- README and WINDOWS now document the official installer and uninstaller commands, runtime versus development prerequisites, installation directory, PATH behavior, updates, pinned versions, checksum verification, network requirements, and troubleshooting.
- Runtime validation remains partial; see [WINDOWS.md](WINDOWS.md) for the remaining clean Windows 10/11 VM, real-volume, and non-admin validation matrix.

## Original project history

The sections below are inherited from the upstream `fix-storage` baseline for attribution and comparison. They describe the original macOS/Linux application, not verification of this Windows port.

### Added (upstream)

- Linux support (x86_64 and arm64). Categories follow Linux conventions (XDG folders, Flatpak, Snap, `~/.local/share`, `~/.config`, `~/.cache`), System data lists where it is (`/usr`, package caches, the journal, crash dumps, swap) with the command that shrinks each, and removed items go to the freedesktop.org trash, so the file manager can put them back.
- Multiple drives on Linux: every mounted drive can be scanned on its own. `v` or `1`–`9` switch drives, `--drive` picks one at start, and `--drives` lists them along with partitions that are not mounted. A drive mounted twice (a bind mount, btrfs subvolumes) is measured once, and another drive mounted inside a folder is not counted in it.
- Dual boot: a mounted Windows partition, another Linux install, or an EFI/boot partition is shown look only, with Windows-aware labels (`hiberfil.sys`, `pagefile.sys`, `WinSxS`, `Windows.old`, Windows Update downloads). A read-only NTFS mount says Windows may be hibernated (fast startup).

### Fixed (upstream)

- The installer now checks the downloaded package against the release's published `.sha256` and stops on a mismatch.
- The installer works on Linux: it checks with `sha256sum`, needs `unzip`, and unpacks the graphics runtime on the same filesystem as the install, so a tmpfs `/tmp` no longer breaks it.

### Upstream release 0.1.0 - 2026-11-14

#### Added (original 0.1.0)

- Interactive disk view with a live dot-matrix meter, a category list and a folder browser you can dive into at any depth.
- Culprit finder: shows which nested folder or file holds most of a folder's space; `g` jumps straight to it.
- Labels on every item (`junk`, `unused`, `system`) with a one-line reason, plus a filter (`f`) to show only junk and unused.
- Last-used ages from Spotlight's last-opened dates, falling back to modification time.
- Reveal in Finder, move to Trash, and delete for good (caches and Trash only), each behind a second keypress.
- One-step clearing of caches and emptying the Trash.
- `--dry-run`, `--demo`, `--plain` and `--json` modes.
- `curl | sh` installer with `--version` and `--uninstall`.

[Unreleased]: https://github.com/mdsahilnoob/fix-storage-windows/compare/v0.1.2...HEAD
[0.1.2]: https://github.com/mdsahilnoob/fix-storage-windows/releases/tag/v0.1.2
[0.1.1]: https://github.com/mdsahilnoob/fix-storage-windows/releases/tag/v0.1.1
[0.1.0]: https://github.com/mdsahilnoob/fix-storage-windows/releases/tag/v0.1.0
