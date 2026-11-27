--[[
	Project Delta chams (ported from the Fallen chams).

	Everything lives in the 3D world and is welded to the real body: no per-frame CFrame work.
	Visible layer = the real parts repainted locally (material, colour, texture; clothing and
	SurfaceAppearances parked) + Neon shells / ForceField masks / scrolling overlays for the looks
	Roblox has no material for. Through walls = opaque copies shrunk inside each part with one
	AlwaysOnTop Highlight per target; ghosts of limbs a ray sees are hidden.

	Targets: players and (optional) bots in workspace.AiZones.<zone>.
	Local: the gun viewmodel (Camera.ViewModel: arms + ViewModelClothing, weapon = .Item) and the
	first-person body (Camera.<name>: hands and sleeves) get the visible layer only.
]]

return function(lib, win, tab, localTab)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local HttpService = game:GetService("HttpService")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()
	local function colorOf(flag, fallback)
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value, 1 - (el.alpha or 1) end
		return fallback, 0
	end
	local function asset(path)
		local ok, id = pcall(getcustomasset, path)
		return ok and id or ""
	end

	local MASK = {}
	for _, n in { "hex", "grid", "scan", "stars" } do MASK[n] = asset("skeetlib/chams_" .. n .. "_mask.png") end
	local OVERLAY = {}
	for _, n in { "scan", "stripes", "stars", "hex" } do OVERLAY[n] = asset("skeetlib/fchams_" .. n .. ".png") end

	local NEON, FF = Enum.Material.Neon, Enum.Material.ForceField
	-- shells: { inflate per side in studs, transparency }
	local VISIBLE = {
		["Flat"] = { mat = Enum.Material.SmoothPlastic },
		["Glow"] = { mat = NEON, shells = { { 0.05, 0.62 }, { 0.14, 0.82 }, { 0.28, 0.93 } } },
		["Neon"] = { mat = NEON, whiten = 0.65, shells = { { 0.06, 0.4 }, { 0.17, 0.74 }, { 0.32, 0.9 } } },
		["Energy"] = { mat = FF, shells = { { 0.08, 0.72 } }, overlay = { tex = "stripes", studs = 3, speed = 2.6, whiten = 0.5 } },
		["Hologram"] = { mat = FF, mask = "scan", shells = { { 0.05, 0.86 } }, overlay = { tex = "scan", studs = 1.6, speed = 1.1, whiten = 0.35 }, flicker = true },
		["Wireframe"] = { mat = FF, mask = "grid", shells = { { 0.05, 0.9 } } },
		["Hex shield"] = { mat = FF, mask = "hex", shells = { { 0.08, 0.84 } }, overlay = { tex = "hex", studs = 2.2, speed = 0.3, whiten = 0.3 } },
		["Galaxy"] = { mat = FF, mask = "stars", shells = { { 0.06, 0.88 } }, overlay = { tex = "stars", studs = 3.5, speed = 0.18, whiten = 0.7 } },
		["Glass"] = { mat = Enum.Material.Glass, alpha = 0.45, refl = 0.25, shells = { { 0.03, 0.82 } } },
		["Chrome"] = { mat = Enum.Material.SmoothPlastic, refl = 1 },
		["Metal"] = { mat = Enum.Material.Foil, refl = 0.4 },
	}
	local VISIBLE_NAMES = { "Flat", "Glow", "Neon", "Energy", "Hologram", "Wireframe", "Hex shield", "Galaxy", "Glass", "Chrome", "Metal" }
	local HIDDEN_NAMES = { "Flat", "Glow", "Outline", "Pulse" }
	local MAX_SHELLS = 3

	---------------------------------------------------------------- menu

	local g = tab:Group("Chams", 2, 330)
	g:Enabled({ flag = "Chams enabled", default = false })
	g:Checkbox("Visible", { default = true, flag = "Chams visible" }):AddColor({ default = rgb(150, 200, 60), flag = "Chams visible color" })
	g:Dropdown("Visible material", VISIBLE_NAMES, { default = "Glow", flag = "Chams visible material" })
	g:Slider("Glow strength", { min = 0, max = 200, default = 100, suffix = "%", flag = "Chams glow" })
	g:Checkbox("Through walls", { default = true, flag = "Chams hidden" }):AddColor({ default = rgb(90, 130, 255), alpha = 0.35, flag = "Chams hidden color" })
	g:Dropdown("Hidden material", HIDDEN_NAMES, { default = "Glow", flag = "Chams hidden material" })
	g:Checkbox("Outline", { default = false, flag = "Chams outline" }):AddColor({ default = rgb(255, 255, 255), alpha = 0.2, flag = "Chams outline color" })
	g:Checkbox("Held item", { default = true, flag = "Chams items" })
	g:Dropdown("Animation", { "None", "Pulse", "Rainbow", "Breathe" }, { default = "None", flag = "Chams animation" })
	g:Slider("Animation speed", { min = 1, max = 100, default = 35, suffix = "%", flag = "Chams speed" })
	g:Checkbox("Bots", { default = false, flag = "Chams bots" })
	g:Slider("Max targets", { min = 1, max = 25, default = 10, flag = "Chams max players" })
	g:Slider("Max distance", { min = 50, max = 3000, step = 50, default = 800, suffix = "st", flag = "Chams max distance" })

	---------------------------------------------------------------- storage

	local folder = Instance.new("Folder")
	folder.Name = HttpService:GenerateGUID(false)
	folder.Parent = workspace

	local BODY = {
		"Head", "UpperTorso", "LowerTorso", "LeftUpperArm", "LeftLowerArm", "LeftHand", "RightUpperArm", "RightLowerArm", "RightHand",
		"LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "RightUpperLeg", "RightLowerLeg", "RightFoot",
	}
	-- one ray per limb group instead of per part
	local GROUP = {
		Head = "Head", UpperTorso = "Torso", LowerTorso = "Torso",
		LeftUpperArm = "LArm", LeftLowerArm = "LArm", LeftHand = "LArm",
		RightUpperArm = "RArm", RightLowerArm = "RArm", RightHand = "RArm",
		LeftUpperLeg = "LLeg", LeftLowerLeg = "LLeg", LeftFoot = "LLeg",
		RightUpperLeg = "RLeg", RightLowerLeg = "RLeg", RightFoot = "RLeg",
	}
	local PROBE2 = {
		Head = { "Head" }, Torso = { "UpperTorso", "LowerTorso" },
		LArm = { "LeftLowerArm", "LeftUpperArm" }, RArm = { "RightLowerArm", "RightUpperArm" },
		LLeg = { "LeftLowerLeg", "LeftUpperLeg" }, RLeg = { "RightLowerLeg", "RightUpperLeg" },
	}
	local PROBE = { Head = "Head", Torso = "UpperTorso", LArm = "LeftLowerArm", RArm = "RightLowerArm", LLeg = "LeftLowerLeg", RLeg = "RightLowerLeg" }

	-- which limb group a part belongs to: body parts by name, armor by the invisible limb-named
	-- reference part in the same armor model; held item by the right hand
	local function groupOf(char, part)
		if part.Parent == char and GROUP[part.Name] then return GROUP[part.Name], false end
		local node = part
		while node.Parent and node.Parent ~= char do node = node.Parent end
		if node:IsA("Model") then
			for _, d in node:GetDescendants() do
				if d:IsA("BasePart") and GROUP[d.Name] then return GROUP[d.Name], false end
			end
			if node.Name == "Hair" then return "Head", false end
			local h = char:FindFirstChild("Holding")
			local held = h and h:IsA("ObjectValue") and h.Value
			if held and node.Name == held.Name then return "RArm", true end
		end
		if node:IsA("Accessory") then return "Head", false end
		-- clothing / armor plates: the nearest limb
		local best, bestD = "Torso", math.huge
		for grp, probe in PROBE do
			local p = char:FindFirstChild(probe)
			if p then
				local d = (p.Position - part.Position).Magnitude
				if d < bestD then best, bestD = grp, d end
			end
		end
		return best, false
	end

	local function bare(src)
		local ok, c = pcall(function()
			local arch = src.Archivable
			src.Archivable = true
			local clone = src:Clone()
			src.Archivable = arch
			return clone
		end)
		if not ok or not c then return nil end
		for _, ch in c:GetChildren() do
			if not ch:IsA("DataModelMesh") then ch:Destroy() end
		end
		c.Anchored = false
		c.Massless = true
		c.CanCollide, c.CanQuery, c.CanTouch, c.CastShadow = false, false, false, false
		c.Reflectance = 0
		c.Transparency = 0
		c.LocalTransparencyModifier = 0
		if c:IsA("MeshPart") then c.TextureID = "" end
		local mesh = c:FindFirstChildWhichIsA("SpecialMesh")
		if mesh then mesh.TextureId = "" end
		return c
	end

	local function resize(clone, src, sizeOf)
		local size = src.Size
		local new = sizeOf(size)
		clone.Size = new
		local mesh = clone:FindFirstChildWhichIsA("SpecialMesh")
		local srcMesh = src:FindFirstChildWhichIsA("SpecialMesh")
		if mesh and srcMesh and srcMesh.MeshType == Enum.MeshType.FileMesh then
			mesh.Scale = srcMesh.Scale * Vector3.new(new.X / size.X, new.Y / size.Y, new.Z / size.Z)
		end
	end

	local function weld(clone, src, parent)
		clone.CFrame = src.CFrame
		local w = Instance.new("WeldConstraint")
		w.Part0, w.Part1 = src, clone
		w.Parent = clone
		clone.Parent = parent
	end

	---------------------------------------------------------------- painting the real parts

	local function record(part)
		local o = {
			Material = part.Material, Color = part.Color, Reflectance = part.Reflectance,
			Transparency = part.Transparency,
			TextureID = part:IsA("MeshPart") and part.TextureID or nil,
			parked = {}, painted = false,
		}
		return o
	end

	-- park things that draw over the part colour: SurfaceAppearance, decals/textures, mesh textures
	local function park(part, o)
		for _, ch in part:GetChildren() do
			if o.parked[ch] == nil then
				if ch:IsA("SurfaceAppearance") then
					o.parked[ch] = { "Parent", part }
					ch.Parent = nil
				elseif ch:IsA("Decal") then
					o.parked[ch] = { "Transparency", ch.Transparency }
					ch.Transparency = 1
				elseif ch:IsA("SpecialMesh") then
					o.parked[ch] = { "TextureId", ch.TextureId }
					ch.TextureId = ""
				end
			end
		end
	end

	local function restorePart(part, o)
		if not o.painted then return end
		for inst, v in o.parked do
			pcall(function() inst[v[1]] = v[2] end)
		end
		table.clear(o.parked)
		pcall(function()
			part.Material, part.Color, part.Reflectance = o.Material, o.Color, o.Reflectance
			-- the game owns Transparency; only undo a value we wrote
			if o.wroteT ~= nil and math.abs(part.Transparency - o.wroteT) < 1e-3 then part.Transparency = o.Transparency end
			if o.TextureID ~= nil then part.TextureID = o.TextureID end
		end)
		o.painted, o.wroteT, o.preset, o.col = false, nil, nil, nil
	end

	local function paintPart(part, o, preset, color, alpha)
		if o.wroteT ~= nil and math.abs(part.Transparency - o.wroteT) > 1e-3 then o.Transparency = part.Transparency end
		if not o.painted then park(part, o) end
		o.painted = true
		if o.preset ~= preset then
			o.preset = preset
			part.Material = preset.mat
			part.Reflectance = preset.refl or 0
			if o.TextureID ~= nil then part.TextureID = preset.mask and MASK[preset.mask] or "" end
		end
		if o.col ~= color then
			o.col = color
			part.Color = color
		end
		local t = math.clamp(math.max(o.Transparency, preset.alpha or 0) + alpha * (1 - o.Transparency), 0, 0.98)
		if o.wroteT == nil or math.abs(t - o.wroteT) > 1e-3 then
			part.Transparency = t
			o.wroteT = t
		end
	end

	---------------------------------------------------------------- per player

	local recs = {}
	local stepLocal, clearLocal

	local function addPart(rec, part)
		if rec.parts[part] then return end
		local grp, item = groupOf(rec.char, part)
		-- glow shells only on the 15 body parts and the held item: armor painted Neon glows by
		-- itself, and shells on every armor plate tripled the transparent overdraw
		local shellable = item or (part.Parent == rec.char and GROUP[part.Name] ~= nil)
		local e = { src = part, grp = grp, item = item, shellable = shellable, o = record(part), shells = {}, shellT = {} }
		-- ghost: same part shrunk inside itself, opaque, for the through-wall highlight
		local ghost = bare(part)
		if ghost then
			resize(ghost, part, function(s) return s * 0.9 end)
			ghost.Material = Enum.Material.SmoothPlastic
			ghost.Transparency = 1
			weld(ghost, part, rec.ghostModel)
			e.ghost = ghost
		end
		rec.parts[part] = e
	end

	local function track(rec, d)
		if rec.parts[d] or not d:IsA("BasePart") or d.Name == "HumanoidRootPart" then return end
		if d.Transparency >= 0.99 then
			-- reference/hidden parts; some become visible later (holstered items)
			if not rec.watch[d] then
				rec.watch[d] = d:GetPropertyChangedSignal("Transparency"):Connect(function()
					if d.Transparency < 0.99 and rec.watch[d] then
						rec.watch[d]:Disconnect()
						rec.watch[d] = nil
						addPart(rec, d)
					end
				end)
			end
			return
		end
		addPart(rec, d)
	end

	local function clothing(rec, painted)
		if rec.clothOn == painted then return end
		rec.clothOn = painted
		for _, c in rec.char:GetChildren() do
			local key = c:IsA("Shirt") and "ShirtTemplate" or c:IsA("Pants") and "PantsTemplate" or c:IsA("ShirtGraphic") and "Graphic" or nil
			if key then
				if painted and rec.cloth[c] == nil then
					rec.cloth[c] = c[key]
					c[key] = ""
				elseif not painted and rec.cloth[c] ~= nil then
					pcall(function() c[key] = rec.cloth[c] end)
					rec.cloth[c] = nil
				end
			end
		end
	end

	local function newRec(player, char)
		local rec = { player = player, char = char, parts = {}, watch = {}, cloth = {}, hidden = {} }
		rec.ghostModel = Instance.new("Model")
		rec.ghostModel.Name = "g"
		rec.ghostModel.Parent = folder
		rec.shellModel = Instance.new("Model")
		rec.shellModel.Name = "s"
		rec.shellModel.Parent = folder
		rec.hl = Instance.new("Highlight")
		rec.hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		rec.hl.Adornee = rec.ghostModel
		rec.hl.Enabled = false
		rec.hl.Parent = rec.ghostModel
		for _, d in char:GetDescendants() do track(rec, d) end
		rec.added = char.DescendantAdded:Connect(function(d) task.defer(track, rec, d) end)
		recs[player] = rec
		return rec
	end

	local function setShells(e, preset, glow)
		local list = preset and e.shellable and preset.shells or nil
		for i = 1, MAX_SHELLS do
			local spec = list and list[i]
			local s = e.shells[i]
			if spec and glow > 0 then
				if not s then
					s = bare(e.src)
					if not s then return end
					s.Material = NEON
					e.shells[i] = s
					e.shellSpec, e.shellC = nil, nil
					table.clear(e.shellT)
				end
				if s.Parent == nil or e.shellSpec ~= list then
					resize(s, e.src, function(sz) return sz + Vector3.new(spec[1], spec[1], spec[1]) * 2 end)
					if s.Parent == nil then weld(s, e.src, e.shellModel or e.parentModel) end
				end
			elseif s then
				s:Destroy()
				e.shells[i] = nil
				e.shellT[i] = nil
			end
		end
		e.shellSpec = list
		-- overlay textures live on the innermost shell
		local ov = preset and preset.overlay
		local host = e.shells[1]
		if ov and host then
			if not e.overlays or e.overlayHost ~= host then
				e.overlays = {}
				e.overlayHost = host
				for _, face in Enum.NormalId:GetEnumItems() do
					local t = Instance.new("Texture")
					t.Face = face
					t.Parent = host
					table.insert(e.overlays, t)
				end
			end
			for _, t in e.overlays do
				t.Texture = OVERLAY[ov.tex]
				t.StudsPerTileU, t.StudsPerTileV = ov.studs, ov.studs
			end
		elseif e.overlays then
			for _, t in e.overlays do t:Destroy() end
			e.overlays, e.overlayHost = nil, nil
		end
	end

	local function clearVisible(rec)
		for part, e in rec.parts do
			restorePart(part, e.o)
			if e.shells[1] then setShells(e, nil, 0) end
			e.vpreset = nil
		end
		clothing(rec, false)
	end

	local function dropRec(rec)
		clearVisible(rec)
		for _, c in rec.watch do c:Disconnect() end
		if rec.added then rec.added:Disconnect() end
		rec.ghostModel:Destroy()
		rec.shellModel:Destroy()
		recs[rec.player] = nil
	end

	---------------------------------------------------------------- visibility rays

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = true
	local seeThrough = {}

	local function refreshFilter(cam)
		local list = { cam, folder }
		for _, p in Players:GetPlayers() do
			if p.Character then table.insert(list, p.Character) end
		end
		for inst in seeThrough do
			if inst.Parent then table.insert(list, inst) else seeThrough[inst] = nil end
		end
		rayParams.FilterDescendantsInstances = list
	end

	local function blocked(camPos, pos)
		local dir = pos - camPos
		for _ = 1, 4 do
			local hit = workspace:Raycast(camPos, dir, rayParams)
			if not hit then return false end
			local inst = hit.Instance
			if inst.Transparency < 0.6 and inst.Material ~= Enum.Material.Glass then return true end
			seeThrough[inst] = true
			rayParams:AddToFilter(inst)
		end
		return false
	end


	---------------------------------------------------------------- local chams

	local lg = (localTab or tab):Group("Local chams", 2, 170)
	lg:Enabled({ flag = "Local enabled", default = false })
	lg:Checkbox("Arms", { default = true, flag = "Local arms" }):AddColor({ default = rgb(120, 170, 255), alpha = 0.2, flag = "Local arms color" })
	lg:Dropdown("Arms material", VISIBLE_NAMES, { default = "Glow", flag = "Local arms material" })
	lg:Checkbox("Weapon", { default = true, flag = "Local weapon" }):AddColor({ default = rgb(255, 120, 200), alpha = 0.1, flag = "Local weapon color" })
	lg:Dropdown("Weapon material", VISIBLE_NAMES, { default = "Hex shield", flag = "Local weapon material" })
	lg:Slider("Glow strength", { min = 0, max = 200, default = 60, suffix = "%", flag = "Local glow" })

	local localModel = Instance.new("Model")
	localModel.Name = "l"
	localModel.Parent = folder
	local lparts = {} -- part -> entry
	local lclothes = {} -- Shirt -> parked template
	local nextLocalScan = 0
	local ARM_PARTS = { LeftUpperArm = true, LeftLowerArm = true, LeftHand = true, RightUpperArm = true, RightLowerArm = true, RightHand = true }
	local localWant, localModels = {}, {}

	local function dropLocal(part, e)
		restorePart(part, e.o)
		setShells(e, nil, 0)
		lparts[part] = nil
	end

	-- which local parts are arms / weapon right now
	local function scanLocal(cam)
		local want = {}
		local models = {}
		local vm = cam:FindFirstChild("ViewModel")
		if vm then
			table.insert(models, vm)
			local item = vm:FindFirstChild("Item")
			for _, d in vm:GetDescendants() do
				if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" and d.Name ~= "FakeCamera" then
					if item and d:IsDescendantOf(item) then
						want[d] = "weapon"
					elseif ARM_PARTS[d.Name] or not item then
						want[d] = ARM_PARTS[d.Name] and "arms" or (d.Parent ~= vm and d.Parent:GetAttribute("ItemType") and "arms") or "weapon"
					else
						want[d] = "arms"
					end
				end
			end
		end
		local body = cam:FindFirstChild(LocalPlayer.Name)
		if body then
			table.insert(models, body)
			for _, d in body:GetDescendants() do
				if d:IsA("BasePart") and d.Transparency < 0.99 then
					if d.Parent == body then
						if ARM_PARTS[d.Name] then want[d] = "arms" end
					else
						local grp = groupOf(body, d)
						if grp == "LArm" or grp == "RArm" then want[d] = "arms" end
					end
				end
			end
		end
		return want, models
	end

	function stepLocal(now)
		local on = flags["Local enabled"]
		if on and now >= nextLocalScan then
			nextLocalScan = now + 0.25
			localWant, localModels = scanLocal(workspace.CurrentCamera)
		elseif not on then
			localWant, localModels = {}, {}
		end
		local glow = (flags["Local glow"] or 60) / 100
		local conf = {}
		if flags["Local arms"] then
			local c, a = colorOf("Local arms color", rgb(120, 170, 255))
			conf.arms = { VISIBLE[flags["Local arms material"]] or VISIBLE.Glow, c, a }
		end
		if flags["Local weapon"] then
			local c, a = colorOf("Local weapon color", rgb(255, 120, 200))
			conf.weapon = { VISIBLE[flags["Local weapon material"]] or VISIBLE.Glow, c, a }
		end
		for part, e in lparts do
			local kind = localWant[part]
			if not part.Parent or not kind or not conf[kind] then dropLocal(part, e) end
		end
		for part, kind in localWant do
			local c = conf[kind]
			if not c or not part.Parent then continue end
			local e = lparts[part]
			if not e then
				e = { src = part, o = record(part), shells = {}, shellT = {}, shellable = true, shellModel = localModel }
				lparts[part] = e
			end
			local preset, col, alpha = c[1], c[2], c[3]
			local vcol = preset.whiten and col:Lerp(WHITE, preset.whiten) or col
			paintPart(part, e.o, preset, vcol, alpha)
			if e.vpreset ~= preset or e.glowOn ~= (glow > 0) then
				e.vpreset, e.glowOn = preset, glow > 0
				setShells(e, preset, glow)
			end
			if preset.shells and glow > 0 then
				local hide = part.Transparency >= 0.99
				for si, spec in preset.shells do
					local s = e.shells[si]
					if s then
						if s.Color ~= col then s.Color = col end
						local t = hide and 1 or math.clamp(1 - (1 - spec[2]) * (1 - alpha) * glow, 0, 1)
						if e.shellT[si] ~= t then
							e.shellT[si] = t
							s.Transparency = t
						end
					end
				end
				local ov = preset.overlay
				if ov and e.overlays then
					local oc = col:Lerp(WHITE, ov.whiten or 0)
					local off = (now * ov.speed) % ov.studs
					for _, t in e.overlays do
						t.Color3 = oc
						t.OffsetStudsV = off
						t.Transparency = hide and 1 or alpha
					end
				end
			end
		end
		-- a Shirt texture draws over painted sleeves
		local painting = on and conf.arms ~= nil
		if painting then
			for _, model in localModels do
				for _, c in model:GetChildren() do
					if c:IsA("Shirt") and lclothes[c] == nil then
						lclothes[c] = c.ShirtTemplate
						c.ShirtTemplate = ""
					end
				end
			end
		else
			for c, tpl in lclothes do
				pcall(function() c.ShirtTemplate = tpl end)
				lclothes[c] = nil
			end
		end
	end

	function clearLocal()
		for part, e in lparts do dropLocal(part, e) end
		for c, tpl in lclothes do
			pcall(function() c.ShirtTemplate = tpl end)
			lclothes[c] = nil
		end
	end

	---------------------------------------------------------------- frame

	local function animate(color, now, phase)
		local mode = flags["Chams animation"]
		if mode == nil or mode == "None" then return color end
		local t = now * (flags["Chams speed"] or 35) / 100 * 4 + phase
		if mode == "Rainbow" then
			local _, s, v = color:ToHSV()
			return Color3.fromHSV((t * 0.25) % 1, math.max(s, 0.6), math.max(v, 0.8))
		elseif mode == "Pulse" then
			return color:Lerp(WHITE, (0.5 + 0.5 * math.sin(t * 3)) * 0.55)
		end
		return color:Lerp(BLACK, (0.5 + 0.5 * math.sin(t * 1.6)) * 0.7)
	end

	local function alive(char)
		local hum = char:FindFirstChildOfClass("Humanoid")
		return hum ~= nil and hum.Health > 0
	end

	local lastFilter = 0
	local frameNo = 0
	local bots, lastBots = {}, 0
	local function step()
		frameNo += 1
		local now = os.clock()
		local cam = workspace.CurrentCamera
		local camPos = cam.CFrame.Position
		if now - lastFilter > 0.5 then
			lastFilter = now
			refreshFilter(cam)
		end

		local on = flags["Chams enabled"]
		local visOn, hidOn = flags["Chams visible"], flags["Chams hidden"]
		local vpreset = VISIBLE[flags["Chams visible material"]] or VISIBLE.Glow
		local hmode = flags["Chams hidden material"] or "Glow"
		local vc, va = colorOf("Chams visible color", rgb(150, 200, 60))
		local hc, ha = colorOf("Chams hidden color", rgb(90, 130, 255))
		local oc, oa = colorOf("Chams outline color", WHITE)
		local glow = (flags["Chams glow"] or 100) / 100
		local items = flags["Chams items"]
		local maxDist = flags["Chams max distance"] or 800

		local list = {}
		if on then
			local function consider(key, char)
				local root = char and char:FindFirstChild("HumanoidRootPart")
				if root and alive(char) then
					local d = (root.Position - camPos).Magnitude
					if d <= maxDist then table.insert(list, { p = key, char = char, d = d }) end
				end
			end
			for _, p in Players:GetPlayers() do
				if p ~= LocalPlayer then consider(p, p.Character) end
			end
			if flags["Chams bots"] then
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
					if m.Parent then consider(m, m) end
				end
			end
			-- targets that already have chams get a 20% distance bonus in the ranking:
			-- re-sorting at the edge of the limit used to rebuild them every few frames (flicker)
			table.sort(list, function(a, b)
				local ka, kb = recs[a.p] ~= nil, recs[b.p] ~= nil
				local da, db = a.d * (ka and 0.8 or 1), b.d * (kb and 0.8 or 1)
				return da < db
			end)
		end

		local active = {}
		local phase = 0
		for i = 1, math.min(#list, flags["Chams max players"] or 10) do
			local entry = list[i]
			local rec = recs[entry.p]
			if rec and rec.char ~= entry.char then dropRec(rec) rec = nil end
			rec = rec or newRec(entry.p, entry.char)
			active[rec] = true
			phase += 0.7
			local char = entry.char

			-- every frame, two points per limb, no hysteresis: the through-wall layer switches in the
			-- same frame the limb goes behind cover (a limb counts as seen if either point is seen)
			local hidden = {}
			if hidOn then
				for grp, probes in PROBE2 do
					local any, seenOne = false, false
					for _, name in probes do
						local part = char:FindFirstChild(name)
						if part then
							any = true
							if not blocked(camPos, part.Position) then
								seenOne = true
								break
							end
						end
					end
					if any then hidden[grp] = not seenOne end
				end
			end

			local vcol = animate(vc, now, phase)
			if vpreset.whiten then vcol = vcol:Lerp(WHITE, vpreset.whiten) end
			local shellCol = animate(vc, now, phase)
			local flicker = vpreset.flicker and (0.82 + 0.18 * math.sin(now * 23 + phase) * math.sin(now * 7.3)) or 1

			-- full pass (property reads, repaint, shell setup) 4x a second, staggered per player;
			-- frames in between only touch what changes: ghosts, and shells while animating
			local settingsKey = tostring(vpreset) .. tostring(vc) .. va .. glow .. tostring(visOn) .. tostring(items)
			local full = now >= (rec.nextFull or 0) or rec.settingsKey ~= settingsKey
			if full then
				rec.nextFull = now + 0.25 + (i % 4) * 0.02
				rec.settingsKey = settingsKey
			end
			local live = flags["Chams animation"] ~= "None" or vpreset.flicker or vpreset.overlay ~= nil

			if visOn then clothing(rec, true) end
			for part, e in rec.parts do
				if full then
					if not part.Parent then
						restorePart(part, e.o)
						if e.ghost then e.ghost:Destroy() end
						for _, s in e.shells do s:Destroy() end
						rec.parts[part] = nil
						continue
					end
					e.shellModel = rec.shellModel
					e.seen = part.Transparency < 0.99
				end
				local wanted = items or not e.item
				local seen = e.seen ~= false

				-- visible layer
				if visOn and wanted then
					if full then
						paintPart(part, e.o, vpreset, vcol, va)
						if e.vpreset ~= vpreset or e.glowOn ~= (glow > 0) then
							e.vpreset, e.glowOn = vpreset, glow > 0
							setShells(e, vpreset, glow)
						end
					elseif live and e.o.col ~= vcol then
						e.o.col = vcol
						part.Color = vcol
					end
					local shells = vpreset.shells
					if (full or live) and shells and glow > 0 and e.shells[1] then
						local hideShells = not seen
						local recolor = e.shellC ~= shellCol
						e.shellC = shellCol
						for si, spec in shells do
							local s = e.shells[si]
							if s then
								local t = hideShells and 1 or math.clamp(1 - (1 - spec[2]) * (1 - va) * glow * flicker, 0, 1)
								if recolor then s.Color = shellCol end
								local last = e.shellT[si]
								if last == nil or math.abs(last - t) > 2e-3 then
									e.shellT[si] = t
									s.Transparency = t
								end
							end
						end
						local ov = vpreset.overlay
						if ov and e.overlays then
							local col = shellCol:Lerp(WHITE, ov.whiten or 0)
							local off = (now * ov.speed) % ov.studs
							for _, t in e.overlays do
								t.Color3 = col
								t.OffsetStudsV = off
								t.Transparency = hideShells and 1 or va
							end
						end
					end
				elseif full and (e.o.painted or e.shells[1]) then
					restorePart(part, e.o)
					setShells(e, nil, 0)
					e.vpreset = nil
				end

				-- through-wall ghost: opaque only while its limb is blocked
				if e.ghost then
					local show = hidOn and wanted and seen and hidden[e.grp] == true
					local t = show and 0 or 1
					if e.ghostT ~= t then
						e.ghostT = t
						e.ghost.Transparency = t
					end
				end
			end
			if not visOn then clothing(rec, false) end

			-- one highlight per player: fill = through-wall look, outline = optional outline
			local hl = rec.hl
			local hcol = animate(hc, now, phase)
			local fillT, outT, outC = 1, 1, oc
			if hidOn then
				if hmode == "Flat" then
					fillT = ha
				elseif hmode == "Glow" then
					fillT = 0.25 + ha * 0.75
					outT, outC = ha * 0.5, hcol:Lerp(WHITE, 0.35)
				elseif hmode == "Outline" then
					outT, outC = ha, hcol
				elseif hmode == "Pulse" then
					fillT = ha + (1 - ha) * (0.5 + 0.5 * math.sin(now * 5 + phase)) * 0.7
				end
			end
			if flags["Chams outline"] then outT, outC = oa, animate(oc, now, phase) end
			hl.FillColor, hl.FillTransparency = hcol, fillT
			hl.OutlineColor, hl.OutlineTransparency = outC, outT
			hl.Enabled = hidOn or flags["Chams outline"] == true
			-- outline-only mode wants the whole silhouette, not just blocked limbs
			if flags["Chams outline"] and not hidOn then
				for _, e in rec.parts do
					if e.ghost and e.ghostT ~= 0 and e.src.Transparency < 0.99 then
						e.ghostT = 0
						e.ghost.Transparency = 0
					end
				end
			end
		end

		for p, rec in recs do
			if not active[rec] then dropRec(rec) end
		end
		stepLocal(now)
	end

	local stats = getgenv().__delta_stats
	RunService:BindToRenderStep("delta_chams", Enum.RenderPriority.Camera.Value + 7, function()
		local t0 = os.clock()
		local ok, err = pcall(step)
		stats.chams = os.clock() - t0
		if not ok then
			stats.errors += 1
			stats.last = "chams: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_chams")
		for _, rec in recs do dropRec(rec) end
		clearLocal()
		folder:Destroy()
	end)
end
