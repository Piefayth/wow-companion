WC.Link.UNHEARD = "companion not heard from"
WC.Link.Unheard = function() return nil end
WC.Link.SetUnread = function() end
WC.Link.Settings = function() return { talk = "PADBACK", feedback = "beep", engines = { "whisper" }, mics = { "Mic" } } end
WC.Strip = { Post = function(cmd) STRIP_CMDS[#STRIP_CMDS + 1] = cmd end }
WowCompanionLinkDB = { loads = 1 }
