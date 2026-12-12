/// Represents vendor revenue data
class VendorRevenueData {
  final String vendorName;
  final double totalRevenue;
  final double percentage;

  VendorRevenueData({
    required this.vendorName,
    required this.totalRevenue,
    required this.percentage,
  });
}

/// Represents vendor order count data
class VendorOrderData {
  final String vendorName;
  final int orderCount;
  final double percentage;

  VendorOrderData({
    required this.vendorName,
    required this.orderCount,
    required this.percentage,
  });
}

/// Represents complete analytics data
class VendorAnalyticsData {
  final List<VendorRevenueData> revenueData;
  final List<VendorOrderData> orderData;
  final double totalRevenue;
  final int totalOrders;
  final int totalVendors;
  final bool hasValidData;
  final String emptyStateMessage;

  VendorAnalyticsData({
    required this.revenueData,
    required this.orderData,
    required this.totalRevenue,
    required this.totalOrders,
    required this.totalVendors,
    required this.hasValidData,
    required this.emptyStateMessage,
  });
}

/// Helper class for calculating vendor analytics from orders
class VendorAnalyticsHelper {
  /// Safely convert dynamic value to double
  static double _safeToDouble(dynamic value) {
    if (value is num) {
      return value.toDouble();
    }
    if (value is String) {
      final cleaned = value.replaceAll(RegExp(r'[^\d.-]'), '');
      return double.tryParse(cleaned) ?? 0.0;
    }
    return 0.0;
  }

  /// Normalize vendor name (handle null, empty, and whitespace issues)
  static String _normalizeVendorName(dynamic vendorName) {
    final name = (vendorName ?? '')
        .toString()
        .trim()
        .replaceAll(RegExp(r'\s+'), ' '); // Normalize multiple spaces
    return name.isEmpty ? 'Unknown Vendor' : name;
  }

  /// Calculate vendor analytics from raw order data
  static VendorAnalyticsData calculateAnalytics(
    List<Map<String, dynamic>> allOrders,
  ) {
    if (allOrders.isEmpty) {
      return VendorAnalyticsData(
        revenueData: [],
        orderData: [],
        totalRevenue: 0.0,
        totalOrders: 0,
        totalVendors: 0,
        hasValidData: false,
        emptyStateMessage: 'No vendor data available',
      );
    }

    // Group orders by vendor and calculate totals
    final Map<String, double> vendorRevenue = {};
    final Map<String, int> vendorOrderCount = {};

    for (final order in allOrders) {
      final vendorName = _normalizeVendorName(order['vendorName']);
      final totalAmount = _safeToDouble(order['totalAmount']);

      // Accumulate revenue
      vendorRevenue.update(
        vendorName,
        (existing) => existing + totalAmount,
        ifAbsent: () => totalAmount,
      );

      // Accumulate order count
      vendorOrderCount.update(
        vendorName,
        (existing) => existing + 1,
        ifAbsent: () => 1,
      );
    }

    // Calculate total revenue
    final double totalRevenue =
        vendorRevenue.values.fold(0.0, (sum, value) => sum + value);

    // Build revenue data with percentages
    final List<VendorRevenueData> revenueData = [];
    if (totalRevenue > 0) {
      vendorRevenue.forEach((vendor, revenue) {
        final percentage = (revenue / totalRevenue) * 100;
        revenueData.add(
          VendorRevenueData(
            vendorName: vendor,
            totalRevenue: revenue,
            percentage: percentage,
          ),
        );
      });
      // Sort by revenue descending
      revenueData.sort((a, b) => b.totalRevenue.compareTo(a.totalRevenue));
    }

    // Build order data with percentages
    final List<VendorOrderData> orderData = [];
    final int totalOrders = allOrders.length;
    if (totalOrders > 0) {
      vendorOrderCount.forEach((vendor, count) {
        final percentage = (count / totalOrders) * 100;
        orderData.add(
          VendorOrderData(
            vendorName: vendor,
            orderCount: count,
            percentage: percentage,
          ),
        );
      });
      // Sort by order count descending
      orderData.sort((a, b) => b.orderCount.compareTo(a.orderCount));
    }

    // Determine if we have valid data
    final hasValidData = revenueData.isNotEmpty && totalRevenue > 0;
    final emptyStateMessage = hasValidData ? '' : 'No order value data available';

    return VendorAnalyticsData(
      revenueData: revenueData,
      orderData: orderData,
      totalRevenue: totalRevenue,
      totalOrders: totalOrders,
      totalVendors: vendorRevenue.length,
      hasValidData: hasValidData,
      emptyStateMessage: emptyStateMessage,
    );
  }

  /// Format currency for display
  static String formatCurrency(double value) {
    return '₹${value.toStringAsFixed(0)}';
  }

  /// Format percentage for display
  static String formatPercentage(double percentage) {
    return '${percentage.toStringAsFixed(1)}%';
  }
}
