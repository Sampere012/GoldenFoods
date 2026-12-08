# Registro de cambios y guía para agentes

Este archivo documenta las decisiones y cambios funcionales realizados para continuar Golden Foods Control Integral sin reintroducir pantallas descartadas, duplicar movimientos contables ni afirmar garantías que Android no ofrece.

## Contexto del proyecto

- Flutter/Dart, Android, interfaz en español, tema negro/dorado.
- La app funciona localmente; SQLite es la fuente de verdad.
- No cargar datos ficticios.
- La referencia de diseño está en `images/example/`. El logo/splash originales aún no se han entregado.
- Ejecutar `flutter analyze` y `flutter test` antes de enviar cambios.

## Cambio inicial: módulos offline y contabilidad conectada

### Archivos/áreas

- `lib/core/data/app_database.dart`: esquema SQLite de registros, usuarios de reserva, auditoría, distribuciones y preferencias.
- `lib/core/data/business_repository.dart`: transacciones de negocio.
- `lib/features/modules/`: catálogo de formularios y vistas reutilizables.
- `lib/features/home/`, `wallet/`, `reports/`, `settings/`: interfaz modular.
- `lib/theme/`: tema negro/dorado y componentes compartidos.

### Decisiones

- Los módulos comparten un solo modelo de `records` (payload JSON) para no duplicar esquemas.
- Las existencias se derivan de movimientos de inventario/producción/ventas; no se editable directamente desde el formulario de insumos.
- Caja, dividendos y deudas se calculan desde los registros, no desde contadores independientes.
- La UI se organiza por módulos y el menú lateral evita rutas huérfanas.

## Cambio: formularios, listas y consistencia de datos

- **Formularios compartidos**: `lib/features/modules/module_screen.dart` reutiliza la misma pantalla para alta y edición en todos los módulos; cada `ModuleSpec` define campos, validaciones y ayuda contextual. Se conservan los identification/contacto de pedidos como campos normales para no romper exportaciones antiguas.
- **Cálculos sin perder texto**: los porcentajes (dividendos, distribuciones y totales) se recalculan sin sobrescribir el contenido que el usuario está escribiendo. El importe pagado de las compras se sugiere automáticamente, pero sigue siendo editable.
- **Producción y existencias**: un registro nuevo de producción ya no exige `unitCost` manual; el costo se deriva de la receta. `minimum` dejó de editarse en la receta y se define al registrar la producción. El formulario de insumos oculta `quantity` y guarda cero: las entradas salen de compras y los consumos de producción.
- **Lectura de existencias**: tocar un insumo abre su ficha en modo lectura en vez de un formulario editable. Los terminados muestran existencia, costo y precio derivados de movimientos.
- **Estados de pedido**: un pedido pagado mantiene visible el icono de pago y no permite marcar entregado sin cobro completo. Las deudas de clientes se ajustan en la misma transacción que el cambio de estado.
- **Listas extensas**: las vistas paginan de 20 en 20 y recuerdan el filtro activo. Billeteras, reportes, configuración y todos los módulos abren desde el panel sin pantallas negras ni rutas duplicadas.

## Cambio: respaldos y visualización segura

- **Respaldos**: Ajustes permite exportar JSON y SQLite, listar copias locales y ver el contenido de una copia antes de decidir. «Ver respaldo» abre una pantalla completa en lugar de un fondo negro.
- **Importación original**: antes de la fase de compatibilidad se restauraba reemplazando registros y preferencias; esa decisión quedó documentada para no reintroducir un borrado silencioso. El flujo actual hace preflight, copia de seguridad y migración (ver sección de importación segura).
- **Auditoría**: las operaciones sensibles siguen escribiendo `audit_log` con actor, módulo y fecha. No se agregaron datos de ejemplo ni valores por defecto ficticios.

## Cambio: correcciones de navegación, caja y notificaciones

