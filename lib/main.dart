import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ============================================================
// Farben und Konstanten
// ============================================================

const kBlaugrau = Color(0xFF7A9CA3);
const kCard = Color(0xFF12181A);
const kCardInner = Color(0xFF1E2A2D);
const kHint = Color(0xFF0C1112);
const kTrack = Color(0xFF243033);
const kBorder = Color(0xFF2C3A3D);
const kTextSoft = Color(0xFFC9D3D5);
const kTextDim = Color(0xFF8E9A9D);
const kOnAccent = Color(0xFF0A0F10);
const kSelected = Color(0xFF2A3A3E);
const kWarn = Color(0xFFE0A86A);

const kDeviceName = 'Schlafmaske';
const kUuidAlarm = 'abcdef03-1234-5678-1234-56789abcdef0';
const kUuidTimer = 'abcdef04-1234-5678-1234-56789abcdef0';
const kUuidBattery = 'abcdef06-1234-5678-1234-56789abcdef0';
/// Ab Firmware v5: "L|A" – Laden (0 kein Kabel, 1 lädt, 2 voll) | Wecker (0 keiner, 1 gestellt, 2 Licht läuft)
const kUuidStatus = 'abcdef07-1234-5678-1234-56789abcdef0';
/// Ab Firmware v6: eigener Name der Maske (lesen/schreiben, max. 20 Byte)
const kUuidName = 'abcdef08-1234-5678-1234-56789abcdef0';
const kMaxNameBytes = 20;
/// Ab Firmware v8: Firmware-Version (z. B. "v8")
const kUuidVersion = 'abcdef09-1234-5678-1234-56789abcdef0';

/// Ab dieser Firmware-Version (v9): Bluetooth 120 s, Weckzeit am Ende der 20 Lichtminuten,
/// danach 5 s voll und 20 s abdunkeln.
const kFwV9 = 9;

/// Die Maske schaltet Bluetooth 120 s (bis v8: 60 s) nach der Verbindung ab. Die App rechnet
/// ab dem Verbinden etwas knapper.
const kBleWindowSecondsOld = 55;
const kBleWindowSecondsV9 = 115;

/// Der Bluetooth-Countdown erscheint erst in den letzten 20 Sekunden.
const kBleCountdownSeconds = 20;

/// Vorlauf des Sonnenaufgangs vor der Weckzeit ("wach um"):
/// ab v9 20 min (10 min heller, 10 min voll – die Weckzeit ist das Ende), bis v8 19 min.
const kLeadMinutesOld = 19;
const kLeadMinutesV9 = 20;

/// Firmware-Nummer aus dem Text der Maske ("v9" → 9). Alte Firmware ohne Versions-Kanal → 0.
int fwNumber(String? v) => int.tryParse(RegExp(r'^v(\d+)').firstMatch(v ?? '')?.group(1) ?? '') ?? 0;

/// Jeder Wecker braucht mindestens 20 min Vorlauf (Timer ab 20 min; Uhrzeit sonst morgen).
const kMinLeadMinutes = 20;

/// Ab hier warnt die App: vor der Nacht laden.
const kLowBattery = 25;

/// Nach einer Trennung kurz warten, bevor wieder gesucht wird. Ältere Firmware wirbt beim
/// Abschalten noch einmal kurz – ein sofortiger Verbindungsversuch kann sie dann abstürzen lassen.
const kReconnectPause = Duration(seconds: 5);

const _systemChannel = MethodChannel('somnus/system');
const _alarmChannel = MethodChannel('somnus/alarm');

/// Gespeicherte Wecker bzw. Timer je Maske
const kMaxPresets = 5;

/// Sprache der App: 'de' oder 'en' (Umschalter oben neben der Hilfe, gespeichert als 'appLang').
/// Ohne gespeicherte Wahl: Deutsch, wenn das Handy auf Deutsch steht, sonst Englisch.
String appLang = 'de';

/// Text in der gewählten Sprache.
String L(String de, String en) => appLang == 'en' ? en : de;

Future<void> loadAppLanguage() async {
  final p = await SharedPreferences.getInstance();
  final saved = p.getString('appLang');
  appLang = saved ?? (WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'de' ? 'de' : 'en');
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  loadAppLanguage().then((_) => SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]).then((_) {
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.black,
      systemNavigationBarColor: Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
    ));
    runApp(MyApp());
  }));
}

class MyApp extends StatelessWidget {
  MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Somnus',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Colors.black,
        colorScheme: ColorScheme.dark(
          primary: kBlaugrau,
          onPrimary: kOnAccent,
          surface: kCard,
          onSurface: Colors.white,
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: Colors.white,
          contentTextStyle: TextStyle(color: Colors.black, fontSize: 15),
          behavior: SnackBarBehavior.floating,
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: kCard,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          titleTextStyle: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w600),
          contentTextStyle: TextStyle(color: kTextSoft, fontSize: 15, height: 1.4),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: kBlaugrau),
        ),
      ),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: [Locale('de', ''), Locale('en', '')],
      locale: Locale(appLang, ''),
      home: HomePage(),
    );
  }
}

// ============================================================
// Gespeicherter Lichtwecker einer Maske
// (gleiche Schlüssel wie in früheren Versionen, damit nichts verloren geht)
// ============================================================

class AlarmInfo {
  final String? wakeTime; // "HH:mm"
  final DateTime? wakeAt;
  final int? timerMinutes;
  final DateTime? timerStart;

  AlarmInfo({this.wakeTime, this.wakeAt, this.timerMinutes, this.timerStart});

  bool get hasWake => wakeTime != null;
  bool get hasTimer => timerMinutes != null && timerStart != null;
  bool get isEmpty => !hasWake && !hasTimer;
  DateTime? get timerEnd => hasTimer ? timerStart!.add(Duration(minutes: timerMinutes!)) : null;

  static Future<AlarmInfo> load(String id) async {
    final p = await SharedPreferences.getInstance();
    await _migrateToWakeMeaning(p, id);
    final wake = p.getString('lastWakeTime_$id');
    final wakeTs = p.getInt('wakeTimestamp_$id');
    final minutes = p.getInt('lastTimerMinutes_$id');
    final start = p.getInt('timerStartTime_$id');
    return AlarmInfo(
      wakeTime: wake,
      wakeAt: (wake != null && wakeTs != null) ? DateTime.fromMillisecondsSinceEpoch(wakeTs) : null,
      timerMinutes: (wake == null) ? minutes : null,
      timerStart: (wake == null && start != null) ? DateTime.fromMillisecondsSinceEpoch(start) : null,
    );
  }

  /// Bis Version 1.0.2 (Build 13) meinte die gespeicherte Zeit den Beginn des Sonnenaufgangs.
  /// Seitdem meint sie den Zeitpunkt, zu dem man wach ist (19 min später). Alte Werte
  /// werden einmalig umgerechnet, damit die Anzeige zur Maske passt.
  static Future<void> _migrateToWakeMeaning(SharedPreferences p, String id) async {
    if (p.getBool('alarmWakeMeaning_$id') ?? false) return;
    final wake = p.getString('lastWakeTime_$id');
    final wakeTs = p.getInt('wakeTimestamp_$id');
    final minutes = p.getInt('lastTimerMinutes_$id');
    if (wake != null) {
      final parts = wake.split(':');
      final h = int.tryParse(parts[0]);
      final m = parts.length > 1 ? int.tryParse(parts[1]) : null;
      if (h != null && m != null) {
        final total = (h * 60 + m + kLeadMinutesOld) % (24 * 60);
        await p.setString('lastWakeTime_$id', '${_two(total ~/ 60)}:${_two(total % 60)}');
      }
      if (wakeTs != null) {
        await p.setInt('wakeTimestamp_$id', wakeTs + kLeadMinutesOld * 60000);
      }
    } else if (minutes != null) {
      await p.setInt('lastTimerMinutes_$id', minutes + kLeadMinutesOld);
    }
    await p.setBool('alarmWakeMeaning_$id', true);
  }

  static Future<AlarmInfo> saveWake(String id, DateTime wakeAt) async {
    final p = await SharedPreferences.getInstance();
    final text = '${_two(wakeAt.hour)}:${_two(wakeAt.minute)}';
    await p.setBool('alarmWakeMeaning_$id', true);
    await p.setString('lastWakeTime_$id', text);
    await p.setInt('wakeTimestamp_$id', wakeAt.millisecondsSinceEpoch);
    await p.remove('lastTimerMinutes_$id');
    await p.remove('timerStartTime_$id');
    return AlarmInfo(wakeTime: text, wakeAt: wakeAt);
  }

  static Future<AlarmInfo> saveTimer(String id, int minutes, DateTime start) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('alarmWakeMeaning_$id', true);
    await p.setInt('lastTimerMinutes_$id', minutes);
    await p.setInt('timerStartTime_$id', start.millisecondsSinceEpoch);
    await p.remove('lastWakeTime_$id');
    await p.remove('wakeTimestamp_$id');
    return AlarmInfo(timerMinutes: minutes, timerStart: start);
  }

  static Future<void> clear(String id) async {
    final p = await SharedPreferences.getInstance();
    for (final k in ['lastWakeTime_', 'wakeTimestamp_', 'lastTimerMinutes_', 'timerStartTime_', 'wakeTimeExpired_']) {
      await p.remove('$k$id');
    }
  }
}

String _two(int v) => v.toString().padLeft(2, '0');

String formatHm(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m min';
  if (m == 0) return '$h h';
  return '$h h $m min';
}

String formatCountdown(Duration d) {
  final h = d.inHours;
  final m = _two(d.inMinutes.remainder(60));
  final s = _two(d.inSeconds.remainder(60));
  return '$h:$m:$s';
}

/// Weckzeit ("wach um"): heute, wenn noch mindestens 20 min Vorlauf bleiben, sonst morgen.
DateTime nextWake(int hour, int minute, DateTime now) {
  // Verglichen werden volle Minuten (wie bei jedem Wecker): um 17:00 ist 17:20 noch heute möglich.
  final nowMinute = DateTime(now.year, now.month, now.day, now.hour, now.minute);
  var t = DateTime(now.year, now.month, now.day, hour, minute);
  if (t.difference(nowMinute) < Duration(minutes: kMinLeadMinutes)) {
    t = DateTime(now.year, now.month, now.day + 1, hour, minute);
  }
  return t;
}

bool isSameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Text, den die Firmware für eine Weckzeit erwartet: "HH:MM:SS|HH:MM" (aktuelle Uhrzeit | Startzeit).
/// Die Firmware rechnet daraus nur den Abstand bis zum Start. Wir schicken deshalb eine
/// "aktuelle Uhrzeit", die genau den echten Abstand ergibt – so stimmt es auch über eine
/// Sommer-/Winterzeit-Umstellung hinweg und immer passend zu "heute"/"morgen" in der App.
String wakePayload(DateTime start, DateTime now) {
  var delta = start.difference(now).inSeconds;
  if (delta < 1) delta = 1;
  if (delta > 86399) delta = 86399; // die RTC kann höchstens 24 h vorausplanen
  final startSec = start.hour * 3600 + start.minute * 60;
  final cur = ((startSec - delta) % 86400 + 86400) % 86400;
  return '${_two(cur ~/ 3600)}:${_two((cur % 3600) ~/ 60)}:${_two(cur % 60)}|${_two(start.hour)}:${_two(start.minute)}';
}

