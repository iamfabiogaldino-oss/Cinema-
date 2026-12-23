// CineCasa — app de IPTV para TV (M3U + Xtream Codes)
// Etapas: player completo, filmes/séries, perfis, EPG e QR code local.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

const accent = Color(0xFFFF4D5E); // coral CineCasa (identidade própria)
const bg = Color(0xFF0B0B10);
const panel = Color(0xFF17171F);
late SharedPreferences prefs;
const secure = FlutterSecureStorage();

String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

enum Kind { live, movie, series }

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
  });
  final String name,
      group,
      url,
      logo,
      series,
      plot,
      rating,
      epgId,
      xtreamSeriesId;
  final Kind kind;
  final int season, episode;
  String get key => url.isNotEmpty ? url : 'series:$xtreamSeriesId';
  Map<String, dynamic> toJson() => {
        'n': name,
        'g': group,
        'u': url,
        'l': logo,
        'k': kind.index,
        's': series,
        'se': season,
        'ep': episode,
        'p': plot,
        'r': rating,
        'e': epgId,
        'x': xtreamSeriesId,
      };
  factory Item.fromJson(Map<String, dynamic> j) => Item(
        name: j['n'] ?? '',
        group: j['g'] ?? 'Sem categoria',
        url: j['u'] ?? '',
        logo: j['l'] ?? '',
        kind: Kind.values[(j['k'] ?? 0) as int],
        series: j['s'] ?? '',
        season: j['se'] ?? 0,
        episode: j['ep'] ?? 0,
        plot: j['p'] ?? '',
        rating: j['r'] ?? '',
        epgId: j['e'] ?? '',
        xtreamSeriesId: j['x'] ?? '',
      );
}

class Source {
  Source(
      {required this.id,
      required this.name,
      required this.type,
      this.url = '',
      this.server = '',
      this.user = ''});
  final String id, name, type, url, server, user; // type: m3u | xtream
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type,
        'url': url,
        'server': server,
        'user': user
      };
  factory Source.fromJson(Map<String, dynamic> j) => Source(
      id: j['id'],
      name: j['name'] ?? 'Lista',
      type: j['type'] ?? 'm3u',
      url: j['url'] ?? '',
      server: j['server'] ?? '',
      user: j['user'] ?? '');
}

class Profile {
  Profile(
      {required this.id,
      required this.name,
      required this.color,
});
  final String id, name;
  final int color;
  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'color': color};
  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
      id: j['id'],
      name: j['name'] ?? 'Perfil',
      color: j['color'] ?? 0xFFE50914,
);
}

// ---------------- armazenamento ----------------
List<Source> loadSources() {
  final raw = prefs.getString('sources');
  if (raw != null) {
    return [for (final j in jsonDecode(raw) as List) Source.fromJson(j)];
  }
  // migra o formato antigo "nome\turl"
  final old = prefs.getStringList('lists') ?? [];
  final migrated = [
    for (final e in old)
      Source(
          id: newId(),
          name: e.split('\t').first,
          type: 'm3u',
          url: e.split('\t').last)
  ];
  if (migrated.isNotEmpty) saveSources(migrated);
  return migrated;
}

void saveSources(List<Source> s) =>
    prefs.setString('sources', jsonEncode([for (final e in s) e.toJson()]));

List<Profile> loadProfiles() {
  final raw = prefs.getString('profiles');
  if (raw == null) return [];
  return [for (final j in jsonDecode(raw) as List) Profile.fromJson(j)];
}

void saveProfiles(List<Profile> p) =>
    prefs.setString('profiles', jsonEncode([for (final e in p) e.toJson()]));

Future<String> sourcePassword(Source s) async {
  try {
    return await secure.read(key: 'pwd_${s.id}') ?? '';
  } catch (_) {
    return '';
  }
}

Future<void> setSourcePassword(Source s, String pwd) async {
  try {
    if (pwd.isEmpty) {
      await secure.delete(key: 'pwd_${s.id}');
    } else {
      await secure.write(key: 'pwd_${s.id}', value: pwd);
    }
  } catch (_) {}
}

