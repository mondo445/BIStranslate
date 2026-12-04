-- BIS_Config.lua
-- Configuration UI panel for BIStranslate
-- OpenAI-compatible only; source language auto-detected by LLM.
-- 3-tab layout: Provider & Language / Channels / Filters

-- ============================================================================
-- LANGUAGES
-- ============================================================================
local LANGUAGES = {
    { code = "zh", name = BISTL("Chinese"),     native = "中文" },
    { code = "en", name = BISTL("English"),     native = "English" },
    { code = "ko", name = BISTL("Korean"),      native = "한국어" },
    { code = "ja", name = BISTL("Japanese"),    native = "日本語" },
    { code = "ru", name = BISTL("Russian"),     native = "Русский" },
    { code = "de", name = BISTL("German"),      native = "Deutsch" },
    { code = "fr", name = BISTL("French"),      native = "Français" },
    { code = "es", name = BISTL("Spanish"),     native = "Español" },
    { code = "pt", name = BISTL("Portuguese"),  native = "Português" },
}

-- Show language as "EnglishName NativeName" in the selector display.
-- English shows alone (no native suffix) since it is the base locale.
local function GetLanguageDisplay(code)
    for i = 1, table.getn(LANGUAGES) do
        if LANGUAGES[i].code == code then
            if LANGUAGES[i].name == LANGUAGES[i].native then
                return LANGUAGES[i].name
            end
            return LANGUAGES[i].name .. " " .. LANGUAGES[i].native
        end
    end
    return code
end

local function GetLanguageIndex(code)
    for i = 1, table.getn(LANGUAGES) do
        if LANGUAGES[i].code == code then
            return i
        end
    end
    return 1
end

local function MaskApiKey(key)
    if not key or key == "" then
        return BISTL("(not set)")
    end
    if string.len(key) <= 6 then
        return "******"
    end
    return string.sub(key, 1, 3) .. "..." .. string.sub(key, string.len(key) - 2)
end

-- ============================================================================
-- TEMP CONFIG
-- ============================================================================
BISTempConfig = {}

local function LoadTempConfig()
    BISTempConfig = {}
    if not BISDB then return end
    for k, v in pairs(BISDB) do
        if type(v) == "table" then
            BISTempConfig[k] = {}
            for k2, v2 in pairs(v) do
                BISTempConfig[k][k2] = v2
            end
        else
            BISTempConfig[k] = v
        end
    end
end

local function SaveTempConfig()
    if not BISTempConfig then return end
    for k, v in pairs(BISTempConfig) do
        if type(v) == "table" then
            if not BISDB[k] then
                BISDB[k] = {}
            end
            for k2, v2 in pairs(v) do
                BISDB[k][k2] = v2
            end
        else
            BISDB[k] = v
        end
    end
end

-- ============================================================================
-- MAIN FRAME
-- ============================================================================
local configFrame = CreateFrame("Frame", "BISConfigFrame", UIParent)
configFrame:Hide()
configFrame:SetWidth(480)
configFrame:SetHeight(530)
configFrame:SetPoint("CENTER", 0, 0)
configFrame:SetMovable(true)
configFrame:EnableMouse(true)
configFrame:SetClampedToScreen(true)
configFrame:SetFrameStrata("DIALOG")

configFrame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true,
    tileSize = 32,
    edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 }
})
configFrame:SetBackdropColor(0, 0, 0, 1)

configFrame:SetScript("OnMouseDown", function()
    if arg1 == "LeftButton" then
        this:StartMoving()
    end
end)

configFrame:SetScript("OnMouseUp", function()
    this:StopMovingOrSizing()
end)

-- List of all UI elements that use BISTL()-set text, so we can refresh them.
-- Each entry: { element = the frame/fontstring, key = the English source string }
local uiLabels = {}

local function RegisterLabel(element, key)
    if element and key then
        table.insert(uiLabels, { element = element, key = key })
    end
end

local function RefreshUILabels()
    for i = 1, table.getn(uiLabels) do
        local entry = uiLabels[i]
        if entry.element and entry.key then
            entry.element:SetText(BISTL(entry.key))
        end
    end
end

configFrame.elements = {}

local title = configFrame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
title:SetPoint("TOP", configFrame, "TOP", 0, -16)
title:SetText(BISTL("BIStranslate 1.12.1-Build1 Configuration"))
RegisterLabel(title, "BIStranslate 1.12.1-Build1 Configuration")

local closeBtn = CreateFrame("Button", nil, configFrame, "UIPanelCloseButton")
closeBtn:SetPoint("TOPRIGHT", configFrame, "TOPRIGHT", -5, -5)
closeBtn:SetScript("OnClick", function()
    configFrame:Hide()
end)

tinsert(UISpecialFrames, "BISConfigFrame")

-- ============================================================================
-- TAB SYSTEM
-- ============================================================================
local TAB_DEFS = {
    { key = "provider", labelKey = "Provider & Language" },
    { key = "channels", labelKey = "Channels" },
    { key = "languages", labelKey = "Filters" },
}

local tabButtons = {}
local tabPanels = {}
local currentTab = 1

for i = 1, table.getn(TAB_DEFS) do
    TAB_DEFS[i].label = BISTL(TAB_DEFS[i].labelKey)
end

local function SelectTab(index)
    if index < 1 or index > table.getn(TAB_DEFS) then
        return
    end
    currentTab = index
    if index == 2 and configFrame.RefreshDetectedList then
        configFrame.RefreshDetectedList()
    end
    for i = 1, table.getn(TAB_DEFS) do
        if tabPanels[i] then
            if i == index then
                tabPanels[i]:Show()
            else
                tabPanels[i]:Hide()
            end
        end
        if tabButtons[i] then
            if i == index then
                tabButtons[i]:LockHighlight()
            else
                tabButtons[i]:UnlockHighlight()
            end
        end
    end
