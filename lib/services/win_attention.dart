import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Windows: Taskleisten-Schaltfläche orange blinken lassen, bis das Fenster wieder vorne ist
/// (FlashWindowEx). Zusätzlich zur Benachrichtigung – fällt auch auf, wenn Windows Meldungen
/// unterdrückt („Nicht stören“).
final class _FlashInfo extends Struct {
  @Uint32()
  external int cbSize;
  external Pointer<Void> hwnd;
  @Uint32()
  external int dwFlags;
  @Uint32()
  external int uCount;
  @Uint32()
  external int dwTimeout;
}

typedef _FindWindowC = Pointer<Void> Function(Pointer<Utf16>, Pointer<Utf16>);
typedef _FlashC = Int32 Function(Pointer<_FlashInfo>);
typedef _FlashDart = int Function(Pointer<_FlashInfo>);

const _flashTray = 0x2, _flashTimerNoFg = 0xC;

void flashTaskbar() {
  if (!Platform.isWindows) return;
  try {
    final user32 = DynamicLibrary.open('user32.dll');
    final findWindow = user32.lookupFunction<_FindWindowC, _FindWindowC>('FindWindowW');
    final flash = user32.lookupFunction<_FlashC, _FlashDart>('FlashWindowEx');
    final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
    final hwnd = findWindow(cls, nullptr);
    calloc.free(cls);
    if (hwnd == nullptr) return;
    final info = calloc<_FlashInfo>();
    info.ref
      ..cbSize = sizeOf<_FlashInfo>()
      ..hwnd = hwnd
      ..dwFlags = _flashTray | _flashTimerNoFg
      ..uCount = 0
      ..dwTimeout = 0;
    flash(info);
    calloc.free(info);
  } catch (_) {
    // ohne Blinken weiter
  }
}
