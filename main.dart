import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
      k == LogicalKeyboardKey.gameButtonB;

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
  final g = '${group.toLowerCase()} ${name.toLowerCase()}';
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
      series.isEmpty || series == name ? '$name $group' : '$name $series $group');
  late final String metaCacheKey = '${kind.index}|${seriesKey(displayTitle)}';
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
          final id = (m[kind == Kind.series ? 'series_id' : 'stream_id'] ?? '')
              .toString();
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
  List<String> get groups => List.unmodifiable(_groups);

  void setSearch(String value) {
    _search = value.trim();
    _applyFilters();
    notifyListeners();
  }

  void setGroup(String value) {
    _selectedGroup = value;
    _applyFilters();
    notifyListeners();
  }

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
      final xtBase = prefs.getString('xt_base') ?? '',
          xtUser = prefs.getString('xt_user') ?? '',
          xtPass = prefs.getString('xt_pass') ?? '';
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
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> openSeries(Item series) async {
    final variants = await resolveSeriesVariants(series);
    final idx = _allItems.indexWhere((e) => e.key == series.key);
    if (idx >= 0) {
      _allItems[idx] = Item(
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
      _applyFilters();
      notifyListeners();
    }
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
    final gs = <String>{'Tudo'};
    for (final it in _allItems) {
      if (it.group.isNotEmpty) gs.add(it.group);
    }
    _groups = gs.toList();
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
  try {
    await WakelockPlus.enable();
  } catch (_) {}
  MediaKit.ensureInitialized();
  await appState.loadCatalog();
  runApp(const CinemaxApp());
}

class CinemaxApp extends StatelessWidget {
  const CinemaxApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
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
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: appState,
        builder: (_, __) => UnderPlayerIsolation(
          child: Scaffold(
            backgroundColor: bg,
            body: SafeArea(
              child: ValueListenableBuilder<bool>(
                valueListenable: playerPlaying,
                builder: (_, playing, __) => AnimatedOpacity(
                  duration: const Duration(milliseconds: 250),
                  opacity: playing ? 0.35 : 1,
                  child: appState.loading
                      ? const Center(child: CircularProgressIndicator())
                      : _buildContent(appState),
                ),
              ),
            ),
          ),
        ),
      );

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
              horizontal: true),
          const SizedBox(height: 32),
          _buildSection(
              title: 'Filmes',
              items:
                  app.filteredItems.where((e) => e.kind == Kind.movie).toList()),
          const SizedBox(height: 32),
          _buildSection(
              title: 'Séries',
              items: app.filteredItems
                  .where((e) => e.kind == Kind.series)
                  .toList()),
          const SizedBox(height: 32),
          _buildSection(
              title: 'Ao vivo',
              items:
                  app.filteredItems.where((e) => e.kind == Kind.live).toList(),
              horizontal: true),
        ],
      ),
    );
  }

  Widget _buildTopBar() => Row(
        children: [
          Text('Cinemax',
              style: AppType.heroTitle()
                  .copyWith(color: fg, fontWeight: FontWeight.w700)),
          const Spacer(),
          for (final l in ['Início', 'Filmes', 'Séries', 'Ao vivo']) ...[
            DpadItem(
              zone: 'topbar',
              element: l,
              onSelect: () {},
              child: Builder(
                builder: (context) => Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Focus.of(context).hasFocus
                        ? focusFill
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(l,
                      style: AppType.rowTitle(fg)
                          .copyWith(fontSize: AppType.topNavSize)),
                ),
              ),
            ),
            const SizedBox(width: 18),
          ],
          DpadItem(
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

  Widget _buildHero(Item item) => DpadItem(
        focusNode: _heroFocus,
        zone: 'hero',
        element: item.displayTitle,
        onSelect: () => _openPlayer(item),
        child: Builder(
          builder: (context) {
            final focused = Focus.of(context).hasFocus;
            return Container(
              height: 260,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: focused ? focusAccent : Colors.transparent, width: 3),
                image: DecorationImage(
                  image: NetworkImage(validCoverUrl(item.backdrop).isNotEmpty
                      ? item.backdrop
                      : item.logo),
                  fit: BoxFit.cover,
                ),
              ),
              child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: LinearGradient(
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
                        child: Text(item.displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.heroTitle())),
                    const SizedBox(height: 10),
                    SizedBox(
                        width: 460,
                        child: Text(item.plot,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.overlaySynopsis())),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        DpadItem(
                          zone: 'hero',
                          element: 'play',
                          onSelect: () => _openPlayer(item),
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                                backgroundColor: darkButton,
                                foregroundColor: Colors.white),
                            onPressed: () => _openPlayer(item),
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('Reproduzir'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        DpadItem(
                          zone: 'hero',
                          element: 'details',
                          onSelect: () => Navigator.of(context)
                              .pushNamed('details', arguments: item),
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white),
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
            );
          },
        ),
      );

  Widget _buildSection(
      {required String title,
      required List<Item> items,
      bool horizontal = false}) {
    final list = items.take(12).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: AppType.rowTitle(fg)
                .copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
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
    return DpadItem(
      zone: 'row',
      element: item.displayTitle,
      onSelect: () => _openPlayer(item),
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: w,
            height: h,
            transform: Matrix4.identity()..scale(focused ? 1.05 : 1.0),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: focused ? focusAccent : Colors.white12,
                  width: focused ? 3 : 1),
              image: DecorationImage(
                image: NetworkImage(validCoverUrl(item.logo).isNotEmpty
                    ? item.logo
                    : validCoverUrl(item.backdrop)),
                fit: BoxFit.cover,
              ),
            ),
            alignment: Alignment.bottomLeft,
            padding: const EdgeInsets.all(10),
            child: Text(item.displayTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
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

  @override
  Widget build(BuildContext context) => UnderPlayerIsolation(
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
                  backgroundColor: topNavBg, title: const Text('Configurações')),
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                      horizontal: tvSafeX, vertical: 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                          title:
                              Text('Som ao navegar', style: TextStyle(color: fg)),
                          value: navSound,
                          onChanged: (v) => setState(() => navSound = v)),
                      SwitchListTile(
                          title: Text('Debug D-pad', style: TextStyle(color: fg)),
                          value: tvNavDebug,
                          onChanged: (v) => setState(() => tvNavDebug = v)),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: DpadItem(
                              zone: 'settings',
                              element: 'clear_cache',
                              onSelect: MetadataCache.clear,
                              child: OutlinedButton(
                                  onPressed: MetadataCache.clear,
                                  child: const Text('Limpar cache')),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DpadItem(
                              zone: 'settings',
                              element: 'reload',
                              onSelect: appState.refresh,
                              child: ElevatedButton(
                                  onPressed: appState.refresh,
                                  child: const Text('Recarregar')),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Center(
                        child: DpadItem(
                          zone: 'settings',
                          element: 'save',
                          onSelect: _save,
                          child: ElevatedButton(
                              onPressed: _save, child: const Text('Salvar')),
                        ),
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
              bufferSize: PlayerSettings.bufferLimitMb * 1024 * 1024));
      _controller = VideoController(_player,
          configuration: const VideoControllerConfiguration());
      _player.stream.playing.listen((v) {
        if (!mounted) return;
        setState(() => _playing = v);
        playerPlaying.value = v;
      });
      _player.stream.position.listen((v) {
        if (mounted) _position = v;
      });
      _player.stream.duration.listen((v) {
        if (mounted) setState(() => _duration = v);
      });
      _player.stream.error.listen((m) {
        if (!mounted) return;
        setState(() {
          _error = true;
          _errorMessage = m;
          _loading = false;
        });
      });
      await _player.open(Media(widget.item.url), play: true);
      if (!mounted) return;
      setState(() {
        _initialized = true;
        _loading = false;
      });
      _positionTimer =
          Timer.periodic(const Duration(milliseconds: 500), (_) async {
        if (!mounted) return;
        final pos = await _player.state.position;
        setState(() => _position = pos);
      });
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

  Future<void> _seekRelative(Duration delta) async {
    final t = _position + delta;
    await _player.seek(t < Duration.zero
        ? Duration.zero
        : (t > _duration ? _duration : t));
    _scheduleHide();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    TvNav.report(screen: 'player', zone: 'video', key: k, element: 'player');
    if (TvNav.isSelect(k)) {
      navClick();
      if (!_controlsVisible) {
        _scheduleHide();
        return KeyEventResult.handled;
      }
      _player.playOrPause();
      _scheduleHide();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlayPause ||
        k == LogicalKeyboardKey.mediaPlay ||
        k == LogicalKeyboardKey.mediaPause) {
      navClick();
      _player.playOrPause();
      _scheduleHide();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.mediaFastForward ||
        k == LogicalKeyboardKey.mediaTrackNext) {
      navClick();
      _seekRelative(const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.mediaRewind ||
        k == LogicalKeyboardKey.mediaTrackPrevious) {
      navClick();
      _seekRelative(const Duration(seconds: -10));
      return KeyEventResult.handled;
    }
    if (TvNav.isBack(k)) {
      navClick();
      if (_controlsVisible && event is KeyDownEvent) {
        _hideTimer?.cancel();
        setState(() => _controlsVisible = false);
        return KeyEventResult.handled;
      }
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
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
  Widget build(BuildContext context) => PopScope(
        canPop: true,
        onPopInvokedWithResult: (_, __) => playerPlaying.value = false,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Focus(
            autofocus: true,
            onKeyEvent: _handleKey,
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
                        Text(_errorMessage,
                            style: const TextStyle(color: Colors.white70)),
                        DpadItem(
                          zone: 'player_error',
                          element: 'back',
                          onSelect: () => Navigator.of(context).maybePop(),
                          child: ElevatedButton(
                              onPressed: () => Navigator.of(context).maybePop(),
                              child: const Text('Voltar')),
                        ),
                      ],
                    ),
                  ),
                AnimatedOpacity(
                  opacity: _controlsVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 250),
                  child: IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            DpadItem(
                              zone: 'osd',
                              element: 'rewind',
                              onSelect: () =>
                                  _seekRelative(const Duration(seconds: -10)),
                              child: IconButton(
                                  icon: const Icon(Icons.replay_10,
                                      color: Colors.white),
                                  onPressed: () => _seekRelative(
                                      const Duration(seconds: -10))),
                            ),
                            DpadItem(
                              focusNode: _osdFocusNode,
                              zone: 'osd',
                              element: 'play_pause',
                              onSelect: _player.playOrPause,
                              child: IconButton(
                                  icon: Icon(
                                      _playing ? Icons.pause : Icons.play_arrow,
                                      color: Colors.white),
                                  onPressed: _player.playOrPause),
                            ),
                            DpadItem(
                              zone: 'osd',
                              element: 'forward',
                              onSelect: () =>
                                  _seekRelative(const Duration(seconds: 10)),
                              child: IconButton(
                                  icon: const Icon(Icons.forward_10,
                                      color: Colors.white),
                                  onPressed: () => _seekRelative(
                                      const Duration(seconds: 10))),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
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
    if (_item.kind == Kind.series && _item.variants.isEmpty) _loadEpisodes();
  }

  Future<void> _loadEpisodes() async {
    setState(() => _loadingEpisodes = true);
    await appState.openSeries(_item);
    final found = appState.allItems.where((e) => e.key == _item.key).toList();
    if (mounted) {
      setState(() {
        if (found.isNotEmpty) _item = found.first;
        _loadingEpisodes = false;
      });
    }
  }

  void _openPlayer(Item target) {
    if (target.url.isEmpty || !PlayerRouteGuard.tryAcquire()) return;
    Navigator.of(context)
        .pushNamed('player', arguments: target)
        .whenComplete(() async => PlayerRouteGuard.releaseAfterClose());
  }

  @override
  Widget build(BuildContext context) => UnderPlayerIsolation(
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
                  backgroundColor: topNavBg, title: Text(_item.displayTitle)),
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                      horizontal: tvSafeX, vertical: 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_item.displayTitle,
                          style: AppType.detailTitle().copyWith(color: fg)),
                      const SizedBox(height: 12),
                      Text(_item.group, style: TextStyle(color: muted)),
                      const SizedBox(height: 20),
                      Text(
                          _item.plot.isNotEmpty
                              ? _item.plot
                              : 'Sem sinopse disponível.',
                          style: TextStyle(color: fg)),
                      const SizedBox(height: 24),
                      if (_item.url.isNotEmpty)
                        DpadItem(
                          zone: 'details',
                          element: 'play',
                          onSelect: () => _openPlayer(_item),
                          child: ElevatedButton.icon(
                            onPressed: () => _openPlayer(_item),
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('Reproduzir'),
                          ),
                        ),
                      if (_item.kind == Kind.series) ...[
                        const SizedBox(height: 24),
                        Text('Episódios',
                            style: AppType.rowTitle(fg).copyWith(fontSize: 18)),
                        if (_loadingEpisodes)
                          const CircularProgressIndicator()
                        else
                          for (final ep in _item.variants)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: DpadItem(
                                zone: 'episodes',
                                element: ep.name,
                                onSelect: () => _openPlayer(ep),
                                child: ListTile(
                                  tileColor: panel,
                                  title: Text(
                                      'T${ep.season}E${ep.episode} · ${ep.name}',
                                      style: TextStyle(color: fg)),
                                  onTap: () => _openPlayer(ep),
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
