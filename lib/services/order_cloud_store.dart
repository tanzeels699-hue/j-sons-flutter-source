import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/order_date_utils.dart';

abstract interface class OrderCloudStore {
  Future<void> writeOrder(Map<String, dynamic> order);

  Future<void> writeCreateHistory(Map<String, dynamic> order);

  Future<void> writeLocalImageMetadata(Map<String, dynamic> order);
}

class FirebaseOrderCloudStore implements OrderCloudStore {
  FirebaseOrderCloudStore([FirebaseFirestore? firestore])
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

Map<String, dynamic> _firestoreOrder(Map<String, dynamic> order) {
  final firebaseId = order['firebaseId'].toString();

  return {
    'firebaseId': firebaseId,
    'vendorName': order['vendorName'],
    'orderNumber': order['orderNumber'],
    'productName': order['productName'],
    'quantity': order['quantity'],
    'price': order['price'],
    'paidAmount': order['paidAmount'],
    'totalAmount': order['totalAmount'],
    'pendingAmount': order['pendingAmount'],
    'orderDate': firestoreOrderDate(order['orderDate']),
    'deliveryDate': firestoreOrderDate(order['deliveryDate']),
    'trialDate': firestoreOrderDate(order['trialDate']),
    'imagePath': order['imagePath'] ?? '',
    'localImageServerId': order['localImageServerId'],
    'localImageServerExtension': order['localImageServerExtension'],
  };
}

  @override
  Future<void> writeOrder(Map<String, dynamic> order) async {
    final firebaseId = order['firebaseId'].toString();
    await _firestore
        .collection('orders')
        .doc(firebaseId)
        .set(_firestoreOrder(order), SetOptions(merge: true));
  }

  @override
  Future<void> writeCreateHistory(Map<String, dynamic> order) async {
    final firebaseId = order['firebaseId'].toString();
    await _firestore
        .collection('order_history')
        .doc('create_$firebaseId')
        .set({
          'action': 'CREATE',
          'firebaseId': firebaseId,
          'timestamp': Timestamp.now(),
          'data': _firestoreOrder(order),
        }, SetOptions(merge: true));
  }

  @override
  Future<void> writeLocalImageMetadata(Map<String, dynamic> order) async {
    final firebaseId = order['firebaseId'].toString();
    final imageId = order['localImageServerId'];
    final extension = order['localImageServerExtension'];
    if (imageId is! String || extension is! String) {
      throw StateError('Local image server metadata is incomplete.');
    }

    final batch = _firestore.batch();
    batch.set(
      _firestore.collection('orders').doc(firebaseId),
      {
        'localImageServerId': imageId,
        'localImageServerExtension': extension,
      },
      SetOptions(merge: true),
    );
    batch.update(
      _firestore.collection('order_history').doc('create_$firebaseId'),
      {
        'data.localImageServerId': imageId,
        'data.localImageServerExtension': extension,
      },
    );
    await batch.commit();
  }
}
