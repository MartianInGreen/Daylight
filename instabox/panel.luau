--!nonstrict
-- Panel: list sandboxes, pause / resume / start / stop, create a new one.

local ib = require("./lib/ib.luau")

local machines = nil -- nil until the first listing arrives
local templates = {}
local templateIndex = 0 -- zero-based, as ui.select reports it
local newName = ""
local errorMessage = nil
local pending = {}
local showCreate = false

local render

local function refresh()
  if not noctalia.commandExists("instabox") then
    errorMessage = noctalia.tr("panel.missing_cli")
    render()
    return
  end
  ib.listMachines(function(list, err)
    if list then
      machines = list
      errorMessage = nil
    else
      errorMessage = err
    end
    render()
  end)
end

local function act(verb, machine, label)
  local id = machine.id or machine.name
  if pending[id] then
    return
  end
  pending[id] = label or verb
  render()
  ib.run({ verb, id, "--json" }, function(result)
    pending[id] = nil
    if result.exitCode ~= 0 then
      noctalia.notifyError(noctalia.tr("notify.failed"), ib.errorText(result))
    end
    refresh()
  end, 120000)
end

local function create()
  local name = ib.trim(newName)
  if name == "" then
    noctalia.notifyError(noctalia.tr("notify.failed"), noctalia.tr("panel.name_required"))
    return
  end
  local args = { "create", "--name", name, "--no-wait", "--json" }
  if templates[templateIndex + 1] then
    table.insert(args, "--template")
    table.insert(args, templates[templateIndex + 1])
  end
  ib.run(args, function(result)
    if result.exitCode ~= 0 then
      noctalia.notifyError(noctalia.tr("notify.failed"), ib.errorText(result))
    else
      noctalia.notify("Instabox", noctalia.tr("notify.created", { name = name }))
      newName = ""
      showCreate = false
    end
    refresh()
  end, 60000)
end

-- Primary action per state, plus whether Stop is also offered.
local PRIMARY = {
  running = { verb = "suspend", glyph = "player-pause", busy = "pausing" },
  suspended = { verb = "resume", glyph = "player-play", busy = "resuming" },
  paused = { verb = "resume", glyph = "player-play", busy = "resuming" },
  stopped = { verb = "start", glyph = "player-play", busy = "starting" },
}
local CAN_STOP = { running = true, suspended = true, paused = true }
local ORDER = { running = 1, suspended = 2, paused = 2, stopped = 3 }


local function stateColor(state)
  if state == "running" then
    return "primary"
  elseif state == "suspended" or state == "paused" then
    return "tertiary"
  end
  return "on_surface_variant"
end

local function key(m)
  return m.id or m.name
end

local function sorted(list)
  local copy = {}
  for _, m in ipairs(list) do
    table.insert(copy, m)
  end
  table.sort(copy, function(x, y)
    local ox, oy = ORDER[x.state] or 4, ORDER[y.state] or 4
    if ox ~= oy then
      return ox < oy
    end
    return tostring(x.name) < tostring(y.name)
  end)
  return copy
end

local function machineRow(m)
  local primary = PRIMARY[m.state]
  local controls = {}
  if pending[key(m)] then
    table.insert(controls, ui.label({ text = pending[key(m)] .. "…", color = "on_surface_variant" }))
  else
    if primary then
      table.insert(
        controls,
        ui.button({
          glyph = primary.glyph,
          variant = "primary",
          tooltip = noctalia.tr("action." .. primary.verb),
          onClick = function()
            act(primary.verb, m, primary.busy)
          end,
        })
      )
    end
    if CAN_STOP[m.state] then
      table.insert(
        controls,
        ui.button({
          glyph = "player-stop",
          variant = "outline",
          tooltip = noctalia.tr("action.stop"),
          onClick = function()
            act("stop", m, "stopping")
          end,
        })
      )
    end
  end
  local detail = {}
  if m.vcpus then
    table.insert(detail, tostring(m.vcpus) .. " vCPU")
  end
  if m.memMiB then
    table.insert(detail, tostring(math.floor(m.memMiB / 1024)) .. " GB")
  end
  local sub = tostring(m.state)
  if #detail > 0 then
    sub = sub .. " · " .. table.concat(detail, " · ")
  end
  return ui.row({ gap = 10, align = "center" }, {
    ui.glyph({ glyph = "circle-filled", size = 10, color = stateColor(m.state) }),
    ui.column({ gap = 1, flex = 1 }, {
      ui.label({ text = m.name or m.id or "?", color = "on_surface" }),
      ui.label({ text = sub, color = "on_surface_variant", fontSize = 12 }),
    }),
    ui.row({ gap = 6 }, controls),
  })
end

local function createForm()
  local fields = {
    ui.input({
      value = newName,
      placeholder = noctalia.tr("panel.name_placeholder"),
      onChange = function(value)
        newName = value
      end,
    }),
  }
  if #templates > 0 then
    table.insert(
      fields,
      ui.select({
        options = templates,
        selectedIndex = templateIndex,
        onChange = function(index)
          templateIndex = tonumber(index) or 0
        end,
      })
    )
  end
  table.insert(
    fields,
    ui.button({ text = noctalia.tr("panel.create_button"), glyph = "plus", variant = "primary", onClick = create })
  )
  return ui.column({ gap = 8 }, fields)
end

render = function()
  local rows = {}
  local running = 0
  if errorMessage then
    table.insert(rows, ui.label({ text = errorMessage, color = "error" }))
  end
  if machines == nil then
    if not errorMessage then
      table.insert(rows, ui.label({ text = noctalia.tr("panel.loading"), color = "on_surface_variant" }))
    end
  elseif #machines == 0 then
    table.insert(rows, ui.label({ text = noctalia.tr("panel.empty"), color = "on_surface_variant" }))
  else
    for _, m in ipairs(sorted(machines)) do
      if m.state == "running" then
        running = running + 1
      end
      table.insert(rows, machineRow(m))
    end
  end

  local subtitle = machines and noctalia.tr("widget.tooltip", { running = running, total = #machines }) or ""
  local children = {
    ui.row({ gap = 8, align = "center" }, {
      ui.column({ gap = 1, flex = 1 }, {
        ui.label({ text = noctalia.tr("panel.title"), color = "on_surface", fontSize = 16 }),
        ui.label({ text = subtitle, color = "on_surface_variant", fontSize = 12 }),
      }),
      ui.button({ glyph = "refresh", variant = "outline", tooltip = noctalia.tr("panel.refresh"), onClick = refresh }),
      ui.button({
        glyph = if showCreate then "x" else "plus",
        variant = if showCreate then "outline" else "primary",
        tooltip = noctalia.tr("panel.create"),
        onClick = function()
          showCreate = not showCreate
          render()
        end,
      }),
    }),
    ui.separator({}),
    ui.scroll({}, { ui.column({ gap = 12 }, rows) }),
  }
  if showCreate then
    table.insert(children, ui.separator({}))
    table.insert(children, createForm())
  end
  panel.render(ui.column({ gap = 12, padding = 16 }, children))
end

function onOpen(_context)
  render()
  refresh()
  ib.listTemplates(function(names)
    if names then
      templates = names
      render()
    end
  end)
end
