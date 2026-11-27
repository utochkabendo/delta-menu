--[[
	Project Delta grenade prediction.

	The throw is server-side: the client only sends ServerProjectile(lookVector, true) for the
	full throw (LMB) or ServerProjectile(lookVector) for the short one (RMB); the server spawns a
	ReplicatedStorage.PhysicsProjectiles.<name> model (ItemRoot: density 7.85, friction 0.4,
	elasticity 0.25) and lets Roblox physics fly it under workspace.Gravity.
	Speed, spawn point and fuse are not on the client, so they are learnt: the first grenade that
	appears next to us after our throw gives its launch velocity (in camera space), spawn offset
	and, when it disappears, the fuse. Learnt values are saved to skeetlib/delta_grenades.json;
	until then estimates are used and shown with "~".
	The path is our own step simulation with bounces (raycast, reflect with elasticity, slide
	with friction). Live grenades thrown by anyone get the same path from their real velocity.
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local UserInputService = game:GetService("UserInputService")
	local HttpService = game:GetService("HttpService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local BLACK = Color3.new()
	local function colorOf(flag, fallback)
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value, el.alpha or 1 end
		return fallback, 1
	end

	local GRENADES = { F1 = true, RGD5 = true, RGO = true, M84 = true, Snowball = true }

	---------------------------------------------------------------- learnt data

	local STORE = "skeetlib/delta_grenades.json"
	local learnt = {}
	pcall(function() learnt = HttpService:JSONDecode(readfile(STORE)) end)
	if type(learnt) ~= "table" then learnt = {} end
	local function persist() pcall(writefile, STORE, HttpService:JSONEncode(learnt)) end
	-- defaults (camera space: x right, y up, z forward)
	local DEFAULT = {
		full = { v = { 0, 12, 70 }, o = { 0.6, -0.4, 1.5 } },
		short = { v = { 0, 6, 30 }, o = { 0.6, -0.6, 1.2 } },
	}
	local DEFAULT_FUSE = { F1 = 3.5, RGD5 = 3.5, RGO = 3.5, M84 = 2, Snowball = 20 }
	local function profile(name, mode)
		local g = learnt[name]
		local m = g and g[mode]
		if m and m.v then return m, true end
		-- any grenade learnt in this mode beats the guess
		for _, other in learnt do
			if type(other) == "table" and other[mode] and other[mode].v then return other[mode], true end
		end
		return DEFAULT[mode], false
	end
	local function fuseOf(name)
		local g = learnt[name]
		if g and g.fuse then return g.fuse, true end
		return DEFAULT_FUSE[name] or 3.5, false
	end

	---------------------------------------------------------------- menu

	local g = tab:Group("Grenade prediction", 2, 296)
	g:Enabled({ flag = "Nade enabled", default = true })
	g:Checkbox("Full throw (LMB)", { default = true, flag = "Nade full" }):AddColor({ default = rgb(255, 210, 90), flag = "Nade full color" })
	g:Checkbox("Short throw (RMB)", { default = true, flag = "Nade short" }):AddColor({ default = rgb(120, 200, 255), alpha = 0.7, flag = "Nade short color" })
	g:Checkbox("Only while holding a mouse button", { default = false, flag = "Nade on press" })
	g:Checkbox("Blast radius", { default = true, flag = "Nade radius" })
	g:Slider("Radius", { min = 3, max = 40, default = 14, suffix = "st", flag = "Nade radius value", info = "Estimate: the real blast radius is server-side." })
	g:Checkbox("Live grenades", { default = true, flag = "Nade live", info = "Path, landing spot and timer of every grenade in the air, yours or not." })
	local status = g:Label("Learning: throw once in each mode")
	g:Button("Forget learnt throws", function()
		learnt = {}
		persist()
		lib:Log("Grenade data cleared")
	end, { danger = true, confirm = 2 })

	---------------------------------------------------------------- simulation

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	local lastFilter = 0
	local function refreshFilter(extra)
		local list = { workspace.CurrentCamera }
		for _, p in Players:GetPlayers() do
			if p.Character then table.insert(list, p.Character) end
		end
		if extra then table.insert(list, extra) end
		params.FilterDescendantsInstances = list
	end

	local ELASTIC, FRICTION = 0.25, 0.4
	-- returns list of points, landing point, time of rest
	local function simulate(p, v, maxT)
		local pts = { p }
		local gy = workspace.Gravity
		local dt = 1 / 120
		local t = 0
		local rest = nil
		local gstep = Vector3.new(0, -gy * dt, 0)
		local ghalf = Vector3.new(0, -0.5 * gy * dt * dt, 0)
		while t < maxT do
			t += dt
			-- exact displacement under constant gravity for this step
			local step = v * dt + ghalf
			v += gstep
			local hit = workspace:Raycast(p, step, params)
			if hit then
				local n = hit.Normal
				p = hit.Position + n * 0.25
				local vn = n * v:Dot(n)
				local vt = v - vn
				v = vt * (1 - FRICTION * 0.35) - vn * ELASTIC
				if v.Magnitude < 3 and n.Y > 0.6 then
					table.insert(pts, p)
					rest = t
					break
				end
			else
				p += step
			end
			if #pts < 400 and (math.floor(t / dt + 0.5) % 4 == 0) then table.insert(pts, p) end
		end
		table.insert(pts, p)
		return pts, p, rest or t
	end

	---------------------------------------------------------------- drawing pool

	local pool, used, prev = {}, 0, 0
	local texts, tUsed, tPrev = {}, 0, 0
	local FONT = Drawing.Fonts and Drawing.Fonts.Plex or 2
	local function seg(a, b, col, alpha, th)
		used += 1
		local d = pool[used]
		if not d then
			d = Drawing.new("Line")
			pool[used] = d
		end
		d.From, d.To, d.Color, d.Transparency, d.Thickness = a, b, col, alpha, th or 2
		d.Visible = true
	end
	local function label(pos, str, col)
		tUsed += 1
		local d = texts[tUsed]
		if not d then
			d = Drawing.new("Text")
			d.Center, d.Outline, d.Font, d.Size, d.OutlineColor = true, true, FONT, 13, BLACK
			texts[tUsed] = d
		end
		if d.Text ~= str then d.Text = str end
		d.Position, d.Color, d.Transparency = pos, col, 1
		d.Visible = true
	end

	local function drawPath(cam, pts, landing, tRest, col, alpha, fuse, guessed)
		local last
		for i, p in pts do
			local s, vis = cam:WorldToViewportPoint(p)
			local sp = vis and Vector2.new(s.X, s.Y) or nil
			if sp and last and not (lib.overMenu and lib.overMenu(math.min(sp.X, last.X), math.min(sp.Y, last.Y), math.max(sp.X, last.X), math.max(sp.Y, last.Y))) then
				seg(last, sp, col, alpha * (0.55 + 0.45 * i / #pts), 2)
			end
			last = sp
		end
		-- landing ring on the ground plane + blast radius
		local function ring(r, c, a, th)
			local prevP
			for k = 0, 24 do
				local ang = k / 24 * math.pi * 2
				local s, vis = cam:WorldToViewportPoint(landing + Vector3.new(math.cos(ang) * r, 0.1, math.sin(ang) * r))
				local sp = vis and Vector2.new(s.X, s.Y) or nil
				if sp and prevP then seg(prevP, sp, c, a, th) end
				prevP = sp
			end
		end
		ring(0.8, col, alpha, 2)
		if flags["Nade radius"] then ring(flags["Nade radius value"] or 14, rgb(255, 70, 60), 0.5 * alpha, 1) end
		local s, vis = cam:WorldToViewportPoint(landing + Vector3.new(0, 1.2, 0))
		if vis and not (lib.overMenu and lib.overMenu(s.X - 40, s.Y - 10, s.X + 40, s.Y + 10)) then
			local txt = fuse and string.format("%s%.1fs", guessed and "~" or "", math.max(0, fuse)) or string.format("%.0fst", (landing - cam.CFrame.Position).Magnitude)
			label(Vector2.new(s.X, s.Y - 14), txt, col)
		end
	end

	---------------------------------------------------------------- held grenade / own throws

	local gv
	local function heldGrenade()
		if not gv then
			local rsp = ReplicatedStorage:FindFirstChild("Players")
			local me = rsp and rsp:FindFirstChild(LocalPlayer.Name)
			gv = me and me:FindFirstChild("Status") and me.Status:FindFirstChild("GameplayVariables")
		end
		local t = gv and gv:FindFirstChild("EquippedTool")
		local v = t and t.Value
		return v and GRENADES[v.Name] and v.Name or nil
	end

	local throw = nil -- { name, mode, cam (CFrame at press), t }
	local lastPress = nil
	local conns = {}
	-- the game fires through ContextActionService, so every click arrives "processed":
	-- only clicks on our own menu are ignored
	local function overMenu()
		local m = UserInputService:GetMouseLocation()
		return lib.overMenu and lib.overMenu(m.X, m.Y, m.X, m.Y)
	end
	getgenv().__delta_nadelog = {}
	table.insert(conns, UserInputService.InputBegan:Connect(function(input)
		if overMenu() then return end
		local mode = input.UserInputType == Enum.UserInputType.MouseButton1 and "full" or input.UserInputType == Enum.UserInputType.MouseButton2 and "short" or nil
		local name = mode and heldGrenade()
		if name then
			lastPress = { t = os.clock() }
			-- the server reads the camera ~GrenadeThrowDelay (0.4 s) later; we sample it then
			task.delay(0.4, function()
				local cam = workspace.CurrentCamera
				throw = { name = name, mode = mode, cf = CFrame.new(cam.CFrame.Position, cam.CFrame.Position + cam.CFrame.LookVector), t = os.clock() }
			end)
		end
	end))

	-- live grenades: any PhysicsProjectiles-named model with an ItemRoot outside a character
	local live = {} -- model -> { root, born, name, own }
	local function isLive(m)
		if not m:IsA("Model") or not GRENADES[m.Name] then return false end
		local root = m:FindFirstChild("ItemRoot") or m:FindFirstChild("Snowball")
		if not root or not root:IsA("BasePart") then return false end
		local cam = workspace.CurrentCamera
		if m:IsDescendantOf(cam) then return false end
		for _, p in Players:GetPlayers() do
			if p.Character and m:IsDescendantOf(p.Character) then return false end
		end
		local rsp = ReplicatedStorage
		if m:IsDescendantOf(rsp) then return false end
		return true, root
	end
	local function onAdded(m)
		local ok, root = isLive(m)
		if not ok then return end
		local e = { root = root, born = os.clock(), name = m.Name }
		live[m] = e
		-- learn from our own throw
		if throw and os.clock() - throw.t < 1.5 and (root.Position - throw.cf.Position).Magnitude < 12 then
			local th = throw
			throw = nil
			e.own = th
			task.spawn(function()
				-- the velocity right after spawn (two physics steps in)
				task.wait(0.05)
				if not root.Parent then return end
				local v = th.cf:VectorToObjectSpace(root.AssemblyLinearVelocity + Vector3.new(0, workspace.Gravity * 0.05, 0))
				local o = th.cf:PointToObjectSpace(root.Position - root.AssemblyLinearVelocity * 0.05)
				learnt[th.name] = learnt[th.name] or {}
				learnt[th.name][th.mode] = { v = { v.X, v.Y, -v.Z }, o = { o.X, o.Y, -o.Z } }
				persist()
				lib:Log(string.format("Learnt %s %s throw: %.0f st/s", th.name, th.mode, v.Magnitude))
			end)
		end
	end
	local function onRemoved(m)
		local e = live[m]
		if not e then return end
		live[m] = nil
		if e.own then
			local life = os.clock() - e.born
			if life > 0.8 and life < 12 then
				learnt[e.name] = learnt[e.name] or {}
				learnt[e.name].fuse = life
				persist()
			end
		end
	end
	table.insert(conns, workspace.DescendantAdded:Connect(function(d)
		if d:IsA("Model") and GRENADES[d.Name] then task.defer(onAdded, d) end
		local th = throw or lastPress
		if th and os.clock() - th.t < 2.5 and (d:IsA("BasePart") or d:IsA("Model")) then
			task.defer(function()
				local ok, pos = pcall(function() return d:IsA("Model") and d:GetPivot().Position or d.Position end)
				if ok and pos and (pos - workspace.CurrentCamera.CFrame.Position).Magnitude < 25 then
					local log = getgenv().__delta_nadelog
					if log and #log < 60 then
						table.insert(log, string.format("%.2f %s %s parent=%s", os.clock() - th.t, d.ClassName, d.Name, d.Parent and d.Parent:GetFullName() or "nil"))
					end
				end
			end)
		end
	end))
	table.insert(conns, workspace.DescendantRemoving:Connect(function(d)
		if live[d] then onRemoved(d) end
	end))
	for _, d in workspace:GetDescendants() do
		if d:IsA("Model") and GRENADES[d.Name] then onAdded(d) end
	end

	---------------------------------------------------------------- frame

	local function toWorld(cf, t)
		return cf:VectorToWorldSpace(Vector3.new(t[1], t[2], -t[3]))
	end

	local function step()
		used, tUsed = 0, 0
		if flags["Nade enabled"] then
			local cam = workspace.CurrentCamera
			local now = os.clock()
			if now - lastFilter > 0.5 then
				lastFilter = now
				refreshFilter()
			end
			local name = heldGrenade()
			if name then
				local pressL = UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
				local pressR = UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
				local onPress = flags["Nade on press"]
				local cf = CFrame.new(cam.CFrame.Position, cam.CFrame.Position + cam.CFrame.LookVector)
				local fuse, fuseKnown = fuseOf(name)
				for _, mode in { "full", "short" } do
					local want = mode == "full" and flags["Nade full"] or mode == "short" and flags["Nade short"]
					if want and (not onPress or (mode == "full" and pressL) or (mode == "short" and pressR)) then
						local prof, known = profile(name, mode)
						local origin = cf.Position + toWorld(cf, prof.o)
						local vel = toWorld(cf, prof.v)
						local pts, landing, tRest = simulate(origin, vel, math.min(fuse, 8))
						local col, a = colorOf(mode == "full" and "Nade full color" or "Nade short color", rgb(255, 210, 90))
						drawPath(cam, pts, landing, tRest, col, a, fuse, not (known and fuseKnown))
					end
				end
			end
			if flags["Nade live"] then
				for m, e in live do
					if not m.Parent or not e.root.Parent then
						live[m] = nil
						continue
					end
					local fuse = fuseOf(e.name)
					local left = fuse - (now - e.born)
					local v = e.root.AssemblyLinearVelocity
					local pts, landing = simulate(e.root.Position, v, math.clamp(left, 0.1, 8))
					local col = e.own and rgb(255, 210, 90) or rgb(255, 80, 70)
					drawPath(cam, pts, landing, nil, col, 1, left, select(2, fuseOf(e.name)) == false)
				end
			end
			-- learning status
			local parts = {}
			for _, n in { "F1", "RGD5", "RGO", "M84" } do
				local d = learnt[n]
				if d then
					table.insert(parts, n .. ((d.full and " F" or "") .. (d.short and " S" or "") .. (d.fuse and string.format(" %.1fs", d.fuse) or "")))
				end
			end
			local txt = #parts > 0 and ("Learnt: " .. table.concat(parts, ", ")) or "Learning: throw once in each mode"
			if status.label and status.label.Text ~= txt then status.label.Text = txt end
		end
		for i = used + 1, prev do pool[i].Visible = false end
		for i = tUsed + 1, tPrev do texts[i].Visible = false end
		prev, tPrev = used, tUsed
	end

	local stats = getgenv().__delta_stats
	RunService:BindToRenderStep("delta_grenade", Enum.RenderPriority.Camera.Value + 6, function()
		local ok, err = pcall(step)
		if not ok then
			stats.errors += 1
			stats.last = "grenade: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_grenade")
		for _, c in conns do c:Disconnect() end
		for _, d in pool do pcall(function() d:Remove() end) end
		for _, d in texts do pcall(function() d:Remove() end) end
	end)
end
