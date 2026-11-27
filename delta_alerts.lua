--[[
	Project Delta rare loot alerts (players tab).

	Inventories replicate in full (ReplicatedStorage.Players.<name>.Inventory, nested bags and
	rigs included), so every few seconds each player's items are checked against the chosen list.
	A player carrying any of them gets a notification (once per item) and is marked in
	getgenv().__delta_special[player] = { items }, which the player ESP draws in the special
	colour at any distance.

	The list: every item worth 8000+, most expensive first; GPS/ammo boxes start unticked (everyone has them).
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live
	local env = getgenv()

	local itemsList = ReplicatedStorage:FindFirstChild("ItemsList")
	local function props(id)
		local it = itemsList and itemsList:FindFirstChild(id)
		return it and it:FindFirstChild("ItemProperties")
	end
	local function displayName(id)
		local p = props(id)
		return p and p:GetAttribute("ItemName") or id
	end

	-- valuable items, display name <-> id
	local list, byName, idToName, defaults = {}, {}, {}, {}
	do
		local rows = {}
		for _, it in itemsList and itemsList:GetChildren() or {} do
			local p = it:FindFirstChild("ItemProperties")
			local price = p and tonumber(p:GetAttribute("Price"))
			local kind = p and p:GetAttribute("ItemType")
			if price and price >= 8000 then
				table.insert(rows, { id = it.Name, price = price, common = kind == "Equipment" or kind == "Magazine" })
			end
		end
		table.sort(rows, function(a, b) return a.price > b.price end)
		for _, r in rows do
			local name = displayName(r.id)
			if byName[name] then name = name .. " (" .. r.id .. ")" end
			byName[name] = r.id
			idToName[r.id] = name
			table.insert(list, name)
			if not r.common then table.insert(defaults, name) end
		end
	end

	---------------------------------------------------------------- menu

	local g = tab:Group("Rare loot alerts", 2)
	g:Enabled({ flag = "Rare enabled", default = true })
	g:MultiDropdown("Items", list, {
		default = defaults,
		flag = "Rare items",
		keepOpen = true,
		info = "Most expensive first. A player carrying any of these gets an alert and the special ESP colour.",
	})
	g:Checkbox("Notifications", { default = true, flag = "Rare notify" })
	g:Checkbox("Alert sound", { default = true, flag = "Rare sound" })
	g:Checkbox("Bots too", { default = false, flag = "Rare bots" })
	local summary = g:Label("Carrying rare loot: none")

	---------------------------------------------------------------- scan

	env.__delta_special = {}
	local special = env.__delta_special
	local told = setmetatable({}, { __mode = "k" }) -- key -> { [id] = true }

	local ping = Instance.new("Sound")
	ping.SoundId = "rbxasset://sounds/electronicpingshort.wav"
	ping.Volume = 0.6
	ping.Parent = game:GetService("SoundService")

	local function scanInv(inv, wanted, found)
		for _, d in inv:GetDescendants() do
			if wanted[d.Name] and props(d.Name) then found[d.Name] = true end
		end
	end

	local function pass()
		local wantedNames = flags["Rare items"]
		local enabled = flags["Rare enabled"]
		local wanted = {}
		if enabled and type(wantedNames) == "table" then
			for name, on in wantedNames do
				if on and byName[name] then wanted[byName[name]] = true end
			end
		end
		local rsp = ReplicatedStorage:FindFirstChild("Players")
		local seen = {}
		local who = {}
		local function check(key, label, inv)
			if not inv then return end
			local found = {}
			scanInv(inv, wanted, found)
			if next(found) then
				seen[key] = true
				special[key] = found
				told[key] = told[key] or {}
				local fresh = {}
				for id in found do
					if not told[key][id] then
						told[key][id] = true
						table.insert(fresh, idToName[id] or id)
					end
				end
				table.insert(who, label)
				if #fresh > 0 and flags["Rare notify"] then
					lib:Log(string.format("Rare loot: %s has %s", label, table.concat(fresh, ", ")))
					if flags["Rare sound"] then pcall(function() ping:Play() end) end
				end
			end
		end
		if next(wanted) then
			for _, p in Players:GetPlayers() do
				if p ~= LocalPlayer then
					local f = rsp and rsp:FindFirstChild(p.Name)
					check(p, p.DisplayName ~= p.Name and (p.DisplayName .. " (@" .. p.Name .. ")") or p.Name, f and f:FindFirstChild("Inventory"))
				end
			end
			if flags["Rare bots"] then
				local zones = workspace:FindFirstChild("AiZones")
				for _, z in zones and zones:GetChildren() or {} do
					for _, m in z:GetChildren() do
						if m:IsA("Model") and m:FindFirstChildOfClass("Humanoid") then
							check(m, (string.gsub(m.Name, "(%l)(%u)", "%1 %2")), m:FindFirstChild("Inventory"))
						end
					end
				end
			end
		end
		for key in special do
			if not seen[key] then special[key] = nil end
		end
		summary:SetText(#who > 0 and ("Carrying rare loot: " .. table.concat(who, ", ")) or "Carrying rare loot: none")
	end

	local alive = true
	task.spawn(function()
		while alive do
			local ok, err = pcall(pass)
			if not ok then
				local st = env.__delta_stats
				st.errors += 1
				st.last = "rare: " .. tostring(err)
			end
			task.wait(3)
		end
	end)

	win:OnDestroy(function()
		alive = false
		table.clear(special)
		ping:Destroy()
	end)
end
