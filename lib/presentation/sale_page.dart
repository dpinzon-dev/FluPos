import 'dart:async';

import 'package:flu_pos/presentation/checkout/numeric_keypad.dart';
import 'package:flutter/material.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';
import 'package:flu_pos/presentation/orders/pending_uploads_page.dart';
import 'package:flu_pos/domain/catalog_navigation.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/application/ticket_history.dart';
import 'package:flu_pos/presentation/connection/connection_page.dart';
import 'package:flu_pos/presentation/catalog/scanner_page.dart';
import 'package:flu_pos/presentation/catalog/product_tile_assets.dart';
import 'package:flu_pos/presentation/catalog/cached_product_image.dart';
import 'package:flu_pos/presentation/checkout/customer_picker.dart';
import 'package:flu_pos/presentation/checkout/payment_page.dart';
import 'package:flu_pos/presentation/checkout/receipt_page.dart';
import 'package:flu_pos/presentation/orders/order_history_page.dart';
import 'package:flu_pos/presentation/settings/settings_page.dart';
import 'package:flu_pos/data/odoo.dart' show SessionClosed;
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/app_theme.dart';
import 'package:flu_pos/presentation/top_notice.dart';
import 'package:flu_pos/presentation/checkout/payable_total.dart';
import 'package:flu_pos/presentation/checkout/quick_add_sheet.dart';

class SalePage extends StatefulWidget {
  const SalePage({super.key, required this.register});
  final Register register;
  @override
  State<SalePage> createState() => _SalePageState();
}

class _SalePageState extends State<SalePage> {
  int tab = 0;
  int? category;
  String ticketSearch = '';
  bool showReconciliation = false;
  bool editingCartPrice = false;
  final searchController = TextEditingController();
  Register get register => widget.register;
  Catalog get catalog => register.catalog!;
  late TicketHistory _ticketHistory;
  Timer? _ticketSearchTimer;
  int _seenTicketRevision = -1;
  bool _ticketsStarted = false;
  bool _receiptOpen = false;

  @override
  void initState() {
    super.initState();
    _bindHistory();
  }

  void _bindHistory() {
    _ticketHistory = TicketHistory(register.ticketPage)
      ..addListener(_ticketsChanged);
    register.addListener(_registerChanged);
    _seenTicketRevision = -1;
    _ticketsStarted = false;
  }

