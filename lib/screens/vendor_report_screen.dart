import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:fl_chart/fl_chart.dart';

import '../database/database_helper.dart';
import '../utils/constants.dart';
import '../utils/order_date_utils.dart';
import '../utils/vendor_analytics_helper.dart';
import '../widgets/status_indicator.dart';

class VendorReportScreen extends StatefulWidget {
  const VendorReportScreen({super.key});

  @override
  State<VendorReportScreen> createState() => _VendorReportScreenState();
}

class _VendorReportScreenState extends State<VendorReportScreen> {
  final List<String> vendors = [];

  String? selectedVendor;
  String selectedDeliveryStatus = 'Both';

  DateTime? fromDate;
  DateTime? toDate;

  String? savedPdfPath;
  String? savedPdfLocation;

  bool isLoading = true;
  bool isGenerating = false;

  // Analytics state variables
  late VendorAnalyticsData analyticsData;
  bool analyticsLoading = true;

  // Period filtering for analytics
  int selectedYear = DateTime.now().year;
  int? selectedMonth; // null = all time, 1-12 = specific month
  String analyticsPeriodLabel = 'All Time';

  // Scroll controllers - one per tab. Scroll position is maintained
  // independently; switching tabs does NOT reset scroll position.
  final ScrollController _pdfScrollController = ScrollController();
  final ScrollController _analyticsScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    loadVendors();
    loadAnalytics();
  }

  @override
  void dispose() {
    _pdfScrollController.dispose();
    _analyticsScrollController.dispose();
    super.dispose();
  }

  Future<void> loadVendors() async {
    try {
      final data = await DatabaseHelper.instance.getVendors();

      if (!mounted) return;

      setState(() {
        vendors
          ..clear()
          ..addAll(data);
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      showMessage("Error loading vendors: $e");
    }
  }

  Future<void> loadAnalytics({int? month, int? year}) async {
    try {
      final allOrders = await DatabaseHelper.instance
          .getAllOrdersForAnalytics();

      if (!mounted) return;

      // Filter orders by selected month/year
      final filteredOrders = _filterOrdersByPeriod(allOrders, month, year);

      // Update period label
      String periodLabel = 'All Time';
      if (month != null && year != null) {
        final monthName = _getMonthName(month);
        periodLabel = '$monthName $year';
      } else if (year != null && month == null) {
        periodLabel = 'Year $year';
      }

      final analytics = VendorAnalyticsHelper.calculateAnalytics(
        filteredOrders,
      );

      setState(() {
        analyticsData = analytics;
        analyticsLoading = false;
        analyticsPeriodLabel = periodLabel;
        selectedMonth = month;
        selectedYear = year ?? DateTime.now().year;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        analyticsLoading = false;
        analyticsData = VendorAnalyticsData(
          revenueData: [],
          orderData: [],
          totalRevenue: 0.0,
          totalOrders: 0,
          totalVendors: 0,
          hasValidData: false,
          emptyStateMessage: 'Error loading analytics: $e',
        );
      });

      showMessage("Error loading analytics: $e");
    }
  }

  List<Map<String, dynamic>> _filterOrdersByPeriod(
    List<Map<String, dynamic>> orders,
    int? month,
    int? year,
  ) {
    if (month == null && year == null) {
      return orders; // Return all orders
    }

    return orders.where((order) {
      final orderDate = parseOrderDate(order['orderDate']);
      if (orderDate == null) return false;

      if (month != null && year != null) {
        // Filter by specific month and year
        return orderDate.month == month && orderDate.year == year;
      } else if (year != null) {
        // Filter by year only
        return orderDate.year == year;
      }

      return true;
    }).toList();
  }

  String _getMonthName(int month) {
    const monthNames = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return monthNames[month - 1];
  }

  Future<void> pickDate(bool isFromDate) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );

    if (picked == null) return;

    setState(() {
      if (isFromDate) {
        fromDate = picked;
      } else {
        toDate = picked;
      }
    });
  }

  Future<void> generatePdf() async {
    final vendorName = selectedVendor;

    if (vendorName == null || vendorName.isEmpty) {
      showMessage("Please select a vendor.");
      return;
    }

    if (fromDate == null || toDate == null) {
      showMessage("Please select From Date and To Date.");
      return;
    }

    setState(() {
      isGenerating = true;
      savedPdfPath = null;
      savedPdfLocation = null;
    });

    try {
      final allOrders = await DatabaseHelper.instance.getOrdersForPdfReport(
        vendorName,
      );

      final startDate = DateTime(
        fromDate!.year,
        fromDate!.month,
        fromDate!.day,
      );
      final endDateExclusive = DateTime(
        toDate!.year,
        toDate!.month,
        toDate!.day,
      ).add(const Duration(days: 1));

      bool isDelivered(Map<String, dynamic> order) {
        final value = order['delivered'];

        if (value is bool) return value;
        if (value is num) return value == 1;

        final text = value?.toString().trim().toLowerCase();
        return text == '1' || text == 'true';
      }

      final dateFilteredOrders = allOrders.where((order) {
        final parsedDate = parseOrderDate(order['orderDate']);

        if (parsedDate == null) return false;

        final orderDate = DateTime(
          parsedDate.year,
          parsedDate.month,
          parsedDate.day,
        );

        return !orderDate.isBefore(startDate) &&
            orderDate.isBefore(endDateExclusive);
      }).toList();

      final deliveredOrders = dateFilteredOrders.where(isDelivered).toList();

      final undeliveredOrders = dateFilteredOrders
          .where((order) => !isDelivered(order))
          .toList();

      List<Map<String, dynamic>> selectedOrders;

      if (selectedDeliveryStatus == 'Delivered') {
        selectedOrders = deliveredOrders;
      } else if (selectedDeliveryStatus == 'Undelivered') {
        selectedOrders = undeliveredOrders;
      } else {
        selectedOrders = dateFilteredOrders;
      }

      if (selectedOrders.isEmpty) {
        showMessage("No orders found.");
        return;
      }

      double quantityTotal(List<Map<String, dynamic>> orders) {
        return orders.fold<double>(
          0,
          (sum, order) => sum + readDouble(order['quantity']),
        );
      }

      double amountTotal(List<Map<String, dynamic>> orders) {
        return orders.fold<double>(
          0,
          (sum, order) => sum + readDouble(order['totalAmount']),
        );
      }

      final pdf = pw.Document();
      final now = DateTime.now();
      final reportDate = formatDate(now);

      final sections = <pw.Widget>[];

      void addSection(String title, List<Map<String, dynamic>> orders) {
        if (orders.isEmpty) return;

        sections.add(
          pw.Text(
            title,
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
        );
        sections.add(pw.SizedBox(height: 8));
        sections.add(
          buildHeader(
            vendorName,
            fromDate!,
            toDate!,
            reportDate,
            orders.length,
          ),
        );
        sections.add(pw.SizedBox(height: 16));
        sections.add(buildOrdersTable(orders));
        sections.add(pw.SizedBox(height: 12));
        sections.add(
          buildSummary(
            orders.length,
            quantityTotal(orders),
            amountTotal(orders),
          ),
        );
        sections.add(pw.SizedBox(height: 22));
      }

      if (selectedDeliveryStatus == 'Both') {
        addSection('DELIVERED ORDERS', deliveredOrders);
        addSection('UNDELIVERED ORDERS', undeliveredOrders);
      } else if (selectedDeliveryStatus == 'Delivered') {
        addSection('DELIVERED ORDERS', deliveredOrders);
      } else {
        addSection('UNDELIVERED ORDERS', undeliveredOrders);
      }

      if (selectedDeliveryStatus == 'Both') {
        sections.add(
          pw.Text(
            'COMBINED TOTALS',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
        );
        sections.add(pw.SizedBox(height: 8));
        sections.add(
          buildSummary(
            selectedOrders.length,
            quantityTotal(selectedOrders),
            amountTotal(selectedOrders),
          ),
        );
      }

      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (context) => sections,
        ),
      );

      final statusSuffix = selectedDeliveryStatus.toLowerCase().replaceAll(
        ' ',
        '_',
      );

      final fileName =
          '${buildFileName(vendorName, reportDate).replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '')}_$statusSuffix.pdf';

      final savedPdf = await savePdfFile(fileName, await pdf.save());

      if (!mounted) return;

      setState(() {
        savedPdfPath = savedPdf['reference'];
        savedPdfLocation = savedPdf['location'];
      });

      showMessage("PDF saved successfully.\n${savedPdf['location']}");
    } catch (e) {
      if (!mounted) return;
      showMessage("Error generating PDF: $e");
    } finally {
      if (mounted) {
        setState(() {
          isGenerating = false;
        });
      }
    }
  }

  static const MethodChannel _pdfDownloadChannel = MethodChannel(
    'com.jandsons.enterprises/pdf_downloads',
  );

  Future<Map<String, String>> savePdfFile(
    String fileName,
    List<int> bytes,
  ) async {
    if (Platform.isAndroid) {
      final result = await _pdfDownloadChannel.invokeMapMethod<String, dynamic>(
        'savePdfToDownloads',
        {'fileName': fileName, 'bytes': Uint8List.fromList(bytes)},
      );

      if (result == null ||
          result['uri'] == null ||
          result['location'] == null) {
        throw Exception('Android did not return the saved PDF location.');
      }

      return {
        'reference': result['uri'].toString(),
        'location': result['location'].toString(),
      };
    }

    // Preserve existing desktop save behavior.
    final outputDirectories = <Directory>[];
    final downloadsDirectory = await findDownloadsDirectory();

    if (downloadsDirectory != null) {
      outputDirectories.add(downloadsDirectory);
    }

    outputDirectories.add(await getApplicationDocumentsDirectory());

    Object? lastError;

    for (final directory in outputDirectories) {
      try {
        if (!await directory.exists()) {
          await directory.create(recursive: true);
        }

        final file = File(
          '${directory.path}${Platform.pathSeparator}$fileName',
        );

        await file.writeAsBytes(bytes, flush: true);
        return {'reference': file.path, 'location': file.path};
      } catch (e) {
        lastError = e;
      }
    }

    throw Exception("Unable to save PDF: $lastError");
  }

  Future<Directory?> findDownloadsDirectory() async {
    final possiblePaths = <String>[
      if (Platform.isAndroid) '/storage/emulated/0/Download',
      if (Platform.isWindows && Platform.environment['USERPROFILE'] != null)
        '${Platform.environment['USERPROFILE']}\\Downloads',
      if ((Platform.isLinux || Platform.isMacOS) &&
          Platform.environment['HOME'] != null)
        '${Platform.environment['HOME']}/Downloads',
    ];

    for (final path in possiblePaths) {
      final directory = Directory(path);
      if (await directory.exists()) {
        return directory;
      }
    }

    return null;
  }

  pw.Widget buildHeader(
    String vendorName,
    DateTime fromDate,
    DateTime toDate,
    String generatedOn,
    int totalOrders,
  ) {
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.all(14),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey700, width: 1),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          // Company Name
          pw.Center(
            child: pw.Text(
              "J & SONS ENTERPRISES",
              style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold),
            ),
          ),

          pw.SizedBox(height: 4),

          // Report Title
          pw.Center(
            child: pw.Text(
              "ORDER REPORT",
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
          ),

          pw.SizedBox(height: 8),

          // Divider
          pw.Divider(thickness: 1, color: PdfColors.grey700),

          pw.SizedBox(height: 10),

          // Vendor Name
          pw.Text(
            "Vendor Name : $vendorName",
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),

          pw.SizedBox(height: 10),

          // Report Period
          pw.Text(
            "Report Period",
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),

          pw.SizedBox(height: 4),

          pw.Text(
            "From : ${formatDate(fromDate)}",
            style: const pw.TextStyle(fontSize: 12),
          ),

          pw.Text(
            "To      : ${formatDate(toDate)}",
            style: const pw.TextStyle(fontSize: 12),
          ),

          pw.SizedBox(height: 10),

          // Generated On
          pw.Text(
            "Generated On : $generatedOn",
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),

          pw.SizedBox(height: 6),

          // Total Orders
          pw.Text(
            "Total Orders : $totalOrders",
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
  }

  pw.Widget buildOrdersTable(List<Map<String, dynamic>> orders) {
    const border = pw.TableBorder(
      top: pw.BorderSide(color: PdfColors.grey700, width: 0.7),
      bottom: pw.BorderSide(color: PdfColors.grey700, width: 0.7),
      left: pw.BorderSide(color: PdfColors.grey700, width: 0.7),
      right: pw.BorderSide(color: PdfColors.grey700, width: 0.7),
      horizontalInside: pw.BorderSide(color: PdfColors.grey500, width: 0.5),
      verticalInside: pw.BorderSide(color: PdfColors.grey500, width: 0.5),
    );

    return pw.Table(
      border: border,
      columnWidths: const {
        0: pw.FlexColumnWidth(1.4),
        1: pw.FlexColumnWidth(1.1),
        2: pw.FlexColumnWidth(1.7),
        3: pw.FlexColumnWidth(0.8),
        4: pw.FlexColumnWidth(0.9),
        5: pw.FlexColumnWidth(1.1),
      },
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.blueGrey100),
          children: [
            buildTableHeader("Vendor", align: pw.TextAlign.left),
            buildTableHeader("Order Number", align: pw.TextAlign.left),
            buildTableHeader("Product Name", align: pw.TextAlign.left),
            buildTableHeader("Quantity"),
            buildTableHeader("Price"),
            buildTableHeader("Total Amount"),
          ],
        ),
        ...orders.asMap().entries.map((entry) {
          final index = entry.key;
          final order = entry.value;

          return pw.TableRow(
            decoration: pw.BoxDecoration(
              color: index.isEven ? PdfColors.white : PdfColors.grey100,
            ),
            children: [
              buildTableCell(order['vendorName'].toString(), isText: true),
              buildTableCell(order['orderNumber'].toString(), isText: true),
              buildTableCell(order['productName'].toString(), isText: true),
              buildTableCell(formatNumber(readDouble(order['quantity']))),
              buildTableCell(formatCurrency(readDouble(order['price']))),
              buildTableCell(formatCurrency(readDouble(order['totalAmount']))),
            ],
          );
        }),
      ],
    );
  }

  pw.Widget buildTableHeader(
    String text, {
    pw.TextAlign align = pw.TextAlign.center,
  }) {
    return pw.Container(
      height: 30,
      alignment: align == pw.TextAlign.left
          ? pw.Alignment.centerLeft
          : pw.Alignment.center,
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 7),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
      ),
    );
  }

  pw.Widget buildTableCell(String text, {bool isText = false}) {
    return pw.Container(
      constraints: const pw.BoxConstraints(minHeight: 28),
      alignment: isText ? pw.Alignment.centerLeft : pw.Alignment.center,
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: pw.Text(
        text,
        textAlign: isText ? pw.TextAlign.left : pw.TextAlign.center,
        style: const pw.TextStyle(fontSize: 10),
      ),
    );
  }

  pw.Widget buildSummary(
    int totalOrders,
    double totalQuantity,
    double grandTotal,
  ) {
    return pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Container(
        width: 230,
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColors.grey700, width: 0.8),
          color: PdfColors.grey100,
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            buildSummaryRow("Total Orders", totalOrders.toString()),
            buildSummaryRow("Total Quantity", formatNumber(totalQuantity)),
            buildSummaryRow("Grand Total Amount", formatCurrency(grandTotal)),
          ],
        ),
      ),
    );
  }

  pw.Widget buildSummaryRow(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            value,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Future<void> openPdf() async {
    final reference = savedPdfPath;

    if (reference == null || reference.isEmpty) {
      return;
    }

    try {
      if (Platform.isAndroid) {
        await _pdfDownloadChannel.invokeMethod<bool>('openPdfUri', {
          'uri': reference,
        });
      } else {
        await OpenFile.open(reference);
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      showMessage(e.message ?? 'Unable to open PDF.');
    } catch (e) {
      if (!mounted) return;
      showMessage("Error opening PDF: $e");
    }
  }

  String buildFileName(String vendorName, String reportDate) {
    final safeVendorName = vendorName
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');

    return 'Vendor_Report_${safeVendorName}_$reportDate.pdf';
  }

  String formatDate(DateTime date) {
    final year = date.year.toString().padLeft(4, '0');
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');

    return '$year-$month-$day';
  }

  String formatCurrency(double value) {
    return value.toStringAsFixed(2);
  }

  String formatNumber(double value) {
    if (value == value.roundToDouble()) {
      return value.toInt().toString();
    }

    return value.toStringAsFixed(2);
  }

  double readDouble(dynamic value) {
    if (value is num) {
      return value.toDouble();
    }

    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  void showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _buildAnalyticsSection() {
    if (analyticsLoading) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            margin: const EdgeInsets.all(AppSpacing.large),
            child: const Padding(
              padding: EdgeInsets.all(AppSpacing.xxLarge),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: AppSpacing.large),
                  Text('Loading vendor analytics...'),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      controller: _analyticsScrollController,
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.large),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildReportIntro(
                  'Vendor analytics',
                  'Review order activity and value by vendor for the selected period.',
                  Icons.insights_outlined,
                  AppColors.accentPurple,
                ),
                _buildPeriodSelectionControls(),
                const SizedBox(height: AppSpacing.large),
                if (analyticsData.hasValidData) ...[
                  _buildKpiGrid(),
                  const SizedBox(height: AppSpacing.large),
                  _buildSectionHeader('Revenue by vendor'),
                  const SizedBox(height: AppSpacing.medium),
                  _buildRevenueSection(),
                  const SizedBox(height: AppSpacing.large),
                  _buildSectionHeader('Orders by vendor'),
                  const SizedBox(height: AppSpacing.medium),
                  _buildOrdersSection(),
                ] else ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xxLarge),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.bar_chart_rounded,
                            size: 36,
                            color: AppColors.secondary,
                          ),
                          const SizedBox(height: AppSpacing.medium),
                          Text(
                            analyticsData.emptyStateMessage,
                            style: Theme.of(context).textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: AppSpacing.small),
                          Text(
                            'Try selecting a different month or year to view vendor analytics.',
                            style: Theme.of(context).textTheme.bodyMedium,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Text(
      title,
      style: Theme.of(context).textTheme.titleMedium,
    );
  }

  Widget _buildKpiGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final int columnCount;
        if (constraints.maxWidth < 600) {
          columnCount = 1;
        } else if (constraints.maxWidth <= 900) {
          columnCount = 2;
        } else {
          columnCount = 3;
        }

        final cardWidth = (constraints.maxWidth -
                AppSpacing.medium * (columnCount - 1)) /
            columnCount;

        return Wrap(
          spacing: AppSpacing.medium,
          runSpacing: AppSpacing.medium,
          children: [
            _buildKpiCard(
              'Total Vendors',
              analyticsData.totalVendors.toString(),
              Icons.storefront_outlined,
              AppColors.accentBlue,
              cardWidth,
            ),
            _buildKpiCard(
              'Total Orders',
              analyticsData.totalOrders.toString(),
              Icons.receipt_long_outlined,
              AppColors.accentOrange,
              cardWidth,
            ),
            _buildKpiCard(
              'Total Order Value',
              VendorAnalyticsHelper.formatCurrency(analyticsData.totalRevenue),
              Icons.payments_outlined,
              AppColors.secondary,
              cardWidth,
            ),
          ],
        );
      },
    );
  }

  Widget _buildKpiCard(
    String label,
    String value,
    IconData icon,
    Color accentColor,
    double width,
  ) {
    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 120),
      padding: const EdgeInsets.all(AppSpacing.large),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.medium),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.small),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(AppRadii.small),
            ),
            child: Icon(icon, color: accentColor, size: 24),
          ),
          const SizedBox(height: AppSpacing.large),
          Text(
            value,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: AppSpacing.xSmall),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRevenueLegend(List<VendorRevenueData> data) {
    final colors = _getChartColors(data.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: List.generate(data.length, (index) {
        final item = data[index];
        final color = colors[index];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xSmall),
          child: Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: AppSpacing.small),
              Expanded(
                child: Text(
                  item.vendorName,
                  style: Theme.of(context).textTheme.bodyMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppSpacing.small),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    VendorAnalyticsHelper.formatCurrency(item.totalRevenue),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  Text(
                    '${item.percentage.toStringAsFixed(1)}%',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildOrdersLegend(List<VendorOrderData> data) {
    final colors = _getChartColors(data.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: List.generate(data.length, (index) {
        final item = data[index];
        final color = colors[index];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xSmall),
          child: Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: AppSpacing.small),
              Expanded(
                child: Text(
                  item.vendorName,
                  style: Theme.of(context).textTheme.bodyMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppSpacing.small),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    item.orderCount.toString(),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  Text(
                    '${item.percentage.toStringAsFixed(1)}%',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildReportIntro(
    String title,
    String subtitle,
    IconData icon,
    Color accentColor,
  ) {
    return Padding(
      padding: const EdgeInsets.only(
        left: AppSpacing.small,
        right: AppSpacing.small,
        bottom: AppSpacing.large,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.medium),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadii.medium),
            ),
            child: Icon(icon, color: accentColor),
          ),
          const SizedBox(width: AppSpacing.medium),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: AppSpacing.xSmall),
                Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPeriodSelectionControls() {
    final currentYear = DateTime.now().year;
    final years = List.generate(5, (index) => currentYear - index);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.large),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final allTimeButton = ElevatedButton(
              onPressed: loadAnalytics,
              style: ElevatedButton.styleFrom(
                backgroundColor: analyticsPeriodLabel == 'All Time'
                    ? AppColors.primary
                    : AppColors.surface,
                foregroundColor: analyticsPeriodLabel == 'All Time'
                    ? AppColors.onPrimary
                    : AppColors.textPrimary,
                side: const BorderSide(color: AppColors.divider),
              ),
              child: const Text('All Time'),
            );
            final yearDropdown = DropdownButtonFormField<int>(
              initialValue: selectedYear,
              decoration: const InputDecoration(labelText: 'Year'),
              items: years
                  .map(
                    (year) => DropdownMenuItem(
                      value: year,
                      child: Text(year.toString()),
                    ),
                  )
                  .toList(),
              onChanged: (year) {
                if (year != null) loadAnalytics(year: year);
              },
            );
            final monthDropdown = DropdownButtonFormField<int>(
              initialValue: selectedMonth,
              decoration: const InputDecoration(labelText: 'Month'),
              items: [
                const DropdownMenuItem(value: null, child: Text('All Months')),
                ...List.generate(12, (index) {
                  final month = index + 1;
                  return DropdownMenuItem(
                    value: month,
                    child: Text(_getMonthName(month)),
                  );
                }),
              ],
              onChanged: (month) {
                if (month == null) {
                  loadAnalytics(year: selectedYear);
                } else {
                  loadAnalytics(month: month, year: selectedYear);
                }
              },
            );
            final isWide = constraints.maxWidth >= 760;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Reporting period',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.large),
                if (isWide)
                  Row(
                    children: [
                      Expanded(child: allTimeButton),
                      const SizedBox(width: AppSpacing.medium),
                      Expanded(child: yearDropdown),
                      const SizedBox(width: AppSpacing.medium),
                      Expanded(child: monthDropdown),
                    ],
                  )
                else ...[
                  Row(
                    children: [
                      Expanded(child: allTimeButton),
                      const SizedBox(width: AppSpacing.medium),
                      Expanded(child: yearDropdown),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.medium),
                  monthDropdown,
                ],
                const SizedBox(height: AppSpacing.medium),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.small,
                  children: [
                    const Icon(
                      Icons.calendar_month_outlined,
                      size: 18,
                      color: AppColors.secondary,
                    ),
                    Text(
                      'Showing: $analyticsPeriodLabel',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppColors.secondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildRevenueSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.large),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final chart = PieChart(
              PieChartData(
                sections: _buildRevenuePieChartSections(),
                centerSpaceRadius: 28,
                sectionsSpace: 3,
              ),
            );
            final legend = _buildRevenueLegend(analyticsData.revenueData);

            if (constraints.maxWidth >= 680) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 320, height: 280, child: chart),
                  const SizedBox(width: AppSpacing.xLarge),
                  Expanded(child: legend),
                ],
              );
            }

            return Column(
              children: [
                SizedBox(height: 280, child: chart),
                const SizedBox(height: AppSpacing.medium),
                legend,
              ],
            );
          },
        ),
      ),
    );
  }

  List<PieChartSectionData> _buildRevenuePieChartSections() {
    final sections = <PieChartSectionData>[];
    final colors = _getChartColors(analyticsData.revenueData.length);

    for (int i = 0; i < analyticsData.revenueData.length; i++) {
      final data = analyticsData.revenueData[i];
      sections.add(
        PieChartSectionData(
          color: colors[i],
          value: data.totalRevenue,
          title: '${data.percentage.toStringAsFixed(1)}%',
          radius: 100,
          titleStyle: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
      );
    }

    return sections;
  }

  Widget _buildOrdersSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.large),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final chart = PieChart(
              PieChartData(
                sections: _buildOrdersPieChartSections(),
                centerSpaceRadius: 28,
                sectionsSpace: 3,
              ),
            );
            final legend = _buildOrdersLegend(analyticsData.orderData);

            if (constraints.maxWidth >= 680) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 320, height: 280, child: chart),
                  const SizedBox(width: AppSpacing.xLarge),
                  Expanded(child: legend),
                ],
              );
            }

            return Column(
              children: [
                SizedBox(height: 280, child: chart),
                const SizedBox(height: AppSpacing.medium),
                legend,
              ],
            );
          },
        ),
      ),
    );
  }

  List<PieChartSectionData> _buildOrdersPieChartSections() {
    final sections = <PieChartSectionData>[];
    final colors = _getChartColors(analyticsData.orderData.length);

    for (int i = 0; i < analyticsData.orderData.length; i++) {
      final data = analyticsData.orderData[i];
      sections.add(
        PieChartSectionData(
          color: colors[i],
          value: data.orderCount.toDouble(),
          title: '${data.percentage.toStringAsFixed(1)}%',
          radius: 100,
          titleStyle: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
      );
    }

    return sections;
  }

  List<Color> _getChartColors(int count) {
    final colors = [
      AppColors.primary,
      AppColors.secondary,
      const Color(0xFFB7791F),
      const Color(0xFF4F6D7A),
      const Color(0xFF6B5B95),
      const Color(0xFF547A5A),
      const Color(0xFFB05A4A),
      const Color(0xFF3976A8),
      const Color(0xFF8A6D3B),
      const Color(0xFF5C7A83),
    ];

    // If we need more colors than available, cycle through them
    if (count <= colors.length) {
      return colors.sublist(0, count);
    }

    final result = <Color>[];
    for (int i = 0; i < count; i++) {
      result.add(colors[i % colors.length]);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Vendor reports'),
          bottom: const TabBar(
            tabs: [
              Tab(
                icon: Icon(Icons.picture_as_pdf_outlined),
                text: 'PDF report',
              ),
              Tab(icon: Icon(Icons.insights_outlined), text: 'Analytics'),
            ],
          ),
        ),
        body: isLoading
            ? Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Card(
                    margin: const EdgeInsets.all(AppSpacing.large),
                    child: const Padding(
                      padding: EdgeInsets.all(AppSpacing.xxLarge),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: AppSpacing.large),
                          Text('Loading report data...'),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : TabBarView(
                children: [
                  SingleChildScrollView(
                    controller: _pdfScrollController,
                    child: _buildPdfReportTab(),
                  ),
                  SingleChildScrollView(
                    controller: _analyticsScrollController,
                    child: _buildAnalyticsTab(),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildPdfReportTab() {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.large),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildReportIntro(
                  'Vendor order report',
                  'Choose a vendor and date range to prepare a printable PDF report.',
                  Icons.description_outlined,
                  AppColors.accentPink,
                ),
                if (vendors.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xxLarge),
                      child: Column(
                        children: [
                          const StatusIndicator(
                            label: 'No vendors available',
                            type: StatusIndicatorType.warning,
                          ),
                          const SizedBox(height: AppSpacing.medium),
                          Text(
                            'A vendor report can be created once vendor records are available.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.large),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Vendor & delivery',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: AppSpacing.large),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final isWide = constraints.maxWidth >= 720;
                              final vendorField = DropdownButtonFormField<String>(
                            initialValue: selectedVendor,
                            decoration: const InputDecoration(
                              labelText: 'Vendor',
                              prefixIcon: Icon(Icons.storefront_outlined),
                            ),
                            isExpanded: true,
                            items: vendors.map((vendor) {
                              return DropdownMenuItem(
                                value: vendor,
                                child: Text(
                                  vendor,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }).toList(),
                            onChanged: isGenerating
                                ? null
                                : (value) {
                                    setState(() {
                                      selectedVendor = value;
                                      savedPdfPath = null;
                                      savedPdfLocation = null;
                                    });
                                  },
                              );
                              final deliveryStatusField =
                              DropdownButtonFormField<String>(
                                initialValue: selectedDeliveryStatus,
                                decoration: const InputDecoration(
                                  labelText: 'Delivery status',
                                  prefixIcon: Icon(
                                    Icons.local_shipping_outlined,
                                  ),
                                ),
                                isExpanded: true,
                                items: const [
                                  DropdownMenuItem(
                                    value: 'Both',
                                    child: Text('Both'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'Delivered',
                                    child: Text('Delivered'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'Undelivered',
                                    child: Text('Undelivered'),
                                  ),
                                ],
                                onChanged: isGenerating
                                    ? null
                                    : (value) {
                                        if (value == null) return;
                                        setState(() {
                                          selectedDeliveryStatus = value;
                                          savedPdfPath = null;
                                          savedPdfLocation = null;
                                        });
                                      },
                              );

                              if (isWide) {
                                return Row(
                                  children: [
                                    Expanded(child: vendorField),
                                    const SizedBox(width: AppSpacing.medium),
                                    Expanded(child: deliveryStatusField),
                                  ],
                                );
                              }
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  vendorField,
                                  const SizedBox(height: AppSpacing.medium),
                                  deliveryStatusField,
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: AppSpacing.large),
                          Text(
                            'Date range',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: AppSpacing.small),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final isWide = constraints.maxWidth >= 720;
                              final fromDateButton = OutlinedButton.icon(
                                onPressed: () => pickDate(true),
                                icon: const Icon(Icons.event_outlined),
                                label: Text(
                                  fromDate == null
                                      ? 'From date'
                                      : formatDate(fromDate!),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                              final toDateButton = OutlinedButton.icon(
                                onPressed: () => pickDate(false),
                                icon: const Icon(Icons.event_outlined),
                                label: Text(
                                  toDate == null
                                      ? 'To date'
                                      : formatDate(toDate!),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                              final dateControls = isWide
                                  ? Row(
                                      children: [
                                        Expanded(child: fromDateButton),
                                        const SizedBox(width: AppSpacing.medium),
                                        Expanded(child: toDateButton),
                                      ],
                                    )
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        fromDateButton,
                                        const SizedBox(height: AppSpacing.small),
                                        toDateButton,
                                      ],
                                    );

                              final generateButton = SizedBox(
                                height: 52,
                                child: ElevatedButton.icon(
                                  onPressed: isGenerating ? null : generatePdf,
                                  icon: isGenerating
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: AppColors.onPrimary,
                                          ),
                                        )
                                      : const Icon(Icons.picture_as_pdf_outlined),
                                  label: Text(
                                    isGenerating
                                        ? 'Generating report...'
                                        : 'Generate PDF report',
                                  ),
                                ),
                              );
                              final openButton = SizedBox(
                                height: 52,
                                child: OutlinedButton.icon(
                                  onPressed: savedPdfPath == null ? null : openPdf,
                                  icon: const Icon(Icons.open_in_new),
                                  label: const Text('Open saved PDF'),
                                ),
                              );

                              final actionControls = isWide
                                  ? Row(
                                      children: [
                                        Expanded(child: generateButton),
                                        const SizedBox(width: AppSpacing.medium),
                                        Expanded(child: openButton),
                                      ],
                                    )
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        generateButton,
                                        const SizedBox(height: AppSpacing.medium),
                                        openButton,
                                      ],
                                    );

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  dateControls,
                                  const SizedBox(height: AppSpacing.large),
                                  actionControls,
                                  if (isGenerating) ...[
                                    const SizedBox(height: AppSpacing.medium),
                                    const Center(
                                      child: Column(
                                        children: [
                                          CircularProgressIndicator(),
                                          SizedBox(height: AppSpacing.small),
                                          Text(
                                            'Preparing your report. This may take a moment.',
                                            style: TextStyle(fontSize: 12),
                                            textAlign: TextAlign.center,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                    ),
                  ),
                  if (savedPdfPath != null) ...[
                    const SizedBox(height: AppSpacing.medium),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.large),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const StatusIndicator(
                              label: 'PDF saved successfully',
                              type: StatusIndicatorType.success,
                            ),
                            const SizedBox(height: AppSpacing.medium),
                            Text(
                              'Saved location',
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            const SizedBox(height: AppSpacing.xSmall),
                            SelectableText(
                              savedPdfLocation ?? savedPdfPath!,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: AppSpacing.large),
                            SizedBox(
                              height: 52,
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: openPdf,
                                icon: const Icon(Icons.open_in_new),
                                label: const Text('Open PDF'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAnalyticsTab() {
    return _buildAnalyticsSection();
  }
}
