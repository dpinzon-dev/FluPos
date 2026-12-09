# Informe de pruebas

## Datos del recibo y respuesta del escáner

En LaBase se verificó que Odoo devuelve los campos fiscales de la empresa y el cliente asociado a un pedido histórico. Las pruebas de Flutter comprueban el NIT en el HTML de impresión y los datos del cliente y de la empresa en la salida enviada al canal Bluetooth.

## Avisos de catálogo de Odoo

Se actualizó FluPos Session Guard a 19.0.1.1.0 en LaBase. Una petición JSON-2 que ya esperaba recibió el aviso de un producto nuevo y FluPos cargó su precio. Al consultar desde el último aviso guardado, recuperó el cambio de nombre y precio. Un ajuste de inventario se recibió como aviso de stock y se actualizó la cantidad a 3 sin descargar la ficha completa. Se dejó el inventario de prueba en cero y se archivó el producto. FluPos quitó el producto archivado del catálogo.

## Escaneo, peso y búsqueda de tickets

Pasaron 16 pruebas de Flutter y el análisis estático. La prueba del queso usa el precio de COP 23,8 por gramo leído en Odoo y reproduce el resultado de 375 g para COP 9.000. En Odoo de pruebas se encontró un pedido existente por su referencia. Una comprobación del estado de la sesión tardó 67 ms en esa red. La confirmación del cobro limita esa consulta a 650 ms y guarda la venta antes de sincronizar.

Se instaló el APK de depuración en el emulador y se comprobó la apertura del escáner desde Carrito, el marco ajustable, el teclado rápido y la solicitud de permiso Bluetooth. La prueba automatizada de impresión confirmó que al vencer un segundo se llama al canal directo con el ancho de 58 mm y el código local. La salida en papel queda pendiente de verificar con una impresora física.

## Cierre de caja, redondeo y agregado rápido

El 13 de noviembre de 2026 se instaló **FluPos Session Guard** en la base de pruebas LaBase. Tanto desde la consola de Odoo como mediante JSON-2 con el usuario de pruebas, el módulo rechazó un pedido de la sesión cerrada 50 mientras la sesión 51 seguía abierta. Una venta de prueba conservó la sesión 51, la hora de venta enviada y el precio manual. Se revirtió la transacción y se comprobó que la venta de prueba no quedó registrada. Para un recibo histórico, el módulo devolvió COP 39.552 antes de redondear y un ajuste de COP −2.

Las 14 pruebas de Flutter pasaron. Incluyen la exclusión de ventas locales del contador de pendientes, el rechazo de un envío a una caja cerrada, el teclado rápido COP, la persistencia de precios manuales por línea y el redondeo en el HTML de impresión. El análisis estático terminó sin incidencias.

En el emulador Android se cambió el idioma a inglés, se abrió la ayuda, se eligió «Sin registro» del catálogo y se añadió una línea de dos unidades a COP 5.000 por unidad. El APK de depuración incluye ARM de 32 y 64 bits y x86-64.

Entorno de prueba del 12 de noviembre de 2026. Flutter 3.44.9 estable, Dart 3.12.2, Odoo 19.0 y caja 1 en la sesión 51, con moneda COP.

