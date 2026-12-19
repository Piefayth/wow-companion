askReload()
askReload()
assert(attempts==1 and #reports==2)
assert(reports[1]:find("panel failed") and reports[2]:find("reload soon"))
