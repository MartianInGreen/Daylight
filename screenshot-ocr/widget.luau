--!nonstrict
-- Bar widget: click -> region screenshot -> Mistral OCR -> clipboard.

local running = false

local function idle()
  barWidget.setGlyph("text-scan-2")
  barWidget.setTooltip("Screenshot OCR")
end

function update()
  if not running then idle() end
end

function onClick()
  if running then return end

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

  -- Argument-array form: no shell parsing of the key or paths.
  local ok = noctalia.runAsync({ "bash", script, key }, function(result)
    running = false
    idle()
    if result.exitCode == 0 then
      local text = result.stdout or ""
      noctalia.notify("Screenshot OCR", "Copied " .. tostring(#text) .. " characters to the clipboard")
    else
      local msg = string.gsub(result.stderr or "", "%s+$", "")
      if msg == "" then msg = "OCR failed" end
      noctalia.notifyError("Screenshot OCR", msg)
    end
  end)

  if ok then
    running = true
    barWidget.setGlyph("loader")
    barWidget.setTooltip("Select a region...")
  else
    noctalia.notifyError("Screenshot OCR", "Could not start the OCR script")
  end
end
