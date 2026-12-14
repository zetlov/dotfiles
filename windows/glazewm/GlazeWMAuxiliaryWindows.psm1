Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "GlazeWMWorkspaceHelpers.ps1")

function Get-GlazeAuxiliaryWindows {
  param(
    [Parameter(Mandatory = $true)][string]$GlazeWMPath,
    [scriptblock]$CommandInvoker
  )

  $result = Invoke-GlazeWMIPC -GlazeWMPath $GlazeWMPath `
    -Arguments @("query", "workspaces") -CommandInvoker $CommandInvoker
  if ($result.ExitCode -ne 0) {
    throw "GlazeWM could not query auxiliary windows."
  }
  $response = $result.Output | Out-String | ConvertFrom-Json -ErrorAction Stop
  if (-not $response.success -or $null -eq $response.data.workspaces) {
    throw "GlazeWM returned an invalid auxiliary window response."
  }

  foreach ($workspace in @($response.data.workspaces)) {
    foreach ($window in @(Get-GlazeWindowsInContainer -Container $workspace)) {
      [pscustomobject]@{
        Id = [string]$window.id
        ProcessName = [string]$window.processName
        Title = if ($null -ne $window.PSObject.Properties["title"]) {
          [string]$window.title
        } else { "" }
        WorkspaceName = [string]$workspace.name
        Handle = if ($null -ne $window.PSObject.Properties["handle"]) {
          [long]$window.handle
        } else { 0L }
        HasFocus = $null -ne $window.PSObject.Properties["hasFocus"] -and
          [bool]$window.hasFocus
      }
    }
  }
}

function Invoke-GlazeAuxiliaryWindow {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$GlazeWMPath,
    [Parameter(Mandatory = $true)][string]$ProcessName,
    [Parameter(Mandatory = $true)][string]$WorkspaceName,
    [Parameter(Mandatory = $true)][scriptblock]$LaunchAction,
    [string]$ExpectedTitlePrefix = "",
    [ValidateRange(1, 120)][int]$WaitSeconds = 30,
    [scriptblock]$CommandInvoker
  )

  $before = @(Get-GlazeAuxiliaryWindows -GlazeWMPath $GlazeWMPath `
    -CommandInvoker $CommandInvoker)
  $processWindows = @($before | Where-Object ProcessName -eq $ProcessName)
  if (@($processWindows | Where-Object {
    $_.WorkspaceName -eq $WorkspaceName -and
      ([string]::IsNullOrEmpty($ExpectedTitlePrefix) -or
        $_.Title.StartsWith($ExpectedTitlePrefix, [StringComparison]::Ordinal))
  }).Count -gt 0 -and
      $processWindows.Count -gt 1) {
    return
  }
  if ($processWindows.Count -eq 0) {
    throw "$ProcessName has no primary window."
  }

  $existingIds = @{}
  foreach ($window in $before) { $existingIds[$window.Id] = $true }
  & $LaunchAction $processWindows[0]

  $deadline = (Get-Date).AddSeconds($WaitSeconds)
  do {
    $windows = @(Get-GlazeAuxiliaryWindows -GlazeWMPath $GlazeWMPath `
      -CommandInvoker $CommandInvoker)
    $created = @($windows | Where-Object {
      $_.ProcessName -eq $ProcessName -and
        -not $existingIds.ContainsKey($_.Id) -and
        ([string]::IsNullOrEmpty($ExpectedTitlePrefix) -or
          $_.Title.StartsWith($ExpectedTitlePrefix, [StringComparison]::Ordinal))
    })
    if ($created.Count -gt 1) {
      throw "$ProcessName created multiple auxiliary windows."
    }
    if ($created.Count -eq 1) { break }
    Start-Sleep -Milliseconds 250
  } while ((Get-Date) -lt $deadline)
  if ($created.Count -ne 1) {
    throw "$ProcessName did not create an auxiliary window."
  }

  $windowId = $created[0].Id
  if ($created[0].WorkspaceName -ne $WorkspaceName) {
    $result = Invoke-GlazeWMIPC -GlazeWMPath $GlazeWMPath `
      -Arguments @("command", "--id", $windowId, "move", "--workspace", $WorkspaceName) `
      -CommandInvoker $CommandInvoker
    if ($result.ExitCode -ne 0) {
      throw "GlazeWM could not move the $ProcessName auxiliary window."
    }
  }

  do {
    $windows = @(Get-GlazeAuxiliaryWindows -GlazeWMPath $GlazeWMPath `
      -CommandInvoker $CommandInvoker)
    if (@($windows | Where-Object {
      $_.Id -eq $windowId -and $_.WorkspaceName -eq $WorkspaceName
    }).Count -eq 1) { return }
    Start-Sleep -Milliseconds 250
  } while ((Get-Date) -lt $deadline)
  throw "$ProcessName auxiliary window did not reach $WorkspaceName."
}

function Invoke-GlazeTodoistHomeShortcut {
  param(
    [Parameter(Mandatory = $true)][string]$GlazeWMPath,
    [Parameter(Mandatory = $true)][object]$Window
  )

  if ($Window.Handle -le 0) {
    throw "Todoist has no usable main window handle."
  }
  $result = Invoke-GlazeWMIPC -GlazeWMPath $GlazeWMPath `
    -Arguments @("command", "focus", "--container-id", $Window.Id)
  if ($result.ExitCode -ne 0) {
    throw "GlazeWM could not focus Todoist."
  }

  if (-not ("Dotfiles.GlazeForeground" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Dotfiles {
  public static class GlazeForeground {
    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();
  }
}
'@
  }
  $deadline = (Get-Date).AddSeconds(5)
  while (
    [Dotfiles.GlazeForeground]::GetForegroundWindow().ToInt64() -ne
      [long]$Window.Handle -and (Get-Date) -lt $deadline
  ) {
    Start-Sleep -Milliseconds 100
  }
  if ([Dotfiles.GlazeForeground]::GetForegroundWindow().ToInt64() -ne
      [long]$Window.Handle) {
    throw "Todoist did not become the foreground window."
  }

  # Todoist's documented Windows shortcut opens a new Home view window.
  $shell = New-Object -ComObject WScript.Shell
  $shell.SendKeys("^%+n")
}

Export-ModuleMember -Function @(
  "Get-GlazeAuxiliaryWindows",
  "Invoke-GlazeAuxiliaryWindow",
  "Invoke-GlazeTodoistHomeShortcut"
)