end

local function CreateTabPanel()
    local panel = CreateFrame("Frame", nil, configFrame)
    panel:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 16, -68)
    panel:SetPoint("BOTTOMRIGHT", configFrame, "BOTTOMRIGHT", -16, 52)
    panel:Hide()
    return panel
end

for i = 1, table.getn(TAB_DEFS) do
    local btn = CreateFrame("Button", nil, configFrame, "UIPanelButtonTemplate")
    btn:SetWidth(135)
    btn:SetHeight(30)
    btn:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 20 + (i - 1) * 153, -37)
    btn:SetText(TAB_DEFS[i].label)
    RegisterLabel(btn, TAB_DEFS[i].labelKey)
    local idx = i
    btn:SetScript("OnClick", function()
        SelectTab(idx)
    end)
    tabButtons[i] = btn
    tabPanels[i] = CreateTabPanel()
end

-- ============================================================================
-- UI HELPERS
-- ============================================================================
local function CreateHeader(parent, text, xPos, yPos, labelKey)
    local header = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    header:SetPoint("TOPLEFT", parent, "TOPLEFT", xPos, yPos)
    header:SetText(text)
    header:SetTextColor(1, 0.82, 0)
    RegisterLabel(header, labelKey)
    return header
end

local function CreateCheckbox(parent, label, xPos, yPos, configKey, subKey, width, labelKey)
    local wrapper = CreateFrame("Frame", nil, parent)
    wrapper:SetPoint("TOPLEFT", parent, "TOPLEFT", xPos, yPos)
    wrapper:SetWidth(width or 145)
    wrapper:SetHeight(24)
    wrapper.configKey = configKey
    wrapper.subKey = subKey

    local cb = CreateFrame("CheckButton", nil, wrapper, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 0, 0)

    local text = wrapper:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    text:SetText(label)
    RegisterLabel(text, labelKey)

    cb:SetScript("OnClick", function()
        local par = this:GetParent()
        local key = par.configKey
        local sub = par.subKey
        local enabled = (this:GetChecked() and true) or false

        if key == "enabled" then
            -- Incoming-only toggle (split from combined incoming+outgoing)
            if BIS_SetIncomingEnabled then
                BIS_SetIncomingEnabled(enabled)
            end
            BISDB.enabled = enabled
            BISTempConfig.enabled = enabled
        elseif key == "outgoingEnabled" then
            if BIS_SetOutgoingEnabled then
                BIS_SetOutgoingEnabled(enabled)
            end
            BISDB.outgoingEnabled = enabled
            BISTempConfig.outgoingEnabled = enabled
        elseif key == "channels" and sub then
            if not BISTempConfig.channels then
                BISTempConfig.channels = {}
            end
            BISTempConfig.channels[sub] = enabled
        else
            if sub then
                if not BISTempConfig[key] then
                    BISTempConfig[key] = {}
                end
                BISTempConfig[key][sub] = enabled
                if not BISDB[key] then
                    BISDB[key] = {}
                end
                BISDB[key][sub] = enabled
            else
                BISTempConfig[key] = enabled
                BISDB[key] = enabled
            end
        end
    end)

    cb.wrapper = wrapper
    return cb
end

local function CreateLangSelector(parent, label, xPos, yPos, configKey, labelKey)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", xPos, yPos)
    frame:SetWidth(190)
    frame:SetHeight(48)

    local lbl = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    lbl:SetPoint("TOPLEFT", 0, 0)
    lbl:SetText(label)
    RegisterLabel(lbl, labelKey)

    local leftBtn = CreateFrame("Button", nil, frame)
    leftBtn:SetPoint("TOPLEFT", lbl, "BOTTOMLEFT", 0, -5)
    leftBtn:SetWidth(22)
    leftBtn:SetHeight(22)
    leftBtn:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
    leftBtn:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
    leftBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

    local display = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    display:SetPoint("LEFT", leftBtn, "RIGHT", 8, 0)
    display:SetWidth(95)
    display:SetJustifyH("CENTER")
    display:SetText(BISTL("Language"))

    local rightBtn = CreateFrame("Button", nil, frame)
    rightBtn:SetPoint("LEFT", display, "RIGHT", 8, 0)
    rightBtn:SetWidth(22)
    rightBtn:SetHeight(22)
    rightBtn:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
    rightBtn:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
    rightBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

    frame.display = display
    frame.configKey = configKey

    leftBtn:SetScript("OnClick", function()
        local par = this:GetParent()
        local code = BISTempConfig[par.configKey] or "zh"
        local idx = GetLanguageIndex(code) - 1
        if idx < 1 then idx = table.getn(LANGUAGES) end
        local newCode = LANGUAGES[idx].code
        BISTempConfig[par.configKey] = newCode
        -- Persist and refresh UI labels immediately when incoming language changes.
        if par.configKey == "incomingToLang" then
            BISDB.incomingToLang = newCode
            if RefreshUILabels then RefreshUILabels() end
        end
        par.display:SetText(GetLanguageDisplay(newCode))
    end)

    rightBtn:SetScript("OnClick", function()
        local par = this:GetParent()
        local code = BISTempConfig[par.configKey] or "zh"
        local idx = GetLanguageIndex(code) + 1
        if idx > table.getn(LANGUAGES) then idx = 1 end
        local newCode = LANGUAGES[idx].code
        BISTempConfig[par.configKey] = newCode
        -- Persist and refresh UI labels immediately when incoming language changes.
        if par.configKey == "incomingToLang" then
            BISDB.incomingToLang = newCode
            if RefreshUILabels then RefreshUILabels() end
        end
        par.display:SetText(GetLanguageDisplay(newCode))
    end)

    return frame
