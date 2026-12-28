param(
  [Parameter(Mandatory = $true)]
  [ValidateSet("Status", "BluetoothOn", "BluetoothOff", "WiFiOn", "WiFiOff",
    "BluetoothSettings", "WiFiSettings", "SoundSettings", "Output")]
  [string]$Action,

  [ValidatePattern('^\{0\.0\.0\.00000000\}\.\{[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\}$')]
  [string]$Device
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Set-PlaybackOutput {
  param([Parameter(Mandatory = $true)][string]$Endpoint)

  . "$env:LOCALAPPDATA\dotfiles\audio\switch-audio.ps1" -NoRun
  $trusted = Resolve-TrustedAudioDeviceModule -DocumentsPath ([Environment]::GetFolderPath("MyDocuments"))
  $matchesFound = @(& $trusted.GetCommand -List | Where-Object {
    $_.Type -eq "Playback" -and $_.ID -eq $Endpoint
  })
  if ($matchesFound.Count -ne 1) { throw "Output no longer available." }
  & $trusted.SetCommand -ID $matchesFound[0].ID -DefaultOnly | Out-Null
  if ((& $trusted.GetCommand -Playback).ID -ne $Endpoint) {
    throw "Windows did not switch the default output."
  }
}

function Wait-RadioOperation {
  param([object]$Operation, [Type]$ResultType)

  $method = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq "AsTask" -and $_.IsGenericMethodDefinition -and
    $_.GetParameters().Count -eq 1 -and $_.GetGenericArguments().Count -eq 1
  } | Select-Object -First 1
  $task = $method.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
  if (-not $task.Wait(6000)) { throw "Windows radio operation timed out." }
  return $task.GetAwaiter().GetResult()
}

$settings = @{
  BluetoothSettings = "ms-settings:bluetooth"
  WiFiSettings = "ms-settings:network-wifi"
  SoundSettings = "ms-settings:sound"
}
if ($settings.ContainsKey($Action)) {
  Start-Process -FilePath $settings[$Action]
  return
}
if ($Action -eq "Output") {
  Set-PlaybackOutput -Endpoint $Device
  return
}

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$radioType = [Windows.Devices.Radios.Radio,Windows.System.Devices,ContentType=WindowsRuntime]
$radios = @(Wait-RadioOperation $radioType::GetRadiosAsync() `
  ([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]]))
$result = @{}
foreach ($kind in @("Bluetooth", "WiFi")) {
  $found = @($radios | Where-Object { $_.Kind.ToString() -eq $kind })
  if ($Action -in @("${kind}On", "${kind}Off")) {
    if ($found.Count -ne 1) { throw "Radio unavailable or ambiguous." }
    $access = [Windows.Devices.Radios.RadioAccessStatus,Windows.System.Devices,ContentType=WindowsRuntime]
    $state = [Windows.Devices.Radios.RadioState,Windows.System.Devices,ContentType=WindowsRuntime]
    $target = if ($Action -eq "${kind}On") { $state::On } else { $state::Off }
    if ((Wait-RadioOperation $radioType::RequestAccessAsync() $access) -ne $access::Allowed) {
      throw "Radio access denied."
    }
    if ((Wait-RadioOperation $found[0].SetStateAsync($target) $access) -ne $access::Allowed) {
      throw "Windows rejected the radio change."
    }
    for ($i = 0; $i -lt 20 -and $found[0].State -ne $target; $i++) {
      Start-Sleep -Milliseconds 100
    }
    if ($found[0].State -ne $target) { throw "Radio state did not change." }
  }
  $result[$kind] = if ($found.Count -eq 1) { $found[0].State.ToString() } else { "Unknown" }
}
ConvertTo-Json -InputObject $result -Compress
