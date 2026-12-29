// Cinemax — versão unificada com navegação D-pad ajustada para Fire TV.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

const accent = Color(0xFFFFFFFF);
const ink = Color(0xFF000000);
const darkButton = Color(0xE605070D);

class AppType {
  static const heroTitleSize = 26.0;
  static const detailTitleSize = 25.0;
  static const rowTitleSize = 16.0;
  static const topNavSize = 13.0;
  static const titleWeight = FontWeight.w600;
  static const rowTitleWeight = FontWeight.w600;

  static TextStyle heroTitle() => const TextStyle(
        fontSize: heroTitleSize,
        height: 1.08,
        fontWeight: titleWeight,
        color: Colors.white,
      );

  static TextStyle detailTitle() => const TextStyle(
        fontSize: detailTitleSize,
        height: 1.08,
        fontWeight: titleWeight,
        color: Colors.white,
      );

  static TextStyle overlaySynopsis() => TextStyle(
        fontSize: 13.0,
        height: 1.35,
        color: Colors.white.withValues(alpha: 0.86),
      );

  static TextStyle rowTitle(Color color) => TextStyle(
        fontSize: rowTitleSize,
        fontWeight: rowTitleWeight,
        color: color,
      );
}

final darkMode = ValueNotifier<bool>(true);
bool get isDark => darkMode.value;
Color get bg => isDark ? const Color(0xFF090B10) : const Color(0xFFAFC3CE);
Color get panel => isDark ? const Color(0xFF121620) : const Color(0xFFDCE7EC);
Color get topNavBg =>
    isDark ? const Color(0xF2090B10) : const Color(0xF2AFC3CE);
const overlayScrim = Color(0xFF090B10);
Color get fg => isDark ? const Color(0xFFF4F6F9) : const Color(0xFF10233B);
Color get muted => isDark ? const Color(0xBDF4F6F9) : const Color(0xB310233B);
Color get focusAccent => isDark ? Colors.white : const Color(0xFF10233B);
Color get focusFill =>
    isDark ? const Color(0x22FFFFFF) : const Color(0x2210233B);

void applySystemBars() {
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
    statusBarColor: isDark ? Colors.black : bg,
    systemNavigationBarColor: isDark ? Colors.black : bg,
    statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    systemNavigationBarIconBrightness:
        isDark ? Brightness.light : Brightness.dark,
  ));
}

const tvSafeX = 40.0;
const posterCardWidth = 132.0;
const posterCardHeight = 198.0;
const horizontalCardWidth = 232.0;
const horizontalCardHeight = 130.5;

final topRouteIsPlayer = ValueNotifier<bool>(false);
final playerPlaying = ValueNotifier<bool>(false);

class PlayerRouteObserver extends NavigatorObserver {
  void _sync(Route<dynamic>? r) =>
      topRouteIsPlayer.value = r?.settings.name == 'player';
  @override
  void didPush(Route<dynamic> r, Route<dynamic>? p) => _sync(r);
  @override
  void didPop(Route<dynamic> r, Route<dynamic>? p) => _sync(p);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _sync(newRoute);
  @override
  void didRemove(Route<dynamic> r, Route<dynamic>? p) => _sync(p);
}

class PlayerRouteGuard {
  static bool _open = false;
  static DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  static bool tryAcquire() {
    if (_open ||
        DateTime.now().difference(_last) < const Duration(milliseconds: 700)) {
      return false;
    }
    _open = true;
    _last = DateTime.now();
    return true;
  }

  static Future<void> releaseAfterClose() async {
    _last = DateTime.now();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    _open = false;
    _last = DateTime.now();
  }
}

class UnderPlayerIsolation extends StatelessWidget {
  const UnderPlayerIsolation({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: topRouteIsPlayer,
        builder: (_, onTop, __) => ExcludeFocus(
          excluding: onTop,
          child: IgnorePointer(ignoring: onTop, child: child),
        ),
      );
}

late SharedPreferences prefs;
final appNavigatorKey = GlobalKey<NavigatorState>();
const secure = FlutterSecureStorage();
bool stabilitySafeMode = false;
Timer? _stabilityStableTimer;

void _initStabilityMode() {
  final now = DateTime.now().millisecondsSinceEpoch;
  final until = prefs.getInt('stability_safe_until') ?? 0;
  final lastStart = prefs.getInt('stability_last_start') ?? 0;
  final wasAlive = prefs.getBool('stability_session_alive') ?? false;
  var unstable = prefs.getInt('stability_unstable_starts') ?? 0;
  if (wasAlive && lastStart > 0 && now - lastStart < 10 * 60 * 1000) {
    unstable++;
  } else if (!wasAlive) {
    unstable = 0;
  }
  if (unstable >= 2) {
    prefs.setInt('stability_safe_until', now + 24 * 60 * 60 * 1000);
    stabilitySafeMode = true;
  } else {
    stabilitySafeMode = until > now;
  }
  prefs.setInt('stability_unstable_starts', unstable);
  prefs.setInt('stability_last_start', now);
  prefs.setBool('stability_session_alive', true);
  _stabilityStableTimer = Timer(const Duration(minutes: 2), () {
    prefs.setBool('stability_session_alive', false);
    prefs.setInt('stability_unstable_starts', 0);
  });
}

class PlayerSettings {
  static int get bufferLimitMb =>
      (prefs.getInt('buffer_limit_mb') ?? 20).clamp(8, 32);
}

DateTime _lastNavClick = DateTime.fromMillisecondsSinceEpoch(0);
final DateTime _appStartedAt = DateTime.now();

void navClick() {
  final now = DateTime.now();
  if (now.difference(_appStartedAt) < const Duration(milliseconds: 1500)) return;
  if (now.difference(_lastNavClick) < const Duration(milliseconds: 160)) return;
  _lastNavClick = now;
  try {
    if (prefs.getBool('nav_sound') ?? true) {
      SystemSound.play(SystemSoundType.click);
    }
  } catch (_) {}
}

class TvNav {
  static String screen = 'home', zone = 'hero', lastKey = '-', element = '-';
  static int column = 0;
  static final debugText = ValueNotifier<String>('');
  static bool get debugEnabled => prefs.getBool('tv_nav_debug
