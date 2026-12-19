use super::*;
mod design;
mod mail;
mod transactions;
mod workbench;
mod world;

impl Session<'_> {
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