end

local function CreateEditRow(parent, labelText, xPos, yPos, labelWidth, editWidth, labelKey)
    local row = CreateFrame("Frame", nil, parent)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", xPos, yPos)
    row:SetWidth((labelWidth or 90) + (editWidth or 300) + 8)
    row:SetHeight(24)

    local label = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    label:SetPoint("LEFT", 0, 0)
    label:SetWidth(labelWidth or 90)
    label:SetJustifyH("LEFT")
    label:SetText(labelText)
    RegisterLabel(label, labelKey)

    local bg = CreateFrame("Frame", nil, row)
    bg:SetPoint("LEFT", label, "RIGHT", 4, 0)
    bg:SetWidth(editWidth or 300)
    bg:SetHeight(24)
    bg:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 }
    })
    bg:SetBackdropColor(0, 0, 0, 0.8)

    local edit = CreateFrame("EditBox", nil, bg)
    edit:SetPoint("TOPLEFT", 6, -5)
    edit:SetPoint("BOTTOMRIGHT", -6, 5)
    edit:SetFontObject(GameFontHighlight)
    edit:SetAutoFocus(false)
    edit:SetScript("OnEscapePressed", function() this:ClearFocus() end)
    edit:SetScript("OnEnterPressed", function() this:ClearFocus() end)

    row.label = label
    row.edit = edit
    return row
end

local function CreateSectionLabel(parent, text, xPos, yPos, labelKey)
    local lbl = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    lbl:SetPoint("TOPLEFT", parent, "TOPLEFT", xPos, yPos)
    lbl:SetText(text)
    RegisterLabel(lbl, labelKey)
    return lbl
end

-- Provider selector: "Provider:  <  OpenAI-Compatible  >"
-- Cycles through BIS_API.GetProviderList(); the visible fields below switch with it.
local function CreateProviderSelector(parent, xPos, yPos)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", xPos, yPos)
    frame:SetWidth(430)
    frame:SetHeight(26)

    local lbl = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    lbl:SetPoint("LEFT", 0, 0)
    lbl:SetWidth(80)
    lbl:SetJustifyH("LEFT")
    lbl:SetText(BISTL("Provider:"))
    RegisterLabel(lbl, "Provider:")

    local leftBtn = CreateFrame("Button", nil, frame)
    leftBtn:SetPoint("LEFT", lbl, "RIGHT", 4, 0)
    leftBtn:SetWidth(22)
    leftBtn:SetHeight(22)
    leftBtn:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
    leftBtn:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
    leftBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

    local display = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    display:SetPoint("LEFT", leftBtn, "RIGHT", 6, 0)
    display:SetWidth(170)
    display:SetJustifyH("CENTER")
    display:SetText(BIS_API.GetProviderLabel())

    local rightBtn = CreateFrame("Button", nil, frame)
    rightBtn:SetPoint("LEFT", display, "RIGHT", 6, 0)
    rightBtn:SetWidth(22)
    rightBtn:SetHeight(22)
    rightBtn:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
    rightBtn:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
    rightBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

    local function Cycle(delta)
        local list = BIS_API.GetProviderList()
        local cur = BISTempConfig.provider or BIS_API.GetProvider()
        local idx = 1
        for i = 1, table.getn(list) do
            if list[i] == cur then idx = i end
        end
        idx = idx + delta
        if idx < 1 then idx = table.getn(list) end
        if idx > table.getn(list) then idx = 1 end
        BISTempConfig.provider = list[idx]
        display:SetText(BIS_API.GetProviderLabel(list[idx]))
        if configFrame.RefreshProviderFields then
            configFrame.RefreshProviderFields()
        end
    end

    leftBtn:SetScript("OnClick", function() Cycle(-1) end)
    rightBtn:SetScript("OnClick", function() Cycle(1) end)

    frame.display = display
    return frame
end

-- ============================================================================
-- TAB 1: Provider (OpenAI-compatible or Volcengine MT)
-- ============================================================================
local p1 = tabPanels[1]

-- Provider selector: "< OpenAI-Compatible >" — cycles between the two providers.
configFrame.elements.providerSelector = CreateProviderSelector(p1, 0, -12)

configFrame.elements.providerField1 = CreateEditRow(p1, BISTL("Key:"), 0, -46, 100, 290, "Key:")
configFrame.elements.providerField2 = CreateEditRow(p1, BISTL("Endpoint:"), 0, -74, 100, 290, "Endpoint:")
configFrame.elements.providerField3 = CreateEditRow(p1, BISTL("Model:"), 0, -102, 100, 290, "Model:")
configFrame.elements.providerField4 = CreateEditRow(p1, BISTL("Code Page:"), 0, -130, 100, 290, "Code Page:")

local providerStatus = p1:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
providerStatus:SetPoint("TOPLEFT", p1, "TOPLEFT", 0, -140)
providerStatus:SetWidth(430)
providerStatus:SetJustifyH("LEFT")
providerStatus:SetText(BISTL("Provider status: unknown"))
RegisterLabel(providerStatus, "Provider status: ")
configFrame.elements.providerStatus = providerStatus