- **Notificaciones en el navbar**: se eliminaron los `MaterialBanner` anclados del inicio. El icono de campana de la barra superior abre `lib/features/notifications/notifications_center.dart`, un centro con stock mínimo, caja sin abrir y recordatorio de alertas en segundo plano. Cada aviso tiene su acción («Ver inventario», «Abrir caja», «Ir a Ajustes»).
- **Navegación segura**: las acciones del centro usan el cambio de pestaña del panel o rutas completas sobre la raíz (`_openCashHistory`, `_openSettings`), sin `pop()` de la ruta inicial. Se mantiene corregida la pantalla negra.
- **Dividendos**: `DividendsScreen` acepta `embedded: true` dentro del `IndexedStack`; ya no crea un segundo `AppBar` ni otro botón «Actualizar». El resumen reutiliza la misma `Future` de pagos en lugar de leer la tabla dos veces por recarga.
- **Caja editable**: `BusinessRepository.updateCashSession()` corrige apertura, cierre y notas recalculando esperado y diferencia con los movimientos actuales, sin redistribuir ganancias ni tocar movimientos automáticos. El resumen de cierre ofrece «Corregir cierre» y el historial tiene un lápiz por sesión. Las sesiones abiertas solo permiten corregir apertura/notas; el cierre se registra con la operación de cierre.
- **Alertas fuera de la app**: `NotificationService` registra `onDidReceiveNotificationResponse` y el callback background con `@pragma('vm:entry-point')`, envía payloads (`inventory`, `cash`, `settings`, `notifications`), crea/actualiza el canal con sonido y vibración explícitos y guarda el payload que abrió la app. `main.dart` restaura ese destino al iniciar.
- **Alarma diaria**: además de WorkManager (best effort), se programa una alarma `inexactAllowWhileIdle` que funciona con la app cerrada y en Doze, sin pedir permiso de alarmas exactas. La hora local se convierte a UTC restando `timeZoneOffset`.
- **Android**: `AndroidManifest.xml` declara `RECEIVE_BOOT_COMPLETED` y los receivers `ScheduledNotificationReceiver`, `ActionBroadcastReceiver` y `ScheduledNotificationBootReceiver` para publicar avisos con la app cerrada y reprogramarlos tras reiniciar. `timezone` pasa a dependencia directa.
- **Finanzas**: el módulo `cash` se llama «Finanzas» y está en el menú lateral «Más». Los gastos manuales siguen reflejándose en Reportes; no se duplican compras, cobros ni retiros.
- **Pruebas**: se actualizó el test del aviso al nuevo centro de notificaciones y se añadieron navegación desde la alerta de caja, dividendos sin refresh duplicado y corrección de sesiones de caja (incluida validación de importes negativos).
- Validación: `dart format lib test`, `flutter analyze` sin problemas y `flutter test` con **68 pruebas en verde**. `flutter build apk --release` correcto; APK actualizado en `flutter-app/app-release.apk`.
- Pendiente de validar en dispositivo: permiso `POST_NOTIFICATIONS`, sonido con app en segundo plano/cerrada, toque de la notificación, apagado/encendido y restricciones de batería del fabricante. No prometer hora exacta: WorkManager y la alarma inexacta pueden atrasarse por optimizaciones del sistema.

## Cambio 2026-11-22: integración con tienda virtual (VShop)

