# Smoke-test an already-packed fix-storage-windows release archive.
# Installs the archive with npm into a disposable per-user prefix, verifies
# the command shim, demo/help output, bundled Rust scanner manifest and
# production dependencies, then removes the disposable prefix.
#
# This script never performs a real drive scan.

[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$TarballPath,
  [string]$ExpectedVersion = ''
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Fail {
  param([string]$Message)
  throw ("smoke test failed: " + $Message)
}

function Get-Prop {
  param($Object, [string]$Name)
  if ($null -eq $Object) { return $null }
  if ($Object -is [System.Collections.IDictionary]) {
    if ($Object.Contains($Name)) { return $Object[$Name] }
    return $null
  }
  $property = $Object.PSObject.Properties[$Name]
  if ($null -eq $property) { return $null }
  return $property.Value
}

function Get-ApplicationPath {
  param([string]$Name)
  $command = Get-Command -Name $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($null -eq $command) { return $null }
  return [string]$command.Source
}

$tarball = [IO.Path]::GetFullPath($TarballPath)
if (-not (Test-Path -LiteralPath $tarball -PathType Leaf)) { Fail "tarball not found: $tarball" }
if (-not [Environment]::Is64BitProcess) { Fail 'run this smoke test from 64-bit PowerShell' }

$nodePath = Get-ApplicationPath 'node'
$npmPath = Get-ApplicationPath 'npm'
if ($null -eq $nodePath) { Fail 'node.exe was not found in PATH' }
if ($null -eq $npmPath) { Fail 'npm.cmd was not found in PATH' }

$oldPath = $env:Path
$tempRoot = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'fix-storage-package-smoke-' + [guid]::NewGuid().ToString('N'))
$prefix = [IO.Path]::Combine($tempRoot, 'prefix')
$cacheDir = [IO.Path]::Combine($tempRoot, 'npm-cache')
$emptyUserConfig = [IO.Path]::Combine($tempRoot, 'empty.npmrc')
$oldCache = $env:npm_config_cache
$oldUserConfig = $env:npm_config_userconfig
$oldUpdateNotifier = $env:npm_config_update_notifier
$oldFund = $env:npm_config_fund
$oldAudit = $env:npm_config_audit

