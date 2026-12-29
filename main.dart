// Cinemax — junção das partes enviadas com correção de D-pad / Fire TV.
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

/// D-pad / Fire TV (correção aplicada)
class TvNav {
  static String screen = 'home', zone = 'hero', lastKey = '-', element = '-';
  static int column = 0;
  static final debugText = ValueNotifier<String>('');
  static bool get debugEnabled => prefs.getBool('tv_nav_debug') ?? false;
  static void refreshDebug() => debugText.value =
      'tela=$screen zona=$zone coluna=$column tecla=$lastKey item=$element';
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
    if (debugEnabled) refreshDebug();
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
      k == LogicalKeyboardKey.gameButtonSelect ||
      k == LogicalKeyboardKey.space;
}

class DpadItem extends StatelessWidget {
  const DpadItem({
    super.key,
    required this.child,
    required this.onSelect,
    this.focusNode,
    this.autofocus = false,
    this.zone = 'home',
    this.element = '-',
  });
  final Widget child;
  final VoidCallback onSelect;
  final FocusNode? focusNode;
  final bool autofocus;
  final String zone, element;

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: focusNode,
        autofocus: autofocus,
        onFocusChange: (f) {
          if (!f) return;
          TvNav.report(zone: zone, element: element);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) {
              Scrollable.ensureVisible(
                context,
                alignment: 0.35,
                duration: const Duration(milliseconds: 120),
              );
            }
          });
        },
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent && TvNav.isSelect(event.logicalKey)) {
            TvNav.report(zone: zone, key: event.logicalKey, element: element);
            navClick();
            onSelect();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: child,
      );
}

final _yearAnyRe = RegExp(r'\b(19|20)\d{2}\b');
final _ttRe = RegExp(r'\btt\d{5,}\b', caseSensitive: false);
final _spaceRe = RegExp(r'\s+');
final _edgeRe = RegExp(r'^[\s\-_.:,|]+|[\s\-_.:,|]+$');
final _epRe = RegExp(
  r'\b(?:S\d{1,2}\s*E\d{1,3}|E\d{1,3}|EP\d{1,3}|Episode\s+\d+|T\d{1,2}\s*E\d{1,3})\b',
  caseSensitive: false,
);

String validCoverUrl(String? raw) {
  var u = (raw ?? '').trim();
  if (u.isEmpty || u.toLowerCase() == 'null') return '';
  if (u.startsWith('//')) u = 'https:$u';
  final uri = Uri.tryParse(u);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      u.contains(' ')) {
    if (kDebugMode) debugPrint('[Cinemax] capa recusada');
    return '';
  }
  return u;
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

String cleanSeriesName(String input) => input
    .replaceAll(_ttRe, ' ')
    .replaceAll(_epRe, ' ')
    .replaceAll(_yearAnyRe, ' ')
    .replaceAll(_spaceRe, ' ')
    .trim();

enum Kind { live, movie, series }
Kind kindFromGroup(String group, String name) {
  final g = '${group.toLowerCase()}${name.toLowerCase()}';
  if (g.contains('filme') ||
      g.contains('movie') ||
      g.contains('cinema') ||
      g.contains('lançamento')) return Kind.movie;
  if (g.contains('série') ||
      g.contains('serie') ||
      g.contains('series') ||
      g.contains('temporada') ||
      g.contains('episode')) return Kind.series;
  return Kind.live;
}

(int season, int episode) parseSeasonEpisode(String raw) {
  final s = raw.toUpperCase();
  final se = RegExp(r'S(\d{1,2})\s*E(\d{1,3})').firstMatch(s);
  if (se != null) {
    return (int.tryParse(se.group(1)!) ?? 0, int.tryParse(se.group(2)!) ?? 0);
  }
  final ep = RegExp(r'\bE(\d{1,3})\b').firstMatch(s);
  if (ep != null) return (1, int.tryParse(ep.group(1)!) ?? 0);
  final ew = RegExp(r'EP(?:ISODE)?\s*(\d{1,3})').firstMatch(s);
  if (ew != null) return (1, int.tryParse(ew.group(1)!) ?? 0);
  return (0, 0);
}

String normalizeUrl(String url) {
  var u = url.trim();
  if (u.isEmpty) return '';
  if (u.startsWith('//')) u = 'https:$u';
  return u;
}

