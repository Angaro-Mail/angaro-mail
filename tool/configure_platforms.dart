// Passt die von `flutter create` erzeugten Plattform-Ordner für Angaro an.
//
//   flutter create --org io.angaro --project-name angaro \
//     --platforms=android,ios,macos,windows .
//   dart tool/configure_platforms.dart
//
// Das Skript ist idempotent – mehrfaches Ausführen schadet nicht.
import 'dart:io';

/// So heißt die App überall (Home-Bildschirm, Menü, Fenster).
const appName = 'Angaro Mail';

String _plistName(String s) {
  for (final key in ['CFBundleDisplayName', 'CFBundleName']) {
    final re = RegExp('<key>$key</key>\\s*<string>[^<]*</string>');
    if (re.hasMatch(s)) {
      s = s.replaceFirst(re, '<key>$key</key>\n\t<string>$appName</string>');
    } else {
      final i = s.lastIndexOf('</dict>');
      s = '${s.substring(0, i)}\t<key>$key</key>\n\t<string>$appName</string>\n${s.substring(i)}';
    }
  }
  return s;
}

void main() {
  var changed = 0;
  changed += _android();
  changed += _ios();
  changed += _macos();
  changed += _windows();
  changed += _linux();
  changed += _launchScreens();
  stdout.writeln(changed == 0
      ? 'Alles bereits konfiguriert.'
      : '$changed Datei(en) angepasst. Jetzt: flutter pub get && flutter run');
}

int _edit(String path, String Function(String) transform) {
  final file = File(path);
  if (!file.existsSync()) {
    stdout.writeln('übersprungen (fehlt): $path – zuerst `flutter create` ausführen');
    return 0;
  }
  final before = file.readAsStringSync();
  final after = transform(before);
  if (after == before) return 0;
  file.writeAsStringSync(after);
  stdout.writeln('angepasst: $path');
  return 1;
}

// ------------------------------------------------------------------ Linux

/// Fenstertitel „Angaro Mail“, Startgröße, App-Symbol (data/angaro.png neben dem Programm – legt die CI ab)
int _linux() => _edit('linux/runner/my_application.cc', (s) {
      var out = s.replaceAll('gtk_window_set_title(window, "angaro");', 'gtk_window_set_title(window, "Angaro Mail");');
      out = out.replaceAll('gtk_header_bar_set_title(header_bar, "angaro");', 'gtk_header_bar_set_title(header_bar, "Angaro Mail");');
      out = out.replaceAll('gtk_window_set_default_size(window, 1280, 720);', 'gtk_window_set_default_size(window, 1280, 820);');
      if (!out.contains('angaro.png')) {
        out = out.replaceFirst('gtk_window_set_default_size(window, 1280, 820);', '''gtk_window_set_default_size(window, 1280, 820);
  // App-Symbol: data/angaro.png neben dem Programm (AppImage/Archiv aus der CI)
  {
    g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
    if (exe != nullptr) {
      g_autofree gchar* dir = g_path_get_dirname(exe);
      g_autofree gchar* icon = g_build_filename(dir, "data", "angaro.png", nullptr);
      gtk_window_set_icon_from_file(window, icon, nullptr);
    }
  }''');
      }
      return out;
    });

// ------------------------------------------------------------------ Android

