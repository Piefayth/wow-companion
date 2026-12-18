PACK_MAP={nx=250,ny=250,exposure="",protocol="none"}
function ENTRY(pins,i,j)
    local payload=C_EncodingUtil.CompressString(j..":"..i.."=1",Enum.CompressionMethod.Zlib)
    return table.concat({"1,1,0,calm,"..(pins=="" and 0 or 1)..",0",pins,"","",C_EncodingUtil.EncodeBase64(payload),""},"\t")
end
