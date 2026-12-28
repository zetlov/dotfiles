Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-GlazeContainerBounds {
  [CmdletBinding()]
  param([Parameter(Mandatory = $true)][object]$Container)

  $source = if (
    $Container.PSObject.Properties.Name -contains "rect" -and
    $null -ne $Container.rect
  ) {
    $Container.rect
  } else {
    $Container
  }
  foreach ($name in @("x", "y", "width", "height")) {
    if ($source.PSObject.Properties.Name -notcontains $name) {
      throw "GlazeWM monitor is missing its $name coordinate."
    }
  }
  return [pscustomobject]@{
    X = [int]$source.x
    Y = [int]$source.y
    Width = [int]$source.width
    Height = [int]$source.height
  }
}

function Get-GlazeWorkspacesInContainer {
  [CmdletBinding()]
  param([Parameter(Mandatory = $true)][object]$Container)

  if (
    $Container.PSObject.Properties.Name -contains "type" -and
    [string]$Container.type -eq "workspace"
  ) {
    $Container
    return
  }
  if ($Container.PSObject.Properties.Name -notcontains "children") {
    return
  }
  foreach ($child in @($Container.children)) {
    if ($null -ne $child) {
      Get-GlazeWorkspacesInContainer -Container $child
    }
  }
}

function Test-GlazeBoundsEqual {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][object]$First,
    [Parameter(Mandatory = $true)][object]$Second
  )

  return (
    [int]$First.X -eq [int]$Second.X -and
    [int]$First.Y -eq [int]$Second.Y -and
    [int]$First.Width -eq [int]$Second.Width -and
    [int]$First.Height -eq [int]$Second.Height
  )
}

function Get-GlazeWorkspaceTargetIndexes {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][object[]]$Monitors,
    [Parameter(Mandatory = $true)][object]$PrimaryBounds
  )

  $ordered = @($Monitors | Sort-Object `
    @{ Expression = { (Get-GlazeContainerBounds $_).X } }, `
    @{ Expression = { (Get-GlazeContainerBounds $_).Y } })
  $primaryDeviceName = if (
    $PrimaryBounds.PSObject.Properties.Name -contains "DeviceName"
  ) {
    [string]$PrimaryBounds.DeviceName
  } else {
    ""
  }
  $matchByDeviceName = (
    -not [string]::IsNullOrWhiteSpace($primaryDeviceName) -and
    @($ordered | Where-Object {
      $_.PSObject.Properties.Name -notcontains "deviceName" -or
      [string]::IsNullOrWhiteSpace([string]$_.deviceName)
    }).Count -eq 0
  )
  $primaryIndexes = @(
    for ($index = 0; $index -lt $ordered.Count; $index++) {
      $isPrimary = if ($matchByDeviceName) {
        ([string]$ordered[$index].deviceName).Equals(
          $primaryDeviceName,
          [StringComparison]::OrdinalIgnoreCase
        )
      } else {
        Test-GlazeBoundsEqual `
          -First (Get-GlazeContainerBounds $ordered[$index]) `
          -Second $PrimaryBounds
      }
      if ($isPrimary) {
        $index
      }
    }
  )
  if ($primaryIndexes.Count -ne 1) {
    throw "Windows primary monitor could not be matched to exactly one GlazeWM monitor."
  }

  $primaryIndex = $primaryIndexes[0]
  $leftIndexes = @(
    0..($ordered.Count - 1) | Where-Object {
      (Get-GlazeContainerBounds $ordered[$_]).X -lt $PrimaryBounds.X
    }
  )
  $rightIndexes = @(
    0..($ordered.Count - 1) | Where-Object {
      (Get-GlazeContainerBounds $ordered[$_]).X -gt $PrimaryBounds.X
    } | Sort-Object @{ Expression = { (Get-GlazeContainerBounds $ordered[$_]).Y } }
  )
  return [pscustomobject]@{
    Primary = $primaryIndex
    Left = if ($leftIndexes.Count) { $leftIndexes[0] } else { $primaryIndex }
    RightTop = if ($rightIndexes.Count) { $rightIndexes[0] } else { $primaryIndex }
    RightBottom = if ($rightIndexes.Count -gt 1) {
      $rightIndexes[-1]
    } else {
      $primaryIndex
    }
  }
}