- **Configuración**: Ajustes añade la tarjeta «Tienda virtual (VShop)» con URL base, token API, moneda/símbolo, método de cobro (Efectivo o Transferencia), activación y sincronización automática. El token se guarda en `flutter_secure_storage` (Android Keystore), no en SQLite/JSON, por lo que no viaja en los respaldos. No se llama a `POST /api/auth/token` (endpoint público): el usuario pega un token generado administrativamente en VShop. «Guardar y probar conexión» verifica el token con una consulta protegida de pedidos y guarda el nombre/moneda informados por la tienda.
- **Visibilidad condicional**: la sección «Tienda» y «Pedidos web» aparecen en el menú lateral solo si la tienda está activada, con URL y token configurados y con la última verificación correcta (`vshop_connected`). Sin esos requisitos, la sección no se muestra.
- **Catálogo**: desde «Tienda» se activan productos terminados, se les asigna una categoría de VShop (una por producto) y se publican. El precio lo define la app (precio de venta del producto terminado); las categorías se crean desde Ajustes. El stock publicado es `finished_products.quantity` menos las reservas de pedidos web aún no descontados localmente, para que VShop no devuelva unidades que ya descontó al crear el pedido. Las imágenes se suben solo cuando cambian (`imageSynced`).
- **Pedidos web multi-línea**: `upsertWebOrder()` guarda un solo pedido local con `items[]` (varios productos), con idempotencia por `vshopOrderId`. Se conservan `productName`/`quantity` como resumen para compatibilidad. Al importar no se descuenta stock local ni se registra cobro: VShop ya descontó su propio `quantity` y la app espera a preparar/entregar.
- **Desarrollo local**: `updateRecord('orders')` descuenta todas las líneas al pasar a Preparado/Entregado, validando el stock agregado por producto (dos líneas del mismo producto se suman antes de comprobar). Los pedidos antiguos sin `origin` se tratan como manuales. Al marcar Entregado un pedido web se registra automáticamente un único movimiento de caja `Cobro de pedido web` con el método de pago configurado; el importe queda guardado en `paidAmount` y no se duplica al editar de nuevo. Los pedidos web no permiten pagos manuales.
- **Estados**: la app manda (Preparado → `preparing`, Entregado → `delivered`, Cancelado → `cancelled`) mediante una cola local `vshop_sync_queue` con reintentos y límite de intentos; `vshopStatus` se conserva solo para mostrar. Los cambios de estado locales son la fuente de verdad; VShop no sobrescribe el estado local salvo cancelaciones remotas sin pagos.
- **Sincronización**: `VShopSyncService` sincroniza al arrancar y cuando el dispositivo recupera conexión (`connectivity_plus`), con debounce de 2 s y opción de desactivarla. Publica catálogo, trae pedidos y envía estados pendientes. Los errores y la última sincronización se guardan como preferencias y aparecen como avisos en el centro de notificaciones. No hay tasas ni conversiones: la moneda/precio los configura la app/VShop.
- **Notificaciones**: nuevas alertas de pedidos web pendientes y de avisos de sincronización, con destinos `orders` y `store` en el centro y payloads de notificación. El icono de pago se oculta en pedidos web; los filtros Manuales/Web permiten separarlos en Pedidos.
- **Dependencias y permisos**: `http`, `flutter_secure_storage` 11 y `connectivity_plus` en `pubspec.yaml`; `android.permission.INTERNET` en el manifest de release y `usesCleartextTraffic` solo en debug para probar IP local.
- **Tests nuevos**: `test/vshop_repository_test.dart` (import multi-línea sin descuento/cobro, idempotencia, reservas de stock, cobro único al entregar, cola de estados, validación agregada de stock, pedidos manuales) y `test/vshop_api_test.dart` (config, header `X-API-Token`, store, bulk, status, pedidos y errores HTTP con `MockClient`). Corrección de un doble decode en la idempotencia de `upsertWebOrder`.
- Validación: `dart format lib test`, `flutter analyze` sin problemas y `flutter test` con **82 pruebas en verde**. `flutter build apk --release` correcto; APK actualizado en `flutter-app/app-release.apk`.
- Pendiente de validar con tienda real: shapes exactos de `GET /api/orders`, `POST /api/products/bulk` y actualización de estado; subida de imagen multipart; sincronización con conectividad real; y confirmar el destino de Reportes cuando la moneda de VShop difiera de CUP (sin conversión).

