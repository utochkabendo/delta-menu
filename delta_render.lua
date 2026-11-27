--[[
	Project Delta render: fullbright + removals (visuals tab).

	Every property the game also writes (Lighting, its effects, the day/night cycle) goes through
	force(): it remembers the game's own last value and hands that back once the option is off.
	Grass = Terrain.Decoration (hidden property). Trees and bushes live in
	workspace.SpawnerZones.Foliage.<zone> (Tree*/Bush*/Fern* models; leaves are the non-Wood
	MeshParts), hidden locally through LocalTransparencyModifier - collisions are untouched.
	Rain/snow = ParticleEmitters in workspace.NoCollision.WeatherEffectArea.
	Screen effects: PlayerGui.DamageModule (SuppressionScreen, DamageScreen) and
	NoInsetGui.MainFrame.ScreenEffects (Flashbang + its FlashBangTemp clones, Visor/Mask/HelmetMask).
	Time of day lives in the world look (delta_look).
]]

return function(lib, win, tab)
	local RunService = game:GetService("RunService")
	local Lighting = game:GetService("Lighting")
	local flags = lib.live

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local function colorOf(flag, fallback)
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value end
		return fallback
	end

	local REMOVALS = {
		"Grass", "Tree leaves", "Trees", "Bushes & ferns", "Sky", "Clouds", "Fog & haze", "Rain & snow",
		"Shadows", "Bloom & sun rays", "Depth of field", "Color grading", "Hurt & low health", "Screen blur",
		"Camera shake", "Camera recoil", "Weapon recoil", "Suppression", "Flashbang", "Damage flash", "Visor & mask", "Mask breathing",
	}

	local g = tab:Group("Render", 1, 200)
	g:Checkbox("Fullbright", { default = false, flag = "R fullbright" }):AddColor({ default = rgb(190, 190, 190), flag = "R ambient color" })
	g:Slider("Brightness", { min = 0, max = 100, default = 40, suffix = "%", flag = "R brightness" })
	g:MultiDropdown("Removals", REMOVALS, {
		default = {},
		flag = "R removals",
		info = "Weapon recoil also keeps the bullets straight: the game shoots along the gun.",
	})

	---------------------------------------------------------------- property overrides

	local overrides = {}
	local frame = 0
	local function force(inst, prop, value)
		if not inst then return end
		local byInst = overrides[inst]
		if not byInst then
			byInst = {}
			overrides[inst] = byInst
		end
		local o = byInst[prop]
		local cur = inst[prop]
		if not o then
			o = { game = cur }
			byInst[prop] = o
		elseif cur ~= o.mine then
			o.game = cur
		end
		if cur ~= value then
			inst[prop] = value
			o.mine = inst[prop]
		else
			o.mine = cur
		end
		o.frame = frame
	end
	local function release(all)
		for inst, byInst in overrides do
			for prop, o in byInst do
				if all or o.frame ~= frame then
					pcall(function()
						if inst[prop] == o.mine then inst[prop] = o.game end
					end)
					byInst[prop] = nil
				end
			end
			if next(byInst) == nil then overrides[inst] = nil end
		end
	end
	local function effect(name) return Lighting:FindFirstChild(name) end

	---------------------------------------------------------------- hidden parts (LTM)

	-- kind -> { parts = {part = true}, conn }
	local hiders = {}
	local function foliage() return workspace:FindFirstChild("SpawnerZones") and workspace.SpawnerZones:FindFirstChild("Foliage") end
	local function wants(kind, part)
		local model = part:FindFirstAncestorOfClass("Model")
		local name = model and model.Name or ""
		if kind == "leaves" then return string.sub(name, 1, 4) == "Tree" and part.Material ~= Enum.Material.Wood end
		if kind == "trees" then return string.sub(name, 1, 4) == "Tree" end
		return string.sub(name, 1, 4) == "Bush" or string.sub(name, 1, 4) == "Fern"
	end
	local function setHidden(kind, on)
		local h = hiders[kind]
		local root = foliage()
		if on and not h and root then
			h = { parts = {} }
			hiders[kind] = h
			local function take(d)
				if d:IsA("BasePart") and wants(kind, d) then
					h.parts[d] = true
					d.LocalTransparencyModifier = 1
				end
			end
			for _, d in root:GetDescendants() do take(d) end
			h.conn = root.DescendantAdded:Connect(function(d) task.defer(take, d) end)
		elseif not on and h then
			h.conn:Disconnect()
			for d in h.parts do
				if d.Parent then d.LocalTransparencyModifier = 0 end
			end
			hiders[kind] = nil
			-- "Trees" off while "Tree leaves" stays on: hand the leaves back to that hider
			for k, other in hiders do
				for d in other.parts do
					if d.Parent then d.LocalTransparencyModifier = 1 end
				end
			end
		end
	end

	local grassOff = false
	local function setGrass(off)
		if off == grassOff then return end
		if pcall(sethiddenproperty, workspace.Terrain, "Decoration", not off) then grassOff = off end
	end

	local parkedSky
	local function setSky(off)
		if off and not parkedSky then
			local sky = Lighting:FindFirstChildOfClass("Sky")
			if sky then
				parkedSky = sky
				sky.Parent = nil
			end
		elseif not off and parkedSky then
			pcall(function() parkedSky.Parent = Lighting end)
			parkedSky = nil
		end
	end

	local weatherOff = {}
	local function setWeather(off)
		local area = workspace:FindFirstChild("NoCollision") and workspace.NoCollision:FindFirstChild("WeatherEffectArea")
		if off and area then
			for _, d in area:GetDescendants() do
				if d:IsA("ParticleEmitter") then force(d, "Enabled", false) end
			end
		end
	end

	---------------------------------------------------------------- shake & recoil
	-- Camera shake: every CameraShaker (explosions, bullet whiz, flashbang) hands its offset to
	-- a callback through :Update(); it keeps decaying normally, the camera just gets identity.
	-- Recoil: the FPS controller shoves three springs per shot (cameraRecoil = view kick,
	-- recoilRot/recoilPos = the gun, and with it the bullets). Their shove is an instance field,
	-- swapped per spring for one that drops the shove while the removal is on.
	local LocalPlayer = game:GetService("Players").LocalPlayer
	local RS = game:GetService("ReplicatedStorage")
	local env = getgenv()
	local removals = function() local r = flags["R removals"] return type(r) == "table" and r or {} end

	local Shaker, FPS
	pcall(function() Shaker = require(RS.Modules.CameraShaker) end)
	pcall(function() FPS = require(RS.Modules.FPS) end)
	local shakeOrig, shakeWrap
	if Shaker then
		shakeOrig = env.__delta_shake_orig or Shaker.Update
		env.__delta_shake_orig = shakeOrig
		shakeWrap = function(self, dt, ...)
			local cf = shakeOrig(self, dt, ...)
			if removals()["Camera shake"] then return CFrame.identity end
			return cf
		end
		Shaker.Update = shakeWrap
	end

	local ctrl
	local patched = {} -- spring -> its own shove
	local SPRINGS = { cameraRecoil = "Camera recoil", recoilRot = "Weapon recoil", recoilPos = "Weapon recoil" }
	local function patchSprings(c)
		local springs = type(c) == "table" and rawget(c, "springs")
		if type(springs) ~= "table" then return end
		for name, removal in SPRINGS do
			local sp = springs[name]
			if type(sp) == "table" and not patched[sp] then
				local own = rawget(sp, "shove")
				if type(own) == "function" then
					patched[sp] = own
					sp.shove = function(self, force, ...)
						if removals()[removal] then return end
						return own(self, force, ...)
					end
				end
			end
		end
	end
	local updOrig, updWrap
	if FPS and type(FPS.updateClient) == "function" then
		updOrig = env.__delta_fpsupdate_orig or FPS.updateClient
		env.__delta_fpsupdate_orig = updOrig
		updWrap = function(self, ...)
			if self ~= ctrl then
				ctrl = self
				env.__delta_fps_ctrl = self
				pcall(patchSprings, self)
			end
			return updOrig(self, ...)
		end
		FPS.updateClient = updWrap
	end

	---------------------------------------------------------------- frame

	local function step()
		frame += 1
		local r = flags["R removals"]
		if type(r) ~= "table" then r = {} end
		if flags["R fullbright"] then
			local amb = colorOf("R ambient color", rgb(190, 190, 190))
			force(Lighting, "Ambient", amb)
			force(Lighting, "OutdoorAmbient", amb)
			force(Lighting, "Brightness", 1 + (flags["R brightness"] or 40) / 100 * 3)
			force(Lighting, "ExposureCompensation", 0)
		end
		if r["Shadows"] or flags["R fullbright"] then force(Lighting, "GlobalShadows", false) end
		if r["Fog & haze"] then
			force(Lighting, "FogEnd", 1e6)
			force(Lighting, "FogStart", 1e6)
			local atm = Lighting:FindFirstChildOfClass("Atmosphere")
			force(atm, "Density", 0)
			force(atm, "Haze", 0)
			force(atm, "Glare", 0)
		end
		if r["Clouds"] then force(workspace.Terrain:FindFirstChildOfClass("Clouds"), "Enabled", false) end
		if r["Bloom & sun rays"] then
			force(effect("Bloom"), "Enabled", false)
			force(effect("Rays"), "Enabled", false)
		end
		if r["Depth of field"] then
			for _, n in { "ADS_DOF", "DDOF", "DepthOfFieldInteraction" } do force(effect(n), "Enabled", false) end
		end
		if r["Color grading"] then
			for _, n in { "AfterShade", "ColorCorrection", "PostEffects" } do force(effect(n), "Enabled", false) end
		end
		if r["Hurt & low health"] then
			force(effect("HurtEffect"), "Enabled", false)
			force(effect("LowHealthEffect"), "Enabled", false)
		end
		if r["Screen blur"] then
			force(effect("InventoryBlur"), "Enabled", false)
			force(effect("WaterBlur"), "Enabled", false)
		end
		local gui = LocalPlayer:FindFirstChild("PlayerGui")
		local dm = gui and gui:FindFirstChild("DamageModule")
		local se = gui and gui:FindFirstChild("NoInsetGui") and gui.NoInsetGui:FindFirstChild("MainFrame")
		se = se and se:FindFirstChild("ScreenEffects")
		if r["Suppression"] and dm then force(dm:FindFirstChild("SuppressionScreen"), "Visible", false) end
		if r["Damage flash"] and dm then force(dm:FindFirstChild("DamageScreen"), "Visible", false) end
		if se and r["Flashbang"] then
			for _, c in se:GetChildren() do
				if string.sub(c.Name, 1, 5) == "Flash" then
					force(c, "Visible", false)
					for _, snd in c:GetDescendants() do
						if snd:IsA("Sound") then force(snd, "Volume", 0) end
					end
				end
			end
		end
		if se and r["Mask breathing"] then
			for _, n in { "Visor", "Mask", "HelmetMask" } do
				local f = se:FindFirstChild(n)
				for _, snd in f and f:GetDescendants() or {} do
					if snd:IsA("Sound") then force(snd, "Volume", 0) end
				end
			end
		end
		if se and r["Visor & mask"] then
			for _, n in { "Visor", "Mask", "HelmetMask" } do force(se:FindFirstChild(n), "Visible", false) end
		end
		setWeather(r["Rain & snow"] == true)
		release(false)

		setGrass(r["Grass"] == true)
		setSky(r["Sky"] == true)
		setHidden("trees", r["Trees"] == true)
		setHidden("leaves", r["Tree leaves"] == true and not r["Trees"])
		setHidden("bushes", r["Bushes & ferns"] == true)
	end

	local stats = getgenv().__delta_stats
	RunService:BindToRenderStep("delta_render", Enum.RenderPriority.Last.Value + 10, function()
		local ok, err = pcall(step)
		if not ok then
			stats.errors += 1
			stats.last = "render: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_render")
		if Shaker and Shaker.Update == shakeWrap then Shaker.Update = shakeOrig end
		if FPS and FPS.updateClient == updWrap then FPS.updateClient = updOrig end
		for sp, own in patched do pcall(function() sp.shove = own end) end
		release(true)
		setGrass(false)
		setSky(false)
		for _, k in { "trees", "leaves", "bushes" } do setHidden(k, false) end
	end)
end