function Get-GlazeWorkspaceMonitorMovePlan {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [object[]]$Monitors,

    [Parameter(Mandatory = $true)]
    [object]$PrimaryBounds
  )

  $ordered = @($Monitors | Sort-Object `
    @{ Expression = { (Get-GlazeContainerBounds $_).X } }, `
    @{ Expression = { (Get-GlazeContainerBounds $_).Y } })
  $targets = Get-GlazeWorkspaceTargetIndexes `
    -Monitors $ordered -PrimaryBounds $PrimaryBounds
  for ($monitorIndex = 0; $monitorIndex -lt $ordered.Count; $monitorIndex++) {
    foreach ($workspace in @(Get-GlazeWorkspacesInContainer $ordered[$monitorIndex])) {
      if (
        $workspace.PSObject.Properties.Name -notcontains "id" -or
        $workspace.PSObject.Properties.Name -notcontains "name"
      ) {
        throw "GlazeWM returned a workspace without an id or name."
      }
      $name = [string]$workspace.name
      $targetIndex = switch -Regex ($name) {
        '^(?:[1-9]|1[0-2])$' { $targets.Primary; break }
        '^left$' { $targets.Left; break }
        '^right-top$' { $targets.RightTop; break }
        '^right-bottom$' { $targets.RightBottom; break }
        default { $null }
      }
      if ($null -eq $targetIndex -or $targetIndex -eq $monitorIndex) {
        continue
      }
      $increment = if ($targetIndex -lt $monitorIndex) { -1 } else { 1 }
      for (
        $stepIndex = $monitorIndex;
        $stepIndex -ne $targetIndex;
        $stepIndex += $increment
      ) {
        $from = Get-GlazeContainerBounds $ordered[$stepIndex]
        $to = Get-GlazeContainerBounds $ordered[$stepIndex + $increment]
        $direction = if ($from.X -eq $to.X) {
          if ($to.Y -lt $from.Y) { "up" } else { "down" }
        } elseif ($to.X -lt $from.X) {
          "left"
        } else {
          "right"
        }
        [pscustomobject]@{
          WorkspaceId = [string]$workspace.id
          WorkspaceName = $name
          Direction = $direction
        }
      }
    }
  }
}

function Get-GlazeWorkspaceBindingPlan {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][object[]]$TargetDisplays,
    [Parameter(Mandatory = $true)][object[]]$Monitors
  )

  $ordered = @($Monitors | Sort-Object `
    @{ Expression = { (Get-GlazeContainerBounds $_).X } }, `
    @{ Expression = { (Get-GlazeContainerBounds $_).Y } })
  $indicesByRole = @{}
  foreach ($target in $TargetDisplays) {
    $matches = @(for ($index = 0; $index -lt $ordered.Count; $index++) {
      $bounds = Get-GlazeContainerBounds $ordered[$index]
      if ($bounds.X -eq $target.X -and $bounds.Y -eq $target.Y) {
        $index
      }
    })
    if ($matches.Count -ne 1) {
      throw "GlazeWM could not identify exactly one active display for $($target.Role)."
    }
    $indicesByRole[$target.Role] = $matches[0]
  }
  $primary = @($TargetDisplays | Where-Object Primary)
  if ($primary.Count -ne 1) {
    throw "The monitor profile must have exactly one primary display."
  }
  $primaryIndex = $indicesByRole[$primary[0].Role]
  $namedIndices = @{
    left = $indicesByRole["left"]
    "right-top" = $indicesByRole["right-top"]
    "right-bottom" = $indicesByRole["right-bottom"]
  }
  if ($indicesByRole.ContainsKey("right")) {
    $namedIndices["right-top"] = $indicesByRole["right"]
  }

  foreach ($name in @((1..12 | ForEach-Object { [string]$_ }) +
    @("left", "right-top", "right-bottom"))) {
    $index = $namedIndices[$name]
    if ($null -eq $index) {
      $index = $primaryIndex
    }
    [pscustomobject]@{ WorkspaceName = $name; MonitorIndex = $index }
  }
}

function Get-GlazeMonitors {
  [CmdletBinding()]
  param([Parameter(Mandatory = $true)][string]$GlazeWMPath)

  $raw = (& $GlazeWMPath query monitors 2>&1 | Out-String).Trim()
  if ($LASTEXITCODE -ne 0) {
    throw "GlazeWM monitor query failed: $raw"
  }
  try {
    $response = $raw | ConvertFrom-Json -ErrorAction Stop
  } catch {
    throw "GlazeWM monitor query returned invalid JSON."
  }
  if (
    $response.PSObject.Properties.Name -contains "success" -and
    -not [bool]$response.success
  ) {
    throw "GlazeWM rejected the monitor query."
  }
  $monitors = if (
    $response.PSObject.Properties.Name -contains "data" -and
    $null -ne $response.data -and
    $response.data.PSObject.Properties.Name -contains "monitors"
  ) {
    @($response.data.monitors)
  } elseif ($response.PSObject.Properties.Name -contains "monitors") {
    @($response.monitors)
  } else {
    @($response)
  }
  if (@($monitors).Count -lt 1) {
    throw "GlazeWM returned no active monitors."
  }
  return $monitors
}

function Initialize-GlazeScreenInterop {
  if ($null -ne ("GlazeMonitorScreenInterop.NativeMethods" -as [type])) {
    return
  }
  Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace GlazeMonitorScreenInterop {
  [StructLayout(LayoutKind.Sequential)]
  public struct Rect {
    public int Left, Top, Right, Bottom;
  }

  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct MonitorInfo {
    public uint Size;
    public Rect Monitor;
    public Rect Work;
    public uint Flags;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
    public string DeviceName;
  }

  public sealed class ScreenBounds {
    public string DeviceName { get; set; }
    public int X { get; set; }
    public int Y { get; set; }
    public int Width { get; set; }
    public int Height { get; set; }
    public bool Primary { get; set; }
  }

  public static class NativeMethods {
    private delegate bool MonitorCallback(
      IntPtr monitor, IntPtr context, ref Rect bounds, IntPtr data);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool EnumDisplayMonitors(
      IntPtr context, IntPtr clip, MonitorCallback callback, IntPtr data);

    [DllImport("user32.dll", EntryPoint = "GetMonitorInfoW",
      CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool GetMonitorInfo(
      IntPtr monitor, ref MonitorInfo info);

    public static ScreenBounds[] GetCurrentScreens() {
      var screens = new List<ScreenBounds>();
      int error = 0;
      MonitorCallback callback = delegate(
        IntPtr monitor, IntPtr context, ref Rect bounds, IntPtr data) {
        var info = new MonitorInfo();
        info.Size = (uint)Marshal.SizeOf(typeof(MonitorInfo));
        if (!GetMonitorInfo(monitor, ref info)) {
          error = Marshal.GetLastWin32Error();
          return false;
        }
        screens.Add(new ScreenBounds {
          DeviceName = info.DeviceName,
          X = info.Monitor.Left,
          Y = info.Monitor.Top,
          Width = info.Monitor.Right - info.Monitor.Left,
          Height = info.Monitor.Bottom - info.Monitor.Top,
          Primary = (info.Flags & 1) != 0
        });
        return true;
      };
      if (!EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, callback, IntPtr.Zero)) {
        throw new Win32Exception(error != 0 ? error : Marshal.GetLastWin32Error());
      }
      if (screens.Count == 0) {
        throw new InvalidOperationException("Windows reported no active displays.");
      }
      return screens.ToArray();
    }
  }
}
'@
}

function Get-GlazeWindowsScreens {
  # Screen.AllScreens caches the topology in the profile-switching process.
  Initialize-GlazeScreenInterop
  return @([GlazeMonitorScreenInterop.NativeMethods]::GetCurrentScreens())
}

function Get-WindowsPrimaryBounds {
  $screens = @(Get-GlazeWindowsScreens | Where-Object Primary)
  if ($screens.Count -ne 1) {
    throw "Windows did not report exactly one primary monitor."
  }
  $screen = $screens[0]
  return [pscustomobject]@{
    DeviceName = $screen.DeviceName
    X = $screen.X
    Y = $screen.Y
    Width = $screen.Width
    Height = $screen.Height
  }
}

function Get-WindowsScreenBounds {
  return @(
    Get-GlazeWindowsScreens | ForEach-Object {
      [pscustomobject]@{
        DeviceName = $_.DeviceName
        X = $_.X
        Y = $_.Y
        Width = $_.Width
        Height = $_.Height
      }
    }
  )
}

function Test-GlazeMonitorTopologyMatchesWindows {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][object[]]$Monitors,
    [Parameter(Mandatory = $true)][object[]]$WindowsBounds
  )

  if ($Monitors.Count -ne $WindowsBounds.Count) {
    return $false
  }
  $matchByDeviceName = (
    @($WindowsBounds | Where-Object {
      $_.PSObject.Properties.Name -notcontains "DeviceName" -or
      [string]::IsNullOrWhiteSpace([string]$_.DeviceName)
    }).Count -eq 0 -and
    @($Monitors | Where-Object {
      $_.PSObject.Properties.Name -notcontains "deviceName" -or
      [string]::IsNullOrWhiteSpace([string]$_.deviceName)
    }).Count -eq 0
  )
  $unmatched = [Collections.Generic.List[object]]::new()
  foreach ($bounds in $WindowsBounds) {
    $unmatched.Add($bounds)
  }
  foreach ($monitor in $Monitors) {
    $match = if ($matchByDeviceName) {
      $unmatched | Where-Object {
        ([string]$_.DeviceName).Equals(
          [string]$monitor.deviceName,
          [StringComparison]::OrdinalIgnoreCase
        )
      } | Select-Object -First 1
    } else {
      $glazeBounds = Get-GlazeContainerBounds -Container $monitor
      $unmatched | Where-Object {
        Test-GlazeBoundsEqual -First $glazeBounds -Second $_
      } | Select-Object -First 1
    }
    if ($null -eq $match) {
      return $false
    }
    [void]$unmatched.Remove($match)
  }
  return $unmatched.Count -eq 0
}

function Wait-GlazeMonitorTopology {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$GlazeWMPath,
    [ValidateRange(1, 180)][int]$TimeoutSeconds = 30
  )

  $windowsBounds = @(Get-WindowsScreenBounds)
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  $reloadAttempted = $false
  do {
    $monitors = @(Get-GlazeMonitors -GlazeWMPath $GlazeWMPath)
    if (Test-GlazeMonitorTopologyMatchesWindows `
      -Monitors $monitors `
      -WindowsBounds $windowsBounds
    ) {
      return $monitors
    }
    if (-not $reloadAttempted) {
      Invoke-GlazeCliCommand `
        -GlazeWMPath $GlazeWMPath `
        -Arguments @("command", "wm-reload-config") |
        Out-Null
      $reloadAttempted = $true
    }
    Start-Sleep -Milliseconds 250
  } while ((Get-Date) -lt $deadline)
  throw "GlazeWM did not observe the current Windows monitor topology."
}

function Get-GlazeFocusedWorkspaceName {
  [CmdletBinding()]
  param([Parameter(Mandatory = $true)][object[]]$Monitors)

  $focused = @(
    foreach ($monitor in $Monitors) {
      Get-GlazeWorkspacesInContainer -Container $monitor |
        Where-Object {
          $_.PSObject.Properties.Name -contains "hasFocus" -and
          [bool]$_.hasFocus
        }
    }
  )
  if ($focused.Count -ne 1) {
    throw "GlazeWM did not report exactly one focused workspace."
  }
  return [string]$focused[0].name
}

function Invoke-GlazeCliCommand {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$GlazeWMPath,
    [Parameter(Mandatory = $true)][string[]]$Arguments
  )

  $raw = (& $GlazeWMPath @Arguments 2>&1 | Out-String).Trim()
  if ($LASTEXITCODE -ne 0) {
    throw "GlazeWM command failed: $raw"
  }
  try {
    $response = $raw | ConvertFrom-Json -ErrorAction Stop
  } catch {
    throw "GlazeWM command returned invalid JSON."
  }
  if (
    $response.PSObject.Properties.Name -notcontains "success" -or
    -not [bool]$response.success
  ) {
    $message = if ($response.PSObject.Properties.Name -contains "error") {
      [string]$response.error
    } else {
      "unknown error"
    }
    throw "GlazeWM rejected the command: $message"
  }
  return $response
}

function Set-GlazeWorkspaceBindingsForProfile {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$GlazeWMPath,
    [Parameter(Mandatory = $true)][object[]]$TargetDisplays,
    [object[]]$Monitors = @()
  )

  $currentMonitors = if (@($Monitors).Count -gt 0) {
    @($Monitors)
  } else {
    @(Get-GlazeMonitors -GlazeWMPath $GlazeWMPath)
  }
  $plan = @(Get-GlazeWorkspaceBindingPlan `
    -TargetDisplays $TargetDisplays `
    -Monitors $currentMonitors)
  foreach ($binding in $plan) {
    Invoke-GlazeCliCommand -GlazeWMPath $GlazeWMPath -Arguments @(
      "command",
      "update-workspace-config",
      "--workspace", $binding.WorkspaceName,
      "--bind-to-monitor", [string]$binding.MonitorIndex
    ) | Out-Null
  }
  return $plan
}

function Set-GlazeWorkspaceBindingsForCurrentTopology {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$GlazeWMPath,
    [Parameter(Mandatory = $true)][object[]]$Monitors
  )

  $targets = Get-GlazeWorkspaceTargetIndexes `
    -Monitors $Monitors -PrimaryBounds (Get-WindowsPrimaryBounds)
  $plan = @(
    foreach ($name in @((1..12 | ForEach-Object { [string]$_ }) +
      @("left", "right-top", "right-bottom"))) {
      $targetIndex = switch ($name) {
        "left" { $targets.Left; break }
        "right-top" { $targets.RightTop; break }
        "right-bottom" { $targets.RightBottom; break }
        default { $targets.Primary }
      }
      [pscustomobject]@{
        WorkspaceName = $name
        MonitorIndex = $targetIndex
      }
    }
  )
  foreach ($binding in $plan) {
    Invoke-GlazeCliCommand -GlazeWMPath $GlazeWMPath -Arguments @(
      "command", "update-workspace-config",
      "--workspace", $binding.WorkspaceName,
      "--bind-to-monitor", [string]$binding.MonitorIndex
    ) | Out-Null
  }
  return $plan
}