## Cambio 2026-11-22: configuración inicial, IPB condicional, POS y variantes

- **Esquema v3**: se crean `ipb_balances`, `ipb_movements`, `ipb_bom` y sus índices con `CREATE TABLE IF NOT EXISTS`, sin borrar `records`, `settings`, `users`, `audit_log` ni `distributions`. Las bases con datos anteriores se marcan como configuradas para no repetir el asistente.
- **Bandera reactiva**: `IpbGate` expone un `ValueNotifier<bool>` alimentado desde `ipb_enabled`. `BusinessRepository` es el único que escribe; `inventory` devuelve `NoOpInventoryService` con IPB apagado e `IpbInventoryService` con IPB encendido. Apagado no hay UI, rutas, menú, badges, cálculos ni movimientos IPB; el histórico se conserva.
- **Activación**: los saldos parten del stock actual de insumos y terminados. Reactivar añade un movimiento de ajuste por la diferencia, nunca duplica la apertura ni reescribe el historial. Moneda base CUP; si aparece otra moneda la operación se bloquea y pide tasa explícita, sin conversiones inventadas.
- **Costo y BOM**: `InventoryService` centraliza promedio ponderado, movimientos y BOM. Compras, producción y ventas escriben en la misma transacción; la salida usa el promedio vigente con fallback al `unitCost` del registro. `ipb_bom` guarda la receta producto → insumo y se sincroniza al producir.
- **Venta sin stock**: bloqueo para pedidos manuales, web y POS. Si faltan unidades no se cobra, no cambia el estado, no se escribe caja y no se registra movimiento IPB.
- **POS directo**: `PosScreen` reutiliza pedidos entregados, entregas, caja y stock mediante `createPosSale(origin: 'pos')`. Requiere caja abierta y precio de venta; no crea un modelo de venta paralelo.
- **Productos genéricos**: `productType = generico` permite `sku`, `category`, `unitCost`, existencia inicial y variantes de talla/color en JSON. Cada combinación genera una fila terminada con precio, stock y kardex propios; al editar el producto se concilian precio y diferencias de existencia con un movimiento IPB de ajuste, sin borrar variantes eliminadas. Las recetas elaboradas siguen intactas.
- **Panel y reportes**: el drawer añade «Kardex IPB» y «Venta POS» de forma condicional; Ajustes añade la tarjeta IPB con switch reactivo y acceso al kardex; Reportes y el dashboard muestran valoración/CMV solo cuando hay saldos IPB.
- **Pruebas**: `test/ipb_test.dart` cubre apertura y reactivación, promedio ponderado, consumo/BOM de producción, alta y edición de variantes, POS, bloqueo por stock y gate; `test/ipb_widget_test.dart` comprueba que la tarjeta muestra/oculta el kardex sin reconstruir la app.
- **Correcciones de la fase**: `syncBom` se llama dentro de la transacción al crear productos genéricos (evitaba un bloqueo de SQLite); el widget test usa `runAsync` para las operaciones de la base y deja que las preferencias terminen antes de aseverar; los movimientos de ajuste al activar usan un `recordId` único por activación; las reconciliaciones de pedidos usan una referencia distinta para no colisionar con la salida original al re-entregar.
- Validación: `dart format lib test`, `flutter analyze` sin problemas y `flutter test` con **92 pruebas en verde**. `flutter build apk --release` correcto; APK actualizado en `flutter-app/app-release.apk` (sha256 `b949f75abfc847d06f3338ef5e645c1bb7a3cfdbf357988be45ff4755c80348f`). Detalles de operación en `docs/IPB.md`.
- Queda para validación en dispositivo: activar/desactivar IPB en caliente, comprobar que el kardex no se duplica, vender sin stock, revisar Reportes con moneda distinta de CUP (debe bloquearse, no convertirse) y las notificaciones con la app cerrada.

## Cambio 2026-11-23: validación en vivo contra VShop y fix de imagen

