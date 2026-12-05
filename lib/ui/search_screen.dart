import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import 'ask_inbox.dart';
import 'message_list.dart';
import 'kit.dart';
import '../services/haptics.dart';
import 'message_view.dart';
import '../l10n/tr.dart';

/// Offline-Suche über alle Konten (Betreff, Absender, Empfänger, Inhalt).
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.query = ''});

  /// Vorbelegter Suchbegriff (z. B. aus dem Suchfeld der Liste)
  final String query;

  static Future<void> open(BuildContext context, {String query = ''}) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => SearchScreen(query: query)));

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<MessageSummary> _results = const [];

  @override
  void initState() {
    super.initState();
    if (widget.query.isNotEmpty) {
      _query.text = widget.query;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _results = AppScope.read(context).store.search(widget.query));
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      setState(() => _results = AppScope.read(context).store.search(value));
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: TextField(
          controller: _query,
          autofocus: true,
          onChanged: _onChanged,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: tr('In allen Nachrichten suchen'),
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
        ),
        actions: [
          // Suche merken (Seitenleiste „Gespeicherte Suchen“, wie im Webmailer)
          if (_query.text.trim().isNotEmpty)
            IconButton(
              tooltip: c.isSearchSaved(_query.text) ? tr('Gespeicherte Suche entfernen') : tr('Suche merken'),
              icon: Icon(c.isSearchSaved(_query.text) ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: Theme.of(context).colorScheme.primary),
              onPressed: () {
                Haptics.tap();
                if (c.isSearchSaved(_query.text)) {
                  c.removeSearch(_query.text);
                } else {
                  c.saveSearch(_query.text);
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Suche gemerkt'))));
                }
              },
            ),
          // PEYK: Frag PEYK
          IconButton(
            tooltip: tr('Frag PEYK'),
            icon: Icon(Icons.auto_awesome_rounded, color: Theme.of(context).colorScheme.primary),
            onPressed: () => AskInboxSheet.open(context),
          ),
        ],
      ),
      body: _results.isEmpty
          ? Center(
              child: Text(_query.text.isEmpty ? tr('Suchbegriff eingeben') : tr('Keine Treffer'),
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: _results.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final m = _results[i];
                return MessageCard(
                  message: m,
                  accountColor: c.accounts.length > 1 ? c.account(m.accountId)?.colorValue : null,
                  onTap: () {
                    c.open(m.ref);
                    Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => MessageScreen(messageRef: m.ref),
                    ));
                  },
                );
              },
            ),
    ));
  }
}
