BeforeAll {
  Import-Module (Join-Path $PSScriptRoot '../FlowLauncherConfig.psm1') -Force
  $updater = Join-Path $PSScriptRoot '../update-config.ps1'
}

Describe 'Flow Launcher deployment' {
  BeforeEach {
    $originalLocal = $env:LOCALAPPDATA
    $originalRoaming = $env:APPDATA
    $profileRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
    $env:LOCALAPPDATA = Join-Path $profileRoot 'Local'
    $env:APPDATA = Join-Path $profileRoot 'Roaming'
    New-Item -ItemType Directory -Path "$env:LOCALAPPDATA/FlowLauncher" -Force | Out-Null
    New-Item -ItemType File -Path "$env:LOCALAPPDATA/FlowLauncher/Flow.Launcher.exe" -Force | Out-Null
    $settingsDirectory = "$env:APPDATA/FlowLauncher/Settings"
    New-Item -ItemType Directory -Path $settingsDirectory -Force | Out-Null
    $settingsPath = Join-Path $settingsDirectory 'Settings.json'
    $themePath = Join-Path $env:APPDATA 'FlowLauncher/Themes/Zetshell.xaml'
    Mock Get-Process { [PSCustomObject]@{ SessionId = 1 } } -ParameterFilter { $Id }
    Mock Get-Process { @() } -ParameterFilter { $Name -eq 'Flow.Launcher' }
    Mock Start-Process {}
  }

  AfterEach {
    $env:LOCALAPPDATA = $originalLocal
    $env:APPDATA = $originalRoaming
  }

  It 'preserves local data and creates a backup only on change' {
    $original = '{"Hotkey":"Ctrl + Space","Plugins":{"local":"preserved"}}'
    Set-Content -LiteralPath $settingsPath -Value $original
    $first = & $updater
    $first.Changed | Should -BeTrue
    (Get-Content $first.BackupPath -Raw).Trim() | Should -Be $original
    (Get-Content $settingsPath -Raw | ConvertFrom-Json).Plugins.local | Should -Be 'preserved'
    $second = & $updater
    $second.Changed | Should -BeFalse
    @(Get-ChildItem $settingsDirectory -Filter '*.bak').Count | Should -Be 1
  }

  It 'deploys the matching dark theme and repairs missing or modified assets independently' {
    $first = & $updater
    $config = Get-Content $settingsPath -Raw | ConvertFrom-Json
    $config.Hotkey | Should -Be 'Alt + Space'
    $config.Theme | Should -Be 'Zetshell'
    $theme = [xml](Get-Content $themePath -Raw)
    $theme.DocumentElement.LocalName | Should -Be 'ResourceDictionary'
    $theme.OuterXml | Should -Match 'pack://application:,,,/Themes/Base.xaml'
    foreach ($color in @('#090b10', '#85daff', '#f5f7fc')) {
      $theme.OuterXml | Should -Match $color
    }
    $original = (Get-FileHash $themePath).Hash
    Set-Content $themePath -Value '<old/>'
    $repair = & $updater
    $repair.Changed | Should -BeTrue
    $repair.BackupPath | Should -BeNullOrEmpty
    (Get-Content $repair.ThemeBackupPath -Raw).Trim() | Should -Be '<old/>'
    (Get-FileHash $themePath).Hash | Should -Be $original
    Remove-Item $themePath
    (& $updater).Changed | Should -BeTrue
    (Get-FileHash $themePath).Hash | Should -Be $original
    (& $updater).Changed | Should -BeFalse
    @(Get-ChildItem $settingsDirectory -Filter '*.bak').Count | Should -Be 0
  }

  It 'keeps malformed settings untouched and does not start Flow' {
    Set-Content -LiteralPath $settingsPath -Value '{broken'
    { & $updater } | Should -Throw
    (Get-Content $settingsPath -Raw).Trim() | Should -Be '{broken'
    Test-Path $themePath | Should -BeFalse
    Should -Invoke Start-Process -Times 0 -Exactly
  }

  It 'refuses portable data before modifying roaming settings' {
    New-Item -ItemType Directory "$env:LOCALAPPDATA/FlowLauncher/UserData" -Force | Out-Null
    { & $updater } | Should -Throw '*Portable*'
    Should -Invoke Start-Process -Times 0 -Exactly
  }
}

Describe 'Flow Launcher managed settings' {
  It 'does not send a close message when no matching process window exists' {
    if (-not ('Dotfiles.FlowLauncherWindow' -as [type])) {
      Add-Type -Path (Join-Path $PSScriptRoot '../FlowLauncherWindow.cs')
    }
    [Dotfiles.FlowLauncherWindow]::RequestClose([uint32]::MaxValue) | Should -BeFalse
  }

  It 'overlays shared preferences while preserving private and plugin settings' {
    $existing = '{"Hotkey":"Ctrl + Space","Plugins":{"token":"test-only"},"Other":42}'
    $result = Merge-FlowLauncherSettings -ExistingJson $existing -ManagedJson '{"Hotkey":"Alt + Space"}'
    $settings = $result.Json | ConvertFrom-Json
    $result.Changed | Should -BeTrue
    $settings.Hotkey | Should -Be 'Alt + Space'
    $settings.Plugins.token | Should -Be 'test-only'
    $settings.Other | Should -Be 42
  }

  It 'does not rewrite settings that already match' {
    $result = Merge-FlowLauncherSettings -ExistingJson '{"Hotkey":"Alt + Space"}' -ManagedJson '{"Hotkey":"Alt + Space"}'
    $result.Changed | Should -BeFalse
  }

  It 'repairs existing preference types even when PowerShell considers values equal' {
    foreach ($existingJson in @(
      '{"HideOnStartup":"False"}',
      '{"HideOnStartup":0}'
    )) {
      $result = Merge-FlowLauncherSettings -ExistingJson $existingJson `
        -ManagedJson '{"HideOnStartup":false}'

      $result.Changed | Should -BeTrue
      $settings = $result.Json | ConvertFrom-Json
      $settings.HideOnStartup | Should -BeOfType ([bool])
      $settings.HideOnStartup | Should -BeFalse
    }
  }

  It 'does not rewrite boolean settings that already match' {
    $result = Merge-FlowLauncherSettings `
      -ExistingJson '{"HideOnStartup":false}' `
      -ManagedJson '{"HideOnStartup":false}'

    $result.Changed | Should -BeFalse
  }

  It 'can initialize a new settings file' {
    $result = Merge-FlowLauncherSettings -ExistingJson '{}' -ManagedJson '{"HideOnStartup":true}'
    ($result.Json | ConvertFrom-Json).HideOnStartup | Should -BeTrue
  }

  It 'rejects unmanaged properties and invalid preference types' {
    { Merge-FlowLauncherSettings -ExistingJson '{}' -ManagedJson '{"Plugins":{}}' } | Should -Throw
    { Merge-FlowLauncherSettings -ExistingJson '{}' -ManagedJson '{"HideOnStartup":"true"}' } | Should -Throw
    { Merge-FlowLauncherSettings -ExistingJson '{}' -ManagedJson '{"Hotkey":""}' } | Should -Throw
  }

  It 'rejects damaged or non-object settings instead of replacing them' {
    { Merge-FlowLauncherSettings -ExistingJson '{broken' -ManagedJson '{}' } | Should -Throw
    { Merge-FlowLauncherSettings -ExistingJson '[]' -ManagedJson '{}' } | Should -Throw
    { Merge-FlowLauncherSettings -ExistingJson '{}' -ManagedJson 'null' } | Should -Throw
  }
}
