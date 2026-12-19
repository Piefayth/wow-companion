-- Which of Blizzard's text boxes the keyboard writes into. Our text in a box runs the
-- box's own code as ours (tainted): where that code reaches something protected, the
-- game blocks it (the friends search) or a list it rebuilds loses the controller's
-- cursor (the auction search). Nothing tells an addon what a box's code does, so the
-- boxes are those read safe in Blizzard's source for this build (every box Forever
-- loads, 2026-11-24: its text-change and Enter code reaches nothing protected), and
-- chat, measured. Every other box is refused.
--
-- Testing mode (SimpleControllerKeyboardDB.testing, set by hand for a player who
-- measures): every box but those Blizzard forbids, locks or protects, and those
-- measured unsafe, is written into, and each box written into is recorded by its path
-- with any action Blizzard blocked after (SimpleControllerKeyboardDB.seen), to move
-- boxes onto this list or the unsafe one.
local _, KB = ...

local NAMES = {}
for _, name in ipairs({
	"GMChatFrameEditBox",
	"SendMailNameEditBox", "SendMailSubjectEditBox", "SendMailBodyEditBox",
	"MountJournalSearchBox", "PetJournalSearchBox", "WardrobeCollectionFrameSearchBox",
	"MacroFrameText", "BagItemSearchBox", "BankItemSearchBox", "GuildItemSearchBox",
	"GuildBankTabInfoEditBox", "GuildRegistrarFrameEditBox", "TimeManagerAlarmMessageEditBox",
	"CalendarCreateEventInviteEdit", "CalendarMassInviteMinLevelEdit", "CalendarMassInviteMaxLevelEdit",
	"CreateChannelPopup.Name", "CreateChannelPopup.Password", "RecruitAFriendRecruitmentFrame.EditBox",
	"WardrobeCustomSetEditFrame.EditBox", "ProfessionsFrame.CraftingPage.RecipeList.SearchBox",
	"ProfessionsFrame.CraftingPage.CreateMultipleInputBox", "ColorPickerFrame.Content.HexBox",
	"ScriptErrorsFrame.ScrollFrame.Text",
	-- measured in testing mode, nothing blocked, the list still the cursor's
	"QuestScrollFrame.SearchBox", -- the map's quest log search (2026-11-24)
	"SimpleControllerBagsSearch", -- Simple Controller: Bags' search, C_Container.SetItemSearch only
	"WowCompanionRenameBox", -- WoW Companion's conversation name, sent to the companion only
	"WowCompanionFindBox", -- WoW Companion's Compendium search, read by its own index only
	"WowCompanionToolBox", -- WoW Companion's tool pages' typed rows (the Counter's search, prices, a mail's To and Subject), read by their own pages only
	"WowCompanionToolArea", -- WoW Companion's tool pages' text areas (a mail's body), read by their own pages only
}) do NAMES[name] = true end
-- measured unsafe, refused in testing mode too
local UNSAFE = {
	-- the commodity buy's quantity: the purchase then ran tainted and the house
	-- refused it, and SetPreferredGamepadInteractTarget was blocked (2026-11-25)
	["AuctionHouseFrame.CommoditiesBuyFrame.BuyDisplay.QuantityInput.InputBox"] = true,
}
function KB.Unsafe(box) return UNSAFE[KB.PathOf(box)] == true end
local PATTERNS = { "^ChatFrame%d+EditBox$", "^DeclensionFrameDeclension%dEdit$" }
-- a popup's boxes, by which popup it is
local POPUPS = {}
for _, which in ipairs({
	"ADD_IGNORE", "SET_FRIENDNOTE", "SET_BNFRIENDNOTE", "SET_RECENT_ALLY_NOTE", "SET_CUSTOM_TITLE_FRIEND_NAME",
	"JOIN_CHANNEL", "CHANNEL_INVITE", "CHANNEL_PASSWORD", "CHAT_CHANNEL_PASSWORD", "CREATE_COMBAT_FILTER",
	"COPY_COMBAT_FILTER", "RENAME_GUILD", "RENAME_PET", "GOSSIP_ENTER_CODE", "TRANSMOG_CUSTOM_SET_NAME",
	"GENERIC_INPUT_BOX", "DELETE_GOOD_ITEM", "DELETE_GOOD_QUEST_ITEM", "UNLEARN_SKILL",
	"CONFIRM_RAF_REMOVE_RECRUIT", "CONFIRM_PLAYER_CHOICE_WITH_CONFIRMATION_STRING",
	"CONFIRM_AZERITE_EMPOWERED_RESPEC_EXPENSIVE", "GUILDBANK_WITHDRAW", "GUILDBANK_DEPOSIT",
	"BANK_MONEY_WITHDRAW", "BANK_MONEY_DEPOSIT",
}) do POPUPS[which] = true end

-- a frame's path: its name, or its nearest named ancestor's and the keys down to it
function KB.PathOf(frame)
	if frame.IsForbidden and frame:IsForbidden() then return "forbidden" end
	local name = frame:GetName()
	if name then return name end
	local parent = frame:GetParent()
	local key = frame.GetParentKey and frame:GetParentKey() or "?"
	return (parent and KB.PathOf(parent) or "?") .. "." .. key
end

-- the popup a box is in, which one (read only)
local function popupOf(box)
	if box.IsForbidden and box:IsForbidden() then return nil end
	local frame = box:GetParent()
	while frame do
		if frame.IsForbidden and frame:IsForbidden() then return nil end
		local name = frame:GetName()
		if name and name:find("^StaticPopup%d+$") then return frame.which end
		frame = frame:GetParent()
	end
end

function KB.Safe(box)
	local path = KB.PathOf(box)
	if NAMES[path] then return true end
	for _, pattern in ipairs(PATTERNS) do
		if path:find(pattern) then return true end
	end
	return POPUPS[popupOf(box) or ""] == true
end

-- what testing mode measures
function KB.Testing() return SimpleControllerKeyboardDB and SimpleControllerKeyboardDB.testing end
function KB.Wrote(box)
	if not KB.Testing() then return end
	local seen = SimpleControllerKeyboardDB.seen or {}
	SimpleControllerKeyboardDB.seen = seen
	local path = KB.PathOf(box)
	seen[path] = seen[path] or { wrote = 0, blocked = {} }
	seen[path].wrote = seen[path].wrote + 1
end
function KB.Blocked(box, action)
	if not (KB.Testing() and box) then return end
	local entry = SimpleControllerKeyboardDB.seen and SimpleControllerKeyboardDB.seen[KB.PathOf(box)]
	if entry then entry.blocked[#entry.blocked + 1] = tostring(action) end
end
