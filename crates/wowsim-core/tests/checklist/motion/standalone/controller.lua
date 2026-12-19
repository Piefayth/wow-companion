InputDeviceIconSetManager = {
    RegisterActiveInputDeviceIconSetUpdatedCallback = function() end,
    GetActiveInputDeviceIconSet = function() return "Generic" end,
}
local keys = {"PAD1", "PAD2", "PAD3", "PAD4", "PADLSHOULDER", "PADRSHOULDER",
    "PADLTRIGGER", "PADRTRIGGER", "PADBACK", "PADFORWARD", "PADLSTICK", "PADRSTICK",
    "PADDUP", "PADDDOWN", "PADDLEFT", "PADDRIGHT", "PADSOCIAL", "PADSYSTEM"}
function C_GamePad.ButtonBindingToIndex(key) return tIndexOf(keys, key) end
function C_GamePad.ButtonIndexToBinding(index) return keys[index] end

Settings.VarType.String, Settings.VarType.Number = "string", "number"
local category = Settings.RegisterVerticalLayoutCategory
function Settings.RegisterVerticalLayoutCategory(name)
    return category(name), {AddInitializer = table.insert}
end
function CreateSettingsListSectionHeaderInitializer(text) return {text=text} end
function Settings.RegisterProxySetting(_, id, kind, label, default, get, set)
    return {id=id, kind=kind, label=label, default=default, get=get, set=set}
end
Settings.CreateDropdown = Settings.CreateCheckbox
