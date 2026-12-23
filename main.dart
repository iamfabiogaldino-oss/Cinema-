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
final _epRe = RegExp(
    r'^(.*?)[\s._-]*S(\d{1,2})[\s._-]*(?:EP?|E)(\d{1,3})',
    caseSensitive: false);

/// Remove etiquetas de qualidade/idioma e pontuação solta do nome da série.
String cleanSeriesName(String raw) {
  var n = raw
      .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'\((?:19|20)\d{2}\)'), ' ')
      .replaceAll(
          RegExp(
              r'\b(?:HD|FHD|UHD|4K|1080p|720p|480p|LEG|LEGENDADO|DUB|DUBLADO|DUAL|COMPLETA?|TEMPORADA\s*\d+)\b',
              caseSensitive: false),
          ' ')
      .replaceAll(RegExp(r'[._]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  n = n.replaceAll(RegExp(r'^[\s\-–—:|]+|[\s\-–—:|]+$'), '').trim();
  return n.isEmpty ? raw.trim() : n;
}

/// Chave normalizada para agrupar a mesma série mesmo com grafias diferentes.
String seriesKey(String raw) {
  var n = cleanSeriesName(raw).toLowerCase();
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  for (var i = 0; i < from.length; i++) {
    n = n.replaceAll(from[i], to[i]);
  }
  return n.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

/// Título limpo do episódio, sem repetir nome da série nem S01E01.
String cleanEpisodeTitle(Item ep) {
  var n = ep.name;
  final m = _epRe.firstMatch(n);
  if (m != null) n = n.substring(m.end);
  n = n
      .replaceAll(RegExp(r'^[\s\-–—:|]+'), '')
      .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'[._]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (n.isEmpty || seriesKey(n) == seriesKey(ep.series)) {
    return ep.episode > 0 ? 'Episódio ${ep.episode}' : ep.name;
  }
  return n;
}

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
      RegExp(r'\bT\d{1,2}\s*EP?\d{1,3}\b', caseSensitive: false)
          .hasMatch(name) ||
      RegExp(r'temporada\s*\d+.*(?:epis[oó]dio|ep)\s*\d+',
              caseSensitive: false)
          .hasMatch(name)) {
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
          RegExp(r'^(.*?)\s+T(\d{1,2})\s*EP?(\d{1,3})\b',
                  caseSensitive: false)
              .firstMatch(name) ??
          RegExp(
                  r'^(.*?)[\s\-–—:|]*temporada\s*(\d{1,2})[\s\-–—:|]*(?:epis[oó]dio|ep)\s*(\d{1,3})',
                  caseSensitive: false)
              .firstMatch(name);
      if (m != null) {
        series = cleanSeriesName(m.group(1)!);
        season = int.parse(m.group(2)!);
        episode = int.parse(m.group(3)!);
      } else if (kind == Kind.series) {
        // sem padrão de episódio: tenta "Nome - Episódio 5" / "Nome Ep 5"
        final em = RegExp(
                r'^(.*?)[\s\-–—:|]+(?:epis[oó]dio|ep|cap[ií]tulo)\s*(\d{1,3})\b',
                caseSensitive: false)
            .firstMatch(name);
        if (em != null) {
          series = cleanSeriesName(em.group(1)!);
          season = 1;
          episode = int.parse(em.group(2)!);
        } else {
          series = cleanSeriesName(name);
        }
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
        series: cleanSeriesName('${c['name'] ?? ''}'),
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
        series: cleanSeriesName(show.name),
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
                          TextField(
                            controller: editController,
                            focusNode: editFocus,
                            autofocus: true,
                            obscureText: editing < widget.obscure.length &&
                                widget.obscure[editing],
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _saveEdit(),
                            style: const TextStyle(fontSize: 20),
                            decoration: const InputDecoration(
                              filled: true,
                              fillColor: panel,
                              border: OutlineInputBorder(
                                  borderSide: BorderSide(
                                      color: Colors.white, width: 2)),
                              focusedBorder: OutlineInputBorder(
                                  borderSide:
                                      BorderSide(color: accent, width: 3)),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                              'Digite com o teclado da TV. OK/Enter confirma o campo. Voltar cancela.',
                              style: TextStyle(color: Colors.white54)),
                          const SizedBox(height: 16),
                          Row(children: [
                            FilledButton.icon(
                              onPressed: _saveEdit,
                              icon: const Icon(Icons.check),
                              label: const Text('Salvar campo'),
                            ),
                            const SizedBox(width: 12),
                            OutlinedButton(
                              onPressed: () => setState(() => editing = -1),
                              child: const Text('Cancelar'),
                            ),
                          ]),
                        ]),
                  )
                : ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(24),
                    children: [
                      const Text(
                          'Use as setas do controle para navegar e OK para editar cada campo.',
                          style: TextStyle(color: Colors.white54)),
                      const SizedBox(height: 16),
                      for (var i = 0; i < widget.labels.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: FocusBox(
                            autofocus: i == 0,
                            onTap: () => _startEdit(i),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                  color: panel,
                                  borderRadius: BorderRadius.circular(8)),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(widget.labels[i],
                                        style: const TextStyle(
                                            color: Colors.white54,
                                            fontSize: 14)),
                                    const SizedBox(height: 4),
                                    Text(_shown(i),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 19,
                                            color: values[i].isEmpty
                                                ? Colors.white38
                                                : Colors.white)),
                                  ]),
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Row(children: [
                        FilledButton.icon(
                          onPressed: () => Navigator.pop(context, values),
                          icon: const Icon(Icons.check),
                          label: const Text('Confirmar'),
                        ),
                        const SizedBox(width: 12),
                        OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancelar'),
                        ),
                      ]),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

Future<bool> confirm(BuildContext context, String title, String msg) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      backgroundColor: panel,
      title: Text(title),
      content: Text(msg),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Não')),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sim')),
      ],
    ),
  );
  return r ?? false;
}

class FocusBox extends StatefulWidget {
  const FocusBox(
      {super.key,
      required this.child,
      required this.onTap,
      this.autofocus = false,
      this.onFocus});
  final Widget child;
  final VoidCallback onTap;
  final bool autofocus;
  final VoidCallback? onFocus;
  @override
  State<FocusBox> createState() => _FocusBoxState();
}

class _FocusBoxState extends State<FocusBox> {
  bool on = false;
  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: on ? 1.08 : 1,
        duration: const Duration(milliseconds: 140),
        child: InkWell(
          autofocus: widget.autofocus,
          canRequestFocus: true,
          onTap: widget.onTap,
          onFocusChange: (v) {
            setState(() => on = v);
            if (v) {
              widget.onFocus?.call();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  Scrollable.ensureVisible(context,
                      alignment: 0.5,
                      duration: const Duration(milliseconds: 220));
                }
              });
            }
          },
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  width: 3, color: on ? Colors.white : Colors.transparent),
              boxShadow: on
                  ? const [
                      BoxShadow(
                          color: Colors.black54,
                          blurRadius: 18,
                          offset: Offset(0, 8))
                    ]
                  : null,
            ),
            child: widget.child,
          ),
        ),
      );
}