// ============================================================
// Handywecker: iOS ab 26 über AlarmKit (klingelt wie ein Wecker, auch lautlos),
// Android über die Uhr-App. Wird nach dem Stellen des Lichtweckers mitgestellt,
// wenn der Schalter "Handywecker mitstellen" an ist.
// ============================================================

class PhoneAlarm {
  static bool? _supported;

  static Future<bool> supported() async {
    if (_supported != null) return _supported!;
    try {
      _supported = await _alarmChannel.invokeMethod<bool>('supported') ?? false;
    } catch (_) {
      _supported = false;
    }
    return _supported!;
  }

  /// iOS fragt beim ersten Mal nach der Erlaubnis; Android braucht keine.
  static Future<bool> authorize() async {
    try {
      return await _alarmChannel.invokeMethod<bool>('authorize') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> enabled() async =>
      (await SharedPreferences.getInstance()).getBool('phoneAlarmEnabled') ?? false;

  static Future<void> setEnabled(bool on) async =>
      (await SharedPreferences.getInstance()).setBool('phoneAlarmEnabled', on);

  /// Nach dem Stellen des Lichtweckers: Handywecker stellen (Schalter an) bzw. den alten
  /// entfernen (Schalter aus). Liefert einen kurzen Zusatz für die Meldung.
  static Future<String> afterLightAlarm(String maskId, DateTime at, {required bool isTimer, required int minutes}) async {
    if (!await supported()) return '';
    if (!await enabled()) return cancel(maskId);
    final p = await SharedPreferences.getInstance();
    final text = isTimer ? 'Timer' : '${_two(at.hour)}:${_two(at.minute)}';
    try {
      if (Platform.isIOS) {
        await _cancelIos(p, maskId);
        final r = await _alarmChannel.invokeMapMethod<String, dynamic>('set', {
          'time': at.millisecondsSinceEpoch,
          'title': isTimer ? L('Somnus · Timer abgelaufen', 'Somnus · Timer finished') : L('Somnus · Zeit aufzustehen', 'Somnus · Time to wake up'),
          'stop': L('Stopp', 'Stop'),
        });
        if (r?['ok'] == true && r?['id'] is String) {
          await p.setString('phoneAlarmId_$maskId', r!['id'] as String);
          await p.setInt('phoneAlarmAt_$maskId', at.millisecondsSinceEpoch);
          return L(' · Handywecker gestellt', ' · Phone alarm set');
        }
        if (r?['error'] == 'denied') return L(' · Handywecker nicht erlaubt (Einstellungen › Somnus)', ' · Phone alarm not allowed (Settings › Somnus)');
        return L(' · Handywecker konnte nicht gestellt werden', ' · Phone alarm could not be set');
      }
      // Android: Die Uhr-App übernimmt den Wecker. Löschen kann die App ihn dort nicht.
      final old = _pendingAndroid(p, maskId);
      final ok = isTimer
          ? await _alarmChannel.invokeMethod<bool>('setTimer', {'seconds': minutes * 60, 'message': 'Somnus'})
          : await _alarmChannel.invokeMethod<bool>('setAlarm', {'hour': at.hour, 'minute': at.minute, 'message': 'Somnus'});
      if (ok != true) return L(' · Handywecker konnte nicht gestellt werden', ' · Phone alarm could not be set');
      await p.setString('phoneAlarmText_$maskId', text);
      await p.setInt('phoneAlarmAt_$maskId', at.millisecondsSinceEpoch);
      if (old != null && (old != text || isTimer)) return L(' · Handywecker gestellt – den alten ($old) bitte in der Uhr-App löschen', ' · Phone alarm set – please delete the old one ($old) in the Clock app');
      return L(' · Handywecker gestellt', ' · Phone alarm set');
    } catch (e) {
      debugPrint('Handywecker fehlgeschlagen: $e');
      return L(' · Handywecker konnte nicht gestellt werden', ' · Phone alarm could not be set');
    }
  }

  /// Handywecker der Maske entfernen (iOS) bzw. daran erinnern (Android).
  static Future<String> cancel(String maskId) async {
    if (!await supported()) return '';
    final p = await SharedPreferences.getInstance();
    try {
      if (Platform.isIOS) {
        final had = p.getString('phoneAlarmId_$maskId') != null && _isFuture(p, maskId);
        await _cancelIos(p, maskId);
        return had ? L(' · Handywecker entfernt', ' · Phone alarm removed') : '';
      }
      final old = _pendingAndroid(p, maskId);
      await p.remove('phoneAlarmText_$maskId');
      await p.remove('phoneAlarmAt_$maskId');
      return old != null ? L(' · Handywecker ($old) bitte in der Uhr-App löschen', ' · Please delete the phone alarm ($old) in the Clock app') : '';
    } catch (_) {
      return '';
    }
  }

  /// Wurde für genau diesen Zeitpunkt ein Handywecker gestellt?
  static Future<bool> isSetFor(String maskId, DateTime at) async {
    final p = await SharedPreferences.getInstance();
    return p.getInt('phoneAlarmAt_$maskId') == at.millisecondsSinceEpoch;
  }

  static bool _isFuture(SharedPreferences p, String maskId) {
    final at = p.getInt('phoneAlarmAt_$maskId');
    return at != null && DateTime.fromMillisecondsSinceEpoch(at).isAfter(DateTime.now());
  }

  static String? _pendingAndroid(SharedPreferences p, String maskId) =>
      _isFuture(p, maskId) ? p.getString('phoneAlarmText_$maskId') : null;

  static Future<void> _cancelIos(SharedPreferences p, String maskId) async {
    final old = p.getString('phoneAlarmId_$maskId');
    if (old != null) {
      try {
        await _alarmChannel.invokeMethod('cancel', old);
      } catch (_) {}
    }
    await p.remove('phoneAlarmId_$maskId');
    await p.remove('phoneAlarmAt_$maskId');
  }
}

// ============================================================
// Anzeige "Lichtwecker gestellt" außerhalb der App – mit oder ohne Handywecker:
// Android: laufende Mitteilung beim Herunterwischen (mit Countdown beim Timer).
// iPhone: stille Mitteilung (kein Ton, kein Banner) in Mitteilungszentrale und Sperrbildschirm.
// Bewusst keine Live-Aktivität: die verschwindet nach 8 h (Entscheidung Nutzer).
// ============================================================

class StatusNotice {
  /// Feste Nummer je Maske (String.hashCode ändert sich zwischen App-Starts).
  static int _noticeId(String maskId) {
    var h = 17;
    for (final c in maskId.codeUnits) {
      h = (h * 31 + c) & 0x3fffffff;
    }
    return h;
  }

  static Future<void> show(String maskId, String maskName, AlarmInfo info) async {
    final at = info.hasWake ? info.wakeAt : info.timerEnd;
    if (at == null || !at.isAfter(DateTime.now())) return cancel(maskId);
    final phone = await PhoneAlarm.isSetFor(maskId, at);
    final hm = '${_two(at.hour)}:${_two(at.minute)}';
    // Ohne "morgen": die Mitteilung bleibt über Mitternacht stehen und wäre dann falsch.
    final title = info.hasWake ? L('Lichtwecker $hm', 'Light alarm $hm') : L('Timer · wach um $hm', 'Timer · awake at $hm');
    final text = phone ? L('Mit Handywecker', 'With phone alarm') : L('Lautlos – nur Licht', 'Silent – light only');
    try {
      await _alarmChannel.invokeMethod('showStatus', {
        'id': _noticeId(maskId),
        'title': title,
        'text': text,
        'sub': maskName,
        'when': at.millisecondsSinceEpoch,
        'countdown': info.hasTimer,
        'empty': L('Kein Lichtwecker', 'No light alarm'),
        // Kurztexte für das Widget auf dem Sperrbildschirm (wenig Platz)
        'short': L('Wach $hm', 'Awake $hm'),
        'modeShort': phone ? L('Mit Handywecker', 'Phone alarm') : L('Lautlos', 'Silent'),
      });
    } catch (e) {
      debugPrint('Mitteilung fehlgeschlagen: $e');
    }
  }

  static Future<void> cancel(String maskId) async {
    try {
      await _alarmChannel.invokeMethod('cancelStatus', {
        'id': _noticeId(maskId),
        'empty': L('Kein Lichtwecker', 'No light alarm'),
      });
    } catch (_) {}
  }
}

// ============================================================
// Startseite (die einzige Seite)
// ============================================================

class HomePage extends StatefulWidget {
  HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  // Bekannte Masken (früher verbunden)
  List<String> knownIds = [];
  Map<String, String> knownNames = {};

  // Gerade gefundene Masken
  final Map<String, BluetoothDevice> found = {};

  // Verbindung
  BluetoothDevice? connected;
  BluetoothCharacteristic? alarmChar;
  BluetoothCharacteristic? timerChar;
  BluetoothCharacteristic? batteryChar;
  BluetoothCharacteristic? statusChar;
  BluetoothCharacteristic? nameChar;
  int? battery;
  int? chargeState; // 0 kein Kabel, 1 lädt, 2 voll; null = Firmware meldet es nicht
  int? maskAlarm; // 0 keiner, 1 gestellt, 2 Licht läuft; null = unbekannt
  DateTime lastWrite = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? pollTimer;
  bool polling = false;
  int pollCount = 0;
  DateTime? connectedAt;
  String? connectingId;
  bool userDisconnect = false;
  // Kopplung (Firmware ab v11): Verbindung klappt, aber danach lehnt die Maske ab
  int failedAfterConnect = 0;
  bool pairingHintShown = false;

  // Anzeige
  final Map<String, AlarmInfo> alarms = {};
  final Map<String, int> fwNum = {}; // Firmware-Nummer je Maske (0 = alt/unbekannt)

  bool _isV9(String? id) => (fwNum[id] ?? 0) >= kFwV9;
  int leadMinutes(String? id) => _isV9(id) ? kLeadMinutesV9 : kLeadMinutesOld;
  int bleWindowSeconds(String? id) => _isV9(id) ? kBleWindowSecondsV9 : kBleWindowSecondsOld;
  /// Wie lange das Licht nach der Weckzeit noch an ist (v9: 5 s + 20 s abdunkeln, bis v8: 1 min).
  Duration lightAfterWake(String? id) => _isV9(id) ? Duration(seconds: 25) : Duration(minutes: 1);
  int pageIndex = 0;
  int mode = 0; // 0 = Uhrzeit, 1 = Timer
  final PageController pageController = PageController();

  StreamSubscription<List<ScanResult>>? scanSub;
  StreamSubscription<BluetoothConnectionState>? connSub;
  StreamSubscription<List<int>>? batterySub;
  Timer? ticker;
  Timer? rescanTimer;
  bool appVisible = true;
  bool requirementDialogOpen = false;
  bool requirementsOk = true;
  DateTime scanPausedUntil = DateTime.fromMillisecondsSinceEpoch(0);
  int androidSdk = 0; // 0 = unbekannt bzw. kein Android

  // ---------------- Lebenszyklus ----------------

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    scanSub = FlutterBluePlus.scanResults.listen(_onScanResults);
    ticker = Timer.periodic(Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _init();
  }

  Future<void> _init() async {
    await _loadKnownDevices();
    _showIntroIfFirstStart();
    await _checkRequirements();
    _startScanLoop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    scanSub?.cancel();
    connSub?.cancel();
    batterySub?.cancel();
    ticker?.cancel();
    pollTimer?.cancel();
    rescanTimer?.cancel();
    pageController.dispose();
    FlutterBluePlus.stopScan();
    connected?.disconnect();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      appVisible = true;
      _checkRequirements().then((_) => _startScanLoop());
    } else if (state == AppLifecycleState.paused) {
      appVisible = false;
      rescanTimer?.cancel();
      FlutterBluePlus.stopScan();
    }
  }

  // ---------------- Bekannte Masken ----------------

  Future<void> _loadKnownDevices() async {
    final p = await SharedPreferences.getInstance();
    knownIds = p.getStringList('storedDevices') ?? [];
    final nameMap = p.getString('deviceNameMap');
    if (nameMap != null) {
      knownNames = Map<String, String>.from(jsonDecode(nameMap));
    }
    for (final id in knownIds) {
      alarms[id] = await AlarmInfo.load(id);
      fwNum[id] = fwNumber(p.getString('fwVersion_$id'));
      StatusNotice.show(id, maskLabel(id), alarms[id]!);
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveKnownDevices() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('storedDevices', knownIds);
    await p.setString('deviceNameMap', jsonEncode(knownNames));
  }

  /// Alle Masken für die Karte: bekannte zuerst, dann neu gefundene.
  List<String> get maskIds {
    final ids = <String>[...knownIds];
    for (final id in found.keys) {
      if (!ids.contains(id)) ids.add(id);
    }
    return ids;
  }

  String? get selectedId {
    if (connected != null) return connected!.remoteId.str;
    final ids = maskIds;
    if (ids.isEmpty) return null;
    return ids[pageIndex.clamp(0, ids.length - 1).toInt()];
  }

  String maskLabel(String id) {
    final custom = knownNames[id];
    if (custom != null && custom.isNotEmpty && custom != kDeviceName) return custom;
    if (maskIds.length <= 1) return kDeviceName;
    final short = id.replaceAll(RegExp('[^A-Za-z0-9]'), '');
    final tail = short.length >= 4 ? short.substring(short.length - 4) : short;
    return '$kDeviceName · ${tail.toUpperCase()}';
  }

  /// Name abgleichen: Wurde in der App umbenannt, während die Maske nicht verbunden war,
  /// wird der Name jetzt an die Maske geschickt; sonst gilt der Name aus der Maske.
  /// Ohne Namens-Kanal (ältere Firmware) bleibt der Name nur in der App.
  Future<void> _syncName(String id, BluetoothCharacteristic? c) async {
    if (c == null) return;
    final p = await SharedPreferences.getInstance();
    final pending = p.getString('pendingName_$id');
    try {
      if (pending != null) {
        await c.write(utf8.encode(pending));
        await p.remove('pendingName_$id');
        knownNames[id] = pending.isEmpty ? kDeviceName : pending;
      } else {
        final v = utf8.decode(await c.read(), allowMalformed: true).trim();
        knownNames[id] = v.isEmpty ? kDeviceName : v;
      }
      await _saveKnownDevices();
    } catch (e) {
      debugPrint('Name abgleichen fehlgeschlagen: $e');
    }
  }

  /// Firmware-Version merken (für die Anzeige im Masken-Menü, auch ohne Verbindung).
  /// Ältere Firmware ohne Versions-Kanal: "v7 oder älter".
  Future<void> _readFirmwareVersion(String id, BluetoothCharacteristic? c) async {
    var version = 'v7 oder älter';
    if (c != null) {
      try {
        final v = utf8.decode(await c.read(), allowMalformed: true).trim();
        if (v.isNotEmpty) version = v;
      } catch (e) {
        debugPrint('Firmware-Version lesen fehlgeschlagen: $e');
      }
    }
    final p = await SharedPreferences.getInstance();
    await p.setString('fwVersion_$id', version);
    fwNum[id] = fwNumber(version);
  }

  Future<void> _maskMenu(String id) async {
    final p = await SharedPreferences.getInstance();
    final fw = p.getString('fwVersion_$id');
    if (!mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (c) => Container(
        decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        padding: EdgeInsets.fromLTRB(12, 12, 12, 16 + MediaQuery.of(c).padding.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 5,
              decoration: BoxDecoration(color: kBorder, borderRadius: BorderRadius.circular(3)),
            ),
            SizedBox(height: 12),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                children: [
                  Text(maskLabel(id),
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Colors.white)),
                  SizedBox(height: 2),
                  Text(L('(Firmware ${fw ?? 'unbekannt'})', '(Firmware ${fw == 'v7 oder älter' ? 'v7 or older' : (fw ?? 'unknown')})'), style: TextStyle(fontSize: 12, color: kTextDim)),
                ],
              ),
            ),
            ListTile(
              leading: Icon(Icons.edit_outlined, color: kBlaugrau),
              title: Text(L('Umbenennen', 'Rename'), style: TextStyle(color: Colors.white, fontSize: 16)),
              onTap: () => Navigator.pop(c, 'rename'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: kBlaugrau),
              title: Text(L('Aus der App entfernen', 'Remove from app'), style: TextStyle(color: Colors.white, fontSize: 16)),
              onTap: () => Navigator.pop(c, 'forget'),
            ),
          ],
        ),
      ),
    );
    if (choice == 'rename') await _renameMask(id);
    if (choice == 'forget') await _forgetMask(id);
  }

  Future<void> _renameMask(String id) async {
    final current = knownNames[id];
    final ctrl = TextEditingController(text: (current == null || current == kDeviceName) ? '' : current);
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L('Maske umbenennen', 'Rename mask')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: Colors.white),
          cursorColor: kBlaugrau,
          inputFormatters: [_Utf8LengthFormatter(kMaxNameBytes)],
          decoration: InputDecoration(
            hintText: kDeviceName,
            hintStyle: TextStyle(color: kTextDim),
            helperText: L('Leer lassen für „Schlafmaske“', 'Leave empty for “Schlafmaske”'),
            helperStyle: TextStyle(color: kTextDim),
            enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: kBorder)),
            focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: kBlaugrau)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(L('Abbrechen', 'Cancel'))),
          TextButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: Text(L('Speichern', 'Save'))),
        ],
      ),
    );
    ctrl.dispose();
    if (result == null) return;

    setState(() => knownNames[id] = result.isEmpty ? kDeviceName : result);
    await _saveKnownDevices();

    final isThis = connected?.remoteId.str == id;
    final c = isThis ? nameChar : null;
    if (c != null) {
      try {
        await c.write(utf8.encode(result));
        _snack(L('✓ Name in der Maske gespeichert', '✓ Name saved in the mask'));
        return;
      } catch (e) {
        debugPrint('Name senden fehlgeschlagen: $e');
      }
    }
    if (isThis && nameChar == null) {
      // Ältere Firmware ohne Namens-Kanal: Name nur in dieser App
      _snack(L('✓ Name gespeichert (nur in dieser App)', '✓ Name saved (this app only)'));
      return;
    }
    // Nicht verbunden: beim nächsten Verbinden an die Maske schicken
    final p = await SharedPreferences.getInstance();
    await p.setString('pendingName_$id', result);
    _snack(L('✓ Name gespeichert – wird beim nächsten Verbinden an die Maske übertragen', '✓ Name saved – it will be sent to the mask on the next connection'));
  }

  Future<void> _forgetMask(String id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L('Maske entfernen?', 'Remove mask?')),
        content: Text(L('Die Maske wird aus der App entfernt. Du kannst sie jederzeit wieder verbinden.', 'The mask will be removed from the app. You can connect it again at any time.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(L('Abbrechen', 'Cancel'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(L('Entfernen', 'Remove'))),
        ],
      ),
    );
    if (ok != true) return;
    if (connected?.remoteId.str == id) await _disconnect(byUser: true);
    knownIds.remove(id);
    knownNames.remove(id);
    alarms.remove(id);
    await AlarmInfo.clear(id);
    StatusNotice.cancel(id);
    await PhoneAlarm.cancel(id);
    await _saveKnownDevices();
    if (!mounted) return;
    setState(() => pageIndex = 0);
    if (pageController.hasClients) pageController.jumpToPage(0);
  }

  // ---------------- Suchen und automatisch verbinden ----------------

  void _startScanLoop() {
    rescanTimer?.cancel();
    if (!appVisible || connected != null || connectingId != null || !requirementsOk) return;
    final wait = scanPausedUntil.difference(DateTime.now());
    if (wait > Duration.zero) {
      rescanTimer = Timer(wait, _startScanLoop);
      return;
    }
    _scanOnce();
  }

  Future<void> _scanOnce() async {
    try {
      if (!FlutterBluePlus.isScanningNow) {
        // Bewusst ohne Namensfilter beim Scannen (der Name steht beim ESP32 nicht
        // immer im ersten Werbepaket) – gefiltert wird in _onScanResults.
        await FlutterBluePlus.startScan(timeout: Duration(seconds: 4));
      }
    } catch (e) {
      debugPrint('Scan fehlgeschlagen: $e');
    }
    // Nach dem Scan erneut suchen, solange keine Maske verbunden ist.
    rescanTimer?.cancel();
    rescanTimer = Timer(Duration(seconds: 5), () {
      if (connected == null && connectingId == null) _startScanLoop();
    });
  }

  void _onScanResults(List<ScanResult> results) {
    if (!mounted) return;
    var changed = false;
    for (final r in results) {
      final name = r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName;
      if (name != kDeviceName) continue;
      final id = r.device.remoteId.str;
      if (!found.containsKey(id)) {
        found[id] = r.device;
        changed = true;
      }
    }
    if (changed) setState(() {});
    _maybeAutoConnect();
  }

  void _maybeAutoConnect() {
    if (connected != null || connectingId != null) return;
    final id = selectedId;
    if (id != null && found.containsKey(id)) {
      _connect(found[id]!);
      return;
    }
    // Ausgewählte Maske nicht in Reichweite: irgendeine bekannte Maske, sonst die erste gefundene.
    for (final kid in knownIds) {
      if (found.containsKey(kid)) {
        _connect(found[kid]!);
        return;
      }
    }
    if (knownIds.isEmpty && found.isNotEmpty) {
      _connect(found.values.first);
    }
  }

  Future<void> _connect(BluetoothDevice device) async {
    final id = device.remoteId.str;
    setState(() => connectingId = id);
    rescanTimer?.cancel();
    var linked = false;
    try {
      await FlutterBluePlus.stopScan();
      await device.connect(timeout: Duration(seconds: 6));
      linked = true;
      final services = await device.discoverServices();

      BluetoothCharacteristic? a, t, b, st, nm, ver;
      for (final s in services) {
        for (final c in s.characteristics) {
          final u = c.uuid.toString().toLowerCase();
          if (u == kUuidAlarm) a = c;
          if (u == kUuidTimer) t = c;
          if (u == kUuidBattery) b = c;
          if (u == kUuidStatus) st = c;
          if (u == kUuidName) nm = c;
          if (u == kUuidVersion) ver = c;
        }
      }
      if (a == null || t == null) throw Exception('Charakteristiken nicht gefunden');

      if (!knownIds.contains(id)) knownIds.add(id);
      knownNames.putIfAbsent(id, () => kDeviceName);
      await _syncName(id, nm);
      await _readFirmwareVersion(id, ver);
      await _saveKnownDevices();
      alarms[id] = await AlarmInfo.load(id);

      connSub?.cancel();
      connSub = device.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected) _onDisconnected();
      });

      if (!mounted) return;
      setState(() {
        connected = device;
        alarmChar = a;
        timerChar = t;
        batteryChar = b;
        statusChar = st;
        nameChar = nm;
        chargeState = null;
        maskAlarm = null;
        battery = null;
        connectedAt = DateTime.now();
        connectingId = null;
        userDisconnect = false;
        final ids = maskIds;
        pageIndex = ids.indexOf(id).clamp(0, ids.length - 1).toInt();
        final info = alarms[id];
        if (info != null && info.hasTimer && !info.hasWake) mode = 1;
        if (info != null && info.hasWake) mode = 0;
      });
      if (pageController.hasClients) pageController.jumpToPage(pageIndex);
      failedAfterConnect = 0;
      pairingHintShown = false;
      await _readBattery();
      _startPolling();
    } catch (e) {
      debugPrint('Verbindung fehlgeschlagen: $e');
      try {
        await device.disconnect();
      } catch (_) {}
      found.remove(id);
      scanPausedUntil = DateTime.now().add(kReconnectPause);
      // Verbunden, aber gleich wieder getrennt: Die Maske nimmt dieses Handy nicht an
      // (nicht gekoppelt oder alte Kopplung nach dem Löschen an der Maske).
      if (linked) failedAfterConnect++;
      final showHint = failedAfterConnect >= 2 && !pairingHintShown;
      if (showHint) {
        pairingHintShown = true;
        scanPausedUntil = DateTime.now().add(Duration(seconds: 20));
      }
      if (!mounted) return;
      setState(() => connectingId = null);
      if (showHint) _showPairingHint();
      _startScanLoop();
    }
  }

  Future<void> _readBattery() async {
    final c = batteryChar;
    if (c == null) return;
    // Erst lesen: Benachrichtigungen kann die Firmware nicht vollständig (es fehlt der
    // passende Bluetooth-Eintrag), ein Fehler dort darf das Lesen nicht verhindern.
    try {
      final v = await c.read();
      _onBatteryValue(v);
    } catch (e) {
      debugPrint('Akku lesen fehlgeschlagen: $e');
    }
    try {
      batterySub?.cancel();
      batterySub = c.onValueReceived.listen(_onBatteryValue);
      await c.setNotifyValue(true);
    } catch (e) {
      debugPrint('Akku-Benachrichtigungen nicht verfügbar: $e');
    }
  }

  /// Während der Verbindung regelmäßig Status (jede Sekunde) und Akku (alle 2 s) lesen.
  void _startPolling() {
    pollTimer?.cancel();
    pollCount = 0;
    _pollOnce();
    pollTimer = Timer.periodic(Duration(seconds: 1), (_) => _pollOnce());
  }

  Future<void> _pollOnce() async {
    if (polling || connected == null) return;
    polling = true;
    try {
      final st = statusChar;
      if (st != null) {
        final v = await st.read();
        _onStatusValue(v);
      }
      pollCount++;
      final b = batteryChar;
      if (b != null && pollCount % 2 == 0) {
        _onBatteryValue(await b.read());
      }
    } catch (e) {
      debugPrint('Status lesen fehlgeschlagen: $e');
    } finally {
      polling = false;
    }
  }

  void _onStatusValue(List<int> value) {
    if (value.isEmpty || !mounted) return;
    final parts = utf8.decode(value).trim().split('|');
    if (parts.length != 2) return;
    final l = int.tryParse(parts[0]);
    final a = int.tryParse(parts[1]);
    if (l == null || a == null) return;
    setState(() {
      chargeState = l;
      maskAlarm = a;
    });
    // Abgleich: Meldet die Maske "kein Wecker", die App zeigt aber noch einen an
    // (z. B. Lichtsequenz per Taster abgebrochen), wird er hier gelöscht.
    // Kurz nach dem eigenen Senden wird nicht abgeglichen.
    final id = selectedId;
    if (a == 0 && id != null && DateTime.now().difference(lastWrite) > Duration(seconds: 3)) {
      final info = alarms[id];
      if (info != null && !info.isEmpty) {
        AlarmInfo.clear(id);
        StatusNotice.cancel(id);
        setState(() => alarms[id] = AlarmInfo());
        // An der Maske beendet (z. B. Doppelklick während des Lichts): Handywecker ebenfalls entfernen,
        // sonst klingelt er noch, obwohl der Wecker abgebrochen wurde.
        PhoneAlarm.cancel(id).then((note) {
          if (mounted && note.isNotEmpty) _snack(L('Wecker an der Maske beendet$note', 'Alarm ended on the mask$note'));
        });
      }
    }
  }

  void _onBatteryValue(List<int> value) {
    if (value.isEmpty) return;
    final p = int.tryParse(utf8.decode(value).trim());
    if (p != null && mounted) setState(() => battery = p);
  }

  Future<void> _toggleLanguage() async {
    HapticFeedback.selectionClick();
    setState(() => appLang = appLang == 'en' ? 'de' : 'en');
    final p = await SharedPreferences.getInstance();
    await p.setString('appLang', appLang);
    // Mitteilung (und Widget) in der neuen Sprache neu schreiben
    for (final id in knownIds) {
      final info = alarms[id];
      if (info != null) StatusNotice.show(id, maskLabel(id), info);
    }
  }

  void _showPairingHint() {
    final iphone = Platform.isIOS;
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L('Maske nimmt dieses Handy nicht an', 'The mask does not accept this phone')),
        content: SingleChildScrollView(
          child: Text(
            L('Die Maske verbindet sich nur mit gekoppelten Handys.\n\n'
            'Neues Handy: Maske einschalten (zweimal schnell aufs Logo), Logo loslassen und dann '
            '5 Sekunden gedrückt halten, bis die Maske langsam blinkt. Danach „Koppeln“ bestätigen.\n\n'
            'Wurden an der Maske alle Kopplungen gelöscht? Dann zuerst die alte Kopplung am Handy entfernen: '
            '${iphone ? 'Einstellungen › Bluetooth › „Schlafmaske“ › ⓘ › „Dieses Gerät ignorieren“.' : 'Einstellungen › Bluetooth › „Schlafmaske“ › Entkoppeln.'}', 'The mask only connects to paired phones.\n\nNew phone: switch on the mask (quickly press the logo twice), release the logo, then hold it for 5 seconds until the mask blinks slowly. Then confirm “Pair”.\n\nWere all pairings deleted on the mask? Then first remove the old pairing on the phone: ${iphone ? 'Settings › Bluetooth › “Schlafmaske” › ⓘ › “Forget This Device”.' : 'Settings › Bluetooth › “Schlafmaske” › Unpair.'}'),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(L('OK', 'OK')))],
      ),
    );
  }

  void _onDisconnected() {
    if (connected == null) return;
    final byUser = userDisconnect;
    connSub?.cancel();
    batterySub?.cancel();
    pollTimer?.cancel();
    found.clear();
    scanPausedUntil = DateTime.now().add(kReconnectPause);
    if (!mounted) return;
    setState(() {
      connected = null;
      alarmChar = null;
      timerChar = null;
      batteryChar = null;
      statusChar = null;
      nameChar = null;
      chargeState = null;
      maskAlarm = null;
      connectedAt = null;
    });
    if (!byUser) {
      _snack(L('Verbindung beendet. Zum Ändern zweimal schnell aufs Logo der Maske drücken.', 'Connection ended. To make changes, quickly press the mask logo twice.'));
    }
    _startScanLoop();
  }

  Future<void> _disconnect({bool byUser = false}) async {
    userDisconnect = byUser;
    try {
      await connected?.disconnect();
    } catch (_) {}
  }

  // ---------------- Senden ----------------

  Future<void> _sendWake(int hour, int minute) async {
    final id = selectedId;
    final c = alarmChar;
    if (id == null || c == null || connected == null) {
      _snack(L('Nicht gespeichert – die Maske ist nicht mehr verbunden.', 'Not saved – the mask is no longer connected.'));
      return;
    }
    try {
      final now = DateTime.now();
      final wakeAt = nextWake(hour, minute, now);
      final start = wakeAt.subtract(Duration(minutes: leadMinutes(id)));
      lastWrite = DateTime.now();
      await c.write(utf8.encode(wakePayload(start, now)));
      final info = await AlarmInfo.saveWake(id, wakeAt);
      if (!mounted) return;
      setState(() => alarms[id] = info);
      final phone = await PhoneAlarm.afterLightAlarm(id, wakeAt, isTimer: false, minutes: 0);
      StatusNotice.show(id, maskLabel(id), info);
      final day = isSameDay(wakeAt, now) ? '' : L('morgen ', 'tomorrow ');
      _snack(L('✓ Weckzeit $day${info.wakeTime} gespeichert$phone${_batteryNote()}', '✓ Wake time $day${info.wakeTime} saved$phone${_batteryNote()}'));
      _showUsageHintOnce();
    } catch (e) {
      debugPrint('Weckzeit senden fehlgeschlagen: $e');
      _snack(L('Nicht gespeichert – bitte Maske neu starten und erneut versuchen.', 'Not saved – please restart the mask and try again.'));
    }
  }

  Future<void> _sendTimer(int minutes) async {
    final id = selectedId;
    final c = timerChar;
    if (id == null || c == null || connected == null) {
      _snack(L('Nicht gespeichert – die Maske ist nicht mehr verbunden.', 'Not saved – the mask is no longer connected.'));
      return;
    }
    if (minutes < kMinLeadMinutes) {
      _snack(L('Der Timer muss mindestens $kMinLeadMinutes Minuten lang sein.', 'The timer must be at least $kMinLeadMinutes minutes long.'));
      return;
    }
    try {
      // Die Maske startet den Sonnenaufgang nach (Timer − Vorlauf) min; nach Ablauf des Timers ist man wach.
      // Ab v9 heißt ein Timer von 20 min: Licht startet sofort.
      lastWrite = DateTime.now();
      await c.write(utf8.encode((minutes - leadMinutes(id)).toString()));
      final info = await AlarmInfo.saveTimer(id, minutes, DateTime.now());
      if (!mounted) return;
      setState(() => alarms[id] = info);
      final phone = await PhoneAlarm.afterLightAlarm(id, info.timerEnd!, isTimer: true, minutes: minutes);
      StatusNotice.show(id, maskLabel(id), info);
      _snack(L('✓ Timer ${formatHm(minutes)} gestartet$phone${_batteryNote()}', '✓ Timer ${formatHm(minutes)} started$phone${_batteryNote()}'));
      _showUsageHintOnce();
    } catch (e) {
      debugPrint('Timer senden fehlgeschlagen: $e');
      _snack(L('Nicht gespeichert – bitte Maske neu starten und erneut versuchen.', 'Not saved – please restart the mask and try again.'));
    }
  }

  Future<void> _clear() async {
    final id = selectedId;
    if (id == null || connected == null) {
      _snack(L('Nicht gelöscht – die Maske ist nicht mehr verbunden.', 'Not deleted – the mask is no longer connected.'));
      return;
    }
    try {
      lastWrite = DateTime.now();
      await alarmChar?.write(utf8.encode('CLEAR'));
      await timerChar?.write(utf8.encode('CLEAR'));
      await AlarmInfo.clear(id);
      if (!mounted) return;
      setState(() => alarms[id] = AlarmInfo());
      final phone = await PhoneAlarm.cancel(id);
      StatusNotice.cancel(id);
      _snack(L('Lichtwecker gelöscht$phone', 'Light alarm deleted$phone'));
    } catch (e) {
      debugPrint('Löschen fehlgeschlagen: $e');
      _snack(L('Nicht gelöscht – bitte Maske neu starten und erneut versuchen.', 'Not deleted – please restart the mask and try again.'));
    }
  }

  bool get charging => chargeState == 1 || chargeState == 2;

  bool get batteryLow => connected != null && battery != null && battery! < kLowBattery && !charging;

  String _batteryNote() => batteryLow ? L(' · Akku $battery % – bitte vor der Nacht laden', ' · Battery $battery % – please charge before tonight') : '';

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: Duration(seconds: text.length > 70 ? 7 : 4)));
  }

  // ---------------- Auswahl (Scroll-Rad) ----------------

  Future<void> _openPicker() async {
    final id = selectedId;
    if (id == null) return;
    final info = alarms[id] ?? AlarmInfo();
    final phone = await PhoneAlarm.supported();
    if (!mounted) return;
    if (mode == 0) {
      int h = 7, m = 0;
      if (info.wakeTime != null) {
        final parts = info.wakeTime!.split(':');
        h = int.tryParse(parts[0]) ?? 7;
        m = int.tryParse(parts[1]) ?? 0;
      }
      final r = await showModalBottomSheet<List<int>>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => TimeWheelSheet(
          isTimer: false,
          initialHour: h,
          initialMinute: m,
          maskId: id,
          phoneAlarmSupported: phone,
        ),
      );
      if (r != null) await _sendWake(r[0], r[1]);
    } else {
      var total = info.timerMinutes ?? 480;
      if (total < kMinLeadMinutes) total = kMinLeadMinutes;
      final r = await showModalBottomSheet<List<int>>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => TimeWheelSheet(
          isTimer: true,
          initialHour: total ~/ 60,
          initialMinute: total % 60,
          maskId: id,
          phoneAlarmSupported: phone,
        ),
      );
      if (r != null) await _sendTimer(r[0] * 60 + r[1]);
    }
  }

  // ---------------- Hinweise ----------------

  Future<void> _showIntroIfFirstStart() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool('appFirstStartShown') ?? false) return;
    await p.setBool('appFirstStartShown', true);
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L('Willkommen bei Somnus', 'Welcome to Somnus')),
        content: Text(
          L('1. Nimm die Maske auf Höhe des Logos zwischen Daumen und Zeigefinger und drück zweimal schnell '
          'auf das Logo.\n\n'
          '2. Die App findet die Maske und verbindet sich automatisch.\n\n'
          '3. Danach hast du etwa 2 Minuten Zeit, um Weckzeit oder Timer einzustellen. Kurz bevor die Maske '
          'Bluetooth abschaltet, zeigt die App einen Countdown.', '1. Hold the mask at the logo between thumb and index finger and quickly press the logo twice.\n\n2. The app finds the mask and connects automatically.\n\n3. You then have about 2 minutes to set a wake time or timer. Shortly before the mask turns off Bluetooth, the app shows a countdown.'),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(L('Verstanden', 'Got it')))],
      ),
    );
  }

  Future<void> _showUsageHintOnce() async {
    final p = await SharedPreferences.getInstance();
    // Neuer Schlüssel: Der Hinweis erscheint nach der Änderung des Lichtablaufs (Firmware v9)
    // auch bei allen, die die App schon kennen, noch einmal.
    if (p.getBool('usageHintShownV3') ?? false) return;
    await p.setBool('usageHintShownV3', true);
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L('So weckt dich die Maske', 'How the mask wakes you')),
        content: Text(
          L('Die eingestellte Zeit ist die Uhrzeit, zu der du wach bist.\n\n'
          'Der Sonnenaufgang beginnt 20 Minuten vorher: Die LEDs werden 10 Minuten lang langsam '
          'heller und leuchten dann 10 Minuten voll. Zu deiner Weckzeit wird das Licht wieder dunkler und geht aus.\n\n'
          'Für einen Ton-Wecker schalte beim Stellen „Handywecker mitstellen“ ein – '
          'oder stell deinen Wecker selbst auf deine Weckzeit.', 'The time you set is the time you\'re awake.\n\nThe sunrise starts 20 minutes earlier: the LEDs slowly get brighter for 10 minutes and then shine at full brightness for 10 minutes. At your wake time the light dims again and switches off.\n\nFor a sound alarm, turn on “Set phone alarm too” when setting – or set your own alarm to your wake time.'),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(L('Verstanden', 'Got it')))],
      ),
    );
  }

  // ---------------- Bluetooth / Standort prüfen ----------------

  /// Bis Android 11 braucht die Bluetooth-Suche Standort-Freigabe; ab Android 12 nicht mehr
  /// (dort reicht die Berechtigung "Geräte in der Nähe").
  Future<bool> _androidNeedsLocation() async {
    if (androidSdk == 0) {
      try {
        androidSdk = await _systemChannel.invokeMethod<int>('sdkInt') ?? 0;
      } catch (_) {
        androidSdk = 0;
      }
    }
    return androidSdk == 0 || androidSdk <= 30;
  }

  Future<void> _checkRequirements() async {
    BluetoothAdapterState adapter;
    try {
      // Auf iOS ist der erste Wert oft "unknown" – auf den echten Zustand warten.
      adapter = await FlutterBluePlus.adapterState
          .where((s) => s != BluetoothAdapterState.unknown)
          .first
          .timeout(Duration(seconds: 3));
    } catch (_) {
      adapter = FlutterBluePlus.adapterStateNow;
    }
    final btOn = adapter == BluetoothAdapterState.on;

    var locServiceOn = true;
    var locPermission = true;
    final needsLocation = Platform.isAndroid && await _androidNeedsLocation();
    if (needsLocation) {
      locServiceOn = await Geolocator.isLocationServiceEnabled();
      final perm = await Geolocator.checkPermission();
      locPermission = perm == LocationPermission.always || perm == LocationPermission.whileInUse;
    }

    requirementsOk = btOn && locServiceOn && locPermission;
    if (!mounted) return;
    setState(() {});

    if (requirementDialogOpen) {
      if (requirementsOk && Navigator.canPop(context)) Navigator.of(context).pop();
      return;
    }
    if (requirementsOk) return;

    requirementDialogOpen = true;
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: Text(L('Fast startklar', 'Almost ready')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _RequirementRow(ok: btOn, label: 'Bluetooth', hint: L('Bluetooth einschalten', 'Turn on Bluetooth')),
            if (needsLocation) ...[
              SizedBox(height: 10),
              _RequirementRow(ok: locServiceOn, label: L('Standort', 'Location'), hint: L('Standort einschalten', 'Turn on location')),
              SizedBox(height: 10),
              _RequirementRow(
                ok: locPermission,
                label: L('Standortberechtigung', 'Location permission'),
                hint: L('Somnus den Standortzugriff erlauben (nur für die Bluetooth-Suche)', 'Allow Somnus to access your location (only for the Bluetooth search)'),
              ),
            ],
          ],
        ),
        actions: [
          if (Platform.isAndroid)
            TextButton(
              onPressed: () async {
                Navigator.pop(c);
                if (!btOn) {
                  try {
                    await FlutterBluePlus.turnOn();
                  } catch (_) {}
                }
                if (!locServiceOn) await Geolocator.openLocationSettings();
                if (!locPermission) await Geolocator.requestPermission();
              },
              child: Text(L('Beheben', 'Fix')),
            )
          else
            TextButton(onPressed: () => Navigator.pop(c), child: Text(L('OK', 'OK'))),
        ],
      ),
    );
    requirementDialogOpen = false;
  }

  // ---------------- Oberfläche ----------------

  @override
  Widget build(BuildContext context) {
    final id = selectedId;
    final info = alarms[id ?? ''] ?? AlarmInfo();
    final isConnected = connected != null;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Somnus',
                        style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, letterSpacing: -0.5)),
                  ),
                  _CircleIconButton(
                    icon: Icons.help_outline,
                    label: L('Hilfe', 'Help'),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => InfoPage())),
                  ),
                  SizedBox(width: 8),
                  // Sprache wechseln: zeigt die aktuelle Sprache, Tipp wechselt zwischen Deutsch und Englisch
                  _CircleIconButton(
                    text: appLang == 'en' ? 'EN' : 'DE',
                    label: L('Sprache: Deutsch – tippen für Englisch', 'Language: English – tap for German'),
                    onTap: _toggleLanguage,
                  ),
                ],
              ),
              SizedBox(height: 20),
              _buildMaskCards(),
              SizedBox(height: 4),
              Expanded(child: _buildHero(info)),
              _ModeSwitch(
                mode: mode,
                onChanged: (m) => setState(() => mode = m),
              ),
              SizedBox(height: 16),
              _buildActions(info, isConnected),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMaskCards() {
    final ids = maskIds;
    if (ids.isEmpty) {
      return _MaskCard(
        title: kDeviceName,
        status: requirementsOk ? L('Suche …', 'Searching …') : L('Bluetooth ist aus', 'Bluetooth is off'),
        state: MaskState.searching,
        hint: L('Zweimal schnell aufs Logo der Maske drücken – die App verbindet sich automatisch.', 'Quickly press the mask logo twice – the app connects automatically.'),
      );
    }
    return Column(
      children: [
        AnimatedContainer(
          duration: Duration(milliseconds: 250),
          curve: Curves.easeOut,
          height: connected != null ? 110 + (_bleCountdownVisible ? 42 : 0) + (batteryLow ? 48 : 0) : 166,
          child: PageView.builder(
            controller: pageController,
            itemCount: ids.length,
            physics: connected != null ? NeverScrollableScrollPhysics() : PageScrollPhysics(),
            onPageChanged: (i) {
              setState(() => pageIndex = i);
              _maybeAutoConnect();
            },
            itemBuilder: (_, i) {
              final mid = ids[i];
              final isThis = connected?.remoteId.str == mid;
              final isConnecting = connectingId == mid;
              final elapsed = connectedAt == null ? 0 : DateTime.now().difference(connectedAt!).inSeconds;
              final window = bleWindowSeconds(mid);
              final left = (window - elapsed).clamp(0, window).toInt();
              return GestureDetector(
                onLongPress: knownIds.contains(mid) ? () => _maskMenu(mid) : null,
                child: _MaskCard(
                  title: maskLabel(mid),
                  status: isThis
                      ? (chargeState == 1
                          ? L('Verbunden · lädt', 'Connected · charging')
                          : chargeState == 2
                              ? L('Verbunden · voll geladen', 'Connected · fully charged')
                              : L('Verbunden', 'Connected'))
                      : isConnecting
                          ? L('Verbinde …', 'Connecting …')
                          : (requirementsOk ? L('Nicht verbunden · suche …', 'Not connected · searching …') : L('Bluetooth ist aus', 'Bluetooth is off')),
                  state: isThis
                      ? MaskState.connected
                      : isConnecting
                          ? MaskState.connecting
                          : MaskState.searching,
                  battery: isThis ? battery : null,
                  charging: isThis && charging,
                  bleLeft: isThis ? left : null,
                  lowBattery: isThis && batteryLow,
                  hint: isThis ? null : L('Zweimal schnell aufs Logo der Maske drücken – die App verbindet sich automatisch.', 'Quickly press the mask logo twice – the app connects automatically.'),
                ),
              );
            },
          ),
        ),
        if (ids.length > 1) ...[
          SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < ids.length; i++)
                AnimatedContainer(
                  duration: Duration(milliseconds: 200),
                  margin: EdgeInsets.symmetric(horizontal: 3),
                  width: i == pageIndex ? 18 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: i == pageIndex ? kBlaugrau : kBorder,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  /// Restzeit der Bluetooth-Verbindung; der Countdown ist nur in den letzten 20 s sichtbar.
  bool get _bleCountdownVisible {
    final c = connected;
    if (c == null || connectedAt == null) return false;
    final left = bleWindowSeconds(c.remoteId.str) - DateTime.now().difference(connectedAt!).inSeconds;
    return left <= kBleCountdownSeconds;
  }

  Widget _buildHero(AlarmInfo info) {
    final now = DateTime.now();
    String big;
    String sub;
    var dim = false;
    var active = false;

    if (info.hasWake) {
      big = info.wakeTime!;
      final at = info.wakeAt;
      if (at != null && now.isBefore(at)) {
        final left = at.difference(now);
        final inText = 'in ${formatHm((left.inSeconds / 60).ceil())}';
        sub = isSameDay(at, now) ? inText : L('morgen · $inText', 'tomorrow · $inText');
        active = true;
      } else {
        sub = L('Weckzeit abgelaufen', 'Wake time passed');
        dim = true;
      }
    } else if (info.hasTimer) {
      final end = info.timerEnd!;
      if (now.isBefore(end)) {
        big = formatCountdown(end.difference(now));
        sub = 'Timer · ${formatHm(info.timerMinutes!)}';
        active = true;
      } else {
        big = formatHm(info.timerMinutes!);
        sub = L('Timer abgelaufen', 'Timer finished');
        dim = true;
      }
    } else {
      big = '--:--';
      sub = L('Kein Lichtwecker gestellt', 'No light alarm set');
      dim = true;
    }

    // Läuft der Sonnenaufgang gerade? Verbunden: Die Maske meldet es selbst.
    // Ohne Verbindung: aus der gespeicherten Weckzeit errechnet (19 min vorher bis 1 min danach).
    final wakeMoment = info.hasWake ? info.wakeAt : info.timerEnd;
    final inLocalWindow = wakeMoment != null &&
        !now.isBefore(wakeMoment.subtract(Duration(minutes: leadMinutes(selectedId)))) &&
        now.isBefore(wakeMoment.add(lightAfterWake(selectedId)));
    final maskSaysLight = connected != null && maskAlarm == 2;
    final maskSaysNone = connected != null && maskAlarm == 0;
    if (info.isEmpty && connected != null && maskAlarm == 1) {
      // Wecker wurde z. B. von einem anderen Handy gestellt – die Uhrzeit kennt nur die Maske.
      sub = L('Auf der Maske ist ein Wecker gestellt', 'An alarm is set on the mask');
      dim = false;
    }
    if (maskSaysLight || (inLocalWindow && !maskSaysNone)) {
      sub = L('Sonnenaufgang läuft', 'Sunrise in progress');
      dim = false;
      if (info.hasTimer && wakeMoment != null && !now.isBefore(wakeMoment)) {
        big = '${_two(wakeMoment.hour)}:${_two(wakeMoment.minute)}';
        active = false;
      }
    }

    final isCountdown = info.hasTimer && active;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(L('LICHTWECKER', 'LIGHT ALARM'),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, letterSpacing: 2, color: kBlaugrau)),
        SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            big,
            style: TextStyle(
              fontSize: isCountdown ? 76 : 96,
              fontWeight: FontWeight.w300,
              letterSpacing: -3,
              height: 1.05,
              color: dim ? Color(0xFF5E6E72) : Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        SizedBox(height: 6),
        Text(sub, style: TextStyle(fontSize: 16, color: dim ? kTextDim : kTextSoft)),
      ],
    );
  }

  Widget _buildActions(AlarmInfo info, bool isConnected) {
    String label;
    if (!isConnected) {
      label = connectingId != null ? L('Verbinde …', 'Connecting …') : L('Warte auf Schlafmaske …', 'Waiting for the mask …');
    } else if (mode == 0) {
      label = info.hasWake ? L('Weckzeit ändern', 'Change wake time') : L('Weckzeit stellen', 'Set wake time');
    } else {
      label = info.hasTimer ? L('Timer ändern', 'Change timer') : L('Timer stellen', 'Set timer');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 56,
          child: isConnected
              ? FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: kBlaugrau,
                    foregroundColor: kOnAccent,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    textStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                  onPressed: _openPicker,
                  child: Text(label),
                )
              : OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: kTextDim,
                    disabledForegroundColor: kTextDim,
                    side: BorderSide(color: kBorder),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    textStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
                  ),
                  onPressed: null,
                  child: Text(label),
                ),
        ),
        SizedBox(
          height: 44,
          child: isConnected && (!info.isEmpty || maskAlarm == 1 || maskAlarm == 2)
              ? TextButton(
                  style: TextButton.styleFrom(foregroundColor: kTextDim, textStyle: TextStyle(fontSize: 15)),
                  onPressed: _clear,
                  child: Text(L('Lichtwecker löschen', 'Delete light alarm')),
                )
              : Center(
                  child: Text(
                    isConnected ? '' : L('Ändern geht nur, wenn die Maske verbunden ist', 'Changes are only possible while the mask is connected'),
                    style: TextStyle(fontSize: 13, color: kTextDim),
                  ),
                ),
        ),
      ],
    );
  }
}

