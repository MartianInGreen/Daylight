--!nonstrict
-- Shared helpers: run the instabox CLI and decode its JSON.

local M = {}

function M.trim(s)
  return (string.gsub(s or "", "^%s*(.-)%s*$", "%1"))
end

-- Argument-array form: no shell parsing. With an API key the CLI is run via
-- `env`, so the key never touches a shell command line or the config file.
function M.run(args, onDone, timeoutMs)
  local argv = {}
  local key = M.trim(noctalia.getConfig("api_key"))
  if key ~= "" then
    table.insert(argv, "env")
    table.insert(argv, "INSTABOX_API_KEY=" .. key)
  end
  table.insert(argv, "instabox")
  for _, a in ipairs(args) do
    table.insert(argv, a)
  end
  return noctalia.runAsync(argv, onDone, timeoutMs or 30000)
end

-- First line of the CLI error JSON ({"error":{"message":...}}) or stderr.
function M.errorText(result)
  for _, text in ipairs({ result.stdout or "", result.stderr or "" }) do
    local decoded = noctalia.json.decode(text)
    if type(decoded) == "table" and type(decoded.error) == "table" and decoded.error.message then
      return decoded.error.message
    end
  end
  local line = string.match(result.stderr or "", "[^\n]+")
  return line or ("exit " .. tostring(result.exitCode))
end

-- Accepts either a bare array or an object wrapping it.
local function listOf(decoded, key)
  if type(decoded) ~= "table" then
    return {}
  end
  if decoded[1] ~= nil then
    return decoded
  end
  return decoded[key] or decoded.items or {}
end

-- onDone(machines | nil, err)
function M.listMachines(onDone)
  return M.run({ "ls", "--json" }, function(result)
    if result.exitCode ~= 0 then
      onDone(nil, M.errorText(result))
      return
    end
    local decoded = noctalia.json.decode(result.stdout)
    onDone(listOf(decoded, "machines"), nil)
  end)
end

-- onDone(names | nil, err)
function M.listTemplates(onDone)
  return M.run({ "templates", "--json" }, function(result)
    if result.exitCode ~= 0 then
      onDone(nil, M.errorText(result))
      return
    end
    local names, seen = {}, {}
    local function add(n)
      if n and not seen[n] then
        seen[n] = true
        table.insert(names, n)
      end
    end
    for _, t in ipairs(listOf(noctalia.json.decode(result.stdout), "templates")) do
      if type(t) == "string" then
        add(t)
      elseif type(t) == "table" and t.creatable ~= false then
        add(t.name or t.id)
      end
    end
    onDone(names, nil)
  end)
end

-- Sizes a new sandbox can have: { { vcpus = 4, memMiB = 8192 }, ... }.
-- Read from the first allowedSpecs found in `workspace ls --json` (the
-- personal org is listed first); falls back to the sizes every paid plan has.
M.DEFAULT_SPECS = {
  { vcpus = 2, memMiB = 4096 },
  { vcpus = 4, memMiB = 8192 },
  { vcpus = 8, memMiB = 16384 },
}

local function findSpecs(node, depth)
  if type(node) ~= "table" or depth > 6 then
    return nil
  end
  if type(node.allowedSpecs) == "table" then
    return node.allowedSpecs
  end
  for _, child in pairs(node) do
    local found = findSpecs(child, depth + 1)
    if found then
      return found
    end
  end
  return nil
end

-- onDone(specs): always a non-empty list, sorted smallest first.
function M.listSpecs(onDone)
  return M.run({ "workspace", "ls", "--json" }, function(result)
    local specs = {}
    if result.exitCode == 0 then
      local decoded = noctalia.json.decode(result.stdout)
      -- An array lists the personal org first; search it before the rest.
      local raw = (type(decoded) == "table" and findSpecs(decoded[1], 0)) or findSpecs(decoded, 0) or {}
      for _, s in ipairs(raw) do
        if type(s) == "table" then
          local cpus = tonumber(s.vcpus or s.vCPUs)
          local mem = tonumber(s.memMiB or s.memMib or s.mem_mib)
          if cpus and mem then
            table.insert(specs, { vcpus = cpus, memMiB = mem })
          end
        end
      end
      table.sort(specs, function(a, b)
        if a.vcpus ~= b.vcpus then
          return a.vcpus < b.vcpus
        end
        return a.memMiB < b.memMiB
      end)
    end
    onDone(if #specs > 0 then specs else M.DEFAULT_SPECS)
  end)
end

function M.specLabel(s)
  return string.format("%d vCPU · %d GB", s.vcpus, math.floor(s.memMiB / 1024 + 0.5))
end

return M