class Poster extends StatelessWidget {
  const Poster(
      {super.key,
      required this.item,
      required this.onTap,
      this.autofocus = false,
      this.onFocus,
      this.width = 150});
  final Item item;
  final VoidCallback onTap;
  final bool autofocus;
  final VoidCallback? onFocus;
  final double width;
  @override
  Widget build(BuildContext context) {
    final displayName =
        item.kind == Kind.series && item.series.isNotEmpty ? item.series : item.name;
    final fav = AppState.favs.contains(item.key);
    final prog = AppState.progressOf(item);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: FocusBox(
        autofocus: autofocus,
        onTap: onTap,
        onFocus: onFocus,
        child: Container(
          width: width,
          height: width * 1.35,
          decoration: BoxDecoration(
              color: panel, borderRadius: BorderRadius.circular(12)),
          clipBehavior: Clip.antiAlias,
          child: Stack(fit: StackFit.expand, children: [
            item.logo.isEmpty
                ? Center(
                    child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(displayName,
                            maxLines: 4, textAlign: TextAlign.center)))
                : Image.network(item.logo,
                    fit: BoxFit.cover,
                    cacheWidth: 300,
                    errorBuilder: (_, __, ___) => Center(
                        child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(displayName,
                                maxLines: 4, textAlign: TextAlign.center)))),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
                decoration: const BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black87])),
                child: Text(displayName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ),
            if (fav)
              const Positioned(
                  top: 4,
                  right: 4,
                  child: Icon(Icons.star, color: Colors.amber, size: 18)),
            if (prog > 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(
                  value: AppState.progressFraction(item),
                  minHeight: 4,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation(accent),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

String fmtDur(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  return h > 0
      ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
      : '$m:${s.toString().padLeft(2, '0')}';
}

// ---------------- player ----------------
class PlayerPage extends StatefulWidget {
  const PlayerPage(
      {super.key,
      required this.item,
      this.queue = const [],
      this.liveList = const []});
  final Item item;
  final List<Item> queue; // próximos episódios
  final List<Item> liveList; // canais para zap
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late Item item = widget.item;
  late final player = Player();
  late final controller = VideoController(player);
  final subs = <StreamSubscription>[];
  bool controls = true, error = false, showChannels = false;
  // Foco persistente da tela: quando os controles somem, o foco volta para
  // cá. Antes o botão focado era removido da árvore, o foco se perdia e
  // nenhuma tecla do controle chegava mais ao player.
  final rootFocus = FocusNode(debugLabel: 'player-root');
  final pauseFocus = FocusNode(debugLabel: 'player-pause');
  double? scrubValue;
  Offset? doubleTapPos;
  int retries = 0, aspectIdx = 0, nextCountdown = -1;
  bool nextCancelled = false;
  Timer? hideTimer, saveTimer, countdownTimer;
  static const fits = [BoxFit.contain, BoxFit.cover, BoxFit.fill];
  static const fitNames = ['Ajustar', 'Preencher', 'Esticar'];

  bool get isLive => item.kind == Kind.live;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    AppState.pushHistory(item);
    subs.add(player.stream.error.listen((_) => _onError()));
    subs.add(player.stream.completed.listen((done) {
      if (done && isLive) _onError();
      if (done && !isLive) _startNextCountdown(immediate: true);
    }));
    subs.add(player.stream.position.listen((pos) {
      final dur = player.state.duration;
      if (!isLive &&
          dur > Duration.zero &&
          pos > dur - const Duration(seconds: 20) &&
          widget.queue.isNotEmpty &&
          nextCountdown < 0 &&
          !nextCancelled) {
        _startNextCountdown();
      }
    }));
    saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!isLive) {
        AppState.saveProgress(item, player.state.position.inSeconds,
            player.state.duration.inSeconds);
      }
    });
    _open(item, resume: true);
    _showControls();
  }

  Future<void> _open(Item it, {bool resume = false}) async {
    setState(() {
      error = false;
      nextCountdown = -1;
    });
    await player.open(Media(it.url));
    if (resume && !isLive) {
      final p = AppState.progressOf(it);
      if (p > 10) {
        await Future.delayed(const Duration(milliseconds: 800));
        await player.seek(Duration(seconds: p));
      }
    }
  }

  void _onError() {
    if (!mounted) return;
    if (retries < 3) {
      retries++;
      setState(() => error = true);
      Future.delayed(Duration(seconds: 2 * retries), () {
        if (mounted) _open(item);
      });
    } else {
      setState(() => error = true);
    }
  }

  void _startNextCountdown({bool immediate = false}) {
    if (widget.queue.isEmpty || nextCountdown >= 0 || !mounted) return;
    setState(() => nextCountdown = immediate ? 5 : 10);
    countdownTimer?.cancel();
    countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => nextCountdown--);
      if (nextCountdown <= 0) {
        t.cancel();
        _playNext();
      }
    });
  }

  void _playNext() {
    if (widget.queue.isEmpty) return;
    final next = widget.queue.first;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
          builder: (_) =>
              PlayerPage(item: next, queue: widget.queue.skip(1).toList())),
    );
  }

  void _zap(int dir) {
    if (widget.liveList.isEmpty) return;
    var idx = widget.liveList.indexWhere((i) => i.key == item.key);
    idx = (idx + dir) % widget.liveList.length;
    if (idx < 0) idx += widget.liveList.length;
    setState(() {
      item = widget.liveList[idx];
      retries = 0;
    });
    AppState.pushHistory(item);
    _open(item);
    _showControls();
  }

  void _showControls({bool focusPause = false}) {
    if (!mounted) return;
    final wasHidden = !controls;
    setState(() => controls = true);
    if (focusPause || wasHidden) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && controls) pauseFocus.requestFocus();
      });
    }
    hideTimer?.cancel();
    hideTimer = Timer(const Duration(seconds: 6), () {
      // não esconde pausado, com canais abertos ou arrastando a barra
      if (!mounted || showChannels || scrubValue != null) return;
      if (!player.state.playing) return;
      _hideControls();
    });
  }

  void _hideControls() {
    if (!mounted) return;
    hideTimer?.cancel();
    setState(() => controls = false);
    // devolve o foco à tela para as teclas continuarem chegando
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) rootFocus.requestFocus();
    });
  }

  void _togglePlay() {
    player.playOrPause();
    _showControls(focusPause: true);
  }

  void _seekBy(int seconds) {
    if (isLive) return;
    final target = player.state.position + Duration(seconds: seconds);
    player.seek(target < Duration.zero ? Duration.zero : target);
    _showControls();
  }

  Future<void> _pickTrack(String title, List<String> labels,
      Future<void> Function(int) apply) async {
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => SimpleDialog(
        backgroundColor: panel,
        title: Text(title),
        children: [
          for (var i = 0; i < labels.length; i++)
            ListTile(
              autofocus: i == 0,
              title: Text(labels[i]),
              onTap: () => Navigator.pop(context, i),
            ),
        ],
      ),
    );
    if (choice != null) await apply(choice);
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    saveTimer?.cancel();
    countdownTimer?.cancel();
    for (final s in subs) {
      s.cancel();
    }
    if (!isLive) {
      AppState.saveProgress(item, player.state.position.inSeconds,
          player.state.duration.inSeconds);
    }
    WakelockPlus.disable();
    rootFocus.dispose();
    pauseFocus.dispose();
    player.dispose();
    super.dispose();
  }

  KeyEventResult _keys(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    final isSelect = k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.space ||
        k == LogicalKeyboardKey.gameButtonA;
    // Voltar/Escape: fecha canais, depois controles, só então sai
    if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.goBack ||
        k == LogicalKeyboardKey.browserBack) {
      if (showChannels) {
        setState(() => showChannels = false);
        _showControls(focusPause: true);
      } else if (controls) {
        _hideControls();
      } else {
        Navigator.maybePop(context);
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlayPause || isSelect) {
      // com controles abertos, OK num botão focado é tratado pelo botão e
      // nem chega aqui; chegando aqui (foco na tela), pausa/retoma
      _togglePlay();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlay) {
      player.play();
      _showControls();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPause) {
      player.pause();
      _showControls(focusPause: true);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(10);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaRewind) {
      _seekBy(-10);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.channelUp && isLive) {
      _zap(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.channelDown && isLive) {
      _zap(-1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight) {
      if (!controls) {
        // controles fechados: setas adiantam/voltam 10s
        _seekBy(k == LogicalKeyboardKey.arrowRight ? 10 : -10);
        return KeyEventResult.handled;
      }
      // controles abertos: navega entre botões/barra (traversal padrão)
      _showControls();
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown) {
      if (!controls && isLive) {
        _zap(k == LogicalKeyboardKey.arrowUp ? 1 : -1);
        return KeyEventResult.handled;
      }
      if (!controls) _showControls(focusPause: true);
      return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final epgNow = isLive ? AppState.epgNow(item) : null;
    final epgNext = isLive ? AppState.epgNext(item) : null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (showChannels) {
          setState(() => showChannels = false);
          _showControls(focusPause: true);
        } else if (controls) {
          _hideControls();
        } else {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: rootFocus,
        autofocus: true,
        onKeyEvent: _keys,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _togglePlay,
          onDoubleTapDown: (d) => doubleTapPos = d.globalPosition,
          onDoubleTap: () {
            final w = MediaQuery.of(context).size.width;
            _seekBy((doubleTapPos?.dx ?? 0) > w / 2 ? 10 : -10);
          },
          child: Stack(fit: StackFit.expand, children: [
          Video(
              controller: controller,
              controls: NoVideoControls,
              fit: fits[aspectIdx]),
          if (error)
            Center(
              child: Container(
                padding: const EdgeInsets.all(20),
                color: Colors.black87,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.signal_wifi_off, size: 48, color: accent),
                  const SizedBox(height: 10),
                  Text(retries < 3
                      ? 'Sinal caiu. Reconectando... (tentativa $retries de 3)'
                      : 'Não foi possível tocar este canal/vídeo. Verifique a lista e a internet.'),
                  const SizedBox(height: 10),
                  FilledButton(
                    autofocus: true,
                    onPressed: () {
                      retries = 0;
                      _open(item);
                    },
                    child: const Text('Tentar de novo'),
                  ),
                ]),
              ),
            ),
          if (nextCountdown >= 0 && widget.queue.isNotEmpty)
            Positioned(
              right: 24,
              bottom: 90,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(10)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('Próximo episódio em $nextCountdown s'),
                  Text(widget.queue.first.name,
                      maxLines: 1,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    FilledButton(
                        onPressed: _playNext,
                        child: const Text('Assistir agora')),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      autofocus: true,
                      onPressed: () {
                        countdownTimer?.cancel();
                        setState(() {
                          nextCountdown = -1;
                          nextCancelled = true;
                        });
                      },
                      child: const Text('Cancelar'),
                    ),
                  ]),
                ]),
              ),
            ),
          if (showChannels)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 340,
              child: Container(
                color: Colors.black87,
                child: ListView.builder(
                  itemCount: widget.liveList.length,
                  itemBuilder: (_, i) {
                    final ch = widget.liveList[i];
                    final now = AppState.epgNow(ch);
                    return ListTile(
                      autofocus: ch.key == item.key,
                      selected: ch.key == item.key,
                      title: Text(ch.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: now == null
                          ? null
                          : Text(now.title,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () {
                        setState(() {
                          item = ch;
                          showChannels = false;
                          retries = 0;
                        });
                        _open(ch);
                        _showControls();
                      },
                    );
                  },
                ),
              ),
            ),
          if (controls)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(24, 30, 24, 16),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87]),
                ),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.name,
                          style: const TextStyle(
                              fontSize: 22, fontWeight: FontWeight.bold)),
                      if (epgNow != null)
                        Text('Agora: ${epgNow.title}  •  '
                            '${fmtDur(epgNow.start.difference(DateTime.now()).abs())} restantes'),
                      if (epgNext != null) Text('A seguir: ${epgNext.title}'),
                      if (!isLive)
                        StreamBuilder<Duration>(
                          stream: player.stream.position,
                          builder: (_, snap) {
                            final pos = snap.data ?? Duration.zero;
                            final dur = player.state.duration;
                            final maxV = max(1, dur.inSeconds).toDouble();
                            return Row(children: [
                              Text(fmtDur(scrubValue == null
                                  ? pos
                                  : Duration(seconds: scrubValue!.round()))),
                              Expanded(
                                child: Slider(
                                  value: (scrubValue ??
                                          pos.inSeconds.toDouble())
                                      .clamp(0, maxV),
                                  max: maxV,
                                  activeColor: accent,
                                  onChangeStart: (v) {
                                    hideTimer?.cancel();
                                    setState(() => scrubValue = v);
                                  },
                                  onChanged: (v) =>
                                      setState(() => scrubValue = v),
                                  onChangeEnd: (v) {
                                    player.seek(Duration(seconds: v.round()));
                                    setState(() => scrubValue = null);
                                    _showControls();
                                  },
                                ),
                              ),
                              Text(fmtDur(dur)),
                            ]);
                          },
                        ),
                      Row(children: [
                        IconButton(
                          focusNode: pauseFocus,
                          iconSize: 34,
                          onPressed: _togglePlay,
                          icon: StreamBuilder<bool>(
                            stream: player.stream.playing,
                            builder: (_, s) => Icon((s.data ?? true)
                                ? Icons.pause
                                : Icons.play_arrow),
                          ),
                        ),
                        if (!isLive) ...[
                          IconButton(
                              iconSize: 30,
                              onPressed: () => _seekBy(-10),
                              icon: const Icon(Icons.replay_10)),
                          IconButton(
                              iconSize: 30,
                              onPressed: () => _seekBy(10),
                              icon: const Icon(Icons.forward_10)),
                        ],
                        if (isLive)
                          TextButton.icon(
                            onPressed: () {
                              setState(() => showChannels = !showChannels);
                              _showControls();
                            },
                            icon: const Icon(Icons.list),
                            label: const Text('Canais'),
                          ),
                        TextButton.icon(
                          onPressed: () => setState(() {
                            aspectIdx = (aspectIdx + 1) % fits.length;
                            _showControls();
                          }),
                          icon: const Icon(Icons.aspect_ratio),
                          label: Text(fitNames[aspectIdx]),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            final tracks = player.state.tracks.audio;
                            _pickTrack(
                                'Áudio',
                                [
                                  for (final t in tracks)
                                    t.title ?? t.language ?? t.id
                                ],
                                (i) => player.setAudioTrack(tracks[i]));
                          },
                          icon: const Icon(Icons.audiotrack),
                          label: const Text('Áudio'),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            final tracks = player.state.tracks.subtitle;
                            _pickTrack(
                                'Legenda',
                                [
                                  for (final t in tracks)
                                    t.title ?? t.language ?? t.id
                                ],
                                (i) => player.setSubtitleTrack(tracks[i]));
                          },
                          icon: const Icon(Icons.subtitles),
                          label: const Text('Legenda'),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            final tracks = player.state.tracks.video;
                            _pickTrack(
                                'Qualidade',
                                [
                                  for (final t in tracks)
                                    '${t.w ?? ''}x${t.h ?? ''} ${t.id}'
                                ],
                                (i) => player.setVideoTrack(tracks[i]));
                          },
                          icon: const Icon(Icons.high_quality),
                          label: const Text('Qualidade'),
                        ),
                        const Spacer(),
                        IconButton(
                          iconSize: 30,
                          onPressed: () =>
                              setState(() => AppState.toggleFav(item)),
                          icon: Icon(AppState.favs.contains(item.key)
                              ? Icons.star
                              : Icons.star_border),
                        ),
                      ]),
                    ]),
              ),
            ),
          ]),
        ),
      ),
      ),
    );
  }
}

