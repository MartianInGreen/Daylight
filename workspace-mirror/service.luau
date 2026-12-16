--!nonstrict
-- Workspace Mirror service.
--
-- Watches Umbriel's workspace list through noctalia.compositor.subscribe and
-- runs at most one wl-mirror instance. While the selected workspace is active,
-- wl-mirror captures its output live. When the workspace is no longer active,
-- the mirror is frozen so the destination keeps the last frame; it unfreezes
-- when the workspace is active again. The mirror process is stopped only when
-- the user turns the rule off, the destination disappears, or the source
-- output changes.

local DATA_DIR = noctalia.pluginDataDir()
local PLUGIN_DIR = noctalia.pluginDir()
local SCRIPT = PLUGIN_DIR and (PLUGIN_DIR .. "/scripts/mirror.sh") or nil
local SELECTION_FILE = DATA_DIR and (DATA_DIR .. "/selection.json") or nil
local RUN_FILE = DATA_DIR and (DATA_DIR .. "/mirror.run") or nil
local FROZEN_FILE = DATA_DIR and (DATA_DIR .. "/frozen") or nil
local ERROR_FILE = DATA_DIR and (DATA_DIR .. "/mirror.stderr") or nil
local CTL_FILE = DATA_DIR and (DATA_DIR .. "/mirror.ctl") or nil
local ANIMATION_MARKER = DATA_DIR and (DATA_DIR .. "/animation-suppressed") or nil
local CAPTURE_FLAG = DATA_DIR and (DATA_DIR .. "/capture.enabled") or nil
local SNAPSHOT_DIR = "/tmp/noctalia-workspace-mirror"
local SNAPSHOT_PATH_FILE = SNAPSHOT_DIR .. "/snapshot.path"

local commandAvailable = noctalia.commandExists("wl-mirror") and noctalia.commandExists("bash")
local compositorAvailable = noctalia.compositor.name() == "umbriel"

local workspaces = {}
local outputs = {}
-- nil means whole workspace. An empty window list must never mean that.
local selection = { workspace = nil, target = nil, windows = nil }
local windowProcess = false

local function validWindows(ids)
  if type(ids) ~= "table" or #ids == 0 then
    return false
  end
  for _, id in ipairs(ids) do
    if type(id) ~= "string" or not string.match(id, "^[%w_-]+$") then
      return false
    end
  end
  return true
end
local enabled = false
local processActive = false
local currentSource = nil
local currentTarget = nil
local stopRequested = false
local restartAfterStop = false
local frozenDesired = false
local processReady = false
local manualPaused = false
local settling = false
local unfreezeGeneration = 0
local phase = "stopped"
local message = ""
local notifiedError = false
local animationSuppressed = false
local captureFlagOn = false
local layerShown = false
local layerOutput = nil
local overlayWidth = 0
local overlayHeight = 0
local overlayVisible = false
local reconcile

local function tr(key, values)
  return noctalia.tr(key, values)
end

local function shellQuote(value)
  return "'" .. string.gsub(tostring(value), "'", "'\\''") .. "'"
end

local function findWorkspace(id)
  if id == nil then
    return nil
  end
  for _, workspace in ipairs(workspaces) do
    if workspace.id == id then
      return workspace
    end
  end
  return nil
end

local function outputConnected(name)
  if name == nil then
    return false
  end
  for _, output in ipairs(outputs) do
    if output.name == name then
      return true
    end
  end
  return false
end

local function refreshOutputs()
  local list = noctalia.outputs() or {}
  local nextOutputs = {}
  for _, output in ipairs(list) do
    if type(output.name) == "string" and output.name ~= "" then
      table.insert(nextOutputs, {
        name = output.name,
        description = output.description or "",
      })
    end
  end
  table.sort(nextOutputs, function(left, right)
    return left.name < right.name
  end)
  outputs = nextOutputs
end

