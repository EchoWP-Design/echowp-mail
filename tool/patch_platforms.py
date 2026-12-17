"""Passt die von `flutter create` erzeugten Plattform-Dateien an (läuft im GitHub-Build)."""
import os
import pathlib
import re

root = pathlib.Path(__file__).resolve().parent.parent


def patch(path: pathlib.Path, fn):
    if not path.exists():
        print(f"übersprungen (fehlt): {path}")
        return
    old = path.read_text(encoding="utf-8")
    new = fn(old)
    if new != old:
        path.write_text(new, encoding="utf-8")
        print(f"angepasst: {path.relative_to(root)}")


# ---------- Android: Manifest ----------
def manifest(t: str) -> str:
    t = re.sub(r'android:label="[^"]*"', 'android:label="EchoWP-Mail"', t, count=1)
    # Keine Android-Cloud-/ADB-Sicherung der App-Daten (Konten, Tokens)
    if "android:allowBackup" not in t:
        t = t.replace("<application", '<application\n        android:allowBackup="false"\n        android:fullBackupContent="false"', 1)
    # Push-Dienst (IMAP IDLE) als Vordergrunddienst vom Typ „remoteMessaging“
    if "id.flutter.flutter_background_service.BackgroundService" not in t:
        t = t.replace(
            "</application>",
            '    <service\n'
            '            android:name="id.flutter.flutter_background_service.BackgroundService"\n'
            '            android:foregroundServiceType="remoteMessaging" />\n'
            "    </application>",
            1,
        )
    # Knöpfe in Benachrichtigungen (Löschen / Als gelesen / Antworten)
    if "com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver" not in t:
        t = t.replace(
            "</application>",
            '    <receiver\n'
            '            android:exported="false"\n'
            '            android:name="com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver" />\n'
            "    </application>",
            1,
        )
    for perm in [
        "android.permission.INTERNET",
        "android.permission.POST_NOTIFICATIONS",
        "android.permission.FOREGROUND_SERVICE",
        "android.permission.FOREGROUND_SERVICE_REMOTE_MESSAGING",
        "android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
    ]:
        if perm not in t:
            t = t.replace("<application", f'<uses-permission android:name="{perm}"/>\n    <application', 1)
    return t


patch(root / "android/app/src/main/AndroidManifest.xml", manifest)


# ---------- Android: Symbol für die Statusleiste ----------
# Android zeigt das kleine Benachrichtigungssymbol nur als Maske (Alpha-Kanal). Das farbige
# App-Symbol (@mipmap/ic_launcher) wird dadurch zum schwarzen/grauen Viereck. Deshalb eigene
# weiße Silhouetten: ic_stat_echowp (Mail-Benachrichtigungen) und ic_bg_service_small
# (überschreibt das Symbol des Push-Dienstes). keep.xml schützt sie vor dem Ressourcen-Shrinker.
def copy_res():
    import shutil
    src = root / "tool/android_res"
    dst = root / "android/app/src/main/res"
    if not (root / "android").exists():
        print("übersprungen (kein android/): Statusleisten-Symbol")
        return
    if not dst.exists():
        raise SystemExit(f"Fehler: {dst} fehlt – Statusleisten-Symbol kann nicht kopiert werden")
    for f in src.rglob("*"):
        if f.is_file():
            target = dst / f.relative_to(src)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(f, target)
            print(f"kopiert: {target.relative_to(root)}")


copy_res()