// ---------------- parsing M3U ----------------
final _epRe =
    RegExp(r'^(.*?)[\s._-]*S(\d{1,2})[\s._-]*E(\d{1,3})', caseSensitive: false);

Kind classify(String name, String group, String url) {
  final g = group.toLowerCase();
  final u = url.toLowerCase();
  // 1) URL estilo Xtream é o sinal mais confiável
  if (u.contains('/series/')) return Kind.series;
  if (u.contains('/movie/')) return Kind.movie;
  if (u.contains('/live/')) return Kind.live;
  // 2) padrão de episódio no nome (S01E01, 1x01, T1 E1)
  if (_epRe.hasMatch(name) ||
      RegExp(r'\b\d{1,2}x\d{1,3}\b').hasMatch(name) ||
      RegExp(r'\bT\d{1,2}\s*E\d{1,3}\b', caseSensitive: false).hasMatch(name)) {
    return Kind.series;
  }
  // 3) grupo/categoria da lista
  if (g.contains('série') ||
      g.contains('serie') ||
      g.contains('temporada') ||
      g.contains('novela') ||
      g.contains('desenho') && g.contains('série')) {
    return Kind.series;
  }
  if (g.contains('filme') ||
      g.contains('movie') ||
      g.contains('vod') ||
      g.contains('cinema') ||
      g.contains('lançamento') ||
      g.contains('lancamento')) {
    return Kind.movie;
  }
  // 4) arquivo de vídeo direto tende a ser filme; stream .ts/.m3u8 é TV ao vivo
  if (RegExp(r'\.(mp4|mkv|avi|mov)(\?|$)').hasMatch(u)) return Kind.movie;
  return Kind.live;
}

({List<Item> items, String epgUrl}) parseM3u(String text) {
  final out = <Item>[];
  var epgUrl = '';
  String? name;
  var logo = '', group = 'Sem categoria', epgId = '';
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('#EXTM3U')) {
      epgUrl = RegExp(r'(?:url-tvg|x-tvg-url)="([^"]*)"')
              .firstMatch(line)
              ?.group(1) ??
          '';
    } else if (line.startsWith('#EXTINF')) {
      group = RegExp(r'group-title="([^"]*)"').firstMatch(line)?.group(1) ??
          'Sem categoria';
      logo = RegExp(r'tvg-logo="([^"]*)"').firstMatch(line)?.group(1) ?? '';
      epgId = RegExp(r'tvg-id="([^"]*)"').firstMatch(line)?.group(1) ?? '';
      name = line.substring(line.lastIndexOf(',') + 1).trim();
    } else if (line.isNotEmpty && !line.startsWith('#') && name != null) {
      final kind = classify(name, group, line);
      var series = '', season = 0, episode = 0;
      final m = _epRe.firstMatch(name) ??
          RegExp(r'^(.*?)\s+(\d{1,2})x(\d{1,3})\b').firstMatch(name) ??
          RegExp(r'^(.*?)\s+T(\d{1,2})\s*E(\d{1,3})\b', caseSensitive: false)
              .firstMatch(name);
      if (m != null) {
        series = m.group(1)!.replaceAll(RegExp(r'[\s._-]+$'), '').trim();
        season = int.parse(m.group(2)!);
        episode = int.parse(m.group(3)!);
      } else if (kind == Kind.series) {
        series = name;
      }
      out.add(Item(
          name: name,
          group: group,
          url: line,
          logo: logo,
          kind: kind,
          series: series,
          season: season,
          episode: episode,
          epgId: epgId));
      name = null;
    }
  }
  return (items: out, epgUrl: epgUrl);
}

// ---------------- Xtream Codes ----------------
String xtreamBase(Source s) {
  var server = s.server.trim();
  if (!server.startsWith('http')) server = 'http://$server';
  return server.replaceAll(RegExp(r'/$'), '');
}

