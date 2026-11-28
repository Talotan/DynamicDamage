std = "lua51"
max_line_length = 120
unused_args = false -- WoW callback signatures carry arguments we do not always use
exclude_files = { "dev/", "tests/", "tools/", ".venv/" }

globals = {
    "DynamicDamageDB",
    "SLASH_DYNAMICDAMAGE1",
    "SLASH_DYNAMICDAMAGE2",
    "SlashCmdList.DYNAMICDAMAGE",
    "DynamicDamage_OnAddonCompartmentClick",
}

read_globals = {
    "bit", "C_Timer", "CreateFrame", "GameTooltip", "GetCursorPosition", "GetMouseFoci", "GetTime",
    "IsMouseButtonDown", "issecretvalue", "MinimalSliderWithSteppersMixin", "Minimap", "PlayerFrame",
    "PlayerFrame_GetHealthBar", "PlayerFrame_GetHealthBarContainer", "PlayerFrame_GetManaBar", "PlayerFrameHealthBar",
    "C_Texture", "PlaySound",
    "SlashCmdList", "SOUNDKIT", "tinsert",
    "UIParent", "UISpecialFrames", "UnitHealthMax", "wipe", "WorldFrame",
    "ButtonFrameTemplate_HidePortrait", "ButtonFrameTemplate_HideButtonBar",
    "hooksecurefunc", "LibStub", "BreakUpLargeNumbers", "Settings", "SettingsPanel", "InCombatLockdown",
}
