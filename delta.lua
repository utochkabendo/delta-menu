-- «Проект Дельта» (place 7336302630) on the gamesense lib.
-- Tabs: legit (aimbot, triggerbot, prediction), combat (silent aim + auto fire, grenades, hit
-- effects), players (ESP, inventory checker, chams, rare loot alerts), visuals (render &
-- removals, bullet tracers, world look, weather), world (loot / map ESP, finder), view
-- (crosshair, FOV, zoom, viewmodel, aspect, third person, local chams), player (fly, warnings),
-- farm (lobby + raid bots), misc (menu, staff checker, anti-AFK, configs, interface).
-- A feature's settings only show while it is on (group Enabled hides the whole group's rows,
-- a feature checkbox hides its own sliders), so the menu stays short.
-- No remote is ever fired by hand outside the farm; the only hooks are client-side wraps of the
-- game's own module functions (bullet direction, camera shake, recoil springs).
--
-- Settings survive every reload: the running menu's values are carried over, and the last state
-- is also kept in skeetlib/delta_session.json (written a moment after any change), so even a
-- fresh start after a rejoin comes back exactly as you left it.

local HttpService = game:GetService("HttpService")
local SESSION = "skeetlib/delta_session.json"
local carry
if getgenv().__delta then
	pcall(function()
		local old = getgenv().__delta
		local data = {}
		for flag, el in old.lib.elements do
			local ok, v = pcall(old.lib.encode, el)
			if ok then data[flag] = v end
		end
		local pos = old.win.win.Position
		data["Menu layout"] = string.format("%d,%d,%d,%d", old.win.w, old.win.h, pos.X.Offset, pos.Y.Offset)
		carry = data
		pcall(writefile, SESSION, HttpService:JSONEncode(data))
	end)
	pcall(function() getgenv().__delta.lib:Unload() end)
end
if not carry then
	pcall(function()
		if isfile(SESSION) then carry = HttpService:JSONDecode(readfile(SESSION)) end
	end)
end

-- Remote start (loader.lua sets DELTA_REMOTE): code comes from GitHub, pictures are cached in
-- skeetlib/ once; saves (configs, session, learnt data) stay local as always.
local REMOTE = getgenv().DELTA_REMOTE
local BASE = "https://raw.githubusercontent.com/utochkabendo/delta-menu/main/"
local function source(file)
	if REMOTE then
		local ok, body = pcall(game.HttpGet, game, BASE .. file)
		if ok and type(body) == "string" and #body > 0 then return body end
	end
	return readfile("skeetlib/" .. file)
end
if REMOTE then
	for _, dir in { "skeetlib", "skeetlib/configs" } do
		if not isfolder(dir) then makefolder(dir) end
	end
	local pics = { "farm_icon.png" }
	for _, n in { "hex", "grid", "scan", "stars" } do table.insert(pics, "chams_" .. n .. "_mask.png") end
	for _, n in { "scan", "stripes", "stars", "hex" } do table.insert(pics, "fchams_" .. n .. ".png") end
	for _, f in pics do
		if not isfile("skeetlib/" .. f) then
			local ok, body = pcall(game.HttpGet, game, BASE .. f)
			if ok and type(body) == "string" and #body > 0 then writefile("skeetlib/" .. f, body) end
		end
	end
end

local lib = loadstring(source("skeet.lua"))()
-- slot tier list (delta_tiers.lua): id -> { tier, slot, price, stack, rate, type }
pcall(function() getgenv().__delta_tiers = loadstring(source("delta_tiers.lua"), "=delta_tiers")() end)
local win = lib:Window({ keys = { "Insert" } })
local tabs = {
	legit = win:Tab("legit"),
	combat = win:Tab("rage"),
	players = win:Tab("players"),
	visuals = win:Tab("visuals"),
	world = win:Tab("world"),
	view = win:Tab("skins"),
	player = win:Tab("antiaim"),
	farm = win:Tab((function()
		local ok, id = pcall(getcustomasset, "skeetlib/farm_icon.png")
		return ok and id or "rage"
	end)()),
	misc = win:Tab("misc"),
}