local providerNote = p1:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
providerNote:SetPoint("TOPLEFT", p1, "TOPLEFT", 0, -156)
providerNote:SetWidth(430)
providerNote:SetJustifyH("LEFT")
providerNote:SetTextColor(0.8, 0.8, 0.8)
providerNote:SetText("")
configFrame.elements.providerNote = providerNote

local applyProviderBtn = CreateFrame("Button", nil, p1, "UIPanelButtonTemplate")
applyProviderBtn:SetPoint("TOPLEFT", p1, "TOPLEFT", 0, -164)
applyProviderBtn:SetWidth(70)
applyProviderBtn:SetHeight(24)
applyProviderBtn:SetText(BISTL("Apply"))
RegisterLabel(applyProviderBtn, "Apply")

-- Separator line between provider fields and language selectors
local sep = CreateFrame("Frame", nil, p1)
sep:SetWidth(400)
sep:SetHeight(2)
sep:SetPoint("LEFT", 10, 0)
sep:SetPoint("RIGHT", -10, 0)
sep:SetPoint("TOPLEFT", p1, "TOPLEFT", 0, -192)
local sepTex = sep:CreateTexture()
sepTex:SetAllPoints(sep)
sepTex:SetTexture("Interface/Tooltips/UI-Tooltip-Border")
sepTex:SetVertexColor(0.8, 0.6, 0, 0.6)

-- Language selectors (moved into provider panel below separator)
configFrame.elements.inTo = CreateLangSelector(p1, BISTL("Show incoming in:"), 0, -204, "incomingToLang", "Show incoming in:")
configFrame.elements.outTo = CreateLangSelector(p1, BISTL("Translate outgoing to:"), 230, -204, "outgoingToLang", "Translate outgoing to:")

-- Feature toggles — two columns to keep the tab within the frame height
configFrame.elements.enableTranslation = CreateCheckbox(p1, BISTL("Enable Translation (incoming)"), 0, -256, "enabled", nil, 210, "Enable Translation (incoming)")

configFrame.elements.enableOutgoingTranslation = CreateCheckbox(p1, BISTL("Enable Translation (Outgoing)"), 230, -256, "outgoingEnabled", nil, 210, "Enable Translation (Outgoing)")

configFrame.elements.enableGlossary = CreateCheckbox(p1, BISTL("Enable Glossary (Zh/En)"), 0, -280, "glossaryEnabled", nil, 210, "Enable Glossary (Zh/En)")

configFrame.elements.splitLong = CreateCheckbox(p1, BISTL("Split Long Messages"), 230, -280, "splitLongEnabled", nil, 210, "Split Long Messages")

configFrame.elements.bilingualSplit = CreateCheckbox(p1, BISTL("Enable Bilingual Output"), 0, -304, "bilingualSplitEnabled", nil, 210, "Enable Bilingual Output")

configFrame.elements.pauseAFK = CreateCheckbox(p1, BISTL("Pause Translation While AFK"), 230, -304, "pauseWhenAFK", nil, 210, "Pause Translation While AFK")

configFrame.elements.splitByChannel = CreateCheckbox(p1, BISTL("Split Bilingual Messages"), 0, -328, "splitBilingualByChannel", nil, 220, "Split Bilingual Messages")

configFrame.elements.nameTooltips = CreateCheckbox(p1, BISTL("Player Name Tooltips"), 230, -328, "nameTooltips", nil, 210, "Player Name Tooltips")



-- ============================================================================
-- TAB 2: Channels (channel selection) — vertical checkbox layout
-- ============================================================================
local p2 = tabPanels[2]

configFrame.elements.chWhisper = CreateCheckbox(p2, BISTL("Whisper"), 0, -26, "channels", "WHISPER", 140, "Whisper")
configFrame.elements.chParty = CreateCheckbox(p2, BISTL("Party"), 0, -52, "channels", "PARTY", 140, "Party")
configFrame.elements.chSay = CreateCheckbox(p2, BISTL("Say"), 0, -78, "channels", "SAY", 140, "Say")
configFrame.elements.chGuild = CreateCheckbox(p2, BISTL("Guild"), 0, -104, "channels", "GUILD", 140, "Guild")
configFrame.elements.chRaid = CreateCheckbox(p2, BISTL("Raid"), 260, -26, "channels", "RAID", 140, "Raid")
configFrame.elements.chYell = CreateCheckbox(p2, BISTL("Yell"), 260, -52, "channels", "YELL", 140, "Yell")
configFrame.elements.chBG = CreateCheckbox(p2, BISTL("Battleground"), 260, -78, "channels", "BATTLEGROUND", 140, "Battleground")
configFrame.elements.chChannel = CreateCheckbox(p2, BISTL("Zone Channels"), 260, -104, "channels", "CHANNEL", 140, "Zone Channels")

-- ============================================================================
-- DETECTED ADDON LIST (right side of Channels tab) — WIM-style Button rows
-- Each row is a <Button> with FontString child and HighlightTexture.
-- Pattern from WIM_HistoryUsersButtonTemplate: no checkbox, just selectable text.
-- Uses UIPanelScrollFrameTemplate for automatic scrolling.
-- ============================================================================
local DETECTED_HEADER_Y = -149
local DETECTED_LIST_X = 24
local DETECTED_ROW_HEIGHT = 20
local DETECTED_MAX_VISIBLE = 7

-- Header label
local detectedHeader = p2:CreateFontString(nil, "ARTWORK", "GameFontNormal")
detectedHeader:SetPoint("TOPLEFT", p2, "TOPLEFT", DETECTED_LIST_X, DETECTED_HEADER_Y)
detectedHeader:SetWidth(400)
detectedHeader:SetText(BISTL("Detected Addon Users:"))
detectedHeader:SetTextColor(1, 0.82, 0)

