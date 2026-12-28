Describe "GlazeWM Surface display synchronization" {
  BeforeAll {
    $modulePath = Join-Path $PSScriptRoot "..\GlazeSurfaceDisplay.psm1"
    Import-Module $modulePath -Force -ErrorAction Stop

    function New-SurfaceMonitor {
      param(
        [string]$Name,
        [string[]]$Workspaces,
        [int]$X = 0,
        [int]$Y = 0
      )
      [pscustomobject]@{
        deviceName = $Name
        x = $X
        y = $Y
        width = 1920
        height = 1080
        children = @($Workspaces | ForEach-Object {
          [pscustomobject]@{
            type = "workspace"
            id = "workspace-$_"
            name = $_
            children = @()
          }
        })
      }
    }
  }

  It "uses left-to-right monitor indexes regardless of query order" {
    $monitors = @(
      (New-SurfaceMonitor "\\.\DISPLAY3" @("1", "2") 0 0),
      (New-SurfaceMonitor "\\.\DISPLAY8" @("6") -1920 0)
    )

    $plan = @(Get-GlazeSurfaceWorkspaceBindingPlan `
      -Monitors $monitors `
      -InternalDeviceName "\\.\DISPLAY3")

    @($plan | ForEach-Object { "$($_.WorkspaceName):$($_.MonitorIndex)" }) |
      Should -Be @("1:1", "2:1", "3:1", "4:1", "5:1", "6:0")
  }

  It "keeps one through five on the internal display and six on one external" {
    $monitors = @(
      (New-SurfaceMonitor "\\.\DISPLAY8" @("1", "6", "7") -1920 0),
      (New-SurfaceMonitor "\\.\DISPLAY3" @("2", "3", "4", "5") 0 0)
    )

    $plan = @(Get-GlazeSurfaceWorkspaceBindingPlan `
      -Monitors $monitors `
      -InternalDeviceName "\\.\display3")

    @($plan | ForEach-Object { "$($_.WorkspaceName):$($_.MonitorIndex)" }) |
      Should -Be @("1:1", "2:1", "3:1", "4:1", "5:1", "6:0")
    @($plan.WorkspaceName) | Should -Not -Contain "7"
  }

  It "does not create or bind dynamic workspaces on the internal display only" {
    $monitors = @(
      (New-SurfaceMonitor "\\.\DISPLAY3" @("1", "2", "3", "4", "5", "9"))
    )

    $plan = @(Get-GlazeSurfaceWorkspaceBindingPlan `
      -Monitors $monitors `
      -InternalDeviceName "\\.\DISPLAY3")

    @($plan.WorkspaceName) | Should -Be @("1", "2", "3", "4", "5")
  }

  It "fails closed when more than one external display is active" {
    $monitors = @(
      (New-SurfaceMonitor "\\.\DISPLAY1" @("1")),
      (New-SurfaceMonitor "\\.\DISPLAY2" @()),
      (New-SurfaceMonitor "\\.\DISPLAY3" @())
    )

    {
      Get-GlazeSurfaceWorkspaceBindingPlan `
        -Monitors $monitors `
        -InternalDeviceName "\\.\DISPLAY1"
    } | Should -Throw "*more than one external display*"
  }

  It "matches the internal panel by device name instead of bounds or orientation" {
    $landscape = @(
      [pscustomobject]@{ DeviceName = "\\.\DISPLAY3"; DevicePath = "panel-a"; IsInternal = $true; Width = 2736; Height = 1824 }
    )
    $portrait = @(
      [pscustomobject]@{ DeviceName = "\\.\DISPLAY3"; DevicePath = "panel-a"; IsInternal = $true; Width = 1824; Height = 2736 }
    )

    (Get-SurfaceInternalDisplay -Displays $landscape).DeviceName |
      Should -Be "\\.\DISPLAY3"
    (Get-SurfaceInternalDisplay -Displays $portrait).DeviceName |
      Should -Be "\\.\DISPLAY3"
  }

  It "requires exactly one active internal panel" {
    {
      Get-SurfaceInternalDisplay -Displays @(
        [pscustomobject]@{ DeviceName = "\\.\DISPLAY1"; IsInternal = $false }
      )
    } | Should -Throw "*exactly one internal display*"
  }

  It "coalesces display changes until the quiet period expires" {
    $state = New-SurfaceDisplayDebounceState
    $state = Update-SurfaceDisplayDebounceState -State $state -NowMilliseconds 0
    $state = Update-SurfaceDisplayDebounceState -State $state -NowMilliseconds 300
    $state = Update-SurfaceDisplayDebounceState -State $state -NowMilliseconds 900

    (Test-SurfaceDisplayDebounceReady -State $state -NowMilliseconds 2399 `
      -QuietPeriodMilliseconds 1500) | Should -BeFalse
    (Test-SurfaceDisplayDebounceReady -State $state -NowMilliseconds 2400 `
      -QuietPeriodMilliseconds 1500) | Should -BeTrue
  }

  It "decodes UTF-8 CLI responses and restores the caller encoding" {
    InModuleScope GlazeSurfaceDisplay {
      $previous = [Console]::OutputEncoding
      try {
        [Console]::OutputEncoding = [Text.Encoding]::ASCII
        $command = @'
$json = @{ success = $true; title = [string][char]0x65e5 } | ConvertTo-Json -Compress
$bytes = [Text.Encoding]::UTF8.GetBytes($json)
[Console]::OpenStandardOutput().Write($bytes, 0, $bytes.Length)
'@
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        $result = Invoke-GlazeSurfaceCli -GlazeWMPath "powershell.exe" -Arguments @(
          "-NoProfile", "-NonInteractive", "-EncodedCommand", $encoded
        )
        $result.title | Should -Be ([string][char]0x65e5)
        [Console]::OutputEncoding.CodePage | Should -Be 20127
      } finally {
        [Console]::OutputEncoding = $previous
      }
    }
  }

  It "retries AppBar repair when the Surface bar is not responding" {
    InModuleScope GlazeSurfaceDisplay {
      Mock Get-Process {
        [pscustomobject]@{
          Responding = $false
          MainWindowTitle = "Zebar - zetshell / surface-bar"
        }
      }

      {
        Repair-SurfaceZebarAppBar -InternalDisplay ([pscustomobject]@{
          X = 0; Y = 0; Width = 1824; Height = 2736
        })
      } | Should -Throw "*not responding*"
    }
  }
}

