local frame = EVENTS()
local out = { heard = frame ~= nil }
if not frame then return out end
local MAIL, OTHER = Enum.PlayerInteractionType.MailInfo, Enum.PlayerInteractionType.Auctioneer
local open = WC.Mail.Open
out.start = open()
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
out.shown = open()
assert(WowCompanionMarketDB.mailAt == nil and WC.Mail.OpenedAt == nil, "opening the mailbox still publishes its timestamp")
-- The Counter screenshot repro: attachments are not letters; header reads leave both unopened.
INBOX = { { sender = "A", subject = "One", money = 0, items = { { id = 1, n = 2 } } }, { sender = "B", subject = "Two", money = 0 } }
FIRE("MAIL_INBOX_UPDATE")
local letters, more = WC.Mail.Letters()
assert(#letters == 2 and letters[2].subject == "Two" and not letters[1].read and not INBOX[1].read and more == 0)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
local kept, _, at = WC.Mail.Letters()
assert(#kept == 2 and kept[1].sender == "A" and at)
local function arrived(n)
	local revision = WC.Mail.Revision()
	HasNewMail = function() return true end
	FIRE("UPDATE_PENDING_MAIL")
	local saved, _, _, status = WC.Mail.Letters()
	assert(#saved == n and status == "new" and WC.Mail.Revision() > revision and SENT[#SENT]=="MAIL_CHANGED")
	HasNewMail = nil
end
arrived(2)
INBOX = {}
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
assert(WC.Mail.Letters() == nil and select(2,WC.Mail.CanCollect()) == "Loading mail")
assert(#WowCompanionMarketDB.mailSeen["Tester Realm"].letters == 2) -- cold zero did not replace the last read
FIRE("MAIL_INBOX_UPDATE")
assert(#WC.Mail.Letters() == 0)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
arrived(0)
FIRE("MAIL_INBOX_UPDATE") -- may precede the interaction's show
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
assert(#WC.Mail.Letters() == 0)

local seen = (WowCompanionMarketDB.mailSeen or {})["Tester Realm"]
out.readAtShow = seen ~= nil and seen.at ~= nil
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
out.hidden = open()
out.knownAfter = select(3, WC.Mail.Letters()) ~= nil
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", OTHER)
out.otherShown = open()
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", OTHER)
out.otherHidden = open()
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
out.shut = open()
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
FIRE("MAIL_CLOSED")
out.closed = open()
FIRE("MAIL_SHOW")
out.oldShow = open()
FIRE("AUCTION_HOUSE_SHOW")
out.atHouse = open()
return out
