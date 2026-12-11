import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../models/app_role.dart';
import '../services/permission_service.dart';
import '../models/payment_method.dart';
import '../services/export_service.dart';
import '../services/file_delivery.dart';
import '../services/payment_receipt_service.dart';

void openPaymentReceipt(BuildContext context, int paymentId) {
  if (PermissionService.role == AppRole.auditor) return;
  Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => _PaymentReceiptScreen(paymentId: paymentId),
  ));
}

class PaymentReceiptButton extends StatelessWidget {
  const PaymentReceiptButton({super.key, required this.paymentId});
  final int? paymentId;

  @override
  Widget build(BuildContext context) => PermissionService.role == AppRole.auditor
      ? const SizedBox.shrink()
      : IconButton(
        tooltip: 'وصل دفع PDF',
        icon: const Icon(Icons.receipt_long_outlined),
        onPressed: paymentId == null
            ? null
            : () => openPaymentReceipt(context, paymentId!),
      );
}

class _PaymentReceiptScreen extends StatefulWidget {
  const _PaymentReceiptScreen({required this.paymentId});
  final int paymentId;

  @override
  State<_PaymentReceiptScreen> createState() => _PaymentReceiptScreenState();
}

class _PaymentReceiptScreenState extends State<_PaymentReceiptScreen> {
  final _receipts = PaymentReceiptService();
  final _pdf = ExportService();
  late Future<PaymentReceipt> _receipt;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _receipt = _receipts.load(widget.paymentId);
  }

  Future<void> _output({required bool print}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // Recheck the receipt immediately before any export.
      final current = await _receipts.load(widget.paymentId, issue: true);
      final pdf = await _pdf.paymentReceiptPdf(current);
      if (!mounted) return;
      setState(() => _receipt = Future.value(current));
      if (print) {
        await Printing.layoutPdf(
            name: current.fileName,
            format: PdfPageFormat.a4,
            onLayout: (_) async => pdf);
      } else {
        await deliverFile(current.fileName, pdf);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تعذّر إخراج الوصل. تحقّق من الدفعة أو جرّب مرة أخرى.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('وصل دفع')),
        body: FutureBuilder<PaymentReceipt>(
          future: _receipt,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => setState(
                      () => _receipt = _receipts.load(widget.paymentId)),
                  child: const Text(
                      'الدفعة غير متاحة أو لا تملك صلاحية عرضها. أعد المحاولة.'),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final receipt = snapshot.data!;
            final payment = receipt.payment;
            final theme = Theme.of(context);
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(receipt.memberName,
                            style: theme.textTheme.titleLarge),
                        const SizedBox(height: 6),
                        Text('رقم الوصل: ${receipt.receiptNumber}'),
                        if (!receipt.provisional)
                          Text('تاريخ إصدار الوصل: ${receipt.dateLabel}'),
                        Text(
                            'تاريخ الدفعة: ${payment.paymentDate ?? 'غير مسجل'}'),
                        Text(
                            'طريقة الدفع: ${PaymentMethod.labelOf(payment.paymentMethod)}'),
                        if (receipt.provisional)
                          const Text('معاينة مؤقتة حتى اعتماد الوصل.'),
                        Text(
                            'إجمالي الدفعة: ${PaymentReceipt.amount(payment.totalAmount)}'),
                        const Divider(height: 24),
                        Text(receipt.debtMessage,
                            style: theme.textTheme.titleMedium),
                        const SizedBox(height: 6),
                        Text('تاريخ الرصيد: ${receipt.dateLabel}.'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _output(print: false),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('حفظ أو تنزيل PDF'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _output(print: true),
                      icon: const Icon(Icons.print_outlined),
                      label: const Text('طباعة الوصل'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      );
}
