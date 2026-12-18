--!nonstrict
-- Panel: sandboxes grouped by state (Running / Paused / Stopped), one row
-- each with fixed-width columns so nothing shifts with the name's length,
-- and a create form behind the + button.

local ib = require("./lib/ib.luau")

local machines = nil -- nil until the first listing arrives
local templates = {}
local templateIndex = 0 -- zero-based, as ui.select reports it
local specs = ib.DEFAULT_SPECS
local specIndex = nil -- zero-based; nil until set to the default size
local gpuIndex = 0 -- zero-based; 0 is "No GPU"
local newName = ""
local errorMessage = nil

-- GPU types from instabox.sh/docs/machines/gpu.md. A GPU machine's vCPUs,
-- memory and template come from its GPU type and count, so choosing one
-- replaces the template and size pickers. `price` is the all-in hourly
-- price per GPU (GPU + its share of CPU and memory).
local GPU_TYPES = {
  { id = "t4", name = "Tesla T4", vcpus = 7, memGiB = 24, price = 0.572, counts = { 1, 2, 4 } },
  { id = "l4", name = "L4", vcpus = 11, memGiB = 36, price = 0.765, counts = { 1, 2, 4 } },
  { id = "rtx4090", name = "RTX 4090", vcpus = 12, memGiB = 24, price = 0.692, counts = { 1 } },
  { id = "rtx5090", name = "RTX 5090", vcpus = 14, memGiB = 24, price = 1.10, counts = { 1 } },
  { id = "a100", name = "A100 40GB", vcpus = 11, memGiB = 70, price = 2.292, counts = { 1, 2, 4 } },
  { id = "pro6000", name = "RTX PRO 6000", vcpus = 44, memGiB = 144, price = 3.19, counts = { 1 } },
  { id = "h100", name = "H100", vcpus = 44, memGiB = 224, price = 3.68, counts = { 1 } },
}

-- Flattened dropdown entries: index 1 is "No GPU", then one per type x count.
local GPU_OPTIONS = { { label = nil } }
for _, g in ipairs(GPU_TYPES) do
  for _, n in ipairs(g.counts) do
    table.insert(GPU_OPTIONS, {
      arg = if n == 1 then g.id else (g.id .. ":" .. n),
      label = string.format(
        "%s%s · %d vCPU · %d GB · $%.2f/h",
        g.name,
        if n == 1 then "" else (" ×" .. n),
        g.vcpus * n,
        g.memGiB * n,
        g.price * n
      ),
    })
  end
end
local pending = {} -- machine id -> verb in flight
local showCreate = false
local creating = false

-- Layout constants. Every row reserves the same action column, whether it
-- shows two buttons, one button and a blank slot, or a busy label.
local BTN = 32
local BTN_GAP = 6
local ACTIONS_W = BTN * 2 + BTN_GAP
local ROW_H = 44
local DETAIL_W = 96

-- State groups, in display order. "suspended" and "paused" are the same
-- thing to the user: a paused sandbox.
local GROUPS = {
  {
    id = "running",
    states = { running = true },
    glyph = "circle-filled",
    color = "primary",
    fill = "primary/0.10",
    primary = { verb = "suspend", glyph = "player-pause" },
    stop = true,
  },
  {
    id = "paused",
    states = { suspended = true, paused = true },
    glyph = "player-pause-filled",
    color = "tertiary",
    fill = "tertiary/0.10",
    primary = { verb = "resume", glyph = "player-play" },
    stop = true,
  },
  {
    id = "stopped",
    states = { stopped = true },
    glyph = "circle",
    color = "on_surface_variant",
    fill = "on_surface/0.04",
    primary = { verb = "start", glyph = "player-play" },
    stop = false,
  },
}
-- Anything else (creating, starting, stopping, …) is shown as busy, no actions.
local OTHER = {
  id = "other",
  glyph = "loader-2",
  color = "on_surface_variant",
  fill = "on_surface/0.04",
}

local DASHBOARD_URL = "https://dashboard.instabox.sh/machines"

local render

local function idOf(m)
  return m.id or m.name
end

local function groupOf(m)
  for _, g in ipairs(GROUPS) do
    if g.states[m.state] then
      return g
    end
  end
  return OTHER
end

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