for key, tip in {
	legit = "Legit", combat = "Combat", players = "Players", visuals = "Visuals",
	world = "World ESP", view = "View", player = "Player", farm = "Farm", misc = "Misc",
} do
	pcall(function() win:_tip(tabs[key].icon, tip) end)
end
getgenv().__delta_stats = { errors = 0, last = nil }

-- Drawing objects always draw above the GUI; features ask this before drawing so nothing of the
-- overlay covers the open menu or one of its popups. Rects are in viewport (Drawing) space.
-- The rects are cached every frame by this (clean) thread: modules that required game modules
-- run without access to the menu's GUI, so they only ever read these numbers.
local menuRects = {}
local rectConn = game:GetService("RunService").RenderStepped:Connect(function()
	table.clear(menuRects)
	if not win.open then return end
	local base = win.gui.AbsolutePosition
	for _, frame in { win.win, win.popup and win.popup.frame } do
		if frame and frame.Parent then
			local p, sz = frame.AbsolutePosition - base, frame.AbsoluteSize
			table.insert(menuRects, { p.X, p.Y, p.X + sz.X, p.Y + sz.Y })
		end
	end
end)
win:OnDestroy(function() rectConn:Disconnect() end)
function lib.overMenu(x0, y0, x1, y1)
	for _, r in menuRects do
		if x1 >= r[1] and x0 <= r[3] and y1 >= r[2] and y0 <= r[4] then return true end
	end
	return false
end
local function module(name, ...)
	local chunk, err = loadstring(source(name .. ".lua"), "=" .. name)
	if not chunk then error(name .. ": " .. tostring(err)) end
	chunk()(lib, win, ...)
end
module("delta_legit", tabs.legit)
module("delta_silent", tabs.combat)
module("delta_grenade", tabs.combat)
module("delta_hits", tabs.combat)
module("delta_visuals", tabs.players)
module("delta_players", tabs.players, tabs.misc)
module("delta_chams", tabs.players, tabs.view)
module("delta_alerts", tabs.players)
module("delta_look", tabs.visuals)
module("delta_render", tabs.visuals)
module("delta_tracers", tabs.visuals)
module("delta_player", tabs.player)
module("delta_world", tabs.world)
module("delta_view", tabs.view)
module("delta_farm", tabs.farm)
module("delta_raid", tabs.farm)
module("hud", tabs.misc)

---------------------------------------------------------------- menu

local menu = tabs.misc:Group("Menu", 1, 190)
menu:Keybind("Menu key", {
	default = win.keys,
	flag = "Menu key",
	callback = function(value)
		win:SetMenuKeys(value.keys)
	end,
})
menu:Label("Menu color"):AddColor({
	default = lib.accent,
	flag = "Menu color",
	callback = function(color)
		lib:SetAccent(color)
	end,
})
menu:Dropdown("DPI scale", { "75%", "100%", "125%", "150%" }, {
	default = "100%",
	flag = "DPI scale",
	callback = function(value)
		win:SetScale(tonumber(string.match(value, "%d+")) / 100)
	end,
})
menu:Checkbox("Lock menu layout", {
	default = true,
	flag = "Lock menu layout",
	info = "Off: drag the bottom-right corner to resize the menu.",
	callback = function(locked)
		win:SetLocked(locked)
	end,
})
menu:Button("Unload", function()
	lib:Unload()
end, { danger = true, confirm = 2 })

---------------------------------------------------------------- configs
-- files: skeetlib/configs/delta-<name>.json; the menu size and position live in every config too

