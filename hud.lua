--[[
	HUD: the gamesense watermark ("game" white, "sense" in the menu colour, then whatever you pick:
	name, fps, ping, time, date, players, speed) in any screen corner or edge, and gamesense
	keybind indicators: big bold words on the left of the screen for every bind that is on.

	loadstring(readfile("skeetlib/hud.lua"))()(lib, win, tab)
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local Stats = game:GetService("Stats")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live
	local C = lib.colors

	local group = tab:Group("Interface", 2)
	group:Enabled({ flag = "Interface enabled" })
	group:Checkbox("Watermark", { default = true, flag = "Watermark" }):Controls(
		group:Dropdown("Position", { "Top right", "Top center", "Top left", "Bottom right", "Bottom center", "Bottom left" }, { default = "Top right", flag = "Watermark position" }),
		group:MultiDropdown("Show", { "Username", "FPS", "Ping", "Time", "Date", "Players", "Speed" }, { default = { "Username", "FPS", "Ping", "Time" }, flag = "Watermark items" })
	)
	group:Checkbox("Keybind indicators", { default = true, flag = "Keybind indicators" })

	local hui = (gethui and gethui()) or game:GetService("CoreGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "skeet_hud"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 9500
	gui.Parent = hui

	local function new(class, props, parent)
		local inst = Instance.new(class)
		for k, v in props do
			inst[k] = v
		end
		inst.Parent = parent
		return inst
	end
	local function rect(parent, x, y, w, h, color, z)
		return new("Frame", { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BackgroundColor3 = color, BorderSizePixel = 0, ZIndex = z or 1 }, parent)
	end

	---------------------------------------------------------------- watermark

	-- the menu's own frame in small: black rim, grey edge, textured body, rainbow line on top
	local mark = rect(gui, 0, 0, 200, 24, C.outer, 1)
	mark.Visible = false
	local edge = rect(mark, 1, 1, 0, 0, C.frame, 2)
	edge.Size = UDim2.new(1, -2, 1, -2)
	local body = rect(edge, 1, 1, 0, 0, Color3.fromRGB(21, 21, 21), 3)
	body.Size = UDim2.new(1, -2, 1, -2)
	new("ImageLabel", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Image = lib.asset("tile"),
		ScaleType = Enum.ScaleType.Tile,
		TileSize = UDim2.fromOffset(8, 8),
		ResampleMode = Enum.ResamplerMode.Pixelated,
		ZIndex = 4,
	}, body)
	local line = rect(body, 0, 0, 0, 1, Color3.new(1, 1, 1), 5)
	line.Size = UDim2.new(1, 0, 0, 1)
	new("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(55, 177, 218)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(201, 84, 192)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(204, 227, 54)),
		}),
	}, line)
	local text = new("TextLabel", {
		BackgroundTransparency = 1,
		FontFace = lib.fonts.regular,
		TextSize = 11,
		RichText = true,
		TextColor3 = C.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(8, 5),
		Size = UDim2.fromOffset(600, 14),
		ZIndex = 6,
	}, body)
	new("UIScale", { Scale = 0.976 }, text)

	local fps, frames, fpsSince = 0, 0, os.clock()
	local lastText = 0

	local function hex(color)
		return string.format("#%02X%02X%02X", color.R * 255, color.G * 255, color.B * 255)
	end

	local function pingMs()
		local ok, value = pcall(function()
			return Stats.Network.ServerStatsItem["Data Ping"]:GetValue()
		end)
		if ok and value then
			return value
		end
		return LocalPlayer:GetNetworkPing() * 2000
	end

	local function buildText()
		local items = flags["Watermark items"] or {}
		local parts = { string.format('<font color="#FFFFFF">game</font><font color="%s">sense</font>', hex(lib.accent)) }
		if items.Username then
			table.insert(parts, LocalPlayer.DisplayName)
		end
		if items.FPS then
			table.insert(parts, fps .. " fps")
		end
		if items.Ping then
			table.insert(parts, "delay: " .. math.floor(pingMs() + 0.5) .. "ms")
		end
		if items.Time then
			table.insert(parts, os.date("%H:%M:%S"))
		end
		if items.Date then
			table.insert(parts, os.date("%d.%m.%Y"))
		end
		if items.Players then
			table.insert(parts, #Players:GetPlayers() .. " players")
		end
		if items.Speed then
			local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
			local v = root and root.AssemblyLinearVelocity or Vector3.zero
			table.insert(parts, math.floor(Vector3.new(v.X, 0, v.Z).Magnitude + 0.5) .. " u/s")
		end
		return table.concat(parts, '<font color="#5A5A5A">  |  </font>')
	end

	local function placeMark()
		local viewport = gui.AbsoluteSize
		local inset = math.max(0, -gui.AbsolutePosition.Y)
		local width = math.ceil(text.TextBounds.X * 0.976) + 20
		mark.Size = UDim2.fromOffset(width, 24)
		local position = flags["Watermark position"] or "Top right"
		local x
		if string.find(position, "left") then
			x = 14
		elseif string.find(position, "center") then
			x = math.floor(viewport.X / 2 - width / 2)
		else
			x = viewport.X - width - 14
		end
		local y = string.find(position, "Top") and 14 + inset or viewport.Y - 24 - 14
		mark.Position = UDim2.fromOffset(x, y)
		-- the logs live in the top-right corner too
		lib:SetLogOffset((mark.Visible and position == "Top right") and 32 or 0)
	end

	---------------------------------------------------------------- keybind indicators

	-- gamesense style: big bold words with a hard shadow, stacked upwards from under the middle
	-- of the screen's left side, each one fading in and out
	local indicators = {} -- [bind] = { label, shadow, alpha }
	local holder = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }, gui)

	local function indicatorFor(bind)
		local entry = indicators[bind]
		if not entry then
			local function make(color, z)
				return new("TextLabel", {
					BackgroundTransparency = 1,
					FontFace = lib.fonts.bold,
					TextSize = 26,
					TextColor3 = color,
					TextXAlignment = Enum.TextXAlignment.Left,
					Size = UDim2.fromOffset(400, 30),
					ZIndex = z,
					TextTransparency = 1,
				}, holder)
			end
			entry = { shadow = make(Color3.new(), 1), label = make(Color3.new(1, 1, 1), 2), alpha = 0, y = nil }
			indicators[bind] = entry
		end
		return entry
	end

	local function stepIndicators(dt)
		local show = flags["Keybind indicators"]
		local viewport = gui.AbsoluteSize
		local row = 0
		for _, bind in win.binds do
			local title = bind.title
			local on = show and title and title ~= "Menu key" and bind.mode ~= "Always on" and #bind.keys > 0 and bind:Active()
			local entry = (on or indicators[bind]) and indicatorFor(bind)
			if entry then
				entry.alpha += ((on and 1 or 0) - entry.alpha) * math.min(1, dt * 12)
				local targetY = viewport.Y * 0.66 - row * 30
				entry.y = entry.y and entry.y + (targetY - entry.y) * math.min(1, dt * 14) or targetY
				local word = string.upper(title)
				entry.label.Text, entry.shadow.Text = word, word
				entry.label.TextColor3 = lib.accent
				entry.label.Position = UDim2.fromOffset(12, entry.y)
				entry.shadow.Position = UDim2.fromOffset(13, entry.y + 1)
				entry.label.TextTransparency = 1 - entry.alpha
				entry.shadow.TextTransparency = 1 - entry.alpha * 0.85
				if on then
					row += 1
				end
			end
		end
	end

	---------------------------------------------------------------- frame

	local conn = RunService.RenderStepped:Connect(function(dt)
		pcall(function()
			frames += 1
			local now = os.clock()
			if now - fpsSince >= 0.5 then
				fps = math.floor(frames / (now - fpsSince) + 0.5)
				frames, fpsSince = 0, now
			end
			mark.Visible = flags["Watermark"] == true
			if mark.Visible and now - lastText > 0.25 then
				lastText = now
				text.Text = buildText()
			end
			placeMark()
			stepIndicators(dt)
		end)
	end)

	win:OnDestroy(function()
		conn:Disconnect()
		lib:SetLogOffset(0)
		gui:Destroy()
	end)
end
