import 'package:material_ui/material_ui.dart';
import '../services/haptics.dart';
import '../services/errors.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../services/apple_reminders.dart';
import '../services/home_widgets.dart';
import '../services/microsoft.dart';
import '../services/todoist.dart';
import '../services/evernote.dart';
import '../services/notion.dart';
import '../services/dropbox.dart';
import '../services/google_drive.dart';
import '../services/box.dart';
import '../services/slack.dart';
import 'composer_screen.dart';
import 'pro_screen.dart';
import 'format.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';
import 'kit.dart';
import 'style.dart';

/// Gemeinsame Aktionen für Liste, Lesebereich und Suche.
class MailActions {
  MailActions._();

  /// Vor dem Löschen nachfragen, wenn eine der Mails mit einer Fahne markiert ist. `true` = löschen.
  static Future<bool> confirmDelete(BuildContext context, Iterable<MessageSummary> msgs) async {
    final store = AppScope.read(context).store;
    final flagged = msgs.where((m) => (store.message(m.ref) ?? m).isFlagged).length;
    if (flagged == 0) return true;
    final many = msgs.length > 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        icon: Icon(Icons.flag_rounded, color: AngaroColors.of(ctx).accent),
        title: Text(textAlign: TextAlign.center, many ? tr('Markierte Mails löschen?') : tr('Markierte Mail löschen?')),
        content: Text(many
            ? tr('{n} der ausgewählten Mails sind markiert. Trotzdem löschen?', {'n': flagged})
            : tr('Diese Mail ist markiert. Trotzdem löschen?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB4412B)),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Löschen')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Löschen mit Rückfrage bei markierten Mails
  static Future<void> delete(BuildContext context, MessageSummary m) async {
    if (!await confirmDelete(context, [m]) || !context.mounted) return;
    await AppScope.read(context).delete(m.ref);
  }

  /// Fragt nach dem Zeitpunkt und verschiebt. `true`, wenn verschoben wurde.
  static Future<bool> snooze(BuildContext context, MessageSummary m) async {
    final until = await pickSnoozeTime(context);
    if (until == null || !context.mounted) return false;
    AppScope.read(context).snooze(m.ref, until);
    Haptics.success();
    _toast(context, tr('Kommt {v} zurück', {'v': snoozeLabel(until)}), undo: () => AppScope.read(context).unsnooze(m.ref));
    return true;
  }

  static Future<DateTime?> pickSnoozeTime(BuildContext context, {String? title}) {
    final presets = SnoozePreset.presets(DateTime.now());
    return showModalBottomSheet<DateTime>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title ?? tr('Später erinnern'), style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 2.1,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final p in presets)
                  _SnoozeTile(
                    icon: _presetIcon(p.kind),
                    label: p.label,
                    detail: snoozeLabel(p.until, short: true),
                    onTap: () => Navigator.pop(ctx, p.until),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: btnIcon(context, const Icon(Icons.edit_calendar_outlined)),
                label: Text(tr('Datum und Uhrzeit wählen')),
                onPressed: () async {
                  final now = DateTime.now();
                  final date = await showDatePicker(
                    context: ctx,
                    firstDate: now,
                    lastDate: now.add(const Duration(days: 365)),
                    initialDate: now.add(const Duration(days: 1)),
                  );
                  if (date == null || !ctx.mounted) return;
                  final time = await showTimePicker(
                      context: ctx, initialTime: const TimeOfDay(hour: 8, minute: 0));
                  if (time == null || !ctx.mounted) return;
                  Navigator.pop(ctx, DateTime(date.year, date.month, date.day, time.hour, time.minute));
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }

  /// Fälligkeit für Erweiterungen (Erinnerungen, Things, To Do, Todoist) – wie im Webmailer:
  /// Heute Abend (bis 17 Uhr), Morgen früh, Nächste Woche, Andere Zeit; Abbrechen und Anlegen nebeneinander.
  static Future<DateTime?> pickDueTime(BuildContext context, {required String title}) {
    final now = DateTime.now();
    DateTime at(int days, int h) => DateTime(now.year, now.month, now.day + days, h);
    final options = <(String, DateTime)>[
      if (now.hour < 17) (tr('Heute Abend'), at(0, 18)),
      (tr('Morgen früh'), at(1, 9)),
      (tr('Nächste Woche'), at(((8 - now.weekday) % 7 == 0 ? 7 : (8 - now.weekday) % 7), 9)),
    ];
    var selected = options.firstWhere((o) => o.$1 == tr('Morgen früh')).$2;
    return showModalBottomSheet<DateTime>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final a = AngaroColors.of(ctx);
          Widget option(String label, DateTime d) {
            final on = selected == d;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: on ? a.accent.withValues(alpha: .09) : Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: on ? a.accent : a.border, width: on ? 2 : 1),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => setSheet(() => selected = d),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    child: Row(children: [
                      Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5))),
                      const SizedBox(width: 12),
                      Text(snoozeLabel(d, short: true), style: TextStyle(color: a.sub, fontSize: 14)),
                    ]),
                  ),
                ),
              ),
            );
          }

          final custom = !options.any((o) => o.$2 == selected);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(title, style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 14),
                for (final o in options) option(o.$1, o.$2),
                const SizedBox(height: 4),
                Text(tr('Andere Zeit'), style: TextStyle(color: a.sub, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    side: BorderSide(color: custom ? a.accent : a.border, width: custom ? 2 : 1),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  icon: btnIcon(context, const Icon(Icons.edit_calendar_outlined, size: 20)),
                  label: Text(custom ? snoozeLabel(selected) : tr('Datum und Uhrzeit wählen')),
                  onPressed: () async {
                    final date = await showDatePicker(
                      context: ctx,
                      firstDate: DateTime(now.year, now.month, now.day),
                      lastDate: now.add(const Duration(days: 730)),
                      initialDate: selected,
                    );
                    if (date == null || !ctx.mounted) return;
                    final time = await showTimePicker(context: ctx, initialTime: TimeOfDay.fromDateTime(selected));
                    if (time == null || !ctx.mounted) return;
                    setSheet(() => selected = DateTime(date.year, date.month, date.day, time.hour, time.minute));
                  },
                ),
                const SizedBox(height: 18),
                Row(children: [
                  Expanded(child: PillButton(label: tr('Abbrechen'), kind: PillKind.ghost, onPressed: () => Navigator.pop(ctx))),
                  const SizedBox(width: 10),
                  Expanded(child: PillButton(label: tr('Anlegen'), kind: PillKind.primary, onPressed: () => Navigator.pop(ctx, selected))),
                ]),
              ]),
            ),
          );
        },
      ),
    );
  }

  static IconData _presetIcon(SnoozeKind kind) => switch (kind) {
        SnoozeKind.tonight => Icons.nights_stay_outlined,
        SnoozeKind.later => Icons.schedule,
        SnoozeKind.tomorrow => Icons.wb_twilight_outlined,
        SnoozeKind.weekend => Icons.weekend_outlined,
        SnoozeKind.nextWeek => Icons.calendar_month_outlined,
      };

  /// Erweiterung „Erinnerungen“ (Pro, Apple): Mail als Apple-Erinnerung mit Datum und Link zurück zur Mail
  static bool canRemind(BuildContext context) =>
      AppleReminders.supported && AppScope.read(context).settingsDoc('integrations')['reminders'] != false;

  static Future<void> toReminder(BuildContext context, MessageSummary m) async {
    final c = AppScope.read(context);
    if (!c.isPro) {
      await ProScreen.open(context);
      return;
    }
    final due = await pickDueTime(context, title: tr('Als Erinnerung'));
    if (due == null || !context.mounted) return;
    final subject = m.subject.trim().isEmpty ? tr('(kein Betreff)') : m.subject.trim();
    final r = await AppleReminders.add(
      title: subject,
      notes: tr('Mail von {v}', {'v': m.from.label}),
      url: HomeWidgets.link('mail', {'a': m.accountId, 'f': m.folderPath, 'u': '${m.uid}'}),
      due: due,
    );
    if (!context.mounted) return;
    switch (r) {
      case ReminderResult.ok:
        Haptics.success();
        _toast(context, tr('In Erinnerungen für {v}', {'v': snoozeLabel(due)}));
      case ReminderResult.denied:
        _toast(context, tr('Kein Zugriff auf Erinnerungen – in den Systemeinstellungen bei Angaro erlauben'));
      case ReminderResult.noList:
        _toast(context, tr('Keine Liste in Erinnerungen gefunden'));
      case ReminderResult.error:
        _toast(context, tr('Erinnerung konnte nicht angelegt werden'));
    }
  }

  /// Erweiterung „Things“ (Pro, Apple): Mail als Aufgabe an Things 3 – über dessen URL-Schema, ohne Anmeldung
  static bool canThings(BuildContext context) =>
      AppleReminders.supported && AppScope.read(context).settingsDoc('integrations')['things'] == true;

  static Future<void> toThings(BuildContext context, MessageSummary m) async {
    final c = AppScope.read(context);
    if (!c.isPro) {
      await ProScreen.open(context);
      return;
    }
    final due = await pickDueTime(context, title: tr('An Things senden'));
    if (due == null || !context.mounted) return;
    String two(int v) => v.toString().padLeft(2, '0');
    final when = '${due.year}-${two(due.month)}-${two(due.day)}@${two(due.hour)}:${two(due.minute)}';
    final link = HomeWidgets.link('mail', {'a': m.accountId, 'f': m.folderPath, 'u': '${m.uid}'});
    // Things erwartet %20 statt + für Leerzeichen
    final q = {
      'title': m.subject.trim().isEmpty ? tr('(kein Betreff)') : m.subject.trim(),
      'notes': '${tr('Mail von {v}', {'v': m.from.label})}\n$link',
      'when': when,
    }.entries.map((e) => '${e.key}=${Uri.encodeComponent(e.value)}').join('&');
    final uri = Uri.parse('things:///add?$q');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!context.mounted) return;
    if (ok) {
      Haptics.success();
    } else {
      _toast(context, tr('Things ist auf diesem Gerät nicht installiert'));
    }
  }

  // ---------- Microsoft (Pro): OneDrive, OneNote, To Do ----------

  static bool canMicrosoft(BuildContext context) {
    final c = AppScope.read(context);
    return c.isPro && Microsoft.connected(c);
  }

  static String _mailLink(MessageSummary m) => HomeWidgets.link('mail', {'a': m.accountId, 'f': m.folderPath, 'u': '${m.uid}'});

  static Future<void> _ms(BuildContext context, Future<String> Function(MicrosoftGraph g) run) async {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(tr('Wird an Microsoft gesendet …')), duration: const Duration(seconds: 2)));
    try {
      final done = await run(Microsoft.of(c));
      Haptics.success();
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on GraphException catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
          content: Text(e.code == 'reconnect' || e.code == 'not_connected'
              ? tr('Microsoft-Verbindung abgelaufen – unter Einstellungen → Erweiterungen neu verbinden')
              : tr('Microsoft meldet einen Fehler: {v}', {'v': e.code}))));
    } catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(tr('Microsoft meldet einen Fehler: {v}', {'v': friendlyError(e)}))));
    }
  }

  /// Ganze Mail als .eml in OneDrive (Ordner „Angaro Mail“)
  static Future<void> toOneDrive(BuildContext context, MessageSummary m) {
    final service = AppScope.read(context).service;
    return _ms(context, (g) async {
      final bytes = await service.rawMessage(m.ref);
      await g.saveToOneDrive(emlName(m.subject), bytes);
      return tr('In OneDrive gespeichert (Ordner „Angaro Mail“)');
    });
  }

  /// Anhang in OneDrive
  static Future<void> attachmentToOneDrive(BuildContext context, MessageRef ref, MailAttachment a) {
    final service = AppScope.read(context).service;
    return _ms(context, (g) async {
      final bytes = a.bytes ?? await service.attachment(ref, a.fetchId);
      if (bytes == null) throw StateError(tr('Anhang leer'));
      await g.saveToOneDrive(a.fileName, bytes);
      return tr('{fileName} in OneDrive gespeichert', {'fileName': a.fileName});
    });
  }

  /// Mail als Seite in OneNote (Standard-Notizbuch)
  static Future<void> toOneNote(BuildContext context, MessageSummary m) {
    final service = AppScope.read(context).service;
    return _ms(context, (g) async {
      final content = await service.content(m.ref);
      final title = m.subject.trim().isEmpty ? tr('(kein Betreff)') : m.subject.trim();
      await g.createOneNotePage(
          title,
          MicrosoftGraph.noteHtml(
            from: m.from.label,
            date: dateTimeLong(m.date),
            link: _mailLink(m),
            linkLabel: tr('In Angaro öffnen'),
            html: content.html,
            text: content.plainText,
          ));
      return tr('In OneNote gespeichert');
    });
  }

  /// Mail als Aufgabe in Microsoft To Do – mit Fälligkeit und Erinnerung
  static Future<void> toTodo(BuildContext context, MessageSummary m) async {
    final due = await pickDueTime(context, title: tr('Als Aufgabe in To Do'));
    if (due == null || !context.mounted) return;
    return _ms(context, (g) async {
      await g.createTodoTask(
        title: m.subject.trim().isEmpty ? tr('(kein Betreff)') : m.subject.trim(),
        notes: tr('Mail von {v}', {'v': m.from.label}),
        due: due,
        link: _mailLink(m),
        linkTitle: tr('In Angaro öffnen'),
      );
      return tr('In To Do für {v}', {'v': snoozeLabel(due)});
    });
  }

  /// Erweiterung Todoist: Mail als Aufgabe (Eingang) mit Fälligkeit
  static bool canTodoist(BuildContext context) {
    final c = AppScope.read(context);
    return c.isPro && Todoist.connected(c);
  }

  static Future<void> toTodoist(BuildContext context, MessageSummary m) async {
    final c = AppScope.read(context);
    final due = await pickDueTime(context, title: tr('Als Aufgabe in Todoist'));
    if (due == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Todoist.of(c).createTask(
        content: m.subject.trim().isEmpty ? tr('(kein Betreff)') : m.subject.trim(),
        description: '${tr('Mail von {v}', {'v': m.from.label})}\n${_mailLink(m)}',
        due: due,
      );
      Haptics.success();
      messenger.showSnackBar(SnackBar(content: Text(tr('In Todoist für {v}', {'v': snoozeLabel(due)}))));
    } on TodoistException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(e.code == 'reconnect' || e.code == 'not_connected'
              ? tr('Todoist-Verbindung ungültig – unter Einstellungen → Erweiterungen neu verbinden')
              : tr('Todoist meldet einen Fehler: {v}', {'v': e.code}))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Todoist meldet einen Fehler: {v}', {'v': friendlyError(e)}))));
    }
  }

  static bool canEvernote(BuildContext context) {
    final c = AppScope.read(context);
    return c.isPro && Evernote.connected(c);
  }

  /// Mail als Notiz in Evernote – Notizbuch und Tags wählen (letzte Wahl vorausgewählt)
  static Future<void> toEvernote(BuildContext context, MessageSummary m) async {
    final c = AppScope.read(context);
    final ev = Evernote.of(c);
    final messenger = ScaffoldMessenger.of(context);
    void fail(Object e) => messenger.showSnackBar(SnackBar(
        content: Text(e is EvernoteException && (e.code == 'reconnect' || e.code == 'not_connected')
            ? tr('Evernote-Verbindung ungültig – unter Einstellungen → Erweiterungen neu verbinden')
            : tr('Evernote meldet einen Fehler: {v}', {'v': e is EvernoteException ? e.code : friendlyError(e)}))));
    final ({List<({String guid, String name, bool isDefault})> notebooks, List<String> tags}) data;
    try {
      data = await ev.notebooks();
    } catch (e) {
      fail(e);
      return;
    }
    if (!context.mounted) return;
    final pick = await pickNotebook(context, data.notebooks, data.tags, ev.lastNotebook, ev.lastTags);
    if (pick == null || !context.mounted) return;
    try {
      final content = await c.service.content(m.ref);
      final text = (content.plainText?.trim().isNotEmpty ?? false) ? content.plainText! : MimeUtils.htmlToText(content.html ?? '');
      await ev.createNote(
        title: m.subject.trim().isEmpty ? tr('(kein Betreff)') : m.subject.trim(),
        text: text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim(),
        from: m.from.label,
        date: dateTimeLong(m.date),
        link: _mailLink(m),
        notebookGuid: pick.notebook,
        tags: pick.tags,
      );
      Haptics.success();
      messenger.showSnackBar(SnackBar(content: Text(tr('Notiz in Evernote gespeichert'))));
    } catch (e) {
      fail(e);
    }
  }

  static Future<({String? notebook, List<String> tags})?> pickNotebook(BuildContext context,
      List<({String guid, String name, bool isDefault})> notebooks, List<String> known, String? lastNotebook, List<String> lastTags) {
    String? notebook = notebooks.any((n) => n.guid == lastNotebook)
        ? lastNotebook
        : (notebooks.where((n) => n.isDefault).firstOrNull ?? notebooks.firstOrNull)?.guid;
    final tags = [...lastTags];
    final field = TextEditingController();
    return showModalBottomSheet<({String? notebook, List<String> tags})>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final a = AngaroColors.of(ctx);
        void addTag(String t) {
          t = t.trim();
          if (t.isNotEmpty && !tags.contains(t)) tags.add(t);
          field.clear();
          setSheet(() {});
        }

        final q = field.text.trim().toLowerCase();
        final hints = q.isEmpty ? const <String>[] : known.where((t) => t.toLowerCase().startsWith(q) && !tags.contains(t)).take(5).toList();
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr('Als Notiz in Evernote'), style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 14),
              if (notebooks.isNotEmpty) ...[
                Text(tr('Notizbuch'), style: TextStyle(color: a.sub, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  initialValue: notebook,
                  isExpanded: true,
                  decoration: InputDecoration(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  items: [for (final n in notebooks) DropdownMenuItem(value: n.guid, child: Text(n.name, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setSheet(() => notebook = v),
                ),
                const SizedBox(height: 14),
              ],
              Text(tr('Tags'), style: TextStyle(color: a.sub, fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              if (tags.isNotEmpty) ...[
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final t in tags) InputChip(label: Text(t), onDeleted: () => setSheet(() => tags.remove(t))),
                ]),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: field,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  hintText: tr('Tag hinzufügen'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onChanged: (v) => v.endsWith(',') ? addTag(v.substring(0, v.length - 1)) : setSheet(() {}),
                onSubmitted: addTag,
              ),
              if (hints.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [for (final h in hints) ActionChip(label: Text(h), onPressed: () => addTag(h))]),
              ],
              const SizedBox(height: 18),
              Row(children: [
                Expanded(child: PillButton(label: tr('Abbrechen'), kind: PillKind.ghost, onPressed: () => Navigator.pop(ctx))),
                const SizedBox(width: 10),
                Expanded(
                    child: PillButton(
                        label: tr('Speichern'),
                        kind: PillKind.primary,
                        onPressed: () {
                          if (field.text.trim().isNotEmpty) addTag(field.text);
                          Navigator.pop(ctx, (notebook: notebook, tags: [...tags]));
                        })),
              ]),
            ]),
          ),
        );
      }),
    ).whenComplete(field.dispose);
  }

  static bool canDropbox(BuildContext context) {
    final c = AppScope.read(context);
    return c.isPro && Dropbox.connected(c);
  }

  static Future<void> _dropbox(BuildContext context, Future<String> Function(DropboxClient d) run) async {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(tr('Wird an Dropbox gesendet …')), duration: const Duration(seconds: 2)));
    try {
      final done = await run(Dropbox.of(c));
      Haptics.success();
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      final code = e is DropboxException ? e.code : friendlyError(e);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
          content: Text(code == 'reconnect' || code == 'not_connected'
              ? tr('Dropbox-Verbindung ungültig – unter Einstellungen → Erweiterungen neu verbinden')
              : tr('Dropbox meldet einen Fehler: {v}', {'v': code}))));
    }
  }

  /// Mail als .eml in Dropbox (Ordner „Apps/Angaro Mail“)
  static Future<void> toDropbox(BuildContext context, MessageSummary m) {
    final service = AppScope.read(context).service;
    return _dropbox(context, (d) async {
      await d.upload(emlName(m.subject), await service.rawMessage(m.ref));
      return tr('In Dropbox gespeichert (Ordner „Apps/Angaro Mail“)');
    });
  }

  /// Anhang in Dropbox
  static Future<void> attachmentToDropbox(BuildContext context, MessageRef ref, MailAttachment a) {
    final service = AppScope.read(context).service;
    return _dropbox(context, (d) async {
      final bytes = a.bytes ?? await service.attachment(ref, a.fetchId);
      if (bytes == null) throw StateError(tr('Anhang leer'));
      await d.upload(a.fileName, bytes);
      return tr('{fileName} in Dropbox gespeichert', {'fileName': a.fileName});
    });
  }

  static bool canDrive(BuildContext context) {
    final c = AppScope.read(context);
    return c.isPro && GoogleDrive.connected(c);
  }

  static Future<void> _drive(BuildContext context, Future<String> Function(GoogleDriveClient d) run) async {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(tr('Wird an Google Drive gesendet …')), duration: const Duration(seconds: 2)));
    try {
      final done = await run(GoogleDrive.of(c));
      Haptics.success();
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      final code = e is GoogleMeetException ? e.code : friendlyError(e);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
          content: Text(code == 'reconnect' || code == 'not_connected'
              ? tr('Google-Drive-Verbindung ungültig – unter Einstellungen → Erweiterungen neu verbinden')
              : code == 'quota'
                  ? tr('Dein Google-Speicher ist voll.')
                  : tr('Google Drive meldet einen Fehler: {v}', {'v': code}))));
    }
  }

  /// Mail als .eml in Google Drive (Ordner „Angaro Mail“)
  static Future<void> toDrive(BuildContext context, MessageSummary m) {
    final service = AppScope.read(context).service;
    return _drive(context, (d) async {
      await d.upload(emlName(m.subject), await service.rawMessage(m.ref), type: 'message/rfc822');
      return tr('In Google Drive gespeichert (Ordner „Angaro Mail“)');
    });
  }

  /// Anhang in Google Drive
  static Future<void> attachmentToDrive(BuildContext context, MessageRef ref, MailAttachment a) {
    final service = AppScope.read(context).service;
    return _drive(context, (d) async {
      final bytes = a.bytes ?? await service.attachment(ref, a.fetchId);
      if (bytes == null) throw StateError(tr('Anhang leer'));
      await d.upload(a.fileName, bytes, type: a.mimeType.isEmpty ? 'application/octet-stream' : a.mimeType);
      return tr('{fileName} in Google Drive gespeichert', {'fileName': a.fileName});
    });
  }

  static bool canBox(BuildContext context) {
    final c = AppScope.read(context);
    return c.isPro && BoxCloud.connected(c);
  }

  static Future<void> _box(BuildContext context, Future<String> Function(BoxClient b) run) async {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(tr('Wird an Box gesendet …')), duration: const Duration(seconds: 2)));
    try {
      final done = await run(BoxCloud.of(c));
      Haptics.success();
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      final code = e is BoxException ? e.code : friendlyError(e);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
          content: Text(code == 'reconnect' || code == 'not_connected'
              ? tr('Box-Verbindung ungültig – unter Einstellungen → Erweiterungen neu verbinden')
              : code == 'quota'
                  ? tr('Dein Box-Speicher ist voll.')
                  : code == 'too_large'
                      ? tr('Die Datei ist für dein Box-Konto zu groß.')
                      : tr('Box meldet einen Fehler: {v}', {'v': code}))));
    }
  }

  /// Mail als .eml in Box (Ordner „Angaro Mail“)
  static Future<void> toBox(BuildContext context, MessageSummary m) {
    final service = AppScope.read(context).service;
    return _box(context, (b) async {
      await b.upload(emlName(m.subject), await service.rawMessage(m.ref), type: 'message/rfc822');
      return tr('In Box gespeichert (Ordner „Angaro Mail“)');
    });
  }

  /// Anhang in Box
  static Future<void> attachmentToBox(BuildContext context, MessageRef ref, MailAttachment a) {
    final service = AppScope.read(context).service;
    return _box(context, (b) async {
      final bytes = a.bytes ?? await service.attachment(ref, a.fetchId);
      if (bytes == null) throw StateError(tr('Anhang leer'));
      await b.upload(a.fileName, bytes, type: a.mimeType.isEmpty ? 'application/octet-stream' : a.mimeType);
      return tr('{fileName} in Box gespeichert', {'fileName': a.fileName});
    });
  }

  static bool canSlack(BuildContext context) {
    final c = AppScope.read(context);
    return c.isPro && Slack.connected(c);
  }

  /// Mail in einen Slack-Kanal teilen: Kanal wählen (der zuletzt gewählte ist vorausgewählt), optional eine Notiz
  static Future<void> toSlack(BuildContext context, MessageSummary m) async {
    final c = AppScope.read(context);
    final sl = Slack.of(c);
    final messenger = ScaffoldMessenger.of(context);
    void fail(Object e) {
      final code = e is SlackException ? e.code : friendlyError(e);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
          content: Text(code == 'reconnect' || code == 'not_connected'
              ? tr('Slack-Verbindung ungültig – unter Einstellungen → Erweiterungen neu verbinden')
              : code == 'channel_not_found' || code == 'not_in_channel'
                  ? tr('Du bist nicht (mehr) Mitglied dieses Kanals.')
                  : tr('Slack meldet einen Fehler: {v}', {'v': code}))));
    }

    final List<({String id, String name, bool private})> channels;
    try {
      channels = await sl.channels();
    } catch (e) {
      fail(e);
      return;
    }
    if (!context.mounted) return;
    if (channels.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Du bist in keinem Slack-Kanal Mitglied.'))));
      return;
    }
    final pick = await pickSlackChannel(context, channels, sl.lastChannel);
    if (pick == null || !context.mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(tr('Wird an Slack gesendet …')), duration: const Duration(seconds: 2)));
    try {
      final content = await c.service.content(m.ref);
      final text = (content.plainText?.trim().isNotEmpty ?? false) ? content.plainText! : MimeUtils.htmlToText(content.html ?? '');
      final url = await sl.share(
        channel: pick.channel,
        note: pick.note,
        subject: m.subject.trim().isEmpty ? tr('(kein Betreff)') : m.subject.trim(),
        text: text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim(),
        from: m.from.label == m.from.email ? m.from.email : '${m.from.label} <${m.from.email}>',
        fromLabel: tr('Von'),
        date: dateTimeLong(m.date),
      );
      Haptics.success();
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text(tr('In Slack geteilt')),
        action: url == null ? null : SnackBarAction(label: tr('Öffnen'), onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)),
      ));
    } catch (e) {
      fail(e);
    }
  }

  static Future<({String channel, String note})?> pickSlackChannel(BuildContext context, List<({String id, String name, bool private})> channels, String? last) {
    var selected = channels.any((ch) => ch.id == last) ? last! : channels.first.id;
    final note = TextEditingController();
    return showModalBottomSheet<({String channel, String note})>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final a = AngaroColors.of(ctx);
        Widget option(({String id, String name, bool private}) ch) {
          final on = selected == ch.id;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: on ? a.accent.withValues(alpha: .09) : Colors.transparent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: on ? a.accent : a.border, width: on ? 2 : 1)),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setSheet(() => selected = ch.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Row(children: [
                    Icon(ch.private ? Icons.lock_outline_rounded : Icons.tag_rounded, size: 19, color: a.sub),
                    const SizedBox(width: 10),
                    Expanded(child: Text(ch.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5))),
                  ]),
                ),
              ),
            ),
          );
        }

        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr('In Slack teilen'), style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 14),
              Text(tr('Kanal'), style: TextStyle(color: a.sub, fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .4),
                child: SingleChildScrollView(child: Column(children: [for (final ch in channels) option(ch)])),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: note,
                minLines: 2,
                maxLines: 4,
                maxLength: 2000,
                decoration: InputDecoration(labelText: tr('Notiz (optional)'), hintText: tr('z. B. Kannst du das übernehmen?')),
              ),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(child: PillButton(label: tr('Abbrechen'), kind: PillKind.ghost, onPressed: () => Navigator.pop(ctx))),
                const SizedBox(width: 10),
                Expanded(child: PillButton(label: tr('Teilen'), kind: PillKind.primary, onPressed: () => Navigator.pop(ctx, (channel: selected, note: note.text)))),
              ]),
            ]),
          ),
        );
      }),
    );
  }

  static bool canNotion(BuildContext context) {
    final c = AppScope.read(context);
    return c.isPro && Notion.connected(c);
  }

  /// Mail als Seite in einer Notion-Datenbank (die zuletzt gewählte ist vorausgewählt)
  static Future<void> toNotion(BuildContext context, MessageSummary m) async {
    final c = AppScope.read(context);
    final n = Notion.of(c);
    final messenger = ScaffoldMessenger.of(context);
    void fail(Object e) {
      final code = e is NotionException ? e.code : friendlyError(e);
      messenger.showSnackBar(SnackBar(
          content: Text(code == 'reconnect' || code == 'not_connected'
              ? tr('Notion-Verbindung ungültig – unter Einstellungen → Erweiterungen neu verbinden')
              : code == 'not_found'
                  ? tr('Die Datenbank ist nicht mehr mit Angaro geteilt. Gib sie in Notion unter „Verbindungen“ frei.')
                  : tr('Notion meldet einen Fehler: {v}', {'v': code}))));
    }

    final List<({String id, String name, String? icon})> dbs;
    try {
      dbs = await n.databases();
    } catch (e) {
      fail(e);
      return;
    }
    if (!context.mounted) return;
    if (dbs.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Keine Datenbank freigegeben. Verbinde Notion neu und wähle mindestens eine Datenbank aus.'))));
      return;
    }
    final id = await pickDatabase(context, dbs, n.lastDatabase);
    if (id == null || !context.mounted) return;
    try {
      final content = await c.service.content(m.ref);
      final text = (content.plainText?.trim().isNotEmpty ?? false) ? content.plainText! : MimeUtils.htmlToText(content.html ?? '');
      final url = await n.createPage(
        dataSourceId: id,
        title: m.subject.trim().isEmpty ? tr('(kein Betreff)') : m.subject.trim(),
        text: text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim(),
        from: m.from.label == m.from.email ? m.from.email : '${m.from.label} <${m.from.email}>',
        fromAddress: m.from.email,
        date: dateTimeLong(m.date),
        dateTime: m.date,
        link: _mailLink(m),
        linkLabel: tr('In Angaro öffnen'),
      );
      Haptics.success();
      messenger.showSnackBar(SnackBar(
        content: Text(tr('Seite in Notion angelegt')),
        action: url == null ? null : SnackBarAction(label: tr('Öffnen'), onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)),
      ));
    } catch (e) {
      fail(e);
    }
  }

  static Future<String?> pickDatabase(BuildContext context, List<({String id, String name, String? icon})> dbs, String? last) {
    var selected = dbs.any((d) => d.id == last) ? last! : dbs.first.id;
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final a = AngaroColors.of(ctx);
        Widget option(({String id, String name, String? icon}) d) {
          final on = selected == d.id;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: on ? a.accent.withValues(alpha: .09) : Colors.transparent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: on ? a.accent : a.border, width: on ? 2 : 1)),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setSheet(() => selected = d.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  child: Row(children: [
                    SizedBox(width: 26, child: d.icon != null ? Text(d.icon!, style: const TextStyle(fontSize: 18)) : Icon(Icons.table_chart_outlined, size: 20, color: a.sub)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5))),
                  ]),
                ),
              ),
            ),
          );
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr('Als Seite in Notion'), style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 14),
              Text(tr('Datenbank'), style: TextStyle(color: a.sub, fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .5),
                child: SingleChildScrollView(child: Column(children: [for (final d in dbs) option(d)])),
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: PillButton(label: tr('Abbrechen'), kind: PillKind.ghost, onPressed: () => Navigator.pop(ctx))),
                const SizedBox(width: 10),
                Expanded(child: PillButton(label: tr('Speichern'), kind: PillKind.primary, onPressed: () => Navigator.pop(ctx, selected))),
              ]),
            ]),
          ),
        );
      }),
    );
  }

  static String emlName(String subject) {
    var base = subject.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (base.length > 80) base = base.substring(0, 80).trim();
    return '${base.isEmpty ? 'mail' : base}.eml';
  }

  /// „Erledigt“ = ins Archiv. Im Archiv selbst gibt es das nicht.
  static bool canDone(BuildContext context, MessageSummary m) =>
      AppScope.read(context).store.folderRole(m.accountId, m.folderPath) != FolderRole.archive;

  static Future<void> done(BuildContext context, MessageSummary m) async {
    if (!canDone(context, m)) return;
    final c = AppScope.read(context);
    Haptics.success();
    _toast(context, tr('Erledigt'));
    await c.done(m.ref);
  }

  /// Abmelden inkl. Rückfrage und ggf. Browser.
  static Future<void> unsubscribe(BuildContext context, MessageSummary m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        icon: const Icon(Icons.unsubscribe_outlined),
        title: Text(textAlign: TextAlign.center, tr('Von {label} abmelden?', {'label': m.from.label})),
        content: Text(tr('Angaro schickt die Abmeldung direkt an den Absender. Bereits erhaltene Nachrichten bleiben erhalten.')),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Abmelden'))),
        ])],
      ),
    );
    if (ok != true || !context.mounted) return;
    final result = await AppScope.read(context).unsubscribe(m);
    if (!context.mounted || result == null) return;
    switch (result.outcome) {
      case UnsubscribeOutcome.done:
        _toast(context, tr('Abgemeldet von {label}', {'label': m.from.label}));
      case UnsubscribeOutcome.openInBrowser:
        await launchUrl(result.url!, mode: LaunchMode.externalApplication);
      case UnsubscribeOutcome.unavailable:
        _toast(context, tr('Dieser Absender bietet keine Abmeldung an'));
    }
  }

  /// Auf eigene, unbeantwortete Nachricht nachfassen.
  static Future<void> followUp(BuildContext context, MessageSummary m) async {
    final c = AppScope.read(context);
    try {
      final content = await c.service.content(m.ref);
      if (!context.mounted) return;
      await ComposerScreen.open(context, mode: ComposeMode.reply, original: content);
    } catch (e) {
      c.errors.value = tr('Nachricht konnte nicht geladen werden: {e}', {'e': friendlyError(e)});
    }
  }

  /// Alle Aktionen zu einer Nachricht (lange drücken / Rechtsklick).
  static Future<void> showMenu(BuildContext context, MessageSummary m) async {
    final c = AppScope.read(context);
    final inInbox = c.store.folder(m.accountId, m.folderPath)?.role == FolderRole.inbox;
    final unsub = m.unsubscribe;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        void run(VoidCallback f) {
          Navigator.pop(ctx);
          f();
        }

        return SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(m.subject, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: Theme.of(ctx).textTheme.titleMedium),
              ),
              if (canDone(context, m))
                ListTile(
                  leading: const Icon(Icons.check_circle_outline),
                  title: Text(tr('Erledigt')),
                  onTap: () => run(() => done(context, m)),
                ),
              ListTile(
                leading: const Icon(Icons.schedule),
                title: Text(tr('Später')),
                onTap: () => run(() => snooze(context, m)),
              ),
              ListTile(
                leading: Icon(m.isSeen ? Icons.mark_email_unread_outlined : Icons.mark_email_read_outlined),
                title: Text(m.isSeen ? tr('Als ungelesen markieren') : tr('Als gelesen markieren')),
                onTap: () => run(() => c.toggleSeen(m)),
              ),
              ListTile(
                leading: Icon(m.isFlagged ? Icons.flag : Icons.flag_outlined),
                title: Text(m.isFlagged ? tr('Markierung entfernen') : tr('Markieren')),
                onTap: () => run(() => c.toggleFlag(m)),
              ),
              if (c.canPin(m))
                ListTile(
                  leading: Icon(c.isPinned(m) ? Icons.push_pin : Icons.push_pin_outlined),
                  title: Text(c.isPinned(m) ? tr('Loslösen') : tr('Anpinnen')),
                  onTap: () => run(() => c.togglePin(m)),
                ),
              if (unsub != null && !c.store.isUnsubscribed(m.from.email))
                ListTile(
                  leading: const Icon(Icons.unsubscribe_outlined),
                  title: Text(tr('Newsletter abbestellen')),
                  onTap: () => run(() => unsubscribe(context, m)),
                ),
              if (inInbox) ...[
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: Text(tr('Mails von {email} immer unter …', {'email': m.from.email}),
                      style: Theme.of(ctx).textTheme.labelMedium),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: SegmentedButton<MailCategory>(
                    segments: [
                      for (final cat in MailCategory.values)
                        ButtonSegment(value: cat, label: Text(cat.label), icon: Icon(categoryIcon(cat))),
                    ],
                    selected: {m.category},
                    onSelectionChanged: (s) => run(() {
                      c.setSenderCategory(m, s.first);
                      _toast(context, '${m.from.label} → ${s.first.label}');
                    }),
                  ),
                ),
              ],
              const Divider(),
              ListTile(
                leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
                title: Text(tr('Löschen'), style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                onTap: () => run(() => MailActions.delete(context, m)),
              ),
            ]),
          ),
        );
      },
    );
  }

  static void _toast(BuildContext context, String text, {VoidCallback? undo}) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        action: undo == null ? null : SnackBarAction(label: tr('Rückgängig'), onPressed: undo),
      ));
  }
}

class _SnoozeTile extends StatelessWidget {
  const _SnoozeTile({required this.icon, required this.label, required this.detail, required this.onTap});

  final IconData icon;
  final String label;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            Icon(icon, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(detail, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
