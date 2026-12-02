# Inventario permanente de bienes (IPB)

Esta guía es interna. Resume las decisiones que condicionan datos y cálculos; la interfaz explica lo mismo de forma breve.

## Bandera

- La preferencia `ipb_enabled` se guarda en SQLite (`settings`).
- `IpbGate` (`lib/core/config/ipb_gate.dart`) es un `ValueNotifier<bool>` reactivo. La UI solo escucha ese gate; `BusinessRepository` es el único que escribe.
- `BusinessRepository.inventory` devuelve `NoOpInventoryService` con IPB apagado e `IpbInventoryService` con IPB encendido. Las operaciones de negocio llaman a ese getter: sin IPB no se crean balances, movimientos ni cálculos de costo.
- Apagar IPB **no borra** `ipb_balances`, `ipb_movements` ni `ipb_bom`. El histórico se conserva y vuelve a mostrarse al reactivar.
- Al activar, se crean saldos de apertura desde las existencias actuales de `inventory` y `finished_products`. En activaciones posteriores se añade un único movimiento `Ajuste al activar IPB` con la diferencia; nunca se reescribe el historial ni se duplica la apertura.

## Política de venta sin stock

- **Bloquear**: si la cantidad solicitada supera las unidades terminadas disponibles, no se cobra, no se cambia el estado, no se escribe en caja y no se registra movimiento IPB.
- Válido para pedidos manuales, pedidos web y ventas POS. El bloqueo se ejecuta dentro de la transacción, antes de escribir.

## Método de costo

- **Promedio ponderado** (`ipb_cost_method = weighted_average`). Cada entrada recalcula `average_cost = total_cost / quantity`; cada salida consume ese promedio.
- La estrategia vive en `IpbInventoryService` y se expone por `InventoryService`; se puede ampliar a otros métodos sin tocar las operaciones de negocio.
- Los movimientos de salida de producción y venta usan el promedio vigente del insumo/producto terminado. Si no hay balance IPB (por ejemplo, datos anteriores a la activación), se usa el `unitCost` del registro como fallback.
- `ipb_base_currency = CUP`. Cada movimiento guarda su moneda y su importe en la moneda base. No hay conversión automática: si un ítem llegara con otra moneda, la operación se bloquea y pide una tasa capturada explícitamente.

## Operaciones que escriben kardex

| Operación | Ítems | Movimiento |
| --- | --- | --- |
| Activación | insumos y terminados | `Saldo de apertura` / `Ajuste al activar IPB` |
| Compra | insumo | entrada con `unitCost` de la compra |
| Producción | insumos de la receta | salida al promedio vigente |
| Producción | producto terminado | entrada con el costo unitario elaborado |
| Pedido / POS | producto terminado | salida al promedio vigente |
| Producto genérico | variante del producto terminado | entrada con la existencia inicial de la variante |

Todos los movimientos se escriben en la misma transacción que la operación de negocio. `movement_key` es único y evita duplicados por reintentos o relecturas; las reconciliaciones de pedidos usan un `ipbRef` estable.

## BOM y explosión en cascada

- `ipb_bom` guarda la relación producto → insumo con la cantidad por rendimiento. Se sincroniza al registrar una producción de un producto elaborado; los productos genéricos lo dejan vacío.
- Los productos genéricos no requieren BOM; pueden tener variantes y su costo es el de compra.
- El consumo de producción escala con `cantidad / yieldCount`. Para BOM de varios niveles, la estrategia de costo puede consultar `ipb_bom` y repetir el cálculo hasta los insumos finales; la versión actual cubre la explosión de un nivel, que es la que existe hoy en `products.recipe`.

## Productos genéricos y variantes

- `productType = elaborado` conserva el flujo actual: receta obligatoria, rendimiento e ingredientes del inventario.
- `productType = generico` admite `sku`, `category`, `unitCost`, `openingQuantity` y `variants` como JSON:
  - valores simples: `[{"name":"Talla","values":["S","M","L"]}]`;
  - valores con precio/stock propios: `[{"name":"Color","values":[{"label":"Rojo","price":120,"stock":5}]}]`.
- Cada combinación crea una fila en `finished_products` con su propio `sellingPrice`, existencia y movimientos IPB. Si una variante no declara precio o stock, hereda los del producto.
- Al editar el producto genérico se actualizan precio y costo de cada variante; la diferencia de existencia se registra como `Ajuste al editar producto genérico`. Las variantes que se quitan del JSON se conservan para no borrar historial.

## Configuración inicial

- El asistente se muestra solo cuando no existe `setup_completed`. Las bases antiguas con datos se marcan automáticamente como configuradas para no obligar al propietario a repetir el paso; IPB queda apagado hasta que lo active.
- No hay login, datos de ejemplo ni restablecimiento de datos. El nombre, modo de operación, POS e IPB se guardan como preferencias.

## Importación sin destruir datos

- Todo respaldo pasa primero por `preflightJsonBackup()` o `preflightSqliteBackup()` (`lib/core/data/backup_compatibility.dart`). El diálogo de Ajustes muestra la versión de origen, las migraciones necesarias y las advertencias antes de pedir confirmación.
- El contrato `SchemaContract` (`lib/core/data/schema_contract.dart`) define columnas e índices por versión. El esquema actual es v3; las copias v1/v2 se migran en un staging `gf_stage`, nunca directamente en `main`.
- Antes de reemplazar nada se crea una copia de emergencia en `safety_backups/`. Si la base es en memoria (pruebas), el respaldo de seguridad es JSON. Después del swap transaccional se recargan banderas y `setup_completed` sin reiniciar la app.
- Las lecturas del staging son por nombre de columna, así que un respaldo con otro orden de columnas se importa igual. Una versión futura o una tabla obligatoria ausente se rechaza sin tocar la base actual.
- Si la copia no trae `ipb_balances`, `ipb_movements` o `ipb_bom`, se conserva el historial IPB del dispositivo y se avisa. Las copias nuevas sí incluyen esas tablas.

## Desglose justificativo del precio

- `products.priceBreakdown` es una clave JSON opcional; no añade columnas SQL ni modifica `recipe`, `ipb_bom` ni el costo promedio. Es una explicación comercial, no contable.
- Formato: `{"version":1,"currency":"CUP","components":[{"label":"Panqueque","kind":"producto","amount":700},{"label":"Merengue","kind":"extra","amount":100}]}`. También se acepta una lista plana o un JSON en texto.
- `BusinessRepository.normalizePriceBreakdown()` tolera datos ausentes o rotos, suma importes y calcula la diferencia contra `sellingPrice`. Si no cuadra, el editor avisa en rojo pero permite guardar: las fichas antiguas sin desglose siguen siendo válidas.
- La instantánea se guarda en `finished_products` y `production` al producir, y en cada línea `items[]` del pedido al crearlo/importarlo. El detalle del producto, de la producción y el PDF de pedidos muestran el desglose aunque después cambie la ficha.

## Verificación

- `dart format lib test`
- `flutter analyze`
- `flutter test`
- Pruebas relevantes: `test/ipb_test.dart` (apertura, promedio ponderado, BOM, variantes, POS, bloqueo por stock, gate), `test/ipb_widget_test.dart` (reactividad de la tarjeta de ajustes), `test/backup_compatibility_test.dart` (preflight, migración v1/v2, columnas reordenadas, versión futura, safety backup e historial IPB) y `test/price_breakdown_test.dart` (normalización, suma, variantes e instantáneas).
- En dispositivo: activar/desactivar IPB varias veces, comprobar que el kardex no se duplica, vender sin stock y revisar Reportes con moneda distinta de CUP (debe bloquearse, no convertirse).
