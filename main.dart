// Fsociedade — app de IPTV para TV (M3U + Xtream Codes)
// Etapas: player completo, filmes/séries, perfis, EPG e QR code local.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

// Fsociedade — gradiente azul acinzentado claro da referência
// enviada pelo Fábio, com texto escuro auditado p/ contraste na TV.
// Player continua preto em tela cheia, sem borda.
const accent = Color(0xFFFFCF4A); // amarelo de foco
const bg = Color(0xFFC9D9E4); // base do gradiente claro
const deep = Color(0xFF16324F); // azul-marinho (aba atual/textos)
const panel = Color(0xD9EAF2F7); // superfície clara translúcida
const glass = Color(0x59FFFFFF); // vidro claro
const muted = Color(0xFF3D556E); // texto secundário legível no claro
const fg = Color(0xFF10233B); // texto principal
const ink = Color(0xFF000000); // texto sobre o amarelo
const tvSafeX = 28.0; // área segura lateral consistente (TV)
/// Player em tela cheia absoluta: sem a margem segura global.
/// (A checagem de rota no builder do MaterialApp nunca enxergava a
/// rota do player, então a margem era aplicada e virava a borda
/// preta ao redor do vídeo relatada pelo Fábio.)
final playerFullscreen = ValueNotifier<bool>(false);

/// true enquanto um vídeo reproduz: Home/recomendações/pré-cargas pausam
/// para não disputar CPU/rede com o player no Fire TV Lite.
final playerPlaying = ValueNotifier<bool>(false);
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

  /// Identidade estável do conteúdo, independente do link (token,
  /// servidor e senha mudam sem o filme/episódio mudar). É ela que
  /// guarda progresso/histórico do Continuar assistindo.
  String get contentId {
    final year = RegExp(r'\b(19|20)\d{2}\b').firstMatch(name)?.group(0) ?? '';
    if (kind == Kind.series) {
      final base = seriesKey(series.isNotEmpty ? series : name);
      return episode > 0 ? 's|$base|$season|$episode' : 's|$base';
    }
    if (kind == Kind.movie) return 'm|${seriesKey(name)}|$year';
    return 'l|${seriesKey(name)}';
  }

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
        name: '${j['n'] ?? ''}',
        group: '${j['g'] ?? 'Sem categoria'}',
        url: '${j['u'] ?? ''}',
        logo: '${j['l'] ?? ''}',
        // cache corrompido/antigo não pode derrubar a abertura
        kind: Kind.values[((j['k'] as num?)?.toInt() ?? 0).clamp(0, 2)],
        series: '${j['s'] ?? ''}',
        season: (j['se'] as num?)?.toInt() ?? 0,
        episode: (j['ep'] as num?)?.toInt() ?? 0,
        plot: '${j['p'] ?? ''}',
        rating: '${j['r'] ?? ''}',
        epgId: '${j['e'] ?? ''}',
        xtreamSeriesId: '${j['x'] ?? ''}',
      );
}

class Source {
  Source({
    required this.id,
    required this.name,
    required this.type,
    this.url = '',
    this.server = '',
    this.user = '',
  });
  final String id, name, type, url, server, user; // type: m3u | xtream
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type,
        'url': url,
        'server': server,
        'user': user,
      };
  factory Source.fromJson(Map<String, dynamic> j) => Source(
        id: j['id'],
        name: j['name'] ?? 'Lista',
        type: j['type'] ?? 'm3u',
        url: j['url'] ?? '',
        server: j['server'] ?? '',
        user: j['user'] ?? '',
      );
}

class Profile {
  Profile({required this.id, required this.name, required this.color});
  final String id, name;
  final int color;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'color': color};
  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        id: j['id'],
        name: j['name'] ?? 'Perfil',
        color: j['color'] ?? 0xFFFFC53D,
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
        url: e.split('\t').last,
      ),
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

// ---------------- prêmios e avaliações (TMDB / OMDb) ----------------
// Chaves gratuitas do próprio usuário, coladas em Configurações e salvas em
// armazenamento seguro — nunca no código nem no repositório. Sem chave, o
// app funciona normal só com os dados da lista. Resultados ficam em cache
// local para não gastar o limite das APIs nem travar a tela.
class MetaInfo {
  MetaInfo({
    this.found = false,
    this.awards = '',
    this.rottenTomatoes = '',
    this.imdb = '',
    this.metacritic = '',
    this.tmdbRating = '',
    this.plot = '',
    this.poster = '',
    this.cast = '',
    this.director = '',
    this.year = '',
    this.genres = '',
    this.backdrop = '',
    this.popularity = 0,
    this.altPosters = const [],
  });
  bool found;
  String awards, rottenTomatoes, imdb, metacritic, tmdbRating;
  String plot, poster, cast, director, year, genres, backdrop;
  double popularity;
  List<String> altPosters;

  /// Nota comparável 0–100 (Rotten Tomatoes, senão IMDb, senão Metacritic).
  double get score {
    final rt = double.tryParse(rottenTomatoes.replaceAll('%', ''));
    if (rt != null) return rt;
    final im = double.tryParse(imdb.split('/').first);
    if (im != null) return im * 10;
    return double.tryParse(metacritic.split('/').first) ?? 0;
  }

  String get badge => rottenTomatoes.isNotEmpty
      ? '🍅 $rottenTomatoes'
      : (imdb.isNotEmpty ? '⭐ ${imdb.split('/').first}' : '');

  Map<String, dynamic> toJson() => {
        'f': found,
        'aw': awards,
        'rt': rottenTomatoes,
        'im': imdb,
        'mc': metacritic,
        'tm': tmdbRating,
        'pl': plot,
        'po': poster,
        'ca': cast,
        'di': director,
        'y': year,
        'g': genres,
        'bd': backdrop,
        'pop': popularity,
        'alt': altPosters,
      };
  factory MetaInfo.fromJson(Map<String, dynamic> j) => MetaInfo(
        found: j['f'] == true,
        awards: '${j['aw'] ?? ''}',
        rottenTomatoes: '${j['rt'] ?? ''}',
        imdb: '${j['im'] ?? ''}',
        metacritic: '${j['mc'] ?? ''}',
        tmdbRating: '${j['tm'] ?? ''}',
        plot: '${j['pl'] ?? ''}',
        poster: '${j['po'] ?? ''}',
        cast: '${j['ca'] ?? ''}',
        director: '${j['di'] ?? ''}',
        year: '${j['y'] ?? ''}',
        genres: '${j['g'] ?? ''}',
        backdrop: '${j['bd'] ?? ''}',
        popularity: (j['pop'] as num?)?.toDouble() ?? 0,
        altPosters: [
          for (final e in (j['alt'] as List?) ?? const []) '$e',
        ],
      );
}

class _MetaEntry {
  _MetaEntry(this.ts, this.itemKey, this.tried, this.meta);
  final int ts;
  final String itemKey, tried; // tried: fontes consultadas ('tmdb', 'omdb')
  final MetaInfo meta;
}

class MetadataCache {
  static const _prefsKey = 'meta_cache_v1';
  static Map<String, _MetaEntry>? _cache;
  static final _byItemKey = <String, MetaInfo>{};

  static Map<String, _MetaEntry> get _map {
    if (_cache != null) return _cache!;
    _cache = {};
    try {
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        for (final e in (jsonDecode(raw) as Map).entries) {
          final v = e.value as Map;
          final entry = _MetaEntry(
            (v['ts'] ?? 0) as int,
            '${v['ik'] ?? ''}',
            '${v['tr'] ?? ''}',
            MetaInfo.fromJson((v['m'] ?? {}) as Map<String, dynamic>),
          );
          _cache![e.key] = entry;
          if (entry.itemKey.isNotEmpty && entry.meta.found) {
            _byItemKey[entry.itemKey] = entry.meta;
          }
        }
      }
    } catch (_) {
      _cache = {};
    }
    return _cache!;
  }

  static MetaInfo? forItem(Item it) => _byItemKey[it.key];

  static void _save() {
    try {
      // teto de 500 títulos: remove os mais antigos
      if (_map.length > 500) {
        final keys = _map.keys.toList()
          ..sort((a, b) => _map[a]!.ts.compareTo(_map[b]!.ts));
        for (final k in keys.take(_map.length - 500)) {
          _byItemKey.remove(_map[k]!.itemKey);
          _map.remove(k);
        }
      }
      prefs.setString(
        _prefsKey,
        jsonEncode({
          for (final e in _map.entries)
            e.key: {
              'ts': e.value.ts,
              'ik': e.value.itemKey,
              'tr': e.value.tried,
              'm': e.value.meta.toJson(),
            },
        }),
      );
    } catch (_) {}
  }

  static void clear() {
    _cache = {};
    _byItemKey.clear();
    prefs.remove(_prefsKey);
  }

  /// Fileira "Bem avaliados": só o que já está em cache, sem chamar API.
  static List<Item> topRated() {
    final seen = <String>{};
    final scored = <(Item, double)>[];
    for (final e in _map.values) {
      if (!e.meta.found || e.meta.score < 75) continue;
      if (!seen.add(e.itemKey)) continue;
      final it = AppState.byKey(e.itemKey);
      if (it != null && it.kind != Kind.live) scored.add((it, e.meta.score));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final e in scored.take(40)) e.$1];
  }

  /// Texto pesquisável vindo do TMDB/OMDb já em cache (elenco, direção,
  /// gêneros). Sem chamar API: a busca continua rápida no Fire Stick.
  static String searchTextFor(Item it) {
    final m = forItem(it);
    if (m == null || !m.found) return '';
    return seriesKey('${m.cast} ${m.director} ${m.genres}');
  }

  /// Em alta a partir do que já foi consultado: popularidade do TMDB
  /// combinada com a nota. Sem chave/cache, a Home usa o catálogo.
  static List<Item> trendingCached() {
    final seen = <String>{};
    final scored = <(Item, double)>[];
    for (final e in _map.values) {
      if (!e.meta.found || !seen.add(e.itemKey)) continue;
      final it = AppState.byKey(e.itemKey);
      if (it == null || it.kind == Kind.live) continue;
      scored.add((it, e.meta.popularity + e.meta.score));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final e in scored.take(24)) e.$1];
  }
}

Future<String> apiKey(String name) async {
  try {
    return (await secure.read(key: name) ?? '').trim();
  } catch (_) {
    return '';
  }
}

Future<void> setApiKey(String name, String value) async {
  try {
    if (value.trim().isEmpty) {
      await secure.delete(key: name);
    } else {
      await secure.write(key: name, value: value.trim());
    }
  } catch (_) {}
}

/// Título limpo + ano extraídos do nome vindo da lista.
(String, String) cleanTitleYear(Item it) {
  var raw = it.series.isNotEmpty ? it.series : it.name;
  var year = '';
  final ym = RegExp(r'\b(19|20)\d{2}\b').firstMatch(raw);
  if (ym != null) year = ym.group(0)!;
  final ep = _epRe.firstMatch(raw);
  if (ep != null) raw = raw.substring(0, ep.start);
  var title = cleanSeriesName(raw)
      .replaceAll(RegExp(r'\b(19|20)\d{2}\b'), ' ')
      .replaceAll(_spaceRe, ' ')
      .replaceAll(_edgeRe, '')
      .trim();
  if (title.isEmpty) title = raw.trim();
  return (title, year);
}

/// Traduz o texto de prêmios do OMDb de forma simples.
/// Ex.: "Won 2 Oscars. Another 10 wins & 20 nominations total."
///   -> "Ganhou 2 Oscars • mais 10 prêmios e 20 indicações"
/// "Nominated for 3 Oscars." -> "Indicado a 3 Oscars"
String translateAwards(String raw) {
  final s = raw.trim();
  if (s.isEmpty || s == 'N/A') return '';
  final parts = <String>[];
  final wonOscar = RegExp(r'Won (\d+) Oscars?').firstMatch(s);
  final nomOscar = RegExp(r'Nominated for (\d+) Oscars?').firstMatch(s);
  if (wonOscar != null) {
    final n = wonOscar.group(1);
    parts.add('Ganhou $n Oscar${n == '1' ? '' : 's'}');
  } else if (nomOscar != null) {
    final n = nomOscar.group(1);
    parts.add('Indicado a $n Oscar${n == '1' ? '' : 's'}');
  }
  if (parts.isEmpty) {
    final generic = RegExp(r'(Won|Nominated for) (\d+) ([^.]+)').firstMatch(s);
    if (generic != null) {
      final name = generic
          .group(3)!
          .replaceAll('Primetime Emmy', 'Emmy')
          .replaceAll('Golden Globe', 'Globo de Ouro')
          .trim();
      parts.add(
        generic.group(1) == 'Won'
            ? 'Ganhou ${generic.group(2)} $name'
            : 'Indicado a ${generic.group(2)} $name',
      );
    }
  }
  final another =
      RegExp(r'Another (\d+) wins? & (\d+) nominations?').firstMatch(s);
  final total = RegExp(r'^(\d+) wins? & (\d+) nominations?').firstMatch(s);
  if (another != null) {
    parts.add(
      'mais ${another.group(1)} prêmios e ${another.group(2)} indicações',
    );
  } else if (total != null) {
    parts.add('${total.group(1)} prêmios e ${total.group(2)} indicações');
  }
  if (parts.isNotEmpty) return parts.join(' • ');
  // outros prêmios (Emmy, Globo de Ouro etc.): tradução leve dos verbos
  return s
      .replaceAll('Nominated for', 'Indicado a')
      .replaceAll('Won', 'Ganhou')
      .replaceAll('wins', 'prêmios')
      .replaceAll('win', 'prêmio')
      .replaceAll('nominations', 'indicações')
      .replaceAll('nomination', 'indicação')
      .replaceAll('Another', 'mais')
      .replaceAll(' total', ' no total')
      .replaceAll('Primetime Emmy', 'Emmy')
      .replaceAll('Golden Globe', 'Globo de Ouro');
}

Future<Map<String, dynamic>?> _getJson(Uri uri) async {
  try {
    final res = await http.get(uri).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) return null;
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    return data is Map<String, dynamic> ? data : null;
  } catch (_) {
    return null;
  }
}

String _na(Object? v) {
  final s = '${v ?? ''}'.trim();
  return (s.isEmpty || s == 'N/A' || s == 'null') ? '' : s;
}

/// TMDB: sinopse/capa/elenco/nota. Retorna também o título original,
/// que ajuda o OMDb (base em inglês) a encontrar o título certo.
Future<(MetaInfo, String)?> _fetchTmdb(
  String key,
  Item it,
  String title,
  String year,
) async {
  final isSeries = it.kind == Kind.series;
  final search = await _getJson(
    Uri.https('api.themoviedb.org', '/3/search/${isSeries ? 'tv' : 'movie'}', {
      'api_key': key,
      'query': title,
      'language': 'pt-BR',
      if (year.isNotEmpty) (isSeries ? 'first_air_date_year' : 'year'): year,
    }),
  );
  final results = (search?['results'] as List?) ?? const [];
  if (results.isEmpty) return null;
  // melhor resultado: título igual (normalizado) e ano igual pontuam mais
  Map? best;
  var bestScore = -1.0;
  final want = seriesKey(title);
  for (final r in results.take(10)) {
    if (r is! Map) continue;
    var sc = 0.0;
    final names = [
      r['title'],
      r['name'],
      r['original_title'],
      r['original_name'],
    ];
    if (names.any((n) => n != null && seriesKey('$n') == want)) sc += 4;
    final date = '${r['release_date'] ?? r['first_air_date'] ?? ''}';
    if (year.isNotEmpty && date.startsWith(year)) sc += 2;
    sc += ((r['popularity'] as num?)?.toDouble() ?? 0) / 1000;
    if (sc > bestScore) {
      bestScore = sc;
      best = r;
    }
  }
  if (best == null) return null;
  final id = best['id'];
  final details = await _getJson(
    Uri.https('api.themoviedb.org', '/3/${isSeries ? 'tv' : 'movie'}/$id', {
      'api_key': key,
      'language': 'pt-BR',
      'append_to_response': 'credits,images',
      'include_image_language': 'pt,null,en',
    }),
  );
  final d = details ?? best;
  final meta = MetaInfo(found: true);
  meta.plot = _na(d['overview']);
  final posterPath = _na(d['poster_path']);
  if (posterPath.isNotEmpty) {
    meta.poster = 'https://image.tmdb.org/t/p/w500$posterPath';
  }
  final vote = (d['vote_average'] as num?)?.toDouble() ?? 0;
  if (vote > 0) meta.tmdbRating = vote.toStringAsFixed(1);
  final date = '${d['release_date'] ?? d['first_air_date'] ?? ''}';
  if (date.length >= 4) meta.year = date.substring(0, 4);
  final genres = (d['genres'] as List?) ?? const [];
  meta.genres = [
    for (final g in genres.take(3))
      if (g is Map && _na(g['name']).isNotEmpty) _na(g['name']),
  ].join(' • ');
  final cast = ((d['credits'] as Map?)?['cast'] as List?) ?? const [];
  meta.cast = [
    for (final c in cast.take(8))
      if (c is Map && _na(c['name']).isNotEmpty) _na(c['name']),
  ].join(', ');
  final crew = ((d['credits'] as Map?)?['crew'] as List?) ?? const [];
  final directors = <String>{
    for (final c in crew)
      if (c is Map &&
          (_na(c['job']) == 'Director' || _na(c['job']) == 'Creator') &&
          _na(c['name']).isNotEmpty)
        _na(c['name']),
    for (final c in (d['created_by'] as List?) ?? const [])
      if (c is Map && _na(c['name']).isNotEmpty) _na(c['name']),
  };
  meta.director = directors.take(3).join(', ');
  final backdropPath = _na(d['backdrop_path']);
  if (backdropPath.isNotEmpty) {
    meta.backdrop = 'https://image.tmdb.org/t/p/w780$backdropPath';
  }
  meta.popularity = (d['popularity'] as num?)?.toDouble() ?? 0;
  // capas alternativas (pôsteres/backdrops) para variar conforme o perfil
  final images = (d['images'] as Map?) ?? const {};
  final alts = <String>{};
  for (final kind in ['posters', 'backdrops']) {
    for (final im in ((images[kind] as List?) ?? const []).take(4)) {
      if (im is Map && _na(im['file_path']).isNotEmpty) {
        alts.add('https://image.tmdb.org/t/p/w500${_na(im['file_path'])}');
      }
    }
  }
  if (meta.poster.isNotEmpty) alts.add(meta.poster);
  if (meta.backdrop.isNotEmpty) alts.add(meta.backdrop);
  meta.altPosters = alts.take(6).toList();
  final original = _na(d['original_title'] ?? d['original_name']);
  return (meta, original);
}

/// OMDb: prêmios/Oscar, Rotten Tomatoes, IMDb e Metacritic.
Future<MetaInfo?> _fetchOmdb(
  String key,
  Item it,
  String title,
  String year,
) async {
  Future<Map<String, dynamic>?> query(String t, String y) => _getJson(
        Uri.https('www.omdbapi.com', '/', {
          'apikey': key,
          't': t,
          if (y.isNotEmpty) 'y': y,
          'type': it.kind == Kind.series ? 'series' : 'movie',
          'plot': 'short',
        }),
      );
  var data = await query(title, year);
  if (data == null || data['Response'] != 'True') {
    if (year.isNotEmpty) data = await query(title, '');
  }
  if (data == null || data['Response'] != 'True') return null;
  final meta = MetaInfo(found: true);
  meta.awards = translateAwards(_na(data['Awards']));
  meta.plot = _na(data['Plot']);
  meta.poster = _na(data['Poster']);
  meta.cast = _na(data['Actors']);
  meta.director = _na(data['Director']);
  meta.year = _na(data['Year']).split('–').first.trim();
  meta.genres = _na(data['Genre']).replaceAll(', ', ' • ');
  if (_na(data['imdbRating']).isNotEmpty) {
    meta.imdb = '${_na(data['imdbRating'])}/10';
  }
  if (_na(data['Metascore']).isNotEmpty) {
    meta.metacritic = '${_na(data['Metascore'])}/100';
  }
  for (final r in (data['Ratings'] as List?) ?? const []) {
    if (r is! Map) continue;
    final source = '${r['Source'] ?? ''}';
    final value = _na(r['Value']);
    if (value.isEmpty) continue;
    if (source == 'Rotten Tomatoes') meta.rottenTomatoes = value;
    if (source == 'Internet Movie Database') meta.imdb = value;
    if (source == 'Metacritic') meta.metacritic = value;
  }
  return meta;
}

final _metaInFlight = <String, Future<MetaInfo?>>{};

/// Busca prêmios/avaliações do título (cache primeiro, rede depois).
/// Sem chave ou sem resultado: retorna null em silêncio, sem travar a UI.
Future<MetaInfo?> fetchMeta(Item it) {
  if (it.kind == Kind.live) return Future.value(null);
  final (title, year) = cleanTitleYear(it);
  if (title.isEmpty) return Future.value(null);
  final cacheKey = '${it.kind.index}|${seriesKey(title)}|$year';
  return _metaInFlight.putIfAbsent(cacheKey, () async {
    try {
      final tmdbKey = await apiKey('tmdb_api_key');
      final omdbKey = await apiKey('omdb_api_key');
      final cached = MetadataCache._map[cacheKey];
      if (cached != null) {
        final ageDays = (DateTime.now().millisecondsSinceEpoch - cached.ts) ~/
            Duration.millisecondsPerDay;
        final ttl = cached.meta.found ? 30 : 7;
        // se o usuário cadastrou uma chave nova depois, busca de novo
        final missingSource =
            (tmdbKey.isNotEmpty && !cached.tried.contains('tmdb')) ||
                (omdbKey.isNotEmpty && !cached.tried.contains('omdb'));
        if (ageDays < ttl && !missingSource) {
          return cached.meta.found ? cached.meta : null;
        }
      }
      if (tmdbKey.isEmpty && omdbKey.isEmpty) {
        return cached?.meta.found == true ? cached!.meta : null;
      }
      final tried = <String>[];
      var meta = MetaInfo();
      var originalTitle = '';
      if (tmdbKey.isNotEmpty) {
        tried.add('tmdb');
        final r = await _fetchTmdb(tmdbKey, it, title, year);
        if (r != null) {
          meta = r.$1;
          originalTitle = r.$2;
        }
      }
      if (omdbKey.isNotEmpty) {
        tried.add('omdb');
        var om = await _fetchOmdb(
          omdbKey,
          it,
          originalTitle.isNotEmpty ? originalTitle : title,
          year,
        );
        // título original não achou: tenta o título limpo da lista
        if (om == null && originalTitle.isNotEmpty && originalTitle != title) {
          om = await _fetchOmdb(omdbKey, it, title, year);
        }
        if (om != null) {
          meta.found = true;
          meta.awards = om.awards;
          meta.rottenTomatoes = om.rottenTomatoes;
          meta.imdb = om.imdb;
          meta.metacritic = om.metacritic;
          if (meta.plot.isEmpty) meta.plot = om.plot;
          if (meta.poster.isEmpty) meta.poster = om.poster;
          if (meta.cast.isEmpty) meta.cast = om.cast;
          if (meta.director.isEmpty) meta.director = om.director;
          if (meta.year.isEmpty) meta.year = om.year;
          if (meta.genres.isEmpty) meta.genres = om.genres;
        }
      }
      MetadataCache._map[cacheKey] = _MetaEntry(
        DateTime.now().millisecondsSinceEpoch,
        it.key,
        tried.join(','),
        meta,
      );
      if (meta.found) MetadataCache._byItemKey[it.key] = meta;
      MetadataCache._save();
      return meta.found ? meta : null;
    } catch (_) {
      return null;
    } finally {
      _metaInFlight.remove(cacheKey);
    }
  });
}

