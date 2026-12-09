from odoo import models


class PosSession(models.Model):
    _name = "pos.session"
    _inherit = ["pos.session", "flupos.catalog.source"]
    _flupos_fields = {"state", "config_id"}

    def _flupos_change(self, *, removed=False):
        self.env["flupos.catalog.event"]._record_change(session=True)

    def _flupos_lock_for_close(self):
        if self:
            self.env.cr.execute(
                "SELECT id FROM pos_session WHERE id IN %s ORDER BY id FOR UPDATE",
                (tuple(self.ids),),
            )

    def action_pos_session_closing_control(self, *args, **kwargs):
        self._flupos_lock_for_close()
        return super().action_pos_session_closing_control(*args, **kwargs)

    def _validate_session(self, *args, **kwargs):
        self._flupos_lock_for_close()
        return super()._validate_session(*args, **kwargs)
