import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:purchases_flutter/purchases_flutter.dart';

import '../config.dart';
import 'local_store.dart';

/// A plan shown on the Premium screen.
class PremiumPlan {
  const PremiumPlan({required this.id, required this.title, required this.price, this.note = '', this.package});

  final String id;
  final String title;
  final String price;
  final String note;

  /// The RevenueCat package, or null in demo mode.
  final Package? package;
}

enum PurchaseOutcome { success, cancelled, failed }

/// Premium status and purchases.
///
/// With RevenueCat keys it uses real Play Store / App Store subscriptions.
/// Without keys it runs in demo mode: "buying" just flips a local switch,
/// so the whole app can be tried before any store account exists.
class PremiumService extends ChangeNotifier {
  PremiumService(this._store);

  final LocalStore _store;

  bool _isPremium = false;
  bool get isPremium => _isPremium;

  bool get isDemo => AppConfig.revenueCatKey.isEmpty;

  List<PremiumPlan> _plans = const [];
  List<PremiumPlan> get plans => _plans;

  String? lastError;

  static const demoPlans = [
    PremiumPlan(id: 'monthly', title: 'मासिक', price: '₹99 / महीना'),
    PremiumPlan(id: 'yearly', title: 'सालाना', price: '₹499 / साल', note: '58% बचत'),
  ];

  Future<void> init() async {
    if (!AppConfig.premiumEnabled) return; // ads-only launch
    if (isDemo) {
      _isPremium = _store.demoPremium;
      _plans = demoPlans;
      notifyListeners();
      return;
    }
    try {
      await Purchases.configure(PurchasesConfiguration(AppConfig.revenueCatKey));
      Purchases.addCustomerInfoUpdateListener(_apply);
      _apply(await Purchases.getCustomerInfo());
      await _loadOfferings();
    } catch (e) {
      lastError = '$e';
      _plans = demoPlans;
      notifyListeners();
    }
  }

  Future<void> _loadOfferings() async {
    final offerings = await Purchases.getOfferings();
    final current = offerings.current;
    if (current == null) return;
    final list = <PremiumPlan>[];
    if (current.monthly != null) {
      list.add(
        PremiumPlan(
          id: 'monthly',
          title: 'मासिक',
          price: '${current.monthly!.storeProduct.priceString} / महीना',
          package: current.monthly,
        ),
      );
    }
    if (current.annual != null) {
      list.add(
        PremiumPlan(
          id: 'yearly',
          title: 'सालाना',
          price: '${current.annual!.storeProduct.priceString} / साल',
          note: 'सबसे बढ़िया',
          package: current.annual,
        ),
      );
    }
    _plans = list.isEmpty ? demoPlans : list;
    notifyListeners();
  }

  void _apply(CustomerInfo info) {
    _isPremium = info.entitlements.active.containsKey(AppConfig.premiumEntitlement);
    notifyListeners();
  }

  Future<PurchaseOutcome> buy(PremiumPlan plan) async {
    if (isDemo || plan.package == null) {
      await _store.setDemoPremium(true);
      _isPremium = true;
      notifyListeners();
      return PurchaseOutcome.success;
    }
    try {
      final result = await Purchases.purchase(PurchaseParams.package(plan.package!));
      _apply(result.customerInfo);
      return _isPremium ? PurchaseOutcome.success : PurchaseOutcome.failed;
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);
      if (code == PurchasesErrorCode.purchaseCancelledError) return PurchaseOutcome.cancelled;
      lastError = e.message;
      return PurchaseOutcome.failed;
    }
  }

  Future<void> restore() async {
    if (isDemo) return;
    try {
      _apply(await Purchases.restorePurchases());
    } catch (e) {
      lastError = '$e';
    }
  }

  /// Demo mode only: switch Premium off again for testing.
  Future<void> resetDemo() async {
    if (!isDemo) return;
    await _store.setDemoPremium(false);
    _isPremium = false;
    notifyListeners();
  }
}
