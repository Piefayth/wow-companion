use super::*;
mod design;
mod mail;
mod materials;
mod transactions;
mod workbench;
mod world;

impl Session<'_> {
    fn public_identity_in_combat(&mut self) {
        self.lua("SIM_MEASURE_SECRET({'Combat'}, 'SecretWhenUnitIdentityRestricted', false, 'player')");
    }
    fn settle(&mut self) {
        self.settle_ui().unwrap();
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