local function animationSuppressionEnabled()
  return noctalia.getConfig("disable_switch_animation") ~= false
end

local function runUmbrielConfig(args)
  local started = noctalia.runAsync({ "umbriel", "config", unpack(args) }, function(result)
    if result.exitCode ~= 0 then
      noctalia.log("workspace-mirror: umbriel config " .. tostring(args[1]) .. " failed: " .. tostring(result.stderr or ""))
    end
  end, 2000)
  if not started then
    noctalia.log("workspace-mirror: could not start umbriel config")
  end
end

local function setAnimationSuppressed(value)
  if not animationSuppressionEnabled() then
    value = false
  end
  if value == animationSuppressed then
    return
  end
  animationSuppressed = value
  if ANIMATION_MARKER ~= nil then
    if value then
      noctalia.writeFile(ANIMATION_MARKER, "1\n")
    else
      noctalia.removeFile(ANIMATION_MARKER)
    end
  end
  if value then
    runUmbrielConfig({ "set", "animation.workspaces.enabled", "false" })
  else
    runUmbrielConfig({ "unset", "animation.workspaces.enabled" })
  end
end

local function latestSnapshotPath()
  if SNAPSHOT_PATH_FILE == nil then
    return ""
  end
  local raw = noctalia.readFile(SNAPSHOT_PATH_FILE)
  if raw == nil then
    return ""
  end
  local path = noctalia.string.trim(raw)
  if path == "" or not noctalia.fileExists(path) then
    return ""
  end
  return path
end

local function setCaptureEnabled(value)
  if CAPTURE_FLAG == nil then
    return
  end
  if value then
    noctalia.writeFile(CAPTURE_FLAG, "1\n")
    captureFlagOn = true
  else
    noctalia.removeFile(CAPTURE_FLAG)
    captureFlagOn = false
  end
end

local function publishOverlay(visible)
  local path = if visible and not windowProcess then latestSnapshotPath() else ""
  local actual = visible == true and path ~= ""
  overlayVisible = actual
  noctalia.state.set("workspace_mirror_freeze", {
    visible = actual,
    path = path,
    width = overlayWidth,
    height = overlayHeight,
    token = noctalia.nowMs(),
  })
end

local function configureLayer(target)
  noctalia.layer.configure("freeze", {
    output = target,
    layer = "overlay",
    anchors = { "top", "bottom", "left", "right" },
    margins = { top = 0, right = 0, bottom = 0, left = 0 },
    exclusiveZone = -1,
    keyboard = "none",
    clickThrough = true,
  })
  layerOutput = target
  if not layerShown then
    noctalia.layer.show("freeze")
    layerShown = true
  end
  publishOverlay(false)
  noctalia.runAsync({ "umbriel", "outputs", "--json" }, function(result)
    if result.exitCode ~= 0 then
      return
    end
    local decoded = noctalia.json.decode(result.stdout)
    if type(decoded) ~= "table" then
      return
    end
    for _, output in ipairs(decoded) do
      if output.name == target and type(output.logical_size) == "table" then
        overlayWidth = tonumber(output.logical_size.width) or 0
        overlayHeight = tonumber(output.logical_size.height) or 0
        publishOverlay(overlayVisible)
        return
      end
    end
  end, 2000)
end

local function hideLayer()
  publishOverlay(false)
  if layerShown then
    noctalia.layer.hide("freeze")
    layerShown = false
    layerOutput = nil
  end
end

