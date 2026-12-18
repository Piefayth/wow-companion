WC.Tap = {}
WC.Conversations.list = { "" }
WC.Conversations.Label = function() return "Main" end
WC.Link.Slash = function() end
WC.Link.Current = function() return "" end
WC.Link.SetUnread = function() end
local handlers = {}
WC.Link.Handle = function(kind, fn) handlers[kind] = fn end
function LOG(msg) return handlers.line(msg) end
function STREAM(msg) if handlers[msg.kind] then handlers[msg.kind](msg) end end
WC.PanelShown = function() return true end
WC.Board = { toastBoard = function() end, SetPoster = function() end }
WC.Clip = function(s) return s end
FROZEN = {}
WC.Panel = { Freeze = function(slot, job) FROZEN[slot] = job end }
C_Timer.NewTicker = function() return { Cancel = function() end } end
WC.Saved = function() end
WC.CursorLocked = function() return false end
WC.Drawer = { Open = function() return false end, Close = function() end }
WC.ChatTab = { PublishSlots = function() end }
WC.Window = {
	buildLog = function()
		local f = CreateFrame("Frame", "WowCompanionLog")
		f.convButtons, f.usageMeters = {}, { Paint = function() end }
		f.selectAsk = function() end
		f.messages = WC.Transcript.newTranscript(f)
		-- Observe the activity the transcript actually committed. Captions belong to its live view.
		local function activity(self)
			CAPTION = self.live and self.live.view and self.live.view.caption
		end
		hooksecurefunc(f.messages, "SetLive", activity)
		hooksecurefunc(f.messages, "EndLive", activity)
		hooksecurefunc(f.messages, "Clear", activity)
		return f
	end,
	Get = function()
		if not WC.WindowStore.Built() then
			WC.WindowStore.SetBuilt(WC.Window.buildLog())
		end
		return WC.WindowStore.Built()
	end,
	Built = function() return WC.WindowStore.Built() end,
	Toggle = function() end,
}
HEARD = true
