Describe "Zebar widget deployment" {
  It "installs both profiles with versioned panels and repairs stale entry pages" {
    $root = Join-Path $PSScriptRoot ".."
    $fixture = Join-Path $TestDrive "fixture"
    $dist = Join-Path $fixture "dist"
    New-Item -Path $dist -ItemType Directory -Force | Out-Null
    foreach ($file in @("install.ps1", "zpack.json", "ZebarSettings.ps1")) {
      Copy-Item -LiteralPath (Join-Path $root $file) -Destination $fixture
    }
    foreach ($page in @("index", "surface", "agents", "system", "controls", "notifications", "today", "media")) {
      Set-Content -LiteralPath (Join-Path $dist "$page.html") -Value "<head></head>$page" -Encoding Ascii
    }
    Set-Content -LiteralPath (Join-Path $fixture "ZebarProcessHelpers.ps1") -Value 'function Get-ZetshellGpuMonitorProcess {}'
    $fake = Join-Path $fixture "fake.ps1"
    Set-Content -LiteralPath $fake -Value '"zebar 3.3.1"; Set-Variable -Name LASTEXITCODE -Scope 1 -Value 0'
    function Get-Process { param($Name, $ErrorAction) }
    function Stop-Process { process { throw "The test must not stop real processes." } }
    $installer = Join-Path $fixture "install.ps1"
    $profileRoot = $env:USERPROFILE
    try {
      $env:USERPROFILE = $TestDrive
      $destination = Join-Path $TestDrive ".glzr\zebar\zetshell"
      $manifest = Join-Path $destination "zpack.json"
      foreach ($profile in @("surface", "desktop")) {
        $options = @{
          DeviceProfile = $profile
          InternalMonitorName = "\\.\DISPLAY2"
          ZebarPath = $fake
        }
        if (-not (& $installer @options).Changed) { throw "Profile was not installed." }
        $bar = if ($profile -eq "surface") { "surface-bar" } else { "bar" }
        $pack = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
        if (($pack.widgets.name -join ",") -ne "$bar,agents,system,controls,notifications,today,media") {
          throw "Missing $profile widgets."
        }
        $brightness = @($pack.widgets[3].privileges.shellCommands | Where-Object {
          $_.argsRegex -match "Set-Brightness"
        })
        if (($profile -eq "surface") -ne ($brightness.Count -eq 1)) {
          throw "Unexpected brightness privileges for $profile."
        }
        foreach ($widget in $pack.widgets) {
          if ($widget.htmlPath -notmatch '^\./dist/([a-z]+)-[a-f0-9]{16}\.html$') {
            throw "Widget page has no cache key."
          }
          $original = Join-Path $destination "dist\$($Matches[1]).html"
          $copy = Join-Path $destination $widget.htmlPath
          if ($widget.name -eq "surface-bar") {
            $content = Get-Content -LiteralPath $copy -Raw
            if (-not $content.Contains('<meta name="surface-monitor" content="\\.\DISPLAY2">')) {
              throw "Internal display was not passed to the Surface bar."
            }
          } elseif ((Get-FileHash $original).Hash -ne (Get-FileHash $copy).Hash) {
            throw "Widget page differs from source."
          }
        }
        if ((& $installer @options).Changed) { throw "Identical pack was reinstalled." }
        Set-Content -LiteralPath $copy -Value "stale"
        if (-not (& $installer @options).Changed) { throw "Corrupt copy was ignored." }
        Add-Content -LiteralPath (Join-Path $dist "controls.html") -Value "new"
        if (-not (& $installer @options).Changed) { throw "New controls were ignored." }
        $updated = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
        if ($updated.widgets[3].htmlPath -eq $pack.widgets[3].htmlPath) {
          throw "Updated controls reused a cached URL."
        }
      }
    } finally {
      $env:USERPROFILE = $profileRoot
    }
  }
}
