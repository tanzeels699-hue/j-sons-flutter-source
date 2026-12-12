import '../utils/order_date_utils.dart';

class OrderModel {
  int? id;

  String firebaseId;

  String vendorName;

  String orderNumber;

  String productName;

  double quantity;

  double price;

  double paidAmount;

  double totalAmount;

  double pendingAmount;

  String deliveryDate;

  String trialDate;

  String imagePath;

  String? localImageServerId;

  String? localImageServerExtension;

  int? orderDate;

  // ---------- New Fields ----------

  int createdAt;

  int updatedAt;

  bool deleted;

  int? deletedAt;

  String syncStatus;

  String backupStatus;

  String deviceId;

  OrderModel({
    this.id,
    this.firebaseId = "",
    required this.vendorName,
    required this.orderNumber,
    required this.productName,
    required this.quantity,
    required this.price,
    required this.paidAmount,
    required this.totalAmount,
    required this.pendingAmount,
    required this.deliveryDate,
    required this.trialDate,
    required this.imagePath,
    this.localImageServerId,
    this.localImageServerExtension,
    required this.orderDate,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
    this.deletedAt,
    this.syncStatus = "pending",
    this.backupStatus = "pending",
    this.deviceId = "",
  });

  factory OrderModel.fromMap(Map<String, dynamic> map) {
    return OrderModel(
      id: map["id"],
      firebaseId: map["firebaseId"] ?? "",
      vendorName: map["vendorName"] ?? "",
      orderNumber: map["orderNumber"] ?? "",
      productName: map["productName"] ?? "",
      quantity: (map["quantity"] ?? 0).toDouble(),
      price: (map["price"] ?? 0).toDouble(),
      paidAmount: (map["paidAmount"] ?? 0).toDouble(),
      totalAmount: (map["totalAmount"] ?? 0).toDouble(),
      pendingAmount: (map["pendingAmount"] ?? 0).toDouble(),
      deliveryDate: map["deliveryDate"] ?? "",
      trialDate: map["trialDate"] ?? "",
      imagePath: map["imagePath"] ?? "",
      localImageServerId: map["localImageServerId"],
      localImageServerExtension: map["localImageServerExtension"],
      orderDate: parseOrderDate(map["orderDate"])?.millisecondsSinceEpoch,
      createdAt: map["createdAt"] ?? 0,
      updatedAt: map["updatedAt"] ?? 0,
      deleted: (map["deleted"] ?? 0) == 1,
      deletedAt: map["deletedAt"],
      syncStatus: map["syncStatus"] ?? "pending",
      backupStatus: map["backupStatus"] ?? "pending",
      deviceId: map["deviceId"] ?? "",
    );
  }

  Map<String, dynamic> toMap() {
    return {
      "id": id,
      "firebaseId": firebaseId,
      "vendorName": vendorName,
      "orderNumber": orderNumber,
      "productName": productName,
      "quantity": quantity,
      "price": price,
      "paidAmount": paidAmount,
      "totalAmount": totalAmount,
      "pendingAmount": pendingAmount,
      "deliveryDate": deliveryDate,
      "trialDate": trialDate,
      "imagePath": imagePath,
      "localImageServerId": localImageServerId,
      "localImageServerExtension": localImageServerExtension,
      "orderDate": orderDate,
      "createdAt": createdAt,
      "updatedAt": updatedAt,
      "deleted": deleted ? 1 : 0,
      "deletedAt": deletedAt,
      "syncStatus": syncStatus,
      "backupStatus": backupStatus,
      "deviceId": deviceId,
    };
  }

  OrderModel copyWith({
    int? id,
    String? firebaseId,
    String? vendorName,
    String? orderNumber,
    String? productName,
    double? quantity,
    double? price,
    double? paidAmount,
    double? totalAmount,
    double? pendingAmount,
    String? deliveryDate,
    String? trialDate,
    String? imagePath,
    String? localImageServerId,
    String? localImageServerExtension,
    int? orderDate,
    int? createdAt,
    int? updatedAt,
    bool? deleted,
    int? deletedAt,
    String? syncStatus,
    String? backupStatus,
    String? deviceId,
  }) {
    return OrderModel(
      id: id ?? this.id,
      firebaseId: firebaseId ?? this.firebaseId,
      vendorName: vendorName ?? this.vendorName,
      orderNumber: orderNumber ?? this.orderNumber,
      productName: productName ?? this.productName,
      quantity: quantity ?? this.quantity,
      price: price ?? this.price,
      paidAmount: paidAmount ?? this.paidAmount,
      totalAmount: totalAmount ?? this.totalAmount,
      pendingAmount: pendingAmount ?? this.pendingAmount,
      deliveryDate: deliveryDate ?? this.deliveryDate,
      trialDate: trialDate ?? this.trialDate,
      imagePath: imagePath ?? this.imagePath,
      localImageServerId: localImageServerId ?? this.localImageServerId,
      localImageServerExtension:
          localImageServerExtension ?? this.localImageServerExtension,
      orderDate: orderDate ?? this.orderDate,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deleted: deleted ?? this.deleted,
      deletedAt: deletedAt ?? this.deletedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      backupStatus: backupStatus ?? this.backupStatus,
      deviceId: deviceId ?? this.deviceId,
    );
  }

  @override
  String toString() {
    return '''
OrderModel(
 id: $id,
 firebaseId: $firebaseId,
 vendor: $vendorName,
 order: $orderNumber,
 product: $productName,
 quantity: $quantity,
 price: $price,
 paid: $paidAmount,
 total: $totalAmount,
 pending: $pendingAmount,
 deliveryDate: $deliveryDate,
 trialDate: $trialDate,
 orderDate: $orderDate,
 syncStatus: $syncStatus,
 deleted: $deleted
)
''';
  }
}
