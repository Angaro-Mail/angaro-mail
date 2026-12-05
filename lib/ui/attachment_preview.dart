import 'dart:io';
import 'dart:typed_data';

import 'package:angaro_core/angaro_core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../l10n/tr.dart';
import '../services/errors.dart';

/// Vorschau eines Anhangs, bevor man ihn speichert:
/// Bilder direkt in Angaro (zoombar), alles andere (PDF, Office, Text …) in der Vorschau des Systems
/// (iPhone/iPad: Quick Look, Android: passende App, Mac/Windows: Standardprogramm).
class AttachmentPreview {
  AttachmentPreview._();

  static const _images = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'heic', 'heif'};

  static bool isImage(MailAttachment a) {
    final ext = a.fileName.split('.').last.toLowerCase();
    return a.mimeType.toLowerCase().startsWith('image/') && a.mimeType.toLowerCase() != 'image/svg+xml' || _images.contains(ext);
  }

  static Future<Uint8List> _bytes(BuildContext context, MessageRef ref, MailAttachment a) async {
    final bytes = a.bytes ?? await AppScope.read(context).service.attachment(ref, a.fetchId);
    if (bytes == null) throw StateError(tr('Anhang leer'));
    return bytes;
  }

  static Future<void> open(BuildContext context, MessageRef ref, MailAttachment a) async {
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    try {
      final bytes = await _bytes(context, ref, a);
      if (isImage(a)) {
        await nav.push(MaterialPageRoute<void>(builder: (_) => _ImageViewer(attachment: a, bytes: bytes)));
        return;
      }
      await openExternally(a, bytes);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Speichern fehlgeschlagen: {e}', {'e': friendlyError(e)}))));
    }
  }

  /// In der Vorschau des Systems bzw. im Standardprogramm öffnen (Kopie im Cache, wird beim nächsten Mal ersetzt)
  static Future<void> openExternally(MailAttachment a, Uint8List bytes) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/angaro-preview');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final safe = a.fileName.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');
    final file = File('${dir.path}/${safe.isEmpty ? 'attachment' : safe}');
    await file.writeAsBytes(bytes, flush: true);
    if (Platform.isIOS || Platform.isAndroid) {
      final r = await OpenFilex.open(file.path, type: a.mimeType.isEmpty ? null : a.mimeType);
      if (r.type != ResultType.done) throw StateError(tr('Keine App zum Öffnen gefunden – speichere die Datei.'));
    } else if (!await launchUrl(Uri.file(file.path))) {
      throw StateError(tr('Keine App zum Öffnen gefunden – speichere die Datei.'));
    }
  }

  static Future<void> save(BuildContext context, MessageRef ref, MailAttachment a, {Uint8List? bytes}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final data = bytes ?? await _bytes(context, ref, a);
      final saved = await FilePicker.saveFile(dialogTitle: tr('Anhang speichern'), fileName: a.fileName, bytes: data, mimeType: a.mimeType);
      if (saved == null) return;
      messenger.showSnackBar(SnackBar(content: Text(tr('{fileName} gespeichert', {'fileName': a.fileName}))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Speichern fehlgeschlagen: {e}', {'e': friendlyError(e)}))));
    }
  }
}

class _ImageViewer extends StatelessWidget {
  const _ImageViewer({required this.attachment, required this.bytes});

  final MailAttachment attachment;
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    const ref = MessageRef('', '', 0); // nicht gebraucht: Bytes liegen schon vor
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(attachment.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(
            tooltip: tr('In anderer App öffnen'),
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: () => AttachmentPreview.openExternally(attachment, bytes).catchError((Object e) {
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
            }),
          ),
          IconButton(
            tooltip: tr('Herunterladen'),
            icon: const Icon(Icons.download_rounded),
            onPressed: () => AttachmentPreview.save(context, ref, attachment, bytes: bytes),
          ),
        ],
      ),
      body: InteractiveViewer(
        maxScale: 8,
        child: Center(
          child: Image.memory(bytes, fit: BoxFit.contain, errorBuilder: (context, error, stack) => Padding(
                padding: const EdgeInsets.all(24),
                child: Text(tr('Für diesen Dateityp gibt es keine Vorschau – lade die Datei herunter.'),
                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
              )),
        ),
      ),
    );
  }
}
