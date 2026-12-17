-- Profession windows: a "recipes" record when one opens on the character's own
-- profession, and again whenever what it says changes in the session (a recipe learned, a
-- rank gained, a cooldown begun or over): the profession's skill line, the character's
-- rank in it, and per recipe known its spell and, while it cools, when it is ready, in the
-- server's time, as Blizzard's own window reads it (C_TradeSkillUI.GetRecipeCooldown; a
-- recipe with a charge left is ready). The session header's `character` says whose. The
-- list is the window's (GetFilteredRecipeIDs, Blizzard's list): `filtered` says one of its
-- filters was on, and such a list proves no absence. Another player's linked profession,
-- a guild's and an NPC's crafting are not the character's and are left out.
--
-- Crafts (M33): a "craft" line at each successful cast of a learned recipe of a known profession
-- (C_TradeSkillUI.GetRecipeInfo): the recipe, its colour to the character then
-- (relativeDifficulty: 0 optimal, 1 medium, 2 easy, 3 trivial) and the profession's rank
-- before it (the rank after it is Skills.lua's skill line), and where the player stood (schema 17:
-- a recipe that needs a forge, an anvil or a fire, which the client's tables say, bounds where
-- one stands; they open no window, so nothing else records them); and a "made" line
-- for each item the game says a craft made (TRADE_SKILL_ITEM_CRAFTED_RESULT: the item and how
-- many). A reader pairs each craft with the made lines and skill line after it; the odds of a
-- skill-up by colour come from those.
--
-- Learned (schema 33): a "learned" line when the game says the character learned a recipe (its spell).
local H = Harvest
-- whether any of the window's filters is on; nil when the game does not say
local function filtered()
	local T = C_TradeSkillUI
	local on, unknown = false, false
	local function check(v, means)
		v = H.Read("recipes.filter", v)
		if v == nil then unknown = true elseif v == means then on = true end
	end
	check(T.GetOnlyShowMakeableRecipes(), true)
	check(T.GetOnlyShowSkillUpRecipes(), true)
	check(T.GetOnlyShowFirstCraftRecipes(), true)
	check(T.AreAnyInventorySlotsFiltered(), true)
	check(T.AnyRecipeCategoriesFiltered(), true)
	check(T.GetShowLearned(), false)
	-- the search box's words: never kept, only whether there are any
	local text = H.Read("recipes.filter", T.GetRecipeItemNameFilter())
	if text == nil then unknown = true elseif text ~= "" then on = true end
	local sources = H.Read("recipes.filter", C_PetJournal.GetNumPetSources())
	if sources == nil then unknown = true end
	for i = 1, sources or 0 do
		local source = H.Read("recipes.filter", T.IsAnyRecipeFromSource(i))
		if source == nil then unknown = true elseif source then check(T.IsRecipeSourceTypeFiltered(i), true) end
	end
	if on then return true end
	if unknown then return nil end
	return false
end

-- when a recipe can next be made, nil when now (or the game does not say)
local function ready(recipe, now)
	local cooldown, _, charges, most = C_TradeSkillUI.GetRecipeCooldown(recipe)
	cooldown = H.Read("recipes.cooldown", cooldown)
	charges, most = H.Read("recipes.charges", charges), H.Read("recipes.charges", most)
	if not cooldown or (most and most > 0 and charges and charges > 0) then return nil end
	return now + math.floor(cooldown + 0.5)
end

local function read()
	local T = C_TradeSkillUI
	if not H.Read("recipes.ready", T.IsTradeSkillReady()) then return end
	if H.Read("recipes.other", T.IsTradeSkillLinked()) ~= false or H.Read("recipes.other", T.IsTradeSkillGuild()) ~= false
		or H.Read("recipes.other", T.IsNPCCrafting()) ~= false then return end
	local base = T.GetBaseProfessionInfo()
	local line = base and H.Read("recipes.line", base.professionID)
	if not line or line == 0 then return end
	local rank
	H.Professions(function(l, r) if l == line then rank = r end end)
	local recipes, filter = H.Read("recipes.ids", T.GetFilteredRecipeIDs()), filtered()
	if not recipes or filter == nil or not rank then return end
	local now, rows = GetServerTime(), {}
	for _, recipe in ipairs(recipes) do
		recipe = H.Read("recipes.id", recipe)
		local info = recipe and T.GetRecipeInfo(recipe)
		local learned = info and H.Read("recipes.learned", info.learned)
		if learned == nil then return end
		if learned then rows[#rows + 1] = { spell = recipe, ready = ready(recipe, now) } end
	end
	local rec = { kind = "recipes", line = line, rank = rank, filtered = filter, rows = rows }
	if H.Changed("recipes:" .. line, rec) then H.Write(rec) end
end

local function crafted(_, _, spell)
	spell = H.Read("craft.spell", spell)
	local info = spell and C_TradeSkillUI.GetRecipeInfo(spell)
	if not info or H.Read("craft.learned", info.learned) ~= true or H.Read("craft.recipe", info.recipeID) ~= spell then return end
	local line = H.Read("craft.line", C_TradeSkillUI.GetTradeSkillLineForRecipe(spell))
	if not line or line <= 0 then return end
	local rank
	H.Professions(function(l, r) if l == line then rank = r end end)
	if not rank or rank <= 0 then return end
	local map, x, y = H.Place()
	H.Write({ kind = "craft", spell = spell, color = H.Read("craft.color", info.relativeDifficulty), line = line, rank = rank,
		map = map, x = x, y = y })
end

-- a recipe the character learned, as the game says it (NEW_RECIPE_LEARNED: from a trainer or a
-- pattern), so what it knows is a record from the moment it knows it, window opened or not
local function learned(recipe)
	recipe = H.Read("learned.spell", recipe)
	if recipe and recipe > 0 then H.Write({ kind = "learned", spell = recipe }) end
end

local function made(data)
	if not data then return end
	local item, n = H.Read("made.item", data.itemID), H.Read("made.quantity", data.quantity)
	if item and item ~= 0 then H.Write({ kind = "made", item = item, quantity = n }) end
end

H.Events("Recipes", {
	UNIT_SPELLCAST_SUCCEEDED = crafted,
	TRADE_SKILL_ITEM_CRAFTED_RESULT = made,
	NEW_RECIPE_LEARNED = learned,
	TRADE_SKILL_SHOW = read,
	TRADE_SKILL_LIST_UPDATE = read,
	TRADE_SKILL_DATA_SOURCE_CHANGED = read,
}, { UNIT_SPELLCAST_SUCCEEDED = "player" })
