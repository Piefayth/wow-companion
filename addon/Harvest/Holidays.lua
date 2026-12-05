-- The holidays and world events on now (the player, 2026-12-04: "we should carry when"), so a
-- creature seen only while one was on (Children's Week's orphans) is known as that event's, never
-- as one that stands there all year. The game's calendar says (C_Calendar, read as Blizzard's own
-- calendar reads a day, Blizzard_Calendar.lua: each of today's events whose calendarType is
-- "HOLIDAY", on when the time now lies between its start and end): { [eventID] = icon file ID (0
-- with none) }, IDs only. The calendar holds nothing until the server has sent it: C_Calendar.
-- OpenCalendar asks once, as Blizzard's guild news does, and CALENDAR_UPDATE_EVENT_LIST says it came
-- (never Blizzard's calendar window), once a login (a reload remembers it: below); until then the set
-- is unknown (nil), never "none".
--
-- The session header holds the set at each chunk's start (Journal.lua's session: events), and an
-- "events" record is written whenever it changes after: the calendar's first answer, a holiday
-- beginning or ending mid-session (looked at once a minute, out of a fight or in one: reads only).
local H = Harvest

local known       -- the calendar has answered this session
local now         -- the set as the header or the last record gave it (nil: unknown)

local function key(set)
	if not set then return "-" end
	local ids = {}
	for id in pairs(set) do ids[#ids + 1] = id end
	table.sort(ids)
	return table.concat(ids, ",")
end

-- a CalendarTime as one number to compare: minutes since year 0
local function minutes(t)
	return (((t.year * 12 + t.month) * 31 + t.monthDay) * 24 + (t.hour or 0)) * 60 + (t.minute or 0)
end

-- the holidays on now; nil while the calendar has not answered or any read comes back hidden
function H.Holidays()
	if not known then return nil end
	local today = H.Read("holiday.today", C_DateAndTime.GetCurrentCalendarTime())
	local month = H.Read("holiday.month", C_Calendar.GetMonthInfo(0))
	if not (today and month and today.year and month.year) then return nil end
	-- the calendar's month 0 is the one it was last set to (Blizzard's window moves it): today's offset from it
	local offset = (today.year - month.year) * 12 + today.month - month.month
	local at = minutes(today)
	local out = {}
	local n = H.Read("holiday.count", C_Calendar.GetNumDayEvents(offset, today.monthDay))
	if not n then return nil end
	for i = 1, n do
		-- GetDayEvent may hide its fields (SecretInChatMessagingLockdown): each read on its own
		local e = H.Read("holiday.event", C_Calendar.GetDayEvent(offset, today.monthDay, i))
		if not e then return nil end
		local kind = H.Read("holiday.type", e.calendarType)
		local id, from, to = H.Read("holiday.id", e.eventID), H.Read("holiday.start", e.startTime), H.Read("holiday.end", e.endTime)
		if kind == nil or (kind == "HOLIDAY" and not (id and from and to)) then return nil end
		if kind == "HOLIDAY" and minutes(from) <= at and at <= minutes(to) then
			out[id] = H.Read("holiday.icon", e.iconTexture) or 0
		end
	end
	return out
end

-- the set again: an "events" record when it differs from the one last written
local function look()
	local set = H.Holidays()
	if set == nil or key(set) == key(now) then return end
	now = set
	H.Write({ kind = "events", events = set })
end

H.On(function(rec)
	if rec.kind == "session" then now = rec.events end
end)

local asked
-- The calendar answers once a login: after a /reload OpenCalendar fires no CALENDAR_UPDATE_EVENT_LIST,
-- the client already holding what the server sent (measured 2026-12-04: no event in 3 s, every
-- holiday unknown for the whole UI session). So the answer is remembered for the login
-- (HarvestDB.calendarKnown, cleared at each login) and a reload reads the calendar at once.
H.Events({
	PLAYER_ENTERING_WORLD = function(isLogin, isReload)
		if isLogin then HarvestDB.calendarKnown = nil end
		if isReload and HarvestDB.calendarKnown then
			known = true
			look()
		end
		if asked then return end
		asked = true
		C_Calendar.OpenCalendar()
	end,
	CALENDAR_UPDATE_EVENT_LIST = function()
		known = true
		HarvestDB.calendarKnown = true
		look()
	end,
})

local wait = 0
local ticker = CreateFrame("Frame")
ticker:SetScript("OnUpdate", function(_, elapsed)
	wait = wait + elapsed
	if wait < 60 or not H.model then return end
	wait = 0
	look()
end)
