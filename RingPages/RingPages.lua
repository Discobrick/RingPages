-- RingPages: extra pages around the gamepad Start-menu ring.
--   [Items ...]  [Blizzard 1 2 3]  [Quest Items ...] [Phrases]
--
-- Taint (v0.1 got "action blocked" from this): Blizzard's ring and its binding stack must never run code or read
-- values that came from addon code. So:
--  * Blizzard's 3 pages stay on Blizzard's GamepadRadial, untouched. Our pages live on RingPagesRadial, a visual twin.
--  * LB/RB go to secure buttons. Paging inside Blizzard's ring "clicks" Blizzard's own page buttons; hopping between
--    the two rings shows/hides GamepadRadial from a restricted snippet. Both run securely, so Blizzard's code stays clean.
--  * Bindings and secure attributes can't change in combat. Our ring can't be opened in combat, but if it's open
--    when combat starts it stays open: paging (our pages only), slot use and closing then run in restricted
--    snippets from state prepared out of combat (SyncSlots, the snippets on useBtn / Prev / Next / Close).
local ADDON, ns = ...

local BLIZZ_PAGES = 3 -- ponytail: mirrors the local MAIN_MENU_PAGE_COUNT in GamepadRadial.lua
local PER_PAGE = 8
local DEFAULT_PHRASES = { "Hello!", "Thank you!", "Ready", "One moment", "Good job!", "Need a break", "Follow me", "Bye!" }
local LB, RB = GAMEPAD_SHOULDER_LEFT, GAMEPAD_SHOULDER_RIGHT