- **Pruebas en vivo opt-in**: `test/vshop_live_integration_test.dart` ejercita el servidor real con `VSHOP_LIVE=1`, `VSHOP_BASE_URL` y `VSHOP_TOKEN`. Sin esas variables las dos pruebas se omiten, así que `flutter test` sigue siendo determinista y no depende de red.
- **Matriz de endpoints**: recorre `/api/store`, categorías, productos, detalle por slug, verificación/creación/listado/revocación de tokens, pedidos (listado, detalle, estadísticas, cambio de estado y pedido público), `/api/store` PUT/PATCH, información comercial y altas/ediciones/bajas. Comprueba también 401 sin token y 422 con datos inválidos. No se prueba `DELETE /api/auth/tokens` (revocar todos) para no inutilizar el token de demostración.
- **Ciclo completo app ↔ web**: importa un pedido pendiente real como pedido multi-línea local (sin cobro ni descuento al importar), publica/actualiza un producto propio, sube una imagen multipart y la recupera por `/storage`, marca el pedido Entregado (cobro único en caja, descuento de todas las líneas y movimientos IPB), empuja el estado a VShop, verifica idempotencia en una nueva sincronización y limpia categoría, producto y token temporales. La activación IPB se hace después de sembrar el stock para que los saldos de apertura existan. `flutter_test` instala `HttpOverrides` que bloquea la red; las pruebas en vivo lo desactivan explícitamente.
- **Bug del servidor corregido**: `PUT /api/products/{id}` con multipart devolvía 500 `Class "Spatie\LaravelImageOptimizer\ImageOptimizer" not found`. En `/run/media/esamper/LOCAL/Proyectos/VShop/app/Models/Product.php` se cambió el import por `use Spatie\LaravelImageOptimizer\Facades\ImageOptimizer;` y la llamada por `ImageOptimizer::optimize(...)`. Retesteo manual: HTTP 200 con `image` e `image_url`.
- **Auditoría IPB apagado**: `dashboardSummary()` solo incluye `ipbValuation` cuando la bandera está encendida; `NoOpInventoryService.valuation()` devuelve `count: 0`, por lo que Reportes no muestra «Valor del inventario» ni CMV, y el drawer oculta «Kardex IPB». Las tablas `ipb_*` conservan el histórico.
- **Validación final**: `dart format lib test`, `flutter analyze` sin problemas, `flutter test` con **92 pruebas en verde** (+2 omitidas sin `VSHOP_LIVE`) y las 2 pruebas en vivo en verde contra `http://127.0.0.1:8000`. La suite PHP de VShop (`php artisan test --compact`) pasa con 32 pruebas y 169 aseveraciones. `php -l Product.php` sin errores de sintaxis.
- **Estado del APK**: no hubo cambios en `lib/` desde el APK de la fase IPB (`flutter-app/app-release.apk`, sha256 `b949f75abfc847d06f3338ef5e645c1bb7a3cfdbf357988be45ff4755c80348f`), así que sigue vigente. El cambio en VShop es local y no está commiteado.

## Cambio 2026-11-22: pedidos multi-producto, importación segura y desglose del precio

