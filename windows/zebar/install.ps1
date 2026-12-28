[CmdletBinding()]
param(
  [string]$ZebarPath = (
    Join-Path $env:ProgramFiles "glzr.io\Zebar\zebar.exe"
  ),

  [string]$DestinationRoot = (
    Join-Path $env:USERPROFILE ".glzr\zebar\zetshell"
  ),

  [ValidatePattern('^\d+\.\d+\.\d+$')]
  [string]$RequiredVersion = "3.3.1",

  [ValidateSet("desktop", "surface")]
  [string]$DeviceProfile = "desktop",

  [string]$InternalMonitorName,

  [switch]$AllowRuntimeStop
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ($env:OS -ne "Windows_NT") {
  throw "This script must run on Windows."
}
if ($DeviceProfile -eq "surface") {
  if ([string]::IsNullOrWhiteSpace($InternalMonitorName)) {
    throw "InternalMonitorName is required for the Surface device profile."
  }
  if ($InternalMonitorName -notmatch '^\\\\\.\\DISPLAY\d+$') {
    throw (
      "InternalMonitorName must be a GDI display name such as " +
      "\\.\DISPLAY1."
    )
  }
}

$expectedDestination = [IO.Path]::GetFullPath(
  (Join-Path $env:USERPROFILE ".glzr\zebar\zetshell")
)
$DestinationRoot = [IO.Path]::GetFullPath($DestinationRoot)
if (-not $DestinationRoot.Equals(
  $expectedDestination,
  [StringComparison]::OrdinalIgnoreCase
)) {
  throw "Zebar pack must be installed at: $expectedDestination"
}

if (-not (Test-Path -LiteralPath $ZebarPath -PathType Leaf)) {
  & winget.exe install `
    --id "glzr-io.zebar" `
    --exact `
    --version $RequiredVersion `
    --silent `
    --accept-source-agreements `
    --accept-package-agreements
  if ($LASTEXITCODE -ne 0) {
    throw "WinGet could not install glzr-io.zebar."
  }
}
if (-not (Test-Path -LiteralPath $ZebarPath -PathType Leaf)) {
  throw "Zebar executable not found: $ZebarPath"
}
$versionOutput = (& $ZebarPath --version 2>&1 | Out-String).Trim()
if (
  $LASTEXITCODE -ne 0 -or
  $versionOutput -ne "zebar $RequiredVersion"
) {
  throw (
    "Unexpected Zebar version. Expected $RequiredVersion, got: " +
    $versionOutput
  )
}

$sourcePack = Join-Path $PSScriptRoot "zpack.json"
$sourceDist = Join-Path $PSScriptRoot "dist"
$sourceIndex = Join-Path $sourceDist "index.html"
$sourceProcessHelpers = Join-Path $PSScriptRoot "ZebarProcessHelpers.ps1"
foreach ($sourcePath in @($sourcePack, $sourceIndex, $sourceProcessHelpers)) {
  if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
    throw "Required Zebar file not found: $sourcePath"
  }
}
try {
  $pack = Get-Content -LiteralPath $sourcePack -Raw | ConvertFrom-Json
} catch {
  throw "Cannot parse Zebar widget pack: $sourcePack"
}
$panelNames = @("agents", "system", "controls", "notifications", "today", "media")
$expectedWidgets = @("bar", "surface-bar") + $panelNames
if ($pack.name -ne "zetshell" -or (Compare-Object $expectedWidgets @($pack.widgets.name))) {
  throw "Unexpected Zebar widget pack identity."
}
$widgetName = if ($DeviceProfile -eq "surface") { "surface-bar" } else { "bar" }
$presetName = if ($DeviceProfile -eq "surface") {
  "internal-monitor"
} else {
  "primary-monitor"
}
$selectedWidgets = @($pack.widgets | Where-Object { $_.name -eq $widgetName })
if ($selectedWidgets.Count -ne 1) {
  throw "Zebar widget template not found: $widgetName"
}
$selectedWidget = $selectedWidgets[0]
if ($DeviceProfile -eq "surface") {
  $selectedWidget.presets[0].monitorSelection.match = $InternalMonitorName
}
$panels = foreach ($name in $panelNames) {
  $panel = $pack.widgets | Where-Object name -eq $name
  if ($name -eq "controls" -and $DeviceProfile -ne "surface") {
    $panel.privileges.shellCommands = @($panel.privileges.shellCommands | Where-Object {
      $_.argsRegex -notmatch "Set-Brightness"
    })
  }
  $panel
}
$selectedWidgets = @($selectedWidget) + $panels

