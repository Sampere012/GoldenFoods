import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../data/business_repository.dart';

abstract final class OrdersPdfExport {
  static List<Map<String, Object?>> filterOrders(
    List<Map<String, Object?>> orders, {
    String status = 'Todos',
    DateTime? from,
    DateTime? to,
  }) {
    final start = from == null
        ? null
        : DateTime(from.year, from.month, from.day);
    final end = to == null
        ? null
        : DateTime(to.year, to.month, to.day, 23, 59, 59, 999);
    return orders
        .where((order) {
          final orderStatus = order['status'] as String? ?? 'Pendiente';
          if (status == 'Pendientes' && orderStatus != 'Pendiente') {
            return false;
          }
          if (status != 'Todos' &&
              status != 'Pendientes' &&
              orderStatus != status) {
            return false;
          }
          if (start == null && end == null) return true;
          final deliveryDate = (order['deliveryDate'] as String?)?.trim();
          final date = DateTime.tryParse(
            deliveryDate == null || deliveryDate.isEmpty
                ? order['requestedDate'] as String? ?? ''
                : deliveryDate,
          );
          if (date == null) return false;
          return (start == null || !date.isBefore(start)) &&
              (end == null || !date.isAfter(end));
        })
        .toList(growable: false);
  }

  static Future<Uint8List> build({
    required List<Map<String, Object?>> orders,
    String status = 'Todos',
    DateTime? from,
    DateTime? to,
    DateTime? generatedAt,
  }) async {
    final filtered = filterOrders(orders, status: status, from: from, to: to);
    final total = filtered.fold<double>(0, (sum, order) => sum + _total(order));
    final paid = filtered.fold<double>(
      0,
      (sum, order) => sum + _number(order['paidAmount']),
    );
    final quantity = filtered.fold<double>(
      0,
      (sum, order) => sum + _number(order['quantity']),
    );
    final dateFormat = DateFormat('dd/MM/yyyy');
    final dateRange = from == null && to == null
        ? 'Todas las fechas'
        : '${from == null ? 'Inicio' : dateFormat.format(from)} - '
              '${to == null ? 'Hoy' : dateFormat.format(to)}';
    final created = generatedAt ?? DateTime.now();
    final regularFont = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'),
    );
    final boldFont = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'),
    );
    final document = pw.Document(
      theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
    );
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        header: (_) => pw.Container(
          alignment: pw.Alignment.centerRight,
          padding: const pw.EdgeInsets.only(bottom: 8),
          child: pw.Text(
            'GOLDEN FOODS',
            style: pw.TextStyle(
              color: PdfColors.amber800,
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
        footer: (context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          padding: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'Pagina ${context.pageNumber} de ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
        ),
        build: (_) => [
          pw.Text(
            'PEDIDOS - GOLDEN FOODS',
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Exportado: ${DateFormat('dd/MM/yyyy HH:mm').format(created)}'
            '    Estado: $status    Entrega: $dateRange',
            style: const pw.TextStyle(fontSize: 9),
          ),
          pw.SizedBox(height: 14),
          if (filtered.isEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.all(18),
              child: pw.Text('No hay pedidos para los filtros seleccionados.'),
            )
          else
            pw.TableHelper.fromTextArray(
              headers: const [
                '#',
                'Fechas',
                'Cliente / contacto',
                'Producto / cantidad',
                'Importe',
                'Pagado',
                'Pendiente',
                'Estado',
              ],
              data: [
                for (var index = 0; index < filtered.length; index++)
                  _row(filtered[index], index + 1, dateFormat),
              ],
              headerStyle: pw.TextStyle(
                fontSize: 8,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(
                color: PdfColors.blueGrey800,
              ),
              cellStyle: const pw.TextStyle(fontSize: 7),
              cellPadding: const pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: 6,
              ),
              border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
              columnWidths: {
                0: const pw.FixedColumnWidth(24),
                1: const pw.FlexColumnWidth(1.1),
                2: const pw.FlexColumnWidth(2.2),
                3: const pw.FlexColumnWidth(1.5),
                4: const pw.FlexColumnWidth(1.2),
                5: const pw.FlexColumnWidth(1),
                6: const pw.FlexColumnWidth(1),
                7: const pw.FlexColumnWidth(0.9),
              },
            ),
          pw.SizedBox(height: 14),
          pw.Text(
            'RESUMEN   Pedidos: ${filtered.length}'
            '   Unidades: ${_quantity(quantity)}'
            '   Total: ${_money(total)}'
            '   Pagado: ${_money(paid)}'
            '   Pendiente: ${_money(total - paid)}',
            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
    return document.save();
  }

  static List<String> _row(
    Map<String, Object?> order,
    int index,
    DateFormat dateFormat,
  ) {
    final total = _total(order);
    final paid = _number(order['paidAmount']);
    return [
      '$index',
      'Solicitud: ${_date(order['requestedDate'], dateFormat)}\n'
          'Entrega: ${_date(order['deliveryDate'], dateFormat)}',
      [order['customerName'], order['phone'], order['address'], order['notes']]
          .where((value) => value != null && '$value'.trim().isNotEmpty)
          .join('\n'),
      BusinessRepository.orderLines(order).isEmpty
          ? '${order['productName'] ?? ''}\nCantidad: ${_quantity(_number(order['quantity']))}'
          : BusinessRepository.orderLines(order).map(_lineText).join('\n'),
      'Unitario: ${_money(_number(order['unitPrice']))}\n'
          'Total: ${_money(total)}',
      _money(paid),
      _money(total - paid),
      order['status'] as String? ?? 'Pendiente',
    ];
  }

  static String _lineText(Map<String, Object?> line) {
    final text =
        '${line['productName']} · ${_quantity(_number(line['quantity']))} uds\n'
        'Unitario: ${_money(_number(line['unitPrice']))}';
    final breakdown = BusinessRepository.normalizePriceBreakdown(
      line['priceBreakdown'],
      expectedTotal: _number(line['unitPrice']),
    );
    final parts = breakdown['components']! as List<Map<String, Object?>>;
    if (parts.isEmpty) return text;
    final detail = parts
        .take(3)
        .map((part) => '${part['label']}: ${_money(_number(part['amount']))}')
        .join(' · ');
    final suffix = parts.length > 3 ? ' · …' : '';
    return '$text\nDesglose: $detail$suffix';
  }

  static String _date(Object? value, DateFormat format) {
    final date = DateTime.tryParse(value as String? ?? '');
    return date == null ? 'Sin fecha' : format.format(date);
  }

  static double _total(Map<String, Object?> order) {
    final total = _number(order['total']);
    return total > 0
        ? total
        : _number(order['quantity']) * _number(order['unitPrice']);
  }

  static double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  static String _money(double value) =>
      '${NumberFormat('#,##0.00', 'es').format(value)} CUP';

  static String _quantity(double value) =>
      NumberFormat('#,##0.##', 'es').format(value);
}
