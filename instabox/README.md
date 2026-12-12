# Instabox

Noctalia Shell v5 plugin (Luau, `plugin_api = 56`) to manage [instabox](https://instabox.sh) sandboxes.

- **Bar widget** `martianingreen/instabox:machines`: shows the number of running sandboxes; click opens the panel.
- **Panel** `martianingreen/instabox:panel`: lists sandboxes with state and size, **Pause** / **Resume** / **Start** / **Stop** buttons per sandbox, and a form to **create** one (name + template).

Open the panel from anywhere with `noctalia msg panel-toggle martianingreen/instabox:panel`.

## Requirements

The `instabox` CLI in `PATH`, signed in (`instabox login`) or with an API key in the plugin settings (`machines:read` + `machines:write`). Deleting sandboxes is deliberately not offered.

## Installation

```sh
noctalia msg plugins source add daylight git https://github.com/MartianInGreen/Daylight
noctalia msg plugins enable martianingreen/instabox
```

Add the widget to your bar with type `martianingreen/instabox:machines`.
