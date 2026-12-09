# FluPos Session Guard

Odoo 19 addon required to synchronize FluPos sales safely. Depends on
`point_of_sale`; it does not require Print Master or a printer agent.

Copy this directory into an Odoo addons path, restart Odoo, update the apps
list and install **FluPos Session Guard** in the intended database. For an
existing installation, upgrade the module in that database after deploying
the new source. Back up the database before upgrading.

The guard validates and locks the original POS session in the transaction
that records the sale. It rejects closed or mismatched sessions and applies
the caller's Odoo permissions. Catalog events support incremental updates
and recovery after disconnection; the app retains unsent sales locally.

The original code is licensed under GNU AGPL version 3 only
(`AGPL-3.0-only`). See LICENSE. Dependencies retain their own licenses.
Distribute the corresponding source with modifications and satisfy section
13 when offering a modified version for network interaction.
