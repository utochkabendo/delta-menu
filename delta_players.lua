--[[
	Project Delta: inventory checker (hold the bind, look at someone), staff checker, anti-AFK.

	Inventories replicate in full: ReplicatedStorage.Players.<name>.Inventory holds one
	ObjectValue per item (name = item id, attrs Slot / Amount / Durability / MaxDurability /
	LoadedAmmo); clothing and bags carry their own Inventory folder with what is inside.
	Bots carry the same folder on their model. Names, prices and icons come from
	ReplicatedStorage.ItemsList.<id>.ItemProperties (ItemName, Price, ItemIcon ImageLabel).

	Staff = rank in the game's group (Vikings Studio, 3765739): New Devs 6, Dev Team 7,
	Moderator 8, Head Moderator 9, Admin 10, Developer 254, Lead developer 255.
]]

return function(lib, win, tab, miscTab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local UserInputService = game:GetService("UserInputService")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live
	local C = lib.colors
	local FONT_REG, FONT_BOLD = lib.fonts.regular, lib.fonts.bold

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local GROUP_ID = 3765739

	local function new(class, props, parent)
		local o = Instance.new(class)
		for k, v in props do o[k] = v end
		o.Parent = parent
		return o
	end
	local function label(parent, str, props)
		local t = new("TextLabel", {
			BackgroundTransparency = 1, Text = str, FontFace = FONT_REG, TextSize = 12,
			TextColor3 = rgb(220, 220, 220), TextXAlignment = Enum.TextXAlignment.Left,
			TextStrokeTransparency = 0.6,
		}, parent)
		for k, v in props or {} do t[k] = v end
		return t
	end

	local gui = new("ScreenGui", { Name = "\0", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 50, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, gethui and gethui() or game:GetService("CoreGui"))

	---------------------------------------------------------------- item data

	local itemList = ReplicatedStorage:FindFirstChild("ItemsList")
	local infoCache = {}
	local function info(id)
		local i = infoCache[id]
		if not i then
			local it = itemList and itemList:FindFirstChild(id)
			local props = it and it:FindFirstChild("ItemProperties")
			local icon = props and props:FindFirstChild("ItemIcon")
			i = {
				name = props and props:GetAttribute("ItemName") or id,
				price = props and tonumber(props:GetAttribute("Price")) or 0,
				icon = icon and icon:IsA("ImageLabel") and icon.Image or "",
			}
			infoCache[id] = i
		end
		return i
	end

	---------------------------------------------------------------- menu: inventory checker

	local inv = tab:Group("Inventory checker", 2, 200)
	local _, invBind = inv:Checkbox("Inventory checker", { default = true, flag = "Inv enabled" })
		:AddKeybind({ default = { "X" }, mode = "On hotkey", flag = "Inv key" })
	inv:Slider("Pick radius", { min = 40, max = 500, default = 160, suffix = "px", flag = "Inv radius", info = "How close to your crosshair someone has to be." })
	inv:Slider("Max distance", { min = 50, max = 2000, step = 50, default = 600, suffix = "st", flag = "Inv distance" })
	inv:Checkbox("Bots too", { default = true, flag = "Inv bots" })
	inv:Slider("Panel scale", { min = 70, max = 150, default = 100, suffix = "%", flag = "Inv scale" })

	---------------------------------------------------------------- inventory panel

	local TILE, GAP, COLS = 46, 4, 8
	local panel = new("Frame", {
		BackgroundColor3 = rgb(17, 17, 17), BorderSizePixel = 0, Visible = false,
		Size = UDim2.fromOffset(COLS * (TILE + GAP) + GAP + 12, 100),
		AnchorPoint = Vector2.new(0, 0.5),
	}, gui)
	local panelScale = new("UIScale", { Scale = 1 }, panel)
	new("UIStroke", { Color = rgb(45, 45, 45), Thickness = 1 }, panel)
	local topLine = new("Frame", { BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 2), BackgroundColor3 = lib.accent }, panel)
	local title = label(panel, "", { Position = UDim2.fromOffset(8, 7), Size = UDim2.new(1, -16, 0, 14), FontFace = FONT_BOLD, TextSize = 13, TextColor3 = rgb(240, 240, 240) })
	local sub = label(panel, "", { Position = UDim2.fromOffset(8, 22), Size = UDim2.new(1, -16, 0, 12), TextSize = 11, TextColor3 = rgb(160, 160, 165) })
	local body = new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(6, 40), Size = UDim2.new(1, -12, 1, -46) }, panel)

	local function tile(parent, x, y, entry)
		local f = new("Frame", { BackgroundColor3 = rgb(28, 28, 30), BorderSizePixel = 0, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(TILE, TILE) }, parent)
		new("UIStroke", { Color = rgb(52, 52, 56), Thickness = 1 }, f)
		if entry.icon ~= "" then
			new("ImageLabel", { BackgroundTransparency = 1, Image = entry.icon, Position = UDim2.fromOffset(3, 3), Size = UDim2.fromOffset(TILE - 6, TILE - 6), ScaleType = Enum.ScaleType.Fit }, f)
		else
			label(f, entry.name, { Size = UDim2.fromScale(1, 1), TextWrapped = true, TextSize = 9, TextXAlignment = Enum.TextXAlignment.Center })
		end
		if entry.amount and entry.amount > 1 then
			label(f, "x" .. entry.amount, { AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -2, 1, -1), Size = UDim2.fromOffset(40, 10), TextSize = 10, TextXAlignment = Enum.TextXAlignment.Right, FontFace = FONT_BOLD })
		end
		if entry.dur then
			local bar = new("Frame", { BorderSizePixel = 0, BackgroundColor3 = rgb(10, 10, 10), Position = UDim2.new(0, 2, 1, -4), Size = UDim2.new(1, -4, 0, 2) }, f)
			new("Frame", { BorderSizePixel = 0, Size = UDim2.fromScale(math.clamp(entry.dur, 0, 1), 1), BackgroundColor3 = rgb(255, 70, 60):Lerp(rgb(120, 230, 90), entry.dur) }, bar)
		end
		-- the name on hover
		label(f, entry.name, { Position = UDim2.fromOffset(2, 1), Size = UDim2.new(1, -4, 0, 10), TextSize = 8, TextTruncate = Enum.TextTruncate.AtEnd, TextColor3 = rgb(200, 200, 200) })
	end

	local SECTION = {
		{ "Weapons", function(slot) return slot == "Melee" or string.find(slot, "^ItemBack") or string.find(slot, "^ItemHip") or string.find(slot, "^Hotbar") end },
		{ "Gear", function(slot) return string.find(slot, "^Equipment") end },
		{ "Clothing", function(slot) return string.find(slot, "^Clothing") end },
	}

	local function entryOf(v)
		local i = info(v.Name)
		local d, md = tonumber(v:GetAttribute("Durability")), tonumber(v:GetAttribute("MaxDurability"))
		return {
			id = v.Name, name = i.name, icon = i.icon, price = i.price,
			amount = tonumber(v:GetAttribute("Amount")) or tonumber(v:GetAttribute("LoadedAmmo")),
			dur = d and md and md > 0 and d / md or nil,
			slot = tostring(v:GetAttribute("Slot") or ""),
		}
	end

	-- the inventory as sections of tiles
	local function collect(folder)
		local sections, total, count = {}, 0, 0
		local bySection = {}
		local containers = {}
		for _, v in folder:GetChildren() do
			local e = entryOf(v)
			total += e.price
			count += 1
			local name = "Other"
			for _, s in SECTION do
				if s[2](e.slot) then name = s[1] break end
			end
			bySection[name] = bySection[name] or {}
			table.insert(bySection[name], e)
			local nested = v:FindFirstChild("Inventory")
			if nested and #nested:GetChildren() > 0 then table.insert(containers, { e.name, nested }) end
		end
		for _, n in { "Weapons", "Gear", "Clothing", "Other" } do
			if bySection[n] then table.insert(sections, { n, bySection[n] }) end
		end
		for _, c in containers do
			local list = {}
			for _, v in c[2]:GetChildren() do
				local e = entryOf(v)
				total += e.price
				count += 1
				table.insert(list, e)
			end
			table.sort(list, function(a, b) return a.price > b.price end)
			table.insert(sections, { c[1], list })
		end
		return sections, total, count
	end

	local shownKey
	local function render(target)
		local folder = target.inv
		local sections, total, count = collect(folder)
		local key = target.name .. "|" .. count .. "|" .. total
		for _, s in sections do
			for _, e in s[2] do key ..= e.id .. (e.amount or "") end
		end
		if key == shownKey then return end
		shownKey = key
		body:ClearAllChildren()
		title.Text = target.name
		sub.Text = string.format("%s%d items · $%s", target.faction and (target.faction .. " · ") or "", count, tostring(math.floor(total)))
		local y = 0
		for _, s in sections do
			label(body, string.upper(s[1]), { Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 12), TextSize = 10, FontFace = FONT_BOLD, TextColor3 = lib.accent })
			y += 14
			for i, e in s[2] do
				local col, row = (i - 1) % COLS, math.floor((i - 1) / COLS)
				tile(body, col * (TILE + GAP), y + row * (TILE + GAP), e)
			end
			y += math.ceil(#s[2] / COLS) * (TILE + GAP) + 4
		end
		if #sections == 0 then
			label(body, "Nothing", { Size = UDim2.new(1, 0, 0, 14), TextColor3 = rgb(140, 140, 140) })
			y = 16
		end
		panel.Size = UDim2.fromOffset(COLS * (TILE + GAP) + GAP + 8, 46 + y)
		topLine.BackgroundColor3 = lib.accent
	end

	---------------------------------------------------------------- target pick

	local bots, lastBots = {}, 0
	local current
	local function candidates()
		local out = {}
		local rsp = ReplicatedStorage:FindFirstChild("Players")
		for _, p in Players:GetPlayers() do
			if p ~= LocalPlayer and p.Character then
				local f = rsp and rsp:FindFirstChild(p.Name)
				local invF = f and f:FindFirstChild("Inventory")
				if invF then table.insert(out, { key = p, char = p.Character, inv = invF, name = p.DisplayName, faction = p.Character:GetAttribute("Faction") }) end
			end
		end
		if flags["Inv bots"] then
			local now = os.clock()
			if now - lastBots > 1 then
				lastBots = now
				table.clear(bots)
				local zones = workspace:FindFirstChild("AiZones")
				for _, z in zones and zones:GetChildren() or {} do
					for _, m in z:GetChildren() do
						if m:IsA("Model") and m:FindFirstChildOfClass("Humanoid") and m:FindFirstChild("Inventory") then table.insert(bots, m) end
					end
				end
			end
			for _, m in bots do
				if m.Parent then table.insert(out, { key = m, char = m, inv = m.Inventory, name = (string.gsub(m.Name, "(%l)(%u)", "%1 %2")), faction = m:GetAttribute("Faction") }) end
			end
		end
		return out
	end

	local function pick()
		local cam = workspace.CurrentCamera
		local center = cam.ViewportSize / 2
		local radius = flags["Inv radius"] or 160
		local maxDist = flags["Inv distance"] or 600
		local best, bestD
		for _, c in candidates() do
			local root = c.char:FindFirstChild("HumanoidRootPart") or c.char:FindFirstChild("UpperTorso")
			if root then
				local dist = (root.Position - cam.CFrame.Position).Magnitude
				local sp, vis = cam:WorldToViewportPoint(root.Position)
				if vis and dist <= maxDist then
					local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
					-- keep the one already shown unless someone is clearly closer to the crosshair
					if current and c.key == current.key then d *= 0.6 end
					if d <= radius and (not bestD or d < bestD) then best, bestD = c, d end
				end
			end
		end
		return best
	end

	local lastPick = 0
	local function stepInventory()
		local active = flags["Inv enabled"] and invBind:Active()
		if not active then
			current = nil
			panel.Visible = false
			shownKey = nil
			return
		end
		local now = os.clock()
		if now - lastPick > 0.1 then
			lastPick = now
			current = pick()
		end
		if not current or not current.inv.Parent then
			panel.Visible = false
			return
		end
		render(current)
		local vp = workspace.CurrentCamera.ViewportSize
		panelScale.Scale = (flags["Inv scale"] or 100) / 100
		panel.Position = UDim2.fromOffset(vp.X / 2 + 70, vp.Y / 2)
		panel.Visible = true
	end

	---------------------------------------------------------------- staff checker

	local ROLES = { "Tester", "Content creator", "Test Coordinator", "New Devs", "Dev Team", "Moderator", "Head Moderator", "Admin", "Developer", "Lead developer" }
	local RANK = { Tester = 3, ["Content creator"] = 4, ["Test Coordinator"] = 5, ["New Devs"] = 6, ["Dev Team"] = 7, Moderator = 8, ["Head Moderator"] = 9, Admin = 10, Developer = 254, ["Lead developer"] = 255 }
	local staffG = miscTab:Group("Staff checker", 1, 186)
	staffG:Enabled({ flag = "Staff enabled", default = true })
	staffG:MultiDropdown("Alert on", ROLES, { default = { "New Devs", "Dev Team", "Moderator", "Head Moderator", "Admin", "Developer", "Lead developer" }, flag = "Staff roles" })
	staffG:Checkbox("Leave if not accepted", { default = true, flag = "Staff kick" })
	staffG:Slider("Time to accept", { min = 5, max = 60, default = 15, suffix = "s", flag = "Staff timer" })
	local staffLabel = staffG:Label("Staff here: checking...")

	local rankOf = {} -- player -> { rank, role }
	local accepted = {} -- player -> true
	local alertGui = new("Frame", {
		BackgroundColor3 = rgb(40, 8, 8), BorderSizePixel = 0, Visible = false,
		AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 70), Size = UDim2.fromOffset(420, 92),
	}, gui)
	new("UIStroke", { Color = rgb(255, 60, 60), Thickness = 1 }, alertGui)
	new("Frame", { BorderSizePixel = 0, BackgroundColor3 = rgb(255, 50, 50), Size = UDim2.new(1, 0, 0, 2) }, alertGui)
	local alertTitle = label(alertGui, "STAFF ON THE SERVER", { Position = UDim2.fromOffset(12, 8), Size = UDim2.new(1, -24, 0, 16), FontFace = FONT_BOLD, TextSize = 14, TextColor3 = rgb(255, 90, 90) })
	local alertText = label(alertGui, "", { Position = UDim2.fromOffset(12, 27), Size = UDim2.new(1, -24, 0, 28), TextSize = 12, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, TextColor3 = rgb(240, 220, 220) })
	-- Modal: frees the mouse in first person while the alert is up
	local acceptBtn = new("TextButton", {
		BackgroundColor3 = rgb(150, 25, 25), BorderSizePixel = 0, AutoButtonColor = true, Modal = true,
		Position = UDim2.fromOffset(12, 60), Size = UDim2.new(1, -24, 0, 24),
		FontFace = FONT_BOLD, TextSize = 12, TextColor3 = rgb(255, 255, 255), Text = "I accept the risk",
	}, alertGui)
	new("UIStroke", { Color = rgb(255, 90, 90), Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, acceptBtn)

	local alert = nil -- { players = {...}, deadline, test }
	local function pending()
		local list = {}
		local roles = flags["Staff roles"]
		for p, r in rankOf do
			if p.Parent == Players and not accepted[p] and type(roles) == "table" and roles[r.role] then table.insert(list, p) end
		end
		return list
	end
	local function refreshLabel()
		local names = {}
		for p, r in rankOf do
			if p.Parent == Players and RANK[r.role] then table.insert(names, p.Name .. " (" .. r.role .. ")") end
		end
		staffLabel.label.Text = #names > 0 and ("Staff here: " .. table.concat(names, ", ")) or "Staff here: none"
	end
	acceptBtn.MouseButton1Click:Connect(function()
		if alert then
			for _, p in alert.players do accepted[p] = true end
		end
		alert = nil
		alertGui.Visible = false
	end)

	local function check(p)
		if p == LocalPlayer then return end
		task.spawn(function()
			local okR, rank = pcall(p.GetRankInGroup, p, GROUP_ID)
			local okN, role = pcall(p.GetRoleInGroup, p, GROUP_ID)
			if okR and rank and rank > 0 then
				rankOf[p] = { rank = rank, role = okN and role or tostring(rank) }
				refreshLabel()
			end
		end)
	end
	for _, p in Players:GetPlayers() do check(p) end
	local conns = {}
	table.insert(conns, Players.PlayerAdded:Connect(check))
	table.insert(conns, Players.PlayerRemoving:Connect(function(p)
		rankOf[p] = nil
		accepted[p] = nil
		task.defer(refreshLabel)
	end))
	task.delay(4, refreshLabel)

	staffG:Button("Test alert", function()
		alert = { players = {}, deadline = os.clock() + (flags["Staff timer"] or 15), test = true }
	end)

	local function stepStaff()
		local now = os.clock()
		if flags["Staff enabled"] then
			local list = pending()
			if #list > 0 and not (alert and not alert.test) then
				alert = { players = list, deadline = now + (flags["Staff timer"] or 15) }
			elseif alert and not alert.test then
				alert.players = list
				if #list == 0 then alert = nil end
			end
		elseif alert and not alert.test then
			alert = nil
		end
		if not alert then
			alertGui.Visible = false
			return
		end
		local left = math.max(0, alert.deadline - now)
		local names = {}
		for _, p in alert.players do
			local r = rankOf[p]
			table.insert(names, p.Name .. " - " .. (r and r.role or "staff"))
		end
		alertText.Text = (alert.test and "Test alert. " or (table.concat(names, ", ") .. ". "))
			.. (flags["Staff kick"] and string.format("You leave the server in %d s unless you accept the risk.", math.ceil(left)) or "Accept to hide this.")
		alertGui.Visible = true
		if left <= 0 then
			if alert.test then
				alert = nil
				alertGui.Visible = false
				lib:Log("Test alert: you would have been disconnected now")
			elseif flags["Staff kick"] then
				LocalPlayer:Kick("01 Модер на сервере")
			end
		end
	end

	---------------------------------------------------------------- anti-AFK

	local afkG = miscTab:Group("Anti-AFK", 1, 60)
	afkG:Checkbox("Anti-AFK", { default = true, flag = "Anti afk", info = "Stops Roblox's 20-minute idle kick." })
	local VirtualUser = game:GetService("VirtualUser")
	table.insert(conns, LocalPlayer.Idled:Connect(function()
		if flags["Anti afk"] then
			pcall(function()
				VirtualUser:CaptureController()
				VirtualUser:ClickButton2(Vector2.zero)
			end)
		end
	end))

	---------------------------------------------------------------- frame

	local stats = getgenv().__delta_stats
	RunService:BindToRenderStep("delta_players", Enum.RenderPriority.Last.Value, function()
		local ok, err = pcall(stepInventory)
		if not ok then
			stats.errors += 1
			stats.last = "inventory: " .. tostring(err)
		end
		ok, err = pcall(stepStaff)
		if not ok then
			stats.errors += 1
			stats.last = "staff: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_players")
		for _, c in conns do c:Disconnect() end
		gui:Destroy()
	end)
end
