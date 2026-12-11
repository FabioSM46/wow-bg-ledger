-- luacheck configuration for BG Ledger (WoW Forever, Lua 5.1).
-- Every global the addon writes or reads is declared here: anything else is a lint error.
std = "lua51"
max_line_length = 120
codes = true

exclude_files = {
  "Libs/",
  ".luarocks/",
  "lua_modules/",
}

-- Written by the addon: SavedVariables and slash command names. The minimap button's frame
-- name, BGLedgerMinimapButton (D13), is a global too, but CreateFrame sets it and no Lua code
-- reads or writes it, so luacheck never sees it.
globals = {
  "BGLedgerDB",
  "SLASH_BGLEDGER1",
  "SlashCmdList",
}

-- WoW API read by the addon. Add an entry when the code starts using a new one,
-- after checking it exists on WoW Forever (interface 16001).
read_globals = {
  "C_Container",
  "C_CurrencyInfo",
  "C_Item",
  "C_MajorFactions",
  "C_PvP",
  "C_Reputation",
  "C_Timer",
  "CreateFrame",
  "DEFAULT_CHAT_FRAME",
  "GameTooltip",
  "GetBattlefieldInstanceRunTime",
  "GetContainerItemLink",
  "GetContainerNumSlots",
  "GetCursorPosition",
  "GetFactionInfo",
  "GetFactionInfoByID",
  "GetItemCount",
  "GetItemInfo",
  "GetBattlefieldScore",
  "GetBattlefieldStatus",
  "GetBattlefieldWinner",
  "GetHonorCurrency",
  "GetInstanceInfo",
  "GetMaxBattlefieldID",
  "GetMinimapShape",
  "GetNormalizedRealmName",
  "GetNumFactions",
  "GetNumBattlefieldScores",
  "GetPVPLifetimeStats",
  "GetPVPSessionStats",
  "GetRealmName",
  "GetTime",
  "geterrorhandler",
  "IsInInstance",
  "issecretvalue",
  "Minimap",
  "RequestBattlefieldScoreData",
  "UnitFactionGroup",
  "UIParent",
  "UnitFullName",
  "UnitGUID",
  "UnitName",
  "time",
  "date",
}

-- The specs run under busted, which provides its own globals.
files["spec/"] = {
  std = "+busted",
}
