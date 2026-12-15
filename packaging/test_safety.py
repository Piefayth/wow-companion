"""Offline login, dictation and sharing. No game data or network required."""
import os
from pathlib import Path
import runpy
import sys
import tempfile
from unittest.mock import patch, MagicMock

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "tools"))
from wowsim import window as harness


def link():
    lua = harness.combat_engine(False)
    lua.execute("""
        local make = CreateFrame
        function CreateFrame(...)
            local f = make(...)
            local register = f.RegisterEvent
            function f:RegisterEvent(name)
                if name == "PLAYER_ENTERING_WORLD" then entry = self end
                register(self, name)
            end
            return f
        end
    """)
    lua.execute((root / "addon/WowCompanion_Link/Conversations.lua").read_text(encoding="utf8"))
    lua.execute((root / "addon/WowCompanion_Link/Link.lua").read_text(encoding="utf8"))
    lua.execute(harness.POST_LINK_STUBS)
    return lua


def offline():
    for owner in ["", "Player-B", "Player-A"]:
        lua = link()
        lua.globals().owner = owner
        lua.execute("""
            WowCompanionLinkDB.mailOwner = owner ~= "" and owner or nil
            UnitGUID = function() return "Player-B" end
            C_AddOns.GetNumAddOns = function() return 0 end
            WC.Say = function() end
            local delivered, jobs = 0, 0
            WC.Link.Handle("probe", function() delivered = delivered + 1 return "ok" end)
            WC.Module("Offline"):On("MAILBOX_JOBS", function(_, ...) jobs = jobs + 1 end)
            WowCompanion_Mail = { owner="Player-A", session=1, bell=0, lines={{kind="probe"}}, jobs={{job=42}} }
            entry:GetScript("OnEvent")(entry, "PLAYER_ENTERING_WORLD")
            assert(WowCompanion_Mail == nil)
            local expected = owner == "Player-A" and 1 or 0
            assert(delivered == expected and jobs == expected)
        """)


def selection():
    lua = link()
    lua.execute("""
        WC.KeptSecureHook = function() end
        WC.Board = { Post = function() end }
        GetCurrentKeyBoardFocus = function() return nil end
        ChatEdit_GetActiveWindow = function() return nil end
        WC.ChatChannel = { Current = function() return "/p" end }
        WC.Say = function() end
    """)
    lua.execute((root / "addon/WowCompanion_Link/Pad.lua").read_text(encoding="utf8"))
    lua.execute((root / "addon/WowCompanion_Link/Chat.lua").read_text(encoding="utf8"))
    lua.execute("""
        WowCompanion_Strip = {Command = function(words) sent = words end}
        -- Quick tap or regular agent voice hold never emits dead strip commands.
        NOW = 1
        WCTalkKey:Click("LeftButton", true)
        NOW = 2
        WCTalkKey:Click("LeftButton", false)
        assert(WC.Link.Run({kind="heard", slot="l1", job=10}))
        assert(sent == nil)
        -- Dictation hold captures channel on release and binds it on `heard`.
        WC.AgentsOff = true
        NOW = 3
        WCTalkKey:Click("LeftButton", true)
        NOW = 4
        WCTalkKey:Click("LeftButton", false)
        local heard = {kind="heard", slot="say", job=12}
        assert(WC.Link.Run(heard))
        WC.Send("JOB_MESSAGE", heard)
        WC.ChatChannel = { Current = function() return "/g" end }
        assert(WC.Link.Run({kind="chat", wheel=true, text="hi", job=12}))
        assert(WowCompanionLinkDB.chatWaiting[1] == "/p hi")
        assert(sent == nil)
        WC.AgentsOff = nil
    """)


def dictation():
    lua = link()
    lua.execute("""
        WC.KeptSecureHook = function() end
        WC.Board = { Post = function() end }
        GetCurrentKeyBoardFocus = function() return focus end
        ChatEdit_GetActiveWindow = function() return focus end
        WC.ChatChannel = {Current = function() return channel end}
        WC.Say = function() end
    """)
    lua.execute((root / "addon/WowCompanion_Link/Chat.lua").read_text(encoding="utf8"))
    lua.execute("""
        local function bind(job)
            WC.AgentsOff = true
            WC.Send("TALK_RELEASE", 1)
            WC.Send("TALK_ENDED")
            WC.Send("JOB_MESSAGE", { kind = "heard", slot = "say", job = job })
            WC.AgentsOff = nil
        end
        local function answer(id)
            local ok, reason = WC.Link.Run({kind="chat", wheel=true, text="hi", job=id})
            assert(ok, reason)
            return reason
        end
        channel = "/g"
        bind(1)
        channel = "/p"
        bind(2)
        answer(2)
        answer(1)
        local lines = WowCompanionLinkDB.chatWaiting
        assert(lines[1] == "/p hi" and lines[2] == "/g hi")
        -- Already-open chat box swallows WCTalkKey (no Bind), and still receives dictation
        WowCompanionLinkDB.chatWaiting = {}
        local held = ""
        local yes = function() return true end
        focus = {HasFocus=yes, IsVisible=yes, IsObjectType=yes,
            GetText=function() return held end,
            SetText=function(_, v) held = v end}
        channel = "/p"
        assert(answer(99) == 'chat box holds "/p hi"')
        assert(held == "/p hi")
        -- Continuing a draft in an already-open chat box appends words
        assert(answer(100) == 'chat box holds "/p hi hi"')
        assert(held == "/p hi hi")
        -- Opening chat while transcription is in flight still delivers to the open box
        held = ""
        focus = nil
        channel = "/g"
        bind(3)
        focus = {HasFocus=yes, IsVisible=yes, IsObjectType=yes,
            GetText=function() return held end,
            SetText=function(_, v) held = v end}
        assert(answer(3) == 'chat box holds "/g hi"')
        assert(held == "/g hi")
        focus = nil
    """)


def sharing():
    upload = runpy.run_path(str(root / "tools/harvest_upload.py"))["main"]
    with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, LOCALAPPDATA=tmp):
        base = Path(tmp) / "wow-companion"
        config = base / "harvest.toml"
        for name in ["A", "B"]:
            store = base / "harvest" / name
            store.mkdir(parents=True)
            for chunk in ["1.txt", "2.txt"]:
                (store / chunk).write_bytes(b"example")

        def revoke(request, timeout):
            assert request.full_url.endswith("/chunks/B/1")
            config.write_text("")
            response = MagicMock()
            response.__enter__.return_value.status = 200
            return response

        with patch("urllib.request.urlopen", side_effect=revoke) as send:
            upload()
            send.assert_not_called()
            config.write_text('install = "B"\ntoken = "test"\n')
            upload()
            upload()
            send.assert_called_once()


offline()
selection()
dictation()
sharing()
print("Offline mailbox, dictation ownership and upload revocation passed")
