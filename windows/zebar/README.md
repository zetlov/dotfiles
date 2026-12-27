# Zetshell Zebar

> Status: active shared component managed by the GlazeWM installer.

This widget pack adapts the Arch Zetshell Quickshell bar for Windows and
GlazeWM. It uses Zebar's official providers and a bundled SolidJS application,
so the running bar does not load JavaScript from a CDN.

The first version includes:

- GlazeWM workspaces with click-to-focus actions
- a truly centered two-tier date and `HH:mm:ss` clock
- Windows media controls with Lucide icons and playback progress
- foreground input method name and mode, such as Google Japanese Input or
  English, with `あ` for Japanese IME on, `A` for direct input, and `—`
  when the mode is unavailable
- CPU and memory usage plus NVIDIA GPU usage and core temperature
- network status and SSID
- output volume with click-to-mute and mouse-wheel adjustment
- three floating 42 px glass islands inspired by the Arch bar, macOS, and
  Seelen UI

The Surface profile uses a separate lightweight bundle. It keeps numeric
GlazeWM workspaces, the centered date and clock, battery, network, audio, and
the same IME indicator. Its only shell command is the packaged IME reader.
The reader checks the focused window every 300 ms without intercepting keys.
When Windows uses separate input methods per app, the reader uses the focused
window's layout description or language when a profile name is unavailable.

Arch-specific package updates and the Quickshell notification center are not
shown. They do not have equivalent Zebar providers.

## Build

Runtime versions are managed by mise. Build and test the static widget assets
from WSL:

```bash
cd windows/zebar
npm ci
mise run check
```

The lockfile pins the dependency graph. The generated `dist/` directory is
tracked because Windows only needs Zebar and the static bundle at runtime.

## Deployment

The GlazeWM installer calls `windows/zebar/install.ps1` and starts the
`primary-monitor` preset. The preset docks a 42 px bar to the top
edge of the primary monitor and reserves that work area. Its normal z-order
keeps the reserved bar visible beside ordinary windows while allowing a
fullscreen window to cover it. GPU utilization and core temperature come from
one persistent, argument-restricted `nvidia-smi` process. Before replacing
Zebar assets, the installer stops the current exact managed process and its
utilization-only predecessor. Installation succeeds only after the responding
`zetshell / bar` widget window is present. Monitor-profile changes preserve a
responding bar because Zebar 3.3.1 can orphan its local asset-server socket
during an otherwise normal restart. If port 6124 is already orphaned, monitor
sync keeps an existing reserved bar running and refuses a new start with an
explicit sign-out or reboot requirement. If the bar remains healthy but Windows
loses its work-area reservation, monitor sync refreshes `ABM_QUERYPOS` and
`ABM_SETPOS` against the existing widget window. The GlazeWM auto-tiling
helper also checks the desktop reservation on startup and on monitor or
window events, and repairs a lost reservation when the existing bar still
matches the primary display.
If refreshing its position leaves the work area unchanged, the helper tries
to register the existing bar window with the Windows Shell again. It verifies
the work area after retrying and removes any new registration that did not
restore the reservation.
If the desktop bar disappears and only Zebar's single-instance window remains,
the next GlazeWM event can reopen the primary preset. This also applies when
the widget was closed manually. Recovery requires a single responding Zebar
process that owns port 6124 and the installed desktop pack. It skips active
monitor-profile switches and limits attempts to once every 30 seconds.
It never closes a widget or restarts the runtime.

The installer writes `zpack.json` as UTF-8 without a BOM; Zebar may fail to
discover a pack whose JSON starts with a BOM. A visible widget and its asset
server can belong to separate Zebar processes, so runtime validation checks
that the listener owner is a live Zebar process and the primary work area
reserves 42 px.
The desktop installer removes only the official starter bar entry from
`settings.json` startup configurations, preserving other widgets and backing
up the previous settings file. A bar window can still show a `404 Not Found`
WebView when an older Zebar process serves stale assets; a healthy bar requires
the actual `Zetshell Bar` content, not only a window title or reserved work area.

For Surface, pass `-DeviceProfile surface` and the validated internal-panel
GDI name (for example, `-InternalMonitorName '\\.\DISPLAY1'`). The installer
selects only the `surface-bar` widget and replaces the template monitor name
in its `internal-monitor` preset. Desktop remains the default and installs the
existing `bar` widget with the `primary-monitor` preset. The installer returns
the selected `WidgetName` and `PresetName` so its caller can start exactly one
widget without duplicating profile-specific startup logic.

The Surface GlazeWM configuration also starts this preset at login, so the
bar returns after signing out or rebooting without rerunning the installer.
The startup command resolves `zebar.exe` through PATH, as in GlazeWM's official
sample configuration. Avoid a quoted executable path here: GlazeWM can reject
Windows paths containing spaces and backslashes before launching Zebar.