# ---------- Android: Standard-Mail-Programm (mailto, Teilen, .eml/.msg/.ics/.vcf, webcal) ----------
INTENT_FILTERS = """
            <!-- EchoWP: Mail-Links (mailto) -->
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
            </intent-filter>
            <!-- EchoWP: „Teilen“ → neue Mail mit Anhang/Text -->
            <intent-filter>
                <action android:name="android.intent.action.SEND"/>
                <action android:name="android.intent.action.SEND_MULTIPLE"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="*/*"/>
            </intent-filter>
            <!-- EchoWP: Mail-, Kalender- und Kontaktdateien öffnen -->
            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="content"/>
                <data android:scheme="file"/>
                <data android:mimeType="message/rfc822"/>
                <data android:mimeType="application/vnd.ms-outlook"/>
                <data android:mimeType="application/mbox"/>
                <data android:mimeType="text/calendar"/>
                <data android:mimeType="text/x-vcalendar"/>
                <data android:mimeType="application/ics"/>
                <data android:mimeType="text/vcard"/>
                <data android:mimeType="text/x-vcard"/>
                <data android:mimeType="text/directory"/>
            </intent-filter>
            <!-- EchoWP: Kalender-Abos -->
            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="webcal"/>
                <data android:scheme="webcals"/>
            </intent-filter>
"""


def manifest_open(t: str) -> str:
    if "EchoWP: Mail-Links" in t:
        return t
    if "</activity>" not in t:
        raise SystemExit("Standard-Mail-Programm: </activity> fehlt im Manifest")
    return t.replace("</activity>", INTENT_FILTERS.lstrip("\n") + "        </activity>", 1)


patch(root / "android/app/src/main/AndroidManifest.xml", manifest_open)


# ---------- Android: Anhänge mit anderen Apps öffnen (FileProvider, Pfade in res/xml/echowp_file_paths.xml) ----------
def manifest_provider(t: str) -> str:
    if "EchoFileProvider" in t:
        return t
    return t.replace(
        "</application>",
        '    <provider\n'
        '            android:name="de.echowp.echowp_mail.EchoFileProvider"\n'
        '            android:authorities="${applicationId}.files"\n'
        '            android:exported="false"\n'
        '            android:grantUriPermissions="true">\n'
        '            <meta-data\n'
        '                android:name="android.support.FILE_PROVIDER_PATHS"\n'
        '                android:resource="@xml/echowp_file_paths" />\n'
        '        </provider>\n'
        "    </application>",
        1,
    )


patch(root / "android/app/src/main/AndroidManifest.xml", manifest_provider)

MAIN_ACTIVITY = """package de.echowp.echowp_mail

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import androidx.core.content.FileProvider

// EchoWP: eigener FileProvider (eigene Klasse, damit er nicht mit FileProvidern von Plugins kollidiert)
class EchoFileProvider : FileProvider()

// EchoWP: gibt mailto-Links, geteilte und geöffnete Dateien an Dart weiter (Kanal "echowp/open")
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pending: Map<String, Any?>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pending = describe(intent)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "echowp/open").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "initial") {
                    result.success(pending)
                    pending = null
                } else if (call.method == "view") {
                    // Anhang mit passender App öffnen (Datei liegt im Cache-Ordner „anhaenge“)
                    result.success(view(call.argument<String>("path"), call.argument<String>("mime")))
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val d = describe(intent) ?: return
        channel?.invokeMethod("open", d)
    }

    private fun view(path: String?, mime: String?): Boolean {
        if (path == null) return false
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.files", java.io.File(path))
            val i = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime ?: "*/*")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(i, null).apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            })
            true
        } catch (e: ActivityNotFoundException) {
            false
        } catch (e: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun describe(i: Intent?): Map<String, Any?>? {
        if (i == null) return null
        val action = i.action ?: return null
        if (action == Intent.ACTION_MAIN) return null
        val uris = ArrayList<Uri>()
        when (action) {
            Intent.ACTION_SEND -> {
                val u: Uri? = if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                              else i.getParcelableExtra(Intent.EXTRA_STREAM)
                if (u != null) uris.add(u)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val l: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= 33) i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                                         else i.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                if (l != null) uris.addAll(l)
            }
            Intent.ACTION_VIEW -> {
                val u = i.data
                if (u != null && u.scheme != "mailto" && u.scheme?.startsWith("webcal") != true) uris.add(u)
            }
        }
        val files = ArrayList<Map<String, Any?>>()
        for (u in uris) {
            try { read(u)?.let { files.add(it) } } catch (e: Exception) { }
        }
        return mapOf(
            "action" to action,
            "data" to i.dataString,
            "type" to i.type,
            "to" to i.getStringArrayExtra(Intent.EXTRA_EMAIL)?.toList(),
            "cc" to i.getStringArrayExtra(Intent.EXTRA_CC)?.toList(),
            "bcc" to i.getStringArrayExtra(Intent.EXTRA_BCC)?.toList(),
            "subject" to i.getStringExtra(Intent.EXTRA_SUBJECT),
            "text" to i.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString(),
            "files" to files
        )
    }

    private fun read(u: Uri): Map<String, Any?>? {
        var name: String? = null
        try {
            contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) name = c.getString(0)
            }
        } catch (e: Exception) { }
        val bytes = contentResolver.openInputStream(u)?.use { s ->
            val out = java.io.ByteArrayOutputStream()
            val buf = ByteArray(65536)
            var total = 0L
            while (true) {
                val n = s.read(buf)
                if (n < 0) break
                total += n
                if (total > 100L * 1024 * 1024) return null
                out.write(buf, 0, n)
            }
            out.toByteArray()
        } ?: return null
        return mapOf("name" to (name ?: u.lastPathSegment ?: "Datei"), "bytes" to bytes)
    }
}
"""


