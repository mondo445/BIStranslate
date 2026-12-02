-- BIS_Minimap.lua
-- Minimap button for BIStranslate
-- Left-click toggles config panel, right-click locks/unlocks frames, drag to reposition

BIS_MF_ShowFrames = nil;

function BIS_OptionButton_OnClick(button)
    if ( button == "RightButton" ) then
        if ( BIS_MF_ShowFrames ) then
            BIS_MF_ShowFrames = nil;
        else
            BIS_MF_ShowFrames = 1;
        end
    else
        if BIS_ToggleConfig then
            BIS_ToggleConfig();
        end
    end
end

function BIS_OptionBar_MoveButton()
    local pos = BIS_CPBPosition or 285;
    BIS_OptionButton:SetPoint("TOPLEFT", "Minimap", "TOPLEFT", 52 - (80 * cos(pos)), (80 * sin(pos)) - 52);
end

function BIS_Minimap_SavePosition()
    if not BISDB then return end
    BISDB.minimapPos = BIS_CPBPosition or 375;
end

-- Initialize position from SavedVariable or BISDB on first load
local initFrame = CreateFrame("Frame");
initFrame:RegisterEvent("VARIABLES_LOADED");
initFrame:SetScript("OnEvent", function()
    initFrame:UnregisterAllEvents();
    if ( BIS_CPBPosition == nil ) then
        if ( BISDB and BISDB.minimapPos ) then
            BIS_CPBPosition = BISDB.minimapPos;
        else
            BIS_CPBPosition = 375;
        end
    end
    BIS_OptionBar_MoveButton();
end);

BIS_oldToggleMinimap = ToggleMinimap;
function BIS_newToggleMinimap()
    BIS_oldToggleMinimap();
    if ( Minimap:IsVisible() ) then
        local pos = BIS_CPBPosition or 375;
        BIS_OptionButton:SetPoint("TOPLEFT", "Minimap", "TOPLEFT", 52 - (80 * cos(pos)), (80 * sin(pos)) - 52);
    else
        BIS_OptionButton:SetPoint("TOPLEFT", "Minimap", "TOPLEFT", 130, -31);
    end
end
ToggleMinimap = BIS_newToggleMinimap;