// ============================================================
// Bausteine
// ============================================================

enum MaskState { connected, connecting, searching }

class _MaskCard extends StatelessWidget {
  final String title;
  final String status;
  final MaskState state;
  final int? battery;
  final bool charging;
  final int? bleLeft;
  final String? hint;
  final bool lowBattery;

  _MaskCard({
    required this.title,
    required this.status,
    required this.state,
    this.battery,
    this.charging = false,
    this.bleLeft,
    this.hint,
    this.lowBattery = false,
  });

  @override
  Widget build(BuildContext context) {
    final connected = state == MaskState.connected;
    return Container(
      padding: EdgeInsets.all(18),
      decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(22)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // Verbunden: Somnus-Logo; nicht verbunden: Mond
              connected
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.asset('assets/logo_card.png', width: 48, height: 48, semanticLabel: 'Somnus'),
                    )
                  : Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: Color(0xFF1A2224),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(Icons.bedtime_outlined, color: Color(0xFF5E6E72)),
                    ),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    SizedBox(height: 3),
                    Row(
                      children: [
                        if (connected) ...[
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: kBlaugrau, borderRadius: BorderRadius.circular(4)),
                          ),
                          SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(status,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14, color: connected ? kBlaugrau : kTextDim)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (connected && battery != null) _BatteryBadge(percent: battery!, charging: charging),
              if (!connected)
                SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: kBlaugrau, backgroundColor: kTrack),
                ),
            ],
          ),
          if (connected) ...[
            // Countdown erst in den letzten 20 s – vorher bewusst keine laufende Zeit (setzt sonst unter Druck)
            if (bleLeft != null && bleLeft! <= kBleCountdownSeconds) ...[
              SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: bleLeft! / kBleCountdownSeconds,
                  minHeight: 4,
                  color: kBlaugrau,
                  backgroundColor: kTrack,
                ),
              ),
              SizedBox(height: 8),
              Text(
                bleLeft! > 0 ? L('Bluetooth schaltet in $bleLeft s ab', 'Bluetooth turns off in $bleLeft s') : L('Bluetooth der Maske schaltet gleich ab', 'The mask\'s Bluetooth is turning off'),
                style: TextStyle(fontSize: 13, color: kTextDim),
              ),
            ],
            if (lowBattery) ...[
              SizedBox(height: 14),
              Container(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: kHint, borderRadius: BorderRadius.circular(14)),
                child: Row(
                  children: [
                    Icon(Icons.battery_alert, size: 20, color: kWarn),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(L('Akku niedrig – bitte vor der Nacht laden', 'Battery low – please charge before tonight'),
                          style: TextStyle(fontSize: 14, color: kTextSoft)),
                    ),
                  ],
                ),
              ),
            ],
          ] else if (hint != null)
            Container(
              margin: EdgeInsets.only(top: 14),
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: kHint, borderRadius: BorderRadius.circular(14)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 20, color: kBlaugrau),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(hint!, style: TextStyle(fontSize: 14, height: 1.4, color: kTextSoft)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _BatteryBadge extends StatelessWidget {
  final int percent;
  final bool charging;
  _BatteryBadge({required this.percent, this.charging = false});

  @override
  Widget build(BuildContext context) {
    IconData icon;
    if (charging) {
      icon = Icons.battery_charging_full;
    } else if (percent >= 90) {
      icon = Icons.battery_full;
    } else if (percent >= 60) {
      icon = Icons.battery_5_bar;
    } else if (percent >= 35) {
      icon = Icons.battery_3_bar;
    } else if (percent >= 15) {
      icon = Icons.battery_2_bar;
    } else {
      icon = Icons.battery_alert;
    }
    return Row(
      children: [
        RotatedBox(quarterTurns: 1, child: Icon(icon, size: 22, color: charging ? kBlaugrau : kTextSoft)),
        SizedBox(width: 4),
        Text('$percent %', style: TextStyle(fontSize: 15, color: kTextSoft)),
      ],
    );
  }
}

class _ModeSwitch extends StatelessWidget {
  final int mode;
  final ValueChanged<int> onChanged;
  _ModeSwitch({required this.mode, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Widget tab(String text, int value) {
      final sel = mode == value;
      return Expanded(
        child: Semantics(
          selected: sel,
          button: true,
          child: GestureDetector(
            onTap: () => onChanged(value),
            child: AnimatedContainer(
              duration: Duration(milliseconds: 180),
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: sel ? kSelected : Colors.transparent,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Text(text,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                    color: sel ? Colors.white : kTextDim,
                  )),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.all(4),
      decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [tab(L('Uhrzeit', 'Time'), 0), SizedBox(width: 4), tab('Timer', 1)]),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  final IconData? icon;
  final String? text;
  final String label;
  final VoidCallback onTap;
  _CircleIconButton({this.icon, this.text, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      child: Material(
        color: Color(0xFF141A1C),
        shape: CircleBorder(),
        child: InkWell(
          customBorder: CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: text != null
                ? Center(
                    child: Text(text!,
                        style: TextStyle(color: kBlaugrau, fontSize: 14, fontWeight: FontWeight.w700, letterSpacing: 0.5)))
                : Icon(icon, color: kBlaugrau, size: 22),
          ),
        ),
      ),
    );
  }
}

class _RequirementRow extends StatelessWidget {
  final bool ok;
  final String label;
  final String hint;
  _RequirementRow({required this.ok, required this.label, required this.hint});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(ok ? Icons.check_circle : Icons.cancel, color: ok ? kBlaugrau : Color(0xFFE07A5F), size: 22),
        SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: Colors.white, fontSize: 15)),
              if (!ok) Text(hint, style: TextStyle(color: kTextDim, fontSize: 13)),
            ],
          ),
        ),
      ],
    );
  }
}

