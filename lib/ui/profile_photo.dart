import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../l10n/tr.dart';
import '../services/errors.dart';
import 'contacts_screen.dart' show squarePng;
import 'kit.dart';
import 'style.dart';

/// Eigenes Profilbild je Mail-Konto – freiwillig für andere Angaro-Nutzer freigeben (Standard: aus).
/// Beim ersten Freigeben bestätigt Angaro die Adresse: Die Cloud schickt einen Code an die Adresse,
/// die App liest ihn selbst aus dem Posteingang und löscht die Mail danach.
class ProfilePhotoSection extends StatefulWidget {
  const ProfilePhotoSection({super.key, required this.account});

  final Account account;

  @override
  State<ProfilePhotoSection> createState() => _ProfilePhotoSectionState();
}

class _ProfilePhotoSectionState extends State<ProfilePhotoSection> {
  bool _loaded = false;
  bool _verified = false;
  String? _image;
  bool _shared = false;
  String _busy = '';
  String _err = '';

  String get _email => widget.account.email.toLowerCase();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final c = AppScope.read(context);
    if (!c.cloud.isSignedIn) return;
    try {
      final list = await c.cloud.ownAvatars();
      final mine = list.where((x) => x['email'] == _email).firstOrNull;
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _verified = mine != null;
        _image = mine?['image'] as String?;
        _shared = mine?['shared'] == true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  /// Code anfordern, im Posteingang suchen, bestätigen, Bestätigungsmail löschen
  Future<void> _verify() async {
    final c = AppScope.read(context);
    final a = widget.account;
    final since = DateTime.now().subtract(const Duration(minutes: 1));
    await c.cloud.claimAvatar(a.email);
    final inbox = c.store.folderByRole(a.id, FolderRole.inbox);
    if (inbox == null) throw StateError('no inbox');
    for (var i = 0; i < 24; i++) {
      await Future<void>.delayed(Duration(seconds: i < 4 ? 3 : 5));
      try {
        await c.service.syncFolder(a.id, inbox.path);
      } catch (_) {}
      final hit = c.store
          .search('Angaro-Bestätigung', accountId: a.id)
          .where((m) => m.date.isAfter(since) && RegExp(r'Angaro-Bestätigung \d{6}').hasMatch(m.subject))
          .toList()
        ..sort((x, y) => y.date.compareTo(x.date));
      if (hit.isEmpty) continue;
      final code = RegExp(r'(\d{6})').firstMatch(hit.first.subject)!.group(1)!;
      await c.cloud.confirmAvatar(a.email, code);
      try {
        await c.delete(hit.first.ref);
      } catch (_) {}
      return;
    }
    throw _CodeTimeout();
  }

  Future<void> _save(String? image, bool shared) async {
    final c = AppScope.read(context);
    setState(() => _err = '');
    try {
      if (!_verified) {
        // Ohne Freigabe nichts bestätigen und nichts hochladen – nur anzeigen
        if (!shared) {
          setState(() {
            _image = image;
            _shared = false;
          });
          return;
        }
        setState(() => _busy = tr('Adresse wird bestätigt …'));
        await _verify();
        _verified = true;
      }
      setState(() => _busy = tr('Wird gespeichert …'));
      final on = shared && image != null;
      await c.cloud.saveAvatar(_email, image, on);
      SharedAvatars.instance.reset();
      if (mounted) {
        setState(() {
          _image = image;
          _shared = on;
        });
      }
    } on _CodeTimeout {
      if (mounted) setState(() => _err = tr('Die Bestätigungsmail ist nicht angekommen. Bitte später noch einmal versuchen.'));
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  Future<void> _pick() async {
    try {
      // Fotomediathek am Handy, Dateiauswahl am Desktop; das Bild wird hier neu als PNG erzeugt
      final files = await FilePicker.pickFiles(dialogTitle: tr('Bild wählen'), type: FileType.image);
      if (files.isEmpty) return;
      final png = await squarePng(await files.first.readAsBytes(), 192);
      await _save('data:image/png;base64,${base64Encode(png)}', _shared);
    } catch (_) {
      if (mounted) setState(() => _err = tr('Das Bild konnte nicht geladen werden.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    if (!_loaded) return const SizedBox.shrink();
    final bytes = _image == null ? null : Contact.photoBytes(_image);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionLabel(tr('Profilbild')),
      Row(children: [
        ClipOval(
          child: Container(
            width: 56,
            height: 56,
            color: k.border,
            child: bytes != null ? Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true) : Icon(Icons.person_outline, color: k.sub),
          ),
        ),
        const SizedBox(width: 12),
        TextButton(onPressed: _busy.isNotEmpty ? null : _pick, child: Text(_image == null ? tr('Bild wählen') : tr('Bild ändern'))),
        if (_image != null)
          TextButton(onPressed: _busy.isNotEmpty ? null : () => _save(null, false), child: Text(tr('Entfernen'))),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 4),
        child: Text(tr('Erlaubt: JPG, PNG oder WebP – das Bild wird quadratisch zugeschnitten.'), style: TextStyle(color: k.sub, fontSize: 12.5)),
      ),
      ToggleRow(
        title: tr('Profilbild für andere freigeben'),
        subtitle: tr('Andere Angaro-Nutzer sehen dein Bild bei Mails von dieser Adresse – statt Initialen oder Logo. Standard: aus. Beim ersten Freigeben bestätigt Angaro die Adresse automatisch per Mail.'),
        value: _shared,
        onChanged: _busy.isNotEmpty || _image == null ? null : (v) => _save(_image, v),
      ),
      if (_busy.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(children: [
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 8),
            Expanded(child: Text(_busy, style: TextStyle(color: k.sub, fontSize: 13))),
          ]),
        ),
      if (_err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_err, style: const TextStyle(color: Color(0xFFB4412B), fontSize: 13))),
    ]);
  }
}

class _CodeTimeout implements Exception {}