// Busca ampliada no TMDB (quando há chave): ator/diretor pelo nome,
// gênero e título. Os resultados são cruzados com o catálogo da lista —
// só aparece o que o Fábio realmente tem. Sem chave, retorna vazio e a
// busca local (título + metadados em cache) continua funcionando.
const _tmdbGenres = <String, (int, int)>{
  // nome normalizado -> (id filme, id série)
  'acao': (28, 10759), 'aventura': (12, 10759), 'animacao': (16, 16),
  'comedia': (35, 35), 'crime': (80, 80), 'documentario': (99, 99),
  'drama': (18, 18), 'familia': (10751, 10751), 'fantasia': (14, 10765),
  'historia': (36, 36), 'terror': (27, 9648), 'musica': (10402, 10402),
  'misterio': (9648, 9648), 'romance': (10749, 10749),
  'ficcao cientifica': (878, 10765), 'ficcao': (878, 10765),
  'guerra': (10752, 10768), 'faroeste': (37, 37), 'western': (37, 37),
  'suspense': (53, 9648), 'thriller': (53, 9648),
};

Future<List<Item>> tmdbSearchCatalog(String query) async {
  final cat = AppState.catalog;
  if (cat == null || query.trim().length < 3) return const [];
  final key = await apiKey('tmdb_api_key');
  if (key.isEmpty) return const [];
  final titles = <String>{};
  void addTitles(List? list) {
    for (final r in (list ?? const []).take(60)) {
      if (r is! Map) continue;
      for (final n in [
        r['title'],
        r['name'],
        r['original_title'],
        r['original_name']
      ]) {
        final t = seriesKey('${n ?? ''}');
        if (t.isNotEmpty) titles.add(t);
      }
    }
  }

  try {
    final genre = _tmdbGenres[seriesKey(query)];
    if (genre != null) {
      for (final (type, gid) in [('movie', genre.$1), ('tv', genre.$2)]) {
        final d = await _getJson(Uri.https(
          'api.themoviedb.org',
          '/3/discover/$type',
          {
            'api_key': key,
            'language': 'pt-BR',
            'with_genres': '$gid',
            'sort_by': 'popularity.desc',
          },
        ));
        addTitles(d?['results'] as List?);
      }
    }
    // pessoa: ator ou diretor
    final people = await _getJson(Uri.https(
      'api.themoviedb.org',
      '/3/search/person',
      {'api_key': key, 'query': query, 'language': 'pt-BR'},
    ));
    final personResults = (people?['results'] as List?) ?? const [];
    if (personResults.isNotEmpty && personResults.first is Map) {
      final pid = (personResults.first as Map)['id'];
      final credits = await _getJson(Uri.https(
        'api.themoviedb.org',
        '/3/person/$pid/combined_credits',
        {'api_key': key, 'language': 'pt-BR'},
      ));
      addTitles(credits?['cast'] as List?);
      addTitles(credits?['crew'] as List?);
    }
    // título (pega também título original/traduzido)
    final multi = await _getJson(Uri.https(
      'api.themoviedb.org',
      '/3/search/multi',
      {'api_key': key, 'query': query, 'language': 'pt-BR'},
    ));
    addTitles(multi?['results'] as List?);
  } catch (_) {
    return const [];
  }
  if (titles.isEmpty) return const [];
  final out = <Item>[];
  final seen = <String>{};
  for (final t in titles) {
    for (final it in cat.byTitle[t] ?? const <Item>[]) {
      if (seen.add(it.key)) out.add(it);
      if (out.length >= 120) return out;
    }
  }
  return out;
}

// ---------------- parsing M3U ----------------
final _epRe = RegExp(
  r'^(.*?)[\s._-]*S(\d{1,2})[\s._-]*(?:EP?|E)(\d{1,3})',
  caseSensitive: false,
);

/// Remove etiquetas de qualidade/idioma e pontuação solta do nome da série.
final _bracketRe = RegExp(r'\[[^\]]*\]');
final _yearRe = RegExp(r'\((?:19|20)\d{2}\)');
final _qualityRe = RegExp(
  r'\b(?:HD|FHD|UHD|4K|1080p|720p|480p|LEG|LEGENDADO|DUB|DUBLADO|DUAL|COMPLETA?|TEMPORADA\s*\d+)\b',
  caseSensitive: false,
);
final _dotRe = RegExp(r'[._]+');
final _spaceRe = RegExp(r'\s+');
final _edgeRe = RegExp(r'^[\s\-–—:|]+|[\s\-–—:|]+$');
final _nonAlnumRe = RegExp(r'[^a-z0-9]+');

String cleanSeriesName(String raw) {
  var n = raw
      .replaceAll(_bracketRe, ' ')
      .replaceAll(_yearRe, ' ')
      .replaceAll(_qualityRe, ' ')
      .replaceAll(_dotRe, ' ')
      .replaceAll(_spaceRe, ' ')
      .trim();
  n = n.replaceAll(_edgeRe, '').trim();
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
  return n.replaceAll(_nonAlnumRe, ' ').trim();
}

/// Título limpo do episódio, sem repetir nome da série nem S01E01.
String cleanEpisodeTitle(Item ep) {
  var n = ep.name;
  final m = _epRe.firstMatch(n);
  if (m != null) n = n.substring(m.end);
  n = n
      .replaceAll(RegExp(r'^[\s\-–—:|]+'), '')
      .replaceAll(_bracketRe, ' ')
      .replaceAll(_dotRe, ' ')
      .replaceAll(_spaceRe, ' ')
      .trim();
  if (n.isEmpty || seriesKey(n) == seriesKey(ep.series)) {
    return ep.episode > 0 ? 'Episódio ${ep.episode}' : ep.name;
  }
  return n;
}

final _xRe = RegExp(r'\b\d{1,2}x\d{1,3}\b');
final _tRe = RegExp(r'\bT\d{1,2}\s*EP?\d{1,3}\b', caseSensitive: false);
final _tempRe = RegExp(
  r'temporada\s*\d+.*(?:epis[oó]dio|ep)\s*\d+',
  caseSensitive: false,
);
final _fileRe = RegExp(r'\.(mp4|mkv|avi|mov)(\?|$)');

Kind classify(String name, String group, String url) {
  final g = group.toLowerCase();
  final u = url.toLowerCase();
  // 1) URL estilo Xtream é o sinal mais confiável
  if (u.contains('/series/')) return Kind.series;
  if (u.contains('/movie/')) return Kind.movie;
  if (u.contains('/live/')) return Kind.live;
  // 1b) categoria claramente de TV ao vivo vence padrão de episódio no
  // nome do canal (era o que misturava canais com as séries)
  if (g.contains('ao vivo') ||
      g.contains('aovivo') ||
      g.contains('live tv') ||
      g.contains('canais') ||
      g.contains('canal ') ||
      g.startsWith('tv ') ||
      g.contains('| tv') ||
      g.contains('abertos') ||
      g.contains('24h') ||
      g.contains('24 horas')) {
    return Kind.live;
  }
  // 2) padrão de episódio no nome (S01E01, 1x01, T1 E1)
  if (_epRe.hasMatch(name) ||
      _xRe.hasMatch(name) ||
      _tRe.hasMatch(name) ||
      _tempRe.hasMatch(name)) {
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
  if (_fileRe.hasMatch(u)) return Kind.movie;
  return Kind.live;
}

final _groupRe = RegExp(r'group-title="([^"]*)"');
final _logoRe = RegExp(r'tvg-logo="([^"]*)"');
final _tvgIdRe = RegExp(r'tvg-id="([^"]*)"');
final _epXRe = RegExp(r'^(.*?)\s+(\d{1,2})x(\d{1,3})\b');
final _epTRe = RegExp(
  r'^(.*?)\s+T(\d{1,2})\s*EP?(\d{1,3})\b',
  caseSensitive: false,
);
final _epTempRe = RegExp(
  r'^(.*?)[\s\-–—:|]*temporada\s*(\d{1,2})[\s\-–—:|]*(?:epis[oó]dio|ep)\s*(\d{1,3})',
  caseSensitive: false,
);
final _epOnlyRe = RegExp(
  r'^(.*?)[\s\-–—:|]+(?:epis[oó]dio|ep|cap[ií]tulo)\s*(\d{1,3})\b',
  caseSensitive: false,
);

// Parsing em fluxo, linha a linha, fora da UI (via compute): a lista
// pode ter qualquer tamanho — nada é recusado por tamanho. TV ao vivo
// entra separada (aba Ao vivo), duplicatas pelo link não
// entram e nomes de grupo/série repetidos compartilham a mesma string,
// para caber na memória do Fire Stick 32 bits sem impedir a entrada.
class _M3uParser {
  final out = <Item>[];
  final _seenUrls = <String>{};
  final _interned = <String, String>{};
  String? _name;
  var _logo = '', _group = 'Sem categoria', _epgId = '';

  String _intern(String v) => _interned.putIfAbsent(v, () => v);

  void addLine(String raw) {
    final line = raw.trim();
    if (line.startsWith('#EXTINF')) {
      _group = _intern(_groupRe.firstMatch(line)?.group(1) ?? 'Sem categoria');
      _logo = _logoRe.firstMatch(line)?.group(1) ?? '';
      _epgId = _tvgIdRe.firstMatch(line)?.group(1) ?? '';
      _name = line.substring(line.lastIndexOf(',') + 1).trim();
    } else if (line.isNotEmpty && !line.startsWith('#') && _name != null) {
      final name = _name!;
      _name = null;
      final kind = classify(name, _group, line);
      if (!_seenUrls.add(line)) return; // duplicata pelo link
      var series = '', season = 0, episode = 0;
      // regex de episódio só quando há número no nome (quase sempre)
      final m = name.contains(RegExp(r'\d'))
          ? (_epRe.firstMatch(name) ??
              _epXRe.firstMatch(name) ??
              _epTRe.firstMatch(name) ??
              _epTempRe.firstMatch(name))
          : null;
      if (m != null) {
        series = _intern(cleanSeriesName(m.group(1)!));
        season = int.parse(m.group(2)!);
        episode = int.parse(m.group(3)!);
      } else if (kind == Kind.series) {
        final em = _epOnlyRe.firstMatch(name);
        if (em != null) {
          series = _intern(cleanSeriesName(em.group(1)!));
          season = 1;
          episode = int.parse(em.group(2)!);
        } else {
          series = _intern(cleanSeriesName(name));
        }
      }
      out.add(
        Item(
          name: name,
          group: _group,
          url: line,
          logo: _logo,
          kind: kind,
          series: series,
          season: season,
          episode: episode,
          epgId: _epgId,
        ),
      );
    }
  }
}

List<Item> parseM3u(String text) {
  final parser = _M3uParser();
  for (final line in const LineSplitter().convert(text)) {
    parser.addLine(line);
  }
  return parser.out;
}

// Lê o arquivo baixado em fluxo: nunca segura o texto inteiro da lista
// na memória, por maior que ela seja.
Future<List<Item>> parseM3uFile(String path) async {
  final parser = _M3uParser();
  final lines = File(path)
      .openRead()
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (final line in lines) {
    parser.addLine(line);
  }
  return parser.out;
}

// ---------------- Xtream Codes ----------------
String xtreamBase(Source s) {
  var server = s.server.trim();
  if (!server.startsWith('http')) server = 'http://$server';
  return server.replaceAll(RegExp(r'/$'), '');
}

Future<List<int>> xtreamApiRaw(
  Source s,
  String pwd,
  String action, [
  Map<String, String> extra = const {},
  Duration timeout = const Duration(seconds: 120),
]) async {
  final uri = Uri.parse('${xtreamBase(s)}/player_api.php').replace(
    queryParameters: {
      'username': s.user,
      'password': pwd,
      'action': action,
      ...extra,
    },
  );
  final res = await http.get(uri).timeout(timeout);
  if (res.statusCode != 200) throw 'erro ${res.statusCode}';
  return res.bodyBytes;
}

Future<dynamic> xtreamApi(
  Source s,
  String pwd,
  String action, [
  Map<String, String> extra = const {},
  Duration timeout = const Duration(seconds: 120),
]) async {
  final bytes = await xtreamApiRaw(s, pwd, action, extra, timeout);
  return jsonDecode(utf8.decode(bytes, allowMalformed: true));
}

typedef _XtreamArgs = ({
  List<int> bytes,
  Map<String, String> cats,
  String base,
  String user,
  String pwd,
});

List<Item> _parseXtreamVod(_XtreamArgs a) {
  final data = jsonDecode(utf8.decode(a.bytes, allowMalformed: true)) as List;
  final seen = <String>{};
  return [
    for (final c in data)
      if (seen.add('${c['stream_id']}'))
        Item(
          name: '${c['name'] ?? ''}',
          group: a.cats['${c['category_id']}'] ?? 'Filmes',
          url:
              '${a.base}/movie/${a.user}/${a.pwd}/${c['stream_id']}.${c['container_extension'] ?? 'mp4'}',
          logo: '${c['stream_icon'] ?? ''}',
          kind: Kind.movie,
          rating: '${c['rating'] ?? ''}',
        ),
  ];
}

List<Item> _parseXtreamSeries(_XtreamArgs a) {
  final data = jsonDecode(utf8.decode(a.bytes, allowMalformed: true)) as List;
  final seen = <String>{};
  String plotOf(dynamic c) {
    final p = '${c['plot'] ?? ''}';
    // sinopse cortada na memória; a completa vem do TMDB/Xtream ao abrir
    return p.length > 500 ? p.substring(0, 500) : p;
  }

  return [
    for (final c in data)
      if (seen.add('${c['series_id']}'))
        Item(
          name: '${c['name'] ?? ''}',
          group: a.cats['${c['category_id']}'] ?? 'Séries',
          url: '',
          logo: '${c['cover'] ?? ''}',
          kind: Kind.series,
          series: cleanSeriesName('${c['name'] ?? ''}'),
          plot: plotOf(c),
          rating: '${c['rating'] ?? ''}',
          xtreamSeriesId: '${c['series_id']}',
        ),
  ];
}

List<Item> _parseXtreamLive(_XtreamArgs a) {
  final data = jsonDecode(utf8.decode(a.bytes, allowMalformed: true)) as List;
  final seen = <String>{};
  return [
    for (final c in data)
      if (seen.add('${c['stream_id']}'))
        Item(
          name: '${c['name'] ?? ''}',
          group: a.cats['${c['category_id']}'] ?? 'Ao vivo',
          url: '${a.base}/live/${a.user}/${a.pwd}/${c['stream_id']}.ts',
          logo: '${c['stream_icon'] ?? ''}',
          kind: Kind.live,
          epgId: '${c['epg_channel_id'] ?? ''}',
        ),
  ];
}

Future<List<Item>> loadXtream(Source s, String pwd) async {
  final base = xtreamBase(s);
  Future<Map<String, String>> cats(String action) async {
    try {
      final data = await xtreamApi(
          s, pwd, action, const {}, const Duration(seconds: 20));
      return {
        for (final c in data as List)
          '${c['category_id']}': '${c['category_name'] ?? 'Sem categoria'}',
      };
    } catch (_) {
      return {};
    }
  }

  Future<List<int>?> raw(String action) async {
    try {
      return await xtreamApiRaw(s, pwd, action);
    } catch (_) {
      return null;
    }
  }

  // categorias e listas em paralelo; parsing pesado fora da thread da UI.
  // Ao vivo entra separado, só para a aba Ao vivo.
  final catList = await Future.wait([
    cats('get_vod_categories'),
    cats('get_series_categories'),
    cats('get_live_categories'),
  ]);
  final bodies = await Future.wait(
      [raw('get_vod_streams'), raw('get_series'), raw('get_live_streams')]);
  _XtreamArgs args(int i) =>
      (bytes: bodies[i]!, cats: catList[i], base: base, user: s.user, pwd: pwd);
  final parts = await Future.wait([
    if (bodies[0] != null)
      compute(_parseXtreamVod, args(0))
    else
      Future.value(<Item>[]),
    if (bodies[1] != null)
      compute(_parseXtreamSeries, args(1))
    else
      Future.value(<Item>[]),
    if (bodies[2] != null)
      compute(_parseXtreamLive, args(2))
    else
      Future.value(<Item>[]),
  ]);
  final all = [...parts[0], ...parts[1], ...parts[2]];
  if (all.isEmpty) {
    throw 'o servidor não respondeu ou a lista veio vazia. '
        'Confira servidor, usuário e senha e tente de novo.';
  }
  return all;
}

Future<List<Item>> loadXtreamEpisodes(Source s, String pwd, Item show) async {
  final base = xtreamBase(s);
  final data = await xtreamApi(s, pwd, 'get_series_info', {
    'series_id': show.xtreamSeriesId,
  });
  final out = <Item>[];
  final episodes = (data['episodes'] ?? {}) as Map;
  episodes.forEach((seasonKey, list) {
    for (final ep in list as List) {
      final ext = '${ep['container_extension'] ?? 'mp4'}';
      final info = (ep['info'] ?? {}) as Map;
      out.add(
        Item(
          name: '${ep['title'] ?? 'Episódio ${ep['episode_num']}'}',
          group: show.group,
          url: '$base/series/${s.user}/$pwd/${ep['id']}.$ext',
          logo: '${info['movie_image'] ?? show.logo}',
          kind: Kind.series,
          series: cleanSeriesName(show.name),
          season: int.tryParse('$seasonKey') ?? 0,
          episode: int.tryParse('${ep['episode_num']}') ?? 0,
          plot: '${info['plot'] ?? ''}',
        ),
      );
    }
  });
  out.sort(
    (a, b) => a.season != b.season
        ? a.season.compareTo(b.season)
        : a.episode.compareTo(b.episode),
  );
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
    int.parse(m.group(6)!),
  );
  final tz = m.group(7);
  if (tz != null) {
    final sign = tz.startsWith('-') ? -1 : 1;
    final off = Duration(
      hours: int.parse(tz.substring(1, 3)),
      minutes: int.parse(tz.substring(3)),
    );
    dt = dt.subtract(off * sign);
  }
  return dt.toLocal();
}

final _epgRe = RegExp(
  r'<programme start="([^"]+)" stop="([^"]+)" channel="([^"]+)">.*?<title[^>]*>([^<]*)</title>',
  dotAll: true,
);

Map<String, List<EpgEntry>> parseEpgBytes(List<int> bytes) =>
    parseEpg(utf8.decode(bytes, allowMalformed: true));

Map<String, List<EpgEntry>> parseEpg(String xml) {
  final out = <String, List<EpgEntry>>{};
  // só guarda a janela útil: 12h atrás até 48h à frente. XMLTV de lista
  // grande traz semanas de grade e estourava a memória do Fire TV.
  final now = DateTime.now();
  final from = now.subtract(const Duration(hours: 12));
  final to = now.add(const Duration(hours: 48));
  for (final m in _epgRe.allMatches(xml)) {
    final start = parseXmltvDate(m.group(1)!);
    final stop = parseXmltvDate(m.group(2)!);
    if (start == null || stop == null) continue;
    if (stop.isBefore(from) || start.isAfter(to)) continue;
    (out[m.group(3)!] ??= []).add(EpgEntry(start, stop, m.group(4)!.trim()));
  }
  for (final list in out.values) {
    list.sort((a, b) => a.start.compareTo(b.start));
  }
  return out;
}

// ---------------- catálogo pré-calculado ----------------
// Tudo que era recalculado a cada build (filtro por tipo, agrupamento de
// séries com regex, busca por chave, grupos) é calculado UMA vez, fora da
// thread da UI, quando a lista carrega. Navegar com o controle não
// recalcula nada — era a causa principal do travamento com lista grande.
class Catalog {
  Catalog(
    this.live,
    this.movies,
    this.series,
    this.byKey,
    this.byContentId,
    this.groups,
    this.groupItems,
    this.suggested,
    this.episodesBySeries,
    this.searchPool,
    this.searchTexts,
    this.byTitle,
    this.trending,
  );
  final List<Item> live, movies, series; // series já agrupada (1 cartão/série)
  final Map<String, Item> byKey;
  final Map<String, Item> byContentId; // identidade estável -> item
  final Map<String, List<String>> groups; // 'live'|'movie'|'series'|'all'
  final Map<String, List<Item>> groupItems; // 'kindIndex|grupo' ou 'all|grupo'
  final Map<String, List<Item>> suggested; // 'kindIndex|grupo' (máx. 31)
  final Map<String, List<Item>> episodesBySeries; // seriesKey -> episódios
  final List<Item> searchPool;
  final List<String> searchTexts; // normalizado, alinhado com searchPool
  final Map<String, List<Item>> byTitle; // título limpo -> itens (TMDB)
  final List<Item> trending; // "Em alta" pré-calculado do catálogo

  List<Item> ofKind(Kind? kind) => switch (kind) {
        Kind.live => live,
        Kind.movie => movies,
        Kind.series => series,
        null => searchPool,
      };
}