RegisterLabel(detectedHeader, "Detected Addon Users:")

-- ScrollFrame using UIPanelScrollFrameTemplate — auto-scrolls its child content
local detectedScrollFrame = CreateFrame("ScrollFrame", "BIS_DetectedScrollFrame", p2, "UIPanelScrollFrameTemplate")
detectedScrollFrame:SetPoint("TOPLEFT", p2, "TOPLEFT", DETECTED_LIST_X + 5, DETECTED_HEADER_Y - 28)
detectedScrollFrame:SetPoint("BOTTOMRIGHT", p2, "BOTTOMRIGHT", -24, 50)

-- Content frame that holds all detected addon entries (scrolls inside the scroll frame)
local detectedContent = CreateFrame("Frame")
detectedScrollFrame:SetScrollChild(detectedContent)
detectedContent:SetPoint("TOPLEFT", 10, 0)
detectedContent:SetWidth(475)

-- Pre-create row buttons — WIM-style: Button container with FontString + HighlightTexture
local detectedButtons = {}
for i = 1, DETECTED_MAX_VISIBLE + 2 do
    local name = "BIS_DetectedRow" .. i

    -- Button row (same pattern as WIM_HistoryUsersButtonTemplate)
    local btn = CreateFrame("Button", name, detectedContent)
    btn:SetPoint("TOPLEFT", 0, -(i - 1) * DETECTED_ROW_HEIGHT)
    btn:SetWidth(440)
    btn:SetHeight(DETECTED_ROW_HEIGHT)

    -- FontString for the entry text (WIM pattern: offset from TOPLEFT)
    local fs = btn:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", btn, "TOPLEFT", 10, -3)
    fs:SetWidth(415)
    fs:SetJustifyH("LEFT")

    -- Store references
    detectedButtons[i] = { button = btn, fontstring = fs }

    btn:Show()
end

-- Refresh function — updates visible rows from the detected addon list
local function DetectedScrollFrame_Update()
    local list = BIS_AddonDetect_GetList and BIS_AddonDetect_GetList() or {}
    local totalItems = table.getn(list)

    -- Update each visible row
    for i = 1, DETECTED_MAX_VISIBLE do
        local btn = detectedButtons[i].button
        local fs = detectedButtons[i].fontstring
        local idx = i

        if idx <= totalItems then
            local entry = list[idx]
            local timeSec = math.floor(entry.timeAgo + 0.5)
            local timeStr
            if timeSec < 60 then
                timeStr = timeSec .. "s"
            elseif timeSec < 3600 then
                timeStr = math.floor(timeSec / 60) .. "m"
            else
                timeStr = math.floor(timeSec / 3600) .. "h"
            end
            local incomingDisp = entry.langDisplay or "?"
            local outgoingDisp = entry.outgoingLang and GetLanguageDisplay(entry.outgoingLang) or "?"
            fs:SetText(entry.name .. " v" .. entry.version .. " [in:" .. incomingDisp .. " out:" .. outgoingDisp .. "] " .. timeStr)
            btn:Show()
        else
            btn:Hide()
        end
    end

    -- Adjust content height so scrollbar reflects total items
    local contentHeight = math.max(totalItems * DETECTED_ROW_HEIGHT, DETECTED_MAX_VISIBLE * DETECTED_ROW_HEIGHT)
    detectedContent:SetHeight(contentHeight)
    detectedScrollFrame:UpdateScrollChildRect()

    -- Force ScrollFrame to re-render its child (UIPanelScrollFrameTemplate defers draw until scroll event)
    local tmp = CreateFrame("Frame")
    detectedScrollFrame:SetScrollChild(tmp)
    detectedScrollFrame:SetScrollChild(detectedContent)
end

configFrame.RefreshDetectedList = DetectedScrollFrame_Update

-- OnUpdate for periodic list refresh (every 15 seconds)
local detectedRefreshFrame = CreateFrame("Frame")
local detectedRefreshTimer = 0
detectedRefreshFrame:SetScript("OnUpdate", function()
    if not configFrame:IsVisible() or currentTab ~= 2 then
        detectedRefreshTimer = 0
        return
    end
    detectedRefreshTimer = detectedRefreshTimer + arg1
    if detectedRefreshTimer >= 1 then
        detectedRefreshTimer = 0
        DetectedScrollFrame_Update()
    end
end)

-- ============================================================================
-- TAB 3: Filters (message filters) — vertical checkbox layout
-- ============================================================================
local p3 = tabPanels[3]