// ---------------- detalhe (filme/série) ----------------
class DetailPage extends StatefulWidget {
  const DetailPage({super.key, required this.item});
  final Item item;
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  List<Item> episodes = [];
  bool loading = true;
  String error = '';
  String plot = '';
  String cover = '';
  int? selectedSeason;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final it = widget.item;
    plot = it.plot;
    cover = it.logo;
    try {
      if (it.kind == Kind.movie &&
          AppState.source?.type == 'xtream' &&
          it.url.contains('/movie/')) {
        final pwd = await sourcePassword(AppState.source!);
        final id = it.url.split('/').last.split('.').first;
        final data = await xtreamApi(
            AppState.source!, pwd, 'get_vod_info', {'vod_id': id});
        final info = (data['info'] ?? {}) as Map;
        if ('${info['plot'] ?? ''}'.isNotEmpty) plot = '${info['plot']}';
        if ('${info['movie_image'] ?? ''}'.isNotEmpty) {
          cover = '${info['movie_image']}';
        }
      }
      if (it.kind == Kind.series &&
          it.xtreamSeriesId.isNotEmpty &&
          AppState.source != null) {
        final pwd = await sourcePassword(AppState.source!);
        episodes = await loadXtreamEpisodes(AppState.source!, pwd, it);
      } else if (it.kind == Kind.series) {
        final key = seriesKey(it.series.isNotEmpty ? it.series : it.name);
        final seen = <String>{};
        episodes = AppState.items
            .where((e) =>
                e.kind == Kind.series &&
                e.url.isNotEmpty &&
                seriesKey(e.series.isNotEmpty ? e.series : e.name) == key)
            .where((e) => e.episode == 0 ||
                seen.add('${e.season}x${e.episode}'))
            .toList()
          ..sort((a, b) => a.season != b.season
              ? a.season.compareTo(b.season)
              : a.episode.compareTo(b.episode));
      }
      // também limpa duplicatas vindas do Xtream
      if (episodes.isNotEmpty) {
        final seen = <String>{};
        episodes = episodes
            .where((e) => e.episode == 0 ||
                seen.add('${e.season}x${e.episode}'))
            .toList();
      }
    } catch (e) {
      error = 'Não consegui carregar os episódios ($e).';
    }
    if (mounted) setState(() => loading = false);
  }

  void _play(Item it, List<Item> queue) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => PlayerPage(item: it, queue: queue)),
      );

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final seasons = <int, List<Item>>{};
    for (final e in episodes) {
      (seasons[e.season] ??= []).add(e);
    }
    return Scaffold(
      appBar: AppBar(
          backgroundColor: bg,
          title: Text(it.series.isNotEmpty ? it.series : it.name)),
      body: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: cover.isEmpty
                  ? Container(
                      width: 220,
                      height: 320,
                      color: panel,
                      child: const Icon(Icons.movie, size: 80))
                  : Image.network(it.logo,
                      width: 220,
                      height: 320,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                          width: 220,
                          height: 320,
                          color: panel,
                          child: const Icon(Icons.movie, size: 80))),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              autofocus: true,
              onPressed: () {
                if (it.kind == Kind.movie) {
                  _play(it, const []);
                } else if (episodes.isNotEmpty) {
                  // continua do episódio em andamento, se houver
                  var idx =
                      episodes.indexWhere((e) => AppState.progressOf(e) > 0);
                  if (idx < 0) idx = 0;
                  _play(episodes[idx], episodes.skip(idx + 1).toList());
                }
              },
              icon: const Icon(Icons.play_arrow),
              label: Text(AppState.progressOf(it) > 0 ||
                      episodes.any((e) => AppState.progressOf(e) > 0)
                  ? 'Continuar'
                  : 'Assistir'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => setState(() => AppState.toggleFav(it)),
              icon: Icon(AppState.favs.contains(it.key)
                  ? Icons.star
                  : Icons.star_border),
              label: const Text('Minha lista'),
            ),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.all(24), children: [
            Text(it.series.isNotEmpty ? it.series : it.name,
                style:
                    const TextStyle(fontSize: 32, fontWeight: FontWeight.bold)),
            if (it.rating.isNotEmpty && it.rating != '0')
              Text('⭐ ${it.rating}', style: const TextStyle(fontSize: 16)),
            if (plot.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(plot, style: const TextStyle(fontSize: 16, height: 1.4)),
            ] else
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text('Sinopse não fornecida pela lista.',
                    style: TextStyle(color: Colors.white54)),
              ),
            const SizedBox(height: 20),
            if (loading)
              const Center(child: CircularProgressIndicator(color: accent)),
            if (error.isNotEmpty) Text(error),
            if (seasons.isNotEmpty) ...[
              Builder(builder: (context) {
                final seasonKeys = seasons.keys.toList()..sort();
                final current = (selectedSeason != null &&
                        seasons.containsKey(selectedSeason))
                    ? selectedSeason!
                    : seasonKeys.first;
                final eps = seasons[current]!;
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final season in seasonKeys)
                          ChoiceChip(
                            label: Text(season == 0
                                ? 'Episódios'
                                : 'Temporada $season'),
                            selected: season == current,
                            onSelected: (_) =>
                                setState(() => selectedSeason = season),
                          ),
                      ]),
                      const SizedBox(height: 12),
                      Text(
                          '${eps.length} ${eps.length == 1 ? 'episódio' : 'episódios'}',
                          style: const TextStyle(color: Colors.white54)),
                      const SizedBox(height: 4),
                      for (final ep in eps)
                        ListTile(
                          leading: CircleAvatar(
                            backgroundColor: panel,
                            child: Text(ep.episode > 0 ? '${ep.episode}' : '▶',
                                style: const TextStyle(fontSize: 14)),
                          ),
                          title: Text(ep.episode > 0
                              ? 'Episódio ${ep.episode} — ${cleanEpisodeTitle(ep)}'
                              : cleanEpisodeTitle(ep)),
                          subtitle:
                              ep.plot.isEmpty ? null : Text(ep.plot, maxLines: 2),
                          trailing: AppState.progressOf(ep) > 0
                              ? const Icon(Icons.play_circle_fill, color: accent)
                              : const Icon(Icons.play_circle_outline),
                          onTap: () {
                            final idx = episodes.indexOf(ep);
                            _play(ep, episodes.skip(idx + 1).toList());
                          },
                        ),
                      const SizedBox(height: 16),
                    ]);
              }),
            ],
            Builder(builder: (context) {
              var suggested = AppState.visible(AppState.items
                  .where((e) =>
                      e.kind == it.kind &&
                      e.group == it.group &&
                      e.key != it.key)
                  .toList());
              if (it.kind == Kind.series) suggested = dedupeSeries(suggested);
              if (suggested.isEmpty) return const SizedBox.shrink();
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 10),
                    const Text('Sugeridos para você',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 235,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: min(suggested.length, 30),
                        itemBuilder: (_, i) => Poster(
                          item: suggested[i],
                          onTap: () => Navigator.pushReplacement(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      DetailPage(item: suggested[i]))),
                        ),
                      ),
                    ),
                  ]);
            }),
          ]),
        ),
      ]),
    );
  }
}

