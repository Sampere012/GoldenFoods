# Golden Foods Control Integral

Aplicación Flutter para Android y Web, en español, con tema negro/dorado y almacenamiento local SQLite. El uso normal de la app no requiere Internet. Internet solo será necesario para compartir archivos mediante las aplicaciones instaladas.

## Ejecutar y compilar

Se requiere Flutter estable. Para Android, configura también Android SDK.

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

Para abrir la versión web:

```sh
flutter run -d web-server --web-port 8765
```

Abre `http://localhost:8765` en el navegador. También puedes generar la versión
de producción con `flutter build web`; los archivos quedan en `build/web`.

En web solo está disponible Producción. La base SQLite se guarda localmente en
el navegador (IndexedDB), empieza vacía y es independiente de los datos de
Android; no hay sincronización entre plataformas. Borrar los datos del sitio
elimina también esa base local.

Para generar un APK de prueba/instalación:

```sh
flutter build apk --release
```

El APK se genera en `build/app/outputs/flutter-apk/app-release.apk`.

### Compilación automática (GitHub Actions)

El workflow `.github/workflows/release.yml` compila la app y publica un release
con APKs separados por arquitectura (`arm64-v8a`, `armeabi-v7a`, `x86_64`) más
un APK universal y sus sumas SHA-256. Se ejecuta al subir un tag `v*` o a mano
desde **Actions → Build & Release (Android) → Run workflow**. Para publicar una
versión:

```sh
git tag v1.0.0
git push origin v1.0.0
```

## Inicio y carga de datos

La app abre directamente en el panel para una sola persona; no muestra inicio de sesión ni roles. El código de autenticación/perfiles queda en `lib/core/services/auth_service.dart` y `lib/features/auth/` para una eventual activación futura, pero no participa en el arranque.

1. Abre la caja desde el icono de caja de la barra superior e indica el efectivo inicial. Sin apertura del día no se pueden crear ni gestionar ventas, pedidos ni repartos. Al cerrar se compara el efectivo contado con el esperado, se muestra cualquier diferencia y se distribuye automáticamente la ganancia neta del día usando la configuración más reciente de Dividendos.
2. Registra el inventario real, productos y recetas, clientes y trabajadores.
3. Las compras suman existencias. Selecciona el insumo para usar su unidad y costo actuales (el costo se puede editar), registra cuánto pagaste y si fue en efectivo o por transferencia.
4. En cada receta, **Unidades por tanda** define cuántas piezas produce la cantidad de ingredientes indicada. El costo total de la tanda es la suma del costo de sus ingredientes; el costo por pieza es ese total dividido por el rendimiento. El precio de venta por unidad es independiente y se usa para los pedidos.
5. Al producir, indica cantidad, defectos/pérdidas y responsable; los ingredientes se descuentan proporcionalmente a la receta y se actualiza el inventario de productos terminados, incluyendo su mínimo de alerta.
6. En los pedidos el total es precio de venta × cantidad. Los pagos se registran con **Registrar pago** y se reflejan en caja y en el saldo del cliente. No se puede marcar como entregado si queda deuda; al preparar o entregar se descuenta el producto terminado una sola vez. Desde **Pedidos → Exportar pedidos** puedes compartir un PDF filtrado por estado y fechas de entrega.
7. En **Dividendos**, configura participantes cuyos porcentajes sumen 100 %. Al cerrar caja, la ganancia neta positiva del día se reparte automáticamente según la configuración más reciente; en Dividendos se puede filtrar el historial por fecha.
8. En **Ganancias y estadísticas** puedes elegir hoy, semana, mes o un rango personalizado **Desde/Hasta**. Ingresos, gastos, producción y cierres se filtran por las fechas seleccionadas. Las compras pagadas se muestran separadas por efectivo y transferencia, sin contarlas dos veces como gasto.

No se cargan inventarios, clientes, saldos ni movimientos ficticios. El catálogo inicial debe ingresarse con los datos reales del negocio.

