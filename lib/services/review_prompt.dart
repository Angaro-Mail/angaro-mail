// Bitte um eine Bewertung im App Store / Play Store – nur nach einem guten Moment und selten.
// Regeln: App seit mindestens 5 Tagen in Gebrauch, mindestens 5 erfolgreich gesendete Mails,
// höchstens alle 120 Tage, insgesamt höchstens 3-mal. Das System (Apple/Google) begrenzt zusätzlich.
// Nur iPhone/iPad und Android: Die Mac-App kommt nicht aus dem App Store, Windows hat keinen Dialog.
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter/foundation.dart';
import 'package:in_app_review/in_app_review.dart';

class ReviewPrompt {
  static const _minDays = 5;
  static const _minSent = 5;
  static const _gapDays = 120;
  static const _maxAsks = 3;

  static bool get _platformOk => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// Ab wann die App genutzt wird (einmalig gemerkt)
  static void markFirstUse(MailStore store, {DateTime? now}) {
    if (store.kvGet('review.first') == null) {
      store.kvSet('review.first', '${(now ?? DateTime.now()).millisecondsSinceEpoch}');
    }
  }

  /// Nach einer erfolgreich gesendeten Mail aufrufen.
  static Future<void> afterSent(MailStore store, {DateTime? now, Future<void> Function()? ask}) async {
    final t = now ?? DateTime.now();
    markFirstUse(store, now: t);
    final sent = (int.tryParse(store.kvGet('review.sent') ?? '') ?? 0) + 1;
    store.kvSet('review.sent', '$sent');
    if (!shouldAsk(store, now: t)) return;
    if (ask == null && !_platformOk) return;
    store.kvSet('review.lastAsked', '${t.millisecondsSinceEpoch}');
    store.kvSet('review.asks', '${(int.tryParse(store.kvGet('review.asks') ?? '') ?? 0) + 1}');
    try {
      if (ask != null) {
        await ask();
      } else {
        // Kurz warten, damit „Gesendet“ erst sichtbar ist
        await Future<void>.delayed(const Duration(seconds: 2));
        final r = InAppReview.instance;
        if (await r.isAvailable()) await r.requestReview();
      }
    } catch (_) {/* Bewertung ist nie wichtiger als die App */}
  }

  static bool shouldAsk(MailStore store, {required DateTime now}) {
    int n(String k) => int.tryParse(store.kvGet(k) ?? '') ?? 0;
    final first = n('review.first');
    if (first == 0 || now.millisecondsSinceEpoch - first < _minDays * 86400000) return false;
    if (n('review.sent') < _minSent) return false;
    if (n('review.asks') >= _maxAsks) return false;
    final last = n('review.lastAsked');
    if (last != 0 && now.millisecondsSinceEpoch - last < _gapDays * 86400000) return false;
    return true;
  }
}
