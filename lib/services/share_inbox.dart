import 'dart:async';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// Etwas aus dem Teilen-Menü einer anderen App („Mit Angaro Mail teilen“)
class SharedToAngaro {
  const SharedToAngaro({this.attachments = const [], this.text, this.subject});

  final List<OutgoingAttachment> attachments;

  /// Geteilter Text oder Link (kommt in den Mailtext)
  final String? text;

  /// Vorschlag für den Betreff (Dateiname bei einer einzelnen Datei)
  final String? subject;

  bool get isEmpty => attachments.isEmpty && (text == null || text!.trim().isEmpty);
}

/// Empfang über das Teilen-Menü – iPhone/iPad (Share Extension „AngaroShare“) und Android.
/// Mac: „Öffnen mit › Angaro Mail“ und Dateien aufs Dock-Symbol ziehen (Kanal „angaro/share“).
/// Windows: „Senden an › Angaro Mail“ (Dateien kommen als Startparameter, auch an die laufende App).
/// Außerdem überall auf dem Desktop: Dateien ins Verfassen-Fenster ziehen.
class ShareInbox {
  ShareInbox._();

  static bool get _mobile => !kIsWeb && (Platform.isIOS || Platform.isAndroid);
  static bool get _desktop => !kIsWeb && (Platform.isMacOS || Platform.isWindows);
  static bool get supported => _mobile || _desktop;

  static const _channel = MethodChannel('angaro/share');
  static final _desktopFiles = StreamController<SharedToAngaro>.broadcast();
  static List<String> _initialArgs = const [];
  static bool _listening = false;

  /// Windows: Startparameter merken (vor runApp aus main)
  static void setInitialArgs(List<String> args) => _initialArgs = args;

  /// Windows: zweiter Start mit Dateien (aus „Senden an“) – an die laufende App weiterreichen
  static void onSecondStart(List<String> args) => unawaited(_fromPaths(_paths(args)).then((r) {
        if (!r.isEmpty) _desktopFiles.add(r);
      }));

  static List<String> _paths(List<String> args) => [
        for (final a in args)
          if (!a.startsWith('-') && File(a).existsSync()) a,
      ];

  static Future<SharedToAngaro> _fromPaths(List<String> paths) => convert([for (final p in paths) SharedMediaFile(path: p, type: SharedMediaType.file)]);

  /// Mac: Dateien, die AppDelegate geöffnet hat (Inhalt kommt als Bytes – der Mac erlaubt den Zugriff nur dort)
  static SharedToAngaro _fromMac(Object? raw) {
    final atts = <OutgoingAttachment>[];
    var total = 0;
    for (final f in (raw as List?) ?? const []) {
      final m = (f as Map).cast<String, Object?>();
      final bytes = m['bytes'];
      if (bytes is! Uint8List || total + bytes.length > maxBytes) continue;
      total += bytes.length;
      atts.add(OutgoingAttachment(fileName: m['name'] as String? ?? 'Datei', bytes: bytes));
    }
    return SharedToAngaro(attachments: atts, subject: atts.length == 1 ? atts.first.fileName : null);
  }

  static void _listenMac() {
    if (_listening || kIsWeb || !Platform.isMacOS) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'files') {
        final r = _fromMac(call.arguments);
        if (!r.isEmpty) _desktopFiles.add(r);
      }
      return null;
    });
  }

  /// Höchstens 25 MB je Mail (wie beim Anhängen)
  static const maxBytes = 25 * 1024 * 1024;

  /// Geteilt, als die App noch nicht lief
  static Future<SharedToAngaro?> initial() async {
    if (!supported) return null;
    if (_desktop) {
      try {
        if (Platform.isWindows) {
          final r = await _fromPaths(_paths(_initialArgs));
          _initialArgs = const [];
          return r.isEmpty ? null : r;
        }
        _listenMac();
        final r = _fromMac(await _channel.invokeMethod<Object?>('initialFiles'));
        return r.isEmpty ? null : r;
      } catch (_) {
        return null;
      }
    }
    try {
      final files = await ReceiveSharingIntent.instance.getInitialMedia();
      final r = await convert(files);
      unawaited(ReceiveSharingIntent.instance.reset());
      return r.isEmpty ? null : r;
    } catch (_) {
      return null;
    }
  }

  /// Geteilt, während die App läuft
  static Stream<SharedToAngaro> get stream {
    if (_desktop) {
      _listenMac();
      return _desktopFiles.stream;
    }
    return !supported ? const Stream.empty() : ReceiveSharingIntent.instance.getMediaStream().asyncMap(convert).where((r) => !r.isEmpty);
  }

  /// Dateien einlesen (Text/Links in den Mailtext); zu große Dateien werden ausgelassen
  static Future<SharedToAngaro> convert(List<SharedMediaFile> files) async {
    final atts = <OutgoingAttachment>[];
    final texts = <String>[];
    var total = 0;
    for (final f in files) {
      if (f.type == SharedMediaType.text || f.type == SharedMediaType.url) {
        texts.add(f.path);
        continue;
      }
      final file = File(f.path.startsWith('file://') ? Uri.parse(f.path).toFilePath() : f.path);
      if (!file.existsSync()) continue;
      final size = file.lengthSync();
      if (total + size > maxBytes) continue;
      total += size;
      atts.add(OutgoingAttachment(fileName: file.uri.pathSegments.last, bytes: await file.readAsBytes(), mimeType: f.mimeType));
      if (f.message != null && f.message!.trim().isNotEmpty) texts.add(f.message!.trim());
    }
    return SharedToAngaro(
      attachments: atts,
      text: texts.isEmpty ? null : texts.toSet().join('\n'),
      subject: atts.length == 1 && texts.isEmpty ? atts.first.fileName : null,
    );
  }
}