int _android() {
  // Benachrichtigungstöne (assets/sounds) als res/raw – samt keep.xml, damit sie beim Verkleinern bleiben
  var raw = 0;
  final sounds = Directory('assets/sounds');
  final rawDir = Directory('android/app/src/main/res/raw');
  if (sounds.existsSync() && Directory('android/app/src/main/res').existsSync()) {
    rawDir.createSync(recursive: true);
    for (final f in sounds.listSync().whereType<File>().where((f) => f.path.endsWith('.wav'))) {
      final target = File('${rawDir.path}/${f.uri.pathSegments.last}');
      if (!target.existsSync() || target.lengthSync() != f.lengthSync()) {
        f.copySync(target.path);
        raw++;
      }
    }
    final keep = File('${rawDir.path}/keep.xml');
    const keepXml = '<?xml version="1.0" encoding="utf-8"?>\n<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="@raw/angaro_*" />\n';
    if (!keep.existsSync() || keep.readAsStringSync() != keepXml) {
      keep.writeAsStringSync(keepXml);
      raw++;
    }
  }
  var n = raw + _edit('android/app/src/main/AndroidManifest.xml', (s) {
    const perms = [
      'android.permission.INTERNET',
      'android.permission.ACCESS_NETWORK_STATE',
      'android.permission.POST_NOTIFICATIONS',
      'android.permission.RECEIVE_BOOT_COMPLETED',
      'android.permission.WAKE_LOCK',
      'android.permission.READ_CONTACTS', // Geburtstage aus dem Adressbuch übernehmen
      'android.permission.CAMERA', // E-Mail-Adresse beim Schreiben scannen
    ];
    // Name unter dem Symbol
    s = s.replaceFirst(RegExp(r'android:label="[^"]*"'), 'android:label="$appName"');
    // Kamera ist optional – sonst blendet Google Play die App auf Geräten ohne Kamera aus
    if (!s.contains('android.hardware.camera"')) {
      s = s.replaceFirst('<application', '<uses-feature android:name="android.hardware.camera" android:required="false"/>\n    <application');
    }
    final missing = perms.where((p) => !s.contains('"$p"')).toList();
    if (missing.isNotEmpty) {
      final lines = missing.map((p) => '    <uses-permission android:name="$p"/>').join('\n');
      s = s.replaceFirst('<application', '${lines.trimLeft()}\n    <application');
    }
    // Widgets am Home-Bildschirm (Mail, Kalender) – Klassen aus platform_overlay/android
    for (final (cls, info) in [
      ('MailWidgetProvider', 'widget_mail_info'),
      ('CalendarWidgetProvider', 'widget_calendar_info'),
      ('MonthWidgetProvider', 'widget_month_info'),
    ]) {
      if (s.contains('.$cls"')) continue;
      s = s.replaceFirst('</application>', '''
        <receiver android:name=".$cls" android:exported="true">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE"/>
            </intent-filter>
            <meta-data android:name="android.appwidget.provider" android:resource="@xml/$info"/>
        </receiver>
    </application>''');
    }
    // open_filex (Anhang öffnen) bringt Medien-Berechtigungen mit, die Angaro nicht braucht – Google Play verlangt
    // dafür eine eigene Erklärung. Angaro öffnet nur eigene Dateien aus dem Cache, also entfernen.
    if (!s.contains('xmlns:tools=')) s = s.replaceFirst('<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ');
    for (final p in ['READ_MEDIA_IMAGES', 'READ_MEDIA_VIDEO', 'READ_MEDIA_AUDIO', 'READ_EXTERNAL_STORAGE']) {
      if (s.contains('android.permission.$p" tools:node="remove"')) continue;
      s = s.replaceFirst('<application', '<uses-permission android:name="android.permission.$p" tools:node="remove"/>\n    <application');
    }
    // Teilen-Menü anderer Apps: Dateien, Bilder, Texte und Links → neue Mail (receive_sharing_intent)
    if (!s.contains('android.intent.action.SEND_MULTIPLE')) {
      final launcher = RegExp(r'(<category android:name="android.intent.category.LAUNCHER"\s*/>\s*</intent-filter>)');
      s = s.replaceFirstMapped(launcher, (m) => '''${m.group(1)}
            <intent-filter>
                <action android:name="android.intent.action.SEND"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="*/*"/>
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.SEND_MULTIPLE"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="*/*"/>
            </intent-filter>''');
    }
    // Standard-Mail-App: mailto:-Links und „E-Mail senden“ anderer Apps (MainActivity → angaro/mailto)
    if (!s.contains('android:scheme="mailto"')) {
      final launcher = RegExp(r'(<category android:name="android.intent.category.LAUNCHER"\s*/>\s*</intent-filter>)');
      s = s.replaceFirstMapped(launcher, (m) => '''${m.group(1)}
            <intent-filter>
                <action android:name="android.intent.action.SENDTO"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:scheme="mailto"/>
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="mailto"/>
            </intent-filter>''');
    }
    // Standard-Mail-App prüfen (lib/services/default_mail_app.dart): ab Android 11 nur sichtbar, wenn hier angefragt
    if (!s.contains('<!-- angaro-mailto-query -->')) {
      const q = '''
        <!-- angaro-mailto-query -->
        <intent>
            <action android:name="android.intent.action.SENDTO"/>
            <data android:scheme="mailto"/>
        </intent>''';
      s = s.contains('<queries>')
          ? s.replaceFirst('<queries>', '<queries>$q')
          : s.replaceFirst('</manifest>', '    <queries>$q\n    </queries>\n</manifest>');
    }
    // „Mit Google/Microsoft anmelden“: Rückleitung aus dem Browser in die App
    if (!s.contains('flutter_web_auth_2.CallbackActivity')) {
      s = s.replaceFirst('</application>', '''
        <activity android:name="com.linusu.flutter_web_auth_2.CallbackActivity" android:exported="true">
            <intent-filter android:label="flutter_web_auth_2">
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="io.angaro.mail"/>
                <data android:scheme="\${googleRedirectScheme}"/>
            </intent-filter>
        </activity>
    </application>''');
    }
    return s;
  });

  n += _copyTree('platform_overlay/android/app/src/main', 'android/app/src/main');
  // Lint beim Release-Build aus: stürzt in Plugins (firebase_core) mit NoSuchMethodError ab und bricht den Build ab
  n += _edit('android/app/build.gradle.kts', (s) {
    if (s.contains('checkReleaseBuilds')) return s;
    return s.replaceFirst(RegExp(r'\nandroid\s*\{'), '\nandroid {\n    lint {\n        checkReleaseBuilds = false\n        abortOnError = false\n    }');
  });

  // flutter_local_notifications benötigt Core Library Desugaring.
  n += _edit('android/app/build.gradle.kts', (s) {
    if (s.contains('isCoreLibraryDesugaringEnabled')) return s;
    s = s.replaceFirst(RegExp(r'compileOptions\s*\{'),
        'compileOptions {\n        isCoreLibraryDesugaringEnabled = true');
    s = s.replaceFirst(RegExp(r'minSdk\s*=\s*flutter\.minSdkVersion'), 'minSdk = 24');
    // Google-Rückleitung: umgekehrte Client-ID, z. B. com.googleusercontent.apps.123-abc
    s = s.replaceFirst(RegExp(r'defaultConfig\s*\{'),
        'defaultConfig {\n        manifestPlaceholders["googleRedirectScheme"] = '
        'System.getenv("GOOGLE_REDIRECT_SCHEME") ?: "io.angaro.mail.google"');
    if (!s.contains('desugar_jdk_libs')) {
      s += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")\n}\n';
    }
    return s;
  });
  // Neue Version: Googles In-App-Update
  n += _edit('android/app/build.gradle.kts', (s) {
    if (s.contains('com.google.android.play:app-update')) return s;
    return '$s\ndependencies {\n    implementation("com.google.android.play:app-update:2.1.0")\n}\n';
  });
  // Schreiben: E-Mail-Adresse mit der Kamera erfassen – Kamera-Streifen (CameraX) + Texterkennung (Google Play-Dienste)
  n += _edit('android/app/build.gradle.kts', (s) {
    s = s.replaceAll('    implementation("com.google.android.gms:play-services-mlkit-document-scanner:16.0.0")\n', '');
    if (s.contains('androidx.camera:camera-view')) return s;
    final ocr = s.contains('play-services-mlkit-text-recognition')
        ? ''
        : '    implementation("com.google.android.gms:play-services-mlkit-text-recognition:19.0.1")\n';
    return '$s\ndependencies {\n    implementation("androidx.camera:camera-camera2:1.4.2")\n'
        '    implementation("androidx.camera:camera-lifecycle:1.4.2")\n    implementation("androidx.camera:camera-view:1.4.2")\n$ocr}\n';
  });  // Google Play: Ziel-API 36 (Pflicht seit 31.08.2026) und Release-Signatur mit dem Upload-Schlüssel.
  // Schlüssel kommt über Umgebungsvariablen (CI: Secret ANDROID_KEYSTORE_BASE64 + Passwörter); ohne ihn
  // wird wie bisher mit dem Debug-Schlüssel signiert (zum Testen, nicht für Google Play).
  n += _edit('android/app/build.gradle.kts', (s) {
    if (s.contains('ANDROID_KEYSTORE_PATH')) return s;
    s = s.replaceFirst(RegExp(r'compileSdk\s*=\s*flutter\.compileSdkVersion'), 'compileSdk = maxOf(flutter.compileSdkVersion, 37)');
    s = s.replaceFirst(RegExp(r'targetSdk\s*=\s*flutter\.targetSdkVersion'), 'targetSdk = maxOf(flutter.targetSdkVersion, 36)');
    // Dart lässt den ersten Zeilenumbruch nach ''' weg – darum '\n' davor
    s = s.replaceFirst(RegExp(r'\n(\s*)buildTypes\s*\{'), '\n\n' '''
    signingConfigs {
        create("release") {
            val ks = System.getenv("ANDROID_KEYSTORE_PATH")
            if (ks != null && file(ks).exists()) {
                storeFile = file(ks)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS") ?: "upload"
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD") ?: System.getenv("ANDROID_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {''');
    s = s.replaceFirst('signingConfig = signingConfigs.getByName("debug")',
        'signingConfig = if (System.getenv("ANDROID_KEYSTORE_PATH") != null) signingConfigs.getByName("release") else signingConfigs.getByName("debug")');
    return s;
  });
  // Push (Firebase): google-services.json aus der Firebase-Konsole nach android/app/ legen
  if (File('android/app/google-services.json').existsSync()) {
    n += _edit('android/settings.gradle.kts', (s) {
      if (s.contains('com.google.gms.google-services')) return s;
      return s.replaceFirst(RegExp(r'plugins\s*\{'),
          'plugins {\n    id("com.google.gms.google-services") version "4.4.4" apply false');
    });
    n += _edit('android/app/build.gradle.kts', (s) {
      if (s.contains('com.google.gms.google-services')) return s;
      return s.replaceFirst(RegExp(r'plugins\s*\{'), 'plugins {\n    id("com.google.gms.google-services")');
    });
  } else {
    stdout.writeln('Hinweis: android/app/google-services.json fehlt – Push auf Android erst nach Firebase-Einrichtung');
  }
  return n;
}

