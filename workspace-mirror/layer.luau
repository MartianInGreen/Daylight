--!nonstrict
-- Full-screen static snapshot overlay shown on the destination display while
-- the selected workspace is inactive (or settling after switching back).

local snapshot = noctalia.state.get("workspace_mirror_freeze")
	or { visible = false, path = "", token = 0 }

local function render()
	local path = type(snapshot.path) == "string" and snapshot.path or ""
	if snapshot.visible ~= true or path == "" then
		layer.render(ui.column({ fill = "#00000000", flexGrow = 1 }, {}))
		return
	end
	local width = tonumber(snapshot.width) or 0
	local height = tonumber(snapshot.height) or 0
	local imageProps = {
		key = "snapshot:" .. tostring(snapshot.token or 0),
		path = path,
		fit = "contain",
	}
	if width > 0 and height > 0 then
		imageProps.width = width
		imageProps.height = height
	end
	layer.render(ui.column({
		fill = "#000000",
		flexGrow = 1,
		align = "center",
		justify = "center",
	}, {
		ui.image(imageProps),
	}))
end

noctalia.state.watch("workspace_mirror_freeze", function(value)
	if type(value) == "table" then
		snapshot = value
		render()
	end
end)

render()
