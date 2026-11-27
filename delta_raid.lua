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

	Route (v8): one plan from where we stand to the chosen exit (the farthest one by default).
	Loot is inserted where it costs the least detour (cheapest insertion), only while it pays
	at least "Detour value" rubles per stud, fits the free slots and the time left. The plan is
	rebuilt after every stop from the current spot, so the bot keeps moving towards the exit
	and never walks back for something it passed; opened / taken / failed things are remembered
	for the whole raid (twice failed = never again).
	Inventory (v9): everything worth anything is taken while there is room ("even junk"); when the
	bags are full the cheapest slot by POTENTIAL is dropped (Remotes.DropItem, the backpack's own
	drop) for something clearly better. Potential of a slot = unit sell value x min(stack size,
	units of it we can really get: what the slot holds + copies known on the loot ahead). The
	slot tier list (delta_tiers.lua, generated from the game) gives the full-slot values. Never
	dropped: weapons, ammo / magazines for our guns, the med kit, one food + one drink, starting
	gear (protected list).
	Values are what our traders pay: Price x the best Buy rate of Mihkel / Nurse / Blaze for the
	item type x amount (x durability). Single items are taken by value per inventory slot,
	stacks to the same item merge. What was seen where is counted in delta_loot_learn.json.
	Unreachable things: a standing spot needs head room and a free eye line to the thing, loose
	items squeezed between two surfaces (inside floors / ceilings) are dropped right away.
	Fights: the bot turns to the enemy and the combat tab's silent aim + auto fire shoot (forced
	on for bots during the raid, the menu values are not touched). Mines get a solid local
	block around them (the path goes round) and are shot from a safe distance when in sight.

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
	g:Slider("Min loot value", { min = 0, max = 20000, step = 100, default = 300, format = function(v) return v .. " rub" end, flag = "Raid min value", info = "Containers (estimated), bodies and loose items worth less (to our traders) are skipped." })
	g:Slider("Min value per slot", { min = 0, max = 10000, step = 100, default = 0, format = function(v) return v .. " rub" end, flag = "Raid slot value", info = "An item is only taken when it pays at least this much for the inventory slot it uses. Stacks onto an item we carry are free." })
	g:Slider("Detour value", { min = 1, max = 60, default = 10, format = function(v) return v .. " rub/st" end, flag = "Raid detour", info = "Loot is only added to the route when it pays this much per extra stud walked." })
	g:Dropdown("Route end", { "Farthest exit", "Nearest exit" }, { default = "Farthest exit", flag = "Raid exit mode", info = "Farthest: crosses the map, looting on the way, then leaves there." })
	g:Checkbox("Use silent aim & auto fire", { default = true, flag = "Raid silent", info = "Forces the combat tab's silent aim + auto fire on hostile bots during the raid." })
	g:Checkbox("Need meds to start", { default = true, flag = "Raid need meds", info = "No raid without at least one bandage / medkit: bleeding kills without one." })
	g:Checkbox("Avoid kill zones", { default = true, flag = "Raid danger zones", info = "Spots where we took a heavy hit are remembered (delta_raid_danger.json) and loot near them is skipped." })
	g:Checkbox("Avoid mines", { default = true, flag = "Raid mines" })
	g:Checkbox("Shoot mines", { default = true, flag = "Raid shoot mines", info = "Shoots mines in sight from 15-60 studs before walking past them." })
	local bestLabel = g:Label("Best per slot: (learning)")
	g:Slider("Swap margin", { min = 0, max = 200, step = 5, default = 25, suffix = "%", flag = "Raid swap margin", info = "A full bag drops its cheapest slot only for something this much more valuable (by potential)." })
	local recLabel = g:Label("Route recording: off")
	g:Button("Record route: start", function() getgenv().__delta_route_rec(true) end)
	g:Button("Record route: stop & save", function() getgenv().__delta_route_rec(false) end)
	g:Button("Copy last route to clipboard", function()
		local f = getgenv().__delta_route_last
		if f and isfile(f) then
			setclipboard(readfile(f))
			lib:Log("Route copied: " .. f)
		else
			lib:Log("No route recorded yet")
		end
	end)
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
		getgenv().__delta_force_silent = nil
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
	local lastLogged
	local function status(s)
		statusLabel.label.Text = "Raid: " .. s
		getgenv().__delta_raid_statusText = s
		-- the log keeps changes only (numbers aside), a fight is one line, not hundreds
		local key = string.gsub(s, "%d+", "#")
		if key ~= lastLogged then
			lastLogged = key
			logLine(s)
		end
	end
	getgenv().__delta_raid_status = status

	---------------------------------------------------------------- item values / learning

	local ItemsList = ReplicatedStorage:WaitForChild("ItemsList")
	local function price(id)
		local it = ItemsList:FindFirstChild(id)
		local p = it and it:FindFirstChild("ItemProperties")
		return p and tonumber(p:GetAttribute("Price")) or 0, p and p:GetAttribute("ItemType")
	end
	-- what our three traders pay per item type (best Buy rate of Mihkel / Nurse / Blaze)
	local SELL = {
		Barter = 0.6, Food = 0.75, Medical = 0.65, Ammo = 0.7, Grenade = 0.7, Filter = 0.65, Magazine = 0.5,
		RepairKit = 0.5, Buildable = 0.55, Extra = 0.4, Front = 0.4, Handle = 0.4, Muzzle = 0.4, Sight = 0.4,
		Stock = 0.4, Clothing = 0.35, RangedWeapon = 0.35, Visor = 0.4, HelmetMask = 0.4,
	}
	pcall(function()
		local vt = require(ReplicatedStorage.Modules.UniversalTables).ReturnTable("Vendor")
		for _, npc in { "Mihkel", "Nurse", "Blaze" } do
			local tt = vt[npc] and vt[npc].TradeItemTypes
			for typ, x in tt or {} do
				if type(x) == "table" and tonumber(x.Buy) and tonumber(x.Buy) > (SELL[typ] or 0) then SELL[typ] = tonumber(x.Buy) end
			end
		end
	end)
	local function stackSize(id)
		local it = ItemsList:FindFirstChild(id)
		local p = it and it:FindFirstChild("ItemProperties")
		return p and tonumber(p:GetAttribute("StackSize")) or 1
	end
	-- rubles to us for this item as it is (amount, durability)
	local function itemValue(item)
		if item.Name == "Rubles" then return tonumber(item:GetAttribute("Amount")) or 0 end
		local p, typ = price(item.Name)
		local v = p * (SELL[typ or ""] or 0.3) * (tonumber(item:GetAttribute("Amount")) or 1)
		local it = ItemsList:FindFirstChild(item.Name)
		local pr = it and it:FindFirstChild("ItemProperties")
		local maxD = pr and tonumber(pr:GetAttribute("OriginalMaxDurability") or pr:GetAttribute("MaxDurability"))
		local d = tonumber(item:GetAttribute("Durability"))
		if maxD and maxD > 0 and d then v *= math.clamp(d / maxD, 0, 1) end
		return v
	end
	local TIERS = getgenv().__delta_tiers or {}
	-- a full slot of this item (a whole stack): the tier list, else computed live
	local function fullSlotValue(id)
		if id == "Rubles" then return 0 end
		local t = TIERS[id]
		if t then return t.slot end
		local p, typ = price(id)
		return p * (SELL[typ or ""] or 0.3) * stackSize(id)
	end
	-- one unit to us (no durability)
	local function unitValue(id)
		if id == "Rubles" then return 1 end
		local t = TIERS[id]
		if t then return t.price * t.rate end
		local p, typ = price(id)
		return p * (SELL[typ or ""] or 0.3)
	end
	-- copies of each item we know we can still pick up (refreshed by every scan)
	local knownAvail = {}
	-- potential of a slot holding `amount` of id (+ `extra` more known reachable)
	local function potential(id, amount, extra)
		local stack = stackSize(id)
		if id == "Rubles" then return amount end
		return unitValue(id) * math.min(stack, amount + (extra or 0))
	end
	getgenv().__delta_raid_tier = function(id) return TIERS[id] end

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
	-- how often each item shows up (containers, bodies): learn.__items[id] = { seen, amount }
	local function countSeen(items)
		learn.__items = learn.__items or {}
		for _, it in items do
			local e = learn.__items[it.Name] or { 0, 0 }
			e[1] += 1
			e[2] += tonumber(it:GetAttribute("Amount")) or 1
			learn.__items[it.Name] = e
		end
		pcall(writefile, LEARN, HttpService:JSONEncode(learn))
	end
	-- best items for money: value per full slot x how often they come up
	local function bestItems(n)
		local rows = {}
		for id, e in learn.__items or {} do
			local v = fullSlotValue(id)
			if v > 0 then table.insert(rows, { id = id, slot = v, seen = e[1], score = v * math.min(1, e[1] / 5) }) end
		end
		table.sort(rows, function(a, b) return a.score > b.score end)
		local out = {}
		for i = 1, math.min(n or 5, #rows) do table.insert(out, rows[i]) end
		return out
	end
	local function showBest()
		local parts = {}
		for _, r in bestItems(4) do table.insert(parts, string.format("%s %.1fk", r.id, r.slot / 1000)) end
		bestLabel:SetText(#parts > 0 and ("Best per slot: " .. table.concat(parts, ", ")) or "Best per slot: (learning)")
	end
	showBest()
	getgenv().__delta_raid_best = function(n)
		local out = {}
		for _, r in bestItems(n or 20) do table.insert(out, string.format("%s: %d rub/slot, seen %dx", r.id, r.slot, r.seen)) end
		return out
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
	-- a partial stack of this item in our bags: taking more of it costs no slot
	local function mergeable(id)
		local me = rsMe()
		local size = stackSize(id)
		if size <= 1 then return false end
		for _, it in me and me.Inventory:GetChildren() or {} do
			local n = it:FindFirstChild("Inventory")
			for _, x in n and n:GetChildren() or {} do
				if x.Name == id and (tonumber(x:GetAttribute("Amount")) or 1) < size then return true end
			end
		end
		return false
	end
	local function gv() local me = rsMe() return me and me.Status.GameplayVariables end

	-- our loot slots that may be dropped for something better: { item, pot }
	local function lootSlots()
		local me = rsMe()
		if not me then return {} end
		-- what our guns use
		local mags, ammo = {}, {}
		for _, it in me.Inventory:GetChildren() do
			local p = ItemsList:FindFirstChild(it.Name) and ItemsList[it.Name]:FindFirstChild("ItemProperties")
			local compat = p and p:FindFirstChild("CompatibleMagazines")
			for _, m in compat and compat:GetChildren() or {} do
				mags[m.Name] = true
				local mp = ItemsList:FindFirstChild(m.Name) and ItemsList[m.Name]:FindFirstChild("ItemProperties")
				if mp and mp:GetAttribute("AmmoType") then ammo[mp:GetAttribute("AmmoType")] = true end
			end
			local own = it:GetAttribute("LoadedAmmo") and p and p:GetAttribute("AmmoType")
			if own then ammo[own] = true end
			-- the gun's calibre from its default round (CompatibleMagazines is empty on some guns)
			local rw = ReplicatedStorage.RangedWeapons:FindFirstChild(it.Name)
			local def = rw and rw:GetAttribute("DefaultAmmo")
			local dp = def and ItemsList:FindFirstChild(def) and ItemsList[def]:FindFirstChild("ItemProperties")
			local cal = dp and dp:GetAttribute("SlotType")
			if cal then ammo[cal] = true end
		end
		local list, keepFood, keepDrink = {}, true, true
		local healNeed, bleedNeed = 3, 3
		for _, cl in me.Inventory:GetChildren() do
			local n = cl:FindFirstChild("Inventory")
			for _, x in n and n:GetChildren() or {} do
				local p = ItemsList:FindFirstChild(x.Name) and ItemsList[x.Name]:FindFirstChild("ItemProperties")
				local typ = p and p:GetAttribute("ItemType")
				local action = p and p:GetAttribute("ActionName")
				local amt = tonumber(x:GetAttribute("Amount")) or 1
				local keep = mags[x.Name] or (p and ammo[p:GetAttribute("SlotType") or ""])
					or (typ == "Magazine" and p and ammo[p:GetAttribute("AmmoType") or ""]) or typ == "Key" or typ == "Equipment"
				if action == "Heal" then
					if (x.Name == "IFAK" or x.Name == "AI2") and healNeed > 0 then keep = true healNeed -= (x.Name == "IFAK" and 3 or amt) end
					if (x.Name == "Bandage" or x.Name == "WoundDressing") and bleedNeed > 0 then keep = true bleedNeed -= amt end
				end
				if action == "Eat" and keepFood then keep, keepFood = true, false end
				if action == "Drink" and keepDrink then keep, keepDrink = true, false end
				if not keep then
					table.insert(list, { item = x, pot = potential(x.Name, amt, knownAvail[x.Name]), value = itemValue(x) })
				end
			end
		end
		-- starting gear stays (the protected list, cheapest copies kept)
		if FARM.unprotected then list = FARM.unprotected(list, function(e) return e.item end) end
		table.sort(list, function(a, b) return a.pot < b.pot end)
		return list
	end
	getgenv().__delta_raid_slots = function()
		local out = {}
		for _, e in lootSlots() do table.insert(out, string.format("%s x%s pot=%d", e.item.Name, tostring(e.item:GetAttribute("Amount") or 1), math.floor(e.pot))) end
		return out
	end
	-- make room for an item of potential `pot`: drop the cheapest slot if it is worth it
	local function makeRoom(pot, label)
		local worst = lootSlots()[1]
		if not worst then return false end
		local margin = 1 + (flags["Raid swap margin"] or 25) / 100
		if pot <= worst.pot * margin + 50 then return false end
		status(string.format("dropping %s (%d) for %s (%d)", worst.item.Name, math.floor(worst.pot), label, math.floor(pot)))
		pcall(function() Remotes.DropItem:FireServer(worst.item) end)
		local t0 = os.clock()
		while worst.item.Parent and worst.item.Parent.Name == "Inventory" and os.clock() - t0 < 1.5 do task.wait(0.05) end
		task.wait(0.25)
		return true
	end
	-- value of a slot's worth of loot to us right now: all of it while there is room,
	-- only the gain over our worst slot once full
	local function worstPot()
		local w = lootSlots()[1]
		return w and w.pot or 0
	end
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

	local medKit, medNeeded, inDangerZone -- defined further down, used by the scan / route
	local opened = {} -- container -> true (looted or empty)
	local failed = {} -- target inst -> time it failed (skip for a while)
	local failCount = {} -- target inst -> failures; 2 = never again this raid
	local reachCache = {} -- inst -> path length or false
	local function dead(inst) return opened[inst] or (failCount[inst] or 0) >= 2 end
	local function fail(inst)
		failed[inst] = os.clock()
		failCount[inst] = (failCount[inst] or 0) + 1
	end

	local function partOf(m) return m:IsA("BasePart") and m or m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart", true) end

	-- what of these items is worth a slot: total value, slots it needs
	-- what these items are worth to us: everything while there is room, once the bags are full
	-- only what beats our worst slot (by potential)
	local fullNow, worstNow = false, 0
	local function takeable(items)
		local minSlot = flags["Raid slot value"] or 0
		local v, slots = 0, 0
		for _, it in items do
			local iv = itemValue(it)
			local merge = mergeable(it.Name)
			if iv > 0 and (iv >= minSlot or merge) then
				if fullNow and not merge then
					local gain = potential(it.Name, tonumber(it:GetAttribute("Amount")) or 1, knownAvail[it.Name]) - worstNow
					if gain > 0 then
						v += gain
						slots += 1
					end
				else
					v += iv
					if not merge then slots += 1 end
				end
			end
		end
		return v, slots
	end

	-- a loose item squeezed between two surfaces (inside a floor / ceiling): nobody gets there
	local squeezeParams = RaycastParams.new()
	squeezeParams.FilterType = Enum.RaycastFilterType.Exclude
	local squeezed = {}
	local function isSqueezed(m, part)
		local c = squeezed[m]
		if c ~= nil then return c end
		squeezeParams.FilterDescendantsInstances = { m, LocalPlayer.Character, workspace.CurrentCamera, workspace:FindFirstChild("NoCollision"), workspace:FindFirstChild("RenderCulling"), workspace:FindFirstChild("DroppedItems") }
		local p = part.Position
		local up = workspace:Raycast(p, Vector3.new(0, 3.5, 0), squeezeParams)
		local down = workspace:Raycast(p, Vector3.new(0, -3.5, 0), squeezeParams)
		-- a slit no hand reaches into (shelves are higher than this; the standing spot and eye
		-- line checks catch the rest)
		c = up ~= nil and down ~= nil and (up.Position.Y - down.Position.Y) < 2.2
		squeezed[m] = c
		return c
	end

	local function scanTargets()
		local out = {}
		local minV = flags["Raid min value"] or 300
		-- full bags: targets are worth only what they improve
		fullNow = freeSlots() <= (flags["Raid leave slots"] or 2)
		worstNow = fullNow and worstPot() or 0
		-- copies we can still get: loose items, bodies, opened boxes (known contents)
		table.clear(knownAvail)
		local function seeAll(folder)
			for _, x in folder and folder:GetChildren() or {} do
				knownAvail[x.Name] = (knownAvail[x.Name] or 0) + (tonumber(x:GetAttribute("Amount")) or 1)
			end
		end
		local contF = workspace:FindFirstChild("Containers")
		for _, c in contF and contF:GetDescendants() or {} do
			if c:IsA("Model") and c:FindFirstChild("Inventory") and not dead(c) then seeAll(c.Inventory) end
		end
		local dropF = workspace:FindFirstChild("DroppedItems")
		for _, m in dropF and dropF:GetChildren() or {} do
			if not dead(m) then
				if m:FindFirstChild("Inventory") then seeAll(m.Inventory) else knownAvail[m.Name] = (knownAvail[m.Name] or 0) + (tonumber(m:GetAttribute("Amount")) or 1) end
			end
		end
		local cont = workspace:FindFirstChild("Containers")
		for _, c in cont and cont:GetDescendants() or {} do
			if c:IsA("Model") and c:FindFirstChild("Inventory") and c:FindFirstChild("Properties") and not dead(c) then
				local kind = c:GetAttribute("DisplayName") or c.Name
				local items = c.Inventory:GetChildren()
				local v, known, slots
				if #items == 0 and c:GetAttribute("CanSpawnLoot") ~= true then
					-- opened before (by us or anyone) and emptied: the loot only spawns once
					v, known, slots = 0, true, 0
				elseif #items > 0 then
					v, slots = takeable(items)
					known = true
				else
					v, known = estimate(kind)
					slots = 3
					-- full: an unopened box is worth what its average slot beats our worst
					if fullNow then v = math.max(0, v - worstNow * 3) end
				end
				if v >= minV and partOf(c) then table.insert(out, { inst = c, kind = kind, value = v, known = known, type = "container", slots = slots }) end
			end
		end
		local dropped = workspace:FindFirstChild("DroppedItems")
		for _, m in dropped and dropped:GetChildren() or {} do
			local part = not dead(m) and partOf(m)
			if part then
				if m:FindFirstChildOfClass("Humanoid") then
					local inv = m:FindFirstChild("Inventory")
					local v, slots = takeable(inv and inv:GetChildren() or {})
					if v >= minV then table.insert(out, { inst = m, kind = "Body", value = v, known = true, type = "body", slots = slots }) end
				elseif not isSqueezed(m, part) then
					local v = itemValue(m)
					if fullNow and not mergeable(m.Name) then
						v = math.max(0, potential(m.Name, tonumber(m:GetAttribute("Amount")) or 1, (knownAvail[m.Name] or 1) - 1) - worstNow)
					end
					if medNeeded(m.Name) then v = math.max(v, minV) end
					if v >= minV and (v >= (flags["Raid slot value"] or 0) or mergeable(m.Name) or medNeeded(m.Name)) then
						table.insert(out, { inst = m, kind = m:GetAttribute("DisplayName") or m.Name, value = v, known = true, type = "item", slots = mergeable(m.Name) and 0 or 1 })
					end
				end
			end
		end
		-- hostiles around each one (a pack guarding it is not worth our life)
		local alive = {}
		local zones = workspace:FindFirstChild("AiZones")
		for _, z in zones and zones:GetChildren() or {} do
			for _, m in z:GetChildren() do
				local h = m:IsA("Model") and m:FindFirstChildOfClass("Humanoid")
				local head = h and h.Health > 0 and m:FindFirstChild("Head")
				if head and m:GetAttribute("Faction") and m:GetAttribute("Faction") ~= "Wastelanders" then
					-- Rogue Wastelanders snipe (one shot took 73 hp): they weigh double
					table.insert(alive, { p = head.Position, w = m.Name == "RogueWastelander" and 2 or 1 })
				end
			end
		end
		for _, t in out do
			local p = partOf(t.inst).Position
			local n = 0
			for _, h in alive do
				if (h.p - p).Magnitude < 50 then n += h.w end
			end
			t.danger = n
		end
		-- medicine the kit lacks counts extra (Med Bags, bodies / boxes known to hold it)
		local healOk, bleedOk = medKit()
		if not (healOk and bleedOk) then
			for _, t in out do
				local bonus = 0
				if t.kind == "Med Bag" and not t.known then bonus = 4000 end
				local inv = t.inst:FindFirstChild("Inventory")
				for _, x in inv and inv:GetChildren() or {} do
					if medNeeded(x.Name) then bonus = math.max(bonus, 5000) end
				end
				if t.type == "item" and medNeeded(t.inst.Name) then bonus = 5000 end
				t.value += bonus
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
		local headParams = RaycastParams.new()
		headParams.FilterType = Enum.RaycastFilterType.Exclude
		headParams.FilterDescendantsInstances = { t.inst, LocalPlayer.Character, workspace.CurrentCamera, workspace:FindFirstChild("NoCollision"), workspace:FindFirstChild("RenderCulling") }
		for _, q in tries do
			-- a person has to fit there (spots inside floors / under ceilings are out)
			local roomy = workspace:Raycast(q - Vector3.new(0, 2.5, 0), Vector3.new(0, 5.5, 0), headParams) == nil
			-- and the thing must be within reach of the eyes vertically
			local dy = part.Position.Y - q.Y
			if not roomy or dy > 4.5 or dy < -5 then continue end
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

	---------------------------------------------------------------- route
	local function exitParts()
		local out = {}
		local f = workspace:FindFirstChild("NoCollision") and workspace.NoCollision:FindFirstChild("ExitLocations")
		for _, e in f and f:GetChildren() or {} do
			if e:IsA("BasePart") then table.insert(out, e) end
		end
		return out
	end
	local chosenExit, chosenGoal
	local function chooseExit(from)
		local list = {}
		for _, e in exitParts() do
			local goal = floorAt(e.Position, e) or e.Position
			local len = pathLen(from, goal)
			if len then table.insert(list, { e = e, goal = goal, len = len }) end
		end
		if #list == 0 then return nil end
		local farthest = flags["Raid exit mode"] ~= "Nearest exit"
		table.sort(list, function(a, b)
			if farthest then return a.len > b.len end
			return a.len < b.len
		end)
		chosenExit, chosenGoal = list[1].e, list[1].goal
		return list[1]
	end

	-- cheapest-insertion route start -> exit; straight lines x1.3 for planning, real paths when walking
	local function buildRoute(start, goal, list, freeSlotsNow, budget)
		local nodes = { { pos = start }, { pos = goal } }
		local function cost(a, b) return (a - b).Magnitude * 1.3 end
		local length = cost(start, goal)
		local slots = 0
		local minRatio = flags["Raid detour"] or 10
		local inRoute = {}
		while true do
			local best, bestRatio, bestAt, bestDelta
			for _, t in list do
				if not inRoute[t] and not (failed[t.inst] and os.clock() - failed[t.inst] < 120) and (t.danger or 0) < 3 and not inDangerZone(partOf(t.inst).Position) then
					local p = partOf(t.inst).Position
					local s = t.slots or 1
					if slots + s <= freeSlotsNow then
						for i = 1, #nodes - 1 do
							local a, b = nodes[i].pos, nodes[i + 1].pos
							local delta = cost(a, p) + cost(p, b) - cost(a, b)
							local ratio = t.value / (delta + 30)
							if length + delta <= budget and (not bestRatio or ratio > bestRatio) then
								best, bestRatio, bestAt, bestDelta = t, ratio, i, delta
							end
						end
					end
				end
			end
			if not best or bestRatio < minRatio then break end
			table.insert(nodes, bestAt + 1, { pos = partOf(best.inst).Position, t = best })
			inRoute[best] = true
			length += bestDelta
			slots += best.slots or 1
		end
		local route = {}
		for i = 2, #nodes - 1 do table.insert(route, nodes[i].t) end
		return route, length
	end

	---------------------------------------------------------------- mines
	local mineFolder = Instance.new("Folder")
	mineFolder.Name = HttpService:GenerateGUID(false)
	mineFolder.Parent = workspace
	local mineBlocks, mineShot = {}, {}
	local function mines()
		local out = {}
		local zones = workspace:FindFirstChild("AiZones")
		for _, z in zones and zones:GetChildren() or {} do
			for _, m in z:GetChildren() do
				if m:IsA("Model") and not m:FindFirstChildOfClass("Humanoid") and not string.find(m.Name, "Anomaly", 1, true) and partOf(m) then
					table.insert(out, m)
				end
			end
		end
		return out
	end
	local function blockMines()
		local _, _, root = FARM.char()
		for m, b in mineBlocks do
			if not m.Parent then b:Destroy() mineBlocks[m] = nil end
		end
		if not flags["Raid mines"] then return end
		for _, m in mines() do
			local p = partOf(m).Position
			-- solid (only for us, it is local) so the navmesh surely carves it out; never on top of us
			if not mineBlocks[m] and not (root and (root.Position - p).Magnitude < 6) then
				local b = Instance.new("Part")
				b.Anchored, b.CanCollide, b.CanQuery, b.CanTouch, b.CastShadow = true, true, false, false, false
				b.Transparency = 1
				b.Size = Vector3.new(7, 6, 7)
				b.CFrame = CFrame.new(p + Vector3.new(0, 1.5, 0))
				local mod = Instance.new("PathfindingModifier")
				mod.Label = "BotBlock"
				mod.Parent = b
				b.Parent = mineFolder
				mineBlocks[m] = b
			end
		end
	end

	---------------------------------------------------------------- combat

	local lastHitAt = 0 -- last time we lost health
	-- spots where a heavy hit landed (snipers we never saw): kept across raids
	local DANGER_FILE = "skeetlib/delta_raid_danger.json"
	local dangerZones = {}
	pcall(function() dangerZones = HttpService:JSONDecode(readfile(DANGER_FILE)) end)
	if type(dangerZones) ~= "table" then dangerZones = {} end
	local function addDangerZone(p)
		for _, z in dangerZones do
			if (Vector3.new(z[1], z[2], z[3]) - p).Magnitude < 15 then
				z[4] = (z[4] or 1) + 1
				pcall(writefile, DANGER_FILE, HttpService:JSONEncode(dangerZones))
				return
			end
		end
		table.insert(dangerZones, { math.floor(p.X), math.floor(p.Y), math.floor(p.Z), 1 })
		pcall(writefile, DANGER_FILE, HttpService:JSONEncode(dangerZones))
	end
	function inDangerZone(p, r)
		if not flags["Raid danger zones"] then return false end
		for _, z in dangerZones do
			if (Vector3.new(z[1], z[2], z[3]) - p).Magnitude < (r or 35) then return true end
		end
		return false
	end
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
	-- "can we hit it": the silent aim's own bullet-arc test when it is loaded (so the bot never
	-- stands in front of a target the silent aim refuses), else a straight ray
	local function canSee(from, part, bot)
		local sil = getgenv().__delta_silent
		if sil and sil.arcClear then
			local speed = (sil.speed and sil.speed()) or 2000
			local d = (part.Position - from).Magnitude
			local ok, clear = pcall(sil.arcClear, from, part.Position + Vector3.new(0, 0.5 * 70 * (d / speed) ^ 2, 0), d / speed, speed, bot)
			if ok then return clear end
		end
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
		-- the silent aim corrects every shot, so the reach is the bullet's, not our aim's
		if flags["Raid silent"] ~= false then
			effRange = v < 1500 and 90 or v < 2400 and 170 or 260
		else
			effRange = v < 1500 and 50 or v < 2400 and 100 or 160
		end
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
		-- the gun's own count first (the FPS controller, then internal magazines like the SKS)
		local ctrl = getgenv().__delta_fps_ctrl
		local b = type(ctrl) == "table" and rawget(ctrl, "Bullets")
		local w = type(ctrl) == "table" and rawget(ctrl, "weapon")
		if type(b) == "number" and w and tool and w.Name == tool.Name then return b end
		if item and item:GetAttribute("LoadedAmmo") ~= nil then return item:GetAttribute("LoadedAmmo") end
		local att = item and item:FindFirstChild("Attachments")
		if not att then return nil end
		for _, m in att:GetChildren() do
			local la = m:GetAttribute("LoadedAmmo")
			if la then return la end
		end
		return 0 -- no magazine in it
	end
	local RELOAD_AT = 3 -- never for a magazine with more rounds than this
	local function reload()
		local n = loaded()
		if n == nil or n > RELOAD_AT then return false end
		status(string.format("reloading (%d left)", n))
		FARM.tap(Enum.KeyCode.R)
		local t0 = os.clock()
		while os.clock() - t0 < 4 and (loaded() or 0) <= n do task.wait(0.1) end
		task.wait(0.3)
		return true
	end
	-- top up between fights when the magazine is below half (no enemy in sight)
	local maintainAmmo
	local function topUp()
		if maintainAmmo and #threats(workspace.CurrentCamera.CFrame.Position) == 0 and os.clock() - lastHitAt > 6 then maintainAmmo() end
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
					if (loaded() or 99) <= RELOAD_AT then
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
	lastHitAt = 0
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
				-- hunger / thirst / bleeding tick a point at a time with nobody around: not a hit
				if lastHp - hum.Health >= 3 or #near > 0 then lastHitAt = os.clock() end
				if lastHp - hum.Health >= 25 and root and game.PlaceId == RAID_PLACE then addDangerZone(root.Position) end
				logLine(string.format("HIT -%.0f (bots near: %s)", lastHp - hum.Health, table.concat(near, "; ")))
			end
			lastHp = hum.Health
		end)
		win:OnDestroy(function() hpConn:Disconnect() end)
	end
	getgenv().__delta_raid_combat = combatStats

	-- fight until nothing hostile is visible; true when something was engaged
	local function fightVisible()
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
			elseif flags["Raid silent"] ~= false then
				-- silent aim + auto fire (forced for the raid) pull the trigger themselves
				lastShot = os.clock()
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
	---------------------------------------------------------------- survival
	-- danger = a hostile in sight, a hit in the last 6 s, or a hostile coming for us (any state
	-- but Idle/Patrol/GotBored, or its Spotting meter rising) within 130 st.
	local CALM = { Idle = true, Patrol = true, GotBored = true, [""] = true }
	local function aggro(m)
		local st = tostring(m:GetAttribute("State") or "")
		return not CALM[st] or (tonumber(m:GetAttribute("Spotting")) or 0) > 0
	end
	local ignorePursuitUntil = 0
	local function pursuers(eye, radius)
		local out = {}
		if os.clock() < ignorePursuitUntil then return out end
		for _, m in bots() do
			local d = (m.Head.Position - eye).Magnitude
			if d <= radius and aggro(m) then table.insert(out, { bot = m, dist = d }) end
		end
		table.sort(out, function(a, b) return a.dist < b.dist end)
		return out
	end
	local function hostilesNear(p, r)
		local n = 0
		for _, m in bots() do
			if (m.Head.Position - p).Magnitude <= r then n += 1 end
		end
		return n
	end
	local function inDanger(eye)
		if not flags["Raid fight"] then return false end
		return #threats(eye) > 0 or os.clock() - lastHitAt < 6 or #pursuers(eye, 130) > 0
	end
	getgenv().__delta_raid_danger = function()
		local eye = workspace.CurrentCamera.CFrame.Position
		return #threats(eye), os.clock() - lastHitAt, #pursuers(eye, 130)
	end

	-- the kit to keep: (1 IFAK or 3 AI-2) for health + (3 bandages or 3 wound dressings) for bleeding
	function medKit()
		local me = rsMe()
		local n = { IFAK = 0, AI2 = 0, Bandage = 0, WoundDressing = 0 }
		for _, d in me and me.Inventory:GetDescendants() or {} do
			if n[d.Name] and d.Parent and d.Parent.Name == "Inventory" then
				n[d.Name] += tonumber(d:GetAttribute("Amount")) or 1
			end
		end
		local healOk = n.IFAK >= 1 or n.AI2 >= 3
		local bleedOk = n.Bandage >= 3 or n.WoundDressing >= 3
		return healOk, bleedOk, n
	end
	getgenv().__delta_raid_medkit = medKit
	-- is this item medicine the kit still lacks?
	function medNeeded(id)
		local healOk, bleedOk = medKit()
		if not healOk and (id == "IFAK" or id == "AI2") then return true end
		if not bleedOk and (id == "Bandage" or id == "WoundDressing" or id == "IFAK") then return true end
		return false
	end
	local function medsCarried()
		local me = rsMe()
		local n = 0
		for _, d in me and me.Inventory:GetDescendants() or {} do
			local it = ItemsList:FindFirstChild(d.Name)
			local pr = it and it:FindFirstChild("ItemProperties")
			if pr and pr:GetAttribute("ActionName") == "Heal" and d.Parent and d.Parent.Name == "Inventory" then n += 1 end
		end
		return n
	end

	-- a spot close by that none of these eyes can see (and we can walk to)
	local coverParams = RaycastParams.new()
	coverParams.FilterType = Enum.RaycastFilterType.Exclude
	local function coverSpot(from, eyes)
		coverParams.FilterDescendantsInstances = { LocalPlayer.Character, workspace.CurrentCamera, workspace:FindFirstChild("AiZones"), workspace:FindFirstChild("NoCollision"), workspace:FindFirstChild("RenderCulling") }
		local cands = {}
		for _, r in { 4, 7, 10, 14 } do
			for k = 0, 11 do
				local a = k / 12 * math.pi * 2
				local q = floorAt(from + Vector3.new(math.cos(a) * r, 2, math.sin(a) * r), LocalPlayer.Character)
				if q and math.abs(q.Y - from.Y) < 4 then table.insert(cands, { q = q, r = r }) end
			end
		end
		for _, c in cands do
			local hidden = true
			for _, e in eyes do
				-- head and chest of us standing there, both blocked
				for _, h in { 1.5, 0.3 } do
					local target = c.q + Vector3.new(0, h, 0)
					if not workspace:Raycast(e, target - e, coverParams) then hidden = false break end
				end
				if not hidden then break end
			end
			if hidden then
				local wps = FARM.computePath(from, c.q)
				if wps then
					local len = 0
					for i = 2, #wps do len += (wps[i].Position - wps[i - 1].Position).Magnitude end
					if len <= c.r * 2.2 + 4 then return c.q end
				end
			end
		end
		return nil
	end

	-- stand and fight / hide until it is quiet again
	local function defend()
		FARM.stopWalking()
		if not equipGun() then status("no gun to defend with") end
		local cam = workspace.CurrentCamera
		local t0, lastCover, healTry = os.clock(), 0, 0
		local seenSince, seenBot, seenRounds, lastTap = nil, nil, 0, 0
		local ads = false
		local engaged = false
		while os.clock() - t0 < 60 do
			local c, hum, root = FARM.char()
			if not c then return engaged end
			local eye = cam.CFrame.Position
			local vis = threats(eye)
			local purs = pursuers(eye, 130)
			local sinceHit = os.clock() - lastHitAt
			if #vis == 0 and #purs == 0 and sinceHit > 6 then break end
			engaged = true
			local hp = hum.Health / math.max(hum.MaxHealth, 1)
			local rounds = loaded() or 99
			-- dry or nearly: never reload in their sight, get behind cover first
			-- (a rusher can still come round the corner: we face the way they come)
			if rounds <= RELOAD_AT and (rounds == 0 or #vis == 0) then
				if ads then mouse(1, false) ads = false end
				local eyes = {}
				for _, e in vis do table.insert(eyes, e.bot.Head.Position) end
				for _, e in purs do table.insert(eyes, e.bot.Head.Position) end
				local exposed = #vis > 0 or sinceHit < 2
				if exposed and os.clock() - lastCover > 2 then
					lastCover = os.clock()
					local spot = #eyes > 0 and coverSpot(root.Position, eyes)
					if spot then
						status("cover to reload")
						FARM.stopAim()
						FARM.walkTo(spot, 1.5, 5)
					end
				end
				local nearest = purs[1] and purs[1].bot or vis[1] and vis[1].bot
				if nearest then FARM.setAim(nearest.Head.Position) end
				-- a rusher right on us with rounds left: keep shooting instead
				local rushed = purs[1] and purs[1].dist < 18 and rounds > 0
				if not rushed then reload() end
			elseif #vis > 0 then
				-- in sight: turn onto it, the forced silent aim + auto fire shoot
				local bot = vis[1].bot
				local r2 = bot:FindFirstChild("HumanoidRootPart")
				status(string.format("fight: %s at %.0f st (hp %d%%)", bot.Name, vis[1].dist, math.floor(hp * 100)))
				if not ads then mouse(1, true) ads = true end
				FARM.setAimSpeed(18)
				FARM.setAim(solve(eye, bot.Head.Position, r2 and r2.AssemblyLinearVelocity or Vector3.zero, weaponSpeed() or 2000))
				-- auto fire normally shoots; if it stays quiet for 2 s on a visible target, tap
				-- ourselves once the crosshair sits on the head
				if seenSince == nil or seenBot ~= bot then seenSince, seenBot, seenRounds = os.clock(), bot, rounds end
				local quiet = rounds >= seenRounds and os.clock() - seenSince > 2
				if flags["Raid silent"] == false or quiet then
					local dir = (bot.Head.Position - eye).Unit
					if cam.CFrame.LookVector:Dot(dir) > 0.9993 and os.clock() - lastTap > 0.25 then
						lastTap = os.clock()
						mouse(0, true) task.wait(0.04) mouse(0, false)
					end
				end
				if rounds < seenRounds then seenSince, seenRounds = os.clock(), rounds end
			else
				if ads then mouse(1, false) ads = false end
				-- out of sight: face the way they come so the first peek gets shot
				local near = purs[1] and purs[1].bot
				if near then FARM.setAim(near.Head.Position) end
				-- hurt, hit right now or more than one coming: get out of their sight
				if (hp < 0.6 or sinceHit < 3 or #purs >= 2) and os.clock() - lastCover > 5 then
					lastCover = os.clock()
					local eyes = {}
					for _, e in purs do table.insert(eyes, e.bot.Head.Position) end
					if #eyes == 0 then
						for _, m in bots() do
							if (m.Head.Position - eye).Magnitude < 150 then table.insert(eyes, m.Head.Position) end
						end
					end
					local spot = #eyes > 0 and coverSpot(root.Position, eyes)
					if spot then
						status("taking cover")
						FARM.stopAim()
						FARM.walkTo(spot, 1.5, 5)
					end
				end
				-- treat wounds only when nobody sees us, nobody hit us lately and nobody is close
				local gvf = gv()
				local bleeding = gvf and gvf:FindFirstChild("Bleeding") and (tonumber(gvf.Bleeding:GetAttribute("Value")) or 0) > 0
				local calm = sinceHit > 4 and not (purs[1] and purs[1].dist < 45)
				if calm and (hp < 0.5 or bleeding) and os.clock() - healTry > 6 and FARM.medicate then
					healTry = os.clock()
					status(string.format("treating wounds (hp %d%%%s)", math.floor(hp * 100), bleeding and ", bleeding" or ""))
					local used = bleeding and FARM.medicate("bleed") or false
					if not used and hp < 0.5 then used = FARM.medicate("hp", hp) end
					equipGun()
				end
			end
			task.wait(0.05)
		end
		if ads then mouse(1, false) end
		FARM.stopAim()
		FARM.setAimSpeed(7)
		-- pursuers that never show up must not freeze the run
		if os.clock() - t0 >= 60 then ignorePursuitUntil = os.clock() + 25 end
		topUp()
		return engaged
	end
	local function fight()
		local eye = workspace.CurrentCamera.CFrame.Position
		if not inDanger(eye) then return false end
		return defend()
	end
	getgenv().__delta_raid_fight = fight

	-- shoot mines in sight from a safe distance (they go off), at most one try each
	local function shootMines()
		if not flags["Raid shoot mines"] then return end
		local cam = workspace.CurrentCamera
		local eye = cam.CFrame.Position
		for _, m in mines() do
			local part = partOf(m)
			local d = (part.Position - eye).Magnitude
			if not mineShot[m] and d >= 15 and d <= 60 and canSee(eye, part, m) then
				mineShot[m] = true
				if not equipGun() then return end
				FARM.stopWalking()
				status(string.format("shooting a mine at %.0f st", d))
				mouse(1, true)
				FARM.setAimSpeed(14)
				FARM.lookAt(part.Position, 1.2)
				task.wait(0.15)
				mouse(0, true)
				task.wait(0.05)
				mouse(0, false)
				task.wait(0.9)
				mouse(1, false)
				FARM.stopAim()
				FARM.setAimSpeed(7)
				if not m.Parent and mineBlocks[m] then
					mineBlocks[m]:Destroy()
					mineBlocks[m] = nil
				end
			end
		end
	end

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
		countSeen(items)
		local total = takeable(items)
		local minSlot = flags["Raid slot value"] or 0
		-- hungry / thirsty: food and drink are worth a slot whatever they cost
		local hunger, water = 1, 1
		if FARM.needs then hunger, water = FARM.needs() end
		local low = (flags["Farm eat at"] or 50) / 100
		local medsNow = medsCarried()
		local function wanted(it)
			local iv = itemValue(it)
			if iv > 0 and (iv >= minSlot or mergeable(it.Name)) then return true end
			local itp = ItemsList:FindFirstChild(it.Name)
			local pr = itp and itp:FindFirstChild("ItemProperties")
			local action = pr and pr:GetAttribute("ActionName")
			return (action == "Eat" and hunger < low) or (action == "Drink" and water < low) or (action == "Heal" and (medsNow < 3 or medNeeded(it.Name)))
		end
		-- stacks that merge cost nothing so they go first, then the best by potential
		local function pot(it) return potential(it.Name, tonumber(it:GetAttribute("Amount")) or 1, (knownAvail[it.Name] or 0) - (tonumber(it:GetAttribute("Amount")) or 1)) end
		table.sort(items, function(a, b)
			local ma, mb = mergeable(a.Name), mergeable(b.Name)
			if ma ~= mb then return ma end
			return pot(a) > pot(b)
		end)
		local took = 0
		for _, it in items do
			if not it.Parent or not wanted(it) then continue end
			if freeSlots() <= 0 and not mergeable(it.Name) then
				-- full: swap our cheapest slot for it when it is clearly better
				if not makeRoom(pot(it), it.Name) then continue end
			end
			if it.Parent then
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
		local deadline = os.clock() + 60
		while os.clock() < deadline do
			local done = false
			task.spawn(function()
				walkOk = FARM.walkTo(goal, 2.5, math.max(5, deadline - os.clock()))
				done = true
			end)
			while not done do
				local cam = workspace.CurrentCamera
				if inDanger(cam.CFrame.Position) then
					FARM.stopWalking()
					while not done do task.wait() end
					fight()
					break
				end
				task.wait(0.1)
			end
			if walkOk then break end
			if done and not walkOk and not inDanger(workspace.CurrentCamera.CFrame.Position) then break end
		end
		if not walkOk then
			getgenv().__delta_raid_why = "walk failed"
			fail(inst)
			approachCache[inst] = nil -- try another spot next time
			reachCache[inst] = nil
			return false
		end
		if inDanger(workspace.CurrentCamera.CFrame.Position) then fight() end
		if t.type == "item" and freeSlots() <= 0 and not mergeable(inst.Name) then
			local amt = tonumber(inst:GetAttribute("Amount")) or 1
			if not makeRoom(potential(inst.Name, amt, (knownAvail[inst.Name] or amt) - amt), inst.Name) then
				opened[inst] = true -- not worth a slot of ours
				return false
			end
		end
		if t.type == "item" then
			local ok, why = interact(inst, function() return inst.Parent == nil end)
			getgenv().__delta_raid_why = ok and "taken" or ("take failed: " .. tostring(why))
			if ok then opened[inst] = true else fail(inst) end
			return ok
		end
		local ok, why = interact(inst, function() return container() == inst end)
		getgenv().__delta_raid_why = ok and "opened" or ("open failed: " .. tostring(why))
		if not ok then
			fail(inst)
			return false
		end
		local total, took = takeFrom(inst)
		if t.type == "container" then learnFrom(t.kind, total) end
		showBest()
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
	-- walk into an exit zone and stay in it until the game takes us out; another exit when the
	-- way to this one keeps failing, the waiting only counts inside the zone
	local function extract(useChosen)
		local place = game.PlaceId
		local tried = {}
		local deadline = os.clock() + 600
		while game.PlaceId == place and os.clock() < deadline do
			local _, _, root = FARM.char()
			if not root then return false end
			local best, bestLen, bestGoal
			if useChosen and chosenExit and chosenExit.Parent and (tried[chosenExit] or 0) < 3 then
				best, bestGoal = chosenExit, chosenGoal
				bestLen = pathLen(root.Position, bestGoal)
				if not bestLen then best = nil end
			end
			if not best then
				for _, e in exits() do
					if (tried[e] or 0) < 3 then
						local goal = floorAt(e.Position, e) or e.Position
						local len = pathLen(root.Position, goal)
						if len and (not bestLen or len < bestLen) then best, bestLen, bestGoal = e, len, goal end
					end
				end
			end
			if not best then
				table.clear(tried) -- everything failed thrice: start over
				status("no exit reachable right now, retrying")
				fight()
				task.wait(2)
				continue
			end
			local radius = (best:GetAttribute("ZoneRadius") or 20) * 0.5
			local function inside()
				local _, _, r = FARM.char()
				return r ~= nil and ((r.Position - bestGoal) * Vector3.new(1, 0, 1)).Magnitude <= radius
			end
			if inside() then
				status("extracting...")
				fight()
				task.wait(0.3)
			else
				status(string.format("to the exit (%.0f st)", bestLen))
				local done, ok = false, false
				task.spawn(function()
					ok = FARM.walkTo(bestGoal, radius * 0.8, 120)
					done = true
				end)
				while not done do
					if inDanger(workspace.CurrentCamera.CFrame.Position) then
						FARM.stopWalking()
						while not done do task.wait() end
						fight()
						break
					end
					task.wait(0.1)
				end
				if not ok and not inside() then tried[best] = (tried[best] or 0) + 1 end
			end
		end
		return game.PlaceId ~= place
	end
	getgenv().__delta_raid_extract = function(useChosen) return extract(useChosen) end

	---------------------------------------------------------------- run

	local plan = {}
	getgenv().__delta_raid_plan = function()
		if game.PlaceId ~= RAID_PLACE then return lib:Log("Not in Metro PVE") end
		if flags["Raid skip locked"] then blockLockedDoors() end
		local root = select(3, FARM.char())
		if not root then return end
		task.spawn(function()
		local okPlan, errPlan = pcall(function()
			status("planning...")
			-- the route the run would take from here (unreachable stops dropped)
			table.clear(plan)
			local list = scanTargets()
			local ex = chooseExit(root.Position)
			if not ex then return status("no reachable exit") end
			local route = buildRoute(root.Position, ex.goal, list, freeSlots(), (flags["Raid time"] or 15) * 60 * 12)
			for _, t in route do
				if reachable(t, root.Position) then table.insert(plan, t) end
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
		if not okPlan then status("plan error: " .. tostring(errPlan)) end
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
		local _, bleedOkStart, kit = medKit()
		if flags["Raid need meds"] ~= false and (kit.Bandage + kit.WoundDressing + kit.IFAK) == 0 then
			status("no bandage / medkit on us: not starting (bleeding would kill)")
			return
		end
		local started = os.clock()
		local limit = (flags["Raid time"] or 15) * 60
		if flags["Raid silent"] ~= false then
			getgenv().__delta_force_silent = {
				["Silent enabled"] = true, ["Silent autofire"] = true, ["Silent bots"] = true, ["Silent players"] = false,
				["Silent skip allies"] = true, ["Silent walls"] = true, ["Silent prediction"] = true, ["Silent only ads"] = false,
				["Silent af key on"] = false, ["Silent hit chance"] = 100, ["Silent FOV"] = 18, ["Silent max distance"] = 180,
				["Silent hitboxes"] = { Head = true, Chest = true }, ["Silent priority"] = "Head first", ["Silent af delay"] = 30,
			}
		end
		local urgent = false
		local ok, err = pcall(function()
			maintainAmmo()
			equipGun()
			blockMines()
			local _, _, root0 = FARM.char()
			local ex = root0 and chooseExit(root0.Position)
			if ex then status(string.format("route end: exit %.0f st away", ex.len)) end
			while os.clock() - started < limit do
				local c, hum, root = FARM.char()
				if not c then
					status("dead")
					return
				end
				fight()
				blockMines()
				shootMines()
				local safeNow = not inDanger(workspace.CurrentCamera.CFrame.Position)
				-- wounds first (bleeding, fracture, health), then food: never during a fight
				if safeNow and FARM.medicate then
					local _, humM = FARM.char()
					local gvm = gv()
					local bleedV = gvm and gvm:FindFirstChild("Bleeding") and tonumber(gvm.Bleeding:GetAttribute("Value")) or 0
					local fracV = gvm and gvm:FindFirstChild("LegFracture") and tonumber(gvm.LegFracture:GetAttribute("Value")) or 0
					local hpF = humM and humM.Health / math.max(humM.MaxHealth, 1) or 1
					local used = false
					if bleedV > 0 then used = FARM.medicate("bleed") or used end
					if fracV > 0 then used = FARM.medicate("fracture") or used end
					if hpF < 0.7 then used = FARM.medicate("hp", hpF) or used end
					if used then equipGun() end
				end
				if safeNow and FARM.feed and FARM.feed() then equipGun() end
				-- nearly dry / starving with nothing to use: out while we still can
				local hunger, water = 1, 1
				if FARM.needs then hunger, water = FARM.needs() end
				local _, hum2 = FARM.char()
				if hum2 and hum2.Health / math.max(hum2.MaxHealth, 1) < 0.4 and medsCarried() == 0 then
					status("hurt and nothing to heal with, leaving by the nearest exit")
					urgent = true
					break
				end
				local gvb = gv()
				local bleeding = gvb and gvb:FindFirstChild("Bleeding") and (tonumber(gvb.Bleeding:GetAttribute("Value")) or 0) > 0
				local _ = bleeding
				-- leave while there is still time: nothing to drink / eat on us and the bar low
				local function carries(action)
					local me = rsMe()
					for _, d in me and me.Inventory:GetDescendants() or {} do
						local it = ItemsList:FindFirstChild(d.Name)
						local pr = it and it:FindFirstChild("ItemProperties")
						if pr and pr:GetAttribute("ActionName") == action and d.Parent and d.Parent.Name == "Inventory" then return true end
					end
					return false
				end
				if (water < 0.15 and not carries("Drink")) or (hunger < 0.12 and not carries("Eat")) then
					status("running dry with nothing to drink / eat, leaving by the nearest exit")
					urgent = true
					break
				end
				if water < 0.08 or hunger < 0.08 then
					status("too thirsty / hungry, leaving by the nearest exit")
					urgent = true
					break
				end
				local free = freeSlots()
				local full = free <= (flags["Raid leave slots"] or 2)
				-- fresh route from here to the exit; the first stop is the next one. Full bags:
				-- targets are scored by what they improve and any number of swaps is fine
				local left = limit - (os.clock() - started)
				local goal = chosenGoal or root.Position
				local targets = scanTargets()
				local route = buildRoute(root.Position, goal, targets, full and 99 or (free - (flags["Raid leave slots"] or 2)), left * 12)
				if full and #route == 0 then
					status("bags full, nothing better on the way")
					break
				end
				local t
				for _, cand in route do
					if reachable(cand, root.Position) then
						t = cand
						break
					end
					fail(cand.inst)
				end
				if not t then
					status("nothing worth it on the way")
					break
				end
				lootTarget(t)
				topUp()
			end
			extract(not urgent)
		end)
		getgenv().__delta_force_silent = nil
		if not ok then error(err, 0) end
	end

	---------------------------------------------------------------- route recorder
	-- A player walks the map, the file gets a point every few studs and tags for what happened
	-- there; written line by line (the extract teleport ends the script, the file stays).
	--   # header ...
	--   seconds,x,y,z[,tag]     tag: loot:<container>, take:<item>, hit:<hp lost>, exit
	local rec = { on = false }
	local function recWrite(line)
		pcall(function()
			if appendfile then appendfile(rec.file, line .. "\n") else writefile(rec.file, readfile(rec.file) .. line .. "\n") end
		end)
	end
	getgenv().__delta_route_rec = function(start)
		if start then
			if rec.on then return lib:Log("Already recording") end
			if not isfolder("skeetlib/routes") then makefolder("skeetlib/routes") end
			rec.file = string.format("skeetlib/routes/delta_route_%d_%s.txt", game.PlaceId, os.date("%Y%m%d_%H%M%S"))
			rec.on, rec.t0, rec.n, rec.last = true, os.clock(), 0, nil
			writefile(rec.file, string.format("# Project Delta route | place %d | %s | seconds,x,y,z[,tag]\n", game.PlaceId, os.date("%Y-%m-%d %H:%M:%S")))
			getgenv().__delta_route_last = rec.file
			recLabel:SetText("Route recording: on")
			lib:Log("Recording the route to " .. rec.file)
		else
			if not rec.on then return lib:Log("Not recording") end
			rec.on = false
			recWrite(string.format("# end | %d points | %.0f s", rec.n, os.clock() - rec.t0))
			recLabel:SetText(string.format("Route recording: saved %d points", rec.n))
			lib:Log("Route saved: " .. rec.file)
		end
	end
	local function recPoint(tag)
		local _, _, root = FARM.char()
		if not root then return end
		local p = root.Position
		recWrite(string.format("%.1f,%.1f,%.1f,%.1f%s", os.clock() - rec.t0, p.X, p.Y, p.Z, tag and ("," .. tag) or ""))
		rec.n += 1
		rec.last = p
		recLabel:SetText("Route recording: " .. rec.n .. " points")
	end
	do
		local lastCont, lastHp, lastTick = nil, nil, 0
		local recConn = RunService.Heartbeat:Connect(function()
			if not rec.on then return end
			local now = os.clock()
			if now - lastTick < 0.25 then return end
			lastTick = now
			local c, hum, root = FARM.char()
			if not root then return end
			-- a point every 4 studs walked
			if not rec.last or (root.Position - rec.last).Magnitude >= 4 then recPoint() end
			-- opened something
			local cont = container()
			if cont ~= lastCont then
				lastCont = cont
				if cont then recPoint("loot:" .. (cont:GetAttribute("DisplayName") or cont.Name)) end
			end
			-- got hit
			if hum then
				if lastHp and hum.Health < lastHp - 2 then recPoint(string.format("hit:%d", math.floor(lastHp - hum.Health))) end
				lastHp = hum.Health
			end
		end)
		-- picked something up from the ground (an item disappearing next to us)
		local dropF = workspace:FindFirstChild("DroppedItems")
		local takeConn = dropF and dropF.ChildRemoved:Connect(function(m)
			if not rec.on then return end
			local _, _, root = FARM.char()
			local ok, pos = pcall(function() return m:GetPivot().Position end)
			if root and ok and (pos - root.Position).Magnitude < 14 then recPoint("take:" .. m.Name) end
		end)
		-- standing in an exit zone
		local exitTick = 0
		local exitConn = RunService.Heartbeat:Connect(function()
			if not rec.on or os.clock() - exitTick < 2 then return end
			exitTick = os.clock()
			local _, _, root = FARM.char()
			if not root then return end
			for _, e in exits() do
				if ((e.Position - root.Position) * Vector3.new(1, 0, 1)).Magnitude <= (e:GetAttribute("ZoneRadius") or 20) * 0.5 then
					recPoint("exit")
					break
				end
			end
		end)
		win:OnDestroy(function()
			recConn:Disconnect()
			exitConn:Disconnect()
			if takeConn then takeConn:Disconnect() end
			if rec.on then recWrite("# menu unloaded") end
		end)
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
		getgenv().__delta_force_silent = nil
		mineFolder:Destroy()
		local t = getgenv().__delta_raid_task
		if t then pcall(task.cancel, t) end
		getgenv().__delta_raid_task = nil
		for _, d in texts do pcall(function() d:Remove() end) end
	end)
end
