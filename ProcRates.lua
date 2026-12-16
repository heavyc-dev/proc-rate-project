-- Proc Rates helper. It cannot read combat data (the game does not allow it);
-- its job is to welcome the player, turn combat logging on (at login or from
-- the minimap button), and remind them to upload the log file on the website.
-- It also notes what the player has equipped, because the combat log rarely
-- says; the website reads that from this addon's saved file.

local ADDON = ...

local UPLOAD_URL = "https://proc-rate-project.heavyc.dev"
-- How often the upload reminder appears, counted in logins (0 = never).
local REMIND_CHOICES = {
    { 1, "Every login" },
    { 5, "Every 5 logins" },
    { 10, "Every 10 logins" },
    { 0, "Never" },
}

local db
local window
local button
local UpdateButton -- defined with the minimap button, further down

local WELCOME_TEXT = "Thanks for helping the Proc Rate Project!\n\n"
    .. "Nobody outside the game knows how often items really proc. With enough "
    .. "combat logs from enough players we can measure it, and publish the "
    .. "numbers openly for everyone to use.\n\n"
    .. "Two game settings need to be on for this to work:\n\n"
    .. "|cffff7d0aCombat logging|r makes the game write your fights to a text "
    .. "file in its Logs folder. It is the same as typing /combatlog.\n\n"
    .. "|cffff7d0aAdvanced Combat Logging|r adds extra detail to that file. "
    .. "It is the tick box in Options > Network.\n\n"
    .. "Neither changes how the game plays. The file can grow large over time; "
    .. "it is safe to delete after you upload it.\n\n"
    .. "The |cffff7d0aminimap button|r turns logging on and off with a click, "
    .. "and is lit while logging is on.\n\n"
    .. "The addon also notes which items you have equipped, so a proc can be "
    .. "matched to the right item. It records nothing else.\n\n"
    .. "After playing, log out and upload on our website. When it asks for a "
    .. "folder, choose your game folder, the one named |cffff7d0a_forever_|r:"
local REMINDER_TEXT = "Welcome back! Your combat log from last time is ready.\n\n"
    .. "Please upload it on our website. When it asks for a folder, choose your "
    .. "game folder, the one named |cffff7d0a_forever_|r:"

local function Print(msg)
    print("|cff3b82f6Proc Rate Project:|r " .. msg)
end

-- pcall throughout: these may be restricted or renamed on some clients.
local function IsLogging()
    local ok, on = pcall(LoggingCombat)
    return ok and on and true or false
end

-- Turning logging on also turns on Advanced Combat Logging; turning it off
-- leaves that setting alone, since it does nothing while logging is off.
local function SetLogging(on)
    if on then pcall(SetCVar, "advancedCombatLogging", "1") end
    local ok = pcall(LoggingCombat, on)
    if not ok then
        Print("could not change combat logging. Type /combatlog to do it yourself.")
    elseif on then
        Print("combat logging is on.")
    else
        Print("combat logging is off.")
    end
    UpdateButton()
end

-- ---- equipped gear ----------------------------------------------------------
-- Kept as flat strings so the website can read them out of the saved file
-- without a Lua parser (public/parser.js, parseAddonData):
--   G1|guid|unix time|main hand speed|off hand speed|ranged speed|slot:item:enchant,...
--   S1|guid|login time|logout time
--   I1|item|weapon speed from its tooltip (0 if none)|name
-- A snapshot is only trusted for log lines inside one of the sessions, so gear
-- from weeks ago is never applied to a log made while the addon was off.

local MAX_SNAPSHOTS = 50
local MAX_SESSIONS = 25
local lastGear
local sessionIndex
local sessionStart
local gearPending

local function Trim(list, max)
    while #list > max do table.remove(list, 1) end
end

