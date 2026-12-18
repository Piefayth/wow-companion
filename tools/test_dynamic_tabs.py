"""Cold start, real window bindings, a paged roster and Talk with no extra pad buttons."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim import window as combat


def main():
    lua = combat.combat_window(True)

    def load(folder, name):
        lua.execute((Path(folder) / (name + ".lua")).read_text(encoding="utf-8"))

    lua.execute("""
        WC.Export = {Context=function() end, NoteForms=function() end}
        WC.Sandbox = {loadModules=function() end}
        C_Timer.NewTicker=function() return {Cancel=function() end} end
    """)
    load(combat.CORE, "Board")
    for path in combat.CORE_AND_AGENT_FILES:
        if Path(path).name == "ConvMenu.lua":
            load(combat.AGENT, "Rename")
        lua.execute(Path(path).read_text(encoding="utf-8"))
    load(combat.LINK, "Pad")
    load(combat.AGENT, "Agent")
    lua.execute("CHECK_PARENTED = true")
    assert lua.execute(combat.COLD_LOCKDOWN_STARTUP_ASSERT) == "ok"
    lua.execute(TEST)
    print("Dynamic conversation rail, settings, controller management and voice targeting passed")


TEST = r"""
local win = WC.Companion.window()
win:Show()
win.convWell:SetWidth(560)
START_FOCUS(win)
local settings = {
    l1="PADLSHOULDER", r1="PADRSHOULDER", l2="PADLTRIGGER", r2="PADRTRIGGER",
    quick="PADLTRIGGER+PADRTRIGGER", say="PADLSHOULDER+PADRSHOULDER",
    agents={}, archived={}, nextSlot="c1", catalog={}
}
WC.Link.Settings = function() return settings end
local command
WC.Strip.Post = function(cmd) assert(cmd.kind=="set") command=cmd end
local function add(slot, pin)
    table.insert(settings.agents, {slot=slot, name="Tab "..slot, pin=pin, cli="one", model=slot,
        short=slot, full=slot, rank=1, icon="Sun", devLoad="off"})
end
for _, slot in ipairs({"main","l1","l2","r1","r2","quick"}) do add(slot, slot ~= "main" and slot or "") end
local function status(created, restored)
    WC.Conversations.Apply(settings)
    -- the held status first, then the answer naming the tab (src/requests.rs, Link.lua)
    WC.Send("COMPANION_STATUS", {settings=settings})
    if created or restored then WC.Send("COMPANION_ANSWER", {created=created, restored=restored}) end
end
local function pad(key, duration)
    assert(PRESS_KEY(key,true), key)
    NOW=NOW+(duration or 0)
    assert(PRESS_KEY(key,false), key)
end
local function choose(label, duration)
    for i=1,#WCConvMenu.list do
        if WCConvMenu.list[WCConvMenu.sel][1] == label then return pad("PAD1", duration) end
        pad("PADDDOWN")
    end
    error("missing menu entry "..label)