// agrupa séries em um cartão por série (chave normalizada, sem episódios
// soltos nem duplicatas por grafia), ordenado pelo nome limpo
List<Item> dedupeSeries(List<Item> list) {
  final byKey = <String, Item>{};
  for (final i in list) {
    final k = i.xtreamSeriesId.isNotEmpty
        ? 'x${i.xtreamSeriesId}'
        : seriesKey(i.series.isNotEmpty ? i.series : i.name);
    final cur = byKey[k];
    if (cur == null ||
        (cur.logo.isEmpty && i.logo.isNotEmpty) ||
        (cur.xtreamSeriesId.isEmpty && i.xtreamSeriesId.isNotEmpty)) {
      byKey[k] = i;
    }
  }
  final out = byKey.values.toList()
    ..sort((a, b) => cleanSeriesName(a.series.isNotEmpty ? a.series : a.name)
        .toLowerCase()
        .compareTo(
            cleanSeriesName(b.series.isNotEmpty ? b.series : b.name)
                .toLowerCase()));
  return out;
}

void openItem(BuildContext context, Item it,
    {List<Item> liveList = const []}) {
  if (it.kind == Kind.live) {
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => PlayerPage(item: it, liveList: liveList)));
  } else {
    Navigator.push(
        context, MaterialPageRoute(builder: (_) => DetailPage(item: it)));
  }
}