-- The weapon's own speed, as printed on its tooltip ("Speed 2.60"). The game
-- has no direct call for it, and UnitAttackSpeed includes haste.
local scanner
local function TooltipSpeed(slot)
    local word = SPEED or "Speed"
    local function read(text)
        if not text or not text:find(word, 1, true) then return nil end
        local n = text:match("[%d%.,]+")
        return n and tonumber((n:gsub(",", ".")))
    end
    if C_TooltipInfo and C_TooltipInfo.GetInventoryItem then
        local data = C_TooltipInfo.GetInventoryItem("player", slot)
        for _, line in ipairs(data and data.lines or {}) do
            local speed = read(line.rightText)
            if speed then return speed end
        end
        return nil
    end
    scanner = scanner or CreateFrame("GameTooltip", "ProcRatesScanTooltip", nil, "GameTooltipTemplate")
    scanner:SetOwner(WorldFrame, "ANCHOR_NONE")
    scanner:SetInventoryItem("player", slot)
    for i = 2, scanner:NumLines() do
        local right = _G["ProcRatesScanTooltipTextRight" .. i]
        local speed = read(right and right:GetText())
        if speed then return speed end
    end
end

-- Notes an item's name (and a weapon's speed) the first time it is seen worn,
-- because the game's published data files leave many items out.
local function RecordItem(slot, item, link)
    item = tonumber(item)
    if not item or db.items[item] then return end
    -- The link carries the name ("[Name]"), which needs no lookup; the lookup
    -- call is a fallback and has moved between client versions.
    local name = link and link:match("%[(.-)%]")
    if not name or name == "" then
        local lookup = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        name = lookup and lookup(link or item)
    end
    if not name then return end -- not loaded yet; the next snapshot tries again
    local speed
    if slot >= 16 and slot <= 18 then
        -- pcall: tooltip scanning differs between clients; a miss just means no speed.
        local ok, found = pcall(TooltipSpeed, slot)
        if ok then speed = found end
    end
    db.items[item] = string.format("I1|%d|%.2f|%s", item, speed or 0, name)
end