local function publish()
  noctalia.state.set("workspace_mirror_state", {
    available = commandAvailable and compositorAvailable and DATA_DIR ~= nil and SCRIPT ~= nil,
    command_available = commandAvailable,
    compositor_available = compositorAvailable,
    phase = phase,
    enabled = enabled,
    message = message or "",
    selection = {
      workspace = selection.workspace,
      target = selection.target,
      windows = selection.windows,
    },
    workspaces = workspaces,
    outputs = outputs,
    source_output = currentSource,
    paused = manualPaused,
    process_active = processActive,
  })
  local shouldCapture = not windowProcess and enabled
    and processActive
    and processReady
    and not manualPaused
    and not frozenDesired
    and phase == "live"
  if CAPTURE_FLAG ~= nil and shouldCapture ~= captureFlagOn then
    captureFlagOn = shouldCapture
    if shouldCapture then
      noctalia.writeFile(CAPTURE_FLAG, "1\n")
    else
      noctalia.removeFile(CAPTURE_FLAG)
    end
  end
end

local function saveSelection()
  if SELECTION_FILE == nil then
    return
  end
  noctalia.writeFile(
    SELECTION_FILE,
    noctalia.json.encode({
      workspace = selection.workspace,
      target = selection.target,
      windows = selection.windows,
      enabled = enabled,
      paused = manualPaused,
    })
  )
end

local function loadSelection()
  if SELECTION_FILE == nil then
    return
  end
  local raw = noctalia.readFile(SELECTION_FILE)
  if raw == nil or raw == "" then
    return
  end
  local decoded = noctalia.json.decode(raw)
  if type(decoded) ~= "table" then
    return
  end
  if type(decoded.workspace) == "string" and decoded.workspace ~= "" then
    selection.workspace = decoded.workspace
  end
  if type(decoded.target) == "string" and decoded.target ~= "" then
    selection.target = decoded.target
  end
  if decoded.windows ~= nil then
    selection.windows = if validWindows(decoded.windows) then decoded.windows else {}
  end
  enabled = decoded.enabled == true and (selection.windows == nil or validWindows(selection.windows))
  manualPaused = enabled and decoded.paused == true
end

local function writeFrozenMarker(value)
  if FROZEN_FILE ~= nil then
    noctalia.writeFile(FROZEN_FILE, if value then "1\n" else "0\n")
  end
end

-- Write an option line straight into wl-mirror's stdin FIFO. This is spawned
-- without a shell parse of user data (only the fixed option and data path are
-- quoted), and takes a few milliseconds so a workspace switch can beat the
-- first animation frame instead of freezing halfway through it.
local function sendControl(option)
  -- Window capture reads the frozen marker directly; it has no FIFO.
  if windowProcess or CTL_FILE == nil then
    return false
  end
  local command = "printf '%s\\n' "
    .. shellQuote(option)
    .. " > "
    .. shellQuote(CTL_FILE)
  local started = noctalia.runAsync({ "sh", "-c", command }, function(result)
    if result.exitCode ~= 0 then
      noctalia.log("workspace-mirror: stream command failed: " .. tostring(result.stderr or ""))
    end
  end, 1000)
  if not started then
    noctalia.log("workspace-mirror: could not start stream command")
  end
  return started
end

local function setFrozenDesired(value, immediate)
  frozenDesired = value
  writeFrozenMarker(value)
  if immediate and processActive and processReady then
    sendControl(if value then "--freeze" else "--unfreeze")
  end
end

local function unfreezeDelayMs()
  local value = tonumber(noctalia.getConfig("unfreeze_delay_ms"))
  if value == nil then
    return 500
  end
  return math.clamp(math.floor(value), 0, 3000)
end

local function cancelUnfreeze()
  settling = false
  unfreezeGeneration += 1
end

local function unfreezeNow()
  cancelUnfreeze()
  setFrozenDesired(false, true)
  publishOverlay(false)
  phase = "live"
  message = tr("service.live")
  publish()
end