# WebView can reuse cached entry pages after a restart. Keep the original
# build intact and give each deployed page a URL derived from its contents.
$entryPages = @{}
$utf8 = [Text.UTF8Encoding]::new($false)
foreach ($widget in $selectedWidgets) {
  $stem = switch ($widget.name) {
    "bar" { "index" }
    "surface-bar" { "surface" }
    default { $widget.name }
  }
  if ($widget.htmlPath -cne "./dist/$stem.html") {
    throw "Unexpected entry page for $($widget.name)."
  }
  $html = [IO.File]::ReadAllText((Join-Path $sourceDist "$stem.html"), $utf8)
  if ($widget.name -eq "surface-bar") {
    if (-not $html.Contains("</head>")) { throw "Invalid Surface entry page." }
    $meta = '<meta name="surface-monitor" content="' + $InternalMonitorName + '">'
    $html = $html.Replace("</head>", "$meta</head>")
  }
  $bytes = $utf8.GetBytes($html)
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $hash = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace("-", "")
  } finally {
    $sha.Dispose()
  }
  $fileName = "$stem-$($hash.Substring(0, 16)).html"
  $entryPages["dist\$fileName"] = @{ Bytes = $bytes; Hash = $hash }
  $widget.htmlPath = "./dist/$fileName"
}
$effectivePack = [ordered]@{
  name = $pack.name
  version = $pack.version
  description = $pack.description
  widgets = $selectedWidgets
}
$effectivePackJson = $effectivePack | ConvertTo-Json -Depth 20
$settingsHelper = Join-Path $PSScriptRoot "ZebarSettings.ps1"
. $settingsHelper
$settingsPath = Join-Path $env:USERPROFILE ".glzr\zebar\settings.json"