// ---------------- grade de conteúdo ----------------
class BrowsePage extends StatefulWidget {
  const BrowsePage(
      {super.key,
      required this.title,
      required this.kind,
      this.favOnly = false});
  final String title;
  final Kind? kind; // null = tudo
  final bool favOnly;
  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  String? group;
  @override
  Widget build(BuildContext context) {
    var list = AppState.visible(AppState.items
        .where((i) => widget.kind == null || i.kind == widget.kind)
        .where((i) => !widget.favOnly || AppState.favs.contains(i.key))
        .toList());
    if (widget.kind == Kind.series) list = dedupeSeries(list);
    final groups = list.map((i) => i.group).toSet().toList()..sort();
    final shown =
        group == null ? list : list.where((i) => i.group == group).toList();
    final liveList = widget.kind == Kind.live ? shown : const <Item>[];
    return Scaffold(
      appBar: AppBar(backgroundColor: bg, title: Text(widget.title)),
      body: Column(children: [
        SizedBox(
          height: 52,
          child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(8),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: const Text('Todas'),
                    selected: group == null,
                    autofocus: true,
                    onSelected: (_) => setState(() => group = null),
                  ),
                ),
                for (final g in groups)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label:
                          Text(g),
                      selected: group == g,
                      onSelected: (_) => setState(() => group = g),
                    ),
                  ),
              ]),
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('Nada aqui ainda. Adicione uma lista para começar.',
                        style: TextStyle(fontSize: 18)),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const SettingsPage())),
                      icon: const Icon(Icons.playlist_add),
                      label: const Text('Adicionar lista'),
                    ),
                  ]))
              : GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 180,
                      childAspectRatio: 0.72,
                      crossAxisSpacing: 6,
                      mainAxisSpacing: 6),
                  itemCount: min(shown.length, 600),
                  itemBuilder: (_, i) => Poster(
                    item: shown[i],
                    width: 160,
                    onTap: () =>
                        openItem(context, shown[i], liveList: liveList),
                  ),
                ),
        ),
      ]),
    );
  }
}

// ---------------- busca com teclado no controle ----------------
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  String query = '';
  static const keys = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ';
  @override
  Widget build(BuildContext context) {
    final q = query.toLowerCase();
    var results = q.isEmpty
        ? <Item>[]
        : AppState.visible(AppState.items
            .where((i) =>
                i.name.toLowerCase().contains(q) ||
                i.series.toLowerCase().contains(q))
            .toList());
    results =
        dedupeSeries(results.where((i) => i.kind == Kind.series).toList()) +
            results.where((i) => i.kind != Kind.series).toList();
    return Scaffold(
      appBar: AppBar(backgroundColor: bg, title: const Text('Busca')),
      body: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 380,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    color: panel, borderRadius: BorderRadius.circular(8)),
                child: Text(query.isEmpty ? 'Digite para buscar...' : query,
                    style: const TextStyle(fontSize: 20)),
              ),
              const SizedBox(height: 14),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (var i = 0; i < keys.length; i++)
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: OutlinedButton(
                      autofocus: i == 0,
                      onPressed: () => setState(() => query += keys[i]),
                      child: Text(keys[i] == ' ' ? '␣' : keys[i]),
                    ),
                  ),
                SizedBox(
                  width: 102,
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: () => setState(() => query = query.isEmpty
                        ? ''
                        : query.substring(0, query.length - 1)),
                    icon: const Icon(Icons.backspace),
                    label: const Text('Apagar'),
                  ),
                ),
                SizedBox(
                  width: 102,
                  height: 48,
                  child: OutlinedButton(
                    onPressed: () => setState(() => query = ''),
                    child: const Text('Limpar'),
                  ),
                ),
              ]),
            ]),
          ),
        ),
        Expanded(
          child: results.isEmpty
              ? const Center(child: Text('Nenhum resultado'))
              : GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 180, childAspectRatio: 0.72),
                  itemCount: min(results.length, 200),
                  itemBuilder: (_, i) => Poster(
                    item: results[i],
                    width: 160,
                    onTap: () => openItem(context, results[i]),
                  ),
                ),
        ),
      ]),
    );
  }
}

// ---------------- perfis ----------------
const profileColors = [
  0xFFE50914,
  0xFF1E90FF,
  0xFF2ECC71,
  0xFFF39C12,
  0xFF9B59B6
];