| Comprobación | Resultado |
| --- | --- |
| Análisis estático de `lib` y `test` | Sin incidencias |
| Pruebas de Flutter | 3 aprobadas. Tarifa por cantidad, impuesto y redondeo. Precio histórico y UUID del pedido. Selección de método en la pantalla de cobro. |
| Autenticación | La contraseña abrió una sesión web. JSON-2 rechazó la cookie con HTTP 401. Una clave temporal de la misma cuenta permitió identificar al usuario y usar JSON-2. |
| Descarga JSON-2 | 11 productos, 6 clientes, 4 categorías y 2 métodos compatibles antes de crear los datos de prueba. |
| Pedido de prueba desde Dart | Odoo registró el pedido 243 como pagado por COP 12.050, con impuesto COP 1.923, una línea y un pago. El producto pasó de COP 10.123 a COP 12.000 antes del envío. La línea conservó COP 10.123. |
| Reintento desde Dart | Reenviar el UUID `715862a7-30b8-4235-806c-da7295d19583` por el cliente y por el método nativo conservó el ID 243. |
| APK de depuración | Compilado e instalado en el emulador Android x86-64, con pantalla de 1080 × 2400. Gradle compiló con la caché local después de un error TLS al descargar la distribución. |
| Uso táctil y cobro offline | La app cargó el catálogo, permitió añadir un producto, cambiar la cantidad a dos, buscar un cliente y confirmar efectivo en modo avión con Wi-Fi y datos desactivados. |
| Persistencia | Con la red aún desactivada, forcé el cierre de la app y volví a abrirla. Conservó el pedido pendiente, las dos unidades, COP 24.100 y el UUID `09f8287e-0fa6-4f53-af57-06c89540629c`. |
| Sincronización y reintento en Android | La app sincronizó automáticamente al recuperar la red y mostró cero pendientes. Después de pulsar **Sincronizar**, Odoo siguió devolviendo un solo pedido para el cliente de prueba, el 244, referencia `My Company - 000003`. |
| Precio e importes en Odoo | El pedido 244 registró dos unidades a COP 10.123, impuesto COP 3.847 y un pago en efectivo de COP 24.100. El precio del producto había cambiado a COP 12.000 antes de recuperar la red. |
| Actualización y filtros | Después de actualizar el catálogo desde la app, el producto mostró COP 14.280 con impuesto. Al elegir **Carnes**, la cuadrícula mostró los productos de esa categoría. |

El indicador de nube refleja el último contacto con Odoo. Con la cola vacía, una desconexión se refleja al intentar actualizar el catálogo o sincronizar.

## Reproducir en Android

1. Conecta FluPos con una caja abierta y comprueba que aparecen productos, categorías y clientes.
2. Desactiva Wi-Fi y datos en Android. Añade un producto, cambia su cantidad, selecciona un cliente de prueba y confirma el cobro. Comprueba que el pedido aparece pendiente.
3. Fuerza el cierre de FluPos y vuelve a abrirla sin red. El pedido debe conservar el UUID, los artículos y el importe.
4. Restablece la red y espera el reintento automático. Comprueba que el pedido muestra la referencia de Odoo.
5. Busca el UUID en `pos.order` mediante JSON-2 y comprueba que hay un solo registro pagado. Comprueba las líneas y el pago, y repite la sincronización.

## Inicio de sesión con credenciales

El cliente Dart consultó el servidor de pruebas y recibió las bases LaBase y test. Rechazó una contraseña incorrecta. Con las credenciales correctas, el asistente nativo de Odoo generó una clave temporal, JSON-2 listó My Company y se descargaron 13 productos. La clave de esta prueba se revocó al terminar. El servidor tenía una sola caja disponible para la cuenta de prueba.

El APK actualizado se instaló en el emulador x86-64. La prueba táctil encontró las bases desde el formulario, seleccionó LaBase, inició sesión con usuario y contraseña, eligió My Company y confirmó la carga del catálogo. El análisis estático terminó limpio y las tres pruebas automatizadas pasaron. La cuenta de prueba tenía una sola caja, por lo que el cambio entre dos cajas no se ejercitó contra ese servidor.

## Catálogo, efectivo y devoluciones

El servidor de pruebas entregó ocho miniaturas y cuatro colores de categoría. La variante «esencia» (ID 8) se pudo cotizar con precio base COP 3.900. El cliente recuperó 100 pedidos remotos y reconstruyó el recibo del pedido 244. Odoo verificó la venta de prueba 248 con COP 20.000 recibidos, COP 14.300 netos y COP 5.700 de vuelto. La devolución completa quedó como pedido 249 por COP 14.300. Reenviar esa devolución devolvió el mismo ID.

El APK de depuración x86-64 compiló e instaló en el emulador. La navegación de catálogo a Configuración general y el acceso a la pantalla del escáner se comprobaron allí. El análisis estático quedó limpio y pasaron las tres pruebas, incluida la del teclado de cobro que reemplaza el valor inicial, bloquea pagos insuficientes y muestra el vuelto. Quedan por comprobar una lectura con código físico, su sonido y una impresión en una impresora real.

