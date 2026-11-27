--[[
	Project Delta copy of world.lua (flag "Look enabled", cards per place, delta_world_maps.json).
	World tab: looks, lighting modes, colour grading, exposure, ambient, sky colour, fog, shadows,
	time of day and a day cycle, sun/moon/stars, bloom, sun rays, depth of field, vignette, film
	grain; weather (rain with splashes and thunder, snow with near and far flakes, starfall with
	twinkling stars and shooting stars), aurora and ambient particles. Everything is local and
	goes back to the game's own values when switched off, even if the game changed them meanwhile.

	Every setting is kept per map: the cards on the left are General (any map without its own
	setup, and the lobby) plus every map added with "+". The settings show the selected card;
	the world shows the card of the map being played. Saved to skeetlib/delta_world_maps.json.

	loadstring(readfile("skeetlib/world.lua"))()(lib, win, tab)
]]

return function(lib, win, tab)
	local Lighting = game:GetService("Lighting")
	local RunService = game:GetService("RunService")
	local Players = game:GetService("Players")
	local LocalPlayer = Players.LocalPlayer
	local HttpService = game:GetService("HttpService")

	local function rgb(r, g, b)
		return Color3.fromRGB(r, g, b)
	end
	local function check(group, name, default, col, alpha)
		local el = group:Checkbox(name, { default = default, flag = name })
		if col then
			el:AddColor({ default = col, alpha = alpha, flag = name .. " color" })
		end
		return el
	end

	---------------------------------------------------------------- menu

	tab.split = 0.4
	local mapsGroup = tab:Group("Maps", 1)
	local before = {}
	for flag in lib.elements do
		before[flag] = true
	end

	local worldGroup = tab:Group("World", 2, 300)
	worldGroup:Enabled({ flag = "Look enabled" })
	worldGroup:Dropdown("Look", { "Off", "Cinematic", "Warm", "Cold", "Noir", "Vintage", "Vaporwave", "Toxic", "Dream" }, { default = "Off", off = "Off", flag = "Look" })
	worldGroup:Dropdown("Lighting", { "Default", "Night mode", "Full bright" }, { default = "Default", off = "Default", flag = "Lighting mode" })
	check(worldGroup, "World color", false, rgb(255, 236, 214)):Controls(
		worldGroup:Slider("Brightness", { min = -50, max = 50, default = 0, suffix = "%", flag = "World brightness" }),
		worldGroup:Slider("Contrast", { min = -50, max = 100, default = 10, suffix = "%", flag = "World contrast" }),
		worldGroup:Slider("Saturation", { min = -100, max = 100, default = 15, suffix = "%", flag = "World saturation" })
	)
	check(worldGroup, "Exposure", false):Controls(
		worldGroup:Slider(nil, { min = -3, max = 3, step = 0.1, default = 0.4, flag = "Exposure value" })
	)
	check(worldGroup, "Ambient", false, rgb(125, 115, 165))
	check(worldGroup, "Sky color", false, rgb(110, 150, 255)):Controls(
		worldGroup:Slider("Sky haze", { min = 0, max = 100, default = 45, suffix = "%", flag = "Sky haze" })
	)
	check(worldGroup, "Fog", false, rgb(170, 180, 200)):Controls(
		worldGroup:Slider("Fog density", { min = 0, max = 100, default = 40, suffix = "%", flag = "Fog density" })
	)
	worldGroup:Dropdown("Shadows", { "Default", "Soft", "Sharp", "Off" }, { default = "Default", off = "Default", flag = "Shadows" })
	local function clock(v)
		local h = math.floor(v) % 24
		return string.format("%02d:%02d", h, math.floor((v - math.floor(v)) * 60 + 0.5) % 60)
	end
	check(worldGroup, "Time of day", false):Controls(
		worldGroup:Slider(nil, { min = 0, max = 24, step = 0.25, default = 14, flag = "Time value", format = clock })
	)
	check(worldGroup, "Day cycle", false):Controls(
		worldGroup:Slider("Day length", { min = 1, max = 60, default = 4, suffix = " min", flag = "Day length" })
	)
	check(worldGroup, "Celestial bodies", false):Controls(
		worldGroup:Slider("Sun size", { min = 0, max = 60, default = 21, flag = "Sun size" }),
		worldGroup:Slider("Moon size", { min = 0, max = 60, default = 11, flag = "Moon size" }),
		worldGroup:Slider("Stars", { min = 0, max = 5000, step = 50, default = 3000, flag = "Star count" })
	)
	check(worldGroup, "Bloom", false):Controls(
		worldGroup:Slider("Bloom intensity", { min = 0, max = 300, default = 80, suffix = "%", flag = "Bloom intensity" }),
		worldGroup:Slider("Bloom size", { min = 1, max = 56, default = 24, flag = "Bloom size" }),
		worldGroup:Slider("Bloom threshold", { min = 50, max = 300, default = 120, suffix = "%", flag = "Bloom threshold" })
	)
	check(worldGroup, "Sun rays", false):Controls(
		worldGroup:Slider("Rays intensity", { min = 0, max = 100, default = 25, suffix = "%", flag = "Rays intensity" }),
		worldGroup:Slider("Rays spread", { min = 0, max = 100, default = 60, suffix = "%", flag = "Rays spread" })
	)
	check(worldGroup, "Depth of field", false):Controls(
		worldGroup:Slider("Focus distance", { min = 0, max = 200, default = 40, suffix = "st", flag = "Focus distance" }),
		worldGroup:Slider("Focus radius", { min = 0, max = 200, default = 50, suffix = "st", flag = "Focus radius" }),
		worldGroup:Slider("Blur", { min = 0, max = 100, default = 45, suffix = "%", flag = "DOF blur" })
	)
	check(worldGroup, "Vignette", false):Controls(
		worldGroup:Slider(nil, { min = 0, max = 100, default = 55, suffix = "%", flag = "Vignette strength" })
	)
	check(worldGroup, "Film grain", false):Controls(
		worldGroup:Slider(nil, { min = 0, max = 100, default = 30, suffix = "%", flag = "Grain strength" })
	)

	local weather = tab:Group("Weather", 2)
	weather:Enabled({ flag = "Weather enabled" })
	local modeEl = weather:Dropdown("Weather", { "Off", "Rain", "Snow", "Starfall" }, { default = "Off", off = "Off", flag = "Weather" })
	local colorRows = {
		Rain = select(1, weather:Label("Rain color"):AddColor({ default = rgb(170, 195, 235), alpha = 0.75, flag = "Rain color" })),
		Snow = select(1, weather:Label("Snow color"):AddColor({ default = rgb(255, 255, 255), alpha = 0.95, flag = "Snow color" })),
		Starfall = select(1, weather:Label("Star color"):AddColor({ default = rgb(190, 215, 255), flag = "Star color" })),
	}
	local common = {
		weather:Slider("Intensity", { min = 5, max = 100, default = 55, suffix = "%", flag = "Weather intensity" }),
		weather:Slider("Particle size", { min = 25, max = 300, default = 100, suffix = "%", flag = "Weather size" }),
		weather:Slider("Glow", { min = 0, max = 100, default = 45, suffix = "%", flag = "Weather glow" }),
		weather:Slider("Speed", { min = 25, max = 300, default = 100, suffix = "%", flag = "Weather speed" }),
		weather:Slider("Wind", { min = -100, max = 100, default = 15, flag = "Weather wind" }),
	}
	local only = {
		Rain = { check(weather, "Thunder", true), check(weather, "Splashes", true), check(weather, "Overcast", true) },
		Snow = { check(weather, "Snow mist", true) },
		Starfall = { check(weather, "Twinkling stars", true), check(weather, "Night sky", true) },
	}
	local function showMode(mode)
		for name, row in colorRows do
			row:SetVisible(name == mode)
		end
		for _, row in common do
			row:SetVisible(mode ~= "Off")
		end
		for name, rows in only do
			for _, row in rows do
				row:SetVisible(name == mode)
			end
		end
	end
	modeEl:OnChanged(showMode)
	showMode("Off")

	local aurora = check(weather, "Aurora", false, rgb(70, 255, 170))
	aurora:AddColor({ default = rgb(170, 90, 255), flag = "Aurora tail color", tooltip = "Upper colour" })
	aurora:Controls(weather:Slider("Aurora intensity", { min = 5, max = 100, default = 60, suffix = "%", flag = "Aurora intensity" }))
	local AMBIENT_DEFAULTS = {
		Fireflies = rgb(190, 255, 90),
		Dust = rgb(255, 245, 225),
		Embers = rgb(255, 150, 60),
		Petals = rgb(255, 170, 205),
	}
	local ambientMode = weather:Dropdown("Ambient particles", { "Off", "Fireflies", "Dust", "Embers", "Petals" }, {
		default = "Off",
		off = "Off",
		flag = "Ambient particles",
	})
	local ambientRow = weather:Label("Particle color")
	local ambientColor = select(2, ambientRow:AddColor({ default = AMBIENT_DEFAULTS.Fireflies, flag = "Ambient particle color" }))
	local ambientDensity = weather:Slider("Density", { min = 5, max = 100, default = 50, suffix = "%", flag = "Ambient density" })
	ambientMode:OnChanged(function(mode)
		ambientRow:SetVisible(mode ~= "Off")
		ambientDensity:SetVisible(mode ~= "Off")
		if AMBIENT_DEFAULTS[mode] then
			ambientColor:Set(AMBIENT_DEFAULTS[mode])
		end
	end)
	ambientRow:SetVisible(false)
	ambientDensity:SetVisible(false)

	---------------------------------------------------------------- maps

	-- every control built above, by flag (colours included)
	local worldFlags = {}
	for flag in lib.elements do
		if not before[flag] then
			table.insert(worldFlags, flag)
		end
	end

	-- Project Delta maps by place; a card applies while you are on that place
	local PLACES = {
		[7336302630] = "Lobby",
		[7353845952] = "Estonian Border",
		[119877268660093] = "Metro Tunnels",
	}
	local mapInfo = {}
	for id, name in PLACES do
		mapInfo[name] = { Image = "rbxthumb://type=Asset&id=" .. id .. "&w=768&h=432" }
	end

	local FILE = "skeetlib/delta_world_maps.json"
	-- maps[name] = { [flag] = saved value as lib.encode writes it }
	local store = { order = { "General" }, maps = { General = {} }, selected = "General" }
	pcall(function()
		if isfile(FILE) then
			local data = HttpService:JSONDecode(readfile(FILE))
			if type(data) == "table" and type(data.maps) == "table" and type(data.order) == "table" then
				store = data
			end
		end
	end)
	store.maps.General = store.maps.General or {}
	if not table.find(store.order, "General") then
		table.insert(store.order, 1, "General")
	end
	if not store.maps[store.selected] then
		store.selected = "General"
	end

	local saveAt
	local function save()
		saveAt = os.clock() + 1
	end
	local function flush()
		saveAt = nil
		pcall(writefile, FILE, HttpService:JSONEncode(store))
	end

	local function capture()
		local raw = {}
		for _, flag in worldFlags do
			local el = lib.elements[flag]
			if el then
				raw[flag] = lib.encode(el)
			end
		end
		return raw
	end
	local lastCapture
	local function show(name)
		local raw = store.maps[name] or {}
		for _, flag in worldFlags do
			local el = lib.elements[flag]
			local saved = raw[flag]
			if saved == nil then
				saved = store.maps.General[flag]
			end
			if el and saved ~= nil then
				pcall(lib.decode, el, saved)
			end
		end
		-- the card now holds every setting, also ones it never had (first run, new settings)
		local snapshot = capture()
		store.maps[name] = snapshot
		lastCapture = HttpService:JSONEncode(snapshot)
	end

	local playing -- the map of the duel on screen; nil in the lobby
	local function mapNow()
		return PLACES[game.PlaceId]
	end
	local function activeName()
		return (playing and store.maps[playing]) and playing or "General"
	end

	-- a card that is not on screen reads its stored values, with its groups' Enabled switches
	-- applied the way lib.live applies them
	local function stored(name, flag)
		local function raw(f)
			local v = store.maps[name][f]
			if v == nil then
				v = store.maps.General[f]
			end
			return v
		end
		local v = raw(flag)
		if v == nil then
			return lib.flags[flag]
		end
		local el = lib.elements[flag]
		local master = el and el.kind ~= "color" and el.group and el.group.master
		if master and master ~= el and raw(master.flag) ~= true then
			if el.offValue ~= nil then
				return el.offValue
			end
			if type(v) == "boolean" then
				return false
			end
		end
		return v
	end
	local flags = setmetatable({}, {
		__index = function(_, flag)
			local name = activeName()
			if name == store.selected then
				return lib.live[flag]
			end
			return stored(name, flag)
		end,
	})
	local function color(name)
		local el = lib.elements[name .. " color"]
		local active = activeName()
		if active ~= store.selected then
			local v = stored(active, name .. " color")
			if type(v) == "table" and v.c then
				local ok, c = pcall(Color3.fromHex, v.c)
				if ok then
					return c, v.a or 1
				end
			end
		end
		return el.value, el.alpha or 1
	end

	---------------------------------------------------------------- map cards

	local C = lib.colors
	local function new(class, props, parent)
		local inst = Instance.new(class)
		for k, v in props do
			inst[k] = v
		end
		inst.Parent = parent
		return inst
	end
	local function label(parent, str, x, y, opts)
		opts = opts or {}
		return new("TextLabel", {
			BackgroundTransparency = 1,
			FontFace = opts.bold and lib.fonts.bold or lib.fonts.regular,
			TextSize = opts.bold and 12 or 11,
			Text = str,
			TextColor3 = opts.color or C.text,
			TextXAlignment = opts.align or Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(x, y),
			Size = opts.size or UDim2.new(1, -x - 8, 0, 14),
			TextStrokeTransparency = opts.stroke and 0.4 or 1,
			ZIndex = opts.z or 1,
		}, parent)
	end

	-- a picture card: the map's image (General: the globe) under a dark fade, its name on top
	local function picture(parent, name, z)
		local frame = new("Frame", { BackgroundColor3 = C.outer, BorderSizePixel = 0, ZIndex = z }, parent)
		local inner = new("Frame", {
			Position = UDim2.fromOffset(1, 1),
			Size = UDim2.new(1, -2, 1, -2),
			BackgroundColor3 = Color3.fromRGB(18, 18, 18),
			BorderSizePixel = 0,
			ClipsDescendants = true,
			ZIndex = z,
		}, frame)
		local info = mapInfo[name]
		local image
		if info and info.Image then
			image = new("ImageLabel", {
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				Image = info.Image,
				ScaleType = Enum.ScaleType.Crop,
				ImageTransparency = 0.25,
				ZIndex = z,
			}, inner)
		else
			-- General: a big faint globe off to the right
			new("UIGradient", {
				Rotation = 90,
				Color = ColorSequence.new(Color3.fromRGB(30, 30, 30), Color3.fromRGB(16, 16, 16)),
			}, inner)
			image = new("ImageLabel", {
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, 14, 0.5, 0),
				Size = UDim2.fromOffset(110, 110),
				Image = lib.asset("world"),
				ImageColor3 = lib.accent,
				ImageTransparency = 0.82,
				ZIndex = z,
			}, inner)
		end
		local shade = new("Frame", {
			BackgroundColor3 = Color3.new(),
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			ZIndex = z,
		}, inner)
		new("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.15),
				NumberSequenceKeypoint.new(0.6, 0.65),
				NumberSequenceKeypoint.new(1, 0.9),
			}),
		}, shade)
		return frame, inner, image
	end

	local cards = {}
	local refreshCards

	local function select(name)
		if store.maps[store.selected] then
			store.maps[store.selected] = capture()
		end
		store.selected = name
		show(name)
		save()
		refreshCards()
	end

	local function remove(name)
		store.maps[name] = nil
		local i = table.find(store.order, name)
		if i then
			table.remove(store.order, i)
		end
		if store.selected == name then
			select("General")
		else
			save()
			refreshCards()
		end
	end

	local CARD_H = 58
	function refreshCards()
		for _, card in cards do
			local i = table.find(mapsGroup.items, card.item)
			if i then
				table.remove(mapsGroup.items, i)
			end
			card.item.row:Destroy()
		end
		table.clear(cards)
		local active = activeName()
		for _, name in store.order do
			local item = mapsGroup:_row(CARD_H + 8)
			local frame, inner, image = picture(item.row, name, 3)
			frame.Position = UDim2.fromOffset(10, 2)
			frame.Size = UDim2.new(1, -28, 0, CARD_H)
			local selected = name == store.selected
			if selected then
				frame.BackgroundColor3 = lib.accent
			end
			label(inner, name == "General" and "General" or name, 9, 9, { bold = true, z = 4, stroke = true })
			local sub, subColor
			if name == "General" then
				sub = #store.order > 1 and "Every other map and the lobby" or "Every map and the lobby"
			else
				sub = "Own world"
			end
			if name == active then
				sub, subColor = (playing and "Playing now" or "In use now"), lib.accent
			end
			label(inner, sub, 9, 25, { z = 4, color = subColor or Color3.fromRGB(170, 170, 170), stroke = true })
			if selected then
				label(inner, "EDITING", 9, CARD_H - 19, { bold = true, z = 4, color = lib.accent, stroke = true })
			end
			local card = { item = item, frame = frame, image = image, name = name }
			mapsGroup:_click(frame, 10, function(button)
				if button == "left" and store.selected ~= name then
					select(name)
				end
			end)
			if name ~= "General" then
				local close = new("Frame", {
					BackgroundTransparency = 1,
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, -2, 0, 2),
					Size = UDim2.fromOffset(16, 16),
					ZIndex = 5,
				}, inner)
				card.close = label(close, "×", 0, 0, { bold = true, z = 5, size = UDim2.fromScale(1, 1), align = Enum.TextXAlignment.Center, stroke = true })
				card.close.TextYAlignment = Enum.TextYAlignment.Center
				card.close.TextSize = 14
				mapsGroup:_click(close, 11, function(button)
					if button == "left" then
						remove(name)
					end
				end)
				win:_tip(close, "Remove (back to General)", mapsGroup.clip)
			end
			table.insert(cards, card)
		end
		mapsGroup:_relayout()
	end

	-- hover: the picture brightens, the remove cross lights up
	table.insert(win.steps, function()
		if not mapsGroup.outer.Parent then
			return false
		end
		for _, card in cards do
			if card.frame.Parent then
				local over = win:Hovered(card.frame, mapsGroup.clip)
				if mapInfo[card.name] then
					card.image.ImageTransparency = over and 0.05 or 0.25
				end
				if card.close then
					card.close.TextColor3 = (over and win:Hovered(card.close.Parent, mapsGroup.clip)) and lib.accent or C.text
					card.close.TextTransparency = over and 0 or 0.5
				end
			end
		end
	end)

	-- "+": every map in the game as a grid of cards over the tab; picking one gives it its own
	-- world, starting from General's
	local function openPicker()
		local topLeft = win:_popupPos(mapsGroup.outer)
		local right = win:_popupPos(worldGroup.outer).X + worldGroup.w
		local width, height = right - topLeft.X, mapsGroup.h
		local frame = new("Frame", {
			Position = UDim2.fromOffset(topLeft.X, topLeft.Y),
			Size = UDim2.fromOffset(width, height),
			BackgroundColor3 = C.outer,
			BorderSizePixel = 0,
			ZIndex = 101,
		}, win.popupLayer)
		local body = new("Frame", {
			Position = UDim2.fromOffset(1, 1),
			Size = UDim2.new(1, -2, 1, -2),
			BackgroundColor3 = Color3.fromRGB(17, 17, 17),
			BorderSizePixel = 0,
			ZIndex = 101,
		}, frame)
		local stripe = new("Frame", { Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, ZIndex = 102 }, body)
		new("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(55, 177, 218)),
				ColorSequenceKeypoint.new(0.5, Color3.fromRGB(201, 84, 192)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(204, 227, 54)),
			}),
		}, stripe)
		label(body, "Add a map", 12, 11, { bold = true, z = 102 })
		label(body, "It gets its own world, starting from General", 12, 26, { z = 102, color = Color3.fromRGB(140, 140, 140) })
		win:OpenPopup(frame)

		local close = new("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 8), Size = UDim2.fromOffset(16, 16), ZIndex = 103 }, body)
		local cross = label(close, "×", 0, 0, { bold = true, z = 103, size = UDim2.fromScale(1, 1), align = Enum.TextXAlignment.Center })
		cross.TextYAlignment = Enum.TextYAlignment.Center
		cross.TextSize = 15
		win:_click(close, 120, function(button)
			if button == "left" then
				win:ClosePopup()
			end
		end)
		local search = win:TextboxAt(body, width - 2 - 36 - 150, 9, 150, { placeholder = "Search", z = 120 })

		local scroll = new("ScrollingFrame", {
			Position = UDim2.fromOffset(10, 46),
			Size = UDim2.new(1, -20, 1, -56),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 4,
			ScrollBarImageColor3 = C.thumb,
			CanvasSize = UDim2.new(),
			ScrollingDirection = Enum.ScrollingDirection.Y,
			ZIndex = 102,
		}, body)

		local names = {}
		for name in mapInfo do
			table.insert(names, name)
		end
		table.sort(names, function(a, b)
			local ha, hb = mapInfo[a].IsHidden == true, mapInfo[b].IsHidden == true
			if ha ~= hb then
				return hb
			end
			return a < b
		end)

		local tiles = {}
		local function layout()
			for _, t in tiles do
				t.frame:Destroy()
			end
			table.clear(tiles)
			local query = string.lower(search.Text)
			local columns = 3
			local gap = 8
			local w = math.floor((width - 22 - 8 - gap * (columns - 1)) / columns)
			local h = math.floor(w * 0.56)
			local n = 0
			for _, name in names do
				if query == "" or string.find(string.lower(name), query, 1, true) then
					local col, row = n % columns, n // columns
					n += 1
					local frame, inner, image = picture(scroll, name, 103)
					frame.Position = UDim2.fromOffset(col * (w + gap), row * (h + gap))
					frame.Size = UDim2.fromOffset(w, h)
					label(inner, name, 7, h - 22, { bold = true, z = 104, stroke = true })
					local added = store.maps[name] ~= nil
					if added then
						label(inner, "ADDED", 7, 7, { bold = true, z = 104, color = lib.accent, stroke = true })
						image.ImageTransparency = 0.7
					elseif mapInfo[name].IsHidden then
						label(inner, "SECRET", 7, 7, { z = 104, color = Color3.fromRGB(170, 170, 170), stroke = true })
					end
					local tile = { frame = frame, image = image, added = added }
					table.insert(tiles, tile)
					win:_click(frame, 110, function(button)
						if button ~= "left" then
							return
						end
						win:ClosePopup()
						if not added then
							-- a copy of General to start from
							store.maps[name] = HttpService:JSONDecode(HttpService:JSONEncode(store.maps.General))
							table.insert(store.order, name)
						end
						select(name)
					end, scroll)
				end
			end
			scroll.CanvasSize = UDim2.fromOffset(0, math.max(0, math.ceil(n / columns) * (h + gap) - gap))
		end
		layout()
		search:GetPropertyChangedSignal("Text"):Connect(layout)

		table.insert(win.steps, function()
			if not frame.Parent then
				return false
			end
			cross.TextColor3 = win:Hovered(close) and lib.accent or C.text
			for _, t in tiles do
				if not t.added then
					t.image.ImageTransparency = win:Hovered(t.frame, scroll) and 0.02 or 0.25
				end
			end
		end)
	end
	mapsGroup:HeaderButton("+", openPicker, "Add a map")

	show(store.selected)
	save()
	refreshCards()

	-- once a quarter second: which map is being played, and whether the controls changed
	local nextCheck = 0
	local function watch(now)
		if saveAt and now >= saveAt then
			flush()
		end
		if now < nextCheck then
			return
		end
		nextCheck = now + 0.25
		local wasActive = activeName()
		playing = mapNow()
		local snapshot = capture()
		local encoded = HttpService:JSONEncode(snapshot)
		if encoded ~= lastCapture then
			lastCapture = encoded
			store.maps[store.selected] = snapshot
			save()
		end
		if activeName() ~= wasActive then
			refreshCards()
		end
	end

	---------------------------------------------------------------- overriding game values

	-- remembers the game's value and writes ours; when the game changes it meanwhile the new
	-- value becomes the one to hand back
	local overrides = {}
	local function override(inst, prop, value)
		overrides[inst] = overrides[inst] or {}
		local record = overrides[inst][prop]
		local current = inst[prop]
		if not record then
			record = { game = current }
			overrides[inst][prop] = record
		elseif current ~= record.written then
			record.game = current
		end
		if current ~= record.written or record.wanted ~= value then
			inst[prop] = value
			-- keep what the engine stored (numbers come back as float32), so comparisons hold
			record.written = inst[prop]
			record.wanted = value
		end
	end
	local function release(inst, prop)
		local record = overrides[inst] and overrides[inst][prop]
		if record then
			pcall(function()
				if inst[prop] == record.written then
					inst[prop] = record.game
				end
			end)
			overrides[inst][prop] = nil
		end
	end
	local function releaseAll()
		for inst, props in overrides do
			for prop in props do
				release(inst, prop)
			end
		end
		table.clear(overrides)
	end

	-- effects of our own, created on demand and removed when unused
	local owned = {}
	local function ownEffect(name, class, parent)
		local inst = owned[name]
		if not inst or not inst.Parent then
			inst = Instance.new(class)
			inst.Name = "skeet_" .. name
			inst.Parent = parent or Lighting
			owned[name] = inst
		end
		return inst
	end
	local function dropEffect(name)
		if owned[name] then
			owned[name]:Destroy()
			owned[name] = nil
		end
	end

	---------------------------------------------------------------- world

	local LOOKS = {
		Cinematic = { tint = rgb(255, 240, 225), contrast = 0.18, saturation = -0.08, brightness = -0.02 },
		Warm = { tint = rgb(255, 226, 192), contrast = 0.08, saturation = 0.12, brightness = 0.01 },
		Cold = { tint = rgb(202, 222, 255), contrast = 0.1, saturation = -0.12, brightness = 0 },
		Noir = { tint = rgb(255, 255, 255), contrast = 0.38, saturation = -1, brightness = -0.03 },
		Vintage = { tint = rgb(255, 231, 196), contrast = -0.08, saturation = -0.35, brightness = 0.02 },
		Vaporwave = { tint = rgb(255, 190, 240), contrast = 0.12, saturation = 0.35, brightness = 0.01 },
		Toxic = { tint = rgb(205, 255, 170), contrast = 0.16, saturation = 0.22, brightness = 0 },
		Dream = { tint = rgb(242, 232, 255), contrast = -0.1, saturation = 0.15, brightness = 0.05 },
	}

	-- the screen-space part: vignette and grain overlays
	local hui = (gethui and gethui()) or game:GetService("CoreGui")
	local screen = Instance.new("ScreenGui")
	screen.Name = "skeet_screen"
	screen.IgnoreGuiInset = true
	screen.ResetOnSpawn = false
	screen.DisplayOrder = 8000
	screen.Parent = hui
	local vignette = Instance.new("ImageLabel")
	vignette.BackgroundTransparency = 1
	vignette.Size = UDim2.fromScale(1, 1)
	vignette.Image = lib.asset("vignette")
	vignette.ImageColor3 = Color3.new()
	vignette.Visible = false
	vignette.Parent = screen
	local grain = Instance.new("ImageLabel")
	grain.BackgroundTransparency = 1
	grain.Size = UDim2.new(1, 256, 1, 256)
	grain.Image = lib.asset("grain")
	grain.ScaleType = Enum.ScaleType.Tile
	grain.TileSize = UDim2.fromOffset(128, 128)
	grain.ResampleMode = Enum.ResamplerMode.Pixelated
	grain.Visible = false
	grain.Parent = screen
	local grainTick = 0

	local cycleClock -- the day cycle's own clock, started from the current time
	local function updateWorld(now, dt, weatherState)
		local wanted = {}
		local function want(inst, prop, value)
			wanted[inst] = wanted[inst] or {}
			wanted[inst][prop] = value
		end

		-- lighting modes first, so the specific switches below win where they overlap
		local mode = flags["Lighting mode"]
		if mode == "Night mode" then
			want(Lighting, "Brightness", 0.6)
			want(Lighting, "ExposureCompensation", -0.9)
			want(Lighting, "Ambient", rgb(38, 42, 66))
			want(Lighting, "OutdoorAmbient", rgb(52, 58, 92))
		elseif mode == "Full bright" then
			want(Lighting, "Brightness", 2.5)
			want(Lighting, "Ambient", rgb(200, 200, 200))
			want(Lighting, "OutdoorAmbient", rgb(210, 210, 210))
			want(Lighting, "GlobalShadows", false)
			want(Lighting, "FogEnd", 100000)
		end

		if flags["Exposure"] then
			want(Lighting, "ExposureCompensation", flags["Exposure value"])
		end
		if flags["Ambient"] then
			local c = color("Ambient")
			want(Lighting, "Ambient", c)
			want(Lighting, "OutdoorAmbient", c)
		end

		local shadows = flags["Shadows"]
		if shadows == "Soft" then
			want(Lighting, "ShadowSoftness", 1)
		elseif shadows == "Sharp" then
			want(Lighting, "ShadowSoftness", 0)
		elseif shadows == "Off" then
			want(Lighting, "GlobalShadows", false)
		end

		-- time: the day cycle runs from wherever the clock is, else a fixed time, else starfall night
		if flags["Day cycle"] then
			cycleClock = cycleClock or (flags["Time of day"] and flags["Time value"] or Lighting.ClockTime)
			cycleClock = (cycleClock + dt * 24 / (flags["Day length"] * 60)) % 24
			want(Lighting, "ClockTime", cycleClock)
		else
			cycleClock = nil
			if flags["Time of day"] then
				want(Lighting, "ClockTime", flags["Time value"])
			elseif weatherState.night then
				want(Lighting, "ClockTime", 0)
			end
		end

		-- sky colour and fog both work through the atmosphere (ours if the map has none)
		local needAtmosphere = flags["Sky color"] or flags["Fog"]
		if needAtmosphere then
			local gameAtmosphere
			for _, child in Lighting:GetChildren() do
				if child:IsA("Atmosphere") and child ~= owned.atmosphere then
					gameAtmosphere = child
				end
			end
			local atmosphere = gameAtmosphere or ownEffect("atmosphere", "Atmosphere")
			if flags["Sky color"] then
				local sky = color("Sky color")
				local haze = flags["Sky haze"] / 100
				want(atmosphere, "Color", sky)
				want(atmosphere, "Decay", sky:Lerp(Color3.new(), 0.35))
				want(atmosphere, "Density", 0.22 + haze * 0.33)
				want(atmosphere, "Haze", haze * 3)
				want(atmosphere, "Glare", 0.3 + haze)
				want(atmosphere, "Offset", 0.1)
			end
			if flags["Fog"] then
				local fog = color("Fog")
				local density = flags["Fog density"] / 100
				want(atmosphere, "Density", 0.3 + density * 0.65)
				want(atmosphere, "Offset", 0)
				if not flags["Sky color"] then
					want(atmosphere, "Color", fog)
					want(atmosphere, "Decay", fog:Lerp(Color3.new(), 0.25))
					want(atmosphere, "Haze", 1 + density * 2)
					want(atmosphere, "Glare", 0)
				end
			end
		else
			dropEffect("atmosphere")
		end

		if flags["Celestial bodies"] then
			local sky = Lighting:FindFirstChildOfClass("Sky")
			if sky then
				want(sky, "CelestialBodiesShown", true)
				want(sky, "SunAngularSize", flags["Sun size"])
				want(sky, "MoonAngularSize", flags["Moon size"])
				want(sky, "StarCount", flags["Star count"])
			end
		end

		-- write what is wanted, hand back what no longer is
		for inst, props in wanted do
			for prop, value in props do
				override(inst, prop, value)
			end
		end
		for inst, props in overrides do
			for prop in props do
				if not (wanted[inst] and wanted[inst][prop] ~= nil) then
					release(inst, prop)
				end
			end
		end

		-- effects of our own
		if flags["World color"] then
			local cc = ownEffect("grade", "ColorCorrectionEffect")
			cc.TintColor = color("World color")
			cc.Brightness = flags["World brightness"] / 100 * 0.6
			cc.Contrast = flags["World contrast"] / 100
			cc.Saturation = flags["World saturation"] / 100
		else
			dropEffect("grade")
		end

		local look = LOOKS[flags["Look"]]
		if look then
			local cc = ownEffect("look", "ColorCorrectionEffect")
			cc.TintColor = look.tint
			cc.Contrast = look.contrast
			cc.Saturation = look.saturation
			cc.Brightness = look.brightness
		else
			dropEffect("look")
		end

		if flags["Bloom"] then
			local bloom = ownEffect("bloom", "BloomEffect")
			bloom.Intensity = flags["Bloom intensity"] / 100
			bloom.Size = flags["Bloom size"]
			bloom.Threshold = flags["Bloom threshold"] / 100
		else
			dropEffect("bloom")
		end

		if flags["Sun rays"] then
			local rays = ownEffect("rays", "SunRaysEffect")
			rays.Intensity = flags["Rays intensity"] / 100 * 0.6
			rays.Spread = flags["Rays spread"] / 100
		else
			dropEffect("rays")
		end

		if flags["Depth of field"] then
			local dof = ownEffect("dof", "DepthOfFieldEffect")
			dof.FocusDistance = flags["Focus distance"]
			dof.InFocusRadius = flags["Focus radius"]
			dof.FarIntensity = flags["DOF blur"] / 100
			dof.NearIntensity = flags["DOF blur"] / 100 * 0.5
		else
			dropEffect("dof")
		end

		vignette.Visible = flags["Vignette"] == true
		vignette.ImageTransparency = 1 - flags["Vignette strength"] / 100 * 0.85
		grain.Visible = flags["Film grain"] == true
		if grain.Visible then
			grain.ImageTransparency = 1 - flags["Grain strength"] / 100 * 0.35
			-- a new grain pattern 24 times a second, like film
			grainTick += dt
			if grainTick > 1 / 24 then
				grainTick = 0
				grain.Position = UDim2.fromOffset(-math.random(0, 127), -math.random(0, 127))
			end
		end
	end

	---------------------------------------------------------------- weather

	local folder = Instance.new("Folder")
	folder.Name = "skeet_weather"
	folder.Parent = workspace

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude

	local function anchor(size)
		local part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Transparency = 1
		part.Size = size
		part.Parent = folder
		return part
	end

	local function emitter(parent, props)
		local e = Instance.new("ParticleEmitter")
		for k, v in props do
			e[k] = v
		end
		e.Parent = parent
		return e
	end

	local function seq(points)
		local keys = {}
		for _, p in points do
			table.insert(keys, NumberSequenceKeypoint.new(p[1], p[2], p[3] or 0))
		end
		return NumberSequence.new(keys)
	end

	-- the systems of the current weather; a switch fades the old ones out before removing them
	local current = { mode = "Off" }
	local dying = {}
	local function retire()
		for _, part in current.parts or {} do
			for _, e in part:GetDescendants() do
				if e:IsA("ParticleEmitter") then
					e.Rate = 0
				end
			end
			table.insert(dying, { part = part, at = os.clock() + 12 })
		end
		current = { mode = "Off" }
	end

	local function build(mode)
		retire()
		current = { mode = mode, parts = {}, emitters = {} }
		local add = function(name, part)
			table.insert(current.parts, part)
			current[name] = part
		end
		if mode == "Rain" then
			local far = anchor(Vector3.new(160, 1, 160))
			add("far", far)
			current.emitters.rain = emitter(far, {
				Texture = lib.asset("streak"),
				Orientation = Enum.ParticleOrientation.VelocityParallel,
				EmissionDirection = Enum.NormalId.Bottom,
				Lifetime = NumberRange.new(1.1, 1.5),
				SpreadAngle = Vector2.new(2, 2),
				LightInfluence = 0.6,
			})
			local near = anchor(Vector3.new(40, 1, 40))
			add("near", near)
			current.emitters.rainNear = emitter(near, {
				Texture = lib.asset("streak"),
				Orientation = Enum.ParticleOrientation.VelocityParallel,
				EmissionDirection = Enum.NormalId.Bottom,
				Lifetime = NumberRange.new(0.5, 0.7),
				SpreadAngle = Vector2.new(3, 3),
				LightInfluence = 0.5,
			})
			local splash = anchor(Vector3.one)
			add("splash", splash)
			current.splashAttachment = Instance.new("Attachment")
			current.splashAttachment.Parent = splash
			current.emitters.splash = emitter(current.splashAttachment, {
				Texture = lib.asset("glowdot"),
				Rate = 0,
				EmissionDirection = Enum.NormalId.Top,
				Lifetime = NumberRange.new(0.18, 0.32),
				SpreadAngle = Vector2.new(65, 65),
				Acceleration = Vector3.new(0, -70, 0),
				LightInfluence = 0.4,
			})
			current.emitters.ring = emitter(current.splashAttachment, {
				Texture = lib.asset("glowdot"),
				Rate = 0,
				Orientation = Enum.ParticleOrientation.VelocityPerpendicular,
				EmissionDirection = Enum.NormalId.Top,
				Speed = NumberRange.new(0.01),
				Lifetime = NumberRange.new(0.25, 0.35),
				LightInfluence = 0.4,
			})
			current.nextThunder = os.clock() + math.random(5, 12)
		elseif mode == "Snow" then
			local far = anchor(Vector3.new(170, 1, 170))
			add("far", far)
			current.emitters.snow = emitter(far, {
				Texture = lib.asset("flake"),
				EmissionDirection = Enum.NormalId.Bottom,
				Lifetime = NumberRange.new(8, 11),
				SpreadAngle = Vector2.new(35, 35),
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-80, 80),
				Drag = 0.6,
				LightInfluence = 0.5,
			})
			local near = anchor(Vector3.new(36, 1, 36))
			add("near", near)
			current.emitters.bokeh = emitter(near, {
				Texture = lib.asset("flake"),
				EmissionDirection = Enum.NormalId.Bottom,
				Lifetime = NumberRange.new(4, 6),
				SpreadAngle = Vector2.new(40, 40),
				Drag = 0.8,
				LightInfluence = 0.3,
			})
			local mist = anchor(Vector3.new(120, 6, 120))
			add("mist", mist)
			current.emitters.mist = emitter(mist, {
				Texture = lib.asset("glowdot"),
				EmissionDirection = Enum.NormalId.Top,
				Speed = NumberRange.new(0.3, 0.8),
				Lifetime = NumberRange.new(6, 9),
				Rotation = NumberRange.new(0, 360),
				LightInfluence = 0.8,
			})
		elseif mode == "Starfall" then
			local sky = anchor(Vector3.new(1400, 1, 1400))
			add("sky", sky)
			current.emitters.stars = emitter(sky, {
				Texture = lib.asset("sparkle"),
				Speed = NumberRange.new(0),
				Lifetime = NumberRange.new(2.5, 5),
				LockedToPart = true,
				LightInfluence = 0,
				Rotation = NumberRange.new(0, 90),
			})
			local meteors = anchor(Vector3.new(900, 1, 900))
			add("meteors", meteors)
			current.emitters.meteors = emitter(meteors, {
				Texture = lib.asset("meteor"),
				Orientation = Enum.ParticleOrientation.VelocityParallel,
				EmissionDirection = Enum.NormalId.Bottom,
				Lifetime = NumberRange.new(1.2, 1.8),
				SpreadAngle = Vector2.new(6, 6),
				LockedToPart = true,
				LightInfluence = 0,
			})
			current.yaw = math.random() * math.pi * 2
		end
	end

	local indoor = 1 -- 1 outside, 0 under a roof; eased
	local flash, gloom = 0, 0
	local splashBudget = 0

	local function paintEmitters(now, dt, camCF)
		local mode = current.mode
		local e = current.emitters
		local intensity = flags["Weather intensity"] / 100
		local size = flags["Weather size"] / 100
		local glow = flags["Weather glow"] / 100
		local speed = flags["Weather speed"] / 100
		local wind = flags["Weather wind"] / 100
		local camPos = camCF.Position
		local look = camCF.LookVector
		local ahead = Vector3.new(look.X, 0, look.Z)
		ahead = ahead.Magnitude > 0.01 and ahead.Unit or Vector3.zero

		if mode == "Rain" then
			local col, alpha = color("Rain")
			local tilt = CFrame.Angles(0, 0, -wind * 0.45)
			current.far.CFrame = CFrame.new(camPos + ahead * 25 + Vector3.new(-wind * 30, 48, 0)) * tilt
			current.near.CFrame = CFrame.new(camPos + ahead * 6 + Vector3.new(-wind * 8, 16, 0)) * tilt
			local fade = seq({ { 0, 1 }, { 0.1, 1 - alpha }, { 0.85, 1 - alpha }, { 1, 1 } })
			for _, name in { "rain", "rainNear" } do
				local em = e[name]
				em.Color = ColorSequence.new(col)
				em.Transparency = fade
				em.LightEmission = glow * 0.6
				em.Brightness = 1 + glow * 2.5
			end
			e.rain.Size = seq({ { 0, 2.4 * size, 0.6 * size }, { 1, 2.4 * size, 0.6 * size } })
			e.rain.Speed = NumberRange.new(85 * speed, 110 * speed)
			e.rain.Rate = 1400 * intensity * indoor
			e.rainNear.Size = seq({ { 0, 1.6 * size, 0.3 * size }, { 1, 1.6 * size, 0.3 * size } })
			e.rainNear.Speed = NumberRange.new(55 * speed, 70 * speed)
			e.rainNear.Rate = 260 * intensity * indoor

			-- droplets bounce off whatever the rain lands on
			e.splash.Color = ColorSequence.new(col)
			e.splash.Size = seq({ { 0, 0.14 * size }, { 1, 0 } })
			e.splash.Speed = NumberRange.new(5 * speed, 11 * speed)
			e.splash.Transparency = seq({ { 0, 1 - alpha }, { 1, 1 } })
			e.splash.LightEmission = glow * 0.7
			e.ring.Color = ColorSequence.new(col)
			e.ring.Size = seq({ { 0, 0.05 * size }, { 1, 0.9 * size } })
			e.ring.Transparency = seq({ { 0, 0.4 + (1 - alpha) * 0.5 }, { 1, 1 } })
			e.ring.LightEmission = glow * 0.5
			if flags["Splashes"] then
				splashBudget += dt * 160 * intensity * indoor
				local exclude = { workspace.CurrentCamera, LocalPlayer.Character, folder }
				rayParams.FilterDescendantsInstances = exclude
				while splashBudget >= 1 do
					splashBudget -= 1
					local angle, radius = math.random() * math.pi * 2, math.sqrt(math.random()) * 45
					local origin = camPos + Vector3.new(math.cos(angle) * radius, 60, math.sin(angle) * radius)
					local hit = workspace:Raycast(origin, Vector3.new(0, -160, 0), rayParams)
					if hit then
						current.splashAttachment.WorldPosition = hit.Position + hit.Normal * 0.05
						e.splash:Emit(3)
						e.ring:Emit(1)
					end
				end
			end

			-- thunder: a double flash every so often
			if flags["Thunder"] and now >= current.nextThunder then
				current.nextThunder = now + math.random(7, 20)
				current.strike = now
			end
			if current.strike then
				local t = now - current.strike
				local first = math.max(0, 1 - t / 0.12)
				local second = t > 0.16 and math.max(0, 1 - (t - 0.16) / 0.35) or 0
				flash = math.max(first * 0.55, second * 0.4)
				if t > 0.6 then
					current.strike = nil
				end
			else
				flash = 0
			end
		elseif mode == "Snow" then
			local col, alpha = color("Snow")
			current.far.CFrame = CFrame.new(camPos + ahead * 20 + Vector3.new(-wind * 20, 40, 0))
			current.near.CFrame = CFrame.new(camPos + ahead * 4 + Vector3.new(-wind * 4, 12, 0))
			current.mist.CFrame = CFrame.new(camPos + Vector3.new(0, -2, 0))
			-- the drift wanders slowly so the flakes never fall in straight lines
			local drift = Vector3.new(wind * 4 + math.sin(now * 0.37) * 1.4, -0.7, math.cos(now * 0.29) * 1.1)
			local fade = seq({ { 0, 1 }, { 0.12, 1 - alpha }, { 0.85, 1 - alpha }, { 1, 1 } })
			e.snow.Color = ColorSequence.new(col)
			e.snow.Transparency = fade
			e.snow.Size = seq({ { 0, 0.3 * size, 0.14 * size }, { 1, 0.3 * size, 0.14 * size } })
			e.snow.Speed = NumberRange.new(3 * speed, 6 * speed)
			e.snow.Acceleration = drift
			e.snow.LightEmission = glow * 0.8
			e.snow.Brightness = 1 + glow * 2
			e.snow.Rate = 900 * intensity * indoor
			e.bokeh.Color = ColorSequence.new(col)
			e.bokeh.Transparency = seq({ { 0, 1 }, { 0.2, 0.55 + (1 - alpha) * 0.4 }, { 0.8, 0.55 + (1 - alpha) * 0.4 }, { 1, 1 } })
			e.bokeh.Size = seq({ { 0, 0.8 * size, 0.3 * size }, { 1, 0.8 * size, 0.3 * size } })
			e.bokeh.Speed = NumberRange.new(1.5 * speed, 3 * speed)
			e.bokeh.Acceleration = drift * 0.6
			e.bokeh.LightEmission = glow
			e.bokeh.Rate = 40 * intensity * indoor
			e.mist.Color = ColorSequence.new(col)
			e.mist.Size = seq({ { 0, 6 * size }, { 1, 9 * size } })
			e.mist.Transparency = seq({ { 0, 1 }, { 0.5, 0.93 }, { 1, 1 } })
			e.mist.LightEmission = glow * 0.4
			e.mist.Rate = flags["Snow mist"] and 14 * intensity * indoor or 0
			flash = 0
		elseif mode == "Starfall" then
			local col = color("Star")
			current.sky.CFrame = CFrame.new(camPos + Vector3.new(0, 260, 0))
			-- meteors cross the sky on a slant that slowly turns with the wind
			current.yaw += dt * wind * 0.05
			current.meteors.CFrame = CFrame.new(camPos + Vector3.new(0, 300, 0)) * CFrame.Angles(0, current.yaw, 0) * CFrame.Angles(0, 0, math.rad(62))
			e.stars.Color = ColorSequence.new(col, Color3.new(1, 1, 1))
			e.stars.Size = seq({ { 0, 0 }, { 0.5, 3.2 * size, 1.4 * size }, { 1, 0 } })
			e.stars.Transparency = seq({ { 0, 1 }, { 0.5, 0.05 }, { 1, 1 } })
			e.stars.Brightness = 1 + glow * 4
			e.stars.LightEmission = 1
			e.stars.Rate = flags["Twinkling stars"] and 140 * intensity or 0
			e.meteors.Color = ColorSequence.new(col, col:Lerp(rgb(255, 185, 235), 0.55))
			e.meteors.Size = seq({ { 0, 16 * size, 6 * size }, { 1, 16 * size, 6 * size } })
			e.meteors.Transparency = seq({ { 0, 1 }, { 0.12, 0.03 }, { 0.7, 0.15 }, { 1, 1 } })
			e.meteors.Speed = NumberRange.new(230 * speed, 330 * speed)
			e.meteors.Brightness = 2 + glow * 6
			e.meteors.LightEmission = 1
			e.meteors.Rate = 7 * intensity
			flash = 0
		else
			flash = 0
		end
	end

	-- sky extras that run alongside any weather
	local extras = {}
	local function updateExtras(now, dt, camCF)
		local camPos = camCF.Position
		local wind = flags["Weather wind"] / 100

		if flags["Aurora"] then
			if not extras.aurora then
				local part = anchor(Vector3.new(1600, 1, 1600))
				extras.aurora = part
				extras.auroraEmitter = emitter(part, {
					Texture = lib.asset("aurora"),
					Orientation = Enum.ParticleOrientation.FacingCameraWorldUp,
					EmissionDirection = Enum.NormalId.Top,
					Speed = NumberRange.new(2, 6),
					SpreadAngle = Vector2.new(80, 80),
					Lifetime = NumberRange.new(10, 16),
					LockedToPart = true,
					LightInfluence = 0,
					LightEmission = 1,
					Rotation = NumberRange.new(-4, 4),
				})
			end
			local e = extras.auroraEmitter
			local intensity = flags["Aurora intensity"] / 100
			extras.aurora.CFrame = CFrame.new(camPos + Vector3.new(0, 210, 0))
			e.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, color("Aurora")),
				ColorSequenceKeypoint.new(0.55, color("Aurora"):Lerp(color("Aurora tail"), 0.5)),
				ColorSequenceKeypoint.new(1, color("Aurora tail")),
			})
			e.Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 150, 50),
				NumberSequenceKeypoint.new(1, 190, 50),
			})
			e.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.3, 1 - 0.65 * intensity),
				NumberSequenceKeypoint.new(0.7, 1 - 0.55 * intensity),
				NumberSequenceKeypoint.new(1, 1),
			})
			e.Brightness = 1 + intensity * 2
			e.Rate = 1 + 3 * intensity
		elseif extras.aurora then
			extras.auroraEmitter.Rate = 0
			table.insert(dying, { part = extras.aurora, at = os.clock() + 17 })
			extras.aurora, extras.auroraEmitter = nil, nil
		end

		local kind = flags["Ambient particles"]
		if kind ~= extras.ambientKind then
			if extras.ambient then
				extras.ambientEmitter.Rate = 0
				table.insert(dying, { part = extras.ambient, at = os.clock() + 12 })
				extras.ambient, extras.ambientEmitter = nil, nil
			end
			extras.ambientKind = kind
			if kind ~= "Off" then
				local part = anchor(Vector3.new(70, 26, 70))
				extras.ambient = part
				local props = {
					Shape = Enum.ParticleEmitterShape.Box,
					ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
					Texture = lib.asset(kind == "Petals" and "flake" or "glowdot"),
					LightInfluence = 0.2,
				}
				extras.ambientEmitter = emitter(part, props)
			end
		end
		if extras.ambient then
			local e = extras.ambientEmitter
			local col = color("Ambient particle")
			local density = flags["Ambient density"] / 100
			extras.ambient.CFrame = CFrame.new(camPos + Vector3.new(0, 4, 0))
			e.Color = ColorSequence.new(col)
			if kind == "Fireflies" then
				e.Size = NumberSequence.new(0.3, 0.12)
				e.Speed = NumberRange.new(0.4, 1.4)
				e.SpreadAngle = Vector2.new(180, 180)
				e.Lifetime = NumberRange.new(4, 7)
				e.Acceleration = Vector3.new(math.sin(now * 0.6) * 0.3, math.sin(now * 0.9) * 0.2, 0)
				e.Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.18, 0.1),
					NumberSequenceKeypoint.new(0.36, 0.75), NumberSequenceKeypoint.new(0.55, 0.05),
					NumberSequenceKeypoint.new(0.78, 0.6), NumberSequenceKeypoint.new(1, 1),
				})
				e.LightEmission = 1
				e.Brightness = 3
				e.Rate = 30 * density
			elseif kind == "Dust" then
				e.Size = NumberSequence.new(0.09, 0.04)
				e.Speed = NumberRange.new(0.05, 0.3)
				e.SpreadAngle = Vector2.new(180, 180)
				e.Lifetime = NumberRange.new(8, 12)
				e.Acceleration = Vector3.new(wind * 0.2, 0.02, 0)
				e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, 0.45), NumberSequenceKeypoint.new(0.7, 0.45), NumberSequenceKeypoint.new(1, 1) })
				e.LightEmission = 0.3
				e.Brightness = 1.5
				e.Rate = 90 * density
			elseif kind == "Embers" then
				e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.18, 0.06), NumberSequenceKeypoint.new(1, 0) })
				e.Speed = NumberRange.new(1.5, 4)
				e.EmissionDirection = Enum.NormalId.Top
				e.SpreadAngle = Vector2.new(35, 35)
				e.Lifetime = NumberRange.new(3, 5)
				e.Acceleration = Vector3.new(wind * 2 + math.sin(now * 1.3) * 0.8, 1.2, math.cos(now * 1.1) * 0.6)
				e.Color = ColorSequence.new(col, col:Lerp(rgb(255, 40, 10), 0.6))
				e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(0.5, 0.3), NumberSequenceKeypoint.new(1, 1) })
				e.LightEmission = 1
				e.Brightness = 4
				e.Rate = 35 * density
			elseif kind == "Petals" then
				e.Size = NumberSequence.new(0.35, 0.12)
				e.Speed = NumberRange.new(0.8, 1.8)
				e.EmissionDirection = Enum.NormalId.Bottom
				e.SpreadAngle = Vector2.new(40, 40)
				e.Lifetime = NumberRange.new(7, 10)
				e.Rotation = NumberRange.new(0, 360)
				e.RotSpeed = NumberRange.new(-120, 120)
				e.Drag = 0.5
				e.Acceleration = Vector3.new(wind * 2 + math.sin(now * 0.7) * 1.2, -0.6, math.cos(now * 0.5) * 0.8)
				e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.1, 0.15), NumberSequenceKeypoint.new(0.85, 0.15), NumberSequenceKeypoint.new(1, 1) })
				e.LightEmission = 0.2
				e.Brightness = 1.2
				e.Rate = 25 * density
			end
		end
	end

	local function updateWeather(now, dt)
		local mode = flags["Weather"] or "Off"
		if mode ~= current.mode then
			if mode == "Off" then
				retire()
			else
				build(mode)
			end
		end
		for i = #dying, 1, -1 do
			if os.clock() > dying[i].at then
				dying[i].part:Destroy()
				table.remove(dying, i)
			end
		end
		local camera = workspace.CurrentCamera
		if not camera then
			return { night = false }
		end
		if folder.Parent ~= workspace then
			folder.Parent = workspace
		end
		local camCF = camera.CFrame

		-- rain and snow stop falling on you under a roof
		rayParams.FilterDescendantsInstances = { camera, LocalPlayer.Character, folder }
		local roof = not lib.weatherIgnoreRoof and workspace:Raycast(camCF.Position, Vector3.new(0, 120, 0), rayParams)
		indoor += ((roof and 0 or 1) - indoor) * math.min(1, dt * 3)

		if current.mode ~= "Off" then
			paintEmitters(now, dt, camCF)
		else
			flash = 0
		end
		updateExtras(now, dt, camCF)

		-- overcast mood while it rains, plus the thunder flash
		local gloomTarget = (current.mode == "Rain" and flags["Overcast"]) and 1 or 0
		gloom += (gloomTarget - gloom) * math.min(1, dt * 1.5)
		if gloom > 0.01 or flash > 0.001 then
			local cc = ownEffect("weather", "ColorCorrectionEffect")
			cc.Brightness = -0.06 * gloom + flash
			cc.Saturation = -0.28 * gloom
			cc.Contrast = 0.08 * gloom
			cc.TintColor = Color3.new(1, 1, 1):Lerp(rgb(214, 226, 245), gloom)
		else
			dropEffect("weather")
		end
		return { night = current.mode == "Starfall" and flags["Night sky"] }
	end

	---------------------------------------------------------------- lifecycle

	local last = os.clock()
	local conn = RunService.RenderStepped:Connect(function()
		local now = os.clock()
		local dt = math.min(now - last, 0.1)
		last = now
		local ok, err = pcall(function()
			watch(now)
			local state = updateWeather(now, dt)
			updateWorld(now, dt, state)
		end)
		if not ok then
			(getgenv and getgenv() or _G).__skeetWorldError = err
		end
	end)

	win:OnDestroy(function()
		conn:Disconnect()
		if saveAt then
			flush()
		end
		releaseAll()
		for name in owned do
			dropEffect(name)
		end
		folder:Destroy()
		screen:Destroy()
	end)
end
