# FluPos

Punto de venta para Android. Usa una caja de Odoo 19 como origen del catálogo y registra pedidos de PdV mediante JSON-2.

## Compilar

Se usó Flutter estable 3.44.9 con Dart 3.12.2. Instala el SDK de Android mediante Android Studio y abre un emulador o conecta un teléfono Android.

```powershell
cd ruta\al\repositorio
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
flutter run
```

El APK de depuración quedó en `build/app/outputs/apk/debug/app-debug.apk`. Incluye ARM de 32 y 64 bits y x86-64.

Para distribuir FluPos en Android, compila en modo release con `flutter build apk --release`. La firma se configura localmente en `android/key.properties` con `storeFile`, `storePassword`, `keyAlias` y `keyPassword`. Guarda una copia segura del archivo de clave y su contraseña. Las actualizaciones del APK deben usar la misma clave.

## Conectar una caja

1. Introduce la dirección de Odoo y espera la consulta automática. Selecciona una de las bases que publique Odoo.
2. Introduce el usuario y la contraseña de Odoo. FluPos solicita una clave persistente si Odoo la ofrece para esa cuenta. En las demás cuentas elige la mayor duración que ofrezca Odoo. Guarda la clave y las credenciales cifradas en el almacenamiento seguro de Android para renovar el acceso automáticamente. Usa HTTPS para despliegues fuera de la red de pruebas.
3. Elige un punto de venta de la lista. Puedes consultar una caja cerrada en FluPos. Abre su sesión desde el Punto de venta de Odoo para sincronizar. Vender sin caja requiere aceptar la advertencia y conciliar después.
4. Usa **Opciones de caja → Cambiar caja o iniciar sesión** para elegir otra caja o renovar el acceso con las mismas credenciales. Para cambiar de caja, sincroniza los pedidos pendientes y vacía el carrito. Cada caja conserva su propio historial.

## Vender desde el teléfono

Al actualizar desde una versión que no guardaba la contraseña, inicia sesión una vez. Cuando Odoo rechace una clave vencida, la app intenta recuperar el acceso con las credenciales guardadas para ese servidor, base y usuario. Solo vuelve al formulario si la renovación requiere intervención, por ejemplo cuando cambió la contraseña. Los errores de red o servidor conservan las credenciales para volver a intentarlo; los errores de permisos no provocan una renovación. Cerrar sesión borra las credenciales guardadas de esa cuenta.

- **Productos** muestra una cuadrícula táctil, búsqueda por nombre o código y filtros por categoría. Toca una tarjeta para añadir una unidad.
- **Carrito** reúne las cantidades, el cliente y el cobro. Antes de confirmar, revisa el importe que se registra según el método y el redondeo de caja. En efectivo, el teclado empieza en el total. El primer dígito reemplaza ese importe y la app calcula el cambio. Para tarjeta, registra un pago ya recibido mediante un medio externo.
- **Pedidos** muestra ventas pendientes, sincronizadas y las que requieren revisión. Puedes desplegar cada pedido para ver sus líneas, UUID y el motivo de revisión. **Sincronizar** reintenta los pedidos pendientes y los que quedaron en revisión. Usa **Opciones de caja → Actualizar catálogo** para descargar cambios de Odoo.

Las tres pantallas quedan en la navegación inferior, al alcance del pulgar. Las cantidades y el cobro tienen controles táctiles separados y el confirmador de pago conserva visible el importe final.

## Persistencia y sincronización

SQLite guarda el catálogo en bloques de 64 KiB dentro de una transacción, para que las imágenes no superen el límite de lectura por fila de Android. La actualización migra el catálogo existente sin descargarlo de nuevo. Las lecturas usan una misma instantánea y una actualización de segundo plano se descarta si cambió la cuenta o el catálogo desde que se inició. Cada venta confirmada se guarda en la cola de salida antes de limpiar el carrito. Tras reiniciar, los pedidos siguen disponibles. FluPos conserva un UUID por pedido, línea y pago y guarda la hora de confirmación del cobro en UTC. Al sincronizar verifica también la sesión y la fecha de la venta en Odoo.

Con **FluPos Session Guard 19.0.1.1.0** o posterior, la app espera avisos de Odoo por una petición JSON-2 de hasta 22 segundos. Odoo despierta la petición al confirmar cambios de productos, inventario o sesión. La app guarda el último aviso procesado en SQLite y recupera los pendientes al reconectarse. Odoo conserva los avisos al menos siete días. Si el historial necesario ya se eliminó o cambió una configuración compartida como las tarifas, la app descarga el catálogo completo. Si hay un proxy HTTP, debe permitir respuestas de más de 22 segundos.

La versión 19.0.1.1.1 del módulo también avisa cuando cambian los favoritos o la secuencia del PdV. En versiones anteriores, usa **Actualizar catálogo** para recoger esos cambios.

Instala el módulo [FluPos Session Guard](flu_pos_session_guard/__manifest__.py) en cada base de Odoo 19 que vaya a recibir ventas de FluPos. Copia la carpeta `flu_pos_session_guard` a un directorio de `addons_path`, actualiza la lista de aplicaciones en Odoo e instala **FluPos Session Guard**. El módulo verifica la sesión dentro de la misma transacción que registra la venta. Mientras falte el módulo, FluPos conserva las ventas localmente y muestra un aviso de instalación.