Catalog buildCatalog(List<Item> items) {
  final live = <Item>[], movies = <Item>[], seriesRaw = <Item>[];
  final byKey = <String, Item>{};
  final byContentId = <String, Item>{};
  for (final i in items) {
    byKey.putIfAbsent(i.key, () => i);
    byContentId.putIfAbsent(i.contentId, () => i);
    switch (i.kind) {
      case Kind.live:
        live.add(i);
      case Kind.movie:
        movies.add(i);
      case Kind.series:
        seriesRaw.add(i);
    }
  }
  final series = dedupeSeries(seriesRaw);
  final byKind = <String, List<Item>>{
    'live': live,
    'movie': movies,
    'series': series,
  };
  final groups = <String, List<String>>{};
  final groupItems = <String, List<Item>>{};
  final suggested = <String, List<Item>>{};
  for (final e in byKind.entries) {
    final kindIdx = Kind.values.byName(e.key).index;
    final gs = <String>{};
    for (final i in e.value) {
      gs.add(i.group);
      (groupItems['$kindIdx|${i.group}'] ??= []).add(i);
      final sug = suggested['$kindIdx|${i.group}'] ??= [];
      if (sug.length < 31) sug.add(i);
    }
    groups[e.key] = gs.toList()..sort();
  }
  final all = [...live, ...movies, ...series];
  final allGroups = <String>{};
  for (final i in all) {
    allGroups.add(i.group);
    (groupItems['all|${i.group}'] ??= []).add(i);
  }
  groups['all'] = allGroups.toList()..sort();
  // episódios por série, sem duplicatas, ordenados
  final episodesBySeries = <String, List<Item>>{};
  final seenEp = <String, Set<String>>{};
  for (final e in seriesRaw) {
    if (e.url.isEmpty) continue;
    final k = seriesKey(e.series.isNotEmpty ? e.series : e.name);
    if (e.episode > 0 && !(seenEp[k] ??= {}).add('${e.season}x${e.episode}')) {
      continue;
    }
    (episodesBySeries[k] ??= []).add(e);
  }
  for (final list in episodesBySeries.values) {
    list.sort(
      (a, b) => a.season != b.season
          ? a.season.compareTo(b.season)
          : a.episode.compareTo(b.episode),
    );
  }
  final searchPool = [...series, ...movies];
  // busca sem acento e incluindo a categoria da lista
  final searchTexts = [
    for (final i in searchPool)
      seriesKey(i.series.isEmpty || i.series == i.name
          ? '${i.name} ${i.group}'
          : '${i.name} ${i.series} ${i.group}'),
  ];
  final byTitle = <String, List<Item>>{};
  for (final i in searchPool) {
    final t = seriesKey(i.series.isNotEmpty ? i.series : i.name);
    if (t.isEmpty) continue;
    final list = byTitle[t] ??= [];
    if (list.length < 4) list.add(i);
  }
  // "Em alta" sem API: nota da lista, capa e ano recente no nome.
  // Com chave TMDB, a Home mistura a popularidade já em cache.
  double trendScore(Item i) {
    var sc = (double.tryParse(i.rating) ?? 0) * 10;
    if (i.logo.isNotEmpty) sc += 8;
    final ym = RegExp(r'\b(19|20)\d{2}\b').firstMatch(i.name);
    if (ym != null) sc += (int.parse(ym.group(0)!) - 1980).clamp(0, 50);
    return sc;
  }

  final trendingPool = searchPool.take(6000).toList()
    ..sort((a, b) => trendScore(b).compareTo(trendScore(a)));
  return Catalog(
    live,
    movies,
    series,
    byKey,
    byContentId,
    groups,
    groupItems,
    suggested,
    episodesBySeries,
    searchPool,
    searchTexts,
    byTitle,
    trendingPool.take(24).toList(),
  );
}

List<Item> decodeCache(String raw) {
  final data = jsonDecode(raw);
  if (data is! List) throw 'cache inválido';
  return [
    for (final j in data.take(4000))
      if (j is Map) Item.fromJson(j.cast<String, dynamic>()),
  ]..removeWhere((i) => i.name.isEmpty);
}

// Cache enxuto p/ abertura rápida no Fire Stick 32 bits: no máximo 4.000
// itens e sinopse cortada. É só a abertura imediata; a lista completa
// chega na atualização em segundo plano.
String encodeCache(List<Item> items) {
  // balanceado: metade filmes, metade séries/episódios, para a abertura
  // pelo cache já mostrar os dois lados mesmo com lista gigante
  final movies = items.where((i) => i.kind == Kind.movie).take(1600);
  final series = items.where((i) => i.kind == Kind.series).take(1600);
  final live = items.where((i) => i.kind == Kind.live).take(800);
  return jsonEncode([
    for (final i in [...live, ...movies, ...series])
      {
        ...i.toJson(),
        'p': i.plot.length > 240 ? i.plot.substring(0, 240) : i.plot,
      },
  ]);
}

// ---------------- estado global simples ----------------
class AppState {
  static Profile? profile;
  static List<Item> items = [];
  static Catalog? catalog;
  static int catalogVersion = 0;
  static Source? source;
  static Map<String, List<EpgEntry>> epg = {};
  static bool loading = false;
  static String loadWarning = '';

  static Future<void> setItems(List<Item> list) async {
    // Ao vivo fica separado no catálogo (aba própria), fora de
    // Filmes/Séries, busca e recomendações.
    // sem teto de itens: lista grande entra inteira. O que é limitado é
    // cache (4.000), fileiras/grades renderizadas e imagens — nunca a
    // entrada. Catálogo fora da UI, com prazo folgado p/ lista gigante.
    final built =
        await compute(buildCatalog, list).timeout(const Duration(seconds: 120));
    items = list;
    catalog = built;
    catalogVersion++;
  }

  static String get pid => profile?.id ?? 'default';

  // favoritos/histórico/progresso em memória: antes cada card relia o
  // SharedPreferences e reconstruía o conjunto a cada build.
  static Set<String>? _favs;
  static String _favsPid = '';
  static Set<String> get favs {
    if (_favs == null || _favsPid != pid) {
      _favsPid = pid;
      _favs = (prefs.getStringList('favs_$pid') ??
              prefs.getStringList('favs') ??
              [])
          .toSet();
    }
    return _favs!;
  }

  static void toggleFav(Item it) {
    final f = favs;
    f.contains(it.key) ? f.remove(it.key) : f.add(it.key);
    prefs.setStringList('favs_$pid', f.toList());
  }

  // gostei / não gostei por perfil: alimenta as recomendações
  static Set<String>? _liked, _disliked;
  static String _ratingsPid = '';
  static void _ensureRatings() {
    if (_liked != null && _ratingsPid == pid) return;
    _ratingsPid = pid;
    _liked = (prefs.getStringList('liked_$pid') ?? []).toSet();
    _disliked = (prefs.getStringList('disliked_$pid') ?? []).toSet();
  }

  static Set<String> get liked {
    _ensureRatings();
    return _liked!;
  }

  static Set<String> get disliked {
    _ensureRatings();
    return _disliked!;
  }

  /// 1 = gostei, -1 = não gostei, 0 = sem avaliação.
  static int ratingOf(Item it) =>
      liked.contains(it.key) ? 1 : (disliked.contains(it.key) ? -1 : 0);

  static void toggleRating(Item it, int value) {
    _ensureRatings();
    if (value > 0) {
      liked.contains(it.key) ? liked.remove(it.key) : liked.add(it.key);
      disliked.remove(it.key);
    } else {
      disliked.contains(it.key)
          ? disliked.remove(it.key)
          : disliked.add(it.key);
      liked.remove(it.key);
    }
    prefs.setStringList('liked_$pid', liked.toList());
    prefs.setStringList('disliked_$pid', disliked.toList());
  }

  /// Capa conforme o perfil: quando o TMDB tem alternativas, cada perfil
  /// vê uma arte estável (mesma capa sempre p/ aquele perfil/título).
  /// Sem alternativas, vale a capa da lista.
  static String preferredCover(Item it) {
    final meta = MetadataCache.forItem(it);
    final alts = meta?.altPosters ?? const <String>[];
    final hasTaste =
        liked.isNotEmpty || disliked.isNotEmpty || history.isNotEmpty;
    if (alts.length > 1 && hasTaste) {
      var h = 0;
      for (final c in '$pid|${it.key}'.codeUnits) {
        h = (h * 31 + c) & 0x7fffffff;
      }
      return alts[h % alts.length];
    }
    if (it.logo.isNotEmpty) return it.logo;
    return meta?.poster ?? '';
  }

  static List<String>? _history;
  static String _historyPid = '';
  static List<String> get history {
    if (_history == null || _historyPid != pid) {
      _historyPid = pid;
      _history = prefs.getStringList('hist_$pid') ?? [];
    }
    return _history!;
  }

  static void pushHistory(Item it) {
    // histórico guarda a identidade estável; a chave antiga (link)
    // continua aceita na leitura p/ não perder o que já existia
    final h = history
      ..remove(it.key)
      ..remove(it.contentId);
    h.insert(0, it.contentId);
    if (h.length > 60) h.removeRange(60, h.length);
    prefs.setStringList('hist_$pid', h);
  }

  // progresso preciso em milissegundos: continuar exatamente de onde
  // parou. Migra o formato antigo em segundos quando ele existe.
  static final _progressMs = <String, (int, int)>{};
  // hash estável entre aberturas do app (String.hashCode muda a cada
  // execução e fazia o progresso "sumir", retomando do começo)
  static String _hashOf(String raw) {
    var h = 0x811c9dc5;
    for (final c in raw.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }

  static String _stableKey(Item it) => _hashOf(it.contentId);
  static String _legacyKey(Item it) => _hashOf(it.key);

  static (int, int) _progMsOf(Item it) => _progressMs.putIfAbsent(
        '${pid}_${it.contentId}',
        () {
          // novo: identidade estável. Migração: se não houver, lê o
          // progresso antigo amarrado ao link e adota o valor.
          for (final k in [_stableKey(it), _legacyKey(it)]) {
            final ms = prefs.getInt('progms2_${pid}_$k');
            if (ms != null) {
              return (ms, prefs.getInt('durms2_${pid}_$k') ?? 0);
            }
          }
          return (0, 0);
        },
      );

  /// Item mínimo salvo do Continuar assistindo: mesmo fora do cache
  /// inicial de 4.000 itens, o card continua visível e retomável.
  static void rememberContinueItem(Item it) {
    if (it.kind == Kind.live) return;
    prefs.setString(
      'contitem_${pid}_${_stableKey(it)}',
      jsonEncode(it.toJson()),
    );
  }

  static Item? rememberedContinueItem(String contentId) {
    final raw = prefs.getString('contitem_${pid}_${_hashOf(contentId)}');
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      if (j is Map) return Item.fromJson(j.cast<String, dynamic>());
    } catch (_) {}
    return null;
  }

  static int progressMsOf(Item it) => _progMsOf(it).$1;
  static int durationMsOf(Item it) => _progMsOf(it).$2;
  static int progressOf(Item it) => progressMsOf(it) ~/ 1000;
  static double progressFraction(Item it) {
    final (prog, dur) = _progMsOf(it);
    if (dur <= 0) return 0;
    return (prog / dur).clamp(0.0, 1.0);
  }

  static void saveProgressMs(Item it, int positionMs, int durationMs) {
    if (durationMs > 0 && positionMs > durationMs - 30000) {
      _progressMs['${pid}_${it.contentId}'] = (0, durationMs);
      prefs.remove('progms2_${pid}_${_stableKey(it)}');
      prefs.remove('progms2_${pid}_${_legacyKey(it)}');
    } else if (positionMs > 3000) {
      _progressMs['${pid}_${it.contentId}'] = (positionMs, durationMs);
      // grava na identidade nova e na antiga (migração segura)
      for (final k in [_stableKey(it), _legacyKey(it)]) {
        prefs.setInt('progms2_${pid}_$k', positionMs);
        if (durationMs > 0) prefs.setInt('durms2_${pid}_$k', durationMs);
      }
      rememberContinueItem(it);
    }
  }

  static void saveProgress(Item it, int seconds, int duration) =>
      saveProgressMs(it, seconds * 1000, duration * 1000);

  static List<Item> visible(List<Item> list) => list;

  static Item? byKey(String key) =>
      catalog?.byKey[key] ?? catalog?.byContentId[key];

  static List<EpgEntry>? _epgList(Item it) => epg[it.epgId] ?? epg[it.name];

  // busca binária na grade ordenada (antes varria a grade inteira por card)
  static EpgEntry? epgNow(Item it) {
    final list = _epgList(it);
    if (list == null || list.isEmpty) return null;
    final now = DateTime.now();
    var lo = 0, hi = list.length - 1, idx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) ~/ 2;
      if (list[mid].start.isAfter(now)) {
        hi = mid - 1;
      } else {
        idx = mid;
        lo = mid + 1;
      }
    }
    if (idx < 0) return null;
    final e = list[idx];
    return now.isBefore(e.stop) ? e : null;
  }

  static EpgEntry? epgNext(Item it) {
    final list = _epgList(it);
    if (list == null || list.isEmpty) return null;
    final now = DateTime.now();
    var lo = 0, hi = list.length - 1, idx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) ~/ 2;
      if (list[mid].start.isAfter(now)) {
        idx = mid;
        hi = mid - 1;
      } else {
        lo = mid + 1;
      }
    }
    return idx < 0 ? null : list[idx];
  }
}

// Carregamento em etapas, pensado para o Fire Stick 32 bits:
// 1) cache enxuto (v2) abre na hora e a tela redesenha via [onStage];
// 2) rede com prazos curtos e prazo total — nunca carregamento infinito;
// 3) se a atualização falhar mas o cache abriu, mantém o cache e avisa;
// 4) cache antigo (v1, pesado), gigante ou corrompido é descartado.
Future<void> loadSourceItems(
  Source s, {
  bool force = false,
  void Function(String stage)? onStage,
}) async {
  AppState.source = s;
  AppState.loading = true;
  AppState.loadWarning = '';
  final cacheKey = 'cache2_${s.id}';
  var showingCache = false;
  try {
    // descarta o cache da versão anterior: era grande e pesava na abertura
    if (prefs.containsKey('cache_${s.id}')) {
      unawaited(prefs.remove('cache_${s.id}'));
    }
    if (!force) {
      final cached = prefs.getString(cacheKey);
      if (cached != null) {
        if (cached.length > 10 * 1024 * 1024) {
          unawaited(prefs.remove(cacheKey)); // gigante: descarta
        } else {
          onStage?.call('Abrindo sua lista salva…');
          try {
            final items = await compute(decodeCache, cached)
                .timeout(const Duration(seconds: 15));
            if (items.isNotEmpty) {
              await AppState.setItems(items)
                  .timeout(const Duration(seconds: 45));
              showingCache = true;
              onStage?.call('Atualizando a lista…');
            }
          } catch (_) {
            // corrompido ou lento demais: descarta e segue para a rede
            unawaited(prefs.remove(cacheKey));
          }
        }
      }
    }
    onStage?.call(
      showingCache ? 'Atualizando a lista…' : 'Baixando sua lista…',
    );
    Future<List<Item>> fetch() async {
      if (s.type == 'xtream') {
        final pwd = await sourcePassword(s);
        onStage?.call('Baixando canais, filmes e séries…');
        return loadXtream(s, pwd);
      }
      // Download em fluxo para arquivo temporário: lista de qualquer
      // tamanho entra, sem segurar tudo na memória e sem recusa por
      // tamanho. O progresso aparece por etapas na tela.
      final client = http.Client();
      final tmp =
          File('${Directory.systemTemp.path}/fsociedade_lista_${s.id}.m3u');
      try {
        final req = http.Request('GET', Uri.parse(s.url));
        final res = await client.send(req).timeout(const Duration(seconds: 45));
        if (res.statusCode != 200) {
          throw 'o servidor respondeu erro ${res.statusCode}';
        }
        final sink = tmp.openWrite();
        var downloaded = 0;
        var lastStageMb = -1;
        try {
          await for (final chunk
              in res.stream.timeout(const Duration(seconds: 60))) {
            sink.add(chunk);
            downloaded += chunk.length;
            final mb = downloaded ~/ (1024 * 1024);
            if (mb >= lastStageMb + 5) {
              lastStageMb = mb;
              onStage?.call('Baixando sua lista… $mb MB');
            }
          }
        } finally {
          await sink.close();
        }
        onStage?.call('Organizando canais, filmes e séries…');
        return await compute(parseM3uFile, tmp.path)
            .timeout(const Duration(seconds: 180));
      } finally {
        client.close();
        unawaited(tmp.delete().catchError((_) => tmp));
      }
    }

    // prazo total folgado p/ lista gigante, mas nunca infinito:
    // passou disso, sai do carregamento com erro claro
    final items = await fetch().timeout(
      const Duration(seconds: 360),
      onTimeout: () => throw 'demorou demais para responder. '
          'Confira a internet e tente de novo.',
    );
    if (items.isEmpty) {
      throw 'a lista veio vazia. Confira o cadastro e tente de novo.';
    }
    onStage?.call('Organizando filmes e séries…');
    await AppState.setItems(items).timeout(const Duration(seconds: 150));
    // cache: manda p/ o isolate só o subconjunto que vai ser salvo
    final cacheSubset = [
      ...items.where((i) => i.kind == Kind.live).take(800),
      ...items.where((i) => i.kind == Kind.movie).take(1600),
      ...items.where((i) => i.kind == Kind.series).take(1600),
    ];
    unawaited(
      compute(encodeCache, cacheSubset)
          .then((raw) => prefs.setString(cacheKey, raw))
          .catchError((_) => false),
    );
  } catch (e) {
    final msg = e is TimeoutException
        ? 'demorou demais para responder. Confira a internet e tente de novo.'
        : '$e';
    if (showingCache && AppState.items.isNotEmpty) {
      // já está usando a lista salva: não derruba a tela, só avisa
      AppState.loadWarning =
          'Não consegui atualizar a lista ($msg). Mostrando a lista salva.';
    } else {
      throw msg;
    }
  } finally {
    AppState.loading = false;
  }
}

// ---------------- recomendações locais por perfil ----------------
// Sem API externa: aprende com favoritos, histórico, progresso/conclusão e
// categorias mais assistidas do perfil. Roda em isolate e fica cacheado na
// Home (só recalcula quando catálogo/perfil/favoritos/histórico mudam).
typedef _RecArgs = ({
  List<Item> pool,
  List<String> favKeys,
  List<String> likedKeys,
  List<String> dislikedKeys,
  List<String> historyKeys, // mais recente primeiro
  Map<String, double> progress, // key -> fração assistida
});

const _stopWords = {
  'the',
  'and',
  'for',
  'com',
  'sem',
  'uma',
  'dos',
  'das',
  'por',
  'para',
  'que',
  'de',
  'do',
  'da',
  'em',
  'no',
  'na',
  'os',
  'as',
  'um',
  'ao',
  'e',
  'o',
  'a',
  'hd',
  'fhd',
  '4k',
  'dublado',
  'legendado',
  'leg',
  'dub',
};

Set<String> _titleTokens(Item i) =>
    seriesKey(i.series.isNotEmpty ? i.series : i.name)
        .split(' ')
        .where((t) => t.length > 2 && !_stopWords.contains(t))
        .toSet();

({List<Item> forYou, String becauseTitle, List<Item> because})
    buildRecommendations(_RecArgs a) {
  final byKey = {for (final i in a.pool) i.key: i};
  final favs = a.favKeys.toSet();
  final disliked = a.dislikedKeys.toSet();
  final completed = {
    for (final e in a.progress.entries)
      if (e.value >= 0.9) e.key,
  };
  // sementes: favoritos + histórico recente, com peso por recência/progresso
  final seeds = <Item>[];
  final seedWeight = <String, double>{};
  void addSeed(String key, double w) {
    final it = byKey[key];
    if (it == null) return;
    if (!seedWeight.containsKey(key)) seeds.add(it);
    seedWeight[key] = (seedWeight[key] ?? 0) + w;
  }

  for (final k in a.favKeys) {
    addSeed(k, 3);
  }
  for (final k in a.likedKeys) {
    addSeed(k, 4); // gostei: sinal mais forte do perfil
  }
  // não gostei: empurra categoria/palavras para baixo e sai das fileiras
  final negCat = <String, double>{};
  final negTokens = <String, double>{};
  for (final k in a.dislikedKeys) {
    final it = byKey[k];
    if (it == null) continue;
    negCat['${it.kind.index}|${it.group}'] =
        (negCat['${it.kind.index}|${it.group}'] ?? 0) + 2;
    for (final t in _titleTokens(it)) {
      negTokens[t] = (negTokens[t] ?? 0) + 1;
    }
  }
  for (var i = 0; i < a.historyKeys.length && i < 30; i++) {
    final k = a.historyKeys[i];
    final frac = a.progress[k] ?? 0;
    // concluiu = gostou (peso alto); abandonou no começo = peso baixo
    final w = (frac >= 0.9
            ? 2.5
            : frac > 0.3
                ? 1.5
                : 0.5) *
        (1 - i / 40);
    addSeed(k, w);
  }

  if (seeds.isEmpty) {
    // perfil novo: destaques da lista (avaliação, com capa), filmes/séries
    final highlights = a.pool
        .where(
          (i) =>
              i.kind != Kind.live &&
              !completed.contains(i.key) &&
              !disliked.contains(i.key),
        )
        .toList()
      ..sort((x, y) {
        final rx = double.tryParse(x.rating) ?? 0;
        final ry = double.tryParse(y.rating) ?? 0;
        if (rx != ry) return ry.compareTo(rx);
        return (y.logo.isEmpty ? 0 : 1) - (x.logo.isEmpty ? 0 : 1);
      });
    return (
      forYou: highlights.take(40).toList(),
      becauseTitle: '',
      because: const [],
    );
  }

  final catWeight = <String, double>{};
  final kindWeight = <Kind, double>{};
  final tokenWeight = <String, double>{};
  for (final seed in seeds) {
    final w = seedWeight[seed.key]!;
    catWeight['${seed.kind.index}|${seed.group}'] =
        (catWeight['${seed.kind.index}|${seed.group}'] ?? 0) + w;
    kindWeight[seed.kind] = (kindWeight[seed.kind] ?? 0) + w * 0.3;
    for (final t in _titleTokens(seed)) {
      tokenWeight[t] = (tokenWeight[t] ?? 0) + w;
    }
  }

  double score(Item i) {
    var sc = (catWeight['${i.kind.index}|${i.group}'] ?? 0) * 2 +
        (kindWeight[i.kind] ?? 0) -
        (negCat['${i.kind.index}|${i.group}'] ?? 0) * 2;
    for (final t in _titleTokens(i)) {
      sc += (tokenWeight[t] ?? 0) * 0.6 - (negTokens[t] ?? 0) * 0.8;
    }
    final rating = double.tryParse(i.rating) ?? 0;
    if (rating > 0) sc += rating * 0.15;
    if (i.logo.isNotEmpty) sc += 0.2;
    return sc;
  }

  final scored = <(Item, double)>[];
  for (final i in a.pool) {
    if (completed.contains(i.key) ||
        favs.contains(i.key) ||
        disliked.contains(i.key)) {
      continue;
    }
    if (seedWeight.containsKey(i.key)) continue; // já assistido/na lista
    final sc = score(i);
    if (sc > 0) scored.add((i, sc));
  }
  scored.sort((x, y) => y.$2.compareTo(x.$2));
  final forYou = [for (final e in scored.take(40)) e.$1];

  // "Porque você assistiu X": semente mais forte, parecidos com ela
  final seed = seeds.reduce(
    (x, y) => (seedWeight[x.key] ?? 0) >= (seedWeight[y.key] ?? 0) ? x : y,
  );
  final seedTokens = _titleTokens(seed);
  final becauseScored = <(Item, double)>[];
  for (final i in a.pool) {
    if (i.key == seed.key ||
        completed.contains(i.key) ||
        disliked.contains(i.key)) {
      continue;
    }
    var sc = 0.0;
    if (i.kind == seed.kind && i.group == seed.group) sc += 3;
    sc += _titleTokens(i).intersection(seedTokens).length * 2;
    if (sc > 0) becauseScored.add((i, sc));
  }
  becauseScored.sort((x, y) => y.$2.compareTo(x.$2));
  final seedName = seed.series.isNotEmpty ? seed.series : seed.name;
  return (
    forYou: forYou,
    becauseTitle: becauseScored.isEmpty ? '' : seedName,
    because: [for (final e in becauseScored.take(20)) e.$1],
  );
}