function Ensure-GlazeManagedWorkspaces {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$GlazeWMPath,
    [Parameter(Mandatory = $true)][object[]]$Monitors
  )

  $current = @($Monitors)
  $managedNames = @(
    (1..12 | ForEach-Object { [string]$_ }) +
    @("left", "right-top", "right-bottom")
  )
  foreach ($name in $managedNames) {
    $exists = @(
      foreach ($monitor in $current) {
        Get-GlazeWorkspacesInContainer -Container $monitor |
          Where-Object { [string]$_.name -eq $name }
      }
    ).Count -eq 1
    if (-not $exists) {
      Invoke-GlazeCliCommand -GlazeWMPath $GlazeWMPath -Arguments @(
        "command", "focus", "--workspace", $name
      ) | Out-Null
      $current = @(Get-GlazeMonitors -GlazeWMPath $GlazeWMPath)
    }
  }
  return $current
}

function Invoke-GlazeWorkspaceMonitorSyncCore {
  [CmdletBinding()]
  param([Parameter(Mandatory = $true)][string]$GlazeWMPath)

  $primaryBounds = Get-WindowsPrimaryBounds
  $monitors = @(Wait-GlazeMonitorTopology `
    -GlazeWMPath $GlazeWMPath `
    -TimeoutSeconds 180)
  $focusedWorkspaceName = Get-GlazeFocusedWorkspaceName -Monitors $monitors
  $monitors = @(Ensure-GlazeManagedWorkspaces `
    -GlazeWMPath $GlazeWMPath `
    -Monitors $monitors)
  Set-GlazeWorkspaceBindingsForCurrentTopology `
    -GlazeWMPath $GlazeWMPath `
    -Monitors $monitors |
    Out-Null
  $monitors = @(Get-GlazeMonitors -GlazeWMPath $GlazeWMPath)
  $plan = @()
  try {
    $plan = @(Get-GlazeWorkspaceMonitorMovePlan `
      -Monitors $monitors `
      -PrimaryBounds $primaryBounds |
        Select-Object *, @{
          Name = "AuxiliaryFirst"
          Expression = {
            if ($_.WorkspaceName -in @("left", "right-top", "right-bottom")) {
              0
            } else {
              1
            }
          }
        } |
        Sort-Object AuxiliaryFirst, WorkspaceName)
    foreach ($move in $plan) {
      Invoke-GlazeCliCommand -GlazeWMPath $GlazeWMPath -Arguments @(
        "command", "focus", "--workspace", $move.WorkspaceName
      ) | Out-Null
      Invoke-GlazeCliCommand -GlazeWMPath $GlazeWMPath -Arguments @(
        "command", "move-workspace", "--direction", $move.Direction
      ) | Out-Null
    }
  } finally {
    Invoke-GlazeCliCommand -GlazeWMPath $GlazeWMPath -Arguments @(
      "command", "focus", "--workspace", $focusedWorkspaceName
    ) | Out-Null
  }

  $remaining = @(Get-GlazeWorkspaceMonitorMovePlan `
    -Monitors (Get-GlazeMonitors -GlazeWMPath $GlazeWMPath) `
    -PrimaryBounds $primaryBounds)
  if ($remaining.Count -ne 0) {
    throw "GlazeWM workspace monitor synchronization did not converge."
  }
  return $plan
}