def write_main_activity():
    base = root / "android/app/src/main/kotlin/de/echowp/echowp_mail"
    if not (root / "android").exists():
        print("übersprungen (kein android/): MainActivity")
        return
    base.mkdir(parents=True, exist_ok=True)
    (base / "MainActivity.kt").write_text(MAIN_ACTIVITY, encoding="utf-8")
    # Eine evtl. vorhandene Java-Variante würde doppelt definieren
    java = root / "android/app/src/main/java/de/echowp/echowp_mail/MainActivity.java"
    if java.exists():
        java.unlink()
    print("geschrieben: MainActivity.kt (Standard-Mail-Programm)")


write_main_activity()

STORE = "../../keystore/echowp-release.jks"
PW = os.environ.get("ANDROID_KEYSTORE_PASSWORD", "")


# ---------- Android: Gradle (Kotlin DSL) ----------
def gradle_kts(t: str) -> str:
    if "isCoreLibraryDesugaringEnabled" not in t:
        t = t.replace("compileOptions {", "compileOptions {\n        isCoreLibraryDesugaringEnabled = true", 1)
    t = re.sub(r"minSdk\s*=\s*[^\n]+", "minSdk = 24", t)
    if 'create("release")' not in t:
        signing = (
            "    signingConfigs {\n"
            '        create("release") {\n'
            f'            storeFile = file("{STORE}")\n'
            f'            storePassword = "{PW}"\n'
            '            keyAlias = "echowp"\n'
            f'            keyPassword = "{PW}"\n'
            "        }\n"
            "    }\n\n"
        )
        t = re.sub(r"(\n\s*buildTypes\s*\{)", "\n" + signing.rstrip("\n") + r"\1", t, count=1)
    t = t.replace('signingConfigs.getByName("debug")', 'signingConfigs.getByName("release")')
    if "desugar_jdk_libs" not in t:
        t += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'
    # FileProvider für „Anhang öffnen“
    if "androidx.core:core" not in t:
        t += '\ndependencies {\n    implementation("androidx.core:core:1.13.1")\n}\n'
    return t