Future<dynamic> xtreamApi(Source s, String pwd, String action,
    [Map<String, String> extra = const {}]) async {
  final uri =
      Uri.parse('${xtreamBase(s)}/player_api.php').replace(queryParameters: {
    'username': s.user,
    'password': pwd,
    'action': action,
    ...extra,
  });
  final res = await http.get(uri).timeout(const Duration(seconds: 60));
  if (res.statusCode != 200) throw 'erro ${res.statusCode}';
  return jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
}

Future<List<Item>> loadXtream(Source s, String pwd) async {
  final base = xtreamBase(s);
  final items = <Item>[];
  Future<Map<String, String>> cats(String action) async {
    try {
      final data = await xtreamApi(s, pwd, action);
      return {
        for (final c in data as List)
          '${c['category_id']}': '${c['category_name'] ?? 'Sem categoria'}'
      };
    } catch (_) {
      return {};
    }
  }

  final liveCats = await cats('get_live_categories');
  final live = await xtreamApi(s, pwd, 'get_live_streams');
  for (final c in live as List) {
    items.add(Item(
      name: '${c['name'] ?? ''}',
      group: liveCats['${c['category_id']}'] ?? 'TV ao vivo',
      url: '$base/live/${s.user}/$pwd/${c['stream_id']}.ts',
      logo: '${c['stream_icon'] ?? ''}',
      epgId: '${c['epg_channel_id'] ?? ''}',
    ));
  }
  final vodCats = await cats('get_vod_categories');
  try {
    final vod = await xtreamApi(s, pwd, 'get_vod_streams');
    for (final c in vod as List) {
      final ext = '${c['container_extension'] ?? 'mp4'}';
      items.add(Item(
        name: '${c['name'] ?? ''}',
        group: vodCats['${c['category_id']}'] ?? 'Filmes',
        url: '$base/movie/${s.user}/$pwd/${c['stream_id']}.$ext',
        logo: '${c['stream_icon'] ?? ''}',
        kind: Kind.movie,
        rating: '${c['rating'] ?? ''}',
      ));
    }
  } catch (_) {}
  final serCats = await cats('get_series_categories');
  try {
    final ser = await xtreamApi(s, pwd, 'get_series');
    for (final c in ser as List) {
      items.add(Item(
        name: '${c['name'] ?? ''}',
        group: serCats['${c['category_id']}'] ?? 'Séries',
        url: '',
        logo: '${c['cover'] ?? ''}',
        kind: Kind.series,
        series: '${c['name'] ?? ''}',
        plot: '${c['plot'] ?? ''}',
        rating: '${c['rating'] ?? ''}',
        xtreamSeriesId: '${c['series_id']}',
      ));
    }
  } catch (_) {}
  return items;
}

Future<List<Item>> loadXtreamEpisodes(Source s, String pwd, Item show) async {
  final base = xtreamBase(s);
  final data = await xtreamApi(
      s, pwd, 'get_series_info', {'series_id': show.xtreamSeriesId});
  final out = <Item>[];
  final episodes = (data['episodes'] ?? {}) as Map;
  episodes.forEach((seasonKey, list) {
    for (final ep in list as List) {
      final ext = '${ep['container_extension'] ?? 'mp4'}';
      final info = (ep['info'] ?? {}) as Map;
      out.add(Item(
        name: '${ep['title'] ?? 'Episódio ${ep['episode_num']}'}',
        group: show.group,
        url: '$base/series/${s.user}/$pwd/${ep['id']}.$ext',
        logo: '${info['movie_image'] ?? show.logo}',
        kind: Kind.series,
        series: show.name,
        season: int.tryParse('$seasonKey') ?? 0,
        episode: int.tryParse('${ep['episode_num']}') ?? 0,
        plot: '${info['plot'] ?? ''}',
      ));
    }
  });
  out.sort((a, b) => a.season != b.season
      ? a.season.compareTo(b.season)
      : a.episode.compareTo(b.episode));
  return out;
}

// ---------------- EPG (XMLTV) ----------------
class EpgEntry {
  EpgEntry(this.start, this.stop, this.title);
  final DateTime start, stop;
  final String title;
}

