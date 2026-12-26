# fix-storage-windows v0.1.0 — Live Install/Uninstall Test Report

- **Test date:** 2026-12-26 (local time, UTC+05:30)
- **Repository:** `mdsahilnoob/fix-storage-windows`
- **Commit tested:** `d723332` (`test(windows): make locked metadata accounting test runner-independent`)
- **Release tested:** [`v0.1.0`](https://github.com/mdsahilnoob/fix-storage-windows/releases/tag/v0.1.0), published 2026-12-26T18:01:29Z
- **Result:** **PASS** — live install, command verification, repeat install, and uninstall all succeeded; laptop was restored to its pre-test state.

## Environment

| Item | Value |
| --- | --- |
| OS | Microsoft Windows 11 Home Single Language, version 10.0.26300, build 26300, x64 |
| Shell used for live install/uninstall | Windows PowerShell 5.1.26100.10248 |
| Execution policy | RemoteSigned |
| Administrator rights | No (`IsInRole(Administrator)` = False) |
| Node.js | v24.14.0 (`C:\Program Files\nodejs\node.exe`) |
| npm | 11.16.0 (`C:\Program Files\nodejs\npm.cmd`) |
| Pre-existing fix-storage install | None |
| Pre-existing install prefix | `C:\Users\KIIT0001\AppData\Local\Programs\FixStorageWindows` did not exist |
| Pre-existing `fix-storage` command | None found |
| User PATH before test | 1,542 characters, no `FixStorageWindows` entry |

## Live release assets

| Asset | Size | SHA-256 / GitHub digest |
| --- | --- | --- |
| `fix-storage-windows.tgz` | 373,141 bytes | `3e6dd8255e4856d2d76e850975c9dde75bf661fb9441c040006c591b0d120206` |
| `fix-storage-windows.tgz.sha256` | 89 bytes | GitHub asset digest `sha256:a1c920be5b2a1361a3d0c1d7d990cdc29a689266998216998957343eab8fdc0f` |

The installer's independently computed archive SHA-256 matched the published asset digest above.

## Test commands

### Install (exact public one-liner)

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex
```

- Run from a fresh Windows PowerShell 5.1 process with the default RemoteSigned policy and no `-ExecutionPolicy Bypass`.
- **Result:** exit code 0, 32 seconds.
- Resolved latest stable release `v0.1.0`.
- Found and downloaded both required release assets.
- SHA-256 verification: `3e6dd8255e4856d2d76e850975c9dde75bf661fb9441c040006c591b0d120206`.
- Release archive identity confirmed: `fix-storage-windows 0.1.0`.
- npm installation completed.
- Prepared `fix-storage.cmd`; removed npm's `fix-storage.ps1` shim so the command works under restrictive execution policies.
- Added install prefix once at the front of current-user PATH.
- Verified `fix-storage --help` and `fix-storage --demo` during install.
- Verified bundled Rust scanner: version `0.1.0`, SHA-256 and size match manifest.

### Installed state checks

| Check | Result |
| --- | --- |
| Installed package version | `fix-storage-windows` `0.1.0` |
| Install directory contents | `node_modules\`, `fix-storage.cmd` (354 bytes), `fix-storage` (447 bytes); `fix-storage.ps1` absent |
| User PATH after install | `%LOCALAPPDATA%\Programs\FixStorageWindows;<original PATH>`; 1,601 characters; prefix appears exactly once |
| Bundled Rust scanner | `fix-storage-scanner-rust 0.1.0`, SHA-256 and size match manifest, 680,375 bytes |
| Leftover `fix-storage-install-*` temp directories | 0 |

### Command verification in a new-terminal environment

Each command was run in a fresh PowerShell process whose `Path` was built from the registry's current Machine PATH + User PATH. Both **RemoteSigned** and **Restricted** execution policies were tested.

| Command | RemoteSigned | Restricted |
| --- | --- | --- |
| `fix-storage --help` | exit 0; READ-ONLY notice present | exit 0; READ-ONLY notice present |
| `fix-storage --demo` | exit 0; READ-ONLY notice + synthetic demo data present | exit 0; READ-ONLY notice + synthetic demo data present |
| `fix-storage --demo --plain` | exit 0; READ-ONLY notice + synthetic demo data present | exit 0; READ-ONLY notice + synthetic demo data present |
| `fix-storage --demo --json` | exit 0; valid JSON, `mode=read-only-analysis-and-recommendations`, `cleanup.automatedCleanupSupported=false`, `cleanup.estimatesOnly=true` | exit 0; same JSON checks |

- PowerShell resolved `fix-storage` to `C:\Users\KIIT0001\AppData\Local\Programs\FixStorageWindows\fix-storage.cmd`.
- No stderr output was produced by any of the command checks.
- **No real drive scan was executed.** Verification used `--help` and synthetic `--demo` data only, so no user disk contents were traversed.

### Repeat install / update idempotence

Re-ran the same install one-liner while `0.1.0` was already installed.

- **Result:** exit code 0, 44 seconds.
- Detected existing installation: `fix-storage-windows 0.1.0`.
- Reported `fix-storage-windows 0.1.0 reinstalled (already up to date)`.
- User PATH was left unchanged (exact match before/after); prefix not duplicated.
- SHA-256, archive identity, command shim and Rust scanner verification passed again.

### Uninstall (exact public one-liner)

```powershell
irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/uninstall.ps1 | iex
```

- **Result:** exit code 0, 9 seconds.
- Removed the npm global package with npm.
- Removed the installation directory.
- Removed the single `FixStorageWindows` entry from current-user PATH.

### Post-uninstall verification

| Check | Result |
| --- | --- |
| `%LOCALAPPDATA%\Programs\FixStorageWindows` exists | No |
| Package directory / `node_modules` exists | No / No |
| Current-user PATH matches pre-test value | Yes, exact match (raw registry value and expanded value; 1,542 characters) |
| `FixStorageWindows` entries in current-user PATH | 0 |
| `fix-storage` in fresh new-terminal PATH | Not found |
| Leftover `fix-storage-install-*` temp directories | 0 |
| Leftover `.tgz` files in repository | 0 |

## Observations (cosmetic, non-blocking)

1. **False “Other fix-storage commands detected” section on clean installs.**  
   Both the initial install and repeat install printed:

   ```text
   Other fix-storage commands detected:
     In this PowerShell session, the new installation takes precedence.
     In a new terminal, this installation takes precedence: ...\fix-storage.cmd
     Existing commands were not removed or modified.
   ```

   with no competing commands listed. Cause: `Get-Command -All` reports two Application entries inside the dedicated install prefix (`fix-storage.cmd` and the extensionless npm shell shim `fix-storage`), so `$sourcesAfter.Count -gt 1` triggers the competing-commands block even though both entries belong to this installation and no competitor exists. It is misleading presentation only; command resolution and PATH behavior were correct.

2. **Uninstaller summary says `Shims removed: 0`.**  
   During live uninstall, `npm uninstall` itself removed the package and its shims, so the uninstaller's direct shim-removal loop found nothing left to remove and reported `No fix-storage command shims needed removal` / `Shims removed: 0`. Cleanup was complete; this is only a reporting nuance.

## Conclusion

The published `v0.1.0` release and public one-line commands worked end-to-end on this Windows 11 laptop without administrator rights:

- Install succeeded and verified release integrity, archive identity, npm installation, PATH setup, command shims, and Rust scanner.
- `fix-storage --help`, `--demo`, `--demo --plain`, and `--demo --json` worked under both RemoteSigned and Restricted execution policies.
- Re-running the installer was idempotent and did not duplicate PATH entries.
- Uninstall removed the package, shims, install directory, and PATH entry, restoring the exact pre-test User PATH.
- The two observations above are cosmetic reporting issues and did not affect installation, command execution, or cleanup.
