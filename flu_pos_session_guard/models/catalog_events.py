import hashlib
import select
from datetime import timedelta

from odoo import api, fields, models, sql_db
from odoo.exceptions import AccessError


def catalog_channel(dbname):
    digest = hashlib.sha256(dbname.encode()).hexdigest()[:40]
    return f"flupos_catalog_{digest}"


class CatalogEvent(models.Model):
    _name = "flupos.catalog.event"
    _description = "FluPos catalogue changes"
    _log_access = True

    payload = fields.Json(required=True)

    @api.model
    def _record_change(self, products=(), *, stock=(), full=False, session=False):
        if not (products or stock or full or session):
            return
        cursor = self.env.cr
        key = "flupos.catalog.events"
        changes = cursor.precommit.data.get(key)
        if changes is None:
            changes = {"products": set(), "stock": set(), "full": False, "session": False}
            cursor.precommit.data[key] = changes

            @cursor.precommit.add
            def publish():
                payload = cursor.precommit.data.pop(key)
                payload["products"] = sorted(payload["products"])
                payload["stock"] = sorted(payload["stock"])
                # Allocate IDs in commit order so a mobile cursor cannot skip
                # a concurrent transaction that becomes visible later.
                cursor.execute("SELECT pg_advisory_xact_lock(1941220548, 1)")
                self.sudo().create({"payload": payload})
                cursor.execute(
                    "SELECT pg_notify(%s, '')", (catalog_channel(cursor.dbname),)
                )

        changes["products"].update(products)
        changes["stock"].update(stock)
        changes["full"] |= full
        changes["session"] |= session

    @api.autovacuum
    def _gc_catalog_events(self):
        cutoff = fields.Datetime.now() - timedelta(days=7)
        newest = self.sudo().search([], order="id desc", limit=1)
        self.sudo().search([("create_date", "<", cutoff), ("id", "<", newest.id or 0)]).unlink()


class CatalogSource(models.AbstractModel):
    _name = "flupos.catalog.source"
    _description = "FluPos catalogue source"
    _flupos_fields = None

    def _flupos_change(self, *, removed=False):
        self.env["flupos.catalog.event"]._record_change(full=True)

    @api.model_create_multi
    def create(self, vals_list):
        records = super().create(vals_list)
        records._flupos_change()
        return records

    def write(self, vals):
        result = super().write(vals)
        if "company_id" in vals and self._name in ("product.product", "product.template"):
            self.env["flupos.catalog.event"]._record_change(full=True)
        elif self._flupos_fields is None or self._flupos_fields.intersection(vals):
            self._flupos_change()
        return result

    def unlink(self):
        self._flupos_change(removed=True)
        return super().unlink()


