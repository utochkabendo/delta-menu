--[[
	Project Delta hit effects: 2D / 3D hit markers, floating damage numbers, custom hit sounds.

	Bullets are server-side here (the client only sends ServerProjectile(lookVector)) and our own
	hits are reported through ProjectileInflict, which we don't hook. So a hit is detected from
	what replicates: a target's Humanoid.Health drops while we were firing in the last moment
	and that target sat close to our aim line (or within melee reach). The damage is the health
	difference, the hit point is the body part nearest to the aim line.

	Hit sounds: any file in Workspace/hitsounds that the engine can decode (mp3, ogg, wav, flac).
	The list stays open on pick and every pick plays the sound once.
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local UserInputService = game:GetService("UserInputService")
	local SoundService = game:GetService("SoundService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()
	local function colorOf(flag, fallback)
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value, el.alpha or 1 end
		return fallback, 1
	end

	---------------------------------------------------------------- sounds

	local DIR = "hitsounds"
	if not isfolder(DIR) then pcall(makefolder, DIR) end
	local soundFiles = {} -- display name -> path
	local function scanSounds()
		table.clear(soundFiles)
		local names = {}
		local ok, list = pcall(listfiles, DIR)
		for _, p in ok and list or {} do
			local name = string.match(p, "([^/\\]+)$")
			if name and string.find(name, "%.") then
				soundFiles[name] = p
				table.insert(names, name)
			end
		end
		table.sort(names)
		if #names == 0 then names = { "-" } end
		return names
	end
	local soundNames = scanSounds()
	local assets = {}
	local function assetOf(name)
		local p = soundFiles[name]
		if not p then return nil end
		if assets[p] == nil then
			local ok, id = pcall(getcustomasset, p)
			assets[p] = ok and id or false
		end
		return assets[p] or nil
	end
	local sounds = {}
	local function play(name)
		local id = assetOf(name)
		if not id then return false end
		local s = Instance.new("Sound")
		s.SoundId = id
		s.Volume = (flags["Hit volume"] or 70) / 100 * 2
		s.Parent = SoundService
		s:Play()
		table.insert(sounds, s)
		task.delay(6, function()
			s:Destroy()
			local i = table.find(sounds, s)
			if i then table.remove(sounds, i) end
		end)
		return true
	end

	---------------------------------------------------------------- menu

	local g = tab:Group("Hit effects", 1, 506)
	g:Enabled({ flag = "Hits enabled", default = false })
	g:Checkbox("2D hitmarker", { default = true, flag = "Hit 2d" }):AddColor({ default = WHITE, flag = "Hit 2d color" })
	g:Slider("2D size", { min = 3, max = 20, default = 7, suffix = "px", flag = "Hit 2d size" })
	g:Checkbox("3D hitmarker", { default = true, flag = "Hit 3d" }):AddColor({ default = rgb(255, 80, 80), flag = "Hit 3d color" })
	g:Checkbox("Damage numbers", { default = true, flag = "Hit numbers" }):AddColor({ default = rgb(255, 230, 120), flag = "Hit numbers color" })
	g:Slider("Number size", { min = 12, max = 30, default = 18, suffix = "px", flag = "Hit numbers size" })
	g:Slider("Duration", { min = 0.2, max = 2, step = 0.05, default = 0.8, suffix = "s", flag = "Hit duration" })
	g:Checkbox("Count bots", { default = true, flag = "Hit bots" })
	g:Checkbox("Hit sound", { default = false, flag = "Hit sound" })
	local soundList = g:Dropdown("Sound", soundNames, {
		default = soundNames[1],
		flag = "Hit sound file",
		keepOpen = true,
		callback = function(name)
			if type(name) == "string" and name ~= "-" and not lib.__loadingConfig then
				if not play(name) then lib:Log("Can't play \"" .. name .. "\" (format not supported?)") end
			end
		end,
	})
	g:Slider("Volume", { min = 0, max = 100, default = 70, suffix = "%", flag = "Hit volume" })
	g:Button("Refresh sounds", function()
		local names = scanSounds()
		soundList:SetItems(names)
		lib:Log(#names .. " sound" .. (#names == 1 and "" or "s") .. " in Workspace/hitsounds")
	end)

	---------------------------------------------------------------- firing / aim history

	local firing, lastFire = false, -1
	local aims = {} -- { t, origin, dir }
	local gv
	local function equipped()
		if not gv then
			local rsp = ReplicatedStorage:FindFirstChild("Players")
			local me = rsp and rsp:FindFirstChild(LocalPlayer.Name)
			gv = me and me:FindFirstChild("Status") and me.Status:FindFirstChild("GameplayVariables")
		end
		local t = gv and gv:FindFirstChild("EquippedTool")
		return t and t.Value ~= nil
	end
	local conns = {}
	table.insert(conns, UserInputService.InputBegan:Connect(function(input, processed)
		local m = UserInputService:GetMouseLocation()
		local onMenu = lib.overMenu and lib.overMenu(m.X, m.Y, m.X, m.Y)
		-- the game shoots through ContextActionService: its clicks arrive "processed"
		if input.UserInputType == Enum.UserInputType.MouseButton1 and not onMenu then
			firing = true
			lastFire = os.clock()
		end
	end))
	table.insert(conns, UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then firing = false end
	end))

	---------------------------------------------------------------- targets

	local bots, lastBots = {}, 0
	local health = {} -- humanoid -> last health
	local BODY = { "Head", "UpperTorso", "LowerTorso", "LeftUpperArm", "RightUpperArm", "LeftLowerLeg", "RightLowerLeg", "LeftUpperLeg", "RightUpperLeg" }

	local function distToRay(o, d, p)
		local v = p - o
		local t = v:Dot(d)
		if t < 0 then return math.huge, 0 end
		return (v - d * t).Magnitude, t
	end

	-- did we cause this? -> world point of the hit
	local function ourHit(char, now)
		local root = char:FindFirstChild("HumanoidRootPart")
		if not root then return nil end
		if now - lastFire > 1.2 then return nil end
		local best, bestPoint = math.huge, nil
		for i = #aims, 1, -1 do
			local a = aims[i]
			if now - a.t > 1.2 then break end
			local d, t = distToRay(a.origin, a.dir, root.Position)
			if d < 7 and d < best then
				-- the body part closest to that aim line is where it landed
				local pd, pp = math.huge, nil
				for _, n in BODY do
					local part = char:FindFirstChild(n)
					if part then
						local dd, tt = distToRay(a.origin, a.dir, part.Position)
						if dd < pd then
							pd = dd
							pp = a.origin + a.dir * tt
							pp = part.Position:Lerp(pp, 0.5)
						end
					end
				end
				best, bestPoint = d, pp or root.Position
			end
			-- melee
			if (root.Position - a.origin).Magnitude < 9 and best == math.huge then
				best, bestPoint = 0, (char:FindFirstChild("UpperTorso") or root).Position
			end
		end
		return bestPoint
	end

	---------------------------------------------------------------- effects

	local effects = {} -- { t, pos (world), dmg, kill }
	local FONT = Drawing.Fonts and Drawing.Fonts.Plex or 2
	local pool = { line = {}, text = {} }
	local usedN = { line = 0, text = 0 }
	local prevN = { line = 0, text = 0 }
	local function take(kind)
		usedN[kind] += 1
		local d = pool[kind][usedN[kind]]
		if not d then
			if kind == "line" then
				d = Drawing.new("Line")
			else
				d = Drawing.new("Text")
				d.Center, d.Outline, d.Font = true, true, FONT
				d.OutlineColor = BLACK
			end
			d.Visible = false
			pool[kind][usedN[kind]] = d
		end
		d.Visible = true
		return d
	end
	local function cross(c, gap, len, col, a, thick)
		for i = 0, 3 do
			local ang = math.pi / 4 + i * math.pi / 2
			local dir = Vector2.new(math.cos(ang), math.sin(ang))
			local o = take("line")
			o.From, o.To, o.Thickness, o.Color, o.Transparency = c + dir * (gap - 1), c + dir * (gap + len + 1), thick + 2, BLACK, a * 0.7
			local l = take("line")
			l.From, l.To, l.Thickness, l.Color, l.Transparency = c + dir * gap, c + dir * (gap + len), thick, col, a
		end
	end

	local function onHit(char, dmg, pos, kill)
		table.insert(effects, { t = os.clock(), pos = pos, dmg = dmg, kill = kill })
		if #effects > 40 then table.remove(effects, 1) end
		if flags["Hit sound"] then
			local name = flags["Hit sound file"]
			if type(name) == "string" then play(name) end
		end
	end

	---------------------------------------------------------------- frame

	local function step()
		local now = os.clock()
		local on = flags["Hits enabled"]
		local cam = workspace.CurrentCamera
		local camCF = cam.CFrame
		usedN.line, usedN.text = 0, 0

		if on then
			-- aim history while firing (with a tool out)
			if firing and equipped() then
				lastFire = now
				local look = CFrame.new(camCF.Position, camCF.Position + camCF.LookVector)
				table.insert(aims, { t = now, origin = look.Position, dir = look.LookVector })
			end
			while #aims > 0 and now - aims[1].t > 1.3 do table.remove(aims, 1) end
			if #aims > 240 then table.remove(aims, 1) end

			-- health watch
			local chars = {}
			for _, p in Players:GetPlayers() do
				if p ~= LocalPlayer and p.Character then table.insert(chars, p.Character) end
			end
			if flags["Hit bots"] then
				if now - lastBots > 1 then
					lastBots = now
					table.clear(bots)
					local zones = workspace:FindFirstChild("AiZones")
					for _, z in zones and zones:GetChildren() or {} do
						for _, m in z:GetChildren() do
							if m:IsA("Model") and m:FindFirstChildOfClass("Humanoid") then table.insert(bots, m) end
						end
					end
				end
				for _, m in bots do
					if m.Parent then table.insert(chars, m) end
				end
			end
			local seen = {}
			for _, char in chars do
				local hum = char:FindFirstChildOfClass("Humanoid")
				if hum then
					seen[hum] = true
					local hp = hum.Health
					local last = health[hum]
					if last and hp < last - 0.5 then
						local pos = ourHit(char, now)
						if pos then onHit(char, last - hp, pos, hp <= 0) end
					end
					health[hum] = hp
				end
			end
			for hum in health do
				if not seen[hum] then health[hum] = nil end
			end

			-- drawing
			local dur = flags["Hit duration"] or 0.8
			local center = cam.ViewportSize / 2
			local latest2d
			for i = #effects, 1, -1 do
				local e = effects[i]
				local age = now - e.t
				if age > math.max(dur, 1) * 1.4 then
					table.remove(effects, i)
					continue
				end
				local f = math.clamp(1 - age / dur, 0, 1)
				if flags["Hit 2d"] and age < dur and not latest2d then latest2d = f end
				if flags["Hit 3d"] and f > 0 then
					local sp, vis = cam:WorldToViewportPoint(e.pos)
					if vis and not (lib.overMenu and lib.overMenu(sp.X - 20, sp.Y - 20, sp.X + 20, sp.Y + 20)) then
						local col, a = colorOf("Hit 3d color", rgb(255, 80, 80))
						cross(Vector2.new(sp.X, sp.Y), 2, 5, col, a * f, 1.5)
					end
				end
				if flags["Hit numbers"] then
					local life = math.max(dur, 1) * 1.4
					local nf = math.clamp(1 - age / life, 0, 1)
					if nf > 0 then
						local sp, vis = cam:WorldToViewportPoint(e.pos + Vector3.new(0, age * 2.5, 0))
						if vis and not (lib.overMenu and lib.overMenu(sp.X - 30, sp.Y - 20, sp.X + 30, sp.Y + 20)) then
							local col, a = colorOf("Hit numbers color", rgb(255, 230, 120))
							local t = take("text")
							local s = tostring(math.floor(e.dmg + 0.5))
							if t.Text ~= s then t.Text = s end
							t.Size = flags["Hit numbers size"] or 18
							t.Position = Vector2.new(sp.X, sp.Y - 10 - age * 30)
							t.Color = e.kill and rgb(255, 70, 70) or col
							t.Transparency = a * (nf ^ 0.6)
						end
					end
				end
			end
			if latest2d and not (lib.overMenu and lib.overMenu(center.X - 30, center.Y - 30, center.X + 30, center.Y + 30)) then
				local col, a = colorOf("Hit 2d color", WHITE)
				cross(center, 4, flags["Hit 2d size"] or 7, col, a * latest2d, 1.5)
			end
		else
			table.clear(health)
			table.clear(effects)
		end

		for kind, n in usedN do
			for i = n + 1, prevN[kind] do pool[kind][i].Visible = false end
			prevN[kind] = n
		end
	end

	local stats = getgenv().__delta_stats
	RunService:BindToRenderStep("delta_hits", Enum.RenderPriority.Camera.Value + 6, function()
		local ok, err = pcall(step)
		if not ok then
			stats.errors += 1
			stats.last = "hits: " .. tostring(err)
		end
	end)

	-- for testing from the console: getgenv().__delta_hit(char, damage)
	getgenv().__delta_hit = function(char, dmg)
		local root = char and char:FindFirstChild("UpperTorso") or char and char:FindFirstChild("HumanoidRootPart")
		if root then onHit(char, dmg or 25, root.Position, false) end
	end

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_hits")
		for _, c in conns do c:Disconnect() end
		for _, list in pool do
			for _, d in list do pcall(function() d:Remove() end) end
		end
		for _, s in sounds do pcall(function() s:Destroy() end) end
		getgenv().__delta_hit = nil
	end)
end