// ---------------- utilidades de UI ----------------
Widget onMenu(VoidCallback action, Widget child) => CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.contextMenu): action},
      child: child,
    );

// Formulário pensado para controle remoto (Fire TV):
// - o foco inicial fica no primeiro CAMPO (cartão), nunca preso num TextField;
// - setas ↑/↓ navegam entre campos e botões, com borda branca bem visível;
// - OK/Select no campo abre a edição (teclado do Fire TV);
// - na edição, OK/Enter no teclado ou "Salvar campo" confirma; Voltar cancela a edição;
// - Voltar na lista de campos fecha o formulário sem salvar.
Future<List<String>?> ask(
  BuildContext context,
  String title,
  List<String> labels, {
  List<String> initial = const [],
  List<bool> obscure = const [],
}) {
  return Navigator.push<List<String>>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => AskPage(
        title: title,
        labels: labels,
        initial: initial,
        obscure: obscure,
      ),
    ),
  );
}

class AskPage extends StatefulWidget {
  const AskPage({
    super.key,
    required this.title,
    required this.labels,
    this.initial = const [],
    this.obscure = const [],
  });
  final String title;
  final List<String> labels, initial;
  final List<bool> obscure;
  @override
  State<AskPage> createState() => _AskPageState();
}

class _AskPageState extends State<AskPage> {
  late final values = [
    for (var i = 0; i < widget.labels.length; i++)
      i < widget.initial.length ? widget.initial[i] : '',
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
      editController.selection = TextSelection.collapsed(
        offset: editController.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => editFocus.requestFocus(),
    );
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
                        Text(
                          widget.labels[editing],
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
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
                                color: fg,
                                width: 2,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: accent, width: 3),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Digite com o teclado da TV. OK/Enter confirma o campo. Voltar cancela.',
                          style: TextStyle(color: muted),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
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
                          ],
                        ),
                      ],
                    ),
                  )
                : ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(24),
                    children: [
                      const Text(
                        'Use as setas do controle para navegar e OK para editar cada campo.',
                        style: TextStyle(color: muted),
                      ),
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
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.labels[i],
                                    style: const TextStyle(
                                      color: muted,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _shown(i),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 19,
                                      color: values[i].isEmpty ? muted : fg,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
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
                        ],
                      ),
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
          child: const Text('Não'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Sim'),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Indicador de áudio a partir do nome/categoria da lista.
/// Sem informação na fonte: "Áudio não informado" discreto.
String audioLabelOf(Item it) {
  final t = ' ${it.name} ${it.group} ${it.series} '.toLowerCase();
  bool has(List<String> ws) => ws.any(
        (w) => RegExp('(^|[^a-zà-ÿ])$w([^a-zà-ÿ]|\$)').hasMatch(t),
      );
  final dual =
      t.contains('dual áudio') || t.contains('dual audio') || has(['dual']);
  final dub = has(['dublado', 'dublada', 'dub', 'nacional']);
  final leg = has(['legendado', 'legendada', 'leg', 'original']);
  if (dual || (dub && leg)) return 'Dual Áudio';
  if (dub) return 'Dublado';
  if (leg) return 'Legendado';
  return 'Áudio não informado';
}

class AudioBadge extends StatelessWidget {
  const AudioBadge({super.key, required this.item, this.compact = false});
  final Item item;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final label = audioLabelOf(item);
    final known = label != 'Áudio não informado';
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 9,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: known ? accent : Colors.black54,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: known ? accent : const Color(0x3310233B)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: compact ? 10 : 13,
          fontWeight: FontWeight.w800,
          color: known ? ink : muted,
        ),
      ),
    );
  }
}

class FocusBox extends StatefulWidget {
  const FocusBox({
    super.key,
    required this.child,
    required this.onTap,
    this.autofocus = false,
    this.onFocus,
    this.focusNode,
    this.ensureVisibleOnFocus = true,
  });
  final Widget child;
  final VoidCallback onTap;
  final bool autofocus;
  final VoidCallback? onFocus;
  final FocusNode? focusNode;
  final bool ensureVisibleOnFocus;
  @override
  State<FocusBox> createState() => _FocusBoxState();
}

class _FocusBoxState extends State<FocusBox> {
  bool on = false;
  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: on ? 1.03 : 1,
        duration: const Duration(milliseconds: 80),
        child: InkWell(
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          canRequestFocus: true,
          onTap: widget.onTap,
          onFocusChange: (v) {
            setState(() => on = v);
            if (v) {
              widget.onFocus?.call();
              if (!widget.ensureVisibleOnFocus) return;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  Scrollable.ensureVisible(
                    context,
                    alignment: 0.5,
                    duration: const Duration(milliseconds: 120),
                  );
                }
              });
            }
          },
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                width: 3,
                color: on ? accent : Colors.transparent,
              ),
              boxShadow: on
                  ? const [
                      BoxShadow(
                        color: Colors.black54,
                        blurRadius: 18,
                        offset: Offset(0, 8),
                      ),
                    ]
                  : null,
            ),
            child: widget.child,
          ),
        ),
      );
}

