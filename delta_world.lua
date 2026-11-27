--[[
	Project Delta world ESP.

	Where things live:
	  workspace.Containers[.<zone>].<type>   loot containers: Model with Inventory + Properties,
	                                          attr DisplayName. Inventory children are ObjectValues
	                                          named after the item (attrs Amount, Durability...)
	  workspace.DroppedItems                  loose items (Model, attr DisplayName) and bodies
	                                          (Models with a Humanoid, same Inventory folder)
	  workspace.NoCollision.ExitLocations     extracts: Part "Exit", attr ZoneRadius
	  workspace.AiZones.<zone>                bots (Humanoid), mines (PMN2...), anomalies
	  workspace.QuestItems / Vehicles
	ReplicatedStorage.ItemsList.<name>.ItemProperties has ItemName and Price for every item, and
	ReplicatedStorage.LootContainers lists every container type, so the finder knows all of them
	before any is streamed in. The map streams, so the scan runs once a second.
]]

return function(lib, win, tab)
	local RunService = game:GetService("RunService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Players = game:GetService("Players")
	local flags = lib.live

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local function colorOf(flag, fallback)
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value, el.alpha or 1 end
		return fallback, 1
	end

	---------------------------------------------------------------- game data

	-- item name -> { name = display name, price = number }
	local ITEMS, itemByDisplay = {}, {}
	local itemList = ReplicatedStorage:FindFirstChild("ItemsList")
	for _, it in itemList and itemList:GetChildren() or {} do
		local props = it:FindFirstChild("ItemProperties")
		local name = props and props:GetAttribute("ItemName") or it.Name
		ITEMS[it.Name] = { name = name, price = props and tonumber(props:GetAttribute("Price")) or 0, type = props and props:GetAttribute("ItemType") }
		itemByDisplay[name] = it.Name
	end
	local function itemInfo(id)
		local i = ITEMS[id]
		if not i then
			i = { name = id, price = 0 }
			ITEMS[id] = i
		end
		return i
	end

	local CONTAINER_TYPES = {}
	local lc = ReplicatedStorage:FindFirstChild("LootContainers")
	for _, m in lc and lc:GetChildren() or {} do
		local n = m:GetAttribute("DisplayName") or m.Name
		if not table.find(CONTAINER_TYPES, n) then table.insert(CONTAINER_TYPES, n) end
	end
	table.sort(CONTAINER_TYPES)

	---------------------------------------------------------------- menu

	local loot = tab:Group("Loot", 1, 506)
	loot:Enabled({ flag = "World enabled", default = false })
	loot:Checkbox("Containers", { default = true, flag = "W crates" }):AddColor({ default = rgb(240, 200, 90), flag = "W crates color" })
	loot:MultiDropdown(nil, CONTAINER_TYPES, { default = CONTAINER_TYPES, flag = "W crates types" })
	loot:Checkbox("Hide empty containers", { default = true, flag = "W hide empty" })
	loot:Checkbox("Dropped items", { default = true, flag = "W drops" }):AddColor({ default = rgb(150, 220, 255), flag = "W drops color" })
	loot:Checkbox("Bodies", { default = true, flag = "W bodies" }):AddColor({ default = rgb(255, 150, 110), flag = "W bodies color" })
	loot:Checkbox("Contents", { default = true, flag = "W contents", info = "Lists what is inside containers and bodies, most valuable first." })
	loot:Slider("Contents lines", { min = 1, max = 8, default = 3, flag = "W contents lines" })
	loot:Checkbox("Value", { default = true, flag = "W value" })
	loot:Slider("Min value", { min = 0, max = 20000, step = 100, default = 0, format = function(v) return "$" .. v end, flag = "W min value", info = "Hides containers, bodies and items worth less than this." })
	loot:Slider("Max distance", { min = 50, max = 3000, step = 50, default = 500, suffix = "st", flag = "W max distance" })
	loot:Checkbox("Distance", { default = true, flag = "W distance" })
	loot:Checkbox("Dot", { default = true, flag = "W dot" })
	loot:Checkbox("Fade with distance", { default = true, flag = "W fade" })
	loot:Slider("Text size", { min = 10, max = 18, default = 13, suffix = "px", flag = "W text size" })

	local ent = tab:Group("Map", 2, 236)
	ent:Enabled({ flag = "World map enabled", default = false })
	ent:Checkbox("Exits", { default = true, flag = "W exits" }):AddColor({ default = rgb(110, 255, 140), flag = "W exits color" })
	ent:Checkbox("Exits at any distance", { default = true, flag = "W exits far" })
	ent:Checkbox("Bots", { default = false, flag = "W bots" }):AddColor({ default = rgb(255, 90, 80), flag = "W bots color" })
	ent:Checkbox("Mines & traps", { default = true, flag = "W mines" }):AddColor({ default = rgb(255, 60, 60), flag = "W mines color" })
	ent:Checkbox("Anomalies", { default = true, flag = "W anomalies" }):AddColor({ default = rgb(190, 120, 255), flag = "W anomalies color" })
	ent:Checkbox("Quest items", { default = true, flag = "W quest" }):AddColor({ default = rgb(255, 230, 120), flag = "W quest color" })
	ent:Checkbox("Vehicles", { default = false, flag = "W vehicles" }):AddColor({ default = rgb(200, 200, 210), flag = "W vehicles color" })

	-- finder: any container type, any item (found inside containers, bodies or on the ground),
	-- and any other object name seen on the map
	local catalogue, catalogueList = {}, {}
	local function remember(key)
		if key and key ~= "" and not catalogue[key] then
			catalogue[key] = true
			table.insert(catalogueList, key)
			table.sort(catalogueList)
		end
	end
	for _, n in CONTAINER_TYPES do remember(n) end
	for _, i in ITEMS do remember(i.name) end

	local other = tab:Group("Finder", 2, 264)
	other:Enabled({ flag = "Other enabled", default = false })
	local search = other:Textbox(nil, { placeholder = "Search containers / items" })
	other:MultiDropdown("Show", function()
		local q = string.lower(search:Get() or "")
		if q == "" then return catalogueList end
		local out = {}
		for _, key in catalogueList do
			if string.find(string.lower(key), q, 1, true) then table.insert(out, key) end
		end
		return out
	end, { default = {}, flag = "Other types" })
	other:Label("Color"):AddColor({ default = rgb(120, 255, 200), flag = "Other color" })
	other:Slider("Max distance", { min = 50, max = 5000, step = 50, default = 1500, suffix = "st", flag = "Other max distance" })
	other:Checkbox("Ignore loot filters", { default = true, flag = "Other ignore filters", info = "Picked things show even if their category is off or below the min value." })

	---------------------------------------------------------------- scanning

	local items = {}

	local function partOf(inst)
		if inst:IsA("BasePart") then return inst end
		return (inst:IsA("Model") and inst.PrimaryPart) or inst:FindFirstChildWhichIsA("BasePart", true)
	end

	-- Inventory folder -> list of { name, amount, price } sorted by value, total value, count
	local function contents(inv)
		local list, total = {}, 0
		if not inv then return list, 0 end
		for _, v in inv:GetChildren() do
			local info = itemInfo(v.Name)
			local amount = tonumber(v:GetAttribute("Amount")) or 1
			local value = info.price
			total += value
			table.insert(list, { name = info.name, amount = amount, value = value })
		end
		table.sort(list, function(a, b) return a.value > b.value end)
		return list, math.floor(total)
	end

	local MOVING = { bots = true, bodies = true, drops = true, vehicles = true }
	local function add(cat, inst, text, key, inv)
		local part = partOf(inst)
		if not part then return end
		remember(key)
		local list, total = contents(inv)
		local names = {}
		for _, c in list do names[c.name] = true end
		table.insert(items, {
			cat = cat, inst = inst, part = part, text = text, key = key,
			list = list, total = total, names = names, empty = inv ~= nil and #list == 0,
			pos = not MOVING[cat] and part.Position or nil,
		})
	end

	local function scanContainers(node)
		for _, c in node:GetChildren() do
			if c:FindFirstChild("Inventory") and c:FindFirstChild("Properties") then
				add("crates", c, c:GetAttribute("DisplayName") or c.Name, c:GetAttribute("DisplayName") or c.Name, c.Inventory)
			elseif c:IsA("Folder") or c:IsA("Model") then
				scanContainers(c)
			end
		end
	end

	local function scan()
		table.clear(items)
		local cont = workspace:FindFirstChild("Containers")
		if cont then scanContainers(cont) end
		local dropped = workspace:FindFirstChild("DroppedItems")
		if dropped then
			for _, m in dropped:GetChildren() do
				if m:FindFirstChildOfClass("Humanoid") then
					local owner = m:GetAttribute("DisplayName") or m.Name
					local isPlayer = Players:FindFirstChild(m.Name) ~= nil
					add("bodies", m, (isPlayer and "Body · " or "") .. owner, "Body", m:FindFirstChild("Inventory"))
				else
					local id = m.Name
					local info = itemInfo(id)
					add("drops", m, m:GetAttribute("DisplayName") or info.name, info.name)
					local it = items[#items]
					if it and it.inst == m then
						it.total = info.price
						it.names[info.name] = true
					end
				end
			end
		end
		local exits = workspace:FindFirstChild("NoCollision") and workspace.NoCollision:FindFirstChild("ExitLocations")
		if exits then
			for _, e in exits:GetChildren() do
				if e:IsA("BasePart") then add("exits", e, "Exit", "Exit") end
			end
		end
		local zones = workspace:FindFirstChild("AiZones")
		if zones then
			for _, z in zones:GetChildren() do
				for _, m in z:GetChildren() do
					if m:IsA("Model") then
						local hum = m:FindFirstChildOfClass("Humanoid")
						if hum then
							if hum.Health > 0 then add("bots", m, (string.gsub(m.Name, "(%l)(%u)", "%1 %2")), "Bot") end
						elseif string.find(m.Name, "Anomaly", 1, true) then
							add("anomalies", m, (string.gsub(string.gsub(m.Name, "Anomaly", ""), "(%l)(%u)", "%1 %2")) .. " anomaly", m.Name)
						else
							add("mines", m, m.Name, m.Name)
						end
					end
				end
			end
		end
		local quest = workspace:FindFirstChild("QuestItems")
		if quest then
			for _, m in quest:GetChildren() do add("quest", m, m:GetAttribute("DisplayName") or m.Name, m.Name) end
		end
		local veh = workspace:FindFirstChild("Vehicles")
		if veh then
			for _, m in veh:GetChildren() do add("vehicles", m, m.Name, m.Name) end
		end
	end

	-- category -> master flag, colour flag, group master flag
	local CAT = {
		crates = { "W crates", "W crates color" },
		drops = { "W drops", "W drops color" },
		bodies = { "W bodies", "W bodies color" },
		exits = { "W exits", "W exits color" },
		bots = { "W bots", "W bots color" },
		mines = { "W mines", "W mines color" },
		anomalies = { "W anomalies", "W anomalies color" },
		quest = { "W quest", "W quest color" },
		vehicles = { "W vehicles", "W vehicles color" },
	}
	local LOOT = { crates = true, drops = true, bodies = true }

	---------------------------------------------------------------- drawing

	local FONT = Drawing.Fonts and Drawing.Fonts.Plex or 2
	local pool, used = {}, 0
	local function slot(i)
		local s = pool[i]
		if s then return s end
		s = {}
		s.text = Drawing.new("Text")
		s.text.Center, s.text.Outline, s.text.Font = true, true, FONT
		s.text.OutlineColor = Color3.new()
		s.text.Visible = false
		s.sub = Drawing.new("Text")
		s.sub.Center, s.sub.Outline, s.sub.Font = true, true, FONT
		s.sub.OutlineColor = Color3.new()
		s.sub.Visible = false
		s.dot = Drawing.new("Circle")
		s.dot.Filled, s.dot.NumSides, s.dot.Radius = true, 10, 2.5
		s.dot.Visible = false
		pool[i] = s
		return s
	end

	local function money(v)
		if v >= 1000 then return string.format("$%.1fk", v / 1000) end
		return "$" .. math.floor(v)
	end

	local lastScan = 0
	local function step()
		local now = os.clock()
		local otherOn = flags["Other enabled"]
		local lootOn, mapOn = flags["World enabled"], flags["World map enabled"]
		local on = lootOn or mapOn or otherOn
		if on and now - lastScan > 1 then
			lastScan = now
			scan()
		end
		local n = 0
		if on then
			local cam = workspace.CurrentCamera
			local camPos = cam.CFrame.Position
			local maxDist = flags["W max distance"] or 500
			local otherDist = flags["Other max distance"] or 1500
			local picked = otherOn and flags["Other types"] or nil
			if picked and next(picked) == nil then picked = nil end
			local ignoreFilters = flags["Other ignore filters"]
			local otherCol, otherA = colorOf("Other color", rgb(120, 255, 200))
			local size = flags["W text size"] or 13
			local showDist, showDot, fade = flags["W distance"], flags["W dot"], flags["W fade"]
			local showContents, showValue = flags["W contents"], flags["W value"]
			local lines = flags["W contents lines"] or 3
			local minValue = flags["W min value"] or 0
			local crateTypes = flags["W crates types"]
			local hideEmpty = flags["W hide empty"]
			local exitsFar = flags["W exits far"]
			local cache = {}
			for _, it in items do
				-- picked in the finder: the thing itself, or a container/body holding a picked item
				local hit
				if picked then
					if picked[it.key] or picked[it.text] then
						hit = it.text
					else
						for name in picked do
							if it.names[name] then
								hit = name .. " in " .. it.text
								break
							end
						end
					end
				end
				local c, range
				if hit and (ignoreFilters or (CAT[it.cat] and flags[CAT[it.cat][1]])) then
					c, range = { col = otherCol, a = otherA }, otherDist
				else
					c = cache[it.cat]
					if c == nil then
						local def = CAT[it.cat]
						local master = LOOT[it.cat] and lootOn or (not LOOT[it.cat] and mapOn)
						if def and master and flags[def[1]] then
							local col, a = colorOf(def[2], Color3.new(1, 1, 1))
							c = { col = col, a = a }
						else
							c = false
						end
						cache[it.cat] = c
					end
					if not c then continue end
					if it.cat == "crates" then
						if type(crateTypes) == "table" and not crateTypes[it.key] then continue end
						if hideEmpty and it.empty then continue end
					end
					if LOOT[it.cat] and it.total < minValue and not (it.cat == "crates" and it.empty and not hideEmpty) then continue end
					range = (it.cat == "exits" and exitsFar) and math.huge or maxDist
				end
				local pos = it.pos
				if not pos then
					local part = it.part
					if not part.Parent then continue end
					pos = part.Position
				end
				local dist = (pos - camPos).Magnitude
				if dist > range then continue end
				local sp, visible = cam:WorldToViewportPoint(pos)
				if not visible then continue end
				if lib.overMenu and lib.overMenu(sp.X - 70, sp.Y - 20, sp.X + 70, sp.Y + 40) then continue end
				n += 1
				local s = slot(n)
				local opacity = c.a
				if fade and range ~= math.huge then opacity *= 1 - math.clamp((dist / range - 0.6) / 0.4, 0, 0.75) end
				local str = hit or it.text
				if showValue and LOOT[it.cat] and it.total > 0 then str = str .. "  " .. money(it.total) end
				if showDist then str = str .. "  " .. math.floor(dist / 5 + 0.5) * 5 .. "st" end
				local t = s.text
				if s.str ~= str then s.str = str t.Text = str end
				if s.size ~= size then
					s.size = size
					t.Size = size
					s.sub.Size = size - 2
				end
				t.Color, t.Transparency = c.col, opacity
				local y = sp.Y - (showDot and size + 3 or size / 2)
				t.Position = Vector2.new(sp.X, y)
				if not s.shown then s.shown = true t.Visible = true end
				-- contents under the dot
				local sub = ""
				if showContents and it.list and #it.list > 0 and it.cat ~= "drops" then
					local parts = {}
					for i = 1, math.min(lines, #it.list) do
						local e = it.list[i]
						table.insert(parts, e.amount > 1 and (e.name .. " x" .. e.amount) or e.name)
					end
					if #it.list > lines then table.insert(parts, "+" .. (#it.list - lines) .. " more") end
					sub = table.concat(parts, "\n")
				end
				if sub ~= "" then
					if s.subStr ~= sub then s.subStr = sub s.sub.Text = sub end
					s.sub.Position = Vector2.new(sp.X, sp.Y + 5)
					s.sub.Color, s.sub.Transparency = Color3.fromRGB(215, 215, 220), opacity * 0.9
					if not s.subShown then s.subShown = true s.sub.Visible = true end
				elseif s.subShown then
					s.subShown = false
					s.sub.Visible = false
				end
				if s.dotShown ~= showDot then s.dotShown = showDot s.dot.Visible = showDot end
				if showDot then
					s.dot.Position, s.dot.Color, s.dot.Transparency = Vector2.new(sp.X, sp.Y), c.col, opacity
				end
			end
		end
		for i = n + 1, used do
			local s = pool[i]
			s.text.Visible, s.dot.Visible, s.sub.Visible = false, false, false
			s.shown, s.dotShown, s.subShown = false, false, false
		end
		used = n
	end

	local stats = getgenv().__delta_stats
	RunService:BindToRenderStep("delta_world", Enum.RenderPriority.Camera.Value + 6, function()
		local t0 = os.clock()
		local ok, err = pcall(step)
		stats.world = os.clock() - t0
		if not ok then
			stats.errors += 1
			stats.last = "world: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_world")
		for _, s in pool do
			pcall(function() s.text:Remove() end)
			pcall(function() s.sub:Remove() end)
			pcall(function() s.dot:Remove() end)
		end
	end)
end
