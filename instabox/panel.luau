--!nonstrict
-- Panel: list sandboxes, pause / resume / start / stop, create a new one.

local ib = require("./lib/ib.luau")

local machines = nil -- nil until the first listing arrives
local templates = {}
local templateIndex = 0 -- zero-based, as ui.select reports it
local newName = ""
local errorMessage = nil
local busy = false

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

local function act(verb, machine)
  if busy then
    return
  end
  busy = true
  ib.run({ verb, machine.id or machine.name, "--json" }, function(result)
    busy = false
    if result.exitCode ~= 0 then
      noctalia.notifyError(noctalia.tr("notify.failed"), ib.errorText(result))
    else
      noctalia.notify("Instabox", noctalia.tr("notify.done", { action = verb, name = machine.name or "" }))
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
    end
    refresh()
  end, 60000)
end

-- Which verbs apply in which state.
local VERBS = {
  running = { "suspend", "stop" },
  suspended = { "resume", "stop" },
  paused = { "resume", "stop" },
  stopped = { "start" },
}

local function stateColor(state)
  if state == "running" then
    return "primary"
  elseif state == "suspended" or state == "paused" then
    return "secondary"
  end
  return "on_surface_variant"
end

local function machineRow(m)
  local buttons = {}
  for _, verb in ipairs(VERBS[m.state] or {}) do
    table.insert(
      buttons,
      ui.button({
        text = noctalia.tr("action." .. (verb == "suspend" and "suspend" or verb)),
        variant = if verb == "stop" then "outline" else "primary",
        onClick = function()
          act(verb, m)
        end,
      })
    )
  end
  local size = ""
  if m.vcpus then
    size = tostring(m.vcpus) .. " vCPU"
    if m.memMiB then
      size = size .. " · " .. tostring(math.floor(m.memMiB / 1024)) .. " GB"
    end
  end
  return ui.row({ gap = 8, align = "center", justify = "space_between" }, {
    ui.column({ gap = 2 }, {
      ui.label({ text = m.name or m.id or "?", color = "on_surface" }),
      ui.label({ text = tostring(m.state) .. (size ~= "" and (" · " .. size) or ""), color = stateColor(m.state) }),
    }),
    ui.row({ gap = 6 }, buttons),
  })
end

render = function()
  local rows = {}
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
    for _, m in ipairs(machines) do
      table.insert(rows, machineRow(m))
    end
  end

  local createRow = { ui.label({ text = noctalia.tr("panel.create"), color = "on_surface" }) }
  table.insert(
    createRow,
    ui.input({
      value = newName,
      placeholder = noctalia.tr("panel.name_placeholder"),
      onChange = function(value)
        newName = value
      end,
    })
  )
  if #templates > 0 then
    table.insert(
      createRow,
      ui.select({
        options = templates,
        selectedIndex = templateIndex,
        onChange = function(index)
          templateIndex = tonumber(index) or 0
        end,
      })
    )
  end
  table.insert(createRow, ui.button({ text = noctalia.tr("panel.create_button"), variant = "primary", onClick = create }))

  panel.render(ui.column({ gap = 12, padding = 16 }, {
    ui.row({ gap = 8, align = "center", justify = "space_between" }, {
      ui.label({ text = noctalia.tr("panel.title"), color = "on_surface" }),
      ui.button({ text = noctalia.tr("panel.refresh"), glyph = "refresh", variant = "outline", onClick = refresh }),
    }),
    ui.separator({}),
    ui.scroll({}, { ui.column({ gap = 10 }, rows) }),
    ui.separator({}),
    ui.column({ gap = 8 }, createRow),
  }))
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
