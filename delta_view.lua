--[[
	Project Delta view tab: pixel crosshair editor, FOV, viewmodel offset, aspect ratio.

	Crosshair: an N x N pixel canvas in the menu (LMB paints, LMB on a lit pixel erases while
	dragging, RMB erases one). Saved designs live in skeetlib/delta_crosshairs.json, the current
	one is a config entry ("Cross pixels" = "N:0101..."). On screen each row of lit pixels is one
	thick Drawing line, so it can spin.

	FOV / aspect ratio are applied after the game's camera and viewmodel pass (Camera + 1, measured; ours runs at + 5) and taken back at the
	start of the next frame, so the game never reads our values back. Aspect ratio scales the
	camera's up axis: only the 3D picture stretches, the UI and the overlay stay as they are.
	Viewmodel: Camera.ViewModel is re-placed by the game every frame from the camera (relative
	offsets inside it stay), so moving it after the game's pass never compounds.
]]

return function(lib, win, tab)
	local RunService = game:GetService("RunService")
	local HttpService = game:GetService("HttpService")
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = Players.LocalPlayer
	local flags = lib.live
	local C = lib.colors

	local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
	local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()
	local function colorOf(flag, fallback)
		local el = lib.elements[flag]
		if el and typeof(el.value) == "Color3" then return el.value, el.alpha or 1 end
		return fallback, 1
	end

	---------------------------------------------------------------- crosshair patterns

	-- built-ins are functions of the canvas size N (odd) returning a set of "x,y"
	local function shape(fn)
		return function(N)
			local set, c = {}, (N - 1) / 2
			for y = 0, N - 1 do
				for x = 0, N - 1 do
					if fn(x - c, y - c, c) then set[x .. "," .. y] = true end
				end
			end
			return set
		end
	end
	local BUILTIN = {
		["Classic"] = shape(function(x, y, c) return (x == 0 and math.abs(y) >= 3 and math.abs(y) <= 3 + math.floor(c / 2)) or (y == 0 and math.abs(x) >= 3 and math.abs(x) <= 3 + math.floor(c / 2)) end),
		["Classic + dot"] = shape(function(x, y, c) return (x == 0 and y == 0) or (x == 0 and math.abs(y) >= 3 and math.abs(y) <= 3 + math.floor(c / 2)) or (y == 0 and math.abs(x) >= 3 and math.abs(x) <= 3 + math.floor(c / 2)) end),
		["Plus"] = shape(function(x, y, c) return (x == 0 and math.abs(y) <= 2) or (y == 0 and math.abs(x) <= 2) end),
		["Dot"] = shape(function(x, y) return math.abs(x) <= 0 and math.abs(y) <= 0 end),
		["Big dot"] = shape(function(x, y) return x * x + y * y <= 2 end),
		["Circle"] = shape(function(x, y, c) local r = math.min(c, 5) local d = math.sqrt(x * x + y * y) return math.abs(d - r) < 0.5 end),
		["Circle + dot"] = shape(function(x, y, c) local r = math.min(c, 5) local d = math.sqrt(x * x + y * y) return math.abs(d - r) < 0.5 or (x == 0 and y == 0) end),
		["X"] = shape(function(x, y, c) return math.abs(x) == math.abs(y) and math.abs(x) >= 2 and math.abs(x) <= math.min(c, 5) end),
		["T"] = shape(function(x, y, c) return (y == 0 and math.abs(x) >= 3 and math.abs(x) <= 3 + math.floor(c / 2)) or (x == 0 and y >= 3 and y <= 3 + math.floor(c / 2)) end),
		["Chevron"] = shape(function(x, y, c) return y >= 1 and y <= math.min(c, 4) and math.abs(x) == y end),
		["Square"] = shape(function(x, y, c) local r = math.min(c, 4) return (math.abs(x) == r and math.abs(y) <= r) or (math.abs(y) == r and math.abs(x) <= r) end),
		["Brackets"] = shape(function(x, y, c) local r = math.min(c, 5) return (math.abs(x) == r and math.abs(y) <= 2) or (math.abs(y) <= 2 and math.abs(x) == r) or (math.abs(y) == 2 and math.abs(x) >= r - 1 and math.abs(x) <= r) end),
	}
	local BUILTIN_NAMES = { "Classic", "Classic + dot", "Plus", "Dot", "Big dot", "Circle", "Circle + dot", "X", "T", "Chevron", "Square", "Brackets" }

	local STORE = "skeetlib/delta_crosshairs.json"
	local saved = {}
	pcall(function() saved = HttpService:JSONDecode(readfile(STORE)) end)
	if type(saved) ~= "table" then saved = {} end
	local function persist() pcall(writefile, STORE, HttpService:JSONEncode(saved)) end

	-- current design
	local N = 15
	local cells = {} -- "x,y" -> true
	local function encode()
		local b = table.create(N * N, "0")
		for k in cells do
			local x, y = string.match(k, "^(%d+),(%d+)$")
			b[tonumber(y) * N + tonumber(x) + 1] = "1"
		end
		return N .. ":" .. table.concat(b)
	end
	local function decode(s)
		local n, bits = string.match(tostring(s), "^(%d+):([01]+)$")
		n = tonumber(n)
		if not n or #bits ~= n * n then return nil end
		local set = {}
		for i = 1, #bits do
			if string.sub(bits, i, i) == "1" then set[((i - 1) % n) .. "," .. math.floor((i - 1) / n)] = true end
		end
		return n, set
	end

	---------------------------------------------------------------- menu

	local cross = tab:Group("Crosshair", 1, 506)
	cross:Enabled({ flag = "Cross enabled", default = false })
	cross:Label("Color"):AddColor({ default = rgb(120, 255, 120), flag = "Cross color" })
	cross:Checkbox("Outline", { default = true, flag = "Cross outline" }):AddColor({ default = BLACK, alpha = 0.85, flag = "Cross outline color" })
	local function presetNames()
		local out = table.clone(BUILTIN_NAMES)
		local mine = {}
		for name in saved do table.insert(mine, name) end
		table.sort(mine)
		for _, name in mine do table.insert(out, "* " .. name) end
		return out
	end
	local presetList
	cross:Slider("Pixel size", { min = 1, max = 8, default = 2, suffix = "px", flag = "Cross scale" })
	cross:Checkbox("Spin", { default = false, flag = "Cross spin" })
	cross:Slider("Spin speed", { min = 5, max = 720, step = 5, default = 180, suffix = "°/s", flag = "Cross spin speed" })
	cross:Checkbox("Hide while aiming", { default = true, flag = "Cross hide aim" })

	-- editor
	local editor = cross:_row(30)
	local canvas = Instance.new("Frame")
	canvas.BorderSizePixel = 0
	canvas.BackgroundColor3 = C.outer or Color3.fromRGB(12, 12, 12)
	canvas.Position = UDim2.fromOffset(42, 4)
	canvas.ZIndex = 6
	canvas.Active = true
	canvas.Parent = editor.row
	local frames = {}
	local cellPx = 10
	local function paintCell(k)
		local f = frames[k]
		if f then f.BackgroundColor3 = cells[k] and lib.accent or Color3.fromRGB(38, 38, 38) end
	end
	local function buildCanvas()
		for _, f in frames do f:Destroy() end
		table.clear(frames)
		cellPx = math.max(4, math.floor(159 / N))
		local side = cellPx * N + 1
		canvas.Size = UDim2.fromOffset(side, side)
		local mid = (N - 1) / 2
		for y = 0, N - 1 do
			for x = 0, N - 1 do
				local f = Instance.new("Frame")
				f.BorderSizePixel = 0
				f.Position = UDim2.fromOffset(1 + x * cellPx, 1 + y * cellPx)
				f.Size = UDim2.fromOffset(cellPx - 1, cellPx - 1)
				f.ZIndex = 7
				f.Parent = canvas
				local k = x .. "," .. y
				frames[k] = f
				paintCell(k)
				if x == mid and y == mid then
					local m = Instance.new("UIStroke")
					m.Color = Color3.fromRGB(90, 90, 90)
					m.Thickness = 1
					m.Parent = f
				end
			end
		end
		editor.height = side + 10
		editor.row.Size = UDim2.new(1, 0, 0, editor.height)
		cross:_relayout()
	end

	local crossEl, sizeSlider -- defined below
	local function changed()
		if crossEl then crossEl.value = encode() end
		if lib.markDirty then lib.markDirty() end
	end
	local function setDesign(n, set)
		N, cells = n, set
		buildCanvas()
		if sizeSlider and sizeSlider.value ~= n then sizeSlider:Set(n) end
		changed()
	end
	local function resize(n)
		if n == N then return end
		local shift = (n - N) / 2
		local set = {}
		for k in cells do
			local x, y = string.match(k, "^(%d+),(%d+)$")
			x, y = tonumber(x) + shift, tonumber(y) + shift
			if x >= 0 and y >= 0 and x < n and y < n then set[x .. "," .. y] = true end
		end
		setDesign(n, set)
	end

	local mirror
	local function cellAt(m)
		local p = (m - canvas.AbsolutePosition) / (canvas.AbsoluteSize.X / (cellPx * N + 1)) - Vector2.new(1, 1)
		local x, y = math.floor(p.X / cellPx), math.floor(p.Y / cellPx)
		if x < 0 or y < 0 or x >= N or y >= N then return nil end
		return x, y
	end
	local function setCell(x, y, on)
		local list = { { x, y } }
		if mirror and mirror:Get() then
			list = { { x, y }, { N - 1 - x, y }, { x, N - 1 - y }, { N - 1 - x, N - 1 - y } }
		end
		for _, c in list do
			local k = c[1] .. "," .. c[2]
			if (cells[k] == true) ~= on then
				cells[k] = on or nil
				paintCell(k)
			end
		end
		changed()
	end
	cross:_click(canvas, 10, function(button)
		local x, y = cellAt(win:_mouse())
		if not x then return end
		if button == "right" then
			setCell(x, y, false)
			return
		end
		local value = not cells[x .. "," .. y]
		setCell(x, y, value)
		win.active = {
			move = function(m)
				local cx, cy = cellAt(m)
				if cx then setCell(cx, cy, value) end
			end,
		}
	end)
	win:_tip(canvas, "LMB draw, drag to paint · RMB erase", cross.clip)

	sizeSlider = cross:Slider("Canvas size", {
		min = 5, max = 31, step = 2, default = 15,
		format = function(v) return v .. "x" .. v end,
		callback = function(v) resize(v) end,
	})
	mirror = cross:Checkbox("Mirror while drawing", { default = true, flag = "Cross mirror" })
	presetList = cross:Dropdown("Preset", presetNames(), {
		default = "Classic",
		callback = function(name)
			if type(name) ~= "string" then return end
			local mine = string.match(name, "^%* (.+)$")
			if mine then
				local n, set = decode(saved[mine])
				if n then setDesign(n, set) end
			elseif BUILTIN[name] then
				setDesign(N, BUILTIN[name](N))
			end
		end,
	})
	cross:Button("Clear canvas", function() setDesign(N, {}) end)
	local nameBox = cross:Textbox(nil, { placeholder = "Crosshair name" })
	cross:Button("Save crosshair", function()
		local name = string.gsub(nameBox:Get() or "", "[^%w%-_ ]", "")
		if name == "" then return lib:Log("Type a name for the crosshair") end
		saved[name] = encode()
		persist()
		presetList:SetItems(presetNames())
		lib:Log("Saved crosshair \"" .. name .. "\"")
		nameBox:Set("")
	end)
	cross:Button("Delete crosshair", function()
		local name = string.match(tostring(presetList:Get()), "^%* (.+)$")
		if not name then return lib:Log("Pick one of your saved crosshairs (marked *)") end
		saved[name] = nil
		persist()
		presetList:SetItems(presetNames())
		presetList:Set("Classic")
	end, { danger = true, confirm = 2 })

	-- the design itself is a config entry
	crossEl = {
		value = "",
		Set = function(self, v)
			local n, set = decode(v)
			if n then setDesign(n, set) end
		end,
	}
	lib.elements["Cross pixels"] = crossEl
	setDesign(15, BUILTIN.Classic(15))

	---------------------------------------------------------------- view menu

	local view = tab:Group("View", 2, 330)
	view:Checkbox("Field of view", { default = false, flag = "FOV enabled" })
	view:Slider("FOV", { min = 50, max = 120, default = 90, suffix = "°", flag = "FOV value" })
	view:Checkbox("Keep aim zoom", { default = true, flag = "FOV keep zoom", info = "Scopes and aiming still zoom in, in proportion to your FOV." })
	local _, zoomBind = view:Checkbox("Zoom", { default = false, flag = "Zoom enabled" })
		:AddKeybind({ default = { "B" }, mode = "On hotkey", flag = "Zoom key" })
	view:Slider("Zoom amount", {
		min = 10, max = 90, default = 50, suffix = "%", flag = "Zoom amount",
		format = function(v) return string.format("%d%% = x%.1f", v, 1 / (1 - v / 100)) end,
	})
	view:Slider("Zoom smoothing", { min = 0, max = 100, default = 60, suffix = "%", flag = "Zoom speed", info = "0 = instant." })
	view:Checkbox("Viewmodel offset", { default = false, flag = "VM enabled" })
	view:Slider("Offset X", { min = -3, max = 3, step = 0.05, default = 0.3, suffix = "st", flag = "VM x" })
	view:Slider("Offset Y", { min = -3, max = 3, step = 0.05, default = -0.15, suffix = "st", flag = "VM y" })
	view:Slider("Offset Z", { min = -3, max = 3, step = 0.05, default = 0.4, suffix = "st", flag = "VM z" })
	view:Slider("Roll", { min = -45, max = 45, default = 0, suffix = "°", flag = "VM roll" })
	view:Checkbox("Center while aiming", { default = true, flag = "VM aim reset", info = "Eases the offset away while you aim, so the sights line up." })

	local RATIOS = {
		{ 1, "1:1" }, { 5 / 4, "5:4" }, { 4 / 3, "4:3" }, { 3 / 2, "3:2" }, { 16 / 10, "16:10" },
		{ 5 / 3, "5:3" }, { 16 / 9, "16:9" }, { 21 / 9, "21:9" }, { 32 / 9, "32:9" },
	}
	local function native()
		local vp = workspace.CurrentCamera.ViewportSize
		return vp.Y > 0 and vp.X / vp.Y or 16 / 9
	end
	local function ratioName(v)
		local r = native() * v / 100
		for _, e in RATIOS do
			if math.abs(r - e[1]) < 0.012 then return e[2] end
		end
		return string.format("%.2f:1", r)
	end
	view:Checkbox("Aspect ratio", { default = false, flag = "Aspect enabled", info = "Stretched resolution like in CS: only the 3D picture is stretched, the HUD stays sharp." })
	view:Slider("Ratio", {
		min = 50, max = 150, default = 75, flag = "Aspect value",
		format = function(v) return v .. "% = " .. ratioName(v) end,
	})
	local _, tpBind = view:Checkbox("Third person", { default = false, flag = "TP enabled" })
		:AddKeybind({ default = { "V" }, mode = "Toggle", flag = "TP key" })
	view:Slider("Distance", { min = 3, max = 30, step = 0.5, default = 9, suffix = "st", flag = "TP distance" })
	view:Slider("Side offset", { min = -4, max = 4, step = 0.1, default = 0, suffix = "st", flag = "TP side", info = "Shifts the camera over a shoulder. 0 keeps your aim exactly on the crosshair." })

	---------------------------------------------------------------- crosshair drawing

	local lines, outs = {}, {}
	local function line(list, i, z)
		local d = list[i]
		if not d then
			d = Drawing.new("Line")
			d.ZIndex = z
			d.Visible = false
			list[i] = d
		end
		return d
	end
	local shownCount = 0
	local runsKey, runs = nil, {}
	local function buildRuns()
		local key = encode()
		if key == runsKey then return end
		runsKey = key
		table.clear(runs)
		local mid = (N - 1) / 2
		for y = 0, N - 1 do
			local x = 0
			while x < N do
				if cells[x .. "," .. y] then
					local x0 = x
					while x + 1 < N and cells[(x + 1) .. "," .. y] do x += 1 end
					table.insert(runs, { x0 - mid - 0.5, x - mid + 0.5, y - mid })
				end
				x += 1
			end
		end
	end

	local aimingVar
	local function aiming()
		if not aimingVar then
			local rsp = ReplicatedStorage:FindFirstChild("Players")
			local me = rsp and rsp:FindFirstChild(LocalPlayer.Name)
			aimingVar = me and me:FindFirstChild("Status") and me.Status:FindFirstChild("GameplayVariables")
		end
		return aimingVar and aimingVar:GetAttribute("Aiming") == true
	end

	local angle = 0
	local function stepCrosshair(dt)
		local vpc = workspace.CurrentCamera.ViewportSize / 2
		local on = flags["Cross enabled"] and not (flags["Cross hide aim"] and aiming())
			and not (lib.overMenu and lib.overMenu(vpc.X - 40, vpc.Y - 40, vpc.X + 40, vpc.Y + 40))
		local n = 0
		if on then
			buildRuns()
			local cam = workspace.CurrentCamera
			local c = cam.ViewportSize / 2
			local px = flags["Cross scale"] or 2
			local col, a = colorOf("Cross color", rgb(120, 255, 120))
			local ocol, oa = colorOf("Cross outline color", BLACK)
			local outline = flags["Cross outline"]
			if flags["Cross spin"] then angle = (angle + math.rad(flags["Cross spin speed"] or 180) * dt) % (math.pi * 2) else angle = 0 end
			local ca, sa = math.cos(angle), math.sin(angle)
			local function rot(x, y) return Vector2.new(c.X + (x * ca - y * sa) * px, c.Y + (x * sa + y * ca) * px) end
			for _, r in runs do
				n += 1
				local p0, p1 = rot(r[1], r[3]), rot(r[2], r[3])
				local d = line(lines, n, 2)
				d.From, d.To, d.Thickness, d.Color, d.Transparency = p0, p1, px, col, a
				if not d.Visible then d.Visible = true end
				local o = line(outs, n, 1)
				if outline then
					local dir = (p1 - p0).Magnitude > 0 and (p1 - p0).Unit or Vector2.new(1, 0)
					o.From, o.To, o.Thickness, o.Color, o.Transparency = p0 - dir, p1 + dir, px + 2, ocol, oa
					if not o.Visible then o.Visible = true end
				elseif o.Visible then
					o.Visible = false
				end
			end
		end
		for i = n + 1, shownCount do
			if lines[i] then lines[i].Visible = false end
			if outs[i] then outs[i].Visible = false end
		end
		shownCount = n
	end

	---------------------------------------------------------------- fov / viewmodel / aspect

	local undo -- { cf we wrote, cf before, fov we wrote, fov before }
	RunService:BindToRenderStep("delta_view_undo", Enum.RenderPriority.First.Value, function()
		if not undo then return end
		local cam = workspace.CurrentCamera
		if undo.cf and cam.CFrame == undo.cf then cam.CFrame = undo.cf0 end
		if undo.fov and math.abs(cam.FieldOfView - undo.fov) < 1e-3 then cam.FieldOfView = undo.fov0 end
		undo = nil
	end)

	local baseFov
	local zoomBlend = 0
	local vmBlend = 1
	local stats = getgenv().__delta_stats
	-- third person: the camera backs off along its own look axis (aim stays on the crosshair),
	-- your body is shown and the first-person body / viewmodel hidden, all locally (LTM)
	local tpParams = RaycastParams.new()
	tpParams.FilterType = Enum.RaycastFilterType.Exclude
	tpParams.IgnoreWater = true
	local tpWas = false
	local function fpModels(cam)
		return { cam:FindFirstChild("ViewModel"), cam:FindFirstChild(LocalPlayer.Name) }
	end
	local function setLTM(model, v)
		if not model then return end
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and d.LocalTransparencyModifier ~= v then d.LocalTransparencyModifier = v end
		end
	end
	local function thirdPerson(cam, on)
		local char = LocalPlayer.Character
		if on and char then
			local cf = cam.CFrame
			local dist = flags["TP distance"] or 9
			local side = flags["TP side"] or 0
			tpParams.FilterDescendantsInstances = { char, cam }
			local want = cf.RightVector * side - cf.LookVector * dist
			local hit = workspace:Raycast(cf.Position, want, tpParams)
			local k = hit and math.max(0.05, ((hit.Position - cf.Position).Magnitude - 0.5) / want.Magnitude) or 1
			cam.CFrame = cf + want * k
			setLTM(char, 0)
			for _, m in fpModels(cam) do setLTM(m, 1) end
			tpWas = true
		elseif tpWas then
			tpWas = false
			for _, m in fpModels(cam) do setLTM(m, 0) end
		end
	end

	local function apply(dt)
		local cam = workspace.CurrentCamera
		local s = {}
		local cfOrig = cam.CFrame
		if flags["FOV enabled"] then
			local f = cam.FieldOfView
			if not baseFov or f > baseFov then baseFov = f end
			local want = flags["FOV value"] or 90
			local new = want
			if flags["FOV keep zoom"] then
				local tanRatio = math.tan(math.rad(f / 2)) / math.tan(math.rad(baseFov / 2))
				new = math.deg(2 * math.atan(math.tan(math.rad(want / 2)) * tanRatio))
			end
			new = math.clamp(new, 1, 120)
			s.fov0, s.fov = f, new
			cam.FieldOfView = new
		else
			baseFov = nil
		end

		-- zoom: narrows whatever FOV is on screen by the amount (in tan space = true magnification)
		local zoomWant = (flags["Zoom enabled"] and zoomBind:Active()) and 1 or 0
		local zs = (flags["Zoom speed"] or 70) / 100
		if zs <= 0 then zoomBlend = zoomWant else
			zoomBlend += (zoomWant - zoomBlend) * math.clamp(dt * (30 - zs * 24), 0, 1)
		end
		if zoomBlend > 0.001 then
			local f = cam.FieldOfView
			local k = 1 - (flags["Zoom amount"] or 50) / 100 * zoomBlend
			local new = math.clamp(math.deg(2 * math.atan(math.tan(math.rad(f / 2)) * k)), 1, 120)
			s.fov0 = s.fov0 or f
			s.fov = new
			cam.FieldOfView = new
		end

		-- viewmodel, in the real (unstretched) camera space
		local target = (flags["VM aim reset"] and aiming()) and 0 or 1
		vmBlend += (target - vmBlend) * math.clamp(dt * 12, 0, 1)
		if flags["VM enabled"] and vmBlend > 0.01 then
			local vm = cam:FindFirstChild("ViewModel")
			if vm then
				local camCF = cam.CFrame
				local off = Vector3.new(flags["VM x"] or 0, flags["VM y"] or 0, -(flags["VM z"] or 0)) * vmBlend
				local roll = math.rad(flags["VM roll"] or 0) * vmBlend
				local pivot = vm:GetPivot()
				-- rotate around the camera's view axis, then shift along camera axes
				local rel = camCF:ToObjectSpace(pivot)
				vm:PivotTo(camCF * CFrame.new(off) * CFrame.Angles(0, 0, roll) * rel)
			end
		end

		thirdPerson(cam, flags["TP enabled"] and tpBind:Active())

		if flags["Aspect enabled"] then
			local k = (flags["Aspect value"] or 75) / 100
			cam.CFrame = cam.CFrame * CFrame.new(0, 0, 0, 1, 0, 0, 0, k, 0, 0, 0, 1)
		end
		if cam.CFrame ~= cfOrig then s.cf0, s.cf = cfOrig, cam.CFrame end
		undo = (s.fov or s.cf) and s or nil
	end

	RunService:BindToRenderStep("delta_view_apply", Enum.RenderPriority.Camera.Value + 5, function(dt)
		local ok, err = pcall(apply, dt)
		if not ok then
			stats.errors += 1
			stats.last = "view: " .. tostring(err)
		end
		ok, err = pcall(stepCrosshair, dt)
		if not ok then
			stats.errors += 1
			stats.last = "crosshair: " .. tostring(err)
		end
	end)

	win:OnDestroy(function()
		RunService:UnbindFromRenderStep("delta_view_undo")
		RunService:UnbindFromRenderStep("delta_view_apply")
		local cam = workspace.CurrentCamera
		pcall(thirdPerson, cam, false)
		if undo then
			if undo.cf and cam.CFrame == undo.cf then cam.CFrame = undo.cf0 end
			if undo.fov then cam.FieldOfView = undo.fov0 end
		end
		for _, d in lines do pcall(function() d:Remove() end) end
		for _, d in outs do pcall(function() d:Remove() end) end
	end)
end