## Reorganización, teclado e inventario

El análisis estático quedó limpio y pasaron las tres pruebas de Flutter. La prueba de cobro comprobó el separador de miles, el botón 000, el borrado completo con C, el bloqueo de pagos insuficientes y el cambio. El APK x86-64 compiló e instaló sobre la versión anterior. En el emulador se comprobó el orden de los tres botones para ambas manos. En Odoo se verificó el inventario de cinco productos en la ubicación de la caja y se recuperó un ticket con su número y pago. La impresión en una impresora física queda pendiente.

## Regresión CursorWindow — 26 de noviembre de 2026

- Se reprodujo el error de la lectura completa de `register` en Medium Phone con un catálogo de 8.388.659 bytes, en una app de prueba aislada y con el emulador en modo de solo lectura. La división en bloques de hasta 65.536 bytes permitió reconstruir exactamente el catálogo y conservó la venta pendiente y el carrito de la prueba.
- Las pruebas automatizadas usan SQLite nativo y un límite de fila equivalente al de Android. Cubren un catálogo de más de 6 MiB con imágenes y Unicode, reversión de migraciones y escrituras interrumpidas, detección de bloques perdidos y rechazo de actualizaciones de segundo plano obsoletas.
- No se accedió a la base de datos del teléfono del usuario. La recuperación de sus datos se ejecuta al actualizar e iniciar la app, sin borrar datos ni desinstalarla.

## Sugerencias de búsqueda — 28 de noviembre de 2026 (1.0.47)

Los productos de la cuadrícula corresponden a la búsqueda normal. Las
correcciones se presentan aparte con «¿Quisiste decir…?» y hasta tres botones.
Tocar uno cambia el texto y vuelve a buscar; no agrega productos al carrito.
Se conserva la búsqueda por tildes, palabras en distinto orden, tamaños y códigos.

Las pruebas de dominio cubren `quajada → cuajada`, `coller → koller`, errores
en la primera letra, convivencia con resultados normales y filtros de categoría.
`ais → anís` admite únicamente una letra interior omitida en una palabra de
tres letras y exige que la corrección sea única en el catálogo elegible. Si
también existe, por ejemplo, `Aids`, esa sugerencia corta se omite. Las distintas
presentaciones del mismo término producen un solo botón. Las correcciones no
modifican números ni unidades; tampoco corrigen referencias exactas, familias
de referencias conocidas ni códigos alfanuméricos compactos.

Las pruebas de widgets verifican selección explícita, texto corregido, ausencia
de agregados automáticos, borrado del buscador, traducción al inglés y una
sugerencia larga en pantalla de 360 × 800. Se ejecutan con:

```powershell
flutter test test/product_search_test.dart test/product_search_widget_test.dart test/catalog_product_order_test.dart
```

El banco Android `tool/startup_benchmark.dart` informa ahora los productos
normales y las consultas sugeridas por separado. Por ello, `aroz` puede tener
cero productos y la sugerencia `arroz`: ya no inserta resultados aproximados en
la cuadrícula como ocurría en 1.0.46. Las mediciones históricas de esa versión
en `tool/STARTUP_BENCHMARK.md` conservan su significado original; no se volvió
a medir el arranque completo para este cambio. No requiere migración de datos
ni actualización del módulo de Odoo.

## Iconos de categorías — 28 de noviembre de 2026 (1.0.48)

La comprobación del avatar solo admitía imágenes en texto y descartaba las
referencias locales introducidas en 1.0.46. Ahora acepta ambos formatos y
utiliza el cargador de imágenes existente. El ajuste para mostrar iconos
conserva su valor; las categorías sin imagen siguen mostrando solo el nombre.

La prueba de regresión guarda PNG reales en SQLite y monta la pantalla de
venta: comprueba el icono de la categoría principal, los de dos niveles de
subcategorías al abrirlas y la ausencia de lecturas de imágenes aún ocultas.
Después reconstruye la caja desde la caché local y verifica que reaparece el
icono sin conexión. Otra prueba verifica imágenes en el formato original y
el interruptor para mostrarlas u ocultarlas. No requiere migración de datos.

