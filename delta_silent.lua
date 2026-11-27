--[[
	Project Delta silent aim (combat tab).

	How the game shoots (Modules.FPS.Bullet.CreateBullet, called by the FPS controller on every
	shot): direction = aimPart.CFrame.LookVector, read once at the start; origin = the estimated
	camera position (FunctionLibraryExtension:GetEstimatedCameraPosition); the server gets that
	direction through FireProjectile:InvokeServer(dir, id, tick), the client simulates the bullet
	along it and reports what it hit through ProjectileInflict. So the wrapper turns the gun's
	aimPart onto the target for the length of that one call and puts it back right after: the
	bullet the server is told about, the bullet the client simulates and the hit it reports all
	agree - nothing about the shot itself differs from a perfectly aimed one.

	What the server can compare: your body yaw (HumanoidRootPart, replicated) and your pitch
	(CharacterTilt -> UpdateTilt every 0.1 s, only when it moved by more than ~5.7 degrees). A
	shot a few degrees off your view is inside that noise; a shot behind you is not. Hence the
	small FOV cap.

	Prediction: the game's ballistics (MuzzleVelocity of the loaded ammo, gravity 70 st/s^2, no
	drag), the target's velocity smoothed from its own position history, solved iteratively.
	Walls: the predicted arc is traced with the game's own bullet ray setup (collision group
	WeaponRay, the game's projectile ignore list, water blocks); a target only counts if the
	first thing the arc touches is the target.
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = Players.LocalPlayer
	local env = getgenv()
	-- the raid bot can force its own settings for the length of a raid
	-- (getgenv().__delta_force_silent = { [flag] = value }); the menu values stay untouched
	local flags = setmetatable({}, {
		__index = function(_, k)
			local o = env.__delta_force_silent
			if type(o) == "table" and o[k] ~= nil then return o[k] end
			return lib.live[k]
		end,
	})

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()
	local function colorOf(flag, fallback)
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value, el.alpha or 1 end
		return fallback, 1
	end

	local GRAVITY = 70
	local HITBOXES = { "Head", "Chest", "Stomach", "Arms", "Legs" }
	local PARTS = {
		Head = { "Head" }, Chest = { "UpperTorso" }, Stomach = { "LowerTorso" },
		Arms = { "LeftUpperArm", "RightUpperArm", "LeftLowerArm", "RightLowerArm" },
		Legs = { "LeftUpperLeg", "RightUpperLeg", "LeftLowerLeg", "RightLowerLeg" },
	}

	---------------------------------------------------------------- menu

	local g = tab:Group("Silent aim", 1, 506)
	g:Enabled({
		flag = "Silent enabled",
		default = false,
		key = { default = {}, mode = "Always on", flag = "Silent key" },
	})
	g:MultiDropdown("Hitboxes", HITBOXES, { default = { "Head" }, flag = "Silent hitboxes" })
	g:Dropdown("Hitbox priority", { "Closest to crosshair", "Head first", "Body first" }, { default = "Head first", flag = "Silent priority" })
	g:Dropdown("Target selection", { "Crosshair", "Distance", "Lowest health" }, { default = "Crosshair", flag = "Silent selection" })
	g:Slider("FOV", {
		min = 1, max = 20, step = 0.5, default = 6, suffix = "°", flag = "Silent FOV",
		info = "Keep it small. The server knows roughly where you look (body yaw, pitch every 0.1 s); a few degrees off is inside that noise.",
	})
	local drawFov = g:Checkbox("Draw FOV", { default = true, flag = "Silent draw FOV" })
	drawFov:AddColor({ default = rgb(255, 90, 90), alpha = 0.5, flag = "Silent FOV color" })
	g:Checkbox("Prediction", { default = true, flag = "Silent prediction", info = "Leads moving targets and lifts the shot for bullet drop with the game's real ballistics." })
	g:Checkbox("Wall check", { default = true, flag = "Silent walls", info = "Traces the real bullet arc; only fires at targets the bullet can actually reach." })
	g:Checkbox("Only while aiming down sights", { default = false, flag = "Silent only ads" })
	g:Checkbox("Players", { default = true, flag = "Silent players" })
	g:Checkbox("Bots", { default = true, flag = "Silent bots" })
	g:Checkbox("Skip friendly bots", { default = true, flag = "Silent skip allies", info = "Guards of your own faction (the peaceful ones at spawn)." })
	g:Checkbox("Skip Roblox friends", { default = false, flag = "Silent skip friends" })
	g:Slider("Max distance", { min = 50, max = 2000, step = 50, default = 800, suffix = "st", flag = "Silent max distance" })
	g:Slider("Hit chance", { min = 1, max = 100, default = 100, suffix = "%", flag = "Silent hit chance", info = "Share of shots that get redirected. The rest go where you aim." })
	g:Checkbox("Target indicator", { default = true, flag = "Silent indicator" }):AddColor({ default = rgb(255, 90, 90), flag = "Silent indicator color" })
	g:Checkbox("Auto fire", {
		default = false,
		flag = "Silent autofire",
		info = "Shoots by itself the moment a target the bullet can reach is inside the FOV. Full-auto guns hold the trigger, the rest tap.",
	})
	g:Slider("Reaction", { min = 0, max = 400, step = 5, default = 40, suffix = "ms", flag = "Silent af delay", info = "How long a target has to be there before the first shot." })
	g:Slider("Tap interval", { min = 40, max = 600, step = 5, default = 110, suffix = "ms", flag = "Silent af tap", info = "Semi-auto and bolt guns: time between taps." })
	g:Checkbox("Hold-to-fire key", { default = false, flag = "Silent af key on" })
		:AddKeybind({ default = { "MouseButton2" }, mode = "On hotkey", flag = "Silent af key" })
	g:Checkbox("Rapid fire", {
		default = false,
		flag = "Rapid enabled",
		info = "Burst: the moment a silent-aim shot goes out, the rest of the burst follows in the same instant at the same target. Fire rate: the gun cycles faster. Bolt-action guns are not affected (the server wants the bolt cycled).",
	})
	g:Dropdown("Rapid mode", { "Burst", "Fire rate" }, { default = "Burst", flag = "Rapid mode" })
	g:Slider("Burst shots", { min = 2, max = 12, default = 4, flag = "Rapid burst", info = "Most bullets per burst (the first one included)." })
	g:Checkbox("Only enough to kill", { default = true, flag = "Rapid smart", info = "Fires just the bullets the target's health needs (+1 for armour), never more than Burst shots." })
	g:Slider("Fire rate", { min = 110, max = 500, step = 10, default = 200, suffix = "%", flag = "Rapid rate" })
	local rapidStatus = g:Label("Rapid: no shots yet")
	local function showRapid(mode)
		local burstMode = mode ~= "Fire rate"
		lib.elements["Rapid burst"]:SetVisible(burstMode)
		lib.elements["Rapid smart"]:SetVisible(burstMode)
		lib.elements["Rapid rate"]:SetVisible(not burstMode)
	end
	lib.elements["Rapid mode"]:OnChanged(showRapid)
	showRapid("Burst")

	---------------------------------------------------------------- game modules

	-- requiring game modules drops this thread's identity (no CoreGui access for the menu);
	-- it goes back right after
	local identity = getthreadidentity and getthreadidentity()
	local Bullet = require(ReplicatedStorage.Modules.FPS.Bullet)
	local FLE = require(ReplicatedStorage.Modules.FunctionLibraryExtension)
	local UT, FR
	pcall(function() UT = require(ReplicatedStorage.Modules.UniversalTables) end)
	pcall(function() FR = require(ReplicatedStorage.Modules.FactionRelations) end)
	if identity and setthreadidentity then pcall(setthreadidentity, identity) end
	local AmmoTypes = ReplicatedStorage:FindFirstChild("AmmoTypes")

	local gv
	local function aimingDown()
		if not gv then
			local rsp = ReplicatedStorage:FindFirstChild("Players")
			local f = rsp and rsp:FindFirstChild(LocalPlayer.Name)
			gv = f and f:FindFirstChild("Status") and f.Status:FindFirstChild("GameplayVariables")
		end
		return gv ~= nil and gv:GetAttribute("Aiming") == true
	end

	local function speedOf(ammoName)
		local a = AmmoTypes and ammoName and AmmoTypes:FindFirstChild(tostring(ammoName))
		return a and tonumber(a:GetAttribute("MuzzleVelocity")) or nil
	end
	-- the gun in hand: its loaded ammo speed (for drawing between shots)
	local heldSpeed, heldAt = 2000, 0
	local function currentSpeed()
		local now = os.clock()
		if now - heldAt < 1 then return heldSpeed end
		heldAt = now
		local tool = gv and gv:FindFirstChild("EquippedTool")
		local item = tool and tool.Value
		local rsp = ReplicatedStorage:FindFirstChild("Players")
		local inv = rsp and rsp:FindFirstChild(LocalPlayer.Name) and rsp[LocalPlayer.Name]:FindFirstChild("Inventory")
		local invItem = item and inv and inv:FindFirstChild(item.Name)
		if invItem then
			for _, d in invItem:GetDescendants() do
				local s = speedOf(d.Name)
				if s then heldSpeed = s return s end
			end
		end
		return heldSpeed
	end

	---------------------------------------------------------------- targets

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = false
	pcall(function() rayParams.CollisionGroup = "WeaponRay" end)
	local ignoreList, ignoreAt = {}, -10
	local function filter()
		local now = os.clock()
		if now - ignoreAt > 2 then
			ignoreAt = now
			ignoreList = {}
			if UT then
				local ok, t = pcall(UT.ReturnTable, "GlobalIgnoreListProjectile")
				if ok and type(t) == "table" then
					for _, v in t do
						if typeof(v) == "Instance" then table.insert(ignoreList, v) end
					end
				end
			end
		end
		local list = { LocalPlayer.Character, workspace.CurrentCamera }
		for _, v in ignoreList do table.insert(list, v) end
		return list
	end

	local function isAlly(bot)
		if not FR then return false end
		local mine = LocalPlayer.Character and LocalPlayer.Character:GetAttribute("Faction") or "Wastelanders"
		local theirs = bot:GetAttribute("Faction")
		if not theirs then return false end
		local ok, ally = pcall(FR.isAlly, mine, theirs)
		return ok and ally == true
	end

	local bots, botsAt = {}, -10
	local friendCache = {}
	local function isFriend(p)
		local c = friendCache[p]
		if c == nil then
			local ok, r = pcall(LocalPlayer.IsFriendsWith, LocalPlayer, p.UserId)
			c = ok and r == true
			friendCache[p] = c
		end
		return c
	end
	local function targets()
		local out = {}
		if flags["Silent players"] ~= false then
			local skipFriends = flags["Silent skip friends"]
			for _, p in Players:GetPlayers() do
				if p ~= LocalPlayer and p.Character and not (skipFriends and isFriend(p)) then
					table.insert(out, { key = p, char = p.Character })
				end
			end
		end
		if flags["Silent bots"] then
			local now = os.clock()
			if now - botsAt > 1 then
				botsAt = now
				table.clear(bots)
				local zones = workspace:FindFirstChild("AiZones")
				for _, z in zones and zones:GetChildren() or {} do
					for _, m in z:GetChildren() do
						if m:IsA("Model") and m:FindFirstChildOfClass("Humanoid") then table.insert(bots, m) end
					end
				end
			end
			local skipAllies = flags["Silent skip allies"] ~= false
			for _, m in bots do
				if m.Parent and not (skipAllies and isAlly(m)) then table.insert(out, { key = m, char = m }) end
			end
		end
		return out
	end

	-- smoothed velocity from each target's own position history (replicated velocity is noisy)
	local tracks = setmetatable({}, { __mode = "k" })
	local function velocityOf(char)
		local root = char:FindFirstChild("HumanoidRootPart")
		if not root then return Vector3.zero end
		local now = os.clock()
		local tr = tracks[char]
		local pos = root.Position
		if not tr then
			tr = { pos = pos, t = now, vel = root.AssemblyLinearVelocity }
			tracks[char] = tr
			return tr.vel
		end
		local dt = now - tr.t
		if dt >= 1 / 30 then
			local v = (pos - tr.pos) / dt
			if v.Magnitude > 150 then v = root.AssemblyLinearVelocity end -- teleport / respawn
			local k = math.clamp(dt / 0.12, 0, 1)
			tr.vel = tr.vel:Lerp(v, k)
			tr.pos, tr.t = pos, now
		end
		return tr.vel
	end

	local function solve(origin, point, vel, speed)
		local t = (point - origin).Magnitude / speed
		local aimAt = point
		for _ = 1, 4 do
			local future = point + vel * t
			t = (future - origin).Magnitude / speed
			aimAt = future + Vector3.new(0, 0.5 * GRAVITY * t * t, 0)
		end
		return aimAt, t
	end

	-- the bullet's arc from origin towards aimAt; true when the first thing it touches is char
	local function arcClear(origin, aimAt, tof, speed, char)
		rayParams.FilterDescendantsInstances = filter()
		local v0 = (aimAt - origin).Unit * speed
		local steps = math.clamp(math.ceil(tof / 0.05), 2, 12)
		local prev = origin
		for i = 1, steps do
			local t = tof * i / steps
			local p = origin + v0 * t - Vector3.new(0, 0.5 * GRAVITY * t * t, 0)
			local hit = workspace:Raycast(prev, p - prev, rayParams)
			if hit then return hit.Instance:IsDescendantOf(char) end
			prev = p
		end
		return true
	end

	local function alive(char)
		local hum = char:FindFirstChildOfClass("Humanoid")
		return hum ~= nil and hum.Health > 0, hum
	end

	-- best target point: { char, part, point, aimAt, tof, angle }
	local function pick(origin, look, speed, fov)
		local hbList = flags["Silent hitboxes"]
		if type(hbList) ~= "table" then return nil end
		local prio = flags["Silent priority"]
		local sel = flags["Silent selection"] or "Crosshair"
		local maxDist = flags["Silent max distance"] or 800
		local usePred = flags["Silent prediction"] ~= false
		local cands = {}
		for _, t in targets() do
			local ok, hum = alive(t.char)
			local root = t.char:FindFirstChild("HumanoidRootPart")
			if ok and root and (root.Position - origin).Magnitude <= maxDist then
				local vel = usePred and velocityOf(t.char) or Vector3.zero
				for _, hb in HITBOXES do
					if hbList[hb] then
						for _, n in PARTS[hb] do
							local part = t.char:FindFirstChild(n)
							if part then
								local point = part.Position
								local aimAt, tof = point, (point - origin).Magnitude / speed
								if usePred then aimAt, tof = solve(origin, point, vel, speed) end
								local dir = aimAt - origin
								local ang = math.deg(math.acos(math.clamp(dir.Unit:Dot(look), -1, 1)))
								if ang <= fov then
									local score
									if sel == "Distance" then score = dir.Magnitude
									elseif sel == "Lowest health" then score = hum.Health * 10 + ang
									else score = ang end
									if prio == "Head first" and hb ~= "Head" then score += 1e5 end
									if prio == "Body first" and hb ~= "Chest" and hb ~= "Stomach" then score += 1e5 end
									table.insert(cands, { char = t.char, part = part, point = point, aimAt = aimAt, tof = tof, angle = ang, score = score })
								end
							end
						end
					end
				end
			end
		end
		table.sort(cands, function(a, b) return a.score < b.score end)
		local walls = flags["Silent walls"] ~= false
		for i, c in cands do
			if i > 8 then break end
			if not walls or arcClear(origin, c.aimAt, c.tof, speed, c.char) then return c end
		end
		return nil
	end

	---------------------------------------------------------------- shot redirect

	local stats = getgenv().__delta_stats
	env.__delta_silent_log = env.__delta_silent_log or {}
	local log = env.__delta_silent_log

	local lastTarget
	local function redirect(aimPart, ammo)
		if not flags["Silent enabled"] then return nil end
		if flags["Silent only ads"] and not aimingDown() then return nil end
		if math.random(1, 100) > (flags["Silent hit chance"] or 100) then return nil end
		local speed = speedOf(ammo) or currentSpeed()
		local origin = FLE:GetEstimatedCameraPosition(LocalPlayer)
		local look = aimPart.CFrame.LookVector
		local c = pick(origin, look, speed, flags["Silent FOV"] or 6)
		lastTarget = nil
		if not c then return nil end
		lastTarget = c
		table.insert(log, { t = os.clock(), target = c.char.Name, part = c.part.Name, angle = c.angle, tof = c.tof })
		if #log > 30 then table.remove(log, 1) end
		return (c.aimAt - origin).Unit
	end

	-- one original across reloads, so wrappers never stack
	local orig = env.__delta_createbullet_orig or Bullet.CreateBullet
	env.__delta_createbullet_orig = orig
	-- who else wants to know about every shot (bullet tracers)
	env.__delta_shot_listeners = env.__delta_shot_listeners or {}
	local function barrelOf(viewModel)
		local item = typeof(viewModel) == "Instance" and viewModel:FindFirstChild("Item")
		if not item then return nil end
		local att = item:FindFirstChild("Attachments")
		local b = att and att:FindFirstChild("Front") and att.Front:FindFirstChild("Barrel") or item:FindFirstChild("Barrel")
		if not b then return nil end
		if b:IsA("Attachment") then return b.WorldPosition end
		if b:IsA("BasePart") then return b.Position end
		return nil
	end
	local function announce(viewModel, dir, ammo)
		if not next(env.__delta_shot_listeners) then return end
		local origin = FLE:GetEstimatedCameraPosition(LocalPlayer)
		local barrel = barrelOf(viewModel)
		local speed = speedOf(ammo) or currentSpeed()
		for _, fn in env.__delta_shot_listeners do
			task.spawn(function()
				local ok, err = pcall(fn, barrel, origin, dir, speed)
				if not ok then
					stats.errors += 1
					stats.last = "shot listener: " .. tostring(err)
				end
			end)
		end
	end

	---------------------------------------------------------------- rapid fire
	-- Burst: extra shots go through the game's own RangedWeaponDefault (ammo, recoil, sound,
	-- FireProjectile - everything as for a normal shot), one right after another, each one
	-- redirected by this wrapper like any other. The server's answer is watched: a shot it
	-- refuses comes back as FPS.Binds.AdjustBullets, counted in the status line.
	-- getfenv on a game function strips the calling thread's capabilities (the menu could not
	-- touch its own GUI any more), so the lookup runs in a throwaway thread
	local useTypes
	task.spawn(function()
		pcall(function()
			local FPSModule = require(ReplicatedStorage.Modules.FPS)
			local fenv = getfenv(env.__delta_fpsupdate_orig or FPSModule.updateClient)
			useTypes = rawget(fenv, "useTypes")
		end)
	end)
	local bursting = false
	local rapidShots, rapidRejected = 0, 0
	local adjust = ReplicatedStorage.Modules.FPS:FindFirstChild("Binds") and ReplicatedStorage.Modules.FPS.Binds:FindFirstChild("AdjustBullets")
	local adjustConn = adjust and adjust.Event:Connect(function()
		if rapidShots > 0 then
			rapidRejected += 1
			rapidStatus:SetText(string.format("Rapid: %d sent, %d refused by server", rapidShots, rapidRejected))
		end
	end)
	local function shotsNeeded(c, ammo)
		local max = flags["Rapid burst"] or 4
		if not flags["Rapid smart"] then return max end
		local hum = c.char:FindFirstChildOfClass("Humanoid")
		local a = AmmoTypes and ammo and AmmoTypes:FindFirstChild(tostring(ammo))
		local dmg = a and tonumber(a:GetAttribute("Damage"))
		local pellets = a and tonumber(a:GetAttribute("Pellets")) or 1
		if not hum or not dmg or dmg <= 0 then return max end
		local mult = c.part.Name == "Head" and 2 or 1
		return math.clamp(math.ceil(hum.Health / (dmg * pellets * mult)) + 1, 1, max)
	end
	local function burst(n)
		local ctrl = env.__delta_fps_ctrl
		local use = useTypes and useTypes.RangedWeaponDefault
		if type(ctrl) ~= "table" or not use then return end
		local modes, idx = rawget(ctrl, "FireModes"), rawget(ctrl, "FireModeIndex")
		if type(modes) == "table" and modes[idx] == "Bolt Action" then return end
		bursting = true
		for _ = 2, n do
			if (rawget(ctrl, "Bullets") or 0) <= 0 or rawget(ctrl, "reloading") then break end
			ctrl.timeNow = (rawget(ctrl, "FireRate") or 0.1) + 1
			ctrl.useDebounce = false
			local ok, err = pcall(use, ctrl)
			if not ok then
				stats.errors += 1
				stats.last = "rapid: " .. tostring(err)
				break
			end
			rapidShots += 1
		end
		bursting = false
		rapidStatus:SetText(string.format("Rapid: %d sent, %d refused by server", rapidShots, rapidRejected))
	end

	local function wrapper(self, weapon, worldModel, viewModel, aimPart, stance, ammo, ...)
		local dir
		local isPart = typeof(aimPart) == "Instance" and aimPart:IsA("BasePart")
		if isPart then
			local ok, r = pcall(redirect, aimPart, ammo)
			if ok then dir = r else
				stats.errors += 1
				stats.last = "silent: " .. tostring(r)
			end
		end
		if isPart then pcall(announce, viewModel, dir or aimPart.CFrame.LookVector, ammo) end
		if not dir then return orig(self, weapon, worldModel, viewModel, aimPart, stance, ammo, ...) end
		local saved = aimPart.CFrame
		aimPart.CFrame = CFrame.lookAt(saved.Position, saved.Position + dir)
		local res = table.pack(pcall(orig, self, weapon, worldModel, viewModel, aimPart, stance, ammo, ...))
		aimPart.CFrame = saved
		if not res[1] then error(res[2], 0) end
		if not bursting and flags["Rapid enabled"] and flags["Rapid mode"] ~= "Fire rate" and lastTarget then
			local n = shotsNeeded(lastTarget, ammo)
			if n > 1 then task.defer(burst, n) end
		end
		return table.unpack(res, 2, res.n)
	end
	Bullet.CreateBullet = wrapper

	---------------------------------------------------------------- drawing
	local autofire

	local fovCircle = Drawing.new("Circle")
	fovCircle.NumSides, fovCircle.Thickness, fovCircle.Filled, fovCircle.Visible = 64, 1, false, false
	local dot = Drawing.new("Circle")
	dot.NumSides, dot.Radius, dot.Filled, dot.Visible = 16, 3, true, false
	local dotOut = Drawing.new("Circle")
	dotOut.NumSides, dotOut.Radius, dotOut.Filled, dotOut.Thickness, dotOut.Color, dotOut.Visible = 16, 4, false, 1, BLACK, false
	local link = Drawing.new("Line")
	link.Thickness, link.Visible = 1, false

	local function hide()
		fovCircle.Visible, dot.Visible, dotOut.Visible, link.Visible = false, false, false, false
	end

	local nextPick, shown = 0, nil

	---------------------------------------------------------------- auto fire
	local UserInputService = game:GetService("UserInputService")
	local Ranged = ReplicatedStorage:FindFirstChild("RangedWeapons")
	local afHeld, afSeen, afNextTap, afTapUp = false, nil, 0, nil
	local function release()
		if afHeld then
			afHeld = false
			pcall(mouse1release)
		end
	end
	local function holdingGun()
		aimingDown()
		local tool = gv and gv:FindFirstChild("EquippedTool")
		local item = tool and tool.Value
		return item ~= nil and Ranged ~= nil and Ranged:FindFirstChild(item.Name) ~= nil
	end
	function autofire(target)
		local now = os.clock()
		if afTapUp and now >= afTapUp then
			afTapUp = nil
			release()
		end
		local ok = flags["Silent enabled"] and flags["Silent autofire"] and target ~= nil
			and (not win.open or env.__delta_force_silent ~= nil)
			and UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
			and not UserInputService:GetFocusedTextBox()
			and holdingGun()
			and (not flags["Silent only ads"] or aimingDown())
		if ok and flags["Silent af key on"] then
			local el = lib.elements["Silent af key"]
			ok = el and el.Active and el:Active() or false
		end
		local ctrl = env.__delta_fps_ctrl
		local bullets = type(ctrl) == "table" and rawget(ctrl, "Bullets")
		if ok and type(bullets) == "number" and bullets <= 0 then ok = false end
		if not ok then
			afSeen = nil
			if not afTapUp then release() end
			return
		end
		afSeen = afSeen or now
		if now - afSeen < (flags["Silent af delay"] or 40) / 1000 then return end
		local mode
		if type(ctrl) == "table" then
			local modes, idx = rawget(ctrl, "FireModes"), rawget(ctrl, "FireModeIndex")
			mode = type(modes) == "table" and modes[idx] or nil
		end
		if mode == "Auto" then
			if not afHeld then
				afHeld = true
				afTapUp = nil
				pcall(mouse1press)
			end
		elseif now >= afNextTap and not afHeld then
			afHeld = true
			pcall(mouse1press)
			afTapUp = now + 0.035
			afNextTap = now + (flags["Silent af tap"] or 110) / 1000
		end
	end
	local rateCtrl, rateBase
	local function stepRate()
		local ctrl = env.__delta_fps_ctrl
		local want = flags["Silent enabled"] and flags["Rapid enabled"] and flags["Rapid mode"] == "Fire rate"
		if rateCtrl and (rateCtrl ~= ctrl or not want) then
			pcall(function() rateCtrl.FireRate = rateBase end)
			rateCtrl, rateBase = nil, nil
		end
		if want and type(ctrl) == "table" then
			local settings = rawget(ctrl, "settings")
			local base = type(settings) == "table" and settings.FireRate or 0.1
			rateCtrl, rateBase = ctrl, base
			ctrl.FireRate = base / ((flags["Rapid rate"] or 200) / 100)
		end
	end

	local function step()
		pcall(stepRate)
		if not flags["Silent enabled"] then
			autofire(nil)
			return hide()
		end
		local cam = workspace.CurrentCamera
		local vp = cam.ViewportSize
		local center = vp / 2
		local fov = flags["Silent FOV"] or 6
		local focal = (vp.Y / 2) / math.tan(math.rad(cam.FieldOfView / 2))
		local r = math.tan(math.rad(fov)) * focal
		local menuHit = lib.overMenu and lib.overMenu(center.X - r, center.Y - r, center.X + r, center.Y + r)
		if flags["Silent draw FOV"] and not menuHit then
			local col, a = colorOf("Silent FOV color", rgb(255, 90, 90))
			fovCircle.Position, fovCircle.Radius, fovCircle.Color, fovCircle.Transparency = center, r, col, a
			fovCircle.Visible = true
		else
			fovCircle.Visible = false
		end
		local now = os.clock()
		if now >= nextPick then
			nextPick = now + 1 / 30
			shown = nil
			if flags["Silent indicator"] or flags["Silent autofire"] then
				local okO, origin = pcall(FLE.GetEstimatedCameraPosition, FLE, LocalPlayer)
				if not okO then origin = cam.CFrame.Position end
				local ok, c = pcall(pick, origin, cam.CFrame.LookVector, currentSpeed(), fov)
				shown = ok and c or nil
			end
		end
		autofire(shown)
		if not flags["Silent indicator"] then
			dot.Visible, dotOut.Visible, link.Visible = false, false, false
			return
		end
		if shown and shown.part.Parent then
			local sp, on = cam:WorldToViewportPoint(shown.aimAt)
			local hp = cam:WorldToViewportPoint(shown.part.Position)
			if on and not (lib.overMenu and lib.overMenu(sp.X - 6, sp.Y - 6, sp.X + 6, sp.Y + 6)) then
				local col = colorOf("Silent indicator color", rgb(255, 90, 90))
				dot.Position, dot.Color = Vector2.new(sp.X, sp.Y), col
				dotOut.Position = dot.Position
				link.From, link.To, link.Color = Vector2.new(hp.X, hp.Y), dot.Position, col
				dot.Visible, dotOut.Visible, link.Visible = true, true, (Vector2.new(hp.X, hp.Y) - dot.Position).Magnitude > 3
				return
			end
		end
		dot.Visible, dotOut.Visible, link.Visible = false, false, false
	end

	RunService:BindToRenderStep("delta_silent", Enum.RenderPriority.Camera.Value + 6, function()
		local ok, err = pcall(step)
		if not ok then
			stats.errors += 1
			stats.last = "silent draw: " .. tostring(err)
		end
	end)

	env.__delta_silent = { pick = pick, arcClear = arcClear, speed = currentSpeed }

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_silent")
		if Bullet.CreateBullet == wrapper then Bullet.CreateBullet = orig end
		pcall(release)
		if adjustConn then adjustConn:Disconnect() end
		if rateCtrl then pcall(function() rateCtrl.FireRate = rateBase end) end
		for _, d in { fovCircle, dot, dotOut, link } do pcall(function() d:Remove() end) end
	end)
end
