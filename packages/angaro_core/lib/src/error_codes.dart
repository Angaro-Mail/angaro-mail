import 'connection.dart';

/// Fehlercodes für Endnutzer und Support – gleiche Regeln wie im Webmailer (web/lib/errors.ts).
/// Der Text je Code steht in den Übersetzungen (z. B. „E101“ → Anmeldung abgelehnt).
class ErrorCodes {
  static final _rules = <(String, RegExp)>[
    ('E203', RegExp(r'URLBlocked|via Proxy', caseSensitive: false)),
    ('E102', RegExp(r'Anmeldung abgelaufen|invalid_grant|token (has )?expired|XOAUTH2?.*fail', caseSensitive: false)),
    ('E101', RegExp(r'authenticationFailed|AUTHENTICATIONFAILED|LOGIN failed|invalid credentials|authentication failed|Anmeldung fehlgeschlagen|Anmeldung abgelehnt|\b53[45][ -]|username and password not accepted', caseSensitive: false)),
    ('E204', RegExp(r'HandshakeException|CERTIFICATE_VERIFY_FAILED|certificate|self[- ]signed|SSL routines|wrong version number|ERR_SSL|TLS', caseSensitive: false)),
    ('E201', RegExp(r'ENOTFOUND|Failed host lookup|getaddrinfo|No address associated', caseSensitive: false)),
    ('E901', RegExp(r'Network is unreachable|ENETUNREACH|appears to be offline|errno = (51|101)\b', caseSensitive: false)),
    ('E202', RegExp(r'ECONNREFUSED|ETIMEDOUT|EHOSTUNREACH|ECONNRESET|Connection refused|timed out|TimeoutException|Connection reset|NoConnection|Server nicht erreichbar|Bad file descriptor|Connection closed', caseSensitive: false)),
    ('E504', RegExp(r'OVERQUOTA|over quota|quota exceeded|mailbox (is )?full|Postfach (ist )?voll', caseSensitive: false)),
    ('E506', RegExp(r'\b552\b|message size|too large|exceeds.*size', caseSensitive: false)),
    ('E505', RegExp(r'\b55[03][ -]|recipient|Relay access denied|User unknown|mailbox unavailable', caseSensitive: false)),
    ('E401', RegExp(r'Angaro Cloud (nicht erreichbar|Fehler)', caseSensitive: false)),
  ];

  /// Code für eine Ausnahme oder Meldung; E501 = Server hat abgelehnt, E999 = unbekannt.
  static String of(Object error) {
    // Schon eingeordnet (Text bereits übersetzt): Art + ursprünglicher Fehler
    if (error is MailConnectionException) {
      final cause = error.cause == null ? null : of(error.cause!);
      return switch (error.kind) {
        MailErrorKind.authentication => cause == 'E102' ? 'E102' : 'E101',
        MailErrorKind.tls => 'E204',
        MailErrorKind.network => cause == 'E201' || cause == 'E901' || cause == 'E203' ? cause! : 'E202',
        MailErrorKind.server => cause != null && cause != 'E501' && cause != 'E999' ? cause : 'E501',
      };
    }
    final m = error.toString();
    for (final (code, re) in _rules) {
      if (re.hasMatch(m)) return code;
    }
    return m.trim().isEmpty ? 'E999' : 'E501';
  }

  /// Grund vom Server ohne technische Hülle (für E501), höchstens 160 Zeichen
  static String reason(Object error) {
    var m = error.toString().replaceFirst(RegExp(r'^(\w*Exception|Error|MailException)\s*:?\s*'), '').trim();
    m = m.replaceAll(RegExp(r'\s+'), ' ');
    return m.length > 160 ? '${m.substring(0, 157)}…' : m;
  }
}
