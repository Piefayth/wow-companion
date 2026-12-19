function GetProfessionInfo() error("unavailable") end
mining = { name = "Mining", skillLineID = 186, rank = 42, maxRank = 75 }
C_SkillInfo = {
    GetNumSkillLines = function() return 1 end,
    GetSkillLineInfo = function() return mining end,
}
