import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../utils/order_date_utils.dart';

class OrderHistoryService {
  OrderHistoryService._();

  static final OrderHistoryService instance = OrderHistoryService._();

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  Timestamp? _toFirestoreTimestamp(dynamic value) {
    return firestoreOrderDate(value);
  }

  Future<void> logAction({
    required String action,
    required String firebaseId,
    required Map<String, dynamic> order,
  }) async {
    try {
      await _firestore.collection("order_history").add({
        "action": action,
        "firebaseId": firebaseId,
        "timestamp": Timestamp.now(),

        "data": {
          "vendorName": order["vendorName"],
          "orderNumber": order["orderNumber"],
          "productName": order["productName"],
          "quantity": order["quantity"],
          "price": order["price"],
          "paidAmount": order["paidAmount"],
          "totalAmount": order["totalAmount"],
          "pendingAmount": order["pendingAmount"],
          "deliveryDate": _toFirestoreTimestamp(order["deliveryDate"]),
          "trialDate": _toFirestoreTimestamp(order["trialDate"]),
          "imagePath": order["imagePath"],
          "localImageServerId": order["localImageServerId"],
          "localImageServerExtension": order["localImageServerExtension"],
          "orderDate": _toFirestoreTimestamp(order["orderDate"]),
        },
      });
    } catch (e) {
      debugPrint("ORDER HISTORY ERROR : $e");
    }
  }
}
