import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:purchases_flutter/purchases_flutter.dart';

import '../config.dart';
import '../state/user_prefs.dart';

enum PlanPeriod { yearly, monthly }

/// A plan shown on the Premium screen.
class PremiumPlan {
  const PremiumPlan({
    required this.period,
    this.price,
    this.monthlyEquivalent,
    this.savePercent,
    this.trialDays = 0,
    this.package,
  });

  final PlanPeriod period;

  /// Store price string ("₹999.00"), or null when the store has not answered
  /// (show the localized placeholder `S.pricePlaceholder`).
  final String? price;

  /// Yearly plans: price per month, e.g. "₹83.25" (may be null).
  final String? monthlyEquivalent;

  /// Yearly vs 12x monthly, e.g. 58 (null if unknown).
  final int? savePercent;

  /// Free trial length from the store (7 by design). 0 = no trial.
  final int trialDays;

  /// The RevenueCat package; null in demo mode or when the store is unreachable.
  final Package? package;

  bool get isYearly => period == PlanPeriod.yearly;
}

enum PurchaseOutcome {
  success,
  cancelled,
  failed,
  unavailable,

  /// Waiting for someone else (Ask to Buy, bank approval): Premium starts by
  /// itself once approved (the customer-info listener).
  pending,
}

/// Result of Restore purchases.
enum RestoreOutcome {
  /// Premium is active.
  restored,

  /// The store answered: nothing to restore.
  none,

  /// The store could not be reached (offline, StoreKit error): try again.
  error,
}

/// Premium status and purchases (RevenueCat).
///
/// * With a RevenueCat key: real Play Store / App Store subscriptions.
/// * Without a key in debug/profile builds: demo mode, "buying" flips a local switch.
/// * Without a key in RELEASE builds: Premium is unavailable and never granted.
class PremiumService extends ChangeNotifier {
  PremiumService(this._prefs);

  final UserPrefs _prefs;

  bool _isPremium = false;
  bool _busy = false;
  List<PremiumPlan> _plans = _placeholderPlans;
  String? lastError;
  bool _configured = false;

  static const _placeholderPlans = [
    PremiumPlan(period: PlanPeriod.yearly, trialDays: 7),
    PremiumPlan(period: PlanPeriod.monthly, trialDays: 7),
  ];

  bool get isPremium => _isPremium;

  /// A purchase or restore is running.
  bool get busy => _busy;

  /// Tests only: forces [available] (and [isDemo]) on or off, e.g. `false`
  /// to see a release build without this platform's RevenueCat key (Android
  /// v1). Debug builds are otherwise always "available" (demo mode).
  /// Set it before the app is built; reset it to null in tearDown.
  @visibleForTesting
  static bool? debugAvailableOverride;

  /// Whether Premium can be offered at all in this build.
  bool get available =>
      debugAvailableOverride ??
      (AppConfig.premiumEnabled && (AppConfig.revenueCatKey.isNotEmpty || AppConfig.premiumDemoMode || kIsWeb));

  /// Local demo switch instead of the store (never in release builds).
  /// The web build (design QA only) has no store plugin, so it is always demo.
  bool get isDemo =>
      debugAvailableOverride ?? (AppConfig.premiumEnabled && (AppConfig.premiumDemoMode || kIsWeb));

  /// Yearly first, then monthly. Prices may be null (placeholders).
  List<PremiumPlan> get plans => _plans;

  PremiumPlan? plan(PlanPeriod p) {
    for (final x in _plans) {
      if (x.period == p) return x;
    }
    return null;
  }

  /// RevenueCat app user id = Supabase user id (set by [identify]), so the
  /// `revenuecat-webhook` function can write `entitlements` for that user.
  String? _appUserId;
  String? _loggedInAs;

