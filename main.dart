// Cinemax — edição focada em D-pad / Fire TV preservando tudo o que você enviou.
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
  static const metadataSize = 12.0;
  static const synopsisSize = 13.0;
  static const titleWeight = FontWeight.w600;
  static const rowTitleWeight = FontWeight.w600;
  static const metadataWeight = FontWeight.w400;
  static const synopsisWeight = FontWeight.w400;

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
        fontSize: synopsisSize,
        height: 1.35,
        fontWeight: synopsisWeight,
        color: Colors.white.withValues(alpha: 0.86),
      );

  static TextStyle rowTitle(Color color) => TextStyle(
        fontSize: rowTitleSize,
        fontWeight: rowTitleWeight,
        color: color,
      );
}

class AppPalette {
  const AppPalette({
    required this.id,
    required this.name,
    required this.isDark,
    required this.bgApp,
    required this.bgSurface,
    required this.bgSidebar,
    required this.textPrimary,
    required this.textMuted,
    required this.deep,
    required this.glass,
    required this.scrim,
  });

  final String id;
  final String name;
  final bool isDark;
  final Color bgApp;
  final Color bgSurface;
  final Color bgSidebar;
  final Color textPrimary;
  final Color textMuted;
  final Color deep;
  final Color glass;
  final Color scrim;
}

const darkPalette = AppPalette(
  id: 'preto',
  name: 'Preto',
  isDark: true,
  bgApp: Color(0xFF090B10),
  bgSurface: Color(0xFF121620),
  bgSidebar: Color(0xF2090B10),
  textPrimary: Color(0xFFF4F6F9),
  textMuted: Color(0xBDF4F6F9),
  deep: Color(0xFF1B2233),
  glass: Color(0x26FFFFFF),
  scrim: Color(0xFF090B10),
);

const lightPalette = AppPalette(
  id: 'claro',
  name: 'Claro',
  isDark: false,
  bgApp: Color(0xFFAFC3CE),
  bgSurface: Color(0xFFDCE7EC),
  bgSidebar: Color(0xF2AFC3CE),
  textPrimary: Color(0xFF10233B),
  textMuted: Color(0xB310233B),
  deep: Color(0xFFB9CBD5),
  glass: Color(0x1A10233B),
  scrim: Color(0xFFAFC3CE),
);

final darkMode = ValueNotifier<bool>(true);
bool get isDark => darkMode.value;
AppPalette get palette => isDark ? darkPalette : lightPalette;

Color get focusAccent => isDark ? Colors.white : const Color(0xFF10233B);
Color get focusFill =>
    isDark ? const Color(0x22FFFFFF) : const Color(0x2210233B);
Color get bg => palette.bgApp;
Color get panel => palette.bgSurface.withValues(alpha: 1);
Color get topNavBg => palette.bgSidebar;
const overlayScrim = Color(0xFF090B10);
Color get muted => palette.textMuted;
Color get fg => palette.textPrimary;

