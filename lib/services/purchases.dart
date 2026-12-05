import 'dart:io';

import 'package:flutter/services.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/tr.dart';

/// Ein Abo-Angebot für Angaro Pro.
class ProPlan {
  const ProPlan(this.id, this.label, this.price, {this.package, this.trialDays = 0});

  /// `pro_monthly`, `pro_yearly` oder `pro_lifetime` (einmal zahlen, für immer).
  final String id;
  final String label;
  final String? price;
  final Package? package;

  /// Kostenlose Testtage für dieses Konto (0 = keine).
  final int trialDays;

  bool get yearly => id == 'pro_yearly';
  bool get lifetime => id == 'pro_lifetime';
}

enum PurchaseOutcome { purchased, cancelled, openedBrowser, failed }

/// Kaufen von Angaro Pro – je nach Plattform:
///  * iPhone/iPad, Mac (Mac App Store) und Android: In-App-Kauf über RevenueCat (Apple/Google),
///    gleicher Preis wie auf angaro.io (6,99 €/Monat, 69,99 €/Jahr)
///  * Windows und Mac-Download von angaro.io (ANGARO_DIRECT): Stripe-Checkout im Browser
/// Freigeschaltet wird immer über das Angaro-Konto → gilt auf allen Geräten.
class PurchaseService {
  PurchaseService(this.cloud);

  final CloudService cloud;

  static const _appleKey = String.fromEnvironment('REVENUECAT_APPLE_KEY');
  static const _googleKey = String.fromEnvironment('REVENUECAT_GOOGLE_KEY');

  /// Mac-App als Download von angaro.io (nicht aus dem Mac App Store): verkauft Pro über Stripe wie Windows.
  static const direct = bool.fromEnvironment('ANGARO_DIRECT');
  static bool get _macStore => Platform.isMacOS && !direct;

  bool _configured = false;
  String? _loggedInAs;

  /// Ob In-App-Käufe genutzt werden (sonst Stripe).
  static bool get usesStore =>
      ((Platform.isIOS || _macStore) && _appleKey.isNotEmpty) || (Platform.isAndroid && _googleKey.isNotEmpty);

  static bool get isMobile => Platform.isIOS || Platform.isAndroid;

  /// Apps aus den Stores (iPhone/iPad und Android, Mac aus dem Mac App Store) ohne In-App-Kauf:
  /// Pro wird nur auf angaro.io verkauft (Stripe). Die App zeigt dann keinen Preis, keinen Kauf-Link
  /// und keine Kaufaufforderung (Store-Regeln) – Pro wird über das Angaro-Konto freigeschaltet.
  /// Nur die Download-Apps von angaro.io (Windows, Mac-Download) verkaufen Pro selbst über Stripe.
  static bool get noSales => (isMobile || _macStore) && !usesStore;

  /// Beschriftung für Pro-Schaltflächen: ohne Verkauf neutral („Angaro Pro“), sonst „Angaro Pro holen“
  static String get proLabelKey => noSales ? 'Angaro Pro' : 'Angaro Pro holen';

  Future<void> _ensure() async {
    if (!usesStore) return;
    final userId = cloud.userId;
    if (!_configured) {
      final config = PurchasesConfiguration(Platform.isAndroid ? _googleKey : _appleKey)..appUserID = userId;
      await Purchases.configure(config);
      _configured = true;
      _loggedInAs = userId;
    } else if (userId != null && userId != _loggedInAs) {
      await Purchases.logIn(userId);
      _loggedInAs = userId;
    }
  }

  Future<List<ProPlan>> plans() async {
    if (usesStore) {
      await _ensure();
      final offering = (await Purchases.getOfferings()).current;
      final packages = offering?.availablePackages ?? const <Package>[];
      // Gratis-Test nur zeigen, wenn Apple/Google ihn diesem Konto noch gewährt
      var eligible = <String, IntroEligibility>{};
      try {
        eligible = await Purchases.checkTrialOrIntroductoryPriceEligibility(
            [for (final p in packages) p.storeProduct.identifier]);
      } catch (_) {}
      int trial(Package p) {
        final intro = p.storeProduct.introductoryPrice;
        if (intro == null || intro.price != 0) return 0;
        if (eligible[p.storeProduct.identifier]?.status == IntroEligibilityStatus.introEligibilityStatusIneligible) return 0;
        final n = intro.periodNumberOfUnits;
        return switch (intro.periodUnit) {
          PeriodUnit.day => n,
          PeriodUnit.week => n * 7,
          PeriodUnit.month => n * 30,
          PeriodUnit.year => n * 365,
          _ => 0,
        };
      }
      return [
        for (final p in packages)
          if (p.packageType == PackageType.monthly || p.packageType == PackageType.annual || p.packageType == PackageType.lifetime)
            ProPlan(
              p.packageType == PackageType.lifetime ? 'pro_lifetime' : p.packageType == PackageType.annual ? 'pro_yearly' : 'pro_monthly',
              p.packageType == PackageType.lifetime ? tr('Lifetime') : p.packageType == PackageType.annual ? tr('Jährlich') : tr('Monatlich'),
              p.storeProduct.priceString,
              package: p,
              trialDays: trial(p),
            ),
      ];
    }
    final cat = await cloud.catalog();
    final pro = cat['pro'] as Map<String, Object?>? ?? const {};
    final trial = (cat['trialDays'] as num?)?.toInt() ?? 0;
    return [
      ProPlan('pro_monthly', tr('Monatlich'), pro['monthly'] as String?, trialDays: trial),
      ProPlan('pro_yearly', tr('Jährlich'), pro['yearly'] as String?, trialDays: trial),
      if (pro['lifetime'] is String) ProPlan('pro_lifetime', tr('Lifetime'), pro['lifetime'] as String?),
    ];
  }

  Future<PurchaseOutcome> buy(ProPlan plan) async {
    if (plan.package != null) {
      await _ensure();
      try {
        await Purchases.purchase(PurchaseParams.package(plan.package!));
        await cloud.refreshPurchases();
        return PurchaseOutcome.purchased;
      } on PlatformException catch (e) {
        return PurchasesErrorHelper.getErrorCode(e) == PurchasesErrorCode.purchaseCancelledError
            ? PurchaseOutcome.cancelled
            : PurchaseOutcome.failed;
      }
    }
    final url = await cloud.checkoutUrl(plan.id);
    await launchUrl(url, mode: LaunchMode.externalApplication);
    return PurchaseOutcome.openedBrowser;
  }

  /// "Käufe wiederherstellen" (App-Store-Pflicht) bzw. Stand neu laden.
  Future<void> restore() async {
    if (usesStore) {
      await _ensure();
      await Purchases.restorePurchases();
    }
    await cloud.refreshPurchases();
  }

  /// Abo verwalten/kündigen.
  Future<void> manage() async {
    if (Platform.isIOS || _macStore) {
      await launchUrl(Uri.parse('https://apps.apple.com/account/subscriptions'), mode: LaunchMode.externalApplication);
    } else if (Platform.isAndroid) {
      await launchUrl(Uri.parse('https://play.google.com/store/account/subscriptions'),
          mode: LaunchMode.externalApplication);
    } else {
      await launchUrl(await cloud.billingPortalUrl(), mode: LaunchMode.externalApplication);
    }
  }

  Future<void> logout() async {
    if (_configured && usesStore) {
      try {
        await Purchases.logOut();
      } catch (_) {}
      _loggedInAs = null;
    }
  }
}