- **Pedidos manuales multi-línea**: `InputKind.orderItems` y el editor `_OrderItemsEditor` permiten añadir varios productos en Pedidos. `createOrder()` y `updateRecord('orders')` releen el precio de cada línea, recalculan totales y validan stock agregado por producto. `productName`/`quantity` siguen siendo el resumen para PDF y reparto, pero `items[]` es la fuente real. El PDF de pedidos imprime todas las líneas, no solo la primera.
- **Formulario sin pérdida de metadata**: la edición genérica de pedidos conserva `items`, `vshopOrderId`, `currency`, `stockDeducted`, `ipbRef` y datos POS mediante merge del registro anterior. Se añadió `test/vshop_repository_test.dart` para pedidos manuales multi-producto y persistencia de metadata web.
- **Compatibilidad antes de importar**: `SchemaContract` centraliza columnas, índices y migraciones v1→v2→v3; `backup_compatibility.dart` produce un `BackupPreflightReport` con versión de origen, tablas/columnas faltantes, orden de columnas, pasos de migración y advertencias. Ajustes usa `confirmBackupRestore()` para mostrar ese informe antes de reemplazar datos, tanto para JSON como para SQLite.
- **Importación sin destruir historial**: se crea una copia de seguridad en `safety_backups/` antes de tocar la base; el payload se adjunta a un staging `gf_stage`, se migra ahí y se valida antes de un swap transaccional. Las lecturas son por nombre de columna. Una versión futura o una tabla obligatoria ausente se rechaza sin escribir. Si el respaldo no trae tablas IPB, se conserva el kardex actual y se avisa; `_SplashRouter` recarga banderas y `setup_completed` tras restaurar.
- **Correcciones de importación**: los índices del staging se crean con el nombre calificado correcto (`gf_stage.xxx`) y la tabla sin prefijo; al importar una base en memoria (tests) el safety backup se guarda como JSON en vez de intentar copiar `:memory:`. `test/category_removal_test.dart` y `test/backup_compatibility_test.dart` cubren ambos flujos.
- **Desglose justificativo del precio**: `products.priceBreakdown` es JSON opcional con `components[]` (concepto, tipo, importe y nota). El editor permite fraccionar, por ejemplo, 700 CUP de panqueque + 100 CUP de merengue sobre un precio de 800 CUP. La validación es blanda: avisa si la suma no cuadra, pero no bloquea fichas antiguas ni cambia recetas, BOM, costo IPB ni columnas SQL.
- **Instantáneas del desglose**: `normalizePriceBreakdown()` tolera listas, mapas, texto JSON y datos rotos. `productCost()` lo expone junto al costo; producción y `finished_products` guardan la instantánea; cada línea de pedido (manual o web) guarda el desglose resuelto. El detalle del producto, de la producción y el PDF de pedidos lo muestran aunque la ficha cambie después. `test/price_breakdown_test.dart` cubre normalización, suma, variantes y pedidos.
- Validación: `dart format lib test`, `flutter analyze` sin problemas y `flutter test` con **106 pruebas en verde** (+2 omitidas sin `VSHOP_LIVE`). Las 2 pruebas en vivo contra VShop siguen en verde tras el cambio de `upsertWebOrder`. `flutter build apk --release` correcto. Detalles en `docs/IPB.md`.
- **Estado del APK**: reconstruido en `flutter-app/app-release.apk`, sha256 `48bf0d39700a76292d475a53dce5dacb18f5aa8456c5f34ad4dd820165dc2052`. El cambio en VShop sigue siendo local y sin commitear.

## Cambio 2026-12-07: imágenes en Producción y corte automático de dividendos

- **Fotografía en Producción**: `BusinessRepository.list('production')` resuelve la imagen vigente de «Productos, recetas y costos» vía `_attachProductImages` (con fallback a la receta base para variantes «Receta · Variante»), en vez de duplicar el base64 en cada registro. Así un cambio de foto se refleja en Producción y en el historial sin engordar la base.
- **Fotografía de receta**: al editar la imagen de un producto («Productos, recetas y costos») se copia a los productos terminados (`finished_products`) afectados (`_syncRecipeImageToFinishedStock`), incluidas variantes, para que VShop y Producción muestren siempre la misma foto.
- **Detalle de producción**: `_showProductionDetails` muestra la imagen del registro de producción (ya resuelta por la lista) o, como respaldo, la del producto terminado, antes de las líneas de detalle.
- **VShop**: `VShopSyncService.pushCatalog` resuelve la imagen de la receta antes que la del producto terminado, calcula el SHA-256 y solo re-sube a Cloudinary cuando la imagen cambia; `VShopApiService.updateProductImage` devuelve `bool` y no marca `imageSynced` sin ID remoto configurado.
- **Dividendos**: el corte automático ahora dispara con **OR** de los umbrales alcanzados (monto o producción). Si el umbral de producción se alcanza antes de que exista ganancia, el corte queda pendiente con `automaticProfitDistributionPending` y se aplica en cuanto se acumule ganancia al vender o cerrar la caja (sigue sin repartir con ganancia neta no positiva).
- **Pruebas**: `test/business_repository_test.dart` cubre propagación de imagen receta → producción → producto terminado y el corte pendiente de producción tras un cierre con ganancia acumulada; `test/vshop_api_test.dart` cubre `updateProductImage` multipart y respuesta sin producto remoto.
- Validación: `dart format lib test`, `flutter analyze` sin problemas y `flutter test` con **144 pruebas en verde** (+2 omitidas sin `VSHOP_LIVE`).

