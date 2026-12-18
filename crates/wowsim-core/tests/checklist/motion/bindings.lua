ROWS = {} WC.SettingsPage.Add = function(r) ROWS[#ROWS + 1] = r end
COMMANDS, DONES = {}, {} WC.Strip = { Post = function(c, done) COMMANDS[#COMMANDS + 1] = c DONES[#DONES + 1] = done or false end }
WowCompanionLinkDB = {loads = 5}
do local _up = false
WC.Link = { Settings = function() return {} end, Binding = function(n) return n end, Mic = function() return true end,
Loads = function() return WowCompanionLinkDB.loads end, UNHEARD = 'companion not heard from',
Unheard = function() return not _up and WC.Link.UNHEARD or nil end,
TalkKey = function() end, Heartbeat = function(h) _up = h and true or false end } end
WC.Pad = { State = function() return PAD end, Chord = function() return {} end }