  /// Links purchases to the Supabase user (anonymous or signed in). Safe to
  /// call before [init]: the id is used when RevenueCat is configured.
  ///
  /// [syncStore]: the viewer just switched from a guest id to an existing
  /// account. `Purchases.logIn` does not move a subscription bought under the
  /// old custom id, so the store receipt is synced to the new id as well
  /// (silent, unlike Restore purchases; RevenueCat then transfers it and
  /// sends a TRANSFER webhook).
  Future<void> identify(String? userId, {bool syncStore = false}) async {
    if (userId == null || userId.isEmpty || userId == _appUserId) return;
    _appUserId = userId;
    if (!_configured || _loggedInAs == userId) return;
    try {
      final r = await Purchases.logIn(userId);
      _loggedInAs = userId;
      _apply(r.customerInfo);
      if (syncStore && !_isPremium) _apply((await Purchases.syncPurchasesForResult()).customerInfo);
    } catch (e) {
      debugPrint('RevenueCat logIn/sync failed: ${e.runtimeType}');
    }
  }

  Future<void> init() async {
    if (!available) return;
    if (isDemo) {
      _isPremium = _prefs.demoPremium;
      notifyListeners();
      return;
    }
    try {
      final config = PurchasesConfiguration(AppConfig.revenueCatKey);
      final uid = _appUserId;
      if (uid != null) config.appUserID = uid;
      await Purchases.configure(config);
      _configured = true;
      _loggedInAs = uid;
      Purchases.addCustomerInfoUpdateListener(_apply);
      _apply(await Purchases.getCustomerInfo());
      // identify() may have been called while configure() was running.
      final later = _appUserId;
      if (later != null && later != _loggedInAs) {
        _appUserId = null;
        await identify(later);
      }
      await refreshOfferings();
    } catch (e) {
      lastError = '$e';
      debugPrint('Premium init failed: $e');
      notifyListeners();
    }
  }

  Future<void> refreshOfferings() async {
    if (!_configured) return;
    try {
      final current = (await Purchases.getOfferings()).current;
      if (current == null) return;
      final annual = current.annual;
      final monthly = current.monthly;
      int? save;
      if (annual != null && monthly != null && monthly.storeProduct.price > 0) {
        final full = monthly.storeProduct.price * 12;
        save = (((full - annual.storeProduct.price) / full) * 100).round();
        if (save <= 0) save = null;
      }
      // Trial days THIS viewer would get (0 = charged at once). The free
      // trial is only promised when the store says the account is eligible.
      final eligibility = await _iosTrialEligibility([?annual, ?monthly]);
      int days(PeriodUnit unit, int n) => switch (unit) {
        PeriodUnit.day => n,
        PeriodUnit.week => n * 7,
        PeriodUnit.month => n * 30,
        _ => 0,
      };
      int trial(Package p) {
        final product = p.storeProduct;
        if (_isIos) {
          // The App Store lists the intro offer whether or not this Apple ID
          // already used it: require an explicit "eligible".
          if (eligibility[product.identifier] != IntroEligibilityStatus.introEligibilityStatusEligible) return 0;
          final intro = product.introductoryPrice;
          if (intro == null || intro.price > 0) return 0;
          return days(intro.periodUnit, intro.periodNumberOfUnits);
        }
        // Google Play: the default option only includes a free phase when
        // the account is eligible for it.
        final period = product.defaultOption?.freePhase?.billingPeriod;
        if (period == null) return 0;
        return days(period.unit, period.value);
      }

      _plans = [
        if (annual != null)
          PremiumPlan(
            period: PlanPeriod.yearly,
            price: annual.storeProduct.priceString,
            monthlyEquivalent: annual.storeProduct.pricePerMonthString,
            savePercent: save,
            trialDays: trial(annual),
            package: annual,
          ),
        if (monthly != null)
          PremiumPlan(
            period: PlanPeriod.monthly,
            price: monthly.storeProduct.priceString,
            trialDays: trial(monthly),
            package: monthly,
          ),
      ];
      if (_plans.isEmpty) _plans = _placeholderPlans;
      notifyListeners();
    } catch (e) {
      lastError = '$e';
    }
  }

