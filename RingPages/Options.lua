-- Options > AddOns > RingPages. Everything is a vertical settings list: that's the only page type the controller can
-- enter (SettingsPanel:FocusContainer only looks in the vertical list's ScrollBox; canvas pages get no focus).
-- Two top-level categories, no subcategories: the category list's expand arrow (Toggle) can't be reached with a
-- controller, and each page must fit without scrolling (see LinkRows).
--  * RingPages: page on/off checkboxes.
--  * RingPages Phrases: page picker, add/delete, text rows (RingPagesEditRowTemplate).
-- No StaticPopups: addon-shown popups run Blizzard's gamepad code tainted. Search tags off for the same reason.
local _, ns = ...

local TOGGLES = {
	{ "items", "Items page", "Usable items from your bags, to the left of the game's pages." },
	{ "quest", "Quest Items page", "Quest items you can use, or that start a quest." },
	{ "phrases", "Phrase pages", "Your chat phrase pages. Edit them under RingPages Phrases." },
	{ "macros", "Macro pages", "Your account-wide and character macros, after the phrase pages." },
	{ "addons", "Addons page", "Minimap buttons of your other addons." },
}

-- Text-box row. data = { name, tooltip, get(), set(text) }. Saves on every keystroke.
local rows = {} -- rows on screen, refreshed when the edited page changes
RingPagesEditRowMixin = CreateFromMixins(SettingsListElementMixin)

function RingPagesEditRowMixin:Init(initializer)
	SettingsListElementMixin.Init(self, initializer)
	local e = self.EditBox
	if not e.ringPagesReady then
		e.ringPagesReady = true
		e:SetScript("OnEnterPressed", e.ClearFocus)
		e:SetScript("OnEscapePressed", e.ClearFocus)
		e.OnSmartNavDeselect = e.ClearFocus -- moving off the row with the D-pad ends typing
		e:SetScript("OnTextChanged", function(box, userInput)
			if userInput and self.data then self.data.set(box:GetText()) end
		end)
	end
	rows[self] = true
	self:Refresh()
end

function RingPagesEditRowMixin:Refresh()
	self.EditBox:SetText(self.data.get() or "")
	self.EditBox:SetCursorPosition(0)
end

function RingPagesEditRowMixin:Release()
	rows[self] = nil
	self.EditBox:ClearFocus()
	SettingsListElementMixin.Release(self)
end

local function EditRow(name, tooltip, get, set)
	return Settings.CreateElementInitializer("RingPagesEditRowTemplate", { name = name, tooltip = tooltip, get = get, set = set })
end

local function PhrasesCategory(perPage)
	local db = RingPagesDB
	local category, layout = Settings.RegisterVerticalLayoutCategory("RingPages Phrases")
	local index, pageSetting = 1, nil

	local function Page() return db.phrasePages[index] end
	local function PageName(i) return i .. ". " .. (db.phrasePages[i].name:find("%S") and db.phrasePages[i].name or "Phrases") end
	local function RefreshRows()
		for row in pairs(rows) do row:Refresh() end
	end
	local function Switched() -- after add/delete: rows and the picker show the new current page
		index = math.min(math.max(index, 1), #db.phrasePages)
		RefreshRows()
		pageSetting:NotifyUpdate()
	end

	pageSetting = Settings.RegisterProxySetting(category, "RingPages_phrasePage", "number", "Page", 1,
		function() return index end,
		function(v) index = v; RefreshRows() end)
	Settings.CreateDropdown(category, pageSetting, function()
		local c = Settings.CreateControlTextContainer()
		for i in ipairs(db.phrasePages) do c:Add(i, PageName(i)) end
		return c:GetData()
	end, "The phrase page you're editing below. Pages appear on the ring after Quest Items, in this order.\n\n"
		.. "%s in a phrase becomes your target's name. Empty lines are skipped; a page with no phrases isn't shown.")

	layout:AddInitializer(CreateSettingsButtonInitializer("New page", "Add", function()
		table.insert(db.phrasePages, index + 1, { name = "Phrases " .. (#db.phrasePages + 1), phrases = {} })
		index = index + 1
		Switched()
	end, "Adds an empty phrase page after this one and switches to it.", false))

	-- Press twice instead of a confirmation popup (see top of file).
	-- The prompt is the button's own text (no popups, no screen messages); it reverts after 3s.
	local CONFIRM, note, token = "Press again to delete", nil, 0
	local function Label() return note or DELETE or "Delete" end
	local function Say(btn, text)
		note, token = text, token + 1
		btn:SetText(Label())
		local t = token
		if text then
			C_Timer.After(3, function()
				if token ~= t then return end
				note = nil
				if btn:GetText() == text then btn:SetText(Label()) end -- the row may have been reused meanwhile
			end)
		end
	end
	layout:AddInitializer(CreateSettingsButtonInitializer("Delete this page", Label, function(btn)
		if #db.phrasePages == 1 then
			Say(btn, "Can't delete last page")
		elseif note ~= CONFIRM then
			Say(btn, CONFIRM)
		else
			Say(btn, nil)
			table.remove(db.phrasePages, index)
			Switched()
		end
	end, "Deletes the page picked above. Press twice. The last page can't be deleted; clear its phrases instead.", false))

	layout:AddInitializer(EditRow("Page name", "Shown as the page title on the ring.",
		function() return Page().name end,
		function(t) Page().name = t; pageSetting:NotifyUpdate() end))

	for i = 1, perPage do
		layout:AddInitializer(EditRow("Phrase " .. i, nil,
			function() return Page().phrases[i] end,
			function(t) Page().phrases[i] = t end))
	end
	return category
end

-- Controller: smart nav's normal up/down step scrolls the list (HandleScroll), which reads this addon's
-- (tainted) list data, so SelectButton's issecure() check blocks the move. Frame-valued jump overrides
-- skip that path (same as Blizzard's Defaults -> first row), so link every row to its neighbours.
-- DOWN on the last row is a no-op (override = true): Blizzard's bottom edge jumps to Close, whose UP goes
-- back through the same blocked path and traps the cursor. B still closes the panel.
-- ponytail: links only rows on screen, so each page must fit without scrolling (12 rows max today);
-- a taller page needs its own scroll handling. Released rows get their overrides cleared by Blizzard.
local function Focusable(f)
	if SmartNavigation_CanFocusFrame(f) and not SmartNavigation_IsFrameIgnored(f) then return f end
	for _, c in ipairs({ f:GetChildren() }) do
		local r = Focusable(c)
		if r then return r end
	end
end

local function LinkRows(ours)
	if not ours[SettingsPanel:GetCurrentCategory()] then return end
	local list = {}
	for _, f in ipairs(SettingsPanel:GetSettingsList().ScrollBox:GetFrames()) do
		local c = f:IsShown() and Focusable(f)
		if c and c:GetTop() then list[#list + 1] = c end
	end
	table.sort(list, function(a, b) return a:GetTop() > b:GetTop() end)
	for i = 2, #list do
		SmartNavigation_AddJumpNavigationOverride(list[i - 1], SMART_NAV_INPUT_DIRECTION.DOWN, list[i])
		SmartNavigation_AddJumpNavigationOverride(list[i], SMART_NAV_INPUT_DIRECTION.UP, list[i - 1])
	end
	if list[1] then SmartNavigation_AddJumpNavigationOverride(list[#list], SMART_NAV_INPUT_DIRECTION.DOWN, true) end
end

function ns.RegisterOptions(perPage)
	local main = Settings.RegisterVerticalLayoutCategory("RingPages")
	for _, t in ipairs(TOGGLES) do
		local setting = Settings.RegisterAddOnSetting(main, "RingPages_show_" .. t[1], t[1], RingPagesDB.show, "boolean", t[2], true)
		Settings.CreateCheckbox(main, setting, t[3])
	end
	local phrases = PhrasesCategory(perPage)
	Settings.RegisterAddOnCategory(main)
	Settings.RegisterAddOnCategory(phrases)

	if SmartNavigation_AddJumpNavigationOverride then
		local ours = { [main] = true, [phrases] = true }
		-- Next frame: Blizzard's own OnSettingsUpdated handler clears every row's UP override first.
		SettingsPanel:GetSettingsList():RegisterCallback(SettingsListMixin.Event.OnSettingsUpdated,
			function() C_Timer.After(0, function() LinkRows(ours) end) end, main)
	end
	return main
end
