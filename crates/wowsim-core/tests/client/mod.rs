use super::*;
mod design;
mod mail;
mod transactions;
mod workbench;
mod world;

impl Session<'_> {
    fn settle(&mut self) {
        // Transactions can be awaiting a server reply. Drain the UI before the next input.
        self.lua(r#"local host = debug.getregistry()
host.settle.run({
    step = function(_, dt) host.dispatch.tick(dt) end,
    pending = host.settle.pending,
    state = ScreenFingerprint,
})"#);
        self.clean();
    }
    fn hardware(&mut self, code: &str) {
        self.lua(&format!(
            r#"local b=ClientAction or CreateFrame("Button","ClientAction")
        b:SetScript("OnClick",function()
        {code}
        end)"#
        ));
        self.sim.pad("ClientAction", false).unwrap();
    }
    fn open_mailbox(&mut self) {
        self.lua("MailFrame:Show() FIRE('MAIL_SHOW') FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW',Enum.PlayerInteractionType.MailInfo) FIRE('MAIL_INBOX_UPDATE')");
    }
}