class Poster extends StatelessWidget {
  const Poster({
    super.key,
    required this.item,
    required this.onTap,
    this.autofocus = false,
    this.onFocus,
    this.width = 148, // pôster vertical ~2:3 (pedido do Fábio)
    this.horizontal = false, // só "Continuar assistindo" é horizontal
    this.focusNode,
    this.ensureVisibleOnFocus = true,
  });
  final Item item;
  final VoidCallback onTap;
  final bool autofocus;
  final VoidCallback? onFocus;
  final double width;
  final bool horizontal;
  final FocusNode? focusNode;
  final bool ensureVisibleOnFocus;
  @override
  Widget build(BuildContext context) {
    final displayName = item.kind == Kind.series && item.series.isNotEmpty
        ? item.series
        : item.name;
    final fav = AppState.favs.contains(item.key);
    final prog = AppState.progressOf(item);
    final cover = AppState.preferredCover(item);
    final metaBadge = MetadataCache.forItem(item)?.badge ?? '';
    return LayoutBuilder(
      builder: (context, constraints) {
        final baseW = horizontal ? 228.0 : width;
        final w = constraints.maxWidth.isFinite
            ? min(baseW, constraints.maxWidth - 12)
            : baseW;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: FocusBox(
            autofocus: autofocus,
            onTap: onTap,
            onFocus: onFocus,
            focusNode: focusNode,
            ensureVisibleOnFocus: ensureVisibleOnFocus,
            child: SizedBox(
              width: w,
              child: AspectRatio(
                // proporção travada: retrato 2:3; horizontal 16:9 só
                // em Continuar assistindo — sem layout shift
                aspectRatio: horizontal ? 16 / 9 : 2 / 3,
                child: Container(
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      cover.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Text(
                                  displayName,
                                  maxLines: 4,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          : Image.network(
                              cover,
                              fit: BoxFit.cover,
                              cacheWidth: (w * 1.2).round(),
                              cacheHeight:
                                  (horizontal ? w * 0.85 : w * 2.25).round(),
                              filterQuality: FilterQuality.low,
                              // placeholder com o nome enquanto a capa carrega
                              frameBuilder: (_, child, frame, __) =>
                                  frame == null
                                      ? ColoredBox(
                                          color: panel,
                                          child: Center(
                                            child: Padding(
                                              padding: const EdgeInsets.all(8),
                                              child: Text(
                                                displayName,
                                                maxLines: 4,
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                  color: muted,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ),
                                        )
                                      : child,
                              errorBuilder: (_, __, ___) => Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Text(
                                    displayName,
                                    maxLines: 4,
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            ),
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
                              colors: [Colors.transparent, Colors.black87],
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                displayName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                [
                                  if (item.kind == Kind.series &&
                                      item.episode > 0)
                                    'T${item.season} • E${item.episode}'
                                  else if (item.group.isNotEmpty)
                                    item.group,
                                  audioLabelOf(item),
                                ].join('  •  '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (metaBadge.isNotEmpty)
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black87,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              metaBadge,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      if (fav)
                        const Positioned(
                          top: 4,
                          right: 4,
                          child: Icon(Icons.star, color: accent, size: 18),
                        ),
                      if (prog > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: AppState.progressFraction(item),
                            minHeight: 4,
                            backgroundColor: const Color(0x3310233B),
                            valueColor: const AlwaysStoppedAnimation(accent),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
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
  const PlayerPage({
    super.key,
    required this.item,
    this.queue = const [],
    this.episodes = const [],
    this.liveList = const [],
  });
  final Item item;
  final List<Item> queue; // próximos episódios
  final List<Item> episodes; // lista completa ordenada da série, se houver
  final List<Item> liveList; // canais para zap
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerAction {
  const _PlayerAction(this.icon, this.label, this.run);
  final IconData icon;
  final String label;
  final VoidCallback run;
}

class _PlayerPageState extends State<PlayerPage> {
  late Item item = widget.item;
  static const seekStep = 5; // adiantar/voltar: 5s (pedido do Fábio)

  // Lista completa de episódios (para anterior/próximo) e fila de próximos.
  // Antes o player dependia só da fila passada por quem abriu: se viesse
  // vazia, pular episódio não fazia nada e não havia episódio anterior.
  late final List<Item> episodesAll = _buildEpisodes();
  late final List<Item> queue = _buildQueue();

  bool _goingNext = false;
  String _osdMsg = '';
  Timer? _msgTimer;
  // media_kit/libmpv (mesma família robusta do ExoPlayer/Media3, sem
  // trocar o player que já funciona): buffer menor p/ Fire Stick 32 bits.
  late final player = Player(
    configuration: const PlayerConfiguration(
      bufferSize: 8 * 1024 * 1024,
      title: 'Fsociedade',
    ),
  );
  late final controller = VideoController(player);
  final subs = <StreamSubscription>[];
  bool controls = true, error = false, showChannels = false;
  bool _opening = true, _buffering = false;
  double _bufferingPct = 0;
  int _errorSel = 0; // 0 tentar de novo, 1 voltar
  bool _autoQuality = true;
  int _bufferStalls = 0;
  DateTime _lastStall = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _qualityChangedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _qualityCapped = false; // teto 1080p aplicado uma vez
  DateTime? _stableSince; // reprodução estável zera tentativas
  int _errorToken = 0; // reabertura de erro sem duplicar

  // Navegação determinística, sem depender do foco do Flutter (que se
  // perdia ao esconder os controles e fazia as teclas "não funcionarem"
  // no Fire Stick). _sel = botão selecionado; -1 = nenhum (OK pausa,
  // setas adiantam/voltam). Seta para baixo abre a seleção nos botões.
  int _sel = -1;
  bool _scrubMode = false;
  double? _scrubPreview; // segundos, enquanto busca na barra
  int _countdownSel = 1; // 0 = assistir agora, 1 = cancelar

  // Menu de faixas dentro do player (sem diálogo, sem foco): setas
  // cima/baixo escolhem, OK confirma, Voltar fecha.
  String? _menuTitle;
  List<String> _menuLabels = const [];
  int _menuSel = 0;
  Future<void> Function(int)? _menuApply;
  VoidCallback? _menuAlt; // ←/→ alterna Áudio <-> Legenda no mesmo menu

  // Seek otimista: apertos repetidos somam a partir do alvo anterior,
  // não da posição velha (antes, apertar 3x só adiantava 5s no total).
  int _resumeTargetMs = 0;
  int _resumeSeeks = 0;
  Duration? _seekTarget;
  DateTime _seekAt = DateTime.fromMillisecondsSinceEpoch(0);

  double? scrubValue; // arrastar a barra com o dedo/mouse
  Offset? doubleTapPos;
  int retries = 0, nextCountdown = -1, _openToken = 0;
  // modo de tela salvo p/ próximos filmes/episódios
  int aspectIdx = (prefs.getInt('player_fit_mode') ?? 0).clamp(0, 3);
  DateTime? _backArmedAt;
  Timer? _backArmTimer;
  DateTime _lastBackAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPosCheck = DateTime.fromMillisecondsSinceEpoch(0);
  bool nextCancelled = false;
  Timer? hideTimer, saveTimer, countdownTimer;
  // Original=ajustar (contain), Preencher=cortar bordas (cover),
  // Esticar (fill), Zoom=cover ampliado (escala a superfície).
  static const fits = [
    BoxFit.contain,
    BoxFit.cover,
    BoxFit.fill,
    BoxFit.cover,
  ];
  static const fitNames = ['Ajustar', 'Preencher', 'Esticar', 'Zoom'];

  bool get isLive => item.kind == Kind.live;

  List<Item> _sortedEps(List<Item> src) {
    final seen = <String>{};
    final indexed = <(int, Item)>[
      for (var i = 0; i < src.length; i++)
        if (seen.add(src[i].key)) (i, src[i]),
    ]..sort((a, b) {
        if (a.$2.season != b.$2.season) {
          return a.$2.season.compareTo(b.$2.season);
        }
        if (a.$2.episode != b.$2.episode) {
          return a.$2.episode.compareTo(b.$2.episode);
        }
        return a.$1.compareTo(b.$1);
      });
    return [for (final e in indexed) e.$2];
  }

  List<Item> _buildEpisodes() {
    if (item.kind != Kind.series) return const [];
    if (widget.episodes.isNotEmpty) return _sortedEps(widget.episodes);
    final key = seriesKey(item.series.isNotEmpty ? item.series : item.name);
    final eps = AppState.catalog?.episodesBySeries[key] ?? const <Item>[];
    if (eps.isNotEmpty) return _sortedEps(eps);
    return _sortedEps([item, ...widget.queue]);
  }

  int get _epIndex {
    var idx = episodesAll.indexWhere((e) => e.key == item.key);
    if (idx < 0 && item.episode > 0) {
      idx = episodesAll.indexWhere(
        (e) => e.season == item.season && e.episode == item.episode,
      );
    }
    return idx;
  }

  Item? get _prevEp {
    final i = _epIndex;
    return (i > 0) ? episodesAll[i - 1] : null;
  }

  List<Item> _buildQueue() {
    final i = _epIndex;
    if (i >= 0 && episodesAll.length > i + 1) {
      return episodesAll.skip(i + 1).toList();
    }
    return _sortedEps(
      widget.queue.where((e) => e.key != item.key).toList(),
    );
  }

  @override
  void initState() {
    super.initState();
    playerFullscreen.value = true; // sem margem segura: 100% da tela
    // tela cheia paisagem, escondendo barras do sistema
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _configureMpv();
    // ÚNICO ouvinte de teclas. Antes havia dois (HardwareKeyboard +
    // Focus.onKeyEvent chamando o mesmo método), o que duplicava ou
    // engolia teclas conforme o foco.
    HardwareKeyboard.instance.addHandler(_hardwareKeys);
    WakelockPlus.enable();
    AppState.pushHistory(item);
    subs.add(player.stream.error.listen((_) => _onError()));
    subs.add(player.stream.duration.listen((dur) {
      // alguns streams ignoram o start: busca o ponto salvo assim que
      // a duração aparece, até a posição chegar lá
      if (_resumePending && dur.inMilliseconds > _resumeTargetMs) {
        _resumeSeeks++;
        player.seek(Duration(milliseconds: _resumeTargetMs));
      }
    }));
    subs.add(player.stream.buffering.listen(_onBuffering));
    subs.add(
      player.stream.bufferingPercentage.listen((pct) {
        // Lite: só redesenha quando o número inteiro muda
        if (mounted && pct.round() != _bufferingPct.round()) {
          setState(() => _bufferingPct = pct);
        }
      }),
    );
    subs.add(
      player.stream.playing.listen((playing) {
        playerPlaying.value = playing;
        if (playing) {
          _stableSince ??= DateTime.now();
          if (mounted && _opening) setState(() => _opening = false);
        } else {
          _stableSince = null;
          _saveProgress();
        }
      }),
    );
    subs.add(
      player.stream.completed.listen((done) {
        if (done && isLive) _onError();
        if (done && !isLive) _startNextCountdown(immediate: true);
      }),
    );
    subs.add(
      player.stream.position.listen((pos) {
        final now = DateTime.now();
        if (now.difference(_lastPosCheck) < const Duration(seconds: 5)) return;
        _lastPosCheck = now;
        final dur = player.state.duration;
        if (!isLive &&
            dur > Duration.zero &&
            pos > dur - const Duration(seconds: 20) &&
            queue.isNotEmpty &&
            nextCountdown < 0 &&
            !nextCancelled) {
          _startNextCountdown();
        }
      }),
    );
    saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (player.state.playing) _saveProgress();
    });
    _prefetchNext();
    _open(item, resume: true);
    _showControls();
  }

  Future<void> _configureMpv() async {
    try {
      final native = player.platform;
      if (native is NativePlayer) {
        // cache/readahead p/ começar rápido e não travar em rede instável;
        // HLS adaptativo pelo próprio mpv quando há variantes.
        await native.setProperty('cache', 'yes');
        await native.setProperty('cache-secs', '20');
        await native.setProperty('demuxer-readahead-secs', '10');
        // NUNCA forçar qualidade máxima no Fire TV Lite: teto
        // conservador; se travar, desce e não volta a subir no vídeo.
        await native.setProperty('hls-bitrate', '4000000');
        await native.setProperty('vd-lavc-threads', '2');
      }
    } catch (_) {}
  }

  List<VideoTrack> _videoTracks() {
    final tracks = player.state.tracks.video
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList()
      ..sort((a, b) {
        final ah = a.h ?? 0, bh = b.h ?? 0;
        if (ah != bh) return ah.compareTo(bh);
        return (a.bitrate ?? 0).compareTo(b.bitrate ?? 0);
      });
    return tracks;
  }

  // Qualidade adaptativa: se travar repetido, desce um degrau; estável
  // por um tempo, sobe de volta. Manual no menu desliga o automático.
  void _capQualityOnce() {
    if (_qualityCapped) return;
    final tracks = _videoTracks();
    if (tracks.isEmpty) return;
    _qualityCapped = true;
    final over = tracks.where((t) => (t.h ?? 0) > 1080).toList();
    if (over.isEmpty) return;
    final ok = tracks.where((t) => (t.h ?? 0) <= 1080).toList();
    if (ok.isNotEmpty) player.setVideoTrack(ok.last);
  }

  void _onBuffering(bool buffering) {
    if (!mounted) return;
    if (_buffering != buffering) setState(() => _buffering = buffering);
    if (!buffering) {
      _capQualityOnce();
      // estável por 20s: zera tentativas de reconexão
      if (_stableSince != null &&
          DateTime.now().difference(_stableSince!) >
              const Duration(seconds: 20)) {
        retries = 0;
      }
      return;
    }
    if (!_autoQuality || _opening) return;
    final now = DateTime.now();
    if (now.difference(_qualityChangedAt) < const Duration(seconds: 20)) {
      return;
    }
    _bufferStalls = now.difference(_lastStall) < const Duration(seconds: 45)
        ? _bufferStalls + 1
        : 1;
    _lastStall = now;
    if (_bufferStalls < 1) return; // desce cedo, sem oscilar de volta
    final tracks = _videoTracks();
    if (tracks.length <= 1) return;
    final currentId = player.state.track.video.id;
    var idx = tracks.indexWhere((t) => t.id == currentId);
    if (idx < 0) idx = tracks.length - 1;
    if (idx <= 0) return;
    _bufferStalls = 0;
    _qualityChangedAt = now;
    player.setVideoTrack(tracks[idx - 1]);
  }

  void _prefetchNext() {
    // prepara capa/metadados do próximo episódio sem abrir o stream
    // (não consome conexão do provedor)
    if (queue.isEmpty) return;
    final next = queue.first;
    // Lite: nada de pré-carga pesada disputando com o vídeo
    unawaited(fetchMeta(next));
  }

  DateTime _resumeStartedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool get _resumePending =>
      _resumeTargetMs > 10000 &&
      _resumeSeeks < 6 &&
      DateTime.now().difference(_resumeStartedAt) <
          const Duration(seconds: 12) &&
      player.state.position.inMilliseconds < _resumeTargetMs - 8000;

  void _saveProgress() {
    if (isLive || _resumePending) return;
    AppState.saveProgressMs(
      item,
      player.state.position.inMilliseconds,
      player.state.duration.inMilliseconds,
    );
  }

  Future<void> _open(Item it, {bool resume = false}) async {
    final token = ++_openToken;
    setState(() {
      error = false;
      _opening = true;
      _errorSel = 0;
      nextCountdown = -1;
    });
    // retoma no ponto exato: start na abertura + seek de confirmação
    // (stream que ignora o start não volta mais para o começo)
    final startMs =
        (resume && it.kind != Kind.live) ? AppState.progressMsOf(it) : 0;
    _resumeTargetMs = startMs;
    _resumeSeeks = 0;
    _resumeStartedAt = DateTime.now();
    _qualityCapped = false;
    await player.open(
      Media(
        it.url,
        start: startMs > 3000 ? Duration(milliseconds: startMs) : null,
      ),
    );
    if (!mounted || token != _openToken) return;
    if (startMs > 3000) {
      _say('Continuando de ${fmtDur(Duration(milliseconds: startMs))}');
      for (final wait in [600, 1600, 3200]) {
        Future.delayed(Duration(milliseconds: wait), () {
          if (!mounted || token != _openToken) return;
          if (_resumePending && _resumeSeeks < 6) {
            _resumeSeeks++;
            player.seek(Duration(milliseconds: _resumeTargetMs));
          }
        });
      }
    }
  }

  void _onError() {
    if (!mounted) return;
    final token = ++_errorToken;
    if (retries < 3) {
      retries++;
      setState(() => error = true);
      Future.delayed(Duration(seconds: 2 * retries), () {
        // só a última tentativa agendada reabre (sem duplicar)
        if (mounted && token == _errorToken) _open(item, resume: true);
      });
    } else {
      setState(() => error = true);
    }
  }

  void _startNextCountdown({bool immediate = false}) {
    if (queue.isEmpty || nextCountdown >= 0 || !mounted) return;
    setState(() {
      nextCountdown = immediate ? 5 : 10;
      _countdownSel = 1;
    });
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

  void _cancelCountdown() {
    countdownTimer?.cancel();
    setState(() {
      nextCountdown = -1;
      nextCancelled = true;
    });
    _feedback('Próximo episódio cancelado.');
  }

  void _goEpisode(Item next, String verb) {
    if (_goingNext || !mounted) return;
    _goingNext = true;
    countdownTimer?.cancel();
    _say(
      next.season != item.season && next.season > 0
          ? '$verb temporada: ${next.name}'
          : '$verb episódio: ${next.name}',
    );
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'player'),
        builder: (_) => PlayerPage(
          item: next,
          episodes: episodesAll,
          queue: const [],
        ),
      ),
    );
  }

  void _playNext() {
    if (queue.isEmpty) {
      _feedback(
        item.kind == Kind.series
            ? 'Não há próximo episódio.'
            : 'Sem próximo episódio neste vídeo.',
      );
      return;
    }
    _goEpisode(queue.first, 'Próximo');
  }

  void _playPrev() {
    final prev = _prevEp;
    if (prev == null) {
      _feedback(
        item.kind == Kind.series
            ? 'Não há episódio anterior.'
            : 'Sem episódio anterior neste vídeo.',
      );
      return;
    }
    _goEpisode(prev, 'Anterior');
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

  void _showControls() {
    if (!mounted) return;
    _backArmedAt = null;
    _backArmTimer?.cancel();
    if (!controls) setState(() => controls = true);
    hideTimer?.cancel();
    hideTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted || showChannels || scrubValue != null || _scrubMode) return;
      if (_menuTitle != null || nextCountdown >= 0 || error) return;
      if (!player.state.playing) return; // não esconde pausado
      _hideControls();
    });
  }

  void _hideControls() {
    if (!mounted) return;
    hideTimer?.cancel();
    setState(() {
      controls = false;
      _sel = -1;
      _scrubMode = false;
      _scrubPreview = null;
    });
  }

  void _togglePlay() {
    if (error) {
      retries = 0;
      _open(item, resume: true);
      _showControls();
      return;
    }
    final wasPlaying = player.state.playing;
    player.playOrPause();
    _say(wasPlaying ? 'Pausado' : 'Reproduzindo');
    _showControls();
  }

  void _seekTo(Duration target, String label) {
    final dur = player.state.duration;
    var t = target;
    if (t < Duration.zero) t = Duration.zero;
    if (dur > Duration.zero && t > dur - const Duration(seconds: 1)) {
      t = dur - const Duration(seconds: 1);
    }
    _seekTarget = t;
    _seekAt = DateTime.now();
    player.seek(t);
    _say('$label • ${fmtDur(t)}');
    _showControls();
  }

  void _seekBy(int seconds) {
    if (isLive) {
      _feedback('Não dá para adiantar ao vivo.');
      return;
    }
    if (player.state.duration <= Duration.zero &&
        player.state.position <= Duration.zero) {
      _feedback('Aguarde o vídeo carregar.');
      return;
    }
    final recent = _seekTarget != null &&
        DateTime.now().difference(_seekAt) < const Duration(seconds: 2);
    final base = recent ? _seekTarget! : player.state.position;
    _seekTo(
      base + Duration(seconds: seconds),
      seconds > 0 ? '+${seconds}s' : '${seconds}s',
    );
  }

  void _say(String msg,
      {Duration duration = const Duration(milliseconds: 1400)}) {
    if (!mounted) return;
    setState(() => _osdMsg = msg);
    _msgTimer?.cancel();
    _msgTimer = Timer(duration, () {
      if (mounted) setState(() => _osdMsg = '');
    });
  }

  // Botão Ajustar: alterna na hora, sem reiniciar o vídeo, mostra o
  // nome do modo por 2s e salva p/ próximos filmes/episódios.
  void _cycleFit() {
    setState(() => aspectIdx = (aspectIdx + 1) % fits.length);
    prefs.setInt('player_fit_mode', aspectIdx);
    _say(fitNames[aspectIdx], duration: const Duration(seconds: 2));
    _showControls();
  }

  // Voltar com dois cliques: controles visíveis -> só esconde;
  // escondidos -> avisa e só sai no segundo Voltar em até 2s.
  // Menu/contagem/canais abertos fecham primeiro.
  void _handleBack() {
    final now = DateTime.now();
    // o mesmo aperto pode chegar pelo teclado e pelo PopScope
    if (now.difference(_lastBackAt) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastBackAt = now;
    if (_menuTitle != null) {
      setState(() {
        _menuTitle = null;
        _menuApply = null;
        _menuAlt = null;
      });
      _showControls();
      return;
    }
    if (showChannels) {
      setState(() => showChannels = false);
      _showControls();
      return;
    }
    if (nextCountdown >= 0 && queue.isNotEmpty) {
      _cancelCountdown();
      return;
    }
    if (_scrubMode) {
      setState(() {
        _scrubMode = false;
        _scrubPreview = null;
      });
      _showControls();
      return;
    }
    if (controls) {
      _backArmedAt = null;
      _backArmTimer?.cancel();
      _hideControls();
      return;
    }
    if (_backArmedAt != null &&
        now.difference(_backArmedAt!) <= const Duration(seconds: 2)) {
      _backArmTimer?.cancel();
      Navigator.of(context).pop();
      return;
    }
    _backArmedAt = now;
    _say('Aperte Voltar novamente para sair',
        duration: const Duration(seconds: 2));
    _backArmTimer?.cancel();
    _backArmTimer = Timer(const Duration(seconds: 2), () {
      _backArmedAt = null;
    });
  }

  void _feedback(String msg) {
    if (!mounted) return;
    _say(msg);
    _showControls();
  }

  // Menu de faixas: só faixas reais (antes "auto"/"no" apareciam como
  // opção e escolher não fazia nada). Sem faixa real = aviso claro.
  void _openMenu(
    String title,
    List<String> labels,
    Future<void> Function(int) apply,
    String emptyMsg, {
    VoidCallback? alt,
  }) {
    if (labels.isEmpty) {
      _feedback(emptyMsg);
      return;
    }
    setState(() {
      _menuTitle = title;
      _menuLabels = labels;
      _menuSel = 0;
      _menuApply = apply;
      _menuAlt = alt;
      controls = true;
    });
    hideTimer?.cancel();
  }

  Future<void> _applyMenu() async {
    final apply = _menuApply;
    final sel = _menuSel;
    final title = _menuTitle ?? '';
    final label = _menuLabels.isEmpty ? '' : _menuLabels[sel];
    setState(() {
      _menuTitle = null;
      _menuApply = null;
      _menuAlt = null;
    });
    if (apply != null) await apply(sel);
    _feedback('$title: $label');
  }

  String _trackLabel(String? title, String? language, String id) {
    final t = (title ?? '').trim();
    final l = (language ?? '').trim();
    if (t.isNotEmpty && l.isNotEmpty) return '$t ($l)';
    if (t.isNotEmpty) return t;
    if (l.isNotEmpty) return l;
    return 'Faixa $id';
  }

  // Áudio e Legenda numa opção só: ←/→ alterna entre os dois
  void _audioSubtitleMenu({bool subtitle = false}) {
    if (!subtitle) {
      final tracks = player.state.tracks.audio
          .where((t) => t.id != 'auto' && t.id != 'no')
          .toList();
      _openMenu(
        'Áudio  (→ Legenda)',
        tracks.isEmpty
            ? ['Áudio padrão']
            : [for (final t in tracks) _trackLabel(t.title, t.language, t.id)],
        (i) async {
          if (tracks.isNotEmpty) await player.setAudioTrack(tracks[i]);
        },
        'Sem opção de áudio neste vídeo.',
        alt: () => _audioSubtitleMenu(subtitle: true),
      );
    } else {
      final tracks = player.state.tracks.subtitle
          .where((t) => t.id != 'auto' && t.id != 'no')
          .toList();
      _openMenu(
        'Legenda  (← Áudio)',
        [
          'Desligadas',
          for (final t in tracks) _trackLabel(t.title, t.language, t.id),
        ],
        (i) => player
            .setSubtitleTrack(i == 0 ? SubtitleTrack.no() : tracks[i - 1]),
        'Sem legenda neste vídeo.',
        alt: () => _audioSubtitleMenu(subtitle: false),
      );
    }
  }

  List<_PlayerAction> _actions() {
    final playing = player.state.playing;
    return [
      _PlayerAction(
        playing ? Icons.pause : Icons.play_arrow,
        playing ? 'Pausar' : 'Reproduzir',
        _togglePlay,
      ),
      if (!isLive) ...[
        _PlayerAction(Icons.replay_5, 'Voltar 5s', () => _seekBy(-seekStep)),
        _PlayerAction(Icons.forward_5, 'Avançar 5s', () => _seekBy(seekStep)),
      ],
      if (item.kind == Kind.series) ...[
        _PlayerAction(Icons.skip_previous, 'Anterior', _playPrev),
        _PlayerAction(Icons.skip_next, 'Próximo', _playNext),
      ],
      if (isLive) ...[
        _PlayerAction(Icons.keyboard_arrow_up, 'Canal +', () => _zap(1)),
        _PlayerAction(Icons.keyboard_arrow_down, 'Canal −', () => _zap(-1)),
        _PlayerAction(Icons.list, 'Canais', () {
          setState(() => showChannels = !showChannels);
          _showControls();
        }),
      ],
      _PlayerAction(Icons.subtitles, 'Áudio/Legenda', _audioSubtitleMenu),
      _PlayerAction(
          Icons.aspect_ratio, 'Ajustar: ${fitNames[aspectIdx]}', _cycleFit),
    ];
  }

  @override
  void dispose() {
    playerFullscreen.value = false;
    playerPlaying.value = false;
    HardwareKeyboard.instance.removeHandler(_hardwareKeys);
    _msgTimer?.cancel();
    _backArmTimer?.cancel();
    hideTimer?.cancel();
    saveTimer?.cancel();
    countdownTimer?.cancel();
    for (final s in subs) {
      s.cancel();
    }
    _saveProgress();
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    player.stop();
    player.dispose();
    super.dispose();
  }

  bool _hardwareKeys(KeyEvent event) {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    if (event is KeyUpEvent) return false;
    final k = event.logicalKey;
    final repeat = event is KeyRepeatEvent;
    // volume/mudo são do aparelho
    if (k == LogicalKeyboardKey.audioVolumeUp ||
        k == LogicalKeyboardKey.audioVolumeDown ||
        k == LogicalKeyboardKey.audioVolumeMute) {
      return false;
    }
    final isSelect = k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.space ||
        k == LogicalKeyboardKey.gameButtonA;
    final isBack = k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.browserBack ||
        k == LogicalKeyboardKey.goBack;

    // menu de faixas aberto: teclas são dele
    if (_menuTitle != null) {
      if (isBack) {
        setState(() {
          _menuTitle = null;
          _menuApply = null;
          _menuAlt = null;
        });
        _showControls();
      } else if ((k == LogicalKeyboardKey.arrowLeft ||
              k == LogicalKeyboardKey.arrowRight) &&
          _menuAlt != null) {
        if (!repeat) _menuAlt!.call();
      } else if (k == LogicalKeyboardKey.arrowDown ||
          k == LogicalKeyboardKey.arrowRight) {
        setState(
          () => _menuSel = min(_menuLabels.length - 1, _menuSel + 1),
        );
      } else if (k == LogicalKeyboardKey.arrowUp ||
          k == LogicalKeyboardKey.arrowLeft) {
        setState(() => _menuSel = max(0, _menuSel - 1));
      } else if (isSelect && !repeat) {
        _applyMenu();
      }
      return true;
    }

    // erro final: ←/→ escolhe Tentar de novo/Voltar, OK confirma
    if (error && retries >= 3) {
      if (k == LogicalKeyboardKey.arrowLeft ||
          k == LogicalKeyboardKey.arrowRight) {
        setState(() => _errorSel = _errorSel == 0 ? 1 : 0);
      } else if (isSelect && !repeat) {
        if (_errorSel == 0) {
          retries = 0;
          _open(item, resume: true);
          _showControls();
        } else {
          Navigator.of(context).pop();
        }
      } else if (isBack && !repeat) {
        Navigator.of(context).pop();
      }
      return true;
    }

    // contagem do próximo episódio
    if (nextCountdown >= 0 && queue.isNotEmpty) {
      if (isBack && !repeat) {
        _cancelCountdown();
      } else if (k == LogicalKeyboardKey.arrowLeft ||
          k == LogicalKeyboardKey.arrowRight) {
        setState(() => _countdownSel = _countdownSel == 0 ? 1 : 0);
      } else if (isSelect && !repeat) {
        if (_countdownSel == 0) {
          _playNext();
        } else {
          _cancelCountdown();
        }
      } else if (!controls) {
        _showControls();
      }
      return true;
    }

    // Voltar com dois cliques (ver _handleBack).
    if (isBack) {
      if (!repeat) _handleBack();
      return true;
    }

    if (k == LogicalKeyboardKey.mediaPlayPause) {
      if (!repeat) _togglePlay();
      return true;
    }
    if (k == LogicalKeyboardKey.mediaPlay) {
      player.play();
      _say('Reproduzindo');
      _showControls();
      return true;
    }
    if (k == LogicalKeyboardKey.mediaPause) {
      player.pause();
      _say('Pausado');
      _showControls();
      return true;
    }
    if (k == LogicalKeyboardKey.mediaFastForward ||
        k == LogicalKeyboardKey.mediaSkipForward) {
      _seekBy(seekStep);
      return true;
    }
    if (k == LogicalKeyboardKey.mediaRewind ||
        k == LogicalKeyboardKey.mediaSkipBackward) {
      _seekBy(-seekStep);
      return true;
    }
    if (k == LogicalKeyboardKey.channelUp) {
      if (!repeat) {
        if (isLive) {
          _zap(1);
        } else {
          _playNext();
        }
      }
      return true;
    }
    if (k == LogicalKeyboardKey.channelDown) {
      if (!repeat) {
        if (isLive) {
          _zap(-1);
        } else {
          _playPrev(); // antes canal− também pulava para frente
        }
      }
      return true;
    }

    if (isSelect) {
      if (repeat) return true; // segurar OK não pausa/despausa em loop
      if (_scrubMode && _scrubPreview != null) {
        final target = Duration(seconds: _scrubPreview!.round());
        setState(() {
          _scrubMode = false;
          _scrubPreview = null;
        });
        _seekTo(target, 'Ir para');
      } else if (controls && _sel >= 0) {
        final acts = _actions();
        if (_sel < acts.length) acts[_sel].run();
        _showControls();
      } else {
        _togglePlay();
      }
      return true;
    }

    if (k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight) {
      final dir = k == LogicalKeyboardKey.arrowRight ? 1 : -1;
      if (_scrubMode) {
        final dur = player.state.duration.inSeconds.toDouble();
        final cur = _scrubPreview ?? player.state.position.inSeconds.toDouble();
        setState(() {
          _scrubPreview = (cur + dir * seekStep).clamp(0, max(1, dur));
        });
        _say('Ir para ${fmtDur(Duration(seconds: _scrubPreview!.round()))}');
        _showControls();
      } else if (controls && _sel >= 0) {
        final n = _actions().length;
        setState(() => _sel = (_sel + dir).clamp(0, n - 1));
        _showControls();
      } else {
        // sem botão selecionado: setas adiantam/voltam 5s, sempre
        _seekBy(dir * seekStep);
      }
      return true;
    }

    if (k == LogicalKeyboardKey.arrowDown) {
      if (_scrubMode) {
        setState(() {
          _scrubMode = false;
          _scrubPreview = null;
          _sel = 0;
        });
      } else if (!controls || _sel < 0) {
        setState(() => _sel = 0); // abre a seleção nos botões
      }
      _showControls();
      return true;
    }

    if (k == LogicalKeyboardKey.arrowUp) {
      if (!isLive && !_scrubMode) {
        // sobe para a barra de progresso: ←/→ escolhe, OK confirma
        setState(() {
          _scrubMode = true;
          _scrubPreview = player.state.position.inSeconds.toDouble();
        });
        _say('Barra de progresso: use ← → e OK');
      }
      _showControls();
      return true;
    }

    // qualquer outra tecla mostra os controles, sem se perder
    if (!controls) _showControls();
    return true;
  }

  Widget _actionButton(int i, _PlayerAction a) {
    final selected = controls && _sel == i;
    return ExcludeFocus(
      child: Tooltip(
        message: a.label,
        child: InkWell(
          onTap: () {
            setState(() => _sel = i);
            a.run();
            _showControls();
          },
          borderRadius: BorderRadius.circular(999),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: selected ? accent : glass,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? Colors.white : Colors.transparent,
                width: 2,
              ),
            ),
            child: Icon(a.icon, size: 26, color: selected ? ink : Colors.white),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final epgNow = isLive ? AppState.epgNow(item) : null;
    final epgNext = isLive ? AppState.epgNext(item) : null;
    final acts = _actions();
    if (_sel >= acts.length) _sel = acts.length - 1;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _togglePlay,
          onDoubleTapDown: (d) => doubleTapPos = d.globalPosition,
          onDoubleTap: () {
            final w = MediaQuery.of(context).size.width;
            _seekBy((doubleTapPos?.dx ?? 0) > w / 2 ? seekStep : -seekStep);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              // mídia em 100% da área, sem margem/padding/proporção
              // conflitante no pai; overflow escondido e escala
              // centralizada no Zoom — sem vazamento de borda
              Positioned.fill(
                child: ClipRect(
                  child: Transform.scale(
                    scale: aspectIdx == 3 ? 1.35 : 1,
                    alignment: Alignment.center,
                    child: Video(
                      controller: controller,
                      controls: NoVideoControls,
                      width: MediaQuery.of(context).size.width,
                      height: MediaQuery.of(context).size.height,
                      fit: fits[aspectIdx],
                      alignment: Alignment.center,
                      fill: Colors.black,
                    ),
                  ),
                ),
              ),
              if ((_opening || _buffering) && !error)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 26,
                      vertical: 20,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(color: accent),
                        const SizedBox(height: 12),
                        Text(
                          _opening
                              ? 'Carregando…'
                              : 'Carregando… ${_bufferingPct.round()}%',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (error)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    color: Colors.black87,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.signal_wifi_off,
                          size: 48,
                          color: accent,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          retries < 3
                              ? 'Sinal caiu. Reconectando... (tentativa $retries de 3)'
                              : 'Não foi possível tocar este canal/vídeo. Verifique a lista e a internet.',
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ExcludeFocus(
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor:
                                      _errorSel == 0 ? accent : Colors.white24,
                                  foregroundColor:
                                      _errorSel == 0 ? ink : Colors.white,
                                  side: _errorSel == 0
                                      ? const BorderSide(
                                          color: Colors.white,
                                          width: 2,
                                        )
                                      : BorderSide.none,
                                ),
                                onPressed: () {
                                  retries = 0;
                                  _open(item, resume: true);
                                },
                                child: const Text('Tentar de novo'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            ExcludeFocus(
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor:
                                      _errorSel == 1 ? accent : Colors.white24,
                                  foregroundColor:
                                      _errorSel == 1 ? ink : Colors.white,
                                  side: _errorSel == 1
                                      ? const BorderSide(
                                          color: Colors.white,
                                          width: 2,
                                        )
                                      : BorderSide.none,
                                ),
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('Voltar'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          '← → escolher • OK confirmar',
                          style: TextStyle(color: muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              if (nextCountdown >= 0 && queue.isNotEmpty)
                Positioned(
                  right: 24,
                  bottom: 90,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          queue.first.season != item.season &&
                                  queue.first.season > 0
                              ? 'Próxima temporada em $nextCountdown s'
                              : 'Próximo episódio em $nextCountdown s',
                        ),
                        Text(
                          queue.first.name,
                          maxLines: 1,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ExcludeFocus(
                              child: FilledButton(
                                onPressed: _playNext,
                                style: FilledButton.styleFrom(
                                  backgroundColor: _countdownSel == 0
                                      ? accent
                                      : Colors.white24,
                                  foregroundColor:
                                      _countdownSel == 0 ? ink : Colors.white,
                                ),
                                child: const Text('Assistir agora'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ExcludeFocus(
                              child: FilledButton(
                                onPressed: _cancelCountdown,
                                style: FilledButton.styleFrom(
                                  backgroundColor: _countdownSel == 1
                                      ? accent
                                      : Colors.white24,
                                  foregroundColor:
                                      _countdownSel == 1 ? ink : Colors.white,
                                ),
                                child: const Text('Cancelar'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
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
                          selected: ch.key == item.key,
                          title: Text(
                            ch.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: now == null
                              ? null
                              : Text(
                                  now.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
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
              if (_osdMsg.isNotEmpty)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 26,
                      vertical: 16,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      _osdMsg,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              if (_menuTitle != null)
                Center(
                  child: Container(
                    width: 420,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _menuTitle!,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 12),
                        for (var i = 0; i < _menuLabels.length; i++)
                          GestureDetector(
                            onTap: () {
                              setState(() => _menuSel = i);
                              _applyMenu();
                            },
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              margin: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(
                                color: i == _menuSel
                                    ? accent
                                    : Colors.white.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                _menuLabels[i],
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: i == _menuSel ? ink : Colors.white,
                                ),
                              ),
                            ),
                          ),
                        const Text(
                          '↑ ↓ escolher • ← → Áudio/Legenda • OK confirmar • Voltar fechar',
                          style: TextStyle(color: muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              if (controls)
                Positioned.fill(
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.transparent,
                          Color(0xD9000000),
                        ],
                        stops: [0.0, 0.55, 1.0],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Spacer(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(36, 0, 36, 24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // título embaixo, à esquerda (referência)
                              Text(
                                item.series.isNotEmpty &&
                                        item.kind == Kind.series
                                    ? item.series
                                    : item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w900,
                                  shadows: [
                                    Shadow(color: Colors.black, blurRadius: 10),
                                  ],
                                ),
                              ),
                              Text(
                                item.kind == Kind.series && item.episode > 0
                                    ? 'Temporada ${item.season}, episódio ${item.episode}'
                                    : (isLive
                                        ? 'Ao vivo • ${item.group}'
                                        : item.group),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  color: muted,
                                ),
                              ),
                              if (epgNow != null)
                                Text('Agora: ${epgNow.title}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                              if (epgNext != null)
                                Text('A seguir: ${epgNext.title}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: muted)),
                              const SizedBox(height: 6),
                              if (!isLive)
                                StreamBuilder<Duration>(
                                  stream: player.stream.position,
                                  builder: (_, snap) {
                                    final pos = snap.data ?? Duration.zero;
                                    final dur = player.state.duration;
                                    final maxV =
                                        max(1, dur.inSeconds).toDouble();
                                    final shownSec =
                                        _scrubMode && _scrubPreview != null
                                            ? _scrubPreview!
                                            : (scrubValue ??
                                                pos.inSeconds.toDouble());
                                    return Row(
                                      children: [
                                        Expanded(
                                          child: ExcludeFocus(
                                            child: SliderTheme(
                                              data: SliderThemeData(
                                                activeTrackColor: accent,
                                                inactiveTrackColor:
                                                    Colors.white24,
                                                thumbColor: accent,
                                                overlayColor: accent.withValues(
                                                    alpha: 0.25),
                                                trackHeight: _scrubMode ? 6 : 3,
                                                thumbShape:
                                                    const RoundSliderThumbShape(
                                                        enabledThumbRadius: 7),
                                              ),
                                              child: Slider(
                                                value: shownSec.clamp(0, maxV),
                                                max: maxV,
                                                onChangeStart: (v) {
                                                  hideTimer?.cancel();
                                                  setState(
                                                      () => scrubValue = v);
                                                },
                                                onChanged: (v) => setState(
                                                    () => scrubValue = v),
                                                onChangeEnd: (v) {
                                                  setState(
                                                      () => scrubValue = null);
                                                  _seekTo(
                                                    Duration(
                                                        seconds: v.round()),
                                                    'Ir para',
                                                  );
                                                },
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          _scrubMode
                                              ? 'Ir para ${fmtDur(Duration(seconds: shownSec.round()))}'
                                              : '-${fmtDur(dur - Duration(seconds: shownSec.round()))}',
                                          style: TextStyle(
                                            color: _scrubMode ? accent : muted,
                                            fontSize: 14,
                                            fontWeight: _scrubMode
                                                ? FontWeight.w700
                                                : FontWeight.normal,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              const SizedBox(height: 8),
                              StreamBuilder<bool>(
                                stream: player.stream.playing,
                                builder: (_, __) {
                                  final list = _actions();
                                  final mainActs =
                                      list.take(list.length - 2).toList();
                                  final sideActs =
                                      list.skip(list.length - 2).toList();
                                  return Row(
                                    children: [
                                      const Spacer(),
                                      for (var i = 0;
                                          i < mainActs.length;
                                          i++) ...[
                                        _actionButton(i, mainActs[i]),
                                        const SizedBox(width: 14),
                                      ],
                                      const Spacer(),
                                      for (var j = 0;
                                          j < sideActs.length;
                                          j++) ...[
                                        _actionButton(
                                            mainActs.length + j, sideActs[j]),
                                        const SizedBox(width: 14),
                                      ],
                                    ],
                                  );
                                },
                              ),
                              if (_sel >= 0 && _sel < acts.length)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    acts[_sel].label,
                                    style: const TextStyle(
                                        color: accent,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                              const SizedBox(height: 4),
                              const Text(
                                'OK pausa • ← → 5s • ↓ ícones • ↑ barra • Voltar 2x sai',
                                style: TextStyle(color: muted, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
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
  Map<int, List<Item>> seasons = {};
  List<int> seasonKeys = [];
  List<Item> suggested = [];
  bool loading = true;
  String error = '';
  String plot = '';
  String cover = '';
  int? selectedSeason;
  MetaInfo? meta; // prêmios/avaliações TMDB/OMDb (cache ou rede, sem travar)

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_loadMeta());
  }

  Future<void> _loadMeta() async {
    final m = await fetchMeta(widget.item);
    if (m != null && mounted) setState(() => meta = m);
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
        final data = await xtreamApi(AppState.source!, pwd, 'get_vod_info', {
          'vod_id': id,
        });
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
        // episódios já agrupados/ordenados no catálogo, sem varrer a lista
        final key = seriesKey(it.series.isNotEmpty ? it.series : it.name);
        episodes = AppState.catalog?.episodesBySeries[key] ?? const [];
      }
      // também limpa duplicatas vindas do Xtream
      if (episodes.isNotEmpty) {
        final seen = <String>{};
        episodes = episodes
            .where(
              (e) => e.episode == 0 || seen.add('${e.season}x${e.episode}'),
            )
            .toList();
      }
      // fila completa e ordenada: é ela que o player usa para pular
      // episódio e seguir para a próxima temporada
      final indexed = <(int, Item)>[
        for (var i = 0; i < episodes.length; i++) (i, episodes[i]),
      ]..sort((a, b) {
          if (a.$2.season != b.$2.season) {
            return a.$2.season.compareTo(b.$2.season);
          }
          if (a.$2.episode != b.$2.episode) {
            return a.$2.episode.compareTo(b.$2.episode);
          }
          return a.$1.compareTo(b.$1);
        });
      episodes = [for (final e in indexed) e.$2];
    } catch (e) {
      error = 'Não consegui carregar os episódios ($e).';
    }
    // temporadas e sugeridos calculados uma vez, não a cada build
    seasons = {};
    for (final e in episodes) {
      (seasons[e.season] ??= []).add(e);
    }
    seasonKeys = seasons.keys.toList()..sort();
    suggested = (AppState.catalog?.suggested['${it.kind.index}|${it.group}'] ??
            const <Item>[])
        .where((e) => e.key != it.key)
        .take(30)
        .toList();
    if (mounted) setState(() => loading = false);
  }

  void _play(Item it, List<Item> queue) => Navigator.push(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: 'player'),
          builder: (_) =>
              PlayerPage(item: it, queue: queue, episodes: episodes),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    // capa/sinopse da lista têm prioridade; TMDB/OMDb só preenchem o vazio
    final effectiveCover = cover.isNotEmpty ? cover : (meta?.poster ?? '');
    final effectivePlot = plot.isNotEmpty ? plot : (meta?.plot ?? '');
    // Continuar sincronizado com a Home: episódio em andamento, ou o
    // próximo depois do último com progresso, retomando no ponto exato
    var continueIdx = episodes.indexWhere((e) => AppState.progressOf(e) > 0);
    if (continueIdx < 0 && episodes.isNotEmpty) {
      var last = -1;
      for (var i = 0; i < episodes.length; i++) {
        if (AppState.durationMsOf(episodes[i]) > 0) last = i;
      }
      continueIdx = (last + 1).clamp(0, episodes.length - 1);
    }
    final continueEp =
        continueIdx >= 0 && episodes.isNotEmpty ? episodes[continueIdx] : null;
    final seriesProgress = episodes.isEmpty
        ? AppState.progressFraction(it)
        : episodes.fold<double>(
              0,
              (sum, e) =>
                  sum +
                  (AppState.progressOf(e) > 0
                      ? AppState.progressFraction(e)
                      : (AppState.durationMsOf(e) > 0 ? 1 : 0)),
            ) /
            episodes.length;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        title: Text(it.series.isNotEmpty ? it.series : it.name),
      ),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(tvSafeX, 20, 8, 20),
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: effectiveCover.isEmpty
                      ? Container(
                          width: 200,
                          height: 300,
                          color: panel,
                          child: const Icon(Icons.movie, size: 80),
                        )
                      : Image.network(
                          effectiveCover,
                          width: 200,
                          height: 300,
                          fit: BoxFit.cover,
                          cacheWidth: 440,
                          cacheHeight: 640,
                          filterQuality: FilterQuality.low,
                          errorBuilder: (_, __, ___) => Container(
                            width: 220,
                            height: 320,
                            color: panel,
                            child: const Icon(Icons.movie, size: 80),
                          ),
                        ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  autofocus: true,
                  onPressed: () {
                    if (it.kind == Kind.movie) {
                      _play(it, const []);
                    } else if (continueEp != null) {
                      _play(
                        continueEp,
                        episodes.skip(continueIdx + 1).toList(),
                      );
                    }
                  },
                  icon: const Icon(Icons.play_arrow),
                  label: Text(
                    AppState.progressOf(it) > 0 ||
                            episodes.any((e) => AppState.progressOf(e) > 0)
                        ? (continueEp != null && continueEp.episode > 0
                            ? 'Continuar T${continueEp.season} E${continueEp.episode}'
                            : 'Continuar')
                        : 'Assistir',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => setState(() => AppState.toggleFav(it)),
                  icon: Icon(
                    AppState.favs.contains(it.key)
                        ? Icons.star
                        : Icons.star_border,
                  ),
                  label: const Text('Minha lista'),
                ),
                const SizedBox(height: 12),
                AudioBadge(item: continueEp ?? it),
                if (seriesProgress > 0) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: 200,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          it.kind == Kind.series
                              ? 'Progresso da série: ${(seriesProgress * 100).round()}%'
                              : 'Progresso: ${(seriesProgress * 100).round()}%',
                          style: const TextStyle(fontSize: 13, color: muted),
                        ),
                        const SizedBox(height: 5),
                        LinearProgressIndicator(
                          value: seriesProgress.clamp(0.0, 1.0),
                          minHeight: 5,
                          backgroundColor: const Color(0x3310233B),
                          valueColor: const AlwaysStoppedAnimation(accent),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: AppState.ratingOf(it) == 1
                            ? accent
                            : Colors.transparent,
                        foregroundColor: AppState.ratingOf(it) == 1 ? ink : fg,
                      ),
                      onPressed: () =>
                          setState(() => AppState.toggleRating(it, 1)),
                      icon: const Icon(Icons.thumb_up),
                      label: const Text('Gostei'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: AppState.ratingOf(it) == -1
                            ? accent
                            : Colors.transparent,
                        foregroundColor: AppState.ratingOf(it) == -1 ? ink : fg,
                      ),
                      onPressed: () =>
                          setState(() => AppState.toggleRating(it, -1)),
                      icon: const Icon(Icons.thumb_down),
                      label: const Text('Não gostei'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            // preguiçoso: série com centenas de episódios só monta os visíveis
            child: Builder(
              builder: (context) {
                final current = seasons.isEmpty
                    ? 0
                    : (selectedSeason != null &&
                            seasons.containsKey(selectedSeason))
                        ? selectedSeason!
                        : seasonKeys.first;
                final eps = seasons[current] ?? const <Item>[];
                final header = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      it.series.isNotEmpty ? it.series : it.name,
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        AudioBadge(item: continueEp ?? it),
                        if (it.rating.isNotEmpty && it.rating != '0')
                          Text(
                            '⭐ ${it.rating}',
                            style: const TextStyle(fontSize: 16),
                          ),
                        if (continueEp != null && continueEp.episode > 0)
                          Text(
                            'Continuar: Temporada ${continueEp.season}, episódio ${continueEp.episode}',
                            style: const TextStyle(fontSize: 15, color: muted),
                          ),
                      ],
                    ),
                    if (meta != null && meta!.found) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (meta!.rottenTomatoes.isNotEmpty)
                            Chip(
                              label: Text(
                                '🍅 Rotten Tomatoes ${meta!.rottenTomatoes}',
                              ),
                            ),
                          if (meta!.imdb.isNotEmpty)
                            Chip(label: Text('⭐ IMDb ${meta!.imdb}')),
                          if (meta!.metacritic.isNotEmpty)
                            Chip(label: Text('Metacritic ${meta!.metacritic}')),
                          if (meta!.tmdbRating.isNotEmpty)
                            Chip(label: Text('TMDB ${meta!.tmdbRating}')),
                          if (meta!.year.isNotEmpty)
                            Chip(label: Text(meta!.year)),
                          if (meta!.genres.isNotEmpty)
                            Chip(label: Text(meta!.genres)),
                        ],
                      ),
                      if (meta!.awards.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          '🏆 ${meta!.awards}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (meta!.cast.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Elenco: ${meta!.cast}',
                          style: const TextStyle(
                            fontSize: 15,
                            color: muted,
                          ),
                        ),
                      ],
                      if (meta!.director.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Direção: ${meta!.director}',
                          style: const TextStyle(
                            fontSize: 15,
                            color: muted,
                          ),
                        ),
                      ],
                    ],
                    if (effectivePlot.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        effectivePlot,
                        style: const TextStyle(fontSize: 16, height: 1.4),
                      ),
                    ],
                    // sinopse ausente: omitida, sem texto de reserva
                    const SizedBox(height: 20),
                    if (loading)
                      const Center(
                        child: CircularProgressIndicator(color: accent),
                      ),
                    if (error.isNotEmpty) Text(error),
                    if (seasons.isNotEmpty) ...[
                      SizedBox(
                        height: 58,
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          itemCount: seasonKeys.length,
                          itemBuilder: (_, si) {
                            final season = seasonKeys[si];
                            final selected = season == current;
                            return Padding(
                              padding: const EdgeInsets.only(
                                  right: 8, top: 4, bottom: 4),
                              child: FocusBox(
                                onTap: () =>
                                    setState(() => selectedSeason = season),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected ? accent : panel,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: selected
                                          ? accent
                                          : const Color(0x3310233B),
                                    ),
                                  ),
                                  child: Text(
                                    season == 0
                                        ? 'Episódios'
                                        : '${selected ? '✓ ' : ''}Temporada $season',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: selected ? ink : fg,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '${eps.length} ${eps.length == 1 ? 'episódio' : 'episódios'}',
                        style: const TextStyle(color: muted),
                      ),
                      const SizedBox(height: 4),
                    ],
                  ],
                );
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 20, tvSafeX, 28),
                  itemCount: 1 + eps.length + (suggested.isNotEmpty ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (i == 0) return header;
                    if (i <= eps.length) {
                      final ep = eps[i - 1];
                      final epProg = AppState.progressFraction(ep);
                      final epDurMs = AppState.durationMsOf(ep);
                      final epPosMs = AppState.progressMsOf(ep);
                      final thumb =
                          ep.logo.isNotEmpty ? ep.logo : effectiveCover;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: FocusBox(
                          onTap: () {
                            final idx = episodes.indexOf(ep);
                            _play(ep, episodes.skip(idx + 1).toList());
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: panel,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    SizedBox(
                                      width: 44,
                                      child: Text(
                                        ep.episode > 0 ? '${ep.episode}' : '▶',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w900,
                                          color: accent,
                                        ),
                                      ),
                                    ),
                                    if (thumb.isNotEmpty) ...[
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.network(
                                          thumb,
                                          width: 88,
                                          height: 50,
                                          fit: BoxFit.cover,
                                          cacheWidth: 176,
                                          cacheHeight: 100,
                                          filterQuality: FilterQuality.low,
                                          errorBuilder: (_, __, ___) =>
                                              const SizedBox(
                                            width: 88,
                                            height: 50,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                    ],
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            ep.episode > 0
                                                ? 'Episódio ${ep.episode} — ${cleanEpisodeTitle(ep)}'
                                                : cleanEpisodeTitle(ep),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              AudioBadge(
                                                item: ep,
                                                compact: true,
                                              ),
                                              Text(
                                                epDurMs > 0
                                                    ? (epPosMs > 0
                                                        ? 'Faltam ${fmtDur(Duration(milliseconds: epDurMs - epPosMs))} de ${fmtDur(Duration(milliseconds: epDurMs))}'
                                                        : fmtDur(Duration(
                                                            milliseconds:
                                                                epDurMs)))
                                                    : (epProg > 0
                                                        ? 'Em andamento'
                                                        : 'Não assistido'),
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  color: muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (ep.plot.isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              ep.plot,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 14,
                                                color: muted,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      epPosMs > 0
                                          ? Icons.play_circle_fill
                                          : Icons.play_circle_outline,
                                      color: epPosMs > 0 ? accent : muted,
                                      size: 34,
                                    ),
                                  ],
                                ),
                                if (epProg > 0) ...[
                                  const SizedBox(height: 8),
                                  LinearProgressIndicator(
                                    value: epProg,
                                    minHeight: 5,
                                    backgroundColor: const Color(0x3310233B),
                                    valueColor:
                                        const AlwaysStoppedAnimation(accent),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 26),
                        const Text(
                          'Sugeridos para você',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 252,
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            itemCount: suggested.length,
                            itemBuilder: (_, j) => Poster(
                              item: suggested[j],
                              onTap: () => Navigator.pushReplacement(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      DetailPage(item: suggested[j]),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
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
  // nome limpo calculado uma vez por série (antes rodava regex a cada
  // comparação da ordenação — milhares de vezes com lista grande)
  final names = <Item, String>{
    for (final i in byKey.values)
      i: cleanSeriesName(i.series.isNotEmpty ? i.series : i.name).toLowerCase(),
  };
  final out = byKey.values.toList()
    ..sort((a, b) => names[a]!.compareTo(names[b]!));
  return out;
}

void openItem(BuildContext context, Item it, {List<Item> liveList = const []}) {
  if (it.kind == Kind.live) {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'player'),
        builder: (_) => PlayerPage(item: it, liveList: liveList),
      ),
    );
  } else {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DetailPage(item: it)),
    );
  }
}

// ---------------- grade de conteúdo ----------------

// ---------------- menu superior em pílulas (sempre completo) ----------------
// Inspirado na interface de referência: pílulas no topo, item atual em
// superfície azulada e foco amarelo com texto escuro. O menu nunca muda
// conforme a lista: todos os itens aparecem sempre, com ou sem lista
// cadastrada. "Adicionar lista" é só mais um item.
class SideMenu extends StatelessWidget {
  const SideMenu({
    super.key,
    required this.selected,
    required this.onSelect,
    this.autofocusSelected = false,
    this.focusNodes,
    this.onFocusIndex,
  });
  final String selected;
  final ValueChanged<String> onSelect;
  final bool autofocusSelected;
  final List<FocusNode>? focusNodes;
  final ValueChanged<int>? onFocusIndex;

  static const items = <(String, IconData, String)>[
    ('inicio', Icons.home, 'Início'),
    ('live', Icons.live_tv, 'Ao vivo'),
    ('movie', Icons.movie, 'Filmes'),
    ('series', Icons.video_library, 'Séries'),
    ('favs', Icons.star, 'Minha lista'),
    ('search', Icons.search, 'Busca'),
    ('add', Icons.playlist_add, 'Adicionar lista'),
    ('settings', Icons.settings, 'Configurações'),
    ('profile', Icons.switch_account, 'Trocar perfil'),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(tvSafeX, 18, tvSafeX, 6),
      child: Row(
        children: [
          Image.asset(
            'assets/icon.png',
            width: 38,
            height: 38,
            errorBuilder: (_, __, ___) =>
                const Icon(Icons.movie, size: 34, color: deep),
          ),
          const SizedBox(width: 10),
          const Text(
            'Fsociedade',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.5,
              color: deep,
            ),
          ),
          if ((AppState.profile?.name ?? '').isNotEmpty) ...[
            const SizedBox(width: 12),
            Text(
              AppState.profile!.name,
              style: const TextStyle(color: muted, fontSize: 14),
            ),
          ],
          const SizedBox(width: 22),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    _MenuPill(
                      icon: items[i].$2,
                      label: items[i].$3,
                      selected: items[i].$1 == selected,
                      autofocus: autofocusSelected && items[i].$1 == selected,
                      focusNode: focusNodes != null && i < focusNodes!.length
                          ? focusNodes![i]
                          : null,
                      onFocus: () => onFocusIndex?.call(i),
                      onTap: () => onSelect(items[i].$1),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuPill extends StatefulWidget {
  const _MenuPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.autofocus = false,
    this.focusNode,
    this.onFocus,
  });
  final IconData icon;
  final String label;
  final bool selected, autofocus;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final VoidCallback? onFocus;
  @override
  State<_MenuPill> createState() => _MenuPillState();
}

class _MenuPillState extends State<_MenuPill> {
  bool focused = false;
  @override
  Widget build(BuildContext context) {
    final fg = focused ? ink : (widget.selected ? Colors.white : muted);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        canRequestFocus: true,
        borderRadius: BorderRadius.circular(14),
        onTap: widget.onTap,
        onFocusChange: (v) {
          setState(() => focused = v);
          if (v) {
            widget.onFocus?.call();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                Scrollable.ensureVisible(
                  context,
                  alignment: 0.5,
                  duration: const Duration(milliseconds: 120),
                );
              }
            });
          }
        },
        child: AnimatedScale(
          scale: focused ? 1.03 : 1,
          duration: const Duration(milliseconds: 80),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 80),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            decoration: BoxDecoration(
              // referência: item atual branco com texto escuro;
              // foco amarelo; repouso em vidro translúcido
              color: focused ? accent : (widget.selected ? deep : glass),
              borderRadius: BorderRadius.circular(14),
              // um único foco nítido: anel amarelo; aba atual só
              // ganha superfície discreta, sem competir com o foco
              border: Border.all(
                color: focused ? accent : Colors.transparent,
                width: 3,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 18, color: fg),
                const SizedBox(width: 7),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: focused || widget.selected
                        ? FontWeight.w800
                        : FontWeight.normal,
                    color: fg,
                  ),
                ),
                if (widget.selected && !focused) ...[
                  const SizedBox(width: 6),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Navegação do menu a partir das telas de seção/busca: troca a seção sem
// empilhar telas, e "Início" volta para a Home (que continua embaixo).
Future<void> navigateFromMenu(
  BuildContext context,
  String id, {
  VoidCallback? onReturn,
}) async {
  switch (id) {
    case 'inicio':
      Navigator.popUntil(context, (r) => r.isFirst);
    case 'live':
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => const BrowsePage(title: 'Ao vivo', kind: Kind.live),
        ),
      );
    case 'movie':
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => const BrowsePage(title: 'Filmes', kind: Kind.movie),
        ),
      );
    case 'series':
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => const BrowsePage(title: 'Séries', kind: Kind.series),
        ),
      );
    case 'favs':
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) =>
              const BrowsePage(title: 'Minha lista', kind: null, favOnly: true),
        ),
      );
    case 'search':
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const SearchPage()),
      );
    case 'add':
    case 'settings':
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SettingsPage()),
      );
      onReturn?.call();
    case 'profile':
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const ProfilesPage()),
        (r) => false,
      );
  }
}

class BrowsePage extends StatefulWidget {
  const BrowsePage({
    super.key,
    required this.title,
    required this.kind,
    this.favOnly = false,
  });
  final String title;
  final Kind? kind; // null = tudo
  final bool favOnly;
  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  String? group;
  List<Item>? _favList;
  int _favVersion = -1;

  List<Item> get _base {
    final cat = AppState.catalog;
    if (cat == null) return const [];
    if (!widget.favOnly) return cat.ofKind(widget.kind);
    // favoritos filtrados uma vez por versão do catálogo, não a cada build
    if (_favList == null || _favVersion != AppState.catalogVersion) {
      _favVersion = AppState.catalogVersion;
      final favs = AppState.favs;
      _favList = cat.searchPool.where((i) => favs.contains(i.key)).toList();
    }
    return _favList!;
  }

  @override
  Widget build(BuildContext context) {
    final cat = AppState.catalog;
    final kindKey = switch (widget.kind) {
      Kind.live => 'live',
      Kind.movie => 'movie',
      Kind.series => 'series',
      null => 'all',
    };
    final groups =
        widget.favOnly ? const <String>[] : (cat?.groups[kindKey] ?? const []);
    final shown = group == null
        ? _base
        : (cat?.groupItems['${widget.kind?.index ?? 'all'}|$group'] ??
            const <Item>[]);
    final liveList = widget.kind == Kind.live ? shown : const <Item>[];
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SideMenu(
            selected: widget.favOnly ? 'favs' : kindKey,
            autofocusSelected: true,
            onSelect: (id) {
              if (id != (widget.favOnly ? 'favs' : kindKey)) {
                navigateFromMenu(
                  context,
                  id,
                  onReturn: () {
                    if (mounted) setState(() {});
                  },
                );
              }
            },
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(tvSafeX, 22, tvSafeX, 4),
                  child: Text(
                    widget.title,
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                SizedBox(
                  height: 52,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.all(8),
                    itemCount: groups.length + 1,
                    itemBuilder: (_, i) {
                      final g = i == 0 ? null : groups[i - 1];
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: ChoiceChip(
                          label: Text(g ?? 'Todas'),
                          selected: group == g,
                          selectedColor: accent,
                          backgroundColor: panel,
                          labelStyle: TextStyle(
                            color: group == g ? ink : fg,
                            fontWeight: FontWeight.w700,
                          ),
                          side: BorderSide(
                            color:
                                group == g ? accent : const Color(0x3310233B),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          onSelected: (_) => setState(() => group = g),
                        ),
                      );
                    },
                  ),
                ),
                Expanded(
                  child: shown.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.favOnly
                                      ? 'Sua lista de favoritos está vazia.'
                                      : 'Nada em ${widget.title} ainda. Adicione uma lista para ver o conteúdo aqui.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 18),
                                ),
                                const SizedBox(height: 16),
                                FilledButton.icon(
                                  onPressed: () => navigateFromMenu(
                                    context,
                                    'add',
                                    onReturn: () {
                                      if (mounted) setState(() {});
                                    },
                                  ),
                                  icon: const Icon(Icons.playlist_add),
                                  label: const Text('Adicionar lista'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(
                            tvSafeX - 6,
                            12,
                            tvSafeX - 6,
                            24,
                          ),
                          gridDelegate:
                              SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent:
                                widget.kind == Kind.live ? 272 : 172,
                            childAspectRatio:
                                widget.kind == Kind.live ? 1.45 : 0.60,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                          ),
                          itemCount: min(shown.length, 240),
                          itemBuilder: (_, i) => Poster(
                            item: shown[i],
                            horizontal: widget.kind == Kind.live,
                            width: 156,
                            onTap: () =>
                                openItem(context, shown[i], liveList: liveList),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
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
  List<Item> results = [];
  bool searchingRemote = false;
  int _searchToken = 0;
  Timer? _debounce;
  static const keys = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ';

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _setQuery(String q) {
    setState(() => query = q);
    _debounce?.cancel();
    final token = ++_searchToken;
    // espera parar de digitar; busca local sem acento por título,
    // categoria e metadados em cache (elenco/direção/gêneros), e em
    // seguida cruza com o TMDB quando há chave (ator/diretor/gênero).
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final cat = AppState.catalog;
      final needle = seriesKey(q);
      final out = <Item>[];
      final seen = <String>{};
      if (cat != null && needle.isNotEmpty) {
        for (var i = 0; i < cat.searchTexts.length && out.length < 200; i++) {
          final it = cat.searchPool[i];
          if (cat.searchTexts[i].contains(needle) ||
              MetadataCache.searchTextFor(it).contains(needle)) {
            if (seen.add(it.key)) out.add(it);
          }
        }
      }
      if (!mounted || token != _searchToken) return;
      setState(() {
        results = out;
        searchingRemote = needle.length >= 3;
      });
      if (needle.length < 3) return;
      final remote = await tmdbSearchCatalog(q.trim());
      if (!mounted || token != _searchToken) return;
      setState(() {
        searchingRemote = false;
        results = [
          ...out,
          for (final it in remote)
            if (seen.add(it.key)) it,
        ].take(200).toList();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SideMenu(
            selected: 'search',
            onSelect: (id) {
              if (id != 'search') {
                navigateFromMenu(
                  context,
                  id,
                  onReturn: () {
                    if (mounted) setState(() {});
                  },
                );
              }
            },
          ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: MediaQuery.of(context).size.width < 900 ? 280 : 330,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(tvSafeX, 16, 12, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: panel,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            query.isEmpty ? 'Digite para buscar...' : query,
                            style: const TextStyle(fontSize: 20),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          searchingRemote
                              ? 'Buscando também por ator, diretor e gênero…'
                              : 'Busque por título, ator, diretor ou gênero.',
                          style: const TextStyle(color: muted, fontSize: 13),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (var i = 0; i < keys.length; i++)
                              SizedBox(
                                width: 42,
                                height: 44,
                                child: OutlinedButton(
                                  autofocus: i == 0,
                                  onPressed: () => _setQuery(query + keys[i]),
                                  child: Text(keys[i] == ' ' ? '␣' : keys[i]),
                                ),
                              ),
                            SizedBox(
                              width: 90,
                              height: 44,
                              child: OutlinedButton.icon(
                                onPressed: () => _setQuery(
                                  query.isEmpty
                                      ? ''
                                      : query.substring(0, query.length - 1),
                                ),
                                icon: const Icon(Icons.backspace),
                                label: const Text('Apagar'),
                              ),
                            ),
                            SizedBox(
                              width: 90,
                              height: 44,
                              child: OutlinedButton(
                                onPressed: () => _setQuery(''),
                                child: const Text('Limpar'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: results.isEmpty
                      ? const Center(child: Text('Nenhum resultado'))
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(
                            24,
                            16,
                            tvSafeX,
                            24,
                          ),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 172,
                            childAspectRatio: 0.60,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                          ),
                          itemCount: min(results.length, 200),
                          itemBuilder: (_, i) => Poster(
                            item: results[i],
                            width: 156,
                            onTap: () => openItem(context, results[i]),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- perfis ----------------
const profileColors = [
  0xFFE50914,
  0xFF1E90FF,
  0xFF2ECC71,
  0xFFF39C12,
  0xFF9B59B6,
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
    final r = await ask(
      context,
      p == null ? 'Novo perfil' : 'Editar perfil',
      ['Nome'],
      initial: [p?.name ?? ''],
    );
    if (r == null || r[0].isEmpty) return;
    final firstProfile = p == null && profiles.isEmpty;
    setState(() {
      if (p == null) {
        profiles.add(
          Profile(
            id: newId(),
            name: r[0],
            color: profileColors[profiles.length % profileColors.length],
          ),
        );
      } else {
        final idx = profiles.indexOf(p);
        profiles[idx] = Profile(id: p.id, name: r[0], color: p.color);
      }
      saveProfiles(profiles);
    });
    if (firstProfile && mounted) {
      AppState.profile = profiles.first;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const HomePage()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Quem está assistindo?',
              style: TextStyle(fontSize: 36, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 30),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < profiles.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: onMenu(
                      () async {
                        final p = profiles[i];
                        if (await confirm(
                          context,
                          'Perfil ${p.name}',
                          'Editar ou apagar este perfil?',
                        )) {
                          _addOrEdit(p);
                        } else if (await confirm(
                          context,
                          'Apagar',
                          'Apagar o perfil ${p.name}?',
                        )) {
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
                          Navigator.pushReplacement(
                            context,
                            MaterialPageRoute(builder: (_) => const HomePage()),
                          );
                        },
                        child: Column(
                          children: [
                            Container(
                              width: 120,
                              height: 120,
                              decoration: BoxDecoration(
                                color: Color(profiles[i].color),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.person,
                                size: 64,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              profiles[i].name,
                              style: const TextStyle(fontSize: 18),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (profiles.length < 5)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: FocusBox(
                      autofocus: profiles.isEmpty,
                      onTap: () => _addOrEdit(),
                      child: Column(
                        children: [
                          Container(
                            width: 120,
                            height: 120,
                            decoration: BoxDecoration(
                              color: panel,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.add,
                              size: 64,
                              color: muted,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Adicionar',
                            style: TextStyle(fontSize: 18),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            const Text(
              'Tecla Menu sobre um perfil: editar/apagar',
              style: TextStyle(color: muted),
            ),
          ],
        ),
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
  // destaque isolado: mover o foco troca só o hero, sem reconstruir a
  // Home inteira (antes cada seta recalculava listas e agrupava séries)
  final heroNotifier = ValueNotifier<Item?>(null);
  List<Item> _forYou = const [], _because = const [];
  String _becauseTitle = '', _recSignature = '';

  // Navegação determinística por D-pad (ordem fixa: menu superior ->
  // Assistir/Detalhes -> fileiras). A travessia automática do Flutter
  // cortava o destaque ao subir e perdia o item de cada fileira.
  // _zone: 0 menu, 1 destaque, 2+ fileira (_zone - 2).
  int _zone = 1, _menuIdx = 0, _heroIdx = 0, _rowIdx = 0, _colIdx = 0;
  final _scroll = ScrollController();
  final _menuNodes = [for (var i = 0; i < 9; i++) FocusNode()];
  final _heroNodes = [FocusNode(), FocusNode()];
  final _cardNodes = <String, FocusNode>{};
  final _rowKeys = <String, GlobalKey>{};
  final _rowScrolls = <String, ScrollController>{};
  final _rowRemembered = <String, int>{}; // fileira -> último item focado
  List<(String, List<Item>, bool)> _homeRows = const [];
  final _precachedUrls = <String>{};
  DateTime _lastArrowAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Ao voltar de outra tela, o foco volta exatamente para onde estava
  /// (menu, destaque ou card lembrado) — nunca para um lugar aleatório.
  void _restoreFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || AppState.items.isEmpty) return;
      if (_zone == 0) {
        _menuNodes[_menuIdx].requestFocus();
      } else if (_zone == 1) {
        _heroNodes[_heroIdx].requestFocus();
      } else if (_rowIdx < _homeRows.length &&
          _homeRows[_rowIdx].$2.isNotEmpty) {
        _focusRow(_rowIdx, _colIdx);
      } else {
        _focusHero(0);
      }
    });
  }

  FocusNode _cardNode(String title, int i) =>
      _cardNodes.putIfAbsent('$title#$i', FocusNode.new);
  GlobalKey _rowKey(String title) => _rowKeys.putIfAbsent(title, GlobalKey.new);
  ScrollController _rowScroll(String title) =>
      _rowScrolls.putIfAbsent(title, ScrollController.new);

  void _focusMenu(int i) {
    _zone = 0;
    _menuIdx = i.clamp(0, _menuNodes.length - 1);
    _menuNodes[_menuIdx].requestFocus();
    _scrollToTop();
  }

  void _focusHero([int? i]) {
    _zone = 1;
    if (i != null) _heroIdx = i.clamp(0, 1);
    _heroNodes[_heroIdx].requestFocus();
    _scrollToTop();
  }

  // topo absoluto: destaque inteiro (imagem, título e sinopse)
  void _scrollToTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
    );
  }

  void _focusRow(int rowIdx, [int? col, int dir = 1]) {
    // pula fileiras vazias
    var r = rowIdx;
    while (r >= 0 && r < _homeRows.length && _homeRows[r].$2.isEmpty) {
      r += dir;
    }
    if (r < 0) {
      _focusHero();
      return;
    }
    if (r >= _homeRows.length) return;
    final (title, list, horizontal) = _homeRows[r];
    final c =
        (col ?? _rowRemembered[title] ?? 0).clamp(0, min(list.length, 24) - 1);
    _zone = 2 + r;
    _rowIdx = r;
    _colIdx = c;
    _rowRemembered[title] = c;
    _cardNode(title, c).requestFocus();
    _ensureRowVisible(title);
    // card focado sempre dentro da tela na horizontal
    final rc = _rowScroll(title);
    if (rc.hasClients) {
      final step = horizontal ? 240.0 : 160.0;
      final viewW = MediaQuery.of(context).size.width;
      var target = rc.offset;
      if (c * step < target + 26) target = c * step - 26;
      if (c * step + step > target + viewW - 26) {
        target = c * step + step - viewW + 26;
      }
      target = target.clamp(0, rc.position.maxScrollExtent);
      if ((target - rc.offset).abs() > 1) {
        rc.animateTo(
          target,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
      }
    }
    // sem pré-carga de fileira inteira no Lite
  }

  // fileira em foco inteira, com o título dela
  void _ensureRowVisible(String title) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _rowKey(title).currentContext;
      if (ctx != null && mounted) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.12,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool _homeKeys(KeyEvent event) {
    if (!mounted || event is KeyUpEvent) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    // sem conteúdo (painel de adicionar lista/erro), navegação padrão
    if (AppState.items.isEmpty) return false;
    final k = event.logicalKey;
    final isBack = k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.browserBack ||
        k == LogicalKeyboardKey.goBack;
    if (isBack) {
      // Voltar em qualquer ponto leva ao topo; já no topo, deixa sair
      final atTop = _zone <= 1 && (!_scroll.hasClients || _scroll.offset <= 4);
      if (atTop) return false;
      _focusHero(0);
      return true;
    }
    final left = k == LogicalKeyboardKey.arrowLeft;
    final right = k == LogicalKeyboardKey.arrowRight;
    final up = k == LogicalKeyboardKey.arrowUp;
    final down = k == LogicalKeyboardKey.arrowDown;
    if (!left && !right && !up && !down) return false;
    // Lite: segurar a seta não acumula comandos (resposta imediata,
    // sem andar demais quando a tela demora a redesenhar)
    final now = DateTime.now();
    if (event is KeyRepeatEvent &&
        now.difference(_lastArrowAt) < const Duration(milliseconds: 90)) {
      return true;
    }
    _lastArrowAt = now;
    if (_zone == 0) {
      if (left) _focusMenu(_menuIdx - 1);
      if (right) _focusMenu(_menuIdx + 1);
      if (down) _focusHero();
    } else if (_zone == 1) {
      if (left) _focusHero(_heroIdx - 1);
      if (right) _focusHero(_heroIdx + 1);
      if (up) _focusMenu(_menuIdx);
      if (down) _focusRow(0, null, 1);
    } else {
      final (title, list, _) = _homeRows[_rowIdx];
      if (left) _focusRow(_rowIdx, _colIdx - 1);
      if (right) {
        _focusRow(_rowIdx, min(_colIdx + 1, min(list.length, 24) - 1));
      }
      if (up) {
        if (_rowIdx == 0 ||
            _homeRows.take(_rowIdx).every((r) => r.$2.isEmpty)) {
          _focusHero();
        } else {
          _focusRow(_rowIdx - 1, null, -1);
        }
      }
      if (down) _focusRow(_rowIdx + 1, null, 1);
    }
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_homeKeys);
    heroNotifier.dispose();
    _scroll.dispose();
    for (final n in _menuNodes) {
      n.dispose();
    }
    for (final n in _heroNodes) {
      n.dispose();
    }
    for (final n in _cardNodes.values) {
      n.dispose();
    }
    for (final c in _rowScrolls.values) {
      c.dispose();
    }
    super.dispose();
  }

  bool loading = false;
  bool _booting = false;
  bool hasSources = loadSources().isNotEmpty;
  String status = '';
  String loadStage = '';
  String loadError = '';

  Future<void> _addList([String? action]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SettingsPage(initialAction: action)),
    );
    if (!mounted) return;
    setState(() => hasSources = loadSources().isNotEmpty);
    if (hasSources && AppState.items.isEmpty) _boot();
  }

  Widget _emptyPanel() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 60, 32, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.playlist_add, size: 64, color: accent),
          const SizedBox(height: 18),
          Text(
            hasSources
                ? 'Sua lista ainda não carregou'
                : 'Vamos adicionar sua lista',
            style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 10),
          const SizedBox(
            width: 620,
            child: Text(
              'Escolha como quer cadastrar: link M3U, login Xtream Codes ou pelo celular com QR code. Use as setas do controle e aperte OK.',
              style: TextStyle(fontSize: 17, color: muted),
            ),
          ),
          const SizedBox(height: 26),
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: [
              FilledButton.icon(
                autofocus: true,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 18,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: () => _addList('m3u'),
                icon: const Icon(Icons.link),
                label: const Text('Adicionar lista M3U'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 18,
                  ),
                  textStyle: const TextStyle(fontSize: 17),
                ),
                onPressed: () => _addList('xtream'),
                icon: const Icon(Icons.key),
                label: const Text('Xtream Codes'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 18,
                  ),
                  textStyle: const TextStyle(fontSize: 17),
                ),
                onPressed: () => _addList('qr'),
                icon: const Icon(Icons.qr_code),
                label: const Text('Cadastrar pelo celular (QR)'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_homeKeys);
    _boot();
  }

  Future<void> _boot({bool force = false}) async {
    if (_booting) return;
    final sources = loadSources();
    hasSources = sources.isNotEmpty;
    if (sources.isEmpty) {
      setState(() => status = '');
      return;
    }
    final lastId = prefs.getString('last_source');
    final s = sources.firstWhere(
      (e) => e.id == lastId,
      orElse: () => sources.first,
    );
    _booting = true;
    setState(() {
      loading = true;
      loadError = '';
      loadStage = 'Abrindo sua lista…';
    });
    try {
      await loadSourceItems(
        s,
        force: force,
        // cada etapa redesenha a tela: quando o cache abre, o conteúdo
        // aparece na hora, sem esperar a atualização terminar
        onStage: (stage) {
          if (mounted) setState(() => loadStage = stage);
        },
      );
      prefs.setString('last_source', s.id);
      status = AppState.loadWarning.isNotEmpty
          ? AppState.loadWarning
          : '${s.name} carregada';
    } catch (e) {
      loadError = 'Não consegui carregar "${s.name}": $e';
      status = '';
    }
    _booting = false;
    if (mounted) {
      setState(() {
        loading = false;
        loadStage = '';
      });
    }
  }

  // Tela de espera com etapa atual — e, se falhar, erro claro com
  // "Tentar de novo" focado. Nunca fica girando para sempre.
  Widget _loadingPanel() {
    if (loadError.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(32, 60, 32, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.cloud_off, size: 64, color: accent),
            const SizedBox(height: 18),
            const Text(
              'A lista não carregou',
              style: TextStyle(fontSize: 36, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: 640,
              child: Text(
                loadError,
                style: const TextStyle(fontSize: 17, color: muted),
              ),
            ),
            const SizedBox(height: 26),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                FilledButton.icon(
                  autofocus: true,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 18,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  onPressed: () => _boot(force: true),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Tentar de novo'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 18,
                    ),
                    textStyle: const TextStyle(fontSize: 17),
                  ),
                  onPressed: () => _addList(),
                  icon: const Icon(Icons.settings),
                  label: const Text('Ver minhas listas'),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: accent),
          const SizedBox(height: 20),
          Text(
            loadStage.isEmpty ? 'Carregando sua lista…' : loadStage,
            style: const TextStyle(fontSize: 19, color: muted),
          ),
          const SizedBox(height: 8),
          const Text(
            'Na primeira vez pode levar alguns segundos.',
            style: TextStyle(fontSize: 15, color: muted),
          ),
        ],
      ),
    );
  }

  Widget row(String title, List<Item> list,
      {bool live = false, bool horizontal = false, int rowIdx = -1}) {
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      key: _rowKey(title),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(tvSafeX, 20, tvSafeX, 2),
          child: Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Icon(Icons.chevron_right, color: muted),
            ],
          ),
        ),
        SizedBox(
          // altura com folga p/ o foco maior não cortar
          height: horizontal ? 172 : 268,
          child: ListView.builder(
            controller: _rowScroll(title),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: tvSafeX - 6),
            itemCount: min(list.length, 24),
            itemBuilder: (_, i) => Poster(
              key: ValueKey('$title-${list[i].key}'),
              item: list[i],
              horizontal: horizontal,
              focusNode: _cardNode(title, i),
              ensureVisibleOnFocus: false,
              onFocus: () {
                if (rowIdx >= 0) {
                  _zone = 2 + rowIdx;
                  _rowIdx = rowIdx;
                  _colIdx = i;
                  _rowRemembered[title] = i;
                  _ensureRowVisible(title);
                }
                if (heroNotifier.value?.key != list[i].key) {
                  heroNotifier.value = list[i];
                }
                // Lite: só as próximas 3 capas, nada de pré-carga pesada
                _precacheItems(list.skip(i + 1).take(3).toList(),
                    horizontal: horizontal);
              },
              onTap: () {
                // Continuar assistindo: retomada direta no ponto exato
                if (title == 'Continuar assistindo') {
                  final it = list[i];
                  final eps = it.kind == Kind.series
                      ? (AppState.catalog?.episodesBySeries[seriesKey(
                              it.series.isNotEmpty ? it.series : it.name)] ??
                          const <Item>[])
                      : const <Item>[];
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      settings: const RouteSettings(name: 'player'),
                      builder: (_) => PlayerPage(item: it, episodes: eps),
                    ),
                  ).then((_) {
                    if (mounted) {
                      setState(() {});
                      _restoreFocus();
                    }
                  });
                } else {
                  openItem(context, list[i], liveList: live ? list : const []);
                }
              },
            ),
          ),
        ),
      ],
    );
  }

  // Seção vazia (sem lista ou sem itens do tipo): o título continua
  // visível na Home, com o convite para adicionar a lista.
  Widget emptyRow(String title) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(tvSafeX, 20, tvSafeX, 2),
          child: Text(
            title,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(tvSafeX, 4, tvSafeX, 8),
          child: Text(
            hasSources
                ? 'Nada aqui ainda nesta lista.'
                : 'Adicione uma lista para ver $title aqui.',
            style: const TextStyle(color: muted, fontSize: 15),
          ),
        ),
      ],
    );
  }

  void _ensureRecommendations() {
    final cat = AppState.catalog;
    if (cat == null || AppState.loading || playerPlaying.value) return;
    final signature =
        '${AppState.catalogVersion}|${AppState.pid}|${AppState.favs.length}|${AppState.liked.length}|${AppState.disliked.length}|${AppState.history.take(10).join(',')}';
    if (signature == _recSignature) return;
    _recSignature = signature;
    final progress = <String, double>{
      for (final k in {
        ...AppState.history,
        ...AppState.favs,
        ...AppState.liked,
      })
        if (AppState.byKey(k) != null)
          k: AppState.progressFraction(AppState.byKey(k)!),
    };
    // pool limitado: copiar o catálogo inteiro p/ outro isolate pesava
    // demais no Fire Stick 32 bits logo na abertura
    final pool = <Item>{
      ...cat.searchPool.take(1500),
      for (final k in {
        ...AppState.history,
        ...AppState.favs,
        ...AppState.liked,
        ...AppState.disliked,
      })
        if (AppState.byKey(k) != null) AppState.byKey(k)!,
    }.toList();
    compute(buildRecommendations, (
      pool: pool,
      favKeys: AppState.favs.toList(),
      likedKeys: AppState.liked.toList(),
      dislikedKeys: AppState.disliked.toList(),
      historyKeys: AppState.history,
      progress: progress,
    )).then((r) {
      if (!mounted) return;
      setState(() {
        _forYou = r.forYou;
        _becauseTitle = r.becauseTitle;
        _because = r.because;
      });
    }).catchError((_) {});
  }

  // Em alta: popularidade TMDB em cache na frente, catálogo completa.
  List<Item> _trending(Catalog? cat) {
    if (cat == null) return const [];
    final out = <Item>[];
    final seen = <String>{};
    for (final it in [...MetadataCache.trendingCached(), ...cat.trending]) {
      if (seen.add(it.key)) out.add(it);
      if (out.length >= 24) break;
    }
    return out;
  }

  // Pré-carrega capas (poucas, pequenas, com cache) p/ rolagem suave
  // sem estourar a memória do Fire Stick 32 bits.
  void _precacheItems(List<Item> items, {bool horizontal = false}) {
    if (playerPlaying.value) return; // vídeo rodando: nada em segundo plano
    for (final it in items.take(4)) {
      final cover = AppState.preferredCover(it);
      if (cover.isEmpty || !_precachedUrls.add('$cover|$horizontal')) {
        continue;
      }
      precacheImage(
        ResizeImage(
          NetworkImage(cover),
          width: horizontal ? 342 : 222,
          height: horizontal ? 194 : 333,
        ),
        context,
      ).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    _ensureRecommendations();
    final cat = AppState.catalog;
    final live = cat?.live ?? const <Item>[];
    final movies = cat?.movies ?? const <Item>[];
    final series = cat?.series ?? const <Item>[];
    final favItems = [
      for (final k in AppState.favs)
        if (AppState.byKey(k) != null) AppState.byKey(k)!,
    ];
    final continueSeen = <String>{};
    final continueItems = <Item>[];
    for (final k in AppState.history) {
      final it = AppState.byKey(k) ?? AppState.rememberedContinueItem(k);
      if (it == null || it.kind == Kind.live) continue;
      if (!continueSeen.add(it.contentId)) continue;
      if (AppState.progressOf(it) > 0) continueItems.add(it);
    }
    final defaultHero = movies.isNotEmpty
        ? movies.first
        : (series.isNotEmpty ? series.first : null);
    // fileiras na ordem da tela (vazias entram p/ manter a posição,
    // mas a navegação pula as vazias)
    _homeRows = [
      ('Continuar assistindo', continueItems, true),
      ('Em alta', _trending(cat), false),
      ('Para você', _forYou, false),
      // ordem FIXA: fileira que aparece depois não empurra as outras
      // nem faz o foco pular (identidade pelo título, posição estável)
      (
        _becauseTitle.isEmpty
            ? 'Porque você assistiu'
            : 'Porque você assistiu $_becauseTitle',
        _because,
        false
      ),
      ('Bem avaliados 🍅', MetadataCache.topRated(), false),
      ('Minha lista', favItems, false),
      ('Ao vivo', live, true),
      ('Filmes', movies, false),
      ('Séries', series, false),
    ];
    // Lite: sem pré-carga na abertura; capas carregam sob demanda
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // menu fixo no topo, fora da rolagem, sem cobrir o conteúdo
          SideMenu(
            selected: 'inicio',
            focusNodes: _menuNodes,
            onFocusIndex: (i) {
              _zone = 0;
              _menuIdx = i;
            },
            onSelect: (id) {
              switch (id) {
                case 'inicio':
                  break;
                case 'live':
                  _go(const BrowsePage(title: 'Ao vivo', kind: Kind.live));
                case 'movie':
                  _go(const BrowsePage(title: 'Filmes', kind: Kind.movie));
                case 'series':
                  _go(const BrowsePage(title: 'Séries', kind: Kind.series));
                case 'favs':
                  _go(
                    const BrowsePage(
                      title: 'Minha lista',
                      kind: null,
                      favOnly: true,
                    ),
                  );
                case 'search':
                  _go(const SearchPage());
                case 'add':
                  _addList();
                case 'settings':
                  _go(const SettingsPage());
                case 'profile':
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(builder: (_) => const ProfilesPage()),
                  );
              }
            },
          ),
          Expanded(
            child: (loading || loadError.isNotEmpty) && AppState.items.isEmpty
                ? _loadingPanel()
                : ListView(
                    controller: _scroll,
                    children: [
                      ValueListenableBuilder<Item?>(
                        valueListenable: heroNotifier,
                        builder: (_, heroItem, __) {
                          final h = heroItem ?? defaultHero;
                          if (h == null) return _emptyPanel();
                          // Hero da referência: arte à direita, degradê
                          // azul da esquerda e de baixo, título grande,
                          // informações em azulado e botão claro.
                          // destaque como cartão arredondado da
                          // referência, com respiro nas laterais
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(
                              tvSafeX,
                              10,
                              tvSafeX,
                              4,
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(22),
                              child: SizedBox(
                                height: 318,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (AppState.preferredCover(h).isNotEmpty)
                                      Positioned(
                                        top: 0,
                                        right: 0,
                                        bottom: 0,
                                        width:
                                            MediaQuery.of(context).size.width *
                                                0.62,
                                        child: Image.network(
                                          MetadataCache.forItem(h)
                                                      ?.backdrop
                                                      .isNotEmpty ==
                                                  true
                                              ? MetadataCache.forItem(h)!
                                                  .backdrop
                                              : AppState.preferredCover(h),
                                          fit: BoxFit.cover,
                                          alignment: Alignment.topCenter,
                                          cacheWidth: 640,
                                          cacheHeight: 360,
                                          filterQuality: FilterQuality.low,
                                          errorBuilder: (_, __, ___) =>
                                              const SizedBox.shrink(),
                                        ),
                                      ),
                                    const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.centerLeft,
                                          end: Alignment.centerRight,
                                          colors: [bg, Colors.transparent],
                                          stops: [0.38, 0.78],
                                        ),
                                      ),
                                    ),
                                    const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [Colors.transparent, bg],
                                          stops: [0.6, 1.0],
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        tvSafeX,
                                        16,
                                        tvSafeX,
                                        18,
                                      ),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            h.kind == Kind.live
                                                ? 'AO VIVO'
                                                : h.kind == Kind.series
                                                    ? 'SÉRIE EM DESTAQUE'
                                                    : 'FILME EM DESTAQUE',
                                            style: const TextStyle(
                                              color: accent,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 1.6,
                                              fontSize: 13,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          SizedBox(
                                            width: 620,
                                            child: Text(
                                              h.series.isNotEmpty &&
                                                      h.kind == Kind.series
                                                  ? h.series
                                                  : h.name,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 42,
                                                height: 1.05,
                                                fontWeight: FontWeight.w900,
                                                color: deep,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            [
                                              if (h.group.isNotEmpty) h.group,
                                              if (h.rating.isNotEmpty &&
                                                  h.rating != '0')
                                                '★ ${h.rating}',
                                              if (MetadataCache.forItem(h)
                                                      ?.badge
                                                      .isNotEmpty ??
                                                  false)
                                                MetadataCache.forItem(h)!.badge,
                                              audioLabelOf(h),
                                            ].join('  •  '),
                                            style: const TextStyle(
                                              fontSize: 16,
                                              color: muted,
                                            ),
                                          ),
                                          if (h.plot.isNotEmpty) ...[
                                            const SizedBox(height: 8),
                                            SizedBox(
                                              width: 560,
                                              child: Text(
                                                h.plot,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 15,
                                                  color: muted,
                                                ),
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 16),
                                          Row(
                                            children: [
                                              FilledButton.icon(
                                                focusNode: _heroNodes[0],
                                                autofocus: true,
                                                onFocusChange: (v) {
                                                  if (v) {
                                                    _zone = 1;
                                                    _heroIdx = 0;
                                                  }
                                                },
                                                style: FilledButton.styleFrom(
                                                  backgroundColor: deep,
                                                  foregroundColor: Colors.white,
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 26,
                                                    vertical: 16,
                                                  ),
                                                  textStyle: const TextStyle(
                                                    fontSize: 17,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                                onPressed: () => openItem(
                                                    context, h,
                                                    liveList: live),
                                                icon: const Icon(
                                                    Icons.play_arrow),
                                                label: const Text('Assistir'),
                                              ),
                                              const SizedBox(width: 12),
                                              OutlinedButton.icon(
                                                focusNode: _heroNodes[1],
                                                onFocusChange: (v) {
                                                  if (v) {
                                                    _zone = 1;
                                                    _heroIdx = 1;
                                                  }
                                                },
                                                style: OutlinedButton.styleFrom(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 22,
                                                    vertical: 16,
                                                  ),
                                                ),
                                                onPressed: () => openItem(
                                                    context, h,
                                                    liveList: live),
                                                icon: const Icon(
                                                  Icons.info_outline,
                                                ),
                                                label: const Text('Detalhes'),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      if (loading && loadStage.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                              tvSafeX, 10, tvSafeX, 0),
                          child: Text(
                            loadStage,
                            style: const TextStyle(color: muted),
                          ),
                        )
                      else if (status.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                              tvSafeX, 10, tvSafeX, 0),
                          child: Text(
                            status,
                            style: const TextStyle(color: muted),
                          ),
                        ),
                      for (var ri = 0; ri < _homeRows.length; ri++)
                        if (_homeRows[ri].$2.isEmpty &&
                            (_homeRows[ri].$1 == 'Filmes' ||
                                _homeRows[ri].$1 == 'Séries'))
                          emptyRow(_homeRows[ri].$1)
                        else
                          row(
                            _homeRows[ri].$1,
                            _homeRows[ri].$2,
                            live: _homeRows[ri].$1 == 'Ao vivo',
                            horizontal: _homeRows[ri].$3,
                            rowIdx: ri,
                          ),
                      const SizedBox(height: 30),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _go(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) {
      setState(() {});
      _restoreFocus();
    }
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
  bool tmdbKeySet = false, omdbKeySet = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadKeyStatus());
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

  Future<void> _loadKeyStatus() async {
    final t = await apiKey('tmdb_api_key');
    final o = await apiKey('omdb_api_key');
    if (mounted) {
      setState(() {
        tmdbKeySet = t.isNotEmpty;
        omdbKeySet = o.isNotEmpty;
      });
    }
  }

  Future<void> _editApiKey(String label, String storageKey) async {
    final r = await ask(
      context,
      label,
      const ['Chave de API'],
      obscure: const [true],
    );
    if (r == null) return;
    await setApiKey(storageKey, r.first);
    await _loadKeyStatus();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            r.first.trim().isEmpty
                ? 'Chave apagada'
                : 'Chave salva com segurança neste aparelho',
          ),
        ),
      );
    }
  }

  Future<void> _addM3u([Source? s]) async {
    final r = await ask(
      context,
      s == null ? 'Adicionar lista M3U' : 'Editar lista',
      ['Nome', 'Link da lista (M3U)'],
      initial: [s?.name ?? '', s?.url ?? ''],
    );
    if (r == null || r[1].isEmpty) return;
    final src = Source(
      id: s?.id ?? newId(),
      name: r[0].isEmpty ? 'Minha lista' : r[0],
      type: 'm3u',
      url: r[1],
    );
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
      context,
      s == null ? 'Adicionar Xtream Codes' : 'Editar Xtream Codes',
      ['Nome', 'Servidor (ex.: http://servidor.com:8080)', 'Usuário', 'Senha'],
      initial: [s?.name ?? '', s?.server ?? '', s?.user ?? '', ''],
      obscure: [false, false, false, true],
    );
    if (r == null || r[1].isEmpty || r[2].isEmpty) return;
    final src = Source(
      id: s?.id ?? newId(),
      name: r[0].isEmpty ? 'Xtream' : r[0],
      type: 'xtream',
      server: r[1],
      user: r[2],
    );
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.name} carregada'),
          ),
        );
        setState(() {});
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao carregar "${s.name}": $e')),
        );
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
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    )) {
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
          ..write(
            '<meta charset="utf-8"><h2>Lista salva na TV! ✅</h2>'
            '<p>Volte para a TV e toque em "Usar" na lista.</p>',
          );
        await req.response.close();
        if (mounted) {
          setState(
            () => qrStatus = 'Lista "${src.name}" recebida pelo celular!',
          );
          await _activate(src);
        }
      } else {
        req.response
          ..headers.contentType = ContentType.html
          ..write('''
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Fsociedade — adicionar lista</title>
<body style="font-family:sans-serif;background:#D9E4EA;color:#10233B;padding:20px">
<h2>Adicionar lista ao Fsociedade</h2>
<form method="POST">
<p>Nome<br><input name="name" style="width:100%;padding:10px"></p>
<p>Tipo<br><select name="type" style="width:100%;padding:10px">
<option value="m3u">Link M3U</option><option value="xtream">Xtream Codes</option></select></p>
<p>Link M3U<br><input name="url" style="width:100%;padding:10px"></p>
<p>Servidor Xtream<br><input name="server" style="width:100%;padding:10px"></p>
<p>Usuário<br><input name="user" style="width:100%;padding:10px"></p>
<p>Senha<br><input name="pass" type="password" style="width:100%;padding:10px"></p>
<button style="width:100%;padding:14px;background:#16324F;color:#fff;border:0;font-size:18px">Salvar na TV</button>
</form></body>''');
        await req.response.close();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(backgroundColor: bg, title: const Text('Configurações')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Minhas listas',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilledButton.icon(
                autofocus: true,
                onPressed: () => _addM3u(),
                icon: const Icon(Icons.playlist_add),
                label: const Text('Adicionar lista M3U'),
              ),
              FilledButton.icon(
                onPressed: () => _addXtream(),
                icon: const Icon(Icons.key),
                label: const Text('Adicionar Xtream Codes'),
              ),
              FilledButton.icon(
                onPressed: _startQr,
                icon: const Icon(Icons.qr_code),
                label: const Text('Cadastrar pelo celular (QR)'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (sources.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Nenhuma lista cadastrada.'),
            ),
          for (final s in sources)
            ListTile(
              leading: Icon(s.type == 'xtream' ? Icons.key : Icons.link),
              title: Text(s.name),
              subtitle: Text(
                s.type == 'xtream' ? 'Xtream: ${s.server} • ${s.user}' : s.url,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => _activate(s),
                    child: const Text('Usar'),
                  ),
                  TextButton(
                    onPressed: () => _activate(s, force: true),
                    child: const Text('Atualizar'),
                  ),
                  TextButton(
                    onPressed: () =>
                        s.type == 'xtream' ? _addXtream(s) : _addM3u(s),
                    child: const Text('Editar'),
                  ),
                  TextButton(
                    onPressed: () async {
                      if (await confirm(
                        context,
                        'Apagar lista',
                        'Apagar "${s.name}"?',
                      )) {
                        await setSourcePassword(s, '');
                        prefs.remove('cache_${s.id}');
                        prefs.remove('cache2_${s.id}');
                        setState(() {
                          sources.remove(s);
                          saveSources(sources);
                        });
                      }
                    },
                    child: const Text(
                      'Apagar',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                  ),
                ],
              ),
            ),
          if (qrUrl.isNotEmpty) ...[
            const SizedBox(height: 20),
            Row(
              children: [
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(10),
                  child: QrImageView(data: qrUrl, size: 190),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Text(
                    '$qrStatus\n\n$qrUrl',
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ],
            ),
          ],
          const Divider(height: 48),
          const Text(
            'Prêmios e avaliações (TMDB / OMDb)',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text(
            'Com as chaves gratuitas, a tela de detalhes mostra prêmios/Oscar, nota do Rotten Tomatoes, IMDb e Metacritic, além de sinopse, capa e elenco quando a lista não traz. Sem chave, o app funciona normal só com os dados da lista.\n\n'
            'Chave TMDB grátis: crie conta em themoviedb.org, depois Ajustes > API e copie a chave (API Key).\n'
            'Chave OMDb grátis: em omdbapi.com/apikey.aspx escolha o plano FREE e confirme pelo e-mail.\n'
            'As chaves ficam salvas só neste aparelho, em armazenamento seguro.',
            style: TextStyle(color: muted, height: 1.4),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilledButton.icon(
                onPressed: () => _editApiKey('Chave TMDB', 'tmdb_api_key'),
                icon: const Icon(Icons.key),
                label: Text(
                  tmdbKeySet
                      ? 'Chave TMDB salva ✓ (trocar)'
                      : 'Colar chave TMDB',
                ),
              ),
              FilledButton.icon(
                onPressed: () => _editApiKey('Chave OMDb', 'omdb_api_key'),
                icon: const Icon(Icons.key),
                label: Text(
                  omdbKeySet
                      ? 'Chave OMDb salva ✓ (trocar)'
                      : 'Colar chave OMDb',
                ),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  if (await confirm(
                    context,
                    'Apagar chaves',
                    'Apagar as chaves TMDB e OMDb salvas neste aparelho?',
                  )) {
                    await setApiKey('tmdb_api_key', '');
                    await setApiKey('omdb_api_key', '');
                    await _loadKeyStatus();
                  }
                },
                icon: const Icon(Icons.key_off),
                label: const Text('Apagar chaves'),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  MetadataCache.clear();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Cache de prêmios/avaliações limpo'),
                    ),
                  );
                },
                icon: const Icon(Icons.cleaning_services),
                label: const Text('Limpar cache de avaliações'),
              ),
            ],
          ),
          const Divider(height: 48),
          const Text(
            'Perfis',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          ListTile(
            leading: const Icon(Icons.switch_account),
            title: const Text('Gerenciar perfis'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ProfilesPage()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.cleaning_services),
            title: const Text('Limpar cache e histórico deste perfil'),
            onTap: () async {
              if (await confirm(
                context,
                'Limpar',
                'Limpar cache das listas e histórico do perfil atual?',
              )) {
                for (final s in sources) {
                  prefs.remove('cache_${s.id}');
                  prefs.remove('cache2_${s.id}');
                }
                prefs.remove('hist_${AppState.pid}');
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Cache e histórico limpos')),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }
}

// ---------------- abertura com logo ----------------
class SplashPage extends StatefulWidget {
  const SplashPage({super.key});
  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  @override
  void initState() {
    super.initState();
    playerFullscreen.value = true; // logo em tela cheia, sem margem
    Timer(const Duration(milliseconds: 1800), () {
      if (!mounted) return;
      playerFullscreen.value = false;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const ProfilesPage()),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Image.asset(
          'assets/logo.png',
          width: MediaQuery.of(context).size.width * 0.72,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const Text(
            'Fsociedade',
            style: TextStyle(
              color: Colors.white,
              fontSize: 64,
              fontWeight: FontWeight.w900,
              letterSpacing: 2,
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------- app ----------------
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Fire TV Lite: cache de imagens enxuto
  PaintingBinding.instance.imageCache.maximumSize = 40;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 16 << 20;
  MediaKit.ensureInitialized();
  // Erro inesperado não fecha o app no Fire Stick: registra e segue.
  FlutterError.onError = (d) => FlutterError.presentError(d);
  prefs = await SharedPreferences.getInstance();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(
    MaterialApp(
      title: 'Fsociedade',
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
          TraversalDirection.up,
        ),
        SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(
          TraversalDirection.down,
        ),
        SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(
          TraversalDirection.left,
        ),
        SingleActivator(LogicalKeyboardKey.arrowRight): DirectionalFocusIntent(
          TraversalDirection.right,
        ),
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
      },
      debugShowCheckedModeBanner: false,
      // Fire TV: ordem lógica de foco e margem segura (overscan) em
      // todas as telas, exceto o player em tela cheia.
      builder: (context, child) {
        final content = FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: child ?? const SizedBox.shrink(),
        );
        // área segura consistente fora do player; no player, tela
        // cheia absoluta sem borda (playerFullscreen)
        return ValueListenableBuilder<bool>(
          valueListenable: playerFullscreen,
          builder: (_, fullscreen, __) => fullscreen
              ? content
              // gradiente azul acinzentado claro da referência
              : DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFF8FAEC2),
                        Color(0xFFD9E4EA),
                        Color(0xFFA9C0CF),
                      ],
                      stops: [0.0, 0.55, 1.0],
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    child: content,
                  ),
                ),
        );
      },
      theme: ThemeData.light().copyWith(
        visualDensity: VisualDensity.comfortable,
        textTheme: ThemeData.light().textTheme.copyWith(
              bodyMedium: const TextStyle(fontSize: 16, color: fg),
              bodyLarge: const TextStyle(fontSize: 18, color: fg),
              titleMedium: const TextStyle(fontSize: 18, color: fg),
              titleLarge: const TextStyle(color: fg),
              headlineMedium: const TextStyle(color: fg),
            ),
        iconTheme: const IconThemeData(color: fg),
        scaffoldBackgroundColor: Colors.transparent,
        focusColor: accent.withValues(alpha: 0.35),
        hoverColor: Colors.white24,
        colorScheme: const ColorScheme.light(
          primary: deep,
          onPrimary: Colors.white,
          surface: panel,
          onSurface: fg,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size(64, 52)),
            textStyle: const WidgetStatePropertyAll(
              TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            backgroundColor: const WidgetStatePropertyAll(accent),
            foregroundColor: const WidgetStatePropertyAll(ink),
            shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
              ),
            ),
            side: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? const BorderSide(color: deep, width: 3)
                  : BorderSide.none,
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size(64, 52)),
            textStyle: const WidgetStatePropertyAll(
              TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
              ),
            ),
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? accent
                  : Colors.transparent,
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused) ? ink : fg,
            ),
            side: WidgetStateProperty.resolveWith(
              (states) => BorderSide(
                color: states.contains(WidgetState.focused) ? accent : muted,
                width: states.contains(WidgetState.focused) ? 3 : 1,
              ),
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: ButtonStyle(
            shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
              ),
            ),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            ),
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused) ? accent : glass,
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused) ? ink : fg,
            ),
          ),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused) ? accent : glass,
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused) ? ink : fg,
            ),
          ),
        ),
        chipTheme: ChipThemeData(
          labelStyle: const TextStyle(fontSize: 16),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          backgroundColor: panel,
          selectedColor: accent,
          checkmarkColor: ink,
          side: WidgetStateBorderSide.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? const BorderSide(color: accent, width: 3)
                : const BorderSide(color: const Color(0x3310233B)),
          ),
        ),
        listTileTheme: ListTileThemeData(
          selectedTileColor: panel,
          selectedColor: fg,
          titleTextStyle: const TextStyle(fontSize: 18),
          subtitleTextStyle: const TextStyle(fontSize: 15, color: muted),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          minTileHeight: 60,
        ),
      ),
      home: const SplashPage(),
    ),
  );
}
