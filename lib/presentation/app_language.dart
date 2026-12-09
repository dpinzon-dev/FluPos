import 'package:flutter/material.dart';

const appLanguages = {'es': 'Español', 'en': 'English'};

extension AppLanguage on BuildContext {
  String tr(String message) =>
      _translations[Localizations.localeOf(this).languageCode]?[message] ??
      message;
}

const _translations = {
  'en': {
    'Guardando carrito…': 'Saving cart…',
    'Comprobando venta…': 'Checking sale…',
    'Guardando venta…': 'Saving sale…',
    'No se pudo guardar el carrito en el dispositivo. Mantén la app abierta e intenta cobrar de nuevo.':
        'Could not save the cart on this device. Keep the app open and try checkout again.',
    'Escáner de códigos': 'Barcode scanner',
    'Modo de escaneo': 'Scanning mode',
    'Toca para enfocar · Arrastra el marco para moverlo':
        'Tap to focus · Drag the frame to move it',
    'No se pudo ajustar el enfoque. Inténtalo de nuevo.':
        'Could not adjust focus. Try again.',
    'Duración de lectura (segundos)': 'Scan duration (seconds)',
    'Tiempo máximo para leer un código después de pulsar Escanear.':
        'Maximum time to read a barcode after tapping Scan.',
    'No se pudo guardar la duración de lectura.':
        'Could not save the scan duration.',
    'Por toque': 'Tap to scan',
    'Mantener pulsado': 'Press and hold',
    'Automático': 'Automatic',
    'Pulsa Escanear para leer un solo código.': 'Tap Scan to read one barcode.',
    'Mantén pulsado el botón para leer. Suelta para pausar.':
        'Hold the button to scan. Release to pause.',
    'Lee códigos continuamente. Puedes pausar con el botón.':
        'Scan continuously. Use the button to pause.',
    'No se pudo guardar el modo de escaneo.':
        'Could not save the scanning mode.',
    'No se detectó un código. Vuelve a intentarlo.':
        'No barcode detected. Try again.',
    'Buscando producto…': 'Looking up product…',
    'Lectura activada': 'Scanning enabled',
    'Escaneo en pausa': 'Scanning paused',
    'Escanear': 'Scan',
    'Cancelar lectura': 'Cancel scan',
    'Mantener para escanear': 'Hold to scan',
    'Pausar escaneo': 'Pause scanning',
    'Reanudar escaneo': 'Resume scanning',
    'Escaneando…': 'Scanning…',
    'Versión': 'Version',
    'Versión no disponible': 'Version unavailable',
    '¿Quisiste decir…?': 'Did you mean…?',
    'Cargar más': 'Load more',
    'Reintentar': 'Retry',
    'No conectado al servidor de Odoo.': 'Not connected to the Odoo server.',
    'Revisa tu conexión e inténtalo de nuevo.':
        'Check your connection and try again.',
    'No se pudieron cargar los tickets.': 'Could not load tickets.',
    'Color principal': 'Main color',
    'Vinotinto de Odoo': 'Odoo burgundy',
    'Azul': 'Blue',
    'Verde': 'Green',
    'Turquesa': 'Teal',
    'Violeta': 'Purple',
    'Naranja': 'Orange',
    'Estás vendiendo sin caja abierta. Guarda la venta y autoriza su envío al abrir una caja ese mismo día.':
        'You are selling without an open register. Save the sale and approve its upload when a register opens on the same day.',
    'Vender sin caja abierta': 'Sell without an open register',
    'Continuar al cobro': 'Continue to payment',
    'Hay ventas por conciliar. Toca aquí para revisarlas.':
        'Some sales need reconciliation. Tap to review them.',
    'Por conciliar': 'Awaiting reconciliation',
    'No hay ventas por conciliar.': 'No sales need reconciliation.',
    'La venta pertenece a otra compañía.':
        'The sale belongs to a different company.',
    'La caja actual no admite el método de pago de esta venta.':
        'The current register does not support this sale’s payment method.',
    'Agregar a la caja actual': 'Add to the current register',
    'Descartar sincronización': 'Discard upload',
    'Envíos pendientes': 'Pending uploads',
    'Envíos pendientes ({count})': 'Pending uploads ({count})',
    'Venta': 'Sale',
    'Devolución': 'Refund',
    'No hay envíos pendientes.': 'There are no pending uploads.',
    'Este envío ya no está pendiente.': 'This upload is no longer pending.',
    'Espera a que termine la operación para descartar un envío.':
        'Wait for the current operation to finish before discarding an upload.',
    'Se detendrán los reintentos de {ticket}. El ticket seguirá en Pedidos. Si Odoo ya recibió el pedido, seguirá allí.':
        'FluPos will stop retrying {ticket}. The receipt will stay in Orders. If Odoo has already received the order, it will stay there.',
    'Abre la caja actual en Odoo para conciliar ventas.':
        'Open the current register in Odoo to reconcile sales.',
    'Se usará la fecha y hora de la compra si todavía es el mismo día.':
        'The sale keeps its original date and time if it is still the same day.',
    'Odoo registrará la venta con la fecha y hora de la sincronización.':
        'Odoo will record the date and time of synchronization.',
    'El ticket quedará en este dispositivo y se descartará su envío a Odoo.':
        'The ticket will stay on this device and its upload will be discarded.',
    'Se descartó la sincronización. El ticket queda en este dispositivo.':
        'The upload was discarded. The ticket stays on this device.',
    'La venta sin caja pertenece a otro día.':
        'The sale without an open register belongs to a different day.',
    'La caja original cerró. Concilia la venta para enviarla.':
        'The original register closed. Reconcile the sale to upload it.',
    'Recibo enviado a la impresora.': 'Receipt sent to the printer.',
    'Hora de consulta de caja': 'Register check time',
    'Hora de Colombia': 'Colombia time',
    'No se pudo leer la hora de consulta. Toca para reintentar.':
        'Could not read the register check time. Tap to retry.',
    'No se pudo guardar la hora de consulta.':
        'Could not save the register check time.',
    'Cerrar sesión': 'Sign out',
    'Los pedidos y carritos locales estarán disponibles cuando vuelvas a conectar esta cuenta y caja.':
        'Local orders and carts will be available when you reconnect this account and register.',
    'Espera a que termine la operación.': 'Wait for the operation to finish.',
    'Imprimir logo en Bluetooth': 'Print logo over Bluetooth',
    'Cliente': 'Customer',
    'Agregar peso': 'Add weight',
    'Restar 1 kg': 'Subtract 1 kg',
    'Sumar 1 kg': 'Add 1 kg',
    'Identificación fiscal': 'Tax ID',
    'Documento de identidad': 'Identity document',
    'Borrar búsqueda': 'Clear search',
    'Tarifa': 'Pricelist',
    'Cambiar tarifa': 'Change pricelist',
    'Tarifa automática': 'Automatic pricelist',
    'Descuento': 'Discount',
    'Descuento global': 'Order discount',
    'Porcentaje de descuento': 'Discount percentage',
    'El descuento debe estar entre 0 y 100%.':
        'The discount must be between 0 and 100%.',
    'El descuento global no está disponible en esta caja.':
        'Order discounts are unavailable at this register.',
    'La tarifa seleccionada ya no está disponible en esta caja.':
        'The selected pricelist is no longer available at this register.',
    'Conéctate a Odoo para comprobar los permisos de precios.':
        'Connect to Odoo to verify pricing permissions.',
    'Tu usuario de Odoo no tiene permiso para usar esta tarifa.':
        'Your Odoo user cannot use this pricelist.',
    'Tu usuario de Odoo no tiene permiso para aplicar este descuento.':
        'Your Odoo user cannot apply this discount.',
    'Tu usuario de Odoo no tiene permiso para aplicar esta tarifa o descuento.':
        'Your Odoo user cannot apply this pricelist or discount.',
    'La tarifa cambió. Revisa el carrito antes de cobrar.':
        'The pricelist changed. Review the cart before taking payment.',
    'Configuración': 'Settings',
    'Venta y cobro': 'Sales and payment',
    'Moneda': 'Currency',
    'Apariencia e idioma': 'Appearance and language',
    'Impresión': 'Printing',
    'Mostrar imágenes de categorías': 'Show category images',
    'Mostrar imágenes en el carrito': 'Show images in the cart',
    'Ocultar decimales en COP': 'Hide COP decimal places',
    'Los cálculos conservan los decimales. Los importes se muestran redondeados a pesos enteros.':
        'Calculations retain decimal places. Amounts are displayed rounded to whole pesos.',
    'Abrir caja': 'Open cash drawer',
    'Apertura de caja enviada.': 'Cash drawer opening request sent.',
    'Idioma': 'Language',
    'Borrar un dígito al cobrar': 'Delete one digit at checkout',
    'Desactivado: C borra todo el importe': 'Off: C clears the amount',
    'Priorizar mano izquierda': 'Left-handed layout',
    'Carrito · Productos · Pedidos': 'Cart · Products · Orders',
    'Pedidos · Productos · Carrito': 'Orders · Products · Cart',
    'Moneda de la caja': 'Register currency',
    'Mostrar símbolo de moneda': 'Show currency symbol',
    'Tema': 'Theme',
    'Sistema': 'System',
    'Claro': 'Light',
    'Oscuro': 'Dark',
    'Calcular peso por precio': 'Calculate weight from price',
    'Ingresa el importe total de un producto pesable':
        'Enter the total price of a weighed product',
    'Agregado rápido': 'Quick add',
    'Seleccionar producto de Odoo': 'Select an Odoo product',
    'Cambiar producto': 'Change product',
    'Desactivar': 'Turn off',
    'Buscar producto': 'Search products',
    'No hay productos disponibles.': 'No products available.',
    'Tu usuario de Odoo no tiene permiso para cambiar precios.':
        'Your Odoo user does not have permission to change prices.',
    'Elige un producto existente en el catálogo de Odoo, por ejemplo «Sin registro». El botón + del carrito permite venderlo con un precio unitario y una cantidad elegidos en cada venta.':
        'Choose an existing Odoo product, such as “Unlisted item”. Use the cart’s + button to sell it at a unit price and quantity you set for each sale.',
    'Precio unitario': 'Unit price',
    'Cambiar precio unitario': 'Edit unit price',
    'Total de la línea': 'Line total',
    'Conéctate a Odoo para verificar el permiso de cambiar precios.':
        'Connect to Odoo to verify your permission to change prices.',
    'Precio × cantidad': 'Price × quantity',
    'Resultado de la multiplicación': 'Multiplication result',
    'Cantidad': 'Quantity',
    'Borrar un dígito': 'Delete one digit',
    'Agregar al carrito': 'Add to cart',
    'Cerrar': 'Close',
    'Productos': 'Products',
    'Carrito': 'Cart',
    'Pedidos': 'Orders',
    'Órdenes activas': 'Active orders',
    'Actualizar catálogo': 'Refresh catalogue',
    'Cambiar caja o iniciar sesión': 'Switch register or sign in',
    'La caja está cerrada. Abre una sesión en Odoo para vender.':
        'The register is closed. Open an Odoo session to sell.',
    'Hay ventas que quedaron solo en este dispositivo. Antes de cerrar la próxima caja, verifica que todas estén sincronizadas.':
        'Some sales are stored on this device only. Check that all sales are synced before closing the register next time.',
    'Instala FluPos Session Guard en Odoo para sincronizar ventas.':
        'Install FluPos Session Guard in Odoo to sync sales.',
    'Sincronizado': 'Synced',
    'Sin sincronizar · Solo local': 'Unsynced · Local only',
    'Pendiente': 'Pending',
    'Revisar': 'Review',
    'Sincronizar': 'Sync',
    'Pedidos de Odoo': 'Odoo orders',
    'Ver e imprimir recibo': 'View and print receipt',
    'Seleccionar cliente': 'Select customer',
    'El carrito está vacío.': 'The cart is empty.',
    'Tu usuario de Odoo no tiene permisos para cobrar.':
        'Your Odoo user does not have permission to take payments.',
    'Eliminar producto': 'Remove product',
    'Cancelar': 'Cancel',
    'Eliminar': 'Remove',
    '¿Estás seguro de que deseas eliminar {product} del carrito?':
        'Remove {product} from the cart?',
    'Producto retirado del catálogo': 'Product removed from catalogue',
    'Cobrar': 'Take payment',
    'Método de pago': 'Payment method',
    'Agregar método de pago': 'Add payment method',
    'Quitar pago': 'Remove payment',
    'Importe del pago': 'Payment amount',
    'Pago mixto': 'Split payment',
    'Revisa los importes de los pagos.': 'Review the payment amounts.',
    'El método de pago no está disponible en esta caja.':
        'The payment method is unavailable at this register.',
    'Los pagos deben cubrir el total y el cambio debe corresponder al efectivo.':
        'Payments must cover the total and change must be covered by cash.',
    'Volver al carrito': 'Return to cart',
    'Precio unitario · {amount}': 'Unit price · {amount}',
    'Total a pagar': 'Total due',
    'Total antes del redondeo': 'Total before rounding',
    'Redondeo': 'Rounding',
    'Efectivo recibido': 'Cash received',
    'Faltan {amount}': '{amount} still due',
    'Cambio': 'Change',
    'Confirmar cobro': 'Confirm payment',
    'Impuestos incluidos': 'Taxes included',
    'Pago': 'Payment',
    'Reembolsado': 'Refunded',
    'Recibido': 'Received',
    'Pago confirmado': 'Payment confirmed',
    'Recibo': 'Receipt',
    'Imprimir recibo': 'Print receipt',
    'Nueva orden': 'New order',
    'Peso por precio total': 'Weight from total price',
    'Editar peso': 'Edit weight',
    'Aceptar': 'Apply',
    'El peso es menor que el mínimo de la unidad.':
        'Weight is below the minimum for this unit.',
    'Ingresa un precio mayor que cero.': 'Enter a price above zero.',
    'Orden {id}': 'Order {id}',
    'Descartar orden': 'Discard order',
    '¿Descartar la orden {id}?': 'Discard order {id}?',
    'Descartar': 'Discard',
    'Con conexión': 'Online',
    'Sin conexión': 'Offline',
    'Opciones de caja': 'Register options',
    'Buscar por nombre, referencia o código':
        'Search by name, reference or code',
    'Escanear código': 'Scan barcode',
    'Todos': 'All',
    'No hay productos para esta búsqueda.': 'No products match this search.',
    'Ver carrito': 'View cart',
    'Agregado al carrito': 'Added to cart',
    'No disponible': 'Unavailable',
    'Und.': 'Unit',
    'Quitar una unidad': 'Remove one unit',
    'Añadir una unidad': 'Add one unit',
    'Revisa el precio': 'Check the price',
    '{count} productos': '{count} products',
    'Sin cliente': 'No customer',
    'Todavía no hay ventas.': 'There are no sales yet.',
    'Puntos de venta': 'Points of sale',
    'Tu cuenta no tiene puntos de venta disponibles.':
        'Your account has no points of sale available.',
    'Abre una sesión en Odoo': 'Open a session in Odoo',
    'Sesión disponible': 'Session available',
    'Conexión con Odoo': 'Odoo connection',
    'Conecta una caja de Odoo para descargar el catálogo.':
        'Connect an Odoo register to download its catalogue.',
    'Bases disponibles': 'Available databases',
    'Base de datos': 'Database',
    'Volver a consultar': 'Check again',
    'Usuario': 'Username',
    'Contraseña': 'Password',
    'Mostrar contraseña': 'Show password',
    'Ocultar contraseña': 'Hide password',
    'Conectando…': 'Connecting…',
    'Iniciar sesión': 'Sign in',
    'Campo obligatorio': 'Required',
    'URL de Odoo': 'Odoo URL',
    'Odoo no publicó bases de datos para esta dirección.':
        'Odoo did not list any databases at this address.',
    'No se pudo consultar las bases. Revisa la URL e inténtalo de nuevo.':
        'Could not list databases. Check the URL and try again.',
    'Buscar cliente': 'Search customers',
    'Venta sin cliente': 'Sale without a customer',
    'No hay clientes para esta búsqueda.': 'No customers match this search.',
    'Actualiza el catálogo para verificar este cliente.':
        'Refresh the catalog to check this customer.',
    'FluPos no puede aplicar la posición fiscal de este cliente.':
        'FluPos cannot apply this customer’s fiscal position.',
    'FluPos no puede aplicar la tarifa de este cliente.':
        'FluPos cannot apply this customer’s pricelist.',
    'Código sin producto: {code}': 'No product for barcode {code}',
    'No se pudo leer el código.': 'Could not read the barcode.',
    'Conéctate a Odoo para buscar este código.':
        'Connect to Odoo to look up this barcode.',
    'Odoo tardó demasiado en buscar este código.':
        'Odoo took too long to look up this barcode.',
    'El código de barras corresponde a varios productos.':
        'This barcode matches multiple products.',
    'No se pudo usar la cámara. Revisa el permiso de Android.':
        'Could not use the camera. Check the Android permission.',
    'No se pudo abrir Odoo en el navegador.':
        'Could not open Odoo in the browser.',
    'Reembolsar en efectivo': 'Refund in cash',
    'Cantidad original': 'Original quantity',
    'Cantidad a devolver': 'Quantity to return',
    'Disponible para devolver': 'Available to return',
    'Total a devolver': 'Total to refund',
    'Ingresa una cantidad dentro del límite.':
        'Enter a quantity within the limit.',
    'No hay productos disponibles para devolver desde FluPos.':
        'There are no products available to return from FluPos.',
    'Las cantidades disponibles para devolver cambiaron. Revisa el pedido.':
        'The quantities available to return have changed. Check the order.',
    'Registrar devolución': 'Record refund',
    'Pedidos recientes de Odoo': 'Recent Odoo orders',
    'No hay pedidos pagados en esta caja.':
        'There are no paid orders for this register.',
    'Abrir factura en Odoo': 'Open invoice in Odoo',
    'Comprobando permisos…': 'Checking permissions…',
    'Odoo no confirmó permiso para reembolsar':
        'Odoo did not confirm permission to refund',
    'Gestionar devolución en Odoo': 'Manage refund in Odoo',
    'Procesando reembolso…': 'Processing refund…',
    'Reembolso confirmado': 'Refund confirmed',
    'Reembolso sin sincronizar · Solo local': 'Unsynced refund · Local only',
    'Reembolso por revisar': 'Refund needs review',
    'Reembolso pendiente': 'Refund pending',
    'Unidad': 'Unit',
    'Atendido por': 'Served by',
    'Venta guardada': 'Sale saved',
    'Cambio a entregar': 'Change due',
    'No se pudo abrir la impresión de Android.':
        'Could not open Android printing.',
    'Catálogo actualizado': 'Catalogue refreshed',
    'Ventas sincronizadas': 'Sales synced',
    'Hay ventas que requieren revisión': 'Some sales need review',
    'Sin conexión con Odoo': 'Offline from Odoo',
    'Odoo no respondió a tiempo': 'Odoo did not respond in time',
    'Vuelve a iniciar sesión en Odoo para continuar.':
        'Sign in to Odoo again to continue.',
    'Tu usuario de Odoo no tiene permiso para esta operación.':
        'Your Odoo user does not have permission for this operation.',
    'Cambiar de cuenta o servidor': 'Change account or server',
    'Cobrado {amount}': 'Paid {amount}',
    'Arrastra el marco para mover la zona de escaneo':
        'Drag the frame to move the scan area',
    'Impresión directa': 'Direct printing',
    'La impresión requiere el APK actualizado de FluPos para Android. Si estás depurando, detén la app y vuelve a ejecutarla.':
        'Printing requires the latest FluPos Android APK. If debugging, stop the app and run it again.',
    'Impresora térmica Bluetooth ESC/POS': 'ESC/POS Bluetooth thermal printer',
    'Impresoras vinculadas': 'Paired printers',
    'Vincula la impresora en los ajustes Bluetooth de Android.':
        'Pair the printer in Android Bluetooth settings.',
    'Impresora Bluetooth': 'Bluetooth printer',
    'Ancho del papel': 'Paper width',
    'Ancho imprimible': 'Printable width',
    'Ajusta los puntos según tu impresora':
        'Set the number of dots for your printer',
    'Activa Bluetooth en Android.': 'Turn on Bluetooth in Android.',
    'Permite el acceso a dispositivos cercanos.':
        'Allow access to nearby devices.',
    'No se pudo enviar el recibo a la impresora Bluetooth.':
        'Could not send the receipt to the Bluetooth printer.',
    'Aproximar peso cada': 'Round weight to increments of',
    'Borrar precio y cantidad': 'Clear price and quantity',
    'No se pudo guardar el tamaño del escáner.':
        'Could not save the scanner window size.',
    'Buscar por número de ticket': 'Search by receipt number',
    'Buscar ticket en Odoo': 'Find receipt in Odoo',
    'No hay tickets locales que coincidan.': 'No matching local receipts.',
    'No hay tickets de Odoo que coincidan.': 'No matching Odoo receipts.',
    'Consultar o reembolsar en Odoo': 'View or refund in Odoo',
    'El ticket todavía no está confirmado en Odoo.':
        'Odoo has not confirmed this receipt yet.',
  },
};
