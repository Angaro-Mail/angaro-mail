import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show consolidateHttpClientResponseBytes;

import 'package:angaro_core/angaro_core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../l10n/tr.dart';
import '../services/errors.dart';
import 'contacts_screen.dart' show squarePng;
import 'format.dart' show SenderAvatar;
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

  String get _initials {
    final src = widget.account.displayName.trim().isNotEmpty ? widget.account.displayName : widget.account.email.split('@').first;
    final parts = src.split(RegExp(r'[\s._-]+')).where((x) => x.isNotEmpty).toList();
    return parts.take(2).map((x) => x.characters.first.toUpperCase()).join();
  }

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

  /// Logo der eigenen Domain (z. B. daniel@angaro.io → angaro.io) vollständig auf weißem Quadrat
  Future<void> _logo(String? domain) async {
    setState(() => _err = '');
    try {
      if (domain == null) throw StateError('none');
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      final Uint8List bytes;
      try {
        final res = await (await client.getUrl(Uri.parse('https://angaro.io/api/logo/$domain'))).close().timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) throw StateError('none');
        bytes = await consolidateHttpClientResponseBytes(res);
      } finally {
        client.close();
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final src = (await codec.getNextFrame()).image;
      const n = 192.0;
      final k = math.min(n * .72 / src.width, n * .72 / src.height);
      final w = src.width * k, h = src.height * k;
      final rec = ui.PictureRecorder();
      Canvas(rec)
        ..drawRect(const Rect.fromLTWH(0, 0, n, n), Paint()..color = Colors.white)
        ..drawImageRect(src, Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()), Rect.fromLTWH((n - w) / 2, (n - h) / 2, w, h),
            Paint()..filterQuality = FilterQuality.high);
      final out = await rec.endRecording().toImage(n.toInt(), n.toInt());
      final png = (await out.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      src.dispose();
      out.dispose();
      await _save('data:image/png;base64,${base64Encode(png)}', _shared);
    } catch (_) {
      // nichts gefunden → Initialen (kein eigenes Bild)
      if (_image != null) await _save(null, false);
      if (mounted) setState(() => _err = tr('Kein Logo gefunden – es werden die Initialen angezeigt.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    if (!_loaded) return const SizedBox.shrink();
    final domain = SenderAvatar.logoDomain(widget.account.email);
    final bytes = _image == null ? null : Contact.photoBytes(_image);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionLabel(tr('Profilbild')),
      Row(children: [
        ClipOval(
          child: Container(
            width: 56,
            height: 56,
            color: k.border,
            child: bytes != null
                ? Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true)
                // ohne Bild: Initialen (wie bei Mails ohne Profilbild)
                : Center(child: Text(_initials, style: TextStyle(color: k.text, fontWeight: FontWeight.w700, fontSize: 20))),
          ),
        ),
        const SizedBox(width: 12),
        // Laden: Logo der eigenen Domain (z. B. angaro.io), sonst Initialen · Wählen: eigene Datei.
        // Umbrechen statt über den Rand hinaus (schmale Handys)
        Expanded(
          child: Wrap(spacing: 4, runSpacing: 0, children: [
            TextButton(onPressed: _busy.isNotEmpty ? null : () => _logo(domain), child: Text(tr('Profilbild laden'))),
            TextButton(onPressed: _busy.isNotEmpty ? null : _pick, child: Text(tr('Profilbild wählen'))),
            if (_image != null)
              TextButton(onPressed: _busy.isNotEmpty ? null : () => _save(null, false), child: Text(tr('Entfernen'))),
          ]),
        ),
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
