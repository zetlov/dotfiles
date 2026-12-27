Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-OptionalAppProperty {
  param([object]$Application, [string]$Name)

  $property = $Application.PSObject.Properties[$Name]
  if ($null -ne $property) {
    return $property.Value
  }
}

function Test-GlazeStartupEntryEnabled {
  param([object]$Entry)

  $property = $Entry.PSObject.Properties["enabled"]
  if ($null -eq $property) {
    return $true
  }
  if ($property.Value -isnot [bool]) {
    throw "The enabled setting for '$($Entry.name)' must be a boolean."
  }
  return $property.Value
}

function Assert-GlazeStartupApplication {
  param([object]$Application)

  $name = [string](Get-OptionalAppProperty $Application "name")
  $processName = [string](Get-OptionalAppProperty $Application "processName")
  $launchType = [string](Get-OptionalAppProperty $Application "launchType")
  if ([string]::IsNullOrWhiteSpace($launchType)) {
    $launchType = "start-app"
  }
  if ([string]::IsNullOrWhiteSpace($name)) {
    throw "A startup application must have a name."
  }
  if ($processName -notmatch '^[\p{L}\p{N}._ -]+$' -or [string]::IsNullOrWhiteSpace($processName)) {
    throw "Invalid process name for '$name'. Enter the process name without .exe."
  }
  switch ($launchType) {
    "executable" {
      $paths = @(Get-OptionalAppProperty $Application "pathCandidates")
      if ($paths.Count -eq 0 -or @($paths | Where-Object {
        $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_)
      }).Count -gt 0) {
        throw "No executable configured for '$name'."
      }
    }
    "start-app" {
      $startName = [string](Get-OptionalAppProperty $Application "startAppName")
      $startId = [string](Get-OptionalAppProperty $Application "startAppId")
      if ([string]::IsNullOrWhiteSpace($startName) -and [string]::IsNullOrWhiteSpace($startId)) {
        throw "No Start menu entry configured for '$name'."
      }
      if ($startId -match '[\x00-\x1f"]') {
        throw "Invalid Start menu application ID for '$name'."
      }
    }
    default { throw "Unsupported launch type for '$name': $launchType" }
  }
  if ($Application.PSObject.Properties["startupWorkspace"]) {
    $workspace = [string]$Application.startupWorkspace
    if (
      [string]::IsNullOrWhiteSpace($workspace) -or
      $workspace -notmatch '^[\p{L}\p{N}._ -]+$'
    ) {
      throw "Invalid startup workspace for '$name'."
    }
  }
}

function Assert-GlazeAuxiliaryWindow {
  param([object]$Entry)

  if ([string]$Entry.workspace -notmatch '^[\p{L}\p{N}._ -]+$') {
    throw "Invalid workspace for '$($Entry.name)'."
  }
  switch ($Entry.kind) {
    "obsidian-daily" {
      if (
        $Entry.processName -ne "Obsidian" -or
        [string]::IsNullOrWhiteSpace([string]$Entry.vault)
      ) {
        throw "The Obsidian daily window needs an Obsidian process and vault."
      }
    }
    "todoist-home" {
      if ($Entry.processName -ne "Todoist") {
        throw "The Todoist Home window needs a Todoist process."
      }
    }
    default { throw "Unsupported auxiliary window kind: $($Entry.kind)" }
  }
}

function Get-GlazeStartupPlan {
  [CmdletBinding()]
  param([Parameter(Mandatory = $true)][object]$Config)

  $ranges = @{
    managerWaitSeconds = @(1, 300)
    launchIntervalMilliseconds = @(0, 10000)
    workspacePlacementWaitSeconds = @(1, 300)
    workspaceGridWaitSeconds = @(1, 300)
  }
  foreach ($name in $ranges.Keys) {
    $value = Get-OptionalAppProperty $Config $name
    $minimum, $maximum = $ranges[$name]
    $number = 0
    if (
      -not [int]::TryParse([string]$value, [ref]$number) -or
      $number -lt $minimum -or $number -gt $maximum
    ) {
      throw "$name must be an integer between $minimum and $maximum."
    }
  }
  foreach ($name in @("applications", "auxiliaryWindows", "workspaceGrids")) {
    $property = $Config.PSObject.Properties[$name]
    if ($null -eq $property -or $property.Value -isnot [array]) {
      throw "$name must be an array."
    }
  }
  $seen = @{}
  $applications = @(foreach ($app in $Config.applications) {
    Assert-GlazeStartupApplication $app
    $pattern = [string](Get-OptionalAppProperty $app "processCommandLinePattern")
    if ($pattern) {
      try { [void][regex]::new($pattern) } catch {
        throw "Invalid process match for '$($app.name)'."
      }
    }
    $key = "$($app.processName)|$pattern"
    if ($seen.ContainsKey($key)) {
      throw "Duplicate startup application process match for '$($app.name)'."
    }
    $seen[$key] = $true
    if (Test-GlazeStartupEntryEnabled $app) {
      $app
    }
  })

  $activeProcesses = @($applications | ForEach-Object processName)
  $auxiliaryWindows = @(foreach ($entry in $Config.auxiliaryWindows) {
    Assert-GlazeAuxiliaryWindow $entry
    if ((Test-GlazeStartupEntryEnabled $entry) -and $entry.processName -in $activeProcesses) {
      $entry
    }
  })
  $disabledProcesses = @($Config.applications | ForEach-Object processName |
    Where-Object { $_ -notin $activeProcesses })
  $grids = @(foreach ($grid in $Config.workspaceGrids) {
    if (
      [string]::IsNullOrWhiteSpace([string]$grid.workspaceName) -or
      @($grid.processNames).Count -ne 4
    ) {
      throw "A workspace grid needs a workspace and exactly four processes."
    }
    if ($applications.Count -gt 0 -and @($grid.processNames |
        Where-Object { $_ -in $disabledProcesses }).Count -eq 0) {
      $grid
    }
  })
  [pscustomobject]@{
    Applications = $applications
    AuxiliaryWindows = $auxiliaryWindows
    WorkspaceGrids = $grids
  }
}

function Resolve-GlazeStartupConfigPath {
  param([string]$DefaultPath)

  $localPath = [IO.Path]::ChangeExtension($DefaultPath, ".local.json")
  if (Test-Path -LiteralPath $localPath) {
    return $localPath
  }
  return $DefaultPath
}

function Read-GlazeStartupConfig {
  param([string]$Path)

  try {
    Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
  } catch {
    throw "Cannot read startup settings at '$Path': $($_.Exception.Message)"
  }
}

function Save-GlazeStartupConfig {
  param([object]$Config, [string]$Path)

  Get-GlazeStartupPlan -Config $Config | Out-Null
  $temporaryPath = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
  try {
    $json = ConvertTo-Json -InputObject $Config -Depth 20
    [IO.File]::WriteAllText($temporaryPath, $json, [Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($Path)) {
      [IO.File]::Replace($temporaryPath, $Path, "$Path.bak")
    } else {
      [IO.File]::Move($temporaryPath, $Path)
    }
  } finally {
    if ([IO.File]::Exists($temporaryPath)) {
      [IO.File]::Delete($temporaryPath)
    }
  }
}

Export-ModuleMember -Function @(
  "Get-OptionalAppProperty",
  "Test-GlazeStartupEntryEnabled",
  "Get-GlazeStartupPlan",
  "Resolve-GlazeStartupConfigPath",
  "Read-GlazeStartupConfig",
  "Save-GlazeStartupConfig"
)
