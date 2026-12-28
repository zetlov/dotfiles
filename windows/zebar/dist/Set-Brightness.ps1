param([Parameter(Mandatory = $true)][ValidateRange(0, 100)][int]$Level)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "Watch-Brightness.ps1") -Library

# Recheck identity and supported levels after any docking or rotation.
$panel = Get-SurfaceBrightnessTarget
if ($null -eq $panel) { throw "Internal display brightness is unavailable." }
$closest = $panel.Levels | Sort-Object { [Math]::Abs([int]$_ - $Level) } | Select-Object -First 1
$result = Invoke-CimMethod -InputObject $panel.Methods -MethodName WmiSetBrightness `
  -Arguments @{ Timeout = [uint32]0; Brightness = [byte]$closest } -OperationTimeoutSec 4
if ($null -eq $result.ReturnValue -or $result.ReturnValue -ne 0) {
  throw "Windows rejected the brightness change."
}