// ============================================================
// Auswahl mit Scroll-Rad (Weckzeit oder Timer)
// ============================================================

class TimeWheelSheet extends StatefulWidget {
  final bool isTimer;
  final int initialHour;
  final int initialMinute;
  final String maskId;
  final bool phoneAlarmSupported;
  TimeWheelSheet({
    super.key,
    required this.isTimer,
    required this.initialHour,
    required this.initialMinute,
    required this.maskId,
    this.phoneAlarmSupported = false,
  });

  @override
  State<TimeWheelSheet> createState() => _TimeWheelSheetState();
}

class _TimeWheelSheetState extends State<TimeWheelSheet> {
  late int hour = widget.initialHour.clamp(0, 23).toInt();
  // Zuletzt bewusst gewählte Minute: Dreht man beim Timer kurz über 0 Stunden, bleibt sie erhalten.
  late int wantedMinute = widget.initialMinute.clamp(0, 59).toInt();
  late int minute = math.max(wantedMinute, minOffset);
  late final FixedExtentScrollController hCtrl = FixedExtentScrollController(initialItem: hour);
  late FixedExtentScrollController mCtrl = FixedExtentScrollController(initialItem: minute - minOffset);
  int minuteWheelGen = 0;

  List<int> presets = []; // Uhrzeit: Minuten ab Mitternacht; Timer: Dauer in Minuten
  bool phoneAlarm = false;
  bool phoneDenied = false;