# ---------- Android: Gradle (Groovy, ältere Flutter-Versionen) ----------
def gradle_groovy(t: str) -> str:
    if "coreLibraryDesugaringEnabled" not in t:
        t = t.replace("compileOptions {", "compileOptions {\n        coreLibraryDesugaringEnabled true", 1)
    t = re.sub(r"minSdk(Version)?\s*=?\s*flutter\.minSdkVersion", "minSdkVersion 24", t)
    if "signingConfigs {" not in t:
        signing = (
            "    signingConfigs {\n"
            "        release {\n"
            f'            storeFile file("{STORE}")\n'
            f'            storePassword "{PW}"\n'
            '            keyAlias "echowp"\n'
            f'            keyPassword "{PW}"\n'
            "        }\n"
            "    }\n"
        )
        t = re.sub(r"(\n\s*buildTypes\s*\{)", "\n" + signing.rstrip("\n") + r"\1", t, count=1)
    t = t.replace("signingConfig = signingConfigs.debug", "signingConfig = signingConfigs.release")
    t = t.replace("signingConfig signingConfigs.debug", "signingConfig signingConfigs.release")
    if "desugar_jdk_libs" not in t:
        t += "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'\n}\n"
    if "androidx.core:core" not in t:
        t += "\ndependencies {\n    implementation 'androidx.core:core:1.13.1'\n}\n"
    return t


patch(root / "android/app/build.gradle.kts", gradle_kts)


# ---------- Android: alle Plugins gegen SDK 36 kompilieren (file_picker nutzt sonst 34) ----------
ROOT_KTS_BLOCK = """
subprojects {
    afterEvaluate {
        val androidExt = extensions.findByName("android")
        if (androidExt != null) {
            try {
                // Nur anheben (mind. 36), nie absenken – manche Plugins brauchen neuere SDKs
                val current = androidExt.javaClass.getMethod("getCompileSdkVersion").invoke(androidExt) as String?
                val level = current?.substringAfter("android-")?.toIntOrNull() ?: 0
                if (level < 36) {
                    androidExt.javaClass.getMethod("compileSdkVersion", Int::class.javaPrimitiveType).invoke(androidExt, 36)
                }
            } catch (e: Exception) {
                println("compileSdk-Anpassung übersprungen: " + project.name)
            }
        }
    }
}
"""


def root_kts(t: str) -> str:
    if "compileSdk-Anpassung" in t:
        return t
    marker = "subprojects {\n    project.evaluationDependsOn"
    if marker in t:
        return t.replace(marker, ROOT_KTS_BLOCK.lstrip("\n") + "\n" + marker, 1)
    return ROOT_KTS_BLOCK + "\n" + t


patch(root / "android/build.gradle.kts", root_kts)
patch(root / "android/app/build.gradle", gradle_groovy)

# ---------- Windows: neuere MSVC-Versionen brechen sonst beim Benachrichtigungs-Plugin ab ----------
def win_cmake(t: str) -> str:
    define = "add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)"
    if define not in t:
        t = re.sub(r"(project\([^\n]*\)\n)", r"\1" + define + "\n", t, count=1)
    return t


patch(root / "windows/CMakeLists.txt", win_cmake)

# ---------- Windows: Fenstertitel ----------
patch(root / "windows/runner/main.cpp", lambda t: t.replace('L"echowp_mail"', 'L"EchoWP-Mail"'))
patch(
    root / "windows/runner/Runner.rc",
    lambda t: t.replace('"FileDescription", "echowp_mail"', '"FileDescription", "EchoWP-Mail"').replace(
        '"ProductName", "echowp_mail"', '"ProductName", "EchoWP-Mail"'
    ),
)
# ---------- Windows: Dateien per Drag & Drop (WM_DROPFILES → Kanal "echowp/drop") ----------
def need(t: str, anchor: str, what: str) -> None:
    if anchor not in t:
        raise SystemExit(f"Drag & Drop: Ankerstelle fehlt in {what}: {anchor!r}")


def win_window_h(t: str) -> str:
    if "drop_channel_" in t:
        return t
    need(t, "#include <flutter/flutter_view_controller.h>", "flutter_window.h")
    need(t, "std::unique_ptr<flutter::FlutterViewController> flutter_controller_;", "flutter_window.h")
    t = t.replace(
        "#include <flutter/flutter_view_controller.h>",
        "#include <flutter/flutter_view_controller.h>\n#include <flutter/method_channel.h>\n#include <flutter/encodable_value.h>",
        1,
    )
    return t.replace(
        "std::unique_ptr<flutter::FlutterViewController> flutter_controller_;",
        "std::unique_ptr<flutter::FlutterViewController> flutter_controller_;\n\n"
        "  // Kanal für per Drag & Drop abgelegte Dateien\n"
        "  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> drop_channel_;",
        1,
    )


