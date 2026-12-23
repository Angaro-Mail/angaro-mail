import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../l10n/tr.dart';
import 'style.dart';

/// HTML-Mail in einer echten Browser-Ansicht (WebKit bzw. Android-WebView) – wie im Webmailer:
/// Newsletter sehen aus wie gestaltet (CSS, runde Ecken, Seitenverhältnisse, versteckte Vorschautexte).
///
/// Sicherheit: Skripte der Mail laufen nicht (CSP erlaubt nur unser eigenes Mess-Skript mit Nonce),
/// externe Bilder nur, wenn erlaubt; jeder Link geht an [onLink] statt in die Ansicht.
class MailWebView extends StatefulWidget {
  const MailWebView({super.key, required this.html, required this.allowRemote, required this.onLink});

  /// Bereinigtes Mail-HTML (ohne Skripte; blockierte Bilder mit data-blocked)
  final String html;
  final bool allowRemote;
  final void Function(String url) onLink;

  /// iPhone, iPad, Mac und Android – Windows/Linux nutzen weiter die eingebaute Darstellung
  static bool get supported => !kIsWeb && (Platform.isIOS || Platform.isAndroid || Platform.isMacOS);

  /// Ganzes HTML-Dokument (für Tests sichtbar)
  @visibleForTesting
  static String document(String html, {required bool allowRemote, required String nonce, String link = '#9a6b22'}) =>
      _MailWebViewState._document(html, allowRemote: allowRemote, nonce: nonce, link: link);

  @override
  State<MailWebView> createState() => _MailWebViewState();
}

class _MailWebViewState extends State<MailWebView> with WidgetsBindingObserver {
  late final WebViewController _web;
  double _height = 160;
  bool _ready = false;

  /// Text ist markiert → alle Gesten an die Mail (Griffe ziehen), sonst Wischen an die Liste
  bool _selecting = false;
  bool _all = false; // nach „Alles markieren“ wird die Schaltfläche zu „Kopieren“
  Timer? _slow;