configFrame.elements.chMonsterNPC = CreateCheckbox(p3, BISTL("Translate Monster/NPC Emotes"), 0, -26, "filters", "MONSTER_NPC_EMOTE", 280, "Translate Monster/NPC Emotes")
configFrame.elements.chPlayerEmote = CreateCheckbox(p3, BISTL("Translate Player Emotes"), 0, -52, "filters", "PLAYER_EMOTE", 240, "Translate Player Emotes")
configFrame.elements.chBGFilter = CreateCheckbox(p3, BISTL("Translate Battleground Messages"), 0, -78, "filters", "BATTLEGROUND_MESSAGES", 280, "Translate Battleground Messages")
configFrame.elements.chCombat = CreateCheckbox(p3, BISTL("Translate Combat Messages"), 0, -104, "filters", "COMBAT", 260, "Translate Combat Messages")
configFrame.elements.chSystemFilter = CreateCheckbox(p3, BISTL("Translate System Messages"), 0, -156, "filters", "SYSTEM", 260, "Translate System Messages")
configFrame.elements.chAddon = CreateCheckbox(p3, BISTL("Show Hidden Add-on Messages"), 0, -182, "showHiddenAddon", nil, 260, "Show Hidden Add-on Messages")
configFrame.elements.translateUnknownItemNames = CreateCheckbox(p3, BISTL("Translate Unknown Item Names"), 0, -208, "filters", "UNKNOWN_ITEM_NAMES", 280, "Translate Unknown Item Names")
configFrame.elements.translateQuestNames = CreateCheckbox(p3, BISTL("Translate Quest Names"), 0, -234, "filters", "translateQuestNames", 280, "Translate Quest Names")
configFrame.elements.translateEnchantNames = CreateCheckbox(p3, BISTL("Translate Enchantment Names"), 0, -260, "filters", "translateEnchantNames", 280, "Translate Enchantment Names")
configFrame.elements.delayTranslationStart = CreateCheckbox(p3, BISTL("Translate Messages During Login"), 0, -286, "delayTranslationStart", nil, 320, "Translate Messages During Login")

-- Always show original message checkbox
configFrame.elements.alwaysShowOriginal = CreateCheckbox(p3, BISTL("Always Show Original Message"), 0, -312, "alwaysShowOriginal", nil, 320, "Always Show Original Message")



-- ============================================================================
-- MINIMAP ICON POSITION SLIDER
-- ============================================================================
-- Minimap position slider anchored to configFrame bottom-right area
local minimapSliderFrame = CreateFrame("Frame", nil, configFrame)
minimapSliderFrame:SetWidth(290)
minimapSliderFrame:SetHeight(40)
minimapSliderFrame:SetPoint("BOTTOM", configFrame, "BOTTOM", 0, 45)

local minimapSliderLabel = minimapSliderFrame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
minimapSliderLabel:SetPoint("CENTER", minimapSliderFrame, "TOP", 0, -1)
RegisterLabel(minimapSliderLabel, "Minimap Icon Position:")

local minimapSlider = CreateFrame("Slider", "BIS_MinimapPosSlider", minimapSliderFrame, "OptionsSliderTemplate")
minimapSlider:SetWidth(260)
minimapSlider:SetHeight(17)
minimapSlider:SetPoint("CENTER", minimapSliderFrame, "TOP", 0, -25)

local sliderLow = getglobal(minimapSlider:GetName() .. "Low")
local sliderHigh = getglobal(minimapSlider:GetName() .. "High")
local sliderText = getglobal(minimapSlider:GetName() .. "Text")

-- OptionsSliderTemplate adds its own static label; clear it so only the dynamic value shows
sliderLow:SetText("0")
sliderHigh:SetText("360")
sliderText:SetText("")

minimapSlider:SetMinMaxValues(0, 360)
minimapSlider:SetValueStep(1)
minimapSlider:SetValue(((BIS_CPBPosition or 375) - 90))

minimapSlider:SetScript("OnValueChanged", function()
    local value = math.floor(arg1 + 0.5);
    BIS_CPBPosition = value + 90;
    sliderText:SetText(value .. "\194\176");
    if BIS_OptionBar_MoveButton then
        BIS_OptionBar_MoveButton();
    end
end)

-- ============================================================================
-- BOTTOM BUTTONS
-- ============================================================================
local saveBtn = CreateFrame("Button", nil, configFrame, "UIPanelButtonTemplate")
saveBtn:SetPoint("BOTTOMRIGHT", configFrame, "BOTTOMRIGHT", -20, 16)
saveBtn:SetWidth(210)
saveBtn:SetHeight(24)
saveBtn:SetText(BISTL("Save and Close"))
RegisterLabel(saveBtn, "Save and Close")
saveBtn:SetScript("OnClick", function()
    SaveTempConfig()
    if BIS_CacheClear then
        BIS_CacheClear()
        DEFAULT_CHAT_FRAME:AddMessage(BISTL("|cFFFFFF00[BIS] Settings saved. Cache cleared.|r"))
    else
        DEFAULT_CHAT_FRAME:AddMessage(BISTL("|cFF00FF00[BIS] Settings saved|r"))
    end
    RefreshUILabels()
    configFrame:Hide()
end)

-- ============================================================================
-- REFRESH
-- ============================================================================
function configFrame.RefreshProviderFields()
    local e = configFrame.elements
    local provider = BISTempConfig.provider or (BIS_API and BIS_API.GetProvider()) or "openai"

    if e.providerSelector then
        e.providerSelector.display:SetText((BIS_API and BIS_API.GetProviderLabel(provider)) or provider)
    end

    if e.providerField1 then e.providerField1:Show() end
    if e.providerField2 then e.providerField2:Show() end
    if e.providerField3 then e.providerField3:Show() end

    if provider == "volc" then
        e.providerField1.label:SetText(BISTL("AccessKey:"))
        e.providerField1.edit:SetText(BISTempConfig.volcAccessKey or "")
        e.providerField2.label:SetText(BISTL("SecretKey:"))
        e.providerField2.edit:SetText(BISTempConfig.volcSecretKey or "")
        e.providerField3.label:SetText(BISTL("Region:"))
        e.providerField3.edit:SetText(BISTempConfig.volcRegion or "cn-north-1")
        if e.providerField4 then
            e.providerField4:Show()
            e.providerField4.label:SetText(BISTL("Code Page:"))
            e.providerField4.edit:SetText(BISTempConfig.volcCodePage or "utf-8")
        end
    else
        e.providerField1.label:SetText(BISTL("Key:"))
        e.providerField1.edit:SetText(BISTempConfig.openaiApiKey or "test")
        e.providerField2.label:SetText(BISTL("Endpoint:"))
        e.providerField2.edit:SetText(BISTempConfig.openaiEndpoint or "http://127.0.0.1:11434/v1/chat/completions")
        e.providerField3.label:SetText(BISTL("Model:"))
        e.providerField3.edit:SetText(BISTempConfig.openaiModel or "translategemma")
        if e.providerField4 then e.providerField4:Hide() end
    end
