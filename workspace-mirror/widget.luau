--!nonstrict
-- Bar widget: click to open the workspace mirror controls panel.

local PANEL_ID = "martianingreen/workspace-mirror:controls"

local state = noctalia.state.get("workspace_mirror_state") or {
  phase = "stopped",
  enabled = false,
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

local function render()
  local phase = state.phase or "stopped"

  barWidget.setText("")
  if phase == "live" then
    barWidget.setGlyph("screen-share")
    barWidget.setGlyphColor("primary")
    barWidget.setTooltip(tr("widget.tooltip_live", {
      workspace = workspaceLabel(state.selection and state.selection.workspace),
      target = state.selection and state.selection.target or "?",
    }))
  elseif phase == "frozen" then
    barWidget.setGlyph("player-pause")
    barWidget.setGlyphColor("secondary")
    barWidget.setTooltip(tr("widget.tooltip_frozen", {
      workspace = workspaceLabel(state.selection and state.selection.workspace),
      target = state.selection and state.selection.target or "?",
    }))
  elseif phase == "paused" then
    barWidget.setGlyph("player-pause")
    barWidget.setGlyphColor("tertiary")
    barWidget.setTooltip(tr("widget.tooltip_paused"))
  elseif phase == "settling" then
    barWidget.setGlyph("loader-2")
    barWidget.setGlyphColor("on_surface_variant")
    barWidget.setTooltip(tr("widget.tooltip_settling"))
  elseif phase == "waiting" then
    barWidget.setGlyph("screen-share")
    barWidget.setGlyphColor("on_surface_variant")
    barWidget.setTooltip(tr("widget.tooltip_waiting"))
  elseif phase == "starting" then
    barWidget.setGlyph("loader-2")
    barWidget.setGlyphColor("on_surface_variant")
    barWidget.setTooltip(tr("widget.tooltip_starting"))
  elseif phase == "stopping" then
    barWidget.setGlyph("loader-2")
    barWidget.setGlyphColor("on_surface_variant")
    barWidget.setTooltip(tr("widget.tooltip_stopping"))
  elseif phase == "error" then
    barWidget.setGlyph("screen-share-off")
    barWidget.setGlyphColor("error")
    barWidget.setTooltip(
      state.message ~= nil and state.message ~= "" and state.message or tr("widget.tooltip_error")
    )
  else
    barWidget.setGlyph("screen-share")
    barWidget.setGlyphColor("on_surface")
    barWidget.setTooltip(tr("widget.tooltip_stopped"))
  end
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

function onMiddleClick()
  if state.enabled ~= true or state.process_active ~= true then
    return
  end
  noctalia.state.set("workspace_mirror_request", { action = "toggle-pause" })
end

noctalia.setUpdateInterval(1000)
render()
