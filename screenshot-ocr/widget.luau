--!nonstrict
-- Bar widget: click -> region screenshot -> Mistral OCR -> clipboard.

barWidget.setGlyph("text-scan-2")
barWidget.setTooltip("Screenshot OCR")

function onClick()
  local key = noctalia.getConfig("mistral_api_key") or ""
  key = string.gsub(key, "^%s*(.-)%s*$", "%1")
  if key == "" then
    noctalia.notifyError("Screenshot OCR", "Set your Mistral API key in Settings -> Plugins first.")
    return
  end

  -- Processes do not run from the plugin directory, so the script path must be absolute.
  local dir = noctalia.pluginDir()
  if not dir then
    noctalia.notifyError("Screenshot OCR", "Could not resolve the plugin directory")
    return
  end
  local script = dir .. "/scripts/screenshot-ocr.sh"

  -- Detached run: slurp waits on the user, which can outlast a captured process's
  -- time limit. The script reports success and failure itself via notify-send.
  -- Argument-array form: no shell parsing of the key or paths.
  local ok = noctalia.runAsync({ "env", "SCREENSHOT_OCR_NOTIFY=1", "bash", script, key })
  if not ok then
    noctalia.notifyError("Screenshot OCR", "Could not start the OCR script")
  end
end
