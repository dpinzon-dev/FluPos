# FluPos

[English](README.md) | [Español](README.es.md)

**Un punto de venta Android para Odoo 19, desarrollado con Flutter.** FluPos combina catálogo, escaneo de productos y cobros con almacenamiento local para trabajar cuando se interrumpe la conexión.

## Así se ve

Estas capturas son de la app Android FluPos con un catálogo de demostración en inglés. Las ilustraciones y los datos de clientes son ficticios.

| Catálogo | Carrito | Pago combinado |
| --- | --- | --- |
| <img src="docs/screenshots/catalogue.png" width="230" alt="Catálogo con imágenes, inventario y categorías"> | <img src="docs/screenshots/cart.png" width="230" alt="Carrito con cantidades, importes y total destacado"> | <img src="docs/screenshots/payment.png" width="230" alt="Pago dividido entre efectivo y banco"> |

| Venta confirmada | Escáner |
| --- | --- |
| <img src="docs/screenshots/confirmation.png" width="230" alt="Venta guardada con efectivo recibido y cambio"> | <img src="docs/screenshots/scanner.png" width="230" alt="Escáner por pulsación con zona ajustable y último producto"> |

[Ver las capturas](docs/screenshots/README.es.md).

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

La app no contiene, compila ni instala el módulo servidor. Instala **FluPos Session Guard** por separado en cada base que vaya a recibir ventas. Su propio README explica la instalación y el empaquetado.

## Conexión

1. Instala Punto de Venta de Odoo 19 y Session Guard en un alojamiento que admita módulos Python. Esta integración no corresponde a Odoo Online SaaS.
2. Introduce la URL, elige una base detectada automáticamente e se inicia sesión con las credenciales de Odoo.
3. Selecciona una caja y descarga el catálogo. Abre la sesión en Odoo antes de sincronizar normalmente.

La app obtiene la clave mediante el inicio de sesión de Odoo y guarda el acceso en el almacenamiento seguro de Android. Si vence, intenta renovarlo; si cambiaron las credenciales, vuelve al formulario. Los fallos de red conservan el acceso para reintentar. Usa HTTPS fuera de una red controlada de pruebas.

### Trabajo sin conexión

La venta se guarda antes de reemplazar el carrito. Los reintentos conservan el UUID y la hora original; el envío verifica caja, compañía y sesión.

Si cerró la sesión original antes de recibir una venta pendiente, hay que conciliar: descartar el envío conservando el ticket local, o autorizar su incorporación a la caja actual con la hora de sincronización. Vender sabiendo que no hay caja exige advertencia y autorización posterior; solo conserva la hora de compra si se concilia el mismo día calendario local.

Comprueba **cero envíos pendientes en cada dispositivo antes de cerrar la caja**. Sin conexión solo se conoce el último estado recibido. Los avisos de catálogo actualizan productos e inventario y recuperan eventos al reconectar. Un proxy debe permitir peticiones de avisos de más de 22 segundos.

### Alcance

Se probaron COP, unidades y pesos, tarifas compatibles e impuestos porcentuales simples. Se bloquean lotes, series, combos, combinaciones fiscales no admitidas y posiciones fiscales incompatibles. Las devoluciones de ventas facturadas o con pagos digitales/combinados se gestionan en Odoo. Banco manual registra pagos ya recibidos externamente: la app no integra terminales de pago ni constituye un servicio de facturación electrónica DIAN.

Bluetooth requiere una impresora ESC/POS compatible. El ancho inicial es 58 mm; ajusta el papel y los puntos según el modelo. La compatibilidad debe comprobarse con el modelo de impresora previsto; el informe de aceptación detalla el alcance y los límites de las pruebas de software y hardware.

## Compilar

El entorno registrado utiliza Flutter **3.44.9**, Dart **3.12.2**, SDK Android y JDK 17. Conecta un dispositivo o abre un emulador.

```sh
flutter pub get
flutter analyze
flutter test
flutter run
flutter build apk --release
```

Configura la firma local en `android/key.properties`:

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

Para añadir idiomas, amplía `appLanguages` y las traducciones en `lib/presentation/app_language.dart`. Los formatos y teclas monetarias se definen en `lib/domain/currency_format.dart`; Odoo proporciona la moneda y precisión contable. Mantén ambas variantes del README actualizadas.

Validación: [historial de pruebas](TESTING.md), [aceptación real](docs/QA_ACCEPTANCE.md), [informe Odoo Apps](docs/qa/odoo_apps_2026-12-10.md) y [mediciones de arranque](tool/STARTUP_BENCHMARK.md). Los documentos técnicos están en inglés y describen sus revisiones históricas.

## Enlaces pendientes

| Recurso | URL |
| --- | --- |
| Repositorio de la app | **Por añadir** <!-- APP_REPOSITORY_URL --> |
| Repositorio Session Guard | **Por añadir** <!-- GUARD_REPOSITORY_URL --> |
| APK y versiones | **Por añadir** <!-- RELEASES_URL --> |
| Incidencias y soporte | **Por añadir** <!-- SUPPORT_URL --> |

## Licencia

El código propio de FluPos usa **[GNU AGPL versión 3 únicamente](LICENSE)** (`AGPL-3.0-only`); consulta [NOTICE](NOTICE). La distribución del APK debe incluir el código correspondiente; las versiones modificadas ofrecidas por red deben cumplir la sección 13. Las dependencias de terceros conservan sus licencias. El guard incluye la suya en su propio repositorio.