  /// Timer mit 0 Stunden: Das Minutenrad beginnt bei 20 (kürzer geht nicht).
  int get minOffset => widget.isTimer && hour == 0 ? kMinLeadMinutes : 0;
  int get value => hour * 60 + minute;
  String get _presetKey => '${widget.isTimer ? 'presetTimers' : 'presetWakes'}_${widget.maskId}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final list = (p.getStringList(_presetKey) ?? []).map(int.tryParse).whereType<int>().toList()..sort();
    final on = p.getBool('phoneAlarmEnabled') ?? false;
    if (!mounted) return;
    setState(() {
      presets = list;
      phoneAlarm = on;
    });
  }

  @override
  void dispose() {
    hCtrl.dispose();
    mCtrl.dispose();
    super.dispose();
  }

  void _onHour(int h) {
    final before = minOffset;
    hour = h;
    if (minOffset != before) {
      minute = math.max(wantedMinute, minOffset);
      _newMinuteWheel();
    }
  }

  void _onMinute(int i) {
    minute = i + minOffset;
    wantedMinute = minute;
  }

  /// Das Minutenrad hat beim Timer je nach Stunde 40 oder 60 Einträge – dann wird es neu aufgebaut.
  void _newMinuteWheel() {
    final old = mCtrl;
    mCtrl = FixedExtentScrollController(initialItem: minute - minOffset);
    minuteWheelGen++;
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  // ---------------- Gemerkte Zeiten ----------------

  String _presetLabel(int v) => widget.isTimer ? formatHm(v) : '${_two(v ~/ 60)}:${_two(v % 60)}';

  void _applyPreset(int v) {
    setState(() {
      hour = v ~/ 60;
      wantedMinute = v % 60;
      minute = math.max(wantedMinute, minOffset);
      _newMinuteWheel();
    });
    final cur = hCtrl.selectedItem;
    hCtrl.jumpToItem(cur - (cur % 24) + hour);
  }

  Future<void> _savePresets() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_presetKey, presets.map((e) => '$e').toList());
  }

  void _addPreset() {
    if (presets.length >= kMaxPresets || presets.contains(value)) return;
    HapticFeedback.selectionClick();
    setState(() => presets = [...presets, value]..sort());
    _savePresets();
  }

  Future<void> _removePreset(int v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L('„${_presetLabel(v)}“ entfernen?', 'Remove “${_presetLabel(v)}”?')),
        content: Text(widget.isTimer ? L('Der gemerkte Timer wird gelöscht.', 'The saved timer will be deleted.') : L('Die gemerkte Weckzeit wird gelöscht.', 'The saved wake time will be deleted.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(L('Abbrechen', 'Cancel'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(L('Entfernen', 'Remove'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => presets = presets.where((e) => e != v).toList());
    _savePresets();
  }

  // ---------------- Handywecker ----------------

  Future<void> _togglePhone(bool on) async {
    if (on && !await PhoneAlarm.authorize()) {
      if (!mounted) return;
      setState(() {
        phoneAlarm = false;
        phoneDenied = true;
      });
      await PhoneAlarm.setEnabled(false);
      return;
    }
    if (!mounted) return;
    setState(() {
      phoneAlarm = on;
      phoneDenied = false;
    });
    await PhoneAlarm.setEnabled(on);
  }

  String get summary {
    final now = DateTime.now();
    if (widget.isTimer) {
      final total = hour * 60 + minute;
      if (total < kMinLeadMinutes) return L('Mindestens $kMinLeadMinutes Minuten', 'At least $kMinLeadMinutes minutes');
      final end = now.add(Duration(minutes: total));
      final day = isSameDay(end, now) ? '' : L('morgen ', 'tomorrow ');
      return L('Wach ${day}um ${_two(end.hour)}:${_two(end.minute)}', 'Awake ${day}at ${_two(end.hour)}:${_two(end.minute)}');
    }
    final at = nextWake(hour, minute, now);
    final inText = 'in ${formatHm((at.difference(now).inSeconds / 60).ceil())}';
    if (isSameDay(at, now)) return L('Heute · $inText', 'Today · $inText');
    // Für heute zu knapp (weniger als 20 min Vorlauf) oder Uhrzeit schon vorbei → morgen.
    final today = DateTime(now.year, now.month, now.day, hour, minute);
    if (today.isAfter(now)) {
      return L('Morgen – für heute zu knapp (mind. $kMinLeadMinutes Min. Vorlauf)', 'Tomorrow – too soon for today (min. $kMinLeadMinutes min lead time)');
    }
    return L('Morgen · $inText', 'Tomorrow · $inText');
  }

  Widget wheel(FixedExtentScrollController ctrl, int count, int offset, ValueChanged<int> onChanged, String unit,
      {Key? key}) {
    return Expanded(
      child: CupertinoPicker(
        key: key,
        scrollController: ctrl,
        itemExtent: 46,
        looping: true,
        selectionOverlay: SizedBox.shrink(),
        onSelectedItemChanged: (i) => setState(() => onChanged(i)),
        children: [
          for (var i = 0; i < count; i++)
            Center(
              child: Text(
                widget.isTimer ? '${i + offset} $unit' : _two(i + offset),
                style: TextStyle(fontSize: 26, color: Colors.white, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _presetRow() {
    final canAdd = presets.length < kMaxPresets && !presets.contains(value);
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final v in presets)
            _PresetChip(
              label: _presetLabel(v),
              selected: v == value,
              onTap: () => _applyPreset(v),
              onLongPress: () => _removePreset(v),
            ),
          if (canAdd) _PresetChip(label: L('Merken', 'Add'), icon: Icons.add, onTap: _addPreset),
        ],
      ),
    );
  }

  Widget _phoneRow() {
    return Container(
      padding: EdgeInsets.fromLTRB(14, 4, 8, 4),
      decoration: BoxDecoration(color: kCardInner, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.notifications_active_outlined, size: 20, color: kBlaugrau),
              SizedBox(width: 10),
              Expanded(
                child: Text(L('Handywecker mitstellen', 'Set phone alarm too'), style: TextStyle(fontSize: 15, color: Colors.white)),
              ),
              Switch(
                value: phoneAlarm,
                onChanged: _togglePhone,
                activeTrackColor: kBlaugrau,
                inactiveTrackColor: kTrack,
                thumbColor: WidgetStatePropertyAll(Colors.white),
                trackOutlineColor: WidgetStatePropertyAll(Colors.transparent),
              ),
            ],
          ),
          if (phoneDenied)
            Padding(
              padding: EdgeInsets.only(bottom: 8, right: 6),
              child: Text(L('Nicht erlaubt – in den Einstellungen unter Somnus „Wecker“ erlauben.', 'Not allowed – allow “Alarms” for Somnus in Settings.'),
                  style: TextStyle(fontSize: 13, color: kWarn)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final valid = !widget.isTimer || hour * 60 + minute >= kMinLeadMinutes;
    return Container(
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + MediaQuery.of(context).padding.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 5,
              decoration: BoxDecoration(color: kBorder, borderRadius: BorderRadius.circular(3)),
            ),
          ),
          SizedBox(height: 18),
          Text(widget.isTimer ? L('Timer wählen', 'Choose timer') : L('Weckzeit wählen', 'Choose wake time'),
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white)),
          SizedBox(height: 4),
          Text(
            widget.isTimer ? L('Nach dieser Zeit bist du wach.', 'After this time you\'re awake.') : L('Zu dieser Uhrzeit bist du wach.', 'At this time you\'re awake.'),
            style: TextStyle(fontSize: 14, color: kTextDim),
          ),
          SizedBox(height: 14),
          _presetRow(),
          SizedBox(height: 6),
          SizedBox(
            height: 210,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  height: 46,
                  decoration: BoxDecoration(color: kCardInner, borderRadius: BorderRadius.circular(12)),
                ),
                Row(
                  children: [
                    wheel(hCtrl, 24, 0, _onHour, 'h'),
                    if (!widget.isTimer)
                      Text(':', style: TextStyle(fontSize: 26, color: Colors.white)),
                    wheel(mCtrl, 60 - minOffset, minOffset, _onMinute, 'min', key: ValueKey(minuteWheelGen)),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: 8),
          Text(summary, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: kTextSoft)),
          if (widget.phoneAlarmSupported) ...[
            SizedBox(height: 14),
            _phoneRow(),
          ],
          SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 56,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: kTextSoft,
                      side: BorderSide(color: kBorder),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      textStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
                    ),
                    onPressed: () => Navigator.pop(context),
                    child: Text(L('Abbrechen', 'Cancel')),
                  ),
                ),
              ),
              SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 56,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: kBlaugrau,
                      foregroundColor: kOnAccent,
                      disabledBackgroundColor: kTrack,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      textStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                    ),
                    onPressed: valid ? () => Navigator.pop(context, [hour, minute]) : null,
                    child: Text(L('Speichern', 'Save')),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  _PresetChip({required this.label, required this.onTap, this.icon, this.selected = false, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final isAdd = icon != null;
    return Padding(
      padding: EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? kSelected : (isAdd ? Colors.transparent : kCardInner),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(19),
          side: BorderSide(color: selected ? kBlaugrau : (isAdd ? kBorder : Colors.transparent)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(19),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: isAdd ? 12 : 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isAdd) ...[Icon(icon, size: 18, color: kBlaugrau), SizedBox(width: 4)],
                Text(label,
                    style: TextStyle(
                      fontSize: 15,
                      color: isAdd ? kBlaugrau : Colors.white,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      fontFeatures: [FontFeature.tabularFigures()],
                    )),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// Hilfe
// ============================================================

class InfoPage extends StatelessWidget {
  InfoPage({super.key});

  static List<(String, String)> get _steps => [
    (
      L('Zweimal aufs Logo drücken', 'Press the logo twice'),
      L('Maske auf Höhe des Logos zwischen Daumen und Zeigefinger nehmen und zweimal schnell aufs Logo drücken. '
          'Die App verbindet sich automatisch.', 'Hold the mask at the logo between thumb and index finger and quickly press the logo twice. The app connects automatically.')
    ),
    (L('Weckzeit oder Timer einstellen', 'Set a wake time or timer'), L('Zeit am Rad wählen und speichern – sie geht direkt an die Maske.', 'Pick a time on the wheel and save – it goes straight to the mask.')),
    (L('Maske aufsetzen und schlafen', 'Put on the mask and sleep'), L('Zu deiner Weckzeit ist es hell.', 'At your wake time it\'s light.')),
  ];

  static List<(IconData, String, String)> get _faq => [
    (
      Icons.bluetooth,
      L('Verbinden und Bluetooth-Zeit', 'Connecting and Bluetooth time'),
      L('Nimm die Maske auf Höhe des Logos zwischen Daumen und Zeigefinger und drück zweimal schnell auf das Logo. '
          'Dann ist Bluetooth an, die App findet die Maske und verbindet sich automatisch.\n\n'
          'Ab der Verbindung hast du etwa 2 Minuten Zeit zum Einstellen. In den letzten 20 Sekunden zeigt die '
          'Masken-Karte einen Countdown, danach schaltet die Maske Bluetooth ab, um Akku zu sparen.\n\n'
          'Ein einzelner Druck – etwa wenn du nachts auf der Maske liegst – startet nichts.', 'Hold the mask at the logo between thumb and index finger and quickly press the logo twice. Bluetooth turns on, and the app finds the mask and connects automatically.\n\nOnce connected, you have about 2 minutes to make your settings. During the last 20 seconds the mask card shows a countdown; then the mask turns off Bluetooth to save battery.\n\nA single press – for example when you lie on the mask at night – starts nothing.')
    ),
    (
      Icons.alarm,
      L('Weckzeit und Timer', 'Wake time and timer'),
      L('Uhrzeit: die Uhrzeit, zu der du wach sein möchtest. Timer: nach dieser Dauer bist du wach.\n\n'
          'Jeder Wecker braucht mindestens 20 Minuten Vorlauf, damit der ganze Sonnenaufgang Platz hat. '
          'Ein Timer beginnt deshalb bei 20 Minuten – dann startet das Licht sofort. Liegt eine Weckzeit weniger als 20 Minuten entfernt, gilt sie '
          'für morgen – die App zeigt dann „morgen“ an.', 'Time: the time at which you want to be awake. Timer: after this duration you\'re awake.\n\nEvery alarm needs at least 20 minutes of lead time so the whole sunrise fits. A timer therefore starts at 20 minutes – then the light starts right away. If a wake time is less than 20 minutes away, it applies to tomorrow – the app then shows “tomorrow”.')
    ),
    (
      Icons.wb_twilight,
      L('So weckt dich das Licht', 'How the light wakes you'),
      L('Der Sonnenaufgang beginnt 20 Minuten vor deiner Weckzeit: Die LEDs werden 10 Minuten lang langsam '
          'heller und leuchten dann 10 Minuten voll. Zu deiner Weckzeit wird das Licht innerhalb von etwa '
          '20 Sekunden dunkler und geht aus.\n\n'
          'Für einen Ton-Wecker schalte beim Stellen „Handywecker mitstellen“ ein.', 'The sunrise starts 20 minutes before your wake time: the LEDs slowly get brighter for 10 minutes and then shine at full brightness for 10 minutes. At your wake time the light dims within about 20 seconds and switches off.\n\nFor a sound alarm, turn on “Set phone alarm too” when setting.')
    ),
    (
      Icons.link,
      L('Weiteres Handy koppeln', 'Pair another phone'),
      L('Die Maske verbindet sich nur mit gekoppelten Handys. Das erste Handy koppelt direkt – einfach „Koppeln“ '
          'bestätigen, die Maske blitzt zweimal.\n\nWeiteres Handy: Maske einschalten (zweimal schnell aufs Logo), '
          'Logo loslassen und dann 5 Sekunden gedrückt halten, bis die Maske langsam blinkt. Jetzt mit dem neuen '
          'Handy die App öffnen und „Koppeln“ bestätigen.\n\nAlle Kopplungen löschen (z. B. bei Weitergabe der Maske): '
          'Maske einschalten, Logo loslassen, dann 15 Sekunden halten, bis die Maske schnell blinkt. Danach am Handy '
          'die alte Kopplung entfernen – iPhone: Einstellungen › Bluetooth › „Schlafmaske“ › ⓘ › „Dieses Gerät '
          'ignorieren“; Android: Einstellungen › Bluetooth › „Schlafmaske“ › Entkoppeln.', 'The mask only connects to paired phones. The first phone pairs directly – just confirm “Pair”, and the mask flashes twice.\n\nAnother phone: switch on the mask (quickly press the logo twice), release the logo, then hold it for 5 seconds until the mask blinks slowly. Now open the app on the new phone and confirm “Pair”.\n\nDelete all pairings (e.g. when passing the mask on): switch on the mask, release the logo, then hold it for 15 seconds until the mask blinks quickly. Then remove the old pairing on the phone – iPhone: Settings › Bluetooth › “Schlafmaske” › ⓘ › “Forget This Device”; Android: Settings › Bluetooth › “Schlafmaske” › Unpair.')
    ),
    (
      Icons.bookmark_border,
      L('Zeiten merken', 'Saved times'),
      L('Beim Stellen merkt sich „+ Merken“ die gewählte Zeit – bis zu fünf Weckzeiten und fünf Timer je Maske. '
          'Ein Tipp übernimmt die Zeit ins Rad, gedrückt halten entfernt sie.', 'When setting, “+ Add” saves the chosen time – up to five wake times and five timers per mask. A tap puts the time on the wheel; press and hold removes it.')
    ),
    (
      Icons.notifications_active_outlined,
      L('Handywecker mitstellen', 'Set phone alarm too'),
      L('Ist der Schalter beim Stellen an, stellt die App zusätzlich einen Wecker auf deinem Handy – genau zu '
          'deiner Weckzeit bzw. zum Ende des Timers.\n\niPhone (ab iOS 26): Der Wecker klingelt auch im '
          'Lautlos-Modus und wird beim Ändern oder Löschen des Lichtweckers mit angepasst.\n\nAndroid: Der Wecker '
          'landet in deiner Uhr-App. Einen alten Wecker musst du dort selbst löschen – die App erinnert dich daran.', 'If the switch is on when setting, the app also sets an alarm on your phone – exactly at your wake time or at the end of the timer.\n\niPhone (iOS 26 or later): the alarm also rings in silent mode and is updated when you change or delete the light alarm.\n\nAndroid: the alarm goes into your Clock app. You have to delete an old alarm there yourself – the app reminds you.')
    ),
    (
      Icons.touch_app_outlined,
      L('Licht vorzeitig ausschalten', 'Turning the light off early'),
      L('Zweimal schnell aufs Logo drücken schaltet das Licht während des Sonnenaufgangs aus und beendet den '
          'Wecker. Ein einzelner Druck schaltet nichts aus. Die App gleicht das beim nächsten Verbinden ab.', 'Quickly pressing the logo twice switches off the light during the sunrise and ends the alarm. A single press switches nothing off. The app syncs this the next time it connects.')
    ),
    (
      Icons.battery_charging_full,
      L('Akku und Laden', 'Battery and charging'),
      L('Den Akkustand siehst du, sobald die Maske verbunden ist. Unter 25 % erinnert dich die App daran, die Maske '
          'vor der Nacht zu laden.\n\nSteckt das Ladekabel, zeigt die App „lädt“ bzw. „voll geladen“. Eine volle '
          'Ladung dauert etwa 1,5 Stunden; ein Sonnenaufgang braucht etwa ein Viertel des Akkus.', 'You see the battery level as soon as the mask is connected. Below 25 % the app reminds you to charge the mask before the night.\n\nWhen the charging cable is plugged in, the app shows “charging” or “fully charged”. A full charge takes about 1.5 hours; one sunrise uses about a quarter of the battery.')
    ),
    (
      Icons.visibility_outlined,
      L('Weckzeit ohne Verbindung sehen', 'Seeing the wake time without a connection'),
      L('Die zuletzt gespeicherte Weckzeit bzw. der Timer bleibt auf der Startseite sichtbar, auch ohne Verbindung. '
          'Außerhalb der App zeigt eine stille Mitteilung den gestellten Wecker bzw. Timer – mit Handywecker oder '
          'lautlos. Sie verschwindet, wenn du den Wecker änderst oder löschst. '
          'Zum Ändern oder Löschen muss die Maske verbunden sein.\n\n'
          'iPhone: Dauerhaft siehst du den Wecker mit dem Somnus-Widget – Sperrbildschirm gedrückt halten › '
          '„Anpassen“ › Widget hinzufügen › Somnus. Es geht auch auf dem Home-Bildschirm.', 'The last saved wake time or timer stays visible on the home screen, even without a connection. Outside the app, a silent notification shows the alarm or timer you set – with phone alarm or silent. It disappears when you change or delete the alarm. To change or delete, the mask must be connected.\n\niPhone: to see the alarm permanently, use the Somnus widget – press and hold the Lock Screen › “Customize” › add widget › Somnus. It also works on the Home Screen.')
    ),
    (
      Icons.layers_outlined,
      L('Masken umbenennen und mehrere Masken', 'Renaming masks and multiple masks'),
      L('Halte die Masken-Karte gedrückt, um die Maske umzubenennen oder aus der App zu entfernen. Der Name wird in '
          'der Maske gespeichert, so sehen ihn auch andere Handys.\n\nHast du mehrere Masken, wische auf der Karte '
          'nach links oder rechts, um eine andere auszuwählen.', 'Press and hold the mask card to rename the mask or remove it from the app. The name is stored in the mask, so other phones see it too.\n\nIf you have several masks, swipe left or right on the card to choose another one.')
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Row(
              children: [
                _CircleIconButton(
                  icon: Icons.arrow_back,
                  label: L('Zurück', 'Back'),
                  onTap: () => Navigator.pop(context),
                ),
                SizedBox(width: 14),
                Text(L('Hilfe', 'Help'), style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, letterSpacing: -0.5)),
              ],
            ),
            SizedBox(height: 24),
            Container(
              padding: EdgeInsets.all(18),
              decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(22)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(L('SO FUNKTIONIERT’S', 'HOW IT WORKS'),
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, letterSpacing: 2, color: kBlaugrau)),
                  SizedBox(height: 14),
                  for (var i = 0; i < _steps.length; i++) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: kCardInner, borderRadius: BorderRadius.circular(16)),
                          child: Text('${i + 1}',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kBlaugrau)),
                        ),
                        SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_steps[i].$1,
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
                              SizedBox(height: 2),
                              Text(_steps[i].$2, style: TextStyle(fontSize: 14, height: 1.4, color: kTextSoft)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (i < _steps.length - 1) SizedBox(height: 14),
                  ],
                ],
              ),
            ),
            SizedBox(height: 28),
            Padding(
              padding: EdgeInsets.only(left: 4, bottom: 10),
              child: Text(L('GUT ZU WISSEN', 'GOOD TO KNOW'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, letterSpacing: 2, color: kBlaugrau)),
            ),
            for (final (icon, q, a) in _faq)
              Container(
                margin: EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(18)),
                clipBehavior: Clip.antiAlias,
                child: Theme(
                  data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    iconColor: kBlaugrau,
                    collapsedIconColor: kBlaugrau,
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: kCardInner, borderRadius: BorderRadius.circular(12)),
                      child: Icon(icon, size: 22, color: kBlaugrau),
                    ),
                    title: Text(q, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
                    childrenPadding: EdgeInsets.fromLTRB(68, 0, 18, 18),
                    expandedAlignment: Alignment.centerLeft,
                    children: [Text(a, style: TextStyle(fontSize: 15, height: 1.45, color: kTextSoft))],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Begrenzt einen Text auf eine Anzahl Bytes (UTF-8), damit Umlaute nicht zu lang werden.
class _Utf8LengthFormatter extends TextInputFormatter {
  final int maxBytes;
  _Utf8LengthFormatter(this.maxBytes);

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (utf8.encode(newValue.text).length <= maxBytes) return newValue;
    return oldValue;
  }
}
