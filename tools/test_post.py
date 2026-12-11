"""Tests for the one post path (addon/WowCompanion_Market/PostModel.lua) against a
scripted fake C_AuctionHouse.

    python tools/guard.py tools/test_post.py [runs] [seed]      (needs `pip install lupa`)

Runs under LuaJIT, the game's Lua 5.1. Scenarios first (a silent server, a warning, a
multisell, the throttle not ready, the house closing, a press's failure told to whoever pressed
it), then random schedules: presses of
the same post and of others, and every event the house and the throttle can send, in any
order, any number of times. After each step these must hold:
  1. a post is sent once: no PostItem/PostCommodity while one is outstanding
  2. a confirm only answers a warning, for the press of that same post, once
  3. nothing is sent with the house closed, the throttle not ready, the commodity status
     unknown, more units than the game says can be posted, or no fresh look
  4. each post's recorded steps are forward only (sent, warned, confirmed, multisell,
     then one end), and nothing of it is recorded after its end but a late auction
  5. the house closing ends the outstanding post
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "PostModel.lua"), encoding="utf-8").read()

FAKE = r"""
local calls, record, said, sent = {}, {}, {}, {}
local house, ready, status, available, money, fresh = true, true, 2, 300, 1e9, true
local busy, looking = false, false
local STATUS = { Unknown = 0, Item = 1, Commodity = 2 }
local ah = {}
local function log(name, ...) calls[#calls + 1] = { name = name, args = { ... } } end
local needs = false
function ah.IsSellItemValid() return true end
function ah.GetItemCommodityStatus() return status end
function ah.GetItemKeyFromItem() return {} end
function ah.GetItemKeyInfo() log("GetItemKeyInfo") end
function ah.GetAvailablePostCount() return available end
function ah.SupportsCopperValues() return true end
function ah.CalculateCommodityDeposit(id, length, units) return 3 * units * length end
function ah.CalculateItemDeposit(loc, length, units) return 5 * units * length end
function ah.IsThrottledMessageSystemReady() return ready end
function ah.PostCommodity(...) log("PostCommodity", ...) return needs end
function ah.PostItem(...) log("PostItem", ...) return needs end
function ah.ConfirmPostCommodity(...) log("ConfirmPostCommodity", ...) end
function ah.ConfirmPostItem(...) log("ConfirmPostItem", ...) end
local now = 1000
local by
PLAYERS = true
local m = WC.PostModel.New({
	players = function() return PLAYERS end,
	by = function() local b = by by = nil return b end,
	ah = ah, status = STATUS,
	open = function() return house end,
	busy = function() return busy end,
	looking = function() return looking end,
	find = function(item) if item == 2672 or item == "[Wing]" then return { slot = 1 }, { itemID = 2672, hyperlink = "|cff[Wing]|r" } end end,
	gold = function() return money end,
	coins = function(c) return c .. "c" end,
	now = function() return now end,
	note = function(ev, t) t.ev = ev t.at = now record[#record + 1] = t return t end,
	serial = function() return #record + 1 end,
	-- the item's own look, by its place in the bags (Sell reads the same): where it was asked for kept
	fresh = function(id, loc)
		FRESH_AT = loc
		if fresh then return { at = now, rows = { { each = 69, units = 40 }, { each = 80, units = 5, mine = true } } } end
	end,
	look = function(id, fn, loc) LOOK_AT = loc log("look", id) end,
	say = function(text) said[#said + 1] = text end,
	send = function(msg, ...) sent[#sent + 1] = { msg, ... } end,
	owned = function() log("owned") end,
	lengths = function() return { "2 h", "8 h", "24 h" } end,
	warning = function() return "Maintenance soon." end,
	error = function() return "Posting failed." end,
})
local S = {}
function S.set(k, v)
	if k == "house" then house = v elseif k == "ready" then ready = v elseif k == "status" then status = v
	elseif k == "available" then available = v elseif k == "money" then money = v elseif k == "fresh" then fresh = v
	elseif k == "needs" then needs = v elseif k == "by" then by = v
	elseif k == "busy" then busy = v elseif k == "looking" then looking = v end
end
function S.tick(dt) now = now + dt end
S.m, S.calls, S.record, S.said, S.sent = m, calls, record, said, sent
function S.press(item, units, each, length, quiet, bid) m.Press(item, units, each, length, quiet, bid) end
function S.can(item, units, each, length, bid) local ok, why = m.Can(item, units, each, length, bid) return ok, why end
function S.event(e, a, b) return m.Event(e, a, b) end
function S.outstanding() return m.post and m.post.state or nil end
return S
"""

RANK = {"sent": 1, "warned": 2, "confirmed": 3, "multisell": 4, "created": 5, "failed": 5, "closed": 5}
POSTS = ("PostItem", "PostCommodity")
CONFIRMS = ("ConfirmPostItem", "ConfirmPostCommodity")
EVENTS = ["AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_POST_WARNING", "AUCTION_HOUSE_POST_ERROR",
          "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_MULTISELL_START", "AUCTION_MULTISELL_UPDATE",
          "AUCTION_MULTISELL_FAILURE", "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT",
          "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
          "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
          "AUCTION_HOUSE_CLOSED"]

failures = []


def fresh_world(lua=None):
    if lua is None:
        lua = luagame.runtime()
        lua.execute("WC = {}")
    lua.execute(MODEL)
    return lua, lua.execute(FAKE)


def names(S, since=0):
    return [S.calls[i + 1].name for i in range(since, len(S.calls))]


def check(what, ok):
    if not ok:
        failures.append(what)
    return ok


def failed(S):
    out = []
    for i in range(1, len(S.sent) + 1):
        s = S.sent[i]
        if s[1] == "AH_PRESS_FAILED":
            out.append((s[2], s[3]))
    return out


def scenarios():
    # the post reads the item's own look, by where it is in the bags (Sell's rows read the same one: a
    # look of the bare ID beside Sell's made every post ask again, "Press again to post", 2026-12-06)
    lua, S = fresh_world()
    S.press(2672, 20, 124, 1)
    at = lua.globals().FRESH_AT
    check("the post's look asked by the item's place in the bags", at is not None and at.slot == 1)
    lua, S = fresh_world()
    S.set("fresh", False)
    S.press(2672, 20, 124, 1)
    at = lua.globals().LOOK_AT
    check("the post's own look asked by the item's place in the bags", at is not None and at.slot == 1)
    # an errand step's press (by 832): a refusal told to it with why; a wait is no failure; the house's
    # refusal of a post sent is told too, and the post's record names who pressed
    _, S = fresh_world()
    S.set("by", 832)
    S.press(2672, 900, 124, 1)
    check("a refused post not told to the step that pressed it: %r" % failed(S), failed(S) == [(832, "900 asked, 300 in your bags")])
    _, S = fresh_world()
    S.set("ready", False)
    S.set("by", 832)
    S.press(2672, 20, 124, 1)
    check("the throttle's wait told as a failure: %r" % failed(S), failed(S) == [])
    _, S = fresh_world()
    S.set("by", 833)
    S.press(2672, 20, 124, 1)
    S.event("AUCTION_HOUSE_POST_ERROR")
    check("a post the house refused not told: %r" % failed(S), failed(S) == [(833, "Posting failed.")])
    check("the post's record does not name who pressed",
          any(S.record[i].step == "failed" and S.record[i].by == 833 and S.record[i].why == "Posting failed."
              for i in range(1, len(S.record) + 1)))

    # a silent server: the house never answers; every later press sends nothing
    _, S = fresh_world()
    for _ in range(6):
        S.press(2672, 20, 124, 1)
        S.tick(10)
    check("silent server: one post for six presses", names(S).count("PostCommodity") == 1)
    check("silent server: still outstanding", S.outstanding() == "sent")
    check("silent server: the presses are recorded",
          sum(1 for i in range(1, len(S.record) + 1) if S.record[i].step == "pressed") == 5)
    S.event("AUCTION_HOUSE_CLOSED")
    check("silent server: closing ends it", S.outstanding() is None)
    S.set("house", False)
    S.press(2672, 20, 124, 1)
    check("closed house: nothing sent", names(S).count("PostCommodity") == 1)

    # a quiet press (the page it is pressed on says its states): nothing in chat, the same post, and
    # what the page reads: the post outstanding, the one ended last with the house's words, a press
    # that sent nothing with why; the bus says each change
    _, S = fresh_world()
    S.press(2672, 20, 124, 1, True)
    check("quiet: the post is sent", names(S).count("PostCommodity") == 1)
    check("quiet: nothing said", len(S.said) == 0)
    check("quiet: the post outstanding is read", S.m.post is not None and S.m.post.state == "sent")
    check("quiet: the bus says the change", any(S.sent[i][1] == "AUCTION_POST" for i in range(1, len(S.sent) + 1)))
    S.event("AUCTION_HOUSE_POST_ERROR")
    check("quiet: the refusal's words are kept, unsaid",
          S.m.post is None and S.m.last.how == "failed" and "refused" in S.m.last.said and len(S.said) == 0)
    S.set("money", 0)
    S.press(2672, 20, 124, 1, True)
    check("quiet: a press that sent nothing says why to the page alone",
          names(S).count("PostCommodity") == 1 and S.m.refusal is not None and "deposit" in S.m.refusal.text and len(S.said) == 0)
    S.set("money", 100000)
    S.press(2672, 20, 124, 1)
    check("a press that is not quiet is said again", len(S.said) > 0)

    # a warning: waits for the same press; another press does not confirm
    _, S = fresh_world()
    S.set("needs", True)
    S.press(2672, 20, 124, 1)
    S.event("AUCTION_HOUSE_POST_WARNING")
    check("warning: waits", S.outstanding() == "warned" and not any(n in CONFIRMS for n in names(S)))
    S.press(2672, 10, 124, 1)
    check("warning: another post's press does not confirm", not any(n in CONFIRMS for n in names(S)))
    S.press(2672, 20, 124, 1)
    check("warning: the same press confirms once", names(S).count("ConfirmPostCommodity") == 1)
    S.press(2672, 20, 124, 1)
    check("warning: a press after the confirm sends nothing",
          names(S).count("ConfirmPostCommodity") == 1 and names(S).count("PostCommodity") == 1)
    S.event("AUCTION_HOUSE_AUCTION_CREATED", 555)
    check("warning: created ends it", S.outstanding() is None)
    posted = [S.record[i] for i in range(1, len(S.record) + 1) if S.record[i].ev == "posted"]
    check("warning: one posted record", len(posted) == 1 and posted[0].auction == 555 and posted[0].units == 20)

    # a post is the player's press, or nothing: outside one (Core's gate) nothing is sent, whatever called it
    lua, S = fresh_world()
    lua.execute("PLAYERS = false")
    S.press(2672, 20, 124, 1)
    check("no press of the player's: nothing posted", not any(n in POSTS for n in names(S)) and S.outstanding() is None)
    lua.execute("PLAYERS = true")
    S.press(2672, 20, 124, 1)
    check("the player's press: posted", "PostCommodity" in names(S))
    # a starting bid: an item that is not a commodity is posted with it (PostItem's fourth argument),
    # recorded on the post and the auction made; the house's warning is answered with the same bid, and
    # the same post with another bid is another post; over the buyout, under 1c, or on what sells by
    # quantity, nothing is sent
    _, S = fresh_world()
    S.set("status", 1)
    S.set("available", 1)
    S.set("needs", True)
    S.press(2672, 1, 500, 2, False, 120)
    post = [S.calls[i + 1] for i in range(len(S.calls)) if S.calls[i + 1].name == "PostItem"]
    check("a starting bid: sent as PostItem's bid, the buyout after it",
          len(post) == 1 and post[0].args[4] == 120 and post[0].args[5] == 500)
    check("a starting bid: the warned post is not answered by another bid's press", S.can(2672, 1, 500, 2, 130)[0] is False)
    S.press(2672, 1, 500, 2, False, 120)
    confirm = [S.calls[i + 1] for i in range(len(S.calls)) if S.calls[i + 1].name == "ConfirmPostItem"]
    check("a starting bid: the warning answered with the same bid", len(confirm) == 1 and confirm[0].args[4] == 120)
    S.event("AUCTION_HOUSE_AUCTION_CREATED", 9)
    posted = [S.record[i] for i in range(1, len(S.record) + 1) if S.record[i].ev == "posted"]
    check("a starting bid: recorded on the auction made", len(posted) == 1 and posted[0].bid == 120 and posted[0].each == 500)
    _, S = fresh_world()
    S.set("status", 1)
    S.set("available", 1)
    for bid, what in ((501, "over the buyout"), (500, "at the buyout (Blizzard's sell frame refuses a buyout no more than the bid)"),
                      (0, "under 1c"), (1.5, "a part of a copper")):
        check("a starting bid %s: refused, No bid" % what, tuple(S.can(2672, 1, 500, 2, bid)) == (False, "No bid"))
        S.press(2672, 1, 500, 2, False, bid)
    check("a starting bid refused: nothing sent", "PostItem" not in names(S))
    check("a starting bid a copper under the buyout is taken", S.can(2672, 1, 500, 2, 499)[0] is True)
    # several of an item, each its own auction: the bid on every one's record
    S.set("available", 3)
    S.press(2672, 3, 500, 2, False, 120)
    S.event("AUCTION_MULTISELL_START", 3)
    for n in (1, 2, 3):
        S.event("AUCTION_HOUSE_AUCTION_CREATED", n)
        S.event("AUCTION_MULTISELL_UPDATE", n, 3)
    posted = [S.record[i] for i in range(1, len(S.record) + 1) if S.record[i].ev == "posted"]
    check("a starting bid on several: each auction's record carries it", len(posted) == 3 and all(p.bid == 120 for p in posted))
    _, S = fresh_world()
    check("what sells by quantity takes no starting bid", tuple(S.can(2672, 20, 124, 1, 100)) == (False, "No bid"))
    S.press(2672, 20, 124, 1, False, 100)
    check("and nothing is sent", "PostCommodity" not in names(S))
    S.press(2672, 20, 124, 1)
    post = [S.calls[i + 1] for i in range(len(S.calls)) if S.calls[i + 1].name == "PostCommodity"]
    check("no bid: a commodity posts as before", len(post) == 1)
    # a multisell: an item that is not a commodity, three auctions
    _, S = fresh_world()
    S.set("status", 1)
    S.set("available", 3)
    S.press(2672, 3, 500, 2)
    S.event("AUCTION_MULTISELL_START", 3)
    S.event("AUCTION_HOUSE_AUCTION_CREATED", 1)
    S.event("AUCTION_MULTISELL_UPDATE", 1, 3)
    S.press(2672, 3, 500, 2)
    check("multisell: no second post mid-way", names(S).count("PostItem") == 1)
    S.event("AUCTION_HOUSE_AUCTION_CREATED", 2)
    S.event("AUCTION_MULTISELL_UPDATE", 2, 3)
    S.event("AUCTION_MULTISELL_UPDATE", 3, 3)
    check("multisell: its count ends it", S.outstanding() is None)
    S.event("AUCTION_HOUSE_AUCTION_CREATED", 3)
    posted = [S.record[i] for i in range(1, len(S.record) + 1) if S.record[i].ev == "posted"]
    check("multisell: every auction recorded, a unit each, the deposit whole",
          [p.auction for p in posted] == [1, 2, 3] and all(p.units == 1 for p in posted)
          and sum(p.deposit for p in posted) == 5 * 3 * 2)

    # the throttle not ready: nothing sent until it is and the player presses again
    _, S = fresh_world()
    S.set("ready", False)
    S.press(2672, 20, 124, 1)
    check("throttle: nothing sent", "PostCommodity" not in names(S))
    S.event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    check("throttle: ready sends nothing by itself", "PostCommodity" not in names(S))
    S.set("ready", True)
    S.press(2672, 20, 124, 1)
    check("throttle: the next press posts", names(S).count("PostCommodity") == 1)

    # the facts of the game refuse; the price never does
    _, S = fresh_world()
    S.set("status", 0)
    S.press(2672, 20, 124, 1)
    check("unknown status: nothing sent, its info asked",
          "PostCommodity" not in names(S) and "PostItem" not in names(S) and "GetItemKeyInfo" in names(S))
    S.set("status", 2)
    S.press(2672, 301, 124, 1)
    check("more than can be posted: nothing sent", "PostCommodity" not in names(S))
    S.set("fresh", False)
    S.press(2672, 20, 124, 1)
    check("no fresh look: looks, nothing sent", "look" in names(S) and "PostCommodity" not in names(S))
    S.set("fresh", True)
    S.press(2672, 20, 124, 1)
    check("above the cheapest: posted, the fact said",
          names(S).count("PostCommodity") == 1 and any("above the cheapest at 69c" in S.said[i]
                                                         for i in range(1, len(S.said) + 1)))


ACTIONS = ["press", "press", "press_other", "event", "event", "event", "ready", "status", "fresh", "needs", "house", "busy", "looking"]


def schedule(rng):
    _, S = fresh_world()
    S.set("status", rng.choice([1, 2]))
    throttle_ready = True
    for step in range(rng.randint(1, 60)):
        before = len(S.calls)
        state = S.outstanding()
        units_out = S.m.post.units if state else None
        a = rng.choice(ACTIONS)
        if a == "press" or a == "press_other":
            units = 20 if a == "press" else rng.choice([5, 301])
            can = S.m.Can(2672, units, 124, 1)[0]
            S.press(2672, units, 124, 1)
            new = names(S, before)
            sends = [n for n in new if n in POSTS]
            confirms = [n for n in new if n in CONFIRMS]
            # the question and the press agree (m.Can and the press are one function): a press it
            # refuses does nothing; one it allows posts, confirms or reads the house, unless it met
            # the throttle, which only the press reads
            acted = bool(sends or confirms or "look" in new)
            if can:
                check("schedule: the question said a press would act and it did nothing", acted or not throttle_ready)
            else:
                check(f"schedule: the question refused a press that acted: {new}", not acted)
            if state is not None:
                check(f"schedule: a post sent while one was {state}", not sends)
                check(f"schedule: a confirm while {state}, or for another post",
                      not confirms or (state == "warned" and units == units_out))
            if a == "press_other" and units == 301:
                check("schedule: more than can be posted sent", not sends)
        elif a == "event":
            e = rng.choice(EVENTS)
            if e == "AUCTION_MULTISELL_UPDATE":
                n = rng.randint(1, 3)
                S.event(e, rng.randint(1, n), n)
            else:
                S.event(e, rng.randint(1, 3) if e == "AUCTION_MULTISELL_START" else rng.randint(1, 10 ** 6))
            check("schedule: an event sent something", not [n for n in names(S, before) if n in POSTS + CONFIRMS])
            if e == "AUCTION_HOUSE_CLOSED":
                check("schedule: the house closing left a post outstanding", S.outstanding() is None)
                S.set("house", True)
        elif a == "ready":
            throttle_ready = rng.random() < 0.7
            S.set("ready", throttle_ready)
        elif a == "busy":
            S.set("busy", rng.random() < 0.3)
        elif a == "looking":
            S.set("looking", rng.random() < 0.3)
        elif a == "status":
            S.set("status", rng.choice([0, 1, 2]))
        elif a == "fresh":
            S.set("fresh", rng.random() < 0.8)
        elif a == "needs":
            S.set("needs", rng.random() < 0.3)
        elif a == "house":
            S.set("house", False)
            S.press(2672, 20, 124, 1)
            check("schedule: a post sent with the house closed", not [n for n in names(S, before) if n in POSTS + CONFIRMS])
            S.set("house", True)
        S.tick(rng.randint(0, 30))
    # 4: forward only, one end, nothing after it but late auctions
    by = {}
    for i in range(1, len(S.record) + 1):
        t = S.record[i]
        if t.ev == "post":
            by.setdefault(t.post, []).append(t.step)
    for n, steps in by.items():
        ranks = [RANK[s] for s in steps if s in RANK]
        check(f"schedule: post {n} went back: {steps}", ranks == sorted(ranks) and len(set(ranks)) == len(ranks))
        ends = [s for s in steps if RANK.get(s) == 5]
        check(f"schedule: post {n} ended twice: {steps}", len(ends) <= 1)
        if ends:
            check(f"schedule: post {n} has steps after its end: {steps}", RANK.get(steps[-1]) == 5)
    # 1, 3: one Post call per post recorded as sent
    sends = sum(1 for c in names(S) if c in POSTS)
    check(f"schedule: {sends} posts sent for {len(by)} posts", sends == sum(1 for s in by.values() if s[0] == "sent"))
    confirms = sum(1 for c in names(S) if c in CONFIRMS)
    check("schedule: more confirms than confirmed steps",
          confirms == sum(s.count("confirmed") for s in by.values()))


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 400
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(10 ** 6)
    scenarios()
    rng = random.Random(seed)
    for _ in range(runs):
        schedule(rng)
    if failures:
        seen = sorted(set(failures))
        print(f"FAIL (seed {seed}): {len(failures)} failures, {len(seen)} kinds")
        for f in seen[:20]:
            print("  " + f)
        sys.exit(1)
    print(f"ok: scenarios and {runs} random schedules (seed {seed})")


if __name__ == "__main__":
    main()
