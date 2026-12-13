-- The keyboard owns the history, deduplication and secret-chat checks.
WC.Provide("chatLinks", "SimpleController_Keyboard", {
	recent = function(kind,changed) return SimpleControllerKeyboard.Links(kind,changed) end,
}, { addon = "SimpleController_Keyboard" })