## Cambio 2026-12-07: corte automático sin cierre de caja y restauración

- **Disparo desde la venta**: al registrar un movimiento de caja de tipo `Ingreso` (venta), `BusinessRepository.createRecord` reevalúa el corte automático del día. Así el corte se aplica aunque la caja esté abierta, cerrada o nunca se haya abierto, sin depender del cierre manual.
- **Sin doble conteo**: la ganancia ya evaluada se guarda por fecha en `settings` (`autoCutProcessedProfit:<fecha>`) además de `profitProcessedNetCents` de la sesión. Las ventas sucesivas sin caja abierta suman sólo la ganancia nueva, y el cierre posterior ya no vuelve a acumular lo mismo. El reparto manual sigue funcionando igual: su ganancia no se marca como procesada hasta el cierre.
- **Restauración de copias**: `importData()` e `importSqliteDatabase()` aplican el corte pendiente después del swap. Si la copia ya trae ganancia acumulada se evalúa el umbral sin volver a sumar ventas históricas; si no, se revisan las fechas con ingresos posteriores al último corte y se aplican los umbrales (monto, producción o ambos).
- **Pruebas**: nuevos casos para corte al vender sin abrir/cerrar caja, ventas sucesivas sin caja que no duplican ganancia y restauración de una copia con ventas por encima del umbral. Validación: `flutter analyze` sin problemas y `flutter test` con **147 pruebas en verde** (+2 omitidas sin `VSHOP_LIVE`).
- **Release Android**: el APK universal se copia a `dist/` antes de compilar con `--split-per-abi`, porque la segunda compilación limpiaba la carpeta de salida y el release terminaba publicando sólo el universal. Así se publican los 4 APK (universal, `arm64-v8a`, `armeabi-v7a` y `x86_64`).
- **Versión 1.0.1**: se publica como release `v1.0.1` con los 4 APK declarados explícitamente en `files:` del workflow (universal + las 3 arquitecturas + `SHA256SUMS.txt`), con `fail_on_unmatched_files: true` y `make_latest: true` para que el release marque como «Latest» la versión nueva.

## Cambio 2026-12-07: foto de producto deja de fallar con 500 en VShop

