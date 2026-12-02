# WowCompanion_Alts (this player's own addon, installed by hand)

Every character's bags, bank, mail and gold, account wide.

**Counting: `WC.Alts.Count(itemID)`** (WowCompanion_Alts, account wide) gives the total
and rows {name, bags, bank, mail, total, faction, me}: each character's bags (every
change), bank (while open), inbox (while the mailbox is open; mail one sends another through Blizzard's window counts on the receiver from the send
until their inbox shows it, once) and gold, as last seen on that character: one never
logged in since is unknown, never empty. `WC.Alts.List()` gives each character's gold
and when its bank and mail were seen; `WowCompanion_AltsText(itemID)` (nil: every
character) is the text to read through the strip. Never `C_Item.GetItemCount` alone,
which misses the mail: name what must come out of the bank, the mailbox or an alt
(2026-11-19; mail missed, 2026-11-28). **With the game out of reach** (the strip says
the companion or the game is not running), the same counts as of the last reload are
`WowCompanionAltsDB` in `WowCompanion_Alts.lua` in the saved variables folder ("Where
things are"): read them there, never answer with this character's bags alone
(2026-11-29). Item tooltips list the holders.

**Mailing items to an alt**: a press, `/run WCMailSend("First Last", {[itemID]=keep, ...})`
(MailSend.lua, at an open mailbox; the full name, Forever refuses a first name): each
press sends one mail of up to 12 whole stacks of those items, leaving at least `keep` of
each in the bags, counted on its way; `times` the mails it takes (stacks / 12, rounded
up). tools/plan.py counts across characters and makes each move a step: this
character's bags, then a step taking from its bank and its mailbox, then a mail step per
same-faction alt, then buys (2026-11-29).