DROP_HANDLER = """  // Dateien aus dem Explorer ins Fenster gezogen → Pfade (UTF-8) an Dart melden
  if (message == WM_DROPFILES) {
    HDROP drop = reinterpret_cast<HDROP>(wparam);
    flutter::EncodableList files;
    const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    for (UINT i = 0; i < count; ++i) {
      const UINT len = DragQueryFileW(drop, i, nullptr, 0);
      if (len == 0) continue;
      std::wstring path(len + 1, L'\\0');
      DragQueryFileW(drop, i, path.data(), len + 1);
      path.resize(len);
      const int size = WideCharToMultiByte(CP_UTF8, 0, path.c_str(), static_cast<int>(len), nullptr, 0, nullptr, nullptr);
      std::string utf8(size, '\\0');
      WideCharToMultiByte(CP_UTF8, 0, path.c_str(), static_cast<int>(len), utf8.data(), size, nullptr, nullptr);
      files.push_back(flutter::EncodableValue(utf8));
    }
    DragFinish(drop);
    if (drop_channel_ && !files.empty()) {
      drop_channel_->InvokeMethod("files", std::make_unique<flutter::EncodableValue>(files));
    }
    return 0;
  }

"""


def win_window_cpp(t: str) -> str:
    if "echowp/drop" in t:
        return t
    for a in ['#include "flutter_window.h"', "RegisterPlugins(flutter_controller_->engine());",
              "  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);",
              "    flutter_controller_ = nullptr;"]:
        need(t, a, "flutter_window.cpp")
    t = t.replace(
        '#include "flutter_window.h"',
        '#include "flutter_window.h"\n\n#include <shellapi.h>\n#include <string>\n\n#include <flutter/standard_method_codec.h>',
        1,
    )
    t = t.replace(
        "RegisterPlugins(flutter_controller_->engine());",
        "RegisterPlugins(flutter_controller_->engine());\n"
        "  drop_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(\n"
        '      flutter_controller_->engine()->messenger(), "echowp/drop",\n'
        "      &flutter::StandardMethodCodec::GetInstance());\n"
        "  DragAcceptFiles(GetHandle(), TRUE);",
        1,
    )
    t = t.replace("    flutter_controller_ = nullptr;", "    drop_channel_ = nullptr;\n    flutter_controller_ = nullptr;", 1)
    return t.replace(
        "  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);",
        DROP_HANDLER + "  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);",
        1,
    )


patch(root / "windows/runner/flutter_window.h", win_window_h)
patch(root / "windows/runner/flutter_window.cpp", win_window_cpp)

# ---------- Windows: Rechtschreibprüfung (ISpellChecker) → Kanal "echowp/spell" ----------
import shutil

_win_runner = root / "windows/runner"
if _win_runner.exists():
    for _f in ("spell_checker.h", "spell_checker.cpp"):
        shutil.copyfile(root / "tool/windows" / _f, _win_runner / _f)
        print(f"kopiert: windows/runner/{_f}")


def win_runner_cmake(t: str) -> str:
    if "spell_checker.cpp" in t:
        return t
    need(t, '"flutter_window.cpp"', "runner/CMakeLists.txt")
    return t.replace('"flutter_window.cpp"', '"flutter_window.cpp"\n  "spell_checker.cpp"', 1)


def win_spell_h(t: str) -> str:
    if "spell_channel_" in t:
        return t
    need(t, "drop_channel_;", "flutter_window.h")
    return t.replace(
        "drop_channel_;",
        "drop_channel_;\n\n  // Kanal für die Windows-Rechtschreibprüfung\n"
        "  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> spell_channel_;",
        1,
    )


