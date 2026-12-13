-- The keyboard owns the history, deduplication and secret-chat checks.
WC.Provide("chatLinks", "SimpleController_Keyboard", {
	recent = function(kind) return SimpleControllerKeyboard.Links(kind) end,
}, { addon = "SimpleController_Keyboard" })
