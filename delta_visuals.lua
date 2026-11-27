--[[
	Project Delta player + bot ESP.

	Players: R15 Characters in workspace (streamed: far ones have no root/humanoid). Bots: R15 models
	under workspace.AiZones.<zone> (attr Faction, State). Held item = the Holding ObjectValue;
	its display name comes from ReplicatedStorage.ItemsList.<name>.ItemProperties.ItemName.
	Drawn with the Drawing API after the game's camera (RenderPriority.Camera + 6, after our FOV/aspect pass).
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()
	-- returns colour and Drawing opacity (1 = solid)
	-- players with rare loot (delta_alerts) take the special colour on these
	local specialNow = false
	local SPECIAL_FLAGS = {
		["ESP box color"] = true, ["ESP name color"] = true, ["ESP bot color"] = true, ["ESP skeleton color"] = true,
		["ESP head color"] = true, ["ESP tracer color"] = true, ["ESP arrow color"] = true, ["ESP weapon color"] = true,
	}
	local function colorOf(flag, fallback)
		if specialNow and SPECIAL_FLAGS[flag] then
			local sp = lib.elements["ESP special color"]
			if sp and typeof(sp.value) == "Color3" then return sp.value, 1 end
		end
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value, el.alpha or 1 end
		return fallback, 1
	end

	---------------------------------------------------------------- menu

	local esp = tab:Group("Player ESP", 1, 300)
	esp:Enabled({ flag = "ESP enabled" })
	esp:Checkbox("Bounding box", { default = true, flag = "ESP box" }):AddColor({ default = rgb(255, 255, 255), flag = "ESP box color" })
	esp:Dropdown("Box style", { "Full", "Corners" }, { default = "Full", flag = "ESP box style" })
	esp:Checkbox("Box fill", { default = false, flag = "ESP fill" }):AddColor({ default = rgb(0, 0, 0), alpha = 0.25, flag = "ESP fill color" })
	esp:Checkbox("Name", { default = true, flag = "ESP name" }):AddColor({ default = rgb(255, 255, 255), flag = "ESP name color" })
	esp:Checkbox("Health bar", { default = true, flag = "ESP health" })
	esp:Checkbox("Health number", { default = false, flag = "ESP health number" })
	esp:Checkbox("Held item", { default = true, flag = "ESP weapon" }):AddColor({ default = rgb(255, 255, 255), flag = "ESP weapon color" })
	esp:Checkbox("Distance", { default = true, flag = "ESP distance" })
	esp:Checkbox("Flags", { default = true, flag = "ESP flags" })
	esp:Checkbox("Skeleton", { default = false, flag = "ESP skeleton" }):AddColor({ default = rgb(255, 255, 255), flag = "ESP skeleton color" })
	esp:Checkbox("Head dot", { default = false, flag = "ESP head dot" }):AddColor({ default = rgb(255, 255, 255), flag = "ESP head color" })
	esp:Checkbox("Tracers", { default = false, flag = "ESP tracers" }):AddColor({ default = rgb(255, 255, 255), alpha = 0.6, flag = "ESP tracer color" })
	esp:Dropdown("Tracer origin", { "Bottom", "Center", "Top" }, { default = "Bottom", flag = "ESP tracer origin" })
	esp:Checkbox("Out of view arrows", { default = true, flag = "ESP arrows" }):AddColor({ default = rgb(255, 255, 255), flag = "ESP arrow color" })
	esp:Slider("Arrow radius", { min = 60, max = 450, default = 220, suffix = "px", flag = "ESP arrow radius" })
	esp:Checkbox("Bots", { default = true, flag = "ESP bots" }):AddColor({ default = rgb(255, 170, 80), flag = "ESP bot color" })
	esp:Slider("Max distance", { min = 50, max = 3000, step = 50, default = 1500, suffix = "st", flag = "ESP max distance" })
	esp:Checkbox("Special color", {
		default = true,
		flag = "ESP special",
		info = "Players carrying rare loot (see Rare loot alerts) are drawn in this colour at any distance.",
	}):AddColor({ default = rgb(170, 70, 255), flag = "ESP special color" })

	---------------------------------------------------------------- drawing objects

	local FONT = Drawing.Fonts and Drawing.Fonts.Plex or 2

	local KINDS = {
		line = function() return Drawing.new("Line") end,
		outline = function()
			local d = Drawing.new("Line")
			d.Color, d.Transparency, d.Thickness = BLACK, 0.8, 3
			return d
		end,
		square = function()
			local d = Drawing.new("Square")
			d.Filled = true
			return d
		end,
		text = function()
			local d = Drawing.new("Text")
			d.Center, d.Outline, d.Font, d.Size = true, true, FONT, 13
			d.OutlineColor = BLACK
			return d
		end,
		circle = function()
			local d = Drawing.new("Circle")
			d.Filled, d.NumSides = true, 16
			return d
		end,
		triangle = function()
			local d = Drawing.new("Triangle")
			d.Filled = true
			return d
		end,
	}

	local entries = {}
	local used -- objects drawn for the current player this frame

	-- e.obj[key] created lazily; marks it used this frame
	local function get(e, key, kind)
		local d = e.obj[key]
		if not d then
			d = KINDS[kind]()
			d.Visible = false
			e.obj[key] = d
		end
		used[d] = true
		return d
	end

	local function commit(e)
		local vis = e.vis
		for d in vis do
			if not used[d] then d.Visible = false end
		end
		for d in used do
			if not vis[d] then d.Visible = true end
		end
		e.vis = used
	end

	local function hideAll(e)
		for d in e.vis do d.Visible = false end
		e.vis = {}
	end

	local function make(player)
		local e = { player = player, obj = {}, vis = {}, text = {} }
		entries[player] = e
		return e
	end

	local function drop(e)
		for _, d in e.obj do pcall(function() d:Remove() end) end
		entries[e.player] = nil
	end

	local function setText(e, d, s)
		if e.text[d] ~= s then
			e.text[d] = s
			d.Text = s
		end
	end

	local function line(e, key, a, b, color, opacity, thick)
		local d = get(e, key, "line")
		d.From, d.To, d.Color, d.Transparency, d.Thickness = a, b, color, opacity or 1, thick or 1
		return d
	end
	local function outline(e, key, a, b)
		local d = get(e, key, "outline")
		d.From, d.To = a, b
	end

	---------------------------------------------------------------- frame

	local BONES = {
		{ "Head", "UpperTorso" }, { "UpperTorso", "LowerTorso" },
		{ "UpperTorso", "LeftUpperArm" }, { "LeftUpperArm", "LeftLowerArm" }, { "LeftLowerArm", "LeftHand" },
		{ "UpperTorso", "RightUpperArm" }, { "RightUpperArm", "RightLowerArm" }, { "RightLowerArm", "RightHand" },
		{ "LowerTorso", "LeftUpperLeg" }, { "LeftUpperLeg", "LeftLowerLeg" }, { "LeftLowerLeg", "LeftFoot" },
		{ "LowerTorso", "RightUpperLeg" }, { "RightUpperLeg", "RightLowerLeg" }, { "RightLowerLeg", "RightFoot" },
	}
	-- the extremities bound the body; 6 parts give the same box as all 15 at 40% of the projections
	local LIMBS = { "Head", "UpperTorso", "LeftHand", "RightHand", "LeftFoot", "RightFoot" }
	local ItemsList = game:GetService("ReplicatedStorage"):FindFirstChild("ItemsList")
	local niceNames = {}
	local function niceItem(name)
		local n = niceNames[name]
		if n == nil then
			local it = ItemsList and ItemsList:FindFirstChild(name)
			local props = it and it:FindFirstChild("ItemProperties")
			n = props and props:GetAttribute("ItemName") or name
			niceNames[name] = n
		end
		return n
	end

	local function heldItem(char)
		local h = char:FindFirstChild("Holding")
		local v = h and h:IsA("ObjectValue") and h.Value
		return v and niceItem(v.Name) or nil
	end

	-- bots: rescanned once a second
	local bots, lastBots = {}, 0
	local function botName(model)
		return (string.gsub(model.Name, "(%l)(%u)", "%1 %2"))
	end
	local function scanBots()
		table.clear(bots)
		local zones = workspace:FindFirstChild("AiZones")
		if not zones then return end
		for _, z in zones:GetChildren() do
			for _, m in z:GetChildren() do
				if m:IsA("Model") and m:FindFirstChildOfClass("Humanoid") then table.insert(bots, m) end
			end
		end
	end

	local targetList = {}
	local function targets()
		table.clear(targetList)
		for _, p in Players:GetPlayers() do
			if p ~= LocalPlayer then table.insert(targetList, { key = p, char = p.Character, name = p.DisplayName }) end
		end
		if flags["ESP bots"] then
			local now = os.clock()
			if now - lastBots > 1 then
				lastBots = now
				scanBots()
			end
			for _, m in bots do
				if m.Parent then table.insert(targetList, { key = m, char = m, name = botName(m), bot = true }) end
			end
		end
		return targetList
	end

	local function step()
		local cam = workspace.CurrentCamera
		local vp = cam.ViewportSize
		local center = vp / 2
		local camCF = cam.CFrame
		local camPos = camCF.Position
		local right, up = camCF.RightVector, camCF.UpVector
		local enabled = flags["ESP enabled"]
		local maxDist = flags["ESP max distance"] or 1500
		local seen = {}

		for _, t in targets() do
			local p = t.key
			seen[p] = true
			local e = entries[p]
			local char = enabled and t.char
			local root = char and char:FindFirstChild("HumanoidRootPart")
			local hum = root and char:FindFirstChildOfClass("Humanoid")
			local dist = root and (root.Position - camPos).Magnitude
			local specials = getgenv().__delta_special
			specialNow = flags["ESP special"] and specials ~= nil and specials[p] ~= nil
			if not hum or hum.Health <= 0 or (dist > maxDist and not specialNow) then
				if e then hideAll(e) end
				continue
			end
			e = e or make(p)
			used = {}
			local hp, maxHp = hum.Health, math.max(hum.MaxHealth, 1)

			local sp = cam:WorldToViewportPoint(root.Position)
			if sp.Z > 0 and sp.X > -50 and sp.X < vp.X + 50 and sp.Y > -50 and sp.Y < vp.Y + 50 then
				-- box = screen extents of the limbs, so it follows crouching and leaning
				local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
				local found = false
				for _, name in LIMBS do
					local part = char:FindFirstChild(name)
					if part then
						found = true
						local half = part.Size * 0.5
						local cf = part.CFrame
						local ex = math.abs(cf.RightVector:Dot(right)) * half.X + math.abs(cf.UpVector:Dot(right)) * half.Y + math.abs(cf.LookVector:Dot(right)) * half.Z
						local ey = math.abs(cf.RightVector:Dot(up)) * half.X + math.abs(cf.UpVector:Dot(up)) * half.Y + math.abs(cf.LookVector:Dot(up)) * half.Z
						local c = cf.Position
						for _, o in { right * ex + up * ey, right * ex - up * ey, -right * ex + up * ey, -right * ex - up * ey } do
							local s = cam:WorldToViewportPoint(c + o)
							if s.X < minX then minX = s.X end
							if s.Y < minY then minY = s.Y end
							if s.X > maxX then maxX = s.X end
							if s.Y > maxY then maxY = s.Y end
						end
					end
				end
				if not found then
					local cf = root.CFrame
					for _, x in { -1.8, 1.8 } do
						for _, y in { -3.1, 2.8 } do
							for _, z in { -0.9, 0.9 } do
								local s = cam:WorldToViewportPoint(cf * Vector3.new(x, y, z))
								minX, minY = math.min(minX, s.X), math.min(minY, s.Y)
								maxX, maxY = math.max(maxX, s.X), math.max(maxY, s.Y)
							end
						end
					end
				end
				minX, minY, maxX, maxY = math.floor(minX), math.floor(minY), math.floor(maxX), math.floor(maxY)
				-- never draw over the open menu
				if lib.overMenu and lib.overMenu(minX - 60, minY - 20, maxX + 60, maxY + 30) then
					hideAll(e)
					continue
				end
				local w, h = maxX - minX, maxY - minY
				local midX = (minX + maxX) / 2

				if flags["ESP fill"] then
					local col, a = colorOf("ESP fill color", BLACK)
					local d = get(e, "fill", "square")
					d.Position, d.Size, d.Color, d.Transparency = Vector2.new(minX, minY), Vector2.new(w, h), col, a
				end

				if flags["ESP box"] then
					local col, a = colorOf("ESP box color", WHITE)
					local tl, tr, br, bl = Vector2.new(minX, minY), Vector2.new(maxX, minY), Vector2.new(maxX, maxY), Vector2.new(minX, maxY)
					local segs
					if flags["ESP box style"] == "Corners" then
						local cx, cy = Vector2.new(math.floor(w * 0.25), 0), Vector2.new(0, math.floor(h * 0.2))
						segs = { { tl, tl + cx }, { tl, tl + cy }, { tr, tr - cx }, { tr, tr + cy }, { br, br - cx }, { br, br - cy }, { bl, bl + cx }, { bl, bl - cy } }
					else
						segs = { { tl, tr }, { tr, br }, { br, bl }, { bl, tl } }
					end
					for i, s in segs do outline(e, "bo" .. i, s[1], s[2]) end
					for i, s in segs do line(e, "b" .. i, s[1], s[2], col, a) end
				end

				if flags["ESP name"] then
					local col, a = colorOf(t.bot and "ESP bot color" or "ESP name color", WHITE)
					local d = get(e, "name", "text")
					setText(e, d, t.name)
					d.Position, d.Color, d.Transparency = Vector2.new(midX, minY - 16), col, a
				end

				if flags["ESP health"] then
					local f = math.clamp(hp / maxHp, 0, 1)
					local back = get(e, "hpBack", "square")
					back.Position, back.Size, back.Color, back.Transparency = Vector2.new(minX - 6, minY - 1), Vector2.new(4, h + 2), BLACK, 0.7
					local fh = math.max(math.ceil(h * f), 1)
					local bar = get(e, "hp", "square")
					bar.Position, bar.Size, bar.Transparency = Vector2.new(minX - 5, minY + h - fh), Vector2.new(2, fh), 1
					bar.Color = rgb(255, 50, 50):Lerp(rgb(150, 255, 60), f)
					if flags["ESP health number"] and f < 1 then
						local d = get(e, "hpText", "text")
						d.Size = 11
						setText(e, d, tostring(math.floor(hp + 0.5)))
						d.Position, d.Color, d.Transparency = Vector2.new(minX - 4, minY + h - fh - 7), WHITE, 1
					end
				end

				local below = maxY + 2
				if flags["ESP weapon"] then
					local item = heldItem(char)
					if item then
						local col, a = colorOf("ESP weapon color", WHITE)
						local d = get(e, "weapon", "text")
						d.Size = 12
						setText(e, d, string.lower(item))
						d.Position, d.Color, d.Transparency = Vector2.new(midX, below), col, a
						below += 13
					end
				end
				if flags["ESP distance"] then
					local d = get(e, "dist", "text")
					d.Size = 12
					setText(e, d, math.floor(dist + 0.5) .. "st")
					d.Position, d.Color, d.Transparency = Vector2.new(midX, below), rgb(200, 200, 205), 1
				end

				if flags["ESP flags"] then
					local bits = {}
					local faction = char:GetAttribute("Faction")
					if faction then table.insert(bits, string.upper(string.sub(faction, 1, 1)) .. string.lower(string.sub(faction, 2, 10))) end
					if char:GetAttribute("isAiming") then table.insert(bits, "AIM") end
					local state = t.bot and char:GetAttribute("State")
					if state and state ~= "Idle" then table.insert(bits, string.upper(state)) end
					if hum.MoveDirection.Magnitude < 0.05 and root.AssemblyLinearVelocity.Magnitude < 0.5 then table.insert(bits, "IDLE") end
					if #bits > 0 then
						local d = get(e, "flags", "text")
						d.Center, d.Size = false, 12
						setText(e, d, table.concat(bits, "\n"))
						d.Position, d.Color, d.Transparency = Vector2.new(maxX + 4, minY - 1), rgb(225, 225, 225), 1
					end
				end

				if flags["ESP skeleton"] then
					local col, a = colorOf("ESP skeleton color", WHITE)
					for i, b in BONES do
						local a0, a1 = char:FindFirstChild(b[1]), char:FindFirstChild(b[2])
						if a0 and a1 then
							local s0, s1 = cam:WorldToViewportPoint(a0.Position), cam:WorldToViewportPoint(a1.Position)
							if s0.Z > 0 and s1.Z > 0 then
								line(e, "s" .. i, Vector2.new(s0.X, s0.Y), Vector2.new(s1.X, s1.Y), col, a)
							end
						end
					end
				end

				local head = char:FindFirstChild("Head")
				if flags["ESP head dot"] and head then
					local col, a = colorOf("ESP head color", WHITE)
					local s = cam:WorldToViewportPoint(head.Position)
					local d = get(e, "head", "circle")
					d.Position, d.Radius, d.Color, d.Transparency = Vector2.new(s.X, s.Y), math.max(2, h * 0.04), col, a
				end

				if flags["ESP tracers"] then
					local origin = flags["ESP tracer origin"]
					local from = origin == "Top" and Vector2.new(center.X, 0) or origin == "Center" and center or Vector2.new(center.X, vp.Y)
					local col, a = colorOf("ESP tracer color", WHITE)
					line(e, "tracer", from, Vector2.new(midX, maxY), col, a)
				end
			elseif flags["ESP arrows"] then
				local rel = camCF:PointToObjectSpace(root.Position)
				local dir = Vector2.new(rel.X, -rel.Y)
				if dir.Magnitude < 0.001 then dir = Vector2.new(0, 1) end
				dir = dir.Unit
				local side = Vector2.new(-dir.Y, dir.X)
				local r = flags["ESP arrow radius"] or 220
				local tip = center + dir * r
				if lib.overMenu and lib.overMenu(tip.X - 30, tip.Y - 30, tip.X + 30, tip.Y + 30) then
					hideAll(e)
					continue
				end
				local col, a = colorOf("ESP arrow color", WHITE)
				local d = get(e, "arrow", "triangle")
				d.PointA, d.PointB, d.PointC = tip, tip - dir * 14 + side * 7, tip - dir * 14 - side * 7
				d.Color, d.Transparency = col, a
				local t = get(e, "arrowText", "text")
				t.Size = 12
				setText(e, t, math.floor(dist + 0.5) .. "st")
				local at = tip - dir * 26
				t.Position, t.Color, t.Transparency = Vector2.new(at.X, at.Y - 6), col, a
			end
			commit(e)
		end

		for p, e in entries do
			if not seen[p] then drop(e) end
		end
	end

	local stats = getgenv().__delta_stats
	RunService:BindToRenderStep("delta_esp", Enum.RenderPriority.Camera.Value + 6, function()
		local t0 = os.clock()
		local ok, err = pcall(step)
		stats.esp = os.clock() - t0
		if not ok then
			stats.errors += 1
			stats.last = "esp: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_esp")
		for _, e in entries do drop(e) end
	end)
end
