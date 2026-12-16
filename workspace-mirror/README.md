# Workspace Mirror

Mirror one Umbriel workspace to another display from a Noctalia bar widget and
panel.

Umbriel has no native output cloning, and `wl-mirror` captures a whole output.
Because an output only displays its active workspace, mirroring the output while
the chosen workspace is active mirrors that workspace. When the workspace stops
being active, the mirror is frozen so the destination keeps showing its last
frame; when the workspace becomes active again, the live view resumes. Moving
the workspace to another output restarts the capture on that output.

## Selected windows only

Pick a source workspace, switch **Whole workspace** to **Selected windows only**,
click one or more windows, choose a destination and start mirroring. Use
**Refresh windows** after opening new windows. Stop before changing the selection.

This mode requires Python 3, PyGObject, GTK 4 and `grim` with `-T` support
(`python-gobject gtk4 grim` on Arch). It captures individual Umbriel toplevel IDs,
not screen rectangles, so unrelated windows overlapping them are not included.
The fullscreen GTK grid updates at up to 10 fps and holds its frame on pause or
workspace switch. It does not change workspace animations or save frames to disk.

Closed windows and windows moved off the source workspace leave black tiles.
If no selected window can be captured, mirroring stops rather than falling back
to the full screen. Reopened apps have new IDs and must be selected again.

## Whole workspace behavior

- Pick a workspace and a destination monitor in the panel, then press **Start
  mirroring**.
- The mirror window opens fullscreen on the destination monitor with the title
  `Noctalia Workspace Mirror` (app id `at.yrlf.wl_mirror`).
- While the selected workspace is active on its output, the destination shows
  it live.
- While the rule is enabled, the service temporarily sets Umbriel's runtime
  override `animation.workspaces.enabled = false` (configurable with
  `disable_switch_animation`, default on) so no workspace switch transition can
  ever reach the mirror or its frozen frame. The override is removed when the
  rule stops or the plugin unloads.
- When the workspace becomes inactive, `--freeze` is written straight into
  `wl-mirror`'s stdin FIFO so it holds the previous stable frame; the mirror
  window stays on the destination showing that frame.
- When the workspace becomes active again, the mirror stays frozen for
  `unfreeze_delay_ms` (500 ms by default) while the switch animation finishes,
  then `--unfreeze` resumes live capture without showing the animation.
- The panel **Pause / Resume** button — or middle-clicking the bar widget
  (bound via `[widget.actions]` in `plugin.toml`) — manually holds the current
  frame while keeping the rule enabled.
- If the workspace moves to a different output, the old frame is kept briefly
  and the capture restarts against the new source output.
- **Stop mirroring** closes the mirror window and clears the active rule. The
  selection is remembered across reloads.
- The destination monitor must differ from the monitor currently holding the
  source workspace; a display cannot be mirrored onto itself.

## Limitations

- `wl-mirror` needs a real output to capture; it cannot capture a workspace
  while that workspace is hidden on its output. The plugin can only keep the
  last captured frame while the workspace is inactive.
- The mirror is a fullscreen `wl-mirror` window on the destination monitor.
  Switching the destination monitor to another workspace hides it, just like
  other `wl-mirror` fullscreen mirrors in Umbriel; return to the destination
  workspace to see the mirror again. A pinned window cannot be fullscreen in
  Umbriel, so this is a compositor/wl-mirror limitation.
- `wl-mirror` does not forward input to the source display; the mirror is
  read-only.

## Requirements

- Noctalia 5 with plugin API 54 or newer.
- The Umbriel compositor (`umbriel` on `PATH`).
- [`wl-mirror`](https://github.com/Ferdi265/wl-mirror) 0.18 or newer (`wl-mirror`
  in the Arch `extra` repository).
- `bash` for the small wrapper script that keeps `wl-mirror`'s option stream
  open and translates freeze transitions into `--freeze` / `--unfreeze`.

## Installation

With this repository added as a Noctalia plugin source:

```sh
noctalia msg plugins source update daylight
noctalia msg plugins enable martianingreen/workspace-mirror
```

Open the panel from the bar widget, or directly:

```sh
noctalia msg panel-toggle martianingreen/workspace-mirror:controls
```

## Files

- `plugin.toml` — widget, panel, and service entries.
- `service.luau` — subscribes to Umbriel workspace events, persists the rule,
  and starts/stops/freezes the single mirror process.
- `scripts/mirror.sh` — runs `wl-mirror -S` with a FIFO on stdin and waits for
  the service to remove the run marker.
- `panel.luau` — workspace and destination selectors, pause/resume control, and
  live phase status.
- `widget.luau` — bar glyph, color, and tooltip reflecting live/frozen/waiting
  state.