DateTime? parseXmltvDate(String s) {
  final m = RegExp(r'(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})\s*([+-]\d{4})?')
      .firstMatch(s);
  if (m == null) return null;
  var dt = DateTime.utc(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!));
  final tz = m.group(7);
  if (tz != null) {
    final sign = tz.startsWith('-') ? -1 : 1;
    final off = Duration(
        hours: int.parse(tz.substring(1, 3)),
        minutes: int.parse(tz.substring(3)));
    dt = dt.subtract(off * sign);
  }
  return dt.toLocal();
}

Map<String, List<EpgEntry>> parseEpg(String xml) {
  final out = <String, List<EpgEntry>>{};
  final re = RegExp(
      r'<programme start="([^"]+)" stop="([^"]+)" channel="([^"]+)">.*?<title[^>]*>([^<]*)</title>',
      dotAll: true);
  for (final m in re.allMatches(xml)) {
    final start = parseXmltvDate(m.group(1)!);
    final stop = parseXmltvDate(m.group(2)!);
    if (start == null || stop == null) continue;
    (out[m.group(3)!] ??= []).add(EpgEntry(start, stop, m.group(4)!.trim()));
  }
  return out;
}

// ---------------- estado global simples ----------------
class AppState {
  static Profile? profile;
  static List<Item> items = [];
  static Source? source;
  static Map<String, List<EpgEntry>> epg = {};
  static bool loading = false;

  static String get pid => profile?.id ?? 'default';
  static Set<String> get favs =>
      (prefs.getStringList('favs_$pid') ?? prefs.getStringList('favs') ?? [])
          .toSet();
  static void toggleFav(Item it) {
    final f = favs;
    f.contains(it.key) ? f.remove(it.key) : f.add(it.key);
    prefs.setStringList('favs_$pid', f.toList());
  }

  static List<String> get history => prefs.getStringList('hist_$pid') ?? [];
  static void pushHistory(Item it) {
    final h = history..remove(it.key);
    h.insert(0, it.key);
    prefs.setStringList('hist_$pid', h.take(60).toList());
  }

  static int progressOf(Item it) =>
      prefs.getInt('prog_${pid}_${it.key.hashCode}') ?? 0;
  static double progressFraction(Item it) {
    final dur = prefs.getInt('dur_${pid}_${it.key.hashCode}') ?? 0;
    if (dur <= 0) return 0;
    return (progressOf(it) / dur).clamp(0.0, 1.0);
  }
  static void saveProgress(Item it, int seconds, int duration) {
    if (duration > 0 && seconds > duration - 30) {
      prefs.remove('prog_${pid}_${it.key.hashCode}');
    } else if (seconds > 10) {
      prefs.setInt('prog_${pid}_${it.key.hashCode}', seconds);
      prefs.setInt('dur_${pid}_${it.key.hashCode}', duration);
    }
  }

  static List<Item> visible(List<Item> list) => list;

  static Item? byKey(String key) {
    for (final i in items) {
      if (i.key == key) return i;
    }
    return null;
  }

  static EpgEntry? epgNow(Item it) {
    final list = epg[it.epgId] ?? epg[it.name];
    if (list == null) return null;
    final now = DateTime.now();
    for (final e in list) {
      if (now.isAfter(e.start) && now.isBefore(e.stop)) return e;
    }
    return null;
  }

  static EpgEntry? epgNext(Item it) {
    final list = epg[it.epgId] ?? epg[it.name];
    if (list == null) return null;
    final now = DateTime.now();
    for (final e in list) {
      if (e.start.isAfter(now)) return e;
    }
    return null;
  }
}

