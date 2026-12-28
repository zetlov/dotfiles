[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') {
  throw 'This updater must run on Windows.'
}
Import-Module (Join-Path $PSScriptRoot 'FlowLauncherConfig.psm1') -Force
$executable = Join-Path $env:LOCALAPPDATA 'FlowLauncher/Flow.Launcher.exe'
if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
  throw 'Install Flow Launcher before updating its settings.'
}
$settingsPath = Join-Path $env:APPDATA 'FlowLauncher/Settings/Settings.json'
$installRoot = Split-Path -Parent $executable
$portablePaths = @((Join-Path $installRoot 'UserData')) + @(
  Get-ChildItem -LiteralPath $installRoot -Directory -Filter 'app-*' |
    ForEach-Object { Join-Path $_.FullName 'UserData' }
)
if (@($portablePaths | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0) {
  throw 'Portable Flow Launcher data detected; roaming settings were not changed.'
}
function Write-FlowFile {
  param([string]$Path, [string]$Content)
  $backupPath = $null
  $directory = Split-Path -Parent $Path
  New-Item -ItemType Directory -Path $directory -Force | Out-Null
  $temporaryPath = Join-Path $directory ([guid]::NewGuid().ToString() + '.tmp')
  try {
    [IO.File]::WriteAllText($temporaryPath, $Content, [Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $Path) {
      $backupPath = $Path + '.' + [guid]::NewGuid().ToString() + '.bak'
      [IO.File]::Replace($temporaryPath, $Path, $backupPath)
    } else {
      [IO.File]::Move($temporaryPath, $Path)
    }
  } finally {
    if (Test-Path -LiteralPath $temporaryPath) {
      Remove-Item -LiteralPath $temporaryPath -Force
    }
  }
  return $backupPath
}

function Get-FlowSettings {
  $existing = if (Test-Path -LiteralPath $settingsPath) {
    Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8
  } else { '{}' }
  Merge-FlowLauncherSettings -ExistingJson $existing -ManagedJson $managedJson
}

$managedJson = Get-Content (Join-Path $PSScriptRoot 'settings.json') -Raw
$merged = Get-FlowSettings
$themePath = Join-Path $env:APPDATA 'FlowLauncher/Themes/Zetshell.xaml'
$themeChanged = $false
$themeSetting = ($managedJson | ConvertFrom-Json).PSObject.Properties['Theme']
if ($null -ne $themeSetting -and $themeSetting.Value -ceq 'Zetshell') {
  $theme = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Zetshell.xaml'))
  if (([xml]$theme).DocumentElement.LocalName -ne 'ResourceDictionary') {
    throw 'Invalid Flow Launcher theme.'
  }
  $themeChanged = -not (Test-Path -LiteralPath $themePath -PathType Leaf) -or
    [IO.File]::ReadAllText($themePath) -cne $theme
}
$sessionId = (Get-Process -Id $PID).SessionId
$processes = @(
  Get-Process -Name 'Flow.Launcher' -ErrorAction SilentlyContinue |
    Where-Object {
      $_.SessionId -eq $sessionId -and $_.Path -and
      $_.Path.StartsWith($installRoot + '\', [StringComparison]::OrdinalIgnoreCase)
    }
)
$backupPath = $null
$themeBackupPath = $null
$changed = $merged.Changed -or $themeChanged
if ($changed) {
  foreach ($process in $processes) {
    Stop-FlowLauncherProcess -Process $process
  }
  # Re-read after normal exit so the final application save is preserved.
  $merged = Get-FlowSettings
  if ($themeChanged) {
    $themeBackupPath = Write-FlowFile -Path $themePath -Content $theme
  }
  if ($merged.Changed) {
    $backupPath = Write-FlowFile -Path $settingsPath -Content $merged.Json
  }
}
if ($changed -or $processes.Count -eq 0 -or
    @($processes | Where-Object { $_.HasExited }).Count -gt 0) {
  Start-Process -FilePath $executable | Out-Null
}
[PSCustomObject]@{
  Changed = $changed
  ThemeBackupPath = $themeBackupPath
  SettingsPath = $settingsPath
  BackupPath = $backupPath
}