function Invoke-GlazeWorkspaceMonitorSync {
  [CmdletBinding()]
  param([Parameter(Mandatory = $true)][string]$GlazeWMPath)

  $syncMutex = New-Object System.Threading.Mutex `
    -ArgumentList $false, "Local\DotfilesGlazeWorkspaceSync"
  $mutexAcquired = $false
  try {
    try {
      $mutexAcquired = $syncMutex.WaitOne([TimeSpan]::FromSeconds(240))
    } catch [Threading.AbandonedMutexException] {
      $mutexAcquired = $true
    }
    if (-not $mutexAcquired) {
      throw "Another GlazeWM workspace synchronization is still running."
    }
    return Invoke-GlazeWorkspaceMonitorSyncCore -GlazeWMPath $GlazeWMPath
  } finally {
    if ($mutexAcquired) {
      $syncMutex.ReleaseMutex()
    }
    $syncMutex.Dispose()
  }
}

function Get-ZebarListener {
  $listener = Get-NetTCPConnection `
    -State Listen `
    -LocalPort 6124 `
    -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if ($null -ne $listener) {
    return $listener
  }

  $netstatPath = Join-Path $env:SystemRoot "System32\netstat.exe"
  if (-not (Test-Path -LiteralPath $netstatPath -PathType Leaf)) {
    return $null
  }
  foreach ($line in @(& $netstatPath -ano -p tcp 2>$null)) {
    if ($line -match '^\s*TCP\s+\S+:6124\s+\S+\s+LISTENING\s+(\d+)\s*$') {
      return [pscustomobject]@{ OwningProcess = [int]$Matches[1] }
    }
  }
  return $null
}

function Initialize-ZebarAppBarInterop {
  if ($null -eq ("ZebarAppBarInterop" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class ZebarAppBarInterop {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern IntPtr FindWindow(IntPtr className, string title);

  [DllImport("user32.dll")]
  public static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);

  [DllImport("user32.dll")]
  public static extern bool PostMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);

  [StructLayout(LayoutKind.Sequential)]
  public struct MonitorInfo {
    public uint Size;
    public Rect Monitor;
    public Rect Work;
    public uint Flags;
  }

  [DllImport("user32.dll")]
  public static extern bool IsWindowVisible(IntPtr window);

  [DllImport("user32.dll")]
  public static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);

  [DllImport("user32.dll", ExactSpelling = true)]
  public static extern bool GetMonitorInfoW(IntPtr monitor, ref MonitorInfo info);

  public const uint Register = 0;
  public const uint Unregister = 1;
  public const uint TopEdge = 1;
  public const uint QueryPosition = 2;
  public const uint SetPosition = 3;
  public const uint GetWorkArea = 0x0030;

  [StructLayout(LayoutKind.Sequential)]
  public struct Rect {
    public int Left;
    public int Top;
    public int Right;
    public int Bottom;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct AppBarData {
    public uint Size;
    public IntPtr Window;
    public uint CallbackMessage;
    public uint Edge;
    public Rect Bounds;
    public IntPtr Parameter;
  }

  [DllImport("shell32.dll", CallingConvention = CallingConvention.StdCall)]
  public static extern UIntPtr SHAppBarMessage(
    uint message,
    ref AppBarData data
  );

  [DllImport("user32.dll", SetLastError = true)]
  [return: MarshalAs(UnmanagedType.Bool)]
  public static extern bool GetWindowRect(IntPtr window, out Rect bounds);

  [DllImport("user32.dll")]
  public static extern uint GetDpiForWindow(IntPtr window);

  [DllImport("user32.dll", SetLastError = true)]
  [return: MarshalAs(UnmanagedType.Bool)]
  public static extern bool SystemParametersInfo(
    uint action,
    uint parameter,
    out Rect data,
    uint flags
  );
}
'@
  }
}

function Get-ZebarPrimaryWorkingArea {
  Initialize-ZebarAppBarInterop
  $workingArea = New-Object ZebarAppBarInterop+Rect
  if (-not [ZebarAppBarInterop]::SystemParametersInfo(
    [ZebarAppBarInterop]::GetWorkArea,
    0,
    [ref]$workingArea,
    0
  )) {
    throw "Windows did not return the current primary work area."
  }
  return $workingArea
}

