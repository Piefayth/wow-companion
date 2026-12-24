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
