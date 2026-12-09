-- Proc Rates helper. It cannot read combat data (the game does not allow it);
-- its job is to welcome the player, turn combat logging on, and remind them to
-- upload the log file on the website.

local ADDON = ...

local UPLOAD_URL = "https://proc-rate-project.heavyc.dev"
local REMIND_EVERY = 6 * 60 * 60 -- seconds; avoids nagging on every relog or reload

local db
local window

local WELCOME_TEXT = "Thanks for helping the Proc Rate Project!\n\n"
    .. "Two game settings need to be on for this to work:\n\n"
    .. "|cffff7d0aCombat logging|r makes the game write your fights to a text "
    .. "file in its Logs folder. It is the same as typing /combatlog.\n\n"
    .. "|cffff7d0aAdvanced Combat Logging|r adds extra detail to that file. "
    .. "It is the tick box in Options > Network.\n\n"
    .. "Neither changes how the game plays. The file can grow large over time; "
    .. "it is safe to delete after you upload it.\n\n"
    .. "This addon records nothing itself. You upload the file on our website:"
local REMINDER_TEXT = "Welcome back! Your combat log from last time is ready.\n\n"
    .. "Please upload it on our website:"

local function Print(msg)
    print("|cff3b82f6Proc Rates:|r " .. msg)
end

local function EnableLogging()
    -- pcall: these may be restricted or renamed on some clients.
    pcall(SetCVar, "advancedCombatLogging", "1")
    local ok = pcall(LoggingCombat, true)
    if ok then
        Print("combat logging is on.")
    else
        Print("could not turn on combat logging. Type /combatlog to do it yourself.")
    end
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
    title:SetText("Proc Rates")

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -4, -4)

    f.body = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.body:SetPoint("TOPLEFT", 20, -48)
    f.body:SetPoint("TOPRIGHT", -20, -48)
    f.body:SetJustifyH("LEFT")

    -- Addons cannot open a browser, so offer the address to copy.
    local url = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    url:SetSize(380, 20)
    url:SetPoint("TOP", f.body, "BOTTOM", 0, -10)
    url:SetAutoFocus(false)
    url:SetText(UPLOAD_URL)
    url:SetScript("OnTextChanged", function(self)
        if self:GetText() ~= UPLOAD_URL then self:SetText(UPLOAD_URL) end
    end)
    url:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    url:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOP", url, "BOTTOM", 0, -4)
    hint:SetText("Click the address, then press Ctrl+C to copy it.")

    f.autoLog = MakeCheck(f, "Turn both settings on for me each time I log in", url, -24)
    f.remind = MakeCheck(f, "Remind me to upload when I log in", url, -50)

    local ok = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    ok:SetSize(100, 24)
    ok:SetPoint("BOTTOM", 0, 18)
    ok:SetText(OKAY or "Okay")
    ok:SetScript("OnClick", function()
        db.autoLog = f.autoLog:GetChecked() and true or false
        db.remind = f.remind:GetChecked() and true or false
        db.welcomed = true
        if db.autoLog then EnableLogging() end
        f:Hide()
    end)

    return f
end

local function Show(text)
    window = window or BuildWindow()
    window.body:SetText(text)
    -- Body text varies in length; everything below it is anchored to it.
    window:SetHeight(window.body:GetStringHeight() + 210)
    window.autoLog:SetChecked(db.autoLog)
    window.remind:SetChecked(db.remind)
    window:Show()
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" then
        if name ~= ADDON then return end
        ProcRatesDB = ProcRatesDB or {}
        db = ProcRatesDB
        -- Offered ticked on the welcome screen; nothing applies until the player presses Okay.
        if db.autoLog == nil then db.autoLog = true end
        if db.remind == nil then db.remind = true end
        return
    end

    -- PLAYER_LOGIN
    local now = time()
    if not db.welcomed then
        -- First time: until they press Okay this shows again next login.
        C_Timer.After(4, function() Show(WELCOME_TEXT) end)
    else
        if db.autoLog then EnableLogging() end
        if db.remind and db.lastSession and now - (db.lastRemind or 0) > REMIND_EVERY then
            db.lastRemind = now
            C_Timer.After(4, function() Show(REMINDER_TEXT) end)
        end
    end
    db.lastSession = now
end)

SLASH_PROCRATES1 = "/procrates"
SlashCmdList["PROCRATES"] = function()
    Show(WELCOME_TEXT)
end