local function SnapshotGear(always)
    local guid = UnitGUID("player")
    if not guid then return end
    local parts = {}
    for slot = 1, 19 do
        local item, enchant
        local link = GetInventoryItemLink("player", slot)
        if link then item, enchant = link:match("item:(%d+):(%d*)") end
        item = item or GetInventoryItemID("player", slot)
        if item then
            parts[#parts + 1] = slot .. ":" .. item .. ":" .. ((enchant and enchant ~= "") and enchant or "0")
            -- pcall: a name is a nicety and must never cost us the gear snapshot.
            pcall(RecordItem, slot, item, link)
        end
    end
    -- Speeds are as the game reports them now, so they include any haste.
    local mainHand, offHand = UnitAttackSpeed("player")
    local ranged = UnitRangedDamage and UnitRangedDamage("player") or 0
    local gear = string.format("%.2f|%.2f|%.2f|%s", mainHand or 0, offHand or 0, ranged or 0, table.concat(parts, ","))
    if gear == lastGear and not always then return end
    lastGear = gear
    db.gear[#db.gear + 1] = "G1|" .. guid .. "|" .. time() .. "|" .. gear
    Trim(db.gear, MAX_SNAPSHOTS)
end

local function StartSession()
    local guid = UnitGUID("player")
    if not guid then return end
    sessionStart = time()
    Trim(db.sessions, MAX_SESSIONS - 1)
    db.sessions[#db.sessions + 1] = "S1|" .. guid .. "|" .. sessionStart .. "|" .. sessionStart
    sessionIndex = #db.sessions
    -- Item links are not always ready the instant the player logs in.
    C_Timer.After(3, function() SnapshotGear(true) end)
end

local function EndSession()
    if not sessionIndex then return end
    local guid = UnitGUID("player")
    if guid then db.sessions[sessionIndex] = "S1|" .. guid .. "|" .. sessionStart .. "|" .. time() end
end

local function MakeCheck(parent, label, anchor, y)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -6, y)
    local text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    text:SetText(label)
    return cb
end

local function BuildWindow()
    local f = CreateFrame("Frame", "ProcRatesWindow", UIParent, "BackdropTemplate")
    f:SetSize(440, 290)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    tinsert(UISpecialFrames, "ProcRatesWindow") -- Escape closes it

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -18)
    title:SetText("Proc Rate Project")

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -4, -4)

    f.body = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.body:SetPoint("TOPLEFT", 20, -48)
    f.body:SetPoint("TOPRIGHT", -20, -48)
    f.body:SetJustifyH("LEFT")

    -- Addons cannot open a browser, so offer the address to copy.
    local url = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    url:SetSize(304, 20)
    url:SetPoint("TOPLEFT", f.body, "BOTTOMLEFT", 6, -10)
    url:SetAutoFocus(false)
    url:SetText(UPLOAD_URL)
    url:SetScript("OnTextChanged", function(self)
        if self:GetText() ~= UPLOAD_URL then self:SetText(UPLOAD_URL) end
    end)
    url:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    url:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", url, "BOTTOMLEFT", -4, -4)
    local HINT = "Press Copy, then Ctrl+C, and paste it into your browser."
    hint:SetText(HINT)
    f.hint, f.hintText = hint, HINT

    -- Addons are not allowed to write to the clipboard, so Copy selects the
    -- address and the player finishes with Ctrl+C.
    local copy = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    copy:SetSize(76, 22)
    copy:SetPoint("LEFT", url, "RIGHT", 8, 0)
    copy:SetText("Copy")
    copy:SetScript("OnClick", function()
        url:SetFocus()
        url:HighlightText()
        hint:SetText("|cffffd100Selected. Now press Ctrl+C.|r")
    end)
    -- Ctrl+C does not fire a text change, so watch for the key itself.
    url:SetScript("OnKeyUp", function(_, key)
        if key == "C" and IsControlKeyDown() then hint:SetText("|cff40ff40Copied. Paste it into your browser.|r") end
    end)

    f.autoLog = MakeCheck(f, "Turn both settings on for me each time I log in", url, -24)
    f.minimap = MakeCheck(f, "Show the minimap button", url, -50)

    -- One button that steps through the choices; simpler than a dropdown.
    local remindLabel = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    remindLabel:SetPoint("TOPLEFT", url, "BOTTOMLEFT", 0, -88)
    remindLabel:SetText("Remind me to upload:")
    local remind = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    remind:SetSize(150, 22)
    remind:SetPoint("LEFT", remindLabel, "RIGHT", 10, 0)
    local choice = 1
    function f.SetRemind(every)
        choice = 1
        for i, c in ipairs(REMIND_CHOICES) do
            if c[1] == every then choice = i end
        end
        remind:SetText(REMIND_CHOICES[choice][2])
    end
    function f.GetRemind() return REMIND_CHOICES[choice][1] end
    remind:SetScript("OnClick", function()
        choice = choice % #REMIND_CHOICES + 1
        remind:SetText(REMIND_CHOICES[choice][2])
    end)

    local ok = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    ok:SetSize(100, 24)
    ok:SetPoint("BOTTOM", 0, 18)
    ok:SetText(OKAY or "Okay")
    ok:SetScript("OnClick", function()
        db.autoLog = f.autoLog:GetChecked() and true or false
        db.remindEvery = f.GetRemind()
        db.minimap = f.minimap:GetChecked() and true or false
        db.welcomed = true
        if db.autoLog then SetLogging(true) end
        UpdateButton()
        f:Hide()
    end)

    return f
end

local function Show(text)
    window = window or BuildWindow()
    window.body:SetText(text)
    -- Body text varies in length; everything below it is anchored to it.
    window:SetHeight(window.body:GetStringHeight() + 244)
    window.autoLog:SetChecked(db.autoLog)
    window.SetRemind(db.remindEvery)
    window.minimap:SetChecked(db.minimap)
    window.hint:SetText(window.hintText)
    window:Show()
end

