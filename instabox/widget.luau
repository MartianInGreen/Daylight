--!nonstrict
-- Bar widget: running-sandbox count; click opens the sandbox panel.

local ib = require("./lib/ib.luau")

barWidget.setGlyph("server")
barWidget.setTooltip(noctalia.tr("panel.title"))

local function refresh()
  if not noctalia.commandExists("instabox") then
    barWidget.setTooltip(noctalia.tr("panel.missing_cli"))
    return
  end
  ib.listMachines(function(machines, err)
    if not machines then
      barWidget.setText("!")
      barWidget.setTooltip(noctalia.tr("widget.error") .. ": " .. tostring(err))
      return
    end
    local running = 0
    local ci = 0
    for _, m in ipairs(machines) do
      if m.state == "running" then
        local name = tostring(m.name or m.id or "")
        if string.sub(name, 1, 3) == "gh-" then
          ci = ci + 1
        else
          running = running + 1
        end
      end
    end
    local text = tostring(running)
    if ci > 0 then
      text = text .. " (" .. tostring(ci) .. ")"
    end
    barWidget.setText(text)
    barWidget.setTooltip(noctalia.tr("widget.tooltip", { running = running + ci, total = #machines }))
  end)
end

local seconds = tonumber(noctalia.getConfig("refresh_seconds")) or 30
noctalia.setUpdateInterval(seconds * 1000)

function update()
  refresh()
end

function onClick()
  noctalia.togglePanel("martianingreen/instabox:panel")
end
