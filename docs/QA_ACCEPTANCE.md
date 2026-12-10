# Repetir las pruebas contra Odoo 19

`tool/odoo_apps_acceptance.dart` usa el cliente Dart real contra un servidor
real. Crea ventas y devoluciones y puede cerrar sesiones. Solo acepta bases
`flupos_apps_qa_*` cuya identidad coincida con `fixture.json`.

Preparar una base limpia sin demostración, país Colombia y COP, Punto de Venta,
dos cajas, efectivo por caja, banco manual, tarifa normal y mayorista, cliente
con CC y otro con posición fiscal incompatible. Preparar productos sintéticos
por unidad, con IVA 19%, pesable, fuera del catálogo, con lote y de otra empresa.
El cajero `qa.cashier@example.invalid` debe tener rol POS de empleado mínimo en
la caja A, con cambios de precio restringidos y roles de empleados activados.

Guardar configuración privada con `url`, `db`, `login`, `password` y
`cashier_password` en una carpeta ignorada por Git. Junto a ella guardar
`fixture.json` con los IDs `config_a`, `config_b`, `session_a`, `session_b`,
`company`, `rice`, `milk`, `cash`, `bank`, `customer`, `unlisted`, `lot`,
`private_product`, `category_root`, `category_child` y `wholesale`.

Tras `flutter pub get`, desde la raíz del repositorio:

```text
dart run tool/odoo_apps_acceptance.dart <configuracion-privada.json> before_guard
# Instalar Session Guard y continuar con los mismos fixtures.
dart run tool/odoo_apps_acceptance.dart <configuracion-privada.json> core
dart run tool/odoo_apps_acceptance.dart <configuracion-privada.json> access
dart run tool/odoo_apps_acceptance.dart <configuracion-privada.json> sessions
```

`sessions` cierra la caja A, crea otra sesión y prueba conciliación y cierre
concurrente. Reabrir una sesión de prueba antes de continuar con el APK.
`refund_guards` repite un caso específico de este ensayo: pedidos 1, 4 y 5
conservados en `dart-core-orders.json`, con el pedido 1 previamente facturado.
Estos fixtures e IDs no deben tomarse de una instalación real.

Verificación local: `flutter analyze`, `flutter test` y
`flutter build apk --release`. La firma se configura en `android/key.properties`,
excluido de Git junto con el almacén de claves. Las distribuciones propias usan
su propia firma; actualizar una app instalada requiere conservar su firma.

El informe de `docs/qa` distingue pruebas de APK, cliente Dart y widgets.
Los dobles de cámara y servidor no cuentan como impresión o cámara física.
