[CmdletBinding()]
param(
  [ValidateSet("desktop", "surface")]
  [string]$DeviceProfile = "desktop",

  [string]$ManagerPath = (
    Join-Path $env:ProgramFiles "glzr.io\GlazeWM\glazewm.exe"
  ),

  [string]$GlazeWMPath = (
    Join-Path $env:ProgramFiles "glzr.io\GlazeWM\cli\glazewm.exe"
  ),

  [string]$ConfigRoot = (
    Join-Path $env:USERPROFILE ".glzr\glazewm"
  ),

  [string]$RuntimeRoot = (
    Join-Path $env:LOCALAPPDATA "dotfiles\glazewm"
  ),

  [ValidatePattern('^\d+\.\d+\.\d+$')]
  [string]$RequiredVersion = "3.10.1",

  [ValidateRange(1, 60)]
  [int]$StartupTimeoutSeconds = 15,

  [ValidateRange(1, 120)]
  [int]$ZebarStartupTimeoutSeconds = 30,

  [ValidateRange(1, 300)]
  [int]$StartupAppsTimeoutSeconds = 150,

  [switch]$PreserveZebarRuntime,

  [switch]$AllowZebarRuntimeStop,

  [switch]$SkipStartupApps
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$rollbackSafetyModule = Join-Path $PSScriptRoot "..\rollback\RollbackSafety.psm1"
Import-Module $rollbackSafetyModule -Force -ErrorAction Stop
Assert-KomorebiInactive

$processModule = Join-Path $PSScriptRoot "GlazeWMProcess.psm1"
Import-Module $processModule -Force -ErrorAction Stop

if ($env:OS -ne "Windows_NT") {
  throw "This script must run on Windows."
}

$executablesPresent = (
  (Test-Path -LiteralPath $ManagerPath -PathType Leaf) -and
  (Test-Path -LiteralPath $GlazeWMPath -PathType Leaf)
)
if (-not $executablesPresent) {
  & winget.exe install `
    --id "glzr-io.glazewm" `
    --exact `
    --source winget `
    --version $RequiredVersion `
    --silent `
    --disable-interactivity `
    --accept-source-agreements `
    --accept-package-agreements
  if ($LASTEXITCODE -ne 0) {
    throw "WinGet could not install glzr-io.glazewm."
  }
}

if (
  -not (Test-Path -LiteralPath $ManagerPath -PathType Leaf) -or
  -not (Test-Path -LiteralPath $GlazeWMPath -PathType Leaf)
) {
  throw "GlazeWM executables were not found after WinGet installation."
}

$versionOutput = (& $GlazeWMPath --version 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $versionOutput -notmatch '^glazewm (\d+\.\d+\.\d+)$') {
  throw "Unable to determine the installed GlazeWM version: $versionOutput"
}
$installedVersion = [version]$Matches[1]
$requiredSemanticVersion = [version]$RequiredVersion
if ($installedVersion -lt $requiredSemanticVersion) {
  & winget.exe upgrade `
    --id "glzr-io.glazewm" `
    --exact `
    --source winget `
    --version $RequiredVersion `
    --silent `
    --disable-interactivity `
    --accept-source-agreements `
    --accept-package-agreements
  $upgradeExitCode = $LASTEXITCODE
  $reinstallRequiredExitCodes = @(
    -1978335189, # 0x8A15002B: no applicable update
    -1978335090  # 0x8A15008E: install technology mismatch
  )
  if ($upgradeExitCode -in $reinstallRequiredExitCodes) {
    & winget.exe uninstall `
      --id "glzr-io.glazewm" `
      --exact `
      --source winget `
      --version $installedVersion `
      --silent `
      --disable-interactivity
    $uninstallExitCode = $LASTEXITCODE
    if ($uninstallExitCode -eq 1603) {
      throw (
        "GlazeWM $installedVersion uses a machine-wide MSI that requires " +
        "administrator approval to remove. Open an elevated PowerShell, " +
        "run 'winget uninstall --id glzr-io.glazewm --exact --version " +
        "$installedVersion', then rerun this installer."
      )
    }
    if ($uninstallExitCode -ne 0) {
      throw (
        "WinGet could not remove the incompatible GlazeWM package " +
        "(exit code $uninstallExitCode)."
      )
    }
    & winget.exe install `
      --id "glzr-io.glazewm" `
      --exact `
      --source winget `
      --version $RequiredVersion `
      --silent `
      --disable-interactivity `
      --accept-source-agreements `
      --accept-package-agreements
    if ($LASTEXITCODE -ne 0) {
      throw "WinGet could not reinstall glzr-io.glazewm $RequiredVersion."
    }
  } elseif ($upgradeExitCode -ne 0) {
    throw (
      "WinGet could not upgrade glzr-io.glazewm from " +
      "$installedVersion to $RequiredVersion."
    )
  }
} elseif ($installedVersion -gt $requiredSemanticVersion) {
  throw (
    "Installed GlazeWM $installedVersion is newer than the supported " +
    "$RequiredVersion."
  )
}

$versionOutput = (& $GlazeWMPath --version 2>&1 | Out-String).Trim()
if (
  $LASTEXITCODE -ne 0 -or
  $versionOutput -ne "glazewm $RequiredVersion"
) {
  throw (
    "Unexpected GlazeWM version. Expected $RequiredVersion, got: " +
    $versionOutput
  )
}

function Get-GlazeHelperProcess {
  param([Parameter(Mandatory = $true)][string]$ScriptPath)

  return Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
    Where-Object {
      $null -ne $_.CommandLine -and
      $_.CommandLine.IndexOf(
        $ScriptPath,
        [StringComparison]::OrdinalIgnoreCase
      ) -ge 0
    } |
    Select-Object -First 1
}

function Wait-GlazeHelperExit {
  param(
    [Parameter(Mandatory = $true)][int]$ProcessId,
    [Parameter(Mandatory = $true)][int]$TimeoutSeconds
  )

  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  do {
    $process = Get-CimInstance `
      Win32_Process `
      -Filter "ProcessId = $ProcessId" `
      -ErrorAction SilentlyContinue
    if ($null -eq $process) {
      return
    }
    Start-Sleep -Milliseconds 250
  } while ((Get-Date) -lt $deadline)

  throw "GlazeWM helper PID $ProcessId did not stop."
}

function Get-ZetshellZebarProcess {
  param([string]$WidgetName = "bar")
  Import-Module (Join-Path $PSScriptRoot "GlazeWMMonitorSync.psm1") -DisableNameChecking
  $processes = @(Get-Process -Name "zebar" -ErrorAction SilentlyContinue)
  return Get-ZebarManagedBar -WidgetName $WidgetName -Processes $processes
}

function Start-HiddenPowerShellScript {
  param([Parameter(Mandatory = $true)][string]$ScriptPath)

  return Start-Process `
    -FilePath "powershell.exe" `
    -ArgumentList @(
      "-NoProfile",
      "-ExecutionPolicy", "Bypass",
      "-WindowStyle", "Hidden",
      "-File", "`"$ScriptPath`""
    ) `
    -WindowStyle Hidden `
    -PassThru
}

function Install-GlazeStartupSettingsShortcut {
  param([string]$ScriptPath)

  if ($ScriptPath -match '["\r\n]') {
    throw "The startup settings shortcut path contains unsupported characters."
  }
  $programs = [Environment]::GetFolderPath([Environment+SpecialFolder]::Programs)
  $destination = Join-Path $programs "GlazeWM Startup Apps.lnk"
  $powerShell = Join-Path ([Environment]::SystemDirectory) "WindowsPowerShell\v1.0\powershell.exe"
  $arguments = '-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $ScriptPath + '"'
  $shell = New-Object -ComObject WScript.Shell
  if (Test-Path -LiteralPath $destination -PathType Leaf) {
    $current = $shell.CreateShortcut($destination)
    if ($current.TargetPath -eq $powerShell -and $current.Arguments -eq $arguments) {
      return
    }
    throw "A different shortcut already uses the name GlazeWM Startup Apps."
  }
  $shortcut = $shell.CreateShortcut($destination)
  $shortcut.TargetPath = $powerShell
  $shortcut.Arguments = $arguments
  $shortcut.WorkingDirectory = Split-Path -Parent $ScriptPath
  $shortcut.Description = "Configure startup applications and workspace placement"
  $shortcut.Save()
}

function Wait-GlazeWMReady {
  param(
    [Parameter(Mandatory = $true)][string]$CliPath,
    [Parameter(Mandatory = $true)][int]$TimeoutSeconds
  )

  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  do {
    Start-Sleep -Milliseconds 250
    try {
      & $CliPath query app-metadata 2>$null | Out-Null
      if ($LASTEXITCODE -eq 0) {
        return $true
      }
    } catch {
      # Retry until the bounded deadline while the IPC server initializes.
    }
  } while ((Get-Date) -lt $deadline)

  return $false
}

function Start-ManagedZebar {
  param([Parameter(Mandatory = $true)][object]$ZebarState)

  $widgetName = if ($ZebarState.PSObject.Properties.Name -contains "WidgetName") {
    [string]$ZebarState.WidgetName
  } else { "bar" }
  $presetName = if ($ZebarState.PSObject.Properties.Name -contains "PresetName") {
    [string]$ZebarState.PresetName
  } else { "primary-monitor" }
  Start-Process `
    -FilePath $ZebarState.ZebarPath `
    -ArgumentList @(
      "start-widget-preset",
      "--pack", $ZebarState.Pack,
      "--widget-name", $widgetName,
      "--preset", $presetName
    ) `
    -WindowStyle Hidden |
    Out-Null
}

$startupDirectory = [Environment]::GetFolderPath("Startup")
$komorebiShortcut = Join-Path $startupDirectory "komorebi.lnk"
if (Test-Path -LiteralPath $komorebiShortcut -PathType Leaf) {
  throw (
    "Disable Komorebi autostart before installing GlazeWM: " +
    $komorebiShortcut
  )
}

$sourceConfigName = if ($DeviceProfile -eq "surface") {
  "config.surface.yaml"
} else {
  "config.yaml"
}
$sourceConfig = Join-Path $PSScriptRoot $sourceConfigName
$sourceModule = Join-Path $PSScriptRoot "GlazeWMAutoTile.psm1"
$sourceWorkspaceHelpers = Join-Path `
  $PSScriptRoot `
  "GlazeWMWorkspaceHelpers.ps1"
$sourceDaemon = Join-Path $PSScriptRoot "autotile.ps1"
$sourceMonitorSyncModule = Join-Path `
  $PSScriptRoot `
  "GlazeWMMonitorSync.psm1"
$sourceSafeRestartModule = Join-Path `
  $PSScriptRoot `
  "GlazeWMSafeRestart.psm1"
$sourceMonitorSyncScript = Join-Path `
  $PSScriptRoot `
  "Sync-GlazeMonitorLayout.ps1"
$sourceSurfaceDisplayModule = Join-Path $PSScriptRoot "GlazeSurfaceDisplay.psm1"
$sourceSurfaceWatcher = Join-Path $PSScriptRoot "Watch-GlazeSurfaceDisplay.ps1"
$sourceStartupScript = Join-Path $PSScriptRoot "Start-GlazeWorkspaceApps.ps1"
$sourceStartupConfigModule = Join-Path $PSScriptRoot "GlazeWMStartupConfig.psm1"
$sourceStartupEditor = Join-Path $PSScriptRoot "Edit-GlazeStartupApps.ps1"
$sourceStartupPicker = Join-Path $PSScriptRoot "GlazeWMStartupAppPicker.ps1"
$sourceAuxiliaryModule = Join-Path $PSScriptRoot "GlazeWMAuxiliaryWindows.psm1"
$sourceStartupConfig = Join-Path $PSScriptRoot "startup-apps.json"
$sourceZebarInstaller = Join-Path $PSScriptRoot "..\zebar\install.ps1"

foreach ($sourcePath in @(
  $sourceConfig,
  $sourceModule,
  $sourceWorkspaceHelpers,
  $sourceDaemon,
  $sourceMonitorSyncModule,
  $sourceSafeRestartModule,
  $sourceMonitorSyncScript,
  $sourceSurfaceDisplayModule,
  $sourceSurfaceWatcher,
  $sourceStartupScript,
  $sourceStartupConfigModule,
  $sourceStartupEditor,
  $sourceStartupPicker,
  $sourceAuxiliaryModule,
  $sourceStartupConfig,
  $sourceZebarInstaller
)) {
  if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
    throw "Required GlazeWM file not found: $sourcePath"
  }
}

New-Item -ItemType Directory -Path $ConfigRoot -Force | Out-Null
New-Item -ItemType Directory -Path $RuntimeRoot -Force | Out-Null

$liveConfig = Join-Path $ConfigRoot "config.yaml"
$runtimeDeployments = @(
  [pscustomobject]@{
    Source = $sourceModule
    Destination = Join-Path $RuntimeRoot "GlazeWMAutoTile.psm1"
  },
  [pscustomobject]@{
    Source = $sourceWorkspaceHelpers
    Destination = Join-Path $RuntimeRoot "GlazeWMWorkspaceHelpers.ps1"
  },
  [pscustomobject]@{
    Source = $sourceDaemon
    Destination = Join-Path $RuntimeRoot "autotile.ps1"
  },
  [pscustomobject]@{
    Source = $sourceMonitorSyncModule
    Destination = Join-Path $RuntimeRoot "GlazeWMMonitorSync.psm1"
  },
  [pscustomobject]@{
    Source = $sourceSafeRestartModule
    Destination = Join-Path $RuntimeRoot "GlazeWMSafeRestart.psm1"
  },
  [pscustomobject]@{
    Source = $sourceMonitorSyncScript
    Destination = Join-Path $RuntimeRoot "Sync-GlazeMonitorLayout.ps1"
  },
  [pscustomobject]@{
    Source = $sourceSurfaceDisplayModule
    Destination = Join-Path $RuntimeRoot "GlazeSurfaceDisplay.psm1"
  },
  [pscustomobject]@{
    Source = $sourceSurfaceWatcher
    Destination = Join-Path $RuntimeRoot "Watch-GlazeSurfaceDisplay.ps1"
  },
  [pscustomobject]@{
    Source = $sourceStartupScript
    Destination = Join-Path $RuntimeRoot "Start-GlazeWorkspaceApps.ps1"
  },
  [pscustomobject]@{
    Source = $sourceStartupConfigModule
    Destination = Join-Path $RuntimeRoot "GlazeWMStartupConfig.psm1"
  },
  [pscustomobject]@{
    Source = $sourceStartupEditor
    Destination = Join-Path $RuntimeRoot "Edit-GlazeStartupApps.ps1"
  },
  [pscustomobject]@{
    Source = $sourceStartupPicker
    Destination = Join-Path $RuntimeRoot "GlazeWMStartupAppPicker.ps1"
  },
  [pscustomobject]@{
    Source = $sourceAuxiliaryModule
    Destination = Join-Path $RuntimeRoot "GlazeWMAuxiliaryWindows.psm1"
  },
  [pscustomobject]@{
    Source = $sourceStartupConfig
    Destination = Join-Path $RuntimeRoot "startup-apps.json"
  }
)

$existingManagers = @(
  Get-Process -Name "glazewm" -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -ne $GlazeWMPath }
)
if ($existingManagers.Count -gt 1) {
  throw "Multiple GlazeWM manager processes are running."
}
$manager = $existingManagers | Select-Object -First 1
$managerWasRunning = $null -ne $manager
if ($managerWasRunning) {
  & $GlazeWMPath query app-metadata 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    throw "The running GlazeWM manager is not reachable through IPC."
  }
}
if ($SkipStartupApps -and -not $PreserveZebarRuntime) {
  throw "SkipStartupApps requires PreserveZebarRuntime."
}
if ($SkipStartupApps -and -not $managerWasRunning) {
  throw "SkipStartupApps requires an already-running GlazeWM manager."
}

$rollbackRoot = Join-Path (
  [IO.Path]::GetTempPath()
) ("glazewm-install-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $rollbackRoot -Force | Out-Null
$runtimeSnapshots = @(
  foreach ($deployment in $runtimeDeployments) {
    $destinationExisted = Test-Path `
      -LiteralPath $deployment.Destination `
      -PathType Leaf
    $snapshotPath = Join-Path $rollbackRoot (
      [guid]::NewGuid().ToString("N") + ".bak"
    )
    if ($destinationExisted) {
      Copy-Item `
        -LiteralPath $deployment.Destination `
        -Destination $snapshotPath `
        -Force
    }
    [pscustomobject]@{
      Destination = $deployment.Destination
      Existed = $destinationExisted
      Snapshot = $snapshotPath
    }
  }
)

$runKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$runProperty = $null
if (Test-Path -LiteralPath $runKey) {
  $runProperty = (
    Get-ItemProperty -LiteralPath $runKey -ErrorAction SilentlyContinue
  ).PSObject.Properties["GlazeWM"]
}
$runValueExisted = $null -ne $runProperty
$previousRunValue = if ($runValueExisted) {
  [string]$runProperty.Value
} else {
  $null
}

$liveConfigExisted = Test-Path -LiteralPath $liveConfig -PathType Leaf
$backupPath = $null
if (
  $liveConfigExisted -and
  (Get-FileHash -LiteralPath $liveConfig -Algorithm SHA256).Hash -ne
    (Get-FileHash -LiteralPath $sourceConfig -Algorithm SHA256).Hash
) {
  $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
  $backupPath = Join-Path $ConfigRoot "config.before-dotfiles-$timestamp.yaml"
  Copy-Item -LiteralPath $liveConfig -Destination $backupPath -Force
}

$deployedDaemon = Join-Path $RuntimeRoot "autotile.ps1"
$deployedMonitorSyncScript = Join-Path `
  $RuntimeRoot `
  "Sync-GlazeMonitorLayout.ps1"
$deployedStartupScript = Join-Path $RuntimeRoot "Start-GlazeWorkspaceApps.ps1"
$deployedSurfaceDisplayModule = Join-Path `
  $RuntimeRoot `
  "GlazeSurfaceDisplay.psm1"