local function scheduleUnfreeze(delay)
  if settling then
    return
  end
  settling = true
  unfreezeGeneration += 1
  local token = unfreezeGeneration
  phase = "settling"
  message = tr("service.settling")
  publish()
  if delay <= 0 then
    unfreezeNow()
    return
  end
  local started = noctalia.runAsync({ "sleep", string.format("%.3f", delay / 1000) }, function(_result)
    if token ~= unfreezeGeneration or not settling then
      return
    end
    settling = false
    if not enabled or not processActive or manualPaused or stopRequested then
      return
    end
    local workspace = findWorkspace(selection.workspace)
    local activeOutput = workspace ~= nil and workspace.output or nil
    if workspace ~= nil
      and workspace.active == true
      and activeOutput ~= selection.target
      and currentSource == activeOutput
      and currentTarget == selection.target
    then
      setFrozenDesired(false, true)
      publishOverlay(false)
      phase = "live"
      message = tr("service.live")
      publish()
    else
      reconcile()
    end
  end, delay + 2000)
  if not started then
    unfreezeNow()
  end
end

local function cleanupRuntimeFiles(keepFrozen)
  if RUN_FILE ~= nil then
    noctalia.removeFile(RUN_FILE)
  end
  if CTL_FILE ~= nil then
    noctalia.removeFile(CTL_FILE)
  end
  if ERROR_FILE ~= nil then
    noctalia.removeFile(ERROR_FILE)
  end
  if not keepFrozen and FROZEN_FILE ~= nil then
    noctalia.removeFile(FROZEN_FILE)
  end
end

local function readError(fallback)
  if ERROR_FILE == nil then
    return fallback
  end
  local text = noctalia.string.trim(noctalia.readFile(ERROR_FILE) or "")
  if text == "" then
    return fallback
  end
  return string.match(text, "[^\n]+") or text
end

local function notifyErrorOnce(text)
  if notifiedError then
    return
  end
  notifiedError = true
  noctalia.notifyError(tr("title"), text)
end

local function handleStreamLine(raw)
  local line = noctalia.string.trim(raw or "")

  -- A failed/closed window grid must not restart on the next workspace event.
  if windowProcess and not stopRequested and (line:match("^failed:") or line:match("^exited:")) then
    enabled = false
    manualPaused = false
    saveSelection()
    notifyErrorOnce(readError(tr("service.failed")))
  end

  if line == "started" then
    processReady = true
    if processActive and enabled and not stopRequested then
      if manualPaused and not frozenDesired then
        setFrozenDesired(true, true)
      elseif frozenDesired then
        sendControl("--freeze")
      end
      if manualPaused then
        publishOverlay(false)
        phase = "paused"
        message = tr("service.paused")
      else
        publishOverlay(frozenDesired)
        phase = if frozenDesired then "frozen" else "live"
        message = if frozenDesired then tr("service.frozen") else tr("service.live")
      end
      notifiedError = false
      publish()
    end
  elseif line == "stopped" then
    processActive = false
    processReady = false
    cancelUnfreeze()
    currentSource = nil
    currentTarget = nil
    stopRequested = false
    restartAfterStop = false
    if enabled then
      reconcile()
    else
      phase = "stopped"
      message = tr("service.stopped")
      setFrozenDesired(false, false)
      cleanupRuntimeFiles(false)
      publish()
    end
  elseif string.match(line, "^failed:") ~= nil then
    processActive = false
    processReady = false
    cancelUnfreeze()
    currentSource = nil
    currentTarget = nil
    stopRequested = false
    restartAfterStop = false
    phase = "error"
    message = readError(tr("service.failed"))
    setFrozenDesired(false, false)
    cleanupRuntimeFiles(false)
    publish()
    if enabled then
      notifyErrorOnce(message)
    end
  elseif string.match(line, "^exited:") ~= nil then
    local code = tonumber(string.match(line, "^exited:(%d+)$")) or -1
    local wasStopping = stopRequested
    processActive = false
    processReady = false
    cancelUnfreeze()
    currentSource = nil
    currentTarget = nil
    stopRequested = false
    restartAfterStop = false
    if wasStopping and not enabled then
      phase = "stopped"
      message = tr("service.stopped")
      setFrozenDesired(false, false)
      cleanupRuntimeFiles(false)
      publish()
    else
      phase = "error"
      message = readError(tr("service.exited", { code = code }))
      setFrozenDesired(false, false)
      cleanupRuntimeFiles(false)
      publish()
      if enabled then
        notifyErrorOnce(message)
      end
    end
  end
