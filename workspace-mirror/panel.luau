--!nonstrict
-- Workspace Mirror panel: choose an Umbriel workspace and a destination
-- monitor, then start or stop mirroring it.

local requestSerial = 0
local opened = false
local render

local state = noctalia.state.get("workspace_mirror_state")
  or {
    phase = "stopped",
    enabled = false,
    available = noctalia.commandExists("wl-mirror"),
    workspaces = {},
    outputs = {},
    message = "",
  }

local selectedWorkspaceId = state.selection and state.selection.workspace or nil
local selectedTarget = state.selection and state.selection.target or nil
local windowMode = false
local selectedIds = {}
local windows = {}
local loading = false

local function refreshWindows()
  if loading then return end
  loading = true
  local started = noctalia.runAsync({ "umbriel", "windows", "--json" }, function(result)
    loading = false
    local list = result.exitCode == 0 and noctalia.json.decode(result.stdout) or nil
    windows = if type(list) == "table" then list else {}
    if opened then render() end
  end, 2000)
  if not started then
    windows = {}
    loading = false
  end
end

local function selectedWindows()
  local ids = {}
  for _, window in ipairs(windows) do
    if window.workspace == selectedWorkspaceId and selectedIds[window.id] then
      table.insert(ids, window.id)
    end
  end
  return ids
end

local function tr(key, values)
  return noctalia.tr(key, values)
end

local function workspaceList()
  local list = {}
  for _, workspace in ipairs(state.workspaces or {}) do
    table.insert(list, workspace)
  end
  table.sort(list, function(left, right)
    local leftOutput = left.output or ""
    local rightOutput = right.output or ""
    if leftOutput ~= rightOutput then
      return leftOutput < rightOutput
    end
    if (left.index or 0) ~= (right.index or 0) then
      return (left.index or 0) < (right.index or 0)
    end
    return tostring(left.id) < tostring(right.id)
  end)
  return list
end

local function workspaceLabel(workspace)
  local activity = if workspace.active == true then tr("panel.workspace_active") else tr("panel.workspace_inactive")
  return string.format(
    "%s · %s (%s)",
    workspace.output or "?",
    tostring(workspace.name or "?"),
    activity
  )
end

local function workspaceIndex(list, id)
  for index, workspace in ipairs(list) do
    if workspace.id == id then
      return index - 1
    end
  end
  return -1
end

local function findWorkspace(id)
  for _, workspace in ipairs(state.workspaces or {}) do
    if workspace.id == id then
      return workspace
    end
  end
  return nil
end

local function findOutput(name)
  for _, output in ipairs(state.outputs or {}) do
    if output.name == name then
      return output
    end
  end
  return nil
end

local function outputLabel(output)
  local description = output.description or ""
  if description == "" or description == output.name then
    return output.name
  end
  return output.name .. " — " .. description
end

local function destinationList()
  local list = {}
  local workspace = findWorkspace(selectedWorkspaceId)
  local sourceOutput = workspace and workspace.output or nil
  for _, output in ipairs(state.outputs or {}) do
    if output.name ~= sourceOutput then
      table.insert(list, output)
    end
  end
  return list
end

local function destinationIndex(list, name)
  for index, output in ipairs(list) do
    if output.name == name then
      return index - 1
    end
  end
  return -1
end

local function reconcileSelections()
  local workspaces = workspaceList()
  if workspaceIndex(workspaces, selectedWorkspaceId) < 0 then
    selectedWorkspaceId = workspaces[1] and workspaces[1].id or nil
  end

  local destinations = destinationList()
  if destinationIndex(destinations, selectedTarget) < 0 then
    selectedTarget = destinations[1] and destinations[1].name or nil
  end
end

local function phaseDetails()
  local phase = state.phase or "stopped"
  if phase == "live" then
    return tr("panel.status.live_title"),
      tr(if windowMode then "panel.status.windows_live" else "panel.status.live_message", {
        source = state.source_output or "?",
        target = state.selection and state.selection.target or "?",
      }),
      "primary",
      "screen-share"
  elseif phase == "frozen" then
    return tr("panel.status.frozen_title"),
      tr("panel.status.frozen_message", {
        target = state.selection and state.selection.target or "?",
      }),
      "secondary",
      "player-pause"
  elseif phase == "paused" then
    return tr("panel.status.paused_title"),
      tr("panel.status.paused_message"),
      "tertiary",
      "player-pause"
  elseif phase == "settling" then
    return tr("panel.status.settling_title"),
      tr("panel.status.settling_message"),
      "on_surface_variant",
      "loader-2"
  elseif phase == "waiting" then
    return tr("panel.status.waiting_title"),
      state.message ~= nil and state.message ~= "" and state.message or tr("panel.status.waiting_message"),
      "on_surface_variant",
      "screen-share"
  elseif phase == "starting" then
    return tr("panel.status.starting_title"),
      tr("panel.status.starting_message"),
      "on_surface_variant",
      "loader-2"
  elseif phase == "stopping" then
    return tr("panel.status.stopping_title"),
      tr("panel.status.stopping_message"),
      "on_surface_variant",
      "loader-2"
  elseif phase == "error" then
    local message = state.message
    if message == nil or message == "" then
      message = tr("panel.status.error_message")
    end
    return tr("panel.status.error_title"), message, "error", "alert-circle"
  end
  return tr("panel.status.stopped_title"),
    tr("panel.status.stopped_message"),
    "on_surface_variant",
    "screen-share"