/// Alle Dateien eines Overlay-Ordners kopieren (nur geänderte). Zielordner muss existieren (flutter create).
int _copyTree(String from, String to) {
  final src = Directory(from);
  if (!src.existsSync() || !Directory(to).existsSync()) return 0;
  var n = 0;
  for (final f in src.listSync(recursive: true).whereType<File>()) {
    final rel = f.path.substring(src.path.length + 1);
    final dst = File('$to/$rel');
    final bytes = f.readAsBytesSync();
    if (dst.existsSync() && _same(dst.readAsBytesSync(), bytes)) continue;
    dst.parent.createSync(recursive: true);
    dst.writeAsBytesSync(bytes);
    stdout.writeln('kopiert: ${dst.path}');
    n++;
  }
  return n;
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Version und Build-Nummer der App (aus pubspec.yaml) in die Info.plist einer Erweiterung schreiben –
/// Apple verlangt dieselbe CFBundleVersion wie die App, sonst wird der Upload abgelehnt.
int _appVersion(String plist) {
  final m = RegExp(r'^version:\s*([\d.]+)\+(\d+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync());
  if (m == null) return 0;
  return _edit(plist, (s) {
    for (final (key, value) in [('CFBundleShortVersionString', m.group(1)!), ('CFBundleVersion', m.group(2)!)]) {
      final re = RegExp('<key>$key</key>\\s*<string>[^<]*</string>');
      final entry = '<key>$key</key>\n\t<string>$value</string>';
      if (re.hasMatch(s)) {
        s = s.replaceFirst(re, entry);
      } else {
        final i = s.indexOf('<dict>');
        if (i < 0) return s;
        s = '${s.substring(0, i + 6)}\n\t$entry${s.substring(i + 6)}';
      }
    }
    return s;
  });
}

/// Mindestversionen (Passkeys: Paket „passkeys“ verlangt iOS 16 und macOS 13.5)
const iosMin = '16.0';
const macMin = '13.5';

/// Alle Einträge „KEY = x.y;“ unterhalb der Mindestversion anheben
String _raiseTarget(String s, String key, String min) {
  double v(String x) {
    final p = x.split('.');
    return int.parse(p[0]) + (p.length > 1 ? int.parse(p[1]) / 100 : 0);
  }
  return s.replaceAllMapped(RegExp('$key = "?([0-9]+(?:\\.[0-9]+)?)"?;'),
      (m) => v(m.group(1)!) < v(min) ? '$key = $min;' : m.group(0)!);
}

/// Passkeys: App mit angaro.io verknüpfen (Associated Domains). Gegenstück auf der Webseite:
/// /.well-known/apple-app-site-association (web/app/.well-known/…). Xcode legt die Berechtigung
/// beim automatischen Signieren auch in der App-ID an.
int _iosPasskeys() {
  const pbx = 'ios/Runner.xcodeproj/project.pbxproj';
  final file = File('ios/Runner/Runner.entitlements');
  if (!Directory('ios/Runner').existsSync()) return 0;
  var n = 0;
  if (!file.existsSync()) {
    file.writeAsStringSync('<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n</dict>\n</plist>\n');
    stdout.writeln('angelegt: ${file.path}');
    n++;
  }
  n += _entitlements(file.path, {
    'com.apple.developer.associated-domains': '<array>\n\t\t<string>webcredentials:angaro.io</string>\n\t</array>',
  });
  // Nur setzen, wenn das Ziel noch keine eigene Datei hat (z. B. von Xcode beim Einschalten von Push)
  final p = File(pbx);
  if (p.existsSync()) {
    final has = RegExp(r'buildSettings = \{\n[\s\S]*?\n\t\t\t\};').allMatches(p.readAsStringSync()).any((m) =>
        RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = "?io\.angaro\.angaro"?;').hasMatch(m.group(0)!) &&
        m.group(0)!.contains('CODE_SIGN_ENTITLEMENTS'));
    if (!has) n += _targetSettings(pbx, 'io.angaro.angaro', {'CODE_SIGN_ENTITLEMENTS': 'Runner/Runner.entitlements'});
  }
  return n;
}

/// Zusätzliche App-Symbole (Angaro Pro): Violett, Blau, Türkis, Grün, Orange – je ein Symbolsatz im Asset-Katalog,
/// Xcode trägt sie über ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES selbst in die Info.plist ein.
const _altIcons = {
  'AppIconViolet': 'app-icon-violet-1024.png',
  'AppIconBlue': 'app-icon-blue-1024.png',
  'AppIconTurquoise': 'app-icon-turquoise-1024.png',
  'AppIconGreen': 'app-icon-green-1024.png',
  'AppIconOrange': 'app-icon-orange-1024.png',
};

int _iosGoldIcon() {
  final catalog = Directory('ios/Runner/Assets.xcassets');
  if (!catalog.existsSync()) return 0;
  var n = 0;
  final names = <String>[];
  // alte Symbolsätze (Glanz, Gold, Nacht) entfernen
  for (final d in catalog.listSync().whereType<Directory>()) {
    final name = d.uri.pathSegments.where((s) => s.isNotEmpty).last.replaceAll('.appiconset', '');
    if (d.path.endsWith('.appiconset') && name.startsWith('AppIcon') && name != 'AppIcon' && !_altIcons.containsKey(name)) {
      d.deleteSync(recursive: true);
      stdout.writeln('entfernt: ${d.path}');
      n++;
    }
  }
  _altIcons.forEach((name, file) {
    final png = File('assets/brand/$file');
    if (!png.existsSync()) return;
    names.add(name);
    final set = Directory('${catalog.path}/$name.appiconset')..createSync(recursive: true);
    final target = File('${set.path}/$name-1024.png');
    if (!target.existsSync() || target.lengthSync() != png.lengthSync()) {
      png.copySync(target.path);
      n++;
    }
    final contents = '{\n  "images" : [\n    { "filename" : "$name-1024.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }\n  ],\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n';
    final json = File('${set.path}/Contents.json');
    if (!json.existsSync() || json.readAsStringSync() != contents) {
      json.writeAsStringSync(contents);
      n++;
    }
  });
  if (names.isEmpty) return n;
  return n +
      _targetSettings('ios/Runner.xcodeproj/project.pbxproj', 'io.angaro.angaro', {
        'ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES': '"${names.join(' ')}"',
        // zusätzlich alle Symbol-Sätze mitbauen – sonst fehlen neue Varianten still in der App
        'ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS': 'YES',
      });
}

/// Dasselbe in den Build-Einstellungen der Erweiterung (CURRENT_PROJECT_VERSION/MARKETING_VERSION haben
/// Vorrang vor der Info.plist) – nur in den Konfigurationen mit der angegebenen Bundle-ID.
/// Build-Einstellungen eines Ziels (erkannt an der Bundle-ID) setzen
int _targetSettings(String pbxproj, String bundleId, Map<String, String> settings) =>
    _edit(pbxproj, (s) => s.replaceAllMapped(RegExp(r'(buildSettings = \{\n)([\s\S]*?)(\n\t\t\t\};)'), (b) {
          var body = b.group(2)!;
          if (!RegExp('PRODUCT_BUNDLE_IDENTIFIER = "?${RegExp.escape(bundleId)}"?;').hasMatch(body)) return b.group(0)!;
          settings.forEach((key, value) {
            final re = RegExp('^(\\s*)${RegExp.escape(key)} = [^;]*;', multiLine: true);
            if (re.hasMatch(body)) {
              body = body.replaceFirstMapped(re, (x) => '${x.group(1)}$key = $value;');
            } else {
              body = '\t\t\t\t$key = $value;\n$body';
            }
          });
          return '${b.group(1)}$body${b.group(3)}';
        }));

int _extensionBuildVersion(String pbxproj, String bundleId) {
  final m = RegExp(r'^version:\s*([\d.]+)\+(\d+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync());
  if (m == null) return 0;
  return _edit(pbxproj, (s) => s.replaceAllMapped(RegExp(r'(buildSettings = \{\n)([\s\S]*?)(\n\t\t\t\};)'), (b) {
        var body = b.group(2)!;
        if (!RegExp('PRODUCT_BUNDLE_IDENTIFIER = "?${RegExp.escape(bundleId)}"?;').hasMatch(body)) return b.group(0)!;
        for (final (key, value) in [('CURRENT_PROJECT_VERSION', m.group(2)!), ('MARKETING_VERSION', m.group(1)!)]) {
          final re = RegExp('^(\\s*)$key = [^;]*;', multiLine: true);
          if (re.hasMatch(body)) {
            body = body.replaceFirstMapped(re, (x) => '${x.group(1)}$key = $value;');
          } else {
            body = '\t\t\t\t$key = $value;\n$body';
          }
        }
        return '${b.group(1)}$body${b.group(3)}';
      }));
}

/// Widgets (iPhone/iPad): Dateien in den von Xcode angelegten Ordner ios/AngaroWidgets kopieren,
/// das Logo als Bild „AngaroLogo“ anlegen und die nicht genutzten Xcode-Vorlagen leeren.
int _iosWidgets() => _widgets('ios');

/// Apple Watch: Ziel „AngaroWatch“ (Xcode → File → New → Target → watchOS → App, „Watch App for Existing iOS App“,
/// Product Name AngaroWatch). Xcode legt den Ordner „AngaroWatch Watch App“ an; hier kommen unsere Swift-Dateien
/// hinein, nicht genutzte Vorlagen werden geleert, Version und watchOS-Mindestversion wie vorgesehen gesetzt.
int _watch() {
  if (!Directory('platform_overlay/ios/AngaroWatch').existsSync()) return 0;
  final dir = [Directory('ios/AngaroWatch Watch App'), Directory('ios/AngaroWatch')].where((d) => d.existsSync()).firstOrNull;
  if (dir == null) {
    stdout.writeln('Hinweis: Apple-Watch-Ziel fehlt – in Xcode (ios) ein Ziel „watchOS → App“ mit dem Namen AngaroWatch anlegen '
        '(siehe README → Apple Watch), dann erneut ausführen');
    return 0;
  }
  var n = _copyTree('platform_overlay/ios/AngaroWatch', dir.path);
  for (final f in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.swift'))) {
    if (f.uri.pathSegments.last == 'AngaroWatchApp.swift') continue;
    const empty = '// Leer: Angaro nutzt diese Xcode-Vorlage nicht (siehe AngaroWatchApp.swift).\n';
    if (f.readAsStringSync() != empty) {
      f.writeAsStringSync(empty);
      stdout.writeln('geleert: ${f.path}');
      n++;
    }
  }
  // App-Symbol der Uhr (ohne Symbol lehnt App Store Connect den Upload ab): eine 1024er-Grafik genügt
  final icon = File('assets/brand/app-icon-1024.png');
  final set = Directory('${dir.path}/Assets.xcassets/AppIcon.appiconset');
  if (icon.existsSync() && Directory('${dir.path}/Assets.xcassets').existsSync()) {
    set.createSync(recursive: true);
    final png = File('${set.path}/app-icon-1024.png');
    // Zusätzlich als iOS-Eintrag: `flutter build ipa` baut die Uhr-App teils mit dem iOS-SDK – ohne diesen Eintrag
    // meldet actool „AppIcon did not have any applicable content“
    const contents = '{\n  "images" : [\n'
        '    { "filename" : "app-icon-1024.png", "idiom" : "universal", "platform" : "watchos", "size" : "1024x1024" },\n'
        '    { "filename" : "app-icon-1024.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }\n  ],\n'
        '  "info" : { "author" : "xcode", "version" : 1 }\n}\n';
    final json = File('${set.path}/Contents.json');
    if (!png.existsSync() || png.lengthSync() != icon.lengthSync() || !json.existsSync() || json.readAsStringSync() != contents) {
      icon.copySync(png.path);
      json.writeAsStringSync(contents);
      stdout.writeln('angelegt: ${set.path}');
      n++;
    }
  }
  const pbx = 'ios/Runner.xcodeproj/project.pbxproj';
  // Xcode vergibt je nach Version „….watchkitapp“ oder „….AngaroWatch“ – beide abdecken
  for (final id in ['io.angaro.angaro.watchkitapp', 'io.angaro.angaro.AngaroWatch']) {
    n += _extensionBuildVersion(pbx, id);
    n += _targetSettings(pbx, id, {
      'WATCHOS_DEPLOYMENT_TARGET': '10.0',
      // Nur watchOS: sonst baut `flutter build ipa` (Ziel „generic/platform=iOS“) die Uhr-App mit dem iPhone-SDK
      'SDKROOT': 'watchos',
      'SUPPORTED_PLATFORMS': '"watchos watchsimulator"',
      'SUPPORTS_MACCATALYST': 'NO',
      'TARGETED_DEVICE_FAMILY': '4',
      'INFOPLIST_KEY_CFBundleDisplayName': 'Angaro',
      'INFOPLIST_KEY_WKCompanionAppBundleIdentifier': 'io.angaro.angaro',
    });
  }
  return n;
}

/// iPhone/iPad als Standard-Mail-App: Apple muss die Berechtigung „Default Mail App“ (com.apple.developer.mail-client)
/// für io.angaro.angaro freigeben (developer.apple.com → Identifiers → App-ID → Capability Requests). Erst danach auf
/// true setzen – sonst schlägt das Signieren fehl, weil das Profil die Berechtigung nicht enthält.
const iosMailClient = true;

/// mailto: als Schema der App (iPhone/iPad/Mac) – für „Standard-Mail-App“ nötig
String _mailtoScheme(String s) {
  if (s.contains('<string>mailto</string>')) return s;
  const scheme = '\t\t<dict>\n\t\t\t<key>CFBundleTypeRole</key>\n\t\t\t<string>Editor</string>\n'
      '\t\t\t<key>CFBundleURLName</key>\n\t\t\t<string>io.angaro.mailto</string>\n'
      '\t\t\t<key>CFBundleURLSchemes</key>\n\t\t\t<array>\n\t\t\t\t<string>mailto</string>\n\t\t\t</array>\n\t\t</dict>\n';
  final m = RegExp(r'<key>CFBundleURLTypes</key>\s*<array>\n?').firstMatch(s);
  if (m != null) return s.replaceRange(m.end, m.end, scheme);
  final i = s.lastIndexOf('</dict>');
  return '${s.substring(0, i)}\t<key>CFBundleURLTypes</key>\n\t<array>\n$scheme\t</array>\n${s.substring(i)}';
}

/// Teilen-Menü am iPhone/iPad: Share Extension „AngaroShare“ (in Xcode angelegt, siehe README → Teilen-Menü)
int _iosShare() {
  // Schema, über das die Erweiterung die App öffnet (receive_sharing_intent: ShareMedia-<Bundle-ID>)
  var n = _edit('ios/Runner/Info.plist', (s) {
    if (s.contains('ShareMedia-')) return s;
    const scheme = '\t\t<dict>\n\t\t\t<key>CFBundleTypeRole</key>\n\t\t\t<string>Editor</string>\n'
        '\t\t\t<key>CFBundleURLSchemes</key>\n\t\t\t<array>\n\t\t\t\t<string>ShareMedia-\$(PRODUCT_BUNDLE_IDENTIFIER)</string>\n\t\t\t</array>\n\t\t</dict>\n';
    final m = RegExp(r'<key>CFBundleURLTypes</key>\s*<array>\n?').firstMatch(s);
    if (m != null) return s.replaceRange(m.end, m.end, scheme);
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>CFBundleURLTypes</key>\n\t<array>\n$scheme\t</array>\n${s.substring(i)}';
  });
  final dir = Directory('ios/AngaroShare');
  if (!dir.existsSync()) {
    stdout.writeln('Hinweis: ios/AngaroShare fehlt – in Xcode das Ziel „Share Extension“ mit dem Namen AngaroShare anlegen '
        '(siehe README → Teilen-Menü), dann erneut ausführen');
    return n;
  }
  n += _copyTree('platform_overlay/ios/AngaroShare', dir.path);
  // Info.plist: was geteilt werden darf (App Store lehnt TRUEPREDICATE ab), Version wie die App
  final m = RegExp(r'^version:\s*([\d.]+)\+(\d+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync());
  final plist = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>CFBundleDisplayName</key>
\t<string>Angaro Mail</string>
\t<key>CFBundleShortVersionString</key>
\t<string>${m?.group(1) ?? '1.0.0'}</string>
\t<key>CFBundleVersion</key>
\t<string>${m?.group(2) ?? '1'}</string>
\t<key>NSExtension</key>
\t<dict>
\t\t<key>NSExtensionAttributes</key>
\t\t<dict>
\t\t\t<key>NSExtensionActivationRule</key>
\t\t\t<dict>
\t\t\t\t<key>NSExtensionActivationSupportsFileWithMaxCount</key>
\t\t\t\t<integer>20</integer>
\t\t\t\t<key>NSExtensionActivationSupportsImageWithMaxCount</key>
\t\t\t\t<integer>20</integer>
\t\t\t\t<key>NSExtensionActivationSupportsMovieWithMaxCount</key>
\t\t\t\t<integer>5</integer>
\t\t\t\t<key>NSExtensionActivationSupportsText</key>
\t\t\t\t<true/>
\t\t\t\t<key>NSExtensionActivationSupportsWebURLWithMaxCount</key>
\t\t\t\t<integer>1</integer>
\t\t\t</dict>
\t\t\t<key>PHSupportedMediaTypes</key>
\t\t\t<array>
\t\t\t\t<string>Image</string>
\t\t\t\t<string>Video</string>
\t\t\t</array>
\t\t</dict>
\t\t<key>NSExtensionMainStoryboard</key>
\t\t<string>MainInterface</string>
\t\t<key>NSExtensionPointIdentifier</key>
\t\t<string>com.apple.share-services</string>
\t</dict>
</dict>
</plist>
''';
  final info = File('${dir.path}/Info.plist');
  if (!info.existsSync() || info.readAsStringSync() != plist) {
    info.writeAsStringSync(plist);
    stdout.writeln('angepasst: ${info.path}');
    n++;
  }
  // App Group (gemeinsamer Speicher mit der App), gleiche iOS-Version wie die App, Versionsnummern
  final ent = File('ios/AngaroShare.entitlements');
  if (!ent.existsSync()) {
    ent.writeAsStringSync('<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        '<plist version="1.0">\n<dict>\n\t<key>com.apple.security.application-groups</key>\n\t<array>\n'
        '\t\t<string>group.io.angaro.angaro</string>\n\t</array>\n</dict>\n</plist>\n');
    stdout.writeln('angelegt: ${ent.path}');
    n++;
  }
  n += _targetSettings('ios/Runner.xcodeproj/project.pbxproj', 'io.angaro.angaro.AngaroShare', {
    'CODE_SIGN_ENTITLEMENTS': 'AngaroShare.entitlements',
    'IPHONEOS_DEPLOYMENT_TARGET': iosMin,
    'INFOPLIST_FILE': 'AngaroShare/Info.plist',
  });
  n += _extensionBuildVersion('ios/Runner.xcodeproj/project.pbxproj', 'io.angaro.angaro.AngaroShare');
  return n;
}

/// Widgets für iOS oder macOS – dieselben Swift-Dateien (platform_overlay/ios/AngaroWidgets).
int _widgets(String platform) {
  final dir = Directory('$platform/AngaroWidgets');
  if (!Directory('platform_overlay/ios/AngaroWidgets').existsSync()) return 0;
  if (!dir.existsSync()) {
    stdout.writeln('Hinweis: $platform/AngaroWidgets fehlt – in Xcode ($platform) das Ziel „Widget Extension“ mit dem Namen '
        'AngaroWidgets anlegen (siehe README → Widgets), dann erneut ausführen');
    return 0;
  }
  var n = _copyTree('platform_overlay/ios/AngaroWidgets', dir.path);
  n += _appVersion('${dir.path}/Info.plist');
  // Überschrift-Schriften der App (umbenannt in AngaroW-<id>, damit sie mit keiner installierten Schrift kollidieren):
  // fest im Widget, denn iOS/macOS zeichnen Widgets außerhalb der Erweiterung – zur Laufzeit angemeldete Schriften fehlen dort
  final fonts = [for (final f in Directory('platform_overlay/ios/AngaroWidgets').listSync().whereType<File>()) if (f.path.endsWith('.ttf')) f.uri.pathSegments.last]..sort();
  if (platform == 'ios') {
    n += _edit('${dir.path}/Info.plist', (s) {
      final entry = '<key>UIAppFonts</key>\n\t<array>\n${fonts.map((f) => '\t\t<string>$f</string>\n').join()}\t</array>';
      final re = RegExp(r'<key>UIAppFonts</key>\s*<array>[\s\S]*?</array>');
      if (re.hasMatch(s)) return s.replaceFirst(re, entry);
      final i = s.lastIndexOf('</dict>');
      return i < 0 ? s : '${s.substring(0, i)}\t$entry\n${s.substring(i)}';
    });
  } else {
    n += _plistKey('${dir.path}/Info.plist', 'ATSApplicationFontsPath', '.');
  }
  n += _extensionBuildVersion('$platform/Runner.xcodeproj/project.pbxproj', 'io.angaro.angaro.AngaroWidgets');
  if (platform == 'macos') {
    // Mac: App Group mit Team-Präfix (ohne Registrierung bei Apple gültig) – Widget liest sie aus der Info.plist
    n += _plistKey('${dir.path}/Info.plist', 'AngaroAppGroup', r'$(TeamIdentifierPrefix)io.angaro.angaro');
    // Neue Xcode-Vorlagen legen keine .entitlements an (nur ENABLE_APP_SANDBOX) – eigene Datei neben dem Ordner
    final own = File('$platform/AngaroWidgets.entitlements');
    if (!own.existsSync()) {
      own.writeAsStringSync('<?xml version="1.0" encoding="UTF-8"?>\n'
          '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
          '<plist version="1.0">\n<dict>\n</dict>\n</plist>\n');
      stdout.writeln('angelegt: ${own.path}');
      n++;
    }
    // Gleiche Signatur wie die App (Projekt-Standard am Mac ist „-“ = ad hoc → „not signed with the same certificate“)
    n += _targetSettings('$platform/Runner.xcodeproj/project.pbxproj', 'io.angaro.angaro.AngaroWidgets', {
      '"CODE_SIGN_IDENTITY[sdk=macosx*]"': '"Apple Development"',
      'CODE_SIGN_ENTITLEMENTS': 'AngaroWidgets.entitlements',
    });
    final ents = [
      own,
      ...dir.listSync().whereType<File>().where((f) => f.path.endsWith('.entitlements')),
    ];
    for (final f in ents) {
      n += _entitlements(f.path, {
        'com.apple.security.app-sandbox': '<true/>',
        'com.apple.security.application-groups': '<array>\n\t\t<string>\$(TeamIdentifierPrefix)io.angaro.angaro</string>\n\t</array>',
      });
    }
  }
  // Xcode-Vorlagen (Live Activity, Steuerelement, App Intent), falls mit angelegt: leeren statt löschen
  const ours = {'AngaroWidgets.swift', 'AngaroWidgetsBundle.swift'};
  for (final f in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.swift'))) {
    final name = f.uri.pathSegments.last;
    if (ours.contains(name)) continue;
    const empty = '// Leer: Angaro nutzt diese Xcode-Vorlage nicht (siehe AngaroWidgets.swift).\n';
    if (f.readAsStringSync() != empty) {
      f.writeAsStringSync(empty);
      stdout.writeln('geleert: ${f.path}');
      n++;
    }
  }
  // Logo für die Kopfzeile der Widgets
  final set = Directory('${dir.path}/Assets.xcassets/AngaroLogo.imageset');
  final logo = File('assets/brand/icon-a-160.png');
  if (Directory('${dir.path}/Assets.xcassets').existsSync() && logo.existsSync()) {
    set.createSync(recursive: true);
    final png = File('${set.path}/angaro-logo.png');
    if (!png.existsSync() || png.lengthSync() != logo.lengthSync()) {
      logo.copySync(png.path);
      File('${set.path}/Contents.json').writeAsStringSync(
          '{\n  "images" : [ { "filename" : "angaro-logo.png", "idiom" : "universal" } ],\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n');
      stdout.writeln('angelegt: ${set.path}');
      n++;
    }
  }
  return n;
}

/// Mails in der WebView: Bilder über http:// erlauben (nur Web-Inhalte, nicht die App selbst)
int _atsWebContent(String plist) => _edit(plist, (s) {
      if (s.contains('NSAllowsArbitraryLoadsInWebContent')) return s;
      const entry = '\t\t<key>NSAllowsArbitraryLoadsInWebContent</key>\n\t\t<true/>\n';
      final m = RegExp(r'<key>NSAppTransportSecurity</key>\s*<dict>\n?').firstMatch(s);
      if (m != null) return s.replaceRange(m.end, m.end, entry);
      final i = s.lastIndexOf('</dict>');
      return '${s.substring(0, i)}\t<key>NSAppTransportSecurity</key>\n\t<dict>\n$entry\t</dict>\n${s.substring(i)}';
    });

/// Schlüssel in eine Info.plist eintragen (nur wenn er fehlt oder anders ist)
int _plistKey(String plist, String key, String value) => _edit(plist, (s) {
      final re = RegExp('<key>$key</key>\\s*<string>[^<]*</string>');
      final entry = '<key>$key</key>\n\t<string>$value</string>';
      if (re.hasMatch(s)) return s.replaceFirst(re, entry);
      final i = s.lastIndexOf('</dict>');
      return i < 0 ? s : '${s.substring(0, i)}\t$entry\n${s.substring(i)}';
    });

/// Fehlende Berechtigungen in eine .entitlements-Datei eintragen
int _entitlements(String file, Map<String, String> keys) => _edit(file, (s) {
      final buf = StringBuffer();
      keys.forEach((k, v) {
        if (!s.contains('<key>$k</key>')) buf.write('\t<key>$k</key>\n\t$v\n');
      });
      if (buf.isEmpty) return s;
      final i = s.lastIndexOf('</dict>');
      return '${s.substring(0, i)}$buf${s.substring(i)}';
    });

/// Notification Service Extension (Push entschlüsseln) in den von Xcode angelegten Ordner kopieren.
int _copyExtension(String platform) {
  final src = File('platform_overlay/$platform/NotificationService/NotificationService.swift');
  final dir = Directory('$platform/NotificationService');
  if (!src.existsSync()) return 0;
  if (!dir.existsSync()) {
    stdout.writeln('Hinweis: $platform/NotificationService fehlt – in Xcode das Ziel „Notification Service Extension“ '
        'mit dem Namen NotificationService anlegen (siehe README), dann erneut ausführen');
    return 0;
  }
  final target = File('${dir.path}/NotificationService.swift');
  if (target.existsSync() && target.readAsStringSync() == src.readAsStringSync()) return 0;
  src.copySync(target.path);
  stdout.writeln('ersetzt: ${target.path}');
  return 1;
}

/// Sprachen der App für den App Store (sonst steht dort nur „EN“): Flutter legt keine .lproj-Ordner an,
/// deshalb trägt CFBundleLocalizations die 13 Sprachen ein, die die App mitbringt.
const _appLangs = ['de', 'en', 'it', 'fr', 'es', 'pt', 'nl', 'pl', 'tr', 'uk', 'cs', 'sv', 'da'];
int _localizations(String plist) => _edit(plist, (s) {
      if (s.contains('CFBundleLocalizations')) return s;
      final i = s.lastIndexOf('</dict>');
      final items = _appLangs.map((l) => '\t\t<string>$l</string>\n').join();
      return '${s.substring(0, i)}\t<key>CFBundleLocalizations</key>\n\t<array>\n$items\t</array>\n${s.substring(i)}';
    });

/// Erlaubnis-Texte von iOS (Kontakte, Fotos, Face ID) in den 13 Sprachen: <Sprache>.lproj/InfoPlist.strings
/// aus platform_overlay kopieren und einmalig ins Xcode-Projekt eintragen (Variantengruppe + Ressourcen).
int _infoPlistStrings() {
  var n = 0;
  if (!Directory('ios/Runner').existsSync()) return 0;
  final langs = [for (final l in _appLangs) if (File('platform_overlay/ios/Runner/$l.lproj/InfoPlist.strings').existsSync()) l];
  if (langs.isEmpty) return 0;
  for (final l in langs) {
    final src = File('platform_overlay/ios/Runner/$l.lproj/InfoPlist.strings');
    final dst = File('ios/Runner/$l.lproj/InfoPlist.strings');
    if (dst.existsSync() && dst.readAsStringSync() == src.readAsStringSync()) continue;
    dst.parent.createSync(recursive: true);
    src.copySync(dst.path);
    n++;
  }
  n += _edit('ios/Runner.xcodeproj/project.pbxproj', (s) => _addInfoPlistStrings(s, langs));
  return n;
}

/// Trägt InfoPlist.strings ins Projekt ein (nur, wenn es dort noch fehlt). Feste IDs, damit es wiederholbar bleibt.
String _addInfoPlistStrings(String s, List<String> langs) {
  if (s.contains('/* InfoPlist.strings */')) return s;
  String id(int i) => 'A9E1C0DE${i.toRadixString(16).toUpperCase().padLeft(16, '0')}';
  final vg = id(1), bf = id(2);
  final refs = [for (var i = 0; i < langs.length; i++) (langs[i], id(16 + i))];
  String after(String s, String marker, String text) {
    final i = s.indexOf(marker);
    if (i < 0) throw StateError('project.pbxproj: „$marker“ nicht gefunden');
    return s.substring(0, i + marker.length) + text + s.substring(i + marker.length);
  }

  s = after(s, '/* Begin PBXBuildFile section */\n',
      '\t\t$bf /* InfoPlist.strings in Resources */ = {isa = PBXBuildFile; fileRef = $vg /* InfoPlist.strings */; };\n');
  s = after(s, '/* Begin PBXFileReference section */\n', [
    for (final (l, r) in refs)
      '\t\t$r /* $l */ = {isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = $l; path = $l.lproj/InfoPlist.strings; sourceTree = "<group>"; };\n'
  ].join());
  s = after(s, '/* Begin PBXVariantGroup section */\n',
      '\t\t$vg /* InfoPlist.strings */ = {\n\t\t\tisa = PBXVariantGroup;\n\t\t\tchildren = (\n'
      '${[for (final (l, r) in refs) '\t\t\t\t$r /* $l */,\n'].join()}'
      '\t\t\t);\n\t\t\tname = InfoPlist.strings;\n\t\t\tsourceTree = "<group>";\n\t\t};\n');
  // in die Gruppe „Runner“ …
  final group = RegExp(r'/\* Runner \*/ = \{\s*isa = PBXGroup;\s*children = \(\n');
  if (!group.hasMatch(s)) throw StateError('project.pbxproj: Gruppe Runner nicht gefunden');
  s = s.replaceFirstMapped(group, (m) => '${m[0]}\t\t\t\t$vg /* InfoPlist.strings */,\n');
  // … und in die Ressourcen des Ziels Runner (die Phase mit Assets.xcassets)
  final res = RegExp(r'isa = PBXResourcesBuildPhase;[^}]*?files = \(\n(?=[^)]*Assets\.xcassets in Resources)');
  if (!res.hasMatch(s)) throw StateError('project.pbxproj: Ressourcen von Runner nicht gefunden');
  s = s.replaceFirstMapped(res, (m) => '${m[0]}\t\t\t\t$bf /* InfoPlist.strings in Resources */,\n');
  // Sprachen des Projekts
  s = s.replaceFirstMapped(RegExp(r'knownRegions = \(\n([^)]*)\);'), (m) {
    final have = RegExp(r'[A-Za-z-]+').allMatches(m[1]!).map((x) => x[0]).toSet();
    final add = [for (final l in langs) if (!have.contains(l)) '\t\t\t\t$l,\n'].join();
    return 'knownRegions = (\n$add${m[1]});';
  });
  return s;
}

/// Schlüsselbund-Gruppe für App und Extension: ANGARO_KEYCHAIN_GROUP=TEAMID.io.angaro.shared
int _keychainGroup(String plist) {
  final group = Platform.environment['ANGARO_KEYCHAIN_GROUP'] ?? '';
  if (group.isEmpty) return 0;
  return _edit(plist, (s) {
    if (s.contains('<key>AngaroKeychainGroup</key>')) {
      return s.replaceFirst(RegExp(r'<key>AngaroKeychainGroup</key>\s*<string>[^<]*</string>'),
          '<key>AngaroKeychainGroup</key>\n\t<string>$group</string>');
    }
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>AngaroKeychainGroup</key>\n\t<string>$group</string>\n${s.substring(i)}';
  });
}

// ---------------------------------------------------------------------- iOS

int _ios() {
  var n = _edit('ios/Runner/Info.plist', (s) {
    // Ältere Einrichtung: Push-Hintergrundmodus nachtragen
    if (s.contains('BGTaskSchedulerPermittedIdentifiers') && !s.contains('remote-notification')) {
      return s.replaceFirst('<string>processing</string>', '<string>processing</string>\n\t\t<string>remote-notification</string>');
    }
    if (s.contains('BGTaskSchedulerPermittedIdentifiers')) return s;
    const block = '''
	<key>BGTaskSchedulerPermittedIdentifiers</key>
	<array>
		<string>io.angaro.angaro.sync</string>
	</array>
	<key>UIBackgroundModes</key>
	<array>
		<string>fetch</string>
		<string>processing</string>
		<string>remote-notification</string>
	</array>
''';
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}$block${s.substring(i)}';
  });

  n += _edit('ios/Runner/Info.plist', _plistName);
  n += _atsWebContent('ios/Runner/Info.plist');
  // Dynamic Island (Live-Aktivität) entfernt → Eintrag aus früheren Versionen wieder heraus
  n += _edit('ios/Runner/Info.plist', (s) => s.replaceAll(RegExp(r'\s*<key>NSSupportsLiveActivities</key>\s*<true/>'), ''));
  // Tresor: Face ID
  n += _edit('ios/Runner/Info.plist', (s) {
    if (s.contains('NSFaceIDUsageDescription')) return s;
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>NSFaceIDUsageDescription</key>\n\t<string>Angaro öffnet den Tresor mit Face ID.</string>\n${s.substring(i)}';
  });
  // ProMotion: ohne diesen Schlüssel läuft eine Flutter-App am iPhone mit höchstens 60 Bildern pro Sekunde –
  // native Apps (z. B. Outlook) scrollen mit 120. Erst damit darf Flutter die volle Bildrate nutzen.
  n += _edit('ios/Runner/Info.plist', (s) {
    if (s.contains('CADisableMinimumFrameDurationOnPhone')) return s;
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>CADisableMinimumFrameDurationOnPhone</key>\n\t<true/>\n${s.substring(i)}';
  });
  // Geburtstage aus dem Adressbuch übernehmen (flutter_contacts)
  n += _edit('ios/Runner/Info.plist', (s) {
    if (s.contains('NSContactsUsageDescription')) return s;
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>NSContactsUsageDescription</key>\n\t<string>Angaro übernimmt Kontakte mit E-Mail-Adresse oder Geburtstag aus deinem Adressbuch.</string>\n${s.substring(i)}';
  });
  // Erweiterung „Erinnerungen“: Mails als Apple-Erinnerung (EventKit)
  n += _remindersUsage('ios/Runner/Info.plist');
  n += _localizations('ios/Runner/Info.plist');
  n += _infoPlistStrings();
  // Schreiben: E-Mail-Adresse mit der Kamera erfassen (VisionKit/Vision, auf dem Gerät)
  n += _edit('ios/Runner/Info.plist', (s) {
    if (s.contains('NSCameraUsageDescription')) return s;
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>NSCameraUsageDescription</key>\n\t<string>Angaro erkennt mit der Kamera E-Mail-Adressen, die du einscannen möchtest – direkt auf dem Gerät.</string>\n${s.substring(i)}';
  });
  // Anhänge aus Fotos wählen (file_picker) – ohne Begründung lehnt der App Store den Upload ab
  n += _edit('ios/Runner/Info.plist', (s) {
    if (s.contains('NSPhotoLibraryUsageDescription')) return s;
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>NSPhotoLibraryUsageDescription</key>\n\t<string>Angaro hängt Fotos an Mails an, die du auswählst.</string>\n${s.substring(i)}';
  });
  // Datenschutz-Manifest (App Store): in Xcode einmal zum Ziel Runner hinzufügen
  final privacy = File('platform_overlay/ios/Runner/PrivacyInfo.xcprivacy');
  final privacyTarget = File('ios/Runner/PrivacyInfo.xcprivacy');
  if (privacy.existsSync() && Directory('ios/Runner').existsSync() && !privacyTarget.existsSync()) {
    privacy.copySync(privacyTarget.path);
    stdout.writeln('kopiert: ${privacyTarget.path} – in Xcode zum Ziel „Runner“ hinzufügen');
    n++;
  }

  final overlay = File('platform_overlay/ios/Runner/AppDelegate.swift');
  final target = File('ios/Runner/AppDelegate.swift');
  if (overlay.existsSync() && target.existsSync() &&
      target.readAsStringSync() != overlay.readAsStringSync()) {
    overlay.copySync(target.path);
    stdout.writeln('ersetzt: ${target.path}');
    n++;
  }

  n += _copyExtension('ios');
  n += _keychainGroup('ios/NotificationService/Info.plist');
  // Erweiterungen brauchen dieselbe Build-Nummer wie die App (sonst Warnung/Mail von Apple: ITMS-90473)
  if (Directory('ios/NotificationService').existsSync()) {
    n += _extensionBuildVersion('ios/Runner.xcodeproj/project.pbxproj', 'io.angaro.angaro.NotificationService');
  }
  // Widgets: Antippen öffnet die App über angaro://widget/…
  n += _edit('ios/Runner/Info.plist', (s) {
    if (s.contains('<string>angaro</string>')) return s;
    const scheme = '\t\t<dict>\n\t\t\t<key>CFBundleURLName</key>\n\t\t\t<string>io.angaro.widget</string>\n'
        '\t\t\t<key>CFBundleURLSchemes</key>\n\t\t\t<array>\n\t\t\t\t<string>angaro</string>\n\t\t\t</array>\n\t\t</dict>\n';
    final m = RegExp(r'<key>CFBundleURLTypes</key>\s*<array>\n?').firstMatch(s);
    if (m != null) return s.replaceRange(m.end, m.end, scheme);
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>CFBundleURLTypes</key>\n\t<array>\n$scheme\t</array>\n${s.substring(i)}';
  });
  // Standard-Mail-App: mailto:-Links öffnen (Schema immer; Berechtigung erst, wenn Apple sie freigegeben hat)
  n += _edit('ios/Runner/Info.plist', _mailtoScheme);
  n += _iosWidgets();
  n += _watch();
  n += _iosShare();
  n += _iosGoldIcon();
  n += _iosPasskeys();
  if (iosMailClient) n += _entitlements('ios/Runner/Runner.entitlements', {'com.apple.developer.mail-client': '<true/>'});
  // Mindestens iOS 16 (Passkeys über den Systemdialog) – für App und alle Erweiterungen.
  // Neuere Flutter-Versionen nutzen Swift Package Manager statt CocoaPods (kein Podfile) – dann nur das Projekt
  if (File('ios/Podfile').existsSync()) n += _edit('ios/Podfile', (s) => s.replaceFirst(
      RegExp(r"#?\s*platform :ios, '[0-9.]+'"), "platform :ios, '$iosMin'"));
  n += _edit('ios/Runner.xcodeproj/project.pbxproj', (s) => _raiseTarget(s, 'IPHONEOS_DEPLOYMENT_TARGET', iosMin));
  return n;
}

// -------------------------------------------------------------------- macOS

int _macos() {
  var n = 0;
  // Name im Menü und im Programme-Ordner
  n += _edit('macos/Runner/Configs/AppInfo.xcconfig',
      (s) => s.replaceFirst(RegExp(r'PRODUCT_NAME = .*'), 'PRODUCT_NAME = $appName'));
  for (final f in ['macos/Runner/DebugProfile.entitlements', 'macos/Runner/Release.entitlements']) {
    final release = f.endsWith('Release.entitlements');
    n += _edit(f, (s) {
      final keys = {
        'com.apple.security.network.client': '<true/>',
        'com.apple.security.files.user-selected.read-write': '<true/>',
        // Push (APNs/Firebase) und gemeinsamer moderner Schlüsselbund wie auf iOS – ohne diese beiden fragt
        // der Mac nach dem Schlüsselbund-Passwort (Fehler -34018), und Push meldet sich nur bei offener App
        'com.apple.developer.aps-environment': release ? '<string>production</string>' : '<string>development</string>',
        'keychain-access-groups': '<array>\n\t\t<string>\$(AppIdentifierPrefix)io.angaro.shared</string>\n\t</array>',
        // Widgets: gemeinsamer Speicher mit dem Widget (Team-Präfix wie im Widget)
        'com.apple.security.application-groups': '<array>\n\t\t<string>\$(TeamIdentifierPrefix)io.angaro.angaro</string>\n\t</array>',
        // Passkeys: Verknüpfung mit angaro.io (wie iOS)
        'com.apple.developer.associated-domains': '<array>\n\t\t<string>webcredentials:angaro.io</string>\n\t</array>',
        // Erweiterung „Erinnerungen“: Apple Erinnerungen (EventKit) – in der Sandbox über „Kalender“
        'com.apple.security.personal-information.calendars': '<true/>',
      };
      final buf = StringBuffer();
      keys.forEach((k, v) {
        if (!s.contains('<key>$k</key>')) buf.write('\t<key>$k</key>\n\t$v\n');
      });
      if (buf.isEmpty) return s;
      final i = s.lastIndexOf('</dict>');
      return '${s.substring(0, i)}$buf${s.substring(i)}';
    });
  }
  // Hauptfenster (Größe/Position, Widget-Kanal) und AppDelegate (Widget-Tipps angaro://widget/…)
  for (final name in ['MainFlutterWindow.swift', 'AppDelegate.swift']) {
    final src = File('platform_overlay/macos/Runner/$name');
    final dst = File('macos/Runner/$name');
    if (src.existsSync() && dst.existsSync() && dst.readAsStringSync() != src.readAsStringSync()) {
      src.copySync(dst.path);
      stdout.writeln('ersetzt: ${dst.path}');
      n++;
    }
  }
  // Widgets: App Group für den Kanal und Schema angaro:// für Tipps aufs Widget
  n += _atsWebContent('macos/Runner/Info.plist');
  n += _plistKey('macos/Runner/Info.plist', 'AngaroAppGroup', r'$(TeamIdentifierPrefix)io.angaro.angaro');
  n += _edit('macos/Runner/Info.plist', (s) {
    if (s.contains('<string>angaro</string>')) return s;
    const scheme = '\t\t<dict>\n\t\t\t<key>CFBundleURLName</key>\n\t\t\t<string>io.angaro.widget</string>\n'
        '\t\t\t<key>CFBundleURLSchemes</key>\n\t\t\t<array>\n\t\t\t\t<string>angaro</string>\n\t\t\t</array>\n\t\t</dict>\n';
    final m = RegExp(r'<key>CFBundleURLTypes</key>\s*<array>\n?').firstMatch(s);
    if (m != null) return s.replaceRange(m.end, m.end, scheme);
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>CFBundleURLTypes</key>\n\t<array>\n$scheme\t</array>\n${s.substring(i)}';
  });
  // Mail → Einstellungen → Standard-E-Mail-Programm: Angaro erscheint, sobald es mailto: annimmt
  n += _edit('macos/Runner/Info.plist', _mailtoScheme);
  // „Öffnen mit › Angaro Mail“ und Dateien aufs Dock-Symbol: beliebige Dateien als Anhang (Rang „Alternate“ –
  // Angaro wird nie zum Standardprogramm für Dateien)
  n += _edit('macos/Runner/Info.plist', (s) {
    if (s.contains('io.angaro.attach')) return s;
    const types = '\t<key>CFBundleDocumentTypes</key>\n\t<array>\n\t\t<dict>\n'
        '\t\t\t<key>CFBundleTypeName</key>\n\t\t\t<string>io.angaro.attach</string>\n'
        '\t\t\t<key>CFBundleTypeRole</key>\n\t\t\t<string>Viewer</string>\n'
        '\t\t\t<key>LSHandlerRank</key>\n\t\t\t<string>Alternate</string>\n'
        '\t\t\t<key>LSItemContentTypes</key>\n\t\t\t<array>\n\t\t\t\t<string>public.data</string>\n\t\t\t\t<string>public.content</string>\n\t\t\t</array>\n'
        '\t\t</dict>\n\t</array>\n';
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}$types${s.substring(i)}';
  });
  n += _widgets('macos');
  if (Directory('macos/NotificationService').existsSync()) {
    n += _extensionBuildVersion('macos/Runner.xcodeproj/project.pbxproj', 'io.angaro.angaro.NotificationService');
  }
  // Mac App Store verlangt eine Kategorie
  n += _edit('macos/Runner/Info.plist', (s) {
    if (s.contains('LSApplicationCategoryType')) return s;
    final i = s.lastIndexOf('</dict>');
    return '${s.substring(0, i)}\t<key>LSApplicationCategoryType</key>\n\t<string>public.app-category.productivity</string>\n${s.substring(i)}';
  });
  n += _remindersUsage('macos/Runner/Info.plist');
  n += _localizations('macos/Runner/Info.plist');
  n += _copyExtension('macos');
  n += _keychainGroup('macos/NotificationService/Info.plist');
  // Mindestens macOS 13.5 (Passkeys) – App und Erweiterungen
  if (File('macos/Podfile').existsSync()) n += _edit('macos/Podfile', (s) => s.replaceFirst(
      RegExp(r"#?\s*platform :osx, '[0-9.]+'"), "platform :osx, '$macMin'"));
  n += _edit('macos/Runner.xcodeproj/project.pbxproj', (s) => _raiseTarget(s, 'MACOSX_DEPLOYMENT_TARGET', macMin));
  return n;
}

// ------------------------------------------------------------------ Windows

int _windows() {
  var n = _edit('windows/runner/main.cpp', (s) => s
      .replaceFirst(RegExp(r'window\.Create\(L"[^"]*"'), 'window.Create(L"$appName"')
      // Startgröße: drei Spalten wie im Webmailer
      .replaceFirst(RegExp(r'Win32Window::Size size\(\d+, \d+\);'), 'Win32Window::Size size(1400, 900);'));
  n += _edit('windows/runner/Runner.rc', (s) => s
      .replaceAll(RegExp(r'VALUE "FileDescription", "[^"]*"'), 'VALUE "FileDescription", "$appName"')
      .replaceAll(RegExp(r'VALUE "ProductName", "[^"]*"'), 'VALUE "ProductName", "$appName"'));
  // Neues Visual Studio (2026): local_auth_windows nutzt noch <experimental/coroutine> → sonst Abbruch
  n += _edit('windows/CMakeLists.txt', (s) => s.contains('_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS')
      ? s
      : s.replaceFirstMapped(RegExp(r'project\([^)]*\)\r?\n'), (m) => '${m[0]}\n'
          '# local_auth_windows: <experimental/coroutine> unter Visual Studio 2026 erlauben\n'
          'add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)\n'));
  return n;
}

// ------------------------------------------------------- Startbildschirm

/// Startbildschirm: Angaro-Zeichen mit „angaro mail“ darunter auf hellem Lila – iOS (LaunchScreen) und Android (launch_background).
int _launchScreens() {
  var n = 0;
  const cream = (r: 0.949, g: 0.937, b: 0.980); // #F2EFFA
  final set = Directory('ios/Runner/Assets.xcassets/LaunchImage.imageset');
  if (set.existsSync()) {
    for (final (src, dst) in [
      ('launch-mark.png', 'LaunchImage.png'),
      ('launch-mark@2x.png', 'LaunchImage@2x.png'),
      ('launch-mark@3x.png', 'LaunchImage@3x.png'),
    ]) {
      final from = File('assets/brand/$src');
      final to = File('${set.path}/$dst');
      if (from.existsSync() && (!to.existsSync() || to.lengthSync() != from.lengthSync())) {
        from.copySync(to.path);
        n++;
      }
    }
  }
  n += _edit('ios/Runner/Base.lproj/LaunchScreen.storyboard', (s) => s.replaceAll(
      RegExp(r'<color key="backgroundColor"[^/]*/>'),
      '<color key="backgroundColor" red="${cream.r}" green="${cream.g}" blue="${cream.b}" alpha="1" colorSpace="custom" customColorSpace="sRGB"/>'));
  // Android: Bild + Farbe im Startfenster
  final res = Directory('android/app/src/main/res');
  if (res.existsSync()) {
    final img = File('assets/brand/launch-mark@3x.png');
    final dst = File('${res.path}/drawable-nodpi/launch_mark.png');
    if (img.existsSync() && (!dst.existsSync() || dst.lengthSync() != img.lengthSync())) {
      dst.parent.createSync(recursive: true);
      img.copySync(dst.path);
      n++;
    }
    const xml = '''<?xml version="1.0" encoding="utf-8"?>
<!-- Startbildschirm: Logo „angaro mail“ auf hellem Lila (tool/configure_platforms.dart) -->
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item><color android:color="#F2EFFA" /></item>
    <item android:width="220dp" android:height="200dp" android:gravity="center">
        <bitmap android:gravity="fill" android:src="@drawable/launch_mark" />
    </item>
</layer-list>
''';
    for (final dir in ['drawable', 'drawable-v21']) {
      final f = File('${res.path}/$dir/launch_background.xml');
      if (f.existsSync() && f.readAsStringSync() != xml) {
        f.writeAsStringSync(xml);
        stdout.writeln('angepasst: ${f.path}');
        n++;
      }
    }
  }
  return n;
}

/// Erinnerungen (EventKit): Begründung für den Zugriff, ab iOS 17 / macOS 14 als „Vollzugriff“
int _remindersUsage(String plist) => _edit(plist, (s) {
      const text = 'Angaro legt Mails auf deinen Wunsch als Erinnerung an – mit Datum und Link zurück zur Mail.';
      final buf = StringBuffer();
      for (final k in ['NSRemindersUsageDescription', 'NSRemindersFullAccessUsageDescription']) {
        if (!s.contains('<key>$k</key>')) buf.write('\t<key>$k</key>\n\t<string>$text</string>\n');
      }
      if (buf.isEmpty) return s;
      final i = s.lastIndexOf('</dict>');
      return '${s.substring(0, i)}$buf${s.substring(i)}';
    });