function Get-PrimaryReservedTop {
  $workingArea = Get-ZebarPrimaryWorkingArea
  $primary = Get-WindowsPrimaryBounds
  return [int]($workingArea.Top - $primary.Y)
}

function Test-ZebarAppBarBoundsEqual {
  param(
    [Parameter(Mandatory = $true)][object]$First,
    [Parameter(Mandatory = $true)][object]$Second
  )

  return (
    [int]$First.Left -eq [int]$Second.Left -and
    [int]$First.Top -eq [int]$Second.Top -and
    [int]$First.Right -eq [int]$Second.Right -and
    [int]$First.Bottom -eq [int]$Second.Bottom
  )
}

function Get-ZebarWindowBounds {
  param([Parameter(Mandatory = $true)][IntPtr]$WindowHandle)

  Initialize-ZebarAppBarInterop
  $bounds = New-Object ZebarAppBarInterop+Rect
  if (-not [ZebarAppBarInterop]::GetWindowRect(
    $WindowHandle,
    [ref]$bounds
  )) {
    throw "Windows did not return the managed Zebar window bounds."
  }
  return $bounds
}

function Test-ZebarWindowAlignedWithPrimary {
  param(
    [Parameter(Mandatory = $true)][object]$Bar,
    [Parameter(Mandatory = $true)][int]$ExpectedHeight
  )

  $primary = Get-WindowsPrimaryBounds
  $expectedBounds = [pscustomobject]@{
    Left = $primary.X
    Top = $primary.Y
    Right = $primary.X + $primary.Width
    Bottom = $primary.Y + $ExpectedHeight
  }
  $windowBounds = Get-ZebarWindowBounds `
    -WindowHandle $Bar.MainWindowHandle
  return Test-ZebarAppBarBoundsEqual `
    -First $windowBounds `
    -Second $expectedBounds
}

function Invoke-ZebarAppBarNativeMessage {
  param(
    [Parameter(Mandatory = $true)][uint32]$Message,
    [Parameter(Mandatory = $true)][object]$Data
  )

  $mutableData = $Data
  $null = [ZebarAppBarInterop]::SHAppBarMessage(
    $Message,
    [ref]$mutableData
  )
  return $mutableData
}

function Get-ZebarWindowDpi {
  param([IntPtr]$WindowHandle)
  return [ZebarAppBarInterop]::GetDpiForWindow($WindowHandle)
}

function Get-ZebarAlignedBounds {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][object]$Bar,
    [ValidateRange(1, 200)][int]$ExpectedReservedTop,
    [object]$ExpectedMonitorBounds
  )

  if (
    $Bar.PSObject.Properties.Name -notcontains "MainWindowHandle" -or
    $Bar.MainWindowHandle -eq [IntPtr]::Zero
  ) {
    throw "The managed Zebar bar does not expose a valid window handle."
  }
  Initialize-ZebarAppBarInterop

  $monitorBounds = if ($null -ne $ExpectedMonitorBounds) {
    $ExpectedMonitorBounds
  } else {
    Get-WindowsPrimaryBounds
  }
  $expectedBounds = New-Object ZebarAppBarInterop+Rect
  $expectedBounds.Left = $monitorBounds.X
  $expectedBounds.Top = $monitorBounds.Y
  $expectedBounds.Right = $monitorBounds.X + $monitorBounds.Width
  $windowBounds = Get-ZebarWindowBounds `
    -WindowHandle $Bar.MainWindowHandle
  # The Surface watcher sees logical pixels, while PowerShell 7 can see device pixels.
  $height = $windowBounds.Bottom - $windowBounds.Top
  if ($null -ne $ExpectedMonitorBounds -and $height -ne $ExpectedReservedTop) {
    $dpi = Get-ZebarWindowDpi -WindowHandle $Bar.MainWindowHandle
    $scaled = $ExpectedReservedTop * $dpi / 96.0
    if ($dpi -gt 0 -and $height -in @([Math]::Floor($scaled), [Math]::Ceiling($scaled))) {
      $ExpectedReservedTop = $height
    }
  }
  $expectedBounds.Bottom = $monitorBounds.Y + $ExpectedReservedTop
  if (-not (Test-ZebarAppBarBoundsEqual `
    -First $windowBounds `
    -Second $expectedBounds
  )) {
    $monitorDescription = if ($null -ne $ExpectedMonitorBounds) {
      "expected monitor"
    } else { "primary monitor" }
    throw "The managed Zebar bar is not aligned with the $monitorDescription."
  }

  return $expectedBounds
}

function Invoke-ZebarAppBarPositionRefresh {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][object]$Bar,
    [ValidateRange(1, 200)][int]$ExpectedReservedTop,
    [object]$ExpectedMonitorBounds
  )

  $expectedBounds = Get-ZebarAlignedBounds @PSBoundParameters
  $ExpectedReservedTop = $expectedBounds.Bottom - $expectedBounds.Top
  $data = New-Object ZebarAppBarInterop+AppBarData
  $data.Size = [Runtime.InteropServices.Marshal]::SizeOf($data)
  $data.Window = $Bar.MainWindowHandle
  $data.Edge = [ZebarAppBarInterop]::TopEdge
  $data.Bounds = $expectedBounds

  $data = Invoke-ZebarAppBarNativeMessage `
    -Message ([ZebarAppBarInterop]::QueryPosition) `
    -Data $data
  $approvedBounds = $data.Bounds
  $approvedBounds.Bottom = $approvedBounds.Top + $ExpectedReservedTop
  $data.Bounds = $approvedBounds
  $data = Invoke-ZebarAppBarNativeMessage `
    -Message ([ZebarAppBarInterop]::SetPosition) `
    -Data $data
  if (-not (Test-ZebarAppBarBoundsEqual `
    -First $data.Bounds `
    -Second $expectedBounds
  )) {
    throw "The approved AppBar bounds do not match the Zebar window."
  }

  return [pscustomobject]@{
    Left = $data.Bounds.Left
    Top = $data.Bounds.Top
    Right = $data.Bounds.Right
    Bottom = $data.Bounds.Bottom
  }
}

function Set-ZebarAppBarRegistration {
  param([IntPtr]$WindowHandle, [bool]$Registered)

  Initialize-ZebarAppBarInterop
  $data = New-Object ZebarAppBarInterop+AppBarData
  $data.Size = [Runtime.InteropServices.Marshal]::SizeOf($data)
  $data.Window = $WindowHandle
  # Zebar 3.3.1 registers its widget with a zero callback message.
  $message = if ($Registered) {
    [ZebarAppBarInterop]::Register
  } else {
    [ZebarAppBarInterop]::Unregister
  }
  return [ZebarAppBarInterop]::SHAppBarMessage($message, [ref]$data) -ne [UIntPtr]::Zero
}