Describe "Surface bar recovery" {
  BeforeAll {
    Import-Module (Join-Path $PSScriptRoot "..\GlazeSurfaceDisplay.psm1") -Force
  }

  It "requires the same window to survive consecutive startup checks" {
    InModuleScope GlazeSurfaceDisplay {
      Mock Invoke-SurfaceZebarCheck {
        if ($script:tick -eq 500) { return "Ready:1:1" }
        if ($script:tick -eq 1000) { return "Starting" }
        if ($script:tick -eq 1500) { return "Ready:1:2" }
        return "Ready:2:3"
      }
      Mock Start-Sleep {}
      Mock Get-SurfaceZebarTime { $script:tick += 500; $script:tick }
      $script:tick = 0
      Wait-SurfaceZebar -TimeoutSeconds 10
      Should -Invoke Invoke-SurfaceZebarCheck -Exactly -Times 8
    }
  }

  It "rechecks before launch and backs off after a missing widget" {
    InModuleScope GlazeSurfaceDisplay {
      Mock Get-SurfaceZebarSample { "Missing" }
      Mock Start-Process {}
      Mock Test-SurfaceZebarPack { $true }
      Mock Get-SurfaceActiveDisplays { [pscustomobject]@{ IsInternal = $true; DeviceName = "internal" } }
      $script:NextSurfaceLaunch = 0
      Invoke-SurfaceZebarCheck | Should -Be "Starting"
      Invoke-SurfaceZebarCheck | Should -Be "Missing"
      Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
        $WindowStyle -eq "Hidden" -and ($ArgumentList -join " ") -eq
          "start-widget-preset --pack zetshell --widget-name surface-bar --preset internal-monitor"
      }
      Should -Invoke Get-SurfaceZebarSample -Times 3 -Exactly
    }
  }

  It "reports the last failure instead of accepting a transient window" {
    InModuleScope GlazeSurfaceDisplay {
      Mock Invoke-SurfaceZebarCheck { "PortConflict" }
      Mock Start-Sleep {}
      Mock Get-SurfaceZebarTime { $script:tick += 500; $script:tick }
      $script:tick = 0
      { Wait-SurfaceZebar -TimeoutSeconds 2 } | Should -Throw "*PortConflict*"
    }
  }

  It "never duplicates a preset that another startup command has just opened" {
    InModuleScope GlazeSurfaceDisplay {
      $script:samples = 0
      $script:NextSurfaceLaunch = 0
      Mock Get-SurfaceZebarSample {
        $script:samples++
        if ($script:samples -eq 1) { return "Missing" }
        return "Ready:1:1"
      }
      Mock Start-Process {}
      Mock Test-SurfaceZebarPack { $true }
      Mock Get-SurfaceActiveDisplays { [pscustomobject]@{ IsInternal = $true; DeviceName = "internal" } }
      Invoke-SurfaceZebarCheck | Should -Be "Ready:1:1"
      Should -Invoke Start-Process -Times 0
    }
  }

  It "retries an exited runtime at five seconds during installation" {
    InModuleScope GlazeSurfaceDisplay {
      $script:NextSurfaceLaunch = 0
      $script:tick = 0
      Mock Get-SurfaceZebarTime { $script:tick }
      Mock Get-SurfaceZebarSample { "Missing" }
      Mock Start-Process {}
      Mock Test-SurfaceZebarPack { $true }
      Mock Get-SurfaceActiveDisplays { [pscustomobject]@{ IsInternal = $true; DeviceName = "internal" } }
      Invoke-SurfaceZebarCheck -Startup | Should -Be "Starting"
      $script:tick = 4999
      Invoke-SurfaceZebarCheck -Startup | Should -Be "Missing"
      $script:tick = 5000
      Invoke-SurfaceZebarCheck -Startup | Should -Be "Starting"
      Should -Invoke Start-Process -Times 2 -Exactly
    }
  }

  It "only accepts a deployed Surface preset bound to the current internal panel" {
    InModuleScope GlazeSurfaceDisplay {
      Mock Get-Content {
        '{"name":"zetshell","widgets":[{"name":"surface-bar","htmlPath":"./dist/surface-abcdef0123456789.html",
        "presets":[{"name":"internal-monitor","height":"42px","monitorSelection":{"type":"name","match":"internal"},
        "dockToEdge":{"enabled":true,"edge":"top"}}]},{"name":"agents"},{"name":"system"},{"name":"controls"},
        {"name":"notifications"},{"name":"today"},{"name":"media"}]}'
      } -ParameterFilter { $LiteralPath -like "*zpack.json" }
      Mock Test-Path { $true } -ParameterFilter { $LiteralPath -like "*surface-*.html" }
      Test-SurfaceZebarPack "internal" | Should -BeTrue
      Test-SurfaceZebarPack "other" | Should -BeFalse
    }
  }
}