end

local function section(title, control)
  return ui.column({ gap = 7 }, {
    ui.label({
      text = title,
      fontWeight = "medium",
      color = "on_surface_variant",
    }),
    control,
  })
end

render = function()
  reconcileSelections()

  local workspaces = workspaceList()
  local destinations = destinationList()
  local workspaceLabels = {}
  for _, workspace in ipairs(workspaces) do
    table.insert(workspaceLabels, workspaceLabel(workspace))
  end
  local destinationLabels = {}
  for _, output in ipairs(destinations) do
    table.insert(destinationLabels, outputLabel(output))
  end

  local phase = state.phase or "stopped"
  local active = state.enabled == true
  local busy = phase == "starting" or phase == "stopping"
  local available = state.available ~= false
  local selectedWorkspace = findWorkspace(selectedWorkspaceId)
  local selectedOutput = findOutput(selectedTarget)
  local validPair = selectedWorkspace ~= nil
    and selectedOutput ~= nil
    and selectedWorkspace.output ~= selectedOutput.name

  local stateTitle, stateMessage, stateColor, stateGlyph = phaseDetails()
  local actionText = tr("panel.start")
  local actionGlyph = "player-play"
  local actionVariant = "primary"
  if active then
    actionText = if phase == "starting" then tr("panel.starting")
      elseif phase == "stopping" then tr("panel.stopping")
      else tr("panel.stop")
    actionGlyph = if busy then "loader-2" else "player-stop"
    actionVariant = "destructive"
  end
  local hasSelection = not windowMode or (not loading and #selectedWindows() > 0)
  local canToggle = not busy and (active or (available and validPair and hasSelection))

  local hint = nil
  if not available then
    if state.command_available == false then
      hint = tr("panel.status.missing")
    elseif state.compositor_available == false then
      hint = tr("panel.status.missing_compositor")
    elseif state.message ~= nil and state.message ~= "" then
      hint = state.message
    else
      hint = tr("panel.status.error_message")
    end
  elseif #workspaces == 0 then
    hint = tr("panel.no_workspace")
  elseif #destinations == 0 then
    hint = tr("panel.status.target_missing")
  elseif not active and not validPair then
    hint = tr("panel.status.invalid_pair")
  end

  local children = {
    ui.row({ align = "center", justify = "space_between", gap = 8 }, {
      ui.row({ align = "center", gap = 9, flexGrow = 1 }, {
        ui.glyph({ name = "screen-share", size = 18, color = "primary" }),
        ui.column({ gap = 2, flexGrow = 1 }, {
          ui.label({
            text = tr("title"),
            fontSize = 16,
            fontWeight = "bold",
            color = "on_surface",
          }),
          ui.label({
            text = tr("panel.subtitle"),
            color = "on_surface_variant",
            fontSize = 11,
            maxLines = 2,
          }),
        }),
      }),
      ui.button({
        glyph = "close",
        variant = "ghost",
        tooltip = tr("panel.close"),
        onClick = "onCloseClicked",
      }),
    }),
    section(
      tr("panel.source_workspace"),
      ui.select({
        key = "workspace-select",
        options = workspaceLabels,
        selectedIndex = workspaceIndex(workspaces, selectedWorkspaceId),
        placeholder = tr("panel.no_workspace"),
        controlSize = "md",
        enabled = not busy and not active and #workspaces > 0,
        onChange = "onWorkspaceChanged",
      })
    ),
    section(
      tr("panel.destination_monitor"),
      ui.select({
        key = "destination-select",
        options = destinationLabels,
        selectedIndex = destinationIndex(destinations, selectedTarget),
        placeholder = tr("panel.choose_monitor"),
        controlSize = "md",
        enabled = not busy and not active and #destinations > 0,
        onChange = "onDestinationChanged",
      })
    ),
    ui.row({
      align = "center",
      gap = 9,
      fill = "surface_container/0.45",
      radius = 9,
      padding = 10,
    }, {
      ui.glyph({ name = stateGlyph, size = 17, color = stateColor }),
      ui.column({ gap = 2, flexGrow = 1 }, {
        ui.label({ text = stateTitle, fontWeight = "medium", color = stateColor }),
        ui.label({
          text = stateMessage,
          color = "on_surface_variant",
          maxLines = 3,
        }),
      }),
    }),
  }

  table.insert(children, 3, ui.select({
    key = "capture-mode",
    options = { tr("panel.whole"), tr("panel.specific") },
    selectedIndex = if windowMode then 1 else 0,
    enabled = not active and not busy,
    onChange = "onModeChanged",
  }))
  if windowMode then
    local rows = {}
    for _, window in ipairs(windows) do
      local id = window.id
      if window.workspace == selectedWorkspaceId and type(id) == "string" and (not active or selectedIds[id]) then
        local label = (window.app_id or "") .. " — " .. (window.title or id)
        table.insert(rows, ui.button({
          key = "window:" .. id,
          text = label,
          tooltip = label,
          glyph = if selectedIds[id] then "square-check" else "square",
          variant = if selectedIds[id] then "primary" else "ghost",
          enabled = not active and not busy and not loading,
          onClick = function()
            selectedIds[id] = not selectedIds[id]
            render()
          end,
        }))
      end
    end
    if #rows == 0 then
      table.insert(rows, ui.label({ text = tr("panel.no_windows") }))
    end
    table.insert(children, 4, ui.scroll({ key = "windows", gap = 4, flexGrow = 1 }, rows))
    if not active then
      table.insert(children, 5, ui.button({
        text = tr("panel.refresh"), variant = "ghost", enabled = not loading,
        onClick = function() refreshWindows() render() end,
      }))
    end
  end

  if hint ~= nil then
    table.insert(children, ui.label({
      text = hint,
      color = if available then "on_surface_variant" else "error",
      fontSize = 11,
      maxLines = 3,
    }))
  end

  if active then
    local paused = state.paused == true
    local canPause = not busy and state.process_active == true
    table.insert(
      children,
      ui.row({ gap = 8, align = "center" }, {
        ui.button({
          text = if paused then tr("panel.resume") else tr("panel.pause"),
          glyph = if paused then "player-play" else "player-pause",
          variant = "outline",
          controlSize = "lg",
          flexGrow = 1,
          enabled = canPause,
          onClick = "onTogglePause",
        }),
        ui.button({
          text = actionText,
          glyph = actionGlyph,
          variant = actionVariant,
          controlSize = "lg",
          flexGrow = 1,
          enabled = canToggle,
          onClick = "onToggleMirroring",
        }),
      })
    )
  else
    table.insert(
      children,
      ui.button({
        text = actionText,
        glyph = actionGlyph,
        variant = actionVariant,
        controlSize = "lg",
        enabled = canToggle,
        onClick = "onToggleMirroring",
      })
    )
  end

  panel.render(ui.column({ flexGrow = 1, gap = 14 }, children))
end

local function syncFromState(value)
  if type(value) ~= "table" then
    return
  end
  state = value
  if state.selection ~= nil then
    windowMode = state.selection.windows ~= nil
    selectedIds = {}
    for _, id in ipairs(state.selection.windows or {}) do
      selectedIds[id] = true
    end
    if type(state.selection.workspace) == "string" then
      selectedWorkspaceId = state.selection.workspace
    end
    if type(state.selection.target) == "string" then
      selectedTarget = state.selection.target
    end
  end
end

noctalia.state.watch("workspace_mirror_state", function(value)
  if type(value) ~= "table" then
    return
  end
  state = value
  if opened then
    render()
  end
end)

function onOpen(_context)
  opened = true
  syncFromState(noctalia.state.get("workspace_mirror_state"))
  if windowMode then refreshWindows() end
  render()
end

function onClose()
  opened = false
end

function onCloseClicked()
  panel.close()
end

function onModeChanged(index)
  windowMode = tonumber(index) == 1
  if windowMode then refreshWindows() end
  render()
end

function onWorkspaceChanged(index, _text)
  local list = workspaceList()
  local selected = list[(tonumber(index) or -1) + 1]
  if selected == nil then
    return
  end
  selectedIds = {}
  selectedWorkspaceId = selected.id
  if windowMode then refreshWindows() end
  selectedTarget = nil
  reconcileSelections()
  render()
end

function onDestinationChanged(index, _text)
  local list = destinationList()
  local selected = list[(tonumber(index) or -1) + 1]
  if selected == nil then
    return
  end
  selectedTarget = selected.name
  render()
end

function onTogglePause()
  if state.enabled ~= true or state.process_active ~= true then
    return
  end
  requestSerial += 1
  noctalia.state.set("workspace_mirror_request", {
    action = "toggle-pause",
    serial = requestSerial,
  })
end

function onToggleMirroring()
  local phase = state.phase or "stopped"

  if state.enabled == true then
    requestSerial += 1
    state.phase = "stopping"
    state.message = tr("panel.status.stopping_message")
    render()
    noctalia.state.set("workspace_mirror_request", {
      action = "stop",
      serial = requestSerial,
    })
    return
  end

  if phase == "starting" or phase == "stopping" then
    return
  end

  local workspace = findWorkspace(selectedWorkspaceId)
  local output = findOutput(selectedTarget)
  if workspace == nil or output == nil or workspace.output == output.name then
    noctalia.notifyError(tr("title"), tr("panel.status.invalid_pair"))
    return
  end

  local ids = if windowMode then selectedWindows() else nil
  if windowMode and (loading or #ids == 0) then return end
  requestSerial += 1
  noctalia.state.set("workspace_mirror_request", {
    action = "start",
    mode = if windowMode then "windows" else "workspace",
    windows = ids,
    workspace = selectedWorkspaceId,
    target = selectedTarget,
    serial = requestSerial,
  })
end