local function Init()
	local R, F = GamepadRadial, RingPagesRadial
	-- BasicSegmentHandler is file-local in Blizzard's code; reach it through an instance's metatable (read only).
	local Basic = getmetatable(R.segmentOptions.bags).__index
	local left, right = {}, {} -- our pages on each side of Blizzard's three
	local armed, transitioning
	local secureHeader = CreateFrame("Frame", nil, nil, "SecureHandlerBaseTemplate")
	local ringOwner = CreateFrame("Frame", nil, nil, "SecureHandlerBaseTemplate") -- protected: snippets clear its bindings in combat

	-- Our ring borrows Blizzard's stick/selection logic; these only touch the frame they're called on.
	for _, m in ipairs({ "ProcessInput", "BeginSelection", "EndSelection", "IsSelecting", "CancelSelection", "PositionDisabledHighlight", "FillSegmentData" }) do
		F[m] = GamepadRadialMixin[m]
	end
	for _, seg in ipairs(F.SegmentList) do
		seg.radial = F
		F:PositionDisabledHighlight(seg)
	end
	F:SetPoint("CENTER", R)

	---------------------------------------------------------------- pages / positions
	local function Total() return #left + BLIZZ_PAGES + #right end
	local function Wrap(pos) return (pos - 1) % Total() + 1 end
	local function PageAt(pos) -- our page table, or a Blizzard page number
		if pos <= #left then return left[pos] end
		pos = pos - #left
		if pos <= BLIZZ_PAGES then return pos end
		return right[pos - BLIZZ_PAGES]
	end
	local function BlizzPos() return R.currentMainMenuPageIndex and #left + R.currentMainMenuPageIndex end

	---------------------------------------------------------------- stick release -> secure item use
	-- Item use is protected and needs a hardware event, which the stick axis Blizzard's ring reads is not.
	-- While our ring is open the right stick also fires PADRSTICKUP/DOWN/LEFT/RIGHT key events (CVar below); their
	-- key-up on release clicks this secure button, so items fire on release exactly like Blizzard's slots.
	local useBtn = CreateFrame("Button", "RingPagesUseButton", UIParent, "SecureActionButtonTemplate")
	useBtn:RegisterForClicks("AnyUp")
	useBtn:SetAttribute("useOnKeyDown", false)

	local function Arm(h)
		if not InCombatLockdown() then armed = h end
	end

	local function CameraStickLen()
		local state = C_GamePad.GetDeviceMappedState()
		for i = 1, state and state.stickCount or 0 do
			if C_GamePad.StickIndexToConfigName(i - 1) == "Camera" then return state.sticks[i].len end
		end
		return 0
	end

	-- A direction key also goes up when the stick rolls along the rim to the next slot; only a key-up with the stick
	-- falling back toward center counts as "release".
	local RELEASE_LEN = 0.75 -- ponytail: calibration knob; raise if releases get missed, lower if rim-rolling misfires
	useBtn:SetScript("PreClick", function(self)
		if InCombatLockdown() then return end
		-- armed.secure = the slot's SecureActionButton attributes, e.g. { type = "item", item = "0 3" } or { type = "macro", macro = 5 }
		local s = armed and armed.secure and CameraStickLen() < RELEASE_LEN and armed.secure or {}
		self:SetAttribute("type", s.type)
		self:SetAttribute("item", s.item)
		self:SetAttribute("macro", s.macro)
	end)
	useBtn:SetScript("PostClick", function(self)
		if self:GetAttribute("type") then F:Hide() end
	end)

	-- Combat: PreClick can't set attributes, so this snippet picks the slot itself. It reads the right stick
	-- (GetGamePadState is allowed in snippets) at key-up, maps the angle to a slot with Blizzard's ProcessInput
	-- formula, and looks the slot up in attributes written out of combat by SyncSlots ("s<pos>-<slot>" = "item|0 3").
	SecureHandlerSetFrameRef(useBtn, "owner", ringOwner)
	SecureHandlerWrapScript(useBtn, "OnClick", secureHeader, [[
		if not PlayerInCombat() then return end
		self:SetAttribute("type", nil)
		local st = GetGamePadState()
		local s = st and st.sticks[self:GetAttribute("cam") or 0]
		if not s or s.len >= 0.75 or s.len < 0.15 then return end
		local deg = math.deg(math.atan2(s.y, s.x))
		if deg < -22.5 then deg = deg + 360 end
		local slot = math.floor((deg + 45) / 45 + 0.5)
		local v = self:GetAttribute("s" .. (self:GetAttribute("pos") or 0) .. "-" .. slot)
		if not v then return end
		local typ, arg = strsplit("|", v)
		self:SetAttribute("type", typ)
		self:SetAttribute(typ, typ == "macro" and tonumber(arg) or arg)
		self:GetFrameRef("owner"):ClearBindings() -- PostClick then hides the ring
	]])

	local function SendPhrase(text)
		local target = UnitName("target") or UnitName("softenemy") or UnitName("softfriend") or RADIAL_LABEL_NO_TARGET
		local chan = IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and "INSTANCE_CHAT" or IsInRaid() and "RAID" or IsInGroup() and "PARTY" or "SAY"
		C_ChatInfo.SendChatMessage((text:gsub("%%s", target)), chan)
	end

	---------------------------------------------------------------- segment handlers (Blizzard's class, our instances)
	local function NotInCombat() return not InCombatLockdown() end

	local function ItemHandler(bag, slot, info)
		local count = C_Item.GetItemCount(info.itemID)
		local h = Basic.Create({
			label = count > 1 and (info.itemName .. " x" .. count) or info.itemName,
			icon = info.iconFileID,
			action = function() return false end, -- the release key-up on useBtn does the actual use and closes the ring
		})
		h.secure = { type = "item", item = bag .. " " .. slot }
		function h:Activate()
			GameTooltip:SetOwner(self.segment, "ANCHOR_RIGHT")
			GameTooltip:SetBagItem(bag, slot)
			GameTooltip:Show()
		end
		function h:Deactivate()
			if self.segment and GameTooltip:GetOwner() == self.segment then GameTooltip:Hide() end
		end
		return h
	end

	-- Macros are protected like items: same stick-release secure click, with type "macro".
	local function MacroHandler(index)
		local name, icon, body = GetMacroInfo(index)
		local h = Basic.Create({
			label = name,
			icon = icon,
			action = function() return false end, -- the release key-up on useBtn runs it
		})
		h.secure = { type = "macro", macro = index }
		function h:Activate()
			GameTooltip:SetOwner(self.segment, "ANCHOR_RIGHT")
			GameTooltip:SetText(name)
			GameTooltip:AddLine(body, 1, 1, 1, true)
			GameTooltip:Show()
		end
		function h:Deactivate()
			if self.segment and GameTooltip:GetOwner() == self.segment then GameTooltip:Hide() end
		end
		return h
	end

	local function Macros(first, last)
		local list = {}
		for i = first, last do list[#list + 1] = MacroHandler(i) end
		return list
	end

	local function PhraseHandler(text)
		return Basic.Create({
			label = text,
			text = text,
			icons = { up = "gamepad-radial-icon-chat", down = "gamepad-radial-icon-chat-down", disabled = "gamepad-radial-icon-chat-disabled" },
			action = function(self)
				SendPhrase(self.text)
				if InCombatLockdown() then return false end -- stay open: closing in combat must go through a secure click
			end,
		})
	end

	-- Addon minimap buttons (LibDBIcon10_* and hand-rolled ones) are named children of the minimap.
	local function ButtonIcon(b)
		local t = b.icon or b.Icon
		if not (t and t.GetTexture and t:GetTexture()) then
			t = nil
			for _, r in ipairs({ b:GetRegions() }) do
				if r:IsObjectType("Texture") and r:GetDrawLayer() == "ARTWORK" and r:GetTexture() then t = r break end
			end
		end
		return t and t:GetTexture() or 134400 -- question mark
	end

	local function MinimapHandler(b, label)
		local tex = ButtonIcon(b)
		return Basic.Create({
			label = label,
			-- function icon: a texture path given as a string would be read as an atlas by Blizzard's SetIcon
			icon = function(t) t:SetTexture(tex) end,
			isEnabled = NotInCombat,
			action = function()
				F:Hide() -- close first so whatever the addon opens gets focus
				if b:GetScript("OnClick") then b:Click("LeftButton") else b:GetScript("OnMouseUp")(b, "LeftButton") end
				return false
			end,
		})
	end

	local function MinimapButtons()
		local list = {}
		for _, parent in ipairs({ Minimap, MinimapBackdrop }) do
			for _, b in ipairs({ parent:GetChildren() }) do
				local name = b:GetName()
				-- issecurevariable: Blizzard's own minimap globals are secure, addon-created ones aren't
				if name and b:IsObjectType("Button") and b:IsShown() and not issecurevariable(name)
					and (b:GetScript("OnClick") or b:GetScript("OnMouseUp")) then
					local label = name:gsub("^LibDBIcon10_", ""):gsub("MinimapButton$", ""):gsub("Minimap$", "")
					list[#list + 1] = MinimapHandler(b, label)
				end
			end
		end
		table.sort(list, function(a, b) return a.label < b.label end)
		return list
	end

	local function AddPages(into, list, header)
		for i = 1, #list, PER_PAGE do
			local p = { header = header, buttons = {} }
			for j = 1, PER_PAGE do p.buttons[j] = list[i + j - 1] end
			into[#into + 1] = p
		end
	end

	local function Build()
		wipe(left)
		wipe(right)
		local quest, usable, seen = {}, {}, {}
		for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
			for slot = 1, C_Container.GetContainerNumSlots(bag) do
				local info = C_Container.GetContainerItemInfo(bag, slot)
				if info and not seen[info.itemID] then
					local q = C_Container.GetContainerItemQuestInfo(bag, slot)
					local startsQuest = q.questID and not q.isActive
					local classID = select(6, C_Item.GetItemInfoInstant(info.itemID))
					if classID ~= Enum.ItemClass.Recipe and (C_Item.GetItemSpell(info.itemID) or info.hasLoot or startsQuest) then
						seen[info.itemID] = true
						table.insert((q.isQuestItem or startsQuest) and quest or usable, ItemHandler(bag, slot, info))
					end
				end
			end
		end
		local show = RingPagesDB.show
		if show.items then AddPages(left, usable, "Items") end
		if show.quest then AddPages(right, quest, "Quest Items") end
		if show.phrases then
			for _, page in ipairs(RingPagesDB.phrasePages) do
				local list = {}
				for i = 1, PER_PAGE do
					local t = page.phrases[i]
					if t and t:find("%S") then list[#list + 1] = PhraseHandler(t) end
				end
				AddPages(right, list, page.name:find("%S") and page.name or "Phrases") -- no phrases = no page
			end
		end
		if show.macros then
			local account, character = GetNumMacros()
			AddPages(right, Macros(1, account), "Macros")
			AddPages(right, Macros(Constants.MacroConsts.MAX_ACCOUNT_MACROS + 1, Constants.MacroConsts.MAX_ACCOUNT_MACROS + character), "Character Macros")
		end
		if show.addons then AddPages(right, MinimapButtons(), "Addons") end

		-- Combat copy of every slot's secure action, for the useBtn snippet (out of combat only).
		local L = #left
		useBtn:SetAttribute("left", L)
		useBtn:SetAttribute("total", Total())
		local state = C_GamePad.GetDeviceMappedState()
		for i = 1, state and state.stickCount or 0 do
			if C_GamePad.StickIndexToConfigName(i - 1) == "Camera" then useBtn:SetAttribute("cam", i) end
		end
		for pos = 1, Total() do
			local page = PageAt(pos)
			for i = 1, PER_PAGE do
				local s = type(page) == "table" and page.buttons[i] and page.buttons[i].secure
				useBtn:SetAttribute("s" .. pos .. "-" .. i, s and (s.type .. "|" .. (s.item or s.macro)) or nil)
			end
		end
	end

	---------------------------------------------------------------- page dots (one row across both rings)
	local rDots, fDots = {}, {}
	local function Dot(pool, i, parent)
		if not pool[i] then
			pool[i] = parent:CreateTexture(nil, "OVERLAY")
			pool[i]:SetSize(15, 15)
		end
		return pool[i]
	end

	local function LayoutDots(owner, list, active)
		for i, d in ipairs(list) do
			d:ClearAllPoints()
			if i == 1 then
				d:SetPoint("TOP", owner.HeaderText, "BOTTOM", -(#list - 1) * 10, -24)
			else
				d:SetPoint("LEFT", list[i - 1], "RIGHT", 5, 0)
			end
			d:SetAtlas("gamepad-radialgamemenu-cursorbg-" .. (i == active and "neutral" or "inactive"))
			d:Show()
		end
		owner.PageLeftInputPrompt:ClearAllPoints()
		owner.PageLeftInputPrompt:SetPoint("RIGHT", list[1], "LEFT", -3, -2)
		owner.PageRightInputPrompt:ClearAllPoints()
		owner.PageRightInputPrompt:SetPoint("LEFT", list[#list], "RIGHT", 3, -2)
	end

	local function RefreshBlizzDots()
		for _, d in ipairs(rDots) do d:Hide() end
		if not R.currentMainMenuPageIndex then return end -- sub-radial (Emotes): Blizzard hides the row itself
		local l, r = #left, #right
		if InCombatLockdown() then l, r = 0, 0 end -- our pages are unreachable in combat
		local list, n = {}, 0
		for i = 1, l do n = n + 1; list[n] = Dot(rDots, n, R) end
		list[l + 1], list[l + 2], list[l + 3] = R.PageIndicatorLeft, R.PageIndicatorCenter, R.PageIndicatorRight
		for i = 1, r do n = n + 1; list[l + 3 + i] = Dot(rDots, n, R) end
		LayoutDots(R, list, l + R.currentMainMenuPageIndex)
	end

	---------------------------------------------------------------- LB/RB secure routing
	local function FuncButton(key) return _G["InputFunctionBindingButton_" .. key] end -- Blizzard's own binding buttons

	local function GoTo(pos) end -- forward declared below
	local function Route() end

	local function PageButton(name, dir)
		local b = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
		b.dir = dir
		b:RegisterForClicks("AnyDown")
		b:SetAttribute("useOnKeyDown", true)
		b:SetAttribute("dir", dir)
		SecureHandlerSetFrameRef(b, "radial", R)
		SecureHandlerSetFrameRef(b, "use", useBtn)
		SecureHandlerWrapScript(b, "OnClick", secureHeader, [[
			if PlayerInCombat() then
				-- Blizzard's ring can't be shown/hidden in combat: step through our pages only, skipping its three.
				local u = self:GetFrameRef("use")
				local n, L, pos = u:GetAttribute("total"), u:GetAttribute("left"), u:GetAttribute("pos")
				if not (n and L and pos) or n <= 3 then return false end
				repeat pos = (pos - 1 + self:GetAttribute("dir")) % n + 1 until pos <= L or pos > L + 3
				u:SetAttribute("pos", pos)
				self:CallMethod("CombatPage", pos)
				return false
			end
			local a = self:GetAttribute("ringpages-pre")
			if a == "show" then self:GetFrameRef("radial"):Show(true)
			elseif a == "hide" then self:GetFrameRef("radial"):Hide(true) end
		]])
		function b:CombatPage(pos) GoTo(pos) end
		b:SetScript("PreClick", function() transitioning = true end)
		b:SetScript("PostClick", function(self)
			if InCombatLockdown() then transitioning = false return end -- the snippet already paged
			if self.target then
				if F:IsShown() then GoTo(self.target) else F.pos = self.target; F:Show() end
			elseif F:IsShown() and R:IsShown() then
				F:Hide() -- hopped back onto Blizzard's ring
			end
			transitioning = false
			Route()
		end)
		return b
	end
	local prevBtn, nextBtn = PageButton("RingPagesPrev", -1), PageButton("RingPagesNext", 1)

	local function SetRoute(b)
		local fromBlizz = R:IsShown()
		local from = fromBlizz and BlizzPos() or (F:IsShown() and F.pos)
		local typ, click, pre
		b.target = nil
		if from then
			local to = Wrap(from + b.dir)
			local page = PageAt(to)
			if type(page) == "number" then
				if fromBlizz then
					typ, click = "click", FuncButton(b.dir < 0 and LB or RB) -- plain Blizzard paging
				else
					-- Blizzard's ring always opens on page 2, then one native step lands on 1 or 3.
					typ, click, pre = "click", FuncButton(page == 1 and LB or RB), "show"
				end
			else
				b.target = to
				if fromBlizz then pre = "hide" end
			end
		end
		b:SetAttribute("type", typ)
		b:SetAttribute("clickbutton", click)
		b:SetAttribute("ringpages-pre", pre)
	end

	function Route()
		if InCombatLockdown() or transitioning then return end
		SetRoute(prevBtn)
		SetRoute(nextBtn)
	end

	---------------------------------------------------------------- bindings
	local blizzOwner = CreateFrame("Frame")
	CreateFrame("Button", "RingPagesNoop") -- swallows pad buttons we don't use while our ring is open
	-- Secure so it can drop our bindings in combat (OnHide can't then).
	local closeBtn = CreateFrame("Button", "RingPagesClose", UIParent, "SecureHandlerClickTemplate")
	SecureHandlerSetFrameRef(closeBtn, "owner", ringOwner)
	closeBtn:SetAttribute("_onclick", [[ if PlayerInCombat() then self:GetFrameRef("owner"):ClearBindings() end ]])
	closeBtn:SetScript("PostClick", function() F:Hide() end)

	-- What a stick release would trigger = the last slot the stick pointed at (empty slot disarms).
	-- Kept after EndSelection on purpose: the stick key-up may arrive after Blizzard's release logic cleared the highlight.
	local beginSelection, cancelSelection = F.BeginSelection, F.CancelSelection
	function F:BeginSelection(i)
		Arm(self.SegmentList[i].handler)
		beginSelection(self, i)
	end
	function F:CancelSelection()
		Arm(nil)
		cancelSelection(self)
	end
	CreateFrame("Button", "RingPagesCancel"):SetScript("OnClick", function() F:CancelSelection() end)

	-- Stick-direction key events only exist while this CVar is on. It also turns the left stick into keys (no analog,
	-- camera-relative movement), so it's on only while the right stick is off-centre: you walk normally, and the
	-- character pauses only while you aim at a slot.
	-- ponytail: assumes the stick leaves the deadzone before crossing the key threshold; an instant flick could miss.
	local STICK_CVAR, stickOn = "GamePadStickAxisButtons", false
	local hasStickCVar = C_CVar.GetCVar(STICK_CVAR) ~= nil
	-- Always restore to "0": a /reload with the ring open used to leave "1" saved, which kills the left stick everywhere.
	-- ponytail: assumes nothing else wants stick keys on.
	if hasStickCVar then C_CVar.SetCVar(STICK_CVAR, "0") end
	local function StickKeys(on)
		if not hasStickCVar or on == stickOn then return end
		stickOn = on
		C_CVar.SetCVar(STICK_CVAR, on and "1" or "0")
	end

	-- v0.8.1 zeroed the camera speed CVars while open (it didn't stop the camera); put back any it left behind.
	if RingPagesDB.camSpeed then
		for c, v in pairs(RingPagesDB.camSpeed) do C_CVar.SetCVar(c, v) end
		RingPagesDB.camSpeed = nil
	end

	-- Any frame with stick input enabled swallows BOTH sticks (no walking, no camera), whatever its handler returns.
	-- So the right stick is polled every frame (F's OnUpdate), and stick capture is switched on only while you aim:
	-- the camera holds still while aiming, and walking works whenever you're not aiming.
	-- ponytail: the camera may twitch for the first frame of a push, before capture kicks in.
	local stickCapture = CreateFrame("Frame")
	stickCapture:SetScript("OnGamepadStick", function() return false end)
	stickCapture:EnableGamePadStick(false) -- setting the script may enable it; only on while aiming

	local function CameraStick()
		local state = C_GamePad.GetDeviceMappedState()
		for i = 1, state and state.stickCount or 0 do
			if C_GamePad.StickIndexToConfigName(i - 1) == "Camera" then
				local s = state.sticks[i]
				return s.x, s.y, s.len
			end
		end
		return 0, 0, 0
	end

	local aiming, lastAim = false, 0
	local function Aim(on)
		if aiming == on then return end
		aiming = on
		stickCapture:EnableGamePadStick(on)
		StickKeys(on)
	end

	local function BindRing()
		if InCombatLockdown() then return end
		ClearOverrideBindings(ringOwner)
		for _, k in ipairs({ GAMEPAD_FACE_BOTTOM, GAMEPAD_FACE_LEFT, GAMEPAD_FACE_TOP, GAMEPAD_DPAD_TOP, GAMEPAD_DPAD_BOTTOM, GAMEPAD_DPAD_LEFT, GAMEPAD_DPAD_RIGHT, GAMEPAD_MENU_LEFT }) do
			SetOverrideBindingClick(ringOwner, true, k, "RingPagesNoop")
		end
		for _, k in ipairs({ GAMEPAD_FACE_RIGHT, GAMEPAD_MENU_RIGHT, GetBindingKey("OPENRADIAL") }) do
			SetOverrideBindingClick(ringOwner, true, k, "RingPagesClose")
		end
		for _, k in ipairs({ "PADRSTICKUP", "PADRSTICKDOWN", "PADRSTICKLEFT", "PADRSTICKRIGHT" }) do
			SetOverrideBindingClick(ringOwner, true, k, "RingPagesUseButton")
		end
		SetOverrideBindingClick(ringOwner, true, GAMEPAD_STICK_RIGHT_PRESS, "RingPagesCancel")
		SetOverrideBindingClick(ringOwner, true, LB, "RingPagesPrev")
		SetOverrideBindingClick(ringOwner, true, RB, "RingPagesNext")
	end

	---------------------------------------------------------------- our ring
	function GoTo(pos)
		Arm(nil)
		F.pos = pos
		if not InCombatLockdown() then useBtn:SetAttribute("pos", pos) end
		F.currentPage = PageAt(pos)
		F.HeaderText:SetText(F.currentPage.header)
		F:FillSegmentData()
		if F:IsSelecting() then F:BeginSelection(F.currentIndex) end
		local list = {}
		for i = 1, Total() do list[i] = Dot(fDots, i, F) end
		for i = Total() + 1, #fDots do fDots[i]:Hide() end
		LayoutDots(F, list, pos)
		PlaySound(SOUNDKIT.GAMEPAD_RADIAL_MENU_TAB_OVER)
		Route()
	end

	F:SetScript("OnShow", function(self)
		self.isCancelled, self.currentIndex, self.lastDistanceSq = false, 0, 0
		self.SegmentHighlight:Hide()
		stickOn = C_CVar.GetCVar(STICK_CVAR) == "1"
		if not hasStickCVar and not self.warned then
			self.warned = true
			print("|cffffd100RingPages|r: this client has no " .. STICK_CVAR .. " CVar, so item slots can't fire on release.")
		end
		BindRing()
		GoTo(self.pos)
	end)

	F:SetScript("OnHide", function(self)
		aiming = true
		Aim(false)
		StickKeys(false)
		self:EndSelection()
		for _, seg in ipairs(self.SegmentList) do seg:SetHandler(nil) end
		Arm(nil)
		if not InCombatLockdown() then ClearOverrideBindings(ringOwner) end
		if not transitioning then PlaySound(SOUNDKIT.GAMEPAD_RADIAL_MENU_CLOSE) end
	end)

	-- Right stick, polled every frame and fed to Blizzard's ProcessInput (its ring gets the same x, y).
	F:SetScript("OnUpdate", function(self)
		local x, y, len = CameraStick()
		if len > 0.1 then
			lastAim = GetTime()
			Aim(true)
		elseif aiming and GetTime() - lastAim > 0.2 then -- centred a moment: the release key-up has fired by now
			Aim(false)
		end
		self:ProcessInput(x, y)
	end)

	---------------------------------------------------------------- Blizzard ring hooks (read-only toward Blizzard)
	hooksecurefunc(R, "ActivateRadial", function()
		RefreshBlizzDots()
		Route()
	end)

	R:HookScript("OnShow", function()
		if InCombatLockdown() then return end
		if not transitioning then Build() end
		RefreshBlizzDots()
		Route()
		SetOverrideBindingClick(blizzOwner, true, LB, "RingPagesPrev")
		SetOverrideBindingClick(blizzOwner, true, RB, "RingPagesNext")
	end)

	R:HookScript("OnHide", function()
		if not InCombatLockdown() then ClearOverrideBindings(blizzOwner) end
	end)

	-- PLAYER_REGEN_DISABLED fires just before lockdown: last chance to change bindings. Blizzard's ring is native in
	-- combat (LB/RB can't hop into ours); our ring, if open, keeps its bindings and stays open.
	local ev = CreateFrame("Frame")
	ev:RegisterEvent("PLAYER_REGEN_DISABLED")
	ev:RegisterEvent("PLAYER_REGEN_ENABLED")
	ev:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_ENABLED" then Route() return end
		ClearOverrideBindings(blizzOwner)
		if not F:IsShown() or R:IsShown() then
			F:Hide()
			ClearOverrideBindings(ringOwner)
		end
		RefreshBlizzDots()
	end)
end

local function InitDB()
	RingPagesDB = RingPagesDB or {}
	local db = RingPagesDB
	db.show = db.show or {}
	for _, key in ipairs({ "items", "quest", "phrases", "macros", "addons" }) do
		if db.show[key] == nil then db.show[key] = true end
	end
	if not db.phrasePages then
		-- v0.1-0.4 kept one flat list in db.phrases: carry it over as the first page(s)
		local old = db.phrases or DEFAULT_PHRASES
		db.phrasePages = {}
		for i = 1, math.max(#old, 1), PER_PAGE do
			local page = { name = "Phrases", phrases = {} }
			for j = 1, PER_PAGE do page.phrases[j] = old[i + j - 1] end
			db.phrasePages[#db.phrasePages + 1] = page
		end
		db.phrases = nil
	end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, name)
	if name ~= ADDON then return end
	self:UnregisterAllEvents()
	InitDB()
	local category = ns.RegisterOptions(PER_PAGE)
	SLASH_RINGPAGES1 = "/ringpages"
	SlashCmdList.RINGPAGES = function() Settings.OpenToCategory(category:GetID()) end
	if GamepadRadial and GamepadMode then Init() end
end)
