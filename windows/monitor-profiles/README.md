# Windows monitor profiles

The component installs the pinned DisplayConfig module and generates saved
profiles under `%LOCALAPPDATA%\dotfiles\monitor-profiles`.

| Profile | Four-display layout | Primary |
| --- | --- | --- |
| `all` | Left, center, upper right, lower right | Center |
| `center-only` | Center | Center |
| `left-only` | Left | Left |
| `left-center` | Left and center | Center |

The three-display layout supports `all`, `left-center`, and `right-only`.
The center display is primary except in `right-only`.

Initialize with all displays active in the matching extended layout:

| Role | Resolution | Three-display origin | Four-display origin |
| --- | --- | --- | --- |
| Left | 1920×1080 | `(-1920, 495)` | `(-1920, 516)` |
| Center (primary) | 3840×2160 | `(0, 0)` | `(0, 0)` |
| Right / upper right | 1920×1080 | `(3840, 430)` | `(3840, -7)` |
| Lower right | 1920×1080 | | `(3840, 1073)` |

The installer captures EDID serials and validates the generated Windows display
configurations. A switch is refused when an active display has an unknown serial
or a configured display is disconnected. Machine-specific data stays under
LocalAppData.

Use `./install.sh --with-monitor-profiles` from WSL for the initial install or
routine updates. Add `--without-glazewm` to install without the window manager.
To migrate an existing installation, arrange and activate all four screens,
then reinitialize the monitor component from PowerShell. The installer backs up
the previous identity configuration and keeps the three-display profile files.

```powershell
& '\\wsl.localhost\archlinux\home\zetlov\dotfiles\windows\monitor-profiles\install.ps1' -Reinitialize
```

The Zebar menu reads the installed layout and the current Windows display state.
PowerShell also provides fixed-name shortcut scripts for individual profiles.

Validate a profile without changing the desktop:

```powershell
& "$env:LOCALAPPDATA\dotfiles\monitor-profiles\Switch-MonitorProfile.ps1" `
  -Name all -ValidateOnly
```

Apply a profile:

```powershell
& "$env:LOCALAPPDATA\dotfiles\monitor-profiles\Switch-MonitorProfile.ps1" `
  -Name left-only
```

Profiles are applied from PowerShell with the commands above. After a verified
apply or explicit recovery, an installed GlazeWM runtime is synchronized:
workspaces 1 through 12 return to the Windows primary display, while `left`,
`right-top`, and `right-bottom` follow active secondary displays or the primary
when their display is absent. The existing primary Zebar preset
is preserved when it still reserves the primary display. GlazeWM is reloaded
once when its monitor topology is stale and can take up to 180 seconds to
observe a display removal. A missing primary reservation triggers an orderly
AppBar position refresh on the existing Zebar window, followed by verification
that the primary work area again reserves 42 px. If the widget rectangle still
belongs to the previous primary display, the profile switch orderly recreates
only that widget from the `primary-monitor` preset while preserving the healthy
Zebar process and port 6124 listener. The Zebar runtime is never force-stopped
during a profile change
because Zebar 3.3.1 can leave port 6124 orphaned after process exit. If that
desktop refresh fails, the already verified Windows display profile remains
applied and the command reports the refresh error instead of silently hiding it.

Before DisplayConfig disables a monitor, the switch verifies GlazeWM IPC and
updates active workspace bindings for displays that remain active. The base
GlazeWM config also binds workspaces to their intended monitors so GlazeWM can
populate a reconnected monitor. Named mutexes prevent overlapping switches and
workspace synchronization. When the destination activates a currently disabled
display, the switch uses a safe restart because GlazeWM 3.10.1 can miss display
additions. This includes switching directly between `center-only` and
`left-only`. It snapshots every managed HWND,
verifies all windows are shell-uncloaked, gracefully restarts GlazeWM around
the DisplayConfig apply, synchronizes the new topology, and restores workspace
and window state. It aborts before changing displays if any window cannot be
verified as uncloaked. If the replacement manager exits while starting, the
switch can launch it again twice using the same window snapshot. It waits for
two seconds of responsive IPC before restoring the snapshot.
The switch restores the workspace that was focused before DisplayConfig changed
the topology, including when post-switch desktop refresh reports an error.

Every switch validates the saved topology with Windows, captures the current
configuration, applies without persistence, verifies active displays, primary,
positions, and resolutions by EDID serial, then persists the verified result.
An apply failure automatically restores the captured configuration.

Explicitly restore the configuration captured before the most recent switch:

```powershell
& "$env:LOCALAPPDATA\dotfiles\monitor-profiles\Switch-MonitorProfile.ps1" `
  -Recover
```

The dependency is pinned by version and SHA-256. It is installed locally rather
than into a global PowerShell module path, and it is never updated implicitly.
