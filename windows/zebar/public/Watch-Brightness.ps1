param([switch]$Library)

function Get-SurfaceBrightnessTarget {
  $query = @{ Namespace = "root\wmi"; OperationTimeoutSec = 4 }
  # Internal, LVDS, embedded DisplayPort, embedded UDI and DSI.
  $internal = @([Convert]::ToUInt32("80000000", 16), 6, 11, 13, 17)
  $connections = @(Get-CimInstance @query -ClassName WmiMonitorConnectionParams |
    Where-Object { $_.Active -and $_.VideoOutputTechnology -in $internal })
  if ($connections.Count -ne 1 -or -not $connections[0].InstanceName) { return }
  $name = $connections[0].InstanceName
  $panels = @(Get-CimInstance @query -ClassName WmiMonitorBrightness |
    Where-Object { $_.Active -and $_.InstanceName -eq $name })
  if ($panels.Count -ne 1 -or $null -eq $panels[0].CurrentBrightness) { return }
  $methods = @(Get-CimInstance @query -ClassName WmiMonitorBrightnessMethods |
    Where-Object { $_.Active -and $_.InstanceName -eq $name })
  if ($methods.Count -ne 1) { return }
  $levels = @($panels[0].Level | Where-Object { $_ -ge 0 -and $_ -le 100 })
  if ($levels.Count -lt 2 -or $panels[0].CurrentBrightness -notin $levels) { return }
  return [pscustomobject]@{
    Current = [int]$panels[0].CurrentBrightness
    Levels = $levels
    Methods = $methods[0]
  }
}

if ($Library) { return }

$ErrorActionPreference = "Stop"
$parentId = (Get-CimInstance Win32_Process -Filter "ProcessId = $PID").ParentProcessId
$parent = Get-Process -Id $parentId
$source = "ZetshellBrightness"
$previous = ""
$subscribed = $false
try {
  try {
    Register-CimIndicationEvent -Namespace root\wmi -ClassName WmiMonitorBrightnessEvent -SourceIdentifier $source | Out-Null
    $subscribed = $true
  } catch {
    [Console]::Error.WriteLine("Brightness events unavailable. Using periodic samples.")
  }
  while (-not $parent.HasExited) {
    try {
      $panel = Get-SurfaceBrightnessTarget
    } catch {
      $panel = $null
    }
    $value = if ($null -eq $panel) { "unavailable" } else { [string]$panel.Current }
    if ($value -ne $previous) {
      [Console]::WriteLine("brightness:$value")
      $previous = $value
    }
    if ($subscribed) {
      # Coalesce queued key repeats. A timeout also detects display changes.
      if (Wait-Event -SourceIdentifier $source -Timeout 10) {
        Remove-Event -SourceIdentifier $source
      }
    } else {
      Start-Sleep -Seconds 2
    }
  }
} finally {
  if ($subscribed) { Unregister-Event -SourceIdentifier $source }
}
