--[[
	Project Delta farm bot. Stage 1: lobby (place 7336302630) -> walk to the Vault Manager,
	open the vault, move the loot in.

	Everything goes through what a player does:
	  walking   PathfindingService path + Humanoid:MoveTo (the map has PathfindingModifier
	            "DoorPass" parts for it), jumps where the path says so, re-plans when stuck.
	  vault     the dialogue option "I want to access my storage" is the Loot action:
	            Remotes.Loot:InvokeServer(VaultManager, hitPosition) - the same call, from
	            in front of the NPC, as close as the F interaction would be.
	  deposit   Z + click = Remotes.QuickMove:FireServer(item.Slot, item.Parent) while the vault
	            is the CurrentContainer; one item per ~0.4 s, like holding Z through the list.
	Loot = everything inside clothing / backpack pockets (nested Inventory folders). Equipment,
	weapons in hands/back and worn clothing stay unless asked.
	Raid stages (Metro PvE) come next.
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local PathfindingService = game:GetService("PathfindingService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = Players.LocalPlayer
	-- raw values: the farm runs from buttons too, while the groups' Enabled switches are off
	local flags = lib.flags

	local LOBBY = 7336302630
	local Remotes = ReplicatedStorage:WaitForChild("Remotes")

	---------------------------------------------------------------- menu

	local FARM = {}
	local g = tab:Group("Farm bot", 1, 240)
	g:Enabled({ flag = "Farm enabled", default = false })
	local statusLabel = g:Label("Status: idle")
	g:Checkbox("Deposit in lobby", { default = true, flag = "Farm deposit" })
	g:Checkbox("Deposit weapons on back/hip", { default = false, flag = "Farm deposit weapons", info = "Off: only what is inside pockets and bags goes to the vault." })
	g:Slider("Move delay", { min = 0.25, max = 1.5, step = 0.05, default = 0.45, suffix = "s", flag = "Farm move delay", info = "Time between two items, like holding Z through the list." })
	g:Slider("Walk timeout", { min = 30, max = 300, step = 10, default = 120, suffix = "s", flag = "Farm walk timeout" })
	g:Checkbox("Draw path", { default = true, flag = "Farm draw path" })
	g:MultiDropdown("Keep for the raid", { "Ammo", "Magazine", "Medical", "Grenade", "Food" }, {
		default = { "Ammo", "Magazine" },
		flag = "Farm keep types",
		info = "Never sold or put in the vault. Weapons on your back/hip stay anyway.",
	})
	g:Checkbox("Protect starting gear", {
		default = true,
		flag = "Farm protect",
		info = "Whatever you had (weapons, ammo, armour, food...) when the gear was remembered is never sold or put in the vault. Remembered automatically on the first farm run.",
	})
	local protectLabel = g:Label("Protected: nothing remembered")
	g:Button("Remember my gear now", function() FARM.rememberGear(true) end)
	g:Checkbox("Eat & drink", {
		default = true,
		flag = "Farm eat",
		info = "Lobby: buys at the food/water machines. Raid: eats and drinks what it carries (cheapest first).",
	})
	g:Slider("Eat/drink below", { min = 10, max = 90, default = 50, suffix = "%", flag = "Farm eat at" })
	g:Checkbox("Go to the raid after the vault", { default = true, flag = "Farm go raid" })
	g:Dropdown("Raid", { "Metro Tunnels CO-OP", "Metro Tunnels PVP", "Estonian Border", "City-13" }, { default = "Metro Tunnels CO-OP", flag = "Farm raid map" })
	g:Button("Go to vault & deposit now", function()
		if getgenv().__delta_farm_task then return lib:Log("Farm is already busy") end
		getgenv().__delta_farm_task = task.spawn(function()
			local ok, err = pcall(function() FARM.lobbyRun() end)
			if not ok then FARM.status("error: " .. tostring(err)) end
			getgenv().__delta_farm_task = nil
		end)
	end)
	g:Button("Go to the raid now", function()
		if getgenv().__delta_farm_task then return lib:Log("Farm is already busy") end
		getgenv().__delta_farm_task = task.spawn(function()
			local ok, err = pcall(function() FARM.goRaid() end)
			if not ok then FARM.status("error: " .. tostring(err)) end
			getgenv().__delta_farm_task = nil
		end)
	end)
	g:Button("Stop", function()
		local t = getgenv().__delta_farm_task
		if t then pcall(task.cancel, t) end
		getgenv().__delta_farm_task = nil
		FARM.stopWalking()
		FARM.status("stopped")
	end, { danger = true })

	local function status(s)
		statusLabel.label.Text = "Status: " .. s
		getgenv().__delta_farm_status = s
	end
	FARM.status = status

	---------------------------------------------------------------- helpers

	local function char()
		local c = LocalPlayer.Character
		local hum = c and c:FindFirstChildOfClass("Humanoid")
		local root = c and c:FindFirstChild("HumanoidRootPart")
		if hum and root and hum.Health > 0 then return c, hum, root end
		return nil
	end
	local function rsMe()
		local rsp = ReplicatedStorage:FindFirstChild("Players")
		return rsp and rsp:FindFirstChild(LocalPlayer.Name)
	end
	local function container()
		local me = rsMe()
		local cc = me and me.Status.GameplayVariables:FindFirstChild("CurrentContainer")
		return cc and cc.Value
	end

	---------------------------------------------------------------- walking

	local groundCheck
	local pathPoints = {} -- for drawing
	local pathFrom = 1 -- waypoint we are walking towards
	local walking = false
	-- movement goes through Humanoid:Move every frame right after the game's own controls,
	-- exactly like holding WASD (MoveTo stalled for good in some spots of the metro while
	-- Move kept working); driveTarget is the point to head for, nil = stand
	local driveTarget
	RunService:BindToRenderStep("delta_farm_drive", Enum.RenderPriority.Character.Value + 1, function()
		if not driveTarget then return end
		local _, hum, root = char()
		if not (hum and root) then return end
		local d = (driveTarget - root.Position) * Vector3.new(1, 0, 1)
		hum:Move(d.Magnitude > 0.4 and d.Unit or Vector3.zero, false)
	end)
	local function driveTo(p)
		driveTarget = p
	end
	local function driveStop()
		if driveTarget then
			driveTarget = nil
			local _, hum = char()
			if hum then hum:Move(Vector3.zero, false) end
		end
	end
	function FARM.stopWalking()
		walking = false
		table.clear(pathPoints)
		driveStop()
	end

	-- walks to goal; true when within `reach` studs
	local wallParams = RaycastParams.new()
	wallParams.FilterType = Enum.RaycastFilterType.Exclude
	function groundCheck()
		local list = { workspace.CurrentCamera, workspace:FindFirstChild("NoCollision"), workspace:FindFirstChild("RenderCulling") }
		for _, pl in Players:GetPlayers() do
			if pl.Character then table.insert(list, pl.Character) end
		end
		wallParams.FilterDescendantsInstances = list
		return wallParams
	end

	local blockFolder = Instance.new("Folder")
	blockFolder.Name = game:GetService("HttpService"):GenerateGUID(false)
	blockFolder.Parent = workspace
	local blocked = {} -- part -> blocker
	local PATH_ARGS = {
		AgentRadius = 1.2, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 4,
		Costs = { DoorPass = 1, BotBlock = math.huge },
	}
	-- a small no-go box where the wall was hit (whole-building meshes would block everything)
	-- lifetime: walls found on a path stay for the session, spots we got stuck at for 90 s.
	local function addBlocker(hit, lifetime, forceSolid)
		local p = hit.Position
		local key = math.floor(p.X / 2) .. "," .. math.floor(p.Y / 4) .. "," .. math.floor(p.Z / 2)
		if blocked[key] then return false end
		-- a solid mark next to us fences us in (the navmesh carves a hole around it): those are
		-- only ever soft, and solid ones expire too, a wrong one must not last the whole raid
		local _, _, me = char()
		if lifetime == nil and not forceSolid and me and (me.Position - p).Magnitude < 6 then lifetime = 45 end
		local solidTtl = lifetime == nil and 150 or nil
		local b = Instance.new("Part")
		-- wall marks sit inside the real wall: solid, so the navmesh surely carves them out.
		-- stuck marks sit next to us: never solid (they used to fence the bot in)
		-- the navmesh only carves solid parts: stuck marks are solid too (short-lived, kept
		-- clear of us), soft ones only ever steered nothing and sent us into the same wall again
		b.Anchored, b.CanCollide, b.CanQuery, b.CanTouch, b.CastShadow = true, lifetime == nil or forceSolid == true, false, false, false
		b.Transparency = 1
		b.Size = Vector3.new(4, 7, 4)
		b.CFrame = CFrame.new(p - hit.Normal * 1)
		local mod = Instance.new("PathfindingModifier")
		mod.Label = "BotBlock"
		mod.Parent = b
		b.Parent = blockFolder
		blocked[key] = b
		if lifetime or solidTtl then
			task.delay(lifetime or solidTtl, function()
				if blocked[key] == b then blocked[key] = nil end
				b:Destroy()
			end)
		end
		return true
	end
	-- way out when no path leaves this spot at all: our own marks around it go
	local function clearBlockersNear(p, r)
		local n = 0
		for key, b in blocked do
			if b.Parent and (b.Position - p).Magnitude < r then
				b:Destroy()
				blocked[key] = nil
				n += 1
			end
		end
		return n
	end
	FARM.clearBlockersNear = clearBlockersNear
	-- first solid thing a body-sized box hits along the path, or nil
	-- only the stretch just ahead is checked (long routes get re-planned while walking);
	-- one false hit on a far corner used to sink whole 1000-stud routes
	local CHECK_AHEAD = 60
	local function pathObstacle(wps)
		local params = groundCheck()
		local list = params.FilterDescendantsInstances
		table.insert(list, blockFolder)
		params.FilterDescendantsInstances = list
		local size = Vector3.new(1.2, 1.4, 1.2)
		local walked = 0
		for i = 2, #wps do
			walked += (wps[i].Position - wps[i - 1].Position).Magnitude
			if walked > CHECK_AHEAD then break end
			local a = wps[i - 1].Position + Vector3.new(0, 2.6, 0)
			local b = wps[i].Position + Vector3.new(0, 2.6, 0)
			local d = b - a
			local jump = wps[i].Action == Enum.PathWaypointAction.Jump or wps[i - 1].Action == Enum.PathWaypointAction.Jump
			if d.Magnitude > 0.1 then
				-- centre line first (a box ignores parts it starts inside), then the body box,
				-- at chest and knee height
				-- a jump clears curbs and boxes, not walls: check jumps at chest/head height only
				-- chest height only: knee rays snag rails and platform edges (low stuff is
				-- handled by the stuck check while walking)
				for _, h in (jump and { 0, 1 } or { 0 }) do
					local off = Vector3.new(0, h, 0)
					local ray = workspace:Raycast(a + off, d, params)
					if ray and ray.Instance.CanCollide and ray.Normal.Y < 0.6 then return ray end
				end
				if not jump then
					local hit = workspace:Blockcast(CFrame.lookAt(a, b), size, d, params)
					if hit and hit.Instance.CanCollide and hit.Normal.Y < 0.6 then return hit end
				end
			end
		end
		return nil
	end
	-- a path that does not go through walls (up to 8 corrections)
	-- a path, also from spots the navmesh thinks are cut off (corners between crates the bot
	-- walked into): then it starts from the nearest connected point within 16 studs, reached
	-- in a straight line first
	local islandFix = nil -- { from, start } remembered while we stand still
	local islandBad = {} -- "x,z" of starts with no way out found (for a while)
	local function computePath(from, to)
		local function direct(a)
			local path = PathfindingService:CreatePath(PATH_ARGS)
			local ok = pcall(function() path:ComputeAsync(a, to) end)
			if ok and path.Status == Enum.PathStatus.Success then return path:GetWaypoints() end
			return nil
		end
		local w = direct(from)
		if w then return w end
		if islandFix and (islandFix.from - from).Magnitude < 2 then
			w = direct(islandFix.start)
			if w then
				table.insert(w, 1, PathWaypoint.new(from, Enum.PathWaypointAction.Walk))
				return w
			end
		end
		-- only search a way out once per spot (it costs up to 32 path computations)
		local key = math.floor(from.X / 3) .. "," .. math.floor(from.Z / 3)
		if islandBad[key] and os.clock() - islandBad[key] < 20 then return nil end
		local params = groundCheck()
		for _, r in { 4, 8, 12, 16 } do
			for k = 0, 7 do
				local a = k / 8 * math.pi * 2
				local p = from + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
				-- straight walkable: nothing solid between, and floor under it
				local wall = workspace:Raycast(from, p - from, params)
				local floor = workspace:Raycast(p + Vector3.new(0, 1, 0), Vector3.new(0, -8, 0), params)
				if not wall and floor then
					local start = floor.Position + Vector3.new(0, 3, 0)
					local path2 = PathfindingService:CreatePath(PATH_ARGS)
					local ok2 = pcall(function() path2:ComputeAsync(start, to) end)
					if ok2 and path2.Status == Enum.PathStatus.Success then
						local wps = path2:GetWaypoints()
						table.insert(wps, 1, PathWaypoint.new(from, Enum.PathWaypointAction.Walk))
						islandFix = { from = from, start = start }
						return wps
					end
				end
			end
		end
		islandBad[key] = os.clock()
		-- fenced in by our own marks? drop the ones around and try once more
		if clearBlockersNear(from, 25) > 0 then
			islandBad[key] = nil
			task.wait(0.8) -- navmesh rebuild
			return direct(from)
		end
		return nil
	end
	FARM.computePath = computePath

	-- strict: nil unless a wall-free path was found (used to refuse roofs and such);
	-- otherwise the last path is returned after the fixes ran out and the walk's stuck
	-- check handles whatever is left
	local function safePath(from, to, strict)
		local last
		for i = 1, strict and 15 or 6 do
			local wps = computePath(from, to)
			if not wps then return last and not strict and last or nil end
			last = wps
			local wall = pathObstacle(wps)
			if not wall then return wps end
			addBlocker(wall)
			-- the navmesh rebuilds around new parts a moment later
			task.wait(0.7)
		end
		if strict then return nil end
		return last
	end
	FARM.safePath = safePath
	FARM.pathObstacle = pathObstacle
	FARM.PATH_ARGS = PATH_ARGS

	local function walkTo(goal, reach, timeout)
		reach = reach or 3
		local deadline = os.clock() + (timeout or flags["Farm walk timeout"] or 120)
		walking = true
		local replans, stucks = 0, 0
		while walking and os.clock() < deadline do
			local c, hum, root = char()
			if not c then
				task.wait(0.5)
				continue
			end
			if (root.Position - goal) * Vector3.new(1, 0.3, 1) == Vector3.zero or ((root.Position - goal) * Vector3.new(1, 0.3, 1)).Magnitude <= reach then
				walking = false
				driveStop()
				table.clear(pathPoints)
				return true
			end
			local wps = safePath(root.Position, goal)
			if not wps then
				-- no path: only a short final step may go straight, never through walls
				local d = (goal - root.Position).Magnitude
				replans += 1
				if d < 5 and not workspace:Raycast(root.Position, goal - root.Position, groundCheck()) then
					driveTo(goal)
					task.wait(0.8)
					driveStop()
				else
					task.wait(0.5)
				end
				if replans > 4 then break end
				continue
			end
			table.clear(pathPoints)
			for _, w in wps do table.insert(pathPoints, w.Position) end
			pathFrom = 1
			local stuckSince, lastPos = os.clock(), root.Position
			local i = 2
			local replan = false
			while walking and i <= #wps and os.clock() < deadline do
				c, hum, root = char()
				if not c then break end
				local w = wps[i]
				pathFrom = i
				if w.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end
				-- head a waypoint ahead (smooth corners), but count arrival at this one
				driveTo((wps[i + 1] and ((wps[i + 1].Position - w.Position).Magnitude < 6)) and wps[i + 1].Position or w.Position)
				local t0 = os.clock()
				-- a waypoint well above our feet right next to us is a ledge we cannot climb
				-- (the navmesh thinks it is a step): mark it and go round at once
				local rise = w.Position.Y - (root.Position.Y - 3)
				local flat = ((root.Position - w.Position) * Vector3.new(1, 0, 1)).Magnitude
				if rise > 4.5 and flat < 6 and w.Action ~= Enum.PathWaypointAction.Jump then
					addBlocker({ Position = w.Position, Normal = Vector3.zero }, 60, true)
					stucks += 1
					task.wait(0.7)
					replan = true
				end
				while not replan and walking and os.clock() - t0 < 2 do
					local d = ((root.Position - w.Position) * Vector3.new(1, 0, 1)).Magnitude
					if d < 2.2 then break end
					-- stuck: barely moved for 1.2 s -> jump once, then re-plan
					if (root.Position - lastPos).Magnitude > 1 then
						lastPos, stuckSince = root.Position, os.clock()
					elseif os.clock() - stuckSince > 1.2 then
						hum.Jump = true
						if os.clock() - stuckSince > 2.5 then
							-- something we can't see with rays (sloped tent sides, odd meshes) is
							-- in the way: mark the spot ahead as no-go and plan around it
							local dir = (w.Position - root.Position) * Vector3.new(1, 0, 1)
							if dir.Magnitude > 0.1 then
								dir = dir.Unit
								addBlocker({ Position = root.Position + dir * 2.7, Normal = -dir }, 40, true)
								task.wait(0.7)
							end
							stucks += 1
							replan = true
							break
						end
					end
					RunService.Heartbeat:Wait()
				end
				if replan then break end
				i += 1
				-- re-plan every 12 waypoints so the next stretch gets its wall check
				if i % 12 == 0 and i < #wps - 2 then
					replan = true
					break
				end
			end
			replans += 1
			-- stuck again and again on the way: give up on this goal, the caller picks another
			if replans > 80 or stucks >= 6 then break end
		end
		walking = false
		driveStop()
		table.clear(pathPoints)
		local _, _, root = char()
		return root ~= nil and ((root.Position - goal) * Vector3.new(1, 0.3, 1)).Magnitude <= reach + 1
	end
	FARM.walkTo = walkTo

	---------------------------------------------------------------- vault

	local function vaultNpc() return workspace:FindFirstChild("VaultManager") end

	-- the interaction the way a player does it: look at the NPC, F, then "1" in the dialogue.
	-- F talks to whatever the centre of the screen hits first - a player in between gets a trade
	-- offer - so F is only pressed once the game's own ray from the camera lands on the NPC.

	local VIM = game:GetService("VirtualInputManager")
	local VK = { [Enum.KeyCode.F] = 0x46, [Enum.KeyCode.One] = 0x31, [Enum.KeyCode.Tab] = 0x09 }
	local function tap(key)
		local ok = pcall(function()
			VIM:SendKeyEvent(true, key, false, game)
			task.wait(0.06 + math.random() * 0.04)
			VIM:SendKeyEvent(false, key, false, game)
		end)
		if not ok and keypress and VK[key] then
			keypress(VK[key])
			task.wait(0.07)
			keyrelease(VK[key])
		end
	end

	local scanDistance = 12
	pcall(function()
		local ut = require(ReplicatedStorage.Modules.UniversalTables)
		scanDistance = ut.UniversalTable.GameSettings.InteractionScanDistance or scanDistance
	end)

	-- smooth camera turn, applied before the game's camera step so it keeps the new rotation
	local aimGoal, aimSpeed = nil, 7
	RunService:BindToRenderStep("delta_farm_aim", Enum.RenderPriority.Camera.Value - 1, function(dt)
		if not aimGoal then return end
		local cam = workspace.CurrentCamera
		local cf = cam.CFrame
		local want = CFrame.lookAt(cf.Position, aimGoal)
		local a = 1 - math.exp(-aimSpeed * dt)
		local rot = cf.Rotation:Lerp(want.Rotation, a)
		cam.CFrame = CFrame.new(cf.Position) * rot
	end)
	local function lookAt(point, timeout)
		aimGoal = point
		local t0 = os.clock()
		while os.clock() - t0 < (timeout or 1.2) do
			local cam = workspace.CurrentCamera
			if cam.CFrame.LookVector:Dot((point - cam.CFrame.Position).Unit) > 0.999 then break end
			task.wait()
		end
	end
	local function stopAim() aimGoal = nil end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	-- what the game's interaction ray hits right now (Model or nil)
	local function aimedModel()
		local cam = workspace.CurrentCamera
		local c = LocalPlayer.Character
		rayParams.FilterDescendantsInstances = { c, cam }
		local origin = cam.CFrame.Position
		local hit = workspace:Raycast(origin, cam.CFrame.LookVector * scanDistance, rayParams)
		if not hit then return nil end
		local m = hit.Instance:FindFirstAncestorWhichIsA("Model")
		while m and m.Parent ~= workspace and m.Parent and m.Parent:IsA("Model") do m = m.Parent end
		return m, hit.Instance, hit.Position
	end

	-- is the straight line from our eyes to the NPC free of players?
	local function clearView(npc)
		local cam = workspace.CurrentCamera
		-- the game's interaction ray lands on FaceHitBox
		local target = (npc:FindFirstChild("FaceHitBox") or npc:FindFirstChild("UpperTorso") or npc.PrimaryPart).Position
		rayParams.FilterDescendantsInstances = { LocalPlayer.Character, cam }
		local hit = workspace:Raycast(cam.CFrame.Position, target - cam.CFrame.Position, rayParams)
		return hit and hit.Instance:IsDescendantOf(npc), target
	end

	local function speechOpen()
		local pg = LocalPlayer:FindFirstChild("PlayerGui")
		local box = pg and pg:FindFirstChild("SpeechBox", true)
		return box and box.Visible
	end

	local function uiOpen()
		local mf = LocalPlayer.PlayerGui:FindFirstChild("MainGui") and LocalPlayer.PlayerGui.MainGui.MainFrame
		if not mf then return false end
		local bf = mf.BackpackFrame
		local box = LocalPlayer.PlayerGui:FindFirstChild("SpeechBox", true)
		return bf.Visible or bf.TradeInfo.Visible or (box and box.Visible)
	end
	local function closeUI()
		for _ = 1, 4 do
			if not uiOpen() then return true end
			tap(Enum.KeyCode.Tab)
			task.wait(0.45 + math.random() * 0.2)
		end
		return not uiOpen()
	end
	FARM.closeUI = closeUI

	-- talk to any NPC like a player: aim at its face, F (dialogue), F again (option 1, highlighted
	-- by default: "access my storage" / "I want to trade"). isOpen() says when it worked;
	-- fallback(hitPos) sends what option 1 sends if the second F did not come through.
	local function talk(npc, isOpen, fallback)
		if isOpen() then return true end
		closeUI()
		local ok, target = clearView(npc)
		if not ok then return false, "blocked" end
		local c = char()
		if not c then return false, "dead" end
		local aimPoint = target + Vector3.new((math.random() - 0.5) * 0.2, (math.random() - 0.5) * 0.2, 0)
		lookAt(aimPoint, 1.5)
		local m, hitPart, hitPos = aimedModel()
		if m ~= npc then
			stopAim()
			return false, "blocked"
		end
		tap(Enum.KeyCode.F)
		local t0 = os.clock()
		while os.clock() - t0 < 1.5 and not speechOpen() do task.wait(0.05) end
		if not speechOpen() then
			stopAim()
			return false, "no dialogue"
		end
		task.wait(0.35 + math.random() * 0.3)
		aimGoal = nil
		tap(Enum.KeyCode.F)
		t0 = os.clock()
		while os.clock() - t0 < 1.5 and not isOpen() do task.wait(0.05) end
		if isOpen() then
			getgenv().__delta_farm_open = "second F"
		elseif fallback then
			-- (the game turns the camera to the NPC while talking, so the hit from before F is used)
			getgenv().__delta_farm_open = "option call"
			pcall(fallback, hitPos)
			t0 = os.clock()
			while os.clock() - t0 < 2 and not isOpen() do task.wait(0.05) end
		end
		stopAim()
		if isOpen() then return true end
		return false, "did not open"
	end


	local function openVault()
		local npc = vaultNpc()
		if not npc then return false, "no Vault Manager here" end
		return talk(npc, function() return container() == npc end, function(hitPos)
			Remotes.Loot:InvokeServer(npc, hitPos)
		end)
	end

	-- the trade window of a vendor is client-only UI (option "I want to trade" sends nothing)
	local function tradeOpen(npc)
		local pg = LocalPlayer:FindFirstChild("PlayerGui")
		local ti = pg and pg:FindFirstChild("MainGui") and pg.MainGui.MainFrame.BackpackFrame:FindFirstChild("TradeInfo")
		return ti and ti.Visible and ti:GetAttribute("Mode") == "Shop" and ti:GetAttribute("TraderName") == npc.Name
	end
	local function openTrade(npc)
		return talk(npc, function() return tradeOpen(npc) end, nil)
	end

	-- spots around the NPC, nearest to its front first; closer rings after the first one
	local spotCache = {} -- npc -> list of good spots (Vector3), nearest to its front first
	local function faceOf(npc)
		return (npc:FindFirstChild("FaceHitBox") or npc:FindFirstChild("Head") or npc.PrimaryPart).Position
	end
	local function goodSpot(npc, p)
		local params = groundCheck()
		-- floor under it, no wall inside it
		local floor = workspace:Raycast(p + Vector3.new(0, 2, 0), Vector3.new(0, -6, 0), params)
		if not floor then return nil end
		local stand = floor.Position + Vector3.new(0, 2.6, 0)
		if workspace:Raycast(floor.Position + Vector3.new(0, 0.5, 0), Vector3.new(0, 4, 0), params) then return nil end
		-- the face is visible from eye height there
		local eye = floor.Position + Vector3.new(0, 4.5, 0)
		local hit = workspace:Raycast(eye, faceOf(npc) - eye, params)
		if not hit or not hit.Instance:IsDescendantOf(npc) then return nil end
		return Vector3.new(p.X, floor.Position.Y + 3, p.Z)
	end
	local function ringSpots(npc)
		if spotCache[npc] then return spotCache[npc] end
		local cf = npc:GetPivot()
		local base = Vector3.new(cf.Position.X, faceOf(npc).Y - 1.5, cf.Position.Z)
		local list = {}
		for _, r in { 4.5, 3.2, 2.4 } do
			for deg = 0, 345, 15 do
				local dir = (cf * CFrame.Angles(0, math.rad(deg), 0)).LookVector
				local spot = goodSpot(npc, base + Vector3.new(dir.X, 0, dir.Z).Unit * r)
				if spot then
					local front = math.abs(((deg + 180) % 360) - 180)
					table.insert(list, { p = spot, score = front + r * 4 })
				end
			end
		end
		table.sort(list, function(a, b) return a.score < b.score end)
		local _, _, root = char()
		local out = {}
		for _, e in list do
			-- only spots we can actually walk to
			local ok = true
			if root then
				ok = safePath(root.Position, e.p) ~= nil
			end
			if ok then table.insert(out, e.p) end
			if #out >= 12 then break end
		end
		spotCache[npc] = out
		return out
	end
	local function spotFree(p)
		for _, pl in Players:GetPlayers() do
			local r = pl ~= LocalPlayer and pl.Character and pl.Character:FindFirstChild("HumanoidRootPart")
			if r and ((r.Position - p) * Vector3.new(1, 0, 1)).Magnitude < 2.2 then return false end
		end
		return true
	end
	local function standPoint(npc)
		local spots = ringSpots(npc)
		for _, p in spots do
			if spotFree(p) then return p end
		end
		return spots[1]
	end

	-- walk around the NPC until the view to it is clear, then talk; true when it opened
	local function reachAndOpen(npc, deadline, opener, label)
		opener = opener or openVault
		label = label or "the vault"
		status("walking to " .. label)
		local first = standPoint(npc)
		if not first then return false, "no reachable spot in front of " .. label end
		if not walkTo(first, 2.5) then
			spotCache[npc] = nil -- the map around may have changed; plan again next time
			return false, "could not reach " .. label
		end
		local tried = {}
		while os.clock() < deadline do
			status("talking to " .. label)
			local ok, why = opener()
			if ok then return true end
			if why ~= "blocked" and why ~= "no dialogue" then return false, why end
			-- blocked by players: circle to the next free spot (closer rings come later)
			status("players in the way, circling")
			local moved = false
			for i, p in ringSpots(npc) do
				if not tried[i] and spotFree(p) then
					tried[i] = true
					walkTo(p, 1.5, 15)
					moved = true
					break
				end
			end
			if not moved then
				-- every spot tried: wait a moment for people to move, then start over
				table.clear(tried)
				task.wait(2 + math.random() * 2)
			end
		end
		return false, "no gap between the players"
	end

	local function itemType(item)
		local it = ReplicatedStorage.ItemsList:FindFirstChild(item.Name)
		local p = it and it:FindFirstChild("ItemProperties")
		return p and p:GetAttribute("ItemType")
	end
	local function kept(item)
		local keep = flags["Farm keep types"]
		return type(keep) == "table" and keep[itemType(item) or ""] == true
	end
	FARM.kept = kept

	---------------------------------------------------------------- protected starting gear
	-- by name and count (instances are new after every teleport): the first N of a name stay
	local KEEP_FILE = "skeetlib/delta_farm_keep.json"
	local protectedGear = nil
	pcall(function()
		if isfile(KEEP_FILE) then protectedGear = game:GetService("HttpService"):JSONDecode(readfile(KEEP_FILE)) end
	end)
	local function gearCounts()
		local me = rsMe()
		local counts = {}
		for _, d in me and me.Inventory:GetDescendants() or {} do
			if ReplicatedStorage.ItemsList:FindFirstChild(d.Name) and d.Name ~= "Rubles" then
				counts[d.Name] = (counts[d.Name] or 0) + 1
			end
		end
		return counts
	end
	local function showProtected()
		local n = 0
		for _, c in protectedGear or {} do n += c end
		protectLabel:SetText(protectedGear and ("Protected: " .. n .. " items") or "Protected: nothing remembered")
	end
	function FARM.rememberGear(force)
		if protectedGear and not force then return end
		local counts = gearCounts()
		if not next(counts) then return end
		protectedGear = counts
		pcall(writefile, KEEP_FILE, game:GetService("HttpService"):JSONEncode(counts))
		showProtected()
		lib:Log("Farm: starting gear remembered")
	end
	showProtected()
	-- drop protected items from a candidate list (the first ones of each name are kept)
	local function unprotected(list, getItem)
		if not (flags["Farm protect"] ~= false and protectedGear) then return list end
		local left = table.clone(protectedGear)
		local out = {}
		for _, e in list do
			local item = getItem and getItem(e) or e
			if (left[item.Name] or 0) > 0 then
				left[item.Name] -= 1
			else
				table.insert(out, e)
			end
		end
		return out
	end
	FARM.unprotected = unprotected

	---------------------------------------------------------------- eating & drinking
	-- needs from Status.GameplayVariables.Hunger / Hydration (Value / Max)
	function FARM.needs()
		local me = rsMe()
		local gvf = me and me.Status.GameplayVariables
		local function r(n)
			local f = gvf and gvf:FindFirstChild(n)
			local v, m = f and tonumber(f:GetAttribute("Value")), f and tonumber(f:GetAttribute("Max"))
			return (v and m and m > 0) and v / m or 1
		end
		return r("Hunger"), r("Hydration")
	end
	-- something we carry to eat ("Eat") or drink ("Drink"), cheapest first, never protected
	local function consumables(action)
		local me = rsMe()
		local out = {}
		for _, d in me and me.Inventory:GetDescendants() or {} do
			local it = ReplicatedStorage.ItemsList:FindFirstChild(d.Name)
			local pr = it and it:FindFirstChild("ItemProperties")
			if pr and pr:GetAttribute("ActionName") == action and d.Parent and d.Parent.Name == "Inventory" then
				local c = pr:FindFirstChild("Consumable")
				table.insert(out, { item = d, price = tonumber(pr:GetAttribute("Price")) or 0, cfg = c and c:GetAttributes() or {} })
			end
		end
		table.sort(out, function(a, b) return a.price < b.price end)
		return out
	end
	-- the player's way: put it on hotbar slot 8 (what pressing 8 over it in the backpack does),
	-- 8 to take it (one press, the equip takes a few seconds), one click to use it
	local consumeFail = {} -- item -> time it would not be used (energy drinks while full etc.)
	-- chooser(list) may pick another entry than the cheapest (medicine by effect)
	function FARM.consume(action, chooser)
		local list = {}
		for _, x in consumables(action) do
			if not (consumeFail[x.item] and os.clock() - consumeFail[x.item] < 300) then table.insert(list, x) end
		end
		local e = chooser and chooser(list) or (not chooser and list[1])
		if not e then return false end
		local item = e.item
		status((action == "Eat" and "eating " or action == "Drink" and "drinking " or "using ") .. item.Name)
		closeUI()
		local me = rsMe()
		local gvf = me and me.Status.GameplayVariables
		local eq = gvf and gvf:FindFirstChild("EquippedTool")
		local hb = gvf and gvf:FindFirstChild("Hotbar")
		local slot8 = hb and hb:FindFirstChild("Hotbar8")
		if not (slot8 and slot8.Value == item) then
			pcall(function() Remotes.AddToHotbar:FireServer(item, "8") end)
			local t0 = os.clock()
			while os.clock() - t0 < 2 and not (slot8 and slot8.Value == item) do task.wait(0.05) end
		end
		local function inHand() return eq and eq.Value == item end
		if not inHand() then
			task.wait(0.3)
			tap(Enum.KeyCode.Eight)
			local t0 = os.clock()
			while os.clock() - t0 < 6 and not inHand() do task.wait(0.05) end
		end
		if not inHand() then
			status("could not take " .. item.Name .. " in hand")
			return false
		end
		local before = { item:GetAttribute("Durability"), item:GetAttribute("Amount"), item.Parent }
		local h0, w0 = FARM.needs()
		local function vitals()
			local _, hum = char()
			local me2 = rsMe()
			local b = me2 and me2.Status.GameplayVariables:FindFirstChild("Bleeding")
			return hum and hum.Health or 0, b and tonumber(b:GetAttribute("Value")) or 0
		end
		local hp0, bl0 = vitals()
		task.wait(1.4 + math.random() * 0.3) -- equip animation
		local vp = workspace.CurrentCamera.ViewportSize
		pcall(function() VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, true, game, 0) end)
		task.wait(0.12)
		pcall(function() VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, false, game, 0) end)
		-- used = the item changed or the bar went up
		local function changed()
			local h1, w1 = FARM.needs()
			local hp1, bl1 = vitals()
			return item:GetAttribute("Durability") ~= before[1] or item:GetAttribute("Amount") ~= before[2]
				or item.Parent ~= before[3] or h1 > h0 + 0.005 or w1 > w0 + 0.005
				or hp1 > hp0 + 1 or bl1 < bl0 - 1
		end
		local t0 = os.clock()
		local useTime = tonumber(e.cfg and e.cfg.UseTime) or 3
		while os.clock() - t0 < math.max(6, useTime + 3) and not changed() do task.wait(0.1) end
		local used = changed()
		task.wait(1.5)
		status(used and ("used " .. item.Name) or ("could not use " .. item.Name))
		if not used then consumeFail[item] = os.clock() end
		return used
	end
	-- medicine by what it does (ItemProperties.Consumable: Healing, Bleeding, Fractures, UseTime)
	--   "bleed": the cheapest that stops it (bandage / wound dressing), the big kit last
	--   "hp": AI2 for small losses, the IFAK when badly hurt or nothing else
	--   "fracture": IFAK
	function FARM.medicate(kind, hpFrac)
		return FARM.consume("Heal", function(list)
			local best, bestScore
			for _, e in list do
				local c = e.cfg or {}
				local heal, bleed = tonumber(c.Healing) or 0, -(tonumber(c.Bleeding) or 0)
				local score
				if kind == "bleed" and bleed >= 50 then
					score = bleed - (e.item.Name == "IFAK" and 1000 or 0) - e.price / 1000
				elseif kind == "hp" and heal >= 20 then
					local big = heal >= 80
					score = ((hpFrac or 1) < 0.35) == big and 100 or 50
					score -= e.price / 10000
				elseif kind == "fracture" and c.Fractures then
					score = 100
				end
				if score and (not bestScore or score > bestScore) then best, bestScore = e, score end
			end
			return best
		end)
	end

	-- eat / drink from the bag while below the threshold; true if anything was used
	function FARM.feed()
		if flags["Farm eat"] == false then return false end
		local at = (flags["Farm eat at"] or 50) / 100
		local used = false
		for _ = 1, 4 do
			local hunger, water = FARM.needs()
			if water < at and FARM.consume("Drink") then
				used = true
			elseif hunger < at and FARM.consume("Eat") then
				used = true
			else
				break
			end
		end
		return used
	end

	-- lobby: the food / water machines (dialogue + the same Vendor call their option makes:
	-- { Vendor = machine, ItemName = "Hunger" / "Hydration" }, 250 / 200 rub a go)
	local function machineSpot(m)
		local part = m:FindFirstChildWhichIsA("BasePart")
		if not part then return nil end
		local params = groundCheck()
		local best
		local _, _, root = char()
		for k = 0, 11 do
			local a = k / 12 * math.pi * 2
			local p = part.Position + Vector3.new(math.cos(a) * 3.6, 0, math.sin(a) * 3.6)
			local floor = workspace:Raycast(p + Vector3.new(0, 3, 0), Vector3.new(0, -10, 0), params)
			if floor and not workspace:Raycast(floor.Position + Vector3.new(0, 0.5, 0), Vector3.new(0, 4, 0), params) then
				local eye = floor.Position + Vector3.new(0, 4.5, 0)
				local hit = workspace:Raycast(eye, part.Position - eye, params)
				if hit and hit.Instance:IsDescendantOf(m) then
					local q = floor.Position + Vector3.new(0, 3, 0)
					local d = root and (q - root.Position).Magnitude or 0
					if not best or d < best.d then best = { p = q, d = d, part = part } end
				end
			end
		end
		return best
	end
	local function useMachine(kind)
		local name = kind == "Hydration" and "WaterMachine" or "FoodMachine"
		local _, _, root = char()
		if not root then return false end
		local list = {}
		for _, m in workspace:GetChildren() do
			if m.Name == name and m:IsA("Model") then table.insert(list, { m = m, d = (m:GetPivot().Position - root.Position).Magnitude }) end
		end
		table.sort(list, function(a, b) return a.d < b.d end)
		for _, e in list do
			local spot = machineSpot(e.m)
			if spot then
				status("walking to the " .. (kind == "Hydration" and "water" or "food") .. " machine")
				if walkTo(spot.p, 2, 60) then
					lookAt(spot.part.Position, 1.5)
					local am = aimedModel()
					if am == e.m then
						tap(Enum.KeyCode.F)
						local t0 = os.clock()
						while os.clock() - t0 < 1.5 and not speechOpen() do task.wait(0.05) end
					end
					stopAim()
					local hunger, water = FARM.needs()
					local bought = 0
					while bought < 8 do
						local cur = kind == "Hydration" and select(2, FARM.needs()) or (FARM.needs())
						if cur >= 0.95 then break end
						task.wait(0.6 + math.random() * 0.4)
						local ok, res = pcall(function() return Remotes.Vendor:InvokeServer({ Vendor = e.m, ItemName = kind }) end)
						if not ok or not res then break end
						bought += 1
						task.wait(0.5)
					end
					closeUI()
					status(string.format("bought %s x%d", kind == "Hydration" and "water" or "food", bought))
					return bought > 0
				end
			end
		end
		return false
	end
	function FARM.refuelLobby()
		if flags["Farm eat"] == false or game.PlaceId ~= LOBBY then return end
		local at = (flags["Farm eat at"] or 50) / 100
		local hunger, water = FARM.needs()
		-- in the lobby fill up whenever below the line, a raid is long
		if water < math.max(at, 0.7) then useMachine("Hydration") end
		if hunger < math.max(at, 0.7) then useMachine("Hunger") end
	end

	-- everything we carry that counts as loot: { item, slot, parent }
	local TOP_WEAPON = { ItemBack1 = true, ItemBack2 = true, ItemHip1 = true }
	local function lootList()
		local me = rsMe()
		local inv = me and me:FindFirstChild("Inventory")
		local out = {}
		if not inv then return out end
		for _, item in inv:GetChildren() do
			local slot = tostring(item:GetAttribute("Slot") or "")
			if flags["Farm deposit weapons"] and TOP_WEAPON[slot] then table.insert(out, item) end
			local nested = item:FindFirstChild("Inventory")
			if nested then
				for _, inner in nested:GetChildren() do
					if not kept(inner) then table.insert(out, inner) end
				end
			end
		end
		return unprotected(out)
	end

	local function vaultFree()
		local me = rsMe()
		local vs = me and me:FindFirstChild("VaultStorage")
		if not vs then return 0 end
		-- the items sit in VaultStorage.Inventory
		local inv = vs:FindFirstChild("Inventory")
		return (vs:GetAttribute("Slots") or 24) - (inv and #inv:GetChildren() or 0)
	end

	local function deposit()
		local list = lootList()
		if #list == 0 then return 0 end
		local moved = 0
		for _, item in list do
			if not container() then break end
			if vaultFree() <= 0 then
				lib:Log("Vault is full")
				break
			end
			if item.Parent then
				local slot = item:GetAttribute("Slot")
				status(string.format("depositing %d/%d", moved + 1, #list))
				pcall(function() Remotes.QuickMove:FireServer(slot, item.Parent) end)
				moved += 1
				-- same rhythm as holding Z over each item, with a little jitter
				task.wait((flags["Farm move delay"] or 0.45) * (0.85 + math.random() * 0.3))
			end
		end
		return moved
	end

	FARM.openVault, FARM.deposit, FARM.lootList, FARM.standPoint, FARM.container = openVault, deposit, lootList, standPoint, container
	FARM.reachAndOpen, FARM.aimedModel, FARM.clearView, FARM.openTrade = reachAndOpen, aimedModel, clearView, openTrade
	-- shared with the raid module
	FARM.lookAt, FARM.stopAim, FARM.tap, FARM.addBlocker, FARM.char, FARM.rsMe = lookAt, stopAim, tap, addBlocker, char, rsMe
	FARM.setAim = function(p) aimGoal = p end
	FARM.setAimSpeed = function(v) aimSpeed = v end
	FARM.pathPoints = function(list, from) table.clear(pathPoints) for _, p in list do table.insert(pathPoints, p) end pathFrom = from or 1 end
	getgenv().__delta_farm = FARM

	---------------------------------------------------------------- auto sell
	-- Vendors (UniversalTables.Vendor[npc].TradeItemTypes[ItemType] = { Buy, Durability, Sell }):
	--   Mihkel = Arms Dealer, Nurse, Blaze = Clothing Store. Payout per item, ported from the
	--   game's GetItemPrice: Price * (Durability / OriginalMaxDurability) * Amount * Buy, plus loaded
	--   rounds (Ammo.Buy) and attachments; refused when the type isn't bought, the wear is under
	--   the vendor's Durability floor, or any attachment is refused ("Trader does not buy").
	-- Exchange = Vendor:InvokeServer({ Vendor = npc, Action = "Buying", TradeList = items }),
	-- up to 12 items (the "Your Offer" grid).

	local VENDORS = {
		{ npc = "Mihkel", label = "Arms Dealer" },
		{ npc = "Nurse", label = "Nurse" },
		{ npc = "Blaze", label = "Clothing Store" },
	}
	local vendorTable = {}
	pcall(function() vendorTable = require(ReplicatedStorage.Modules.UniversalTables).UniversalTable.Vendor end)

	local itemsList = ReplicatedStorage:FindFirstChild("ItemsList")
	local allNames = {}
	for _, it in itemsList and itemsList:GetChildren() or {} do
		local p = it:FindFirstChild("ItemProperties")
		local n = p and p:GetAttribute("ItemName") or it.Name
		if not table.find(allNames, n) then table.insert(allNames, n) end
	end
	table.sort(allNames)
	local function displayName(id)
		local it = itemsList and itemsList:FindFirstChild(id)
		local p = it and it:FindFirstChild("ItemProperties")
		return p and p:GetAttribute("ItemName") or id
	end

	local sg = tab:Group("Auto sell", 2, 506)
	sg:Enabled({ flag = "Sell enabled", default = false })
	sg:MultiDropdown("Sell to", { "Arms Dealer", "Nurse", "Clothing Store" }, { default = { "Arms Dealer", "Nurse", "Clothing Store" }, flag = "Sell vendors" })
	sg:Slider("Min payout per item", { min = 0, max = 5000, step = 10, default = 30, format = function(v) return v .. " rub" end, flag = "Sell min price", info = "Items the trader would pay less for go to the vault instead." })
	sg:Slider("Max payout per item", { min = 100, max = 50000, step = 100, default = 50000, format = function(v) return v >= 50000 and "any" or (v .. " rub") end, flag = "Sell max price", info = "Valuable items above this stay for the vault." })
	sg:Checkbox("Sell weapons on back/hip", { default = false, flag = "Sell weapons" })
	local exSearch = sg:Textbox(nil, { placeholder = "Search items to keep" })
	sg:MultiDropdown("Never sell", function()
		local q = string.lower(exSearch:Get() or "")
		if q == "" then return allNames end
		local out = {}
		for _, n in allNames do
			if string.find(string.lower(n), q, 1, true) then table.insert(out, n) end
		end
		return out
	end, { default = { "Rubles" }, flag = "Sell exceptions" })
	local sellLabel = sg:Label("Last sale: -")

	local function payout(item, vt)
		local it = itemsList and itemsList:FindFirstChild(item.Name)
		local props = it and it:FindFirstChild("ItemProperties")
		local price = props and props:GetAttribute("Price")
		if not price then return 0, false end
		local tt = vt.TradeItemTypes[props:GetAttribute("ItemType")]
		if not tt then return 0, false end
		local frac = 1
		if item:GetAttribute("Durability") then
			frac = item:GetAttribute("Durability") / (props:GetAttribute("OriginalMaxDurability") or props:GetAttribute("MaxDurability") or 1)
		end
		if frac < tt.Durability then return 0, false end
		local total = price * frac * (item:GetAttribute("Amount") or 1) * tt.Buy
		local loaded = item:FindFirstChild("LoadedAmmo")
		if loaded then
			for _, r in loaded:GetChildren() do
				local a = itemsList:FindFirstChild(r:GetAttribute("AmmoType") or "")
				local ap = a and a:FindFirstChild("ItemProperties")
				if ap and vt.TradeItemTypes.Ammo then
					total += (ap:GetAttribute("Price") or 0) * (r:GetAttribute("Amount") or 0) * vt.TradeItemTypes.Ammo.Buy
				elseif ap then
					return 0, false
				end
			end
		end
		local att = item:FindFirstChild("Attachments")
		if att then
			for _, a in att:GetChildren() do
				local p, okA = payout(a, vt)
				if not okA then return 0, false end
				total += p
			end
		end
		return total, true
	end

	-- what this vendor should take: { item, price }
	local TOP_WEAPON_SLOTS = { ItemBack1 = true, ItemBack2 = true, ItemHip1 = true }
	local function sellList(vendorName)
		local vt = vendorTable[vendorName]
		if not vt then return {} end
		local me = rsMe()
		local inv = me and me:FindFirstChild("Inventory")
		if not inv then return {} end
		local ex = flags["Sell exceptions"]
		local minP, maxP = flags["Sell min price"] or 30, flags["Sell max price"] or 50000
		local cands = {}
		for _, item in inv:GetChildren() do
			if flags["Sell weapons"] and TOP_WEAPON_SLOTS[tostring(item:GetAttribute("Slot") or "")] then table.insert(cands, item) end
			local nested = item:FindFirstChild("Inventory")
			if nested then
				for _, inner in nested:GetChildren() do table.insert(cands, inner) end
			end
		end
		local out = {}
		for _, item in cands do
			local name = displayName(item.Name)
			if not (type(ex) == "table" and ex[name]) and not kept(item) then
				local p, ok = payout(item, vt)
				if ok and p >= minP and (maxP >= 50000 or p <= maxP) then table.insert(out, { item = item, price = p }) end
			end
		end
		-- the cheapest copies of a protected name are the ones that stay
		table.sort(out, function(a, b) return a.price < b.price end)
		out = unprotected(out, function(e) return e.item end)
		table.sort(out, function(a, b) return a.price > b.price end)
		return out
	end

	local function rubles()
		local me = rsMe()
		local total = 0
		for _, d in me and me.Inventory:GetDescendants() or {} do
			if d.Name == "Rubles" then total += d:GetAttribute("Amount") or 0 end
		end
		return total
	end

	local function sellRun(deadline)
		local picked = flags["Sell vendors"]
		local soldItems, soldRub = 0, 0
		for _, v in VENDORS do
			if type(picked) == "table" and not picked[v.label] then continue end
			local list = sellList(v.npc)
			if #list == 0 then continue end
			local npc = workspace:FindFirstChild(v.npc)
			if not npc then continue end
			local ok, why = reachAndOpen(npc, deadline, function() return openTrade(npc) end, v.label)
			-- the trade window is UI only; the dialogue opening is enough for the server
			if not ok and why ~= "did not open" then
				status(v.label .. ": " .. tostring(why))
				continue
			end
			-- press BUY/SELL (top of the left panel) so the window shows your inventory, as a player would
			pcall(function()
				local bf = LocalPlayer.PlayerGui.MainGui.MainFrame.BackpackFrame
				if bf.Trading.Visible then
					local btn = bf.Trading.SwapButton.ButtonTrading
					for _, ev in { "MouseButton1Down", "MouseButton1Click", "Activated" } do
						local okC, cs = pcall(getconnections, btn[ev])
						if okC and #cs > 0 then
							firesignal(btn[ev])
							break
						end
					end
				end
			end)
			task.wait(0.3 + math.random() * 0.3)
			local before = rubles()
			while #list > 0 and os.clock() < deadline do
				local batch, sum = {}, 0
				for i = 1, math.min(12, #list) do
					table.insert(batch, list[i].item)
					sum += list[i].price
				end
				status(string.format("selling %d to %s (~%d rub)", #batch, v.label, sum))
				-- the time it takes to drag them into the offer
				task.wait(#batch * (0.25 + math.random() * 0.15) + 0.4)
				local okS, res = pcall(function()
					return Remotes.Vendor:InvokeServer({ Vendor = npc, Action = "Buying", TradeList = batch })
				end)
				if not okS or not res then
					status(v.label .. " refused the offer")
					break
				end
				soldItems += #batch
				task.wait(0.8 + math.random() * 0.6)
				list = sellList(v.npc)
			end
			soldRub += math.max(0, rubles() - before)
			task.wait(0.3 + math.random() * 0.3)
			closeUI()
		end
		sellLabel.label.Text = string.format("Last sale: %d items, +%d rub", soldItems, soldRub)
		return soldItems, soldRub
	end
	FARM.sellList, FARM.sellRun, FARM.payout = sellList, sellRun, payout

	sg:Button("Sell now", function()
		if getgenv().__delta_farm_task then return lib:Log("Farm is already busy") end
		getgenv().__delta_farm_task = task.spawn(function()
			local ok, err = pcall(function()
				local n, r = sellRun(os.clock() + 240)
				status(string.format("sold %d items (+%d rub)", n, r))
			end)
			if not ok then status("error: " .. tostring(err)) end
			getgenv().__delta_farm_task = nil
		end)
	end)

	---------------------------------------------------------------- to the raid
	-- Explorer NPCs (Tarmo by the vault, Seryozha) option 1 "Can you escort me to the surface?"
	-- opens the server list (MenuGui). There, clicking a row selects it and Actions.JoinServer
	-- joins: the game's own handler sends Remotes.Teleport({ ServerName, MapId, PlaceId, JobId }).
	-- Both clicks go through the buttons' MouseButton1Down handlers.

	local RAID_ROWS = {
		["Metro Tunnels CO-OP"] = "QuickPlayMetroPVE",
		["Metro Tunnels PVP"] = "QuickPlayMetroPVP",
		["Estonian Border"] = "QuickPlay",
		["City-13"] = "QuickPlayCity13",
	}
	local function press(btn)
		for _, ev in { "MouseButton1Down", "MouseButton1Click", "Activated" } do
			local okC, cs = pcall(getconnections, btn[ev])
			if okC and #cs > 0 then
				firesignal(btn[ev])
				return true
			end
		end
		return false
	end
	local function serverList()
		local mg = LocalPlayer.PlayerGui:FindFirstChild("MenuGui")
		local f = mg and mg.MainFrame:FindFirstChild("ServerListFrame")
		return mg, f
	end
	local function listOpen()
		local mg, f = serverList()
		return mg ~= nil and mg.Enabled and f ~= nil and f.Visible
	end
	local function nearestExplorer()
		local _, _, root = char()
		local best, bestD
		for _, n in { "Tarmo", "Seryozha" } do
			local m = workspace:FindFirstChild(n)
			if m and root then
				local d = (m:GetPivot().Position - root.Position).Magnitude
				if not bestD or d < bestD then best, bestD = m, d end
			end
		end
		return best
	end

	function FARM.goRaid()
		if game.PlaceId ~= LOBBY then return false end
		local npc = nearestExplorer()
		if not npc then
			status("no Explorer here")
			return false
		end
		closeUI()
		local ok, why = reachAndOpen(npc, os.clock() + 120, function()
			return talk(npc, listOpen, nil)
		end, "the Explorer")
		if not ok then
			status("Explorer: " .. tostring(why))
			return false
		end
		local mapName = flags["Farm raid map"] or "Metro Tunnels CO-OP"
		local _, f = serverList()
		local row = f and f.Frame.ScrollingFrame:WaitForChild(RAID_ROWS[mapName] or "QuickPlayMetroPVE", 5)
		if not row then
			status("no " .. mapName .. " row in the server list")
			return false
		end
		task.wait(0.6 + math.random() * 0.5)
		press(row.ImageButton)
		task.wait(0.4 + math.random() * 0.4)
		local join = f.Frame:FindFirstChild("Actions") and f.Frame.Actions:FindFirstChild("JoinServer")
		if not join then
			status("no Join button")
			return false
		end
		local place = game.PlaceId
		for attempt = 1, 4 do
			status(string.format("joining %s (try %d)", mapName, attempt))
			press(join:FindFirstChild("ImageButton") or join)
			local t0 = os.clock()
			while os.clock() - t0 < 20 do
				task.wait(0.5)
				if game.PlaceId ~= place then return true end
			end
		end
		status("the teleport did not start")
		return false
	end

	function FARM.lobbyRun()
		if game.PlaceId ~= LOBBY then
			status("not in the lobby")
			return false
		end
		local npc = vaultNpc()
		if not npc then
			status("Vault Manager not found")
			return false
		end
		-- the first run remembers what you brought (never sold or stored)
		FARM.rememberGear(false)
		-- sell first, the rest goes to the vault
		if flags["Sell enabled"] then
			local n, r = sellRun(os.clock() + 300)
			if n > 0 then lib:Log(string.format("Farm: sold %d items, +%d rub", n, r)) end
		end
		local items = #lootList()
		if items == 0 or not flags["Farm deposit"] then
			status("nothing to deposit")
			FARM.refuelLobby()
			if flags["Farm go raid"] then FARM.goRaid() end
			return true
		end
		local ok, why = reachAndOpen(npc, os.clock() + 120)
		if not ok then
			status(why)
			return false
		end
		local moved = deposit()
		task.wait(0.3 + math.random() * 0.3)
		closeUI()
		status(string.format("deposited %d item%s", moved, moved == 1 and "" or "s"))
		lib:Log("Farm: deposited " .. moved .. " items")
		FARM.refuelLobby()
		if flags["Farm go raid"] then
			task.wait(0.5 + math.random() * 0.5)
			FARM.goRaid()
		end
		return true
	end

	---------------------------------------------------------------- path on the ground
	-- a flat neon strip along the rest of the path, laid on the floor (raycast down per point)

	local stripFolder = Instance.new("Folder")
	stripFolder.Name = game:GetService("HttpService"):GenerateGUID(false)
	stripFolder.Parent = workspace
	local segs = {}
	local groundParams = RaycastParams.new()
	groundParams.FilterType = Enum.RaycastFilterType.Exclude
	local function ground(p)
		groundParams.FilterDescendantsInstances = { stripFolder, LocalPlayer.Character, workspace.CurrentCamera, workspace:FindFirstChild("NoCollision"), workspace:FindFirstChild("RenderCulling") }
		local hit = workspace:Raycast(p + Vector3.new(0, 3, 0), Vector3.new(0, -10, 0), groundParams)
		return hit and hit.Position + hit.Normal * 0.06 or p
	end
	local lastKey, groundCache = nil, {}
	local function drawPath()
		local n = 0
		local show = lib.flags["Farm draw path"] ~= false and #pathPoints > 1
		if show then
			local key = tostring(pathPoints[1]) .. #pathPoints
			if key ~= lastKey then
				lastKey = key
				table.clear(groundCache)
			end
			local _, _, root = char()
			local col = lib.accent
			local from = math.max(1, pathFrom - 1)
			for i = from, #pathPoints - 1 do
				local a = groundCache[i] or ground(pathPoints[i])
				groundCache[i] = a
				local b = groundCache[i + 1] or ground(pathPoints[i + 1])
				groundCache[i + 1] = b
				-- the first segment starts under our feet
				if i == from and root then a = ground(root.Position) end
				local len = (b - a).Magnitude
				if len > 0.05 then
					n += 1
					local part = segs[n]
					if not part then
						part = Instance.new("Part")
						part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch, part.CastShadow = true, false, false, false, false
						part.Material = Enum.Material.Neon
						part.Transparency = 0.35
						part.Parent = stripFolder
						segs[n] = part
					end
					part.Color = col
					part.Size = Vector3.new(0.45, 0.05, len + 0.4)
					part.CFrame = CFrame.lookAt((a + b) / 2, b)
				end
			end
		end
		for i = n + 1, #segs do
			segs[i]:Destroy()
			segs[i] = nil
		end
	end
	RunService:BindToRenderStep("delta_farm", Enum.RenderPriority.Camera.Value + 6, function()
		pcall(drawPath)
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_farm")
		local t = getgenv().__delta_farm_task
		if t then pcall(task.cancel, t) end
		getgenv().__delta_farm_task = nil
		walking = false
		RunService:UnbindFromRenderStep("delta_farm_aim")
		RunService:UnbindFromRenderStep("delta_farm_drive")
		pcall(driveStop)
		stripFolder:Destroy()
		blockFolder:Destroy()
	end)
end
