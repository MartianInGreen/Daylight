--!nonstrict
-- Bar widget: click to open the workspace mirror controls panel. While a
-- mirror is running, a separate pause/resume button appears to the right of the
-- main icon.

local PANEL_ID = "martianingreen/workspace-mirror:controls"

local state = noctalia.state.get("workspace_mirror_state") or {
  phase = "stopped",
  enabled = false,
  process_active = false,
  paused = false,
}

local function tr(key, values)
  return noctalia.tr(key, values)
end

local function workspaceLabel(id)
  for _, workspace in ipairs(state.workspaces or {}) do
    if workspace.id == id then
      local output = workspace.output or "?"
      return output .. " · " .. tostring(workspace.name or "?")
    end
  end
  return id or "?"
end

local function phaseDisplay()
  local phase = state.phase or "stopped"

  if phase == "live" then
    return "screen-share", "primary", tr("widget.tooltip_live", {
      workspace = workspaceLabel(state.selection and state.selection.workspace),
      target = state.selection and state.selection.target or "?",
    })
  elseif phase == "frozen" then
    return "player-pause", "secondary", tr("widget.tooltip_frozen", {
      workspace = workspaceLabel(state.selection and state.selection.workspace),
      target = state.selection and state.selection.target or "?",
    })
  elseif phase == "paused" then
    return "player-pause", "tertiary", tr("widget.tooltip_paused")
  elseif phase == "settling" then
    return "loader-2", "on_surface_variant", tr("widget.tooltip_settling")
  elseif phase == "waiting" then
    return "screen-share", "on_surface_variant", tr("widget.tooltip_waiting")
  elseif phase == "starting" then
    return "loader-2", "on_surface_variant", tr("widget.tooltip_starting")
  elseif phase == "stopping" then
    return "loader-2", "on_surface_variant", tr("widget.tooltip_stopping")
  elseif phase == "error" then
    return "screen-share-off", "error",
      state.message ~= nil and state.message ~= "" and state.message or tr("widget.tooltip_error")
  end
  return "screen-share", "on_surface", tr("widget.tooltip_stopped")
end

function onPauseClick()
  if state.enabled ~= true or state.process_active ~= true then
    return
  end
  noctalia.state.set("workspace_mirror_request", { action = "toggle-pause" })
  return true
end

local function render()
  local glyphName, glyphColor, tooltip = phaseDisplay()
  local children = {
    ui.glyph({ name = glyphName, color = glyphColor }),
  }

  if state.process_active == true then
    local paused = state.paused == true
    table.insert(children, ui.button({
      glyph = if paused then "player-play" else "player-pause",
      variant = "ghost",
      controlSize = "sm",
      tooltip = if paused then tr("panel.resume") else tr("panel.pause"),
      onClick = "onPauseClick",
    }))
  end

  local container = if barWidget.isVertical() then ui.column else ui.row
  barWidget.render(container({ gap = 4, align = "center" }, children))
  barWidget.setTooltip(tooltip)
end

noctalia.state.watch("workspace_mirror_state", function(value)
  if type(value) == "table" then
    state = value
    render()
  end
end)

function update()
  local current = noctalia.state.get("workspace_mirror_state")
  if type(current) == "table" then
    state = current
  end
  render()
end

function onClick()
  noctalia.togglePanel(PANEL_ID)
end

noctalia.setUpdateInterval(1000)
render()