class PosConfig(models.Model):
    _name = "pos.config"
    _inherit = ["pos.config", "flupos.catalog.source"]

    @api.model
    def flupos_catalog_changes(self, config_id, after=None):
        config = self.browse(config_id).exists()
        config.ensure_one()
        config.check_access("read")
        if not self.env.user.has_group("point_of_sale.group_pos_user"):
            raise AccessError(self.env._("Point of Sale access is required."))

        if after is not None and (type(after) is not int or after < 0):
            raise ValueError("Invalid catalogue cursor")
        company = config.company_id.id
        dbname = self.env.cr.dbname
        with sql_db.db_connect(dbname).cursor() as cursor:
            cursor.execute(f"LISTEN {catalog_channel(dbname)}")
            cursor.commit()

            def changes():
                cursor.execute("SELECT id FROM flupos_catalog_event ORDER BY id LIMIT 1")
                first = cursor.fetchone()
                oldest = first[0] if first else None
                cursor.execute("SELECT id FROM flupos_catalog_event ORDER BY id DESC LIMIT 1")
                last = cursor.fetchone()
                newest = last[0] if last else 0
                if after is None or after > newest or (oldest and after < oldest - 1):
                    return {"cursor": newest, "full": True, "session": True, "products": [], "stock": []}
                if after == newest:
                    return {"cursor": newest, "full": False, "session": False, "products": [], "stock": []}
                cursor.execute(
                    "SELECT payload FROM flupos_catalog_event WHERE id > %s ORDER BY id LIMIT 201",
                    (after,),
                )
                events = [row[0] for row in cursor.fetchall()]
                products = {product for event in events for product in event["products"]}
                stock = {product for event in events for product in event.get("stock", [])} - products
                full = len(events) > 200 or len(products) + len(stock) > 200 or any(event["full"] for event in events)
                return {
                    "cursor": newest,
                    "full": full,
                    "session": full or any(event["session"] for event in events),
                    "products": [] if full else sorted(products),
                    "stock": [] if full else sorted(stock),
                }

            try:
                result = changes()
                cursor.commit()
                if after == result["cursor"] and not result["full"]:
                    if select.select([cursor._cnx], [], [], 22)[0]:
                        cursor._cnx.poll()
                    result = changes()
                # Apply the caller's normal product record rules before
                # disclosing product IDs. Values are read separately via JSON-2.
                ids = result["products"] + result["stock"]
                if ids:
                    env = api.Environment(cursor, self.env.uid, {
                        "active_test": False, "allowed_company_ids": [company],
                    })
                    visible = set(env["product.product"].search([("id", "in", ids)]).ids)
                    for key in ("products", "stock"):
                        result[key] = [product for product in result[key] if product in visible]
                return result
            finally:
                cursor.rollback()
                cursor.execute(f"UNLISTEN {catalog_channel(dbname)}")
                cursor.commit()


class ProductTemplate(models.Model):
    _name = "product.template"
    _inherit = ["product.template", "flupos.catalog.source"]
    _flupos_fields = {
        "name", "list_price", "standard_price", "taxes_id", "pos_categ_ids",
        "pos_sequence", "is_favorite",
        "tracking", "to_weight", "uom_id", "type", "categ_id", "default_code",
        "barcode", "attribute_line_ids", "image_1920", "is_storable",
        "available_in_pos", "sale_ok", "active", "company_id",
    }

    def _flupos_change(self, *, removed=False):
        variants = self.with_context(active_test=False).product_variant_ids
        self.env["flupos.catalog.event"]._record_change(variants.ids, full=removed)


class ProductProduct(models.Model):
    _name = "product.product"
    _inherit = ["product.product", "flupos.catalog.source"]
    _flupos_fields = ProductTemplate._flupos_fields | {
        "lst_price", "image_variant_1920", "product_template_attribute_value_ids",
    }

    def _flupos_change(self, *, removed=False):
        self.env["flupos.catalog.event"]._record_change(self.ids, full=removed)


class StockQuant(models.Model):
    _name = "stock.quant"
    _inherit = ["stock.quant", "flupos.catalog.source"]
    _flupos_fields = {"quantity", "location_id", "company_id", "product_id"}

    def write(self, vals):
        if "product_id" in vals:
            self._flupos_change()
        return super().write(vals)

    def _flupos_change(self, *, removed=False):
        self.env["flupos.catalog.event"]._record_change(stock=self.product_id.ids)


class PricelistItem(models.Model):
    _name = "product.pricelist.item"
    _inherit = ["product.pricelist.item", "flupos.catalog.source"]


class Pricelist(models.Model):
    _name = "product.pricelist"
    _inherit = ["product.pricelist", "flupos.catalog.source"]


class PosCategory(models.Model):
    _name = "pos.category"
    _inherit = ["pos.category", "flupos.catalog.source"]


class ProductCategory(models.Model):
    _name = "product.category"
    _inherit = ["product.category", "flupos.catalog.source"]


class AccountTax(models.Model):
    _name = "account.tax"
    _inherit = ["account.tax", "flupos.catalog.source"]


class ProductUnit(models.Model):
    _name = "uom.uom"
    _inherit = ["uom.uom", "flupos.catalog.source"]