$deployedSurfaceWatcher = Join-Path $RuntimeRoot "Watch-GlazeSurfaceDisplay.ps1"
$startupStatePath = Join-Path $RuntimeRoot "startup-apps-state.json"
$startupErrorPath = Join-Path $RuntimeRoot "startup-apps-error.log"
$daemon = $null
$zebarState = $null
$state = $null
$installationSucceeded = $false
$managerStartedByInstaller = $false
$preserveStartedRuntime = $false
$startedRuntimeAutostartRegistered = $false
$daemonWasRunning = $false
$surfaceWatcherWasRunning = $false
$startedDaemonProcess = $null
$startupAppsProcess = $null
$surfaceWatcherProcess = $null
$zebarDeploymentChanged = $false
$zebarDestination = Join-Path $env:USERPROFILE ".glzr\zebar\zetshell"
$zebarSnapshot = Join-Path $rollbackRoot "zebar"
$zebarDestinationExisted = Test-Path `
  -LiteralPath $zebarDestination `
  -PathType Container
$zebarWasRunningBeforeInstall = @(
  Get-Process -Name "zebar" -ErrorAction SilentlyContinue
).Count -gt 0
$previousZebarWidgetName = "bar"
$previousZebarPresetName = "primary-monitor"
if ($zebarDestinationExisted) {
  Copy-Item `
    -LiteralPath $zebarDestination `
    -Destination $zebarSnapshot `
    -Recurse
  try {
    $previousZebarPack = Get-Content `
      -LiteralPath (Join-Path $zebarSnapshot "zpack.json") `
      -Raw |
      ConvertFrom-Json
    $previousZebarWidget = @($previousZebarPack.widgets)[0]
    $previousZebarWidgetName = [string]$previousZebarWidget.name
    $previousZebarPresetName = [string](@($previousZebarWidget.presets)[0].name)
  } catch {
    # Retain the legacy desktop defaults for an unreadable previous pack.
  }
}
$runStartupApps = $DeviceProfile -eq "desktop"
$managedZebarWidgetName = if ($DeviceProfile -eq "surface") {
  "surface-bar"
} else { "bar" }
# Suspend periodic recovery across pack replacement and rollback, including profile changes.
$barMutex = [Threading.Mutex]::new($false, "Local\DotfilesSurfaceZebar")
$barLock = $false
try {
  try {
    $barLock = $barMutex.WaitOne([TimeSpan]::FromSeconds(15))
  } catch [Threading.AbandonedMutexException] {
    $barLock = $true
  }
  if (-not $barLock) { throw "Timed out waiting for the Surface Zebar check." }
} catch {
  $barMutex.Dispose()
  throw
}

try {
  if ($PreserveZebarRuntime -and -not $managerWasRunning) {
    throw (
      "Preserving Zebar requires an already-running GlazeWM manager because " +
      "manager startup executes configured startup commands."
    )
  }
  if ($PreserveZebarRuntime) {
    $zebarState = $null
  } else {
    if ($DeviceProfile -eq "surface") {
      Import-Module $sourceSurfaceDisplayModule -Force -ErrorAction Stop
      $internalDisplay = Get-SurfaceInternalDisplay `
        -Displays @(Get-SurfaceActiveDisplays)
      $zebarState = & $sourceZebarInstaller `
        -DeviceProfile surface `
        -InternalMonitorName ([string]$internalDisplay.DeviceName) `
        -AllowRuntimeStop:$AllowZebarRuntimeStop |
        Select-Object -Last 1
    } else {
      $zebarState = & $sourceZebarInstaller `
        -DeviceProfile desktop `
        -AllowRuntimeStop:$AllowZebarRuntimeStop |
        Select-Object -Last 1
    }
    $zebarDeploymentChanged = [bool]$zebarState.Changed
  }
  Copy-Item -LiteralPath $sourceConfig -Destination $liveConfig -Force
  foreach ($deployment in $runtimeDeployments) {
    Copy-Item `
      -LiteralPath $deployment.Source `
      -Destination $deployment.Destination `
      -Force
  }
  $existingStartupHelper = Get-GlazeHelperProcess `
    -ScriptPath $deployedStartupScript
  if ($null -ne $existingStartupHelper) {
    Stop-GlazeProcessTree -ProcessId $existingStartupHelper.ProcessId
    Wait-GlazeHelperExit `
      -ProcessId $existingStartupHelper.ProcessId `
      -TimeoutSeconds $StartupTimeoutSeconds
  }

  $existingDaemon = Get-GlazeHelperProcess -ScriptPath $deployedDaemon
  $daemonWasRunning = $null -ne $existingDaemon
  if ($daemonWasRunning) {
    Stop-GlazeProcessTree -ProcessId $existingDaemon.ProcessId
    Wait-GlazeHelperExit `
      -ProcessId $existingDaemon.ProcessId `
      -TimeoutSeconds $StartupTimeoutSeconds
  }

  $existingSurfaceWatcher = Get-GlazeHelperProcess `
    -ScriptPath $deployedSurfaceWatcher
  $surfaceWatcherWasRunning = $null -ne $existingSurfaceWatcher
  if ($surfaceWatcherWasRunning) {
    Stop-GlazeProcessTree -ProcessId $existingSurfaceWatcher.ProcessId
    Wait-GlazeHelperExit `
      -ProcessId $existingSurfaceWatcher.ProcessId `
      -TimeoutSeconds $StartupTimeoutSeconds
  }

  Remove-Item `
    -LiteralPath $startupStatePath `
    -Force `
    -ErrorAction SilentlyContinue
  Remove-Item `
    -LiteralPath $startupErrorPath `
    -Force `
    -ErrorAction SilentlyContinue

  if ($managerWasRunning) {
    & $GlazeWMPath command wm-reload-config 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
      throw "GlazeWM could not reload the deployed config."
    }
  } else {
    $manager = Start-Process `
      -FilePath $ManagerPath `
      -ArgumentList @("start", "--config=`"$liveConfig`"") `
      -PassThru
    $managerStartedByInstaller = $true
    $preserveStartedRuntime = $true

    if (-not (Test-Path -LiteralPath $runKey)) {
      New-Item -Path $runKey | Out-Null
    }
    Set-ItemProperty `
      -Path $runKey `
      -Name "GlazeWM" `
      -Value "`"$ManagerPath`"" `
      -Type String
    $startedRuntimeAutostartRegistered = $true
  }

  if (-not (Wait-GlazeWMReady `
    -CliPath $GlazeWMPath `
    -TimeoutSeconds $StartupTimeoutSeconds
  )) {
    throw "GlazeWM did not become ready within $StartupTimeoutSeconds seconds."
  }

  if ($DeviceProfile -eq "surface") {
    Import-Module $deployedSurfaceDisplayModule -Force -ErrorAction Stop
    Invoke-GlazeSurfaceWorkspaceSync `
      -GlazeWMPath $GlazeWMPath | Out-Null
  }

  if ($managerWasRunning) {
    $startedDaemonProcess = Start-HiddenPowerShellScript `
      -ScriptPath $deployedDaemon
    if ($runStartupApps -and -not $SkipStartupApps) {
      $startupAppsProcess = Start-HiddenPowerShellScript `
        -ScriptPath $deployedStartupScript
    }
    if ($DeviceProfile -eq "surface") {
      $surfaceWatcherProcess = Start-HiddenPowerShellScript `
        -ScriptPath $deployedSurfaceWatcher
    } elseif ($PreserveZebarRuntime) {
      & $deployedMonitorSyncScript `
        -GlazeWMPath $GlazeWMPath | Out-Null
    } else {
      & $deployedMonitorSyncScript `
        -GlazeWMPath $GlazeWMPath `
        -ZebarPath $zebarState.ZebarPath `
        -RestartZebar | Out-Null
    }
  }

  $daemonDeadline = (Get-Date).AddSeconds($StartupTimeoutSeconds)
  $daemon = $null
  do {
    Start-Sleep -Milliseconds 250
    $daemon = Get-GlazeHelperProcess -ScriptPath $deployedDaemon
    if (
      $null -ne $startedDaemonProcess -and
      $null -ne $daemon -and
      $daemon.ProcessId -ne $startedDaemonProcess.Id
    ) {
      $daemon = $null
    }
  } while ($null -eq $daemon -and (Get-Date) -lt $daemonDeadline)

  if ($null -eq $daemon) {
    throw "GlazeWM started, but the automatic tiling helper did not."
  }
  Start-Sleep -Seconds 1
  if ($null -eq (Get-CimInstance `
    Win32_Process `
    -Filter "ProcessId = $($daemon.ProcessId)" `
    -ErrorAction SilentlyContinue
  )) {
    throw "The automatic tiling helper exited during startup."
  }

  if ($DeviceProfile -eq "surface") {
    $surfaceWatcherDeadline = (Get-Date).AddSeconds($StartupTimeoutSeconds)
    do {
      Start-Sleep -Milliseconds 250
      $surfaceWatcher = Get-GlazeHelperProcess `
        -ScriptPath $deployedSurfaceWatcher
    } while (
      $null -eq $surfaceWatcher -and
      (Get-Date) -lt $surfaceWatcherDeadline
    )
    if ($null -eq $surfaceWatcher) {
      throw "GlazeWM started, but the Surface display watcher did not."
    }
  }

  if ($DeviceProfile -eq "surface" -and -not $PreserveZebarRuntime) {
    Wait-SurfaceZebar -TimeoutSeconds $ZebarStartupTimeoutSeconds
  } elseif (-not $PreserveZebarRuntime) {
    $zebarDeadline = (Get-Date).AddSeconds($ZebarStartupTimeoutSeconds)
    $zebarProcess = $null
    do {
      Start-Sleep -Milliseconds 250
      $zebarProcess = Get-ZetshellZebarProcess `
        -WidgetName $managedZebarWidgetName
    } while ($null -eq $zebarProcess -and (Get-Date) -lt $zebarDeadline)
    if ($null -eq $zebarProcess) {
      throw "Zebar did not start within $ZebarStartupTimeoutSeconds seconds."
    }
  }

  if ($runStartupApps -and -not $SkipStartupApps) {
    $startupAppsDeadline = (Get-Date).AddSeconds($StartupAppsTimeoutSeconds)
    do {
      Start-Sleep -Milliseconds 250
      if (Test-Path -LiteralPath $startupErrorPath -PathType Leaf) {
        throw "The startup application helper failed. See: $startupErrorPath"
      }
    } while (
      -not (Test-Path -LiteralPath $startupStatePath -PathType Leaf) -and
      (Get-Date) -lt $startupAppsDeadline
    )

    if (-not (Test-Path -LiteralPath $startupStatePath -PathType Leaf)) {
      throw (
        "Startup applications did not complete within " +
        "$StartupAppsTimeoutSeconds seconds."
      )
    }

    try {
      $startupState = Get-Content -LiteralPath $startupStatePath -Raw |
        ConvertFrom-Json
    } catch {
      throw "The startup application state is invalid: $startupStatePath"
    }
    if (
      $startupState.PSObject.Properties.Name -notcontains "ApplicationCount" -or
      [int]$startupState.ApplicationCount -lt 0
    ) {
      throw "The startup application state contains an invalid application count."
    }
    if (
      $startupState.PSObject.Properties.Name -notcontains
        "WorkspaceSynchronized" -or
      -not [bool]$startupState.WorkspaceSynchronized
    ) {
      throw "Startup workspace monitor synchronization did not complete."
    }
  }

  if (-not (Test-Path -LiteralPath $runKey)) {
    New-Item -Path $runKey | Out-Null
  }
  Set-ItemProperty `
    -Path $runKey `
    -Name "GlazeWM" `
    -Value "`"$ManagerPath`"" `
    -Type String

  $state = [pscustomobject]@{
    DeviceProfile = $DeviceProfile
    ConfigPath = $liveConfig
    ManagerProcessId = $manager.Id
    AutoTileProcessId = $daemon.ProcessId
  }
  $state | ConvertTo-Json | Set-Content `
    -LiteralPath (Join-Path $RuntimeRoot "managed-state.json") `
    -Encoding UTF8
  if ($runStartupApps) {
    Install-GlazeStartupSettingsShortcut -ScriptPath (Join-Path $RuntimeRoot "Edit-GlazeStartupApps.ps1")
  }
  $installationSucceeded = $true
} finally {
  try {
    if (-not $installationSucceeded -and $preserveStartedRuntime) {
      if (-not (Wait-GlazeWMReady `
        -CliPath $GlazeWMPath `
        -TimeoutSeconds $StartupTimeoutSeconds
      )) {
        if ($null -ne $manager -and -not $manager.HasExited) {
          throw (
            "The newly started GlazeWM manager is alive but its IPC server " +
            "is unreachable. Runtime files were preserved for recovery."
          )
        }
        $manager = Start-Process `
          -FilePath $ManagerPath `
          -ArgumentList @("start", "--config=`"$liveConfig`"") `
          -PassThru
        if (-not (Wait-GlazeWMReady `
          -CliPath $GlazeWMPath `
          -TimeoutSeconds $StartupTimeoutSeconds
        )) {
          throw (
            "GlazeWM recovery failed after installation validation failed. " +
            "Runtime files were preserved."
          )
        }
      }
      if (-not $startedRuntimeAutostartRegistered) {
        try {
          if (-not (Test-Path -LiteralPath $runKey)) {
            New-Item -Path $runKey | Out-Null
          }
          Set-ItemProperty `
            -Path $runKey `
            -Name "GlazeWM" `
            -Value "`"$ManagerPath`"" `
            -Type String
          $startedRuntimeAutostartRegistered = $true
        } catch {
          Write-Warning (
            "GlazeWM is preserved for this session, but autostart could not " +
            "be registered: " + $_.Exception.Message
          )
        }
      }
      $preservedScope = if ($startedRuntimeAutostartRegistered) {
        "config, runtime files, and autostart entry were"
      } else {
        "config and runtime files were"
      }
      Write-Warning (
        "GlazeWM started before installation failed. Its $preservedScope " +
        "preserved to avoid orphaning cloaked windows. Run this installer " +
        "again to finish validation."
      )
    } elseif (-not $installationSucceeded) {
      if (
        $null -ne $surfaceWatcherProcess -and
        -not $surfaceWatcherProcess.HasExited
      ) {
        Stop-GlazeProcessTree `
          -ProcessId $surfaceWatcherProcess.Id `
          -ErrorAction SilentlyContinue
      }
      if ($null -ne $startupAppsProcess -and -not $startupAppsProcess.HasExited) {
        Stop-Process `
          -Id $startupAppsProcess.Id `
          -Force `
          -ErrorAction SilentlyContinue
      }
      if ($zebarDeploymentChanged) {
        Get-Process -Name "zebar" -ErrorAction SilentlyContinue |
          Stop-Process -Force -ErrorAction SilentlyContinue
        Remove-Item `
          -LiteralPath $zebarDestination `
          -Recurse `
          -Force `
          -ErrorAction SilentlyContinue
        if ($zebarDestinationExisted) {
          Copy-Item `
            -LiteralPath $zebarSnapshot `
            -Destination $zebarDestination `
            -Recurse
        }
        if ($zebarWasRunningBeforeInstall -and $zebarDestinationExisted) {
          Start-Process `
            -FilePath $zebarState.ZebarPath `
            -ArgumentList @(
              "start-widget-preset",
              "--pack", "zetshell",
              "--widget-name", $previousZebarWidgetName,
              "--preset", $previousZebarPresetName
            ) `
            -WindowStyle Hidden |
            Out-Null
        }
      }
      if (
        $null -ne $startedDaemonProcess -and
        -not $startedDaemonProcess.HasExited
      ) {
        try {
        Stop-GlazeProcessTree -ProcessId $startedDaemonProcess.Id
          Wait-GlazeHelperExit `
            -ProcessId $startedDaemonProcess.Id `
            -TimeoutSeconds $StartupTimeoutSeconds
        } catch {
          Write-Warning (
            "Rollback could not stop the new automatic tiling helper: " +
            $_.Exception.Message
          )
        }
      }
      if (
        $null -ne $daemon -and
        (
          $null -eq $startedDaemonProcess -or
          $daemon.ProcessId -ne $startedDaemonProcess.Id
        )
      ) {
        try {
          Stop-GlazeProcessTree -ProcessId $daemon.ProcessId
        } catch {
          # The rollback error below reports the complete recovery failure.
        }
      }
      if ($null -ne $backupPath) {
        Copy-Item -LiteralPath $backupPath -Destination $liveConfig -Force
      } elseif (-not $liveConfigExisted) {
        Remove-Item -LiteralPath $liveConfig -Force -ErrorAction SilentlyContinue
      }

      foreach ($snapshot in $runtimeSnapshots) {
        if ($snapshot.Existed) {
          Copy-Item `
            -LiteralPath $snapshot.Snapshot `
            -Destination $snapshot.Destination `
            -Force
        } else {
          Remove-Item `
            -LiteralPath $snapshot.Destination `
            -Force `
            -ErrorAction SilentlyContinue
        }
      }

      if ($runValueExisted) {
        if (-not (Test-Path -LiteralPath $runKey)) {
          New-Item -Path $runKey | Out-Null
        }
        Set-ItemProperty `
          -Path $runKey `
          -Name "GlazeWM" `
          -Value $previousRunValue `
          -Type String
      } elseif (Test-Path -LiteralPath $runKey) {
        Remove-ItemProperty `
          -LiteralPath $runKey `
          -Name "GlazeWM" `
          -Force `
          -ErrorAction SilentlyContinue
      }
      if ($managerWasRunning -or $managerStartedByInstaller) {
        try {
          & $GlazeWMPath command wm-reload-config 2>$null | Out-Null
          if ($LASTEXITCODE -ne 0) {
            throw "GlazeWM rejected the restored config."
          }
        } catch {
          Write-Warning (
            "Rollback could not reload the previous GlazeWM config: " +
            $_.Exception.Message
          )
        }
      }
      if ($daemonWasRunning) {
        try {
          $restoredDaemonDeadline = (Get-Date).AddSeconds(
            $StartupTimeoutSeconds
          )
          do {
            $restoredDaemon = Get-GlazeHelperProcess `
              -ScriptPath $deployedDaemon
            if ($null -ne $restoredDaemon) {
              break
            }
            Start-Sleep -Milliseconds 250
          } while ((Get-Date) -lt $restoredDaemonDeadline)
          if ($null -eq $restoredDaemon) {
            [void](Start-HiddenPowerShellScript -ScriptPath $deployedDaemon)
          }
        } catch {
          Write-Warning (
            "Rollback could not restart the automatic tiling helper: " +
            $_.Exception.Message
          )
        }
      }
      if (
        $surfaceWatcherWasRunning -and
        $null -eq (Get-GlazeHelperProcess -ScriptPath $deployedSurfaceWatcher)
      ) {
        try {
          [void](Start-HiddenPowerShellScript -ScriptPath $deployedSurfaceWatcher)
        } catch {
          Write-Warning (
            "Rollback could not restart the Surface display watcher: " +
            $_.Exception.Message
          )
        }
      }
      if (
        $DeviceProfile -eq "desktop" -and
        $null -ne $zebarState -and
        -not $zebarDeploymentChanged -and
        $null -eq (Get-ZetshellZebarProcess -WidgetName $managedZebarWidgetName)
      ) {
        Start-ManagedZebar -ZebarState $zebarState
      }
    }
    Remove-Item `
      -LiteralPath $rollbackRoot `
      -Recurse `
      -Force `
      -ErrorAction SilentlyContinue
  } finally {
    $barMutex.ReleaseMutex()
    $barMutex.Dispose()
  }
}
$state
