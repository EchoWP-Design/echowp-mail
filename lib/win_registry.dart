import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Schreibt Registry-Schlüssel unter HKEY_CURRENT_USER direkt über die Windows-API (ohne Hilfsprogramm).
/// Werte sind Zeichenketten (REG_SZ); der Name „@“ steht für den Standardwert.
/// Gibt `null` zurück, wenn alles geklappt hat, sonst eine kurze Fehlerbeschreibung.
String? writeRegistryHkcu(List<(String, Map<String, String>)> entries) {
  for (final (path, values) in entries) {
    final err = using((arena) {
      final hKey = arena<IntPtr>();
      final rc = RegCreateKeyEx(HKEY_CURRENT_USER, path.toNativeUtf16(allocator: arena), 0, nullptr,
          REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, hKey, nullptr);
      if (rc != ERROR_SUCCESS) return 'Schlüssel $path (Fehler $rc)';
      try {
        for (final MapEntry(key: name, value: v) in values.entries) {
          final data = _utf16z(v);
          final buf = arena<Uint8>(data.length);
          buf.asTypedList(data.length).setAll(0, data);
          final r = RegSetValueEx(hKey.value, name == '@' ? nullptr : name.toNativeUtf16(allocator: arena), 0, REG_SZ,
              buf, data.length);
          if (r != ERROR_SUCCESS) return 'Wert $name in $path (Fehler $r)';
        }
      } finally {
        RegCloseKey(hKey.value);
      }
      return null;
    });
    if (err != null) return err;
  }
  return null;
}

Uint8List _utf16z(String s) {
  final b = BytesBuilder();
  for (final c in s.codeUnits) {
    b
      ..addByte(c & 0xFF)
      ..addByte(c >> 8);
  }
  b.add(const [0, 0]);
  return b.toBytes();
}

/// Explorer über geänderte Dateizuordnungen informieren (Symbole, „Öffnen mit“).
void notifyAssociationsChanged() {
  try {
    final f = DynamicLibrary.open('shell32.dll')
        .lookupFunction<Void Function(Int32, Uint32, Pointer, Pointer), void Function(int, int, Pointer, Pointer)>(
            'SHChangeNotify');
    const shcneAssocChanged = 0x08000000, shcnfIdList = 0x0000;
    f(shcneAssocChanged, shcnfIdList, nullptr, nullptr);
  } catch (_) {}
}

/// Öffnet eine Adresse (z. B. „ms-settings:…“) über die Windows-Shell. `true`, wenn Windows sie annahm.
bool shellOpen(String target) {
  try {
    return using((arena) =>
        ShellExecute(0, 'open'.toNativeUtf16(allocator: arena), target.toNativeUtf16(allocator: arena), nullptr,
            nullptr, SW_SHOWNORMAL) >
        32);
  } catch (_) {
    return false;
  }
}
