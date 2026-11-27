# Medición del arranque

La herramienta ejecuta `Register.open()` en Android con SQLite y almacenamiento
seguro reales. El paquete `com.flupos.startupbench` está separado de FluPos y
FluPos+. Comprueba la ruta del paquete antes de crear datos. Nunca usa un Odoo real:
levanta un servidor en `127.0.0.1` con una respuesta de identidad de 400 ms y
rechaza las operaciones de sincronización.

## Resultado del 27 de noviembre de 2026

Android 17, emulador Medium Phone, compilación release AOT x86_64. Datos sintéticos:
600 productos con aproximadamente 9,4 MiB de imágenes codificadas y 3.000 tickets
sincronizados de 30 líneas cada uno. Se conservaron los mismos datos en ambos APK.
Se hicieron seis arranques de proceso por variante, alternando bloques de tres:
antes, después, antes, después. No hubo compilaciones mientras se midió.

| Mediana de seis arranques | Antes | Después |
| --- | ---: | ---: |
| `Register.open()` | 1.948,87 ms | 1.383,76 ms |
| Máximo RSS observado durante la carga | 292,41 MiB | 229,95 MiB |
| Mayor intervalo del temporizador de interfaz | 207,5 ms | 148 ms |

El tiempo de recuperación mejoró un 29,0 % y el RSS observado bajó 62,45 MiB
(21,4 %). Los tiempos individuales fueron:

- Antes: 2.052,20; 1.887,82; 1.890,30; 2.093,60; 1.992,01; 1.905,73 ms.
- Después: 1.791,37; 1.393,23; 1.374,28; 1.787,89; 1.256,30; 1.191,52 ms.

La referencia anterior corresponde a 1.0.43, con la misma instrumentación por
etapas, antes de introducir recuperación paralela, tickets bajo demanda y
decodificación de catálogos grandes en otro isolate. El historial tardaba entre
738 y 812 ms. Después tarda entre 602 y 842 ms, pero se solapa con la lectura de
credenciales y la validación de acceso, y conserva los tickets codificados.

Los resultados miden la recuperación de la caja, no el tiempo completo desde
tocar el icono hasta dibujar el catálogo. Excluyen crear el motor Flutter y
renderizar las tarjetas. RSS corresponde al proceso completo, no solo al heap
Dart. El temporizador es un indicador de pausas, no un perfil de fotogramas.
Los primeros arranques tras instalar el APK optimizado tuvieron pausas de
482–505 ms al abrir SQLite; no se afirma que todas las pausas hayan desaparecido.
El emulador y la latencia simulada no sustituyen una medición en el teléfono real.

## Historial paginado (1.0.45)

La carga inicial consulta únicamente pedidos locales sin enviar con estados de
atención (0, 1, 2 y 3). Los tickets sincronizados y los descartados se consultan
al entrar en Pedidos, en páginas de 50 ordenadas por fecha y secuencia local.
Las búsquedas consultan SQLite, incluyendo códigos locales antiguos. Consultar
un reembolso recupera sus registros locales independientemente de las páginas
visibles. La migración 13 añade dos índices; conserva tickets, catálogo y carritos.

Se repitió la prueba release en el mismo emulador con 600 productos y 3.000
tickets sincronizados. Se excluyó un arranque de calentamiento por variante;
la actualización de índices quedó fuera de las muestras posteriores.

| Mediana de tres arranques | 1.0.44 | 1.0.45 |
| --- | ---: | ---: |
| `Register.open()` | 1.462,23 ms | 1.100,41 ms |
| Etapa de historial/pendientes | 635,82 ms | 15,52 ms |
| RSS máximo observado | 219,59 MiB | 190,34 MiB |

La recuperación inicial bajó un 24,7 % adicional en esta prueba. Tiempos:
antes 1.380,88 / 1.545,20 / 1.462,23 ms; después 992,13 / 1.100,41 / 1.462,23 ms.
Se observó variación en la lectura del catálogo, especialmente en la tercera
muestra posterior. El resultado sigue siendo orientativo, no una medición en el
teléfono del usuario ni del arranque completo de Flutter.

En las tres muestras posteriores había cero tickets históricos en memoria al
terminar `open()`, 3.000 tickets persistidos, 50 en la primera consulta y una
coincidencia al buscar `POS/0`, el más antiguo. La primera página tardó entre
13,92 y 17,60 ms. `FLUPOS_BENCH_PAGE` recoge estas comprobaciones fuera del tiempo
de arranque y de su muestreo de memoria.

## Repetir la prueba

Con el SDK, JDK, Flutter y la caché de Gradle configurados como para compilar la
app, ejecutar desde `android`:

```powershell
.\gradlew.bat -I ../tool/startup_benchmark.gradle :app:assembleRelease --offline --console=plain '-Ptarget-platform=android-x64' '-Ptarget=tool/startup_benchmark.dart'
```

Comprobar con `aapt dump badging` que el APK tiene el identificador
`com.flupos.startupbench`. Instalarlo solo en el emulador. El primer inicio genera
los datos y escribe `FLUPOS_BENCH_SEEDED` en logcat; queda fuera de la medición.
Cada inicio posterior escribe `FLUPOS_BENCH_RESULT` con tiempos por etapa,
intervalo máximo del temporizador, memoria RSS y cantidades recuperadas.

```powershell
adb -s emulator-5554 install -r ../build/app/outputs/apk/release/app-release.apk
adb -s emulator-5554 shell am start -W -n com.flupos.startupbench/com.flupos.flu_pos.MainActivity
adb -s emulator-5554 logcat -d -s flutter:I
# En cada repetición, cerrar completamente el proceso y volver a iniciar:
adb -s emulator-5554 shell am force-stop com.flupos.startupbench
adb -s emulator-5554 logcat -c
adb -s emulator-5554 shell am start -W -n com.flupos.startupbench/com.flupos.flu_pos.MainActivity
```

La API opcional `Register(onStartupStage: ...)` registra únicamente nombres de
etapas y duraciones. En debug/profile también emite eventos `FluPos startup:` en
la línea de tiempo de DevTools. En el APK release normal no recoge métricas.

Para volver a compilar la aplicación distribuible, ejecutar Gradle sin el script
`-I` y sin `-Ptarget`, y verificar su identificador FluPos o FluPos+ antes de copiar
el APK a `dist`.