-- ---- minimap button ---------------------------------------------------------
-- Left-click turns combat logging on or off, right-click opens the window, and
-- dragging slides it around the edge of the minimap.

local function PlaceButton()
    local angle = math.rad(db.minimapAngle or 215)
    local radius = Minimap:GetWidth() / 2 + 5
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function ShowTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Proc Rate Project")
    GameTooltip:AddLine(IsLogging() and "Combat logging is |cff40ff40on|r" or "Combat logging is |cffff4040off|r", 1, 1, 1)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Left-click: turn combat logging on or off")
    GameTooltip:AddLine("Right-click: open the Proc Rate Project window")
    GameTooltip:AddLine("Drag: move this button")
    GameTooltip:Show()
end

local function BuildButton()
    local b = CreateFrame("Button", "ProcRatesMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    b.icon = b:CreateTexture(nil, "BACKGROUND")
    b.icon:SetSize(20, 20)
    b.icon:SetPoint("TOPLEFT", 6, -5)
    b.icon:SetTexture("Interface\\AddOns\\" .. ADDON .. "\\icon") -- icon.tga, the project's axe
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    b:SetScript("OnClick", function(self, mouse)
        if mouse == "RightButton" then
            Show(WELCOME_TEXT)
        else
            SetLogging(not IsLogging())
            if GameTooltip:IsOwned(self) then ShowTooltip(self) end
        end
    end)
    b:SetScript("OnEnter", function(self)
        UpdateButton() -- /combatlog typed by hand may have changed the state
        ShowTooltip(self)
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            PlaceButton()
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    return b
end

function UpdateButton()
    if not db.minimap then
        if button then button:Hide() end
        return
    end
    if not button then
        button = BuildButton()
        PlaceButton()
    end
    button.icon:SetDesaturated(not IsLogging())
    button:Show()
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:SetScript("OnEvent", function(self, event, name, isReload)
    if event == "ADDON_LOADED" then
        if name ~= ADDON then return end
        ProcRatesDB = ProcRatesDB or {}
        db = ProcRatesDB
        -- Offered ticked on the welcome screen; nothing applies until the player presses Okay.
        if db.autoLog == nil then db.autoLog = true end
        -- Older versions had a plain on/off setting.
        if db.remindEvery == nil then db.remindEvery = (db.remind == false) and 0 or 1 end
        db.remind, db.lastRemind = nil, nil
        if db.minimap == nil then db.minimap = true end
        db.gear = db.gear or {}
        db.sessions = db.sessions or {}
        db.items = db.items or {}
        return
    end
    if not db then return end
    if event == "PLAYER_LOGOUT" then
        EndSession()
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then
        -- Fires on every loading screen; only the first one after loading is
        -- the login. It says whether this is a /reload, which is not counted.
        self:UnregisterEvent("PLAYER_ENTERING_WORLD")
        if db.welcomed and isReload ~= true then
            db.logins = (db.logins or 0) + 1
            if db.remindEvery > 0 and db.logins % db.remindEvery == 0 then
                C_Timer.After(4, function() Show(REMINDER_TEXT) end)
            end
        end
        return
    end
    if event == "PLAYER_EQUIPMENT_CHANGED" then
        -- Swapping a set fires this once per slot; take one snapshot afterwards.
        if sessionIndex and not gearPending then
            gearPending = true
            C_Timer.After(1, function()
                gearPending = false
                SnapshotGear(false)
            end)
        end
        return
    end

    -- PLAYER_LOGIN
    StartSession()
    local now = time()
    if not db.welcomed then
        -- First time: until they press Okay this shows again next login.
        C_Timer.After(4, function() Show(WELCOME_TEXT) end)
    elseif db.autoLog then
        SetLogging(true)
    end
    db.lastSession = now
    UpdateButton()
end)

SLASH_PROCRATES1 = "/procrates"
SlashCmdList["PROCRATES"] = function()
    Show(WELCOME_TEXT)
end
