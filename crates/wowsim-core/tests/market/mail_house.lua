local take=TAKE
want("MailFrame (loaded with the game) unseen at our load, before it is ever shown", take(), "unseen MailFrame")
MAILBOX(true)
want("the mailbox opens", take(), "unseen Pointer | hook OnHide | attr xoffset -416 | attr width 1 | AtLeast 384 512 | Home | tab Counter | ShowPanel | unseen MailFrame | OutOfCycle MailFrame | given back Pointer")
WINDOW:Hide()
want("ours closing closes the mailbox, once", take(), "window:Hide | CloseMail")
MAILBOX(false)
want("the mailbox's answer: given back, theirs unseen for the next opening", take(), "attr xoffset nil | attr width nil | AtLeast nil | HidePanel | unseen MailFrame")
MailFrame.shown = true EVENTS(nil, 'PLAYER_INTERACTION_MANAGER_FRAME_SHOW', 8) EVENTS(nil, 'PLAYER_INTERACTION_MANAGER_FRAME_HIDE', 8) MailFrame.shown = false
want("another interaction does nothing", take(), "")