Cada venta conserva los precios e impuestos usados en el cobro. Si la caja cierra y Odoo confirma que el pedido nunca llegó, FluPos lo conserva **Por conciliar**. Puedes descartar su envío o autorizar su incorporación a la caja actual con la fecha de sincronización. Una venta realizada sabiendo que no había caja conserva su hora de compra únicamente si se autoriza el mismo día calendario. Los descartes permanecen locales y quedan excluidos de los reintentos y avisos de conciliación. Antes de cerrar una caja, verifica que el teléfono indique cero pedidos pendientes. Durante una desconexión, FluPos usa el último estado de caja conocido.

En **Configuración → Hora de consulta de caja**, elige desde cuándo Android debe comprobar en segundo plano si Odoo abrió una nueva sesión. La hora inicial es 8:00 a. m. de Colombia. Android puede demorar la comprobación según la conexión y la batería. FluPos verifica la sesión también al abrir o volver a la app. La apertura de caja se hace en Odoo y los pedidos conservan la sesión en que se vendieron.

El alcance probado es una caja seleccionada a la vez, venta por unidades o peso, tarifas configuradas en la moneda de la caja e impuestos porcentuales simples. Los cambios manuales de precio, tarifa y descuento respetan los permisos y ajustes de Odoo. Los productos con lotes, series, combos o impuestos compuestos quedan deshabilitados. Los clientes con otra tarifa o posición fiscal quedan deshabilitados. En **Pedidos de Odoo → Reembolsar en efectivo** puedes seleccionar las cantidades por producto de una venta en efectivo. Las devoluciones de pedidos facturados, con pagos digitales o mixtos se gestionan en Odoo.

La referencia para el flujo móvil fue la pantalla de productos de la rama oficial. [Pantalla de productos](https://github.com/odoo/odoo/blob/saas-19.1/addons/point_of_sale/static/src/app/screens/product_screen/product_screen.xml)

La integración usa el pedido nativo y JSON-2. [Rama saas-19.1](https://github.com/odoo/odoo/tree/saas-19.1), [pedido PdV en 19.0](https://github.com/odoo/odoo/blob/19.0/addons/point_of_sale/models/pos_order.py) y [API JSON-2](https://www.odoo.com/documentation/19.0/developer/reference/external_api.html).




## Escanear, imprimir y configurar

- Abre **Escanear código** en Productos y concede acceso a la cámara. El escáner usa el código de barras del catálogo guardado. En el modo predeterminado pulsa **Escanear** para leer un solo código; pulsa de nuevo para añadir otra unidad. El modo de lectura y su duración se configuran en Ajustes.
- El escáner también está en el Carrito. Arrastra el marco y usa el deslizador para elegir el tamaño de la zona de lectura. El tamaño queda guardado en el dispositivo.
- Después del cobro, **Imprimir recibo** abre el cuadro de impresión de Android. Puedes usar una impresora disponible para Android o guardar un PDF.
- Para imprimir sin diálogo, vincula una impresora térmica ESC/POS con Bluetooth clásico en Android y actívala en **Configuración → Impresión directa**. El rollo predeterminado es de 58 mm. Ajusta el ancho en puntos si tu modelo tiene un ancho imprimible diferente.
- Al imprimir, FluPos espera hasta un segundo para usar la referencia de Odoo. Si sigue pendiente, el recibo lleva el código local. En **Pedidos** puedes buscar por ambos códigos y abrir el pedido de Odoo para reembolsarlo cuando esté confirmado.
- En **Configuración → Pos Cashier Tools**, el peso por precio permite elegir el incremento en gramos. El predeterminado es 5 g.
- En **Pedidos → Pedidos de Odoo** puedes consultar los 100 pedidos pagados más recientes de la caja, reimprimir recibos y abrir la factura fiscal cuando ya existe en Odoo. La consulta del historial remoto requiere conexión. Los recibos de ventas hechas en el dispositivo se pueden abrir desde su historial local.
- **Configuración** permite elegir el tema, la mano dominante, el símbolo de moneda y el idioma de la app. Para añadir un idioma, registra el código en `appLanguages` y añade sus traducciones en `lib/presentation/app_language.dart`.
- En **Configuración → Pos Cashier Tools → Agregado rápido**, elige un producto existente del catálogo. En el carrito, pulsa **+**, escribe el precio unitario, usa **×** si necesitas cambiar la cantidad y pulsa **+** para añadir la línea. La función respeta la restricción de cambios de precio configurada en Odoo.

## Estructura del código

- `lib/domain` contiene las reglas de precios, cobro y devolución.
- `lib/application` coordina el carrito, los ajustes y la sincronización.
- `lib/data` contiene la comunicación con Odoo y las migraciones de SQLite.
- `lib/presentation` organiza las pantallas por catálogo, cobro, pedidos, ajustes y conexión.

La cantidad de inventario corresponde a la última lectura de la ubicación de origen de la caja. Puede ser negativa si Odoo registra stock negativo. La cantidad del carrito se muestra a la derecha.



Para personalizar otra moneda, añade su código ISO a `CurrencyFormat.overrides` en `lib/domain/currency_format.dart`. Ahí se definen los separadores de visualización y las teclas rápidas para importes enteros. Odoo proporciona la moneda de la caja, su símbolo y la precisión contable.

## Licencia

El código propio de FluPos y FluPos Session Guard se distribuye bajo [GNU AGPL-3.0](LICENSE), versión 3 únicamente. Puedes usarlo, modificarlo y redistribuirlo cumpliendo esa licencia. Si distribuyes un APK, entrega también su código fuente correspondiente y las instrucciones de compilación. Las versiones modificadas ofrecidas por red deben ofrecer su código fuente según la sección 13. Las dependencias conservan sus licencias; consulta también [NOTICE](NOTICE).
