assert(not o.misfits or o.misfits=="",o.misfits)
local count=0
for stop in o.stops:gmatch("[^|]+") do
 count=count+1
 assert(starts(stop,count==3 and "big:Mailbox" or "big:"))
end
assert(count==5 and contains(o.failed_words,"Failed: 200 quoted at 1s77c each, limit 1s49c"))
local function shown(r)
 while r do if not r.shown then return false end r=r.parent end
 return true
end
local numbers,ticks,lit,runs,legs={},0,0,0,0
for _,r in pairs(REGIONS) do
 if shown(r) then
  if r.kind=="FontString" and r.text then
   local t=tostring(r.text)
   if t:match("^[1-5]$") then table.insert(numbers,t) end
   for _,kind in ipairs({"quest","item","NPC"}) do assert(not t:match("%f[%w_]"..kind.." %d+"),t) end
  elseif r.kind=="Texture" then
   if r.atlas=="common-icon-checkmark" then ticks=ticks+1 end
   if r.atlas=="talents-node-circle-yellow" then lit=lit+1 end
   if r.colour and r.w==2 then runs=runs+1 end
  elseif r.kind=="Line" then legs=legs+1 end
 end
end
table.sort(numbers)
want("the plans' rows", o.front, "plan:Town run,errand:9")
want("the plans' labels", o.front_labels, "FOLLOWING|STANDING")
want("circle on the plans closes the window", o.front_back, "Close")
want("a plan says its stops done of all", o.plan_right, "2 of 5")
want("a plan says where the next stop is, its distance in its column", o.plan_detail, "Mailbox|105 yd")
want("a plan's slab draws its route: two done, the next, two to come", o.plan_route, "done,done,next,false,false")
want("the current plan guides to its next stop", o.plan_square, "Guide me")
want("a standing errand's square", o.standing_square, "Guide me")
want("the trail in a plan", o.trail, "Plans  >  Town run")
want("circle in a plan names the plans", o.back, "Plans")
want("a row a step", o.steps, "step:1,step:2,step:3,step:4,step:5,step:6")
want("entering a plan starts on the step headed to", o.plan_first_chosen, "step:3")
want("no errand row is dim or inert", o.plan_walk_bad, "")
want("the cursor walks every step, done ones too", o.plan_walk_all, true)
want("a done step: ticked, 'Done' in grey, the row live", o.done_look, true)
want("away from the mailbox: live, says Mailbox, its verb greyed 'Not here', Guide me", o.away_mail_step, "false|Mailbox|Not here|Guide me")
want("away from the house: a buy live, the place, its verb greyed", o.away_buy_step, "false|true|Not here")
want("a blocked verb: a stop, no press, the legend's cross says why", o.away_buy_chosen, "Not here")
want("square on a step is Guide me", o.square, "Guide me")
want("Guide me aims at that step", o.aimed, 3)
want("a step's own button: cross arms the collection", o.cross_armed, "armed")
want("cross says the step's button", o.cross_words, "Collect auction mail")
want("cross collects once", o.collected, 1)
want("the steps set in right of the vine, under their stop's label", o.indent, "34")
want("numbers on the vine and the route", numbers, {"2", "3", "3", "4", "4", "5"})
want("ticks: two done stops, on the vine and on the route, and their steps", ticks, 6)
want("the stop headed to lit, on the vine and on the route", lit, 2)
want("the spine's runs, one from each stop", runs, 5)
want("legs between the four stops on the Mailbox's map", legs, 3)