## Botones del recibo — 29 de noviembre de 2026 (1.0.49)

«Imprimir recibo» y «Nueva orden» reparten el ancho disponible, con altura
mínima de 76, iconos de 28, texto de 18 y separación de 12. «Abrir caja» en
Plus ocupa todo el ancho debajo, con altura mínima de 64. Se mantienen los
colores y las acciones existentes. La prueba de confirmación de
`test/widget_test.dart` verifica su accesibilidad en pantalla de 360 × 640,
su posición antes del recibo y el envío manual de apertura de caja en Plus.

## Prioridad de iconos — 29 de noviembre de 2026 (1.0.50)

Los iconos de las categorías de la navegación actual se solicitan con
prioridad. Las fotos de productos esperan hasta que terminen los iconos
pendientes, manteniendo disponibles los nombres, precios y controles de venta.
Al abrir subcategorías, sus iconos adelantan las nuevas fotos en espera; una
lectura de producto ya iniciada termina normalmente.

El cargador reúne las solicitudes del mismo ciclo de construcción antes de
elegir las lecturas. Si categoría y producto comparten una imagen, la solicitud
se promueve sin duplicar la lectura. Se conservan dos lecturas simultáneas y
los límites de caché de 64 entradas/4 MiB; la cola de fotos pendientes conserva
como máximo 32. Las solicitudes de iconos no se expulsan por nuevas fotos.

Las pruebas de `test/catalog_images_test.dart` bloquean lecturas individuales
para verificar el orden, la promoción de solicitudes en cola y activas,
40 iconos frente a 70 fotos, y la limpieza de la caché sin bloqueos posteriores.
La prueba de pantalla verifica que el producto se puede consultar mientras
el icono termina de cargar y que su fotografía se solicita después. Se
mantienen las pruebas de funcionamiento sin conexión y subcategorías. No hay
cambio de esquema de SQLite ni descarga anticipada de subcategorías cerradas.

## Pedidos de Odoo sin conexión — 30 de noviembre de 2026 (1.0.51)

En «Pedidos recientes de Odoo», los fallos de socket, tiempo de espera y
conexiones HTTP interrumpidas muestran «No conectado al servidor de Odoo»,
una indicación para revisar la conexión y un botón «Reintentar». Durante el
reintento se muestra carga y se conserva el ticket o la búsqueda original.
El botón solo repite la consulta; no vuelve a registrar ventas ni devoluciones.
Los avisos al abrir recibos, devolver o imprimir desde esa pantalla utilizan
el mismo mensaje de conexión. Los errores de sesión y permisos conservan
su mensaje específico.

`test/order_history_connection_test.dart` cubre los tres tipos de fallo de
red, recuperación de la consulta con carga visible, búsqueda por ticket,
consulta de un pedido local, permisos/sesión, inglés y pérdida de conexión
al abrir un recibo. Se corrigió también la actualización del estado de la
consulta para no devolver un Future desde el callback de `setState`.

## Disparo del escáner — 3 de diciembre de 2026 (1.0.52)

El modo predeterminado es «Por toque»: la cámara mantiene la vista previa
para apuntar, pero la app solo procesa un código después de pulsar «Escanear».
La lectura se desactiva al recibir un código, incluso si no existe o no está
disponible. Se puede cancelar y caduca tras cuatro segundos sin lectura.
Otra pulsación permite agregar intencionadamente otra unidad del mismo código
sin esperar el filtro de repetición del modo automático.

En Configuración → Escáner de códigos se puede elegir «Mantener pulsado»
(lectura mientras el dedo está sobre el botón; soltar o cancelar pausa) y
«Automático» (lectura continua con botón de pausa/reanudación). La activación
por teclado o accesibilidad permite una lectura individual en el modo de
pulsación mantenida. Se conservan sonidos, vibración, marco ajustable, tarjeta
del último producto y controles del carrito. El disparador se coloca hacia
la mano dominante y «Volver al carrito» permanece debajo.

