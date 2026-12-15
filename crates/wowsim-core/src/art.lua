local icons={PAD1="ButtonCrox",PAD2="ButtonCircle",PAD3="ButtonSquare",PAD4="ButtonTriangle",
    PADLSHOULDER="TriggerL1",PADRSHOULDER="TriggerR1",PADLTRIGGER="TriggerL2",PADRTRIGGER="TriggerR2",
    DIRPADHORIZONTAL="DPadLeftRight",DIRPADVERTICAL="DPadUpDown"}
InputIconTextureSetUtility={}
function InputIconTextureSetUtility.GetNormalActiveInputIconButtonTexture(key)
    local name=icons[key]
    if name then return "Gamepad-PS-"..name.."-Normal" end
end

local art=...
function C_Map.GetMapArtID(id) local a=art[tostring(id)] return a and a.art_id end
function C_Map.GetMapArtLayers(id) local a=art[tostring(id)] return a and a.layers end
function C_Map.GetMapArtLayerTextures(id,n) local a=art[tostring(id)] return a and a.tiles[tostring(n)] or {} end
