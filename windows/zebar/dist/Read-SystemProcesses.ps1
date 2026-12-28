# Return one bounded sample. Never include paths, titles or command lines.
$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$cores = [Environment]::ProcessorCount
$sample = @(Get-CimInstance -ClassName Win32_PerfFormattedData_PerfProc_Process `
  -Property IDProcess,Name,PercentProcessorTime,WorkingSetPrivate -OperationTimeoutSec 4 |
  Where-Object { $_.IDProcess -gt 0 -and $_.IDProcess -ne $PID })

$cpu = @($sample | Sort-Object PercentProcessorTime -Descending | Select-Object -First 5)
$ram = @($sample | Sort-Object WorkingSetPrivate -Descending | Select-Object -First 5)
$rows = @(($cpu + $ram) | Sort-Object IDProcess -Unique | ForEach-Object {
  [pscustomobject]@{
    name = $_.Name -replace '#\d+$', ''
    pid = [int]$_.IDProcess
    cpu = [Math]::Min(100.0, [Math]::Round($_.PercentProcessorTime / $cores, 1))
    bytes = [long]$_.WorkingSetPrivate
  }
})
ConvertTo-Json -InputObject $rows -Compress