end

local function RefreshProviderStatus()
    local e = configFrame.elements
    if not e.providerStatus then return end

    local status = BIS_API and BIS_API.GetProviderStatus and BIS_API.GetProviderStatus() or nil
    if status then
        local configured = status.configured and BISTL("configured") or BISTL("not configured")
        local ready = status.ready and BISTL("ready") or BISTL("not ready")
        local color = status.ready and "|cFF00FF00" or "|cFFFFFF00"
        e.providerStatus:SetText(BISTL("Provider status: ") .. color .. configured .. ", " .. ready .. "|r")
    else
        e.providerStatus:SetText(BISTL("Provider status: unknown"))
    end
end

local function ApplyProviderFields()
    local e = configFrame.elements
    local cfg = BISTempConfig

    local provider = cfg.provider or (BIS_API and BIS_API.GetProvider()) or "openai"
    cfg.provider = provider

    if provider == "volc" then
        local ak = BIS_API.trim(e.providerField1.edit:GetText())
        local sk = BIS_API.trim(e.providerField2.edit:GetText())
        local region = BIS_API.trim(e.providerField3.edit:GetText())
        local codepage = e.providerField4 and BIS_API.trim(e.providerField4.edit:GetText()) or "utf-8"
        if ak ~= "" then cfg.volcAccessKey = ak end
        if sk ~= "" then cfg.volcSecretKey = sk end
        if region ~= "" then cfg.volcRegion = region end
        if codepage ~= "" then cfg.volcCodePage = codepage end
    else
        local key = e.providerField1.edit:GetText()
        if key and key ~= "" then cfg.openaiApiKey = key end
        local ep = BIS_API.trim(e.providerField2.edit:GetText())
        if ep ~= "" then cfg.openaiEndpoint = ep end
        local model = BIS_API.trim(e.providerField3.edit:GetText())
        if model ~= "" then cfg.openaiModel = model end
    end

    SaveTempConfig()
    if BIS_ApplyProviderConfig then
        local ok, err = BIS_ApplyProviderConfig(false)
        if ok then
            DEFAULT_CHAT_FRAME:AddMessage(BISTL("|cFF00FF00[BIS] Provider settings applied|r"))
        else
            DEFAULT_CHAT_FRAME:AddMessage(BISTL("|cFFFF0000[BIS] Provider not configured: ") .. (err or "unknown") .. "|r")
        end
    end

    configFrame.RefreshProviderFields()
    RefreshProviderStatus()
end

applyProviderBtn:SetScript("OnClick", ApplyProviderFields)

-- ============================================================================
-- RESET ALL SETTINGS BUTTON (bottom-left)
-- ============================================================================
local resetBtn = CreateFrame("Button", nil, configFrame, "UIPanelButtonTemplate")
resetBtn:SetPoint("BOTTOMLEFT", configFrame, "BOTTOMLEFT", 20, 16)
resetBtn:SetWidth(210)
resetBtn:SetHeight(24)
resetBtn:SetText(BISTL("Reset All Settings"))
RegisterLabel(resetBtn, "Reset All Settings")
resetBtn:SetScript("OnClick", function()
    -- Reset temp config to defaults
    BISTempConfig = {
        enabled = true,
        provider = "openai",
        openaiEndpoint = "http://127.0.0.1:11434/v1/chat/completions",
        openaiApiKey = "test",
        openaiModel = "translategemma",
        volcAccessKey = "",
        volcSecretKey = "",
        volcRegion = "cn-north-1",
        volcCodePage = "utf-8",
        debugMode = false,
        outgoingEnabled = true,
        incomingToLang = "en",
        outgoingToLang = "zh",
        glossaryEnabled = true,
        nameTooltips = true,
        pauseWhenAFK = true,
        splitBilingualByChannel = true,
        filters = {
            MONSTER_NPC_EMOTE = false,
            PLAYER_EMOTE = true,
            BATTLEGROUND_MESSAGES = false,
            COMBAT = false,
            SYSTEM = false,
            ADDON = false,
            UNKNOWN_ITEM_NAMES = true,
            translateQuestNames = true,
            translateEnchantNames = true,
        },
        channels = {
            SAY = true, YELL = true, WHISPER = true, GUILD = true,
            PARTY = true, RAID = true, BATTLEGROUND = true, CHANNEL = true,
        },
        splitLongEnabled = true,
        bilingualSplitEnabled = true,
        delayTranslationStart = false,
        alwaysShowOriginal = true,
    }

    -- Reset minimap position
    BIS_CPBPosition = 375
    local slider = getglobal("BIS_MinimapPosSlider")
    if slider then
        slider:SetValue(0)
        slider:SetValue(285)
    end

    -- Save temp config to BISDB (copies all fields including channels)
    SaveTempConfig()

    -- Reset showHiddenAddon explicitly (not covered by filters.ADDON in BISTempConfig)
    BISDB.showHiddenAddon = false

    -- Re-install outgoing hook so it takes effect immediately
    if BIS_SetOutgoingEnabled then
        BIS_SetOutgoingEnabled(true)
    end

    -- Apply provider settings and refresh UI
    ApplyProviderFields()

    DEFAULT_CHAT_FRAME:AddMessage(BISTL("|cFFFF0000[BIS] All settings reset to defaults|r"))

    -- Save and close
    if BIS_CacheClear then
        BIS_CacheClear()
        DEFAULT_CHAT_FRAME:AddMessage(BISTL("|cFFFFFF00[BIS] Settings saved. Cache cleared.|r"))
    else
        DEFAULT_CHAT_FRAME:AddMessage(BISTL("|cFF00FF00[BIS] Settings saved|r"))
    end
    RefreshUILabels()
    configFrame:Hide()
end)

