-- What the mail holds of an item for the player: the letters read, a COD's never, and what was bought
-- until its own letter is seen, whatever inbox the client shows meanwhile.
local MAIL = Enum.PlayerInteractionType.MailInfo
local realItem, realCount = GetInboxItem, GetInboxNumItems
local function waiting(id, want, why)
	local n = WC.Mail.Waiting(id)
	assert(n == want, ("%s: %d waiting, wanted %d"):format(why, n, want))
end
local function won(n, days, units)
	return { sender = "Horde Auction House", system = true, subject = ("Auction won: Tangy (%d)"):format(n), money = 0,
		days = days, items = { { id = 7, n = units or n } } }
end
local function letter(cod, n) return { sender = "A", subject = "Yours", money = 0, cod = cod, items = { { id = 7, n = n } } } end
local function open() FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL) end
local function update(inbox) INBOX = inbox or INBOX FIRE("MAIL_INBOX_UPDATE") end
local function shut() FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL) end
local function bought(n) BUS.AH_BOUGHT(7, n) end
local function empty() open() update({}) shut() waiting(7, 0, "emptied") end

-- letters of anyone's, never a COD's, and none opened to count it
INBOX = { letter(0, 20), letter(100, 9) }
open() update()
waiting(7, 20, "letters")
assert(not INBOX[1].read, "counting the mail opened a letter")
shut()

-- a mailbox opened on the inbox held from before the purchase, then the letter comes, all in one second
bought(4)
waiting(7, 24, "bought")
open()
waiting(7, 24, "stale inbox")
update({ won(4, 30), INBOX[1], INBOX[2] })
waiting(7, 24, "its letter seen")
update()
waiting(7, 24, "read again")
shut()
empty()

-- another player's letter of the same item is no purchase's
bought(4)
open() update({ letter(0, 6) })
waiting(7, 10, "a gift")
update({ won(4, 30), letter(0, 6) })
shut()
empty()

-- one purchase in two letters, taken a stack at a time
bought(30)
open() update({ won(30, 30, 20) })
waiting(7, 30, "the first of two")
update({ won(30, 30, 10), won(30, 30, 20) })
waiting(7, 30, "both")
INBOX[2].items[1].n = 5
update()
waiting(7, 15, "part taken")
-- taken, and the same bought again: its letter is a new one
bought(20)
update({ won(20, 29.9) })
waiting(7, 20, "taken and another come")
bought(20)
waiting(7, 40, "the same again")
update({ won(20, 29.95) })
waiting(7, 20, "a newer letter in place of the old")
shut()
empty()

-- a full mailbox shows its newest letters alone: a purchase among the others still waits
bought(4)
GetInboxNumItems = function() return #INBOX, #INBOX + HIDDEN end
HIDDEN = 1
open() update({ letter(0, 1) })
waiting(7, 5, "its letter not shown")
HIDDEN = 0
update({ letter(0, 1), won(4, 28) })
waiting(7, 5, "shown")
HIDDEN = 2
update({ letter(0, 1), letter(0, 1) })
waiting(7, 6, "pushed out by newer mail")
HIDDEN = 0
update({ won(4, 27) })
waiting(7, 4, "shown again")
shut()
HIDDEN, GetInboxNumItems = nil, realCount
empty()

-- attachments the game has not given are no reading; an item with no name yet still counts
bought(4)
GetInboxItem = function() end
open() update({ won(4, 30) })
waiting(7, 4, "attachments not given")
GetInboxItem = function(...) return nil, select(2, realItem(...)) end
update()
waiting(7, 4, "no name yet")
GetInboxItem = realItem
shut()
empty()

-- A letter emptied unseen is in no later reading. The server's inbox, asked for since the purchase, whole
-- and with no new mail pending, ends the wait by lacking it.
local pending, allowed = false, C_Mail.CanCheckInbox
HasNewMail = function() return pending end
local function visit() open() MailFrame:RefreshInbox() end
bought(4)
visit()
waiting(7, 4, "asked, not answered")
update({ letter(0, 6) })
waiting(7, 6, "emptied unseen")
shut()
empty()

-- the last letter of the mailbox
bought(4)
visit() update({})
waiting(7, 0, "an empty mailbox")
shut()

-- the inbox held from before the purchase: neither an update of it nor the last visit's answer is one
INBOX = { letter(0, 1) }
visit() update()
shut()
bought(4)
C_Mail.CanCheckInbox = function() return false, 15 end
visit()
waiting(7, 5, "stale inbox, the check not allowed yet")
update()
waiting(7, 5, "stale inbox updated")
C_Mail.CanCheckInbox = allowed
MailFrame:RefreshInbox()
waiting(7, 5, "the check sent")
update({ won(4, 30), letter(0, 1) })
waiting(7, 5, "its letter come")
shut()
empty()

-- an ask still out at the purchase is answered with an inbox from before it
visit()
bought(4)
MailFrame:RefreshInbox()
update({ letter(0, 1) })
waiting(7, 5, "asked before the purchase")
MailFrame:RefreshInbox()
update()
waiting(7, 1, "asked again")
shut()
empty()

-- new mail pending may be the letter on its way; the mark gone out, the letter is taken for emptied
bought(4)
pending = true
visit() update({ letter(0, 1) })
waiting(7, 5, "new mail pending")
pending = false
FIRE("UPDATE_PENDING_MAIL")
waiting(7, 1, "none pending")
shut()
empty()

-- part of a full mailbox, fresh as it is, may hide the letter; the whole of it may not
bought(4)
GetInboxNumItems = function() return #INBOX, #INBOX + HIDDEN end
HIDDEN = 1
visit() update({ letter(0, 1) })
waiting(7, 5, "fresh, its letter not shown")
HIDDEN = 0
update()
waiting(7, 1, "all shown")
-- its letter read, pushed out by newer mail, and emptied before it is shown again
bought(4)
update({ won(4, 30) })
HIDDEN = 1
update({ letter(0, 1) })
waiting(7, 5, "pushed out")
HIDDEN = 0
MailFrame:RefreshInbox()
update()
waiting(7, 1, "emptied while pushed out")
shut()
HIDDEN, GetInboxNumItems, HasNewMail = nil, realCount, nil
empty()
