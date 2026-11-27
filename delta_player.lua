--[[
	Project Delta local player tab: fly + warnings.

	Fly: no CFrame writes, no teleports. A LinearVelocity on your own HumanoidRootPart (you own
	your character's physics, so the movement replicates like normal walking) holds the exact
	velocity you ask for on every physics step, gravity included. The server sees a smooth,
	continuous path at whatever speed you set - a slow one is indistinguishable from a lift.
	Server side there is a UAC (ReplicatedStorage.Players.<you>.Status.UAC: Enabled,
	LastVerifiedPos). If the server ever pulls you back (a jump of the root you did not make,
	or LastVerifiedPos changing far from you), fly switches itself off and tells you.

	Warnings: on-screen lines from the game's own status values
	(ReplicatedStorage.Players.<you>.Status.GameplayVariables: Hunger/Hydration/Bleeding/
	LegFracture/Radiation with Value/Max) plus health and the bullets left in the gun.
]]

return function(lib, win, tab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local UserInputService = game:GetService("UserInputService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live
	local env = getgenv()
	local stats = env.__delta_stats

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local function colorOf(flag, fallback)
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value, el.alpha or 1 end
		return fallback, 1
	end

	---------------------------------------------------------------- menu

	local fg = tab:Group("Fly", 1)
	local _, flyBind = fg:Checkbox("Fly", { default = false, flag = "Fly enabled" })
		:AddKeybind({ default = {}, mode = "Always on", flag = "Fly key" })
	fg:Slider("Speed", {
		min = 0.2, max = 40, step = 0.1, default = 3, flag = "Fly speed",
		format = function(v) return string.format("%.1f st/s", v) end,
		info = "Lower is safer. The path is continuous at any speed; nothing teleports.",
	})
	fg:Slider("Vertical speed", {
		min = 0.2, max = 30, step = 0.1, default = 2, flag = "Fly vspeed",
		format = function(v) return string.format("%.1f st/s", v) end,
	})
	fg:Dropdown("Direction", { "Camera", "Flat" }, { default = "Flat", flag = "Fly direction", info = "Camera: W flies where you look. Flat: W/S stay level, Space/Ctrl go up/down." })
	fg:Checkbox("Hold position when idle", { default = true, flag = "Fly hold", info = "Hovers in place with no keys held instead of slowly sinking." })
	fg:Checkbox("Stop if pulled back", { default = true, flag = "Fly safety", info = "Switches fly off the moment the server corrects your position." })
	local flyStatus = fg:Label("Fly: off")

	local wg = tab:Group("Warnings", 2)
	wg:Enabled({ flag = "Warn enabled", default = true })
	local WARN = { "Low health", "Hunger", "Thirst", "Bleeding", "Leg fracture", "Radiation", "Low ammo" }
	wg:MultiDropdown("Warn about", WARN, { default = { "Low health", "Hunger", "Thirst", "Bleeding", "Leg fracture", "Radiation" }, flag = "Warn list" })
	wg:Slider("Low health below", { min = 5, max = 95, default = 40, suffix = "%", flag = "Warn hp" })
	wg:Slider("Hunger below", { min = 1, max = 60, default = 15, suffix = "%", flag = "Warn hunger" })
	wg:Slider("Thirst below", { min = 1, max = 60, default = 15, suffix = "%", flag = "Warn thirst" })
	wg:Slider("Radiation above", { min = 1, max = 100, default = 10, suffix = "%", flag = "Warn rad" })
	wg:Slider("Low ammo at", { min = 1, max = 30, default = 5, suffix = " rounds", flag = "Warn ammo" })
	wg:Checkbox("Notify when it starts", { default = true, flag = "Warn notify" })
	wg:Label("Text color"):AddColor({ default = rgb(255, 70, 70), flag = "Warn color" })
	wg:Slider("Text size", { min = 12, max = 30, default = 17, flag = "Warn size" })
	wg:Slider("Height", { min = 5, max = 90, default = 22, suffix = "%", flag = "Warn y", info = "Distance from the top of the screen." })

	---------------------------------------------------------------- fly

	local lv, att
	local lastPos, lastVel, lastVerified
	local function flyOff(reason)
		if lv then lv:Destroy() lv = nil end
		if att then att:Destroy() att = nil end
		lastPos, lastVel = nil, nil
		local char = LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum and hum:GetState() == Enum.HumanoidStateType.Physics then hum:ChangeState(Enum.HumanoidStateType.Freefall) end
		if reason then
			flyStatus:SetText("Fly: " .. reason)
			lib:Log("Fly: " .. reason)
		end
	end

	local function uac()
		local rsp = ReplicatedStorage:FindFirstChild("Players")
		local me = rsp and rsp:FindFirstChild(LocalPlayer.Name)
		return me and me:FindFirstChild("Status") and me.Status:FindFirstChild("UAC")
	end

	local function keyDown(k) return UserInputService:IsKeyDown(k) end
	local function wanted(cam)
		if UserInputService:GetFocusedTextBox() then return Vector3.zero end
		local look, right = cam.CFrame.LookVector, cam.CFrame.RightVector
		local flat = flags["Fly direction"] ~= "Camera"
		if flat then
			look = Vector3.new(look.X, 0, look.Z)
			look = look.Magnitude > 1e-3 and look.Unit or Vector3.zero
			right = Vector3.new(right.X, 0, right.Z)
			right = right.Magnitude > 1e-3 and right.Unit or Vector3.zero
		end
		local h = Vector3.zero
		if keyDown(Enum.KeyCode.W) then h += look end
		if keyDown(Enum.KeyCode.S) then h -= look end
		if keyDown(Enum.KeyCode.D) then h += right end
		if keyDown(Enum.KeyCode.A) then h -= right end
		if h.Magnitude > 1e-3 then h = h.Unit * (flags["Fly speed"] or 3) end
		local v = 0
		if keyDown(Enum.KeyCode.Space) then v += 1 end
		if keyDown(Enum.KeyCode.LeftControl) or keyDown(Enum.KeyCode.C) then v -= 1 end
		return h + Vector3.new(0, v * (flags["Fly vspeed"] or 2), 0)
	end

	local tripped = false
	local function stepFly(dt)
		local on = flags["Fly enabled"] and flyBind:Active() and not tripped
		if not flags["Fly enabled"] then tripped = false end
		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not on or not root or not hum or hum.Health <= 0 then
			if lv then flyOff(tripped and nil or "off") end
			if not tripped and not lv then flyStatus:SetText("Fly: off") end
			return
		end
		if not lv or lv.Parent ~= root then
			flyOff()
			att = Instance.new("Attachment")
			att.Name = "DeltaFly"
			att.Parent = root
			lv = Instance.new("LinearVelocity")
			lv.Name = "DeltaFly"
			lv.Attachment0 = att
			lv.RelativeTo = Enum.ActuatorRelativeTo.World
			lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
			lv.MaxForce = math.huge
			lv.Parent = root
			local u = uac()
			lastVerified = u and u:GetAttribute("LastVerifiedPos")
		end
		local vel = wanted(workspace.CurrentCamera)
		if vel.Magnitude < 1e-3 and not flags["Fly hold"] then vel = Vector3.new(0, -1, 0) end
		lv.VectorVelocity = vel

		-- safety: a jump we did not make = the server put us back
		local pos = root.Position
		if flags["Fly safety"] ~= false then
			if lastPos then
				local expected = lastPos + (lastVel or Vector3.zero) * dt
				if (pos - expected).Magnitude > math.max(4, (lastVel or Vector3.zero).Magnitude * dt * 3 + 2) then
					tripped = true
					flyOff("server pulled you back, stopped")
					return
				end
			end
			local u = uac()
			local lvp = u and u:GetAttribute("LastVerifiedPos")
			if lvp and lastVerified and lvp ~= lastVerified and (lvp - pos).Magnitude > 6 then
				tripped = true
				flyOff("server position check disagrees, stopped")
				return
			end
			lastVerified = lvp
		end
		lastPos, lastVel = pos, vel
		flyStatus:SetText(string.format("Fly: on, %.1f st/s", vel.Magnitude))
	end

	---------------------------------------------------------------- warnings

	local FONT = Drawing.Fonts and Drawing.Fonts.Plex or 2
	local texts = {}
	local function textAt(i)
		local d = texts[i]
		if not d then
			d = Drawing.new("Text")
			d.Center, d.Outline, d.Font = true, true, FONT
			d.OutlineColor = Color3.new()
			texts[i] = d
		end
		return d
	end
	local gvFolder
	local function gv()
		if gvFolder and gvFolder.Parent then return gvFolder end
		local rsp = ReplicatedStorage:FindFirstChild("Players")
		local me = rsp and rsp:FindFirstChild(LocalPlayer.Name)
		gvFolder = me and me:FindFirstChild("Status") and me.Status:FindFirstChild("GameplayVariables")
		return gvFolder
	end
	local function ratio(name)
		local f = gv() and gvFolder:FindFirstChild(name)
		if not f then return nil end
		local v, m = tonumber(f:GetAttribute("Value")), tonumber(f:GetAttribute("Max"))
		if not v or not m or m <= 0 then return nil end
		return v / m, v
	end

	local active = {}
	local function stepWarnings()
		local lines = {}
		local list = flags["Warn list"]
		if flags["Warn enabled"] and type(list) == "table" then
			local char = LocalPlayer.Character
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if list["Low health"] and hum and hum.Health > 0 then
				local r = hum.Health / math.max(hum.MaxHealth, 1)
				if r * 100 < (flags["Warn hp"] or 40) then table.insert(lines, { "Low health", string.format("LOW HEALTH  %d", math.floor(hum.Health + 0.5)) }) end
			end
			if list["Hunger"] then
				local r = ratio("Hunger")
				if r and r * 100 < (flags["Warn hunger"] or 15) then table.insert(lines, { "Hunger", string.format("HUNGRY  %d%%", math.floor(r * 100)) }) end
			end
			if list["Thirst"] then
				local r = ratio("Hydration")
				if r and r * 100 < (flags["Warn thirst"] or 15) then table.insert(lines, { "Thirst", string.format("THIRSTY  %d%%", math.floor(r * 100)) }) end
			end
			if list["Bleeding"] then
				local _, v = ratio("Bleeding")
				if v and v > 0 then table.insert(lines, { "Bleeding", "BLEEDING" }) end
			end
			if list["Leg fracture"] then
				local _, v = ratio("LegFracture")
				if v and v > 0 then table.insert(lines, { "Leg fracture", "LEG FRACTURE" }) end
			end
			if list["Radiation"] then
				local r = ratio("Radiation")
				if r and r * 100 >= (flags["Warn rad"] or 10) then table.insert(lines, { "Radiation", string.format("RADIATION  %d%%", math.floor(r * 100)) }) end
			end
			if list["Low ammo"] then
				local ctrl = env.__delta_fps_ctrl
				local bullets = type(ctrl) == "table" and rawget(ctrl, "Bullets")
				local eq = gv() and gvFolder:FindFirstChild("EquippedTool")
				local item = eq and eq.Value
				local ranged = item and ReplicatedStorage:FindFirstChild("RangedWeapons") and ReplicatedStorage.RangedWeapons:FindFirstChild(item.Name)
				if ranged and type(bullets) == "number" and bullets <= (flags["Warn ammo"] or 5) then
					table.insert(lines, { "Low ammo", bullets == 0 and "EMPTY - RELOAD" or string.format("LOW AMMO  %d", bullets) })
				end
			end
		end
		-- notify on start
		local now = {}
		for _, l in lines do
			now[l[1]] = true
			if not active[l[1]] and flags["Warn notify"] then lib:Log("Warning: " .. l[2]) end
		end
		active = now

		local cam = workspace.CurrentCamera
		local vp = cam.ViewportSize
		local size = flags["Warn size"] or 17
		local y = vp.Y * (flags["Warn y"] or 22) / 100
		local col = colorOf("Warn color", rgb(255, 70, 70))
		local pulse = 0.65 + 0.35 * math.abs(math.sin(os.clock() * 3))
		for i, l in lines do
			local d = textAt(i)
			local pos = Vector2.new(vp.X / 2, y + (i - 1) * (size + 4))
			if lib.overMenu and lib.overMenu(pos.X - 120, pos.Y, pos.X + 120, pos.Y + size) then
				d.Visible = false
			else
				d.Text, d.Size, d.Color, d.Transparency, d.Position = l[2], size, col, pulse, pos
				d.Visible = true
			end
		end
		for i = #lines + 1, #texts do texts[i].Visible = false end
	end

	RunService:BindToRenderStep("delta_player", Enum.RenderPriority.Camera.Value + 6, function()
		local ok, err = pcall(stepWarnings)
		if not ok then
			stats.errors += 1
			stats.last = "warnings: " .. tostring(err)
		end
	end)
	local hb = RunService.Heartbeat:Connect(function(dt)
		local ok, err = pcall(stepFly, dt)
		if not ok then
			stats.errors += 1
			stats.last = "fly: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_player")
		hb:Disconnect()
		pcall(flyOff)
		for _, d in texts do pcall(function() d:Remove() end) end
	end)
end
