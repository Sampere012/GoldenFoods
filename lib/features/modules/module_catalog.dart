import 'package:material_ui/material_ui.dart';

enum InputKind {
  text,
  number,
  longText,
  choice,
  recipe,
  orderItems,
  priceBreakdown,
}

class FieldSpec {
  const FieldSpec(
    this.key,
    this.label, {
    this.kind = InputKind.text,
    this.required = false,
    this.options = const [],
    this.hint,
    this.initialValue,
  });

  final String key;
  final String label;
  final InputKind kind;
  final bool required;
  final List<String> options;
  final String? hint;
  final String? initialValue;
}

class ModuleSpec {
  const ModuleSpec({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.fields,
    this.helpText = '',
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<FieldSpec> fields;
  final String helpText;
}

abstract final class ModuleCatalog {
  static const modules = <ModuleSpec>[
    ModuleSpec(
      id: 'inventory',
      title: 'Inventario',
      subtitle: 'Insumos, existencias y niveles mínimos',
      icon: Icons.inventory_2_outlined,
      helpText: 'Registra el stock real, unidad y mínimo de alerta. Usa Registrar compra para sumar una entrada; los cambios conservan historial.',
      fields: [
        FieldSpec('name', 'Nombre del insumo', required: true),
        FieldSpec(
          'unit',
          'Unidad de medida',
          required: true,
          initialValue: 'unidad',
        ),
        FieldSpec(
          'quantity',
          'Cantidad disponible',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec(
          'unitCost',
          'Costo por unidad (CUP)',
          kind: InputKind.number,
          required: true,
        ),
        FieldSpec(
          'minimum',
          'Stock mínimo',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec('supplier', 'Proveedor'),
        FieldSpec('date', 'Fecha de actualización', initialValue: _today),
        FieldSpec('notes', 'Observaciones', kind: InputKind.longText),
      ],
    ),
    ModuleSpec(
      id: 'purchases',
      title: 'Compras y proveedores',
      subtitle: 'Entradas de inventario y pagos a proveedores',
      icon: Icons.shopping_bag_outlined,
      helpText: 'Selecciona el insumo y la cantidad. La unidad y el costo se toman del inventario; puedes ajustar el costo y registrar pago en efectivo o transferencia.',
      fields: [
        FieldSpec('itemName', 'Nombre del insumo', required: true),
        FieldSpec(
          'quantity',
          'Cantidad comprada',
          kind: InputKind.number,
          required: true,
        ),
        FieldSpec(
          'unitCost',
          'Costo por unidad (CUP)',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec(
          'paidAmount',
          'Importe pagado (CUP)',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec('supplier', 'Proveedor'),
        FieldSpec('date', 'Fecha', initialValue: _today),
        FieldSpec(
          'paymentMethod',
          'Forma de pago',
          kind: InputKind.choice,
          options: ['Efectivo', 'Transferencia'],
          initialValue: 'Efectivo',
        ),
        FieldSpec(
          'notes',
          'Deuda pendiente / observaciones',
          kind: InputKind.longText,
        ),
      ],
    ),
    ModuleSpec(
      id: 'products',
      title: 'Productos, recetas y costos',
      subtitle: 'Fichas técnicas y márgenes de venta',
      icon: Icons.menu_book_outlined,
      helpText: 'Registra la cantidad de cada ingrediente necesaria para elaborar una unidad. El costo por unidad se calcula automáticamente.',
      fields: [
        FieldSpec('name', 'Nombre del producto', required: true),
        FieldSpec(
          'sellingPrice',
          'Precio de venta por unidad (CUP)',
          kind: InputKind.number,
          required: true,
        ),
        FieldSpec(
          'priceBreakdown',
          'Desglose y justificación del precio (CUP)',
          kind: InputKind.priceBreakdown,
          hint: 'Ej.: 700 panqueque + 100 merengue = 800 CUP. La suma debe coincidir con el precio de venta.',
        ),
        // Se conserva para no perder el mínimo de datos antiguos, pero ya no
        // se muestra aquí: ahora se define al registrar la producción.
        FieldSpec(
          'minimum',
          'Mínimo de producto para alerta',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec(
          'recipe',
          'Ingredientes',
          kind: InputKind.recipe,
          required: true,
          hint: '[{"name":"Harina","quantity":0.05}] — cantidad necesaria por unidad, en la unidad del inventario.',
        ),
        FieldSpec(
          'notes',
          'Observaciones / acceso autorizado',
          kind: InputKind.longText,
        ),
      ],
    ),
    ModuleSpec(
      id: 'production',
      title: 'Producción',
      subtitle: 'Producción diaria y consumo automático de receta',
      icon: Icons.bakery_dining_outlined,
      helpText: 'Indica la cantidad total producida. La app multiplica cada cantidad de ingrediente por las unidades producidas, descuenta el inventario y muestra el consumo calculado antes de guardar.',
      fields: [
        FieldSpec(
          'productName',
          'Producto (debe tener receta)',
          required: true,
        ),
        FieldSpec(
          'quantity',
          'Cantidad producida',
          kind: InputKind.number,
          required: true,
          hint: 'Se descontará cada ingrediente según su cantidad por unidad × cantidad producida.',
        ),
        FieldSpec(
          'defective',
          'Unidades defectuosas',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec(
          'lost',
          'Unidades perdidas',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec(
          'minimum',
          'Stock mínimo para alerta',
          kind: InputKind.number,
          hint: 'Opcional. Cuando la existencia del producto terminado quede en este nivel o menos, la app avisará. Déjalo vacío para conservar el mínimo actual.',
        ),
        FieldSpec('responsible', 'Responsable'),
        FieldSpec('date', 'Fecha', initialValue: _today),
        FieldSpec('notes', 'Observaciones', kind: InputKind.longText),
      ],
    ),
    ModuleSpec(
      id: 'customers',
      title: 'Clientes',
      subtitle: 'Contactos, direcciones y saldos',
      icon: Icons.people_outline,
      helpText: 'Los pedidos pueden crear el contacto automáticamente. El saldo pendiente se actualiza con cada cobro.',
      fields: [
        FieldSpec('customerName', 'Nombre del cliente', required: true),
        FieldSpec('phone', 'Teléfono'),
        FieldSpec('address', 'Dirección'),
        FieldSpec(
          'balance',
          'Saldo pendiente (CUP)',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec('notes', 'Observaciones', kind: InputKind.longText),
      ],
    ),
    ModuleSpec(
      id: 'orders',
      title: 'Pedidos',
      subtitle: 'Pedidos, pagos parciales y estados',
      icon: Icons.receipt_long_outlined,
      helpText: 'Añade uno o varios productos al pedido. El total se calcula con el precio de venta de cada uno × su cantidad; el costo de los ingredientes es interno. Registra cada abono con el botón de pago; solo se puede marcar como entregado cuando el total está cobrado.',
      fields: [
        FieldSpec('customerName', 'Cliente', required: true),
        FieldSpec(
          'items',
          'Productos del pedido',
          kind: InputKind.orderItems,
          required: true,
          hint: 'Puedes añadir varios productos y cantidades al mismo pedido.',
        ),
        // Se conservan como resumen para pedidos antiguos, PDF y reparto.
        FieldSpec('productName', 'Producto', required: true),
        FieldSpec(
          'quantity',
          'Cantidad',
          kind: InputKind.number,
          required: true,
        ),
        FieldSpec('requestedDate', 'Fecha de solicitud', initialValue: _today),
        FieldSpec(
          'deliveryDate',
          'Fecha de entrega',
          required: true,
          initialValue: _today,
        ),
        FieldSpec(
          'status',
          'Estado',
          kind: InputKind.choice,
          options: ['Pendiente', 'Preparado', 'Entregado', 'Cancelado'],
          initialValue: 'Pendiente',
        ),
        FieldSpec('address', 'Dirección de entrega'),
        FieldSpec('phone', 'Teléfono'),
        FieldSpec('notes', 'Observaciones', kind: InputKind.longText),
      ],
    ),
    ModuleSpec(
      id: 'delivery',
      title: 'Reparto diario',
      subtitle: 'Entregas vinculadas con los pedidos',
      icon: Icons.local_shipping_outlined,
      helpText: 'Filtra por fecha, marca cada entrega y comparte la lista del día. Los pedidos conectados se actualizan automáticamente.',
      fields: [
        FieldSpec('date', 'Fecha de reparto', initialValue: _today),
        FieldSpec('customerName', 'Cliente', required: true),
        FieldSpec('productName', 'Producto', required: true),
        FieldSpec(
          'quantity',
          'Cantidad',
          kind: InputKind.number,
          required: true,
        ),
        FieldSpec('address', 'Dirección'),
        FieldSpec('phone', 'Teléfono'),
        FieldSpec(
          'amount',
          'Importe a cobrar (CUP)',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec(
          'status',
          'Estado',
          kind: InputKind.choice,
          options: ['Pendiente', 'Preparado', 'Entregado', 'Cancelado'],
          initialValue: 'Pendiente',
        ),
        FieldSpec('notes', 'Observaciones', kind: InputKind.longText),
      ],
    ),
    ModuleSpec(
      id: 'cash',
      title: 'Finanzas',
      subtitle: 'Ingresos, gastos, cobros y pagos registrados',
      icon: Icons.account_balance_wallet_outlined,
      helpText: 'Registra ingresos y gastos. Si un gasto corresponde a una persona con participación configurada, puedes descontarlo de su saldo; de lo contrario se contabiliza como gasto general.',
      fields: [
        FieldSpec('name', 'Concepto', required: true),
        FieldSpec(
          'type',
          'Tipo',
          kind: InputKind.choice,
          options: ['Ingreso', 'Gasto'],
          required: true,
          initialValue: 'Ingreso',
        ),
        FieldSpec('category', 'Categoría', required: true),
        FieldSpec(
          'amount',
          'Importe (CUP)',
          kind: InputKind.number,
          required: true,
        ),
        FieldSpec(
          'dividendParticipant',
          'Descontar de',
          kind: InputKind.choice,
          initialValue: 'General',
        ),
        FieldSpec('date', 'Fecha', initialValue: _today),
        FieldSpec('responsible', 'Responsable'),
        FieldSpec('notes', 'Observaciones', kind: InputKind.longText),
      ],
    ),
    ModuleSpec(
      id: 'workers',
      title: 'Trabajadores y salarios',
      subtitle: 'Personal, pagos realizados y pendientes',
      icon: Icons.badge_outlined,
      helpText: 'Guarda el salario acordado y el historial de pagos. La reserva empresarial se controla en el cierre de ganancias.',
      fields: [
        FieldSpec('name', 'Nombre', required: true),
        FieldSpec('position', 'Cargo'),
        FieldSpec(
          'salary',
          'Salario acordado (CUP)',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec(
          'paidAmount',
          'Pagado (CUP)',
          kind: InputKind.number,
          initialValue: '0',
        ),
        FieldSpec('paymentDate', 'Fecha de pago'),
        FieldSpec(
          'notes',
          'Historial / observaciones',
          kind: InputKind.longText,
        ),
      ],
    ),
    ModuleSpec(
      id: 'contributions',
      title: 'Aportaciones y equipamiento',
      subtitle: 'Bienes y aportaciones separados de las ganancias',
      icon: Icons.precision_manufacturing_outlined,
      helpText: 'Documenta aportaciones y equipamiento por separado; no modifican porcentajes ni se consideran ganancias.',
      fields: [
        FieldSpec('name', 'Descripción del bien o aporte', required: true),
        FieldSpec(
          'participant',
          'Persona que aporta',
          kind: InputKind.choice,
          options: ['Propietario', 'Inversor', 'Empresa'],
          required: true,
        ),
        FieldSpec(
          'amount',
          'Importe (CUP)',
          kind: InputKind.number,
          required: true,
        ),
        FieldSpec('type', 'Tipo de compra'),
        FieldSpec('date', 'Fecha', initialValue: _today),
        FieldSpec('notes', 'Observaciones', kind: InputKind.longText),
      ],
    ),
  ];

  static const today = _today;
}

const _today = 'hoy';