function Restore-ZebarPrimaryReservation {
  param([object]$Bar, [int]$ExpectedReservedTop)

  return Restore-ZebarReservation -Bar $Bar -ExpectedReservedTop $ExpectedReservedTop
}

function Restore-ZebarReservation {
  param([object]$Bar, [int]$ExpectedReservedTop, [object]$MonitorBounds)

  $refresh = @{ Bar = $Bar; ExpectedReservedTop = $ExpectedReservedTop }
  $readTop = { Get-PrimaryReservedTop }
  if ($null -ne $MonitorBounds) {
    $refresh.ExpectedMonitorBounds = $MonitorBounds
    $bounds = Get-ZebarAlignedBounds @refresh
    $ExpectedReservedTop = $bounds.Bottom
    $readTop = { Get-ZebarWorkTop $Bar.MainWindowHandle }
  }
  Invoke-ZebarAppBarPositionRefresh @refresh | Out-Null
  $reservedTop = & $readTop
  if ($null -eq $reservedTop -or $reservedTop -ge $ExpectedReservedTop) { return $reservedTop }

  # Setting the position can leave the work area unchanged if the Shell
  # no longer has an AppBar entry for this window.
  $windowHandle = $Bar.MainWindowHandle
  if (-not (Set-ZebarAppBarRegistration -WindowHandle $windowHandle -Registered $true)) {
    return (& $readTop)
  }

  $restored = $false
  try {
    Invoke-ZebarAppBarPositionRefresh @refresh | Out-Null
    $reservedTop = & $readTop
    $restored = $reservedTop -eq $ExpectedReservedTop -or (
      $null -eq $MonitorBounds -and $reservedTop -gt $ExpectedReservedTop
    )
    return $reservedTop
  } finally {
    if (
      -not $restored -and
      -not (Set-ZebarAppBarRegistration -WindowHandle $windowHandle -Registered $false)
    ) {
      throw "Windows did not remove the unsuccessful Zebar AppBar registration."
    }
  }
}

function Get-ZebarWorkTop {
  param([IntPtr]$Handle)

  Initialize-ZebarAppBarInterop
  if (-not [ZebarAppBarInterop]::IsWindowVisible($Handle)) { return }
  $monitor = [ZebarAppBarInterop]::MonitorFromWindow($Handle, 0)
  if ($monitor -eq [IntPtr]::Zero) { return }
  $info = New-Object ZebarAppBarInterop+MonitorInfo
  $info.Size = [Runtime.InteropServices.Marshal]::SizeOf($info)
  if ([ZebarAppBarInterop]::GetMonitorInfoW($monitor, [ref]$info)) {
    return $info.Work.Top
  }
}

function Get-SurfaceZebarStatus {
  param([Parameter(Mandatory = $true)][object]$Display)

  $path = Join-Path $env:ProgramFiles "glzr.io\Zebar\zebar.exe"
  $listener = Get-ZebarListener
  $processes = @(Get-Process -Name zebar -ErrorAction SilentlyContinue)
  if (@($processes | Where-Object { $_.Path -ne $path }).Count) { return "UnknownRuntime" }
  if ($null -ne $listener -and $listener.OwningProcess -notin @($processes | ForEach-Object Id)) {
    return "PortConflict"
  }
  if (!$processes.Count) { return "Missing" }
  if (!$listener) { return "NoListener" }

  $bar = Get-ZebarManagedBar -Processes $processes -WidgetName "surface-bar"
  if (!$bar) {
    if ($processes.Count -eq 1 -and $processes[0].Responding -and
        $processes[0].MainWindowTitle -eq "com.glzr.zebar-siw" -and
        (Find-ZebarBarHandle -ProcessId $processes[0].Id -WidgetName "surface-bar") -eq [IntPtr]::Zero) {
      return "Missing"
    }
    return "WaitingForWindow"
  }

  $handle = $bar.MainWindowHandle
  if (!$handle -or $handle -eq [IntPtr]::Zero) { return "NoHandle" }
  $workTop = Get-ZebarWorkTop $handle
  if ($null -eq $workTop) { return "NotVisible" }
  $bounds = Get-ZebarAlignedBounds -Bar $bar -ExpectedReservedTop 42 -ExpectedMonitorBounds $Display
  if ($workTop -lt $bounds.Bottom) {
    $workTop = Restore-ZebarReservation -Bar $bar -ExpectedReservedTop 42 -MonitorBounds $Display
  }
  if ($workTop -ne $bounds.Bottom) { return "WrongWorkArea" }
  return "Ready:$($bar.Id):$handle"
}

$script:NextZebarRecovery = [datetime]::MinValue

function Find-ZebarBarHandle {
  param(
    [int]$ProcessId,
    [ValidateSet("bar", "surface-bar")][string]$WidgetName = "bar"
  )

  Initialize-ZebarAppBarInterop
  $handle = [ZebarAppBarInterop]::FindWindow([IntPtr]::Zero, "Zebar - zetshell / $WidgetName")
  [uint32]$owner = 0
  if ($handle -ne [IntPtr]::Zero) {
    [void][ZebarAppBarInterop]::GetWindowThreadProcessId($handle, [ref]$owner)
    if ($owner -eq $ProcessId) { return $handle }
  }
  return [IntPtr]::Zero
}

function Get-ZebarDesktopBar {
  param([object[]]$Processes)

  return Get-ZebarManagedBar -Processes $Processes -WidgetName "bar"
}

function Get-ZebarManagedBar {
  param(
    [object[]]$Processes,
    [Parameter(Mandatory = $true)][ValidateSet("bar", "surface-bar")][string]$WidgetName
  )

  foreach ($runtime in $Processes) {
    if (-not $runtime.Responding) { continue }
    if ($runtime.MainWindowTitle -eq "Zebar - zetshell / $WidgetName") { return $runtime }
    if ($runtime.MainWindowTitle -notin @(
      "Zebar - zetshell / agents", "Zebar - zetshell / system", "Zebar - zetshell / controls",
      "Zebar - zetshell / notifications", "Zebar - zetshell / today", "Zebar - zetshell / media"
    )) { continue }

    # A topmost panel can replace the bar as Process.MainWindowHandle.
    $handle = Find-ZebarBarHandle -ProcessId $runtime.Id -WidgetName $WidgetName
    if ($handle -ne [IntPtr]::Zero) {
      return [pscustomobject]@{
        Id = $runtime.Id
        MainWindowHandle = $handle
        SecondaryWindow = $true
      }
    }
  }
}

