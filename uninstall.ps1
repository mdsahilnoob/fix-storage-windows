# fix-storage-windows per-user uninstaller
#
# Official one-line uninstall (Windows PowerShell 5.1+ or PowerShell 7+):
#   irm https://raw.githubusercontent.com/mdsahilnoob/fix-storage-windows/main/uninstall.ps1 | iex
#
# Removes only the fix-storage-windows npm package and its command shims from
# %LOCALAPPDATA%\Programs\FixStorageWindows, removes exact matching entries from
# the current user's PATH when the directory is no longer needed, and leaves
# unrelated packages and user files untouched. No administrator rights are
# required.

& {
  Set-StrictMode -Version 2.0
  $ErrorActionPreference = 'Stop'

  $PackageName = 'fix-storage-windows'
  $ShimNames = @('fix-storage.cmd', 'fix-storage.ps1', 'fix-storage')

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

  function Get-InstallRoot {
    $local = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($local)) {
      $local = [Environment]::GetFolderPath('LocalApplicationData')
    }
    if ([string]::IsNullOrWhiteSpace($local)) {
      throw 'Could not determine LOCALAPPDATA.'
    }
    $fullLocal = [IO.Path]::GetFullPath($local)
    return Join-Paths3 $fullLocal 'Programs' 'FixStorageWindows'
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

  function Remove-PrefixFromUserPath {
    param([string]$Prefix)
    $oldPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ([string]::IsNullOrEmpty($oldPath)) { return 0 }
    $kept = @()
    $removed = 0
    foreach ($entry in @(Split-PathValue $oldPath)) {
      if (Test-PathEntryMatches $entry $Prefix) { $removed++ } else { $kept += $entry }
    }
    if ($removed -eq 0) { return 0 }
    if ($kept.Count -eq 0) {
      [Environment]::SetEnvironmentVariable('Path', $null, 'User')
    } else {
      [Environment]::SetEnvironmentVariable('Path', ($kept -join ';'), 'User')
    }
    $readBack = [Environment]::GetEnvironmentVariable('Path', 'User')
    foreach ($entry in @(Split-PathValue $readBack)) {
      if (Test-PathEntryMatches $entry $Prefix) {
        throw 'The current user PATH still contains the installation directory after removal.'
      }
    }
    return $removed
  }

  function Remove-PrefixFromProcessPath {
    param([string]$Prefix)
    $current = $env:Path
    if ([string]::IsNullOrEmpty($current)) { return }
    $kept = @()
    foreach ($entry in @(Split-PathValue $current)) {
      if (-not (Test-PathEntryMatches $entry $Prefix)) { $kept += $entry }
    }
    if ($kept.Count -eq 0) { $env:Path = '' } else { $env:Path = ($kept -join ';') }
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

  function Read-PackageIdentity {
    param([string]$PackageDir)
    $packageJson = [IO.Path]::Combine($PackageDir, 'package.json')
    if (-not (Test-Path -LiteralPath $packageJson -PathType Leaf)) { return $null }
    try {
      $package = [IO.File]::ReadAllText($packageJson) | ConvertFrom-Json
      return [string](Get-Prop $package 'name')
    } catch {
      return $null
    }
  }

  function Test-OwnedShim {
    param([string]$ShimPath)
    if (-not (Test-Path -LiteralPath $ShimPath -PathType Leaf)) { return $false }
    try {
      $content = [IO.File]::ReadAllText($ShimPath)
      if ($content.IndexOf($PackageName, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
      if ($content.IndexOf('fix-storage.cjs', [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    } catch { }
    return $false
  }

  function Remove-EmptyDirectory {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
    $items = @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)
    if ($items.Count -ne 0) { return $false }
    Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
    return $true
  }

  $installRoot = $null

  try {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
      throw 'fix-storage-windows uninstall supports Windows only.'
    }
    Write-Host ''
    Write-Host 'fix-storage-windows uninstaller' -ForegroundColor White
    Write-Host 'No administrator rights are required.'

    $installRoot = Get-InstallRoot
    $nodeModulesDir = [IO.Path]::Combine($installRoot, 'node_modules')
    $packageDir = [IO.Path]::Combine($nodeModulesDir, $PackageName)
    $removedPackage = $false
    $removedShims = @()
    $ownedShimsBefore = @()
    $removedOwnedShimCount = 0
    $removedPrefix = $false
    $removedUserEntries = 0
    $unexpected = @()
    $usedNpm = $false

    Write-Step 'Inspecting the installation'
    Write-Host ("  Installation directory: {0}" -f $installRoot)

    $packageExists = Test-Path -LiteralPath $packageDir -PathType Container
    $packageIdentity = $null
    if ($packageExists) {
      $packageIdentity = Read-PackageIdentity $packageDir
      if ($packageIdentity -cne $PackageName) {
        $unexpected += $packageDir
        Write-WarnLine ("The package directory '{0}' is not {1}; it will not be removed." -f $packageDir, $PackageName)
      }
    }
    foreach ($shimName in $ShimNames) {
      $shimPath = [IO.Path]::Combine($installRoot, $shimName)
      if (Test-OwnedShim $shimPath) { $ownedShimsBefore += $shimPath }
    }

    if ($packageExists -and $packageIdentity -ceq $PackageName) {
      $npmPath = Get-ApplicationCommandPath 'npm'
      if ($null -ne $npmPath) {
        $npmRun = Invoke-NativeCapture -FilePath $npmPath -Arguments @('uninstall', '--global', '--prefix', $installRoot, '--no-audit', '--no-fund', $PackageName)
        $npmCode = $npmRun.ExitCode
        if ($npmCode -eq 0) {
          $usedNpm = $true
          Write-Ok 'Removed the npm global package with npm'
        } else {
          $trimmed = $npmRun.Output.Trim()
          if ($trimmed.Length -gt 1500) { $trimmed = $trimmed.Substring($trimmed.Length - 1500) }
          Write-WarnLine ("npm uninstall failed (exit code {0}); removing the verified package directory directly. {1}" -f $npmCode, $trimmed)
        }
      } else {
        Write-Notice 'npm was not found; removing the verified package directory directly.'
      }

      if (Test-Path -LiteralPath $packageDir -PathType Container) {
        if ((Read-PackageIdentity $packageDir) -ceq $PackageName) {
          try {
            Remove-Item -LiteralPath $packageDir -Recurse -Force -ErrorAction Stop
          } catch {
            throw ("Could not remove the package directory '{0}': {1}" -f $packageDir, $_.Exception.Message)
          }
        } else {
          $unexpected += $packageDir
          Write-WarnLine ("Package directory '{0}' changed during uninstall and was left in place." -f $packageDir)
        }
      }
      if (-not (Test-Path -LiteralPath $packageDir)) {
        $removedPackage = $true
        Write-Ok ("Removed package: {0}" -f $packageDir)
      }
    } elseif (-not $packageExists) {
      Write-Notice ("No installed {0} package was found at '{1}'." -f $PackageName, $packageDir)
    }

    Write-Step 'Removing command shims'
    foreach ($shimName in $ShimNames) {
      $shimPath = [IO.Path]::Combine($installRoot, $shimName)
      if (-not (Test-Path -LiteralPath $shimPath -PathType Leaf)) { continue }
      if (Test-OwnedShim $shimPath) {
        try {
          Remove-Item -LiteralPath $shimPath -Force -ErrorAction Stop
          $removedShims += $shimPath
          Write-Ok ("Removed shim: {0}" -f $shimPath)
        } catch {
          throw ("Could not remove command shim '{0}': {1}" -f $shimPath, $_.Exception.Message)
        }
      } else {
        $unexpected += $shimPath
        Write-WarnLine ("'{0}' does not look like a {1} shim and was left in place." -f $shimPath, $PackageName)
      }
    }
    $removedOwnedShimCount = @($ownedShimsBefore | Where-Object { -not (Test-Path -LiteralPath $_) }).Count
    if ($removedOwnedShimCount -eq 0) {
      Write-Notice 'No fix-storage command shims were present to remove.'
    } elseif ($removedOwnedShimCount -gt $removedShims.Count) {
      Write-Ok ("Removed {0} owned command shim(s) with the npm package" -f ($removedOwnedShimCount - $removedShims.Count))
    }

    Write-Step 'Cleaning the dedicated installation directory'
    if (Test-Path -LiteralPath $nodeModulesDir -PathType Container) {
      [void](Remove-EmptyDirectory $nodeModulesDir)
    }
    $prefixNeeded = $false
    if (Test-Path -LiteralPath $installRoot -PathType Container) {
      if (Remove-EmptyDirectory $installRoot) { $removedPrefix = $true }
    }
    if (Test-Path -LiteralPath $installRoot) {
      $remaining = @(Get-ChildItem -LiteralPath $installRoot -Force -ErrorAction SilentlyContinue)
      if ($remaining.Count -gt 0) {
        $prefixNeeded = $true
        Write-WarnLine ("Installation directory still contains other items; it was not deleted: {0}" -f $installRoot)
        foreach ($item in $remaining) {
          Write-Host ('    ' + $item.Name) -ForegroundColor Yellow
        }
      }
    } else {
      Write-Ok ("Removed installation directory: {0}" -f $installRoot)
    }

    Write-Step 'Cleaning the current user PATH'
    if (-not $prefixNeeded) {
      $removedUserEntries = Remove-PrefixFromUserPath -Prefix $installRoot
      Remove-PrefixFromProcessPath -Prefix $installRoot
      if ($removedUserEntries -gt 0) {
        Write-Ok ("Removed installation directory from the current user PATH ({0} entry)." -f $removedUserEntries)
      } else {
        Write-Notice 'The installation directory was not present in the current user PATH.'
      }
    } else {
      Write-WarnLine 'Keeping the installation directory in PATH because the directory still contains other items.'
      Write-Notice 'Remove those items manually, then run this uninstaller again.'
    }

    Write-Host ''
    $didWork = $removedPackage -or ($removedOwnedShimCount -gt 0) -or $removedPrefix -or ($removedUserEntries -gt 0)
    if ($didWork) {
      Write-Host 'fix-storage-windows uninstall complete.' -ForegroundColor Green
    } else {
      Write-Host 'Nothing was removed (no installed fix-storage-windows package, owned shims, or PATH entry were found).' -ForegroundColor Yellow
    }
    Write-Host ("  Package removed: {0}" -f $removedPackage)
    Write-Host ("  Shims removed:   {0}" -f $removedOwnedShimCount)
    Write-Host ("  Install dir:     {0}" -f $(if (Test-Path -LiteralPath $installRoot) { 'kept (contains other items)' } else { 'removed' }))
    Write-Host ("  PATH entries removed: {0}" -f $removedUserEntries)
    if ($unexpected.Count -gt 0) {
      Write-Host '  Left in place:'
      foreach ($item in $unexpected) { Write-Host ('    ' + $item) }
    }
    Write-Host '  Your analysis reports and other files were not touched.'
    Write-Host '  If another open PowerShell window still recognizes fix-storage, open a new terminal.'
  } catch {
    Write-Host ''
    Write-Host ('Uninstall failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
  }
}