  @override
  void didUpdateWidget(covariant SalePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.register, register)) {
      oldWidget.register.removeListener(_registerChanged);
      _ticketHistory.removeListener(_ticketsChanged);
      _ticketHistory.dispose();
      _ticketSearchTimer?.cancel();
      _bindHistory();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && tab == 2) _loadTickets();
      });
    }
  }

  void _ticketsChanged() {
    if (mounted) setState(() {});
  }

  void _registerChanged() {
    if (mounted &&
        tab == 2 &&
        !_receiptOpen &&
        !register.busy &&
        !register.saving) {
      _loadTickets();
    }
  }

  void _loadTickets({bool force = false}) {
    if (_receiptOpen ||
        (!force &&
            _ticketsStarted &&
            _seenTicketRevision == register.ticketRevision &&
            _ticketHistory.query == ticketSearch &&
            _ticketHistory.reconcile == showReconciliation)) {
      return;
    }
    _ticketsStarted = true;
    _seenTicketRevision = register.ticketRevision;
    unawaited(
      _ticketHistory.reset(query: ticketSearch, reconcile: showReconciliation),
    );
  }

  void _selectTab(int value) {
    if (value != 2) _ticketSearchTimer?.cancel();
    setState(() => tab = value);
    if (value == 2) _loadTickets();
  }

  @override
  void dispose() {
    _ticketSearchTimer?.cancel();
    register.removeListener(_registerChanged);
    _ticketHistory.removeListener(_ticketsChanged);
    _ticketHistory.dispose();
    searchController.dispose();
    super.dispose();
  }

  void message(Object text) {
    showTopNotice(context, context.tr(text.toString()));
  }

  void showPendingUploads() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PendingUploadsPage(register: register, onViewReceipt: showReceipt),
      ),
    );
  }

  Future<void> customers() async {
    final selected = await showModalBottomSheet<PosRecord>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => CustomerPicker(register: register),
    );
    if (mounted && selected != null) {
      register.selectCustomer(selected.isEmpty ? null : selected);
    }
  }

  void showReceipt(
    PosRecord order, {
    String? reference,
    bool confirmation = false,
    bool cashPayment = false,
  }) {
    _receiptOpen = true;
    final receipt = Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReceiptPage(
          catalog: catalog,
          order: order,
          reference: reference,
          confirmation: confirmation,
          cashPayment: cashPayment,
          onNewOrder: confirmation ? () => setState(() => tab = 0) : null,
          symbol: register.showCurrencySymbol,
          printer: register.printer,
          preparePrint: register.ticketForPrint,
        ),
      ),
    );
    receipt.whenComplete(() {
      if (!mounted) return;
      _receiptOpen = false;
      if (tab == 2) _loadTickets();
    });
  }

  Future<void> removeLine(PosRecord product, {QuickSaleLine? quickItem}) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Eliminar producto')),
        content: Text(
          context
              .tr('¿Estás seguro de que deseas eliminar {product} del carrito?')
              .replaceFirst('{product}', product['display_name'] as String),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Eliminar')),
          ),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    if (quickItem == null) {
      register.removeProduct(product['id'] as int);
    } else {
      register.removeQuickItem(quickItem);
    }
  }

  Future<void> quickAdd(PosRecord product) async {
    final snapshot = catalog;
    final draft = register.activeOrder;
    final item = await showModalBottomSheet<QuickSaleLine>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => QuickAddSheet(
        catalog: snapshot,
        product: product,
        leftHanded: register.leftHanded,
        symbol: register.showCurrencySymbol,
      ),
    );
    if (mounted &&
        item != null &&
        catalog.config == snapshot.config &&
        register.activeOrder == draft) {
      register.addQuickItem(item);
    }
  }

  String quantityLabel(num quantity) => catalog.formatInput(
    quantity.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), ''),
  );

  Future<bool> editWeight(
    PosRecord product, {
    bool adding = false,
    bool scanned = false,
  }) async {
    final snapshot = register.pricingCatalog(
      register.saleCatalog.withScannedProducts([product]),
    );
    final order = register.activeOrder;
    final id = product['id'] as int;
    final unit = (product['uom_id'] as List?)?.last.toString() ?? '';
    final current = register.cart[id];
    final now = DateTime.now();
    final rounding = number(product['uom_rounding']);
    final increment = rounding > 0 ? rounding : weightPriceStep(product, 1);
    final priceIncrement = weightPriceStep(product, register.weightGrams);
    final defaultWeight = adding ? weightInSaleUnit(product, 1000) : null;
    try {
      final price =
          order.manualPrices[id] ??
          snapshot.unitPrice(product, current ?? 1, now);
      final discount = order.discounts[id] ?? 0;
      final discountedPrice = price * (1 - discount / 100);
      final byPrice = register.weightByPrice && discountedPrice > 0;
      double weight(double value) {
        if (value == 0 && defaultWeight != null) return defaultWeight;
        return byPrice
            ? weightForPrice(
                value,
                snapshot.scaleUnitPrice(product, manualPrice: discountedPrice),
                priceIncrement,
              )
            : roundQuantity(value, increment);
      }

      final initial = current == null || adding
          ? ''
          : byPrice
          ? snapshot
                .quote(
                  {id: current},
                  now,
                  manualPrices: order.manualPrices,
                  discounts: order.discounts,
                )
                .total
                .toStringAsFixed(snapshot.inputDecimals)
          : current.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');
      final value = await showModalBottomSheet<double>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => NumericEntrySheet(
          productName: product['display_name'] as String,
          title: context.tr(
            byPrice
                ? 'Peso por precio total'
                : adding
                ? 'Agregar peso'
                : 'Editar peso',
          ),
          unit: byPrice ? snapshot.currency : unit,
          decimals: byPrice ? snapshot.inputDecimals : 6,
          bottomKeys: byPrice
              ? snapshot.currencyFormat.keypad(snapshot.decimals)
              : const [',', '0', '00'],
          decimalKey: byPrice ? snapshot.currencyFormat.decimalSeparator : ',',
          format: byPrice
              ? snapshot.currencyFormat.format
              : snapshot.formatInput,
          initial: initial,
          allowZero: defaultWeight != null,
          emptyAsZero: defaultWeight != null,
          preview: (value) {
            final quantity = weight(value);
            if (quantity <= 0) {
              throw const FormatException(
                'El peso es menor que el mínimo de la unidad.',
              );
            }
            final total = snapshot
                .quote(
                  {id: quantity},
                  now,
                  manualPrices: order.manualPrices,
                  discounts: order.discounts,
                )
                .total;
            return '${quantityLabel(quantity)} $unit · ${register.money(total)}';
          },
        ),
      );
      if (!mounted ||
          value == null ||
          !identical(order, register.activeOrder) ||
          snapshot.config != catalog.config ||
          (scanned && snapshot.session != catalog.session) ||
          register.saving) {
        return false;
      }
      final entered = weight(value);
      if (scanned) return register.addScannedProduct(product, weight: entered);
      register.setWeight(
        id,
        adding ? number(current) + entered : entered,
        preserveMinimum: adding,
      );
      return true;
    } on FormatException catch (error) {
      if (mounted) message(error.message);
      return false;
    }
  }

  Future<void> chooseOrder() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => ListenableBuilder(
        listenable: register,
        builder: (context, _) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(title: Text(sheet.tr('Órdenes activas'))),
              for (final order in register.activeOrders)
                ListTile(
                  selected: order.id == register.activeOrderId,
                  leading: Icon(
                    order.id == register.activeOrderId
                        ? Icons.check_circle
                        : Icons.receipt_long_outlined,
                  ),
                  title: Text(
                    sheet.tr('Orden {id}').replaceFirst('{id}', '${order.id}'),
                  ),
                  subtitle: Text(
                    '${catalog.customers.where((row) => row['id'] == order.customerId).firstOrNull?['name'] ?? sheet.tr('Sin cliente')} · ${sheet.tr('{count} productos').replaceFirst('{count}', '${order.items.length + order.quickItems.length}')}',
                  ),
                  onTap: register.saving
                      ? null
                      : () {
                          register.switchOrder(order.id);
                          Navigator.pop(sheet);
                        },
                  trailing: IconButton(
                    tooltip: sheet.tr('Descartar orden'),
                    icon: const Icon(Icons.delete_outline),
                    color: Theme.of(context).colorScheme.error,
                    onPressed: register.saving
                        ? null
                        : () async {
                            final confirmed = await showDialog<bool>(
                              context: context,
                              builder: (dialog) => AlertDialog(
                                title: Text(
                                  dialog
                                      .tr('¿Descartar la orden {id}?')
                                      .replaceFirst('{id}', '${order.id}'),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialog, false),
                                    child: Text(dialog.tr('Cancelar')),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(dialog, true),
                                    child: Text(dialog.tr('Descartar')),
                                  ),
                                ],
                              ),
                            );
                            if (confirmed == true && mounted) {
                              register.discardOrder(order.id);
                            }
                          },
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.add),
                title: Text(sheet.tr('Nueva orden')),
                onTap: register.saving
                    ? null
                    : () {
                        register.newOrder();
                        Navigator.pop(sheet);
                        if (mounted) setState(() => tab = 0);
                      },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> pay() async {
    if (register.saving) return;
    final snapshot = catalog;
    final time = DateTime.now();
    final partner = register.customer?['id'] as int?;
    try {
      final acceptedClosed = register.sessionClosed;
      if (acceptedClosed && !await confirmClosedSale()) return;
      if (!mounted) return;
      final quote = register.quote(snapshot, time);
      final payment = await Navigator.of(context).push<List<PaymentPart>>(
        MaterialPageRoute(
          builder: (_) => PaymentPage(
            catalog: snapshot,
            quote: quote,
            backspace: register.backspace,
            symbol: register.showCurrencySymbol,
          ),
        ),
      );
      if (!mounted || payment == null) return;
      final method = payment.first.method;
      Future<PosRecord?> save({required bool withoutSession}) =>
          register.checkout(
            snapshot,
            quote,
            method,
            partner,
            payments: payment,
            acceptClosedSession: withoutSession,
          );
      PosRecord? order;
      try {
        order = await save(withoutSession: acceptedClosed);
      } on SessionClosed {
        if (!mounted ||
            acceptedClosed ||
            !register.sessionClosed ||
            catalog.session != snapshot.session ||
            catalog.config != snapshot.config) {
          rethrow;
        }
        if (!await confirmClosedSale() || !mounted) return;
        order = await save(withoutSession: true);
      }
      if (mounted && order != null) {
        searchController.clear();
        setState(() => tab = 2);
        showReceipt(
          order,
          confirmation: true,
          cashPayment: payment.any((p) => p.method['type'] == 'cash'),
        );
      }
    } catch (error) {
      if (mounted) message(error);
    }
  }

  Future<bool> confirmClosedSale() async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(dialog.tr('Vender sin caja abierta')),
          content: Text(dialog.tr(Register.closedSaleWarning)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(dialog.tr('Cancelar')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(dialog.tr('Continuar al cobro')),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> reconcileTicket(PosRecord row, {required bool send}) async {
    final order = row['order'] as PosRecord;
    final title = send
        ? 'Agregar a la caja actual'
        : 'Descartar sincronización';
    final detail = !send
        ? 'El ticket quedará en este dispositivo y se descartará su envío a Odoo.'
        : soldWithoutSession(order)
        ? 'Se usará la fecha y hora de la compra si todavía es el mismo día.'
        : 'Odoo registrará la venta con la fecha y hora de la sincronización.';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.tr(title)),
        content: Text(dialog.tr(detail)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(dialog.tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.tr(title)),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    try {
      final uuid = row['uuid'] as String;
      if (send) {
        await register.reconcileSale(uuid);
      } else {
        final discarded = await register.discardPendingUpload(uuid);
        if (mounted && discarded) message(Register.uploadDiscardedNotice);
      }
    } catch (error) {
      if (mounted) message(error);
    }
  }

  Widget scannerButton() => IconButton(
    tooltip: context.tr('Escanear código'),
    icon: const Icon(Icons.qr_code_scanner),
    onPressed: register.saving
        ? null
        : () => Navigator.of(context)
              .push<bool>(
                MaterialPageRoute<bool>(
                  builder: (_) => ScannerPage(
                    register: register,
                    onWeightedProduct: (product) =>
                        editWeight(product, adding: true, scanned: true),
                  ),
                ),
              )
              .then((backToCart) {
                if (mounted && backToCart == true) setState(() => tab = 1);
              }),
  );

  @override
  Widget build(BuildContext context) {
    final saleProducts = register.saleCatalog.products;
    final count = register.cart.entries.fold<int>(
      register.quickItems.fold<int>(0, (total, item) => total + item.quantity),
      (total, line) =>
          total +
          (saleProducts.any(
                (p) => p['id'] == line.key && p['to_weight'] == true,
              )
              ? 1
              : line.value.toInt()),
    );
    final tabs = register.leftHanded ? const [1, 0, 2] : const [2, 0, 1];
    final destinations = [
      NavigationDestination(
        icon: const Icon(Icons.grid_view_rounded),
        label: context.tr('Productos'),
      ),
      NavigationDestination(
        icon: Badge.count(
          count: count,
          isLabelVisible: count > 0,
          child: const Icon(Icons.shopping_basket_outlined),
        ),
        label: context.tr('Carrito'),
      ),
      NavigationDestination(
        icon: Badge.count(
          count: register.pending,
          isLabelVisible: register.pending > 0,
          child: const Icon(Icons.receipt_long_outlined),
        ),
        label: context.tr('Pedidos'),
      ),
    ];
    return CatalogImageScope(
      loader: register.catalogImages,
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'FluPos',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                catalog.data['name'] as String,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: context.tr('Órdenes activas'),
              icon: const Icon(Icons.layers_outlined),
              onPressed: register.saving ? null : chooseOrder,
            ),
            IconButton(
              tooltip: context.tr('Envíos pendientes'),
              onPressed: showPendingUploads,
              color: Theme.of(context).colorScheme.primary,
              icon: Badge.count(
                count: register.pending,
                isLabelVisible: register.pending > 0,
                child: Icon(
                  register.connected
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_off_outlined,
                  semanticLabel: context.tr(
                    register.connected ? 'Con conexión' : 'Sin conexión',
                  ),
                ),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: context.tr('Opciones de caja'),
              onSelected: (action) {
                if (action == 'refresh') {
                  register.sync(refresh: true);
                } else if (action == 'settings') {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SettingsPage(register: register),
                    ),
                  );
                } else if (action == 'logout') {
                  signOut();
                } else {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ConnectionPage(register: register),
                    ),
                  );
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'refresh',
                  enabled: !register.busy,
                  child: Text(context.tr('Actualizar catálogo')),
                ),
                PopupMenuItem(
                  value: 'settings',
                  child: Text(context.tr('Configuración')),
                ),
                PopupMenuItem(
                  value: 'key',
                  child: Text(context.tr('Cambiar caja o iniciar sesión')),
                ),
                PopupMenuItem(
                  value: 'logout',
                  enabled: !register.saving,
                  child: Text(context.tr('Cerrar sesión')),
                ),
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            if (register.busy || register.saving)
              const LinearProgressIndicator(minHeight: 2),
            if (register.checkoutStage case final stage?)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Text(context.tr(stage)),
              ),
            if (register.sessionClosed) warning(Register.closedSaleWarning),
            if (register.reconciliationOrders.isNotEmpty)
              warning(
                'Hay ventas por conciliar. Toca aquí para revisarlas.',
                onTap: () {
                  _ticketSearchTimer?.cancel();
                  setState(() {
                    ticketSearch = '';
                    showReconciliation = true;
                    tab = 2;
                  });
                  _loadTickets(force: true);
                },
              ),
            if (register.hasUnsentClosedSessionRefunds)
              warning(Register.localOnlyWarning),
            if (register.status != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    context.tr(register.status!),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            Expanded(
              child: switch (tab) {
                0 => products(),
                1 => basket(),
                _ => orders(),
              },
            ),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tabs.indexOf(tab),
          onDestinationSelected: (index) => _selectTab(tabs[index]),
          destinations: [for (final index in tabs) destinations[index]],
        ),
      ),
    );
  }

  Widget warning(String text, {VoidCallback? onTap}) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.errorContainer,
      child: ListTile(
        onTap: onTap,
        dense: true,
        leading: Icon(
          Icons.warning_amber_rounded,
          color: colors.onErrorContainer,
        ),
        title: Text(
          context.tr(text),
          style: TextStyle(color: colors.onErrorContainer),
        ),
      ),
    );
  }

  Future<void> signOut() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Cerrar sesión')),
        content: Text(
          context.tr(
            'Los pedidos y carritos locales estarán disponibles cuando vuelvas a conectar esta cuenta y caja.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Cerrar sesión')),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    try {
      await register.signOut();
    } catch (error) {
      if (mounted) message(error);
    }
  }

  Widget products() {
    final query = searchController.text.trim().toLowerCase();
    final pricing = register.pricingCatalog(catalog);
    final navigation = CatalogNavigation(
      catalog.categories,
      ids(catalog.data['available_categories'] ?? []),
    );
    final path = navigation.path(category);
    final selected = path.lastOrNull;
    final subcategories = [
      for (final parent in path) navigation.children(parent).toList(),
    ];
    final searchResult = query.isEmpty
        ? null
        : navigation.searchProducts(catalog, category: selected, search: query);
    final groups = navigation.productGroups(
      catalog,
      category: selected,
      search: query,
      result: searchResult,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (register.leftHanded) scannerButton(),
              Expanded(
                child: TextField(
                  controller: searchController,
                  onChanged: (value) => setState(() {
                    if (value.trim().isNotEmpty) category = null;
                  }),
                  decoration: InputDecoration(
                    labelText: context.tr(
                      'Buscar por nombre, referencia o código',
                    ),
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: searchController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: context.tr('Borrar búsqueda'),
                            onPressed: () => setState(searchController.clear),
                            icon: const Icon(Icons.clear),
                          ),
                  ),
                ),
              ),
              if (!register.leftHanded) scannerButton(),
            ],
          ),
          const SizedBox(height: 8),
          if (searchResult != null && searchResult.suggestions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.tr('¿Quisiste decir…?')),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final suggestion in searchResult.suggestions)
                        ActionChip(
                          avatar: const Icon(Icons.spellcheck, size: 18),
                          label: Text(
                            suggestion.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => setState(() {
                            category = null;
                            searchController.value = TextEditingValue(
                              text: suggestion.query,
                              selection: TextSelection.collapsed(
                                offset: suggestion.query.length,
                              ),
                            );
                          }),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 8.0;
                final width = constraints.maxWidth;
                final columns = (width / 220).ceil().clamp(1, 20);
                final tileWidth = (width - spacing * (columns - 1)) / columns;
                return CustomScrollView(
                  semanticChildCount: groups.fold<int>(
                    0,
                    (count, group) => count + group.length,
                  ),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 2,
                            children: [
                              categoryChip(
                                context.tr('Todos'),
                                null,
                                active: selected == null,
                              ),
                              for (final row in navigation.children(null))
                                categoryChip(
                                  row['name'] as String,
                                  row['id'] as int,
                                  colorIndex: row['color'],
                                  image: row['image_128'],
                                  active: path.firstOrNull == row['id'],
                                ),
                            ],
                          ),
                          for (final level in subcategories.where(
                            (level) => level.isNotEmpty,
                          )) ...[
                            const Divider(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 2,
                              children: [
                                for (final row in level)
                                  categoryChip(
                                    row['name'] as String,
                                    row['id'] as int,
                                    colorIndex: row['color'],
                                    image: row['image_128'],
                                    active: path.skip(1).contains(row['id']),
                                    parent: relation(row['parent_id']),
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                    if (groups.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Text(
                            context.tr('No hay productos para esta búsqueda.'),
                          ),
                        ),
                      )
                    else
                      for (final group in groups) ...[
                        if (group != groups.first)
                          const SliverToBoxAdapter(
                            child: SizedBox(height: spacing),
                          ),
                        SliverGrid.builder(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisExtent:
                                    tileWidth +
                                    102 *
                                        MediaQuery.textScalerOf(
                                          context,
                                        ).scale(1),
                                mainAxisSpacing: spacing,
                                crossAxisSpacing: spacing,
                              ),
                          itemCount: group.length,
                          itemBuilder: (context, index) =>
                              productTile(group[index], pricing),
                        ),
                      ],
                  ],
                );
              },
            ),
          ),
          if (!register.activeOrder.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => setState(() => tab = 1),
                  icon: const Icon(Icons.shopping_basket_outlined),
                  label: Text(context.tr('Ver carrito')),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget productTile(PosRecord product, Catalog pricing) {
    final id = product['id'] as int;
    final count =
        (register.cart[id] ?? 0) +
        register.quickItems
            .where((item) => item.productId == id)
            .fold<int>(0, (total, item) => total + item.quantity);
    String? price;
    if (product['unsupported'] == false) {
      try {
        final quote = pricing.quote({id: 1}, DateTime.now());
        if (quote.total >= 0) price = register.money(quote.total);
      } on FormatException {
        // Incompatible rules remain visible in the catalogue.
      }
    }
    final stock = product['qty_available'];
    return ProductTile(
      productId: id,
      colorHex: product['color_hex'],
      name: product['display_name'] as String,
      image: product['image_128'],
      price: price,
      stock: stock is num
          ? catalog.formatInput(
              stock.toString().replaceFirst(RegExp(r'\.0$'), ''),
            )
          : null,
      cartQuantity: count == 0 ? null : '×${quantityLabel(count)}',
      weighted: product['to_weight'] == true,
      onTap: price == null
          ? null
          : () => product['to_weight'] == true
                ? editWeight(product, adding: true)
                : register.quantity(id, 1),
    );
  }

  Widget categoryChip(
    String name,
    int? id, {
    Object? colorIndex,
    Object? image,
    required bool active,
    int? parent,
  }) {
    final color = categoryColor(colorIndex);
    final foreground = color == null
        ? null
        : color.computeLuminance() > .179
        ? Colors.black
        : Colors.white;
    return ChoiceChip(
      label: Text(name),
      avatar: register.showCategoryImages && hasProductImage(image)
          ? ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: productImage(
                image,
                showPlaceholder: false,
                priority: true,
              ),
            )
          : null,
      backgroundColor: color,
      selectedColor: color,
      labelStyle: foreground == null ? null : TextStyle(color: foreground),
      checkmarkColor: foreground,
      side: foreground == null
          ? null
          : active
          ? BorderSide(color: foreground, width: 2)
          : BorderSide.none,
      selected: active,
      onSelected: (selected) =>
          setState(() => category = selected ? id : parent),
    );
  }

  Future<void> editCartPrice(
    PosRecord line,
    PosRecord product,
    QuickSaleLine? quickItem,
  ) async {
    if (editingCartPrice || !register.canSell || register.saving) return;
    final snapshot = register.saleCatalog;
    final draft = register.activeOrder;
    final id = product['id'] as int;
    final initial = snapshot
        .priceWithTax(product, number(line['price_unit']))
        .toStringAsFixed(snapshot.decimals);
    editingCartPrice = true;
    try {
      if (!register.canSetPrice) await register.verifyPricePermission(snapshot);
      if (!mounted ||
          !identical(draft, register.activeOrder) ||
          register.catalog?.config != snapshot.config ||
          register.catalog?.session != snapshot.session ||
          !register.canSell ||
          register.saving) {
        return;
      }
      final value = await showModalBottomSheet<double>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => NumericEntrySheet(
          title: context.tr('Cambiar precio unitario'),
          productName: product['display_name'] as String,
          unit: snapshot.currency,
          decimals: snapshot.inputDecimals,
          bottomKeys: snapshot.currencyFormat.keypad(snapshot.decimals),
          format: snapshot.currencyFormat.format,
          initial: initial,
          decimalKey: snapshot.currencyFormat.decimalSeparator,
          allowZero: true,
          preview: (price) {
            final total = roundTo(
              price *
                  number(line['qty']) *
                  (1 - number(line['discount']) / 100),
              snapshot.precision,
            );
            return '${context.tr('Total de la línea')} · ${snapshot.money(total, symbol: register.showCurrencySymbol)}';
          },
        ),
      );
      if (!mounted || value == null || value == double.parse(initial)) return;
      await register.changeCartPrice(
        snapshot,
        draft,
        id,
        value,
        quickItem: quickItem,
      );
    } catch (error) {
      if (mounted) message(error);
    } finally {
      editingCartPrice = false;
    }
  }

  Future<void> choosePricelist() async {
    final snapshot = catalog;
    final draft = register.activeOrder;
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(sheet.tr('Tarifa automática')),
              trailing: draft.manualPricelistId == null
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.pop(sheet, 0),
            ),
            if (register.canSelectPricelist)
              for (final list in snapshot.pricelists)
                ListTile(
                  title: Text(list['name'] as String),
                  trailing: draft.manualPricelistId == list['id']
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(sheet, list['id'] as int),
                ),
          ],
        ),
      ),
    );
    if (!mounted || picked == null) return;
    try {
      await register.selectPricelist(
        snapshot,
        draft,
        picked == 0 ? null : picked,
      );
    } catch (error) {
      if (mounted) message(error);
    }
  }

  String percent(double value) => catalog.formatInput(
    value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), ''),
  );

  Future<void> editDiscount({
    PosRecord? product,
    QuickSaleLine? quickItem,
  }) async {
    final snapshot = catalog;
    final draft = register.activeOrder;
    final id = product?['id'] as int?;
    final current = id == null
        ? draft.orderDiscount
        : quickItem?.discount ?? draft.discounts[id] ?? 0;
    final initial = id == null && current == 0 && register.canDiscountOrder
        ? number(snapshot.data['order_discount_product']?['default'])
        : current;
    final value = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => NumericEntrySheet(
        title: sheet.tr('Porcentaje de descuento'),
        productName:
            product?['display_name'] as String? ?? sheet.tr('Descuento global'),
        unit: '%',
        decimals: 2,
        bottomKeys: const [',', '0', '00'],
        format: snapshot.formatInput,
        initial: initial > 0 ? initial.toStringAsFixed(2) : '',
        allowZero: true,
        emptyAsZero: true,
        preview: (value) {
          if (!validDiscount(value)) {
            throw const FormatException(
              'El descuento debe estar entre 0 y 100%.',
            );
          }
          return '${percent(value)}%';
        },
      ),
    );
    if (!mounted || value == null) return;
    try {
      await register.changeDiscount(
        snapshot,
        draft,
        value,
        productId: id,
        quickItem: quickItem,
      );
    } catch (error) {
      if (mounted) message(error);
    }
  }

  Widget linePrices(
    PosRecord line,
    PosRecord product, {
    QuickSaleLine? quickItem,
  }) {
    final theme = Theme.of(context);
    final grossUnit = catalog.priceWithTax(product, number(line['price_unit']));
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onLongPress: register.saving
                      ? null
                      : () => editCartPrice(line, product, quickItem),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      '${context.tr('Und.')} ${register.money(grossUnit)} × ${quantityLabel(number(line['qty']))}',
                    ),
                  ),
                ),
                if ((register.canDiscountLine && register.canSell) ||
                    number(line['discount']) > 0)
                  TextButton.icon(
                    onPressed: register.saving
                        ? null
                        : () => editDiscount(
                            product: product,
                            quickItem: quickItem,
                          ),
                    icon: const Icon(Icons.percent, size: 18),
                    label: Text(
                      number(line['discount']) > 0
                          ? '${context.tr('Descuento')} · ${percent(number(line['discount']))}%'
                          : context.tr('Descuento'),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  register.money(number(line['price_subtotal_incl'])),
                  textAlign: TextAlign.end,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (product['to_weight'] == true &&
                    weightInSaleUnit(product, 1000) != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: context.tr('Restar 1 kg'),
                        color: Theme.of(context).colorScheme.error,
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed:
                            register.saving ||
                                !register.canSell ||
                                number(line['qty']) <=
                                    register.minimumWeight(
                                          product['id'] as int,
                                        ) +
                                        .000001
                            ? null
                            : () => register.changeWeight(
                                product['id'] as int,
                                -1,
                              ),
                      ),
                      IconButton(
                        tooltip: context.tr('Sumar 1 kg'),
                        color: appAccent(context, AppAccent.cash).foreground,
                        icon: const Icon(Icons.add_circle_outline),
                        onPressed: register.saving || !register.canSell
                            ? null
                            : () => register.changeWeight(
                                product['id'] as int,
                                1,
                              ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget basket() {
    final saleProducts = {
      for (final product in register.saleCatalog.products)
        product['id'] as int: product,
    };
    final items = register.cart;
    final quickItems = register.quickItems;
    final empty = register.activeOrder.isEmpty;
    final quickProduct = register.quickProduct;
    final draft = register.activeOrder;
    final selectedList = register.pricingCatalog(catalog).pricelistId;
    final listName = catalog.pricelists
        .where((list) => list['id'] == selectedList)
        .firstOrNull?['name'];
    final editList =
        (register.canSell &&
            register.canSelectPricelist &&
            catalog.pricelists.length > 1) ||
        draft.manualPricelistId != null;
    final showList =
        editList || (listName is String && selectedList != catalog.pricelistId);
    final showDiscount =
        (register.canDiscountOrder && !empty) || draft.orderDiscount > 0;
    Quote? quote;
    String? error;
    try {
      quote = register.quote(catalog, DateTime.now());
    } catch (e) {
      error = e.toString();
    }
    return Column(
      children: [
        Row(
          children: [
            if (register.leftHanded) scannerButton(),
            Expanded(
              child: ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(
                  register.customer?['name'] as String? ??
                      context.tr('Seleccionar cliente'),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: register.saving ? null : customers,
              ),
            ),
            if (!register.leftHanded) scannerButton(),
          ],
        ),
        if (showList || showDiscount)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: [
                if (showList)
                  ActionChip(
                    avatar: const Icon(Icons.price_change_outlined, size: 18),
                    label: Text(listName as String? ?? context.tr('Tarifa')),
                    tooltip: context.tr('Cambiar tarifa'),
                    onPressed: register.saving || !editList
                        ? null
                        : choosePricelist,
                  ),
                if (showDiscount)
                  ActionChip(
                    avatar: const Icon(Icons.percent, size: 18),
                    label: Text(
                      draft.orderDiscount > 0
                          ? '${context.tr('Descuento global')} · ${percent(draft.orderDiscount)}%'
                          : context.tr('Descuento global'),
                    ),
                    onPressed: register.saving ? null : () => editDiscount(),
                  ),
              ],
            ),
          ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (empty)
                Center(child: Text(context.tr('El carrito está vacío.')))
              else
                ListView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    quickProduct == null ? 0 : 64,
                  ),
                  children: [
                    for (final entry in draft.orderedLines)
                      if (entry.quickIndex case final int index)
                        quickCartLine(
                          quickItems[index],
                          quote?.lines[items.length + index],
                        )
                      else
                        regularCartLine(
                          entry.productId,
                          saleProducts[entry.productId],
                          quote?.lines
                              .where(
                                (line) => line['product_id'] == entry.productId,
                              )
                              .firstOrNull,
                        ),
                  ],
                ),
              if (quickProduct != null &&
                  register.canSetPrice &&
                  register.canSell)
                Positioned(
                  left: register.leftHanded ? 16 : null,
                  right: register.leftHanded ? null : 16,
                  bottom: 6,
                  child: FloatingActionButton(
                    backgroundColor: appAccent(
                      context,
                      AppAccent.cash,
                    ).foreground,
                    foregroundColor: appAccent(
                      context,
                      AppAccent.cash,
                    ).background,
                    tooltip: context.tr('Agregado rápido'),
                    onPressed: register.saving
                        ? null
                        : () => quickAdd(quickProduct),
                    child: const Icon(Icons.add),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            children: [
              if (error != null) Text(error),
              if (!register.canSell)
                Text(
                  context.tr(
                    'Tu usuario de Odoo no tiene permisos para cobrar.',
                  ),
                ),
              if (quote != null && !empty) ...[
                PayableTotal(
                  label: context.tr('Total a pagar'),
                  amount: register.money(
                    catalog.payable(quote, catalog.methods.first),
                  ),
                ),
                const SizedBox(height: 6),
              ],
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed:
                      quote == null ||
                          empty ||
                          register.saving ||
                          !register.canSell
                      ? null
                      : pay,
                  icon: const Icon(Icons.payments_outlined),
                  label: Text(context.tr('Cobrar')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget regularCartLine(int id, PosRecord? product, PosRecord? line) {
    if (product == null) {
      return ListTile(
        title: Text(context.tr('Producto retirado del catálogo')),
        trailing: TextButton(
          onPressed: register.saving
              ? null
              : () => removeLine({'id': id, 'display_name': 'este producto'}),
          child: Text(context.tr('Eliminar')),
        ),
      );
    }
    final quantity = number(register.cart[id]);
    return cartProductCard(
      product,
      line,
      trailing: product['to_weight'] == true
          ? TextButton(
              onPressed: register.saving ? null : () => editWeight(product),
              child: Text(
                '${quantityLabel(quantity)} ${(product['uom_id'] as List?)?.last ?? ''}',
              ),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: context.tr('Quitar una unidad'),
                  color: Theme.of(context).colorScheme.error,
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed:
                      register.saving || !register.canSell || quantity <= 1
                      ? null
                      : () => register.quantity(id, -1),
                ),
                Text('${register.cart[id]}'),
                IconButton(
                  tooltip: context.tr('Añadir una unidad'),
                  color: appAccent(context, AppAccent.cash).foreground,
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: register.saving || !register.canSell
                      ? null
                      : () => register.quantity(id, 1),
                ),
              ],
            ),
    );
  }

  Widget quickCartLine(QuickSaleLine item, PosRecord? line) {
    final product =
        catalog.products.where((p) => p['id'] == item.productId).firstOrNull ??
        {
          'id': item.productId,
          'display_name': context.tr('Producto retirado del catálogo'),
        };
    return cartProductCard(
      product,
      line,
      quickItem: item,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: context.tr('Quitar una unidad'),
            color: Theme.of(context).colorScheme.error,
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: register.saving || item.quantity <= 1
                ? null
                : () => register.quickQuantity(item, -1),
          ),
          Text('${item.quantity}'),
          IconButton(
            tooltip: context.tr('Añadir una unidad'),
            color: appAccent(context, AppAccent.cash).foreground,
            icon: const Icon(Icons.add_circle_outline),
            onPressed: register.saving
                ? null
                : () => register.quickQuantity(item, 1),
          ),
        ],
      ),
    );
  }

  Widget cartProductCard(
    PosRecord product,
    PosRecord? line, {
    required Widget trailing,
    QuickSaleLine? quickItem,
  }) => Card.outlined(
    margin: const EdgeInsets.only(bottom: 8),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(
        color: Theme.of(context).colorScheme.outline,
        width: 1.2,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: IconButton(
            tooltip: context.tr('Eliminar producto'),
            color: Theme.of(context).colorScheme.error,
            icon: const Icon(Icons.delete_outline),
            onPressed: register.saving
                ? null
                : () => removeLine(product, quickItem: quickItem),
          ),
          title: Text(product['display_name'] as String),
          trailing: trailing,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (register.showCartImages) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox.square(
                      dimension: 64,
                      child: productImage(
                        product['image_128'],
                        name: product['display_name'] as String,
                        productId: product['id'] as int,
                        colorHex: product['color_hex'],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: line == null
                    ? Text(context.tr('Revisa el precio'))
                    : linePrices(line, product, quickItem: quickItem),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget orders() {
    final query = ticketSearch.trim().toLowerCase();
    final matching = _ticketHistory.rows;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: TextFormField(
            key: ValueKey(showReconciliation),
            initialValue: ticketSearch,
            onChanged: (value) {
              setState(() => ticketSearch = value);
              _ticketSearchTimer?.cancel();
              _ticketSearchTimer = Timer(const Duration(milliseconds: 250), () {
                if (mounted) _loadTickets(force: true);
              });
            },
            decoration: InputDecoration(
              labelText: context.tr('Buscar por número de ticket'),
              prefixIcon: const Icon(Icons.search),
            ),
          ),
        ),
        if (showReconciliation || register.reconciliationOrders.isNotEmpty)
          FilterChip(
            label: Text(context.tr('Por conciliar')),
            selected: showReconciliation,
            onSelected: (value) {
              _ticketSearchTimer?.cancel();
              setState(() => showReconciliation = value);
              _loadTickets(force: true);
            },
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: showPendingUploads,
                icon: const Icon(Icons.cloud_upload_outlined),
                label: Text(
                  context
                      .tr('Envíos pendientes ({count})')
                      .replaceFirst('{count}', '${register.pending}'),
                ),
              ),
              OutlinedButton.icon(
                onPressed: register.busy
                    ? null
                    : () => register.sync(retry: true),
                icon: const Icon(Icons.sync),
                label: Text(context.tr('Sincronizar')),
              ),
            ],
          ),
        ),
        TextButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => OrderHistoryPage(
                register: register,
                ticket: query.isEmpty ? null : ticketSearch.trim(),
              ),
            ),
          ),
          icon: const Icon(Icons.history),
          label: Text(
            context.tr(
              query.isEmpty ? 'Pedidos de Odoo' : 'Buscar ticket en Odoo',
            ),
          ),
        ),
        Expanded(
          child:
              matching.isEmpty &&
                  (_ticketHistory.loading || _ticketHistory.error != null)
              ? Center(child: _ticketFooter())
              : matching.isEmpty
              ? Center(
                  child: Text(
                    context.tr(
                      query.isEmpty && showReconciliation
                          ? 'No hay ventas por conciliar.'
                          : query.isEmpty
                          ? 'Todavía no hay ventas.'
                          : 'No hay tickets locales que coincidan.',
                    ),
                  ),
                )
              : NotificationListener<ScrollNotification>(
                  onNotification: (event) {
                    if (event is ScrollUpdateNotification &&
                        (event.scrollDelta ?? 0) > 0 &&
                        event.depth == 0 &&
                        event.metrics.extentAfter < 400 &&
                        _ticketHistory.error == null) {
                      unawaited(_ticketHistory.loadMore());
                    }
                    return false;
                  },
                  child: ListView.separated(
                    key: ValueKey(
                      '${_ticketHistory.query}:${_ticketHistory.reconcile}',
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount:
                        matching.length +
                        (_ticketHistory.hasMore || _ticketHistory.error != null
                            ? 1
                            : 0),
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      if (index == matching.length) return _ticketFooter();
                      final row = matching[index];
                      final order = row['order'] as PosRecord;
                      final remoteCode = order['pos_reference'] is String
                          ? order['pos_reference'] as String
                          : row['remote'] as String?;
                      final localCode = order['receipt_local_code'] as String;
                      final reconcile = needsReconciliation(row);
                      final state = row['remote'] != null
                          ? 'Sincronizado'
                          : reconcile
                          ? 'Por conciliar'
                          : row['blocked'] == reconciliationDiscarded ||
                                row['blocked'] == 2
                          ? 'Sin sincronizar · Solo local'
                          : row['blocked'] == 1
                          ? 'Revisar'
                          : 'Pendiente';
                      final date = DateTime.parse('${row['date']}Z').toLocal();
                      return Card(
                        child: ExpansionTile(
                          leading: Icon(
                            row['remote'] == null
                                ? Icons.schedule
                                : Icons.check_circle_outline,
                          ),
                          title: Text(remoteCode ?? localCode),
                          subtitle: Text(
                            '${context.tr(state)} · ${MaterialLocalizations.of(context).formatShortDate(date)} '
                            '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(date))}'
                            '${remoteCode != null ? '\n$localCode' : ''}',
                          ),
                          children: [
                            if (reconcile) ...[
                              TextButton.icon(
                                onPressed:
                                    register.busy || register.sessionClosed
                                    ? null
                                    : () => reconcileTicket(row, send: true),
                                icon: const Icon(Icons.move_to_inbox_outlined),
                                label: Text(
                                  context.tr('Agregar a la caja actual'),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: register.busy
                                    ? null
                                    : () => reconcileTicket(row, send: false),
                                icon: const Icon(Icons.block_outlined),
                                label: Text(
                                  context.tr('Descartar sincronización'),
                                ),
                              ),
                            ],
                            TextButton.icon(
                              onPressed: () => showReceipt(
                                order,
                                reference: row['remote'] as String?,
                              ),
                              icon: const Icon(Icons.receipt_long_outlined),
                              label: Text(context.tr('Ver e imprimir recibo')),
                            ),
                            if (!reconcile &&
                                row['blocked'] != reconciliationDiscarded &&
                                row['blocked'] != 2 &&
                                number(order['amount_paid']) > 0)
                              TextButton.icon(
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => OrderHistoryPage(
                                      register: register,
                                      localOrder: order,
                                    ),
                                  ),
                                ),
                                icon: const Icon(Icons.undo),
                                label: Text(
                                  context.tr('Consultar o reembolsar en Odoo'),
                                ),
                              ),
                            for (final command in order['lines'] as List)
                              ListTile(
                                dense: true,
                                title: Text(
                                  '${command[2]['qty']} × ${command[2]['full_product_name']}',
                                ),
                              ),
                            ListTile(
                              dense: true,
                              title: Text(
                                context
                                    .tr('Cobrado {amount}')
                                    .replaceFirst(
                                      '{amount}',
                                      register.money(
                                        number(order['amount_paid']),
                                      ),
                                    ),
                              ),
                              subtitle: Text(
                                context.tr(
                                  row['error'] as String? ??
                                      row['uuid'] as String,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _ticketFooter() => Padding(
    padding: const EdgeInsets.all(16),
    child: _ticketHistory.loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_ticketHistory.error != null)
                Text(context.tr('No se pudieron cargar los tickets.')),
              TextButton(
                onPressed: () => unawaited(_ticketHistory.loadMore()),
                child: Text(
                  context.tr(
                    _ticketHistory.error == null ? 'Cargar más' : 'Reintentar',
                  ),
                ),
              ),
            ],
          ),
  );
}
