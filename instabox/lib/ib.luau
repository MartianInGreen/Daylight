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

return M
