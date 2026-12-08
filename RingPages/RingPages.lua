-- RingPages: extra pages around the gamepad Start-menu ring.
--   [Items ...]  [Blizzard 1 2 3]  [Quest Items ...] [Phrases]
--
-- Taint (v0.1 got "action blocked" from this): Blizzard's ring and its binding stack must never run code or read
-- values that came from addon code. So:
--  * Blizzard's 3 pages stay on Blizzard's GamepadRadial, untouched. Our pages live on RingPagesRadial, a visual twin.
--  * LB/RB go to secure buttons. Paging inside Blizzard's ring "clicks" Blizzard's own page buttons; hopping between
--    the two rings shows/hides GamepadRadial from a restricted snippet. Both run securely, so Blizzard's code stays clean.
--  * Combat: bindings and secure attributes can't change from addon code, so the LB/RB bindings live on secure
--    frames whose _onshow/_onhide snippets set/clear them (a child of GamepadRadial, and our ring's secure parent).
--    Those make both rings protected, so restricted snippets can hop between them in combat. Paging, slot use and
--    closing run in snippets from slot attributes written out of combat (Build, PLAYER_REGEN_DISABLED).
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
	-- Secure parent of our ring: snippets can Show/Hide it in combat, its _onshow/_onhide set/clear our bindings.
	-- F itself stays unprotected (its visuals change in combat) and always "shown": ring decides visibility.
	local ring = CreateFrame("Frame", "RingPagesRing", UIParent, "SecureHandlerShowHideTemplate")
	-- Secure child of Blizzard's ring (makes R protected, so snippets can Show/Hide it in combat). Owns our LB/RB
	-- bindings while R is open; "bp" = R's page.
	local blizzOwner = CreateFrame("Frame", nil, R, "SecureHandlerShowHideTemplate")

	-- Our ring borrows Blizzard's stick/selection logic; these only touch the frame they're called on.
	for _, m in ipairs({ "ProcessInput", "BeginSelection", "EndSelection", "IsSelecting", "CancelSelection", "PositionDisabledHighlight", "FillSegmentData" }) do
		F[m] = GamepadRadialMixin[m]
	end
	for _, seg in ipairs(F.SegmentList) do
		seg.radial = F
		F:PositionDisabledHighlight(seg)
	end
	F:SetPoint("CENTER", R)
	F:SetParent(ring)
	F:SetFrameStrata("DIALOG")
	ring:Hide()
	F:Show()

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
	useBtn:RegisterForClicks("AnyUp", "AnyDown") -- down only records the aim (combat snippet); actions fire on up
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
	-- Phrases go out as a macro from this same key-up: open-world /say is blocked unless sent from a key press.
	-- live = out of combat (current target, incl. soft targets); otherwise a combat snapshot where the chat's own
	-- %t stands in for the target (ponytail: %t ignores soft targets).
	local function PhraseMacro(text, live)
		local cmd = IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and "/i " or IsInRaid() and "/ra " or IsInGroup() and "/p " or "/s "
		local target = live and (UnitName("target") or UnitName("softenemy") or UnitName("softfriend") or RADIAL_LABEL_NO_TARGET) or "%t"
		return cmd .. text:gsub("%%s", function() return target end)
	end

	-- Placement (campfire) and other targeted items: the first use only starts targeting. Then the ring stays open,
	-- the slot is highlighted and RT (this button, bound while the ring is open) uses it again = confirms.
	-- ponytail: out of combat only; in combat the useBtn snippet closes the ring first, as before.
	local confirmBtn = CreateFrame("Button", "RingPagesConfirm", UIParent, "SecureActionButtonTemplate")
	confirmBtn:RegisterForClicks("AnyDown")
	confirmBtn:SetAttribute("useOnKeyDown", true)
	SecureHandlerSetFrameRef(confirmBtn, "ring", ring)
	SecureHandlerSetFrameRef(ring, "confirm", confirmBtn)
	-- Close after the use (post body); the ring's _onhide clears "type", so RT is inert until the next pending slot.
	SecureHandlerWrapScript(confirmBtn, "OnClick", secureHeader,
		[[ if self:GetAttribute("type") then return nil, true end ]],
		[[ self:GetFrameRef("ring"):Hide() ]])

	local pending -- handler of the slot waiting for RT
	F.PendingHighlight:SetVertexColor(1, 0.82, 0)
	local function ShowPending()
		local seg = pending and pending.segment
		local on = seg and seg.handler == pending -- paged away: the segment shows another slot now
		if on then
			local rad, x, y = seg:GetSegmentRotationAndOffset()
			F.PendingHighlight:ClearAllPoints()
			F.PendingHighlight:SetPoint("CENTER", F.Background, x, y)
			F.PendingHighlight:SetRotation(rad)
		end
		F.PendingHighlight:SetShown(on)
		F.ConfirmPrompt:SetShown(pending ~= nil)
	end

	useBtn:SetScript("PreClick", function(self, _, down)
		if InCombatLockdown() then return end
		if down then self:SetAttribute("type", nil) return end -- else PostClick would close the ring
		-- armed.secure = the slot's SecureActionButton attributes, e.g. { type = "item", item = "0 3" } or { type = "macro", macro = 5 }
		local s = armed and armed.secure and CameraStickLen() < RELEASE_LEN and armed.secure or {}
		self.used = armed
		self:SetAttribute("type", s.type)
		self:SetAttribute("item", s.item)
		self:SetAttribute("macro", s.macro)
		self:SetAttribute("macrotext", s.macrotext and PhraseMacro(armed.text, true))
	end)
	useBtn:SetScript("PostClick", function(self)
		if not self:GetAttribute("type") or InCombatLockdown() then return end -- combat: the snippet hid it
		if not SpellIsTargeting() then ring:Hide() return end
		pending = self.used
		for _, a in ipairs({ "type", "item", "macro", "macrotext" }) do confirmBtn:SetAttribute(a, self:GetAttribute(a)) end
		ShowPending()
	end)

	-- Combat: PreClick can't set attributes, so this snippet picks the slot itself. It reads the right stick
	-- (GetGamePadState is allowed in snippets), maps the angle to a slot with Blizzard's ProcessInput formula, and
	-- looks the slot up in attributes written out of combat by Build ("s<pos>-<slot>" = "item|0 3").
	-- The slot is remembered while the stick is pushed out (key-down, or key-up while rolling along the rim): a quick
	-- flick is already back near centre at its key-up, too late to read the angle then.
	SecureHandlerSetFrameRef(useBtn, "ring", ring)
	SecureHandlerWrapScript(useBtn, "OnClick", secureHeader, [[
		if not PlayerInCombat() then return end
		self:SetAttribute("type", nil)
		local st = GetGamePadState()
		local s = st and st.sticks[self:GetAttribute("cam") or 0]
		if not s then return false end
		local slot
		if s.len >= 0.15 then
			local deg = math.deg(math.atan2(s.y, s.x))
			if deg < -22.5 then deg = deg + 360 end
			slot = math.floor((deg + 45) / 45 + 0.5)
		end
		if down or s.len >= 0.75 then -- pushed out: remember where it points, no release yet
			if slot then self:SetAttribute("aim", slot) end
			return false
		end
		slot = self:GetAttribute("aim") or slot
		self:SetAttribute("aim", nil)
		if not slot then return false end
		local v = self:GetAttribute("s" .. (self:GetAttribute("pos") or 0) .. "-" .. slot)
		if not v then return end
		local typ, arg = strsplit("|", v, 2)
		self:SetAttribute("macro", nil) -- a macro index would win over macrotext
		if typ == "macrotext" then
			self:SetAttribute("type", "macro")
			self:SetAttribute("macrotext", arg)
		else
			self:SetAttribute("type", typ)
			self:SetAttribute(typ, typ == "macro" and tonumber(arg) or arg)
		end
		self:GetFrameRef("ring"):Hide() -- its _onhide drops our bindings
	]])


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
		local h = Basic.Create({
			label = text,
			text = text,
			icons = { up = "gamepad-radial-icon-chat", down = "gamepad-radial-icon-chat-down", disabled = "gamepad-radial-icon-chat-disabled" },
			action = function() return false end, -- the release key-up on useBtn sends it (PhraseMacro) and closes the ring
		})
		h.secure = { type = "macro", macrotext = PhraseMacro(text) } -- combat snapshot; PreClick rebuilds it live
		return h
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
				ring:Hide() -- close first so whatever the addon opens gets focus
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
				useBtn:SetAttribute("s" .. pos .. "-" .. i, s and (s.macrotext and "macrotext|" .. s.macrotext or s.type .. "|" .. (s.item or s.macro)) or nil)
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
		if InCombatLockdown() then return end -- R is protected now: keep the layout from before combat
		for _, d in ipairs(rDots) do d:Hide() end
		if not R.currentMainMenuPageIndex then return end -- sub-radial (Emotes): Blizzard hides the row itself
		local l, r = #left, #right
		local list, n = {}, 0
		for i = 1, l do n = n + 1; list[n] = Dot(rDots, n, R) end
		list[l + 1], list[l + 2], list[l + 3] = R.PageIndicatorLeft, R.PageIndicatorCenter, R.PageIndicatorRight
		for i = 1, r do n = n + 1; list[l + 3 + i] = Dot(rDots, n, R) end
		LayoutDots(R, list, l + R.currentMainMenuPageIndex)
	end

	---------------------------------------------------------------- LB/RB secure routing
	-- Blizzard's own binding buttons (created the first time its ring opens)
	local function FuncButton(key, nameOnly)
		local name = "InputFunctionBindingButton_" .. key
		return nameOnly and name or _G[name]
	end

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
		SecureHandlerSetFrameRef(b, "ring", ring)
		SecureHandlerSetFrameRef(b, "bo", blizzOwner)
		b:SetAttribute("lb", "/click " .. FuncButton(LB, true))
		b:SetAttribute("rb", "/click " .. FuncButton(RB, true))
		-- Combat: the whole route is worked out here (Route can't set attributes then). Blizzard's paging is a /click
		-- on its own binding button: macrotext is a string, settable in combat, unlike a clickbutton frame.
		SecureHandlerWrapScript(b, "OnClick", secureHeader, [[
			if PlayerInCombat() then
				self:SetAttribute("type", nil)
				local u, r, ring, bo = self:GetFrameRef("use"), self:GetFrameRef("radial"), self:GetFrameRef("ring"), self:GetFrameRef("bo")
				local n, L, dir = u:GetAttribute("total"), u:GetAttribute("left"), self:GetAttribute("dir")
				local onR, from = r:IsShown()
				if onR then
					from = L and bo:GetAttribute("bp") and L + bo:GetAttribute("bp")
				else
					from = u:GetAttribute("pos")
				end
				if not (n and L and from) then return false end
				local to = (from - 1 + dir) % n + 1
				local bp = to - L
				if bp >= 1 and bp <= 3 then
					local key
					if onR then
						key = dir < 0 and "lb" or "rb" -- plain Blizzard paging
					else
						ring:Hide()
						r:Show() -- opens on page 2, one native step reaches 1 or 3
						key = bp == 1 and "lb" or bp == 3 and "rb"
					end
					bo:SetAttribute("bp", bp)
					if key then
						self:SetAttribute("type", "macro")
						self:SetAttribute("macrotext", self:GetAttribute(key))
					end
				else
					u:SetAttribute("pos", to)
					self:CallMethod("CombatPage", to)
					if onR then
						r:Hide()
						ring:Show()
					end
				end
				return
			end
			local a = self:GetAttribute("ringpages-pre")
			if a == "show" then self:GetFrameRef("radial"):Show(true)
			elseif a == "hide" then self:GetFrameRef("radial"):Hide(true) end
		]])
		function b:CombatPage(pos)
			if ring:IsShown() then GoTo(pos) else F.pos = pos end -- else ring's OnShow does the GoTo
		end
		b:SetScript("PreClick", function() transitioning = true end)
		b:SetScript("PostClick", function(self)
			if InCombatLockdown() then transitioning = false return end -- the snippet already paged
			if self.target then
				if ring:IsShown() then GoTo(self.target) else F.pos = self.target; ring:Show() end
			elseif ring:IsShown() and R:IsShown() then
				ring:Hide() -- hopped back onto Blizzard's ring
			end
			transitioning = false
			Route()
		end)
		return b
	end
	local prevBtn, nextBtn = PageButton("RingPagesPrev", -1), PageButton("RingPagesNext", 1)

	local function SetRoute(b)
		local fromBlizz = R:IsShown()
		local from = fromBlizz and BlizzPos() or (ring:IsShown() and F.pos)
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
	CreateFrame("Button", "RingPagesNoop") -- swallows pad buttons we don't use while our ring is open
	-- Secure so it can close the ring in combat too.
	local closeBtn = CreateFrame("Button", "RingPagesClose", UIParent, "SecureHandlerClickTemplate")
	SecureHandlerSetFrameRef(closeBtn, "ring", ring)
	closeBtn:SetAttribute("_onclick", [[ self:GetFrameRef("ring"):Hide() ]])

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
	-- camera-relative movement). It's on the whole time a ring of ours is open: switching it on when the aim starts
	-- was too late for quick flicks (no key-up = no release). Walking still works: the ring binds the left-stick
	-- keys to move/strafe while it's open (digital, 8 directions).
	local STICK_CVAR, stickOn = "GamePadStickAxisButtons", false
	local hasStickCVar = C_CVar.GetCVar(STICK_CVAR) ~= nil
	-- Always restore to "0": a /reload with the ring open used to leave "1" saved, which kills the left stick everywhere.
	-- ponytail: assumes nothing else wants stick keys on.
	if hasStickCVar then C_CVar.SetCVar(STICK_CVAR, "0") end
	local stickCapture -- below
	local function StickKeys(on)
		if not hasStickCVar or on == stickOn then return end
		stickOn = on
		C_CVar.SetCVar(STICK_CVAR, on and "1" or "0")
		stickCapture:EnableGamePadStick(on) -- it blocks analog walking, so only alongside the keys (digital walking)
	end

	-- v0.8.1 zeroed the camera speed CVars while open (it didn't stop the camera); put back any it left behind.
	if RingPagesDB.camSpeed then
		for c, v in pairs(RingPagesDB.camSpeed) do C_CVar.SetCVar(c, v) end
		RingPagesDB.camSpeed = nil
	end

	-- Holds the camera while the stick keys are on: eats the right stick. Analog walking is blocked too, whatever the
	-- handler returns (the left-stick keys still get through). The right stick is polled in F's OnUpdate instead.
	stickCapture = CreateFrame("Frame")
	stickCapture:SetScript("OnGamepadStick", function(_, stick) return stick ~= "Camera" end)
	stickCapture:EnableGamePadStick(false) -- setting the script may enable it; StickKeys switches it
	local function Stick(name) -- "Camera" or "Movement"
		local state = C_GamePad.GetDeviceMappedState()
		for i = 1, state and state.stickCount or 0 do
			if C_GamePad.StickIndexToConfigName(i - 1) == name then
				local s = state.sticks[i]
				return s.x, s.y, s.len
			end
		end
		return 0, 0, 0
	end


	-- Our bindings live exactly as long as a ring is visible: set/cleared by secure snippets, so also in combat.
	local function Bind(key, target) return ("self:SetBindingClick(true, %q, %q)\n"):format(key, target) end
	local onshow = ""
	for _, k in ipairs({ GAMEPAD_FACE_BOTTOM, GAMEPAD_FACE_LEFT, GAMEPAD_FACE_TOP, GAMEPAD_DPAD_TOP, GAMEPAD_DPAD_BOTTOM, GAMEPAD_DPAD_LEFT, GAMEPAD_DPAD_RIGHT, GAMEPAD_MENU_LEFT }) do
		onshow = onshow .. Bind(k, "RingPagesNoop")
	end
	for _, k in ipairs({ GAMEPAD_FACE_RIGHT, GAMEPAD_MENU_RIGHT }) do onshow = onshow .. Bind(k, "RingPagesClose") end
	for _, k in ipairs({ "PADRSTICKUP", "PADRSTICKDOWN", "PADRSTICKLEFT", "PADRSTICKRIGHT" }) do
		onshow = onshow .. Bind(k, "RingPagesUseButton")
	end
	onshow = onshow .. Bind(GAMEPAD_STICK_RIGHT_PRESS, "RingPagesCancel") .. Bind(GAMEPAD_TRIGGER_RIGHT, "RingPagesConfirm")
	-- The stick CVar turns the left stick into these keys: walk with them while the ring is open. Their own owner never
	-- clears them (inert while the CVar is off): a held key must still get its key-up after the ring closes, or the
	-- character walks on until a keyboard move key is pressed.
	local walker = CreateFrame("Frame", nil, nil, "SecureHandlerBaseTemplate")
	SecureHandlerSetFrameRef(ring, "walker", walker)
	onshow = onshow .. 'local walker = self:GetFrameRef("walker")\n'
	for k, cmd in pairs({ PADLSTICKUP = "MOVEFORWARD", PADLSTICKDOWN = "MOVEBACKWARD", PADLSTICKLEFT = "STRAFELEFT", PADLSTICKRIGHT = "STRAFERIGHT" }) do
		onshow = onshow .. ("walker:SetBinding(true, %q, %q)\n"):format(k, cmd)
	end
	local paging = Bind(LB, "RingPagesPrev") .. Bind(RB, "RingPagesNext")
	ring:SetAttribute("_onshow", onshow .. paging .. [[
		for i = 1, 2 do
			local k = self:GetAttribute("open" .. i)
			if k then self:SetBindingClick(true, k, "RingPagesClose") end
		end
	]])
	ring:SetAttribute("_onhide", [[ self:ClearBindings(); self:GetFrameRef("confirm"):SetAttribute("type", nil) ]])
	blizzOwner:SetAttribute("_onshow", [[ self:SetAttribute("bp", 2) ]]) -- Blizzard's ring opens on page 2
	blizzOwner:SetAttribute("_onhide", "self:ClearBindings()")
	-- R's OnShow binds LB/RB to its own paging AFTER its children's OnShow ran (a child binding there loses), and
	-- wrapping R's scripts needs R explicitly protected (it's only implicitly). But R's OnHide hides all its segments
	-- and its OnShow shows them again right after binding: secure frames inside the segments bind LB/RB last.
	local segOnShow = 'local owner = self:GetFrameRef("bo")\n' .. paging:gsub("self:", "owner:")
	for _, seg in ipairs(R.SegmentList) do
		local t = CreateFrame("Frame", nil, seg, "SecureHandlerShowHideTemplate")
		SecureHandlerSetFrameRef(t, "bo", blizzOwner)
		t:SetAttribute("_onshow", segOnShow)
		seg:Hide() -- as after any close, so the first open also shows them after the binding
	end

	-- Out of combat only: state the snippets read in combat.
	local function SyncSecure()
		local a, b = GetBindingKey("OPENRADIAL")
		ring:SetAttribute("open1", a)
		ring:SetAttribute("open2", b)
		-- ponytail: nil in a sub-radial (Emotes) so LB/RB do nothing there; one entered in combat keeps the old page
		blizzOwner:SetAttribute("bp", R.currentMainMenuPageIndex)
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
		ShowPending()
		PlaySound(SOUNDKIT.GAMEPAD_RADIAL_MENU_TAB_OVER)
		Route()
	end

	F:SetScript("OnShow", function(self)
		self.isCancelled, self.currentIndex, self.lastDistanceSq = false, 0, 0
		self.SegmentHighlight:Hide()
		stickOn = C_CVar.GetCVar(STICK_CVAR) == "1"
		stickCapture:EnableGamePadStick(stickOn) -- reopened before walkOut switched the keys off
		if not hasStickCVar and not self.warned then
			self.warned = true
			print("|cffffd100RingPages|r: this client has no " .. STICK_CVAR .. " CVar, so item slots can't fire on release.")
		end
		GoTo(self.pos)
	end)

	-- Closed while walking: the CVar stays on until the left stick centers, so the held key's key-up stops the walk.
	local walkOut = CreateFrame("Frame")
	walkOut:Hide()
	walkOut:SetScript("OnUpdate", function(self)
		if ring:IsShown() then self:Hide() -- reopened: F's OnShow/OnUpdate own the stick keys again
		elseif select(3, Stick("Movement")) < 0.1 then StickKeys(false); self:Hide() end
	end)

	F:SetScript("OnHide", function(self)
		stickCapture:EnableGamePadStick(false) -- camera back right away
		if stickOn and select(3, Stick("Movement")) >= 0.1 then walkOut:Show() else StickKeys(false) end
		self:EndSelection()
		for _, seg in ipairs(self.SegmentList) do seg:SetHandler(nil) end
		Arm(nil)
		-- Closed without RT (B, paging onto Blizzard's ring): drop the half-started placement too.
		if pending and SpellIsTargeting() then SpellStopTargeting() end
		pending = nil
		ShowPending()
		if not transitioning then PlaySound(SOUNDKIT.GAMEPAD_RADIAL_MENU_CLOSE) end
	end)

	-- Right stick, polled every frame and fed to Blizzard's ProcessInput (its ring gets the same x, y).
	F:SetScript("OnUpdate", function(self)
		local x, y, len = Stick("Camera")
		-- A stick key only goes down when the stick crosses its threshold: switching the CVar on mid-walk would leave
		-- no movement key held (you stop). So if you walk in, keep walking analog until you let go or start aiming.
		-- ponytail: aiming while still walking from before the open stops you until you re-push the left stick.
		if not stickOn and (len > 0.1 or select(3, Stick("Movement")) < 0.1) then StickKeys(true) end
		self:ProcessInput(x, y)
	end)

	---------------------------------------------------------------- Blizzard ring hooks (read-only toward Blizzard)
	hooksecurefunc(R, "ActivateRadial", function()
		if not InCombatLockdown() then SyncSecure() end
		RefreshBlizzDots()
		Route()
	end)

	R:HookScript("OnShow", function()
		if InCombatLockdown() then return end
		if not transitioning then Build() end
		SyncSecure()
		RefreshBlizzDots()
		Route()
	end)

	-- PLAYER_REGEN_DISABLED fires just before lockdown: last chance to write attributes. Rebuild so the pages exist
	-- even if no ring was opened since login (not while ours is open: its shown page would go stale).
	local ev = CreateFrame("Frame")
	ev:RegisterEvent("PLAYER_REGEN_DISABLED")
	ev:RegisterEvent("PLAYER_REGEN_ENABLED")
	ev:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_DISABLED" then
			if not ring:IsShown() then Build() end
			SyncSecure()
			RefreshBlizzDots()
		end
		Route()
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
