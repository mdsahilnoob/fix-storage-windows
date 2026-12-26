# End-to-end installer / uninstaller tests for fix-storage-windows.
# Runs under Windows PowerShell 5.1 and PowerShell 7 on Windows.
#
# These tests use mocked GitHub API/download functions and disposable
# directories. Live installation tests temporarily replace the current user's
# PATH with a controlled value and restore the original value in finally.
#
# Optional release-artifact fixture:
#   -ReleaseTarball <path> -ReleaseChecksum <path>
# or env FIX_STORAGE_RELEASE_TARBALL / FIX_STORAGE_RELEASE_SHA256.

[CmdletBinding()]
param(
  [string]$ReleaseTarball = $env:FIX_STORAGE_RELEASE_TARBALL,
  [string]$ReleaseChecksum = $env:FIX_STORAGE_RELEASE_SHA256
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
$InstallScript = Join-Path $RepoRoot 'install.ps1'
$UninstallScript = Join-Path $RepoRoot 'uninstall.ps1'
$SmokeScript = Join-Path $RepoRoot 'tools\smoke-installed-package.ps1'
$HostExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$OriginalUserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$TmpRoot = Join-Path ([IO.Path]::GetTempPath()) ('fix-storage-installer-tests-' + [guid]::NewGuid().ToString('N'))
$HarnessPath = Join-Path $TmpRoot 'harness.ps1'
$FixtureDir = Join-Path $TmpRoot 'release-fixture'
$FixtureTarball = Join-Path $FixtureDir 'fix-storage-windows.tgz'
$FixtureChecksum = Join-Path $FixtureDir 'fix-storage-windows.tgz.sha256'
$BadTarball = Join-Path $TmpRoot 'bad.tgz'
$NpmCache = Join-Path $TmpRoot 'npm-cache'
$EmptyNpmrc = Join-Path $TmpRoot 'empty.npmrc'

$script:Failures = New-Object System.Collections.ArrayList
$script:Passed = 0
$script:FixtureVersion = ''
$script:FixtureHash = ''
$script:FixtureTarballSize = [int64]0
$script:FixtureChecksumSize = [int64]0
$script:Lifecycle = $null

$SystemRoot = $env:SystemRoot
$System32 = Join-Path $SystemRoot 'System32'
$PowerShell51 = Join-Path $System32 'WindowsPowerShell\v1.0'
$SystemOnlyPath = @($System32, $SystemRoot, $PowerShell51) -join ';'

function Get-ApplicationPath {
  param([string]$Name)
  $command = Get-Command -Name $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($null -eq $command) { return $null }
  return [string]$command.Source
}

$NodePath = Get-ApplicationPath 'node.exe'
if ($null -eq $NodePath) { $NodePath = Get-ApplicationPath 'node' }
$NpmPath = Get-ApplicationPath 'npm.cmd'
if ($null -eq $NpmPath) { $NpmPath = Get-ApplicationPath 'npm' }
if ($null -eq $NodePath -or $null -eq $NpmPath) {
  Write-Host 'FATAL: installer tests require Node.js and npm on PATH.' -ForegroundColor Red
  exit 1
}
$NodeDir = Split-Path -Parent $NodePath
$NpmDir = Split-Path -Parent $NpmPath
$safeParts = @()
foreach ($part in @($NodeDir, $NpmDir, $System32, $SystemRoot, $PowerShell51)) {
  $known = $false
  foreach ($existing in $safeParts) { if ([string]::Equals($existing, $part, [StringComparison]::OrdinalIgnoreCase)) { $known = $true; break } }
  if (-not $known) { $safeParts += $part }
}
$SafePath = $safeParts -join ';'
$BaselineUserPath = @($System32, $SystemRoot) -join ';'
$script:SharedNpmEnv = @{
  'npm_config_cache' = $NpmCache
  'npm_config_userconfig' = $EmptyNpmrc
  'npm_config_update_notifier' = 'false'
  'npm_config_fund' = 'false'
  'npm_config_audit' = 'false'
}

function Assert-True {
  param([bool]$Condition, [string]$Message)
  if (-not $Condition) { throw $Message }
}

function Assert-Match {
  param([string]$Text, [string]$Pattern, [string]$Message)
  if ($Text -notmatch $Pattern) { throw ("{0} (pattern: {1})" -f $Message, $Pattern) }
}

function Assert-Equal {
  param($Expected, $Actual, [string]$Message)
  if ([string]$Expected -cne [string]$Actual) { throw ("{0}. Expected [{1}] but got [{2}]." -f $Message, [string]$Expected, [string]$Actual) }
}

function Invoke-Test {
  param([string]$Name, [scriptblock]$Body)
  try {
    & $Body
    $script:Passed++
    Write-Host ("PASS  " + $Name) -ForegroundColor Green
  } catch {
    [void]$script:Failures.Add(($Name + ': ' + $_.Exception.Message))
    Write-Host ("FAIL  " + $Name + ': ' + $_.Exception.Message) -ForegroundColor Red
  }
}

function Set-TestUserPath {
  param([string]$Value)
  [Environment]::SetEnvironmentVariable('Path', $Value, 'User')
}

function Get-TestUserPath {
  return [Environment]::GetEnvironmentVariable('Path', 'User')
}

function New-TestLocalData {
  $dir = Join-Path $TmpRoot ('local-' + [guid]::NewGuid().ToString('N'))
  [void][IO.Directory]::CreateDirectory($dir)
  return [IO.Path]::GetFullPath($dir)
}

function Get-PrefixForLocalData {
  param([string]$Local)
  return [IO.Path]::Combine([IO.Path]::Combine($Local, 'Programs'), 'FixStorageWindows')
}

function New-FakeBin {
  param([string]$NodeVersionLine = 'v24.0.0', [switch]$NoNpm, [switch]$FailNpmInstall)
  $dir = Join-Path $TmpRoot ('fake-bin-' + [guid]::NewGuid().ToString('N'))
  [void][IO.Directory]::CreateDirectory($dir)
  $node = "@echo off`r`nif `"%~1`"==`"--version`" (`r`n  echo $NodeVersionLine`r`n  exit /b 0`r`n)`r`nexit /b 0`r`n"
  [IO.File]::WriteAllText((Join-Path $dir 'node.cmd'), $node, [Text.Encoding]::ASCII)
  if (-not $NoNpm) {
    if ($FailNpmInstall) {
      $npm = "@echo off`r`nif `"%~1`"==`"--version`" (`r`n  echo 11.0.0`r`n  exit /b 0`r`n)`r`necho simulated npm install failure 1>&2`r`nexit /b 1`r`n"
    } else {
      $npm = "@echo off`r`nif `"%~1`"==`"--version`" (`r`n  echo 11.0.0`r`n  exit /b 0`r`n)`r`nexit /b 0`r`n"
    }
    [IO.File]::WriteAllText((Join-Path $dir 'npm.cmd'), $npm, [Text.Encoding]::ASCII)
  }
  return $dir
}

function New-ChildEnv {
  param(
    [string]$LocalAppData,
    [string]$Path = $SafePath,
    [string]$ScriptPath = $InstallScript,
    [string]$ApiMode = 'ok',
    [string]$DownloadMode = 'ok',
    [string]$RequestLog = '',
    [string]$DownloadLog = '',
    [string]$PinnedVersion = $null
  )
  $envTable = @{}
  foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
    $envTable[[string]$key] = [string][Environment]::GetEnvironmentVariable([string]$key)
  }
  $envTable['Path'] = $Path
  $envTable['LOCALAPPDATA'] = $LocalAppData
  $envTable['FIX_STORAGE_TEST_MOCK_NETWORK'] = '1'
  $envTable['FIX_STORAGE_TEST_SCRIPT'] = $ScriptPath
  $envTable['FIX_STORAGE_TEST_API_MODE'] = $ApiMode
  $envTable['FIX_STORAGE_TEST_DOWNLOAD_MODE'] = $DownloadMode
  $envTable['FIX_STORAGE_TEST_VERSION'] = $script:FixtureVersion
  $envTable['FIX_STORAGE_TEST_TARBALL'] = $FixtureTarball
  $envTable['FIX_STORAGE_TEST_CHECKSUM'] = $FixtureChecksum
  $envTable['FIX_STORAGE_TEST_BAD_TARBALL'] = $BadTarball
  $envTable['FIX_STORAGE_TEST_TARBALL_SIZE'] = [string]$script:FixtureTarballSize
  $envTable['FIX_STORAGE_TEST_CHECKSUM_SIZE'] = [string]$script:FixtureChecksumSize
  if ([string]::IsNullOrEmpty($RequestLog)) { [void]$envTable.Remove('FIX_STORAGE_TEST_REQUEST_LOG') } else { $envTable['FIX_STORAGE_TEST_REQUEST_LOG'] = $RequestLog }
  if ([string]::IsNullOrEmpty($DownloadLog)) { [void]$envTable.Remove('FIX_STORAGE_TEST_DOWNLOAD_LOG') } else { $envTable['FIX_STORAGE_TEST_DOWNLOAD_LOG'] = $DownloadLog }
  if ($null -eq $PinnedVersion -or [string]::IsNullOrEmpty($PinnedVersion)) {
    [void]$envTable.Remove('FIX_STORAGE_VERSION')
  } else {
    $envTable['FIX_STORAGE_VERSION'] = $PinnedVersion
  }
  foreach ($key in $script:SharedNpmEnv.Keys) { $envTable[$key] = [string]$script:SharedNpmEnv[$key] }
  return $envTable
}