try {
  [void][IO.Directory]::CreateDirectory($tempRoot)
  [void][IO.Directory]::CreateDirectory($cacheDir)
  [IO.File]::WriteAllText($emptyUserConfig, '')

  $nodeDir = Split-Path -Parent $nodePath
  $npmDir = Split-Path -Parent $npmPath
  $pathParts = @($nodeDir, $npmDir, (Join-Path $env:SystemRoot 'System32'), $env:SystemRoot, (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0'))
  $restricted = @()
  foreach ($part in $pathParts) {
    if (-not [string]::IsNullOrWhiteSpace($part)) {
      $known = $false
      foreach ($existing in $restricted) { if ([string]::Equals($existing, $part, [StringComparison]::OrdinalIgnoreCase)) { $known = $true; break } }
      if (-not $known) { $restricted += $part }
    }
  }
  $restrictedPath = $restricted -join ';'
  $env:Path = $restrictedPath
  $env:npm_config_cache = $cacheDir
  $env:npm_config_userconfig = $emptyUserConfig
  $env:npm_config_update_notifier = 'false'
  $env:npm_config_fund = 'false'
  $env:npm_config_audit = 'false'

  foreach ($tool in @('pnpm', 'cargo', 'rustc')) {
    $found = Get-Command -Name $tool -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $found) { Fail "smoke test environment unexpectedly has $tool on PATH: $($found.Source)" }
  }

  $installOutput = (& $npmPath install --global --prefix $prefix --no-audit --no-fund $tarball 2>&1 | Out-String)
  if ($LASTEXITCODE -ne 0) { Fail ("npm install failed with exit code {0}: {1}" -f $LASTEXITCODE, $installOutput.Trim()) }

  $packageDir = [IO.Path]::Combine([IO.Path]::Combine($prefix, 'node_modules'), 'fix-storage-windows')
  $packageJson = [IO.Path]::Combine($packageDir, 'package.json')
  if (-not (Test-Path -LiteralPath $packageJson -PathType Leaf)) { Fail "installed package.json missing: $packageJson" }
  $package = [IO.File]::ReadAllText($packageJson) | ConvertFrom-Json
  $name = [string](Get-Prop $package 'name')
  $version = [string](Get-Prop $package 'version')
  if ($name -cne 'fix-storage-windows') { Fail "unexpected installed package name: $name" }
  if (-not [string]::IsNullOrWhiteSpace($ExpectedVersion) -and $version -cne $ExpectedVersion) { Fail "installed version $version does not match expected $ExpectedVersion" }

  foreach ($leaf in @('fix-storage.cmd', 'fix-storage.ps1', 'fix-storage')) {
    $shim = [IO.Path]::Combine($prefix, $leaf)
    if (-not (Test-Path -LiteralPath $shim -PathType Leaf)) { Fail "npm did not create expected shim: $shim" }
  }

  foreach ($dep in @('bin', 'dist', 'README.md', 'LICENSE', 'package.json')) {
    $item = [IO.Path]::Combine($packageDir, $dep)
    if (-not (Test-Path -LiteralPath $item)) { Fail "installed package is missing $dep" }
  }
  foreach ($dep in @('bin/fix-storage.cjs', 'dist/main-windows.js', 'dist/plain.js', 'bin/rust/manifest.json', 'bin/rust/fix-storage-scanner-rust.exe')) {
    $item = [IO.Path]::Combine($packageDir, ($dep -replace '/', '\'))
    if (-not (Test-Path -LiteralPath $item -PathType Leaf)) { Fail "installed package is missing $dep" }
  }
  foreach ($depName in @('ink', 'react')) {
    $depJson = [IO.Path]::Combine([IO.Path]::Combine($packageDir, 'node_modules'), [IO.Path]::Combine($depName, 'package.json'))
    if (-not (Test-Path -LiteralPath $depJson -PathType Leaf)) { Fail "production dependency is missing: $depName" }
  }

  $shim = [IO.Path]::Combine($prefix, 'fix-storage.cmd')
  $env:Path = $prefix + ';' + $restrictedPath
  $resolved = Get-Command -Name 'fix-storage' -All -CommandType Application,ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($null -eq $resolved) { Fail 'fix-storage command was not discoverable after adding the prefix to PATH' }
  $resolvedSource = [string]$resolved.Source
  $expectedPrefix = $prefix.TrimEnd('\') + '\'
  if (-not $resolvedSource.StartsWith($expectedPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    Fail "fix-storage resolves to $resolvedSource instead of $prefix"
  }

  $helpOutput = (& $shim --help 2>&1 | Out-String)
  $helpCode = $LASTEXITCODE
  if ($helpCode -ne 0) { Fail "fix-storage --help exited $helpCode" }
  if ($helpOutput -notmatch 'READ-ONLY') { Fail 'help output is missing the READ-ONLY notice' }

  $demoOutput = (& $shim --demo 2>&1 | Out-String)
  $demoCode = $LASTEXITCODE
  if ($demoCode -ne 0) { Fail "fix-storage --demo exited $demoCode" }
  if ($demoOutput -notmatch 'READ-ONLY') { Fail 'demo output is missing the READ-ONLY notice' }
  if ($demoOutput -notmatch '261\.2 GB') { Fail 'demo output did not contain synthetic demo data' }

  $versionOutput = (& $shim --version 2>&1 | Out-String).Trim()
  $versionCode = $LASTEXITCODE
  if ($versionCode -ne 0) { Fail "fix-storage --version exited $versionCode" }
  if ($versionOutput -cne ("fix-storage-windows " + $version)) { Fail "unexpected --version output: $versionOutput" }

  $doctorOutput = (& $shim --doctor 2>&1 | Out-String)
  $doctorCode = $LASTEXITCODE
  if ($doctorCode -ne 0) { Fail "fix-storage --doctor exited $doctorCode" }
  if ($doctorOutput -notmatch 'READ-ONLY') { Fail 'doctor output is missing the READ-ONLY notice' }
  if ($doctorOutput.IndexOf($packageDir, [StringComparison]::OrdinalIgnoreCase) -lt 0) { Fail 'doctor output is missing the installed package directory' }

  $rustDir = [IO.Path]::Combine([IO.Path]::Combine($packageDir, 'bin'), 'rust')
  $scanner = [IO.Path]::Combine($rustDir, 'fix-storage-scanner-rust.exe')
  $manifestPath = [IO.Path]::Combine($rustDir, 'manifest.json')
  $manifest = [IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json
  $manifestName = [string](Get-Prop $manifest 'name')
  $manifestVersion = [string](Get-Prop $manifest 'version')
  $manifestHash = [string](Get-Prop $manifest 'sha256')
  $manifestSize = [int64](Get-Prop $manifest 'size')
  if ($manifestName -cne 'fix-storage-scanner-rust') { Fail "unexpected Rust manifest name: $manifestName" }
  $actualHash = (Get-FileHash -LiteralPath $scanner -Algorithm SHA256).Hash
  $actualSize = (Get-Item -LiteralPath $scanner).Length
  if ($actualHash -ine $manifestHash) { Fail ("Rust scanner SHA-256 does not match manifest: {0} vs {1}" -f $actualHash, $manifestHash) }
  if ($actualSize -ne $manifestSize) { Fail ("Rust scanner size does not match manifest: {0} vs {1}" -f $actualSize, $manifestSize) }
  $scannerVersionOutput = (& $scanner --version 2>&1 | Out-String).Trim()
  if ($LASTEXITCODE -ne 0) { Fail "bundled Rust scanner --version exited $LASTEXITCODE" }
  if ($scannerVersionOutput -notmatch ('^fix-storage-scanner-rust\s+' + [regex]::Escape($manifestVersion) + '$')) {
    Fail "unexpected Rust scanner version output: $scannerVersionOutput"
  }

  Write-Host ("package smoke test passed: fix-storage-windows {0}; command {1}; Rust scanner {2}" -f $version, $resolvedSource, $manifestVersion)
} finally {
  $env:Path = $oldPath
  if ($null -eq $oldCache) { [Environment]::SetEnvironmentVariable('npm_config_cache', $null, 'Process') } else { $env:npm_config_cache = $oldCache }
  if ($null -eq $oldUserConfig) { [Environment]::SetEnvironmentVariable('npm_config_userconfig', $null, 'Process') } else { $env:npm_config_userconfig = $oldUserConfig }
  if ($null -eq $oldUpdateNotifier) { [Environment]::SetEnvironmentVariable('npm_config_update_notifier', $null, 'Process') } else { $env:npm_config_update_notifier = $oldUpdateNotifier }
  if ($null -eq $oldFund) { [Environment]::SetEnvironmentVariable('npm_config_fund', $null, 'Process') } else { $env:npm_config_fund = $oldFund }
  if ($null -eq $oldAudit) { [Environment]::SetEnvironmentVariable('npm_config_audit', $null, 'Process') } else { $env:npm_config_audit = $oldAudit }
  if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
