WC.Saved("Broken", "BrokenDB", function() error("packer failed") end)
WC.Saved("Healthy", "HealthyDB", function() cleaned = true end)
WC.SaveConstants = function() return WC.SAVE_SAFE + 1 end
FIRE("PLAYER_ENTERING_WORLD")
FIRE("PLAYER_LOGOUT")
assert(cleaned)
assert(table.concat(PROBLEMS, "\n"):match("Broken[^\n]*packer failed"))