void applySystemBars() {
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
    statusBarColor: isDark ? Colors.black : palette.bgApp,
    systemNavigationBarColor: isDark ? Colors.black : palette.bgApp,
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

class PlayerRouteObserver extends NavigatorObserver {
  void _sync(Route<dynamic>? route) {
    final isPlayer = route?.settings.name == 'player';
    if (topRouteIsPlayer.value != isPlayer) {
      topRouteIsPlayer.value = isPlayer;
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _sync(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _sync(previousRoute);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _sync(newRoute);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _sync(previousRoute);
}

final playerPlaying = ValueNotifier<bool>(false);

class PlayerRouteGuard {
  static bool _open = false;
  static DateTime _lastTransition = DateTime.fromMillisecondsSinceEpoch(0);

  static bool tryAcquire() {
    if (_open ||
        DateTime.now().difference(_lastTransition) <
            const Duration(milliseconds: 700)) {
      return false;
    }
    _open = true;
    _lastTransition = DateTime.now();
    return true;
  }

  static Future<void> releaseAfterClose() async {
    _lastTransition = DateTime.now();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    _open = false;
    _lastTransition = DateTime.now();
  }
}

class UnderPlayerIsolation extends StatelessWidget {
  const UnderPlayerIsolation({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: topRouteIsPlayer,
      builder: (_, playerOnTop, __) => ExcludeFocus(
        excluding: playerOnTop,
        child: IgnorePointer(ignoring: playerOnTop, child: child),
      ),
    );
  }
}

late SharedPreferences prefs;

/// Camada D-pad / Fire TV
class TvNav {
  static String screen = 'home';
  static String zone = 'hero';
  static int column = 0;
  static String lastKey = '-';
  static String element = '-';
  static final debugText = ValueNotifier<String>('');

  static bool get debugEnabled {
    try {
      return prefs.getBool('tv_nav_debug') ?? false;
    } catch (_) {
      return false;
    }
  }

  static void refreshDebug() => _publish();

  static void _publish() {
    debugText.value =
        'tela=$screen zona=$zone coluna=$column tecla=$lastKey item=$element';
  }

  static void report({
    String? screen,
    String? zone,
    int? column,
    LogicalKeyboardKey? key,
    String? element,
  }) {
    if (screen != null) TvNav.screen = screen;
    if (zone != null) TvNav.zone = zone;
    if (column != null) TvNav.column = column;
    if (key != null) lastKey = '${key.keyLabel} (${key.keyId})';
    if (element != null) TvNav.element = element;
    if (debugEnabled) _publish();
  }

  static bool isBack(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.escape ||
      k == LogicalKeyboardKey.backspace ||
      k == LogicalKeyboardKey.browserBack ||
      k == LogicalKeyboardKey.goBack ||
      k == LogicalKeyboardKey.gameButtonB ||
      k == LogicalKeyboardKey.appCommand;

  static bool isSelect(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.select ||
      k == LogicalKeyboardKey.enter ||
      k == LogicalKeyboardKey.numpadEnter ||
      k == LogicalKeyboardKey.gameButtonA ||
      k == LogicalKeyboardKey.gameButtonSelect;

  static bool isDpadDirection(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.arrowUp ||
      k == LogicalKeyboardKey.arrowDown ||
      k == LogicalKeyboardKey.arrowLeft ||
      k == LogicalKeyboardKey.arrowRight;
}

/// Wrapper D-pad reutilizável para Fire TV (foco, scroll automático e OK/Select)
class FireTvFocusable extends StatelessWidget {
  const FireTvFocusable({
    super.key,
    required this.child,
    this.focusNode,
    this.autofocus = false,
    this.onSelect,
    this.onKeyEvent,
    this.zone = 'content',
    this.element = '-',
  });

  final Widget child;
  final FocusNode? focusNode;
  final bool autofocus;
  final VoidCallback? onSelect;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final String zone;
  final String element;

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: focusNode,
      autofocus: autofocus,
      onFocusChange: (hasFocus) {
        if (hasFocus) {
          TvNav.report(zone: zone, element: element);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) {
              Scrollable.ensureVisible(
                context,
                alignment: 0.35,
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOut,
              );
            }
          });
        }
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          TvNav.report(zone: zone, key: event.logicalKey, element: element);
          if (onSelect != null && TvNav.isSelect(event.logicalKey)) {
            navClick();
            onSelect!();
            return KeyEventResult.handled;
          }
        }
        return onKeyEvent?.call(node, event) ?? KeyEventResult.ignored;
      },
      child: child,
    );
  }
}

final appNavigatorKey = GlobalKey<NavigatorState>();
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

void markCleanExit() {
  _stabilityStableTimer?.cancel();
  prefs.setBool('stability_session_alive', false);
  prefs.setInt('stability_unstable_starts', 0);
}

class PlayerSettings {
  static String get streamFormat =>
      prefs.getString('stream_format') ?? 'padrao';
  static bool get autoCatalog => prefs.getBool('auto_catalog') ?? true;
  static int get epgDays => (prefs.getInt('epg_days') ?? 7).clamp(1, 14);
  static String get decoder => prefs.getString('decoder') ?? 'hardware';
  static int get bufferLimitMb =>
      (prefs.getInt('buffer_limit_mb') ?? 20).clamp(8, 32);
  static bool get audioHardware => prefs.getBool('audio_hardware') ?? true;
  static bool get pixelOpenGl => prefs.getBool('pixel_opengl') ?? false;
}

const secure = FlutterSecureStorage();
DateTime _lastNavClick = DateTime.fromMillisecondsSinceEpoch(0);
final DateTime _appStartedAt = DateTime.now();

void navClick() {
  final now = DateTime.now();
  if (now.difference(_appStartedAt) < const Duration(milliseconds: 1500)) {
    return;
  }
  if (now.difference(_lastNavClick) < const Duration(milliseconds: 160)) {
    return;
  }
  _lastNavClick = now;
  try {
    if (prefs.getBool('nav_sound') ?? true) {
      SystemSound.play(SystemSoundType.click);
    }
  } catch (_) {}
}

final _coverFallbackLogged = <String>{};

String validCoverUrl(String? raw) {
  var url = (raw ?? '').trim();
  if (url.isEmpty || url.toLowerCase() == 'null') return '';
  if (url.startsWith('//')) url = 'https:$url';
  final uri = Uri.tryParse(url);
  final ok = uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty &&
      !url.contains(' ');
  if (!ok) {
    if (kDebugMode && _coverFallbackLogged.add(url)) {
      debugPrint('[Cinemax] capa recusada, usando fallback local');
    }
    return '';
  }
  return url;
}

final _yearAnyRe = RegExp(r'\b(19|20)\d{2}\b');
final _ttRe = RegExp(r'\btt\d{5,}\b', caseSensitive: false);
final _dimsRe = RegExp(r'(?:^|[^0-9])(\d{2,4})x(\d{2,4})(?:[^0-9]|$)');
final _spaceRe = RegExp(r'\s+');
final _edgeRe = RegExp(r'^[\s\-_.:,|]+|[\s\-_.:,|]+$');
final _epRe = RegExp(
  r'\b(?:S\d{1,2}\s*E\d{1,3}|E\d{1,3}|EP\d{1,3}|Episode\s+\d+|T\d{1,2}\s*E\d{1,3})\b',
  caseSensitive: false,
);

bool isBadArtworkUrl(String raw, {required bool backdrop}) {
  final url = validCoverUrl(raw);
  if (url.isEmpty) return true;
  String u;
  try {
    u = Uri.decodeComponent(url).toLowerCase();
  } catch (_) {
    u = url.toLowerCase();
  }
  const promo = [
    'watermark',
    'marca-dagua',
    'marca_dagua',
    'now-playing',
    'coming-soon',
    'thumbnail-unavailable',
    'thumb-unavailable',
    'image-unavailable',
    'imagem-indisponivel',
    'no-image',
    'noimage',
    'sem-capa',
    'default-cover',
    'placeholder',
  ];
  if (promo.any(u.contains)) return true;
  final dims = _dimsRe.firstMatch(u);
  if (dims != null) {
    final w = int.parse(dims.group(1)!);
    final h = int.parse(dims.group(2)!);
    if (w > 0 && h > 0) {
      final ratio = w / h;
      if (backdrop ? ratio < 1.25 : ratio > 1.35) return true;
    }
  }
  return false;
}

String seriesKey(String input) {
  var s = input.toLowerCase();
  s = s.replaceAll(RegExp(r'\[.*?\]'), ' ');
  s = s.replaceAll(RegExp(r'\(.*?\)'), ' ');
  s = s.replaceAll(_ttRe, ' ');
  s = s.replaceAll(_yearAnyRe, ' ');
  s = s.replaceAll(_epRe, ' ');
  s = s.replaceAll(RegExp(r'[^a-z0-9à-ÿ]+'), ' ');
  return s.trim();
}

String cleanSeriesName(String input) {
  var s = input;
  s = s.replaceAll(_ttRe, ' ');
  s = s.replaceAll(_epRe, ' ');
  s = s.replaceAll(_yearAnyRe, ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ');
  return s.trim();
}

String audioLabelOf(Item it) => it.audioLabel;
String displayTitleOf(Item it) => it.displayTitle;

List<String> titleTagsOf(Item it) {
  final raw = '${it.name} ${it.group}';
  final tags = <String>{};
  for (final m in RegExp(r'\[([^\]]{2,24})\]').allMatches(raw)) {
    final t = m.group(1)!.trim();
    if (t.isNotEmpty && !RegExp(r'^tt\d+$', caseSensitive: false).hasMatch(t)) {
      tags.add(t);
    }
  }
  final audio = audioLabelOf(it);
  if (it.variants.length > 1 && it.versionsLabel.isNotEmpty) {
    tags.add(it.versionsLabel);
  } else if (audio != 'Áudio não informado') {
    tags.add(audio);
  }
  if (RegExp(r'\b(4K|UHD|2160P)\b', caseSensitive: false).hasMatch(raw)) {
    tags.add('4K');
  } else if (RegExp(r'\b(FHD|1080P)\b', caseSensitive: false).hasMatch(raw)) {
    tags.add('Full HD');
  }
  return tags.take(3).toList();
}

double? _parseRatingValue(String raw, {required bool fromList}) {
  final v = double.tryParse(raw.split('/').first.trim().replaceAll(',', '.'));
  if (v == null || v <= 0) return null;
  if (v > 10 && v <= 100) return v / 10;
  if (v > 10) return null;
  if (fromList && v >= 9.95) return null;
  return v;
}

double? displayRatingOf(Item it) {
  final meta = MetadataCache.forItem(it);
  for (final raw in [
    meta?.tmdbRating ?? '',
    meta?.imdb ?? '',
    meta?.rating ?? '',
  ]) {
    final v = _parseRatingValue(raw, fromList: false);
    if (v != null) return v;
  }
  return _parseRatingValue(it.rating, fromList: true);
}

enum Kind { live, movie, series }

Kind kindFromGroup(String group, String name) {
  final g = '${group.toLowerCase()} ${name.toLowerCase()}';
  if (g.contains('filme') ||
      g.contains('movie') ||
      g.contains('cinema') ||
      g.contains('lançamento')) {
    return Kind.movie;
  }
  if (g.contains('série') ||
      g.contains('serie') ||
      g.contains('series') ||
      g.contains('temporada') ||
      g.contains('episode')) {
    return Kind.series;
  }
  return Kind.live;
}

(int season, int episode) parseSeasonEpisode(String raw) {
  final s = raw.toUpperCase();
  final se = RegExp(r'S(\d{1,2})\s*E(\d{1,3})').firstMatch(s);
  if (se != null) {
    return (int.tryParse(se.group(1)!) ?? 0, int.tryParse(se.group(2)!) ?? 0);
  }
  final onlyEp = RegExp(r'\bE(\d{1,3})\b').firstMatch(s);
  if (onlyEp != null) return (1, int.tryParse(onlyEp.group(1)!) ?? 0);
  final epWord = RegExp(r'EP(?:ISODE)?\s*(\d{1,3})').firstMatch(s);
  if (epWord != null) return (1, int.tryParse(epWord.group(1)!) ?? 0);
  return (0, 0);
}

String normalizeUrl(String url) {
  var u = url.trim();
  if (u.isEmpty) return '';
  if (u.startsWith('//')) u = 'https:$u';
  return u;
}

String pickFirstValidUrl(List<String> urls) {
  for (final u in urls) {
    final n = normalizeUrl(u);
    if (n.isNotEmpty) return n;
  }
  return '';
}

bool isValidStreamUrl(String url) {
  final u = normalizeUrl(url);
  if (u.isEmpty) return false;
  final uri = Uri.tryParse(u);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

String cleanGroupName(String raw) {
  var g = raw.trim();
  g = g.replaceAll(RegExp(r'\[.*?\]'), '');
  g = g.replaceAll(RegExp(r'\(.*?\)'), '');
  g = g.replaceAll(RegExp(r'\s+'), ' ');
  return g.trim().isEmpty ? 'Sem grupo' : g.trim();
}

String stripExtension(String name) {
  final i = name.lastIndexOf('.');
  if (i <= 0) return name;
  return name.substring(0, i);
}

class Item {
  Item({
    required this.name,
    required this.group,
    required this.url,
    this.logo = '',
    this.kind = Kind.live,
    this.series = '',
    this.season = 0,
    this.episode = 0,
    this.plot = '',
    this.rating = '',
    this.epgId = '',
    this.xtreamSeriesId = '',
    this.added = 0,
    this.imdbId = '',
    this.backdrop = '',
    this.sourceId = '',
    this.variants = const [],
  });

  final String name, group, url, logo, series, plot, rating, epgId,
      xtreamSeriesId, imdbId, backdrop, sourceId;
  final List<Item> variants;
  final Kind kind;
  final int season, episode, added;

  String get key => url.isNotEmpty ? url : 'series:$xtreamSeriesId';
  String get versionsLabel =>
      variants.length > 1 ? '${variants.length} versões' : '';

  late final String contentId = _computeContentId();
  late final String displayTitle = _computeDisplayTitle();
  late final String audioLabel = _computeAudioLabel();
  late final String searchText = seriesKey(
      series.isEmpty || series == name ? '$name $group' : '$name $series $group');
  late final (String, String) titleYear = _computeTitleYear();
  late final String metaCacheKey =
      '${kind.index}|${seriesKey(titleYear.$1)}|${titleYear.$2}';

  String _computeContentId() {
    final year = _yearAnyRe.firstMatch(name)?.group(0) ?? '';
    if (kind == Kind.series) {
      final base = seriesKey(series.isNotEmpty ? series : name);
      return episode > 0 ? 's|$base|$season|$episode' : 's|$base';
    }
    if (kind == Kind.movie) return 'm|${seriesKey(name)}|$year';
    return 'l|${seriesKey(name)}';
  }

  String _computeDisplayTitle() {
    final raw = kind == Kind.series && series.isNotEmpty ? series : name;
    final clean = cleanSeriesName(raw)
        .replaceAll(_ttRe, ' ')
        .replaceAll(_spaceRe, ' ')
        .trim();
    return clean.isEmpty ? raw.trim() : clean;
  }

  String _computeAudioLabel() {
    final t = ' $name $group $series '.toLowerCase();
    bool has(List<String> ws) =>
        ws.any((w) => RegExp('(^|[^a-zà-ÿ])$w([^a-zà-ÿ]|\$)').hasMatch(t));
    final dual =
        t.contains('dual áudio') || t.contains('dual audio') || has(['dual']);
    final dub = has([
      'dublado',
      'dublada',
      'dublados',
      'dubladas',
      'dub',
      'nacional'
    ]);
    final leg = has([
      'legendado',
      'legendada',
      'legendados',
      'legendadas',
      'leg',
      'subtitulado',
      'subtitulada',
      'original'
    ]);
    if (dual || (dub && leg)) return 'Dual Áudio';
    if (dub) return 'Dublado';
    if (leg) return 'Legendado';
    return 'Áudio não informado';
  }

  (String, String) _computeTitleYear() {
    var raw = series.isNotEmpty ? series : name;
    var year = '';
    final ym = _yearAnyRe.firstMatch(raw);
    if (ym != null) year = ym.group(0)!;
    final ep = _epRe.firstMatch(raw);
    if (ep != null) raw = raw.substring(0, ep.start);
    var title = cleanSeriesName(raw)
        .replaceAll(_yearAnyRe, ' ')
        .replaceAll(_spaceRe, ' ')
        .replaceAll(_edgeRe, '')
        .trim();
    if (title.isEmpty) title = raw.trim();
    return (title, year);
  }

  Item withArtwork({
    String? logo,
    String? backdrop,
    String? plot,
    String? rating,
    String? imdbId,
  }) =>
      Item(
        name: name,
        group: group,
        url: url,
        logo: logo ?? this.logo,
        kind: kind,
        series: series,
        season: season,
        episode: episode,
        plot: plot ?? this.plot,
        rating: rating ?? this.rating,
        epgId: epgId,
        xtreamSeriesId: xtreamSeriesId,
        added: added,
        imdbId: imdbId ?? this.imdbId,
        backdrop: backdrop ?? this.backdrop,
        sourceId: sourceId,
        variants: variants,
      );
}

class MetadataCache {
  MetadataCache({
    this.tmdbRating = '',
    this.imdb = '',
    this.rating = '',
    this.plot = '',
    this.backdrop = '',
    this.poster = '',
    this.title = '',
    this.year = '',
  });

  final String tmdbRating, imdb, rating, plot, backdrop, poster, title, year;
  static final Map<String, MetadataCache> _cache = {};
  static MetadataCache? forItem(Item it) => _cache[it.metaCacheKey];
  static void put(Item it, MetadataCache meta) => _cache[it.metaCacheKey] = meta;
  static bool has(Item it) => _cache.containsKey(it.metaCacheKey);
  static void clear() => _cache.clear();
}

List<Item> parseM3U(String content, {String sourceId = ''}) {
  final lines = content.split(RegExp(r'\r?\n'));
  final items = <Item>[];
  String? currentName;
  String currentGroup = 'Sem grupo';
  String currentLogo = '';
  String currentEpg = '';

  for (var rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF')) {
      final comma = line.indexOf(',');
      final attrsPart = comma >= 0 ? line.substring(0, comma) : line;
      final titlePart = comma >= 0 ? line.substring(comma + 1) : '';
      final groupMatch =
          RegExp(r'group-title="([^"]*)"', caseSensitive: false)
              .firstMatch(attrsPart);
      final logoMatch =
          RegExp(r'(?:tvg-logo|logo)="([^"]*)"', caseSensitive: false)
              .firstMatch(attrsPart);
      final epgMatch = RegExp(r'(?:tvg-id|epg-id)="([^"]*)"', caseSensitive: false)
          .firstMatch(attrsPart);
      currentGroup = cleanGroupName(groupMatch?.group(1) ?? '');
      currentLogo = normalizeUrl(logoMatch?.group(1) ?? '');
      currentEpg = epgMatch?.group(1) ?? '';
      currentName = titlePart.trim().isNotEmpty
          ? titlePart.trim()
          : 'Canal ${items.length + 1}';
      continue;
    }
    if (line.startsWith('#')) continue;
    final url = normalizeUrl(line);
    if (!isValidStreamUrl(url)) continue;
    final name = currentName ?? stripExtension(url);
    final se = parseSeasonEpisode(name);
    items.add(Item(
      name: name,
      group: currentGroup,
      url: url,
      logo: currentLogo,
      kind: kindFromGroup(currentGroup, name),
      season: se.$1,
      episode: se.$2,
      epgId: currentEpg,
      sourceId: sourceId,
    ));
    currentName = null;
    currentLogo = '';
    currentEpg = '';
    currentGroup = 'Sem grupo';
  }
  return items;
}

Future<List<Item>> loadXtreamCatalog({
  required String baseUrl,
  required String username,
  required String password,
}) async {
  final result = <Item>[];
  final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final actionUrl =
      '$base/player_api.php?username=$username&password=$password';
  final resp = await http.get(Uri.parse(actionUrl));
  if (resp.statusCode != 200) {
    throw Exception('Xtream: falha na autenticação (${resp.statusCode})');
  }

  try {
    final r = await http.get(Uri.parse('$actionUrl&action=get_live_streams'));
    if (r.statusCode == 200) {
      for (final e in jsonDecode(r.body) as List) {
        final m = e as Map<String, dynamic>;
        result.add(Item(
          name: (m['name'] ?? 'Canal').toString(),
          group: cleanGroupName(m['category_name']?.toString() ?? ''),
          url: '$base/live/$username/$password/${m['stream_id'] ?? ''}',
          logo: normalizeUrl(m['stream_icon']?.toString() ?? ''),
          kind: Kind.live,
          epgId: m['epg_channel_id']?.toString() ?? '',
          sourceId: base,
        ));
      }
    }
  } catch (_) {}

  try {
    final r = await http.get(Uri.parse('$actionUrl&action=get_vod_streams'));
    if (r.statusCode == 200) {
      for (final e in jsonDecode(r.body) as List) {
        final m = e as Map<String, dynamic>;
        final ext = (m['container_extension'] ?? 'mp4').toString();
        result.add(Item(
          name: (m['name'] ?? 'Filme').toString(),
          group: cleanGroupName(m['category_name']?.toString() ?? ''),
          url: '$base/movie/$username/$password/${m['stream_id'] ?? ''}.$ext',
          logo: normalizeUrl(m['stream_icon']?.toString() ?? ''),
          kind: Kind.movie,
          sourceId: base,
        ));
      }
    }
  } catch (_) {}

  try {
    final r = await http.get(Uri.parse('$actionUrl&action=get_series'));
    if (r.statusCode == 200) {
      for (final e in jsonDecode(r.body) as List) {
        final m = e as Map<String, dynamic>;
        result.add(Item(
          name: (m['name'] ?? 'Série').toString(),
          group: cleanGroupName(m['category_name']?.toString() ?? ''),
          url: '',
          logo: normalizeUrl(m['cover']?.toString() ?? ''),
          kind: Kind.series,
          xtreamSeriesId: m['series_id']?.toString() ?? '',
          sourceId: base,
        ));
      }
    }
  } catch (_) {}

  return result;
}

Future<List<Item>> loadXtreamEpisodes({
  required String baseUrl,
  required String username,
  required String password,
  required String seriesId,
  required String seriesName,
  required String group,
  required String poster,
}) async {
  final result = <Item>[];
  final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final url =
      '$base/player_api.php?username=$username&password=$password&action=get_series_info&series_id=$seriesId';

  try {
    final resp = await http.get(Uri.parse(url));
    if (resp.statusCode != 200) return result;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final episodes = data['episodes'];
    if (episodes is Map<String, dynamic>) {
      episodes.forEach((seasonKey, list) {
        final season = int.tryParse(seasonKey) ?? 0;
        if (list is List) {
          for (final e in list) {
            final m = e as Map<String, dynamic>;
            final epId = m['id']?.toString() ?? '';
            if (epId.isEmpty) continue;
            final ext = (m['container_extension'] ?? 'mp4').toString();
            final epNum = int.tryParse(
                    (m['episode_num'] ?? m['episode'] ?? '').toString()) ??
                0;
            final epName = (m['title'] ?? m['name'] ?? 'Episódio $epNum')
                .toString();
            result.add(Item(
              name: epName,
              group: group,
              url: '$base/series/$username/$password/$epId.$ext',
              logo: poster,
              kind: Kind.series,
              series: seriesName,
              season: season,
              episode: epNum,
              xtreamSeriesId: seriesId,
              sourceId: base,
            ));
          }
        }
      });
    }
  } catch (e) {
    debugPrint('Erro ao carregar episódios: $e');
  }
  result.sort((a, b) => a.season != b.season
      ? a.season.compareTo(b.season)
      : a.episode.compareTo(b.episode));
  return result;
}

Future<List<Item>> resolveSeriesVariants(Item item) async {
  if (item.variants.isNotEmpty) return item.variants;
  if (item.xtreamSeriesId.isEmpty) return [];
  final xtBase = prefs.getString('xt_base') ?? '';
  final xtUser = prefs.getString('xt_user') ?? '';
  final xtPass = prefs.getString('xt_pass') ?? '';
  if (xtBase.isEmpty || xtUser.isEmpty || xtPass.isEmpty) return [];
  return loadXtreamEpisodes(
    baseUrl: xtBase,
    username: xtUser,
    password: xtPass,
    seriesId: item.xtreamSeriesId,
    seriesName: item.displayTitle,
    group: item.group,
    poster: item.logo,
  );
}

class AppState extends ChangeNotifier {
  List<Item> _allItems = [];
  List<Item> _filteredItems = [];
  List<Item> get allItems => List.unmodifiable(_allItems);
  List<Item> get filteredItems => List.unmodifiable(_filteredItems);

  bool _loading = true;
  bool get loading => _loading;
  String _search = '';
  String get search => _search;
  String _selectedGroup = 'Tudo';
  String get selectedGroup => _selectedGroup;
  List<String> _groups = ['Tudo'];
  List<String> get groups => List.unmodifiable(_groups);

  Future<void> loadCatalog() async {
    _loading = true;
    notifyListeners();
    try {
      final loaded = <Item>[];
      final m3uUrl = prefs.getString('m3u_url') ?? '';
      if (m3uUrl.isNotEmpty) {
        try {
          final res = await http.get(Uri.parse(m3uUrl));
          if (res.statusCode == 200) {
            loaded.addAll(parseM3U(res.body, sourceId: m3uUrl));
          }
        } catch (_) {}
      }
      final xtBase = prefs.getString('xt_base') ?? '';
      final xtUser = prefs.getString('xt_user') ?? '';
      final xtPass = prefs.getString('xt_pass') ?? '';
      if (xtBase.isNotEmpty && xtUser.isNotEmpty && xtPass.isNotEmpty) {
        try {
          loaded.addAll(await loadXtreamCatalog(
            baseUrl: xtBase,
            username: xtUser,
            password: xtPass,
          ));
        } catch (_) {}
      }
      _allItems = loaded;
      _applyFilters();
    } catch (e) {
      debugPrint('Erro ao carregar catálogo: $e');
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> openSeries(Item series) async {
    final variants = await resolveSeriesVariants(series);
    final idx = _allItems.indexWhere((e) => e.key == series.key);
    if (idx >= 0) {
      final updated = Item(
        name: series.name,
        group: series.group,
        url: series.url,
        logo: series.logo,
        kind: series.kind,
        series: series.series,
        season: series.season,
        episode: series.episode,
        plot: series.plot,
        rating: series.rating,
        epgId: series.epgId,
        xtreamSeriesId: series.xtreamSeriesId,
        added: series.added,
        imdbId: series.imdbId,
        backdrop: series.backdrop,
        sourceId: series.sourceId,
        variants: variants,
      );
      _allItems[idx] = updated;
      _applyFilters();
      notifyListeners();
    }
  }

  void setSearch(String value) {
    _search = value.trim();
    _applyFilters();
    notifyListeners();
  }

  void setGroup(String group) {
    _selectedGroup = group;
    _applyFilters();
    notifyListeners();
  }

  void _applyFilters() {
    var list = _allItems;
    if (_selectedGroup != 'Tudo') {
      list = list.where((e) => e.group == _selectedGroup).toList();
    }
    if (_search.isNotEmpty) {
      final q = _search.toLowerCase();
      list = list.where((e) => e.searchText.toLowerCase().contains(q)).toList();
    }
    _filteredItems = list;
    final groupSet = <String>{'Tudo'};
    for (final item in _allItems) {
      if (item.group.isNotEmpty) groupSet.add(item.group);
    }
    _groups = groupSet.toList();
  }

  Future<void> refresh() async => loadCatalog();
}

final appState = AppState();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {
    prefs = await SharedPreferences.getInstance();
  }
  _initStabilityMode();
  final savedTheme = prefs.getString('theme_id');
  darkMode.value = savedTheme == null ? true : savedTheme == 'preto';
  applySystemBars();
  await WakelockPlus.enable();
  MediaKit.ensureInitialized();
  await appState.loadCatalog();
  runApp(const CinemaxApp());
}

class CinemaxApp extends StatelessWidget {
  const CinemaxApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Cinemax',
      debugShowCheckedModeBanner: false,
      navigatorKey: appNavigatorKey,
      navigatorObservers: [PlayerRouteObserver()],
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      initialRoute: '/',
      routes: {
        '/': (context) => const HomeScreen(),
        'settings': (context) => const SettingsScreen(),
      },
      onGenerateRoute: (settings) {
        if (settings.name == 'player') {
          return MaterialPageRoute(
            settings: settings,
            builder: (_) => PlayerPage(item: settings.arguments as Item),
          );
        }
        if (settings.name == 'details') {
          return MaterialPageRoute(
            settings: settings,
            builder: (_) => DetailsScreen(item: settings.arguments as Item),
          );
        }
        return null;
      },
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ScrollController _scrollController = ScrollController();
  final FocusNode _heroFocus = FocusNode();

  @override
  void dispose() {
    _scrollController.dispose();
    _heroFocus.dispose();
    super.dispose();
  }

  void _openPlayer(Item item) {
    if (!PlayerRouteGuard.tryAcquire()) return;
    Navigator.of(context)
        .pushNamed('player', arguments: item)
        .whenComplete(() async => PlayerRouteGuard.releaseAfterClose());
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: appState,
      builder: (_, __) {
        return UnderPlayerIsolation(
          child: Scaffold(
            backgroundColor: bg,
            body: SafeArea(
              child: ValueListenableBuilder<bool>(
                valueListenable: playerPlaying,
                builder: (_, playing, __) {
                  return AnimatedOpacity(
                    duration: const Duration(milliseconds: 250),
                    opacity: playing ? 0.35 : 1,
                    child: appState.loading
                        ? const Center(child: CircularProgressIndicator())
                        : _buildContent(appState),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildContent(AppState app) {
    final featured =
        app.filteredItems.isNotEmpty ? app.filteredItems.first : null;
    return SingleChildScrollView(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: tvSafeX, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTopBar(),
          const SizedBox(height: 28),
          if (featured != null) ...[
            _buildHero(featured),
            const SizedBox(height: 36),
          ],
          _buildSection(
            title: 'Continuar assistindo',
            items: app.filteredItems,
            horizontal: true,
          ),
          const SizedBox(height: 32),
          _buildSection(
            title: 'Filmes',
            items: app.filteredItems.where((e) => e.kind == Kind.movie).toList(),
          ),
          const SizedBox(height: 32),
          _buildSection(
            title: 'Séries',
            items:
                app.filteredItems.where((e) => e.kind == Kind.series).toList(),
          ),
          const SizedBox(height: 32),
          _buildSection(
            title: 'Ao vivo',
            items: app.filteredItems.where((e) => e.kind == Kind.live).toList(),
            horizontal: true,
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    return Row(
      children: [
        Text(
          'Cinemax',
          style: AppType.heroTitle()
              .copyWith(color: fg, fontWeight: FontWeight.w700),
        ),
        const Spacer(),
        _navButton('Início'),
        const SizedBox(width: 18),
        _navButton('Filmes'),
        const SizedBox(width: 18),
        _navButton('Séries'),
        const SizedBox(width: 18),
        _navButton('Ao vivo'),
        const SizedBox(width: 18),
        FireTvFocusable(
          zone: 'topbar',
          element: 'settings',
          onSelect: () => Navigator.of(context).pushNamed('settings'),
          child: IconButton(
            focusColor: focusFill,
            icon: Icon(Icons.settings, color: fg),
            onPressed: () {
              navClick();
              Navigator.of(context).pushNamed('settings');
            },
          ),
        ),
      ],
    );
  }

  Widget _navButton(String label) {
    return FireTvFocusable(
      zone: 'topbar',
      element: label,
      onSelect: () {},
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return GestureDetector(
            onTap: () => navClick(),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: focused ? focusFill : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                label,
                style: AppType.rowTitle(fg).copyWith(fontSize: AppType.topNavSize),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHero(Item item) {
    return FireTvFocusable(
      focusNode: _heroFocus,
      zone: 'hero',
      element: item.displayTitle,
      onSelect: () => _openPlayer(item),
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return GestureDetector(
            onTap: () => _openPlayer(item),
            child: Container(
              height: 260,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: focused ? focusAccent : Colors.transparent,
                  width: 3,
                ),
                image: DecorationImage(
                  image: NetworkImage(
                    validCoverUrl(item.backdrop).isNotEmpty
                        ? item.backdrop
                        : item.logo,
                  ),
                  fit: BoxFit.cover,
                ),
              ),
              child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      overlayScrim.withValues(alpha: 0.92),
                      overlayScrim.withValues(alpha: 0.35),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 420,
                      child: Text(
                        item.displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.heroTitle(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: 460,
                      child: Text(
                        item.plot,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.overlaySynopsis(),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        FireTvFocusable(
                          zone: 'hero',
                          element: 'play',
                          onSelect: () => _openPlayer(item),
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: darkButton,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 22, vertical: 12),
                            ),
                            onPressed: () => _openPlayer(item),
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('Reproduzir'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        FireTvFocusable(
                          zone: 'hero',
                          element: 'details',
                          onSelect: () => Navigator.of(context)
                              .pushNamed('details', arguments: item),
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white54),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 12),
                            ),
                            onPressed: () => Navigator.of(context)
                                .pushNamed('details', arguments: item),
                            child: const Text('Detalhes'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSection({
    required String title,
    required List<Item> items,
    bool horizontal = false,
  }) {
    final list = items.take(12).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: AppType.rowTitle(fg)
              .copyWith(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height:
              horizontal ? horizontalCardHeight + 24 : posterCardHeight + 24,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(width: 16),
            itemBuilder: (_, i) => _buildCard(list[i], horizontal: horizontal),
          ),
        ),
      ],
    );
  }

  Widget _buildCard(Item item, {required bool horizontal}) {
    final w = horizontal ? horizontalCardWidth : posterCardWidth;
    final h = horizontal ? horizontalCardHeight : posterCardHeight;
    return FireTvFocusable(
      zone: 'row',
      element: item.displayTitle,
      onSelect: () => _openPlayer(item),
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return GestureDetector(
            onTap: () => _openPlayer(item),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: w,
              height: h,
              transform: Matrix4.identity()..scale(focused ? 1.05 : 1.0),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: focused ? focusAccent : Colors.white12,
                  width: focused ? 3 : 1,
                ),
                image: DecorationImage(
                  image: NetworkImage(
                    validCoverUrl(item.logo).isNotEmpty
                        ? item.logo
                        : validCoverUrl(item.backdrop),
                  ),
                  fit: BoxFit.cover,
                ),
              ),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      overlayScrim.withValues(alpha: 0.85),
                      Colors.transparent,
                    ],
                  ),
                ),
                padding: const EdgeInsets.all(10),
                alignment: Alignment.bottomLeft,
                child: Text(
                  item.displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late bool navSound, autoCatalog, audioHardware, pixelOpenGl, tvNavDebug;
  late String decoder, streamFormat;
  late int bufferLimitMb, epgDays;

  @override
  void initState() {
    super.initState();
    navSound = prefs.getBool('nav_sound') ?? true;
    autoCatalog = prefs.getBool('auto_catalog') ?? true;
    audioHardware = prefs.getBool('audio_hardware') ?? true;
    pixelOpenGl = prefs.getBool('pixel_opengl') ?? false;
    decoder = prefs.getString('decoder') ?? 'hardware';
    streamFormat = prefs.getString('stream_format') ?? 'padrao';
    bufferLimitMb = (prefs.getInt('buffer_limit_mb') ?? 20).clamp(8, 32);
    epgDays = (prefs.getInt('epg_days') ?? 7).clamp(1, 14);
    tvNavDebug = prefs.getBool('tv_nav_debug') ?? false;
  }

  Future<void> _save() async {
    await prefs.setBool('nav_sound', navSound);
    await prefs.setBool('auto_catalog', autoCatalog);
    await prefs.setBool('audio_hardware', audioHardware);
    await prefs.setBool('pixel_opengl', pixelOpenGl);
    await prefs.setString('decoder', decoder);
    await prefs.setString('stream_format', streamFormat);
    await prefs.setInt('buffer_limit_mb', bufferLimitMb);
    await prefs.setInt('epg_days', epgDays);
    await prefs.setBool('tv_nav_debug', tvNavDebug);
    TvNav.refreshDebug();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Configurações salvas')));
    }
  }

  Future<void> _toggleTheme() async {
    setState(() => darkMode.value = !darkMode.value);
    await prefs.setString('theme_id', darkMode.value ? 'preto' : 'claro');
    applySystemBars();
    if (mounted) setState(() {});
  }

  Future<void> _clearCache() async {
    MetadataCache.clear();
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cache de metadados limpo')));
  }

  Future<void> _reloadCatalog() async {
    await appState.refresh();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Catálogo recarregado')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return UnderPlayerIsolation(
      child: PopScope(
        canPop: true,
        child: Focus(
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && TvNav.isBack(event.logicalKey)) {
              navClick();
              Navigator.of(context).maybePop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Scaffold(
            backgroundColor: bg,
            appBar: AppBar(
              backgroundColor: topNavBg,
              title: Text('Configurações',
                  style: AppType.heroTitle().copyWith(fontSize: 20)),
            ),
            body: SafeArea(
              child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: tvSafeX, vertical: 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sectionTitle('Aparência'),
                    _card(
                      child: ListTile(
                        title: Text('Tema', style: TextStyle(color: fg)),
                        subtitle: Text(darkMode.value ? 'Preto' : 'Claro',
                            style: TextStyle(color: muted)),
                        trailing: Switch(
                            value: !darkMode.value,
                            onChanged: (_) => _toggleTheme()),
                      ),
                    ),
                    const SizedBox(height: 24),
                    _sectionTitle('Navegação'),
                    _card(
                      child: Column(
                        children: [
                          SwitchListTile(
                            title: Text('Som ao navegar',
                                style: TextStyle(color: fg)),
                            value: navSound,
                            onChanged: (v) => setState(() => navSound = v),
                          ),
                          SwitchListTile(
                            title: Text('Debug D-pad',
                                style: TextStyle(color: fg)),
                            subtitle: Text('Mostra tela/zona/tecla',
                                style: TextStyle(color: muted)),
                            value: tvNavDebug,
                            onChanged: (v) => setState(() => tvNavDebug = v),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    _sectionTitle('Reprodução'),
                    _card(
                      child: Column(
                        children: [
                          DropdownButtonFormField<String>(
                            value: decoder,
                            decoration: _inputDec('Decodificador'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'hardware', child: Text('Hardware')),
                              DropdownMenuItem(
                                  value: 'software', child: Text('Software')),
                            ],
                            onChanged: (v) =>
                                setState(() => decoder = v ?? 'hardware'),
                          ),
                          const SizedBox(height: 14),
                          DropdownButtonFormField<String>(
                            value: streamFormat,
                            decoration: _inputDec('Formato preferido'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'padrao', child: Text('Padrão')),
                              DropdownMenuItem(
                                  value: 'hls', child: Text('HLS')),
                              DropdownMenuItem(
                                  value: 'mp4', child: Text('MP4')),
                            ],
                            onChanged: (v) =>
                                setState(() => streamFormat = v ?? 'padrao'),
                          ),
                          const SizedBox(height: 14),
                          SwitchListTile(
                            title: Text('Áudio por hardware',
                                style: TextStyle(color: fg)),
                            value: audioHardware,
                            onChanged: (v) =>
                                setState(() => audioHardware = v),
                          ),
                          SwitchListTile(
                            title: Text('Pixel OpenGL',
                                style: TextStyle(color: fg)),
                            value: pixelOpenGl,
                            onChanged: (v) => setState(() => pixelOpenGl = v),
                          ),
                          const SizedBox(height: 8),
                          Text('Buffer: $bufferLimitMb MB',
                              style: TextStyle(color: fg)),
                          Slider(
                            min: 8,
                            max: 32,
                            divisions: 12,
                            value: bufferLimitMb.toDouble(),
                            label: '$bufferLimitMb MB',
                            onChanged: (v) =>
                                setState(() => bufferLimitMb = v.round()),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    _sectionTitle('Catálogo / EPG'),
                    _card(
                      child: Column(
                        children: [
                          SwitchListTile(
                            title: Text('Carregar automaticamente',
                                style: TextStyle(color: fg)),
                            value: autoCatalog,
                            onChanged: (v) => setState(() => autoCatalog = v),
                          ),
                          Text('Dias de EPG: $epgDays',
                              style: TextStyle(color: fg)),
                          Slider(
                            min: 1,
                            max: 14,
                            divisions: 13,
                            value: epgDays.toDouble(),
                            label: '$epgDays dias',
                            onChanged: (v) =>
                                setState(() => epgDays = v.round()),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: FireTvFocusable(
                                  zone: 'settings',
                                  element: 'clear_cache',
                                  onSelect: _clearCache,
                                  child: OutlinedButton(
                                    onPressed: _clearCache,
                                    child: const Text('Limpar cache'),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FireTvFocusable(
                                  zone: 'settings',
                                  element: 'reload',
                                  onSelect: _reloadCatalog,
                                  child: ElevatedButton(
                                    onPressed: _reloadCatalog,
                                    child: const Text('Recarregar'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 32),
                    Center(
                      child: FireTvFocusable(
                        zone: 'settings',
                        element: 'save',
                        onSelect: _save,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: darkButton,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 40, vertical: 14),
                          ),
                          onPressed: _save,
                          child: const Text('Salvar'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    ValueListenableBuilder<String>(
                      valueListenable: TvNav.debugText,
                      builder: (_, text, __) => tvNavDebug
                          ? Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: Text(text,
                                  style: const TextStyle(
                                      color: Colors.amber, fontSize: 12)),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(t,
            style: AppType.rowTitle(fg)
                .copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
      );

  Widget _card({required Widget child}) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white10),
        ),
        child: child,
      );

  InputDecoration _inputDec(String label) => InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: muted),
        filled: true,
        fillColor: focusFill,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      );
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.item});
  final Item item;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player;
  late final VideoController _controller;
  final FocusNode _osdFocusNode = FocusNode();

  bool _initialized = false, _loading = true, _error = false, _playing = false;
  bool _controlsVisible = true;
  String _errorMessage = '';
  Duration _position = Duration.zero, _duration = Duration.zero;
  Timer? _hideTimer, _positionTimer;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      _player = Player(
        configuration: PlayerConfiguration(
          bufferSize: PlayerSettings.bufferLimitMb * 1024 * 1024,
        ),
      );
      _controller = VideoController(
        _player,
        configuration: const VideoControllerConfiguration(),
      );
      _player.stream.playing.listen((value) {
        if (!mounted) return;
        setState(() => _playing = value);
        playerPlaying.value = value;
      });
      _player.stream.position.listen((value) {
        if (mounted) _position = value;
      });
      _player.stream.duration.listen((value) {
        if (mounted) setState(() => _duration = value);
      });
      _player.stream.error.listen((message) {
        if (!mounted) return;
        setState(() {
          _error = true;
          _errorMessage = message;
          _loading = false;
        });
      });
      await _player.open(Media(widget.item.url), play: true);
      if (!mounted) return;
      setState(() {
        _initialized = true;
        _loading = false;
      });
      _startPositionTimer();
      _scheduleHide();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _errorMessage = e.toString();
        _loading = false;
      });
    }
  }

  void _startPositionTimer() {
    _positionTimer?.cancel();
    _positionTimer = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      if (!mounted) return;
      final pos = await _player.state.position;
      setState(() => _position = pos);
    });
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    setState(() => _controlsVisible = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controlsVisible) _osdFocusNode.requestFocus();
    });
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  Future<void> _togglePlay() async {
    await _player.playOrPause();
    _scheduleHide();
  }

  Future<void> _seekRelative(Duration delta) async {
    final target = _position + delta;
    final clamped = target < Duration.zero
        ? Duration.zero
        : target > _duration
            ? _duration
            : target;
    await _player.seek(clamped);
    _scheduleHide();
  }

  Future<void> _seekTo(Duration target) async {
    await _player.seek(target);
    _scheduleHide();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    TvNav.report(screen: 'player', zone: 'video', key: key, element: 'player');

    if (TvNav.isSelect(key) || key == LogicalKeyboardKey.space) {
      navClick();
      if (!_controlsVisible) {
        _scheduleHide();
        return KeyEventResult.handled;
      }
      _togglePlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      navClick();
      _togglePlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.mediaFastForward ||
        key == LogicalKeyboardKey.mediaTrackNext) {
      navClick();
      _seekRelative(const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.mediaRewind ||
        key == LogicalKeyboardKey.mediaTrackPrevious) {
      navClick();
      _seekRelative(const Duration(seconds: -10));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      navClick();
      _seekRelative(const Duration(seconds: 30));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      navClick();
      _seekRelative(const Duration(seconds: -30));
      return KeyEventResult.handled;
    }
    if (TvNav.isBack(key)) {
      navClick();
      if (_controlsVisible && event is KeyDownEvent) {
        _hideTimer?.cancel();
        setState(() => _controlsVisible = false);
        return KeyEventResult.handled;
      }
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    _scheduleHide();
    return KeyEventResult.ignored;
  }

  String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _positionTimer?.cancel();
    _osdFocusNode.dispose();
    playerPlaying.value = false;
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (_, __) => playerPlaying.value = false,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          autofocus: true,
          onKeyEvent: _handleKey,
          child: GestureDetector(
            onTap: _scheduleHide,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_initialized)
                  Video(controller: _controller)
                else
                  const Center(
                      child: CircularProgressIndicator(color: Colors.white)),
                if (_loading)
                  const Center(
                      child: Text('Carregando...',
                          style: TextStyle(color: Colors.white))),
                if (_error)
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error, color: Colors.red, size: 48),
                        const SizedBox(height: 12),
                        const Text('Falha ao reproduzir',
                            style: TextStyle(color: Colors.white)),
                        const SizedBox(height: 8),
                        Text(_errorMessage,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70)),
                        const SizedBox(height: 16),
                        FireTvFocusable(
                          zone: 'player_error',
                          element: 'back',
                          onSelect: () => Navigator.of(context).maybePop(),
                          child: ElevatedButton(
                            onPressed: () => Navigator.of(context).maybePop(),
                            child: const Text('Voltar'),
                          ),
                        ),
                      ],
                    ),
                  ),
                AnimatedOpacity(
                  opacity: _controlsVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 250),
                  child: IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: _buildControls(),
                  ),
                ),
                if (TvNav.debugEnabled)
                  Positioned(
                    left: 12,
                    bottom: 12,
                    child: ValueListenableBuilder<String>(
                      valueListenable: TvNav.debugText,
                      builder: (_, text, __) => Text(text,
                          style: const TextStyle(
                              color: Colors.amber, fontSize: 12)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildControls() {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.85)],
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.item.displayTitle,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(_fmt(_position), style: const TextStyle(color: Colors.white)),
              const SizedBox(width: 10),
              Expanded(
                child: Slider(
                  min: 0,
                  max: _duration.inMilliseconds.toDouble().clamp(1, double.infinity),
                  value: _position.inMilliseconds
                      .toDouble()
                      .clamp(0, _duration.inMilliseconds.toDouble()),
                  onChanged: (v) => _seekTo(Duration(milliseconds: v.round())),
                ),
              ),
              const SizedBox(width: 10),
              Text(_fmt(_duration), style: const TextStyle(color: Colors.white)),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FireTvFocusable(
                zone: 'osd',
                element: 'rewind',
                onSelect: () => _seekRelative(const Duration(seconds: -10)),
                child: IconButton(
                  icon: const Icon(Icons.replay_10, color: Colors.white),
                  iconSize: 34,
                  onPressed: () => _seekRelative(const Duration(seconds: -10)),
                ),
              ),
              const SizedBox(width: 20),
              FireTvFocusable(
                focusNode: _osdFocusNode,
                zone: 'osd',
                element: 'play_pause',
                onSelect: _togglePlay,
                child: IconButton(
                  icon: Icon(_playing ? Icons.pause : Icons.play_arrow,
                      color: Colors.white),
                  iconSize: 44,
                  onPressed: _togglePlay,
                ),
              ),
              const SizedBox(width: 20),
              FireTvFocusable(
                zone: 'osd',
                element: 'forward',
                onSelect: () => _seekRelative(const Duration(seconds: 10)),
                child: IconButton(
                  icon: const Icon(Icons.forward_10, color: Colors.white),
                  iconSize: 34,
                  onPressed: () => _seekRelative(const Duration(seconds: 10)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class DetailsScreen extends StatefulWidget {
  const DetailsScreen({super.key, required this.item});
  final Item item;
  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

class _DetailsScreenState extends State<DetailsScreen> {
  late Item _item;
  bool _loadingEpisodes = false;

  @override
  void initState() {
    super.initState();
    _item = widget.item;
    if (_item.kind == Kind.series && _item.variants.isEmpty) {
      _loadEpisodes();
    }
  }

  Future<void> _loadEpisodes() async {
    setState(() => _loadingEpisodes = true);
    await appState.openSeries(_item);
    final found = appState.allItems.where((e) => e.key == _item.key).toList();
    if (mounted && found.isNotEmpty) {
      setState(() {
        _item = found.first;
        _loadingEpisodes = false;
      });
    } else if (mounted) {
      setState(() => _loadingEpisodes = false);
    }
  }

  void _openPlayer(Item target) {
    if (target.url.isEmpty || !PlayerRouteGuard.tryAcquire()) return;
    Navigator.of(context)
        .pushNamed('player', arguments: target)
        .whenComplete(() async => PlayerRouteGuard.releaseAfterClose());
  }

  @override
  Widget build(BuildContext context) {
    return UnderPlayerIsolation(
      child: PopScope(
        canPop: true,
        child: Focus(
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && TvNav.isBack(event.logicalKey)) {
              navClick();
              Navigator.of(context).maybePop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Scaffold(
            backgroundColor: bg,
            appBar: AppBar(
              backgroundColor: topNavBg,
              title: Text(_item.displayTitle),
            ),
            body: SafeArea(
              child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: tvSafeX, vertical: 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_item.displayTitle,
                        style: AppType.detailTitle().copyWith(color: fg)),
                    const SizedBox(height: 12),
                    Text(_item.group,
                        style: TextStyle(color: muted, fontSize: 14)),
                    const SizedBox(height: 20),
                    Text(
                        _item.plot.isNotEmpty
                            ? _item.plot
                            : 'Sem sinopse disponível.',
                        style: TextStyle(color: fg, height: 1.4)),
                    const SizedBox(height: 28),
                    if (_item.url.isNotEmpty)
                      FireTvFocusable(
                        zone: 'details',
                        element: 'play',
                        onSelect: () => _openPlayer(_item),
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: darkButton,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 28, vertical: 14),
                          ),
                          onPressed: () => _openPlayer(_item),
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Reproduzir'),
                        ),
                      ),
                    if (_item.kind == Kind.series) ...[
                      const SizedBox(height: 28),
                      Text('Episódios',
                          style: AppType.rowTitle(fg).copyWith(fontSize: 18)),
                      const SizedBox(height: 12),
                      if (_loadingEpisodes)
                        const CircularProgressIndicator()
                      else if (_item.variants.isEmpty)
                        Text('Nenhum episódio encontrado.',
                            style: TextStyle(color: muted))
                      else
                        ..._item.variants.map(
                          (ep) => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: FireTvFocusable(
                              zone: 'episodes',
                              element: ep.name,
                              onSelect: () => _openPlayer(ep),
                              child: ListTile(
                                tileColor: panel,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12)),
                                title: Text(
                                    'T${ep.season}E${ep.episode} · ${ep.name}',
                                    style: TextStyle(color: fg)),
                                trailing: Icon(Icons.play_arrow, color: fg),
                                onTap: () => _openPlayer(ep),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
