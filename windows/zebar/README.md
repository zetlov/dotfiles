# Zetshell Zebar

> Status: active shared component managed by the GlazeWM installer.

This widget pack adapts the Arch Zetshell Quickshell bar for Windows and
GlazeWM. It uses Zebar's official providers and a bundled SolidJS application,
so the running bar does not load JavaScript from a CDN.

Both profiles share the bar and its six on-demand panels. The bar includes:

- GlazeWM workspaces with click-to-focus actions and the active app name
- a centered panel with date and `HH:mm:ss` clock
- Windows media controls that expand during playback, hover or keyboard focus
- foreground input method name and mode, such as Google Japanese Input or
  English, with `あ` for Japanese IME on, `A` for direct input, and `—`
  when the mode is unavailable
- CPU, memory and GPU usage, plus core temperature on NVIDIA hardware
- network status and SSID
- output volume with click-to-mute and mouse-wheel adjustment
- three top-edge panels with concave shoulders that fill the 42 px reserved
  area, leaving the window gap to GlazeWM

Hover or focus a workspace to preview its apps in the center panel. Network
and volume show transfer rates and the active output device. Right-click
volume to open Windows sound settings. Volume and mute changes briefly show
a meter. Click the clock to open Today. Right-click to see the current week and move away to dismiss it.
Hover a system metric for up to a minute of two-second samples.
The weather provider estimates location from the public IP using
external services. Its temperature and conditions appear on wide displays
when the provider has data.

Surface keeps numeric workspaces, battery charge and the internal display
binding. Its panels follow the internal display even when another screen
is primary. Desktop retains the monitor profile selector. Surface samples
Windows GPU Engine counters every two seconds, summing processes per engine
and reporting the busiest engine. If counters are unavailable, the other
metrics remain usable. Narrow layouts keep the system monitor button
available even when some inline metrics are hidden.

The IME reader checks the focused window every 300 ms without intercepting keys.
When Windows uses separate input methods per app, the reader uses the focused
window's layout description or language when a profile name is unavailable.

Arch-specific package updates are omitted.

## Today

Click the clock to browse the previous, current and next month. Dots mark
days with events. Click the month heading to return to today. The calendar
follows the selected date. The Todoist list always shows today and overdue.
Click a task title to open the desktop app, or the circle and Complete to
close the task in Todoist. The panel supports pinning and manual refresh.

Run this in an interactive WSL terminal on each machine, using the same
account as the agent bridge (archlinux on desktop, alarm on Surface).

```sh
cd ~/dotfiles/windows/zebar
mise run today:setup
```

