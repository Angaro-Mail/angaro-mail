import 'package:flutter/foundation.dart';
import 'package:angaro_core/angaro_core.dart';

/// Mail, die gerade mit der Maus gezogen wird (Desktop). Die Ordnerliste zeigt damit,
/// wohin sie verschoben werden kann und wohin nicht (fremdes Postfach) – wie im Webmailer.
final draggingMail = ValueNotifier<MessageSummary?>(null);