def win_spell_cpp(t: str) -> str:
    if "CreateSpellCheckChannel" in t:
        return t
    for a in ['#include <flutter/standard_method_codec.h>', "DragAcceptFiles(GetHandle(), TRUE);",
              "    drop_channel_ = nullptr;"]:
        need(t, a, "flutter_window.cpp")
    t = t.replace('#include <flutter/standard_method_codec.h>',
                  '#include <flutter/standard_method_codec.h>\n\n#include "spell_checker.h"', 1)
    t = t.replace("DragAcceptFiles(GetHandle(), TRUE);",
                  "DragAcceptFiles(GetHandle(), TRUE);\n"
                  "  spell_channel_ = CreateSpellCheckChannel(flutter_controller_->engine()->messenger());", 1)
    return t.replace("    drop_channel_ = nullptr;", "    spell_channel_ = nullptr;\n    drop_channel_ = nullptr;", 1)


patch(root / "windows/runner/CMakeLists.txt", win_runner_cmake)
patch(root / "windows/runner/flutter_window.h", win_spell_h)
patch(root / "windows/runner/flutter_window.cpp", win_spell_cpp)


# ---------- Windows: Standard-Mail-Programm (ein Fenster; Links/Dateien an das laufende Programm) ----------
SINGLE_INSTANCE = """
  // EchoWP: Läuft das Programm schon, Link/Datei dorthin geben (Standard-Mail-Programm).
  // Ausnahme: "--mail-window <datei>" = eigenes Fenster für eine Mail (Doppelklick in der Liste).
  const bool mail_window = !command_line_arguments.empty() && command_line_arguments[0] == "--mail-window";
  if (!command_line_arguments.empty() && !mail_window) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"EchoWP-Mail");
    if (existing) {
      std::string joined;
      for (const auto& a : command_line_arguments) {
        joined += a;
        joined.push_back('\\n');
      }
      COPYDATASTRUCT cds;
      cds.dwData = 0xEC40;
      cds.cbData = static_cast<DWORD>(joined.size());
      cds.lpData = const_cast<char*>(joined.c_str());
      DWORD_PTR result = 0;
      ::SendMessageTimeoutW(existing, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&cds), SMTO_ABORTIFHUNG, 5000, &result);
      if (::IsIconic(existing)) ::ShowWindow(existing, SW_RESTORE);
      ::SetForegroundWindow(existing);
      ::CoUninitialize();
      return EXIT_SUCCESS;
    }
  }
"""


MAIL_WINDOW_PLACE = """
  // EchoWP: Mail-Fenster gleich beim Anlegen mittig über das Hauptfenster legen, höchstens so groß
  // wie dieses. Früher verschob/verkleinerte Dart das Fenster nach dem ersten Bild – dann blieb es
  // weiß, bis ein anderes Fenster angeklickt wurde (nur wenn das Hauptfenster nicht maximiert war).
  Win32Window::Point mail_origin(origin.x, origin.y);
  Win32Window::Size mail_size(960, 820);
  if (mail_window) {
    HWND main_hwnd = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"EchoWP-Mail");
    RECT r;
    if (main_hwnd && !::IsIconic(main_hwnd) && ::GetWindowRect(main_hwnd, &r)) {
      HMONITOR monitor = ::MonitorFromWindow(main_hwnd, MONITOR_DEFAULTTONEAREST);
      const double scale = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
      const LONG mw = r.right - r.left, mh = r.bottom - r.top;
      const LONG w = (std::max)((std::min)(static_cast<LONG>(960 * scale), mw), static_cast<LONG>(400 * scale));
      const LONG h = (std::max)((std::min)(static_cast<LONG>(820 * scale), mh), static_cast<LONG>(300 * scale));
      const LONG x = (std::max)(0L, r.left + (mw - w) / 2);
      const LONG y = (std::max)(0L, r.top + (mh - h) / 2);
      mail_origin = Win32Window::Point(static_cast<unsigned int>(x / scale), static_cast<unsigned int>(y / scale));
      mail_size = Win32Window::Size(static_cast<unsigned int>(w / scale), static_cast<unsigned int>(h / scale));
    }
  }
"""