Enter the [Google Calendar secret iCal address](https://support.google.com/calendar/answer/37648)
for one calendar and a personal [Todoist API token](https://app.todoist.com/app/settings/integrations/developer).
Input is hidden. Enter keeps a value, and a single hyphen removes it.
Either service can be used alone. A missing secret address can indicate
a managed account restriction. Do not make the calendar public.

Credentials are stored as plaintext in WSL at
`~/.config/zetshell/today/accounts.json` (mode 0600). Never share this file
or place it in dotfiles. The setup task installs iCal dependencies under
`~/.local/share/zetshell/today/packages`. The bridge returns only display
fields and task IDs. The bar reads both sources every five minutes.
Google feed updates may lag. The adapter assumes Japan time for floating
dates. Wide bars show the next timed event today and the task count.
No calendar changes are made. Removing a credential locally does not
revoke it at the provider.

## Notifications

Click the bell next to the control center for the latest 200 Windows app
notifications. Filter by app and expand a title to read its text. The bar reads
notifications at startup and every minute. Opening the panel shows the
cached list and refreshes snapshots older than 15 seconds. Use Refresh for
an immediate update. Windows notification access is required. The first
load can take several seconds.

The badge counts remaining notifications newer than the last snapshot
viewed here, starting at bar startup on first use. Only the timestamp is
saved. Notification text stays in memory. This is independent of Windows
read status.

The X on a card asks for confirmation. Remove dismisses that notification
from Windows too. Closing the panel leaves notifications intact.

## Media and feedback

Click the track title, or right-click Play or the control center button.
The media panel follows the current Windows session. Artwork and seeking
depend on player support. Seeking checks the track identity again before
changing playback position.

Changes to output volume, mute or supported Surface brightness show a
brief meter in the center of the bar. Surface shows a brightness slider
in the control center when WMI identifies one usable internal display.
It selects the closest supported level.

## Control center

Click the sliders at the right edge of the bar to open the control center.
Pin it to keep it open, or press Escape to close it. Use the speaker and
microphone icons to mute and the sliders to adjust levels. Selecting an
output changes the default playback device only. The communications
default stays unchanged. This requires the installed dotfiles audio
switcher and its AudioDeviceCmdlets module.

Click Wi-Fi or Bluetooth once to turn it on. To turn it off, click again
within five seconds to confirm the disconnection. The arrows open Windows
settings, including when Windows blocks direct radio control. The packaged
Control-Desktop.ps1 handles radio access, settings and output selection.

## System monitor

Click the CPU, GPU or RAM group to open the system monitor. The three
charts use the bar's last 30 samples at two-second intervals. NVIDIA
telemetry includes temperature, VRAM, power draw and power limit when
available. Unsupported values show a dash. The limit is not a measurement
of current consumption.

The system widget can only run the packaged Read-SystemProcesses.ps1
sampler. While open, it requests a fresh sample five seconds after each
result. The CPU ranking normalizes Windows process counters by logical
processor count. RAM ranks private working sets. The top five of each
are retained for local sorting. Pin keeps the panel open across focus
changes. Escape and the close button dismiss it.

## Herdr agents

The robot badge counts Codex panes and the sparkles badge counts Claude
panes. Amber means Herdr reports `blocked`, blue means `working`, green
means `done` and gray means idle or unknown. Done marks a turn ending
and does not certify task success. Hover for the project, session,
workspace and elapsed time since the bar observed the state. Scroll or use
the arrow keys to select another pane. Click the badge or a temporary
center notification to focus the pane. Attention requests take priority.
Existing states on startup and reconnect do not generate notifications.

Click the chevron beside the badges to open the on-demand agent overview.
Use the session selector and status tabs to filter the list. Projects
are grouped by directory basename. Active shows the longest observed
working state in that group. Each row shows its own current state timer.
Click a row to focus that pane. The pin keeps the panel open on focus
loss. Escape or the close button dismisses it.

The panel is a separate undocked widget with no allowed shell commands.
It requests snapshots from the active bar and returns a selected ID
over targeted window events. The bar checks the ID against its latest
snapshot. The panel closes if the bar has not replied for nine seconds.
While the panel is open, Windows may identify it as the main window.
The GlazeWM monitor helper checks the bar title and process ID before
using the bar handle for work-area checks.

The bar runs the bridge in `archlinux` on desktop and `alarm` on Surface. It expects
this checkout at `~/dotfiles` and Python 3 at `/usr/bin/python3`. The
bridge polls local Herdr sockets every 1.5 seconds. Only display metadata
and opaque target IDs cross to Zebar. A click rechecks the target in its
session before calling `agent.focus`. For a Herdr server still parented
by its original client, WSL interop identifies the WezTerm ancestor and
GlazeWM focuses its matching window. Detached sessions or ambiguous
windows can only receive the Herdr focus change.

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
fullscreen window to cover it. Desktop GPU utilization and core temperature come from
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
selects `surface-bar` with its `internal-monitor` preset. Desktop uses
`bar` with `primary-monitor`. Both packs include `agents`, `system`, `controls`,
`notifications`, `today` and `media`. Each deployed entry page has a content hash in its
filename so WebView loads updated assets after a restart.

The Surface GlazeWM configuration also starts this preset at login, so the
bar returns after signing out or rebooting without rerunning the installer.
The startup command resolves `zebar.exe` through PATH, as in GlazeWM's official
sample configuration. Avoid a quoted executable path here: GlazeWM can reject
Windows paths containing spaces and backslashes before launching Zebar.