end

local function startProcess(source, target)
  if not commandAvailable then
    phase = "error"
    message = tr("service.missing_wl_mirror")
    publish()
    return
  end
  if not compositorAvailable then
    phase = "error"
    message = tr("service.missing_compositor")
    publish()
    return
  end
  if DATA_DIR == nil or SCRIPT == nil or RUN_FILE == nil or FROZEN_FILE == nil then
    phase = "error"
    message = tr("service.data_unavailable")
    publish()
    return
  end
  if processActive then
    return
  end

  local ok, err = noctalia.writeFile(RUN_FILE, tostring(source) .. "\n" .. tostring(target) .. "\n")
  if not ok then
    phase = "error"
    message = err or tr("service.data_unavailable")
    publish()
    return
  end
  if ERROR_FILE ~= nil then
    noctalia.writeFile(ERROR_FILE, "")
  end
  if SNAPSHOT_PATH_FILE ~= nil then
    noctalia.removeFile(SNAPSHOT_PATH_FILE)
  end
  windowProcess = selection.windows ~= nil
  setFrozenDesired(windowProcess and manualPaused, false)
  if windowProcess then
    hideLayer()
  else
    configureLayer(target)
  end

  currentSource = source
  currentTarget = target
  processActive = true
  processReady = false
  stopRequested = false
  restartAfterStop = false
  phase = "starting"
  message = tr("service.starting")
  publish()

  local command = "exec bash "
    .. shellQuote(SCRIPT)
    .. " "
    .. shellQuote(source)
    .. " "
    .. shellQuote(target)
    .. " "
    .. shellQuote(DATA_DIR)
    .. " "
    .. shellQuote(SNAPSHOT_DIR)
  if windowProcess then
    command = "python3 -u " .. shellQuote(PLUGIN_DIR .. "/scripts/windows.py")
      .. " " .. shellQuote(DATA_DIR) .. " " .. shellQuote(target)
      .. " " .. shellQuote(selection.workspace) .. " " .. shellQuote(noctalia.json.encode(selection.windows))
      .. " 2>" .. shellQuote(ERROR_FILE) .. " || echo failed:windows"
  end
  local accepted = noctalia.runStream(command, handleStreamLine)
  if not accepted then
    processActive = false
    processReady = false
    currentSource = nil
    currentTarget = nil
    phase = "error"
    message = tr("service.launch_failed")
    setFrozenDesired(false, false)
    cleanupRuntimeFiles(false)
    publish()
    if enabled then
      notifyErrorOnce(message)
    end
  end
end

local function stopProcess(restart)
  if not processActive then
    if restart and enabled then
      reconcile()
    end
    return
  end
  if stopRequested then
    restartAfterStop = restartAfterStop or restart
    return
  end
  stopRequested = true
  restartAfterStop = restart == true
  phase = "stopping"
  message = tr("service.stopping")
  publish()
  -- Deleting the marker makes the wrapper loop stop wl-mirror and print
  -- "stopped"; the stream callback then reconciles the new state.
  if RUN_FILE ~= nil then
    noctalia.removeFile(RUN_FILE)
  end
end