## Importación, exportación y copias de seguridad

- **Exportar base de datos** comparte un archivo SQLite `.db` completo.
- **Importar o restaurar datos** acepta una copia SQLite `.db` o una copia estructurada `.json`; ambas reemplazan todos los datos locales y requieren confirmación.
- Al importar una copia anterior, la app la prepara en una base temporal, completa columnas nuevas con valores seguros y conserva campos heredados. Solo reemplaza la base activa tras validar los datos; además crea una copia de seguridad previa. Si falta una clave esencial o la copia está dañada, cancela la restauración y mantiene los datos actuales.
- En **Ajustes → Historial y gestión de respaldos** puedes listar, ver, exportar, restaurar y eliminar todas las copias guardadas por la app (automáticas y manuales), además de crear una nueva copia.
- En Android la app aparece en **Abrir con...** para archivos `.db`, `.sqlite` y `.json`: al tocar una copia desde cualquier administrador de archivos, correo, Drive o WhatsApp se muestra el informe de compatibilidad y se restaura sólo después de confirmar.
- En **Ajustes → Respaldo diario y alertas**, activa la tarea y escoge la hora preferida. Se guardará una copia SQLite `.db` diaria en el almacenamiento privado de la app; se retienen las 30 copias más recientes.
- La misma revisión diaria crea notificaciones locales para inventario bajo, pedidos vencidos, entregas pendientes y fallos de respaldo. La alerta de stock mínimo también se comprueba al abrir la app y se muestra como aviso en el panel; el inventario enseña cantidad y unidad después de cada movimiento (una notificación como máximo por día). Android puede retrasar la tarea por batería/inactividad; no es una alarma exacta, y Android no ejecuta tareas después de forzar la detención. La app la registra de nuevo al siguiente arranque.
- Haz también exportaciones manuales fuera del teléfono, sobre todo antes de actualizar o restaurar.

Los respaldos contienen registros financieros y datos personales; no los compartas públicamente. Compartir archivos/imágenes necesita una app de destino; enviarlos puede requerir Internet.

## Tienda virtual (VShop)

En **Ajustes → Tienda virtual (VShop)** se activa la tienda, se pega la URL base
`https://tu-servidor/b/la-linda`, se guarda el token API y se verifican los
datos del negocio (nombre, WhatsApp, teléfono, correo, dirección y ciudad). El
token se guarda en el almacén seguro de Android y no viaja en los respaldos.

Desde **Más → Tienda virtual** (sólo visible cuando la tienda está activada y
verificada) se eligen los productos terminados que se publican, su categoría y
su foto; se publica nombre, foto, precio y stock disponible. El stock enviado ya
descuenta los pedidos web pendientes para no vender dos veces.

Los pedidos de la web llegan a esa pantalla con origen `web`: **no se mezclan
con los pedidos offline**. Al aceptar y cobrar se registra el ingreso en caja,
se descuenta la producción y se refleja en reportes y finanzas; al rechazar no
se registra ingreso ni salida de stock. El estado se devuelve a VShop en la
siguiente sincronización (automática al recuperar conexión o manual).

## Estado de preparación

La app tiene navegación modular, base local, formularios con búsqueda por texto y filtro por fechas, historial de auditoría, flujos conectados de inventario/compra/producción/pedidos/reparto, billeteras, reportes, importación/exportación SQLite y JSON, respaldo diario en segundo plano y alertas locales.

**No debe considerarse todavía una versión final para operación comercial.** Antes de producción real hay que completar la revisión de seguridad (la base SQLite actualmente no está cifrada), probar restauraciones y tareas de fondo en teléfonos reales y revisar los cálculos contables con el responsable financiero.

Las decisiones, archivos afectados, pruebas y límites de Android para agentes que continúen el desarrollo están en [docs/CHANGELOG_AGENTES.md](docs/CHANGELOG_AGENTES.md).
