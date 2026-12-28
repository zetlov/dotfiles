$ErrorActionPreference = "Stop"
$parentId = (Get-CimInstance Win32_Process -Filter "ProcessId = $PID").ParentProcessId
$parent = Get-Process -Id $parentId

# Re-expand the wildcard for each interval so newly started apps contribute.
$retrySeconds = 2
while (-not $parent.HasExited) {
  # Individual counters can disappear between samples when an app closes.
  try {
    $sample = Get-Counter '\GPU Engine(*)\Utilization Percentage' -SampleInterval 2 -ErrorAction SilentlyContinue
  } catch {
    [Console]::Error.WriteLine("GPU counter query failed. Retrying.")
    $sample = $null
  }
  $engines = @{}
  foreach ($counter in $sample.CounterSamples) {
    if ($counter.Status -gt 1 -or $counter.InstanceName -notmatch '^pid_\d+_(.+)$') {
      continue
    }
    $engines[$Matches[1]] += $counter.CookedValue
  }
  if ($engines.Count -eq 0) {
    [Console]::WriteLine("engine:unavailable")
    Start-Sleep -Seconds $retrySeconds
    $retrySeconds = [Math]::Min(30, $retrySeconds * 2)
    continue
  }
  $retrySeconds = 2
  $peak = ($engines.Values | Measure-Object -Maximum).Maximum
  [Console]::WriteLine("engine:" + [Math]::Round([Math]::Min(100.0, $peak)))
}