class ProfilesPage extends StatefulWidget {
  const ProfilesPage({super.key});
  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<ProfilesPage> {
  List<Profile> profiles = loadProfiles();

  Future<void> _addOrEdit([Profile? p]) async {
    if (p == null && profiles.length >= 5) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Máximo de 5 perfis')));
      return;
    }
    final r = await ask(context, p == null ? 'Novo perfil' : 'Editar perfil',
        ['Nome'],
        initial: [p?.name ?? '']);
    if (r == null || r[0].isEmpty) return;
    final firstProfile = p == null && profiles.isEmpty;
    setState(() {
      if (p == null) {
        profiles.add(Profile(
            id: newId(),
            name: r[0],
            color: profileColors[profiles.length % profileColors.length]));
      } else {
        final idx = profiles.indexOf(p);
        profiles[idx] = Profile(
            id: p.id,
            name: r[0],
            color: p.color);
      }
      saveProfiles(profiles);
    });
    if (firstProfile && mounted) {
      AppState.profile = profiles.first;
      Navigator.pushReplacement(
          context, MaterialPageRoute(builder: (_) => const HomePage()));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Quem está assistindo?',
              style: TextStyle(fontSize: 36, fontWeight: FontWeight.bold)),
          const SizedBox(height: 30),
          Row(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < profiles.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: onMenu(
                  () async {
                    final p = profiles[i];
                    if (await confirm(context, 'Perfil ${p.name}',
                        'Editar ou apagar este perfil?')) {
                      _addOrEdit(p);
                    } else if (await confirm(
                        context, 'Apagar', 'Apagar o perfil ${p.name}?')) {
                      setState(() {
                        profiles.remove(p);
                        saveProfiles(profiles);
                      });
                    }
                  },
                  FocusBox(
                    autofocus: i == 0,
                    onTap: () {
                      AppState.profile = profiles[i];
                      Navigator.pushReplacement(context,
                          MaterialPageRoute(builder: (_) => const HomePage()));
                    },
                    child: Column(children: [
                      Container(
                        width: 120,
                        height: 120,
                        decoration: BoxDecoration(
                            color: Color(profiles[i].color),
                            borderRadius: BorderRadius.circular(10)),
                        child: const Icon(Icons.person,
                            size: 64, color: Colors.white),
                      ),
                      const SizedBox(height: 8),
                      Text(profiles[i].name,
                          style: const TextStyle(fontSize: 18)),
                    ]),
                  ),
                ),
              ),
            if (profiles.length < 5)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: FocusBox(
                  autofocus: profiles.isEmpty,
                  onTap: () => _addOrEdit(),
                  child: Column(children: [
                    Container(
                      width: 120,
                      height: 120,
                      decoration: BoxDecoration(
                          color: panel,
                          borderRadius: BorderRadius.circular(10)),
                      child: const Icon(Icons.add,
                          size: 64, color: Colors.white54),
                    ),
                    const SizedBox(height: 8),
                    const Text('Adicionar', style: TextStyle(fontSize: 18)),
                  ]),
                ),
              ),
          ]),
          const SizedBox(height: 24),
          const Text('Tecla Menu sobre um perfil: editar/apagar',
              style: TextStyle(color: Colors.white38)),
        ]),
      ),
    );
  }
}

