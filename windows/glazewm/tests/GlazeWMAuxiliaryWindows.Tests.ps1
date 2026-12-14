BeforeAll {
  Import-Module (Join-Path $PSScriptRoot "..\GlazeWMAuxiliaryWindows.psm1") -Force
}

Describe "GlazeWM auxiliary windows" {
  It "configures both secondary windows after primary placement" {
    $config = Get-Content (Join-Path $PSScriptRoot "..\startup-apps.json") -Raw |
      ConvertFrom-Json
    $script = Get-Content (Join-Path $PSScriptRoot "..\Start-GlazeWorkspaceApps.ps1") -Raw

    @($config.auxiliaryWindows | ForEach-Object { $_.kind }) |
      Should -Be @("obsidian-daily", "todoist-home")
    @($config.auxiliaryWindows | ForEach-Object { $_.workspace }) |
      Should -Be @("right-top", "right-top")
    $script.LastIndexOf("Invoke-GlazeAuxiliaryWindow") |
      Should -BeGreaterThan $script.LastIndexOf("Invoke-GlazeStartupWorkspacePlacement")
    $script | Should -Match 'paneType=window'
    $script | Should -Match 'ExcludedWorkspaceNames'
  }

  It "keeps an existing secondary window on its target workspace" {
    $script:requests = @()
    $invoker = {
      param($request)
      $script:requests += , (@($request.Arguments) -join " ")
      $response = @{
        success = $true
        data = @{ workspaces = @(
          @{ name = "3"; children = @(@{ type = "window"; id = "main"; processName = "Todoist" }) },
          @{ name = "right-top"; children = @(@{ type = "window"; id = "extra"; processName = "Todoist" }) }
        ) }
      } | ConvertTo-Json -Depth 6 -Compress
      [pscustomobject]@{ ExitCode = 0; Output = @($response) }
    }
    $launch = { throw "A second window must not be launched" }

    Invoke-GlazeAuxiliaryWindow -GlazeWMPath "fake" -ProcessName "Todoist" `
      -WorkspaceName "right-top" -LaunchAction $launch -CommandInvoker $invoker

    $script:requests | Should -Be @("query workspaces")
  }

  It "moves only the newly created window and verifies its workspace" {
    $script:queryCount = 0
    $script:requests = @()
    $invoker = {
      param($request)
      $command = @($request.Arguments) -join " "
      $script:requests += $command
      if ($request.Arguments[0] -ne "query") {
        return [pscustomobject]@{ ExitCode = 0; Output = @() }
      }
      $script:queryCount++
      $withExtra = $script:queryCount -ge 2
      $target = if ($script:queryCount -ge 3) { "right-top" } else { "3" }
      $workspaces = @(@{ name = "3"; children = @(@{ type = "window"; id = "main"; processName = "Todoist" }) })
      if ($withExtra) {
        $workspaces += @{ name = $target; children = @(@{ type = "window"; id = "extra"; processName = "Todoist" }) }
      }
      $response = @{ success = $true; data = @{ workspaces = $workspaces } } |
        ConvertTo-Json -Depth 6 -Compress
      [pscustomobject]@{ ExitCode = 0; Output = @($response) }
    }
    $script:launched = $false
    $launch = { $script:launched = $true }

    Invoke-GlazeAuxiliaryWindow -GlazeWMPath "fake" -ProcessName "Todoist" `
      -WorkspaceName "right-top" -LaunchAction $launch `
      -CommandInvoker $invoker -WaitSeconds 5

    $script:launched | Should -BeTrue
    $script:requests | Should -Contain "command --id extra move --workspace right-top"
    $script:requests | Should -Not -Contain "command --id main move --workspace right-top"
  }

  It "selects today's Obsidian pop-out when another window also appears" {
    $script:queryCount = 0
    $script:requests = @()
    $invoker = {
      param($request)
      $script:requests += , (@($request.Arguments) -join " ")
      if ($request.Arguments[0] -ne "query") {
        return [pscustomobject]@{ ExitCode = 0; Output = @() }
      }
      $script:queryCount++
      $windows = @(@{ type = "window"; id = "main"; processName = "Obsidian"; title = "Old note" })
      if ($script:queryCount -ge 2) {
        $windows += @{ type = "window"; id = "other"; processName = "Obsidian"; title = "Other vault" }
        $windows += @{ type = "window"; id = "daily"; processName = "Obsidian"; title = "2026-10-25 - zetbox - Obsidian" }
      }
      $workspaces = @(@{ name = "4"; children = $windows })
      if ($script:queryCount -ge 3) {
        $workspaces[0].children = @($windows | Where-Object id -ne "daily")
        $workspaces += @{ name = "right-top"; children = @($windows | Where-Object id -eq "daily") }
      }
      $response = @{ success = $true; data = @{ workspaces = $workspaces } } |
        ConvertTo-Json -Depth 6 -Compress
      [pscustomobject]@{ ExitCode = 0; Output = @($response) }
    }

    Invoke-GlazeAuxiliaryWindow -GlazeWMPath "fake" -ProcessName "Obsidian" `
      -WorkspaceName "right-top" -ExpectedTitlePrefix "2026-10-25 - zetbox" `
      -LaunchAction {} -CommandInvoker $invoker -WaitSeconds 5

    $script:requests | Should -Contain "command --id daily move --workspace right-top"
    $script:requests | Should -Not -Contain "command --id other move --workspace right-top"
  }
}
