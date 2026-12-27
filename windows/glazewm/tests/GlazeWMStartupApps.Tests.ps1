Describe "GlazeWM startup applications" {
  BeforeAll {
    $configPath = Join-Path $PSScriptRoot "..\startup-apps.json"
    $scriptPath = Join-Path $PSScriptRoot "..\Start-GlazeWorkspaceApps.ps1"
  }

  It "defines the requested application set without duplicates" {
    $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    $names = @($config.applications | ForEach-Object { $_.name })

    ($names -join "|") | Should -Be (
      "Zen Browser (Personal)|Discord|Spotify|Todoist|Notion Calendar|" +
      "Obsidian|Zen Browser (MadoriLABO)|Slack|" +
      "Zen Browser (University)|Zotero"
    )
    @($config.applications.processName | Sort-Object -Unique).Count |
      Should -Be 8
  }

  It "validates config and skips applications that are already running" {
    $script = Get-Content -LiteralPath $scriptPath -Raw

    $script | Should -Match "Read-GlazeStartupConfig"
    $script | Should -Match "Get-StartApps"
    $script | Should -Match 'Get-CimInstance Win32_Process'
    $script | Should -Match "shell:AppsFolder"
    $script | Should -Match "startup-apps-error\.log"
    $script | Should -Match "startup-apps-state\.json"
    $script | Should -Match 'Remove-Item -LiteralPath \$statePath'
  }

  It "validates fields according to each launch type" {
    $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    $script = Get-Content -LiteralPath $scriptPath -Raw

    foreach ($app in @($config.applications)) {
      $launchTypeProperty = $app.PSObject.Properties["launchType"]
      $launchType = if ($null -eq $launchTypeProperty) {
        "start-app"
      } else {
        [string]$launchTypeProperty.Value
      }
      if ($launchType -eq "executable") {
        @($app.pathCandidates).Count | Should -BeGreaterThan 0
      } else {
        [string]$app.startAppName | Should -Not -BeNullOrEmpty
      }
    }

    $script | Should -Match "Get-OptionalAppProperty"
    $script | Should -Not -Match '\$app\.(arguments|launchType|pathCandidates|processCommandLinePattern|startAppName|startupWorkspace)\b'
    $script | Should -Match (
      'if \(-not \[string\]::IsNullOrWhiteSpace' +
      '\(\$processCommandLinePattern\)\)'
    )
  }

  It "places each application only from the startup helper" {
    $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    $script = Get-Content -LiteralPath $scriptPath -Raw
    $expectedWorkspaces = @{
      "Zen Browser (Personal)" = "1"
      "Discord" = "2"
      "Spotify" = "2"
      "Todoist" = "3"
      "Notion Calendar" = "3"
      "Obsidian" = "4"
      "Zen Browser (MadoriLABO)" = "7"
      "Slack" = "7"
      "Zen Browser (University)" = "9"
      "Zotero" = "9"
    }

    foreach ($app in @($config.applications)) {
      [string]$app.startupWorkspace | Should -Be $expectedWorkspaces[$app.name]
    }

    $zen = @($config.applications | Where-Object {
      $_.name -eq "Zen Browser (Personal)"
    })[0]

    $zen.arguments | Should -Be '-P "Personal"'
    [int]$config.workspacePlacementWaitSeconds | Should -BeGreaterThan 0
    $script | Should -Match "Invoke-GlazeStartupWorkspacePlacement"
  }

  It "does not apply the obsolete workspace grid" {
    $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    $script = Get-Content -LiteralPath $scriptPath -Raw

    @($config.workspaceGrids).Count | Should -Be 0
    $script | Should -Match "Invoke-GlazeWorkspaceGrid"
  }

  It "reconciles workspace monitors after startup placement and grids" {
    $script = Get-Content -LiteralPath $scriptPath -Raw
    $placementIndex = $script.LastIndexOf(
      "Invoke-GlazeStartupWorkspacePlacement"
    )
    $gridIndex = $script.LastIndexOf("Invoke-GlazeWorkspaceGrid")
    $syncIndex = $script.LastIndexOf("Invoke-GlazeWorkspaceMonitorSync")
    $stateIndex = $script.LastIndexOf("WorkspaceSynchronized")

    $script | Should -Match "GlazeWMMonitorSync\.psm1"
    $placementIndex -ge 0 | Should -Be $true
    $gridIndex -gt $placementIndex | Should -Be $true
    $syncIndex -gt $gridIndex | Should -Be $true
    $stateIndex -gt $syncIndex | Should -Be $true
  }

  It "serializes initial Zebar sync before application placement" {
    $script = Get-Content -LiteralPath $scriptPath -Raw
    $initialSyncIndex = $script.IndexOf(
      '& $monitorSyncScript -RestartZebar'
    )
    $applicationIndex = $script.IndexOf('$startApps = @(Get-StartApps)')

    $initialSyncIndex | Should -BeGreaterThan -1
    $applicationIndex | Should -BeGreaterThan $initialSyncIndex
  }

  It "defers startup placement during a safe monitor restart" {
    $script = Get-Content -LiteralPath $scriptPath -Raw
    $guardIndex = $script.IndexOf(
      '$env:DOTFILES_GLAZE_SAFE_RESTART'
    )
    $initialSyncIndex = $script.IndexOf(
      '& $monitorSyncScript -RestartZebar'
    )

    $guardIndex | Should -BeGreaterThan -1
    $initialSyncIndex | Should -BeGreaterThan $guardIndex
    $script | Should -Match 'safe-restart-\$safeRestartToken\.pending'
    $script | Should -Match 'Remove-Item -LiteralPath \$safeRestartMarkerPath'
  }

  It "does not abort application placement when initial Zebar sync fails" {
    $script = Get-Content -LiteralPath $scriptPath -Raw

    $script | Should -Match (
      'try\s*\{[\s\S]*& \$monitorSyncScript -RestartZebar' +
      '[\s\S]*\}\s*catch\s*\{'
    )
    $script | Should -Match 'InitialMonitorSyncError'
  }
}