Cambiar de orden, mover o redimensionar el marco, pasar a segundo plano o
interactuar con la tarjeta pausa la lectura. Las respuestas tardías de una
consulta anterior no agregan productos a una orden diferente ni después de
volver a la app. Abrir la entrada de cantidad de un pesable también pausa la
lectura hasta nueva activación.

La migración 15 añade únicamente `settings.scanner_mode`; los ajustes antiguos
o desconocidos usan «Por toque». No modifica ventas, carritos ni catálogo.
Las pruebas de persistencia verifican migración y reapertura de los tres modos;
las de escáner utilizan una cámara simulada para verificar disparo único,
duplicados, error/cancelación/caducidad, soltar/cancelar el gesto, pausa y
reanudación, cambios de orden, ciclo de vida, marco y entrada de pesables.

## Duración y posición del disparador — 3 de diciembre de 2026 (1.0.53)

El botón Escanear queda centrado en ambos modos de mano dominante.
El tiempo de espera del modo «Por toque» pasa a ocho segundos por defecto.
Configuración → Escáner de códigos permite elegir de 3 a 30 segundos,
en pasos de un segundo; este ajuste no limita el modo mantenido ni el automático.
Encontrar un código sigue desactivando la lectura inmediatamente.

La migración 16 añade `settings.scanner_seconds`; los valores ausentes o
inválidos usan ocho segundos. Las pruebas verifican la persistencia al reabrir,
los límites del ajuste, el botón centrado con ambas manos y la caducidad
configurada a doce segundos mediante una cámara simulada.

## Enfoque por toque — 4 de diciembre de 2026 (1.0.54)

Un toque breve en la vista de cámara solicita enfoque en ese punto y muestra
un círculo durante un segundo. Funciona dentro y fuera del marco; arrastrar
el marco sigue moviendo la zona de lectura y no solicita enfoque. Tocar la
cámara no activa una lectura ni cancela una lectura ya activada con el botón.
Los controles fuera de la vista previa conservan su función.

Se usa `MobileScannerController.setFocusPoint` de mobile_scanner 7.5.0,
normalizando el punto respecto al tamaño local de la vista previa. La cámara
debe soportar enfoque; los errores se muestran sin bloquear el escaneo.
Las pruebas de cámara simulada verifican coordenadas, gestos, lectura activa,
fallos y respuestas tardías al cerrar. La eficacia óptica requiere verificar
con la cámara del teléfono.

## Recuperación del cobro — 9 de diciembre de 2026 (1.0.55)

Se detectó una debilidad en el guardado del carrito: las escrituras se lanzaban
sin una cola ni reintentos por bloqueo y el cobro no esperaba su finalización
antes de validar la venta. Esto no permite atribuir con certeza el incidente
del teléfono sin los registros de ese momento.

Los cambios del carrito ahora guardan instantáneas completas en orden, con
reintentos acotados para SQLITE_BUSY/SQLITE_LOCKED. El cobro guarda y espera
una instantánea actual antes de consultar sesión o permisos. Un fallo de
guardado impide confirmar y conserva el carrito en memoria con un aviso.
La cola admite nuevos guardados aunque una escritura anterior haya fallado.

La venta y el reemplazo del carrito conservan su transacción conjunta. Se
reintenta únicamente una transacción local completamente revertida por
sqflite, usando el mismo UUID. No se impone un timeout a una escritura que
podría seguir ejecutándose ni se repite aquí una petición al servidor.
El cambio de conexión/caja se bloquea durante el cobro. La pantalla muestra
«Guardando carrito…», «Comprobando venta…» y «Guardando venta…».

`checkout_recovery_test.dart` utiliza el Register y el gestor transaccional
sqflite reales, transportando SQL a un archivo SQLite de prueba. Siete casos
verifican: guardados lentos en orden y fallo previo a validar; fallos al
insertar el ticket, reemplazar el carrito y confirmar; bloqueos del guardado
y del commit sin duplicados; recuperación tras una escritura fallida y
conservación de otras órdenes; y doble pulsación durante el guardado.
Se cierra y reabre el archivo para verificar carrito o venta persistidos.
Son interrupciones simuladas, no una reproducción del fallo en el teléfono.
