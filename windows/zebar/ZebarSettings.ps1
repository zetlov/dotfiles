function Remove-ZebarStarterStartupConfig {
  [CmdletBinding()]
  param([Parameter(Mandatory = $true)][string]$SettingsPath)

  if (-not (Test-Path -LiteralPath $SettingsPath -PathType Leaf)) {
    return [pscustomobject]@{ Changed = $false; BackupPath = "" }
  }
  try {
    $settings = Get-Content -LiteralPath $SettingsPath -Raw |
      ConvertFrom-Json -ErrorAction Stop
  } catch {
    throw "Cannot parse Zebar settings: $SettingsPath"
  }
  if ($settings.PSObject.Properties.Name -notcontains "startupConfigs") {
    return [pscustomobject]@{ Changed = $false; BackupPath = "" }
  }
  if ($settings.startupConfigs -isnot [array]) {
    throw "Zebar startupConfigs must be an array."
  }

  $current = @($settings.startupConfigs)
  $retained = @($current | Where-Object {
    -not (
      $_.pack -eq "glzr-io.starter" -and
      $_.widget -eq "with-glazewm" -and
      $_.preset -eq "default"
    )
  })
  if ($retained.Count -eq $current.Count) {
    return [pscustomobject]@{ Changed = $false; BackupPath = "" }
  }

  $settings.startupConfigs = $retained
  $suffix = [guid]::NewGuid().ToString("N")
  $temporaryPath = "$SettingsPath.new-$suffix"
  $backupPath = "$SettingsPath.backup-$suffix"
  try {
    [IO.File]::WriteAllText(
      $temporaryPath,
      ($settings | ConvertTo-Json -Depth 20),
      [Text.UTF8Encoding]::new($false)
    )
    [IO.File]::Replace($temporaryPath, $SettingsPath, $backupPath)
  } finally {
    if (Test-Path -LiteralPath $temporaryPath) {
      Remove-Item -LiteralPath $temporaryPath -Force
    }
  }
  return [pscustomobject]@{ Changed = $true; BackupPath = $backupPath }
}
