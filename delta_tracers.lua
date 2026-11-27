--[[
	Project Delta bullet tracers (visuals tab).

	Your shots: delta_silent's CreateBullet wrapper calls getgenv().__delta_shot_listeners with
	(barrel, origin, direction, speed) for every bullet; the real arc (gravity 70, the game's
	bullet ray setup) is traced to where it lands. Other players' shots: the server's
	ProjectileReplicate event (origin, direction, shooter, tool, ammo) - only listened to.
	Everything is local: Beams between Attachments on one anchored, invisible part.

	Types: Beam (solid gradient), Laser (bright core + soft glow), Lightning (jagged, flickers),
	Pulse (dashes running along the shot), Line (thin, no glow). The arc is drawn in segments,
	so long shots bend with the drop.
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live
	local env = getgenv()
	local stats = env.__delta_stats
	local GRAVITY = 70

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local function colorOf(flag, fallback)
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value, el.alpha or 1 end
		return fallback, 1
	end

	---------------------------------------------------------------- menu

	local g = tab:Group("Bullet tracers", 1)
	g:Enabled({ flag = "Tracer enabled", default = false })
	g:Dropdown("Type", { "Beam", "Laser", "Lightning", "Pulse", "Line" }, { default = "Laser", flag = "Tracer type" })
	local own = g:Checkbox("Your shots", { default = true, flag = "Tracer own" })
	own:AddColor({ default = rgb(150, 200, 60), flag = "Tracer own start", tooltip = "Start" })
	own:AddColor({ default = rgb(90, 220, 255), flag = "Tracer own end", tooltip = "End" })
	g:Checkbox("Other players' shots", { default = false, flag = "Tracer others" })
		:AddColor({ default = rgb(255, 80, 80), flag = "Tracer others color" })
	g:Slider("Thickness", { min = 2, max = 60, default = 12, flag = "Tracer width", format = function(v) return string.format("%.2f st", v / 100) end })
	g:Slider("Lifetime", { min = 2, max = 50, default = 15, flag = "Tracer life", format = function(v) return string.format("%.1f s", v / 10) end })
	g:Slider("Glow", { min = 0, max = 100, default = 80, suffix = "%", flag = "Tracer glow" })
	g:Checkbox("Fade out", { default = true, flag = "Tracer fade" })
	g:Checkbox("Impact", { default = true, flag = "Tracer impact", info = "A glowing burst where the bullet landed." })
	g:Slider("Max tracers", { min = 5, max = 100, default = 40, flag = "Tracer max" })

	---------------------------------------------------------------- arc

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = false
	pcall(function() rayParams.CollisionGroup = "WeaponRay" end)

	-- points along the arc up to the hit (or 2 s / 4000 st), and the hit
	local function arc(origin, dir, speed, ignore)
		rayParams.FilterDescendantsInstances = ignore
		local v0 = dir.Unit * speed
		local pts = { origin }
		local prev, hitPos = origin, nil
		local tMax = math.min(2, 4000 / speed)
		local step = 0.04
		local t = 0
		while t < tMax do
			t = math.min(t + step, tMax)
			local p = origin + v0 * t - Vector3.new(0, 0.5 * GRAVITY * t * t, 0)
			local hit = workspace:Raycast(prev, p - prev, rayParams)
			if hit then
				hitPos = hit.Position
				table.insert(pts, hitPos)
				return pts, hitPos, hit.Normal
			end
			table.insert(pts, p)
			prev = p
		end
		return pts, nil
	end
	-- fewer, evenly spread points for drawing (a straight shot needs two)
	local function simplify(pts)
		if #pts <= 2 then return pts end
		local out = { pts[1] }
		local a = pts[1]
		for i = 2, #pts - 1 do
			local dirA = (pts[i] - a).Unit
			local dirB = (pts[i + 1] - pts[i]).Unit
			if dirA:Dot(dirB) < 0.9995 then
				table.insert(out, pts[i])
				a = pts[i]
			end
		end
		table.insert(out, pts[#pts])
		return out
	end

	---------------------------------------------------------------- drawing

	local holder = Instance.new("Part")
	holder.Name = "DeltaTracers"
	holder.Anchored, holder.CanCollide, holder.CanQuery, holder.CanTouch = true, false, false, false
	holder.Transparency, holder.Size, holder.CFrame = 1, Vector3.new(0.1, 0.1, 0.1), CFrame.new()
	holder.Parent = workspace.CurrentCamera

	local STREAK = lib.asset and lib.asset("streak") or ""
	local GLOWDOT = lib.asset and lib.asset("glowdot") or ""

	local live = {} -- { born, life, beams = { {beam, base} }, parts = {}, atts = {} }

	local function att(pos)
		local a = Instance.new("Attachment")
		a.WorldPosition = pos
		a.Parent = holder
		return a
	end

	local function beam(a0, a1, c0, c1, width, tex, emission, speed, mode)
		local b = Instance.new("Beam")
		b.Attachment0, b.Attachment1 = a0, a1
		b.Color = ColorSequence.new(c0, c1)
		b.Width0, b.Width1 = width, width
		b.FaceCamera = true
		b.LightEmission = emission
		b.LightInfluence = 0
		b.Segments = 1
		b.Texture = tex or ""
		b.TextureMode = mode or Enum.TextureMode.Stretch
		b.TextureLength = 1
		b.TextureSpeed = speed or 0
		b.Transparency = NumberSequence.new(0)
		b.Parent = holder
		return b
	end

	local function spawnTracer(points, c0, c1, hitPos)
		if not flags["Tracer enabled"] then return end
		points = simplify(points)
		if #points < 2 then return end
		local kind = flags["Tracer type"] or "Laser"
		local width = (flags["Tracer width"] or 12) / 100
		local glow = (flags["Tracer glow"] or 80) / 100
		local entry = { born = os.clock(), life = (flags["Tracer life"] or 15) / 10, beams = {}, parts = {}, atts = {}, kind = kind }

		-- total length for colour along the whole arc
		local total, acc = 0, {}
		for i = 2, #points do total += (points[i] - points[i - 1]).Magnitude end
		local function colAt(d) return c0:Lerp(c1, total > 0 and d / total or 0) end

		local function chain(pts, w, tex, emission, speed, base, mode)
			local d = 0
			local prevA = att(pts[1])
			table.insert(entry.atts, prevA)
			for i = 2, #pts do
				local seg = (pts[i] - pts[i - 1]).Magnitude
				local a = att(pts[i])
				table.insert(entry.atts, a)
				local b = beam(prevA, a, colAt(d), colAt(d + seg), w, tex, emission, speed, mode)
				table.insert(entry.beams, { b = b, base = base })
				d += seg
				prevA = a
			end
		end

		if kind == "Line" then
			chain(points, math.max(0.02, width * 0.35), nil, 0, 0, 0)
		elseif kind == "Beam" then
			chain(points, width, nil, glow, 0, 0)
		elseif kind == "Laser" then
			chain(points, width * 0.45, nil, 1, 0, 0)
			chain(points, width * 2.6, GLOWDOT, glow, 0, 0.55)
		elseif kind == "Pulse" then
			chain(points, width * 0.35, nil, glow, 0, 0.3)
			chain(points, width * 1.4, STREAK, 1, 6, 0, Enum.TextureMode.Wrap)
			for _, e in entry.beams do
				if e.b.Texture ~= "" then e.b.TextureLength = 6 end
			end
		elseif kind == "Lightning" then
			-- jagged copy of the arc, rebuilt while it lives
			local jag = {}
			for i = 1, #points - 1 do
				local a, b = points[i], points[i + 1]
				local n = math.clamp(math.floor((b - a).Magnitude / 6), 1, 40)
				for k = 0, n - 1 do
					local p = a:Lerp(b, k / n)
					if i > 1 or k > 0 then
						p += Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * width * 8
					end
					table.insert(jag, p)
				end
			end
			table.insert(jag, points[#points])
			chain(jag, width * 0.5, nil, 1, 0, 0)
			chain(jag, width * 2, GLOWDOT, glow, 0, 0.6)
			entry.jag = jag
		end

		if hitPos and flags["Tracer impact"] then
			local ball = Instance.new("Part")
			ball.Shape = Enum.PartType.Ball
			ball.Anchored, ball.CanCollide, ball.CanQuery, ball.CanTouch, ball.CastShadow = true, false, false, false, false
			ball.Material = Enum.Material.Neon
			ball.Color = c1
			ball.Size = Vector3.one * width * 4
			ball.CFrame = CFrame.new(hitPos)
			ball.Parent = holder
			table.insert(entry.parts, { p = ball, size = width * 4 })
		end

		table.insert(live, entry)
		local max = flags["Tracer max"] or 40
		while #live > max do
			local e = table.remove(live, 1)
			for _, x in e.beams do x.b:Destroy() end
			for _, x in e.atts do x:Destroy() end
			for _, x in e.parts do x.p:Destroy() end
		end
	end

	local function step()
		local now = os.clock()
		local fade = flags["Tracer fade"] ~= false
		for i = #live, 1, -1 do
			local e = live[i]
			local k = (now - e.born) / e.life
			if k >= 1 then
				for _, x in e.beams do x.b:Destroy() end
				for _, x in e.atts do x:Destroy() end
				for _, x in e.parts do x.p:Destroy() end
				table.remove(live, i)
			else
				local alpha = fade and k * k or 0
				for _, x in e.beams do
					local t = x.base + (1 - x.base) * alpha
					if e.kind == "Lightning" then t = math.min(1, t + (math.random() < 0.15 and 0.6 or 0)) end
					x.b.Transparency = NumberSequence.new(t)
				end
				for _, x in e.parts do
					x.p.Size = Vector3.one * x.size * (1 + k * 2)
					x.p.Transparency = 0.2 + 0.8 * k
				end
			end
		end
	end

	---------------------------------------------------------------- sources

	env.__delta_shot_listeners = env.__delta_shot_listeners or {}
	local function onOwnShot(barrel, origin, dir, speed)
		if not (flags["Tracer enabled"] and flags["Tracer own"]) then return end
		local pts, hitPos = arc(origin, dir, speed, { LocalPlayer.Character, workspace.CurrentCamera })
		if barrel then pts[1] = barrel end
		spawnTracer(pts, colorOf("Tracer own start", rgb(150, 200, 60)), colorOf("Tracer own end", rgb(90, 220, 255)), hitPos)
	end
	env.__delta_shot_listeners.tracers = onOwnShot

	local AmmoTypes = ReplicatedStorage:FindFirstChild("AmmoTypes")
	local conn
	local remote = ReplicatedStorage:FindFirstChild("Remotes") and ReplicatedStorage.Remotes:FindFirstChild("ProjectileReplicate")
	if remote then
		conn = remote.OnClientEvent:Connect(function(origin, dir, shooter, _, ammo)
			if not (flags["Tracer enabled"] and flags["Tracer others"]) then return end
			if typeof(origin) ~= "Vector3" or typeof(dir) ~= "Vector3" or dir.Magnitude < 1e-4 then return end
			if shooter == LocalPlayer then return end
			local a = AmmoTypes and ammo and AmmoTypes:FindFirstChild(tostring(ammo))
			local speed = a and tonumber(a:GetAttribute("MuzzleVelocity")) or 2000
			local shooterChar = typeof(shooter) == "Instance" and (shooter:IsA("Player") and shooter.Character or shooter) or nil
			local ok, err = pcall(function()
				local pts, hitPos = arc(origin, dir, speed, { shooterChar, workspace.CurrentCamera })
				local c = colorOf("Tracer others color", rgb(255, 80, 80))
				spawnTracer(pts, c, c, hitPos)
			end)
			if not ok then
				stats.errors += 1
				stats.last = "tracers: " .. tostring(err)
			end
		end)
	end

	RunService:BindToRenderStep("delta_tracers", Enum.RenderPriority.Camera.Value + 6, function()
		local ok, err = pcall(step)
		if not ok then
			stats.errors += 1
			stats.last = "tracers: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_tracers")
		if conn then conn:Disconnect() end
		if env.__delta_shot_listeners.tracers == onOwnShot then env.__delta_shot_listeners.tracers = nil end
		holder:Destroy()
	end)
end