function Test-ZebarDesktopPack {
  $packPath = Join-Path $env:USERPROFILE ".glzr\zebar\zetshell\zpack.json"
  $pack = Get-Content -LiteralPath $packPath -Raw | ConvertFrom-Json
  return (
    $pack.name -eq "zetshell" -and
    (@($pack.widgets.name) -join ",") -in @(
      "bar", "bar,agents", "bar,agents,system", "bar,agents,system,controls",
      "bar,agents,system,controls,notifications", "bar,agents,system,controls,notifications,today",
      "bar,agents,system,controls,notifications,today,media"
    ) -and
    $pack.widgets[0].name -eq "bar" -and
    $pack.widgets[0].presets.name -contains "primary-monitor"
  )
}

function Restore-MissingZebarWidget {
  param([object]$Runtime, [int]$ExpectedReservedTop)

  # Zebar 3.3.1 can leave only its single-instance window after losing the bar.
  $path = Join-Path $env:ProgramFiles "glzr.io\Zebar\zebar.exe"
  if (
    $Runtime.MainWindowTitle -ne "com.glzr.zebar-siw" -or
    -not $Runtime.Responding -or $Runtime.Path -ne $path -or
    [datetime]::UtcNow -lt $script:NextZebarRecovery
  ) { return }

  $profileMutex = New-Object System.Threading.Mutex `
    -ArgumentList $false, "Local\DotfilesMonitorProfileSwitch"
  $acquired = $false
  try {
    try {
      $acquired = $profileMutex.WaitOne(0)
    } catch [Threading.AbandonedMutexException] {
      $acquired = $true
    }
    if (-not $acquired) { return }

    # Focus events can arrive in bursts while the widget is being recreated.
    $script:NextZebarRecovery = [datetime]::UtcNow.AddSeconds(30)
    if (-not (Test-ZebarDesktopPack)) { return }
    $listener = Get-ZebarListener
    if ($null -eq $listener -or $listener.OwningProcess -ne $Runtime.Id) { return }
    $current = @(Get-Process -Name "zebar" -ErrorAction SilentlyContinue)
    if (
      $current.Count -ne 1 -or $current[0].Id -ne $Runtime.Id -or
      $current[0].MainWindowTitle -ne $Runtime.MainWindowTitle -or
      (Get-PrimaryReservedTop) -ge $ExpectedReservedTop
    ) { return }
    Start-GlazeZebarPrimaryPreset -ZebarPath $path -TimeoutSeconds 5 `
      -ExpectedReservedTop $ExpectedReservedTop | Out-Null
  } finally {
    if ($acquired) { $profileMutex.ReleaseMutex() }
    $profileMutex.Dispose()
  }
}

function Repair-GlazeZebarReservation {
  [CmdletBinding()]
  param([ValidateRange(1, 200)][int]$ExpectedReservedTop = 42)

  if ((Get-PrimaryReservedTop) -ge $ExpectedReservedTop) { return }

  $processes = @(Get-Process -Name "zebar" -ErrorAction SilentlyContinue)
  $bar = Get-ZebarDesktopBar -Processes $processes
  if ($null -ne $bar -and $bar.MainWindowHandle -eq [IntPtr]::Zero) { return }
  if ($null -eq $bar -and $processes.Count -eq 1) {
    Restore-MissingZebarWidget -Runtime $processes[0] -ExpectedReservedTop $ExpectedReservedTop
    return
  }
  if (
    $null -ne $bar -and
    (Test-ZebarWindowAlignedWithPrimary -Bar $bar -ExpectedHeight $ExpectedReservedTop)
  ) {
    $reservedTop = Restore-ZebarPrimaryReservation -Bar $bar -ExpectedReservedTop $ExpectedReservedTop
    if ($reservedTop -lt $ExpectedReservedTop) {
      throw "Windows did not restore the Zebar work-area reservation."
    }
  }
}

function Assert-ZebarAssetServerHealthy {
  param(
    [object]$Listener,
    [object[]]$Processes
  )

  if ($null -eq $Listener) {
    if ($Processes.Count -eq 0) {
      return
    }
    throw (
      "Zebar is running without its port 6124 asset server; sign out or " +
      "reboot before starting the bar."
    )
  }
  $owner = Get-Process `
    -Id $Listener.OwningProcess `
    -ErrorAction SilentlyContinue
  if ($null -eq $owner) {
    throw (
      "Port 6124 has an orphaned listener; sign out or reboot before " +
      "starting Zebar."
    )
  }
  if ([int]$Listener.OwningProcess -notin @($Processes.Id)) {
    throw "Port 6124 is owned by another live process."
  }
}