// ---------------- início ----------------
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Item? hero;
  bool loading = false;
  bool hasSources = loadSources().isNotEmpty;
  String status = '';

  Future<void> _addList([String? action]) async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => SettingsPage(initialAction: action)));
    if (!mounted) return;
    setState(() => hasSources = loadSources().isNotEmpty);
    if (hasSources && AppState.items.isEmpty) _boot();
  }

  Widget _emptyPanel() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 60, 32, 32),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.playlist_add, size: 64, color: accent),
        const SizedBox(height: 18),
        Text(
            hasSources
                ? 'Sua lista ainda não carregou'
                : 'Vamos adicionar sua lista',
            style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900)),
        const SizedBox(height: 10),
        const SizedBox(
          width: 620,
          child: Text(
              'Escolha como quer cadastrar: link M3U, login Xtream Codes ou pelo celular com QR code. Use as setas do controle e aperte OK.',
              style: TextStyle(fontSize: 17, color: Colors.white70)),
        ),
        const SizedBox(height: 26),
        Wrap(spacing: 14, runSpacing: 14, children: [
          FilledButton.icon(
            autofocus: true,
            style: FilledButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 18),
                textStyle:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            onPressed: () => _addList('m3u'),
            icon: const Icon(Icons.link),
            label: const Text('Adicionar lista M3U'),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                textStyle: const TextStyle(fontSize: 17)),
            onPressed: () => _addList('xtream'),
            icon: const Icon(Icons.key),
            label: const Text('Xtream Codes'),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                textStyle: const TextStyle(fontSize: 17)),
            onPressed: () => _addList('qr'),
            icon: const Icon(Icons.qr_code),
            label: const Text('Cadastrar pelo celular (QR)'),
          ),
        ]),
      ]),
    );
  }

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    final sources = loadSources();
    hasSources = sources.isNotEmpty;
    if (sources.isEmpty) {
      setState(() => status = '');
      return;
    }
    final lastId = prefs.getString('last_source');
    final s =
        sources.firstWhere((e) => e.id == lastId, orElse: () => sources.first);
    setState(() => loading = true);
    try {
      await loadSourceItems(s);
      prefs.setString('last_source', s.id);
      status = '${s.name}: ${AppState.items.length} itens';
    } catch (e) {
      status =
          'Não consegui carregar "${s.name}" ($e). Mostrando o cache, se houver.';
    }
    if (mounted) setState(() => loading = false);
  }

  Widget row(String title, List<Item> list, {bool live = false}) {
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(28, 22, 24, 2),
        child: Row(children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const Icon(Icons.chevron_right, color: Colors.white54),
        ]),
      ),
      SizedBox(
        height: 248,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          itemCount: min(list.length, 40),
          itemBuilder: (_, i) => Poster(
            key: ValueKey('$title-${list[i].key}'),
            item: list[i],
            onFocus: () {
              if (hero?.key != list[i].key) {
                setState(() => hero = list[i]);
              }
            },
            onTap: () =>
                openItem(context, list[i], liveList: live ? list : const []),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final items = AppState.visible(AppState.items);
    final live = items.where((i) => i.kind == Kind.live).toList();
    final movies = items.where((i) => i.kind == Kind.movie).toList();
    final series =
        dedupeSeries(items.where((i) => i.kind == Kind.series).toList());
    final favItems = [
      for (final k in AppState.favs)
        if (AppState.byKey(k) != null) AppState.byKey(k)!
    ];
    final continueItems = [
      for (final k in AppState.history)
        if (AppState.byKey(k) != null &&
            AppState.progressOf(AppState.byKey(k)!) > 0)
          AppState.byKey(k)!
    ];
    final h = hero ??
        (movies.isNotEmpty
            ? movies.first
            : (live.isNotEmpty ? live.first : null));
    return Scaffold(
      body: Row(children: [
        Container(
          width: MediaQuery.of(context).size.width < 720 ? 84 : 232,
          decoration: const BoxDecoration(
            color: Color(0xFF0B0B10),
            border: Border(right: BorderSide(color: Colors.white10)),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 26, 20, 4),
              child: Text(
                  MediaQuery.of(context).size.width < 720 ? 'C' : 'CineCasa',
                  style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                      color: accent)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Text(AppState.profile?.name ?? '',
                  style: const TextStyle(color: Colors.white54)),
            ),
            _menuItem(Icons.home, 'Início', true, () {}),
            _menuItem(
                Icons.live_tv,
                'TV ao vivo',
                false,
                () => _go(
                    const BrowsePage(title: 'TV ao vivo', kind: Kind.live))),
            _menuItem(Icons.movie, 'Filmes', false,
                () => _go(const BrowsePage(title: 'Filmes', kind: Kind.movie))),
            _menuItem(
                Icons.video_library,
                'Séries',
                false,
                () =>
                    _go(const BrowsePage(title: 'Séries', kind: Kind.series))),
            _menuItem(
                Icons.star,
                'Minha lista',
                false,
                () => _go(const BrowsePage(
                    title: 'Minha lista', kind: null, favOnly: true))),
            _menuItem(
                Icons.search, 'Busca', false, () => _go(const SearchPage())),
            _menuItem(Icons.playlist_add, 'Adicionar lista', false,
                () => _addList()),
            _menuItem(Icons.settings, 'Configurações', false,
                () => _go(const SettingsPage())),
            const Spacer(),
            _menuItem(Icons.switch_account, 'Trocar perfil', false, () {
              Navigator.pushReplacement(context,
                  MaterialPageRoute(builder: (_) => const ProfilesPage()));
            }),
            const SizedBox(height: 16),
          ]),
        ),
        Expanded(
          child: loading && items.isEmpty
              ? const Center(child: CircularProgressIndicator(color: accent))
              : ListView(children: [
                  if (h == null) _emptyPanel(),
                  if (h != null)
                    Container(
                      height: 400,
                      decoration: BoxDecoration(
                        image: h.logo.isEmpty
                            ? null
                            : DecorationImage(
                                image: NetworkImage(h.logo),
                                fit: BoxFit.cover,
                                alignment: Alignment.topCenter),
                        gradient: const LinearGradient(
                            colors: [Color(0xFF2A0A0E), bg]),
                      ),
                      child: Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: [Colors.black87, Colors.transparent],
                            stops: [0.0, 0.75],
                          ),
                        ),
                        child: Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, bg],
                              stops: [0.45, 1.0],
                            ),
                          ),
                          padding: const EdgeInsets.fromLTRB(32, 28, 32, 26),
                          child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                    h.kind == Kind.live
                                        ? 'TV AO VIVO'
                                        : h.kind == Kind.series
                                            ? 'SÉRIE EM DESTAQUE'
                                            : 'FILME EM DESTAQUE',
                                    style: const TextStyle(
                                        color: accent,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.6,
                                        fontSize: 13)),
                                const SizedBox(height: 6),
                                Text(h.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 44,
                                        height: 1.05,
                                        fontWeight: FontWeight.w900,
                                        shadows: [
                                          Shadow(
                                              color: Colors.black,
                                              blurRadius: 12)
                                        ])),
                                const SizedBox(height: 8),
                                Wrap(spacing: 8, children: [
                                  if (h.group.isNotEmpty)
                                    Chip(label: Text(h.group)),
                                  if (h.rating.isNotEmpty && h.rating != '0')
                                    Chip(label: Text('★ ${h.rating}')),
                                ]),
                                if (h.plot.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  SizedBox(
                                    width: 560,
                                    child: Text(h.plot,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 15,
                                            color: Colors.white70)),
                                  ),
                                ],
                                const SizedBox(height: 16),
                                Row(children: [
                                  FilledButton.icon(
                                    autofocus: true,
                                    style: FilledButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 26, vertical: 16),
                                        textStyle: const TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.bold)),
                                    onPressed: () => openItem(context, h,
                                        liveList: h.kind == Kind.live
                                            ? live
                                            : const []),
                                    icon: const Icon(Icons.play_arrow),
                                    label: const Text('Assistir'),
                                  ),
                                  if (h.kind != Kind.live) ...[
                                    const SizedBox(width: 12),
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 22, vertical: 16)),
                                      onPressed: () =>
                                          openItem(context, h),
                                      icon: const Icon(Icons.info_outline),
                                      label: const Text('Detalhes'),
                                    ),
                                  ],
                                ]),
                              ]),
                        ),
                      ),
                    ),
                  if (status.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                      child: Text(status,
                          style: const TextStyle(color: Colors.white54)),
                    ),
                  row('Continuar assistindo', continueItems),
                  row('Minha lista', favItems),
                  row('TV ao vivo', live, live: true),
                  row('Filmes', movies),
                  row('Séries', series),
                  const SizedBox(height: 30),
                ]),
        ),
      ]),
    );
  }

  Widget _menuItem(
      IconData icon, String label, bool selected, VoidCallback onTap) {
    final compact = MediaQuery.of(context).size.width < 720;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: FocusBox(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: selected ? Colors.white12 : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(children: [
            Icon(icon, color: selected ? accent : Colors.white, size: 24),
            if (!compact) ...[
              const SizedBox(width: 14),
              Expanded(
                child: Text(label,
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight:
                            selected ? FontWeight.w800 : FontWeight.normal,
                        color: selected ? Colors.white : Colors.white70)),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  Future<void> _go(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) setState(() {});
  }
}

// ---------------- configurações / listas / QR ----------------
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.initialAction});
  final String? initialAction; // 'm3u' | 'xtream' | 'qr'
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  List<Source> sources = loadSources();
  HttpServer? server;
  String qrUrl = '', qrStatus = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (widget.initialAction) {
        case 'm3u':
          _addM3u();
        case 'xtream':
          _addXtream();
        case 'qr':
          _startQr();
      }
    });
  }

  @override
  void dispose() {
    server?.close(force: true);
    super.dispose();
  }

  Future<void> _addM3u([Source? s]) async {
    final r = await ask(
        context,
        s == null ? 'Adicionar lista M3U' : 'Editar lista',
        ['Nome', 'Link da lista (M3U)'],
        initial: [s?.name ?? '', s?.url ?? '']);
    if (r == null || r[1].isEmpty) return;
    final src = Source(
        id: s?.id ?? newId(),
        name: r[0].isEmpty ? 'Minha lista' : r[0],
        type: 'm3u',
        url: r[1]);
    setState(() {
      if (s == null) {
        sources.add(src);
      } else {
        sources[sources.indexOf(s)] = src;
      }
      saveSources(sources);
    });
    if (s == null && mounted) await _activate(src);
  }

  Future<void> _addXtream([Source? s]) async {
    final r = await ask(
        context, s == null ? 'Adicionar Xtream Codes' : 'Editar Xtream Codes', [
      'Nome',
      'Servidor (ex.: http://servidor.com:8080)',
      'Usuário',
      'Senha'
    ], initial: [
      s?.name ?? '',
      s?.server ?? '',
      s?.user ?? '',
      ''
    ], obscure: [
      false,
      false,
      false,
      true
    ]);
    if (r == null || r[1].isEmpty || r[2].isEmpty) return;
    final src = Source(
        id: s?.id ?? newId(),
        name: r[0].isEmpty ? 'Xtream' : r[0],
        type: 'xtream',
        server: r[1],
        user: r[2]);
    if (r[3].isNotEmpty) await setSourcePassword(src, r[3]);
    setState(() {
      if (s == null) {
        sources.add(src);
      } else {
        sources[sources.indexOf(s)] = src;
      }
      saveSources(sources);
    });
    if (s == null && mounted) await _activate(src);
  }

  Future<void> _activate(Source s, {bool force = false}) async {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Carregando "${s.name}"...')));
    try {
      await loadSourceItems(s, force: force);
      prefs.setString('last_source', s.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('${s.name}: ${AppState.items.length} itens carregados')));
        setState(() {});
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro ao carregar "${s.name}": $e')));
      }
    }
  }

  Future<void> _startQr() async {
    if (server != null) return;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 8765);
    } catch (e) {
      setState(() => qrStatus = 'Não consegui abrir a porta local: $e');
      return;
    }
    var ip = '';
    for (final iface in await NetworkInterface.list(
        type: InternetAddressType.IPv4, includeLoopback: false)) {
      if (iface.addresses.isNotEmpty) {
        ip = iface.addresses.first.address;
        break;
      }
    }
    setState(() {
      qrUrl = 'http://$ip:8765';
      qrStatus =
          'Aponte a câmera do celular (mesma rede Wi-Fi) e preencha a lista.';
    });
    server!.listen((req) async {
      if (req.method == 'POST') {
        final body = await utf8.decoder.bind(req).join();
        final form = Uri.splitQueryString(body);
        final type = form['type'] ?? 'm3u';
        final src = Source(
          id: newId(),
          name:
              (form['name'] ?? '').isEmpty ? 'Lista do celular' : form['name']!,
          type: type,
          url: form['url'] ?? '',
          server: form['server'] ?? '',
          user: form['user'] ?? '',
        );
        if ((form['pass'] ?? '').isNotEmpty) {
          await setSourcePassword(src, form['pass']!);
        }
        sources = loadSources()..add(src);
        saveSources(sources);
        req.response
          ..headers.contentType = ContentType.html
          ..write('<meta charset="utf-8"><h2>Lista salva na TV! ✅</h2>'
              '<p>Volte para a TV e toque em "Usar" na lista.</p>');
        await req.response.close();
        if (mounted) {
          setState(
              () => qrStatus = 'Lista "${src.name}" recebida pelo celular!');
          await _activate(src);
        }
      } else {
        req.response
          ..headers.contentType = ContentType.html
          ..write('''
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>CineCasa — adicionar lista</title>
<body style="font-family:sans-serif;background:#0B0B10;color:#fff;padding:20px">
<h2>Adicionar lista ao CineCasa</h2>
<form method="POST">
<p>Nome<br><input name="name" style="width:100%;padding:10px"></p>
<p>Tipo<br><select name="type" style="width:100%;padding:10px">
<option value="m3u">Link M3U</option><option value="xtream">Xtream Codes</option></select></p>
<p>Link M3U<br><input name="url" style="width:100%;padding:10px"></p>
<p>Servidor Xtream<br><input name="server" style="width:100%;padding:10px"></p>
<p>Usuário<br><input name="user" style="width:100%;padding:10px"></p>
<p>Senha<br><input name="pass" type="password" style="width:100%;padding:10px"></p>
<button style="width:100%;padding:14px;background:#E50914;color:#fff;border:0;font-size:18px">Salvar na TV</button>
</form></body>''');
        await req.response.close();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(backgroundColor: bg, title: const Text('Configurações')),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        const Text('Minhas listas',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        const SizedBox(height: 14),
        Wrap(spacing: 12, runSpacing: 12, children: [
          FilledButton.icon(
              autofocus: true,
              onPressed: () => _addM3u(),
              icon: const Icon(Icons.playlist_add),
              label: const Text('Adicionar lista M3U')),
          FilledButton.icon(
              onPressed: () => _addXtream(),
              icon: const Icon(Icons.key),
              label: const Text('Adicionar Xtream Codes')),
          FilledButton.icon(
              onPressed: _startQr,
              icon: const Icon(Icons.qr_code),
              label: const Text('Cadastrar pelo celular (QR)')),
        ]),
        const SizedBox(height: 8),
        if (sources.isEmpty)
          const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Nenhuma lista cadastrada.')),
        for (final s in sources)
          ListTile(
            leading: Icon(s.type == 'xtream' ? Icons.key : Icons.link),
            title: Text(s.name),
            subtitle: Text(
                s.type == 'xtream' ? 'Xtream: ${s.server} • ${s.user}' : s.url),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              TextButton(
                  onPressed: () => _activate(s), child: const Text('Usar')),
              TextButton(
                  onPressed: () => _activate(s, force: true),
                  child: const Text('Atualizar')),
              TextButton(
                  onPressed: () =>
                      s.type == 'xtream' ? _addXtream(s) : _addM3u(s),
                  child: const Text('Editar')),
              TextButton(
                onPressed: () async {
                  if (await confirm(
                      context, 'Apagar lista', 'Apagar "${s.name}"?')) {
                    await setSourcePassword(s, '');
                    prefs.remove('cache_${s.id}');
                    setState(() {
                      sources.remove(s);
                      saveSources(sources);
                    });
                  }
                },
                child: const Text('Apagar',
                    style: TextStyle(color: Colors.redAccent)),
              ),
            ]),
          ),
        if (qrUrl.isNotEmpty) ...[
          const SizedBox(height: 20),
          Row(children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(10),
              child: QrImageView(data: qrUrl, size: 190),
            ),
            const SizedBox(width: 20),
            Expanded(
                child: Text('$qrStatus\n\n$qrUrl',
                    style: const TextStyle(fontSize: 16))),
          ]),
        ],
        const Divider(height: 48),
        const Text('Perfis',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        ListTile(
          leading: const Icon(Icons.switch_account),
          title: const Text('Gerenciar perfis'),
          onTap: () => Navigator.push(
              context, MaterialPageRoute(builder: (_) => const ProfilesPage())),
        ),
        ListTile(
          leading: const Icon(Icons.cleaning_services),
          title: const Text('Limpar cache e histórico deste perfil'),
          onTap: () async {
            if (await confirm(context, 'Limpar',
                'Limpar cache das listas e histórico do perfil atual?')) {
              for (final s in sources) {
                prefs.remove('cache_${s.id}');
              }
              prefs.remove('hist_${AppState.pid}');
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Cache e histórico limpos')));
              }
            }
          },
        ),
      ]),
    );
  }
}

