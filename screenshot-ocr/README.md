# Screenshot OCR (Mistral)

Noctalia Shell v5 bar widget plugin (Luau, `plugin_api = 56`). Click the camera icon in your bar, select a screen region, and the text gets OCR'd by Mistral OCR 4.1 and copied to your Wayland clipboard.

## Requirements

| Package | Purpose |
|---------|---------|
| `grim` | Screenshot capture |
| `slurp` | Region selection |
| `wl-clipboard` | `wl-copy` for clipboard |
| `curl` | Mistral API calls |
| `jq` | JSON parsing |
| `imagemagick` | Auto-resize large screenshots (optional) |

```bash
sudo pacman -S grim slurp wl-clipboard curl jq imagemagick
```

## Installation

### Arch package

Install the package from the [AUR](https://aur.archlinux.org/packages/noctalia-plugin-screenshot-ocr):

```bash
yay -S noctalia-plugin-screenshot-ocr
```

Alternatively, install a package from the GitHub release:

```bash
sudo pacman -U noctalia-plugin-screenshot-ocr-*.pkg.tar.zst
```

The plugin installs to `/usr/share/noctalia/plugins/screenshot-ocr`; add it as a `path` plugin source in Noctalia.

### From source

Add the [Daylight](https://github.com/MartianInGreen/Daylight) repository as a plugin source and enable the plugin:

```bash
noctalia msg plugins source add daylight git https://github.com/MartianInGreen/Daylight
noctalia msg plugins enable martianingreen/screenshot-ocr
```

## Setup

1. Get a Mistral API key at [console.mistral.ai/api-keys](https://console.mistral.ai/api-keys)
2. Open Noctalia **Settings → Plugins** and click the gear on **Screenshot OCR (Mistral)**
3. Paste your API key into the settings field
4. Add the widget to your bar with type `martianingreen/screenshot-ocr:capture` (see [Plugin widgets](https://docs.noctalia.dev/noctalia/bar/widgets/#plugin-widgets))

## Usage

Click the camera icon in the bar, select a screen region with slurp, and the OCR'd text lands in your clipboard.
