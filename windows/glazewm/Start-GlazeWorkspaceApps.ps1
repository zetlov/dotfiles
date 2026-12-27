param(
  [string]$ConfigPath = (Join-Path $PSScriptRoot "startup-apps.json"),
  [string]$GlazeWMPath = (
    Join-Path $env:ProgramFiles "glzr.io\GlazeWM\cli\glazewm.exe"
  )
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$errorLogPath = Join-Path $PSScriptRoot "startup-apps-error.log"
$statePath = Join-Path $PSScriptRoot "startup-apps-state.json"
Remove-Item -LiteralPath $errorLogPath -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
trap {
  $_ | Out-String | Set-Content -LiteralPath $errorLogPath -Encoding UTF8
  exit 1
}

if ($env:OS -ne "Windows_NT") {
  throw "This startup launcher must run on Windows."
}

$safeRestartToken = [string]$env:DOTFILES_GLAZE_SAFE_RESTART
$safeRestartMarkerPath = if ($safeRestartToken -match '^[a-f0-9]{32}$') {
  Join-Path $PSScriptRoot "safe-restart-$safeRestartToken.pending"
} else {
  ""
}
if (
  -not [string]::IsNullOrWhiteSpace($safeRestartMarkerPath) -and
  (Test-Path -LiteralPath $safeRestartMarkerPath -PathType Leaf) -and
  (Get-Content -LiteralPath $safeRestartMarkerPath -Raw) -eq $safeRestartToken
) {
  Remove-Item -LiteralPath $safeRestartMarkerPath -Force
  [pscustomobject]@{
    CompletedAt = (Get-Date).ToString("o")
    ApplicationCount = 0
    WorkspaceSynchronized = $false
    SafeRestartDeferred = $true
  } | ConvertTo-Json | Set-Content -LiteralPath $statePath -Encoding UTF8
  exit 0
}

$configurationError = $null
try {
  Import-Module (Join-Path $PSScriptRoot "GlazeWMStartupConfig.psm1") -Force
  if (-not $PSBoundParameters.ContainsKey("ConfigPath")) {
    $ConfigPath = Resolve-GlazeStartupConfigPath -DefaultPath $ConfigPath
  }
  $config = Read-GlazeStartupConfig -Path $ConfigPath
  $plan = Get-GlazeStartupPlan -Config $config
} catch {
  $configurationError = $_
}

$modulePath = Join-Path $PSScriptRoot "GlazeWMAutoTile.psm1"
$auxiliaryModulePath = Join-Path $PSScriptRoot "GlazeWMAuxiliaryWindows.psm1"
$monitorSyncModulePath = Join-Path $PSScriptRoot "GlazeWMMonitorSync.psm1"
foreach ($requiredModulePath in @(
  $modulePath, $auxiliaryModulePath, $monitorSyncModulePath
)) {
  if (-not (Test-Path -LiteralPath $requiredModulePath -PathType Leaf)) {
    throw "GlazeWM helper module is missing: $requiredModulePath"
  }
}
Import-Module $modulePath -Force -ErrorAction Stop
Import-Module $auxiliaryModulePath -Force -ErrorAction Stop
Import-Module $monitorSyncModulePath -Force -ErrorAction Stop

$waitSeconds = if ($null -eq $configurationError) { [int]$config.managerWaitSeconds } else { 90 }

$deadline = (Get-Date).AddSeconds($waitSeconds)
while (
  -not (Get-Process -Name "glazewm" -ErrorAction SilentlyContinue) -and
  (Get-Date) -lt $deadline
) {
  Start-Sleep -Milliseconds 500
}
if (-not (Get-Process -Name "glazewm" -ErrorAction SilentlyContinue)) {
  throw "GlazeWM did not start within $waitSeconds seconds."
}

$monitorSyncScript = Join-Path $PSScriptRoot "Sync-GlazeMonitorLayout.ps1"
if (-not (Test-Path -LiteralPath $monitorSyncScript -PathType Leaf)) {
  throw "GlazeWM monitor sync script is missing: $monitorSyncScript"
}
$initialMonitorSyncError = ""
try {
  & $monitorSyncScript -RestartZebar | Out-Null
} catch {
  $initialMonitorSyncError = $_.Exception.Message
  Write-Warning (
    "Initial monitor and Zebar sync failed; continuing startup application " +
    "placement: $initialMonitorSyncError"
  )
}

if ($null -ne $configurationError) {
  throw $configurationError
}
$intervalMilliseconds = [int]$config.launchIntervalMilliseconds
$workspacePlacementWaitSeconds = [int]$config.workspacePlacementWaitSeconds
$applications = $plan.Applications
$auxiliaryWindows = $plan.AuxiliaryWindows

$startApps = @()
if ($applications.Count -gt 0) {
  $startApps = @(Get-StartApps)
}
$launchedApplications = @()
$failures = @()
foreach ($app in $applications) {
  $processName = [string]$app.processName
  try {
    $existing = @(Get-CimInstance Win32_Process -Filter "Name = '$processName.exe'" |
      Where-Object {
        $pattern = [string](Get-OptionalAppProperty `
          -Application $app `
          -Name "processCommandLinePattern")
        [string]::IsNullOrWhiteSpace($pattern) -or
          ([string]$_.CommandLine -match $pattern)
      })
    if ($existing.Count -eq 0) {
      $launchType = [string](Get-OptionalAppProperty `
        -Application $app `
        -Name "launchType")
      if ([string]::IsNullOrWhiteSpace($launchType)) {
        $launchType = "start-app"
      }
      if ($launchType -eq "executable") {
        $pathCandidates = @(Get-OptionalAppProperty `
          -Application $app `
          -Name "pathCandidates")
        $path = @($pathCandidates | ForEach-Object {
          [Environment]::ExpandEnvironmentVariables([string]$_)
        } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1)
        if ($path.Count -ne 1) {
          throw "No executable candidate is installed."
        }
        $arguments = [string](Get-OptionalAppProperty `
          -Application $app `
          -Name "arguments")
        $launch = @{ FilePath = $path[0] }
        if ($arguments) {
          $launch.ArgumentList = $arguments
        }
        Start-Process @launch | Out-Null
      } else {
        $startAppId = [string](Get-OptionalAppProperty -Application $app -Name "startAppId")
        $startAppName = [string](Get-OptionalAppProperty -Application $app -Name "startAppName")
        $matches = @(if ($startAppId) {
          $startApps | Where-Object AppID -EQ $startAppId
        } else {
          $startApps | Where-Object Name -EQ $startAppName
        })
        if ($matches.Count -ne 1) {
          throw "Start Apps entry is missing or ambiguous."
        }
        Start-Process `
          -FilePath "explorer.exe" `
          -ArgumentList ('"shell:AppsFolder\{0}"' -f $matches[0].AppID) |
          Out-Null
      }
    }
  } catch {
    $failures += [string]$app.name
  }

  if ($intervalMilliseconds -gt 0) {
    Start-Sleep -Milliseconds $intervalMilliseconds
  }
  $launchedApplications += [pscustomobject]@{
    Config = $app
    ProcessId = 0
  }
}

if ($failures.Count -gt 0) {
  $failedNames = @($failures | Sort-Object -Unique)
  throw "Could not start: $($failedNames -join ', ')"
}

foreach ($entry in $launchedApplications) {
  $app = $entry.Config
  if (-not ($app.PSObject.Properties.Name -contains "startupWorkspace")) {
    continue
  }
  $processName = [string]$app.processName
  $processCommandLinePattern = [string](Get-OptionalAppProperty `
    -Application $app `
    -Name "processCommandLinePattern")
  if (-not [string]::IsNullOrWhiteSpace($processCommandLinePattern)) {
    $deadline = (Get-Date).AddSeconds($workspacePlacementWaitSeconds)
    do {
      $process = @(Get-CimInstance Win32_Process -Filter "Name = '$processName.exe'" |
        Where-Object {
          [string]$_.CommandLine -match $processCommandLinePattern
        } | Select-Object -First 1)
      if ($process.Count -eq 1) {
        $entry.ProcessId = [int]$process[0].ProcessId
        break
      }
      Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
  }
  Invoke-GlazeStartupWorkspacePlacement `
    -GlazeWMPath $GlazeWMPath `
    -ProcessName ([string]$app.processName) `
    -ProcessId ([int]$entry.ProcessId) `
    -WorkspaceName ([string](Get-OptionalAppProperty `
      -Application $app `
      -Name "startupWorkspace")) `
    -ExcludedWorkspaceNames @($config.auxiliaryWindows | Where-Object {
      $_.processName -eq $app.processName
    } | ForEach-Object { [string]$_.workspace }) `
    -WaitSeconds $workspacePlacementWaitSeconds
}

foreach ($auxiliary in $auxiliaryWindows) {
  if ($auxiliary.kind -eq "obsidian-daily") {
    $uri = "obsidian://daily?vault=$([uri]::EscapeDataString([string]$auxiliary.vault))&paneType=window"
    $expectedTitlePrefix = "$(Get-Date -Format 'yyyy-MM-dd') - $($auxiliary.vault) - Obsidian"
    $launchAction = { Start-Process -FilePath $uri | Out-Null }.GetNewClosure()
  } else {
    $expectedTitlePrefix = ""
    $launchAction = {
      param($window)
      Invoke-GlazeTodoistHomeShortcut -GlazeWMPath $GlazeWMPath -Window $window
    }.GetNewClosure()
  }
  Invoke-GlazeAuxiliaryWindow `
    -GlazeWMPath $GlazeWMPath `
    -ProcessName ([string]$auxiliary.processName) `
    -WorkspaceName ([string]$auxiliary.workspace) `
    -LaunchAction $launchAction `
    -ExpectedTitlePrefix $expectedTitlePrefix `
    -WaitSeconds $workspacePlacementWaitSeconds
}

foreach ($grid in $plan.WorkspaceGrids) {
  Invoke-GlazeWorkspaceGrid `
    -GlazeWMPath $GlazeWMPath `
    -WorkspaceName ([string]$grid.workspaceName) `
    -ProcessNames @($grid.processNames) `
    -WaitSeconds ([int]$config.workspaceGridWaitSeconds)
}

# Startup app placement can activate a workspace on whichever monitor is
# focused at that moment. Reconcile only the workspace-to-monitor mapping after
# every placement has finished; this path intentionally does not touch Zebar.
Invoke-GlazeWorkspaceMonitorSync -GlazeWMPath $GlazeWMPath | Out-Null

[pscustomobject]@{
  CompletedAt = (Get-Date).ToString("o")
  ApplicationCount = $applications.Count
  WorkspaceSynchronized = $true
  InitialMonitorSyncError = $initialMonitorSyncError
} | ConvertTo-Json | Set-Content -LiteralPath $statePath -Encoding UTF8
