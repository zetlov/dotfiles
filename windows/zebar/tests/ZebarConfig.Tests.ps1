Describe "Zetshell Zebar configuration" {
  BeforeAll {
    function Assert-Equal {
      param(
        [Parameter(ValueFromPipeline = $true)]
        $Actual,
        [Parameter(Position = 0)]
        $Expected
      )
      process {
        if ($Actual -ne $Expected) {
          throw "Expected '$Expected', got '$Actual'."
        }
      }
    }

    function Assert-Match {
      param(
        [Parameter(ValueFromPipeline = $true)]
        [string]$Actual,
        [Parameter(Position = 0)]
        [string]$Pattern,
        [switch]$Not
      )
      process {
        $matched = $Actual -match $Pattern
        if ($matched -eq $Not.IsPresent) {
          throw "Unexpected match result for pattern '$Pattern'."
        }
      }
    }

    $root = Join-Path $PSScriptRoot ".."
    $packPath = Join-Path $root "zpack.json"
    $sourcePath = Join-Path $root "src\bar.tsx"
    $surfaceSourcePath = Join-Path $root "src\surface.tsx"
    $surfaceHtmlPath = Join-Path $root "surface.html"
    $stylePath = Join-Path $root "src\index.css"
    $installerPath = Join-Path $root "install.ps1"
    $processHelpersPath = Join-Path $root "ZebarProcessHelpers.ps1"
    $packagePath = Join-Path $root "package.json"
    $misePath = Join-Path $root "mise.toml"
    $workflowPath = Join-Path $root "..\..\.github\workflows\check.yaml"
  }

  It "defines a docked 42 pixel bar on the primary monitor" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $widget = @($pack.widgets)[0]
    $preset = @($widget.presets)[0]

    $pack.name | Assert-Equal "zetshell"
    $widget.name | Assert-Equal "bar"
    $widget.htmlPath | Assert-Equal "./dist/index.html"
    (@($widget.includeFiles) -contains "dist/**/*") | Assert-Equal $true
    $widget.transparent | Assert-Equal $true
    $widget.zOrder | Assert-Equal "normal"
    $preset.height | Assert-Equal "42px"
    $preset.width | Assert-Equal "100%"
    $preset.name | Assert-Equal "primary-monitor"
    $preset.monitorSelection.type | Assert-Equal "primary"
    $preset.monitorSelection.PSObject.Properties.Name -contains "match" |
      Assert-Equal $false
    $preset.dockToEdge.enabled | Assert-Equal $true
    $preset.dockToEdge.edge | Assert-Equal "top"
  }

  It "keeps the agent panel off the taskbar and grants no shell access" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $panel = @($pack.widgets | Where-Object name -eq "agents")
    $panel.Count | Assert-Equal 1
    $panel[0].htmlPath | Assert-Equal "./dist/agents.html"
    $panel[0].shownInTaskbar | Assert-Equal $false
    $panel[0].zOrder | Assert-Equal "top_most"
    @($panel[0].presets).Count | Assert-Equal 0
    @($panel[0].privileges.shellCommands).Count | Assert-Equal 0
  }

  It "limits the system panel to the fixed process sampler" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $panel = @($pack.widgets | Where-Object name -eq "system")
    $panel.Count | Assert-Equal 1
    @($panel[0].presets).Count | Assert-Equal 0
    $commands = @($panel[0].privileges.shellCommands)
    $commands.Count | Assert-Equal 1
    $command = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ' +
      '& "$env:USERPROFILE\.glzr\zebar\zetshell\dist\Read-SystemProcesses.ps1"'
    $command | Assert-Match $commands[0].argsRegex
    "$command; exit" | Assert-Match -Not $commands[0].argsRegex
  }

  It "allows only media reads and bounded seek requests bound to a track" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $panel = @($pack.widgets | Where-Object name -eq "media")
    $panel.Count | Assert-Equal 1
    @($panel[0].presets).Count | Assert-Equal 0
    $commands = @($panel[0].privileges.shellCommands)
    $commands.Count | Assert-Equal 1
    $command = '-Mta -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ' +
      '& "$env:USERPROFILE\.glzr\zebar\zetshell\dist\Media.ps1"'
    $track = "a" * 64
    $pattern = $commands[0].argsRegex
    $command | Assert-Match $pattern
    "$command -SeekBasisPoints 10000 -Track $track" | Assert-Match $pattern
    "$command -SeekBasisPoints 10001 -Track $track" | Assert-Match -Not $pattern
    "$command -SeekBasisPoints 200 -Track bad" | Assert-Match -Not $pattern
    "$command; exit" | Assert-Match -Not $pattern
  }

  It "restricts notification commands to snapshots and single numeric dismissals" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $panel = @($pack.widgets | Where-Object name -eq "notifications")
    $panel.Count | Assert-Equal 1
    @($panel[0].presets).Count | Assert-Equal 0
    $commands = @($panel[0].privileges.shellCommands)
    $commands.Count | Assert-Equal 1
    $command = '-Mta -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ' +
      '& "$env:USERPROFILE\.glzr\zebar\zetshell\dist\Notifications.ps1"'
    $pattern = $commands[0].argsRegex
    foreach ($bar in $pack.widgets[0..1]) {
      $rule = @($bar.privileges.shellCommands | Where-Object { $_.argsRegex -match "Notifications" })
      $rule.Count | Assert-Equal 1
      $command | Assert-Match $rule[0].argsRegex
      "$command -Dismiss 42" | Assert-Match -Not $rule[0].argsRegex
    }
    $command | Assert-Match -Not $pattern
    "$command -Dismiss 42" | Assert-Match $pattern
    "$command -Dismiss 1; exit" | Assert-Match -Not $pattern
    "$command -Clear" | Assert-Match -Not $pattern
  }

  It "limits control actions to radios, settings and validated playback endpoints" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $panel = @($pack.widgets | Where-Object name -eq "controls")
    $panel.Count | Assert-Equal 1
    @($panel[0].presets).Count | Assert-Equal 0
    $commands = @($panel[0].privileges.shellCommands)
    $commands.Count | Assert-Equal 2
    $brightness = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ' +
      '& "$env:USERPROFILE\.glzr\zebar\zetshell\dist\Set-Brightness.ps1" -Level '
    foreach ($level in @("0","42","100")) {
      "$brightness$level" | Assert-Match $commands[1].argsRegex
    }
    foreach ($level in @("-1","101","1; exit","5.1")) {
      "$brightness$level" | Assert-Match -Not $commands[1].argsRegex
    }
    $prefix = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ' +
      '& "$env:USERPROFILE\.glzr\zebar\zetshell\dist\Control-Desktop.ps1" -Action '
    $id = '{0.0.0.00000000}.{00000000-1111-2222-3333-444444444444}'
    $pattern = $commands[0].argsRegex
    foreach ($action in @("Status","BluetoothOn","BluetoothOff","WiFiOn","WiFiOff",
      "BluetoothSettings","WiFiSettings","SoundSettings","Output -Device `"$id`"")) {
      "$prefix$action" | Assert-Match $pattern
      "$prefix$action; exit" | Assert-Match -Not $pattern
    }
    "${prefix}Output -Device bad" | Assert-Match -Not $pattern
    "${prefix}Run" | Assert-Match -Not $pattern
  }

  It "defines a Surface bar bundle with restricted telemetry and agent commands" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $widget = @($pack.widgets | Where-Object name -eq "surface-bar")[0]
    $preset = @($widget.presets)[0]

    $widget.htmlPath | Assert-Equal "./dist/surface.html"
    $widget.name | Assert-Equal "surface-bar"
    $commands = @($widget.privileges.shellCommands)
    $commands.Count | Assert-Equal 6
    $gpu = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command & "$env:USERPROFILE\.glzr\zebar\zetshell\dist\Watch-GpuUsage.ps1"'
    $gpu | Assert-Match $commands[1].argsRegex
    $brightness = $gpu.Replace("Watch-GpuUsage", "Watch-Brightness")
    $brightness | Assert-Match $commands[5].argsRegex
    "$brightness; exit" | Assert-Match -Not $commands[5].argsRegex
    "$gpu; exit" | Assert-Match -Not $commands[1].argsRegex
    $bridge = '-d alarm --cd ~ --exec /usr/bin/python3 -I dotfiles/windows/zebar/agents.py'
    $bridge | Assert-Match $commands[2].argsRegex
    "$bridge extra" | Assert-Match -Not $commands[2].argsRegex
    $preset.name | Assert-Equal "internal-monitor"
    $preset.monitorSelection.type | Assert-Equal "name"
    $preset.monitorSelection.match | Assert-Equal "__INTERNAL_MONITOR_NAME__"
  }

  It "limits Today to fixed reads and single task actions" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $panel = $pack.widgets | Where-Object name -eq "today"
    $commands = @($panel.privileges.shellCommands)
    $commands.Count | Assert-Equal 2
    $open = '-NoProfile -NonInteractive -Command Start-Process "todoist://task?id=abc"'
    $open | Assert-Match $commands[1].argsRegex
    "$open; exit" | Assert-Match -Not $commands[1].argsRegex
    foreach ($i in 0, 1) {
      $distro = @("archlinux", "alarm")[$i]
      $read = "-d $distro --cd ~ --exec /usr/bin/python3 -I dotfiles/windows/zebar/today.py"
      $rule = ($pack.widgets[$i].privileges.shellCommands | Where-Object { $_.argsRegex -like "*today*" }).argsRegex
      $read | Assert-Match $rule
      "$read close abc" | Assert-Match -Not $rule
      "$read close abc" | Assert-Match $commands[0].argsRegex
      "$read close abc; exit" | Assert-Match -Not $commands[0].argsRegex
    }
  }

  It "shares providers and panels while keeping the Surface battery" {
    $source = Get-Content -LiteralPath $sourcePath -Raw
    Get-Content -LiteralPath $surfaceSourcePath -Raw | Assert-Match "mountBar\('surface'\)"
    $source | Assert-Match "battery:\s*\{\s*type:\s*'battery'"
    $source | Assert-Match 'getSurfaceWorkspaces'
    $source | Assert-Match '<ImeIndicator\s*/>'
    $source | Assert-Match -Not 'systray|tray-card'
    Get-Content -LiteralPath $surfaceHtmlPath -Raw | Assert-Match 'src="/src/surface\.tsx"'
  }

  It "uses local bundled assets and the requested providers" {
    $source = Get-Content -LiteralPath $sourcePath -Raw
    $pack = Get-Content -LiteralPath $packPath -Raw

    foreach ($provider in @(
      "glazewm",
      "audio",
      "cpu",
      "date",
      "media",
      "memory",
      "network"
    )) {
      $source | Assert-Match "${provider}:\s*\{\s*type:\s*'${provider}'"
    }
    $pack | Assert-Match -Not "https?://"
    $source | Assert-Match -Not "https?://"
  }

  It "allows only the packaged IME reader without extra arguments" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $command = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ' +
      '& "$env:USERPROFILE\.glzr\zebar\zetshell\dist\Watch-ImeStatus.ps1"'
    foreach ($widget in ($pack.widgets | Where-Object { $_.name -in @("bar", "surface-bar") })) {
      $rules = @($widget.privileges.shellCommands | Where-Object {
        $_.argsRegex -match 'Watch-ImeStatus'
      })
      $rules.Count | Assert-Equal 1
      $rules[0].program | Assert-Equal (
        "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
      )
      $command | Assert-Match $rules[0].argsRegex
      "$command; exit" | Assert-Match -Not $rules[0].argsRegex
      $command.Replace("Watch-ImeStatus", "Other") | Assert-Match -Not $rules[0].argsRegex
    }
  }

  It "allows pinned GPU monitoring, monitor profile commands, and the IME reader" {
    $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
    $widget = @($pack.widgets)[0]
    $commands = @($widget.privileges.shellCommands)

    $commands.Count | Assert-Equal 7
    $commands[4].program | Assert-Equal "C:\Windows\System32\wsl.exe"
    $bridge = "-d archlinux --cd ~ --exec /usr/bin/python3 -I dotfiles/windows/zebar/agents.py"
    $bridge | Assert-Match $commands[4].argsRegex
    "$bridge other" | Assert-Match -Not $commands[4].argsRegex
    $bridge.Replace("agents.py", "other.py") | Assert-Match -Not $commands[4].argsRegex
    $commands[0].program | Assert-Equal "C:\Windows\System32\nvidia-smi.exe"
    $commands[0].argsRegex | Assert-Equal (
      '^--query-gpu=utilization\.gpu,temperature\.gpu,memory\.used,memory\.total,power\.draw,power\.limit ' +
      '--format=csv,noheader,nounits ' +
      '--id=0 --loop-ms=2000$'
    )
    $commands[1].program | Assert-Equal (
      "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
    )
    $commands[1].argsRegex | Assert-Equal (
      '^-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ' +
      '& "\$env:LOCALAPPDATA\\dotfiles\\monitor-profiles\\' +
      'Switch-MonitorProfile\.ps1" -Status$'
    )
    $commands[2].program | Assert-Equal (
      "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
    )
    $commands[2].argsRegex | Assert-Equal (
      '^-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ' +
      '& "\$env:LOCALAPPDATA\\dotfiles\\monitor-profiles\\' +
      'Switch-MonitorProfile\.ps1" -Name ' +
      '(all|center-only|left-only|left-center|right-only)$'
    )
  }

  It "shows the current monitor profile in an accessible selector" {
    $source = Get-Content -LiteralPath $sourcePath -Raw
    $style = Get-Content -LiteralPath $stylePath -Raw

    $source | Assert-Match 'class="[^"]*\bmonitor-profile-card\b[^"]*"'
    $source | Assert-Match 'aria-label="Monitor profile"'
    $source | Assert-Match 'applyMonitorProfile'
    $source | Assert-Match 'probeMonitorProfiles'
    $source | Assert-Match 'when=\{monitorStatus\(\)\}'
    $source | Assert-Match 'monitorProfiles\[status\(\)\.layout\]'
    $source | Assert-Match 'profile\.name === status\(\)\.current'
    $style | Assert-Match '\.monitor-profile-card\s*\{'
    $style | Assert-Match '\.monitor-profile-select\s*\{'
  }

  It "joins three panels to the top edge with restrained motion" {
    $style = Get-Content -LiteralPath $stylePath -Raw

    $style | Assert-Match '--bar-height:\s*42px'
    $style | Assert-Match "--island-height:\s*var\(--bar-height\)"
    $style | Assert-Match "radial-gradient\("
    $style | Assert-Match "align-items:\s*flex-start"
    $style | Assert-Match "\.clock-card:focus-within"
    $style | Assert-Match "\.clock-card:hover"
    $style | Assert-Match 'Segoe UI Variable'
    $style | Assert-Match '@media\s*\(prefers-reduced-motion:\s*reduce\)'
  }

  It "keeps the clock centered and includes seconds" {
    $source = Get-Content -LiteralPath $sourcePath -Raw
    $style = Get-Content -LiteralPath $stylePath -Raw

    $source | Assert-Match "formatting:\s*'HH:mm:ss'"
    $source | Assert-Match "formatting:\s*'yyyy/MM/dd \(ccc\)'"
    $source | Assert-Match 'class="clock-time"'
    $source | Assert-Match 'class="clock-date"'
    $style | Assert-Match 'left:\s*50%'
    $style | Assert-Match 'transform:\s*translateX\(-50%\)'
  }

  It "uses bundled vector icons for media and system status" {
    $source = Get-Content -LiteralPath $sourcePath -Raw -Encoding UTF8
    $package = Get-Content -LiteralPath $packagePath -Raw | ConvertFrom-Json

    $package.dependencies."lucide-solid" | Assert-Equal "1.30.0"
    $source | Assert-Match "from 'lucide-solid'"
    foreach ($icon in @("Pause", "Play", "SkipBack", "SkipForward")) {
      $source | Assert-Match "<${icon}\b"
    }
    $source | Assert-Match -Not "[\u2039\u203A\u2161\u25B6]"
    $source | Assert-Match 'aria-current='
    $source | Assert-Match 'aria-label=\{`CPU'
    $source | Assert-Match 'aria-label=\{`Memory'
    $source | Assert-Match '(?s)aria-label=\{.+?GPU.+?degrees Celsius'
    $source | Assert-Match '<Gpu\b'
  }

  It "pins Node with mise and verifies generated assets in CI" {
    $mise = Get-Content -LiteralPath $misePath -Raw
    $workflow = Get-Content -LiteralPath $workflowPath -Raw

    $mise | Assert-Match 'node\s*=\s*"26\.7\.0"'
    $mise | Assert-Match 'npm run typecheck'
    $mise | Assert-Match 'npm run build'
    $workflow | Assert-Match 'jdx/mise-action@7e36c90d9ab29c415a2384db3006f3ec8a8cc654'
    $workflow | Assert-Match 'version:\s*2026\.8\.3'
    $workflow | Assert-Match '(?s)zebar:.+?sha256:\s*b09bfe160ffa33236f03547e6e0ef2bd937fcd7556b1feb5c2d227c174ef2a22'
    $workflow | Assert-Match 'working_directory:\s*windows/zebar'
    $workflow | Assert-Match 'mise run check'
    $workflow | Assert-Match 'git diff --exit-code -- dist'
  }

  It "deploys the built pack independently" {
    $installer = Get-Content -LiteralPath $installerPath -Raw

    $installer | Assert-Match 'zpack\.json'
    $installer | Assert-Match 'dist'
    $installer | Assert-Match '\.glzr\\zebar\\zetshell'
    $installer | Assert-Match 'Test-ZebarPackMatches'
    $installer | Assert-Match 'Get-FileHash'
  }

  It "requires a validated internal GDI monitor name for Surface" {
    $installer = Get-Content -LiteralPath $installerPath -Raw

    $installer | Assert-Match '\[ValidateSet\("desktop", "surface"\)\]'
    $installer | Assert-Match '\[string\]\$DeviceProfile = "desktop"'
    $installer | Assert-Match '\$InternalMonitorName'
    $installer | Assert-Match '\\\\\.\\DISPLAY'
    $installer | Assert-Match '(?s)monitorSelection\.match\s*=\s*\$InternalMonitorName'
  }

  It "pins and validates the Zebar runtime version" {
    $installer = Get-Content -LiteralPath $installerPath -Raw

    $installer | Assert-Match '\$RequiredVersion = "3\.3\.1"'
    $installer | Assert-Match '--version \$RequiredVersion'
    $installer | Assert-Match '& \$ZebarPath --version'
    $installer | Assert-Match 'Unexpected Zebar version'
  }

  It "writes the widget pack without a UTF-8 BOM" {
    $installer = Get-Content -LiteralPath $installerPath -Raw

    $installer | Assert-Match 'UTF8Encoding\]\:\:new\(\$false\)'
    $installer | Assert-Match 'WriteAllText'
    $installer | Assert-Match '0xEF'
  }

  It "removes only the conflicting starter startup widget and keeps a backup" {
    (Get-Content $installerPath -Raw) |
      Assert-Match 'Remove-ZebarStarterStartupConfig -SettingsPath \$settingsPath'
    . (Join-Path $root "ZebarSettings.ps1")
    $settingsPath = Join-Path $TestDrive "settings.json"
    $original = @'
{"startupConfigs":[{"pack":"glzr-io.starter","widget":"with-glazewm","preset":"default"},{"pack":"personal","widget":"clock","preset":"main"}],"otherSetting":true}
'@
    [IO.File]::WriteAllText($settingsPath, $original)

    $result = Remove-ZebarStarterStartupConfig -SettingsPath $settingsPath

    $result.Changed | Assert-Equal $true
    (Get-Content $settingsPath -Raw | ConvertFrom-Json).startupConfigs.pack |
      Assert-Equal "personal"
    (Get-Content $result.BackupPath -Raw) | Assert-Equal $original
    $bytes = [IO.File]::ReadAllBytes($settingsPath)
    $bytes[0] | Assert-Equal 123
    (Remove-ZebarStarterStartupConfig -SettingsPath $settingsPath).Changed |
      Assert-Equal $false
  }

  It "restores a running managed widget after deployment failure" {
    $installer = Get-Content -LiteralPath $installerPath -Raw

    $installer | Assert-Match '\$zebarWasRunning'
    $installer | Assert-Match 'if \(-not \$installed -and \$zebarWasRunning'
    $installer | Assert-Match 'start-widget-preset'
    $installer | Assert-Match '\$previousWidgetName = "bar"'
    $installer | Assert-Match '\$previousPresetName = "primary-monitor"'
    $installer | Assert-Match '"--preset", \$previousPresetName'
    $installer | Assert-Match -Not 'all-monitors'
  }

  It "stops only the managed GPU monitor before replacing Zebar" {
    $installer = Get-Content -LiteralPath $installerPath -Raw
    . $processHelpersPath
    $commandLines = @(Get-ZetshellGpuMonitorCommandLines)

    $commandLines.Count | Assert-Equal 3
    $commandLines[2] | Assert-Equal (
      '"C:\Windows\System32\nvidia-smi.exe" ' +
      '--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw,power.limit ' +
      '--format=csv,noheader,nounits --id=0 --loop-ms=2000'
    )
    $commandLines[0] | Assert-Equal (
      '"C:\Windows\System32\nvidia-smi.exe" ' +
      '--query-gpu=utilization.gpu,temperature.gpu ' +
      '--format=csv,noheader,nounits --id=0 --loop-ms=2000'
    )
    $commandLines[1] | Assert-Equal (
      '"C:\Windows\System32\nvidia-smi.exe" ' +
      '--query-gpu=utilization.gpu ' +
      '--format=csv,noheader,nounits --id=0 --loop-ms=2000'
    )
    $installer | Assert-Match '\. \$sourceProcessHelpers'
    $installer | Assert-Match '(?s)Get-ZetshellGpuMonitorProcess.+?Stop-Process.+?Get-Process -Name "zebar".+?Stop-Process'
  }

  It "requires explicit authorization before stopping a running Zebar" {
    $installer = Get-Content -LiteralPath $installerPath -Raw

    $installer | Assert-Match '\[switch\]\$AllowRuntimeStop'
    $installer | Assert-Match '(?s)\$zebarWasRunning.+?-not \$AllowRuntimeStop.+?explicit authorization'
    $installer | Assert-Match 'Changed = \$false'
    $installer | Assert-Match 'Changed = \$true'
  }
}