reconcile = function()
  refreshOutputs()

  if not enabled then
    cancelUnfreeze()
    manualPaused = false
    setAnimationSuppressed(false)
    setCaptureEnabled(false)
    hideLayer()
    if processActive then
      stopProcess(false)
      return
    end
    phase = "stopped"
    message = tr("service.stopped")
    setFrozenDesired(false, false)
    cleanupRuntimeFiles(false)
    publish()
    return
  end

  if not commandAvailable then
    phase = "error"
    message = tr("service.missing_wl_mirror")
    publish()
    return
  end
  if not compositorAvailable then
    phase = "error"
    message = tr("service.missing_compositor")
    publish()
    return
  end
  if DATA_DIR == nil or SCRIPT == nil or RUN_FILE == nil or FROZEN_FILE == nil then
    phase = "error"
    message = tr("service.data_unavailable")
    publish()
    return
  end

  if selection.workspace == nil or selection.target == nil then
    cancelUnfreeze()
    phase = "waiting"
    message = tr("service.waiting")
    publish()
    return
  end

  local targetConnected = outputConnected(selection.target)
  if not targetConnected then
    cancelUnfreeze()
    publishOverlay(false)
    if processActive then
      stopProcess(false)
    else
      phase = "waiting"
      message = tr("service.target_missing")
      publish()
    end
    return
  end

  local workspace = findWorkspace(selection.workspace)
  local activeOutput = workspace ~= nil and workspace.output or nil
  local workspaceActive = workspace ~= nil
    and workspace.active == true
    and activeOutput ~= nil
    and outputConnected(activeOutput)
  local mirrorable = workspaceActive and activeOutput ~= selection.target

  if mirrorable then
    if processActive then
      if stopRequested then
        restartAfterStop = true
        return
      end
      if currentSource == activeOutput and currentTarget == selection.target then
        if manualPaused then
          cancelUnfreeze()
          publishOverlay(false)
          if not frozenDesired then
            setFrozenDesired(true, true)
          end
          phase = "paused"
          message = tr("service.paused")
          publish()
        elseif frozenDesired then
          publishOverlay(true)
          if not settling then
            scheduleUnfreeze(unfreezeDelayMs())
          elseif phase ~= "settling" then
            phase = "settling"
            message = tr("service.settling")
            publish()
          end
        else
          cancelUnfreeze()
          publishOverlay(false)
          if phase ~= "live" and phase ~= "starting" then
            phase = "live"
            message = tr("service.live")
            publish()
          end
        end
      else
        cancelUnfreeze()
        stopProcess(true)
      end
    else
      cancelUnfreeze()
      startProcess(activeOutput, selection.target)
    end
    return
  end

  -- The selected workspace is inactive (or lives on the destination output).
  -- Keep the mirror process alive and freeze its last frame if we already have
  -- one; otherwise simply wait for the workspace to become active.
  cancelUnfreeze()
  if processActive then
    if stopRequested then
      return
    end
    if manualPaused then
      publishOverlay(false)
      if not frozenDesired then
        setFrozenDesired(true, true)
      end
      phase = "paused"
      message = tr("service.paused")
      publish()
    else
      if not frozenDesired then
        setFrozenDesired(true, true)
      end
      publishOverlay(true)
      phase = if workspaceActive and activeOutput == selection.target then "waiting" else "frozen"
      message = if workspaceActive and activeOutput == selection.target
        then tr("service.target_is_source")
        else tr("service.frozen")
      publish()
    end
  else
    phase = "waiting"
    message = if workspaceActive and activeOutput == selection.target
      then tr("service.target_is_source")
      else tr("service.waiting")
    publish()
  end
end

local function onCompositorEvent(event, data)
  if event == "reset" or event == "error" then
    if event == "error" then
      workspaces = {}
      publish()
    end
    return
  end
  if event == "workspaces" and type(data) == "table" then
    workspaces = data
    reconcile()
  end
end

local function togglePause()
  if not enabled then
    return
  end
  manualPaused = not manualPaused
  cancelUnfreeze()
  saveSelection()
  if manualPaused then
    publishOverlay(false)
    if processActive then
      if not frozenDesired then
        setFrozenDesired(true, true)
      end
      phase = "paused"
      message = tr("service.paused")
      publish()
    end
  else
    if processActive and frozenDesired then
      local workspace = findWorkspace(selection.workspace)
      local activeOutput = workspace ~= nil and workspace.output or nil
      if workspace ~= nil
        and workspace.active == true
        and activeOutput ~= selection.target
        and currentSource == activeOutput
        and currentTarget == selection.target
      then
        setFrozenDesired(false, true)
        publishOverlay(false)
      end
    end
    reconcile()
  end