def win_main_single(t: str) -> str:
    if "EchoWP: Läuft das Programm schon" in t:
        return t
    anchor = "project.set_dart_entrypoint_arguments(std::move(command_line_arguments));"
    need(t, anchor, "main.cpp")
    create = 'window.Create(L"EchoWP-Mail", origin, size)'
    need(t, create, "main.cpp")
    t = t.replace("  " + anchor, SINGLE_INSTANCE.lstrip("\n") + "\n  " + anchor, 1)
    need(t, "#include <windows.h>", "main.cpp")
    t = t.replace("#include <windows.h>", "#include <windows.h>\n\n#include <algorithm>", 1)
    need(t, "  if (!" + create, "main.cpp")
    t = t.replace("  if (!" + create, MAIL_WINDOW_PLACE.lstrip("\n") + "  if (!" + create, 1)
    # Mail-Fenster: eigener Titel (das Hauptfenster wird über den Titel „EchoWP-Mail“ gefunden),
    # Lage und Größe schon beim Anlegen (siehe MAIL_WINDOW_PLACE)
    return t.replace(
        create,
        'window.Create(mail_window ? L"EchoWP-Mail \\u2013 Mail" : L"EchoWP-Mail",\n'
        "                     mail_window ? mail_origin : origin, mail_window ? mail_size : size)",
        1,
    )


OPEN_HANDLER = """  // EchoWP: zweiter Start mit Link/Datei → Kanal "echowp/open", Methode "args"
  if (message == WM_COPYDATA) {
    auto* cds = reinterpret_cast<COPYDATASTRUCT*>(lparam);
    if (cds != nullptr && cds->dwData == 0xEC40 && open_channel_ && cds->lpData != nullptr) {
      std::string joined(static_cast<const char*>(cds->lpData), cds->cbData);
      flutter::EncodableList args;
      size_t start = 0;
      while (start < joined.size()) {
        size_t end = joined.find('\\n', start);
        if (end == std::string::npos) end = joined.size();
        if (end > start) args.push_back(flutter::EncodableValue(joined.substr(start, end - start)));
        start = end + 1;
      }
      open_channel_->InvokeMethod("args", std::make_unique<flutter::EncodableValue>(args));
      return TRUE;
    }
  }

"""


def win_open_h(t: str) -> str:
    if "open_channel_" in t:
        return t
    need(t, "drop_channel_;", "flutter_window.h")
    return t.replace(
        "drop_channel_;",
        "drop_channel_;\n\n  // Kanal für Links/Dateien eines zweiten Programmstarts\n"
        "  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> open_channel_;",
        1,
    )


def win_open_cpp(t: str) -> str:
    if "echowp/open" in t:
        return t
    for a in ["DragAcceptFiles(GetHandle(), TRUE);", "    drop_channel_ = nullptr;",
              "  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);"]:
        need(t, a, "flutter_window.cpp")
    t = t.replace(
        "DragAcceptFiles(GetHandle(), TRUE);",
        "DragAcceptFiles(GetHandle(), TRUE);\n"
        "  open_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(\n"
        '      flutter_controller_->engine()->messenger(), "echowp/open",\n'
        "      &flutter::StandardMethodCodec::GetInstance());",
        1,
    )
    t = t.replace("    drop_channel_ = nullptr;", "    open_channel_ = nullptr;\n    drop_channel_ = nullptr;", 1)
    return t.replace(
        "  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);",
        OPEN_HANDLER + "  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);",
        1,
    )


patch(root / "windows/runner/main.cpp", win_main_single)
patch(root / "windows/runner/flutter_window.h", win_open_h)
patch(root / "windows/runner/flutter_window.cpp", win_open_cpp)

print("Plattform-Anpassungen abgeschlossen.")