local function RefreshUI()
    local e = configFrame.elements
    local cfg = BISTempConfig

    configFrame.RefreshProviderFields()
    RefreshProviderStatus()

    -- Enable translation (incoming)
    if e.enableTranslation then
        e.enableTranslation:SetChecked(cfg.enabled and true or false)
    end

    -- Enable translation (outgoing)
    if e.enableOutgoingTranslation then
        e.enableOutgoingTranslation:SetChecked(cfg.outgoingEnabled and true or false)
    end

    -- Glossary toggle
    if e.enableGlossary then
        e.enableGlossary:SetChecked(cfg.glossaryEnabled and true or false)
    end

    -- Split long messages toggle
    if e.splitLong then
        e.splitLong:SetChecked(cfg.splitLongEnabled and true or false)
    end

    -- Bilingual split toggle
    if e.bilingualSplit then
        e.bilingualSplit:SetChecked(cfg.bilingualSplitEnabled and true or false)
    end

    -- AFK pause toggle
    if e.pauseAFK then
        e.pauseAFK:SetChecked(cfg.pauseWhenAFK ~= false)
    end

    -- Split bilingual pair by channel toggle
    if e.splitByChannel then
        e.splitByChannel:SetChecked(cfg.splitBilingualByChannel ~= false)
    end

    -- Player name tooltip toggle
    if e.nameTooltips then
        e.nameTooltips:SetChecked(cfg.nameTooltips ~= false)
    end

    -- Language selectors (bilingual: EnglishName/NativeName)
    if e.inTo and e.inTo.display then
        e.inTo.display:SetText(GetLanguageDisplay(cfg.incomingToLang or "zh"))
    end
    if e.outTo and e.outTo.display then
        e.outTo.display:SetText(GetLanguageDisplay(cfg.outgoingToLang or "en"))
    end


    -- Filters (structured table)
    local f = cfg.filters or {}
    if e.chMonsterNPC then e.chMonsterNPC:SetChecked(f.MONSTER_NPC_EMOTE and true or false) end
    if e.chPlayerEmote then e.chPlayerEmote:SetChecked(f.PLAYER_EMOTE and true or false) end
    if e.chBGFilter then e.chBGFilter:SetChecked(f.BATTLEGROUND_MESSAGES and true or false) end
    if e.chCombat then e.chCombat:SetChecked(f.COMBAT and true or false) end
    if e.chSystemFilter then e.chSystemFilter:SetChecked(f.SYSTEM and true or false) end
    if e.chAddon then e.chAddon:SetChecked(BISDB.showHiddenAddon and true or false) end
    if e.translateUnknownItemNames then e.translateUnknownItemNames:SetChecked(f.UNKNOWN_ITEM_NAMES ~= false) end
    if e.translateQuestNames then e.translateQuestNames:SetChecked(f.translateQuestNames ~= false) end
    if e.translateEnchantNames then e.translateEnchantNames:SetChecked(f.translateEnchantNames ~= false) end

    -- Delay translation start toggle
    if e.delayTranslationStart then e.delayTranslationStart:SetChecked(cfg.delayTranslationStart ~= false) end

    -- Always show original toggle
    if e.alwaysShowOriginal then e.alwaysShowOriginal:SetChecked(cfg.alwaysShowOriginal and true or false) end

    -- Channels (unified — applies to both directions)
    local ch = cfg.channels or {}
    if e.chWhisper then e.chWhisper:SetChecked(ch.WHISPER and true or false) end
    if e.chParty then e.chParty:SetChecked(ch.PARTY and true or false) end
    if e.chSay then e.chSay:SetChecked(ch.SAY and true or false) end
    if e.chGuild then e.chGuild:SetChecked(ch.GUILD and true or false) end
    if e.chRaid then e.chRaid:SetChecked(ch.RAID and true or false) end
    if e.chYell then e.chYell:SetChecked(ch.YELL and true or false) end
    if e.chBG then e.chBG:SetChecked(ch.BATTLEGROUND and true or false) end
    if e.chChannel then e.chChannel:SetChecked(ch.CHANNEL and true or false) end
end

local statusUpdateFrame = CreateFrame("Frame")
local statusUpdateElapsed = 0
statusUpdateFrame:SetScript("OnUpdate", function()
    if not configFrame:IsVisible() then return end
    statusUpdateElapsed = statusUpdateElapsed + arg1
    if statusUpdateElapsed >= 2 then
        statusUpdateElapsed = 0
        RefreshProviderStatus()
    end
end)

-- ============================================================================
-- PUBLIC API
-- ============================================================================
function BIS_ShowConfig()
    LoadTempConfig()
    RefreshUI()
    RefreshUILabels()
    SelectTab(currentTab)
    configFrame:Show()
end

function BIS_ToggleConfig()
    if configFrame:IsVisible() then
        configFrame:Hide()
    else
        BIS_ShowConfig()
    end
end
