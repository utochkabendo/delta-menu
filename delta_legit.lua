--[[
	Project Delta legitbot: aimbot, triggerbot, prediction visualizer.

	Safe by construction: no hooks, no remotes, no camera writes. Aim moves the real mouse
	(mousemoverel) through the game's own input path, the triggerbot clicks (mouse1press), so the
	server sees nothing but ordinary input. Smoothing, reaction time, switch delay and humanize
	keep the motion human.

	Ballistics are the game's own (Modules.FPS.Bullet): the bullet leaves the estimated camera
	position along the look vector at the ammo's MuzzleVelocity (ReplicatedStorage.AmmoTypes) and
	falls 70 st/s^2, no drag, up to 4000 st. The aim point leads the target by its velocity over
	the flight time and adds the drop back, solved iteratively.
	FOV: Static = a circle around the crosshair in degrees; Dynamic = a radius in studs around
	each target, drawn on the target, so it grows as they get closer.
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local UserInputService = game:GetService("UserInputService")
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

	local HITBOXES = { "Head", "Chest", "Stomach", "Arms", "Legs" }
	local PARTS = {
		Head = { "Head" }, Chest = { "UpperTorso" }, Stomach = { "LowerTorso" },
		Arms = { "LeftUpperArm", "RightUpperArm", "LeftLowerArm", "RightLowerArm" },
		Legs = { "LeftUpperLeg", "RightUpperLeg", "LeftLowerLeg", "RightLowerLeg" },
	}
	local GRAVITY = 70

	---------------------------------------------------------------- menu

	local aim = tab:Group("Aimbot", 1, 506)
	aim:Enabled({
		flag = "Aimbot enabled",
		default = false,
		key = { default = { "MouseButton2" }, mode = "On hotkey", flag = "Aimbot key" },
	})
	aim:MultiDropdown("Hitboxes", HITBOXES, { default = { "Head", "Chest" }, flag = "Aim hitboxes" })
	aim:Dropdown("Hitbox priority", { "Closest to crosshair", "Head first", "Body first" }, { default = "Closest to crosshair", flag = "Hitbox priority" })
	aim:Dropdown("Target selection", { "Crosshair", "Distance", "Lowest health" }, { default = "Crosshair", flag = "Target selection" })
	local fovMode = aim:Dropdown("FOV mode", { "Static", "Dynamic" }, { default = "Static", flag = "FOV mode" })
	local fovStatic = aim:Slider("FOV", { min = 0.5, max = 40, step = 0.5, default = 6, suffix = "°", flag = "Aim FOV" })
	local fovDynamic = aim:Slider("Dynamic radius", { min = 1, max = 20, step = 0.5, default = 4, suffix = "st", flag = "Aim radius" })
	local function showFov(mode)
		fovStatic:SetVisible(mode == "Static")
		fovDynamic:SetVisible(mode == "Dynamic")
	end
	fovMode:OnChanged(showFov)
	showFov("Static")
	local drawFov = aim:Checkbox("Draw FOV", { default = true, flag = "Draw FOV" })
	drawFov:AddColor({ default = WHITE, alpha = 0.45, flag = "Draw FOV color", tooltip = "Outline" })
	drawFov:AddColor({ default = rgb(150, 200, 60), alpha = 0.05, flag = "FOV fill color", tooltip = "Fill" })
	aim:Slider("Smoothing", { min = 0, max = 100, default = 55, suffix = "%", flag = "Smoothing" })
	aim:Dropdown("Smooth method", { "Exponential", "Linear", "Curve" }, { default = "Curve", flag = "Smooth method" })
	aim:Slider("Reaction time", { min = 0, max = 500, step = 5, default = 120, suffix = "ms", flag = "Reaction time" })
	aim:Slider("Switch delay", { min = 0, max = 1000, step = 10, default = 250, suffix = "ms", flag = "Switch delay" })
	aim:Slider("Humanize", { min = 0, max = 100, default = 25, suffix = "%", flag = "Humanize" })
	aim:Checkbox("Prediction", { default = true, flag = "Prediction", info = "Leads moving targets and compensates bullet drop with the game's real ballistics." })
	aim:Checkbox("Visible only", { default = true, flag = "Visible only" })
	aim:Checkbox("Only while aiming down sights", { default = false, flag = "Aim only ads" })
	aim:Checkbox("Players", { default = true, flag = "Aim players" })
	aim:Checkbox("Bots", { default = true, flag = "Aim bots" })
	aim:Slider("Max distance", { min = 50, max = 2000, step = 50, default = 600, suffix = "st", flag = "Aim max distance" })
	aim:Checkbox("Target indicator", { default = true, flag = "Target indicator" }):AddColor({ default = rgb(150, 200, 60), flag = "Target indicator color" })
	aim:Checkbox("Stop while menu is open", { default = true, flag = "Aim stop on menu" })

	local trig = tab:Group("Triggerbot", 2, 230)
	trig:Enabled({
		flag = "Triggerbot enabled",
		default = false,
		key = { default = { "LeftAlt" }, mode = "On hotkey", flag = "Triggerbot key" },
	})
	trig:MultiDropdown("Hitboxes", HITBOXES, { default = { "Head", "Chest", "Stomach" }, flag = "Trigger hitboxes" })
	trig:Slider("Delay", { min = 0, max = 300, step = 5, default = 60, suffix = "ms", flag = "Trigger delay" })
	trig:Slider("Shot duration", { min = 20, max = 300, step = 5, default = 70, suffix = "ms", flag = "Trigger duration" })
	trig:Slider("Hitbox scale", { min = 30, max = 100, default = 70, suffix = "%", flag = "Trigger scale", info = "Lower = only fires when the shot is well inside the hitbox." })
	trig:Checkbox("Use prediction", { default = true, flag = "Trigger prediction" })
	trig:Checkbox("Only while aiming down sights", { default = false, flag = "Trigger only ads" })

	local pv = tab:Group("Prediction visualizer", 2, 130)
	pv:Enabled({ flag = "PV enabled", default = false })
	pv:Label("Line & dot"):AddColor({ default = rgb(255, 120, 200), flag = "PV color" })
	pv:Dropdown("Show for", { "Aim target", "Everyone in FOV", "Everyone" }, { default = "Everyone in FOV", flag = "PV mode" })
	pv:Checkbox("Flight time", { default = true, flag = "PV time" })

	---------------------------------------------------------------- weapon / ballistics

	local gv, myInv
	local function me()
		if not gv then
			local rsp = ReplicatedStorage:FindFirstChild("Players")
			local f = rsp and rsp:FindFirstChild(LocalPlayer.Name)
			gv = f and f:FindFirstChild("Status") and f.Status:FindFirstChild("GameplayVariables")
			myInv = f and f:FindFirstChild("Inventory")
		end
		return gv
	end
	local function aimingDown()
		return me() and gv:GetAttribute("Aiming") == true
	end
	local AmmoTypes = ReplicatedStorage:FindFirstChild("AmmoTypes")
	local Ranged = ReplicatedStorage:FindFirstChild("RangedWeapons")
	local weaponCache = { name = nil, t = 0 }
	-- { speed } of the gun in hand, or nil (melee, grenade, nothing)
	local function weapon()
		if not me() then return nil end
		local tool = gv:FindFirstChild("EquippedTool")
		local item = tool and tool.Value
		if not item or not Ranged or not Ranged:FindFirstChild(item.Name) then return nil end
		local now = os.clock()
		if weaponCache.name == item.Name and now - weaponCache.t < 1 then return weaponCache.w end
		local ammoName
		local invItem = myInv and myInv:FindFirstChild(item.Name)
		if invItem and AmmoTypes then
			for _, d in invItem:GetDescendants() do
				if AmmoTypes:FindFirstChild(d.Name) then ammoName = d.Name break end
			end
		end
		ammoName = ammoName or Ranged[item.Name]:GetAttribute("DefaultAmmo")
		local ammo = ammoName and AmmoTypes and AmmoTypes:FindFirstChild(ammoName)
		local w = { name = item.Name, ammo = ammoName, speed = ammo and tonumber(ammo:GetAttribute("MuzzleVelocity")) or 2000 }
		weaponCache = { name = item.Name, t = now, w = w }
		return w
	end

	-- where to aim so the bullet meets the target: lead + drop, three iterations
	local function solve(origin, point, vel, speed)
		local t = (point - origin).Magnitude / speed
		local aimAt = point
		for _ = 1, 3 do
			local future = point + vel * t
			t = (future - origin).Magnitude / speed
			aimAt = future + Vector3.new(0, 0.5 * GRAVITY * t * t, 0)
		end
		return aimAt, t
	end

	local function shotOrigin(cam)
		local char = LocalPlayer.Character
		local head = char and char:FindFirstChild("Head")
		local camPos = cam.CFrame.Position
		-- third person: the bullet still leaves from your head
		if head and (camPos - head.Position).Magnitude > 3 then return head.Position end
		return camPos
	end

	---------------------------------------------------------------- targets

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = true
	pcall(function() rayParams.CollisionGroup = "WeaponRay" end)

	local bots, lastBots = {}, 0
	local function targets()
		local out = {}
		if flags["Aim players"] ~= false then
			for _, p in Players:GetPlayers() do
				if p ~= LocalPlayer and p.Character then table.insert(out, { key = p, char = p.Character }) end
			end
		end
		if flags["Aim bots"] then
			local now = os.clock()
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
				if m.Parent then table.insert(out, { key = m, char = m }) end
			end
		end
		return out
	end

	local function visible(origin, point, char)
		local cam = workspace.CurrentCamera
		rayParams.FilterDescendantsInstances = { LocalPlayer.Character, cam, char }
		return workspace:Raycast(origin, point - origin, rayParams) == nil
	end

	-- every enabled hitbox of a target: { name, part, point, aimAt, tof, angle, screen }
	local function hitboxesOf(char, list, cam, origin, w, usePred)
		local out = {}
		local root = char:FindFirstChild("HumanoidRootPart")
		local vel = root and root.AssemblyLinearVelocity or Vector3.zero
		local look = cam.CFrame.LookVector
		for _, hb in HITBOXES do
			if type(list) == "table" and list[hb] then
				for _, n in PARTS[hb] do
					local part = char:FindFirstChild(n)
					if part then
						local point = part.Position
						local aimAt, tof = point, 0
						if usePred and w then aimAt, tof = solve(origin, point, vel, w.speed) end
						local dir = aimAt - origin
						local ang = math.deg(math.acos(math.clamp(dir.Unit:Dot(look), -1, 1)))
						table.insert(out, { name = hb, part = part, point = point, aimAt = aimAt, tof = tof, angle = ang, dist = dir.Magnitude })
					end
				end
			end
		end
		return out
	end

	local function alive(char)
		local hum = char:FindFirstChildOfClass("Humanoid")
		return hum and hum.Health > 0, hum
	end

	---------------------------------------------------------------- drawing

	local FONT = Drawing.Fonts and Drawing.Fonts.Plex or 2
	local pools = { circle = {}, line = {}, text = {} }
	local usedN = { circle = 0, line = 0, text = 0 }
	local prevN = { circle = 0, line = 0, text = 0 }
	local function take(kind)
		usedN[kind] += 1
		local d = pools[kind][usedN[kind]]
		if not d then
			if kind == "circle" then
				d = Drawing.new("Circle")
				d.NumSides = 48
			elseif kind == "line" then
				d = Drawing.new("Line")
			else
				d = Drawing.new("Text")
				d.Center, d.Outline, d.Font, d.Size, d.OutlineColor = true, true, FONT, 12, BLACK
			end
			pools[kind][usedN[kind]] = d
		end
		d.Visible = true
		return d
	end
	local function circle(pos, r, col, a, filled, th)
		local d = take("circle")
		d.Position, d.Radius, d.Color, d.Transparency, d.Filled, d.Thickness = pos, r, col, a, filled, th or 1
	end

	---------------------------------------------------------------- aim state

	local current, currentSince, lostAt, inFovSince = nil, 0, -1, {}
	local gain = 1 -- screen px moved per mouse unit, learnt online
	local lastCmd, lastErr = nil, nil
	local noiseT = 0

	local trigState = { pending = nil, releaseAt = nil, cooldown = 0 }

	local function focal(cam)
		return (cam.ViewportSize.Y / 2) / math.tan(math.rad(cam.FieldOfView / 2))
	end

	local function stepAim(dt)
		usedN.circle, usedN.line, usedN.text = 0, 0, 0
		local cam = workspace.CurrentCamera
		local vp = cam.ViewportSize
		local center = vp / 2
		local now = os.clock()
		local origin = shotOrigin(cam)
		local w = weapon()
		local menuBlock = flags["Aim stop on menu"] and win.open
		local f = focal(cam)
		local mode = flags["FOV mode"] or "Static"
		local fovDeg = flags["Aim FOV"] or 6
		local radiusSt = flags["Aim radius"] or 4
		local maxDist = flags["Aim max distance"] or 600

		-- FOV circle (static)
		local aimOn = flags["Aimbot enabled"]
		if aimOn and flags["Draw FOV"] and mode == "Static" then
			local r = math.tan(math.rad(fovDeg)) * f
			if not (lib.overMenu and lib.overMenu(center.X - r, center.Y - r, center.X + r, center.Y + r)) then
				local fc, fa = colorOf("FOV fill color", rgb(150, 200, 60))
				local oc, oa = colorOf("Draw FOV color", WHITE)
				circle(center, r, fc, fa, true)
				circle(center, r, oc, oa, false, 1)
			end
		end

		-- candidates with their best hitbox
		local list = {}
		local aimHB = flags["Aim hitboxes"]
		for _, t in targets() do
			local ok = alive(t.char)
			local root = t.char:FindFirstChild("HumanoidRootPart")
			if ok and root then
				local dist = (root.Position - origin).Magnitude
				if dist <= maxDist then
					local hbs = hitboxesOf(t.char, aimHB, cam, origin, w, flags["Prediction"])
					local best
					local prio = flags["Hitbox priority"]
					for _, hb in hbs do
						local score = hb.angle
						if prio == "Head first" and hb.name == "Head" then score -= 1000 end
						if prio == "Body first" and (hb.name == "Chest" or hb.name == "Stomach") then score -= 1000 end
						if not best or score < best.score then
							best = hb
							best.score = score
						end
					end
					if best then
						-- in FOV?
						local inFov
						local sp, onScreen = cam:WorldToViewportPoint(best.aimAt)
						local spt = Vector2.new(sp.X, sp.Y)
						if mode == "Static" then
							inFov = best.angle <= fovDeg
						else
							local rpx = radiusSt / math.max(best.dist, 1) * f
							inFov = onScreen and (spt - center).Magnitude <= rpx
							if aimOn and flags["Draw FOV"] and onScreen and rpx > 2 and not (lib.overMenu and lib.overMenu(spt.X - rpx, spt.Y - rpx, spt.X + rpx, spt.Y + rpx)) then
								local rs = cam:WorldToViewportPoint(root.Position)
								local fc, fa = colorOf("FOV fill color", rgb(150, 200, 60))
								local oc, oa = colorOf("Draw FOV color", WHITE)
								circle(Vector2.new(rs.X, rs.Y), rpx, fc, fa, true)
								circle(Vector2.new(rs.X, rs.Y), rpx, oc, oa, false, 1)
							end
						end
						local hum = t.char:FindFirstChildOfClass("Humanoid")
						table.insert(list, { t = t, hb = best, dist = dist, inFov = inFov, screen = spt, onScreen = onScreen, hp = hum and hum.Health or 100 })
					end
				end
			end
		end

		-- prediction visualizer
		if flags["PV enabled"] and w then
			local pvMode = flags["PV mode"] or "Everyone in FOV"
			local col, a = colorOf("PV color", rgb(255, 120, 200))
			for _, c in list do
				if pvMode == "Everyone" or (pvMode == "Everyone in FOV" and c.inFov) or (pvMode == "Aim target" and current == c.t.key) then
					local s0, v0 = cam:WorldToViewportPoint(c.hb.point)
					if v0 and c.onScreen then
						local p0, p1 = Vector2.new(s0.X, s0.Y), c.screen
						if not (lib.overMenu and lib.overMenu(math.min(p0.X, p1.X) - 6, math.min(p0.Y, p1.Y) - 6, math.max(p0.X, p1.X) + 6, math.max(p0.Y, p1.Y) + 6)) then
							local l = take("line")
							l.From, l.To, l.Color, l.Transparency, l.Thickness = p0, p1, col, a, 1.5
							circle(p1, 4, col, a, false, 1.5)
							circle(p1, 1.5, col, a, true)
							if flags["PV time"] then
								local tx = take("text")
								local s = string.format("%dms", math.floor(c.hb.tof * 1000 + 0.5))
								if tx.Text ~= s then tx.Text = s end
								tx.Position, tx.Color, tx.Transparency = p1 + Vector2.new(0, 7), col, a
							end
						end
					end
				end
			end
		end

		-- target pick (sticky) with switch delay
		local sel = flags["Target selection"] or "Crosshair"
		local function better(a, b)
			if sel == "Distance" then return a.dist < b.dist end
			if sel == "Lowest health" then return a.hp < b.hp end
			return (a.screen - center).Magnitude < (b.screen - center).Magnitude
		end
		local keep, best
		for _, c in list do
			local k = c.t.key
			if c.inFov then
				inFovSince[k] = inFovSince[k] or now
				if not flags["Visible only"] or visible(origin, c.hb.point, c.t.char) then
					if k == current then keep = c end
					if not best or better(c, best) then best = c end
				end
			else
				inFovSince[k] = nil
			end
		end
		local chosen = keep
		if not chosen then
			if current then
				current = nil
				lostAt = now
			end
			local switchOk = now - lostAt >= (flags["Switch delay"] or 250) / 1000
			if best and switchOk and now - (inFovSince[best.t.key] or now) >= (flags["Reaction time"] or 120) / 1000 then
				chosen = best
				current = best.t.key
				currentSince = now
			end
		end

		-- target indicator
		if chosen and flags["Target indicator"] and aimOn then
			local col, a = colorOf("Target indicator color", rgb(150, 200, 60))
			local s = chosen.screen
			if not (lib.overMenu and lib.overMenu(s.X - 10, s.Y - 10, s.X + 10, s.Y + 10)) then circle(s, 3, col, a, true) end
		end

		-- aim through the mouse
		local active = aimOn and chosen and w and not menuBlock and (not flags["Aim only ads"] or aimingDown())
		if active and mousemoverel then
			noiseT += dt
			local hum = (flags["Humanize"] or 25) / 100
			local target = chosen.screen
			if hum > 0 then
				-- slow wander inside the hitbox + a little speed jitter
				local size = chosen.hb.part.Size.Magnitude / math.max(chosen.hb.dist, 1) * f * 0.25 * hum
				target += Vector2.new(math.noise(noiseT * 1.3, 1.7) * size, math.noise(2.1, noiseT * 1.1) * size)
			end
			local err = target - center
			-- learn how many screen px one mouse unit turns the camera
			if lastCmd and lastErr and lastCmd.Magnitude > 2 then
				local moved = (lastErr - err):Dot(lastCmd.Unit)
				local ratio = moved / lastCmd.Magnitude
				if ratio > 0.02 and ratio < 30 then gain += (ratio - gain) * 0.15 end
			end
			local smooth = (flags["Smoothing"] or 55) / 100
			local method = flags["Smooth method"] or "Curve"
			local frac
			if method == "Linear" then
				local speed = (1 - smooth) * 2400 + 60 -- px per second
				frac = math.min(1, speed * dt / math.max(err.Magnitude, 1))
			elseif method == "Curve" then
				local base = 1 - (smooth * 0.96) ^ (dt * 60)
				-- quicker far away, gentle on the last pixels
				frac = base * math.clamp(0.35 + err.Magnitude / 220, 0.35, 1.4)
			else
				frac = 1 - (smooth * 0.96) ^ (dt * 60)
			end
			frac *= 1 + (math.noise(noiseT * 3.1, 9.2) * 0.3) * hum
			local cmd = err * math.clamp(frac, 0, 1) / gain
			if cmd.Magnitude >= 0.5 then
				mousemoverel(math.floor(cmd.X + 0.5), math.floor(cmd.Y + 0.5))
				lastCmd = Vector2.new(math.floor(cmd.X + 0.5), math.floor(cmd.Y + 0.5)) * gain
			else
				lastCmd = nil
			end
			lastErr = err
		else
			lastCmd, lastErr = nil, nil
		end

		-- triggerbot: fires when the bullet would land inside a hitbox
		local trigOn = flags["Triggerbot enabled"] and w and not menuBlock and (not flags["Trigger only ads"] or aimingDown())
		if trigState.releaseAt and now >= trigState.releaseAt then
			mouse1release()
			trigState.releaseAt = nil
			trigState.cooldown = now + 0.05
		end
		if trigOn and not trigState.releaseAt and now >= trigState.cooldown then
			local look = cam.CFrame.LookVector
			local scale = (flags["Trigger scale"] or 70) / 100
			local hit = false
			for _, c in list do
				local hbs = hitboxesOf(c.t.char, flags["Trigger hitboxes"], cam, origin, w, flags["Trigger prediction"])
				for _, hb in hbs do
					local r = math.min(hb.part.Size.X, hb.part.Size.Y, hb.part.Size.Z) * 0.5 * scale
					local radiusDeg = math.deg(math.atan(r / math.max(hb.dist, 0.1)))
					if hb.angle <= radiusDeg and visible(origin, hb.point, c.t.char) then
						hit = true
						break
					end
				end
				if hit then break end
			end
			if hit then
				trigState.pending = trigState.pending or now + (flags["Trigger delay"] or 60) / 1000
				if now >= trigState.pending then
					mouse1press()
					trigState.releaseAt = now + (flags["Trigger duration"] or 70) / 1000
					trigState.pending = nil
				end
			else
				trigState.pending = nil
			end
		elseif not trigOn then
			trigState.pending = nil
		end

		for kind, n in usedN do
			for i = n + 1, prevN[kind] do pools[kind][i].Visible = false end
			prevN[kind] = n
		end
	end

	local stats = getgenv().__delta_stats
	RunService:BindToRenderStep("delta_legit", Enum.RenderPriority.Camera.Value + 6, function(dt)
		local ok, err = pcall(stepAim, dt)
		if not ok then
			stats.errors += 1
			stats.last = "legit: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_legit")
		if trigState.releaseAt then pcall(mouse1release) end
		for _, list in pools do
			for _, d in list do pcall(function() d:Remove() end) end
		end
	end)
end