- **Causa**: en hostings compartidos `OptimizedImageStorage` exigía GD con WebP y memoria suficiente. Si faltaba `imagewebp()` o la foto agotaba el `memory_limit`, `product.optimizeImage()` lanzaba una excepción después de que el producto ya se había creado/actualizado: VShop respondía 500 y la foto quedaba sin guardar.
- **VShop, respaldo sin GD**: `store()` valida la imagen y, si GD/WebP no está disponible o el intento de optimización falla, guarda el original JPG/PNG/WebP en el disco público y deja `thumbnail` en `null` (la URL de miniatura cae a la imagen). También se omite la optimización cuando la estimación de memoria supera el `memory_limit`. Un fallo de Cloudinary con disco público local cae al disco local en vez de devolver 500.
- **VShop, S3 seguro**: `config/filesystems.php` solo usa el disco `s3` cuando hay bucket y credenciales; un `.env` incompleto vuelve a `local` en vez de romper todas las subidas.
- **GoldenFoods**: el botón «Publicar» ahora informa si el catálogo subió pero alguna foto falló (`pushCatalog(imageErrors:)`), en lugar de ocultar el error de imagen.
- **Paquete GoogieHost**: se actualizó `GoogieHost-VShop.zip` con el soporte de respaldo, el visor de registros y la nota de solución de problemas; SHA-256 `1cb36bae8a1e82fedf2af6722a87a7508567cca9640e7b04ad025fffe7c72222`.
- Validación: VShop `php artisan test` con **56 pruebas** en verde y casos nuevos de respaldo sin optimización y visor de registros; GoldenFoods `flutter analyze` sin problemas y `flutter test` con **147 pruebas en verde** (+2 omitidas sin `VSHOP_LIVE`).

## Cambio 2026-12-07: visor de registros en el panel de VShop

- **Peticiones API**: nuevo middleware `LogApiResponse` que escribe en `storage/logs/api-<fecha>.log` una entrada por llamada con método, ruta, estado HTTP, duración, tienda, ID de token, IP, archivos recibidos (nombre, tamaño, MIME), el mensaje de error y el cuerpo de la respuesta en escrituras y errores. Los 5xx se registran como `ERROR` y los 4xx como `WARNING`.
- **Datos sensibles**: no se guarda el token, la contraseña ni el contenido de las imágenes; los textos largos se resumen por tamaño y los campos sensibles se ocultan.
- **Errores de Laravel**: el visor también lee `laravel.log` y agrupa las trazas de una excepción en una sola entrada.
- **Panel**: botón **Registros** (`/admin/logs`) con pestañas de peticiones/errores, búsqueda, filtro por nivel, paginación, descarga, vaciado y auto-refresco cada 5 s.
- **Paquete GoogieHost**: el ZIP incluye los archivos nuevos y el `LEEME` explica cómo entrar a **Registros** y limpiar cachés para activar el canal de log.
- Validación: VShop `php artisan test` con **56 pruebas** en verde (`AdminLogViewerTest` cubre acceso, filtros, descarga, vaciado y escritura del log de API).

## Cambio 2026-12-08: 500 al publicar catálogo y excepción real en el visor

- **Causa probable**: `POST /api/products/bulk` creaba cada producto nuevo con `Str::slug(name)` y `products` tiene índice único `(store_id, slug)`. Al republicar un catálogo cuyo nombre ya existía en el servidor (por ejemplo, tras restaurar una copia y perder los IDs remotos), la inserción rompía con una violación de clave duplicada y VShop respondía 500.
- **VShop, slugs**: el slug se calcula ahora en el evento `saving` con `Product::uniqueSlug()`, antes de insertar o actualizar, y añade sufijo `-1`, `-2` si hace falta. Un nombre repetido ya no puede provocar un error de base de datos.
- **VShop, catálogo**: si llega un producto sin `id` cuyo nombre ya existe en la tienda, se actualiza ese registro (y se restaura si estaba borrado) en vez de intentar crear un duplicado. El bulk también acepta `unit`, y un `null` parcial no borra `name`, `price`, `quantity` ni `unit`.
- **Visor**: las respuestas 5xx guardan además la excepción original (clase, mensaje y archivo:línea) junto al cuerpo. El «Server Error» genérico de producción deja de ocultar la causa.
- **Paquete GoogieHost**: se regeneró `GoogieHost-VShop.zip` con estos cambios; SHA-256 `deeb50083d72dc244c3fde1b00dd371a378337a8410b38cf48a7a42fcda0a40a`.
- Validación: VShop `php artisan test` con **58 pruebas** en verde (nuevas: bulk con nombre repetido y excepción original en el log de API).