local CONFIGS, AUTOLOAD, PREFIX = "skeetlib/configs", "skeetlib/delta_autoload.txt", "delta-"
local function path(name) return CONFIGS .. "/" .. PREFIX .. name .. ".json" end
local function configNames()
	local names = {}
	if isfolder(CONFIGS) then
		for _, p in listfiles(CONFIGS) do
			local name = string.match(p, "([^/\\]+)%.json$")
			if name and string.sub(name, 1, #PREFIX) == PREFIX then
				table.insert(names, string.sub(name, #PREFIX + 1))
			end
		end
	end
	table.sort(names)
	return names
end
local function autoloadName()
	local ok, name = pcall(readfile, AUTOLOAD)
	return ok and name ~= "" and name or nil
end
local function exists(name) return name and isfile(path(name)) end
local function clean(s) return (string.gsub(s or "", "[^%w%-_ ]", "")) end

-- window layout as a hidden config entry
lib.elements["Menu layout"] = {
	value = "",
	Set = function(self, v)
		local w, h, x, y = string.match(tostring(v), "^(%d+),(%d+),(-?%d+),(-?%d+)$")
		if w then
			win:SetSize(tonumber(w), tonumber(h))
			win.win.Position = UDim2.fromOffset(tonumber(x), tonumber(y))
		end
	end,
}
local function snapLayout()
	local pos = win.win.Position
	lib.elements["Menu layout"].value = string.format("%d,%d,%d,%d", win.w, win.h, pos.X.Offset, pos.Y.Offset)
end

local presets = tabs.misc:Group("Configs", 2, 300)
local list = presets:Dropdown("Config", configNames(), { default = configNames()[1] or "-" })
local function selected()
	local name = list:Get()
	return name ~= "-" and exists(tostring(name)) and name or nil
end
local function save(name)
	snapLayout()
	return lib:SaveConfig(PREFIX .. name)
end

local syncing = false
local autoload = presets:Checkbox("Load on start", {
	default = false,
	callback = function(on)
		if syncing then return end
		local name = selected()
		if on and name then
			writefile(AUTOLOAD, name)
			lib:Log("\"" .. name .. "\" loads on start")
		elseif autoloadName() == name then
			writefile(AUTOLOAD, "")
		end
	end,
})
local autosave = presets:Checkbox("Auto save", {
	default = true,
	flag = "Config auto save",
	info = "Saves the selected config a moment after any change.",
})
local function sync()
	syncing = true
	autoload:Set(selected() ~= nil and autoloadName() == selected())
	syncing = false
end
local function refresh(select)
	local names = configNames()
	list:SetItems(#names > 0 and names or { "-" })
	if select or not table.find(names, list:Get()) then
		list:Set(select or names[1] or "-")
	end
	sync()
end
list:OnChanged(sync)

presets:Button("Load", function()
	if selected() then lib:LoadConfig(PREFIX .. selected()) end
end)
presets:Button("Save", function()
	if selected() then save(selected()) else lib:Log("Create a config first") end
end)
local newName = presets:Textbox(nil, { placeholder = "Config name" })
presets:Button("Create", function()
	local name = clean(newName:Get())
	if name == "" then return lib:Log("Type a name for the new config") end
	if exists(name) then return lib:Log("\"" .. name .. "\" already exists") end
	save(name)
	newName:Set("")
	refresh(name)
end)
presets:Button("Rename", function()
	local old, name = selected(), clean(newName:Get())
	if not old then return end
	if name == "" or exists(name) then return lib:Log("Type a new, unused name in the box") end
	writefile(path(name), readfile(path(old)))
	pcall(delfile, path(old))
	if autoloadName() == old then writefile(AUTOLOAD, name) end
	newName:Set("")
	lib:Log("Renamed to \"" .. name .. "\"")
	refresh(name)
end)
presets:Button("Duplicate", function()
	local old = selected()
	if not old then return end
	local name = old .. " copy"
	local i = 2
	while exists(name) do name = old .. " copy " .. i i += 1 end
	writefile(path(name), readfile(path(old)))
	refresh(name)
end)
presets:Button("Export to clipboard", function()
	snapLayout()
	local data = {}
	for flag, el in lib.elements do data[flag] = lib.encode(el) end
	setclipboard(HttpService:JSONEncode(data))
	lib:Log("Config copied to clipboard")
end)
presets:Button("Import from clipboard", function()
	local ok, data = pcall(function() return HttpService:JSONDecode(getclipboard()) end)
	if not ok or type(data) ~= "table" then return lib:Log("Clipboard has no config") end
	local n = 0
	for flag, saved in data do
		local el = lib.elements[flag]
		if el and pcall(lib.decode, el, saved) then n += 1 end
	end
	lib:Log("Imported " .. n .. " settings")
end)
presets:Button("Delete", function()
	local name = selected()
	if name then
		pcall(delfile, path(name))
		if autoloadName() == name then writefile(AUTOLOAD, "") end
		lib:Log("Deleted config \"" .. name .. "\"")
		refresh()
	end
end, { danger = true, confirm = 2 })
refresh(autoloadName())

do
	local name = autoloadName()
	if exists(name) then lib:LoadConfig(PREFIX .. name) end
end

-- auto save: any element change marks dirty, written 1.5 s after the last change
do
	local dirty, alive = 0, true
	local loadingNow = false
	local oldLoad = lib.LoadConfig
	lib.LoadConfig = function(self, ...)
		loadingNow = true
		lib.__loadingConfig = true
		local r = oldLoad(self, ...)
		loadingNow = false
		lib.__loadingConfig = false
		return r
	end
	lib.markDirty = function()
		if not loadingNow then dirty = os.clock() end
	end
	for flag, el in lib.elements do
		if type(el) == "table" and el.callbacks then
			table.insert(el.callbacks, function()
				if not loadingNow and flag ~= "Config auto save" then dirty = os.clock() end
			end)
		end
	end
	task.spawn(function()
		while alive do
			task.wait(0.5)
			if dirty > 0 and os.clock() - dirty > 1.5 then
				dirty = 0
				local name = selected()
				if name and lib.flags["Config auto save"] then
					snapLayout()
					pcall(writefile, path(name), HttpService:JSONEncode((function()
						local data = {}
						for f, el in lib.elements do data[f] = lib.encode(el) end
						return data
					end)()))
				end
			end
		end
	end)
	win:OnDestroy(function() alive = false end)
end

---------------------------------------------------------------- layout
-- modules place their groups; here every tab gets its final order, columns and heights
local function arrange(tab, order)
	local byTitle = {}
	for _, g in tab.groups do byTitle[g.title] = g end
	local list = {}
	for _, o in order do
		local g = byTitle[o[1]]
		if g then
			g.column, g.request = o[2], o[3]
			table.insert(list, g)
			byTitle[o[1]] = nil
		end
	end
	for _, g in tab.groups do
		if byTitle[g.title] then table.insert(list, g) end
	end
	table.clear(tab.groups)
	for _, g in list do table.insert(tab.groups, g) end
	tab:_layout()
end
-- the world look is one setup for every map: its per-map cards are not wanted here
for i, g in tabs.visuals.groups do
	if g.title == "Maps" then
		table.remove(tabs.visuals.groups, i)
		g.outer:Destroy()
		break
	end
end
-- the two columns share their split line wherever a tab has two groups a side
arrange(tabs.legit, { { "Aimbot", 1 }, { "Triggerbot", 2, 290 }, { "Prediction visualizer", 2 } })
arrange(tabs.combat, { { "Silent aim", 1 }, { "Grenade prediction", 2, 240 }, { "Hit effects", 2 } })
arrange(tabs.players, { { "Player ESP", 1, 290 }, { "Inventory checker", 1 }, { "Chams", 2, 290 }, { "Rare loot alerts", 2 } })
-- world.lua asks for a narrow first column (its map cards); here both columns are equal
tabs.visuals.split = 0.5
arrange(tabs.visuals, { { "World", 1 }, { "Render", 2, 150 }, { "Weather", 2, 150 }, { "Bullet tracers", 2 } })
arrange(tabs.world, { { "Loot", 1 }, { "Map", 2, 240 }, { "Finder", 2 } })
arrange(tabs.view, { { "Crosshair", 1 }, { "View", 2, 340 }, { "Local chams", 2 } })
arrange(tabs.player, { { "Fly", 1 }, { "Warnings", 2 } })
arrange(tabs.misc, {
	{ "Menu", 1, 200 }, { "Staff checker", 1, 190 }, { "Anti-AFK", 1 },
	{ "Interface", 2, 200 }, { "Configs", 2 },
})

---------------------------------------------------------------- compact: settings only while on
-- a group's Enabled controls every other row of the group; a feature checkbox controls its own
-- settings (rows found by flag). Hidden rows still keep and save their values.
do
	local DEPENDS = {
		["Nade radius"] = { "Nade radius value" },
		["Hit 2d"] = { "Hit 2d size" },
		["Hit numbers"] = { "Hit numbers size" },
		["Hit sound"] = { "Hit sound file", "Hit volume" },
		["Silent autofire"] = { "Silent af delay", "Silent af tap", "Silent af key on" },
		["Rapid enabled"] = { "Rapid mode", "Rapid burst", "Rapid smart", "Rapid rate" },
		["Draw FOV"] = {},
		["ESP box"] = { "ESP box style", "ESP fill" },
		["ESP health"] = { "ESP health number" },
		["ESP tracers"] = { "ESP tracer origin" },
		["ESP arrows"] = { "ESP arrow radius" },
		["Inv enabled"] = { "Inv radius", "Inv distance", "Inv bots", "Inv scale" },
		["Chams visible"] = { "Chams visible material", "Chams glow" },
		["Chams hidden"] = { "Chams hidden material" },
		["Rare notify"] = { "Rare sound" },
		["R fullbright"] = { "R brightness" },
		["Tracer own"] = {},
		["W crates"] = { "W crates types", "W hide empty" },
		["W contents"] = { "W contents lines" },
		["Cross spin"] = { "Cross spin speed" },
		["FOV enabled"] = { "FOV value", "FOV keep zoom" },
		["Zoom enabled"] = { "Zoom amount", "Zoom speed" },
		["VM enabled"] = { "VM x", "VM y", "VM z", "VM roll", "VM aim reset" },
		["Aspect enabled"] = { "Aspect value" },
		["TP enabled"] = { "TP distance", "TP side" },
		["Local arms"] = { "Local arms material" },
		["Local weapon"] = { "Local weapon material" },
		["Fly enabled"] = { "Fly speed", "Fly vspeed", "Fly direction", "Fly hold", "Fly safety" },
		["Farm deposit"] = { "Farm deposit weapons" },
		["Farm go raid"] = { "Farm raid map" },
		["Raid fight"] = { "Raid range" },
		["Staff kick"] = { "Staff timer" },
		["Watermark"] = { "Watermark position", "Watermark items" },
	}
	for flag, deps in DEPENDS do
		local parent = lib.elements[flag]
		if parent and parent.Controls then
			local kids = {}
			for _, f in deps do
				local el = lib.elements[f]
				if el and el.group then table.insert(kids, el) end
			end
			if #kids > 0 then parent:Controls(table.unpack(kids)) end
		end
	end
	for _, tab in tabs do
		for _, g in tab.groups do
			local master = g.master
			if master and master.Controls then
				local kids = {}
				for _, item in g.items do
					if item ~= master then table.insert(kids, item) end
				end
				if #kids > 0 then master:Controls(table.unpack(kids)) end
			end
		end
	end
end

---------------------------------------------------------------- carry the last settings over
do
	if type(carry) == "table" then
		lib.__loadingConfig = true
		local n = 0
		for flag, saved in carry do
			local el = lib.elements[flag]
			if el and pcall(lib.decode, el, saved) then n += 1 end
		end
		lib.__loadingConfig = false
		getgenv().__delta_carried = n
	end
	-- keep the session file current: any change, written 1 s later
	local dirtyAt, alive = nil, true
	for _, el in lib.elements do
		if type(el) == "table" and el.callbacks then
			table.insert(el.callbacks, function()
				if not lib.__loadingConfig then dirtyAt = os.clock() end
			end)
		end
	end
	local function writeSession()
		local data = {}
		for f, el in lib.elements do
			local ok, v = pcall(lib.encode, el)
			if ok then data[f] = v end
		end
		local pos = win.win.Position
		data["Menu layout"] = string.format("%d,%d,%d,%d", win.w, win.h, pos.X.Offset, pos.Y.Offset)
		pcall(writefile, SESSION, HttpService:JSONEncode(data))
	end
	task.spawn(function()
		local lastLayout
		while alive do
			task.wait(1)
			local pos = win.win.Position
			local layout = string.format("%d,%d,%d,%d", win.w, win.h, pos.X.Offset, pos.Y.Offset)
			if layout ~= lastLayout then
				if lastLayout then dirtyAt = dirtyAt or os.clock() end
				lastLayout = layout
			end
			if dirtyAt and os.clock() - dirtyAt > 1 then
				dirtyAt = nil
				writeSession()
			end
		end
	end)
	win:OnDestroy(function()
		alive = false
		pcall(writeSession)
	end)
end

getgenv().__delta = { lib = lib, win = win }
lib:Log("Project Delta loaded")
