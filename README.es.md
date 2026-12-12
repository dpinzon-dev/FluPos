# FluPos

[English](README.md) | [Español](README.es.md)

**Un punto de venta Android para Odoo 19, desarrollado con Flutter.** FluPos combina catálogo, escaneo de productos y cobros con almacenamiento local para trabajar cuando se interrumpe la conexión.

## Descarga

**[Descargar FluPos 1.0.57 para Android](https://github.com/dpinzon-dev/FluPos/releases/download/v1.0.57/FluPos-1.0.57.apk)**

La [página de la versión](https://github.com/dpinzon-dev/FluPos/releases/tag/v1.0.57) incluye el APK firmado, las fuentes correspondientes, los avisos de licencia y los checksums SHA-256. Se requieren Punto de Venta de Odoo 19 y el módulo servidor independiente `flu_pos_session_guard`.

## Así se ve

Estas capturas son de la app Android FluPos con un catálogo de demostración en inglés. Las ilustraciones y los datos de clientes son ficticios.

| Catálogo | Carrito | Pago combinado |
| --- | --- | --- |
| <img src="docs/screenshots/catalogue.png" width="230" alt="Catálogo con imágenes, inventario y categorías"> | <img src="docs/screenshots/cart.png" width="230" alt="Carrito con cantidades, importes y total destacado"> | <img src="docs/screenshots/payment.png" width="230" alt="Pago dividido entre efectivo y banco"> |

| Venta confirmada | Escáner |
| --- | --- |
| <img src="docs/screenshots/confirmation.png" width="230" alt="Venta guardada con efectivo recibido y cambio"> | <img src="docs/screenshots/scanner.png" width="230" alt="Escáner por pulsación con zona ajustable y último producto"> |

[Galería de capturas](docs/screenshots/README.es.md).

## Funciones

- Productos por unidad y peso, edición de cantidades y varias órdenes locales.
- Búsqueda por nombre o código, sin distinguir tildes, y sugerencias que requieren selección explícita.
- Categorías anidadas con el orden y los colores de Odoo; imágenes opcionales.
- Efectivo, pagos recibidos externamente por banco y pagos combinados, con cálculo del cambio.
- Tarifas configuradas, descuentos y precios modificados solo en carrito, según permisos de Odoo.
- Escaneo por toque, al mantener pulsado o automático; marco ajustable, enfoque por toque, sonido y vibración.
- Guardado local antes de vaciar el carrito y reintentos con el mismo UUID.
- Historial local y remoto, reimpresión y devoluciones parciales en efectivo admitidas.
- Idioma, tema, color principal, mano dominante, escáner y formato monetario configurables.

## Impresión

FluPos imprime mediante el servicio de impresión Android o una impresora Bluetooth ESC/POS compatible. La impresión directa utiliza una impresora y un formato de papel guardados, sin diálogo intermedio. El ancho de papel inicial es 58 mm. Los recibos se imprimen únicamente cuando se solicita.

Identificador Android: `com.flupos.flu_pos`.

## Organización

La app y el módulo Odoo tienen **repositorios independientes**:

```text
FluPos/
├── flu_pos/                  # Este repositorio Flutter
└── flu_pos_session_guard/    # Repositorio del módulo Odoo
```

La app no contiene, compila ni instala el módulo servidor. **FluPos Session Guard** debe instalarse por separado en cada base que vaya a recibir ventas. Su propio README explica la instalación y el empaquetado.

## Conexión

1. La conexión requiere Punto de Venta de Odoo 19 y Session Guard instalados en un alojamiento que admita módulos Python. Odoo Online SaaS no es compatible.
2. El formulario de conexión permite indicar la URL del servidor, seleccionar una base detectada automáticamente e iniciar sesión con las credenciales de Odoo.
3. La selección de una caja descarga su catálogo. La sesión debe estar abierta en Odoo antes de la sincronización normal.

La app obtiene la clave mediante el inicio de sesión de Odoo y guarda el acceso en el almacenamiento seguro de Android. Si vence, intenta renovarlo; si cambiaron las credenciales, vuelve al formulario. Los fallos de red conservan el acceso para reintentar. Fuera de una red controlada de pruebas se requiere HTTPS.

### Trabajo sin conexión

La venta se guarda antes de reemplazar el carrito. Los reintentos conservan el UUID y la hora original; el envío verifica caja, compañía y sesión.

Si cerró la sesión original antes de recibir una venta pendiente, hay que conciliar: descartar el envío conservando el ticket local, o autorizar su incorporación a la caja actual con la hora de sincronización. Vender sabiendo que no hay caja exige advertencia y autorización posterior; solo conserva la hora de compra si se concilia el mismo día calendario local.

El cierre de caja requiere **cero envíos pendientes en cada dispositivo**. Sin conexión solo se conoce el último estado recibido. Los avisos de catálogo actualizan productos e inventario y recuperan eventos al reconectar. Un proxy debe permitir peticiones de avisos de más de 22 segundos.

### Alcance

Se probaron COP, unidades y pesos, tarifas compatibles e impuestos porcentuales simples. Se bloquean lotes, series, combos, combinaciones fiscales no admitidas y posiciones fiscales incompatibles. Las devoluciones de ventas facturadas o con pagos digitales/combinados se gestionan en Odoo. Banco manual registra pagos ya recibidos externamente: la app no integra terminales de pago ni constituye un servicio de facturación electrónica DIAN.

Bluetooth requiere una impresora ESC/POS compatible. El ancho inicial es 58 mm; el papel y los puntos deben corresponder al modelo de impresora. La compatibilidad debe comprobarse con el modelo de impresora previsto; el informe de aceptación detalla el alcance y los límites de las pruebas de software y hardware.

## Compilación

El entorno registrado utiliza Flutter **3.44.9**, Dart **3.12.2**, SDK Android y JDK 17. Se requiere un dispositivo conectado o un emulador.

```sh
flutter pub get
flutter analyze
flutter test
flutter run
flutter build apk --release
```

La firma local se configura en `android/key.properties`:

```properties
storeFile=/ruta/segura/clave-release.jks
storePassword=PASSWORD_ALMACEN
keyAlias=ALIAS_RELEASE
keyPassword=PASSWORD_CLAVE
```

El archivo de firma, las claves, las credenciales y las bases del dispositivo deben permanecer fuera de Git. Las actualizaciones necesitan el mismo paquete y firma. La compilación estándar incluye ARM32, ARM64 y x86-64.

El empaquetado de la app y sus fuentes requiere un repositorio limpio con los cambios guardados en Git:

```sh
python tool/package_release.py
```

Los archivos quedan en `dist/`, ignorado por Git. Los ZIP de la app excluyen el módulo servidor; el guard se empaqueta desde su repositorio.

## Código y colaboración

- `lib/domain`: precios, pagos, cantidades, búsqueda y devoluciones.
- `lib/application`: carritos, ajustes, persistencia y sincronización.
- `lib/data`: API Odoo, SQLite y migraciones.
- `lib/presentation`: pantallas de catálogo, carrito, cobro, recibos, pedidos y ajustes.
- `test`: pruebas de dominio, interfaz y persistencia.

Los idiomas adicionales se incorporan mediante `appLanguages` y las traducciones en `lib/presentation/app_language.dart`. Los formatos y teclas monetarias se definen en `lib/domain/currency_format.dart`; Odoo proporciona la moneda y precisión contable. Las contribuciones deben mantener actualizadas ambas variantes del README.

Validación: [historial de pruebas](TESTING.md), [aceptación real](docs/QA_ACCEPTANCE.md), [informe Odoo Apps](docs/qa/odoo_apps_2026-12-10.md) y [mediciones de arranque](tool/STARTUP_BENCHMARK.md). Los documentos técnicos están en inglés y describen sus revisiones históricas.

## Créditos

Autor original y creador del proyecto: **Diego Alexander Pinzon Camargo**.
Los avisos de autoría y licencia se incluyen en [NOTICE](NOTICE).

## Contribuciones y soporte

Se permiten modificaciones, mejoras y contribuciones de la comunidad al código propio del proyecto bajo **AGPL-3.0-only**. Las contribuciones y los derivados redistribuidos deben conservar esa licencia y sus obligaciones de entrega del código fuente correspondiente. Las versiones modificadas ofrecidas por red deben proporcionar las fuentes según la sección 13. Los componentes de terceros conservan sus propias licencias.

El proyecto se ofrece **sin soporte oficial, asistencia personalizada ni compromiso de mantenimiento**. Las incidencias y propuestas de mejora pueden registrarse en el repositorio; no se garantiza respuesta, corrección ni aceptación de contribuciones.

## Enlaces pendientes

| Recurso | URL |
| --- | --- |
| Repositorio de la app | [dpinzon-dev/FluPos](https://github.com/dpinzon-dev/FluPos) |
| Repositorio del módulo servidor | [dpinzon-dev/FluPos-Mobile-App](https://github.com/dpinzon-dev/FluPos-Mobile-App/tree/19.0) |
| APK y versiones | [FluPos 1.0.57](https://github.com/dpinzon-dev/FluPos/releases/tag/v1.0.57) |
| Incidencias y contribuciones | [Issues](https://github.com/dpinzon-dev/FluPos/issues) |

## Licencia

El código propio de FluPos usa **[GNU AGPL versión 3 únicamente](LICENSE)** (`AGPL-3.0-only`); los avisos adicionales se incluyen en [NOTICE](NOTICE). La distribución del APK debe incluir el código correspondiente; las versiones modificadas ofrecidas por red deben cumplir la sección 13. Las dependencias de terceros conservan sus licencias. El guard incluye la suya en su propio repositorio.
