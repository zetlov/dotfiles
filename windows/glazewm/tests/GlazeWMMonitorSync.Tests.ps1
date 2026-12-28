Describe "GlazeWM monitor profile synchronization" {
  BeforeAll {
    $modulePath = Join-Path $PSScriptRoot "..\GlazeWMMonitorSync.psm1"
    Import-Module $modulePath -Force -ErrorAction Stop

    function New-TestWorkspace {
      param([string]$Name)
      [pscustomobject]@{
        type = "workspace"
        id = "workspace-$Name"
        name = $Name
        children = @()
      }
    }

    function New-TestMonitor {
      param(
        [string]$Id,
        [int]$X,
        [int]$Y,
        [int]$Width,
        [int]$Height,
        [object[]]$Workspaces
      )
      [pscustomobject]@{
        type = "monitor"
        id = $Id
        x = $X
        y = $Y
        width = $Width
        height = $Height
        children = $Workspaces
      }
    }
  }

  It "allows three minutes for DisplayConfig topology convergence" {
    $source = Get-Content `
      -LiteralPath (Join-Path $PSScriptRoot "..\GlazeWMMonitorSync.psm1") `
      -Raw

    $source | Should -Match (
      'Wait-GlazeMonitorTopology\s+`\r?\n' +
      '\s+-GlazeWMPath \$GlazeWMPath\s+`\r?\n' +
      '\s+-TimeoutSeconds 180'
    )
  }

  It "reads active Windows monitors without the Windows Forms screen cache" {
    InModuleScope GlazeWMMonitorSync {
      $screens = @(Get-WindowsScreenBounds)
      $primary = Get-WindowsPrimaryBounds

      $screens.Count | Should -BeGreaterThan 0
      @($screens | Where-Object DeviceName -eq $primary.DeviceName).Count |
        Should -Be 1
      $primary.Width | Should -BeGreaterThan 0
      $primary.Height | Should -BeGreaterThan 0
    }
  }

  It "serializes competing startup and profile synchronization passes" {
    $source = Get-Content `
      -LiteralPath (Join-Path $PSScriptRoot "..\GlazeWMMonitorSync.psm1") `
      -Raw

    $source | Should -Match 'Local\\DotfilesGlazeWorkspaceSync'
    $source | Should -Match 'WaitOne\(\[TimeSpan\]::FromSeconds\(240\)\)'
  }

  It "moves numeric workspaces to primary and keeps auxiliary roles on edges" {
    $monitors = @(
      New-TestMonitor "left" -1920 495 1920 1080 @(
        (New-TestWorkspace "1"), (New-TestWorkspace "left")
      )
      New-TestMonitor "center" 0 0 3840 2160 @(
        (New-TestWorkspace "2")
      )
      New-TestMonitor "right" 3840 430 1920 1080 @(
        (New-TestWorkspace "11"), (New-TestWorkspace "right-top")
      )
    )
    $primary = [pscustomobject]@{
      X = 0
      Y = 0
      Width = 3840
      Height = 2160
    }

    $plan = @(Get-GlazeWorkspaceMonitorMovePlan `
      -Monitors $monitors `
      -PrimaryBounds $primary)

    @($plan | ForEach-Object { "$($_.WorkspaceName):$($_.Direction)" }) |
      Should -Be @("1:right", "11:left")
  }

  It "collapses the right auxiliary workspace onto primary for left-center" {
    $monitors = @(
      New-TestMonitor "left" -1920 495 1920 1080 @(
        (New-TestWorkspace "1"),
        (New-TestWorkspace "left"),
        (New-TestWorkspace "right-top")
      )
      New-TestMonitor "center" 0 0 3840 2160 @(
        (New-TestWorkspace "2")
      )
    )
    $primary = [pscustomobject]@{
      X = 0
      Y = 0
      Width = 3840
      Height = 2160
    }

    $plan = @(Get-GlazeWorkspaceMonitorMovePlan `
      -Monitors $monitors `
      -PrimaryBounds $primary)

    @($plan | ForEach-Object { "$($_.WorkspaceName):$($_.Direction)" }) |
      Should -Be @("1:right", "right-top:right")
  }

  It "does not move workspaces when only the primary display is active" {
    $monitors = @(
      New-TestMonitor "right" 0 0 1920 1080 @(
        (New-TestWorkspace "1"),
        (New-TestWorkspace "11"),
        (New-TestWorkspace "left"),
        (New-TestWorkspace "right-top")
      )
    )
    $primary = [pscustomobject]@{
      X = 0
      Y = 0
      Width = 1920
      Height = 1080
    }

    @(Get-GlazeWorkspaceMonitorMovePlan `
      -Monitors $monitors `
      -PrimaryBounds $primary).Count | Should -Be 0
  }

  It "prepares workspace bindings before reducing four displays to left-center" {
    $monitors = @(
      New-TestMonitor "bottom" 3840 1073 1920 1080 @()
      New-TestMonitor "center" 0 0 3840 2160 @()
      New-TestMonitor "top" 3840 -7 1920 1080 @()
      New-TestMonitor "left" -1920 516 1920 1080 @()
    )
    $targets = @(
      [pscustomobject]@{ Role = "left"; Primary = $false; X = -1920; Y = 516 }
      [pscustomobject]@{ Role = "center"; Primary = $true; X = 0; Y = 0 }
    )
    $plan = @(Get-GlazeWorkspaceBindingPlan -TargetDisplays $targets -Monitors $monitors)

    @($plan | ForEach-Object { "$($_.WorkspaceName):$($_.MonitorIndex)" }) |
      Should -Be @(
        "1:1", "2:1", "3:1", "4:1", "5:1", "6:1",
        "7:1", "8:1", "9:1", "10:1", "11:1", "12:1",
        "left:0", "right-top:1", "right-bottom:1"
      )
  }

  It "binds current four-display topology by the actual Windows primary and right screen heights" {
    $monitors = @(
      New-TestMonitor "bottom" 3840 1073 1920 1080 @()
      New-TestMonitor "primary" 0 0 3840 2160 @((New-TestWorkspace "1"))
      New-TestMonitor "left" -1920 516 1920 1080 @()
      New-TestMonitor "top" 3840 -7 1920 1080 @()
    )

    InModuleScope GlazeWMMonitorSync -Parameters @{ TestMonitors = $monitors } {
      Mock Get-WindowsPrimaryBounds {
        [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2160 }
      }
      Mock Invoke-GlazeCliCommand { [pscustomobject]@{ success = $true } }

      $plan = @(Set-GlazeWorkspaceBindingsForCurrentTopology `
        -GlazeWMPath "glazewm.exe" -Monitors $TestMonitors)

      $plan.Count | Should -Be 15
      @($plan | Where-Object { $_.WorkspaceName -match '^\d+$' } |
        Select-Object -ExpandProperty MonitorIndex -Unique) | Should -Be @(1)
      @($plan | Where-Object WorkspaceName -eq "left").MonitorIndex |
        Should -Be 0
      @($plan | Where-Object WorkspaceName -eq "right-top").MonitorIndex |
        Should -Be 2
      @($plan | Where-Object WorkspaceName -eq "right-bottom").MonitorIndex |
        Should -Be 3
    }
  }

  It "assigns one named workspace to each secondary display in a stacked four-display layout" {
    $monitors = @(
      New-TestMonitor "bottom" 3840 1073 1920 1080 @((New-TestWorkspace "right-top"))
      New-TestMonitor "primary" 0 0 3840 2160 @((New-TestWorkspace "right-bottom"))
      New-TestMonitor "left" -1920 516 1920 1080 @((New-TestWorkspace "left"))
      New-TestMonitor "top" 3840 -7 1920 1080 @()
    )
    $primary = [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2160 }

    $plan = @(Get-GlazeWorkspaceMonitorMovePlan `
      -Monitors $monitors -PrimaryBounds $primary)

    @($plan | ForEach-Object { "$($_.WorkspaceName):$($_.Direction)" }) |
      Should -Be @("right-bottom:right", "right-bottom:down", "right-top:up")
  }

  It "evacuates every workspace to the current right display before right-only" {
    $monitors = @(
      New-TestMonitor "left" -1920 495 1920 1080 @((New-TestWorkspace "left"))
      New-TestMonitor "center" 0 0 3840 2160 @((New-TestWorkspace "1"))
      New-TestMonitor "right" 3840 430 1920 1080 @((New-TestWorkspace "right-top"))
    )

    $right = [pscustomobject]@{ Role = "right"; Primary = $true; X = 3840; Y = 430 }
    $plan = @(Get-GlazeWorkspaceBindingPlan -TargetDisplays @($right) -Monitors $monitors)

    $plan.Count | Should -Be 15
    @($plan.MonitorIndex | Select-Object -Unique) | Should -Be @(2)
  }

  It "maps every workspace to the left display before left-only" {
    $monitors = @(
      New-TestMonitor "center" 0 0 3840 2160 @()
      New-TestMonitor "left" -1920 516 1920 1080 @()
    )
    $left = [pscustomobject]@{ Role = "left"; Primary = $true; X = -1920; Y = 516 }
    $plan = @(Get-GlazeWorkspaceBindingPlan -TargetDisplays @($left) -Monitors $monitors)
    $plan.Count | Should -Be 15
    @($plan.MonitorIndex | Select-Object -Unique) | Should -Be @(0)
  }

  It "rejects a target whose current bounds are absent in GlazeWM" {
    $monitors = @(New-TestMonitor "center" 0 0 3840 2160 @())
    $left = [pscustomobject]@{ Role = "left"; Primary = $true; X = -1920; Y = 516 }

    { Get-GlazeWorkspaceBindingPlan -TargetDisplays @($left) -Monitors $monitors } |
      Should -Throw "*could not identify exactly one active display for left*"
  }

  It "updates every managed workspace binding through the supported CLI command" {
    $monitors = @(
      New-TestMonitor "left" -1920 495 1920 1080 @((New-TestWorkspace "left"))
      New-TestMonitor "center" 0 0 3840 2160 @((New-TestWorkspace "1"))
      New-TestMonitor "right" 3840 430 1920 1080 @((New-TestWorkspace "right-top"))
    )

    InModuleScope GlazeWMMonitorSync -Parameters @{ Monitors = $monitors } {
      Mock Get-GlazeMonitors { $Monitors }
      Mock Invoke-GlazeCliCommand {}

      $targets = @(
        [pscustomobject]@{ Role = "left"; Primary = $false; X = -1920; Y = 495 }
        [pscustomobject]@{ Role = "center"; Primary = $true; X = 0; Y = 0 }
      )
      Set-GlazeWorkspaceBindingsForProfile `
        -GlazeWMPath "C:\GlazeWM\glazewm.exe" `
        -TargetDisplays $targets `
        -Monitors $Monitors

      Should -Invoke Invoke-GlazeCliCommand -Times 15 -Exactly
      Should -Invoke Invoke-GlazeCliCommand -Times 1 -Exactly `
        -ParameterFilter {
          $Arguments -join " " -eq (
            "command update-workspace-config --workspace right-top " +
            "--bind-to-monitor 1"
          )
        }
    }
  }

  It "activates every managed workspace before monitor reconciliation" {
    $initialMonitor = New-TestMonitor "primary" 0 0 3840 2160 @(
      (New-TestWorkspace "1"), (New-TestWorkspace "left")
    )

    InModuleScope GlazeWMMonitorSync -Parameters @{
      InitialMonitor = $initialMonitor
    } {
      $global:GlazeTestActivatedWorkspaces =
        [Collections.Generic.List[string]]::new()
      Mock Invoke-GlazeCliCommand {
        param($GlazeWMPath, $Arguments)
        $global:GlazeTestActivatedWorkspaces.Add($Arguments[-1])
      }
      Mock Get-GlazeMonitors {
        $names = @("1", "left") + @($global:GlazeTestActivatedWorkspaces)
        [pscustomobject]@{
          type = "monitor"
          id = "primary"
          x = 0
          y = 0
          width = 3840
          height = 2160
          children = @(
            $names | ForEach-Object {
              [pscustomobject]@{
                type = "workspace"
                id = "workspace-$_"
                name = $_
                children = @()
              }
            }
          )
        }
      }

      try {
        $result = @(Ensure-GlazeManagedWorkspaces `
          -GlazeWMPath "C:\GlazeWM\glazewm.exe" `
          -Monitors @($InitialMonitor))

        @($global:GlazeTestActivatedWorkspaces) | Should -Be @(
          "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12",
          "right-top", "right-bottom"
        )
        @(Get-GlazeWorkspacesInContainer -Container $result[0]).Count |
          Should -Be 15
      } finally {
        Remove-Variable `
          GlazeTestActivatedWorkspaces `
          -Scope Global `
          -ErrorAction SilentlyContinue
      }
    }
  }

  It "activates missing workspaces before applying live monitor bindings" {
    $initialMonitor = New-TestMonitor "primary" 0 0 3840 2160 @(
      (New-TestWorkspace "1"), (New-TestWorkspace "left")
    )
    $completeMonitor = New-TestMonitor "primary" 0 0 3840 2160 @(
      (1..12 | ForEach-Object { New-TestWorkspace ([string]$_) }) +
        @(
          (New-TestWorkspace "left"),
          (New-TestWorkspace "right-top"),
          (New-TestWorkspace "right-bottom")
        )
    )

    InModuleScope GlazeWMMonitorSync -Parameters @{
      InitialMonitor = $initialMonitor
      CompleteMonitor = $completeMonitor
    } {
      $global:GlazeTestSyncOrder =
        [Collections.Generic.List[string]]::new()
      Mock Get-WindowsPrimaryBounds {
        [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2160 }
      }
      Mock Wait-GlazeMonitorTopology { @($InitialMonitor) }
      Mock Ensure-GlazeManagedWorkspaces {
        $global:GlazeTestSyncOrder.Add("activate")
        @($CompleteMonitor)
      }
      Mock Set-GlazeWorkspaceBindingsForCurrentTopology {
        $global:GlazeTestSyncOrder.Add("bind")
      }
      Mock Get-GlazeMonitors { @($CompleteMonitor) }
      Mock Get-GlazeFocusedWorkspaceName { "1" }
      Mock Get-GlazeWorkspaceMonitorMovePlan { @() }
      Mock Invoke-GlazeCliCommand {}

      try {
        Invoke-GlazeWorkspaceMonitorSync `
          -GlazeWMPath "C:\GlazeWM\glazewm.exe"

        @($global:GlazeTestSyncOrder) | Should -Be @("activate", "bind")
      } finally {
        Remove-Variable `
          GlazeTestSyncOrder `
          -Scope Global `
          -ErrorAction SilentlyContinue
      }
    }
  }

  It "restores the workspace focused before activating missing workspaces" {
    $monitor = New-TestMonitor "primary" 0 0 3840 2160 @(
      (New-TestWorkspace "2")
    )
    InModuleScope GlazeWMMonitorSync -Parameters @{ Monitor = $monitor } {
      $global:GlazeTestFocused = "2"
      Mock Get-WindowsPrimaryBounds {
        [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2160 }
      }
      Mock Wait-GlazeMonitorTopology { @($Monitor) }
      Mock Ensure-GlazeManagedWorkspaces {
        $global:GlazeTestFocused = "right-top"
        @($Monitor)
      }
      Mock Set-GlazeWorkspaceBindingsForCurrentTopology {}
      Mock Get-GlazeMonitors { @($Monitor) }
      Mock Get-GlazeFocusedWorkspaceName { $global:GlazeTestFocused }
      Mock Get-GlazeWorkspaceMonitorMovePlan { @() }
      Mock Invoke-GlazeCliCommand {
        if ($Arguments[0] -eq "command" -and $Arguments[1] -eq "focus") {
          $global:GlazeTestFocused = $Arguments[3]
        }
      }

      try {
        Invoke-GlazeWorkspaceMonitorSyncCore -GlazeWMPath "C:\GlazeWM\glazewm.exe"
        $global:GlazeTestFocused | Should -Be "2"
      } finally {
        Remove-Variable GlazeTestFocused -Scope Global -ErrorAction SilentlyContinue
      }
    }
  }

  It "matches the primary by device name across DPI-scaled coordinates" {
    $monitors = @(
      [pscustomobject]@{
        type = "monitor"
        id = "primary"
        deviceName = "\\.\DISPLAY1"
        x = 0
        y = 0
        width = 2196
        height = 1464
        children = @((New-TestWorkspace "1"))
      }
    )
    $primary = [pscustomobject]@{
      DeviceName = "\\.\display1"
      X = 0
      Y = 0
      Width = 1757
      Height = 1171
    }

    @(Get-GlazeWorkspaceMonitorMovePlan `
      -Monitors $monitors `
      -PrimaryBounds $primary).Count | Should -Be 0
  }

  It "matches monitor topology by device name across DPI scaling" {
    $monitors = @(
      [pscustomobject]@{
        deviceName = "\\.\DISPLAY1"
        x = 0
        y = 0
        width = 2196
        height = 1464
      }
    )
    $windows = @(
      [pscustomobject]@{
        DeviceName = "\\.\display1"
        X = 0
        Y = 0
        Width = 1757
        Height = 1171
      }
    )

    InModuleScope GlazeWMMonitorSync -Parameters @{
      Monitors = $monitors
      Windows = $windows
    } {
      Test-GlazeMonitorTopologyMatchesWindows `
        -Monitors $Monitors `
        -WindowsBounds $Windows | Should -BeTrue
    }
  }

  It "normalizes a single monitor response into a collection" {
    $fakeCli = Join-Path $TestDrive "glazewm.ps1"
    @'
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)
$global:LASTEXITCODE = 0
'{"success":true,"data":{"monitors":{"type":"monitor","id":"right","x":0,"y":0,"width":1920,"height":1080,"children":[]}}}'
'@ | Set-Content -LiteralPath $fakeCli -Encoding UTF8

    InModuleScope GlazeWMMonitorSync -Parameters @{ FakeCli = $fakeCli } {
      $monitors = @(Get-GlazeMonitors -GlazeWMPath $FakeCli)

      $monitors.Count | Should -Be 1
      $monitors[0].id | Should -Be "right"
    }
  }

  It "reloads GlazeWM once and tolerates slow monitor removal" {
    $fakeCli = Join-Path $TestDrive "glazewm-reload.ps1"
    $reloadMarker = Join-Path $TestDrive "reloaded.txt"
    @'
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)
$global:LASTEXITCODE = 0
if ($Arguments -join " " -eq "command wm-reload-config") {
  Set-Content -LiteralPath $env:GLAZE_TEST_RELOAD_MARKER -Value "reloaded"
  '{"success":true,"data":null,"error":null}'
}
'@ | Set-Content -LiteralPath $fakeCli -Encoding UTF8

    InModuleScope GlazeWMMonitorSync -Parameters @{
      FakeCli = $fakeCli
      ReloadMarker = $reloadMarker
    } {
      $env:GLAZE_TEST_RELOAD_MARKER = $ReloadMarker
      $script:GlazeTestMonitorPolls = 0
      $script:GlazeTestDateCalls = 0
      Mock Get-WindowsScreenBounds {
        @(
          [pscustomobject]@{ X = -1920; Y = 495; Width = 1920; Height = 1080 }
          [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2160 }
          [pscustomobject]@{ X = 3840; Y = 430; Width = 1920; Height = 1080 }
        )
      }
      Mock Get-GlazeMonitors {
        $null = $script:GlazeTestMonitorPolls++
        if ($script:GlazeTestMonitorPolls -gt 1) {
          return @(
            [pscustomobject]@{
              id = "left"; x = -1920; y = 495
              width = 1920; height = 1080; children = @()
            }
            [pscustomobject]@{
              id = "center"; x = 0; y = 0
              width = 3840; height = 2160; children = @()
            }
            [pscustomobject]@{
              id = "right"; x = 3840; y = 430
              width = 1920; height = 1080; children = @()
            }
          )
        }
        return @(
          [pscustomobject]@{
            id = "right"; x = 0; y = 0
            width = 1920; height = 1080; children = @()
          }
        )
      }
      Mock Get-Date {
        $null = $script:GlazeTestDateCalls++
        $start = [datetime]"2026-08-29T12:00:00"
        if ($script:GlazeTestDateCalls -eq 1) {
          return $start
        }
        return $start.AddSeconds(20)
      }
      Mock Start-Sleep {}

      try {
        $monitors = @(Wait-GlazeMonitorTopology `
          -GlazeWMPath $FakeCli)

        $monitors.Count | Should -Be 3
        Test-Path -LiteralPath $ReloadMarker | Should -BeTrue
      } finally {
        Remove-Item Env:GLAZE_TEST_RELOAD_MARKER -ErrorAction SilentlyContinue
      }
    }
  }

  It "fails closed when Windows primary cannot be matched to GlazeWM" {
    $monitors = @(
      New-TestMonitor "left" 0 0 1920 1080 @((New-TestWorkspace "1"))
    )
    $primary = [pscustomobject]@{
      X = 1920
      Y = 0
      Width = 1920
      Height = 1080
    }

    {
      Get-GlazeWorkspaceMonitorMovePlan `
        -Monitors $monitors `
        -PrimaryBounds $primary
    } | Should -Throw "*primary monitor*"
  }

  It "verifies the asset server and AppBar before preserving a bar" {
    $module = Get-Content -LiteralPath $modulePath -Raw

    $module | Should -Match 'Get-NetTCPConnection[\s\S]*6124'
    $module | Should -Match 'Get-Process[\s\S]+OwningProcess'
    $module | Should -Match 'existingBar'
    $module | Should -Match 'CloseMainWindow'
    $module | Should -Not -Match 'Stop-Process.+zebar'
    $module | Should -Match 'start-widget-preset'
    $module | Should -Match 'ReservedTop'
    $module | Should -Match 'ListenerOwningProcess'
    $module | Should -Match 'SHAppBarMessage'
    $module | Should -Match 'QueryPosition'
    $module | Should -Match 'SetPosition'
    $module | Should -Match 'SystemParametersInfo'
    $module | Should -Match 'GetWindowRect'
  }

  It "calculates reserved top from the live primary work area" {
    InModuleScope GlazeWMMonitorSync {
      Mock Get-ZebarPrimaryWorkingArea {
        [pscustomobject]@{ Top = 42 }
      }
      Mock Get-WindowsPrimaryBounds {
        [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2160 }
      }

      Get-PrimaryReservedTop | Should -Be 42
    }
  }

  It "queries and sets the expected AppBar rectangle in order" {
    InModuleScope GlazeWMMonitorSync {
      $global:GlazeTestAppBarMessages = [Collections.Generic.List[string]]::new()
      Mock Get-WindowsPrimaryBounds {
        [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2160 }
      }
      Mock Get-ZebarWindowBounds {
        [pscustomobject]@{ Left = 0; Top = 0; Right = 3840; Bottom = 42 }
      }
      Mock Invoke-ZebarAppBarNativeMessage {
        param($Message, $Data)
        $global:GlazeTestAppBarMessages.Add(
          "${Message}:$($Data.Bounds.Left),$($Data.Bounds.Top)," +
          "$($Data.Bounds.Right),$($Data.Bounds.Bottom)"
        )
        return $Data
      }

      try {
        $result = Invoke-ZebarAppBarPositionRefresh `
          -Bar ([pscustomobject]@{ MainWindowHandle = [IntPtr]12345 }) `
          -ExpectedReservedTop 42

        $global:GlazeTestAppBarMessages | Should -Be @(
          "2:0,0,3840,42"
          "3:0,0,3840,42"
        )
        $result.Bottom | Should -Be 42
      } finally {
        Remove-Variable `
          GlazeTestAppBarMessages `
          -Scope Global `
          -ErrorAction SilentlyContinue
      }
    }
  }

  It "accepts the Surface bar at 125 percent scale in a DPI-aware host" {
    InModuleScope GlazeWMMonitorSync {
      Mock Get-ZebarWindowDpi { 120 }
      Mock Get-ZebarWindowBounds {
        [pscustomobject]@{ Left = 0; Top = 0; Right = 2196; Bottom = 52 }
      }
      Mock Invoke-ZebarAppBarNativeMessage { param($Message, $Data) return $Data }
      Invoke-ZebarAppBarPositionRefresh -ExpectedReservedTop 42 `
        -Bar ([pscustomobject]@{ MainWindowHandle = [IntPtr]12345 }) `
        -ExpectedMonitorBounds ([pscustomobject]@{ X = 0; Y = 0; Width = 2196 }) | Out-Null
      Should -Invoke Invoke-ZebarAppBarNativeMessage -Exactly -Times 2 `
        -ParameterFilter { $Data.Bounds.Bottom -eq 52 }
    }
  }

  It "refreshes an AppBar against an explicit non-primary monitor rectangle" {
    InModuleScope GlazeWMMonitorSync {
      $global:GlazeTestAppBarMessages = [Collections.Generic.List[string]]::new()
      Mock Get-ZebarWindowBounds {
        [pscustomobject]@{
          Left = -1824; Top = 0; Right = 0; Bottom = 42
        }
      }
      Mock Invoke-ZebarAppBarNativeMessage {
        param($Message, $Data)
        $global:GlazeTestAppBarMessages.Add(
          "${Message}:$($Data.Bounds.Left),$($Data.Bounds.Top)," +
          "$($Data.Bounds.Right),$($Data.Bounds.Bottom)"
        )
        return $Data
      }

      try {
        Invoke-ZebarAppBarPositionRefresh `
          -Bar ([pscustomobject]@{ MainWindowHandle = [IntPtr]12345 }) `
          -ExpectedReservedTop 42 `
          -ExpectedMonitorBounds ([pscustomobject]@{
            X = -1824; Y = 0; Width = 1824; Height = 2736
          }) | Out-Null

        $global:GlazeTestAppBarMessages | Should -Be @(
          "2:-1824,0,0,42"
          "3:-1824,0,0,42"
        )
      } finally {
        Remove-Variable `
          GlazeTestAppBarMessages `
          -Scope Global `
          -ErrorAction SilentlyContinue
      }
    }
  }

  It "rejects a bar outside the primary rectangle before AppBar messages" {
    InModuleScope GlazeWMMonitorSync {
      Mock Get-WindowsPrimaryBounds {
        [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2160 }
      }
      Mock Get-ZebarWindowBounds {
        [pscustomobject]@{ Left = -1920; Top = 495; Right = 0; Bottom = 537 }
      }
      Mock Invoke-ZebarAppBarNativeMessage {}

      {
        Invoke-ZebarAppBarPositionRefresh `
          -Bar ([pscustomobject]@{ MainWindowHandle = [IntPtr]12345 }) `
          -ExpectedReservedTop 42
      } | Should -Throw "*not aligned with the primary monitor*"
      Should -Invoke Invoke-ZebarAppBarNativeMessage -Times 0
    }
  }

  It "rejects a visible reserved bar when its listener is orphaned" {
    Mock Test-Path { $true } -ModuleName GlazeWMMonitorSync
    Mock Get-Process {
      param($Name, $Id)
      if ($null -ne $Name) {
        return [pscustomobject]@{
          Id = 123
          Responding = $true
          MainWindowTitle = "Zebar - zetshell / bar"
        }
      }
      return $null
    } -ModuleName GlazeWMMonitorSync
    Mock Get-ZebarListener {
      [pscustomobject]@{ OwningProcess = 999 }
    } -ModuleName GlazeWMMonitorSync
    Mock Get-PrimaryReservedTop { 42 } -ModuleName GlazeWMMonitorSync
    Mock Start-Process {} -ModuleName GlazeWMMonitorSync
    Mock Start-Sleep {} -ModuleName GlazeWMMonitorSync

    {
      Ensure-GlazeZebar `
        -ZebarPath "C:\Zebar\zebar.exe" `
        -TimeoutSeconds 1
    } | Should -Throw "*orphaned*sign out or reboot*"
    Should -Invoke Start-Process -ModuleName GlazeWMMonitorSync -Times 0
  }

  It "finds the reserved bar when Windows reports the panel as the main window" {
    InModuleScope GlazeWMMonitorSync {
      $runtime = [pscustomobject]@{
        Id = 432
        Responding = $true
        MainWindowTitle = "Zebar - zetshell / agents"
        MainWindowHandle = [IntPtr]777
      }
      Mock Find-ZebarBarHandle { [IntPtr]888 } -ParameterFilter { $ProcessId -eq 432 }
      $bar = Get-ZebarDesktopBar -Processes @($runtime)
      $bar.MainWindowHandle | Should -Be ([IntPtr]888)
      $bar.Id | Should -Be 432
      $runtime.MainWindowHandle | Should -Be ([IntPtr]777)
    }
  }

  It "finds the Surface bar behind its panel without accepting a desktop bar" {
    InModuleScope GlazeWMMonitorSync {
      $runtime = [pscustomobject]@{
        Id = 433
        Responding = $true
        MainWindowTitle = "Zebar - zetshell / controls"
        MainWindowHandle = [IntPtr]777
      }
      Mock Find-ZebarBarHandle { [IntPtr]889 } -ParameterFilter {
        $ProcessId -eq 433 -and $WidgetName -eq "surface-bar"
      }
      $bar = Get-ZebarManagedBar -Processes @($runtime) -WidgetName "surface-bar"
      $bar.MainWindowHandle | Should -Be ([IntPtr]889)
      $bar.Id | Should -Be 433
      $runtime.MainWindowTitle = "Zebar - zetshell / bar"
      Get-ZebarManagedBar -Processes @($runtime) -WidgetName "surface-bar" |
        Should -BeNullOrEmpty
    }
  }

  It "recognizes Today alongside other panels" {
    InModuleScope GlazeWMMonitorSync {
      Mock Get-Content {
        '{"name":"zetshell","widgets":[{"name":"bar","presets":[{"name":"primary-monitor"}]},{"name":"agents"},{"name":"system"},{"name":"controls"},{"name":"notifications"},{"name":"today"},{"name":"media"}]}'
      } -ParameterFilter { $LiteralPath -like "*\zetshell\zpack.json" }
      Test-ZebarDesktopPack | Should -BeTrue
    }
  }

  It "recognizes the desktop control center alongside other panels" {
    InModuleScope GlazeWMMonitorSync {
      Mock Get-Content {
        '{"name":"zetshell","widgets":[{"name":"bar","presets":[{"name":"primary-monitor"}]},{"name":"agents"},{"name":"system"},{"name":"controls"}]}'
      } -ParameterFilter { $LiteralPath -like "*\zetshell\zpack.json" }
      Test-ZebarDesktopPack | Should -BeTrue
    }
  }

  It "recognizes a desktop pack with both undocked panels" {
    InModuleScope GlazeWMMonitorSync {
      Mock Get-Content {
        '{"name":"zetshell","widgets":[{"name":"bar","presets":[{"name":"primary-monitor"}]},{"name":"agents"},{"name":"system"}]}'
      } -ParameterFilter { $LiteralPath -like "*\zetshell\zpack.json" }
      Test-ZebarDesktopPack | Should -BeTrue
    }
  }

  It "recognizes the desktop bar with its optional agent panel" {
    InModuleScope GlazeWMMonitorSync {
      Mock Get-Content {
        '{"name":"zetshell","widgets":[{"name":"bar","presets":[{"name":"primary-monitor"}]},{"name":"agents"}]}'
      } -ParameterFilter { $LiteralPath -like "*\zetshell\zpack.json" }
      Test-ZebarDesktopPack | Should -BeTrue
    }
  }

  It "restores a missing desktop widget once on the existing asset server" {
    InModuleScope GlazeWMMonitorSync {
      $script:NextZebarRecovery = [datetime]::MinValue
      $runtime = [pscustomobject]@{
        Id = 555
        Path = Join-Path $env:ProgramFiles "glzr.io\Zebar\zebar.exe"
        Responding = $true
        MainWindowTitle = "com.glzr.zebar-siw"
        MainWindowHandle = [IntPtr]123
      }
      Mock Get-PrimaryReservedTop { 0 }
      Mock Get-Process { $runtime }
      Mock Get-Content {
        '{"name":"zetshell","widgets":[{"name":"bar","presets":[{"name":"primary-monitor"}]}]}'
      } -ParameterFilter { $LiteralPath -like "*\zetshell\zpack.json" }
      Mock Get-ZebarListener { [pscustomobject]@{ OwningProcess = 555 } }
      Mock Start-GlazeZebarPrimaryPreset {}
      Mock Close-GlazeZebarWidget { throw "Unexpected widget close" }

      Repair-GlazeZebarReservation
      Repair-GlazeZebarReservation

      Should -Invoke Start-GlazeZebarPrimaryPreset -Exactly -Times 1 -ParameterFilter {
        $ZebarPath -eq $runtime.Path -and $ExpectedReservedTop -eq 42
      }
      Should -Invoke Close-GlazeZebarWidget -Times 0
    }
  }

  It "skips missing widget recovery for <Reason>" -ForEach @(
    @{ Reason = "a Surface pack"; Widget = "surface-bar"; Owner = 555 }
    @{ Reason = "a different listener"; Widget = "bar"; Owner = 556 }
    @{ Reason = "no listener"; Widget = "bar"; Owner = 0 }
    @{ Reason = "a restored reservation"; Widget = "bar"; Owner = 555 }
    @{ Reason = "a second Zebar process"; Widget = "bar"; Owner = 555 }
  ) {
    InModuleScope GlazeWMMonitorSync -Parameters @{
      Widget = $Widget; Owner = $Owner; Reason = $Reason
    } {
      param($Widget, $Owner, $Reason)
      $script:NextZebarRecovery = [datetime]::MinValue
      $probe = @{ Checked = $false }
      Mock Get-PrimaryReservedTop {
        if ($probe.Checked -and $Reason -eq "a restored reservation") { return 42 }
        return 0
      }
      Mock Get-Process {
        [pscustomobject]@{
          Id = 555
          Path = Join-Path $env:ProgramFiles "glzr.io\Zebar\zebar.exe"
          Responding = $true
          MainWindowTitle = "com.glzr.zebar-siw"
          MainWindowHandle = [IntPtr]123
        }
        if ($probe.Checked -and $Reason -eq "a second Zebar process" -and $Name -eq "zebar") {
          [pscustomobject]@{ Id = 777 }
        }
      }
      Mock Get-Content {
        '{"name":"zetshell","widgets":[{"name":"' + $Widget + '","presets":[{"name":"primary-monitor"}]}]}'
      } -ParameterFilter { $LiteralPath -like "*\zetshell\zpack.json" }
      Mock Get-ZebarListener {
        $probe.Checked = $true
        if ($Owner) { [pscustomobject]@{ OwningProcess = $Owner } }
      }
      Mock Start-GlazeZebarPrimaryPreset {}

      Repair-GlazeZebarReservation

      $probe.Checked | Should -Be ($Widget -eq "bar")
      Should -Invoke Start-GlazeZebarPrimaryPreset -Times 0
    }
  }

  It "repairs the visible desktop bar when its reserved area is missing" {
    InModuleScope GlazeWMMonitorSync {
      $reservation = @{ Top = 0 }
      Mock Get-PrimaryReservedTop { $reservation.Top }
      Mock Get-Process {
        [pscustomobject]@{
          Responding = $true
          MainWindowTitle = "Zebar - zetshell / bar"
          MainWindowHandle = [IntPtr]12345
        }
      }
      Mock Test-ZebarWindowAlignedWithPrimary { $true }
      Mock Invoke-ZebarAppBarPositionRefresh { $reservation.Top = 42 }
      Mock Start-Process { throw "Unexpected process launch" }

      Repair-GlazeZebarReservation

      Should -Invoke Invoke-ZebarAppBarPositionRefresh -Exactly -Times 1 `
        -ParameterFilter {
          $Bar.MainWindowHandle -eq [IntPtr]12345 -and $ExpectedReservedTop -eq 42
        }
      Should -Invoke Start-Process -Exactly -Times 0
      Should -Invoke Get-PrimaryReservedTop -Exactly -Times 2
    }
  }

  It "leaves a sufficient reservation alone" {
    InModuleScope GlazeWMMonitorSync {
      Mock Get-PrimaryReservedTop { 42 }
      Mock Get-Process {}
      Mock Invoke-ZebarAppBarPositionRefresh {}

      Repair-GlazeZebarReservation

      Should -Invoke Get-Process -Exactly -Times 0
      Should -Invoke Invoke-ZebarAppBarPositionRefresh -Exactly -Times 0
    }
  }

  It "re-registers a desktop AppBar when refreshing its position has no effect" {
    InModuleScope GlazeWMMonitorSync {
      $state = @{ Registered = $false; Top = 0 }
      Mock Get-PrimaryReservedTop { $state.Top }
      Mock Get-Process {
        [pscustomobject]@{
          Responding = $true
          MainWindowTitle = "Zebar - zetshell / bar"
          MainWindowHandle = [IntPtr]12345
        }
      }
      Mock Test-ZebarWindowAlignedWithPrimary { $true }
      Mock Invoke-ZebarAppBarPositionRefresh {
        if ($state.Registered) { $state.Top = 42 }
      }
      Mock Set-ZebarAppBarRegistration {
        $state.Registered = $Registered
        return $true
      }

      Repair-GlazeZebarReservation

      $state.Top | Should -Be 42
      Should -Invoke Invoke-ZebarAppBarPositionRefresh -Exactly -Times 2
      Should -Invoke Set-ZebarAppBarRegistration -Exactly -Times 1 -ParameterFilter {
        $WindowHandle -eq [IntPtr]12345 -and $Registered
      }
    }
  }

  It "only removes AppBar registrations created by a failed repair" -ForEach @(
    @{ NewRegistration = $true; RemovalCount = 1 }
    @{ NewRegistration = $false; RemovalCount = 0 }
  ) {
    InModuleScope GlazeWMMonitorSync -Parameters @{
      NewRegistration = $NewRegistration
      RemovalCount = $RemovalCount
    } {
      Mock Get-PrimaryReservedTop { 0 }
      Mock Invoke-ZebarAppBarPositionRefresh {}
      Mock Set-ZebarAppBarRegistration { -not $Registered -or $NewRegistration }

      Restore-ZebarPrimaryReservation `
        -Bar ([pscustomobject]@{ MainWindowHandle = [IntPtr]12345 }) `
        -ExpectedReservedTop 42 | Should -Be 0

      Should -Invoke Set-ZebarAppBarRegistration -Exactly -Times $RemovalCount -ParameterFilter {
        -not $Registered
      }
    }
  }

  It "leaves a Surface widget or a misaligned desktop bar alone" {
    InModuleScope GlazeWMMonitorSync {
      Mock Get-PrimaryReservedTop { 0 }
      Mock Get-Process {
        [pscustomobject]@{
          Responding = $true
          MainWindowTitle = "Zebar - zetshell / surface-bar"
          MainWindowHandle = [IntPtr]12345
        }
        [pscustomobject]@{
          Responding = $true
          MainWindowTitle = "Zebar - zetshell / bar"
          MainWindowHandle = [IntPtr]23456
        }
      }
      Mock Test-ZebarWindowAlignedWithPrimary { $false }
      Mock Invoke-ZebarAppBarPositionRefresh {}

      Repair-GlazeZebarReservation

      Should -Invoke Test-ZebarWindowAlignedWithPrimary -Exactly -Times 1 `
        -ParameterFilter { $Bar.MainWindowHandle -eq [IntPtr]23456 }
      Should -Invoke Invoke-ZebarAppBarPositionRefresh -Exactly -Times 0
    }
  }

  It "repairs a lost AppBar reservation without relaunching the widget" {
    $global:GlazeTestAppBarRefreshed = $false
    $barProcess = [pscustomobject]@{
      Id = 123
      Responding = $true
      MainWindowTitle = "Zebar - zetshell / bar"
      MainWindowHandle = [IntPtr]12345
    }
    Mock Test-Path { $true } -ModuleName GlazeWMMonitorSync
    Mock Get-Process {
      param($Name, $Id)
      if ($null -ne $Name) {
        return $barProcess
      }
      if ($Id -eq 123) {
        return [pscustomobject]@{ Id = 123 }
      }
      return $null
    } -ModuleName GlazeWMMonitorSync
    Mock Get-ZebarListener {
      [pscustomobject]@{ OwningProcess = 123 }
    } -ModuleName GlazeWMMonitorSync
    Mock Get-PrimaryReservedTop {
      if ($global:GlazeTestAppBarRefreshed) { return 42 }
      return 0
    } -ModuleName GlazeWMMonitorSync
    Mock Test-ZebarWindowAlignedWithPrimary { $true } `
      -ModuleName GlazeWMMonitorSync
    Mock Invoke-ZebarAppBarPositionRefresh {
      $global:GlazeTestAppBarRefreshed = $true
    } -ModuleName GlazeWMMonitorSync
    Mock Start-Process {} -ModuleName GlazeWMMonitorSync

    try {
      $result = Ensure-GlazeZebar `
        -ZebarPath "C:\Zebar\zebar.exe" `
        -TimeoutSeconds 1

      $result.ProcessId | Should -Be 123
      $result.ReservedTop | Should -Be 42
      $result.ReservationRefreshed | Should -BeTrue
      Should -Invoke `
        Invoke-ZebarAppBarPositionRefresh `
        -ModuleName GlazeWMMonitorSync `
        -Times 1
      Should -Invoke Start-Process -ModuleName GlazeWMMonitorSync -Times 0
    } finally {
      Remove-Variable `
        GlazeTestAppBarRefreshed `
        -Scope Global `
        -ErrorAction SilentlyContinue
    }
  }

  It "registers the AppBar after recreating the primary widget preset" {
    $global:GlazeTestPresetReservationRefreshed = $false
    $barProcess = [pscustomobject]@{
      Id = 123
      Responding = $true
      MainWindowTitle = "Zebar - zetshell / bar"
      MainWindowHandle = [IntPtr]12345
    }
    Mock Start-Process {} -ModuleName GlazeWMMonitorSync
    Mock Start-Sleep {} -ModuleName GlazeWMMonitorSync
    Mock Get-Process { $barProcess } -ModuleName GlazeWMMonitorSync
    Mock Get-ZebarListener {
      [pscustomobject]@{ OwningProcess = 123 }
    } -ModuleName GlazeWMMonitorSync
    Mock Get-PrimaryReservedTop {
      if ($global:GlazeTestPresetReservationRefreshed) { return 42 }
      return 0
    } -ModuleName GlazeWMMonitorSync
    Mock Test-ZebarWindowAlignedWithPrimary { $true } `
      -ModuleName GlazeWMMonitorSync
    Mock Invoke-ZebarAppBarPositionRefresh {
      $global:GlazeTestPresetReservationRefreshed = $true
    } -ModuleName GlazeWMMonitorSync

    try {
      $result = InModuleScope GlazeWMMonitorSync {
        Start-GlazeZebarPrimaryPreset `
          -ZebarPath "C:\Zebar\zebar.exe" `
          -TimeoutSeconds 1 `
          -ExpectedReservedTop 42
      }

      $result.ReservedTop | Should -Be 42
      Should -Invoke `
        Invoke-ZebarAppBarPositionRefresh `
        -ModuleName GlazeWMMonitorSync `
        -Times 1
    } finally {
      Remove-Variable `
        GlazeTestPresetReservationRefreshed `
        -Scope Global `
        -ErrorAction SilentlyContinue
    }
  }

  It "requires authorization before relaunching only the Zebar widget" {
    $global:GlazeTestZebarClosed = $false
    $global:GlazeTestZebarStarted = $false
    $barProcess = [pscustomobject]@{
      Id = 123
      Responding = $true
      MainWindowTitle = "Zebar - zetshell / bar"
    }
    $barProcess | Add-Member -MemberType ScriptMethod -Name CloseMainWindow -Value {
      $global:GlazeTestZebarClosed = $true
      return $true
    }
    Mock Test-Path { $true } -ModuleName GlazeWMMonitorSync
    Mock Get-Process {
      param($Name, $Id)
      if ($null -ne $Name) {
        if ($global:GlazeTestZebarClosed -and -not $global:GlazeTestZebarStarted) {
          return [pscustomobject]@{
            Id = 123
            Responding = $true
            MainWindowTitle = ""
          }
        }
        return $barProcess
      }
      if ($Id -eq 123) {
        return [pscustomobject]@{ Id = 123 }
      }
      return $null
    } -ModuleName GlazeWMMonitorSync
    Mock Get-ZebarListener {
      return [pscustomobject]@{ OwningProcess = 123 }
    } -ModuleName GlazeWMMonitorSync
    Mock Get-PrimaryReservedTop { 42 } -ModuleName GlazeWMMonitorSync
    Mock Test-ZebarWindowAlignedWithPrimary {
      return $global:GlazeTestZebarStarted
    } -ModuleName GlazeWMMonitorSync
    Mock Invoke-ZebarAppBarPositionRefresh {} `
      -ModuleName GlazeWMMonitorSync
    Mock Start-Process {
      $global:GlazeTestZebarStarted = $true
    } -ModuleName GlazeWMMonitorSync
    Mock Stop-Process {} -ModuleName GlazeWMMonitorSync
    Mock Start-Sleep {} -ModuleName GlazeWMMonitorSync

    try {
      {
        Ensure-GlazeZebar `
          -ZebarPath "C:\Zebar\zebar.exe" `
          -TimeoutSeconds 1
      } | Should -Throw "*explicit authorization*"
      $global:GlazeTestZebarClosed | Should -BeFalse
      Should -Invoke Start-Process -ModuleName GlazeWMMonitorSync -Times 0

      $result = Ensure-GlazeZebar `
        -ZebarPath "C:\Zebar\zebar.exe" `
        -TimeoutSeconds 1 `
        -AllowWidgetRelaunch

      $result.ProcessId | Should -Be 123
      $result.ReservedTop | Should -Be 42
      $global:GlazeTestZebarClosed | Should -BeTrue
      Should -Invoke Start-Process -ModuleName GlazeWMMonitorSync -Times 1
      Should -Invoke Stop-Process -ModuleName GlazeWMMonitorSync -Times 0
      Should -Invoke `
        Invoke-ZebarAppBarPositionRefresh `
        -ModuleName GlazeWMMonitorSync `
        -Times 0
    } finally {
      Remove-Variable `
        GlazeTestZebarClosed `
        -Scope Global `
        -ErrorAction SilentlyContinue
      Remove-Variable `
        GlazeTestZebarStarted `
        -Scope Global `
        -ErrorAction SilentlyContinue
    }
  }

  It "fails fast without restarting when only an orphaned listener remains" {
    Mock Test-Path { $true } -ModuleName GlazeWMMonitorSync
    Mock Get-Process {
      param($Name, $Id)
      if ($null -ne $Name) {
        return [pscustomobject]@{
          Id = 123
          Responding = $false
          MainWindowTitle = ""
        }
      }
      return $null
    } -ModuleName GlazeWMMonitorSync
    Mock Get-ZebarListener {
      [pscustomobject]@{ OwningProcess = 999 }
    } -ModuleName GlazeWMMonitorSync
    Mock Start-Process {} -ModuleName GlazeWMMonitorSync

    {
      Ensure-GlazeZebar `
        -ZebarPath "C:\Zebar\zebar.exe" `
        -TimeoutSeconds 1
    } | Should -Throw "*orphaned*sign out or reboot*"
    Should -Invoke Start-Process -ModuleName GlazeWMMonitorSync -Times 0
  }

  It "moves arbitrary workspaces through focus and validates CLI JSON" {
    $module = Get-Content -LiteralPath $modulePath -Raw

    $module | Should -Match 'focus.+--workspace'
    $module | Should -Match 'FocusedWorkspaceName'
    $module | Should -Match 'Ensure-GlazeManagedWorkspaces'
    $module | Should -Match '(?s)1\.\.12.+left.+right-top.+right-bottom'
    $module | Should -Match 'AuxiliaryFirst'
    $module | Should -Match '\.success'
    $module | Should -Not -Match 'command `\s*\r?\n\s*--id \$move\.WorkspaceId'
  }

  It "accepts a visible bar backed by a separate healthy Zebar asset process" {
    $zebarPath = Join-Path $TestDrive "zebar.exe"
    Set-Content -LiteralPath $zebarPath -Value "test"
    InModuleScope GlazeWMMonitorSync -Parameters @{ ZebarPath = $zebarPath } {
      $bar = [pscustomobject]@{
        Id = 51412
        Responding = $true
        MainWindowTitle = "Zebar - zetshell / bar"
        MainWindowHandle = [IntPtr]42
      }
      $server = [pscustomobject]@{
        Id = 20600
        Responding = $true
        MainWindowTitle = "com.glzr.zebar-siw"
      }
      Mock Get-Process {
        param($Name, $Id, $ErrorAction)
        if ($Id) { $server } else { @($server, $bar) }
      }
      Mock Get-ZebarListener { [pscustomobject]@{ OwningProcess = 20600 } }
      Mock Get-PrimaryReservedTop { 42 }
      Mock Test-ZebarWindowAlignedWithPrimary { $true }

      $result = Ensure-GlazeZebar -ZebarPath $ZebarPath

      $result.ProcessId | Should -Be 51412
      $result.ListenerOwningProcess | Should -Be 20600
      $result.ListenerOwnedByBar | Should -BeFalse
    }
  }
}

Import-Module (Join-Path $PSScriptRoot "..\GlazeWMMonitorSync.psm1") -DisableNameChecking
Describe "Surface Zebar health" {
  InModuleScope GlazeWMMonitorSync {
    BeforeEach {
      $script:display = [pscustomobject]@{ DeviceName = "\\.\DISPLAY2"; X = -1500; Y = 20; Width = 1500 }
      $script:runtime = [pscustomobject]@{
        Id = 700; Responding = $true; MainWindowHandle = [IntPtr]42
        Path = Join-Path $env:ProgramFiles "glzr.io\Zebar\zebar.exe"
        MainWindowTitle = "Zebar - zetshell / surface-bar"
      }
      Mock Get-Process { $script:runtime }
      Mock Get-ZebarListener { [pscustomobject]@{ OwningProcess = 700 } }
      Mock Get-ZebarWindowBounds {
        [pscustomobject]@{ Left = -1500; Top = 20; Right = 0; Bottom = 83 }
      }
      Mock Get-ZebarWindowDpi { 144 }
      Mock Get-ZebarWorkTop { 83 }
      Mock Invoke-ZebarAppBarNativeMessage { throw "Unexpected AppBar change" }
    }

    It "requires a visible, aligned window with a matching work area" {
      Get-SurfaceZebarStatus $display | Should -Be "Ready:700:42"
      Mock Get-ZebarWorkTop { $null }
      Get-SurfaceZebarStatus $display | Should -Not -BeLike "Ready:*"
      $runtime.MainWindowHandle = [IntPtr]::Zero
      Get-SurfaceZebarStatus $display | Should -Not -BeLike "Ready:*"
    }

    It "repairs a lost reservation and verifies it again" {
      Mock Get-ZebarWorkTop { 20 }
      Mock Invoke-ZebarAppBarPositionRefresh {}
      Mock Set-ZebarAppBarRegistration { $false }
      Get-SurfaceZebarStatus $display | Should -Not -BeLike "Ready:*"
      Should -Invoke Invoke-ZebarAppBarPositionRefresh -Times 1 -Exactly
    }

    It "uses the fresh work area after a successful reservation repair" {
      $script:workTop = 20
      Mock Get-ZebarWorkTop { $script:workTop }
      Mock Invoke-ZebarAppBarPositionRefresh { $script:workTop = 83 }
      Mock Set-ZebarAppBarRegistration { throw "Already restored" }
      Get-SurfaceZebarStatus $display | Should -Be "Ready:700:42"
      Should -Invoke Invoke-ZebarAppBarPositionRefresh -Times 1 -Exactly
    }

    It "rejects a bar on a different monitor before changing its reservation" {
      $display.X = 0
      { Get-SurfaceZebarStatus $display } | Should -Throw "*not aligned*"
      Should -Invoke Invoke-ZebarAppBarNativeMessage -Times 0
    }

    It "does not approve a foreign listener or reopen an existing bar" {
      Mock Get-ZebarListener { [pscustomobject]@{ OwningProcess = 999 } }
      Get-SurfaceZebarStatus $display | Should -Be "PortConflict"
      Mock Get-Process {}
      Get-SurfaceZebarStatus $display | Should -Be "PortConflict"
    }

    It "distinguishes lost widgets from startup and unknown runtimes" {
      $runtime.MainWindowTitle = "com.glzr.zebar-siw"
      Mock Find-ZebarBarHandle { [IntPtr]::Zero }
      Get-SurfaceZebarStatus $display | Should -Be "Missing"
      Mock Find-ZebarBarHandle { [IntPtr]42 }
      Get-SurfaceZebarStatus $display | Should -Not -Be "Missing"
      $runtime.Path = "C:\other\zebar.exe"
      Get-SurfaceZebarStatus $display | Should -Not -Be "Missing"
      Mock Get-Process {}
      Mock Get-ZebarListener {}
      Get-SurfaceZebarStatus $display | Should -Be "Missing"
    }
  }
}