  static bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<Map<String, IntroEligibilityStatus>> _iosTrialEligibility(List<Package> packages) async {
    if (!_isIos || packages.isEmpty) return const {};
    try {
      final r = await Purchases.checkTrialOrIntroductoryPriceEligibility([
        for (final p in packages) p.storeProduct.identifier,
      ]);
      return r.map((k, v) => MapEntry(k, v.status));
    } catch (e) {
      debugPrint('Trial eligibility check failed: $e');
      return const {};
    }
  }

  void _apply(CustomerInfo info) {
    _isPremium = info.entitlements.active.containsKey(AppConfig.premiumEntitlement);
    notifyListeners();
  }

  Future<PurchaseOutcome> buy(PremiumPlan plan) async {
    if (!available) return PurchaseOutcome.unavailable;
    if (isDemo) {
      await _prefs.setDemoPremium(true);
      _isPremium = true;
      notifyListeners();
      return PurchaseOutcome.success;
    }
    final pkg = plan.package;
    // Never grant Premium without a real store package.
    if (pkg == null) return PurchaseOutcome.unavailable;
    _busy = true;
    notifyListeners();
    try {
      final result = await Purchases.purchase(PurchaseParams.package(pkg));
      _apply(result.customerInfo);
      // Paid but no entitlement yet: the store is still deciding, not a failure.
      return _isPremium ? PurchaseOutcome.success : PurchaseOutcome.pending;
    } on PlatformException catch (e) {
      return outcomeForError(PurchasesErrorHelper.getErrorCode(e), e.message);
    } catch (e) {
      lastError = '$e';
      return PurchaseOutcome.failed;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// A store error code → what the paywall says.
  @visibleForTesting
  PurchaseOutcome outcomeForError(PurchasesErrorCode code, [String? message]) {
    if (code == PurchasesErrorCode.purchaseCancelledError) return PurchaseOutcome.cancelled;
    // Ask to Buy / bank approval (SCA): the purchase may still go through.
    if (code == PurchasesErrorCode.paymentPendingError) return PurchaseOutcome.pending;
    lastError = message;
    return PurchaseOutcome.failed;
  }

  /// Restore purchases. [RestoreOutcome.error] when the store could not be
  /// asked (offline, StoreKit error): never reported as "nothing to restore".
  Future<RestoreOutcome> restore() async {
    if (isDemo) return _isPremium ? RestoreOutcome.restored : RestoreOutcome.none;
    if (!_configured) return RestoreOutcome.error;
    _busy = true;
    notifyListeners();
    try {
      _apply(await Purchases.restorePurchases());
    } catch (e) {
      lastError = '$e';
      return RestoreOutcome.error;
    } finally {
      _busy = false;
      notifyListeners();
    }
    return _isPremium ? RestoreOutcome.restored : RestoreOutcome.none;
  }

  /// Where this viewer manages or cancels the subscription: the store's own
  /// page from RevenueCat (right for the store it was bought in), else the
  /// App Store / Google Play subscriptions page. Null in demo mode and when
  /// Premium is not offered here.
  Future<Uri?> manageSubscriptionUri() async {
    if (!available || isDemo) return null;
    String? url;
    if (_configured) {
      try {
        url = (await Purchases.getCustomerInfo()).managementURL;
      } catch (e) {
        debugPrint('managementURL failed: ${e.runtimeType}');
      }
    }
    final u = url == null ? null : Uri.tryParse(url);
    if (u != null && u.scheme == 'https') return u;
    return storeSubscriptionsUri(ios: _isIos);
  }

  /// The store's own subscriptions page.
  static Uri storeSubscriptionsUri({required bool ios}) => ios
      ? Uri.parse('https://apps.apple.com/account/subscriptions')
      : Uri.parse('https://play.google.com/store/account/subscriptions?package=${AppConfig.androidPackage}');

  /// Demo mode only: switch Premium off again for testing.
  Future<void> resetDemo() async {
    if (!isDemo) return;
    await _prefs.setDemoPremium(false);
    _isPremium = false;
    notifyListeners();
  }
}
