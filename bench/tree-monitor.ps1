param(
  [Parameter(Mandatory = $true)][int]$RootPid,
  [Parameter(Mandatory = $true)][string]$Out,
  [Parameter(Mandatory = $true)][string]$Ready
)

$start = Get-Date
$peak = [int64]0
$samples = [int64]0
$intervalMs = 50
Set-Content -Path $Ready -Value "ready" -Encoding ascii

while ($true) {
  $app = Get-Process -Id $RootPid -ErrorAction SilentlyContinue
  if (-not $app) { break }
  $rust = @(Get-Process -Name "fix-storage-scanner-rust" -ErrorAction SilentlyContinue |
    Where-Object { $_.StartTime -ge $start })
  $sum = [int64]$app.WorkingSet64
  foreach ($process in $rust) { $sum += [int64]$process.WorkingSet64 }
  if ($sum -gt $peak) { $peak = $sum }
  $samples++
  Start-Sleep -Milliseconds $intervalMs
}

[pscustomobject]@{
  peakCombinedBytes = $peak
  samples = $samples
  intervalMs = $intervalMs
} | ConvertTo-Json -Compress | Set-Content -Path $Out -Encoding ascii