  static final _rnd = Random.secure();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _web = WebViewController()..setJavaScriptMode(JavaScriptMode.unrestricted);
    // macOS kennt keine undurchsichtige WebView („opaque is not implemented“) – Hintergrund dort per HTML
    if (!Platform.isMacOS) _web.setBackgroundColor(Colors.white);
    _web
      ..addJavaScriptChannel('AngaroH', onMessageReceived: (m) {
        final h = double.tryParse(m.message);
        if (h == null || !mounted) return;
        setState(() {
          _height = max(60, h);
          _ready = true;
        });
      })
      ..addJavaScriptChannel('AngaroSel', onMessageReceived: (m) {
        final on = m.message == '1' && !Platform.isMacOS; // Mac: Maus markiert ohnehin frei
        if (!mounted || on == _selecting) return;
        setState(() {
          _selecting = on;
          if (!on) _all = false;
        });
      })
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) {
          final u = r.url;
          if (u == 'about:blank' || u.startsWith('data:') || u.startsWith('about:srcdoc')) {
            return NavigationDecision.navigate;
          }
          // Sprungmarken innerhalb der Mail (#oben) nicht nach außen geben
          if (u.startsWith('about:blank#')) return NavigationDecision.prevent;
          widget.onLink(u);
          return NavigationDecision.prevent;
        },
        onPageFinished: (_) {
          _slow?.cancel();
          if (mounted && !_ready) setState(() => _ready = true);
        },
        // iOS beendet den WebKit-Prozess im Hintergrund (Speicher) → Mail war nach dem Aufwecken weiß: neu laden
        onWebResourceError: (e) {
          if (e.errorType == WebResourceErrorType.webContentProcessTerminated && mounted) _load();
        },
      ));
    if (!Platform.isMacOS) _web.enableZoom(false);
    // Mac: Scrollrad/Trackpad über der Mail landet in WebKit (so hoch wie die Mail, scrollt also nicht) und
    // kommt nie bei der Ansicht darum an → senkrechtes Scrollen aus der Seite an die umgebende Liste geben.
    // iPhone/Android: solange Text markiert ist, gehören alle Gesten der Mail – Wischen trotzdem an die Liste geben
    _web.addJavaScriptChannel('AngaroScroll', onMessageReceived: (m) {
      final d = double.tryParse(m.message);
      if (d == null || !mounted) return;
      final pos = Scrollable.maybeOf(context)?.position;
      if (pos == null) return;
      pos.jumpTo((pos.pixels + d).clamp(pos.minScrollExtent, pos.maxScrollExtent));
    });
    // erstes Laden in didChangeDependencies (dort ist die Akzentfarbe für die Links bekannt)
  }

  String? _link; // Linkfarbe = Schaltflächenfarbe der Farbwelt

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final link = '#${(AngaroColors.of(context).accent.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    if (link == _link) return;
    _link = link;
    _load();
  }

  @override
  void didUpdateWidget(MailWebView old) {
    super.didUpdateWidget(old);
    if (old.html != widget.html || old.allowRemote != widget.allowRemote) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _slow?.cancel();
    super.dispose();
  }

  /// Nach dem Aufwecken prüfen, ob die Seite noch lebt (WebKit meldet den beendeten Prozess nicht immer) – sonst neu laden
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || Platform.isMacOS) return;
    Future<void>.delayed(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      try {
        final r = await _web.runJavaScriptReturningResult('document.body ? document.body.childElementCount : 0').timeout(const Duration(seconds: 2));
        if ((num.tryParse('$r') ?? 0) == 0 && mounted) _load();
      } catch (_) {
        if (mounted) _load();
      }
    });
  }

  void _load() {
    _ready = false;
    _slow?.cancel();
    // Spinner höchstens 6 s – dann zeigen, was da ist
    _slow = Timer(const Duration(seconds: 6), () {
      if (mounted && !_ready) setState(() => _ready = true);
    });
    // DOCTYPE/XML-Kopf mitten im Dokument (z. B. Mails von mailbox.org) entfernen – gehört nicht in unseren <body>
    final html = widget.html.replaceAll(RegExp(r'<!DOCTYPE[^>]*>|<\?xml[^>]*\?>', caseSensitive: false), '');
    _web.loadHtmlString(
        _document(html, allowRemote: widget.allowRemote, nonce: _nonce(), link: _link ?? '#9a6b22'));
  }

  static String _nonce() => base64Url.encode(List.generate(18, (_) => _rnd.nextInt(256))).replaceAll('=', '');

  /// Ganzes Dokument: gleiche Grundregeln wie der Webmailer (Reader.tsx → MailFrame)
  static String _document(String html, {required bool allowRemote, required String nonce, required String link}) {
    final csp = "default-src 'none'; style-src 'unsafe-inline'; font-src data:${allowRemote ? ' https: http:' : ''}; "
        "img-src data:${allowRemote ? ' https: http:' : ''}; script-src 'nonce-$nonce'";
    return '''<!doctype html><html><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="$csp">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
<meta name="format-detection" content="telephone=no,date=no,address=no,email=no">
<style>
html{overflow-x:hidden;-webkit-text-size-adjust:100%} html,body{margin:0;padding:0;background:#fff;color:#1d2433;font:15px/1.55 -apple-system,system-ui,'Segoe UI',Roboto,Arial,sans-serif;overflow-wrap:anywhere}
body{padding:4px 2px} img{max-width:100%;height:auto} :where(td,th) img:not([width]){max-width:none} table{max-width:100%} a{color:$link}
blockquote{margin:12px 0;padding:10px 14px;border-left:3px solid #d6d1ea;background:rgb(110 90 200 / 5%);border-radius:0 10px 10px 0;color:#4a5263} blockquote blockquote{margin:8px 0;padding:2px 0 2px 12px;background:none}
img[data-blocked]{display:none}
*{-webkit-user-select:text!important;user-select:text!important}
</style></head><body>$html
<script nonce="$nonce">(function(){
var busy=false,again=false,last=0,lastW=-1;
function measure(){
  if(!document.body)return; if(busy){again=true;return;} busy=true;
  var b=document.body, d=document.documentElement; b.style.zoom='';
  var avail=d.clientWidth, wide=d.scrollWidth;
  if(avail>0&&wide>avail+2) b.style.zoom=String(Math.max(0.3,avail/wide));
  var bottom=b.getBoundingClientRect().bottom, all=b.getElementsByTagName('*');
  for(var i=0;i<all.length&&i<6000;i++){var r=all[i].getBoundingClientRect(); if(r.bottom>bottom)bottom=r.bottom;}
  var h=Math.ceil(bottom+(window.scrollY||0))+12;
  // Inhalt ragt trotzdem über die Ansicht (z. B. Signatur-Bild) → Seitenhöhe nehmen; wächst nicht endlos, da danach Platz ist
  if(d.scrollHeight>d.clientHeight+1) h=Math.max(h,d.scrollHeight+12);
  // Nicht hin- und herspringen: Die Seitenhöhe hängt von der Höhe der Ansicht ab (scrollHeight) – bei gleicher Breite
  // nur wachsen oder deutlich schrumpfen (wie im Webmailer), sonst wackelt die Karte beim Lesen auf und ab
  if(avail===lastW&&h<last&&last-h<48) h=last;
  lastW=avail;
  if(Math.abs(h-last)>1){last=h; try{AngaroH.postMessage(String(h));}catch(e){}}
  requestAnimationFrame(function(){busy=false; if(again){again=false; measure();}});
}
window.addEventListener('load',measure);
window.addEventListener('resize',measure);
document.addEventListener('DOMContentLoaded',measure);
var imgs=document.images; for(var i=0;i<imgs.length;i++){imgs[i].addEventListener('load',measure);imgs[i].addEventListener('error',function(){this.style.display='none';measure();});}
if(window.ResizeObserver){new ResizeObserver(measure).observe(document.body);}
measure(); [300,1000,2500,5000,9000].forEach(function(t){setTimeout(measure,t);});
document.addEventListener('selectionchange',function(){var s=window.getSelection();var on=s&&!s.isCollapsed&&String(s).length>0;if(on!==window.__sel){window.__sel=on;try{AngaroSel.postMessage(on?'1':'0');}catch(e){}}});
var ty=null;document.addEventListener('touchstart',function(e){ty=e.touches.length===1?e.touches[0].screenY:null;},{passive:true});
document.addEventListener('touchmove',function(e){if(ty===null||!window.__sel||e.touches.length!==1)return;var y=e.touches[0].screenY;var d=ty-y;ty=y;if(d){try{AngaroScroll.postMessage(String(d));}catch(_){}}},{passive:true});
document.addEventListener('touchend',function(){ty=null;},{passive:true});
if(window.AngaroScroll&&!('ontouchstart' in window)){window.addEventListener('wheel',function(e){if(Math.abs(e.deltaY)<Math.abs(e.deltaX)||e.ctrlKey)return;e.preventDefault();AngaroScroll.postMessage(String(e.deltaY*(e.deltaMode===1?16:e.deltaMode===2?window.innerHeight:1)));},{passive:false});}
})();</script></body></html>''';
  }

  Future<void> _selectAll() async {
    await _web.runJavaScript('window.getSelection().selectAllChildren(document.body)');
    if (mounted) setState(() => _all = true);
  }

  Future<void> _copy() async {
    final r = await _web.runJavaScriptReturningResult('String(window.getSelection())');
    var text = r is String ? r : '$r';
    // Android liefert das Ergebnis als JSON-Zeichenkette
    if (text.startsWith('"')) text = (jsonDecode(text) as String?) ?? '';
    await Clipboard.setData(ClipboardData(text: text.trim()));
    await _web.runJavaScript('window.getSelection().removeAllRanges()');
    if (mounted) {
      setState(() {
        _selecting = false;
        _all = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _height,
      child: Stack(children: [
        Positioned.fill(
          child: WebViewWidget(
            controller: _web,
            // Tippen (Links, Text markieren) geht an die Mail, Wischen an die Liste darum herum
            // Ist Text markiert, bekommt die Mail alle Gesten – sonst lassen sich die Markierungsgriffe nicht ziehen
            gestureRecognizers: _selecting
                ? {Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new)}
                : {Factory<LongPressGestureRecognizer>(LongPressGestureRecognizer.new)},
          ),
        ),
        if (_selecting && !Platform.isMacOS)
          Positioned(
            top: 6,
            right: 6,
            child: Material(
              color: AngaroColors.of(context).accent,
              shape: AngaroColors.of(context).calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)) : const StadiumBorder(),
              elevation: AngaroColors.of(context).calm ? 0 : 3,
              child: InkWell(
                customBorder: AngaroColors.of(context).calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)) : const StadiumBorder(),
                onTap: _all ? _copy : _selectAll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_all ? Icons.copy_rounded : Icons.select_all_rounded, size: 18, color: Colors.white),
                    const SizedBox(width: 6),
                    Text(_all ? tr('Kopieren') : tr('Alles markieren'),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            ),
          ),
        if (!_ready)
          const Positioned.fill(
            child: ColoredBox(
              color: Colors.white,
              child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))),
            ),
          ),
      ]),
    );
  }
}
