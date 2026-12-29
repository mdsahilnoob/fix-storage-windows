# fix-storage-windows per-user installer
#
# Official one-line install / update (Windows PowerShell 5.1+ or PowerShell 7+):
#   irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex
#
# Optional pinned version:
#   $env:FIX_STORAGE_VERSION = "0.1.2"
#   irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex
#
# The installer downloads the latest published GitHub Release assets
# (fix-storage-windows.tgz and fix-storage-windows.tgz.sha256), verifies SHA-256,
# installs the package for the current user with npm into
# %LOCALAPPDATA%\Programs\FixStorageWindows, and adds that directory to the
# current user's PATH. It never requests administrator rights and never runs a
# real drive scan.
#
# SHA-256 verification detects corrupted or mismatched downloads. It is not
# independent proof of publisher identity if both release assets were
# compromised.

& {
  Set-StrictMode -Version 2.0
  $ErrorActionPreference = 'Stop'

  $RepoOwner = 'mdsahilnoob'
  $RepoName = 'fix-storage-windows'
  $TarballName = 'fix-storage-windows.tgz'
  $ChecksumName = 'fix-storage-windows.tgz.sha256'
  $MinNodeMajor = 22
  $UserAgent = 'fix-storage-windows-installer'
  $VersionPattern = '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$'

  function Write-Step {
    param([string]$Message)
    Write-Host ''
    Write-Host ('==> ' + $Message) -ForegroundColor Cyan
  }

  function Write-Ok {
    param([string]$Message)
    Write-Host ('  OK  ' + $Message) -ForegroundColor Green
  }

  function Write-Notice {
    param([string]$Message)
    Write-Host ('  ' + $Message)
  }

  function Write-WarnLine {
    param([string]$Message)
    Write-Host ('  WARNING: ' + $Message) -ForegroundColor Yellow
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

  function Join-Paths3 {
    param([string]$A, [string]$B, [string]$C)
    return [IO.Path]::Combine([IO.Path]::Combine($A, $B), $C)
  }

  function Assert-WindowsX64 {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
      throw 'fix-storage-windows supports Windows 10/11 x64 only. This installer must be run on Windows.'
    }
    $arch = $env:PROCESSOR_ARCHITECTURE
    $archW6432 = $env:PROCESSOR_ARCHITEW6432
    $effective = $arch
    if (-not [string]::IsNullOrWhiteSpace($archW6432)) { $effective = $archW6432 }
    if (-not [Environment]::Is64BitOperatingSystem) {
      throw 'fix-storage-windows requires 64-bit Windows 10 or Windows 11 (x64).'
    }
    if (-not [Environment]::Is64BitProcess) {
      throw 'fix-storage-windows requires 64-bit PowerShell. Open 64-bit Windows PowerShell or PowerShell 7 and run the installer again.'
    }
    if ([string]::IsNullOrWhiteSpace($effective) -or $effective.ToUpperInvariant() -ne 'AMD64') {
      throw ("Unsupported architecture '{0}'. fix-storage-windows supports Windows x64 (AMD64) only." -f $effective)
    }
  }

  function Get-InstallRoot {
    $local = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($local)) {
      $local = [Environment]::GetFolderPath('LocalApplicationData')
    }
    if ([string]::IsNullOrWhiteSpace($local)) {
      throw 'Could not determine LOCALAPPDATA. Set LOCALAPPDATA to your local application data directory and try again.'
    }
    $fullLocal = [IO.Path]::GetFullPath($local)
    return Join-Paths3 $fullLocal 'Programs' 'FixStorageWindows'
  }

  function Get-ApplicationCommandPath {
    param([string]$Name)
    $command = Get-Command -Name $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $command) { return $null }
    if ($null -eq $command.PSObject.Properties['Source']) { return $null }
    $source = [string]$command.Source
    if ([string]::IsNullOrWhiteSpace($source)) { return $null }
    return $source
  }

  function Invoke-NativeCapture {
    param([string]$FilePath, [string[]]$Arguments)
    $oldPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      $output = (& $FilePath @Arguments 2>&1 | Out-String)
      $code = $LASTEXITCODE
      return @{ Output = $output; ExitCode = $code }
    } finally {
      $ErrorActionPreference = $oldPreference
    }
  }

  function Get-NodeInfo {
    $path = Get-ApplicationCommandPath 'node'
    if ($null -eq $path) {
      throw ("Node.js {0} or newer is required, but 'node' was not found in PATH. Install Node.js from https://nodejs.org/ (choose the LTS release, which includes npm), open a new terminal, and run the installer again." -f $MinNodeMajor)
    }
    $run = Invoke-NativeCapture -FilePath $path -Arguments @('--version')
    $output = $run.Output.Trim()
    $code = $run.ExitCode
    if ($code -ne 0) {
      throw ("Node.js was found at '{0}' but could not be run (exit code {1}): {2}" -f $path, $code, $output)
    }
    if ($output -notmatch '^v?([0-9]+)\.([0-9]+)\.([0-9]+)') {
      throw ("Could not read the Node.js version from '{0}' at '{1}'." -f $output, $path)
    }
    $major = [int]$Matches[1]
    if ($major -lt $MinNodeMajor) {
      throw ("Node.js {0} or newer is required. Detected {1} at '{2}'. Upgrade Node.js from https://nodejs.org/ and run the installer again." -f $MinNodeMajor, $output, $path)
    }
    return @{ Path = $path; Version = $output; Major = $major }
  }

  function Get-NpmInfo {
    $path = Get-ApplicationCommandPath 'npm'
    if ($null -eq $path) {
      throw ("npm was not found in PATH. npm is normally installed with Node.js {0} or newer. Reinstall Node.js from https://nodejs.org/ (with npm included) and run the installer again." -f $MinNodeMajor)
    }
    $run = Invoke-NativeCapture -FilePath $path -Arguments @('--version')
    $output = $run.Output.Trim()
    $code = $run.ExitCode
    if ($code -ne 0) {
      throw ("npm was found at '{0}' but could not be run (exit code {1}): {2}" -f $path, $code, $output)
    }
    if ($output -notmatch '^([0-9]+)\.([0-9]+)\.') {
      throw ("Could not read the npm version from '{0}' at '{1}'." -f $output, $path)
    }
    return @{ Path = $path; Version = $output }
  }

  function Initialize-InstallDirectory {
    param([string]$Path)
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
      throw ("Installation path exists as a file: '{0}'. Remove or rename it and run the installer again." -f $Path)
    }
    if (-not (Test-Path -LiteralPath $Path)) {
      try {
        [void](New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop)
      } catch {
        throw ("Could not create installation directory '{0}': {1}" -f $Path, $_.Exception.Message)
      }
    }
    $probe = [IO.Path]::Combine($Path, '.write-test-' + [guid]::NewGuid().ToString('N'))
    try {
      [IO.File]::WriteAllText($probe, 'fix-storage installer write test')
      Remove-Item -LiteralPath $probe -Force -ErrorAction Stop
    } catch {
      throw ("Installation directory '{0}' is not writable for the current user: {1}" -f $Path, $_.Exception.Message)
    } finally {
      if (Test-Path -LiteralPath $probe) { Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue }
    }
  }

  function Get-ExceptionDataValue {
    param($Exception, [string]$Key)
    if ($null -eq $Exception) { return $null }
    try {
      if ($null -ne $Exception.Data -and $Exception.Data.Contains($Key)) { return $Exception.Data[$Key] }
    } catch { }
    return $null
  }

  function Get-HeaderValue {
    param($Headers, [string]$Name)
    if ($null -eq $Headers) { return $null }
    try {
      if ($Headers -is [System.Collections.IDictionary]) {
        foreach ($key in $Headers.Keys) {
          if ([string]$key -ieq $Name) { return $Headers[$key] }
        }
      }
    } catch { }
    try {
      $direct = $Headers[$Name]
      if ($null -ne $direct) { return $direct }
    } catch { }
    try {
      $values = $null
      if ($Headers.TryGetValues($Name, [ref]$values)) {
        return (@($values) | Select-Object -First 1)
      }
    } catch { }
    return $null
  }

  function Invoke-GitHubGet {
    param([string]$Uri)
    $headers = @{
      'User-Agent' = $UserAgent
      'Accept' = 'application/vnd.github+json'
      'X-GitHub-Api-Version' = '2022-11-28'
    }
    $maxAttempts = 3
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
      try {
        return Invoke-RestMethod -Uri $Uri -Headers $headers -TimeoutSec 30 -ErrorAction Stop
      } catch {
        $ex = $_.Exception
        $status = $null
        $remaining = $null
        $reset = $null
        $response = $null
        try {
          if ($null -ne $ex -and $null -ne $ex.PSObject.Properties['Response']) { $response = $ex.Response }
        } catch { }
        if ($null -ne $response) {
          try {
            if ($null -ne $response.StatusCode) { $status = [int]$response.StatusCode }
          } catch { }
          try {
            $remaining = Get-HeaderValue $response.Headers 'X-RateLimit-Remaining'
            $reset = Get-HeaderValue $response.Headers 'X-RateLimit-Reset'
          } catch { }
        }
        if ($null -eq $status) {
          $dataStatus = Get-ExceptionDataValue $ex 'FixStorageHttpStatus'
          if ($null -ne $dataStatus) { $status = [int]$dataStatus }
        }
        if ($null -eq $remaining) { $remaining = Get-ExceptionDataValue $ex 'FixStorageRateRemaining' }
        if ($null -eq $reset) { $reset = Get-ExceptionDataValue $ex 'FixStorageRateReset' }

        if ($status -eq 404) {
          throw ("No published GitHub release was found for {0}/{1} (HTTP 404). The project may not have a published release yet. Check https://github.com/{0}/{1}/releases and try again." -f $RepoOwner, $RepoName)
        }
        if ($status -eq 403 -or $status -eq 429) {
          if ($status -eq 429 -or [string]$remaining -eq '0') {
            $retry = ''
            if ([string]$reset -match '^[0-9]+$') {
              try {
                $epoch = [DateTime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
                $when = $epoch.AddSeconds([double]$reset).ToLocalTime()
                $retry = " Try again after $($when.ToString('yyyy-MM-dd HH:mm:ss'))."
              } catch { }
            }
            throw ("GitHub Releases API rate limit exceeded (HTTP {0}).{1} Set `$env:FIX_STORAGE_VERSION to a pinned version or retry later." -f $status, $retry)
          }
          throw ("GitHub Releases API denied the request (HTTP 403). Wait and retry, or pin a specific version with `$env:FIX_STORAGE_VERSION." )
        }

        $retryable = ($null -eq $status) -or ($status -ge 500 -and $status -le 599)
        if (-not $retryable) {
          if ($null -ne $status) {
            throw ("GitHub Releases API request failed with HTTP {0} while contacting {1}." -f $status, $Uri)
          }
          throw ("Could not contact the GitHub Releases API at {0}: {1}" -f $Uri, $_.Exception.Message)
        }
        if ($attempt -ge $maxAttempts) {
          if ($null -ne $status) {
            throw ("GitHub Releases API request failed with HTTP {0} after {1} attempts while contacting {2}." -f $status, $maxAttempts, $Uri)
          }
          throw ("Could not contact the GitHub Releases API at {0} after {1} attempts: {2}" -f $Uri, $maxAttempts, $_.Exception.Message)
        }
        $reason = if ($null -eq $status) { 'network error' } else { 'HTTP ' + $status }
        Write-Notice ("GitHub Releases API request failed ({0}); retrying in {1} second(s)..." -f $reason, $attempt)
        Start-Sleep -Seconds $attempt
      }
    }
    throw ("Could not contact the GitHub Releases API at {0}." -f $Uri)
  }

  function Resolve-Release {
    param([string]$ApiBase, [string]$PinnedInput)
    $pinned = -not [string]::IsNullOrWhiteSpace($PinnedInput)
    if ($pinned) {
      $rawVersion = $PinnedInput.Trim()
      if ($rawVersion.StartsWith('v') -or $rawVersion.StartsWith('V')) { $rawVersion = $rawVersion.Substring(1) }
      if (-not [regex]::IsMatch($rawVersion, $VersionPattern)) {
        throw ("Invalid FIX_STORAGE_VERSION '{0}'. Use a version such as 0.1.2." -f $PinnedInput)
      }
      $expectedTag = 'v' + $rawVersion
      $release = Invoke-GitHubGet ($ApiBase + '/releases/tags/' + $expectedTag)
      if ($null -eq $release) { throw ("GitHub returned no release for tag {0}." -f $expectedTag) }
      $draft = Get-Prop $release 'draft'
      if (-not ($draft -is [bool])) { throw ("GitHub release metadata for {0} is malformed (missing draft flag)." -f $expectedTag) }
      if ($draft) { throw ("Release {0} is a draft and cannot be installed." -f $expectedTag) }
      $tagName = [string](Get-Prop $release 'tag_name')
      if ($tagName -cne $expectedTag) {
        throw ("Release tag mismatch: requested {0} but GitHub returned '{1}'." -f $expectedTag, $tagName)
      }
      $prerelease = Get-Prop $release 'prerelease'
      if ($prerelease -eq $true) { Write-WarnLine ("Pinned release {0} is marked as a prerelease." -f $expectedTag) }
      return @{ Release = $release; Tag = $expectedTag; Version = $rawVersion; Pinned = $true }
    }

    $release = Invoke-GitHubGet ($ApiBase + '/releases/latest')
    if ($null -eq $release) { throw 'GitHub returned no latest release.' }
    $draft = Get-Prop $release 'draft'
    $prerelease = Get-Prop $release 'prerelease'
    if (-not ($draft -is [bool]) -or -not ($prerelease -is [bool])) {
      throw 'GitHub latest release metadata is malformed (missing draft/prerelease flags).'
    }
    if ($draft) { throw 'The latest GitHub release is a draft and cannot be installed.' }
    if ($prerelease) { throw 'The latest GitHub release is a prerelease, not a stable release. Set $env:FIX_STORAGE_VERSION to pin a specific published version.' }
    $tagName = [string](Get-Prop $release 'tag_name')
    if ([string]::IsNullOrWhiteSpace($tagName)) { throw 'GitHub latest release metadata is missing tag_name.' }
    if ($tagName -cnotmatch '^v(.+)$') { throw ("Release tag '{0}' is not a valid version tag (expected vMAJOR.MINOR.PATCH)." -f $tagName) }
    $version = $Matches[1]
    if (-not [regex]::IsMatch($version, $VersionPattern)) {
      throw ("Release tag '{0}' is not a valid version tag (expected vMAJOR.MINOR.PATCH)." -f $tagName)
    }
    return @{ Release = $release; Tag = $tagName; Version = $version; Pinned = $false }
  }

  function Get-ValidatedAsset {
    param($Release, [string]$Tag, [string]$Name)
    $assets = Get-Prop $Release 'assets'
    if ($null -eq $assets) { throw ("Release {0} metadata is missing assets." -f $Tag) }
    $asset = $null
    foreach ($candidate in @($assets)) {
      $candidateName = [string](Get-Prop $candidate 'name')
      if ($candidateName -ceq $Name) { $asset = $candidate; break }
    }
    if ($null -eq $asset) {
      throw ("Release {0} is missing required asset '{1}'. The release may still be uploading or incomplete." -f $Tag, $Name)
    }
    $state = Get-Prop $asset 'state'
    if ($null -eq $state -or [string]$state -cne 'uploaded') {
      throw ("Release asset '{0}' is not fully uploaded (state: '{1}')." -f $Name, [string]$state)
    }
    $size = Get-Prop $asset 'size'
    if ($null -eq $size) { throw ("Release asset '{0}' is missing its size." -f $Name) }
    $sizeValue = [int64]0
    try { $sizeValue = [int64]$size } catch { throw ("Release asset '{0}' has an invalid size." -f $Name) }
    if ($sizeValue -le 0) { throw ("Release asset '{0}' has zero size and appears incomplete." -f $Name) }
    $url = [string](Get-Prop $asset 'browser_download_url')
    $expectedUrl = "https://github.com/$RepoOwner/$RepoName/releases/download/$Tag/$Name"
    if ([string]::IsNullOrWhiteSpace($url)) { throw ("Release asset '{0}' is missing browser_download_url." -f $Name) }
    if ($url -cne $expectedUrl) {
      throw ("Release asset '{0}' has an unexpected download URL. Expected '{1}' but found '{2}'. Installation stopped." -f $Name, $expectedUrl, $url)
    }
    return @{ Name = $Name; Url = $url; Size = $sizeValue }
  }

  function Save-ReleaseAsset {
    param([string]$Url, [string]$OutFile, [string]$Label)
    $headers = @{ 'User-Agent' = $UserAgent }
    $maxAttempts = 3
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
      try {
        if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force -ErrorAction Stop }
        Invoke-WebRequest -Uri $Url -OutFile $OutFile -Headers $headers -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
        if (-not (Test-Path -LiteralPath $OutFile)) { throw 'download did not create a file' }
        if ((Get-Item -LiteralPath $OutFile).Length -le 0) { throw 'downloaded file is empty' }
        return
      } catch {
        if ($attempt -ge $maxAttempts) {
          throw ("Failed to download {0} after {1} attempts: {2}" -f $Label, $maxAttempts, $_.Exception.Message)
        }
        Start-Sleep -Seconds $attempt
      }
    }
  }

  function Read-ExpectedChecksum {
    param([string]$ChecksumPath, [string]$ArchiveName)
    if (-not (Test-Path -LiteralPath $ChecksumPath -PathType Leaf)) {
      throw 'The SHA-256 checksum file is missing. Installation stopped.'
    }
    $content = [IO.File]::ReadAllText($ChecksumPath)
    if ($content.Length -gt 4096) { throw 'The SHA-256 checksum file is malformed (unexpected length). Installation stopped.' }
    $lines = @($content -split "`r?`n" | Where-Object { $_.Trim().Length -gt 0 })
    if ($lines.Count -ne 1) { throw 'The SHA-256 checksum file is malformed: expected exactly one checksum entry. Installation stopped.' }
    $line = $lines[0].Trim()
    if ($line -notmatch '^([0-9A-Fa-f]{64}) [ *](.+)$') {
      throw "The SHA-256 checksum file is malformed: expected '<64 hex characters>  <filename>'. Installation stopped."
    }
    $hash = $Matches[1]
    $file = $Matches[2]
    if ($file -cne $ArchiveName) {
      throw ("The SHA-256 checksum file names '{0}', expected '{1}'. Installation stopped." -f $file, $ArchiveName)
    }
    return $hash.ToLowerInvariant()
  }

  function Assert-ArchiveIdentity {
    param([string]$TarballPath, [string]$ExpectedVersion)
    $tarPath = Get-ApplicationCommandPath 'tar'
    if ($null -eq $tarPath) {
      throw 'Windows tar.exe is required to inspect the release archive but was not found. This installer supports Windows 10/11, which include tar.exe.'
    }
    $tarRun = Invoke-NativeCapture -FilePath $tarPath -Arguments @('-xOf', $TarballPath, 'package/package.json')
    $jsonText = $tarRun.Output.Trim()
    $code = $tarRun.ExitCode
    if ($code -ne 0 -or [string]::IsNullOrWhiteSpace($jsonText)) {
      throw 'The release archive does not contain a readable package/package.json. Installation stopped.'
    }
    try {
      $package = $jsonText | ConvertFrom-Json
    } catch {
      throw ("The release archive package.json is not valid JSON: {0}" -f $_.Exception.Message)
    }
    $name = [string](Get-Prop $package 'name')
    $version = [string](Get-Prop $package 'version')
    if ($name -cne 'fix-storage-windows') {
      throw ("The release archive package name '{0}' does not match 'fix-storage-windows'. Installation stopped." -f $name)
    }
    if ($version -cne $ExpectedVersion) {
      throw ("The release archive version '{0}' does not match the release tag version '{1}'. Installation stopped." -f $version, $ExpectedVersion)
    }
  }

  function Invoke-NpmInstall {
    param([string]$NpmPath, [string]$Prefix, [string]$TarballPath)
    $run = Invoke-NativeCapture -FilePath $NpmPath -Arguments @('install', '--global', '--prefix', $Prefix, '--no-audit', '--no-fund', $TarballPath)
    $code = $run.ExitCode
    if ($code -ne 0) {
      $trimmed = $run.Output.Trim()
      if ($trimmed.Length -gt 4000) { $trimmed = $trimmed.Substring($trimmed.Length - 4000) }
      throw ("npm install failed with exit code {0}.`n{1}" -f $code, $trimmed)
    }
  }

  function Remove-BlockingPowerShellShim {
    param([string]$Prefix)
    $ps1Shim = [IO.Path]::Combine($Prefix, 'fix-storage.ps1')
    if (-not (Test-Path -LiteralPath $ps1Shim -PathType Leaf)) { return $false }
    try {
      Remove-Item -LiteralPath $ps1Shim -Force -ErrorAction Stop
    } catch {
      throw ("Could not remove the PowerShell shim '{0}': {1}. Remove that file manually and run the installer again." -f $ps1Shim, $_.Exception.Message)
    }
    return $true
  }

  function Split-PathValue {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return @() }
    return @($Value -split ';')
  }

  function ConvertTo-ComparablePath {
    param([string]$Entry)
    if ($null -eq $Entry) { return '' }
    $value = $Entry.Trim()
    if ($value.Length -ge 2 -and $value.StartsWith('"') -and $value.EndsWith('"')) {
      $value = $value.Substring(1, $value.Length - 2)
    }
    try { $value = [Environment]::ExpandEnvironmentVariables($value) } catch { }
    while ($value.Length -gt 3 -and ($value.EndsWith('\') -or $value.EndsWith('/'))) {
      $value = $value.Substring(0, $value.Length - 1)
    }
    return $value
  }

  function Test-PathEntryMatches {
    param([string]$Entry, [string]$Target)
    $left = ConvertTo-ComparablePath $Entry
    $right = ConvertTo-ComparablePath $Target
    if ([string]::IsNullOrEmpty($left) -or [string]::IsNullOrEmpty($right)) { return $false }
    return [string]::Equals($left, $right, [StringComparison]::OrdinalIgnoreCase)
  }

  function Test-PathUnderRoot {
    param([string]$Path, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    $left = ConvertTo-ComparablePath $Path
    $right = ConvertTo-ComparablePath $Root
    if ([string]::Equals($left, $right, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $prefix = $right.TrimEnd('\') + '\'
    return $left.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
  }

  function Add-InstallRootToUserPath {
    param([string]$Prefix)
    $oldPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    foreach ($entry in @(Split-PathValue $oldPath)) {
      if (Test-PathEntryMatches $entry $Prefix) {
        return @{ Changed = $false; Path = $oldPath }
      }
    }
    $newPath = $Prefix
    if (-not [string]::IsNullOrEmpty($oldPath)) { $newPath = $Prefix + ';' + $oldPath }
    try {
      [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
    } catch {
      throw ("Could not update the current user's PATH: {0}" -f $_.Exception.Message)
    }
    $readBack = [Environment]::GetEnvironmentVariable('Path', 'User')
    $matches = 0
    foreach ($entry in @(Split-PathValue $readBack)) {
      if (Test-PathEntryMatches $entry $Prefix) { $matches++ }
    }
    if ($matches -ne 1) {
      throw 'The current user PATH update could not be verified. Installation stopped before verification.'
    }
    return @{ Changed = $true; Path = $readBack }
  }

  function Add-InstallRootToProcessPath {
    param([string]$Prefix)
    $current = $env:Path
    $kept = @()
    foreach ($entry in @(Split-PathValue $current)) {
      if (-not (Test-PathEntryMatches $entry $Prefix)) { $kept += $entry }
    }
    if ($kept.Count -eq 0) {
      $env:Path = $Prefix
    } else {
      $env:Path = $Prefix + ';' + ($kept -join ';')
    }
  }

  function Get-CommandSources {
    param([string]$Name)
    $sources = @()
    $commands = @(Get-Command -Name $Name -All -CommandType Application,ExternalScript -ErrorAction SilentlyContinue)
    foreach ($command in $commands) {
      $source = $null
      if ($null -ne $command.PSObject.Properties['Source'] -and -not [string]::IsNullOrWhiteSpace([string]$command.Source)) {
        $source = [string]$command.Source
      } elseif ($null -ne $command.PSObject.Properties['Path'] -and -not [string]::IsNullOrWhiteSpace([string]$command.Path)) {
        $source = [string]$command.Path
      }
      if (-not [string]::IsNullOrWhiteSpace($source)) {
        $already = $false
        foreach ($existing in $sources) {
          if ([string]::Equals($existing, $source, [StringComparison]::OrdinalIgnoreCase)) { $already = $true; break }
        }
        if (-not $already) { $sources += $source }
      }
    }
    return $sources
  }

  function Get-CommandFromPathValue {
    param([string]$PathValue)
    foreach ($entry in @(Split-PathValue $PathValue)) {
      $dir = ConvertTo-ComparablePath $entry
      if ([string]::IsNullOrEmpty($dir)) { continue }
      # Within one directory PowerShell prefers .ps1, then .exe, then .cmd.
      foreach ($leaf in @('fix-storage.ps1', 'fix-storage.exe', 'fix-storage.cmd')) {
        $candidate = [IO.Path]::Combine($dir, $leaf)
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
      }
    }
    return $null
  }

  function Get-ExistingPackageVersion {
    param([string]$Prefix)
    $packageJson = Join-Paths3 $Prefix 'node_modules' 'fix-storage-windows'
    $packageJson = [IO.Path]::Combine($packageJson, 'package.json')
    if (-not (Test-Path -LiteralPath $packageJson -PathType Leaf)) { return $null }
    try {
      $package = [IO.File]::ReadAllText($packageJson) | ConvertFrom-Json
      if ([string](Get-Prop $package 'name') -ceq 'fix-storage-windows') {
        return [string](Get-Prop $package 'version')
      }
    } catch { }
    return $null
  }

  function Test-InstalledPackage {
    param([string]$Prefix, [string]$ExpectedVersion)
    $packageDir = Join-Paths3 $Prefix 'node_modules' 'fix-storage-windows'
    $packageJsonPath = [IO.Path]::Combine($packageDir, 'package.json')
    if (-not (Test-Path -LiteralPath $packageJsonPath -PathType Leaf)) {
      throw ("npm did not create the installed package at '{0}'." -f $packageDir)
    }
    $package = [IO.File]::ReadAllText($packageJsonPath) | ConvertFrom-Json
    $installedName = [string](Get-Prop $package 'name')
    $installedVersion = [string](Get-Prop $package 'version')
    if ($installedName -cne 'fix-storage-windows') { throw ("Installed package name mismatch: '{0}'." -f $installedName) }
    if ($installedVersion -cne $ExpectedVersion) { throw ("Installed version '{0}' does not match expected version '{1}'." -f $installedVersion, $ExpectedVersion) }

    $shim = [IO.Path]::Combine($Prefix, 'fix-storage.cmd')
    if (-not (Test-Path -LiteralPath $shim -PathType Leaf)) {
      throw ("npm did not create the command shim '{0}'." -f $shim)
    }

    $helpRun = Invoke-NativeCapture -FilePath $shim -Arguments @('--help')
    $helpOutput = $helpRun.Output
    $helpCode = $helpRun.ExitCode
    if ($helpCode -ne 0 -or $helpOutput -notmatch 'READ-ONLY') {
      throw ("fix-storage --help failed (exit code {0}). Output: {1}" -f $helpCode, $helpOutput.Trim())
    }
    $demoRun = Invoke-NativeCapture -FilePath $shim -Arguments @('--demo')
    $demoOutput = $demoRun.Output
    $demoCode = $demoRun.ExitCode
    if ($demoCode -ne 0 -or $demoOutput -notmatch 'READ-ONLY') {
      throw ("fix-storage --demo failed (exit code {0}). Output: {1}" -f $demoCode, $demoOutput.Trim())
    }
    $versionRun = Invoke-NativeCapture -FilePath $shim -Arguments @('--version')
    $versionOutput = $versionRun.Output.Trim()
    if ($versionRun.ExitCode -ne 0 -or $versionOutput -notmatch ('^fix-storage-windows\s+' + [regex]::Escape($ExpectedVersion) + '$')) {
      throw ("fix-storage --version failed (exit code {0}). Expected fix-storage-windows {1}, got: {2}" -f $versionRun.ExitCode, $ExpectedVersion, $versionOutput)
    }
    $doctorRun = Invoke-NativeCapture -FilePath $shim -Arguments @('--doctor')
    $doctorOutput = $doctorRun.Output
    if ($doctorRun.ExitCode -ne 0 -or $doctorOutput -notmatch 'READ-ONLY' -or $doctorOutput.IndexOf($packageDir, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
      throw ("fix-storage --doctor failed (exit code {0}). Output: {1}" -f $doctorRun.ExitCode, $doctorOutput.Trim())
    }

    $sources = @(Get-CommandSources 'fix-storage')
    $resolved = $null
    if ($sources.Count -gt 0) { $resolved = $sources[0] }
    if ($null -eq $resolved -or -not (Test-PathUnderRoot $resolved $Prefix)) {
      throw ("The fix-storage command does not resolve to the new installation. Resolved: '{0}'." -f [string]$resolved)
    }
    if (-not [string]::Equals([IO.Path]::GetFileName($resolved), 'fix-storage.cmd', [StringComparison]::OrdinalIgnoreCase)) {
      throw ("The fix-storage command resolved to '{0}' instead of the fix-storage.cmd shim. Remove any conflicting shim and run the installer again." -f $resolved)
    }

    $rustDir = [IO.Path]::Combine([IO.Path]::Combine($packageDir, 'bin'), 'rust')
    $scannerPath = [IO.Path]::Combine($rustDir, 'fix-storage-scanner-rust.exe')
    $manifestPath = [IO.Path]::Combine($rustDir, 'manifest.json')
    $scannerVerified = $false
    $rustStatus = 'NOT VERIFIED (bundled scanner or manifest is missing; fix-storage will fall back to TypeScript)'
    if ((Test-Path -LiteralPath $scannerPath -PathType Leaf) -and (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
      try {
        $manifest = [IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json
        $expectedHash = [string](Get-Prop $manifest 'sha256')
        $expectedSize = [int64](Get-Prop $manifest 'size')
        $expectedScannerVersion = [string](Get-Prop $manifest 'version')
        $actualHash = (Get-FileHash -LiteralPath $scannerPath -Algorithm SHA256).Hash
        $actualSize = (Get-Item -LiteralPath $scannerPath).Length
        $scannerRun = Invoke-NativeCapture -FilePath $scannerPath -Arguments @('--version')
        $scannerVersionOutput = $scannerRun.Output.Trim()
        $scannerCode = $scannerRun.ExitCode
        $versionMatch = [regex]::Match($scannerVersionOutput, '^fix-storage-scanner-rust\s+(\S+)\s*$')
        if ($scannerCode -eq 0 -and $versionMatch.Success -and ($actualHash -ieq $expectedHash) -and ($actualSize -eq $expectedSize) -and ($versionMatch.Groups[1].Value -ceq $expectedScannerVersion)) {
          $scannerVerified = $true
          $rustStatus = ("verified (version {0}, SHA-256 and size match manifest)" -f $expectedScannerVersion)
        }
      } catch { }
    }
    if (-not $scannerVerified) {
      Write-WarnLine 'The bundled Rust scanner manifest did not verify. fix-storage will fall back to the TypeScript scanner.'
    }

    return @{
      Version = $installedVersion
      PackageDir = $packageDir
      Shim = $shim
      ResolvedCommand = $resolved
      RustVerified = $scannerVerified
      RustStatus = $rustStatus
    }
  }

  $tempDir = $null
  $installRoot = $null
  $createdInstallRoot = $false
  $npmInstallCompleted = $false

  try {
    Write-Host ''
    Write-Host 'fix-storage-windows installer' -ForegroundColor White
    Write-Host 'READ-ONLY storage analysis. No files will be modified.' -ForegroundColor Green
    Write-Host 'No administrator rights, pnpm, or Rust toolchain are required.'

    Write-Step 'Checking this computer'
    Assert-WindowsX64
    $node = Get-NodeInfo
    $npm = Get-NpmInfo
    Write-Ok ("Windows x64 detected (PowerShell {0})" -f $PSVersionTable.PSVersion.ToString())
    Write-Ok ("Node.js {0} at {1}" -f $node.Version, $node.Path)
    Write-Ok ("npm {0} at {1}" -f $npm.Version, $npm.Path)

    $installRoot = Get-InstallRoot
    if (-not (Test-Path -LiteralPath $installRoot)) { $createdInstallRoot = $true }
    Initialize-InstallDirectory $installRoot
    Write-Ok ("Installation directory is writable: {0}" -f $installRoot)

    $existingVersion = Get-ExistingPackageVersion $installRoot
    if (-not [string]::IsNullOrWhiteSpace($existingVersion)) {
      Write-Notice ("Existing installation detected: fix-storage-windows {0}" -f $existingVersion)
    } else {
      $existingPackageDir = Join-Paths3 $installRoot 'node_modules' 'fix-storage-windows'
      if (Test-Path -LiteralPath $existingPackageDir -PathType Container) {
        Write-WarnLine ("Existing directory '{0}' is incomplete or not a verified fix-storage-windows package; npm will replace it." -f $existingPackageDir)
      }
    }

    $competingBefore = @()
    foreach ($source in @(Get-CommandSources 'fix-storage')) {
      if (-not (Test-PathUnderRoot $source $installRoot)) { $competingBefore += $source }
    }
    if ($competingBefore.Count -gt 0) {
      Write-WarnLine 'Another fix-storage command is already on PATH (it will not be removed):'
      foreach ($source in $competingBefore) { Write-Host ('    ' + $source) -ForegroundColor Yellow }
    }

    try {
      $servicePoint = [Net.ServicePointManager]::SecurityProtocol
      [Net.ServicePointManager]::SecurityProtocol = $servicePoint -bor [Net.SecurityProtocolType]::Tls12
    } catch { }

    $tempDir = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'fix-storage-install-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($tempDir)

    Write-Step 'Resolving the latest GitHub Release'
    $apiBase = "https://api.github.com/repos/$RepoOwner/$RepoName"
    $pinnedInput = $env:FIX_STORAGE_VERSION
    $releaseInfo = Resolve-Release -ApiBase $apiBase -PinnedInput $pinnedInput
    $release = $releaseInfo.Release
    $tag = $releaseInfo.Tag
    $version = $releaseInfo.Version
    if ($releaseInfo.Pinned) {
      Write-Ok ("Pinned release: {0} (version {1})" -f $tag, $version)
    } else {
      Write-Ok ("Latest stable release: {0} (version {1})" -f $tag, $version)
    }

    $tarballAsset = Get-ValidatedAsset -Release $release -Tag $tag -Name $TarballName
    $checksumAsset = Get-ValidatedAsset -Release $release -Tag $tag -Name $ChecksumName
    Write-Ok ("Release assets found: {0}, {1}" -f $TarballName, $ChecksumName)

    Write-Step 'Downloading release assets'
    $tarballPath = [IO.Path]::Combine($tempDir, $TarballName)
    $checksumPath = [IO.Path]::Combine($tempDir, $ChecksumName)
    Save-ReleaseAsset -Url $tarballAsset.Url -OutFile $tarballPath -Label $TarballName
    Save-ReleaseAsset -Url $checksumAsset.Url -OutFile $checksumPath -Label $ChecksumName
    $downloadedTarballSize = (Get-Item -LiteralPath $tarballPath).Length
    if ($downloadedTarballSize -ne $tarballAsset.Size) {
      throw ("Downloaded archive size ({0} bytes) does not match the release asset size ({1} bytes). The download is incomplete or the asset changed. Installation stopped." -f $downloadedTarballSize, $tarballAsset.Size)
    }
    $downloadedChecksumSize = (Get-Item -LiteralPath $checksumPath).Length
    if ($downloadedChecksumSize -ne $checksumAsset.Size) {
      throw ("Downloaded checksum file size ({0} bytes) does not match the release asset size ({1} bytes). The download is incomplete or the asset changed. Installation stopped." -f $downloadedChecksumSize, $checksumAsset.Size)
    }
    Write-Ok 'Downloaded archive and checksum'

    Write-Step 'Verifying SHA-256 checksum'
    $expectedHash = Read-ExpectedChecksum -ChecksumPath $checksumPath -ArchiveName $TarballName
    $actualHash = (Get-FileHash -LiteralPath $tarballPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -ne $expectedHash) {
      throw ("SHA-256 verification failed for {0}. Expected {1}, got {2}. The download may be corrupt or the release assets may not match. Installation stopped." -f $TarballName, $expectedHash, $actualHash)
    }
    Write-Ok ("SHA-256 verified: {0}" -f $actualHash)
    Write-Notice 'A checksum detects corrupted or mismatched downloads. It is not independent proof of publisher identity if both release assets were compromised.'
    Assert-ArchiveIdentity -TarballPath $tarballPath -ExpectedVersion $version
    Write-Ok ("Release archive identity confirmed: fix-storage-windows {0}" -f $version)

    Write-Step 'Installing with npm for the current user'
    Write-Notice 'Installing dependencies with npm; this may take a moment...'
    Invoke-NpmInstall -NpmPath $npm.Path -Prefix $installRoot -TarballPath $tarballPath
    $npmInstallCompleted = $true
    Write-Ok 'npm installation finished'
    $removedPs1Shim = Remove-BlockingPowerShellShim -Prefix $installRoot
    if ($removedPs1Shim) {
      Write-Ok 'Prepared fix-storage.cmd shim (works with any PowerShell execution policy)'
    } else {
      Write-Notice 'No fix-storage.ps1 shim was present; fix-storage.cmd will be used.'
    }

    Write-Step 'Configuring the current user PATH'
    $userPathResult = Add-InstallRootToUserPath -Prefix $installRoot
    Add-InstallRootToProcessPath -Prefix $installRoot
    if ($userPathResult.Changed) {
      Write-Ok ("Added to current user PATH: {0}" -f $installRoot)
    } else {
      Write-Ok ("Already present in current user PATH: {0}" -f $installRoot)
    }

    Write-Step 'Verifying the installation'
    $verification = Test-InstalledPackage -Prefix $installRoot -ExpectedVersion $version
    Write-Ok 'fix-storage --help succeeded'
    Write-Ok 'fix-storage --demo succeeded (synthetic data only; no disk scan)'
    Write-Ok 'fix-storage --version succeeded'
    Write-Ok 'fix-storage --doctor succeeded'
    Write-Ok ("Command resolves to: {0}" -f $verification.ResolvedCommand)

    $sourcesAfter = @(Get-CommandSources 'fix-storage')
    $otherSourcesAfter = @($sourcesAfter | Where-Object { -not (Test-PathUnderRoot $_ $installRoot) })
    $sessionFirst = $null
    if ($sourcesAfter.Count -gt 0) { $sessionFirst = $sourcesAfter[0] }
    $newTerminalPath = ''
    try {
      $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
      $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
      if (-not [string]::IsNullOrEmpty($machinePath) -and -not [string]::IsNullOrEmpty($userPath)) { $newTerminalPath = $machinePath + ';' + $userPath }
      elseif (-not [string]::IsNullOrEmpty($userPath)) { $newTerminalPath = $userPath }
      elseif (-not [string]::IsNullOrEmpty($machinePath)) { $newTerminalPath = $machinePath }
    } catch { }
    $newTerminalSource = $null
    if (-not [string]::IsNullOrEmpty($newTerminalPath)) { $newTerminalSource = Get-CommandFromPathValue $newTerminalPath }

    Write-Host ''
    if ($existingVersion -and $existingVersion -cne $version) {
      Write-Host ("fix-storage-windows updated: {0} -> {1}" -f $existingVersion, $version) -ForegroundColor Green
    } elseif ($existingVersion -and $existingVersion -ceq $version) {
      Write-Host ("fix-storage-windows {0} reinstalled (already up to date)" -f $version) -ForegroundColor Green
    } else {
      Write-Host ("fix-storage-windows {0} installed" -f $version) -ForegroundColor Green
    }
    Write-Host ("  Version:           {0}" -f $verification.Version)
    Write-Host ("  Install directory: {0}" -f $installRoot)
    Write-Host ("  Command shim:      {0}" -f $verification.Shim)
    Write-Host ("  Resolved command:  {0}" -f $verification.ResolvedCommand)
    Write-Host ("  Node.js:           {0} ({1})" -f $node.Version, $node.Path)
    Write-Host ("  npm:               {0} ({1})" -f $npm.Version, $npm.Path)
    Write-Host ("  Rust scanner:      {0}" -f $verification.RustStatus)
    Write-Host ''
    if ($competingBefore.Count -gt 0 -or $otherSourcesAfter.Count -gt 0) {
      Write-Host 'Other fix-storage commands detected:'
      $listed = 0
      foreach ($source in $otherSourcesAfter) {
        Write-Host ('  - ' + $source)
        $listed++
      }
      if ($listed -eq 0) {
        foreach ($source in $competingBefore) { Write-Host ('  - ' + $source) }
      }
      if ($null -ne $sessionFirst -and (Test-PathUnderRoot $sessionFirst $installRoot)) {
        Write-Host '  In this PowerShell session, the new installation takes precedence.'
      }
      if ($null -ne $newTerminalSource) {
        if (Test-PathUnderRoot $newTerminalSource $installRoot) {
          Write-Host ("  In a new terminal, this installation takes precedence: {0}" -f $newTerminalSource)
        } else {
          Write-Host ("  In a new terminal, {0} takes precedence over the new installation until it is removed or PATH is adjusted." -f $newTerminalSource)
        }
      }
      Write-Host '  Existing commands were not removed or modified.'
      Write-Host ''
    }
    Write-Host 'Run:'
    Write-Host '  fix-storage --help'
    Write-Host '  fix-storage --demo'
    Write-Host '  fix-storage --version'
    Write-Host ''
    Write-Host 'Update (same command, re-run any time):'
    Write-Host '  irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/install.ps1 | iex'
    Write-Host 'Pin a version by setting $env:FIX_STORAGE_VERSION = "<version>" before running it.'
    Write-Host ''
    Write-Host 'Uninstall:'
    Write-Host '  irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/uninstall.ps1 | iex'
    Write-Host ''
    Write-Host 'If fix-storage is not recognized in another open PowerShell window, open a new terminal.'
    Write-Host 'READ-ONLY MODE - NO FILES WILL BE MODIFIED.'
  } catch {
    Write-Host ''
    Write-Host ('Installation failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
  } finally {
    if ($null -ne $tempDir -and (Test-Path -LiteralPath $tempDir)) {
      Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ((-not $npmInstallCompleted) -and $createdInstallRoot -and $null -ne $installRoot -and (Test-Path -LiteralPath $installRoot)) {
      Remove-Item -LiteralPath $installRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}
