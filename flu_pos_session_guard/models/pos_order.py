from odoo import api, models
from odoo.exceptions import AccessError, UserError


class PosOrder(models.Model):
    _inherit = "pos.order"

    @api.model
    def sync_flupos_order(self, order, config_id):
        self.check_access("create")
        session = self.env["pos.session"].browse(order["session_id"]).exists()
        if not session:
            raise UserError("FLUPOS_SESSION_CLOSED")
        session.check_access("read")
        if session.config_id.id != config_id:
            raise UserError("FLUPOS_SESSION_CLOSED")
        if (
            session.config_id.restrict_price_control
            and any(line[2].get("price_type") == "manual" for line in order["lines"])
            and not self.env.user.has_group("point_of_sale.group_pos_manager")
        ):
            raise AccessError(self.env._("Only PoS managers can change prices."))
        # Update the row version so Odoo retries a concurrent close with a
        # fresh snapshot, including the orders committed by this transaction.
        session.flush_recordset(["state"])
        self.env.cr.execute(
            "UPDATE pos_session SET state = state WHERE id = %s RETURNING state",
            (session.id,),
        )
        if self.env.cr.fetchone() != ("opened",):
            raise UserError("FLUPOS_SESSION_CLOSED")
        session.invalidate_recordset(["state"])
        return self.with_context(current_order_uuid=False).sync_from_ui([order])

    def flupos_receipt_rounding(self):
        self.ensure_one()
        self.check_access("read")
        tax = self.env["account.tax"]
        lines = self.lines._prepare_tax_base_line_values()
        tax._add_tax_details_in_base_lines(lines, self.company_id)
        tax._round_base_lines_tax_details(lines, self.company_id)
        totals = tax._get_tax_totals_summary(
            base_lines=lines, currency=self.currency_id, company=self.company_id,
        )
        sign = -1 if self.is_refund or self.amount_total < 0 else 1
        before = sign * totals["total_amount_currency"]
        rounded = self._get_rounded_amount(before)
        return {
            "receipt_before_rounding": before,
            "receipt_rounding": self.currency_id.round(rounded - before),
        }