Future<void> loadSourceItems(Source s, {bool force = false}) async {
  AppState.source = s;
  AppState.loading = true;
  final cacheKey = 'cache_${s.id}';
  if (!force) {
    final cached = prefs.getString(cacheKey);
    if (cached != null) {
      try {
        AppState.items = [
          for (final j in jsonDecode(cached) as List) Item.fromJson(j)
        ];
      } catch (_) {}
    }
  }
  try {
    List<Item> items;
    String epgUrl = '';
    if (s.type == 'xtream') {
      final pwd = await sourcePassword(s);
      items = await loadXtream(s, pwd);
      epgUrl = '${xtreamBase(s)}/xmltv.php?username=${s.user}&password=$pwd';
    } else {
      final res =
          await http.get(Uri.parse(s.url)).timeout(const Duration(seconds: 90));
      if (res.statusCode != 200) throw 'erro ${res.statusCode}';
      final parsed = parseM3u(utf8.decode(res.bodyBytes, allowMalformed: true));
      items = parsed.items;
      epgUrl = parsed.epgUrl;
    }
    if (items.isNotEmpty) {
      AppState.items = items;
      // cache (limita para não estourar o armazenamento)
      try {
        prefs.setString(cacheKey,
            jsonEncode([for (final i in items.take(20000)) i.toJson()]));
      } catch (_) {}
    }
    if (epgUrl.isNotEmpty) {
      unawaited(http
          .get(Uri.parse(epgUrl))
          .timeout(const Duration(seconds: 60))
          .then((r) {
        if (r.statusCode == 200) {
          AppState.epg =
              parseEpg(utf8.decode(r.bodyBytes, allowMalformed: true));
        }
      }).catchError((_) {}));
    }
  } finally {
    AppState.loading = false;
  }
}

// ---------------- utilidades de UI ----------------
Widget onMenu(VoidCallback action, Widget child) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.contextMenu): action},
    child: child);

// Formulário pensado para controle remoto (Fire TV):
// - o foco inicial fica no primeiro CAMPO (cartão), nunca preso num TextField;
// - setas ↑/↓ navegam entre campos e botões, com borda branca bem visível;
// - OK/Select no campo abre a edição (teclado do Fire TV);
// - na edição, OK/Enter no teclado ou "Salvar campo" confirma; Voltar cancela a edição;
// - Voltar na lista de campos fecha o formulário sem salvar.
Future<List<String>?> ask(
    BuildContext context, String title, List<String> labels,
    {List<String> initial = const [], List<bool> obscure = const []}) {
  return Navigator.push<List<String>>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => AskPage(
          title: title, labels: labels, initial: initial, obscure: obscure),
    ),
  );
}

class AskPage extends StatefulWidget {
  const AskPage(
      {super.key,
      required this.title,
      required this.labels,
      this.initial = const [],
      this.obscure = const []});
  final String title;
  final List<String> labels, initial;
  final List<bool> obscure;
  @override
  State<AskPage> createState() => _AskPageState();
}

class _AskPageState extends State<AskPage> {
  late final values = [
    for (var i = 0; i < widget.labels.length; i++)
      i < widget.initial.length ? widget.initial[i] : ''
  ];
  int editing = -1;
  final editController = TextEditingController();
  final editFocus = FocusNode();

  @override
  void dispose() {
    editController.dispose();
    editFocus.dispose();
    super.dispose();
  }

  void _startEdit(int i) {
    setState(() {
      editing = i;
      editController.text = values[i];
      editController.selection =
          TextSelection.collapsed(offset: editController.text.length);
    });
    WidgetsBinding.instance
        .addPostFrameCallback((_) => editFocus.requestFocus());
  }

  void _saveEdit() {
    setState(() {
      values[editing] = editController.text.trim();
      editing = -1;
    });
  }

  String _shown(int i) {
    if (values[i].isEmpty) return 'Toque OK para digitar';
    if (i < widget.obscure.length && widget.obscure[i]) return '••••••';
    return values[i];
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: editing < 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && editing >= 0) setState(() => editing = -1);
      },
      child: Scaffold(
        appBar: AppBar(backgroundColor: bg, title: Text(widget.title)),
        body: Center(
          child: SizedBox(
            width: 640,
            child: editing >= 0
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.labels[editing],
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 12),
                          TextField