function Invoke-Harness {
  param([hashtable]$Environment)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $HostExe
  $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $HarnessPath + '"'
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.CreateNoWindow = $true
  foreach ($key in $Environment.Keys) {
    if ($null -eq $Environment[$key]) {
      [void]$psi.EnvironmentVariables.Remove([string]$key)
    } else {
      $psi.EnvironmentVariables[[string]$key] = [string]$Environment[$key]
    }
  }
  $process = [System.Diagnostics.Process]::Start($psi)
  $stdoutTask = $process.StandardOutput.ReadToEndAsync()
  $stderrTask = $process.StandardError.ReadToEndAsync()
  $process.WaitForExit()
  $stdout = $stdoutTask.Result
  $stderr = $stderrTask.Result
  return @{ ExitCode = $process.ExitCode; StdOut = $stdout; StdErr = $stderr; Output = ($stdout + "`n" + $stderr) }
}

function Invoke-NewTerminalCommand {
  param([string]$PathValue, [string]$CommandText)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $HostExe
  $psi.Arguments = '-NoProfile -ExecutionPolicy Restricted -Command "' + $CommandText + '"'
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.CreateNoWindow = $true
  $psi.EnvironmentVariables['Path'] = $PathValue
  $process = [System.Diagnostics.Process]::Start($psi)
  $stdoutTask = $process.StandardOutput.ReadToEndAsync()
  $stderrTask = $process.StandardError.ReadToEndAsync()
  $process.WaitForExit()
  $stdout = $stdoutTask.Result
  $stderr = $stderrTask.Result
  return @{ ExitCode = $process.ExitCode; Output = ($stdout + "`n" + $stderr) }
}