function Test-ZebarPackMatches {
  param(
    [Parameter(Mandatory = $true)][string]$SourceRoot,
    [Parameter(Mandatory = $true)][string]$DestinationRoot,
    [Parameter(Mandatory = $true)][string]$ExpectedPackJson,
    [Parameter(Mandatory = $true)][hashtable]$EntryPages
  )

  if (-not (Test-Path -LiteralPath $DestinationRoot -PathType Container)) {
    return $false
  }
  foreach ($requiredPath in @(
    (Join-Path $DestinationRoot "zpack.json"),
    (Join-Path $DestinationRoot "dist")
  )) {
    if (-not (Test-Path -LiteralPath $requiredPath)) {
      return $false
    }
  }
  $packBytes = [IO.File]::ReadAllBytes((Join-Path $DestinationRoot "zpack.json"))
  if (
    $packBytes.Length -ge 3 -and
    $packBytes[0] -eq 0xEF -and
    $packBytes[1] -eq 0xBB -and
    $packBytes[2] -eq 0xBF
  ) {
    return $false
  }
  try {
    $destinationPack = Get-Content `
      -LiteralPath (Join-Path $DestinationRoot "zpack.json") `
      -Raw |
      ConvertFrom-Json |
      ConvertTo-Json -Depth 20
  } catch {
    return $false
  }
  if ($destinationPack -ne $ExpectedPackJson) {
    return $false
  }
  $sourceFiles = @(Get-ChildItem `
    -LiteralPath (Join-Path $SourceRoot "dist") `
    -File `
    -Recurse)
  $destinationFiles = @(Get-ChildItem `
    -LiteralPath (Join-Path $DestinationRoot "dist") `
    -File `
    -Recurse)
  $sourceRelative = @($sourceFiles | ForEach-Object {
    $_.FullName.Substring($SourceRoot.Length).TrimStart('\', '/')
  } | Sort-Object)
  $destinationRelative = @($destinationFiles | ForEach-Object {
    $_.FullName.Substring($DestinationRoot.Length).TrimStart('\', '/')
  } | Sort-Object)
  $expectedRelative = @(($sourceRelative + $EntryPages.Keys) | Sort-Object)
  if (($expectedRelative -join "`n") -ne ($destinationRelative -join "`n")) {
    return $false
  }
  foreach ($relativePath in $expectedRelative) {
    $sourceHash = if ($EntryPages.ContainsKey($relativePath)) {
      $EntryPages[$relativePath].Hash
    } else {
      (Get-FileHash -LiteralPath (Join-Path $SourceRoot $relativePath) -Algorithm SHA256).Hash
    }
    $destinationHash = (Get-FileHash `
      -LiteralPath (Join-Path $DestinationRoot $relativePath) `
      -Algorithm SHA256).Hash
    if ($sourceHash -ne $destinationHash) {
      return $false
    }
  }
  return $true
}

if (Test-ZebarPackMatches `
  -SourceRoot $PSScriptRoot `
  -DestinationRoot $DestinationRoot `
  -ExpectedPackJson $effectivePackJson `
  -EntryPages $entryPages
) {
  if ($DeviceProfile -eq "desktop") {
    Remove-ZebarStarterStartupConfig -SettingsPath $settingsPath | Out-Null
  }
  return [pscustomobject]@{
    Pack = "zetshell"
    Destination = $DestinationRoot
    ZebarPath = $ZebarPath
    DeviceProfile = $DeviceProfile
    WidgetName = $widgetName
    PresetName = $presetName
    Changed = $false
  }
}
. $sourceProcessHelpers

$destinationParent = Split-Path -Parent $DestinationRoot
New-Item -ItemType Directory -Path $destinationParent -Force | Out-Null
$stagingRoot = Join-Path $destinationParent (
  "zetshell.new-" + [guid]::NewGuid().ToString("N")
)
$backupRoot = Join-Path $destinationParent (
  "zetshell.old-" + [guid]::NewGuid().ToString("N")
)
$hadExisting = Test-Path -LiteralPath $DestinationRoot -PathType Container
$previousWidgetName = "bar"
$previousPresetName = "primary-monitor"
if ($hadExisting) {
  try {
    $previousPack = Get-Content `
      -LiteralPath (Join-Path $DestinationRoot "zpack.json") `
      -Raw |
      ConvertFrom-Json
    $previousWidget = @($previousPack.widgets)[0]
    $previousWidgetName = $previousWidget.name
    $previousPresetName = @($previousWidget.presets)[0].name
  } catch {
    # Retain the legacy desktop defaults when the installed pack is unreadable.
  }
}
$zebarWasRunning = @(
  Get-Process -Name "zebar" -ErrorAction SilentlyContinue
).Count -gt 0
if ($zebarWasRunning -and -not $AllowRuntimeStop) {
  throw (
    "Replacing a running Zebar pack requires explicit authorization. " +
    "Rerun with -AllowRuntimeStop only after user approval."
  )
}
$installed = $false
try {
  Get-ZetshellGpuMonitorProcess |
    ForEach-Object {
      Stop-Process -Id $_.ProcessId -Force -ErrorAction Stop
    }
  Get-Process -Name "zebar" -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue
  New-Item -ItemType Directory -Path $stagingRoot | Out-Null
  [IO.File]::WriteAllText(
    (Join-Path $stagingRoot "zpack.json"),
    $effectivePackJson,
    [Text.UTF8Encoding]::new($false)
  )
  Copy-Item -LiteralPath $sourceDist -Destination $stagingRoot -Recurse
  foreach ($relativePath in $entryPages.Keys) {
    [IO.File]::WriteAllBytes(
      (Join-Path $stagingRoot $relativePath),
      $entryPages[$relativePath].Bytes
    )
  }
  if ($hadExisting) {
    Move-Item -LiteralPath $DestinationRoot -Destination $backupRoot
  }
  Move-Item -LiteralPath $stagingRoot -Destination $DestinationRoot
  $installed = $true
} finally {
  if (-not $installed -and $hadExisting -and (
    Test-Path -LiteralPath $backupRoot -PathType Container
  )) {
    Move-Item -LiteralPath $backupRoot -Destination $DestinationRoot
  }
  if (-not $installed -and $zebarWasRunning -and $hadExisting) {
    Start-Process `
      -FilePath $ZebarPath `
      -ArgumentList @(
        "start-widget-preset",
        "--pack", "zetshell",
        "--widget-name", $previousWidgetName,
        "--preset", $previousPresetName
      ) `
      -WindowStyle Hidden |
      Out-Null
  }
  foreach ($temporaryPath in @($stagingRoot, $backupRoot)) {
    if (Test-Path -LiteralPath $temporaryPath) {
      Remove-Item -LiteralPath $temporaryPath -Recurse -Force
    }
  }
}

if ($DeviceProfile -eq "desktop") {
  Remove-ZebarStarterStartupConfig -SettingsPath $settingsPath | Out-Null
}

[pscustomobject]@{
  Pack = "zetshell"
  Destination = $DestinationRoot
  ZebarPath = $ZebarPath
  DeviceProfile = $DeviceProfile
  WidgetName = $widgetName
  PresetName = $presetName
  Changed = $true
}