bool isValidStreamUrl(String url) {
  final u = normalizeUrl(url);
  final uri = Uri.tryParse(u);
  return u.isNotEmpty &&
      uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

String cleanGroupName(String raw) {
  final g = raw
      .replaceAll(RegExp(r'\[.*?\]'), '')
      .replaceAll(RegExp(r'\(.*?\)'), '')
      .replaceAll(_spaceRe, ' ')
      .trim();
  return g.isEmpty ? 'Sem grupo' : g;
}

String stripExtension(String name) {
  final i = name.lastIndexOf('.');
  return i <= 0 ? name : name.substring(0, i);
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
  late final String displayTitle = (() {
    final raw = kind == Kind.series && series.isNotEmpty ? series : name;
    final clean = cleanSeriesName(raw)
        .replaceAll(_ttRe, ' ')
        .replaceAll(_spaceRe, ' ')
        .trim();
    return clean.isEmpty ? raw.trim() : clean;
  })();
  late final String searchText = seriesKey(
      series.isEmpty || series == name ? '$name $group' : '$name $series$group');
  late final String metaCacheKey = '${kind.index}\vert{}${seriesKey(displayTitle)}';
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
  static final Map<String, dynamic> _cache = {};
  static void clear() => _cache.clear();
}

List<Item> parseM3U(String content, {String sourceId = ''}) {
  final items = <Item>[];
  String? curName;
  String curGroup = 'Sem grupo', curLogo = '', curEpg = '';
  for (final raw in content.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF')) {
      final c = line.indexOf(',');
      final attrs = c >= 0 ? line.substring(0, c) : line;
      final title = c >= 0 ? line.substring(c + 1).trim() : '';
      curGroup = cleanGroupName(
          RegExp(r'group-title="([^"]*)"', caseSensitive: false)
                  .firstMatch(attrs)
                  ?.group(1) ??
              '');
      curLogo = normalizeUrl(
          RegExp(r'(?:tvg-logo|logo)="([^"]*)"', caseSensitive: false)
                  .firstMatch(attrs)
                  ?.group(1) ??
              '');
      curEpg = RegExp(r'(?:tvg-id|epg-id)="([^"]*)"', caseSensitive: false)
              .firstMatch(attrs)
              ?.group(1) ??
          '';
      curName = title.isNotEmpty ? title : 'Canal ${items.length + 1}';
      continue;
    }
    if (line.startsWith('#')) continue;
    final url = normalizeUrl(line);
    if (!isValidStreamUrl(url)) continue;
    final name = curName ?? stripExtension(url);
    final se = parseSeasonEpisode(name);
    items.add(Item(
      name: name,
      group: curGroup,
      url: url,
      logo: curLogo,
      kind: kindFromGroup(curGroup, name),
      season: se.$1,
      episode: se.$2,
      epgId: curEpg,
      sourceId: sourceId,
    ));
    curName = null;
    curLogo = '';
    curEpg = '';
    curGroup = 'Sem grupo';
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
  final actionUrl = '$base/player_api.php?username=$username&password=$password';
  if ((await http.get(Uri.parse(actionUrl))).statusCode != 200) {
    throw Exception('Xtream: falha');
  }
  for (final (action, kind, path) in [
    ('get_live_streams', Kind.live, 'live'),
    ('get_vod_streams', Kind.movie, 'movie'),
    ('get_series', Kind.series, 'series'),
  ]) {
    try {
      final r = await http.get(Uri.parse('$actionUrl&action=$action'));
      if (r.statusCode == 200) {
        for (final e in jsonDecode(r.body) as List) {
          final m = e as Map<String, dynamic>;
          final ext = (m['container_extension'] ?? 'mp4').toString();
          final id =
              (m[kind == Kind.series ? 'series_id' : 'stream_id'] ?? '').toString();
          result.add(Item(
            name: (m['name'] ?? 'Item').toString(),
            group: cleanGroupName((m['category_name'] ?? '').toString()),
            url: kind == Kind.series
                ? ''
                : (kind == Kind.movie
                    ? '$base/$path/$username/$password/$id.$ext'
                    : '$base/$path/$username/$password/$id'),
            logo: normalizeUrl(
                (m[kind == Kind.series ? 'cover' : 'stream_icon'] ?? '')
                    .toString()),
            kind: kind,
            epgId: (m['epg_channel_id'] ?? '').toString(),
            xtreamSeriesId: kind == Kind.series ? id : '',
            sourceId: base,
          ));
        }
      }
    } catch (_) {}
  }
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
  try {
    final resp = await http.get(Uri.parse(
        '$base/player_api.php?username=$username&password=$password&action=get_series_info&series_id=$seriesId'));
    if (resp.statusCode != 200) return result;
    final episodes =
        (jsonDecode(resp.body) as Map<String, dynamic>)['episodes'];
    if (episodes is Map<String, dynamic>) {
      episodes.forEach((sKey, list) {
        final season = int.tryParse(sKey) ?? 0;
        if (list is List) {
          for (final e in list) {
            final m = e as Map<String, dynamic>;
            final epId = (m['id'] ?? '').toString();
            if (epId.isEmpty) continue;
            final epNum = int.tryParse(
                    (m['episode_num'] ?? m['episode'] ?? '').toString()) ??
                0;
            final ext = (m['container_extension'] ?? 'mp4').toString();
            result.add(Item(
              name: (m['title'] ?? m['name'] ?? 'Episódio $epNum').toString(),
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
  final xtBase = prefs.getString('xt_base') ?? '',
      xtUser = prefs.getString('xt_user') ?? '',
      xtPass = prefs.getString('xt_pass') ?? '';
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
  List<Item> _allItems = [], _filteredItems = [];
  List<Item> get allItems => List.unmodifiable(_allItems);
  List<Item> get filteredItems => List.unmodifiable(_filteredItems);
  bool _loading = true;
  bool get loading => _loading;
  String _search = '', _selectedGroup = 'Tudo';
  List<String> _groups = ['Tudo'];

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
        }
