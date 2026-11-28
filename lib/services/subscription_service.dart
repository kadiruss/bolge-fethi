import 'dart:async';

import 'package:in_app_purchase/in_app_purchase.dart';

/// Google Play Billing ile Pro abonelik.
///
/// Play Console'da aynı kimliklerle iki abonelik ürünü oluşturulmalı:
/// [monthlyId] ve [yearlyId].
class SubscriptionService {
  SubscriptionService({required this.verify, InAppPurchase? iap})
    : _iap = iap ?? InAppPurchase.instance;

  static const monthlyId = 'pro_monthly';
  static const yearlyId = 'pro_yearly';

  /// Satın alma jetonunu sunucuda doğrular; Pro aktifse true döner.
  final Future<bool> Function(String productId, String purchaseToken) verify;
  final InAppPurchase _iap;

  StreamSubscription<List<PurchaseDetails>>? _sub;
  final _proController = StreamController<bool>.broadcast();
  final _errorController = StreamController<String>.broadcast();

  List<ProductDetails> products = const [];
  bool storeAvailable = false;

  /// Doğrulanmış Pro durum değişiklikleri.
  Stream<bool> get proChanges => _proController.stream;
  Stream<String> get errors => _errorController.stream;

  Future<void> init() async {
    storeAvailable = await _iap.isAvailable();
    if (!storeAvailable) return;
    _sub = _iap.purchaseStream.listen(
      _onPurchases,
      onError: (Object e) => _errorController.add('Satın alma hatası: $e'),
    );
    final resp = await _iap.queryProductDetails({monthlyId, yearlyId});
    products = [...resp.productDetails]
      ..sort((a, b) => a.rawPrice.compareTo(b.rawPrice));
  }

  Future<void> buy(ProductDetails product) => _iap.buyNonConsumable(
    purchaseParam: PurchaseParam(productDetails: product),
  );

  /// Başka cihazda/yeniden kurulumda alınmış aboneliği geri yükler.
  Future<void> restore() => _iap.restorePurchases();

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    for (final p in purchases) {
      switch (p.status) {
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          try {
            final ok = await verify(
              p.productID,
              p.verificationData.serverVerificationData,
            );
            _proController.add(ok);
            if (!ok) _errorController.add('Abonelik doğrulanamadı.');
          } catch (e) {
            _errorController.add('Doğrulama başarısız: $e');
          }
        case PurchaseStatus.error:
          _errorController.add(p.error?.message ?? 'Satın alma başarısız.');
        case PurchaseStatus.pending:
        case PurchaseStatus.canceled:
          break;
      }
      if (p.pendingCompletePurchase) await _iap.completePurchase(p);
    }
  }

  void dispose() {
    _sub?.cancel();
    _proController.close();
    _errorController.close();
  }
}