function New-TestHarness {
  $text = @'
$ErrorActionPreference = 'Stop'
if ($env:FIX_STORAGE_TEST_MOCK_NETWORK -eq '1') {
  function Invoke-RestMethod {
    [CmdletBinding()]
    param([string]$Uri, [hashtable]$Headers, [int]$TimeoutSec)
    if ($env:FIX_STORAGE_TEST_REQUEST_LOG) { [IO.File]::AppendAllText($env:FIX_STORAGE_TEST_REQUEST_LOG, $Uri + "`n") }
    $mode = $env:FIX_STORAGE_TEST_API_MODE
    if ($mode -eq 'transient-then-ok') {
      if (-not $env:FIX_STORAGE_TEST_REQUEST_LOG) { throw 'transient-then-ok test requires FIX_STORAGE_TEST_REQUEST_LOG' }
      $apiCalls = @([IO.File]::ReadAllLines($env:FIX_STORAGE_TEST_REQUEST_LOG)).Count
      if ($apiCalls -le 1) {
        $ex = New-Object System.Net.WebException('Service Unavailable')
        $ex.Data['FixStorageHttpStatus'] = 503
        throw $ex
      }
    }
    if ($mode -eq 'http404') {
      $ex = New-Object System.Net.WebException('Not Found')
      $ex.Data['FixStorageHttpStatus'] = 404
      throw $ex
    }
    if ($mode -eq 'rate-limit') {
      $ex = New-Object System.Net.WebException('API rate limit exceeded')
      $ex.Data['FixStorageHttpStatus'] = 403
      $ex.Data['FixStorageRateRemaining'] = '0'
      $ex.Data['FixStorageRateReset'] = [string]([DateTimeOffset]::UtcNow.AddMinutes(15).ToUnixTimeSeconds())
      throw $ex
    }
    if ($mode -eq 'server-error') {
      $ex = New-Object System.Net.WebException('Server Error')
      $ex.Data['FixStorageHttpStatus'] = 500
      throw $ex
    }
    $tag = 'v' + $env:FIX_STORAGE_TEST_VERSION
    $tgzName = 'fix-storage-windows.tgz'
    $shaName = 'fix-storage-windows.tgz.sha256'
    $base = "https://github.com/mdsahilnoob/fix-storage-windows/releases/download/$tag"
    $tgzSize = [int64]$env:FIX_STORAGE_TEST_TARBALL_SIZE
    $shaSize = [int64]$env:FIX_STORAGE_TEST_CHECKSUM_SIZE
    $tgzState = 'uploaded'
    $shaState = 'uploaded'
    if ($mode -eq 'starter-state') { $tgzState = 'starter'; $shaState = 'starter' }
    if ($mode -eq 'zero-size') { $tgzSize = [int64]0 }
    $tgzUrl = "$base/$tgzName"
    if ($mode -eq 'wrong-url') { $tgzUrl = 'https://example.invalid/fix-storage-windows.tgz' }
    $assets = @([pscustomobject]@{ name = $tgzName; size = $tgzSize; state = $tgzState; browser_download_url = $tgzUrl })
    if ($mode -ne 'missing-checksum-asset') {
      $assets += [pscustomobject]@{ name = $shaName; size = $shaSize; state = $shaState; browser_download_url = "$base/$shaName" }
    }
    $draft = $false
    $pre = $false
    if ($mode -eq 'draft') { $draft = $true }
    if ($mode -eq 'prerelease') { $pre = $true }
    return [pscustomobject]@{ tag_name = $tag; draft = $draft; prerelease = $pre; assets = $assets }
  }
  function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$OutFile, [hashtable]$Headers, [switch]$UseBasicParsing, [int]$TimeoutSec)
    if ($env:FIX_STORAGE_TEST_DOWNLOAD_LOG) { [IO.File]::AppendAllText($env:FIX_STORAGE_TEST_DOWNLOAD_LOG, $Uri + "`n") }
    $mode = $env:FIX_STORAGE_TEST_DOWNLOAD_MODE
    if ($mode -eq 'fail') { throw 'simulated network failure' }
    $leaf = Split-Path -Leaf $Uri
    if ($leaf -ceq 'fix-storage-windows.tgz') {
      if ($mode -eq 'bad-tarball') {
        [IO.File]::WriteAllBytes($OutFile, [IO.File]::ReadAllBytes($env:FIX_STORAGE_TEST_BAD_TARBALL))
        return
      }
      Copy-Item -LiteralPath $env:FIX_STORAGE_TEST_TARBALL -Destination $OutFile -Force
      return
    }
    if ($leaf -ceq 'fix-storage-windows.tgz.sha256') {
      if ($mode -eq 'wrong-hash') {
        [IO.File]::WriteAllText($OutFile, (('0' * 64) + '  fix-storage-windows.tgz'), [Text.Encoding]::ASCII)
        return
      }
      if ($mode -eq 'malformed-checksum') {
        $size = [int]$env:FIX_STORAGE_TEST_CHECKSUM_SIZE
        $text = 'this is not a checksum'.PadRight($size, ' ')
        [IO.File]::WriteAllText($OutFile, $text, [Text.Encoding]::ASCII)
        return
      }
      if ($mode -eq 'empty-checksum') {
        [IO.File]::WriteAllBytes($OutFile, [byte[]]@())
        return
      }
      Copy-Item -LiteralPath $env:FIX_STORAGE_TEST_CHECKSUM -Destination $OutFile -Force
      return
    }
    throw "unexpected download URL: $Uri"
  }
}
$source = [IO.File]::ReadAllText($env:FIX_STORAGE_TEST_SCRIPT)
Invoke-Expression $source
'@
  [IO.File]::WriteAllText($HarnessPath, $text, [Text.Encoding]::ASCII)
}

