--[[
	Project Delta raid bot (Metro Tunnels PVE, place 119877268660093): loot run, fights, extract.

	Map facts:
	  workspace.Containers[.zone].<Model with Inventory+Properties>: 99 of them; loot spawns
	    when a container is first opened (CanSpawnLoot, SpawnOnce), so a closed container's value is
	    an estimate per type, learnt from what really came out (skeetlib/delta_loot_learn.json).
	  workspace.DroppedItems: loose items (known value) and bodies (Humanoid + Inventory, known).
	  workspace.AiZones.<zone>.<bot>: TunnelBandit / WastelandGuard / RogueWastelander, attr Faction;
	    hostile = not FactionRelations.isAlly(myFaction, theirs) (Wastelanders are our guards).
	  workspace.NoCollision.ExitLocations.Exit (attr ZoneRadius): stand inside to extract.
	  Lab behind the RedCard doors (LabCardReader, KeyDoor=RedCard) - blocked for planning, so
	    anything only reachable through it counts as locked.

	Interactions are the player's: aim at the thing, F (Loot / Take). Items move with QuickMove
	(Z + click) out of the open container. Fights: camera aim on the head with the game's
	ballistics (MuzzleVelocity, 70 st/s^2 drop, target lead), single taps through VIM mouse input,
	stop and hold instead of walking into the enemy.
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local HttpService = game:GetService("HttpService")
	local VIM = game:GetService("VirtualInputManager")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.flags
	local FARM = getgenv().__delta_farm
	local Remotes = ReplicatedStorage:WaitForChild("Remotes")
	local RAID_PLACE = 119877268660093

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end

	---------------------------------------------------------------- menu

	local g = tab:Group("Raid bot", 1, 260)
	g:Enabled({ flag = "Raid enabled", default = false })
	local statusLabel = g:Label("Raid: idle")
	g:Slider("Min loot value", { min = 0, max = 20000, step = 100, default = 1500, format = function(v) return v .. " rub" end, flag = "Raid min value", info = "Containers (estimated), bodies and items worth less are skipped. Single items under it are left in containers." })
	g:Checkbox("Skip locked areas", { default = true, flag = "Raid skip locked", info = "Ignores loot only reachable through the RedCard lab doors." })
	g:Slider("Raid time limit", { min = 3, max = 40, default = 15, suffix = " min", flag = "Raid time" })
	g:Slider("Leave at free slots", { min = 0, max = 20, default = 2, flag = "Raid leave slots", info = "Heads for the exit when this few inventory slots are left." })
	g:Checkbox("Fight hostiles", { default = true, flag = "Raid fight" })
	g:Slider("Engage range", { min = 30, max = 300, step = 10, default = 140, suffix = "st", flag = "Raid range" })
	g:Checkbox("Show route & loot ESP", { default = true, flag = "Raid esp" })
	g:Button("Plan only (no moving)", function() getgenv().__delta_raid_plan() end)
	g:Button("Start raid run", function()
		if getgenv().__delta_raid_task then return lib:Log("Raid is already running") end
		getgenv().__delta_raid_task = task.spawn(function()
			local ok, err = pcall(function() getgenv().__delta_raid_run() end)
			if not ok then getgenv().__delta_raid_status("error: " .. tostring(err)) end
			getgenv().__delta_raid_task = nil
		end)
	end)
	g:Button("Stop raid", function()
		local t = getgenv().__delta_raid_task
		if t then pcall(task.cancel, t) end
		getgenv().__delta_raid_task = nil
		FARM.stopWalking()
		FARM.stopAim()
		pcall(function() VIM:SendMouseButtonEvent(0, 0, 0, false, game, 0) end)
		pcall(function() VIM:SendMouseButtonEvent(0, 0, 1, false, game, 0) end)
		getgenv().__delta_raid_status("stopped")
	end, { danger = true })

	-- every step goes to skeetlib/delta_raid_log.txt too: it survives death and teleports
	local LOG = "skeetlib/delta_raid_log.txt"
	local function logLine(s)
		local c = LocalPlayer.Character
		local hum = c and c:FindFirstChildOfClass("Humanoid")
		local root = c and c:FindFirstChild("HumanoidRootPart")
		local line = string.format("%s hp=%s pos=%s %s\n", os.date("%H:%M:%S"), hum and math.floor(hum.Health) or "-",
			root and string.format("%d,%d,%d", root.Position.X, root.Position.Y, root.Position.Z) or "-", s)
		pcall(function()
			if appendfile then appendfile(LOG, line) else writefile(LOG, (isfile(LOG) and readfile(LOG) or "") .. line) end
		end)
	end
	local function status(s)
		statusLabel.label.Text = "Raid: " .. s
		getgenv().__delta_raid_statusText = s
		logLine(s)
	end
	getgenv().__delta_raid_status = status

	---------------------------------------------------------------- item values / learning

	local ItemsList = ReplicatedStorage:WaitForChild("ItemsList")
	local function price(id)
		local it = ItemsList:FindFirstChild(id)
		local p = it and it:FindFirstChild("ItemProperties")
		return p and tonumber(p:GetAttribute("Price")) or 0, p and p:GetAttribute("ItemType")
	end
	local function itemValue(item)
		local p = price(item.Name)
		return p * (tonumber(item:GetAttribute("Amount")) or 1)
	end

	local LEARN = "skeetlib/delta_loot_learn.json"
	local learn = {}
	pcall(function() learn = HttpService:JSONDecode(readfile(LEARN)) end)
	if type(learn) ~= "table" then learn = {} end
	-- priors (rubles), replaced by the average of what was really inside once seen
	local PRIOR = {
		["KGB Bag"] = 6000, ["Large Military Box"] = 4500, ["Military Crate"] = 3500, ["Grenade Crate"] = 3000,
		["Large ABPOPA Box"] = 3500, ["Small Military Box"] = 2500, ["Med Bag"] = 2000, ["Toolbox"] = 1500,
		["Satchel Bag"] = 1500, ["Sport Bag"] = 1200, ["Large Shipping Crate"] = 1000, ["Small Shipping Crate"] = 700,
		["Modification Station"] = 0,
	}
	local function estimate(kind)
		local l = learn[kind]
		if l and l.n and l.n > 0 then return l.sum / l.n, true end
		return PRIOR[kind] or 1000, false
	end
	local function learnFrom(kind, value)
		local l = learn[kind] or { n = 0, sum = 0 }
		l.n += 1
		l.sum += value
		learn[kind] = l
		pcall(writefile, LEARN, HttpService:JSONEncode(learn))
	end

	---------------------------------------------------------------- our inventory

	local function rsMe() return FARM.rsMe() end
	local function freeSlots()
		local me = rsMe()
		local free = 0
		for _, it in me and me.Inventory:GetChildren() or {} do
			local n = it:FindFirstChild("Inventory")
			if n then
				for _, v in n:GetAttributes() do
					if type(v) == "number" then free += v end
				end
				free -= #n:GetChildren()
			end
		end
		return free
	end
	local function gv() local me = rsMe() return me and me.Status.GameplayVariables end
	local function container() local v = gv() return v and v.CurrentContainer.Value end

	---------------------------------------------------------------- locked areas

	local lockedReady = false
	local function blockLockedDoors()
		if lockedReady then return end
		lockedReady = true
		for _, d in workspace:GetChildren() do
			if d:IsA("Model") and d.Name == "LabCardReader" then
				-- the matching door stands next to each reader: block a slab between them
				local p = d:GetPivot().Position
				for _, door in workspace:GetChildren() do
					if door:IsA("Model") and door.Name == "Door" and (door:GetPivot().Position - p).Magnitude < 8 then
						local main = door:FindFirstChild("Main") or door.PrimaryPart
						if main then FARM.addBlocker({ Position = main.Position, Normal = Vector3.zero }) end
					end
				end
			end
		end
	end

	---------------------------------------------------------------- targets

	local opened = {} -- container -> true (looted or empty)
	local failed = {} -- target inst -> time it failed (skip for a while)
	local reachCache = {} -- inst -> path length or false

	local function partOf(m) return m:IsA("BasePart") and m or m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart", true) end

	local function scanTargets()
		local out = {}
		local minV = flags["Raid min value"] or 1500
		local cont = workspace:FindFirstChild("Containers")
		for _, c in cont and cont:GetDescendants() or {} do
			if c:IsA("Model") and c:FindFirstChild("Inventory") and c:FindFirstChild("Properties") and not opened[c] then
				local kind = c:GetAttribute("DisplayName") or c.Name
				local items = c.Inventory:GetChildren()
				local v, known
				if #items > 0 then
					v = 0
					for _, it in items do v += itemValue(it) end
					known = true
				else
					v, known = estimate(kind)
				end
				if v >= minV and partOf(c) then table.insert(out, { inst = c, kind = kind, value = v, known = known, type = "container" }) end
			end
		end
		local dropped = workspace:FindFirstChild("DroppedItems")
		for _, m in dropped and dropped:GetChildren() or {} do
			if not opened[m] and partOf(m) then
				if m:FindFirstChildOfClass("Humanoid") then
					local inv = m:FindFirstChild("Inventory")
					local v = 0
					for _, it in inv and inv:GetChildren() or {} do v += itemValue(it) end
					if v >= minV then table.insert(out, { inst = m, kind = "Body", value = v, known = true, type = "body" }) end
				else
					local v = price(m.Name)
					if v >= minV then table.insert(out, { inst = m, kind = m:GetAttribute("DisplayName") or m.Name, value = v, known = true, type = "item" }) end
				end
			end
		end
		return out
	end

	-- planning: plain navmesh path (fast); walking still uses FARM.safePath (wall fixes)
	local PFS = game:GetService("PathfindingService")
	-- navmesh path whose segments are checked for walls (navmesh paths run through some
	-- meshes, e.g. onto roofs). `exact` also lets the slow wall-fixing planner find a detour.
	local function pathLen(from, to, exact)
		local wps = FARM.computePath(from, to)
		-- exact: the walking planner (fixes paths that run through meshes, refuses roofs)
		-- exact: no wall on the first 60 studs nor on the last stretch (where roofs and
		-- other "walkable for the navmesh only" spots show up); fast, no path fixing
		if exact and wps then
			local rev = {}
			for i = #wps, 1, -1 do table.insert(rev, wps[i]) end
			if FARM.pathObstacle(wps) or FARM.pathObstacle(rev) then wps = nil end
		end
		if not wps then return nil end
		if not wps then return nil end
		local len = 0
		for i = 2, #wps do len += (wps[i].Position - wps[i - 1].Position).Magnitude end
		return len
	end

	-- where to stand for a target: the floor under it (things lie on shelves and crates),
	-- else one of 8 spots around it at arm's length; cached with the path length
	local approachCache = {}
	local floorParams = RaycastParams.new()
	floorParams.FilterType = Enum.RaycastFilterType.Exclude
	local function floorAt(p, ignore)
		floorParams.FilterDescendantsInstances = { ignore, LocalPlayer.Character, workspace.CurrentCamera, workspace:FindFirstChild("NoCollision"), workspace:FindFirstChild("RenderCulling") }
		local hit = workspace:Raycast(p + Vector3.new(0, 1, 0), Vector3.new(0, -25, 0), floorParams)
		return hit and hit.Position + Vector3.new(0, 3, 0)
	end
	local scanDistance = 12
	pcall(function()
		scanDistance = require(ReplicatedStorage.Modules.UniversalTables).UniversalTable.GameSettings.InteractionScanDistance or 12
	end)
	local sightParams = RaycastParams.new()
	sightParams.FilterType = Enum.RaycastFilterType.Exclude
	-- from a standing spot, can the F ray (eye -> thing, within the scan distance) reach it?
	local function canUseFrom(q, inst, part)
		local eye = q + Vector3.new(0, 1.6, 0)
		local d = part.Position - eye
		if d.Magnitude > scanDistance - 1 then return false end
		sightParams.FilterDescendantsInstances = { LocalPlayer.Character, workspace.CurrentCamera, workspace:FindFirstChild("NoCollision"), workspace:FindFirstChild("RenderCulling") }
		local hit = workspace:Raycast(eye, d * 1.05, sightParams)
		return hit ~= nil and (hit.Instance:IsDescendantOf(inst) or (hit.Position - part.Position).Magnitude < 0.6)
	end
	local function approach(t, from)
		local c = approachCache[t.inst]
		if c ~= nil then return c.p, c.len end
		local part = partOf(t.inst)
		local tries = {}
		local f = floorAt(part.Position, t.inst)
		if f then table.insert(tries, f) end
		for _, r in { 2.5, 4.5, 7 } do
			for k = 0, 7 do
				local a = k / 8 * math.pi * 2
				local q = floorAt(part.Position + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r), t.inst)
				if q then table.insert(tries, q) end
			end
		end
		-- ground level first: tops of props are often "walkable" for the navmesh only
		table.sort(tries, function(a, b) return a.Y < b.Y end)
		local checked = 0
		for _, q in tries do
			-- only spots the thing can be used from with F (path checks for the first 6)
			if checked < 6 and canUseFrom(q, t.inst, part) then
				checked += 1
				local len = pathLen(from, q)
				if len then
					approachCache[t.inst] = { p = q, len = len }
					return q, len
				end
			end
		end
		return nil -- not cached: may work from somewhere else
	end

	-- can we get from a spot back to an exit? (one-way drops would trap the bot)
	local returnCache = {}
	local function canReturn(t)
		local r = returnCache[t.inst]
		if r ~= nil then return r end
		local c = approachCache[t.inst]
		r = false
		if c then
			local f = workspace:FindFirstChild("NoCollision") and workspace.NoCollision:FindFirstChild("ExitLocations")
			-- the nearest exit as the crow flies is enough to know we are not in a pit
			local best, bd
			for _, e in f and f:GetChildren() or {} do
				if e:IsA("BasePart") then
					local d = (e.Position - c.p).Magnitude
					if not bd or d < bd then best, bd = e, d end
				end
			end
			r = best ~= nil and pathLen(c.p, best.Position) ~= nil
		end
		returnCache[t.inst] = r
		return r
	end

	-- reachable from here and back to an exit? (lab doors are blocked when "skip locked").
	-- Only successes are cached; a failure is retried from the next position.
	local function reachable(t, from)
		local r = reachCache[t.inst]
		if r then return r end
		local _, len = approach(t, from)
		if len and canReturn(t) then
			reachCache[t.inst] = len
			return len
		end
		reachCache[t.inst] = false
		return false
	end

	-- next target: best value per (walk + handling) time, by straight-line estimate first,
	-- then a real path for the top few
	local function pickNext(root)
		local list = scanTargets()
		local now = os.clock()
		for _, t in list do
			local d = (partOf(t.inst).Position - root.Position).Magnitude
			t.score = t.value / (d * 1.35 + 40)
		end
		table.sort(list, function(a, b) return a.score > b.score end)
		for i = 1, math.min(6, #list) do
			local t = list[i]
			if not (failed[t.inst] and now - failed[t.inst] < 120) then
				-- fresh path from where we stand (cached lengths are from elsewhere)
				local spot = reachable(t, root.Position) and approach(t, root.Position)
				local len = spot and pathLen(root.Position, spot)
				if len then
					t.score = t.value / (len + 40)
					t.len, t.spot = len, spot
				else
					t.score = -1
				end
			else
				t.score = -1
			end
		end
		for i = 7, #list do list[i].score = -1 end
		table.sort(list, function(a, b) return a.score > b.score end)
		-- the winner must survive the exact (walking) planner, else the next one
		for _, t in list do
			if t.score <= 0 then break end
			if pathLen(root.Position, t.spot, true) then return t, list end
			failed[t.inst] = now
		end
		return nil, list
	end

	---------------------------------------------------------------- combat

	local fr
	pcall(function() fr = require(ReplicatedStorage.Modules.FactionRelations) end)
	local function hostile(bot)
		local mine = LocalPlayer.Character and LocalPlayer.Character:GetAttribute("Faction") or "Wastelanders"
		local theirs = bot:GetAttribute("Faction")
		if not theirs then return false end
		if fr then
			local ok, ally = pcall(fr.isAlly, mine, theirs)
			if ok then return not ally end
		end
		return theirs ~= mine
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	pcall(function() rayParams.CollisionGroup = "WeaponRay" end)
	local function canSee(from, part, bot)
		rayParams.FilterDescendantsInstances = { LocalPlayer.Character, workspace.CurrentCamera, bot, workspace:FindFirstChild("NoCollision"), workspace:FindFirstChild("RenderCulling") }
		return workspace:Raycast(from, part.Position - from, rayParams) == nil
	end

	local function bots()
		local out = {}
		local zones = workspace:FindFirstChild("AiZones")
		for _, z in zones and zones:GetChildren() or {} do
			for _, m in z:GetChildren() do
				local h = m:IsA("Model") and m:FindFirstChildOfClass("Humanoid")
				if h and h.Health > 0 and m:FindFirstChild("Head") and hostile(m) then table.insert(out, m) end
			end
		end
		return out
	end

	-- hostile bots that can be shot right now, nearest first
	-- effective range of what we carry, from the round's speed (slow pistol rounds spread past
	-- the size of a head quickly); the menu's engage range caps it
	local effRange = 50
	local function threats(eye)
		local out = {}
		local cap = flags["Raid range"] or 140
		local range = math.min(cap, effRange)
		for _, m in bots() do
			local head = m.Head
			local d = (head.Position - eye).Magnitude
			local st = tostring(m:GetAttribute("State") or "")
			local onUs = st ~= "Idle" and st ~= "Patrol" and st ~= "GotBored" and st ~= ""
			-- unaware ones only inside the sure range; ones already after us a bit further
			local limit = onUs and math.min(cap, range * 1.4) or range
			if d <= limit and canSee(eye, head, m) then table.insert(out, { bot = m, dist = d }) end
		end
		table.sort(out, function(a, b) return a.dist < b.dist end)
		return out
	end
	-- hostile bots that are after us but out of sight (don't walk into them)
	local function alerted(eye)
		for _, m in bots() do
			local st = tostring(m:GetAttribute("State") or "")
			local d = (m.Head.Position - eye).Magnitude
			if d < 120 and st ~= "Idle" and st ~= "Patrol" and st ~= "GotBored" then return m end
		end
		return nil
	end

	local AmmoTypes = ReplicatedStorage:WaitForChild("AmmoTypes")
	local Ranged = ReplicatedStorage:WaitForChild("RangedWeapons")
	local function weaponSpeed()
		local v = gv()
		local tool = v and v.EquippedTool.Value
		if not tool or not Ranged:FindFirstChild(tool.Name) then return nil end
		local ammo = Ranged[tool.Name]:GetAttribute("DefaultAmmo")
		local me = rsMe()
		local invItem = me and me.Inventory:FindFirstChild(tool.Name)
		if invItem then
			for _, d in invItem:GetDescendants() do
				if AmmoTypes:FindFirstChild(d.Name) then ammo = d.Name break end
			end
		end
		local a = ammo and AmmoTypes:FindFirstChild(ammo)
		local v = a and tonumber(a:GetAttribute("MuzzleVelocity")) or 1300
		effRange = v < 1500 and 50 or v < 2400 and 100 or 160
		return v
	end
	local function equipGun()
		if weaponSpeed() then return true end
		local me = rsMe()
		local slots = {}
		for _, it in me.Inventory:GetChildren() do slots[tostring(it:GetAttribute("Slot"))] = it end
		local key = slots.ItemBack1 and Enum.KeyCode.One or slots.ItemBack2 and Enum.KeyCode.Two or slots.ItemHip1 and Enum.KeyCode.Three
		if not key then return false end
		FARM.tap(key)
		local t0 = os.clock()
		while os.clock() - t0 < 2 and not weaponSpeed() do task.wait(0.05) end
		task.wait(0.6) -- equip animation
		return weaponSpeed() ~= nil
	end

	-- rounds in the gun in hand (its Magazine attachment's LoadedAmmo), nil if unknown
	local function loaded()
		local v = gv()
		local tool = v and v.EquippedTool.Value
		local me = rsMe()
		local item = tool and me and me.Inventory:FindFirstChild(tool.Name)
		local att = item and item:FindFirstChild("Attachments")
		if not att then return nil end
		for _, m in att:GetChildren() do
			local la = m:GetAttribute("LoadedAmmo")
			if la then return la end
		end
		return 0 -- no magazine in it
	end
	local function reload()
		local n = loaded()
		if n == nil or n > 0 then return false end
		status("reloading")
		FARM.tap(Enum.KeyCode.R)
		local t0 = os.clock()
		while os.clock() - t0 < 3.5 and (loaded() or 0) == 0 do task.wait(0.1) end
		task.wait(0.3)
		return true
	end
	-- top up between fights when the magazine is below half (no enemy in sight)
	local maintainAmmo
	local function topUp()
		if maintainAmmo and #threats(workspace.CurrentCamera.CFrame.Position) == 0 then maintainAmmo() end
	end

	-- Inventory drags (Remotes.InventoryMove(fromSlot, toSlot, fromFolder, toFolder)):
	--   rounds onto a magazine = load it (ammo SlotType == magazine AmmoType, up to MaxLoadedAmmo)
	--   magazine onto a gun's "Magazine" slot (its Attachments folder) = put it in
	local function props(item)
		local it = ItemsList:FindFirstChild(item.Name)
		return it and it:FindFirstChild("ItemProperties")
	end
	local function pocketItems()
		local out = {}
		local me = rsMe()
		for _, it in me and me.Inventory:GetChildren() or {} do
			local n = it:FindFirstChild("Inventory")
			if n then for _, x in n:GetChildren() do table.insert(out, x) end end
		end
		return out
	end
	local function drag(item, toSlot, toFolder)
		pcall(function() Remotes.InventoryMove:FireServer(item:GetAttribute("Slot"), toSlot, item.Parent, toFolder, nil) end)
		task.wait(0.35 + math.random() * 0.2)
	end
	-- fill every magazine we carry from the loose rounds we carry
	local function refillMags()
		local moved = 0
		for _, mag in pocketItems() do
			local mp = props(mag)
			local ammoType = mp and mp:GetAttribute("AmmoType")
			local max = mp and mp:GetAttribute("MaxLoadedAmmo")
			if ammoType and max and (mag:GetAttribute("LoadedAmmo") or 0) < max then
				for _, rounds in pocketItems() do
					if (mag:GetAttribute("LoadedAmmo") or 0) >= max then break end
					local rp = props(rounds)
					if rp and rp:GetAttribute("SlotType") == ammoType and rounds.Parent then
						status("loading " .. mag.Name)
						drag(rounds, mag:GetAttribute("Slot"), mag.Parent)
						moved += 1
					end
				end
			end
		end
		return moved
	end
	-- a gun that is not in hand: put the fullest fitting magazine into it
	local function loadGun(gun)
		local att = gun:FindFirstChild("Attachments")
		local gp = props(gun)
		local compat = gp and gp:FindFirstChild("CompatibleMagazines")
		if not att or not compat then return false end
		for _, m in att:GetChildren() do
			if (m:GetAttribute("LoadedAmmo") or 0) > 0 then return false end -- already loaded
		end
		local best
		for _, mag in pocketItems() do
			if compat:FindFirstChild(mag.Name) and (mag:GetAttribute("LoadedAmmo") or 0) > 0 then
				if not best or mag:GetAttribute("LoadedAmmo") > best:GetAttribute("LoadedAmmo") then best = mag end
			end
		end
		if not best then return false end
		status("putting a magazine into " .. gun.Name)
		drag(best, "Magazine", att)
		return true
	end
	-- keep every gun we carry loaded and our magazines full (only when nobody is shooting)
	function maintainAmmo()
		local me = rsMe()
		if not me then return end
		refillMags()
		local held = gv() and gv().EquippedTool.Value
		for _, it in me.Inventory:GetChildren() do
			local slot = tostring(it:GetAttribute("Slot") or "")
			if (slot == "ItemBack1" or slot == "ItemBack2" or slot == "ItemHip1") and Ranged:FindFirstChild(it.Name) then
				if held and held.Name == it.Name then
					if (loaded() or 0) <= 2 then
						FARM.tap(Enum.KeyCode.R)
						task.wait(2.5)
					end
				else
					loadGun(it)
				end
			end
		end
	end
	getgenv().__delta_raid_ammo = function() return maintainAmmo() end

	local function solve(origin, point, vel, speed)
		local t = (point - origin).Magnitude / speed
		local aimAt = point
		for _ = 1, 3 do
			local future = point + vel * t
			t = (future - origin).Magnitude / speed
			aimAt = future + Vector3.new(0, 0.5 * 70 * t * t, 0)
		end
		return aimAt
	end

	local function mouse(button, down)
		local vp = workspace.CurrentCamera.ViewportSize
		pcall(function() VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, button, down, game, 0) end)
	end

	local combatStats = { shots = 0, kills = 0 }
	do
		local lastHp
		local hpConn
		hpConn = RunService.Heartbeat:Connect(function()
			if not getgenv().__delta_raid_task then lastHp = nil return end
			local c = LocalPlayer.Character
			local hum = c and c:FindFirstChildOfClass("Humanoid")
			if not hum then return end
			if lastHp and hum.Health < lastHp - 0.5 then
				local near = {}
				local root = c:FindFirstChild("HumanoidRootPart")
				for _, z in (workspace:FindFirstChild("AiZones") and workspace.AiZones:GetChildren() or {}) do
					for _, m in z:GetChildren() do
						local r = m:FindFirstChild("HumanoidRootPart")
						if r and root and (r.Position - root.Position).Magnitude < 200 and m:FindFirstChildOfClass("Humanoid") and m:FindFirstChildOfClass("Humanoid").Health > 0 then
							table.insert(near, string.format("%s %.0fst %s", m.Name, (r.Position - root.Position).Magnitude, tostring(m:GetAttribute("State"))))
						end
					end
				end
				logLine(string.format("HIT -%.0f (bots near: %s)", lastHp - hum.Health, table.concat(near, "; ")))
			end
			lastHp = hum.Health
		end)
		win:OnDestroy(function() hpConn:Disconnect() end)
	end
	getgenv().__delta_raid_combat = combatStats

	-- fight until nothing hostile is visible; true when something was engaged
	local function fight()
		if not flags["Raid fight"] then return false end
		local _, hum, root = FARM.char()
		if not root then return false end
		local cam = workspace.CurrentCamera
		local list = threats(cam.CFrame.Position)
		if #list == 0 then return false end
		FARM.stopWalking()
		status("fight: " .. list[1].bot.Name .. string.format(" at %.0f st", list[1].dist))
		if not equipGun() then
			status("no gun to fight with")
			return false
		end
		mouse(1, true) -- aim down sights
		FARM.setAimSpeed(16)
		local lastShot, holdUntil = 0, os.clock() + 25
		while os.clock() < holdUntil do
			local c, h2, r2 = FARM.char()
			if not c then break end
			local eye = cam.CFrame.Position
			list = threats(eye)
			if #list == 0 then break end
			local bot = list[1].bot
			local head = bot.Head
			local root2 = bot:FindFirstChild("HumanoidRootPart")
			local aimAt = solve(eye, head.Position, root2 and root2.AssemblyLinearVelocity or Vector3.zero, weaponSpeed() or 1300)
			FARM.setAim(aimAt)
			task.wait(0.03)
			-- fire once the crosshair sits on the head (angle under ~40% of the head's size)
			local dir = (aimAt - eye).Unit
			local ang = math.acos(math.clamp(cam.CFrame.LookVector:Dot(dir), -1, 1))
			local tol = math.atan((head.Size.Y * 0.4) / math.max((aimAt - eye).Magnitude, 1))
			if loaded() == 0 then
				mouse(1, false)
				reload()
				mouse(1, true)
			elseif ang < tol and os.clock() - lastShot > 0.22 + math.random() * 0.08 then
				mouse(0, true)
				task.wait(0.04)
				mouse(0, false)
				lastShot = os.clock()
				combatStats.shots += 1
			end
			local bh = bot:FindFirstChildOfClass("Humanoid")
			if not bh or bh.Health <= 0 then
				combatStats.kills += 1
				task.wait(0.3)
			end
		end
		mouse(1, false)
		FARM.stopAim()
		FARM.setAimSpeed(7)
		topUp()
		return true
	end
	getgenv().__delta_raid_fight = fight

	---------------------------------------------------------------- looting

	local function interact(inst, isDone)
		local part = partOf(inst)
		if not part then return false end
		-- aim at the thing and press F like a player
		FARM.lookAt(part.Position, 1.6)
		local m = FARM.aimedModel()
		local hitOk = m and (m == inst or m:IsDescendantOf(inst) or inst:IsDescendantOf(m))
		if not hitOk then
			FARM.stopAim()
			return false, "not in sight"
		end
		FARM.tap(Enum.KeyCode.F)
		local t0 = os.clock()
		while os.clock() - t0 < 2 do
			if isDone() then FARM.stopAim() return true end
			task.wait(0.05)
		end
		FARM.stopAim()
		return isDone()
	end

	local function takeFrom(c)
		-- wait for the loot to appear (it spawns on first open)
		local inv = c:FindFirstChild("Inventory")
		local t0 = os.clock()
		while inv and #inv:GetChildren() == 0 and os.clock() - t0 < 1.5 do task.wait(0.1) end
		local items = inv and inv:GetChildren() or {}
		local total = 0
		for _, it in items do total += itemValue(it) end
		local minItem = math.max(1, (flags["Raid min value"] or 1500) * 0.15)
		table.sort(items, function(a, b) return itemValue(a) > itemValue(b) end)
		local took = 0
		for _, it in items do
			if freeSlots() <= 0 then break end
			if it.Parent and itemValue(it) >= minItem then
				pcall(function() Remotes.QuickMove:FireServer(it:GetAttribute("Slot"), it.Parent) end)
				took += 1
				task.wait(0.35 + math.random() * 0.2)
			end
		end
		return total, took
	end

	local function lootTarget(t)
		local inst = t.inst
		local part = partOf(inst)
		local root = select(3, FARM.char())
		if not part or not root then return false end
		-- walk close (fights interrupt the walk)
		status(string.format("to %s (~%d rub)", t.kind, math.floor(t.value)))
		local goal = approach(t, root.Position) or part.Position
		local walkOk = false
		local deadline = os.clock() + 90
		while os.clock() < deadline do
			local done = false
			task.spawn(function()
				walkOk = FARM.walkTo(goal, 2.5, math.max(5, deadline - os.clock()))
				done = true
			end)
			while not done do
				local cam = workspace.CurrentCamera
				if flags["Raid fight"] and #threats(cam.CFrame.Position) > 0 then
					FARM.stopWalking()
					while not done do task.wait() end
					fight()
					break
				end
				task.wait(0.1)
			end
			if walkOk then break end
			if done and not walkOk and #threats(workspace.CurrentCamera.CFrame.Position) == 0 then break end
		end
		if not walkOk then
			getgenv().__delta_raid_why = "walk failed"
			failed[inst] = os.clock()
			approachCache[inst] = nil -- try another spot next time
			reachCache[inst] = nil
			return false
		end
		if t.type == "item" then
			local ok, why = interact(inst, function() return inst.Parent == nil end)
			getgenv().__delta_raid_why = ok and "taken" or ("take failed: " .. tostring(why))
			opened[inst] = true
			return ok
		end
		local ok, why = interact(inst, function() return container() == inst end)
		getgenv().__delta_raid_why = ok and "opened" or ("open failed: " .. tostring(why))
		if not ok then
			failed[inst] = os.clock()
			return false
		end
		local total, took = takeFrom(inst)
		if t.type == "container" then learnFrom(t.kind, total) end
		opened[inst] = true
		FARM.closeUI()
		status(string.format("%s: %d rub inside, took %d", t.kind, total, took))
		return true
	end

	---------------------------------------------------------------- extract

	local function exits()
		local out = {}
		local f = workspace:FindFirstChild("NoCollision") and workspace.NoCollision:FindFirstChild("ExitLocations")
		for _, e in f and f:GetChildren() or {} do
			if e:IsA("BasePart") then table.insert(out, e) end
		end
		return out
	end
	local function extract()
		local root = select(3, FARM.char())
		if not root then return false end
		-- walk to the floor under the zone's centre (the part floats above it)
		local best, bestLen, bestGoal
		for _, e in exits() do
			local goal = floorAt(e.Position, e) or e.Position
			local len = pathLen(root.Position, goal)
			if len and (not bestLen or len < bestLen) then best, bestLen, bestGoal = e, len, goal end
		end
		if not best then
			status("no reachable exit")
			return false
		end
		status(string.format("to the exit (%.0f st)", bestLen))
		local place = game.PlaceId
		local radius = (best:GetAttribute("ZoneRadius") or 20) * 0.5
		for _ = 1, 4 do
			local done, ok = false, false
			task.spawn(function()
				ok = FARM.walkTo(bestGoal, radius, 180)
				done = true
			end)
			while not done do
				if flags["Raid fight"] and #threats(workspace.CurrentCamera.CFrame.Position) > 0 then
					FARM.stopWalking()
					while not done do task.wait() end
					fight()
					break
				end
				task.wait(0.1)
			end
			if ok then break end
		end
		status("extracting...")
		local t0 = os.clock()
		while os.clock() - t0 < 90 and game.PlaceId == place do
			-- keep defending while the timer runs
			fight()
			task.wait(0.3)
		end
		return true
	end

	---------------------------------------------------------------- run

	local plan = {}
	getgenv().__delta_raid_plan = function()
		if game.PlaceId ~= RAID_PLACE then return lib:Log("Not in Metro PVE") end
		if flags["Raid skip locked"] then blockLockedDoors() end
		local root = select(3, FARM.char())
		if not root then return end
		task.spawn(function()
			status("planning...")
			-- simulate the greedy order without moving
			table.clear(plan)
			local pos = root.Position
			local simOpened = {}
			local list = scanTargets()
			for _ = 1, 10 do
				local best, bestScore
				for _, t in list do
					if not simOpened[t.inst] then
						local d = (partOf(t.inst).Position - pos).Magnitude
						local s = t.value / (d * 1.35 + 40)
						if not bestScore or s > bestScore then best, bestScore = t, s end
					end
				end
				if not best then break end
				simOpened[best.inst] = true
				local len = reachable(best, root.Position)
				if len then
					table.insert(plan, best)
					pos = partOf(best.inst).Position
				end
			end
			local sum = 0
			for _, t in plan do sum += t.value end
			-- for checking: every candidate with its path length (false = no path / locked)
			local dbg = {}
			for _, t in list do
				local p = partOf(t.inst).Position
				table.insert(dbg, string.format("%s %s%d @%d,%d,%d path=%s", t.kind, t.known and "" or "~", math.floor(t.value), p.X, p.Y, p.Z, tostring(reachCache[t.inst] and math.floor(reachCache[t.inst]) or reachCache[t.inst])))
			end
			getgenv().__delta_raid_dbg = dbg
			local order = {}
			for i, t in plan do table.insert(order, i .. ". " .. t.kind .. " " .. math.floor(t.value)) end
			getgenv().__delta_raid_order = order
			status(string.format("plan: %d stops, ~%d rub", #plan, math.floor(sum)))
		end)
	end

	-- testing: walk to the best target and loot just that one
	getgenv().__delta_raid_one = function()
		if flags["Raid skip locked"] then blockLockedDoors() end
		local root = select(3, FARM.char())
		local t = root and pickNext(root)
		if not t then return "no target" end
		local ok = lootTarget(t)
		return string.format("%s %s ok=%s", t.kind, tostring(math.floor(t.value)), tostring(ok))
	end

	getgenv().__delta_raid_run = function()
		if game.PlaceId ~= RAID_PLACE then return status("not in Metro PVE") end
		if flags["Raid skip locked"] then blockLockedDoors() end
		local started = os.clock()
		local limit = (flags["Raid time"] or 15) * 60
		maintainAmmo()
		equipGun()
		while os.clock() - started < limit do
			local c, hum, root = FARM.char()
			if not c then
				status("dead")
				return
			end
			fight()
			if freeSlots() <= (flags["Raid leave slots"] or 2) then
				status("inventory full")
				break
			end
			local t = pickNext(root)
			if not t then
				status("nothing worth it left")
				break
			end
			lootTarget(t)
			topUp()
		end
		extract()
	end

	---------------------------------------------------------------- ESP: plan / targets

	local FONT = Drawing.Fonts and Drawing.Fonts.Plex or 2
	local texts, used, prev = {}, 0, 0
	local function label(pos, str, col)
		used += 1
		local d = texts[used]
		if not d then
			d = Drawing.new("Text")
			d.Center, d.Outline, d.Font, d.Size = true, true, FONT, 13
			texts[used] = d
		end
		if d.Text ~= str then d.Text = str end
		d.Position, d.Color, d.Visible = pos, col, true
	end
	local lastScan, targetsCache = 0, {}
	RunService:BindToRenderStep("delta_raid_esp", Enum.RenderPriority.Camera.Value + 6, function()
		used = 0
		if flags["Raid esp"] and game.PlaceId == RAID_PLACE then
			local now = os.clock()
			if now - lastScan > 1 then
				lastScan = now
				targetsCache = scanTargets()
			end
			local cam = workspace.CurrentCamera
			local order = {}
			for i, t in plan do order[t.inst] = i end
			for _, t in targetsCache do
				local part = t.inst.Parent and partOf(t.inst)
				if part then
					local sp, vis = cam:WorldToViewportPoint(part.Position)
					if vis and not (lib.overMenu and lib.overMenu(sp.X - 60, sp.Y - 10, sp.X + 60, sp.Y + 10)) then
						local n = order[t.inst]
						local locked = reachCache[t.inst] == false
						local str = (n and ("#" .. n .. " ") or "") .. t.kind .. string.format(" %s%d", t.known and "" or "~", math.floor(t.value))
						if locked then str ..= " (locked)" end
						label(Vector2.new(sp.X, sp.Y), str, locked and rgb(150, 150, 150) or n and lib.accent or rgb(255, 215, 120))
					end
				end
			end
		end
		for i = used + 1, prev do texts[i].Visible = false end
		prev = used
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_raid_esp")
		local t = getgenv().__delta_raid_task
		if t then pcall(task.cancel, t) end
		getgenv().__delta_raid_task = nil
		for _, d in texts do pcall(function() d:Remove() end) end
	end)
end