end

noctalia.state.watch("workspace_mirror_request", function(request)
  if type(request) ~= "table" then
    return
  end

  if request.action == "start" then
    if type(request.workspace) ~= "string" or type(request.target) ~= "string" then
      return
    end
    if request.workspace == "" or request.target == "" then
      return
    end
    if request.mode == "windows" then
      if not validWindows(request.windows) then
        return
      end
      selection.windows = request.windows
    elseif request.windows == nil and (request.mode == nil or request.mode == "workspace") then
      selection.windows = nil
    else
      return
    end
    selection.workspace = request.workspace
    selection.target = request.target
    enabled = true
    manualPaused = false
    cancelUnfreeze()
    notifiedError = false
    setAnimationSuppressed(selection.windows == nil)
    saveSelection()
    if processActive then
      stopProcess(true)
    else
      reconcile()
    end
  elseif request.action == "stop" then
    enabled = false
    manualPaused = false
    cancelUnfreeze()
    setAnimationSuppressed(false)
    saveSelection()
    if processActive then
      stopProcess(false)
    else
      phase = "stopped"
      message = tr("service.stopped")
      setFrozenDesired(false, false)
      cleanupRuntimeFiles(false)
      publish()
    end
  elseif request.action == "toggle-pause" then
    togglePause()
  end
end)

function onIpc(event, _payload)
  if event == "toggle-pause" then
    togglePause()
  end
end


function onOutputsChanged()
  refreshOutputs()
  reconcile()
end

function onSuspend()
  -- Keep the frame and process; themes/compositor may freeze output captures
  -- while suspended and resume cleanly on wake.
end

function onResume()
  refreshOutputs()
  reconcile()
end

function onExit()
  setCaptureEnabled(false)
  hideLayer()
  setAnimationSuppressed(false)
  if RUN_FILE ~= nil then
    noctalia.removeFile(RUN_FILE)
  end
  if CTL_FILE ~= nil then
    noctalia.removeFile(CTL_FILE)
  end
end

-- Start clean: a previous service instance's wrapper is gone with Noctalia's
-- stream cleanup, so remove any stale marker before reading the saved rule.
if RUN_FILE ~= nil then
  noctalia.removeFile(RUN_FILE)
end
if CTL_FILE ~= nil then
  noctalia.removeFile(CTL_FILE)
end
if ERROR_FILE ~= nil then
  noctalia.removeFile(ERROR_FILE)
end

if CAPTURE_FLAG ~= nil then
  noctalia.removeFile(CAPTURE_FLAG)
end
if SNAPSHOT_PATH_FILE ~= nil then
  noctalia.removeFile(SNAPSHOT_PATH_FILE)
end
refreshOutputs()
loadSelection()
if ANIMATION_MARKER ~= nil and noctalia.readFile(ANIMATION_MARKER) ~= nil then
  runUmbrielConfig({ "unset", "animation.workspaces.enabled" })
  noctalia.removeFile(ANIMATION_MARKER)
end
if enabled and (selection.workspace == nil or selection.target == nil) then
  enabled = false
end
if enabled then
  setAnimationSuppressed(selection.windows == nil)
end
publish()

if compositorAvailable then
  noctalia.compositor.subscribe({ events = { "workspaces" } }, onCompositorEvent)
end

if not enabled then
  phase = "stopped"
  message = if not commandAvailable then tr("service.missing_wl_mirror")
    elseif not compositorAvailable then tr("service.missing_compositor")
    elseif DATA_DIR == nil or SCRIPT == nil then tr("service.data_unavailable")
    else tr("service.stopped")
  publish()
end