Describe "GlazeWM startup settings" {
  BeforeAll {
    $defaults = Join-Path $PSScriptRoot "..\startup-apps.json"
    $modulePath = Join-Path $PSScriptRoot "..\GlazeWMStartupConfig.psm1"
    Import-Module $modulePath -Force
    function New-SettingsFixture {
      Get-Content -LiteralPath $defaults -Raw | ConvertFrom-Json
    }
  }

  It "keeps existing configurations enabled by default" {
    $plan = Get-GlazeStartupPlan -Config (New-SettingsFixture)
    $plan.Applications.Count | Should -Be 10
    $plan.AuxiliaryWindows.Count | Should -Be 2
  }

  It "disables a child when its parent is off and preserves the child preference" {
    $config = New-SettingsFixture
    $obsidian = $config.applications | Where-Object processName -EQ "Obsidian"
    $obsidian | Add-Member -NotePropertyName enabled -NotePropertyValue $false
    $plan = Get-GlazeStartupPlan -Config $config
    $plan.Applications.processName | Should -Not -Contain "Obsidian"
    $plan.AuxiliaryWindows.kind | Should -Not -Contain "obsidian-daily"
    $config.auxiliaryWindows.kind | Should -Contain "obsidian-daily"

    $obsidian.enabled = $true
    (Get-GlazeStartupPlan -Config $config).AuxiliaryWindows.kind |
      Should -Contain "obsidian-daily"
  }

  It "allows all applications to be disabled" {
    $config = New-SettingsFixture
    foreach ($app in $config.applications) {
      $app | Add-Member -NotePropertyName enabled -NotePropertyValue $false
    }
    $plan = Get-GlazeStartupPlan -Config $config
    $plan.Applications.Count | Should -Be 0
    $plan.AuxiliaryWindows.Count | Should -Be 0
    $plan.WorkspaceGrids.Count | Should -Be 0
  }

  It "allows an explicitly empty settings file for a user who removed every entry" {
    $config = New-SettingsFixture
    $config.applications = @()
    $plan = Get-GlazeStartupPlan -Config $config

    $plan.Applications.Count | Should -Be 0
    $plan.AuxiliaryWindows.Count | Should -Be 0
  }

  It "accepts an enabled application with no startup workspace" {
    $config = New-SettingsFixture
    $config.applications[0].PSObject.Properties.Remove("startupWorkspace")
    $plan = Get-GlazeStartupPlan -Config $config
    $plan.Applications.Count | Should -Be 10
    $plan.Applications[0].PSObject.Properties.Name | Should -Not -Contain "startupWorkspace"
  }

  It "prefers the saved local file and keeps the baseline byte for byte" {
    $base = Join-Path $TestDrive "startup-apps.json"
    $local = Join-Path $TestDrive "startup-apps.local.json"
    Copy-Item -LiteralPath $defaults -Destination $base
    $before = (Get-FileHash -LiteralPath $base).Hash
    (Resolve-GlazeStartupConfigPath -DefaultPath $base) | Should -Be $base
    $config = New-SettingsFixture
    $config.applications[0].startupWorkspace = "right-top"
    Save-GlazeStartupConfig -Config $config -Path $local
    $config.applications[0].startupWorkspace = "3"
    Save-GlazeStartupConfig -Config $config -Path $local

    (Resolve-GlazeStartupConfigPath -DefaultPath $base) | Should -Be $local
    (Read-GlazeStartupConfig -Path $local).applications[0].startupWorkspace | Should -Be "3"
    (Get-FileHash -LiteralPath $base).Hash | Should -Be $before
  }

  It "rejects invalid edits before replacing the last saved configuration" {
    $path = Join-Path $TestDrive "settings.json"
    $config = New-SettingsFixture
    Save-GlazeStartupConfig -Config $config -Path $path
    $before = (Get-FileHash -LiteralPath $path).Hash
    $config.applications[0] | Add-Member -NotePropertyName enabled -NotePropertyValue "false"

    { Save-GlazeStartupConfig -Config $config -Path $path } |
      Should -Throw "*enabled*boolean*"
    (Get-FileHash -LiteralPath $path).Hash | Should -Be $before
  }

  It "runs the actual launcher with a saved empty app list without starting anything" {
    $runtime = Join-Path $TestDrive "runtime"
    New-Item -ItemType Directory $runtime | Out-Null
    $component = Split-Path -Parent $defaults
    foreach ($name in @("Start-GlazeWorkspaceApps.ps1", "GlazeWMStartupConfig.psm1", "startup-apps.json")) {
      Copy-Item -LiteralPath (Join-Path $component $name) -Destination $runtime
    }
    foreach ($name in @("GlazeWMAutoTile.psm1", "GlazeWMAuxiliaryWindows.psm1")) {
      Set-Content -LiteralPath (Join-Path $runtime $name) -Value "# No application operations."
    }
    Set-Content -LiteralPath (Join-Path $runtime "GlazeWMMonitorSync.psm1") -Value @'
function Invoke-GlazeWorkspaceMonitorSync { param([string]$GlazeWMPath) }
'@
    Set-Content -LiteralPath (Join-Path $runtime "Sync-GlazeMonitorLayout.ps1") -Value @'
param([switch]$RestartZebar)
Set-Content -LiteralPath (Join-Path $PSScriptRoot "monitor-sync-ran.txt") -Value "yes"
'@
    $wrapper = Join-Path $runtime "Test-Startup.ps1"
    Set-Content -LiteralPath $wrapper -Value @'
function Get-Process { param([string]$Name) return $true }
function Get-StartApps { throw "Start menu lookup should be skipped." }
function Start-Process { throw "Application launch should be skipped." }
$env:DOTFILES_GLAZE_SAFE_RESTART = ""
& (Join-Path $PSScriptRoot "Start-GlazeWorkspaceApps.ps1")
exit $LASTEXITCODE
'@
    $config = New-SettingsFixture
    $config.applications = @()
    Save-GlazeStartupConfig -Config $config -Path (Join-Path $runtime "startup-apps.local.json")
    $powerShell = (Get-Process -Id $PID).Path
    & $powerShell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $wrapper
    $LASTEXITCODE | Should -Be 0
    $state = Get-Content -LiteralPath (Join-Path $runtime "startup-apps-state.json") -Raw |
      ConvertFrom-Json
    $state.ApplicationCount | Should -Be 0
    $state.WorkspaceSynchronized | Should -BeTrue
    Test-Path -LiteralPath (Join-Path $runtime "startup-apps-error.log") | Should -BeFalse

    $marker = Join-Path $runtime "monitor-sync-ran.txt"
    Remove-Item -LiteralPath $marker
    Set-Content -LiteralPath (Join-Path $runtime "startup-apps.local.json") -Value "{invalid"
    & $powerShell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $wrapper
    $LASTEXITCODE | Should -Be 1
    Test-Path -LiteralPath $marker | Should -BeTrue
    Get-Content -LiteralPath (Join-Path $runtime "startup-apps-error.log") -Raw |
      Should -Match "Cannot read startup settings"
  }
}