local function act(verb, m)
  local id = idOf(m)
  if pending[id] then
    return
  end
  pending[id] = verb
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
  if name == "" or creating then
    return
  end
  creating = true
  render()
  local args = { "create", "--name", name, "--no-wait", "--json" }
  local gpu = GPU_OPTIONS[gpuIndex + 1]
  if gpu and gpu.arg then
    -- Size and template follow from the GPU. --queue: when every GPU of the
    -- type is busy, wait in line (unbilled) instead of failing.
    table.insert(args, "--gpu")
    table.insert(args, gpu.arg)
    table.insert(args, "--queue")
  else
    if templates[templateIndex + 1] then
      table.insert(args, "--template")
      table.insert(args, templates[templateIndex + 1])
    end
    local spec = specs[(specIndex or 0) + 1]
    if spec then
      table.insert(args, "--vcpus")
      table.insert(args, tostring(spec.vcpus))
      table.insert(args, "--mem-mib")
      table.insert(args, tostring(spec.memMiB))
    end
  end
  ib.run(args, function(result)
    creating = false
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

-- "4 vCPU · 8 GB" when the listing carries sizes, else "".
local function detailOf(m)
  local parts = {}
  local cpus = m.vcpus or m.vCPUs
  local mem = m.memMiB or m.memMib or m.mem_mib
  if cpus then
    table.insert(parts, tostring(cpus) .. " vCPU")
  end
  if mem then
    table.insert(parts, tostring(math.floor(mem / 1024 + 0.5)) .. " GB")
  end
  return table.concat(parts, " · ")
end

local function iconButton(glyph, tip, variant, onClick)
  return ui.button({
    glyph = glyph,
    tooltip = tip,
    variant = variant,
    width = BTN,
    height = BTN,
    onClick = onClick,
  })
end

local function blankSlot()
  return ui.box({ width = BTN, height = BTN })
end

local function actionsFor(m, g)
  local verb = pending[idOf(m)]
  if verb then
    return ui.row({ width = ACTIONS_W, height = BTN, align = "center", justify = "end" }, {
      ui.label({ text = noctalia.tr("busy." .. verb), color = "on_surface_variant", fontSize = 12 }),
    })
  end
  local slots = {}
  if g.primary then
    table.insert(
      slots,
      iconButton(g.primary.glyph, noctalia.tr("action." .. g.primary.verb), "primary", function()
        act(g.primary.verb, m)
      end)
    )
  else
    table.insert(slots, blankSlot())
  end
  if g.stop then
    table.insert(
      slots,
      iconButton("player-stop", noctalia.tr("action.stop"), "outline", function()
        act("stop", m)
      end)
    )
  else
    table.insert(slots, blankSlot())
  end
  return ui.row({ width = ACTIONS_W, gap = BTN_GAP, align = "center" }, slots)
end

local function machineRow(m, g, showDetail)
  local cells = {
    ui.glyph({ name = g.glyph, size = 14, color = g.color, width = 16 }),
    ui.label({
      text = m.name or m.id or "?",
      color = if g.id == "stopped" then "on_surface_variant" else "on_surface",
      maxLines = 1,
      flexGrow = 1,
    }),
  }
  if g == OTHER then
    table.insert(cells, ui.label({ text = tostring(m.state), color = "on_surface_variant", fontSize = 12 }))
  end
  if showDetail then
    table.insert(
      cells,
      ui.label({
        text = detailOf(m),
        color = "on_surface_variant",
        fontSize = 12,
        width = DETAIL_W,
        maxLines = 1,
        textAlign = "end",
      })
    )
  end
  table.insert(cells, actionsFor(m, g))
  return ui.row({
    key = "m:" .. tostring(idOf(m)),
    height = ROW_H,
    gap = 10,
    paddingH = 12,
    align = "center",
    fill = g.fill,
    radius = 10,
  }, cells)
end

local function ciSummaryRow(count, g)
  return ui.row({
    key = "ci:" .. g.id,
    height = ROW_H,
    gap = 10,
    paddingH = 12,
    align = "center",
    fill = g.fill,
    radius = 10,
  }, {
    ui.glyph({ name = g.glyph, size = 14, color = g.color, width = 16 }),
    ui.label({
      text = noctalia.tr("panel.ci_boxes", { count = tostring(count) }),
      color = "on_surface",
      maxLines = 1,
      flexGrow = 1,
    }),
    ui.box({ width = ACTIONS_W, height = BTN }),
  })
end

local function sectionHeader(g, count)
  return ui.row({ gap = 6, align = "center", paddingH = 4 }, {
    ui.label({
      text = string.upper(noctalia.tr("group." .. g.id)),
      color = g.color,
      fontSize = 11,
      fontWeight = "semibold",
    }),
    ui.label({ text = tostring(count), color = "on_surface_variant", fontSize = 11 }),
  })
end

local function machineList()
  local rows = {}
  if errorMessage then
    table.insert(rows, ui.label({ text = errorMessage, color = "error", maxLines = 3 }))
  end
  if machines == nil then
    if not errorMessage then
      table.insert(rows, ui.label({ text = noctalia.tr("panel.loading"), color = "on_surface_variant" }))
    end
    return rows
  end
  if #machines == 0 then
    table.insert(rows, ui.label({ text = noctalia.tr("panel.empty"), color = "on_surface_variant" }))
    return rows
  end

  local showDetail = false
  local buckets = {}
  for _, m in ipairs(machines) do
    local g = groupOf(m)
    buckets[g] = buckets[g] or {}
    table.insert(buckets[g], m)
    if detailOf(m) ~= "" then
      showDetail = true
    end
  end

  local order = { GROUPS[1], GROUPS[2], GROUPS[3], OTHER }
  for _, g in ipairs(order) do
    local list = buckets[g]
    if list then
      table.sort(list, function(a, b)
        return string.lower(tostring(a.name)) < string.lower(tostring(b.name))
      end)
      local section = { sectionHeader(g, #list) }
      local ciCount = 0
      for _, m in ipairs(list) do
        local name = tostring(m.name or m.id or "")
        if g.id == "running" and string.sub(name, 1, 3) == "gh-" then
          ciCount = ciCount + 1
        else
          table.insert(section, machineRow(m, g, showDetail))
        end
      end
      if ciCount > 0 then
        table.insert(section, ciSummaryRow(ciCount, g))
      end
      table.insert(rows, ui.column({ key = "g:" .. g.id, gap = 6 }, section))
    end
  end
  return rows
end

local function summary()
  if not machines then
    return ""
  end
  local counts = { running = 0, paused = 0, stopped = 0 }
  for _, m in ipairs(machines) do
    local g = groupOf(m)
    if counts[g.id] then
      counts[g.id] = counts[g.id] + 1
    end
  end
  return noctalia.tr("panel.summary", counts)
end

-- The CLI's default size is 4 vCPU / 8 GB; preselect it when the plan has it.
local function defaultSpecIndex()
  for i, s in ipairs(specs) do
    if s.vcpus == 4 then
      return i - 1
    end
  end
  return 0
end

local function createForm()
  if specIndex == nil or specIndex >= #specs then
    specIndex = defaultSpecIndex()
  end
  local specLabels = {}
  for _, s in ipairs(specs) do
    table.insert(specLabels, ib.specLabel(s))
  end
  local gpuLabels = {}
  for i, o in ipairs(GPU_OPTIONS) do
    gpuLabels[i] = o.label or noctalia.tr("panel.no_gpu")
  end
  local hasGpu = gpuIndex > 0

  -- ui.select is value-driven: the host shows the selectedIndex of the last
  -- render, so every onChange must store the pick and render again.
  local function picker(key, labels, selected, onPick)
    return ui.select({
      key = key,
      options = labels,
      selectedIndex = selected,
      flexGrow = 1,
      enabled = not creating,
      onChange = function(index)
        onPick(tonumber(index) or 0)
        render()
      end,
    })
  end

  -- Machine row: template + size, or, with a GPU, a note that both follow from it.
  local sizeRow
  if hasGpu then
    sizeRow = ui.row({ key = "gpu-note", height = 38, align = "center", paddingH = 4 }, {
      ui.label({ text = noctalia.tr("panel.gpu_note"), color = "on_surface_variant", fontSize = 12, maxLines = 2 }),
    })
  else
    local cells = {}
    if #templates > 0 then
      table.insert(cells, picker("new-template", templates, templateIndex, function(i)
        templateIndex = i
      end))
    end
    table.insert(cells, picker("new-size", specLabels, specIndex, function(i)
      specIndex = i
    end))
    sizeRow = ui.row({ key = "machine-row", gap = 8, align = "center" }, cells)
  end

  return ui.column({ key = "create", gap = 8 }, {
    ui.label({ text = noctalia.tr("panel.create"), color = "on_surface", fontWeight = "medium" }),
    ui.row({ gap = 8, align = "center" }, {
      ui.input({
        key = "new-name",
        value = newName,
        placeholder = noctalia.tr("panel.name_placeholder"),
        focus = true,
        flexGrow = 1,
        enabled = not creating,
        onChange = function(value)
          newName = value
        end,
        onSubmit = function(value)
          newName = value
          create()
        end,
      }),
      ui.button({
        text = if creating then noctalia.tr("busy.create") else noctalia.tr("panel.create_button"),
        variant = "primary",
        width = 96,
        enabled = not creating,
        onClick = create,
      }),
    }),
    ui.row({ gap = 8, align = "center" }, {
      picker("new-gpu", gpuLabels, gpuIndex, function(i)
        gpuIndex = i
      end),
    }),
    sizeRow,
  })
end

render = function()
  local children = {
    ui.row({ key = "header", gap = 6, align = "center" }, {
      ui.column({ gap = 2, flexGrow = 1 }, {
        ui.label({ text = noctalia.tr("panel.title"), color = "on_surface", fontSize = 16, fontWeight = "semibold" }),
        ui.label({ text = summary(), color = "on_surface_variant", fontSize = 12 }),
      }),
      iconButton("external-link", noctalia.tr("panel.dashboard"), "ghost", function()
        noctalia.runAsync({ "xdg-open", DASHBOARD_URL })
        panel.close()
      end),
      iconButton("refresh", noctalia.tr("panel.refresh"), "ghost", refresh),
      iconButton(
        if showCreate then "x" else "plus",
        noctalia.tr("panel.create"),
        if showCreate then "outline" else "primary",
        function()
          showCreate = not showCreate
          render()
        end
      ),
    }),
  }
  if showCreate then
    table.insert(children, createForm())
  end
  table.insert(children, ui.separator({}))
  table.insert(children, ui.scroll({ key = "list", gap = 14, flexGrow = 1 }, machineList()))
  panel.render(ui.column({ flexGrow = 1, gap = 12, padding = 16 }, children))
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
  ib.listSpecs(function(list)
    specs = list
    specIndex = nil -- re-pick the default against the plan's sizes
    render()
  end)
end