// ---------------- app ----------------
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  prefs = await SharedPreferences.getInstance();
  SystemChrome.setPreferredOrientations(
      [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  runApp(MaterialApp(
    title: 'CineCasa',
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.arrowUp):
          DirectionalFocusIntent(TraversalDirection.up),
      SingleActivator(LogicalKeyboardKey.arrowDown):
          DirectionalFocusIntent(TraversalDirection.down),
      SingleActivator(LogicalKeyboardKey.arrowLeft):
          DirectionalFocusIntent(TraversalDirection.left),
      SingleActivator(LogicalKeyboardKey.arrowRight):
          DirectionalFocusIntent(TraversalDirection.right),
      SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
    },
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(
      scaffoldBackgroundColor: bg,
      focusColor: Colors.white24,
      hoverColor: Colors.white12,
      colorScheme: const ColorScheme.dark(primary: accent, surface: panel),
      filledButtonTheme: FilledButtonThemeData(
          style: ButtonStyle(
        backgroundColor: const WidgetStatePropertyAll(accent),
        side: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.focused)
                ? const BorderSide(color: Colors.white, width: 3)
                : BorderSide.none),
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: ButtonStyle(
        side: WidgetStateProperty.resolveWith((states) => BorderSide(
            color: states.contains(WidgetState.focused)
                ? Colors.white
                : Colors.white38,
            width: states.contains(WidgetState.focused) ? 3 : 1)),
      )),
      textButtonTheme: TextButtonThemeData(
          style: ButtonStyle(
        side: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.focused)
                ? const BorderSide(color: Colors.white, width: 2)
                : BorderSide.none),
      )),
      iconButtonTheme: IconButtonThemeData(
          style: ButtonStyle(
        side: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.focused)
                ? const BorderSide(color: Colors.white, width: 2)
                : BorderSide.none),
      )),
      chipTheme: ChipThemeData(
        side: WidgetStateBorderSide.resolveWith((states) =>
            states.contains(WidgetState.focused)
                ? const BorderSide(color: Colors.white, width: 3)
                : const BorderSide(color: Colors.white24)),
      ),
      listTileTheme: const ListTileThemeData(
        selectedTileColor: Color(0xFF2A2A35),
        selectedColor: Colors.white,
      ),
    ),
    home: const ProfilesPage(),
  ));
}