function Initialize-Fixtures {
  [void][IO.Directory]::CreateDirectory($TmpRoot)
  [void][IO.Directory]::CreateDirectory($FixtureDir)
  [void][IO.Directory]::CreateDirectory($NpmCache)
  [IO.File]::WriteAllText($EmptyNpmrc, '')

  $package = [IO.File]::ReadAllText((Join-Path $RepoRoot 'package.json')) | ConvertFrom-Json
  $script:FixtureVersion = [string]$package.version
  if ([string]::IsNullOrWhiteSpace($script:FixtureVersion)) { throw 'Could not read package.json version.' }

  if (-not [string]::IsNullOrWhiteSpace($ReleaseTarball) -or -not [string]::IsNullOrWhiteSpace($ReleaseChecksum)) {
    if ([string]::IsNullOrWhiteSpace($ReleaseTarball) -or [string]::IsNullOrWhiteSpace($ReleaseChecksum)) {
      throw 'Both -ReleaseTarball and -ReleaseChecksum must be provided together.'
    }
    $srcTarball = [IO.Path]::GetFullPath($ReleaseTarball)
    $srcChecksum = [IO.Path]::GetFullPath($ReleaseChecksum)
    if (-not (Test-Path -LiteralPath $srcTarball -PathType Leaf)) { throw "Release tarball not found: $srcTarball" }
    if (-not (Test-Path -LiteralPath $srcChecksum -PathType Leaf)) { throw "Release checksum not found: $srcChecksum" }
    Copy-Item -LiteralPath $srcTarball -Destination $FixtureTarball -Force
    Copy-Item -LiteralPath $srcChecksum -Destination $FixtureChecksum -Force
  } else {
    if (-not (Test-Path -LiteralPath (Join-Path $RepoRoot 'dist\main-windows.js') -PathType Leaf) -or -not (Test-Path -LiteralPath (Join-Path $RepoRoot 'dist\plain.js') -PathType Leaf)) {
      throw 'dist/ is missing or incomplete; run pnpm run build before installer tests.'
    }
    Push-Location $RepoRoot
    try {
      $packOutput = (& npm pack --ignore-scripts --silent --pack-destination $FixtureDir 2>&1 | Out-String)
      if ($LASTEXITCODE -ne 0) { throw ("npm pack failed: " + $packOutput.Trim()) }
    } finally {
      Pop-Location
    }
    $packed = Get-ChildItem -LiteralPath $FixtureDir -Filter 'fix-storage-windows-*.tgz' | Select-Object -First 1
    if ($null -eq $packed) { throw 'npm pack did not produce a tarball.' }
    if (-not [string]::Equals($packed.FullName, $FixtureTarball, [StringComparison]::OrdinalIgnoreCase)) {
      Move-Item -LiteralPath $packed.FullName -Destination $FixtureTarball -Force
    }
    $hash = (Get-FileHash -LiteralPath $FixtureTarball -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText($FixtureChecksum, ("{0}  fix-storage-windows.tgz" -f $hash), [Text.Encoding]::ASCII)
  }

  $script:FixtureHash = (Get-FileHash -LiteralPath $FixtureTarball -Algorithm SHA256).Hash.ToLowerInvariant()
  $script:FixtureTarballSize = (Get-Item -LiteralPath $FixtureTarball).Length
  $script:FixtureChecksumSize = (Get-Item -LiteralPath $FixtureChecksum).Length
  $checksumText = ([IO.File]::ReadAllText($FixtureChecksum)).Trim()
  if ($checksumText -notmatch '^([0-9A-Fa-f]{64})  fix-storage-windows\.tgz$') { throw 'Fixture checksum file is malformed.' }
  if ($Matches[1].ToLowerInvariant() -ne $script:FixtureHash) { throw 'Fixture checksum does not match fixture tarball.' }

  $bytes = [IO.File]::ReadAllBytes($FixtureTarball)
  $keep = [Math]::Min(200, $bytes.Length)
  $bad = New-Object byte[] $keep
  [Array]::Copy($bytes, $bad, $keep)
  [IO.File]::WriteAllBytes($BadTarball, $bad)

  # Confirm the fixture archive itself carries the expected package identity.
  $tarPath = Get-ApplicationPath 'tar'
  if ($null -ne $tarPath) {
    $jsonText = (& $tarPath -xOf $FixtureTarball 'package/package.json' 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($jsonText)) {
      $tarballPackage = $jsonText | ConvertFrom-Json
      if ([string]$tarballPackage.version -cne $script:FixtureVersion) { throw "Fixture tarball version $($tarballPackage.version) does not match package.json $($script:FixtureVersion)." }
    }
  }
}

function Invoke-FailureScenario {
  param([hashtable]$Overrides, [string]$Pattern, [string]$Local, [switch]$ExpectNoInstallRoot)
  Set-TestUserPath $BaselineUserPath
  $envTable = New-ChildEnv -LocalAppData $Local
  foreach ($key in $Overrides.Keys) {
    if ($null -eq $Overrides[$key]) { [void]$envTable.Remove($key) } else { $envTable[$key] = $Overrides[$key] }
  }
  $before = Get-TestUserPath
  $result = Invoke-Harness $envTable
  Assert-True ($result.ExitCode -ne 0) ("expected a non-zero exit code, got 0. Output: " + $result.Output)
  if ($result.Output -notmatch $Pattern) {
    throw ("expected error message was not printed (pattern: {0}). Output: {1}" -f $Pattern, $result.Output)
  }
  Assert-Equal $before (Get-TestUserPath) 'user PATH must not change after a failed install'
  if ($ExpectNoInstallRoot) {
    $prefix = Get-PrefixForLocalData $Local
    Assert-True (-not (Test-Path -LiteralPath $prefix)) ("failed install left the installation directory behind: " + $prefix)
  }
  return $result
}

function Get-TempInstallDirs {
  return @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'fix-storage-install-*' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
}

# ---------------------------------------------------------------------------
# Test run
# ---------------------------------------------------------------------------

$exitCode = 0
$originalTempInstallDirs = @()
try {
  Initialize-Fixtures
  New-TestHarness
  $originalTempInstallDirs = Get-TempInstallDirs

  Invoke-Test 'Windows PowerShell syntax and iex-compatible scripts parse cleanly' {
    foreach ($file in @($InstallScript, $UninstallScript, $SmokeScript)) {
      $tokens = $null
      $errors = $null
      [void][System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$errors)
      if ($errors.Count -gt 0) {
        throw ("{0} has parse errors: {1}" -f $file, (($errors | ForEach-Object { $_.Message }) -join '; '))
      }
    }
    foreach ($file in @($InstallScript, $UninstallScript)) {
      $text = [IO.File]::ReadAllText($file)
      if ($text -match '\$PSScriptRoot|\$PSCommandPath') { throw ("{0} must not depend on PSScriptRoot or PSCommandPath." -f $file) }
      $bytes = [IO.File]::ReadAllBytes($file)
      foreach ($byte in $bytes) { if ($byte -gt 127) { throw ("{0} contains non-ASCII bytes; keep bootstrap scripts ASCII-safe." -f $file) } }
    }
  }

  Invoke-Test 'missing Node.js stops safely with instructions' {
    $local = New-TestLocalData
    $result = Invoke-FailureScenario -Overrides @{ 'Path' = $SystemOnlyPath } -Pattern 'Node\.js 22 or newer is required' -Local $local -ExpectNoInstallRoot
    Assert-Match $result.Output 'https://nodejs\.org' 'missing Node message should point to nodejs.org'
  }

  Invoke-Test 'Node.js below version 22 is rejected' {
    $local = New-TestLocalData
    $fake = New-FakeBin -NodeVersionLine 'v20.19.0' -NoNpm
    Invoke-FailureScenario -Overrides @{ 'Path' = ($fake + ';' + $SystemOnlyPath) } -Pattern 'Node\.js 22 or newer is required.*v20\.19\.0|v20\.19\.0.*Node\.js 22 or newer' -Local $local -ExpectNoInstallRoot | Out-Null
  }

  Invoke-Test 'unsupported architecture is rejected' {
    $local = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'PROCESSOR_ARCHITECTURE' = 'ARM64'; 'PROCESSOR_ARCHITEW6432' = $null } -Pattern 'Unsupported architecture|AMD64|x64' -Local $local -ExpectNoInstallRoot | Out-Null
  }

  Invoke-Test 'missing npm stops safely with instructions' {
    $local = New-TestLocalData
    $fake = New-FakeBin -NodeVersionLine 'v24.0.0' -NoNpm
    $result = Invoke-FailureScenario -Overrides @{ 'Path' = ($fake + ';' + $SystemOnlyPath) } -Pattern 'npm was not found' -Local $local -ExpectNoInstallRoot
    Assert-Match $result.Output 'Node\.js' 'missing npm message should mention Node.js'
  }

  Invoke-Test 'release not found (HTTP 404) is reported clearly' {
    $local = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'http404' } -Pattern 'No published GitHub release was found|HTTP 404' -Local $local -ExpectNoInstallRoot | Out-Null
  }

  Invoke-Test 'GitHub API rate limit is reported with reset guidance' {
    $local = New-TestLocalData
    $result = Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'rate-limit' } -Pattern 'rate limit exceeded' -Local $local -ExpectNoInstallRoot
    Assert-Match $result.Output 'Try again after|retry later|pinned version' 'rate limit message should suggest when or how to retry'
  }

  Invoke-Test 'transient GitHub API failure is retried and then succeeds' {
    Set-TestUserPath $BaselineUserPath
    $local = New-TestLocalData
    $prefix = Get-PrefixForLocalData $local
    $reqLog = Join-Path $TmpRoot ('retry-request-' + [guid]::NewGuid().ToString('N') + '.log')
    $envTable = New-ChildEnv -LocalAppData $local -ApiMode 'transient-then-ok' -RequestLog $reqLog
    $result = Invoke-Harness $envTable
    Assert-Equal 0 $result.ExitCode ("transient API retry install failed: " + $result.Output)
    Assert-Match $result.Output 'GitHub Releases API request failed \(HTTP 503\); retrying in 1 second\(s\)' 'transient retry notice missing'
    Assert-Match $result.Output ('Latest stable release: v' + [regex]::Escape($script:FixtureVersion)) 'latest release line missing after retry'
    $requests = @([IO.File]::ReadAllLines($reqLog))
    Assert-True ($requests.Count -ge 2) 'installer should retry the GitHub API request'
    Assert-Equal ($prefix + ';' + $BaselineUserPath) (Get-TestUserPath) 'PATH mismatch after retried install'
  }

  Invoke-Test 'persistent GitHub API server error fails after retries and cleans up' {
    $local = New-TestLocalData
    $result = Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'server-error' } -Pattern 'GitHub Releases API request failed with HTTP 500 after 3 attempts' -Local $local -ExpectNoInstallRoot
    Assert-Match $result.Output 'retrying in 1 second\(s\)' 'first retry attempt was not reported'
    Assert-Match $result.Output 'retrying in 2 second\(s\)' 'second retry attempt was not reported'
  }

  Invoke-Test 'missing required release asset is rejected' {
    $local = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'missing-checksum-asset' } -Pattern "missing required asset 'fix-storage-windows\.tgz\.sha256'" -Local $local -ExpectNoInstallRoot | Out-Null
  }

  Invoke-Test 'zero-size and not-fully-uploaded assets are rejected' {
    $local = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'zero-size' } -Pattern 'zero size' -Local $local -ExpectNoInstallRoot | Out-Null
    $local2 = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'starter-state' } -Pattern "not fully uploaded" -Local $local2 -ExpectNoInstallRoot | Out-Null
  }

  Invoke-Test 'unexpected asset download host is rejected' {
    $local = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'wrong-url' } -Pattern 'unexpected download URL' -Local $local -ExpectNoInstallRoot | Out-Null
  }

  Invoke-Test 'draft and prerelease are not installed by the default latest lookup' {
    $local = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'draft' } -Pattern 'draft' -Local $local -ExpectNoInstallRoot | Out-Null
    $local2 = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'prerelease' } -Pattern 'prerelease' -Local $local2 -ExpectNoInstallRoot | Out-Null
  }

  Invoke-Test 'corrupt download is rejected and temporary files are cleaned up' {
    $local = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_DOWNLOAD_MODE' = 'bad-tarball' } -Pattern 'does not match the release asset size|SHA-256 verification failed' -Local $local -ExpectNoInstallRoot | Out-Null
    $after = Get-TempInstallDirs
    foreach ($dir in $after) { if ($originalTempInstallDirs -notcontains $dir) { throw ("installer left a temporary directory behind: " + $dir) } }
  }

  Invoke-Test 'incorrect SHA-256 is rejected' {
    $local = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_DOWNLOAD_MODE' = 'wrong-hash' } -Pattern 'SHA-256 verification failed' -Local $local -ExpectNoInstallRoot | Out-Null
  }

  Invoke-Test 'malformed checksum file is rejected' {
    $local = New-TestLocalData
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_DOWNLOAD_MODE' = 'malformed-checksum' } -Pattern 'checksum file is malformed' -Local $local -ExpectNoInstallRoot | Out-Null
  }

  Invoke-Test 'missing or empty checksum file is rejected' {
    $local = New-TestLocalData
    $result = Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_DOWNLOAD_MODE' = 'empty-checksum' } -Pattern 'Failed to download fix-storage-windows\.tgz\.sha256|checksum' -Local $local -ExpectNoInstallRoot
    Assert-Match $result.Output 'empty|Failed to download' 'empty checksum download should fail clearly'
  }

  Invoke-Test 'invalid pinned version is rejected before contacting GitHub' {
    $local = New-TestLocalData
    $log = Join-Path $TmpRoot ('request-log-' + [guid]::NewGuid().ToString('N') + '.txt')
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_VERSION' = 'not-a-version'; 'FIX_STORAGE_TEST_REQUEST_LOG' = $log } -Pattern 'Invalid FIX_STORAGE_VERSION' -Local $local -ExpectNoInstallRoot | Out-Null
    Assert-True (-not (Test-Path -LiteralPath $log)) 'invalid pinned version should not call the GitHub API'
  }

  Invoke-Test 'incomplete existing package directory warns and is preserved on failure' {
    $local = New-TestLocalData
    $prefix = Get-PrefixForLocalData $local
    $incomplete = Join-Path $prefix 'node_modules\fix-storage-windows'
    [void][IO.Directory]::CreateDirectory($incomplete)
    [IO.File]::WriteAllText((Join-Path $incomplete 'package.json'), '{not-json', [Text.Encoding]::ASCII)
    Invoke-FailureScenario -Overrides @{ 'FIX_STORAGE_TEST_API_MODE' = 'http404' } -Pattern 'incomplete or not a verified fix-storage-windows package' -Local $local | Out-Null
    Assert-True (Test-Path -LiteralPath $incomplete -PathType Container) 'pre-existing incomplete directory must not be deleted on failure'
  }

  Invoke-Test 'failed npm install reports failure, rolls back new prefix, leaves PATH unchanged and cleans temporary files' {
    $local = New-TestLocalData
    $fake = New-FakeBin -NodeVersionLine 'v24.0.0' -FailNpmInstall
    $result = Invoke-FailureScenario -Overrides @{ 'Path' = ($fake + ';' + $SystemOnlyPath) } -Pattern 'npm install failed with exit code 1' -Local $local -ExpectNoInstallRoot
    Assert-Match $result.Output 'Installing dependencies with npm; this may take a moment' 'npm progress notice missing'
    $after = Get-TempInstallDirs
    foreach ($dir in $after) { if ($originalTempInstallDirs -notcontains $dir) { throw ("installer left a temporary directory behind: " + $dir) } }
  }

  Invoke-Test 'successful installation, verification, PATH update and competing command precedence' {
    $local = New-TestLocalData
    Set-TestUserPath $BaselineUserPath
    $competingDir = Join-Path $TmpRoot ('competing-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($competingDir)
    $competingShim = Join-Path $competingDir 'fix-storage.cmd'
    [IO.File]::WriteAllText($competingShim, "@echo off`r`necho competing fix-storage`r`nexit /b 0`r`n", [Text.Encoding]::ASCII)
    $envTable = New-ChildEnv -LocalAppData $local -Path ($competingDir + ';' + $SafePath)
    $result = Invoke-Harness $envTable
    Assert-Equal 0 $result.ExitCode ("installer exited with error: " + $result.Output)
    $prefix = Get-PrefixForLocalData $local
    Assert-Match $result.Output ("Latest stable release: v" + [regex]::Escape($script:FixtureVersion)) 'latest release line missing'
    Assert-Match $result.Output ("SHA-256 verified: " + [regex]::Escape($script:FixtureHash)) 'verified hash missing from output'
    Assert-Match $result.Output 'Release archive identity confirmed' 'archive identity confirmation missing'
    Assert-Match $result.Output 'fix-storage --help succeeded' 'help verification missing'
    Assert-Match $result.Output 'fix-storage --demo succeeded' 'demo verification missing'
    Assert-Match $result.Output 'fix-storage --version succeeded' 'version verification missing'
    Assert-Match $result.Output 'fix-storage --doctor succeeded' 'doctor verification missing'
    Assert-Match $result.Output 'Prepared fix-storage\.cmd shim \(works with any PowerShell execution policy\)' 'PowerShell shim compatibility step missing'
    Assert-Match $result.Output 'Command resolves to: .*fix-storage\.cmd' 'resolved command should be the cmd shim'
    Assert-Match $result.Output 'Rust scanner:\s+verified' 'Rust scanner verification missing'
    Assert-Match $result.Output ([regex]::Escape($competingShim)) 'competing command path was not reported'
    Assert-Match $result.Output 'takes precedence' 'precedence explanation missing'
    Assert-Equal ($prefix + ';' + $BaselineUserPath) (Get-TestUserPath) 'user PATH should have the install prefix prepended exactly once'

    $installedJson = [IO.Path]::Combine([IO.Path]::Combine([IO.Path]::Combine($prefix, 'node_modules'), 'fix-storage-windows'), 'package.json')
    Assert-True (Test-Path -LiteralPath $installedJson -PathType Leaf) 'installed package.json missing'
    $installed = [IO.File]::ReadAllText($installedJson) | ConvertFrom-Json
    Assert-Equal $script:FixtureVersion ([string]$installed.version) 'installed version mismatch'
    foreach ($leaf in @('fix-storage.cmd', 'fix-storage')) {
      Assert-True (Test-Path -LiteralPath (Join-Path $prefix $leaf) -PathType Leaf) ("missing shim: " + $leaf)
    }
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $prefix 'fix-storage.ps1'))) 'fix-storage.ps1 shim should be removed so fix-storage.cmd resolves under restrictive execution policies'
    $scanner = [IO.Path]::Combine([IO.Path]::Combine([IO.Path]::Combine([IO.Path]::Combine([IO.Path]::Combine($prefix, 'node_modules'), 'fix-storage-windows'), 'bin'), 'rust'), 'fix-storage-scanner-rust.exe')
    Assert-True (Test-Path -LiteralPath $scanner -PathType Leaf) 'bundled Rust scanner missing from installed package'

    $newTerminalPath = $prefix + ';' + $SafePath
    # Invoke-NewTerminalCommand uses -ExecutionPolicy Restricted, matching a fresh Windows PowerShell session.
    $help = Invoke-NewTerminalCommand -PathValue $newTerminalPath -CommandText 'fix-storage --help'
    Assert-Equal 0 $help.ExitCode ("fix-storage --help failed in a new terminal: " + $help.Output)
    Assert-Match $help.Output 'READ-ONLY' 'new terminal help output missing READ-ONLY'
    $demo = Invoke-NewTerminalCommand -PathValue $newTerminalPath -CommandText 'fix-storage --demo'
    Assert-Equal 0 $demo.ExitCode ("fix-storage --demo failed in a new terminal: " + $demo.Output)
    Assert-Match $demo.Output 'READ-ONLY' 'new terminal demo output missing READ-ONLY'
    Assert-Match $demo.Output '261\.2 GB' 'new terminal demo output missing synthetic demo data'
    $versionResult = Invoke-NewTerminalCommand -PathValue $newTerminalPath -CommandText 'fix-storage --version'
    Assert-Equal 0 $versionResult.ExitCode ("fix-storage --version failed in a new terminal: " + $versionResult.Output)
    Assert-Match $versionResult.Output ('^fix-storage-windows ' + [regex]::Escape($script:FixtureVersion)) 'new terminal --version output mismatch'

    $script:Lifecycle = @{ Local = $local; Prefix = $prefix; CompetingDir = $competingDir }
  }

  Invoke-Test 'repeated installation is harmless and does not duplicate PATH' {
    Assert-True ($null -ne $script:Lifecycle) 'lifecycle installation state is missing'
    $prefix = $script:Lifecycle.Prefix
    # Pre-seed an equivalent PATH entry with a trailing slash to prove deduplication.
    $seeded = $prefix + '\' + ';' + $BaselineUserPath
    Set-TestUserPath $seeded
    $envTable = New-ChildEnv -LocalAppData $script:Lifecycle.Local
    $result = Invoke-Harness $envTable
    Assert-Equal 0 $result.ExitCode ("repeat installer failed: " + $result.Output)
    Assert-Match $result.Output 'reinstalled \(already up to date\)' 'repeat install did not report up-to-date state'
    Assert-True ($result.Output -notmatch 'Other fix-storage commands detected') 'clean reinstall must not report competing commands'
    Assert-Match $result.Output 'Command resolves to: .*fix-storage\.cmd' 'repeat install should resolve the cmd shim'
    Assert-Equal $seeded (Get-TestUserPath) 'repeat install must not add a duplicate or rewrite existing PATH entries'
    $entries = @((Get-TestUserPath) -split ';' | Where-Object { $_ -match 'FixStorageWindows' })
    Assert-Equal 1 $entries.Count 'PATH contains duplicate installation entries'
    $script:Lifecycle.Prefix = $prefix
  }

  Invoke-Test 'updating an older installation replaces the package and reports the transition' {
    Assert-True ($null -ne $script:Lifecycle) 'lifecycle installation state is missing'
    $prefix = $script:Lifecycle.Prefix
    $installedJson = [IO.Path]::Combine([IO.Path]::Combine([IO.Path]::Combine($prefix, 'node_modules'), 'fix-storage-windows'), 'package.json')
    $installed = [IO.File]::ReadAllText($installedJson) | ConvertFrom-Json
    $installed.version = '0.0.1'
    [IO.File]::WriteAllText($installedJson, ($installed | ConvertTo-Json -Depth 20), [Text.Encoding]::UTF8)
    Set-TestUserPath ($prefix + ';' + $BaselineUserPath)
    $envTable = New-ChildEnv -LocalAppData $script:Lifecycle.Local
    $result = Invoke-Harness $envTable
    Assert-Equal 0 $result.ExitCode ("update installer failed: " + $result.Output)
    Assert-Match $result.Output 'Existing installation detected: fix-storage-windows 0\.0\.1' 'older version was not detected'
    Assert-Match $result.Output ('updated: 0\.0\.1 -> ' + [regex]::Escape($script:FixtureVersion)) 'update transition was not reported'
    $after = [IO.File]::ReadAllText($installedJson) | ConvertFrom-Json
    Assert-Equal $script:FixtureVersion ([string]$after.version) 'installed package was not updated to the fixture version'
    Assert-Equal ($prefix + ';' + $BaselineUserPath) (Get-TestUserPath) 'update must not duplicate PATH entries'
  }

  Invoke-Test 'uninstall preserves unexpected contents and unrelated files, then cleans up when empty' {
    Assert-True ($null -ne $script:Lifecycle) 'lifecycle installation state is missing'
    $prefix = $script:Lifecycle.Prefix
    $local = $script:Lifecycle.Local
    $packageDir = [IO.Path]::Combine([IO.Path]::Combine([IO.Path]::Combine($prefix, 'node_modules'), 'fix-storage-windows'), 'package.json')
    Assert-True (Test-Path -LiteralPath $packageDir -PathType Leaf) 'lifecycle package is not installed'
    $keepFile = Join-Path $prefix 'keep-me.txt'
    [IO.File]::WriteAllText($keepFile, 'unexpected user/other content')
    $otherPkgDir = [IO.Path]::Combine([IO.Path]::Combine([IO.Path]::Combine($prefix, 'node_modules'), 'other-pkg'), 'package.json')
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $otherPkgDir))
    [IO.File]::WriteAllText($otherPkgDir, '{"name":"other-pkg","version":"1.0.0"}')
    $userReport = Join-Path $TmpRoot 'user-report.txt'
    [IO.File]::WriteAllText($userReport, 'keep this report')
    $legacyPs1Shim = Join-Path $prefix 'fix-storage.ps1'
    [IO.File]::WriteAllText($legacyPs1Shim, "# fix-storage-windows legacy PowerShell shim`r`n", [Text.Encoding]::ASCII)

    $envTable = New-ChildEnv -LocalAppData $local -ScriptPath $UninstallScript -ApiMode 'ok' -DownloadMode 'ok'
    $envTable['FIX_STORAGE_TEST_MOCK_NETWORK'] = '0'
    $result = Invoke-Harness $envTable
    Assert-Equal 0 $result.ExitCode ("uninstall failed: " + $result.Output)
    $installedDir = [IO.Path]::Combine([IO.Path]::Combine($prefix, 'node_modules'), 'fix-storage-windows')
    Assert-True (-not (Test-Path -LiteralPath $installedDir)) 'package directory was not removed'
    foreach ($leaf in @('fix-storage.cmd', 'fix-storage.ps1', 'fix-storage')) {
      Assert-True (-not (Test-Path -LiteralPath (Join-Path $prefix $leaf))) ("shim was not removed: " + $leaf)
    }
    Assert-True (-not (Test-Path -LiteralPath $legacyPs1Shim)) 'legacy owned fix-storage.ps1 shim was not removed'
    Assert-True (Test-Path -LiteralPath $keepFile -PathType Leaf) 'unexpected file was deleted'
    Assert-True (Test-Path -LiteralPath $otherPkgDir -PathType Leaf) 'unrelated package was deleted'
    Assert-True (Test-Path -LiteralPath $userReport -PathType Leaf) 'user report file was deleted'
    Assert-True (Test-Path -LiteralPath $prefix -PathType Container) 'install directory with other contents was deleted'
    Assert-Match $result.Output 'other items|not deleted|Keeping the installation directory in PATH' 'unexpected-contents warning missing'
    Assert-Match $result.Output 'Removed 3 owned command shim\(s\) with the npm package' 'npm-removed shim notice missing'
    Assert-Match $result.Output 'Shims removed:\s+3' 'uninstall shim summary should include npm-removed shims'
    Assert-True ((Get-TestUserPath).IndexOf($prefix, [StringComparison]::OrdinalIgnoreCase) -ge 0) 'PATH entry should be kept while other items remain'

    $customShim = Join-Path $prefix 'fix-storage.cmd'
    [IO.File]::WriteAllText($customShim, "@echo off`r`necho custom unrelated wrapper`r`nexit /b 0`r`n", [Text.Encoding]::ASCII)
    Remove-Item -LiteralPath $keepFile -Force
    Remove-Item -LiteralPath (Split-Path -Parent $otherPkgDir) -Recurse -Force
    $result2 = Invoke-Harness $envTable
    Assert-Equal 0 $result2.ExitCode ("second uninstall failed: " + $result2.Output)
    Assert-True (Test-Path -LiteralPath $customShim -PathType Leaf) 'unrelated custom fix-storage.cmd was deleted'
    Assert-Match $result2.Output 'does not look like a fix-storage-windows shim and was left in place' 'non-owned shim warning missing'
    Assert-True (Test-Path -LiteralPath $prefix -PathType Container) 'install directory with a custom shim was deleted'
    Assert-True ((Get-TestUserPath).IndexOf($prefix, [StringComparison]::OrdinalIgnoreCase) -ge 0) 'PATH entry should be kept while a custom shim remains'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $prefix 'node_modules'))) 'empty node_modules directory was not removed'

    Remove-Item -LiteralPath $customShim -Force
    $result3 = Invoke-Harness $envTable
    Assert-Equal 0 $result3.ExitCode ("third uninstall failed: " + $result3.Output)
    Assert-True (-not (Test-Path -LiteralPath $prefix)) 'empty installation directory was not removed'
    Assert-Equal $BaselineUserPath (Get-TestUserPath) 'PATH was not restored to baseline after removing the installation'
    Assert-True (Test-Path -LiteralPath $userReport -PathType Leaf) 'user report file was deleted during uninstall'
  }

  Invoke-Test 'uninstall falls back to direct verified removal when npm uninstall fails with stderr output' {
    Set-TestUserPath $BaselineUserPath
    $local = New-TestLocalData
    $prefix = Get-PrefixForLocalData $local
    $installEnv = New-ChildEnv -LocalAppData $local
    $installResult = Invoke-Harness $installEnv
    Assert-Equal 0 $installResult.ExitCode ("install for uninstall fallback test failed: " + $installResult.Output)
    Assert-Equal ($prefix + ';' + $BaselineUserPath) (Get-TestUserPath) 'install PATH mismatch before fallback uninstall'

    $fake = New-FakeBin -NodeVersionLine 'v24.0.0'
    $failNpm = "@echo off`r`nif `"%~1`"==`"--version`" (`r`n  echo 11.0.0`r`n  exit /b 0`r`n)`r`necho npm ERR! simulated warning 1>&2`r`nexit /b 1`r`n"
    [IO.File]::WriteAllText((Join-Path $fake 'npm.cmd'), $failNpm, [Text.Encoding]::ASCII)

    $uninstallEnv = New-ChildEnv -LocalAppData $local -Path ($fake + ';' + $SystemOnlyPath) -ScriptPath $UninstallScript
    $uninstallEnv['FIX_STORAGE_TEST_MOCK_NETWORK'] = '0'
    $result = Invoke-Harness $uninstallEnv
    Assert-Equal 0 $result.ExitCode ("uninstall fallback failed: " + $result.Output)
    Assert-Match $result.Output 'npm uninstall failed \(exit code 1\); removing the verified package directory directly' 'fallback warning missing'
    Assert-Match $result.Output 'simulated warning' 'npm stderr output was not included in the fallback warning'
    Assert-Match $result.Output 'Shims removed:\s+2' 'fallback uninstall shim summary mismatch'
    Assert-True (-not (Test-Path -LiteralPath $prefix)) 'prefix was not removed by direct fallback'
    Assert-Equal $BaselineUserPath (Get-TestUserPath) 'PATH was not restored after fallback uninstall'
  }

  Invoke-Test 'pinned version installation uses the tag endpoint, and uninstall works without npm or Node' {
    Set-TestUserPath $BaselineUserPath
    $local = New-TestLocalData
    $prefix = Get-PrefixForLocalData $local
    $reqLog = Join-Path $TmpRoot ('pinned-request-' + [guid]::NewGuid().ToString('N') + '.log')
    $dlLog = Join-Path $TmpRoot ('pinned-download-' + [guid]::NewGuid().ToString('N') + '.log')
    $envTable = New-ChildEnv -LocalAppData $local -RequestLog $reqLog -DownloadLog $dlLog -PinnedVersion $script:FixtureVersion
    $result = Invoke-Harness $envTable
    Assert-Equal 0 $result.ExitCode ("pinned install failed: " + $result.Output)
    Assert-Match $result.Output ('Pinned release: v' + [regex]::Escape($script:FixtureVersion)) 'pinned release line missing'
    Assert-True ($result.Output -notmatch 'Other fix-storage commands detected') 'clean pinned install must not report competing commands'
    Assert-Match $result.Output 'fix-storage --version succeeded' 'pinned install version verification missing'
    Assert-Match $result.Output 'fix-storage --doctor succeeded' 'pinned install doctor verification missing'
    $requests = [IO.File]::ReadAllText($reqLog)
    Assert-Match $requests ('/repos/mdsahilnoob/fix-storage-windows/releases/tags/v' + [regex]::Escape($script:FixtureVersion)) 'pinned install did not use the tag endpoint'
    $downloads = [IO.File]::ReadAllText($dlLog)
    Assert-Match $downloads ('https://github\.com/mdsahilnoob/fix-storage-windows/releases/download/v' + [regex]::Escape($script:FixtureVersion) + '/fix-storage-windows\.tgz') 'tarball download URL mismatch'
    Assert-Match $downloads ('/fix-storage-windows\.tgz\.sha256') 'checksum download URL missing'
    Assert-Equal ($prefix + ';' + $BaselineUserPath) (Get-TestUserPath) 'pinned install PATH mismatch'

    $uninstallEnv = New-ChildEnv -LocalAppData $local -Path $SystemOnlyPath -ScriptPath $UninstallScript
    $uninstallEnv['FIX_STORAGE_TEST_MOCK_NETWORK'] = '0'
    $uninstallResult = Invoke-Harness $uninstallEnv
    Assert-Equal 0 $uninstallResult.ExitCode ("uninstall without npm failed: " + $uninstallResult.Output)
    Assert-Match $uninstallResult.Output 'npm was not found|directly' 'manual fallback notice missing'
    Assert-Match $uninstallResult.Output 'Shims removed:\s+2' 'manual uninstall shim summary mismatch'
    Assert-True (-not (Test-Path -LiteralPath $prefix)) 'pinned installation directory was not removed'
    Assert-Equal $BaselineUserPath (Get-TestUserPath) 'PATH was not restored after pinned uninstall'
  }

  if ($script:Failures.Count -gt 0) {
    Write-Host ''
    Write-Host ("{0} installer test(s) failed; {1} passed." -f $script:Failures.Count, $script:Passed) -ForegroundColor Red
    foreach ($failure in $script:Failures) { Write-Host ('  - ' + $failure) -ForegroundColor Red }
    $exitCode = 1
  } else {
    Write-Host ''
    Write-Host ("All {0} installer tests passed." -f $script:Passed) -ForegroundColor Green
    $exitCode = 0
  }
} catch {
  Write-Host ''
  Write-Host ('Installer test harness failed: ' + $_.Exception.Message) -ForegroundColor Red
  $exitCode = 1
} finally {
  try {
    [Environment]::SetEnvironmentVariable('Path', $OriginalUserPath, 'User')
  } catch { }
  if (Test-Path -LiteralPath $TmpRoot) {
    Remove-Item -LiteralPath $TmpRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}

exit $exitCode