function Close-GlazeZebarWidget {
  param(
    [Parameter(Mandatory = $true)][object]$Bar,
    [ValidateRange(1, 60)][int]$TimeoutSeconds
  )

  $accepted = if ($Bar.PSObject.Properties.Name -contains "SecondaryWindow") {
    # Never send WM_CLOSE to the panel or to a recycled handle.
    (Find-ZebarBarHandle -ProcessId $Bar.Id) -eq $Bar.MainWindowHandle -and
      [ZebarAppBarInterop]::PostMessage($Bar.MainWindowHandle, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
  } else {
    $Bar.CloseMainWindow()
  }
  if (-not $accepted) {
    throw "The managed Zebar widget did not accept an orderly close request."
  }
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  do {
    $remaining = Get-ZebarDesktopBar -Processes @(Get-Process -Name "zebar" -ErrorAction SilentlyContinue)
    if ($null -eq $remaining) {
      # Allow Zebar's window-destroyed event to remove the old preset state.
      Start-Sleep -Milliseconds 250
      return
    }
    Start-Sleep -Milliseconds 250
  } while ((Get-Date) -lt $deadline)
  throw "The managed Zebar widget did not close before the timeout."
}

function Start-GlazeZebarPrimaryPreset {
  param(
    [string]$ZebarPath,
    [ValidateRange(1, 60)][int]$TimeoutSeconds,
    [ValidateRange(1, 200)][int]$ExpectedReservedTop
  )

  Start-Process -FilePath $ZebarPath -ArgumentList @(
    "start-widget-preset",
    "--pack", "zetshell",
    "--widget-name", "bar",
    "--preset", "primary-monitor"
  ) -WindowStyle Hidden | Out-Null

  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  $reservationRefreshAttempted = $false
  do {
    Start-Sleep -Milliseconds 250
    $listener = Get-ZebarListener
    $zebarProcesses = @(Get-Process -Name "zebar" -ErrorAction SilentlyContinue)
    $bar = Get-ZebarDesktopBar -Processes $zebarProcesses
    $listenerOwnerHealthy = (
      $null -ne $listener -and
      [int]$listener.OwningProcess -in @($zebarProcesses.Id)
    )
    $reservedTop = Get-PrimaryReservedTop
    if (
      $null -ne $bar -and
      $listenerOwnerHealthy -and
      $reservedTop -ne $ExpectedReservedTop -and
      -not $reservationRefreshAttempted -and
      (Test-ZebarWindowAlignedWithPrimary `
        -Bar $bar `
        -ExpectedHeight $ExpectedReservedTop)
    ) {
      $reservedTop = Restore-ZebarPrimaryReservation `
        -Bar $bar `
        -ExpectedReservedTop $ExpectedReservedTop
      $reservationRefreshAttempted = $true
    }
  } while (
    (
      $null -eq $bar -or
      -not $listenerOwnerHealthy -or
      $reservedTop -ne $ExpectedReservedTop
    ) -and
    (Get-Date) -lt $deadline
  )
  if ($null -eq $bar) {
    throw "The managed Zebar bar did not become visible."
  }
  if (-not $listenerOwnerHealthy) {
    throw "A live Zebar process does not own port 6124."
  }
  if ($reservedTop -ne $ExpectedReservedTop) {
    throw "Zebar ReservedTop is $reservedTop; expected $ExpectedReservedTop."
  }
  return [pscustomobject]@{
    ProcessId = $bar.Id
    ListenerOwningProcess = [int]$listener.OwningProcess
    ListenerOwnerExists = $true
    ListenerOwnedByBar = [int]$listener.OwningProcess -eq [int]$bar.Id
    ReservedTop = $reservedTop
  }
}

function Ensure-GlazeZebar {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$ZebarPath,
    [ValidateRange(1, 60)][int]$TimeoutSeconds = 30,
    [ValidateRange(1, 200)][int]$ExpectedReservedTop = 42,
    [switch]$AllowWidgetRelaunch
  )

  if (-not (Test-Path -LiteralPath $ZebarPath -PathType Leaf)) {
    throw "Zebar executable not found: $ZebarPath"
  }
  # Zebar 3.3.1 can orphan port 6124 after process exit (upstream #285). Keep
  # the runtime alive and refresh the AppBar reservation on its existing HWND.
  $zebarProcesses = @(Get-Process `
    -Name "zebar" `
    -ErrorAction SilentlyContinue)
  $listener = Get-ZebarListener
  Assert-ZebarAssetServerHealthy `
    -Listener $listener `
    -Processes $zebarProcesses
  $existingBar = Get-ZebarDesktopBar -Processes $zebarProcesses
  if ($null -ne $existingBar) {
    $reservedTop = Get-PrimaryReservedTop
    if ($null -eq $listener) {
      throw "The visible Zebar bar has no port 6124 asset server."
    }
    $windowAligned = Test-ZebarWindowAlignedWithPrimary `
      -Bar $existingBar `
      -ExpectedHeight $ExpectedReservedTop
    if (
      $reservedTop -eq $ExpectedReservedTop -and
      $windowAligned
    ) {
      return [pscustomobject]@{
        ProcessId = $existingBar.Id
        ListenerOwningProcess = [int]$listener.OwningProcess
        ListenerOwnerExists = $true
        ListenerOwnedByBar = [int]$listener.OwningProcess -eq [int]$existingBar.Id
        ReservedTop = $reservedTop
      }
    }
    if ($windowAligned) {
      $reservedTop = Restore-ZebarPrimaryReservation `
        -Bar $existingBar `
        -ExpectedReservedTop $ExpectedReservedTop
      if ($reservedTop -eq $ExpectedReservedTop) {
        return [pscustomobject]@{
          ProcessId = $existingBar.Id
          ListenerOwningProcess = [int]$listener.OwningProcess
          ListenerOwnerExists = $true
          ListenerOwnedByBar = [int]$listener.OwningProcess -eq [int]$existingBar.Id
          ReservedTop = $reservedTop
          ReservationRefreshed = $true
        }
      }
    }
    if (-not $AllowWidgetRelaunch) {
      throw (
        "Zebar widget relaunch requires explicit authorization. " +
        "Rerun with -AllowWidgetRelaunch only after user approval."
      )
    }
    Close-GlazeZebarWidget `
      -Bar $existingBar `
      -TimeoutSeconds $TimeoutSeconds
  }
  return Start-GlazeZebarPrimaryPreset `
    -ZebarPath $ZebarPath `
    -TimeoutSeconds $TimeoutSeconds `
    -ExpectedReservedTop $ExpectedReservedTop
}

function Invoke-GlazeMonitorProfileRefresh {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$GlazeWMPath,
    [string]$ZebarPath = "",
    [switch]$RestartZebar,
    [switch]$AllowZebarWidgetRelaunch
  )

  if (-not (Test-Path -LiteralPath $GlazeWMPath -PathType Leaf)) {
    return [pscustomobject]@{ Active = $false; Reason = "CLI missing" }
  }
  & $GlazeWMPath query app-metadata 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    return [pscustomobject]@{ Active = $false; Reason = "Manager inactive" }
  }
  $moves = @(Invoke-GlazeWorkspaceMonitorSync -GlazeWMPath $GlazeWMPath)
  $zebar = if ($RestartZebar) {
    Ensure-GlazeZebar `
      -ZebarPath $ZebarPath `
      -AllowWidgetRelaunch:$AllowZebarWidgetRelaunch
  } else {
    $null
  }
  return [pscustomobject]@{
    Active = $true
    WorkspaceMoveCount = $moves.Count
    Zebar = $zebar
  }
}

Export-ModuleMember -Function @(
  "Get-SurfaceZebarStatus",
  "Get-ZebarManagedBar",
  "Get-ZebarDesktopBar",
  "Get-GlazeWorkspaceMonitorMovePlan",
  "Get-GlazeWorkspaceBindingPlan",
  "Set-GlazeWorkspaceBindingsForProfile",
  "Invoke-GlazeWorkspaceMonitorSync",
  "Invoke-ZebarAppBarPositionRefresh",
  "Repair-GlazeZebarReservation",
  "Ensure-GlazeZebar",
  "Invoke-GlazeMonitorProfileRefresh"
)