end
status()
do
    win.SelectTab("Settings")
    local page = WC.Kept("SettingsPage")
    local function check()
        local i=0
        local commands = WC.Pages.Resolve("settings:Models").items
        for _,e in ipairs(page.rows) do
            if e.row.section=="Models" then
                i=i+1
                local key="agent_model_"..settings.agents[i].slot
                assert(e.row.key==key and commands[i].key=="settings:btn:Models:"..key)
                if i==2 then assert(e.y and e.frame:IsVisible()) end
            end
        end
        assert(i==#settings.agents and #commands==i)
        return commands[2]
    end
    local original=check()
    WC.SettingsPage.ScrollTo("Models")
    WC.SettingsPage.PadMove(0,1)
    local selected=page.padIdent
    assert(selected=="Models:agent_model_l1")
    settings.agents[2],settings.agents[3]=settings.agents[3],settings.agents[2]
    status()
    assert(check().key~=original.key and selected==page.padIdent)
    local function button()
        for _,e in ipairs(page.rows) do if e.row.key=="agent_model_l1" then return e.frame end end
    end
    local frame=button()
    for i=1,3 do
        local removed=table.remove(settings.agents,3)
        status()
        check()
        assert(not button() and not frame:IsShown() and page.padIdent~=selected)
        table.insert(settings.agents,3,removed)
        status()
        assert(button()==frame)
        original.action.fn()
        assert(not WC.ConvMenu.Open(), "a retired command reached a rebound control")
    end
    settings.agents[2],settings.agents[3]=settings.agents[3],settings.agents[2]
    status()
    win.SelectTab("Chat")
end
do
    WC.Link.Dispatch({kind="panel", slot="l1", rev=1, page=1, job=0, writer=0, body={ title="B",sections={{kind="facts",rows={{kind="count",label="Test",n=1}}}}}}, "Mail.state", "panel")
    local panel=WC.Panel.Frame()
    assert(win:GetAttribute("convPanel2") and not win:GetAttribute("convPanel3"))
    ENTER_COMBAT()
    settings.agents[2],settings.agents[3]=settings.agents[3],settings.agents[2]
    status()
    pad("PADDRIGHT")
    assert(WowCompanion_ViewSlot()=="l1" and panel:IsShown() and win:GetAttribute("convIdx")==2)
    pad("PADDRIGHT")
    assert(WowCompanion_ViewSlot()=="l2" and not panel:IsShown() and win:GetAttribute("convIdx")==3)
    pad("PADDLEFT")
    assert(WowCompanion_ViewSlot()=="l1" and panel:IsShown())
    LEAVE_COMBAT()
    assert(win:GetAttribute("convIdx")==3 and win:GetAttribute("convPanel3"))
    WC.Panel.Close("l1")
    ENTER_COMBAT()
    local removed=table.remove(settings.agents,3)
    status()
    assert(WowCompanion_ViewSlot()=="")
    table.insert(settings.agents,2,removed)
    status(nil,"l2")
    assert(WowCompanion_ViewSlot()=="")
    LEAVE_COMBAT()
    assert(WowCompanion_ViewSlot()=="l2" and win:GetAttribute("convIdx")==3)
    WowCompanion_SetConversation("")
end
assert(win.newConversation == nil, "no + New button in header")
pad("PAD4")
choose("Tabs")
choose("New conversation")
assert(command.field=="tab_new" and command.value=="c1" and WowCompanion_ViewSlot()=="")
for i=1,9 do add("c"..i,"") end
settings.nextSlot="c10"
status("c9")
assert(WowCompanion_ViewSlot()=="c9" and win.convButtons.c9 and win.modelBadge.agent.model=="c9")
assert(win:GetAttribute("convCount")==15)
assert(WC.ConvMenu.Open() and WCConvMenu.list[2][1]:find("Model") and WCConvMenu.list[3][1]=="Rename")
choose("Use Tab c9")
settings.catalog = {
    {cli="one",label="Example",efforts={},models={
        {id="",short="Default"}, {id="solo",short="Solo High"},
        {short="Renamed", preferred="c9", variants={{id="small",label="Swift"},{id="c9",label="Deep"}}}
    }},
    {cli="two",label="Other",preferred="",efforts={"","strong"},models={{id="",short="Default"}}}
}
command=nil
WC.ConvMenu.Models("c9")
assert(WCConvMenu.list[WCConvMenu.sel][1]:find("Renamed"))
pad("PAD1")
assert(not command and WCConvMenu.list[WCConvMenu.sel][1]:find("Deep"))
choose("Swift")
assert(command.field=="agent_cli_c9" and command.value=="one small")
WC.ConvMenu.Models("c9")
choose("Example · Default")
assert(command.field=="agent_cli_c9" and command.value=="one -")
WC.ConvMenu.Models("c9")
choose("Example · Solo High")
assert(command.field=="agent_cli_c9" and command.value=="one solo")
WC.ConvMenu.Models("c9")
choose("Other · Default")
choose("Auto")
assert(command.field=="agent_cli_c9" and command.value=="two - -")
pad("PADDRIGHT")
assert(WowCompanion_ViewSlot()=="")
pad("PADDLEFT")
assert(WowCompanion_ViewSlot()=="c9")
pad("PAD4")
choose("Conversation")
choose("Rename")
choose("ABCDEF")
choose("C")
choose("GHIJKL")
choose("I")
choose("Save · Ci")
assert(command.field=="name_c9" and command.value=="Ci")
pad("PAD4")
choose("Tabs")
choose("Move left")
assert(command.field=="tab_left" and command.value=="c9")
pad("PAD4")
choose("Conversation")
choose("Voice shortcut")
choose(WowCompanion_Glyph("PADRSHOULDER").." · Tab r1")
assert(command.field=="tab_pin" and command.value=="c9 r1")
settings.agents[4].pin=""
settings.agents[15].pin="r1"
status()
local buttons={}
C_GamePad={
    GetDeviceMappedState=function() return {buttons=buttons} end,
    ButtonIndexToBinding=function(i) return ({"PADLSHOULDER","PADRSHOULDER","PADLTRIGGER","PADRTRIGGER","PADDLEFT"})[i+1] end
}
local function tap(i)
    buttons[i]=true
    WCTalkingWatch.scripts.OnUpdate(WCTalkingWatch)
    buttons[i]=false
    WCTalkingWatch.scripts.OnUpdate(WCTalkingWatch)
end
WC.Send("TALK_DOWN")
local board=WC.Kept("Board").boardFrame
assert(board:IsShown() and board.title:GetText()=="Speaking to Tab main")
tap(5)
assert(WCTalkingWatch.slot=="")
tap(2)
assert(board.title:GetText()=="Speaking to Tab c9" and board.rows[1].detail:GetText():find("15/15"))
pad("PADRSHOULDER")
assert(win:GetAttribute("tab")=="Chat")
for _,slot in ipairs(WC.Conversations.list) do
    tap(2)
    assert(WCTalkingWatch.slot==slot)
end
tap(1)
assert(WCTalkingWatch.slot=="c8")
WC.Send("TALK_UP")
assert(not board:IsShown() and WowCompanion_ViewSlot()=="c9")
buttons={true,true}
assert(WowCompanion_PadSlot()=="say")
buttons={false,false,true,true}
assert(WowCompanion_PadSlot()=="quick")
buttons={}
pad("PAD4")
choose("Conversation")
command=nil
choose("Hold to archive")
assert(not command)
choose("Hold to archive",1)
assert(command.field=="tab_archive" and command.value=="c9")
WowCompanionAgentDB.log={{slot="c9",who="you",text="saved"}}
settings.archived[1]=table.remove(settings.agents)
status()
assert(WowCompanion_ViewSlot()=="" and not win.convButtons.c9)
pad("PAD4")
choose("Tabs")
choose("Restore archived")
choose("Tab c9")
assert(command.field=="tab_restore" and command.value=="c9")
settings.agents[15]=table.remove(settings.archived)
status(nil,"c9")
assert(WowCompanionAgentDB.log[1].text=="saved" and win.modelBadge.agent.model=="c9")
assert(WC.MousePreview(true))
win.convTitle:Click("RightButton")
assert(WC.ConvMenu.Open())
for i,entry in ipairs(WCConvMenu.list) do
    if entry[1]=="Tabs" then WCConvMenu.hits[i]:Click("LeftButton") break end
end
for i,entry in ipairs(WCConvMenu.list) do
    if entry[1]=="New conversation" then WCConvMenu.hits[i]:Click("LeftButton") break end
end
assert(command.field=="tab_new" and command.value=="c10")
win.convButtons.c8:Click()
assert(WowCompanion_ViewSlot()=="c8")
"""

if __name__ == "__main__":
    main()
