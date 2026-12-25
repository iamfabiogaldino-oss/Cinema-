// Cinemax — app de IPTV para TV (M3U + Xtream Codes)
// Etapas: player completo, filmes/séries, perfis, EPG e QR code local.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show compute, kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

// ---------------- contas + painel (Supabase) ----------------
// PREENCHA aqui depois de criar o projeto (guia em
// contas-painel/GUIA-CONTAS-PAINEL.md): URL do projeto e anon key
// (Settings > API). São públicas por design; a segurança é o RLS.
// NUNCA coloque a service_role key aqui. Vazio = modo local da v75,
// sem tela de conta e com a lista cadastrada na TV como antes.
const supabaseUrl = 'https://hmoqbjxomegfgmpqchte.supabase.co';
const supabaseAnonKey = 'sb_publishable_gnD2heZONdC61NBkT68Raw_BctXuI1H';
bool get remoteAccountsEnabled =>
    supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

// Cinemax — gradiente azul acinzentado claro da referência
// enviada pelo Fábio, com texto escuro auditado p/ contraste na TV.
// Player continua preto em tela cheia, sem borda.
const accent = Color(0xFFFFFFFF); // branco sólido: foco/ícones
const ink = Color(0xFF000000); // texto sobre branco, quando houver
const darkButton = Color(0xE605070D); // botão primário escuro

/// Tokens tipográficos Flutter (Home/Detalhes/barra superior):
/// visual leve e elegante p/ TV, sem extra-bold/black nem sombras
/// pesadas. A leitura sobre arte vem do scrim, não de contorno.
class AppType {
  static const heroTitleSize = 26.0;
  static const detailTitleSize = 25.0;
  static const rowTitleSize = 16.0;
  static const topNavSize = 13.0;
  static const metadataSize = 12.0;
  static const synopsisSize = 13.0;
  static const tabSize = 13.0;
  static const buttonSize = 14.0;
  static const secondaryButtonSize = 12.0;
  static const titleWeight = FontWeight.w600;
  static const rowTitleWeight = FontWeight.w600;
  static const metadataWeight = FontWeight.w400;
  static const synopsisWeight = FontWeight.w400;
  static const tabWeight = FontWeight.w500;
  static const tabSelectedWeight = FontWeight.w600;
  static const buttonWeight = FontWeight.w600;
  static const secondaryWeight = FontWeight.w500;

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
  static TextStyle overlayMetadata() => TextStyle(
        fontSize: metadataSize,
        fontWeight: metadataWeight,
        color: Colors.white.withValues(alpha: 0.78),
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

/// Tema único clean do Cinemax (sem seletor manual nem persistência
/// de tema): fundo #090b10, superfície #121620, texto #f4f6f9 e
/// secundário rgba(244,246,249,0.74) em todas as telas. O player é
/// sempre #000000, fora do tema.
class AppPalette {
  const AppPalette();
  final String id = 'clean';
  final String name = 'Cinemax';
  final bool isDark = true;
  final Color bgApp = const Color(0xFF090B10);
  final Color bgSurface = const Color(0xFF121620);
  final Color bgSidebar = const Color(0xF2090B10);
  final Color textPrimary = const Color(0xFFF4F6F9);
  final Color textMuted = const Color(0xBDF4F6F9); // alpha 0.74
  final Color deep = const Color(0xFF1B2233);
  final Color glass = const Color(0x26FFFFFF);
  final Color scrim = const Color(0xFF090B10);
  final List<Color> gradient = const [
    Color(0xFF090B10),
    Color(0xFF0D1018),
    Color(0xFF121620),
  ];
}

const palette = AppPalette();
final darkMode = ValueNotifier<bool>(true);
bool get isDark => true;

/// Som discreto ao navegar (clique do sistema), com opção de desligar
/// em Configurações. Limitado no tempo p/ segurar a seta não virar
/// metralhadora, e mudo nos primeiros instantes (autofoco da abertura).
DateTime _lastNavClick = DateTime.fromMillisecondsSinceEpoch(0);
final DateTime _appStartedAt = DateTime.now();
void navClick() {
  final now = DateTime.now();
  if (now.difference(_appStartedAt) < const Duration(milliseconds: 1500)) {
    return;
  }
  if (now.difference(_lastNavClick) < const Duration(milliseconds: 70)) {
    return;
  }
  _lastNavClick = now;
  try {
    if (prefs.getBool('nav_sound') ?? true) {
      SystemSound.play(SystemSoundType.click);
    }
  } catch (_) {}
}

// Variáveis globais do tema ativo. Trocam de uma vez, sem animação
// de tema: nada de tela roxa piscando ao sair de um conteúdo.
Color get bg => palette.bgApp;
Color get deep => palette.deep;

/// Superfícies estruturais sempre opacas: trilhas, Top 10,
/// Continuar assistindo, Configurações, diálogos e cards não
/// herdam transparência do overlay.
Color get panel => palette.bgSurface.withValues(alpha: 1);
Color get opaqueBg => palette.bgApp.withValues(alpha: 1);
Color get topNavBg => palette.bgSidebar;

/// Scrim do Hero/Detalhes: escuro em todos os temas, p/ texto
/// branco legível sobre arte clara ou escura.
const overlayScrim = Color(0xFF090B10);
Color get glass => palette.glass;
Color get muted => palette.textMuted;
Color get fg => palette.textPrimary;
Color get scrim => palette.scrim;
const tvSafeX = 40.0; // área segura lateral consistente (TV)

/// Cards enxutos p/ Fire TV Lite: pôster 2:3 visivelmente menor que
/// os 184x276 da v71 e Continuar/Ao vivo 16:9 sem exagero. O foco
/// continua legível pela borda amarela + escala leve.
const posterCardWidth = 132.0;
const posterCardHeight = 198.0;
const horizontalCardWidth = 232.0;
const horizontalCardHeight = 130.5;

/// Player em tela cheia absoluta: sem a margem segura global.
/// (A checagem de rota no builder do MaterialApp nunca enxergava a
/// rota do player, então a margem era aplicada e virava a borda
/// preta ao redor do vídeo relatada pelo Fábio.)
final playerFullscreen = ValueNotifier<bool>(false);

/// Rota do player no topo = tela cheia preta absoluta, decidida pela
/// própria navegação. Antes dependia só do sinal `playerFullscreen`
/// ligado no initState do player: se o aviso atrasasse/engolisse na
/// transição, o invólucro global (gradiente roxo + margem de 20x10
/// do builder do MaterialApp) aparecia como moldura azul/arroxeada
/// em volta do vídeo — e o mesmo invólucro emoldurava Home,
/// Home e telas internas. Agora: player/splash = preto sem
/// margem; resto = fundo do tema de ponta a ponta, sem margem.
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

/// true enquanto um vídeo reproduz: Home/recomendações/pré-cargas pausam
/// para não disputar CPU/rede com o player no Fire TV Lite.
final playerPlaying = ValueNotifier<bool>(false);

/// Trava única das transições do player. Impede abertura dupla pelo
/// mesmo OK (foco residual de Home/detalhes), reabertura imediata
/// após fechar e alternância player <-> ficha por eventos repetidos
/// do controle. Uma abertura por ação; fechar libera só após respiro.
class PlayerRouteGuard {
  static bool _open = false;
  static DateTime _lastTransition = DateTime.fromMillisecondsSinceEpoch(0);
  static bool get isOpen => _open;
  static bool get transitioning =>
      DateTime.now().difference(_lastTransition) <
      const Duration(milliseconds: 700);
  static bool tryAcquire() {
    if (_open || transitioning) return false;
    _open = true;
    _lastTransition = DateTime.now();
    return true;
  }

  static void markTransition() => _lastTransition = DateTime.now();
  static void keepOpenForReplacement() {
    _open = true;
    _lastTransition = DateTime.now();
  }

  static Future<void> releaseAfterClose() async {
    _lastTransition = DateTime.now();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    _open = false;
    _lastTransition = DateTime.now();
  }
}

/// Tela que ficou atrás do player: sem foco, sem ponteiro e sem
/// callbacks de D-pad enquanto a rota do player está no topo. O
/// HardwareKeyboard do player NÃO bloqueia o FocusManager: sem este
/// isolamento, o mesmo OK pausava/abria legenda e ativava o card ou
/// botão focado embaixo, empilhando detalhes de outro título.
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

/// Auditoria D-pad (Flutter, sem WebView): estado único de navegação
/// p/ diagnóstico e lock anti-rebote SÓ de transições de tela
/// (400ms). Setas entre cards não passam por este lock: deslocamento
/// rápido continua livre. Home usa matriz de zonas própria e retorna
/// handled (a travessia global não anda junto); detalhes/Home atrás
/// do player ficam ExcludeFocus; player tem foco+handler exclusivos.
class TvNav {
  static String screen = 'home';
  static String zone = 'hero';
  static int column = 0;
  static String lastKey = '-';
  static String element = '-';
  static DateTime _lastTransition = DateTime.fromMillisecondsSinceEpoch(0);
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

  /// Lock de transição (Select/Voltar que trocam de tela): true se
  /// pode seguir; repetições dentro de 400ms são rebote e caem.
  static bool tryTransition() {
    final now = DateTime.now();
    if (now.difference(_lastTransition) <
        const Duration(milliseconds: 400)) {
      return false;
    }
    _lastTransition = now;
    return true;
  }

  static bool isBack(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.escape ||
      k == LogicalKeyboardKey.backspace ||
      k == LogicalKeyboardKey.browserBack ||
      k == LogicalKeyboardKey.goBack;
  static bool isSelect(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.select ||
      k == LogicalKeyboardKey.enter ||
      k == LogicalKeyboardKey.numpadEnter ||
      k == LogicalKeyboardKey.gameButtonA;
}

/// Navigator global: permite encerrar o player e voltar à porta da
/// conta quando o plano vence/é revogado com vídeo aberto.
final appNavigatorKey = GlobalKey<NavigatorState>();


/// Modo seguro de estabilidade (Fire TV Lite): ligado automaticamente
/// após fechamentos rápidos repetidos. Reduz Home/rede/imagens sem
/// apagar lista, perfis ou progresso. Ver _initStabilityMode().
bool stabilitySafeMode = false;
Timer? _stabilityStableTimer;

void _initStabilityMode() {
  final now = DateTime.now().millisecondsSinceEpoch;
  final until = prefs.getInt('stability_safe_until') ?? 0;
  final lastStart = prefs.getInt('stability_last_start') ?? 0;
  final wasAlive = prefs.getBool('stability_session_alive') ?? false;
  var unstable = prefs.getInt('stability_unstable_starts') ?? 0;
  // Sessão anterior não chegou a ficar estável e reabriu rápido:
  // provável fechamento pelo sistema (memória), não saída normal.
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
  // Depois de 2 min navegando, a sessão é considerada estável.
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

/// Preferências do player/fluxo (Configurações > Player e fluxo).
/// Valores conservadores p/ Fire TV Lite; toda opção avançada tem
/// fallback seguro se o aparelho/stream não aceitar.
class PlayerSettings {
  static String get streamFormat =>
      prefs.getString('stream_format') ?? 'padrao'; // padrao|ts|hls
  static bool get autoCatalog => prefs.getBool('auto_catalog') ?? true;
  static int get epgDays => (prefs.getInt('epg_days') ?? 7).clamp(1, 14);
  static String get decoder =>
      prefs.getString('decoder') ?? 'hardware'; // hardware|software
  static int get bufferLimitMb =>
      (prefs.getInt('buffer_limit_mb') ?? 20).clamp(8, 32);
  static bool get audioHardware => prefs.getBool('audio_hardware') ?? true;
  static bool get pixelOpenGl => prefs.getBool('pixel_opengl') ?? false;
}

const secure = FlutterSecureStorage();

String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

/// Valida a URL da capa antes de montar a imagem: vazio, `null`,
/// protocolos estranhos (file:, data:, javascript:) e texto sem host
/// viram '' e o card mostra o fallback local com o nome — nunca a
/// capa do item anterior nem um espaço quebrado. `//host/...` ganha
/// https. Log só em debug, uma vez por URL recusada.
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

/// Arte promocional/ruim detectável pela URL: banner, marca d'água,
/// texto de áudio/qualidade ou dimensões claramente fora do slot.
/// A proporção real também é conferida ao carregar (ArtworkImage):
/// imagem comprida no pôster ou vertical no backdrop é descartada
/// e a próxima candidata limpa entra, sem borda azul nem distorção.
bool isBadArtworkUrl(String raw, {required bool backdrop}) {
  final url = validCoverUrl(raw);
  if (url.isEmpty) return true;
  final u = Uri.decodeComponent(url).toLowerCase();
  const promo = [
    'watermark',
    'marca-dagua',
    'marca_dagua',
    'promo',
    'banner',
    'dual-audio',
    'dual_audio',
    'dublado',
    'legendado',
    '1080p',
    '720p',
    'web-dl',
    'webdl',
    'bluray',
    'now-playing',
    'coming-soon',
  ];
  if (promo.any(u.contains)) return true;
  final dims = _dimsRe.firstMatch(u);
  if (dims != null) {
    final w = int.parse(dims.group(1)!);
    final h = int.parse(dims.group(2)!);
    if (w > 0 && h > 0) {
      final ratio = w / h;
      // pôster aceita quadrado de loja (corte cover) até paisagem leve;
      // backdrop exige paisagem de verdade.
      if (backdrop ? ratio < 1.25 : ratio > 1.35) return true;
    }
  }
  return false;
}

final _yearAnyRe = RegExp(r'\b(19|20)\d{2}\b');
final _ttRe = RegExp(r'\btt\d{5,}\b', caseSensitive: false);
final _dimsRe = RegExp(r'(?:^|[^0-9])(\d{2,4})x(\d{2,4})(?:[^0-9]|$)');
final _backdropHintRe = RegExp(
    r'(backdrop|landscape|wide|1280x720|1920x1080|780x439)',
    caseSensitive: false);

/// Título limpo p/ exibição + etiquetas discretas ([Dual], 4K...).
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
  if (audio != 'Áudio não informado') tags.add(audio);
  if (RegExp(r'\b(4K|UHD|2160P)\b', caseSensitive: false).hasMatch(raw)) {
    tags.add('4K');
  } else if (RegExp(r'\b(FHD|1080P)\b', caseSensitive: false).hasMatch(raw)) {
    tags.add('Full HD');
  }
  return tags.take(3).toList();
}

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
    this.added = 0,
    this.imdbId = '',
    this.backdrop = '',
  });
  final String name,
      group,
      url,
      logo,
      series,
      plot,
      rating,
      epgId,
      xtreamSeriesId,
      imdbId, // tt... quando a lista/Xtream informa (sem scraping)
      backdrop; // arte larga da lista, separada do pôster
  final Kind kind;
  final int season, episode;
  final int added; // unix (Xtream); 0 = lista não informa
  String get key => url.isNotEmpty ? url : 'series:$xtreamSeriesId';

  // Derivados memoizados: Item é imutável; antes contentId/título/
  // áudio/busca recalculavam dezenas de regex a cada card/build.
  late final String contentId = _computeContentId();
  late final String displayTitle = _computeDisplayTitle();
  late final String audioLabel = _computeAudioLabel();
  late final String searchText = seriesKey(series.isEmpty || series == name
      ? '$name $group'
      : '$name $series $group');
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
    final dub = has(['dublado', 'dublada', 'dub', 'nacional']);
    final leg = has(['legendado', 'legendada', 'leg', 'original']);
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

  Item withArtwork({String? logo, String? backdrop}) => Item(
        name: name,
        group: group,
        url: url,
        logo: logo ?? this.logo,
        kind: kind,
        series: series,
        season: season,
        episode: episode,
        plot: plot,
        rating: rating,
        epgId: epgId,
        xtreamSeriesId: xtreamSeriesId,
        added: added,
        imdbId: imdbId,
        backdrop: backdrop ?? this.backdrop,
      );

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
        'ad': added,
        'im': imdbId,
        'bd': backdrop,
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
        added: (j['ad'] as num?)?.toInt() ?? 0,
        imdbId: '${j['im'] ?? ''}',
        backdrop: '${j['bd'] ?? ''}',
      );

  /// IMDb ID do catálogo: campo próprio ou tt... citado no nome.
  /// Nunca é raspado do HTML do IMDb.
  String get catalogImdbId {
    final direct = imdbId.trim().toLowerCase();
    if (RegExp(r'^tt\d{5,}$').hasMatch(direct)) return direct;
    return RegExp(r'\btt\d{5,}\b', caseSensitive: false)
            .firstMatch('$name $plot')
            ?.group(0)
            ?.toLowerCase() ??
        '';
  }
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
        id: '${j['id'] ?? newId()}',
        name: '${j['name'] ?? 'Lista'}',
        type: '${j['type'] ?? 'm3u'}',
        url: '${j['url'] ?? ''}',
        server: '${j['server'] ?? ''}',
        user: '${j['user'] ?? ''}',
      );
}

class Profile {
  Profile({required this.id, required this.name, required this.color});
  final String id, name;
  final int color;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'color': color};
  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        id: '${j['id'] ?? newId()}',
        name: '${j['name'] ?? 'Perfil'}',
        color: (j['color'] as num?)?.toInt() ?? 0xFFFFFFFF,
      );
}

// ---------------- armazenamento ----------------
List<Source> loadSources() {
  try {
    final raw = prefs.getString('sources');
    if (raw != null) {
      final data = jsonDecode(raw);
      if (data is List) {
        return [
          for (final j in data)
            if (j is Map) Source.fromJson(j.cast<String, dynamic>()),
        ];
      }
    }
  } catch (_) {
    // não apaga cadastro: segue vazio nesta abertura, sem crash loop
    return [];
  }
  final old = prefs.getStringList('lists') ?? [];
  final migrated = [
    for (final e in old)
      Source(
        id: newId(),
        name: e.split('	').first,
        type: 'm3u',
        url: e.split('	').last,
      ),
  ];
  if (migrated.isNotEmpty) saveSources(migrated);
  return migrated;
}

void saveSources(List<Source> s) =>
    prefs.setString('sources', jsonEncode([for (final e in s) e.toJson()]));

List<Profile> loadProfiles() {
  try {
    final raw = prefs.getString('profiles');
    if (raw == null) return [];
    final data = jsonDecode(raw);
    if (data is! List) return [];
    return [
      for (final j in data)
        if (j is Map) Profile.fromJson(j.cast<String, dynamic>()),
    ];
  } catch (_) {
    return [];
  }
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

// ---------------- enriquecimento automático (sem chave) ----------------
// Capas, backdrop, sinopse, ano, nota e gêneros são completados sozinhos,
// sem configuração e sem API key: fontes públicas sem chave (iTunes BR,
// TVmaze e Wikipédia PT-BR) + dados da própria lista. TMDB/OMDb só entram
// se o usuário já tiver colado chaves próprias em Configurações (opcional,
// p/ prêmios/Rotten Tomatoes) — nenhuma chave é inventada ou embutida.
// Merge só em campo vazio: dado da lista nunca é sobrescrito. Cache local
// com TTL (30 dias achado / 7 dias não achado) p/ não repetir consultas.
bool isTmdbImageUrl(String? raw) {
  final uri = Uri.tryParse((raw ?? '').trim());
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host == 'image.tmdb.org' &&
      uri.path.startsWith('/t/p/');
}

/// Reduz a arte TMDB já em cache (w500/w1280/original) p/ o slot real:
/// pôster de card w342, backdrop de Hero/detalhes w780. URL da lista
/// não é reescrita (servidor desconhecido); o decode é limitado no
/// ArtworkImage. Isso corta download e memória no Fire TV Lite.
String optimizedArtworkUrl(String raw, {required bool backdrop}) {
  final url = validCoverUrl(raw);
  if (!isTmdbImageUrl(url)) return url;
  return url.replaceFirst(
    RegExp(r'/t/p/(?:w\d+|original)/'),
    backdrop ? '/t/p/w780/' : '/t/p/w342/',
  );
}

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
    this.altBackdrops = const [],
    this.imdbId = '',
    this.rating = '',
    this.source = '',
    this.tmdbId = 0,
    this.tmdbType = '',
    this.tmdbTrendRank = 0,
    this.episodeStills = const {},
  });
  bool found;
  String awards, rottenTomatoes, imdb, metacritic, tmdbRating;
  String plot, poster, cast, director, year, genres, backdrop;
  double popularity;
  List<String> altPosters;
  List<String> altBackdrops;
  String imdbId; // resolvido por catálogo/TMDb/OMDb/TVmaze, em cache
  String rating; // nota genérica 0-10 (fontes públicas sem chave)
  String source; // de onde veio o enriquecimento (transparência)
  int tmdbId; // id TMDB resolvido (0 = ainda não resolvido)
  String tmdbType; // movie|tv
  int tmdbTrendRank; // posição em trending TMDB (0 = fora)
  Map<String, String> episodeStills; // 'SxE' -> still TMDB 16:9

  bool get hasTmdbArtwork => isTmdbImageUrl(poster) || isTmdbImageUrl(backdrop);

  /// O MetaInfo guarda só arte TMDB. A capa da lista fica preservada
  /// separadamente em Item.logo/Item.backdrop e entra como fallback
  /// imediato nos candidatos; sanitizar o cache nunca apaga a lista.
  /// Arte iTunes/TVmaze/Wikipédia/OMDb não entra no visual.
  void sanitizeArtworkToTmdb() {
    // Teto duro de cache: sinopse/elenco/stills não incham prefs/RAM.
    if (plot.length > 600) plot = plot.substring(0, 600);
    if (cast.length > 300) cast = cast.substring(0, 300);
    if (altPosters.length > 4) altPosters = altPosters.take(4).toList();
    if (altBackdrops.length > 3) altBackdrops = altBackdrops.take(3).toList();
    if (episodeStills.length > 24) {
      episodeStills = Map.fromEntries(episodeStills.entries.take(24));
    }
    if (!isTmdbImageUrl(poster)) poster = '';
    if (!isTmdbImageUrl(backdrop)) backdrop = '';
    altPosters = altPosters.where(isTmdbImageUrl).toList();
    altBackdrops = altBackdrops.where(isTmdbImageUrl).toList();
    episodeStills = {
      for (final e in episodeStills.entries)
        if (isTmdbImageUrl(e.value)) e.key: e.value,
    };
  }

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
      : (imdb.isNotEmpty
          ? '⭐ ${imdb.split('/').first}'
          : (rating.isNotEmpty ? '⭐ $rating' : ''));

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
        'altbd': altBackdrops,
        'imid': imdbId,
        'ra': rating,
        'src': source,
        'tid': tmdbId,
        'tt': tmdbType,
        'trank': tmdbTrendRank,
        'stills': episodeStills,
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
        altBackdrops: [
          for (final e in (j['altbd'] as List?) ?? const []) '$e',
        ],
        imdbId: '${j['imid'] ?? ''}',
        rating: '${j['ra'] ?? ''}',
        source: '${j['src'] ?? ''}',
        tmdbId: (j['tid'] as num?)?.toInt() ?? 0,
        tmdbType: '${j['tt'] ?? ''}',
        tmdbTrendRank: (j['trank'] as num?)?.toInt() ?? 0,
        episodeStills: {
          for (final e in ((j['stills'] as Map?) ?? const {}).entries)
            '${e.key}': '${e.value}',
        },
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
  static final _byTitleKind = <String, MetaInfo>{};
  static Timer? _saveTimer;

  static Map<String, _MetaEntry> get _map {
    if (_cache != null) return _cache!;
    _cache = {};
    try {
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.length > 2 * 1024 * 1024) {
        prefs.remove(_prefsKey); // só cache derivado gigante
      } else if (raw != null) {
        final entries = (jsonDecode(raw) as Map).entries.toList()
          ..sort((a, b) => (((b.value as Map)['ts'] ?? 0) as int)
              .compareTo(((a.value as Map)['ts'] ?? 0) as int));
        for (final e in entries.take(180)) {
          final v = e.value as Map;
          final entry = _MetaEntry(
            (v['ts'] ?? 0) as int,
            '${v['ik'] ?? ''}',
            '${v['tr'] ?? ''}',
            MetaInfo.fromJson((v['m'] ?? {}) as Map<String, dynamic>),
          );
          entry.meta.sanitizeArtworkToTmdb();
          _cache![e.key] = entry;
          if (entry.itemKey.isNotEmpty && entry.meta.found) {
            _byItemKey[entry.itemKey] = entry.meta;
          }
          if (entry.meta.found) _byTitleKind[e.key] = entry.meta;
        }
      }
    } catch (_) {
      _cache = {};
      prefs.remove(_prefsKey); // corrompido: não tenta a cada abertura
    }
    return _cache!;
  }

  static MetaInfo? forItem(Item it) {
    final direct = _byItemKey[it.key];
    if (direct != null) return direct;
    if (it.kind == Kind.live) return null;
    return _byTitleKind[it.metaCacheKey] ??
        _byTitleKind['${it.kind.index}|${seriesKey(it.titleYear.$1)}|'];
  }

  static void remember(String cacheKey, Item it, MetaInfo meta,
      {String tried = 'tmdb2'}) {
    meta.sanitizeArtworkToTmdb();
    final old = _map[cacheKey];
    final mergedTried = <String>{
      ...?old?.tried.split(','),
      ...tried.split(','),
    }.where((t) => t.isNotEmpty).join(',');
    _map[cacheKey] = _MetaEntry(
      DateTime.now().millisecondsSinceEpoch,
      it.key,
      mergedTried,
      meta,
    );
    if (meta.found) {
      _byItemKey[it.key] = meta;
      _byTitleKind[cacheKey] = meta;
    }
    _save();
  }

  /// Chave TMDB salva/trocada: invalida só a marca de tentativa TMDB,
  /// sem apagar catálogo nem metadados. A próxima abertura de detalhe
  /// e a fila da Home buscam de novo e substituem a arte pela do TMDB.
  static void invalidateTmdbAttempts() {
    for (final e in _map.entries.toList()) {
      final tried = e.value.tried
          .split(',')
          .where((t) => t.isNotEmpty && t != 'tmdb' && t != 'tmdb2')
          .join(',');
      _map[e.key] =
          _MetaEntry(e.value.ts, e.value.itemKey, tried, e.value.meta);
    }
    _save();
    metaVersion.value++;
  }

  static void _save() {
    // Não serializa/grava o cache inteiro a cada título enriquecido:
    // isso disputava CPU com a navegação e causava engasgos no Lite.
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 15), _saveNow);
  }

  static void _saveNow() {
    try {
      // teto de 300 títulos: remove os mais antigos
      if (_map.length > 180) {
        final keys = _map.keys.toList()
          ..sort((a, b) => _map[a]!.ts.compareTo(_map[b]!.ts));
        for (final k in keys.take(_map.length - 180)) {
          _byItemKey.remove(_map[k]!.itemKey);
          _byTitleKind.remove(k);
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
    _saveTimer?.cancel();
    _cache = {};
    _byItemKey.clear();
    _byTitleKind.clear();
    prefs.remove(_prefsKey);
    metaVersion.value++;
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
  static final _searchTextCache = <String, String>{};
  static String searchTextFor(Item it) {
    final m = _byItemKey[it.key];
    if (m == null || !m.found) return '';
    return _searchTextCache.putIfAbsent(
        it.key, () => seriesKey('${m.cast} ${m.director} ${m.genres}'));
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

final _apiKeyCache = <String, String>{};
Future<String> apiKey(String name) async {
  final hit = _apiKeyCache[name];
  if (hit != null) return hit;
  try {
    final v = (await secure.read(key: name) ?? '').trim();
    _apiKeyCache[name] = v;
    return v;
  } catch (_) {
    return '';
  }
}

Future<void> setApiKey(String name, String value) async {
  _apiKeyCache.remove(name);
  try {
    if (value.trim().isEmpty) {
      await secure.delete(key: name);
    } else {
      await secure.write(key: name, value: value.trim());
    }
  } catch (_) {}
}

/// Título limpo + ano extraídos do nome vindo da lista.
(String, String) cleanTitleYear(Item it) => it.titleYear;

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

Future<dynamic> _getJsonAny(
  Uri uri, {
  Duration timeout = const Duration(seconds: 8),
  Map<String, String> headers = const {},
}) async {
  try {
    final res = await http.get(uri, headers: {
      'User-Agent': 'Cinemax/3.0 (app de TV; enriquecimento de capas)',
      'Accept': 'application/json',
      ...headers,
    }).timeout(timeout);
    if (res.statusCode != 200) return null;
    return jsonDecode(utf8.decode(res.bodyBytes));
  } catch (_) {
    return null;
  }
}

Future<Map<String, dynamic>?> _getJson(Uri uri) async {
  final data = await _getJsonAny(uri);
  return data is Map<String, dynamic> ? data : null;
}

/// TMDB aceita a chave curta v3 (`api_key`) e o token longo de
/// leitura (Bearer). A credencial fica só no aparelho; nada é
/// embutido no código/repositório e nenhum proxy é necessário.
bool tmdbCredentialIsBearer(String credential) {
  final v = credential.trim();
  return v.length > 80 || v.startsWith('eyJ');
}

Future<Map<String, dynamic>?> _tmdbGet(
  String credential,
  String path, [
  Map<String, String> params = const {},
]) async {
  final bearer = tmdbCredentialIsBearer(credential);
  final data = await _getJsonAny(
    Uri.https('api.themoviedb.org', path, {
      ...params,
      if (!bearer) 'api_key': credential.trim(),
    }),
    headers:
        bearer ? {'Authorization': 'Bearer ${credential.trim()}'} : const {},
  );
  return data is Map<String, dynamic> ? data : null;
}

enum TmdbKeyStatus { valid, invalid, unreachable }

Future<TmdbKeyStatus> validateTmdbCredential(String credential) async {
  final v = credential.trim();
  if (v.isEmpty) return TmdbKeyStatus.invalid;
  try {
    final bearer = tmdbCredentialIsBearer(v);
    final uri = Uri.https('api.themoviedb.org', '/3/authentication', {
      if (!bearer) 'api_key': v,
    });
    final res = await http.get(uri, headers: {
      'Accept': 'application/json',
      if (bearer) 'Authorization': 'Bearer $v',
    }).timeout(const Duration(seconds: 8));
    if (res.statusCode == 200) return TmdbKeyStatus.valid;
    if (res.statusCode == 401 || res.statusCode == 403) {
      return TmdbKeyStatus.invalid;
    }
    return TmdbKeyStatus.unreachable;
  } catch (_) {
    return TmdbKeyStatus.unreachable;
  }
}

/// Pontua o casamento título/ano entre a lista e a fonte pública.
/// Abaixo de 3 não casa: melhor sem capa do que capa de outro título.
double _matchScore(
    String wantTitle, String wantYear, String candTitle, String candYear) {
  final want = seriesKey(wantTitle);
  final cand = seriesKey(candTitle);
  if (want.isEmpty || cand.isEmpty) return 0;
  var sc = 0.0;
  if (cand == want) {
    sc += 4;
  } else if (cand.contains(want) || want.contains(cand)) {
    sc += 2.5;
  } else {
    final wt = want.split(' ').where((t) => t.length > 2).toSet();
    final ct = cand.split(' ').where((t) => t.length > 2).toSet();
    if (wt.isNotEmpty) sc += 3 * wt.intersection(ct).length / wt.length;
  }
  if (wantYear.isNotEmpty && candYear == wantYear) sc += 2;
  if (wantYear.isNotEmpty &&
      candYear.isNotEmpty &&
      candYear != wantYear &&
      sc < 5) {
    sc -= 1.5; // mesmo nome, outro ano: provavelmente outro título
  }
  return sc;
}

String _stripHtml(String raw) => raw
    .replaceAll(RegExp(r'<[^>]+>'), ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll(_spaceRe, ' ')
    .trim();

const _genrePt = <String, String>{
  'action': 'Ação',
  'adventure': 'Aventura',
  'animation': 'Animação',
  'comedy': 'Comédia',
  'crime': 'Crime',
  'documentary': 'Documentário',
  'drama': 'Drama',
  'family': 'Família',
  'fantasy': 'Fantasia',
  'history': 'História',
  'horror': 'Terror',
  'music': 'Música',
  'mystery': 'Mistério',
  'romance': 'Romance',
  'science-fiction': 'Ficção',
  'thriller': 'Suspense',
  'war': 'Guerra',
  'western': 'Faroeste',
  'children': 'Infantil',
  'anime': 'Anime',
  'sports': 'Esporte',
};

String _genresPt(Iterable<String> raw) => [
      for (final g in raw.take(3))
        _genrePt[seriesKey(g).replaceAll(' ', '-')] ?? g,
    ].where((g) => g.isNotEmpty).join(' • ');

/// iTunes BR (público, sem chave): capa, sinopse PT-BR, ano e gênero.
Future<MetaInfo?> _fetchItunes(Item it, String title, String year) async {
  final isSeries = it.kind == Kind.series;
  final data = await _getJson(
    Uri.https('itunes.apple.com', '/search', {
      'term': title,
      'country': 'BR',
      'lang': 'pt_br',
      'media': isSeries ? 'tvShow' : 'movie',
      'entity': isSeries ? 'tvSeason' : 'movie',
      'limit': '6',
    }),
  );
  final results = (data?['results'] as List?) ?? const [];
  Map? best;
  var bestScore = 0.0;
  for (final r in results) {
    if (r is! Map) continue;
    final name = _na(r['trackName'] ?? r['collectionName']);
    final date = _na(r['releaseDate']);
    final sc = _matchScore(
        title, year, name, date.length >= 4 ? date.substring(0, 4) : '');
    if (sc > bestScore) {
      bestScore = sc;
      best = r;
    }
  }
  if (best == null || bestScore < 3) return null;
  final meta = MetaInfo(found: true, source: 'iTunes BR');
  var art = _na(best['artworkUrl100']);
  if (art.isNotEmpty) {
    art = art.replaceAll('100x100', '300x300');
    meta.poster = art;
  }
  meta.plot = _na(best['longDescription'] ?? best['description']);
  final date = _na(best['releaseDate']);
  if (date.length >= 4) meta.year = date.substring(0, 4);
  meta.genres = _na(best['primaryGenreName']);
  meta.director = _na(best['artistName']);
  return meta;
}

/// TVmaze (público, sem chave): séries — capa, nota, gêneros e ano.
/// Com IMDb ID do catálogo, cruza direto pelo ID (lookup oficial da
/// API, sem scraping); sem ID, título limpo + ano.
Future<MetaInfo?> _fetchTvmaze(Item it, String title, String year) async {
  if (it.kind != Kind.series) return null;
  Map? best;
  final imdbId = it.catalogImdbId;
  if (imdbId.isNotEmpty) {
    final found = await _getJson(
      Uri.https('api.tvmaze.com', '/lookup/shows', {'imdb': imdbId}),
    );
    if (found != null && _na(found['name']).isNotEmpty) best = found;
  }
  if (best == null) {
    final data = await _getJsonAny(
      Uri.https('api.tvmaze.com', '/search/shows', {'q': title}),
      timeout: const Duration(seconds: 8),
    );
    if (data is! List) return null;
    var bestScore = 0.0;
    for (final r in data.take(6)) {
      if (r is! Map || r['show'] is! Map) continue;
      final show = r['show'] as Map;
      final premiered = _na(show['premiered']);
      final sc = _matchScore(title, year, _na(show['name']),
          premiered.length >= 4 ? premiered.substring(0, 4) : '');
      if (sc > bestScore) {
        bestScore = sc;
        best = show;
      }
    }
    if (best == null || bestScore < 3) return null;
  }
  final meta = MetaInfo(found: true, source: 'TVmaze');
  final image = (best['image'] as Map?) ?? const {};
  meta.poster = _na(image['medium'] ?? image['original']);
  final premiered = _na(best['premiered']);
  if (premiered.length >= 4) meta.year = premiered.substring(0, 4);
  meta.genres = _genresPt([
    for (final g in (best['genres'] as List?) ?? const []) '$g',
  ]);
  meta.imdbId = _na(((best['externals'] as Map?) ?? const {})['imdb']);
  final avg = ((best['rating'] as Map?)?['average'] as num?)?.toDouble();
  if (avg != null && avg > 0) meta.rating = avg.toStringAsFixed(1);
  meta.plot = _stripHtml(_na(best['summary']));
  return meta;
}

/// Wikipédia PT-BR (pública, sem chave): sinopse em português e imagem
/// (backdrop/capa). Só casa se o título da página bater com o da lista.
Future<MetaInfo?> _fetchWikipedia(Item it, String title, String year) async {
  final hint = it.kind == Kind.series ? 'série' : 'filme';
  final data = await _getJson(
    Uri.https('pt.wikipedia.org', '/w/api.php', {
      'action': 'query',
      'generator': 'search',
      'gsrsearch': '$title $hint${year.isNotEmpty ? ' $year' : ''}',
      'gsrlimit': '5',
      'prop': 'pageimages|extracts',
      'exintro': '1',
      'explaintext': '1',
      'exsentences': '3',
      'piprop': 'thumbnail',
      'pithumbsize': '500',
      'format': 'json',
      'formatversion': '2',
    }),
  );
  final pages = ((data?['query'] as Map?)?['pages'] as List?) ?? const [];
  Map? best;
  var bestScore = 0.0;
  for (final pg in pages) {
    if (pg is! Map) continue;
    final pageTitle = _na(pg['title']).replaceAll(RegExp(r'\([^)]*\)'), '');
    var sc = _matchScore(title, '', pageTitle, '');
    final extract = _na(pg['extract']);
    if (year.isNotEmpty && extract.contains(year)) sc += 1;
    if (sc > bestScore) {
      bestScore = sc;
      best = pg;
    }
  }
  if (best == null || bestScore < 3) return null;
  final meta = MetaInfo(found: true, source: 'Wikipédia PT-BR');
  meta.plot = _na(best['extract']);
  final thumbMap = (best['thumbnail'] as Map?) ?? const {};
  final art = _na(thumbMap['source']);
  final aw = (thumbMap['width'] as num?)?.toDouble() ?? 0;
  final ah = (thumbMap['height'] as num?)?.toDouble() ?? 0;
  // proporção real decide o slot: paisagem vira backdrop, retrato
  // vira pôster; nunca força imagem comprida no lugar errado.
  if (art.isNotEmpty && aw > 0 && ah > 0) {
    if (aw / ah >= 1.25) {
      meta.backdrop = art;
      meta.altBackdrops = [art];
    } else if (aw / ah <= 1.05) {
      meta.poster = art;
      meta.altPosters = [art];
    }
  }
  return meta;
}

/// Merge só em campo vazio — nunca sobrescreve o que já existe
/// (nem dado da lista, nem fonte anterior melhor).
void _mergeMeta(MetaInfo dst, MetaInfo? src, {bool preferTmdbArtwork = false}) {
  if (src == null) return;
  dst.found = dst.found || src.found;
  if (dst.awards.isEmpty) dst.awards = src.awards;
  if (dst.rottenTomatoes.isEmpty) dst.rottenTomatoes = src.rottenTomatoes;
  if (dst.imdb.isEmpty) dst.imdb = src.imdb;
  if (dst.metacritic.isEmpty) dst.metacritic = src.metacritic;
  if (dst.tmdbRating.isEmpty) dst.tmdbRating = src.tmdbRating;
  if (dst.rating.isEmpty) dst.rating = src.rating;
  if (dst.plot.isEmpty) dst.plot = src.plot;
  // MetaInfo: somente TMDB. A lista não passa por aqui; ela fica em
  // Item.logo/backdrop e é o fallback imediato se o TMDB falhar.
  // iTunes/TVmaze/Wikipédia/OMDb não fornecem arte visual.
  if (isTmdbImageUrl(src.poster) &&
      (preferTmdbArtwork || !isTmdbImageUrl(dst.poster))) {
    dst.poster = src.poster;
  }
  if (isTmdbImageUrl(src.backdrop) &&
      (preferTmdbArtwork || !isTmdbImageUrl(dst.backdrop))) {
    dst.backdrop = src.backdrop;
  }
  if (!isTmdbImageUrl(dst.poster)) dst.poster = '';
  if (!isTmdbImageUrl(dst.backdrop)) dst.backdrop = '';
  if (dst.imdbId.isEmpty) dst.imdbId = src.imdbId;
  if (dst.cast.isEmpty) dst.cast = src.cast;
  if (dst.director.isEmpty) dst.director = src.director;
  if (dst.year.isEmpty) dst.year = src.year;
  if (dst.genres.isEmpty) dst.genres = src.genres;
  if (src.popularity > 0 &&
      (preferTmdbArtwork || dst.popularity == 0 || src.tmdbId > 0)) {
    dst.popularity = src.popularity;
  }
  if (src.tmdbId > 0) {
    dst.tmdbId = src.tmdbId;
    dst.tmdbType = src.tmdbType;
  }
  if (src.tmdbTrendRank > 0) dst.tmdbTrendRank = src.tmdbTrendRank;
  if (src.episodeStills.isNotEmpty) {
    dst.episodeStills = {...dst.episodeStills, ...src.episodeStills};
  }
  if (dst.source.isEmpty || preferTmdbArtwork) dst.source = src.source;
  final alts = {...dst.altPosters, ...src.altPosters}.where(isTmdbImageUrl);
  dst.altPosters = alts.take(3).toList();
  final altBds =
      {...dst.altBackdrops, ...src.altBackdrops}.where(isTmdbImageUrl);
  dst.altBackdrops = altBds.take(3).toList();
  dst.sanitizeArtworkToTmdb();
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
  // IMDb ID do catálogo manda: /find/{tt...} oficial do TMDb.
  final imdbId = it.catalogImdbId;
  List results = const [];
  if (imdbId.isNotEmpty) {
    final found = await _tmdbGet(key, '/3/find/$imdbId', {
      'external_source': 'imdb_id',
      'language': 'pt-BR',
    });
    results = (found?[isSeries ? 'tv_results' : 'movie_results'] as List?) ??
        const [];
  }
  if (results.isEmpty) {
    final search =
        await _tmdbGet(key, '/3/search/${isSeries ? 'tv' : 'movie'}', {
      'query': title,
      'language': 'pt-BR',
      if (year.isNotEmpty) (isSeries ? 'first_air_date_year' : 'year'): year,
    });
    results = (search?['results'] as List?) ?? const [];
  }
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
  // Sem correspondência confiável, não usa arte de outro título:
  // o card mantém o pôster da lista.
  final bestNames = [
    best['title'],
    best['name'],
    best['original_title'],
    best['original_name'],
  ].whereType<Object>().map((n) => seriesKey('$n')).toSet();
  final bestDate = '${best['release_date'] ?? best['first_air_date'] ?? ''}';
  final exactTitle = bestNames.contains(want);
  final containedTitle =
      bestNames.any((n) => n.contains(want) || want.contains(n));
  if (!exactTitle &&
      !(containedTitle && (year.isEmpty || bestDate.startsWith(year)))) {
    return null;
  }
  if (year.isNotEmpty &&
      bestDate.length >= 4 &&
      !bestDate.startsWith(year) &&
      !exactTitle) {
    return null;
  }
  final id = best['id'];
  final append = [
    'credits',
    'images',
    'external_ids',
    if (isSeries && it.season > 0) 'season/${it.season}',
  ].join(',');
  final details = await _tmdbGet(key, '/3/${isSeries ? 'tv' : 'movie'}/$id', {
    'language': 'pt-BR',
    'append_to_response': append,
    'include_image_language': 'pt,null,en',
  });
  final d = details ?? best;
  final meta = MetaInfo(found: true, source: 'TMDb');
  meta.tmdbId = (d['id'] as num?)?.toInt() ?? (id as num?)?.toInt() ?? 0;
  meta.tmdbType = isSeries ? 'tv' : 'movie';
  meta.imdbId = _na(((d['external_ids'] as Map?) ?? const {})['imdb_id']);
  if (meta.imdbId.isEmpty) meta.imdbId = _na(d['imdb_id']);
  meta.plot = _na(d['overview']);
  final posterPath = _na(d['poster_path']);
  if (posterPath.isNotEmpty) {
    meta.poster = 'https://image.tmdb.org/t/p/w342$posterPath';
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
  List<String> arts(String kind, String size) => [
        for (final im in ((images[kind] as List?) ?? const []).take(3))
          if (im is Map && _na(im['file_path']).isNotEmpty)
            'https://image.tmdb.org/t/p/$size${_na(im['file_path'])}',
      ];
  // pôster e backdrop separados: nunca mistura os slots
  meta.altPosters = {...arts('posters', 'w342'), meta.poster}
      .where((u) => u.isNotEmpty)
      .take(3)
      .toList();
  meta.altBackdrops = {...arts('backdrops', 'w780'), meta.backdrop}
      .where((u) => u.isNotEmpty)
      .take(3)
      .toList();
  if (isSeries && it.season > 0) {
    final seasonData = (d['season/${it.season}'] as Map?) ?? const {};
    final eps = (seasonData['episodes'] as List?) ?? const [];
    meta.episodeStills = {
      for (final ep in eps)
        if (ep is Map &&
            (ep['episode_number'] as num?) != null &&
            _na(ep['still_path']).isNotEmpty)
          '${it.season}x${(ep['episode_number'] as num).toInt()}':
              'https://image.tmdb.org/t/p/w500${_na(ep['still_path'])}',
    };
  }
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
  Map<String, dynamic>? data;
  final imdbId = it.catalogImdbId;
  if (imdbId.isNotEmpty) {
    data = await _getJson(Uri.https('www.omdbapi.com', '/', {
      'apikey': key,
      'i': imdbId,
      'plot': 'short',
    }));
    if (data != null && data['Response'] != 'True') data = null;
  }
  data ??= await query(title, year);
  if (data == null || data['Response'] != 'True') {
    if (year.isNotEmpty) data = await query(title, '');
  }
  if (data == null || data['Response'] != 'True') return null;
  final meta = MetaInfo(found: true, source: 'OMDb');
  meta.imdbId = _na(data['imdbID']);
  meta.awards = translateAwards(_na(data['Awards']));
  meta.plot = _na(data['Plot']);
  // Poster do OMDb não é usado: visual = TMDB ou capa da lista.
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

/// O que ainda falta neste título. Pôster/backdrop contam como
/// presentes quando vêm do TMDB OU da lista: a capa da lista aparece
/// na hora e não força enriquecimento repetido só porque o TMDB não
/// casou. O TMDB confiável, quando chega, substitui/melhorar a arte.
bool _metaNeeds(Item it, MetaInfo? meta) {
  final listPoster = !isBadArtworkUrl(it.logo, backdrop: false);
  final listBackdrop = !isBadArtworkUrl(it.backdrop, backdrop: true) ||
      _backdropHintRe.hasMatch(it.logo) &&
          !isBadArtworkUrl(it.logo, backdrop: true);
  final hasPoster = isTmdbImageUrl(meta?.poster) || listPoster;
  final hasBackdrop = isTmdbImageUrl(meta?.backdrop) ||
      (it.kind == Kind.series &&
          it.episode > 0 &&
          isTmdbImageUrl(meta?.episodeStills['${it.season}x${it.episode}'])) ||
      listBackdrop;
  final hasCover = hasPoster && hasBackdrop;
  final hasPlot = it.plot.isNotEmpty || (meta?.plot.isNotEmpty ?? false);
  final hasYear = RegExp(r'\b(19|20)\d{2}\b').hasMatch(it.name) ||
      (meta?.year.isNotEmpty ?? false);
  final hasGenres = meta?.genres.isNotEmpty ?? false;
  final hasRating = it.rating.isNotEmpty ||
      (meta?.rating.isNotEmpty ?? false) ||
      (meta?.tmdbRating.isNotEmpty ?? false) ||
      (meta?.imdb.isNotEmpty ?? false);
  return !(hasCover && hasPlot && hasYear && hasGenres && hasRating);
}

/// Enriquece o título sem travar a UI: cache com TTL, TMDB primeiro
/// quando há chave (correspondência confiável substitui a capa da
/// lista no visual), fontes públicas só para o que ainda falta e
/// uma de cada vez. Sem TMDB/sem casamento, a capa da lista continua.
/// Falha de rede nunca apaga catálogo nem capa.
Future<MetaInfo?> fetchMeta(Item it, {bool forceTmdb = false}) {
  if (it.kind == Kind.live) return Future.value(null);
  final (title, year) = cleanTitleYear(it);
  if (title.isEmpty) return Future.value(null);
  final cacheKey = it.metaCacheKey;
  return _metaInFlight.putIfAbsent(cacheKey, () async {
    try {
      final tmdbKey = await apiKey('tmdb_api_key');
      final omdbKey = await apiKey('omdb_api_key');
      final cached = MetadataCache._map[cacheKey];
      if (cached != null && !forceTmdb) {
        final ageDays = (DateTime.now().millisecondsSinceEpoch - cached.ts) ~/
            Duration.millisecondsPerDay;
        final ttl = cached.meta.found ? 30 : 7;
        final needs = _metaNeeds(it, cached.meta);
        // Só busca de novo se a fonte ainda não foi tentada. Antes,
        // título sem arte TMDB era reconsultado sem parar (todas as
        // fontes), mesmo já tentado: rajada de rede/CPU no Lite.
        final missingSource =
            (tmdbKey.isNotEmpty && !cached.tried.contains('tmdb2')) ||
                (omdbKey.isNotEmpty &&
                    !cached.tried.contains('omdb') &&
                    cached.meta.awards.isEmpty &&
                    cached.meta.rottenTomatoes.isEmpty) ||
                (needs && !cached.tried.contains('publico'));
        if (ageDays < ttl && !missingSource) {
          return cached.meta.found ? cached.meta : null;
        }
        if (ageDays < ttl && cached.meta.found && !needs && !missingSource) {
          return cached.meta;
        }
      }
      final tried = <String>{...?cached?.tried.split(',')};
      final meta = cached?.meta ?? MetaInfo();
      if (meta.imdbId.isEmpty) meta.imdbId = it.catalogImdbId;
      tried.add('artes2');
      meta.sanitizeArtworkToTmdb();
      var originalTitle = '';

      // 1) TMDB primeiro: se casar com confiança, a arte dele manda;
      // se não casar/falhar, nada é apagado e a lista segue no card.
      if (tmdbKey.isNotEmpty &&
          (forceTmdb || !tried.contains('tmdb2') || !meta.hasTmdbArtwork)) {
        // forceTmdb é só abertura de detalhe/troca de chave; na fila
        // comum, tmdb2 já tentado não repete sem nova chave.
        if (!tried.contains('tmdb2')) {
          tried.add('tmdb2');
          final r = await _fetchTmdb(tmdbKey, it, title, year);
          if (r != null) {
            _mergeMeta(meta, r.$1, preferTmdbArtwork: true);
            originalTitle = r.$2;
          }
        }
      }

      // 2) Fontes públicas, sequenciais e só para lacunas reais.
      // Nada de iTunes+TVmaze+Wikipédia em paralelo por título.
      if (!stabilitySafeMode &&
          _metaNeeds(it, meta) &&
          !tried.contains('publico')) {
        tried.add('publico');
        final itunes = await _fetchItunes(it, title, year);
        _mergeMeta(meta, itunes);
        if (_metaNeeds(it, meta) && it.kind == Kind.series) {
          _mergeMeta(meta, await _fetchTvmaze(it, title, year));
        }
        if (meta.plot.isEmpty && it.plot.isEmpty) {
          final wiki = await _fetchWikipedia(it, title, year);
          if (wiki != null && wiki.plot.isNotEmpty) meta.plot = wiki.plot;
          _mergeMeta(meta, wiki);
        }
      }

      // 3) OMDb opcional, uma vez, só p/ prêmios/avaliações.
      if (omdbKey.isNotEmpty &&
          !tried.contains('omdb') &&
          meta.awards.isEmpty &&
          meta.rottenTomatoes.isEmpty) {
        tried.add('omdb');
        var om = await _fetchOmdb(
          omdbKey,
          it,
          originalTitle.isNotEmpty ? originalTitle : title,
          year,
        );
        if (om == null && originalTitle.isNotEmpty && originalTitle != title) {
          om = await _fetchOmdb(omdbKey, it, title, year);
        }
        _mergeMeta(meta, om);
      }

      MetadataCache.remember(
        cacheKey,
        it,
        meta,
        tried: tried.where((t) => t.isNotEmpty).join(','),
      );
      if (meta.found) metaVersion.value++;
      return meta.found ? meta : null;
    } catch (_) {
      return MetadataCache.forItem(it);
    } finally {
      _metaInFlight.remove(cacheKey);
    }
  });
}

/// Sobe quando um enriquecimento termina: a Home redesenha as capas
/// novas sem o usuário fazer nada.
final metaVersion = ValueNotifier<int>(0);

/// Fila de enriquecimento de baixa prioridade p/ Fire TV Lite:
/// no máximo 2 títulos por vez (cada um com 1 requisição por vez),
/// fila curta, respiro entre lotes e pausa durante reprodução/
/// carregamento. Item focado pode furar a fila (priority), mas com
/// cooldown p/ segurar a seta não virar rajada de consultas.
class EnrichmentQueue {
  static final _queue = <Item>[];
  static final _queued = <String>{};
  static final _lastQueuedAt = <String, DateTime>{};
  static bool _running = false;

  static void enqueue(Iterable<Item> items, {bool priority = false}) {
    if (stabilitySafeMode) return; // modo seguro: zero rede de fundo
    final now = DateTime.now();
    if (_lastQueuedAt.length > 256) {
      _lastQueuedAt.removeWhere(
        (_, at) => now.difference(at) > const Duration(minutes: 10),
      );
    }
    for (final it in items) {
      if (_queue.length >= 24) break;
      if (it.kind == Kind.live) continue;
      final meta = MetadataCache.forItem(it);
      // Foco/detalhe: tenta resolver TMDB mesmo se a capa da lista já
      // está na tela; fila comum só entra se falta metadado/capa.
      final wantsTmdbUpgrade = priority && !(meta?.hasTmdbArtwork ?? false);
      if (!wantsTmdbUpgrade && !_metaNeeds(it, meta)) continue;
      final last = _lastQueuedAt[it.contentId];
      if (last != null && now.difference(last) < const Duration(minutes: 10)) {
        continue;
      }
      if (_queued.add(it.contentId)) {
        _lastQueuedAt[it.contentId] = now;
        if (priority) {
          _queue.insert(0, it);
        } else {
          _queue.add(it);
        }
      }
    }
    if (_queue.isNotEmpty) unawaited(_run());
  }

  static Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        if (playerPlaying.value || topRouteIsPlayer.value || AppState.loading) {
          await Future<void>.delayed(const Duration(seconds: 3));
          continue;
        }
        final batch = _queue.take(1).toList();
        _queue.removeRange(0, batch.length);
        for (final it in batch) {
          _queued.remove(it.contentId);
        }
        await Future.wait([for (final it in batch) fetchMeta(it)]);
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    } catch (_) {
      // enriquecimento é opcional: falha aqui nunca derruba o app
    } finally {
      _running = false;
    }
  }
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
        final d = await _tmdbGet(key, '/3/discover/$type', {
          'language': 'pt-BR',
          'with_genres': '$gid',
          'sort_by': 'popularity.desc',
        });
        addTitles(d?['results'] as List?);
      }
    }
    // pessoa: ator ou diretor
    final people = await _tmdbGet(key, '/3/search/person', {
      'query': query,
      'language': 'pt-BR',
    });
    final personResults = (people?['results'] as List?) ?? const [];
    if (personResults.isNotEmpty && personResults.first is Map) {
      final pid = (personResults.first as Map)['id'];
      final credits = await _tmdbGet(key, '/3/person/$pid/combined_credits', {
        'language': 'pt-BR',
      });
      addTitles(credits?['cast'] as List?);
      addTitles(credits?['crew'] as List?);
    }
    // título (pega também título original/traduzido)
    final multi = await _tmdbGet(key, '/3/search/multi', {
      'query': query,
      'language': 'pt-BR',
    });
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
  final n = cleanSeriesName(raw).toLowerCase();
  const accents = {
    0xE1: 0x61,
    0xE0: 0x61,
    0xE2: 0x61,
    0xE3: 0x61,
    0xE4: 0x61,
    0xE9: 0x65,
    0xE8: 0x65,
    0xEA: 0x65,
    0xEB: 0x65,
    0xED: 0x69,
    0xEC: 0x69,
    0xEE: 0x69,
    0xEF: 0x69,
    0xF3: 0x6F,
    0xF2: 0x6F,
    0xF4: 0x6F,
    0xF5: 0x6F,
    0xF6: 0x6F,
    0xFA: 0x75,
    0xF9: 0x75,
    0xFB: 0x75,
    0xFC: 0x75,
    0xE7: 0x63,
    0xF1: 0x6E,
  };
  final out = StringBuffer();
  var lastSpace = true;
  for (final c in n.codeUnits) {
    final m = accents[c] ?? c;
    final ok = (m >= 0x61 && m <= 0x7A) || (m >= 0x30 && m <= 0x39);
    if (ok) {
      out.writeCharCode(m);
      lastSpace = false;
    } else if (!lastSpace) {
      out.write(' ');
      lastSpace = true;
    }
  }
  return out.toString().trim();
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
      g.contains('seriado') ||
      g.contains('tv shows') ||
      g.contains('anime') ||
      g.contains('dorama') ||
      g.contains('k-drama') ||
      g.contains('miniss') ||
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
          added: int.tryParse('${c['added'] ?? ''}') ?? 0,
          imdbId: '${c['imdb_id'] ?? c['imdb'] ?? ''}',
          backdrop: '${c['backdrop_path'] ?? c['backdrop'] ?? ''}',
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
          added: int.tryParse('${c['added'] ?? ''}') ?? 0,
          imdbId: '${c['imdb_id'] ?? c['imdb'] ?? ''}',
          backdrop: '${c['backdrop_path'] ?? c['backdrop'] ?? ''}',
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

/// Resultado do Xtream: itens + tipos cuja busca falhou (HTTP != 200,
/// timeout ou erro). Quem chama preserva os tipos que falharam a partir
/// do catálogo/cache anterior — série nunca some por falha parcial.
typedef XtreamResult = ({List<Item> items, Set<Kind> failed});

Future<XtreamResult> loadXtream(Source s, String pwd) async {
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

  // Sequencial por tipo: nunca 3 corpos JSON + 3 isolates ao mesmo
  // tempo no Lite. Cada corpo é liberado após o parse.
  final catList = <Map<String, String>>[];
  for (final action in const [
    'get_vod_categories',
    'get_series_categories',
    'get_live_categories',
  ]) {
    catList.add(await cats(action));
  }
  final parts = <List<Item>>[];
  final failed = <Kind>{};
  const actions = ['get_vod_streams', 'get_series', 'get_live_streams'];
  const kinds = [Kind.movie, Kind.series, Kind.live];
  for (var i = 0; i < 3; i++) {
    final body = await raw(actions[i]);
    if (body == null) {
      failed.add(kinds[i]);
      parts.add(const []);
      continue;
    }
    final args =
        (bytes: body, cats: catList[i], base: base, user: s.user, pwd: pwd);
    parts.add(await compute(
      i == 0
          ? _parseXtreamVod
          : (i == 1 ? _parseXtreamSeries : _parseXtreamLive),
      args,
    ));
  }
  final all = [...parts[0], ...parts[1], ...parts[2]];
  if (all.isEmpty) {
    throw 'o servidor não respondeu ou a lista veio vazia. '
        'Confira servidor, usuário e senha e tente de novo.';
  }
  return (items: all, failed: failed);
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

Map<String, List<EpgEntry>> parseEpgBytes(List<int> bytes, {int days = 7}) =>
    parseEpg(utf8.decode(bytes, allowMalformed: true), days: days);

Map<String, List<EpgEntry>> parseEpg(String xml, {int days = 7}) {
  final out = <String, List<EpgEntry>>{};
  // Janela configurável (Configurações, padrão 7 dias), com teto p/
  // XMLTV gigante não estourar a memória do Fire TV Lite.
  final now = DateTime.now();
  final from = now.subtract(const Duration(hours: 12));
  final to = now.add(Duration(days: days.clamp(1, 14)));
  for (final m in _epgRe.allMatches(xml)) {
    final start = parseXmltvDate(m.group(1)!);
    final stop = parseXmltvDate(m.group(2)!);
    if (start == null || stop == null) continue;
    if (stop.isBefore(from) || start.isAfter(to)) continue;
    final list = out[m.group(3)!] ??= [];
    if (list.length < 24) list.add(EpgEntry(start, stop, m.group(4)!.trim()));
  }
  for (final list in out.values) {
    list.sort((a, b) => a.start.compareTo(b.start));
  }
  return out;
}

bool _epgLoading = false;

Map<String, List<EpgEntry>> _parseEpgArg(({List<int> bytes, int days}) a) =>
    parseEpgBytes(a.bytes, days: a.days);

/// EPG automático em segundo plano (Xtream XMLTV), com cache local e
/// stale-while-revalidate: grade salva abre na hora; falha de rede
/// mantém a grade anterior. Nunca bloqueia Home/player.
Future<void> refreshEpg(Source s, {bool force = false}) async {
  if (stabilitySafeMode || _epgLoading || s.type != 'xtream') return;
  final stampKey = 'epg_stamp_${s.id}';
  final cacheKey = 'epg_cache_${s.id}';
  final last = prefs.getInt(stampKey) ?? 0;
  final age = DateTime.now().millisecondsSinceEpoch - last;
  // grade em cache (só agora/próximo por canal, enxuta)
  if (AppState.epg.isEmpty) {
    try {
      final raw = prefs.getString(cacheKey);
      if (raw != null && raw.length > 1024 * 1024) {
        prefs.remove(cacheKey);
      } else if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        AppState.epg = {
          for (final e in data.entries)
            e.key: [
              for (final j in (e.value as List).take(12))
                EpgEntry(
                  DateTime.fromMillisecondsSinceEpoch((j as List)[0] as int),
                  DateTime.fromMillisecondsSinceEpoch(j[1] as int),
                  '${j[2]}',
                ),
            ],
        };
      }
    } catch (_) {}
  }
  if (!force && age < const Duration(hours: 6).inMilliseconds) return;
  _epgLoading = true;
  try {
    final pwd = await sourcePassword(s);
    final uri = Uri.parse('${xtreamBase(s)}/xmltv.php').replace(
      queryParameters: {'username': s.user, 'password': pwd},
    );
    final res = await http.get(uri).timeout(const Duration(seconds: 45));
    if (res.statusCode != 200 || res.bodyBytes.isEmpty) return;
    if (res.bodyBytes.length > 8 * 1024 * 1024) return; // Lite
    final parsed = await compute(
      _parseEpgArg,
      (bytes: res.bodyBytes, days: min(PlayerSettings.epgDays, 2)),
    ).timeout(const Duration(seconds: 60));
    if (parsed.isEmpty) return; // nunca apaga grade válida
    AppState.epg = parsed;
    prefs.setInt(stampKey, DateTime.now().millisecondsSinceEpoch);
    // cache enxuto: próximos 2 dias por canal
    final limit = DateTime.now().add(const Duration(days: 2));
    final slim = <String, List<List<Object>>>{
      for (final e in parsed.entries)
        e.key: [
          for (final x in e.value)
            if (x.stop.isAfter(limit.subtract(const Duration(days: 2))) &&
                x.start.isBefore(limit))
              [
                x.start.millisecondsSinceEpoch,
                x.stop.millisecondsSinceEpoch,
                x.title
              ],
        ],
    }..removeWhere((_, v) => v.isEmpty);
    final encoded = jsonEncode(slim);
    if (encoded.length < 768 * 1024) prefs.setString(cacheKey, encoded);
  } catch (_) {
    // mantém cache/grade anterior
  } finally {
    _epgLoading = false;
  }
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
    this.allItems,
    this.seasonalTitle,
    this.seasonalItems,
    this.byTitle,
    this.trending,
    this.recent,
    this.classics,
    this.genreRows,
    this.categoryRows,
  );
  final List<Item> live, movies, series; // series já agrupada (1 cartão/série)
  final Map<String, Item> byKey;
  final Map<String, Item> byContentId; // identidade estável -> item
  final Map<String, List<String>> groups; // 'live'|'movie'|'series'|'all'
  final Map<String, List<Item>> groupItems; // 'kindIndex|grupo' ou 'all|grupo'
  final Map<String, List<Item>> suggested; // 'kindIndex|grupo' (máx. 31)
  final Map<String, List<Item>> episodesBySeries; // seriesKey -> episódios
  final List<Item> searchPool;
  final List<Item> allItems; // mesmo grafo do catálogo (sem duplicar itens)
  final String seasonalTitle;
  final List<Item> seasonalItems;
  final Map<String, List<Item>> byTitle; // título limpo -> itens (TMDB)
  final List<Item> trending; // "Em alta" pré-calculado do catálogo
  final List<Item> recent; // "Adicionados recentemente"
  final List<Item> classics; // "Clássicos" (ano antigo no nome)
  // fileiras dinâmicas pré-calculadas no isolate (título, itens):
  // gêneros detectados nas categorias e maiores categorias da lista,
  // só as com itens suficientes — nenhuma fileira vazia/curta demais
  final List<(String, List<Item>)> genreRows;
  final List<(String, List<Item>)> categoryRows;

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
      if (sug.length < 18) sug.add(i);
    }
    groups[e.key] = gs.toList()..sort();
  }
  groups['all'] = const [];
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
  final byTitle = <String, List<Item>>{};
  for (final i in searchPool) {
    final t = seriesKey(i.series.isNotEmpty ? i.series : i.name);
    if (t.isEmpty) continue;
    final list = byTitle[t] ??= [];
    if (list.length < 2) list.add(i);
  }
  // "Em alta" sem API: nota da lista, capa e ano recente no nome.
  // Com chave TMDB, a Home mistura a popularidade já em cache.
  double trendScore(Item i) {
    var sc = (double.tryParse(i.rating) ?? 0) * 10;
    if (i.logo.isNotEmpty) sc += 8;
    final ym = _yearAnyRe.firstMatch(i.name);
    if (ym != null) sc += (int.parse(ym.group(0)!) - 1980).clamp(0, 50);
    return sc;
  }

  final trendCandidates = <Item>[
    ...movies.take(3000),
    ...series.take(3000),
  ];
  final trendScored = [for (final i in trendCandidates) (i, trendScore(i))]
    ..sort((a, b) => b.$2.compareTo(a.$2));
  final trendingPool = [for (final e in trendScored) e.$1];

  // Adicionados recentemente: data do Xtream quando existe; senão a
  // ordem em que o provedor entrega a lista (geralmente os novos na
  // frente). Sem inventar data que a lista não traz.
  final withAdded = <Item>[];
  for (final i in searchPool) {
    if (i.added <= 0) continue;
    if (withAdded.length < 24) {
      withAdded.add(i);
    } else {
      var minIdx = 0;
      for (var j = 1; j < withAdded.length; j++) {
        if (withAdded[j].added < withAdded[minIdx].added) minIdx = j;
      }
      if (i.added > withAdded[minIdx].added) withAdded[minIdx] = i;
    }
  }
  withAdded.sort((a, b) => b.added.compareTo(a.added));
  final recent = withAdded.length >= 6
      ? withAdded
      : [
          // sem data na lista: intercala filmes/séries da ordem
          // entregue pelo provedor, sem inventar "recente"
          for (var i = 0; i < 12; i++) ...[
            if (i < movies.length) movies[i],
            if (i < series.length) series[i],
          ],
        ];

  // Clássicos: ano antigo no nome, melhores notas primeiro
  int yearOf(Item i) =>
      int.tryParse(_yearAnyRe.firstMatch(i.name)?.group(0) ?? '') ?? 0;
  final classicScored = <(Item, int, double)>[];
  for (final i in searchPool) {
    final y = yearOf(i);
    if (y < 1920 || y > 1999) continue;
    final r = double.tryParse(i.rating) ?? 0;
    if (classicScored.length < 24) {
      classicScored.add((i, y, r));
    } else {
      var minIdx = 0;
      for (var j = 1; j < classicScored.length; j++) {
        if (classicScored[j].$3 < classicScored[minIdx].$3) minIdx = j;
      }
      if (r > classicScored[minIdx].$3) classicScored[minIdx] = (i, y, r);
    }
  }
  classicScored.sort((a, b) {
    final r = b.$3.compareTo(a.$3);
    return r != 0 ? r : a.$2.compareTo(b.$2);
  });
  final classics = [for (final e in classicScored) e.$1];

  // Gêneros a partir dos nomes das categorias da lista
  // (ex.: "Filmes | Ação", "Séries - Suspense"). Mínimo de itens p/
  // a fileira existir; catálogo pequeno usa mínimo menor.
  final minRow = searchPool.length < 80 ? 3 : 6;
  const genreWords = <String, List<String>>{
    'Ação': ['acao', 'action'],
    'Suspense': ['suspense', 'thriller', 'misterio'],
    'Ficção científica': ['ficcao', 'sci fi', 'science fiction'],
    'Terror': ['terror', 'horror'],
    'Comédia': ['comedia', 'comedy'],
    'Drama': ['drama'],
    'Romance': ['romance'],
    'Animação': ['animacao', 'animation', 'desenho'],
    'Documentários': ['documentario', 'documentarios', 'documentary'],
    'Crime/Investigação': ['crime', 'policial', 'investigacao'],
    'Aventura': ['aventura', 'adventure'],
    'Fantasia': ['fantasia', 'fantasy'],
    'Família': ['familia', 'family', 'infantil', 'kids'],
    'Guerra': ['guerra', 'war'],
    'Faroeste': ['faroeste', 'western'],
  };
  final genreMap = <String, List<Item>>{};
  final genreSeen = <String, Set<String>>{};
  final groupGenres = <String, List<String>>{}; // categoria -> gêneros
  for (final i in searchPool) {
    if (genreMap.length >= genreWords.length &&
        genreMap.values.every((l) => l.length >= 18)) {
      break;
    }
    final titles = groupGenres.putIfAbsent(i.group, () {
      final g = ' ${seriesKey(i.group)} ';
      return [
        for (final e in genreWords.entries)
          if (e.value.any((w) => g.contains(' $w '))) e.key,
      ];
    });
    for (final title in titles) {
      if ((genreSeen[title] ??= {}).add(i.key)) {
        final list = genreMap[title] ??= [];
        if (list.length < 18) list.add(i);
      }
    }
  }
  final genreRows = <(String, List<Item>)>[
    for (final title in genreWords.keys)
      if ((genreMap[title]?.length ?? 0) >= minRow) (title, genreMap[title]!),
  ];
  // Tags/tipos/anos que a própria lista informa: minisséries e
  // décadas, só quando há itens suficientes (sem fileira vazia).
  void addTagRow(String title, bool Function(Item) test) {
    final seen = <String>{};
    final list = <Item>[];
    for (final i in searchPool) {
      if (list.length >= 18) break;
      if (test(i) && seen.add(i.key)) list.add(i);
    }
    if (list.length >= minRow) genreRows.add((title, list));
  }

  addTagRow(
      'Minisséries',
      (i) =>
          i.searchText.contains('minisserie') ||
          i.searchText.contains('mini serie'));
  for (final decade in [2020, 2010, 2000, 1990, 1980]) {
    addTagRow(decade >= 2000 ? 'Anos $decade' : 'Anos ${decade % 100}', (i) {
      final y = yearOf(i);
      return y >= decade && y < decade + 10;
    });
  }

  // Maiores categorias de filmes/séries que não são só o gênero já
  // mostrado (ex.: "Lançamentos", "Dublados", "Netflix"): fileiras
  // dinâmicas da própria lista, no máximo 6, sem repetir título.
  final catCandidates = <(String, List<Item>, int)>[];
  final genreTitles = {for (final r in genreRows) seriesKey(r.$1)};
  for (final e in groupItems.entries) {
    if (e.key.startsWith('all|') || e.key.startsWith('0|')) continue;
    final title = e.key.substring(e.key.indexOf('|') + 1).trim();
    if (title.isEmpty || e.value.length < minRow) continue;
    final norm = seriesKey(title);
    if (genreTitles.contains(norm)) continue;
    if (const {'filmes', 'series', 'filme', 'serie', 'vod', 'sem categoria'}
        .contains(norm)) {
      continue;
    }
    // categoria que é só "Filmes | Ação" já virou fileira de gênero
    if (genreWords.values
        .any((ws) => ws.any((w) => norm == w || norm.endsWith(' $w')))) {
      continue;
    }
    catCandidates.add((title, e.value.take(18).toList(), e.value.length));
  }
  catCandidates.sort((a, b) => b.$3.compareTo(a.$3));
  final categoryRows = [
    for (final c in catCandidates.take(4)) (c.$1, c.$2),
  ];

  final seasonal = _seasonalForCatalog(searchPool, episodesBySeries);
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
    items,
    seasonal.$1,
    seasonal.$2,
    byTitle,
    trendingPool.take(24).toList(),
    recent.length >= minRow ? recent : const [],
    classics.length >= minRow ? classics : const [],
    genreRows,
    categoryRows,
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
  final movies = items.where((i) => i.kind == Kind.movie).take(900);
  final series = items.where((i) => i.kind == Kind.series).take(900);
  final live = items.where((i) => i.kind == Kind.live).take(600);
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
  static String loadedSourceId = ''; // lista dona dos itens em memória

  static Future<void> setItems(List<Item> list) async {
    // Ao vivo fica separado no catálogo (aba própria), fora de
    // Filmes/Séries, busca e recomendações.
    // sem teto de itens: lista grande entra inteira. O que é limitado é
    // cache (4.000), fileiras/grades renderizadas e imagens — nunca a
    // entrada. Catálogo fora da UI, com prazo folgado p/ lista gigante.
    final built =
        await compute(buildCatalog, list).timeout(const Duration(seconds: 120));
    // Um grafo só: items aponta p/ os objetos do catálogo retornado;
    // a lista original (outro grafo de 293 mil) é liberada.
    items = built.allItems;
    catalog = built;
    catalogVersion++;
  }

  static String get pid => profile?.id ?? 'default';

  /// Troca de perfil sem resíduo: caches em memória do perfil
  /// anterior (favoritos/gostei/histórico) são descartados e relidos
  /// pela chave do novo perfil; nenhum overlay/player fica aberto.
  static void switchProfile(Profile p) {
    profile = p;
    _favs = null;
    _liked = null;
    _disliked = null;
    _history = null;
    _watched = null;
    playerFullscreen.value = false;
    playerPlaying.value = false;
    prefs.setString('last_profile_id', p.id);
  }

  /// Opcional e configurável (Configurações / tela de perfis):
  /// entrar direto no último perfil ao abrir. Desligado por padrão —
  /// a seleção "Quem está assistindo?" aparece e o último perfil só
  /// vem pré-focado. Ligado, a seleção continua acessível em
  /// "Trocar perfil" no menu.
  static bool get rememberLastProfile =>
      prefs.getBool('remember_last_profile') ?? false;
  static set rememberLastProfile(bool v) =>
      prefs.setBool('remember_last_profile', v);

  static Profile? get lastProfile {
    final id = prefs.getString('last_profile_id');
    if (id == null) return null;
    for (final p in loadProfiles()) {
      if (p.id == id) return p;
    }
    return null;
  }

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

  /// Favorito pela identidade estável do conteúdo (contentId).
  /// O formato antigo guardava a URL do stream — que carrega
  /// credencial e nunca pode ir p/ nuvem — e continua aceito na
  /// leitura até o próximo toque migrar o item.
  static bool isFav(Item it) =>
      favs.contains(it.contentId) || favs.contains(it.key);

  static void toggleFav(Item it) {
    final f = favs;
    if (isFav(it)) {
      f.remove(it.contentId);
      f.remove(it.key);
    } else {
      f.add(it.contentId);
    }
    prefs.setStringList('favs_$pid', f.toList());
  }

  /// Descarta caches em memória de perfil (merge de conta/troca).
  static void resetProfileCaches() {
    _favs = null;
    _liked = null;
    _disliked = null;
    _history = null;
    _watched = null;
    _progressMs.clear();
    _rememberedCache.clear();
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

  /// 1 = gostei, -1 = não gostei, 0 = sem avaliação. Identidade
  /// estável (contentId); URL antiga só na leitura, como favoritos.
  static int ratingOf(Item it) {
    _ensureRatings();
    if (liked.contains(it.contentId) || liked.contains(it.key)) return 1;
    if (disliked.contains(it.contentId) || disliked.contains(it.key)) {
      return -1;
    }
    return 0;
  }

  static void toggleRating(Item it, int value) {
    _ensureRatings();
    final current = ratingOf(it);
    liked.remove(it.contentId);
    liked.remove(it.key);
    disliked.remove(it.contentId);
    disliked.remove(it.key);
    if (value > 0 && current != 1) {
      liked.add(it.contentId);
    } else if (value < 0 && current != -1) {
      disliked.add(it.contentId);
    }
    prefs.setStringList('liked_$pid', liked.toList());
    prefs.setStringList('disliked_$pid', disliked.toList());
  }

  /// Pôster 2:3 de filme/série depende das DUAS fontes:
  /// 1) TMDB confiável (quando já resolvido) substitui/melhorar;
  /// 2) pôster válido da lista entra logo em seguida e é o que
  /// aparece imediatamente enquanto o TMDB não resolve, sem chave,
  /// sem correspondência ou se a imagem TMDB falhar.
  /// Placeholder só se lista e TMDB não tiverem imagem utilizável.
  /// Ao vivo mantém logo da lista/EPG.
  static List<String> posterCandidates(Item it) {
    final out = <String>[];
    void add(String? u, {required bool tmdbOnly}) {
      final v = optimizedArtworkUrl(u ?? '', backdrop: false);
      if (v.isEmpty || out.contains(v)) return;
      if (tmdbOnly && !isTmdbImageUrl(v)) return;
      if (!tmdbOnly && isBadArtworkUrl(v, backdrop: false)) return;
      out.add(v);
    }

    if (it.kind == Kind.live) {
      add(it.logo, tmdbOnly: false);
      return out;
    }
    final meta = MetadataCache.forItem(it);
    add(meta?.poster, tmdbOnly: true);
    final alts = meta?.altPosters ?? const <String>[];
    if (alts.length > 1 &&
        (liked.isNotEmpty || disliked.isNotEmpty || history.isNotEmpty)) {
      var h = 0;
      for (final c in '$pid|${it.key}'.codeUnits) {
        h = (h * 31 + c) & 0x7fffffff;
      }
      add(alts[h % alts.length], tmdbOnly: true);
    }
    for (final a in alts) {
      add(a, tmdbOnly: true);
    }
    // Fallback imediato e permanente da lista: nunca apagado pela
    // sanitização do cache TMDB (fica em Item.logo).
    add(it.logo, tmdbOnly: false);
    return out;
  }

  /// Backdrop/still 16:9: TMDB primeiro; backdrop da lista como
  /// fallback quando existir. Logo da lista só entra se parecer
  /// arte larga, p/ não esticar pôster vertical no Hero/detalhes.
  static List<String> backdropCandidates(Item it) {
    final out = <String>[];
    void add(String? u, {required bool tmdbOnly}) {
      final v = optimizedArtworkUrl(u ?? '', backdrop: true);
      if (v.isEmpty || out.contains(v)) return;
      if (tmdbOnly && !isTmdbImageUrl(v)) return;
      if (!tmdbOnly && isBadArtworkUrl(v, backdrop: true)) return;
      out.add(v);
    }

    if (it.kind == Kind.live) {
      add(it.backdrop, tmdbOnly: false);
      if (_backdropHintRe.hasMatch(it.logo)) {
        add(it.logo, tmdbOnly: false);
      }
      return out;
    }
    final meta = MetadataCache.forItem(it);
    if (it.kind == Kind.series && it.episode > 0) {
      add(meta?.episodeStills['${it.season}x${it.episode}'], tmdbOnly: true);
    }
    add(meta?.backdrop, tmdbOnly: true);
    for (final a in meta?.altBackdrops ?? const <String>[]) {
      add(a, tmdbOnly: true);
    }
    add(it.backdrop, tmdbOnly: false);
    if (_backdropHintRe.hasMatch(it.logo)) {
      add(it.logo, tmdbOnly: false);
    }
    return out;
  }

  static String preferredCover(Item it) =>
      posterCandidates(it).firstOrNull ?? '';
  static String heroCover(Item it) => backdropCandidates(it).firstOrNull ?? '';
  static String heroBackdrop(Item it) =>
      backdropCandidates(it).firstOrNull ?? '';

  // episódios assistidos, por perfil (identidade estável do episódio)
  static Set<String>? _watched;
  static String _watchedPid = '';
  static Set<String> get watched {
    if (_watched == null || _watchedPid != pid) {
      _watchedPid = pid;
      _watched = (prefs.getStringList('watched_$pid') ?? []).toSet();
    }
    return _watched!;
  }

  static bool isWatched(Item it) =>
      it.kind == Kind.series && watched.contains(it.contentId);

  /// Marca/desmarca episódio como assistido (salvo por perfil).
  /// Marcar limpa o progresso: sai do Continuar e o próximo episódio
  /// vira o ponto de retomada da série.
  static void setWatched(Item it, bool value) {
    if (it.kind != Kind.series) return;
    if (value) {
      watched.add(it.contentId);
      _progressMs['${pid}_${it.contentId}'] = (0, durationMsOf(it));
      for (final k in [_stableKey(it), _legacyKey(it)]) {
        prefs.remove('progms2_${pid}_$k');
      }
      history.remove(it.contentId);
      history.remove(it.key);
      prefs.setStringList('hist_$pid', history);
    } else {
      watched.remove(it.contentId);
    }
    prefs.setStringList('watched_$pid', watched.toList());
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

  /// Remove UM item do Continuar assistindo: sai do histórico e o
  /// progresso é apagado (senão o card voltava no próximo build).
  static void removeFromHistory(Item it) {
    history
      ..remove(it.contentId)
      ..remove(it.key);
    prefs.setStringList('hist_$pid', history);
    _progressMs.remove('${pid}_${it.contentId}');
    for (final k in [_stableKey(it), _legacyKey(it)]) {
      prefs.remove('progms2_${pid}_$k');
      prefs.remove('durms2_${pid}_$k');
    }
    prefs.remove('contitem_${pid}_${_stableKey(it)}');
  }

  /// Apaga TODO o histórico do Continuar assistindo deste perfil
  /// (histórico + progresso + itens lembrados). Favoritos ficam.
  static void clearHistory() {
    for (final k in List<String>.of(history)) {
      final it = byKey(k) ?? rememberedContinueItem(k);
      if (it != null) {
        _progressMs.remove('${pid}_${it.contentId}');
        for (final kk in [_stableKey(it), _legacyKey(it)]) {
          prefs.remove('progms2_${pid}_$kk');
          prefs.remove('durms2_${pid}_$kk');
        }
        prefs.remove('contitem_${pid}_${_stableKey(it)}');
      }
      prefs.remove('contitem_${pid}_${_hashOf(k)}');
    }
    history.clear();
    prefs.remove('hist_$pid');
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
  static DateTime _lastProgressWrite = DateTime.fromMillisecondsSinceEpoch(0);
  static String _lastContinueSaved = '';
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

  static final _rememberedCache = <String, Item?>{};
  static Item? rememberedContinueItem(String contentId) {
    final cacheKey = '${pid}_$contentId';
    if (_rememberedCache.containsKey(cacheKey)) {
      return _rememberedCache[cacheKey];
    }
    final raw = prefs.getString('contitem_${pid}_${_hashOf(contentId)}');
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      if (j is Map) {
        final it = Item.fromJson(j.cast<String, dynamic>());
        _rememberedCache[cacheKey] = it;
        return it;
      }
    } catch (_) {}
    _rememberedCache[cacheKey] = null;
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

  static void saveProgressMs(Item it, int positionMs, int durationMs,
      {bool forceWrite = false}) {
    if (durationMs > 0 && positionMs > durationMs - 30000) {
      if (it.kind == Kind.series && it.episode > 0) setWatched(it, true);
      _progressMs['${pid}_${it.contentId}'] = (0, durationMs);
      prefs.remove('progms2_${pid}_${_stableKey(it)}');
      prefs.remove('progms2_${pid}_${_legacyKey(it)}');
    } else if (positionMs > 3000) {
      _progressMs['${pid}_${it.contentId}'] = (positionMs, durationMs);
      final now = DateTime.now();
      // Memória a cada 2 s; disco no máx. a cada 15 s (pausa/fechar
      // forçam). Antes: 5 writes/2 s reescrevendo prefs de MBs.
      if (!forceWrite &&
          now.difference(_lastProgressWrite) < const Duration(seconds: 15)) {
        return;
      }
      _lastProgressWrite = now;
      prefs.setInt('progms2_${pid}_${_stableKey(it)}', positionMs);
      if (durationMs > 0) {
        prefs.setInt('durms2_${pid}_${_stableKey(it)}', durationMs);
      }
      final contKey = '${pid}_${it.contentId}';
      if (_lastContinueSaved != contKey) {
        _lastContinueSaved = contKey;
        rememberContinueItem(it);
      }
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

// Carregamento stale-while-revalidate, pensado p/ o Fire Stick 32 bits:
// 1) abre na hora com o último catálogo válido (memória ou cache) e a
//    tela redesenha via [onStage] — nunca zera a tela p/ atualizar;
// 2) busca a lista atrás, com prazos — nunca carregamento infinito;
// 3) erro/timeout/HTTP != 200 ou resposta parcial NUNCA substitui o
//    catálogo por vazio/parcial: tipos que falharam (ex.: séries) são
//    preservados do catálogo anterior e o aviso explica;
// 4) sem fetch duplicado: chamadas simultâneas da mesma lista juntam
//    na mesma busca; listas diferentes esperam a vez (sem loop).
Future<void>? _loadInFlight;
String _loadInFlightId = '';
int _loadSeq = 0;

Future<void> loadSourceItems(
  Source s, {
  bool force = false,
  bool refresh = true,
  void Function(String stage)? onStage,
}) async {
  // já buscando esta lista: junta na mesma busca (sem duplicar rede)
  if (_loadInFlight != null && _loadInFlightId == s.id) {
    return _loadInFlight!;
  }
  // outra lista em andamento: espera terminar antes de começar
  while (_loadInFlight != null) {
    try {
      await _loadInFlight;
    } catch (_) {}
    if (_loadInFlight != null && _loadInFlightId == s.id) {
      return _loadInFlight!;
    }
  }
  final future =
      _loadSourceItems(s, force: force, refresh: refresh, onStage: onStage);
  _loadInFlight = future;
  _loadInFlightId = s.id;
  try {
    await future;
  } finally {
    if (identical(_loadInFlight, future)) {
      _loadInFlight = null;
      _loadInFlightId = '';
    }
  }
}

Future<void> _loadSourceItems(
  Source s, {
  bool force = false,
  bool refresh = true,
  void Function(String stage)? onStage,
}) async {
  final requestId = ++_loadSeq;
  AppState.source = s;
  AppState.loading = true;
  AppState.loadWarning = '';
  final cacheKey = 'cache2_${s.id}';
  // catálogo anterior DESTA lista (memória) é a rede de segurança
  final previous =
      AppState.loadedSourceId == s.id ? AppState.items : const <Item>[];
  var showingStale = previous.isNotEmpty;
  try {
    if (prefs.containsKey('cache_${s.id}')) {
      unawaited(prefs.remove('cache_${s.id}'));
    }
    // stale-while-revalidate: mesmo no "Atualizar" (force), abre com
    // o cache válido e atualiza atrás — tela nunca fica vazia
    if (previous.isEmpty) {
      final cached = prefs.getString(cacheKey);
      if (cached != null) {
        if (cached.length > 10 * 1024 * 1024) {
          unawaited(prefs.remove(cacheKey)); // gigante: descarta
        } else {
          onStage?.call('Abrindo sua lista salva…');
          try {
            final items = await compute(decodeCache, cached)
                .timeout(const Duration(seconds: 15));
            if (items.isNotEmpty && requestId == _loadSeq) {
              await AppState.setItems(items)
                  .timeout(const Duration(seconds: 45));
              AppState.loadedSourceId = s.id;
              showingStale = true;
              onStage?.call('Atualizando a lista…');
            }
          } on TimeoutException {
            // cache lento não é cache corrompido: mantém p/ a próxima
          } catch (_) {
            unawaited(prefs.remove(cacheKey));
          }
        }
      }
    }
    if (showingStale && !force && (stabilitySafeMode || !refresh)) {
      // Modo seguro/automação desligada: fica no catálogo salvo e
      // não dispara o pico de download+parse que fechava o app.
      if (stabilitySafeMode) {
        AppState.loadWarning =
            'Modo seguro ativo: lista salva, sem atualização de fundo.';
      }
      return;
    }
    onStage?.call(
      showingStale ? 'Atualizando a lista…' : 'Baixando sua lista…',
    );

    Future<({List<Item> items, Set<Kind> failed})> fetchOnce() async {
      if (s.type == 'xtream') {
        final pwd = await sourcePassword(s);
        onStage?.call('Baixando sua lista…');
        return loadXtream(s, pwd);
      }
      // M3U em fluxo p/ arquivo temporário: qualquer tamanho entra,
      // sem segurar tudo na memória e sem recusa por tamanho.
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
        onStage?.call(
            'O conteúdo está sendo carregado pela primeira vez, demora mais um pouco…');
        final items = await compute(parseM3uFile, tmp.path)
            .timeout(const Duration(seconds: 180));
        return (items: items, failed: const <Kind>{});
      } finally {
        client.close();
        unawaited(tmp.delete().catchError((_) => tmp));
      }
    }

    // Tentativas com backoff só quando a falha é rápida (rede caiu):
    // falha lenta já consumiu o prazo, repetir só travaria a tela.
    // Com catálogo válido na tela, uma tentativa basta.
    ({List<Item> items, Set<Kind> failed})? result;
    Object? lastError;
    final maxAttempts = showingStale ? 1 : 3;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final started = DateTime.now();
      try {
        result = await fetchOnce().timeout(
          const Duration(seconds: 360),
          onTimeout: () => throw 'demorou demais para responder. '
              'Confira a internet e tente de novo.',
        );
        break;
      } catch (e) {
        lastError = e;
        final fast =
            DateTime.now().difference(started) < const Duration(seconds: 20);
        if (attempt >= maxAttempts || !fast) break;
        onStage?.call('Tentando de novo…');
        await Future<void>.delayed(Duration(seconds: attempt * 3));
      }
    }
    if (result == null) throw lastError ?? 'erro ao baixar a lista';
    if (requestId != _loadSeq) return; // busca substituída: ignora
    var items = result.items;
    if (items.isEmpty) {
      throw 'a lista veio vazia. Confira o cadastro e tente de novo.';
    }

    // ---- proteção contra parcial: nunca encolher o catálogo ----
    final stale = AppState.loadedSourceId == s.id ? AppState.items : previous;
    final warnings = <String>[];
    String kindName(Kind k) => switch (k) {
          Kind.live => 'ao vivo',
          Kind.movie => 'filmes',
          Kind.series => 'séries',
        };
    // tipo que falhou ou veio vazio tendo conteúdo antes: preserva
    final preserve = <Kind>{
      ...result.failed,
      for (final k in Kind.values)
        if (stale.any((i) => i.kind == k) && !items.any((i) => i.kind == k)) k,
    };
    if (preserve.isNotEmpty && stale.isNotEmpty) {
      items = [
        ...items.where((i) => !preserve.contains(i.kind)),
        ...stale.where((i) => preserve.contains(i.kind)),
      ];
      warnings.add(
        'o servidor falhou em '
        '${preserve.map(kindName).join(', ')}; mantive o que já estava salvo',
      );
    }
    // resposta muito menor que o catálogo válido = parcial disfarçado:
    // mantém o catálogo inteiro e avisa (não grava cache por cima)
    if (stale.length > 100 && items.length < stale.length * 0.3) {
      AppState.loadWarning =
          'A atualização veio incompleta (${items.length} de '
          '${stale.length} itens). Mantive sua lista salva.';
      return;
    }

    onStage?.call(
        'O conteúdo está sendo carregado pela primeira vez, demora mais um pouco…');
    await AppState.setItems(items).timeout(const Duration(seconds: 150));
    if (requestId != _loadSeq) return;
    AppState.loadedSourceId = s.id;
    prefs.setInt('last_fetch_${s.id}', DateTime.now().millisecondsSinceEpoch);
    if (warnings.isNotEmpty) {
      AppState.loadWarning =
          'Lista atualizada em parte: ${warnings.join('; ')}.';
    }
    // cache enxuto p/ a próxima abertura imediata
    // Cache de abertura intercalado por categoria: pegar só os
    // primeiros 900 escondia categorias inteiras de Séries/Filmes.
    List<Item> cachePick(Kind kind, int cap) {
      final byGroup = <String, List<Item>>{};
      for (final i in items.where((e) => e.kind == kind)) {
        (byGroup[i.group] ??= []).add(i);
      }
      final out = <Item>[];
      var round = 0;
      while (out.length < cap) {
        var added = false;
        for (final list in byGroup.values) {
          if (round < list.length && out.length < cap) {
            out.add(list[round]);
            added = true;
          }
        }
        if (!added) break;
        round++;
      }
      return out;
    }

    final cacheSubset = [
      ...cachePick(Kind.live, 600),
      ...cachePick(Kind.movie, 900),
      ...cachePick(Kind.series, 900),
    ];
    unawaited(
      compute(encodeCache, cacheSubset)
          .then((raw) => prefs.setString(cacheKey, raw))
          .catchError((_) => false),
    );
  } catch (e) {
    // Nunca mostrar a exceção crua: ela pode carregar o link da
    // lista (com usuário/senha) para a tela. Só mensagens nossas.
    final msg = e is TimeoutException
        ? 'demorou demais para responder. Confira a internet e tente de novo.'
        : e is String
            ? e
            : 'não consegui falar com o servidor da lista. '
                'Confira a internet e tente de novo.';
    if (showingStale && AppState.items.isNotEmpty) {
      AppState.loadWarning =
          'Não consegui atualizar a lista ($msg). Mostrando a lista salva.';
    } else {
      throw msg;
    }
  } finally {
    if (requestId == _loadSeq) AppState.loading = false;
  }
}

// ---------------- recomendações inteligentes locais por perfil ----------------
// IA no próprio app, sem custo e sem API externa: aprende com o que o
// perfil assistiu (histórico, progresso, episódios marcados), favoritos
// e avaliações (gostei/não gostei), gêneros, anos/décadas, elenco e
// categorias, misturando as tendências da lista (Em alta/recentes e
// popularidade já em cache). Roda em isolate, com pool limitado e
// resultado cacheado na Home: não trava a navegação no Fire TV Lite.
typedef _RecArgs = ({
  List<Item> pool,
  List<String> favKeys,
  List<String> likedKeys,
  List<String> dislikedKeys,
  List<String> historyKeys, // mais recente primeiro
  List<String> watchedSeries, // bases (seriesKey) com episódio assistido
  Map<String, double> progress, // key -> fração assistida
  // key -> (gêneros, ano, elenco, popularidade, nota) já em cache
  Map<String, (String, int, String, double, double)> features,
  Map<String, int> trendRank, // key -> posição nas tendências (0 = topo)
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

// gênero a partir do nome da categoria da lista (ex.: "Filmes | Ação")
const _genreWordsRec = <String, List<String>>{
  'acao': ['acao', 'action'],
  'suspense': ['suspense', 'thriller', 'misterio'],
  'ficcao': ['ficcao', 'sci fi'],
  'terror': ['terror', 'horror'],
  'comedia': ['comedia', 'comedy'],
  'drama': ['drama'],
  'romance': ['romance'],
  'animacao': ['animacao', 'animation', 'desenho'],
  'documentario': ['documentario', 'documentarios', 'documentary'],
  'crime': ['crime', 'policial'],
  'aventura': ['aventura', 'adventure'],
  'fantasia': ['fantasia', 'fantasy'],
  'familia': ['familia', 'family', 'infantil', 'kids'],
  'guerra': ['guerra', 'war'],
  'faroeste': ['faroeste', 'western'],
};

Set<String> _genresOf(Item i, _RecArgs a) {
  final out = <String>{};
  final f = a.features[i.key];
  if (f != null) {
    for (final g in f.$1.split('•')) {
      final t = seriesKey(g.trim());
      if (t.isNotEmpty) out.add(t);
    }
  }
  final group = ' ${seriesKey(i.group)} ';
  for (final e in _genreWordsRec.entries) {
    if (e.value.any((w) => group.contains(' $w '))) out.add(e.key);
  }
  return out;
}

int _yearOf(Item i, _RecArgs a) {
  final f = a.features[i.key];
  if (f != null && f.$2 > 0) return f.$2;
  return int.tryParse(
          RegExp(r'\b(19|20)\d{2}\b').firstMatch(i.name)?.group(0) ?? '') ??
      0;
}

Set<String> _castOf(Item i, _RecArgs a) {
  final f = a.features[i.key];
  if (f == null || f.$3.isEmpty) return const {};
  return {
    for (final n in f.$3.split('•'))
      if (seriesKey(n.trim()).isNotEmpty) seriesKey(n.trim()),
  };
}

({List<Item> forYou, String becauseTitle, List<Item> because, bool hasTaste})
    buildRecommendations(_RecArgs a) {
  final byKey = {for (final i in a.pool) i.key: i};
  final favs = a.favKeys.toSet();
  final disliked = a.dislikedKeys.toSet();
  final watchedSeries = a.watchedSeries.toSet();
  final completed = {
    for (final e in a.progress.entries)
      if (e.value >= 0.9) e.key,
  };
  bool isWatchedSeries(Item i) =>
      i.kind == Kind.series &&
      watchedSeries
          .contains(seriesKey(i.series.isNotEmpty ? i.series : i.name));

  // sementes do gosto do perfil, com peso por força/recência/conclusão
  final seeds = <Item>[];
  final seedWeight = <String, double>{};
  void addSeed(String key, double w) {
    final it = byKey[key];
    if (it == null || it.kind == Kind.live) return;
    if (!seedWeight.containsKey(key)) seeds.add(it);
    seedWeight[key] = (seedWeight[key] ?? 0) + w;
  }

  for (final k in a.likedKeys) {
    addSeed(k, 5); // gostei: sinal mais forte
  }
  for (final k in a.favKeys) {
    addSeed(k, 4); // favorito
  }
  for (var i = 0; i < a.historyKeys.length && i < 30; i++) {
    final k = a.historyKeys[i];
    final frac = a.progress[k] ?? 0;
    // concluiu = gostou (peso alto); abandonou no começo = peso baixo
    final w = (frac >= 0.9
            ? 3.0
            : frac > 0.3
                ? 1.8
                : 0.6) *
        (1 - i / 40);
    addSeed(k, w);
  }
  // séries com episódio marcado assistido também ensinam o gosto
  for (final i in a.pool) {
    if (isWatchedSeries(i)) addSeed(i.key, 2.5);
  }

  // não gostei: empurra gênero/categoria/elenco p/ baixo e sai das fileiras
  final negGenre = <String, double>{};
  final negCat = <String, double>{};
  final negCast = <String, double>{};
  for (final k in a.dislikedKeys) {
    final it = byKey[k];
    if (it == null) continue;
    negCat['${it.kind.index}|${it.group}'] =
        (negCat['${it.kind.index}|${it.group}'] ?? 0) + 2;
    for (final g in _genresOf(it, a)) {
      negGenre[g] = (negGenre[g] ?? 0) + 2;
    }
    for (final c in _castOf(it, a)) {
      negCast[c] = (negCast[c] ?? 0) + 1;
    }
  }

  double trendBonus(Item i) {
    var sc = 0.0;
    final rank = a.trendRank[i.key];
    if (rank != null && rank < 48) sc += (48 - rank) / 48 * 1.6;
    final f = a.features[i.key];
    if (f != null) {
      sc += (f.$4 / 100).clamp(0, 1.2); // popularidade em cache
      sc += (f.$5 / 100).clamp(0, 1) * 0.8; // nota comparável
    }
    final rating = double.tryParse(i.rating) ?? 0;
    if (rating > 0) sc += rating * 0.12;
    if (i.logo.isNotEmpty) sc += 0.2;
    return sc;
  }

  if (seeds.isEmpty) {
    // perfil novo, sem gosto ainda: só tendências da lista
    final highlights = a.pool
        .where((i) =>
            i.kind != Kind.live &&
            !completed.contains(i.key) &&
            !disliked.contains(i.contentId) &&
            !disliked.contains(i.key) &&
            !isWatchedSeries(i))
        .map((i) => (i, trendBonus(i)))
        .toList()
      ..sort((x, y) => y.$2.compareTo(x.$2));
    return (
      forYou: [for (final e in highlights.take(24)) e.$1],
      becauseTitle: '',
      because: const [],
      hasTaste: false,
    );
  }

  // perfil de gosto: gêneros, décadas, elenco, categorias e tipo
  final genreWeight = <String, double>{};
  final decadeWeight = <int, double>{};
  final castWeight = <String, double>{};
  final catWeight = <String, double>{};
  final kindWeight = <Kind, double>{};
  final tokenWeight = <String, double>{};
  for (final seed in seeds) {
    final w = seedWeight[seed.key]!;
    for (final g in _genresOf(seed, a)) {
      genreWeight[g] = (genreWeight[g] ?? 0) + w;
    }
    final year = _yearOf(seed, a);
    if (year > 0) {
      final decade = year ~/ 10 * 10;
      decadeWeight[decade] = (decadeWeight[decade] ?? 0) + w;
    }
    for (final c in _castOf(seed, a)) {
      castWeight[c] = (castWeight[c] ?? 0) + w;
    }
    catWeight['${seed.kind.index}|${seed.group}'] =
        (catWeight['${seed.kind.index}|${seed.group}'] ?? 0) + w;
    kindWeight[seed.kind] = (kindWeight[seed.kind] ?? 0) + w * 0.25;
    for (final t in _titleTokens(seed)) {
      tokenWeight[t] = (tokenWeight[t] ?? 0) + w * 0.4;
    }
  }
  // normaliza p/ um gosto forte não esmagar as tendências
  double norm(Map<dynamic, double> m, dynamic k, double cap) {
    final v = m[k] ?? 0;
    if (v <= 0) return 0;
    var maxV = 0.0;
    for (final x in m.values) {
      if (x > maxV) maxV = x;
    }
    return maxV <= 0 ? 0 : (v / maxV) * cap;
  }

  double tasteScore(Item i) {
    var sc = (kindWeight[i.kind] ?? 0) * 0.1;
    for (final g in _genresOf(i, a)) {
      sc += norm(genreWeight, g, 3.2) - (negGenre[g] ?? 0) * 0.9;
    }
    final year = _yearOf(i, a);
    if (year > 0) sc += norm(decadeWeight, year ~/ 10 * 10, 1.1);
    for (final c in _castOf(i, a)) {
      sc += norm(castWeight, c, 1.6) - (negCast[c] ?? 0) * 0.7;
    }
    sc += norm(catWeight, '${i.kind.index}|${i.group}', 1.4) -
        (negCat['${i.kind.index}|${i.group}'] ?? 0) * 0.8;
    for (final t in _titleTokens(i)) {
      sc += (tokenWeight[t] ?? 0) * 0.25;
    }
    return sc;
  }

  bool excluded(Item i) =>
      i.kind == Kind.live ||
      completed.contains(i.key) ||
      favs.contains(i.contentId) ||
      favs.contains(i.key) ||
      disliked.contains(i.contentId) ||
      disliked.contains(i.key) ||
      seedWeight.containsKey(i.key) ||
      isWatchedSeries(i);

  final scored = <(Item, double)>[];
  for (final i in a.pool) {
    if (excluded(i)) continue;
    // gosto manda (70%), tendência da lista completa (30%)
    final sc = tasteScore(i) + trendBonus(i);
    if (sc > 0.4) scored.add((i, sc));
  }
  scored.sort((x, y) => y.$2.compareTo(x.$2));
  // diversidade: no máximo 6 da mesma categoria na fileira
  final forYou = <Item>[];
  final perGroup = <String, int>{};
  for (final e in scored) {
    if (forYou.length >= 24) break;
    final g = '${e.$1.kind.index}|${e.$1.group}';
    if ((perGroup[g] ?? 0) >= 6) continue;
    perGroup[g] = (perGroup[g] ?? 0) + 1;
    forYou.add(e.$1);
  }

  // "Porque você assistiu X": semente mais recente do histórico
  // (senão a mais forte); parecidos por gênero/elenco/categoria/ano
  Item? seed;
  for (final k in a.historyKeys) {
    if (byKey[k] != null && byKey[k]!.kind != Kind.live) {
      seed = byKey[k];
      break;
    }
  }
  seed ??= seeds.reduce(
    (x, y) => (seedWeight[x.key] ?? 0) >= (seedWeight[y.key] ?? 0) ? x : y,
  );
  final seedGenres = _genresOf(seed, a);
  final seedCast = _castOf(seed, a);
  final seedYear = _yearOf(seed, a);
  final becauseScored = <(Item, double)>[];
  for (final i in a.pool) {
    if (i.key == seed.key || excluded(i)) continue;
    var sc = 0.0;
    sc += _genresOf(i, a).intersection(seedGenres).length * 2.2;
    sc += _castOf(i, a).intersection(seedCast).length * 2.6;
    if (i.kind == seed.kind && i.group == seed.group) sc += 2;
    if (i.kind == seed.kind) sc += 0.5;
    final y = _yearOf(i, a);
    if (seedYear > 0 && y > 0 && y ~/ 10 == seedYear ~/ 10) sc += 0.6;
    sc += trendBonus(i) * 0.35;
    if (sc >= 2.2) becauseScored.add((i, sc));
  }
  becauseScored.sort((x, y) => y.$2.compareTo(x.$2));
  final seedName =
      cleanSeriesName(seed.series.isNotEmpty ? seed.series : seed.name);
  return (
    forYou: forYou,
    becauseTitle: becauseScored.length >= 4 ? seedName : '',
    because: [for (final e in becauseScored.take(24)) e.$1],
    hasTaste: true,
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
    Theme.of(context); // redesenha ao trocar claro/escuro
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
                            fontWeight: FontWeight.w600,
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
                          decoration: InputDecoration(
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
                        Text(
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
                      Text(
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
                                    style: TextStyle(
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
String audioLabelOf(Item it) => it.audioLabel;

class AudioBadge extends StatelessWidget {
  const AudioBadge({super.key, required this.item, this.compact = false});
  final Item item;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    final label = audioLabelOf(item);
    final known = label != 'Áudio não informado';
    // Conhecido: selo amarelo. Desconhecido: só texto discreto, sem
    // barra/faixa chamando atenção (e fora dos cards — ver Poster).
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 9,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: known ? accent : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: known ? accent : muted.withValues(alpha: 0.45),
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: compact ? 11 : 13,
          fontWeight: known ? FontWeight.w600 : FontWeight.w500,
          color: known ? ink : muted,
        ),
      ),
    );
  }
}

/// Imagem de arte com conferência de proporção real: se a candidata
/// carregar comprida demais p/ pôster ou vertical demais p/ backdrop
/// (ou falhar), tenta a próxima limpa e enfileira enriquecimento.
/// Nunca distorce: sempre BoxFit.cover dentro do slot travado.
class ArtworkImage extends StatefulWidget {
  const ArtworkImage({
    super.key,
    required this.item,
    required this.candidates,
    required this.backdrop,
    required this.fallback,
    this.cacheWidth,
    this.cacheHeight,
  });
  final Item item;
  final List<String> candidates;
  final bool backdrop;
  final Widget fallback;
  final int? cacheWidth, cacheHeight;
  @override
  State<ArtworkImage> createState() => _ArtworkImageState();
}

class _ArtworkImageState extends State<ArtworkImage> {
  int _idx = 0;
  String _sig = '';
  String _probed = '';
  bool _contain = false;

  bool _ratioOk(double ratio) => widget.backdrop ? ratio >= 1.2 : ratio <= 1.35;

  ImageProvider _provider(String url) => ResizeImage(
        NetworkImage(url),
        width: widget.cacheWidth,
        height: widget.cacheHeight,
        // fit: limita os dois lados sem distorcer nem decodificar a
        // imagem original gigante da lista. exact esticava o decode
        // e ainda escondia a proporção real do probe.
        policy: ResizeImagePolicy.fit,
      );

  void _next() {
    // Erro de imagem não derruba o app: tenta a próxima candidata
    // (TMDB -> lista) e só enfileira enriquecimento com cooldown.
    if (mounted && _idx < widget.candidates.length - 1) {
      setState(() {
        _idx++;
        _contain = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _probe();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sig = widget.candidates.join('|');
    if (sig != _sig) {
      _sig = sig;
      _idx = 0;
      _contain = false;
    }
    if (_idx >= widget.candidates.length) return widget.fallback;
    final url = widget.candidates[_idx];
    return Image(
      image: _provider(url),
      key: ValueKey('arte-${widget.item.key}-$url'),
      fit: _contain ? BoxFit.contain : BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      filterQuality: FilterQuality.low,
      gaplessPlayback: false,
      // Enquanto carrega, fundo limpo (não placeholder com título
      // piscando quando a capa existe).
      frameBuilder: (_, child, frame, __) =>
          frame == null ? ColoredBox(color: panel) : child,
      loadingBuilder: (_, child, progress) =>
          progress == null ? child : ColoredBox(color: panel),
      errorBuilder: (_, __, ___) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _next());
        return widget.fallback;
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _probe();
  }

  void _probe() {
    if (_idx >= widget.candidates.length) return;
    final url = widget.candidates[_idx];
    if (_probed == url) return;
    _probed = url;
    final stream =
        _provider(url).resolve(createLocalImageConfiguration(context));
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        final w = info.image.width.toDouble();
        final h = info.image.height.toDouble();
        if (h > 0 && !_ratioOk(w / h) && mounted) {
          // Proporção estranha: tenta a próxima fonte; se for a
          // última capa, mostra inteira (contain) em vez de cortar
          // ou cair no placeholder tendo capa.
          if (_idx < widget.candidates.length - 1) {
            _next();
          } else if (!_contain) {
            setState(() => _contain = true);
          }
        }
      },
      onError: (_, __) => stream.removeListener(listener),
    );
    stream.addListener(listener);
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
    this.onLongPress,
    this.scaleOnFocus = false,
    this.ensureAlignment = 0.5,
  });
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool autofocus;
  final VoidCallback? onFocus;
  final FocusNode? focusNode;
  final bool ensureVisibleOnFocus;
  // cards: cresce um pouco ao focar (transição leve, Lite)
  final bool scaleOnFocus;
  final double ensureAlignment;
  @override
  State<FocusBox> createState() => _FocusBoxState();
}

class _FocusBoxState extends State<FocusBox> {
  bool on = false;
  static DateTime _lastFocusScroll = DateTime.fromMillisecondsSinceEpoch(0);
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    return InkWell(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      canRequestFocus: true,
      // foco visível é só a borda branca explícita do card abaixo;
      // splash/highlight/focusColor do Material ficam transparentes
      // p/ não pintar o contêiner inteiro com cor de tema/destaque
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      // Defesa em profundidade: card/botão atrás do player nunca
      // ativa, mesmo se um evento residual chegar ao foco antigo.
      onTap: () {
        if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) {
          return;
        }
        widget.onTap();
      },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) {
                return;
              }
              widget.onLongPress!.call();
            },
      onFocusChange: (v) {
        setState(() => on = v);
        if (v && !PlayerRouteGuard.isOpen && !PlayerRouteGuard.transitioning) {
          navClick();
          widget.onFocus?.call();
          if (!widget.ensureVisibleOnFocus) return;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            // toque isolado: desliza 160ms. Segurando a seta:
            // sem fila de animações, acompanha o foco na hora.
            final now = DateTime.now();
            final rapid = now.difference(_lastFocusScroll) <
                const Duration(milliseconds: 190);
            _lastFocusScroll = now;
            Scrollable.ensureVisible(
              context,
              alignment: widget.ensureAlignment,
              duration:
                  rapid ? Duration.zero : const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
            );
          });
        }
      },
      // transição leve ao passar o foco: só transform + borda,
      // 130ms, sem redesenhar a fileira (Lite). A escala de 1.03
      // cabe no respiro de 6/8 do card: não corta os vizinhos.
      child: AnimatedScale(
        scale: on && widget.scaleOnFocus ? 1.045 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              width: 3,
              color: on ? accent : Colors.transparent,
            ),
            // sombra só no focado: contorno branco legível também
            // sobre fundo claro, sem pesar nos demais cards.
            boxShadow: on
                ? const [
                    BoxShadow(
                      color: Color(0x99000000),
                      blurRadius: 8,
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class Poster extends StatelessWidget {
  const Poster({
    super.key,
    required this.item,
    required this.onTap,
    this.autofocus = false,
    this.onFocus,
    this.width = posterCardWidth, // pôster 2:3 enxuto p/ Lite
    this.horizontal = false, // só Ao vivo/banner é horizontal
    this.focusNode,
    this.ensureVisibleOnFocus = true,
    this.onLongPress,
  });
  final Item item;
  final VoidCallback? onLongPress;
  final VoidCallback onTap;
  final bool autofocus;
  final VoidCallback? onFocus;
  final double width;
  final bool horizontal;
  final FocusNode? focusNode;
  final bool ensureVisibleOnFocus;
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    final displayName = displayTitleOf(item);
    final fav = AppState.isFav(item);
    final prog = AppState.progressOf(item);
    final covers = horizontal
        ? AppState.backdropCandidates(item)
        : AppState.posterCandidates(item);
    final metaBadge = MetadataCache.forItem(item)?.badge ?? '';
    // metadados em 1 linha truncada; áudio desconhecido não entra
    // (nada de "Áudio não informado" repetido em todo card)
    final audio = audioLabelOf(item);
    final metaLine = [
      if (item.kind == Kind.series && item.episode > 0)
        'T${item.season} • E${item.episode}'
      else if (item.group.isNotEmpty)
        item.group,
      if (audio != 'Áudio não informado') audio,
    ].join('  •  ');
    Widget fallback() => ColoredBox(
          key: ValueKey('sem-capa-${item.key}'),
          color: panel,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    item.kind == Kind.live
                        ? Icons.live_tv
                        : Icons.movie_outlined,
                    color: muted,
                    size: 34,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    displayName,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: fg,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Grade: preenche a célula (sem encolher/comprimir conforme a
        // tela). Fileira horizontal: largura fixa. O respiro de foco
        // é sempre o mesmo padding (6 lateral / 8 vertical).
        final baseW = horizontal ? horizontalCardWidth : width;
        final w = constraints.maxWidth.isFinite
            ? (constraints.maxWidth - 12).clamp(48.0, 420.0)
            : baseW;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: FocusBox(
            scaleOnFocus: true, // cresce leve ao focar, sem cortar vizinhos
            onLongPress: onLongPress,
            autofocus: autofocus,
            onTap: onTap,
            onFocus: onFocus,
            focusNode: focusNode,
            ensureVisibleOnFocus: ensureVisibleOnFocus,
            child: SizedBox(
              width: w,
              child: AspectRatio(
                // proporção travada: pôster 2:3; banner/Continuar 16:9
                aspectRatio: horizontal ? 16 / 9 : 2 / 3,
                child: Container(
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ArtworkImage(
                        item: item,
                        candidates: covers,
                        backdrop: horizontal,
                        fallback: fallback(),
                        // decode perto do slot real (não original):
                        // pôster ~176x264, horizontal ~288x162.
                        cacheWidth: (w * 1.15).round(),
                        cacheHeight: (horizontal ? w * 0.65 : w * 1.73).round(),
                      ),
                      // referência: pôster vertical limpo, sem texto
                      // embaixo/sobre a capa. O card horizontal largo
                      // (Continuar/Ao vivo) mantém título pequeno.
                      if (horizontal)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(10, 22, 10, 9),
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
                                    maxLines: horizontal ? 1 : 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white,
                                    ),
                                  ),
                                  if (metaLine.isNotEmpty)
                                    Text(
                                      metaLine,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Colors.white70,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (metaBadge.isNotEmpty && horizontal)
                        Positioned(
                          top: 4,
                          left: 4,
                          child: IgnorePointer(
                            child: Container(
                              constraints: BoxConstraints(maxWidth: w - 40),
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
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (fav)
                        const Positioned(
                          top: 4,
                          right: 4,
                          child: IgnorePointer(
                            child: Icon(Icons.star, color: accent, size: 18),
                          ),
                        ),
                      if (prog > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: LinearProgressIndicator(
                              value: AppState.progressFraction(item),
                              minHeight: 4,
                              backgroundColor: const Color(0x3310233B),
                              valueColor: const AlwaysStoppedAnimation(accent),
                            ),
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
/// Única porta de entrada do player: adquire a trava, tira o foco da
/// tela anterior e só libera 700 ms depois do retorno. Assim o OK que
/// abriu (ou o Voltar que fechou) não ativa botão residual embaixo.
/// Rota do player opaca, preta e sem transição: nada da tela de
/// baixo (detalhes claros/Hero) pisca durante abrir/fechar/trocar
/// episódio. maintainState preserva a tela anterior p/ voltar.
PageRouteBuilder<void> playerRoute({
  required Item item,
  List<Item> queue = const [],
  List<Item> episodes = const [],
  List<Item> liveList = const [],
}) {
  return PageRouteBuilder<void>(
    settings: const RouteSettings(name: 'player'),
    opaque: true,
    barrierColor: Colors.black,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, __, ___) => PlayerPage(
      item: item,
      queue: queue,
      episodes: episodes,
      liveList: liveList,
    ),
  );
}

Future<void> pushPlayer(
  BuildContext context, {
  required Item item,
  List<Item> queue = const [],
  List<Item> episodes = const [],
  List<Item> liveList = const [],
}) async {
  if (!PlayerRouteGuard.tryAcquire()) return;
  // Não desfocar p/ o escopo da tela de baixo: o player assume o
  // foco primário no initState (nó próprio) e consome a tecla antes
  // dos atalhos globais. Desfocar aqui deixava o card antigo como
  // dono do OK/setas atrás do vídeo.
  try {
    await Navigator.push<void>(
      context,
      playerRoute(
        item: item,
        queue: queue,
        episodes: episodes,
        liveList: liveList,
      ),
    );
  } finally {
    await PlayerRouteGuard.releaseAfterClose();
  }
}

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
  const _PlayerAction(this.icon, this.label, this.run, {this.group = 1});
  final IconData icon;
  final String label;
  final VoidCallback run;
  final int group; // 1 centro, 2 direita
}

class _PlayerPageState extends State<PlayerPage> {
  // Nó de foco exclusivo do player. Sem ele, o foco primário ficava
  // no card/botão da Home/detalhes: o HardwareKeyboard tratava a
  // tecla, mas o FocusManager também a despachava e o atalho global
  // (select/enter = ActivateIntent, setas = DirectionalFocusIntent)
  // ativava/movia a tela de baixo ao mesmo tempo.
  final _keyFocusNode = FocusNode(debugLabel: 'CinemaxPlayerKeys');
  late Item item = widget.item;
  // Canais do player ao vivo: lista recebida ou, se quem abriu não
  // passou (Home/busca/detalhes), todos os canais do catálogo.
  List<Item> get _liveChannels => widget.liveList.isNotEmpty
      ? widget.liveList
      : (AppState.catalog?.live ?? const <Item>[]);
  static const seekStep = 5; // adiantar/voltar: 5s (pedido do Fábio)

  // Lista completa de episódios (para anterior/próximo) e fila de próximos.
  // Antes o player dependia só da fila passada por quem abriu: se viesse
  // vazia, pular episódio não fazia nada e não havia episódio anterior.
  List<Item> episodesAll = const [];
  List<Item> queue = const [];
  bool _episodesLoading = false;

  bool _goingNext = false;
  String _osdMsg = '';
  Timer? _msgTimer;
  // media_kit/libmpv (mesma família robusta do ExoPlayer/Media3, sem
  // trocar o player que já funciona): buffer menor p/ Fire Stick 32 bits.
  late final player = Player(
    configuration: PlayerConfiguration(
      // metade do limite configurado (teto seguro no Lite)
      bufferSize: (PlayerSettings.bufferLimitMb ~/ 2) * 1024 * 1024,
      title: 'Cinemax',
    ),
  );
  bool _triedAltFormat = false;

  /// Formato de fluxo (ao vivo): Padrão mantém o link da lista;
  /// MPEGTS/HLS troca só a extensão .ts/.m3u8. Se falhar, o erro
  /// tenta o formato alternativo uma vez (fallback, sem loop).
  String _streamUrl(Item it, {bool alternate = false}) {
    if (it.kind != Kind.live) return it.url;
    var fmt = PlayerSettings.streamFormat;
    if (alternate) fmt = fmt == 'hls' ? 'ts' : 'hls';
    if (fmt == 'padrao') return it.url;
    final ext = fmt == 'hls' ? 'm3u8' : 'ts';
    return it.url.replaceFirst(
      RegExp(r'\.(ts|m3u8)(\?.*)?$', caseSensitive: false),
      '.$ext',
    );
  }

  late final controller = VideoController(player);
  final subs = <StreamSubscription>[];
  bool controls = true, error = false, showChannels = false;
  bool _opening = true, _buffering = false;
  double _bufferingPct = 0;
  int _errorSel = 0; // 0 tentar de novo, 1 voltar
  bool _autoQuality = true;
  String? _manualTrackId; // faixa escolhida à mão (null = Automática)
  int _qualityFallbacks = 0; // descidas por falha, com teto (sem loop)
  Timer? _qualityWatchdog; // faixa manual que não abre -> desce
  Timer? _openWatchdog; // abertura que não sai do lugar -> recupera
  bool _closing = false; // fechando: ignora teclas/retornos tardios
  final DateTime _openedAt = DateTime.now();
  String _completedHandledKey = ''; // fim real tratado uma vez/abertura
  String _lastOpenedKey = '';
  String _menuHint = '';
  int _bufferStalls = 0;
  DateTime _lastStall = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _qualityChangedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _qualityCapped = false; // teto 1080p aplicado uma vez
  DateTime? _stableSince; // reprodução estável zera tentativas
  int _errorToken = 0; // reabertura de erro sem duplicar

  // Navegação determinística, sem depender do foco do Flutter (que se
  // perdia ao esconder os controles e fazia as teclas "não funcionarem"
  // no Fire Stick). _sel = botão selecionado; -1 = nenhum (OK pausa,
  // setas adiantam/voltam), -2 = seta ← de sair (canto superior
  // esquerdo), -3 = badge de qualidade (canto superior direito).
  // ↑ vai primeiro para a seta de sair; ↓ desce p/ barra e ícones.
  int _sel = -1;
  int _menuReturnSel = -1; // foco devolvido ao fechar o menu
  int _channelSel = 0; // canal selecionado na lista de canais
  final _channelScroll = ScrollController();
  double _bufferAheadSec = 0; // segundos já baixados à frente
  int _lastKnownPosMs = 0; // ponto exato p/ reconexão
  bool _userSeeked = false; // busca manual libera salvar p/ trás
  int _bufferTunedFor = -1; // altura p/ qual o buffer já foi ajustado
  bool _scrubMode = false;
  double? _scrubPreview; // segundos, enquanto busca na barra
  int _countdownSel = 0; // 0 = assistir agora, 1 = cancelar

  // Menu de faixas dentro do player (sem diálogo, sem foco): setas
  // cima/baixo escolhem, OK confirma, Voltar fecha.
  final _menuScroll = ScrollController();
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
  // legenda: tamanho e cor salvos (valem p/ próximos vídeos)
  int _subSizeIdx = (prefs.getInt('sub_size') ?? 1).clamp(0, 3);
  int _subColorIdx = (prefs.getInt('sub_color') ?? 0).clamp(0, 3);
  static const _subSizes = [24.0, 32.0, 40.0, 50.0];
  static const _subSizeNames = ['Pequena', 'Média', 'Grande', 'Extra grande'];
  static const _subColors = [
    Color(0xFFFFFFFF),
    Color(0xFFFFEB3B),
    Color(0xFF4DD0E1),
    Color(0xFFA5D6A7),
  ];
  static const _subColorNames = ['Branca', 'Amarela', 'Ciano', 'Verde'];
  double _volume = (prefs.getDouble('player_volume') ?? 100).clamp(0, 100);
  DateTime? _backArmedAt;
  Timer? _backArmTimer;
  DateTime _lastBackAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPosCheck = DateTime.fromMillisecondsSinceEpoch(0);
  bool nextCancelled = false;
  Timer? hideTimer, saveTimer, countdownTimer;
  // Fire OS pode entrar na espera mesmo com o wakelock comum se a
  // janela perder a flag; reforçamos pelo canal nativo enquanto toca
  // e liberamos depois de pausa longa ou ao fechar o player.
  static const _screenChannel = MethodChannel('fsociedade/screen');
  Timer? _screenAwakeTimer;
  Timer? _screenReleaseTimer;
  bool _screenAwake = false;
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

  Future<void> _applyScreenAwake(bool awake) async {
    _screenAwake = awake;
    try {
      if (awake) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}
    try {
      await _screenChannel.invokeMethod<void>(
        'setKeepScreenOn',
        <String, bool>{'enabled': awake},
      );
    } catch (_) {
      // APK antigo sem o canal nativo: o wakelock acima continua valendo.
    }
  }

  void _keepScreenAwake() {
    if (_closing) return;
    _screenReleaseTimer?.cancel();
    _screenReleaseTimer = null;
    unawaited(_applyScreenAwake(true));
    _screenAwakeTimer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      if (_closing || !_screenAwake) return;
      if (player.state.playing ||
          _opening ||
          _buffering ||
          nextCountdown >= 0) {
        unawaited(_applyScreenAwake(true));
      }
    });
  }

  void _scheduleScreenRelease() {
    if (_closing ||
        player.state.playing ||
        _opening ||
        _buffering ||
        nextCountdown >= 0) {
      return;
    }
    _screenReleaseTimer?.cancel();
    _screenReleaseTimer = Timer(const Duration(minutes: 10), () {
      if (_closing ||
          player.state.playing ||
          _opening ||
          _buffering ||
          nextCountdown >= 0) {
        return;
      }
      _screenAwakeTimer?.cancel();
      _screenAwakeTimer = null;
      unawaited(_applyScreenAwake(false));
    });
  }

  void _releaseScreenAwake() {
    _screenAwakeTimer?.cancel();
    _screenAwakeTimer = null;
    _screenReleaseTimer?.cancel();
    _screenReleaseTimer = null;
    unawaited(_applyScreenAwake(false));
  }

  @override
  void initState() {
    super.initState();
    episodesAll = _buildEpisodes();
    queue = _buildQueue();
    playerFullscreen.value = true; // sem margem segura: 100% da tela
    // Reafirma após o 1º frame: se o aviso acima for engolido durante
    // a construção da rota, a margem global (gradiente azul) ficava
    // em volta do vídeo como uma borda grossa.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closing) playerFullscreen.value = true;
    });
    // tela cheia paisagem, escondendo barras do sistema
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    // fullscreen preto absoluto: barras do sistema pretas, nenhuma
    // cor do tema em borda/outline/sombra do wrapper ou do vídeo
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.black,
      systemNavigationBarColor: Colors.black,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
    ));
    _configureMpv();
    // Autoridade única das teclas, em duas camadas complementares:
    // 1) HardwareKeyboard executa a ação do player;
    // 2) early handler do FocusManager consome a MESMA tecla antes
    //    dos atalhos/foco, p/ ela nunca ativar Home/detalhes atrás.
    // Retornar true no HardwareKeyboard, sozinho, não bloqueia o
    // FocusManager (o Flutter despacha p/ os dois) — era o vazamento
    // do OK p/ outro título ao pausar/abrir legenda.
    HardwareKeyboard.instance.addHandler(_hardwareKeys);
    FocusManager.instance.addEarlyKeyEventHandler(_consumeFocusKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closing) _keyFocusNode.requestFocus();
    });
    _keepScreenAwake();
    AppState.pushHistory(item);
    subs.add(player.stream.error.listen((_) => _onError()));
    subs.add(player.stream.duration.listen((dur) {
      // alguns streams ignoram o start: busca o ponto salvo assim que
      // a duração aparece, até a posição chegar lá
      if (_resumePending &&
          dur.inMilliseconds > _resumeTargetMs &&
          _resumeSeeks < 20) {
        _resumeSeeks++;
        player.seek(Duration(milliseconds: _resumeTargetMs));
      }
    }));
    subs.add(player.stream.buffering.listen(_onBuffering));
    subs.add(player.stream.track.listen((_) {
      _tuneBufferForTrack();
      if (mounted && !_closing) setState(() {});
    }));
    subs.add(player.stream.buffer.listen((buf) {
      final ahead = (buf - player.state.position).inMilliseconds / 1000.0;
      final rounded = ahead < 0 ? 0.0 : ahead;
      // Lite: só redesenha quando o segundo inteiro muda
      if (mounted && rounded.round() != _bufferAheadSec.round()) {
        setState(() => _bufferAheadSec = rounded);
      } else {
        _bufferAheadSec = rounded;
      }
    }));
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
          _keepScreenAwake();
          _stableSince ??= DateTime.now();
          _openWatchdog?.cancel();
          if (!_buffering) _qualityWatchdog?.cancel();
          if (mounted && _opening) setState(() => _opening = false);
        } else {
          _stableSince = null;
          _saveProgress();
          _scheduleScreenRelease();
        }
      }),
    );
    subs.add(
      player.stream.completed.listen((done) {
        if (!done || _closing || !mounted) return;
        if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
        final endKey = '${item.key}|$_openToken';
        if (_completedHandledKey == endKey) return;
        _completedHandledKey = endKey;
        if (isLive) {
          _onError();
        } else if (queue.isNotEmpty) {
          _startNextCountdown(immediate: true);
        } else if (item.kind == Kind.series && !nextCancelled) {
          // terminou sem fila montada: busca os episódios e pula
          unawaited(_ensureEpisodes().then((_) {
            if (mounted && queue.isNotEmpty && !nextCancelled) {
              _startNextCountdown(immediate: true);
            }
          }));
        }
      }),
    );
    subs.add(
      player.stream.position.listen((pos) {
        // durante a retomada, posição perto do zero NÃO vira o ponto
        // conhecido (era assim que o progresso era sobrescrito)
        if (pos.inMilliseconds > 0 && !_resumePending) {
          _lastKnownPosMs = pos.inMilliseconds;
        }
        final now = DateTime.now();
        final dur = player.state.duration;
        // fim do episódio: checagem rápida (1s), sem depender só do
        // evento "completed" do mpv, que nem todo stream emite
        if (!isLive &&
            dur > Duration.zero &&
            pos >= dur - const Duration(milliseconds: 1500) &&
            player.state.playing &&
            nextCountdown < 0 &&
            !nextCancelled &&
            _completedHandledKey != '${item.key}|$_openToken') {
          _completedHandledKey = '${item.key}|$_openToken';
          if (queue.isNotEmpty) {
            _startNextCountdown(immediate: true);
          } else if (item.kind == Kind.series) {
            unawaited(_ensureEpisodes());
          }
        }
        if (now.difference(_lastPosCheck) < const Duration(seconds: 5)) return;
        _lastPosCheck = now;
        _maybeStepUpQuality();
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
    // salva a cada 2s tocando (e na pausa/fechar): fechar de repente
    // perde no máximo 2 segundos
    saveTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (player.state.playing) _saveProgress();
    });
    _prefetchNext();
    unawaited(player.setVolume(_volume));
    // série que entrou sem a lista de episódios (Continuar assistindo
    // do Xtream): busca sozinho p/ o próximo episódio funcionar
    unawaited(_ensureEpisodes());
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
        // buffer adaptativo com teto de memória do Lite: faixa leve
        // guarda mais segundos (rede fraca aguenta), faixa pesada
        // guarda menos segundos — o teto em MB nunca sobe.
        await native.setProperty('cache-secs', '20');
        await native.setProperty('demuxer-readahead-secs', '12');
        final limitBytes = PlayerSettings.bufferLimitMb * 1024 * 1024;
        await native.setProperty('demuxer-max-bytes', '$limitBytes');
        await native.setProperty(
            'demuxer-max-back-bytes', '${limitBytes ~/ 6}');
        // decoder/áudio/pixel das Configurações, cada um com
        // fallback seguro: se o mpv recusar, o resto continua.
        Future<void> safe(String k, String v) async {
          try {
            await native.setProperty(k, v);
          } catch (_) {}
        }

        await safe(
            'hwdec', PlayerSettings.decoder == 'software' ? 'no' : 'auto-safe');
        await safe(
            'ao', PlayerSettings.audioHardware ? 'opensles' : 'audiotrack');
        if (PlayerSettings.pixelOpenGl) {
          await safe('vo', 'gpu');
          await safe('gpu-api', 'opengl');
        }
        await native.setProperty('network-timeout', '15');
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

  String _qualityLabelOf(VideoTrack t) {
    final h = t.h ?? 0;
    final parts = <String>[
      if (h > 0)
        '${h}p'
      else if ((t.w ?? 0) > 0)
        '${t.w}×${t.h ?? '?'}'
      else
        'Faixa ${t.id}',
      if ((t.bitrate ?? 0) > 0)
        '${((t.bitrate! / 100000) / 10).toStringAsFixed(1).replaceAll('.', ',')} Mbps',
      if ((t.codec ?? '').isNotEmpty) t.codec!.toUpperCase(),
    ];
    return parts.join(' • ');
  }

  /// HUD discreto: qualidade real da faixa atual (nada inventado).
  String get _qualityHud {
    final cur = player.state.track.video;
    final tracks = _videoTracks();
    VideoTrack? match;
    for (final t in tracks) {
      if (t.id == cur.id) match = t;
    }
    final base = match != null
        ? _qualityLabelOf(match).split(' • ').first
        : ((cur.h ?? 0) > 0 ? '${cur.h}p' : '');
    if (_autoQuality) return base.isEmpty ? 'Auto' : 'Auto • $base';
    return base.isEmpty ? 'Manual' : base;
  }

  void _debugQuality(String msg) {
    if (kDebugMode) debugPrint('[Cinemax] qualidade: $msg');
  }

  Future<void> _setHlsBitrateCap(int bps) async {
    try {
      final native = player.platform;
      if (native is NativePlayer) {
        await native.setProperty('hls-bitrate', '$bps');
      }
    } catch (_) {}
  }

  /// Automática: mpv escolhe a variante HLS com teto conservador e o
  /// app desce um degrau se travar (ver _onBuffering/_capQualityOnce).
  Future<void> _applyAutoQuality() async {
    _autoQuality = true;
    _manualTrackId = null;
    _qualityWatchdog?.cancel();
    await _setHlsBitrateCap(4000000);
    await player.setVideoTrack(VideoTrack.auto());
    _qualityCapped = false;
    _debugQuality('automática (teto 4 Mbps / 1080p)');
  }

  /// Manual: faixa real detectada pelo media_kit. Se não abrir/travar
  /// (ex.: HEVC/HDR pesado p/ o Lite), o watchdog desce sozinho.
  Future<void> _applyManualQuality(VideoTrack t) async {
    _autoQuality = false;
    _manualTrackId = t.id;
    _qualityChangedAt = DateTime.now();
    await player.setVideoTrack(t);
    _debugQuality('manual ${_qualityLabelOf(t)}');
    _qualityWatchdog?.cancel();
    _qualityWatchdog = Timer(const Duration(seconds: 12), () {
      if (!mounted || _closing) return;
      if (_buffering || _opening || error) {
        _fallbackQuality('faixa manual não estabilizou');
      }
    });
  }

  /// Descida por falha, com teto: faixa menor (preferindo não-HEVC)
  /// ou volta p/ Automática com teto menor. Nunca em loop.
  bool _fallbackQuality(String reason) {
    if (_qualityFallbacks >= 3 || _closing) return false;
    final tracks = _videoTracks();
    if (tracks.length <= 1) return false;
    final curId = _manualTrackId ?? player.state.track.video.id;
    var idx = tracks.indexWhere((t) => t.id == curId);
    if (idx < 0) idx = tracks.length - 1;
    if (idx <= 0) {
      // já na menor: Automática com teto bem menor
      _qualityFallbacks++;
      _debugQuality('fallback p/ automática enxuta ($reason)');
      unawaited(_setHlsBitrateCap(1500000));
      _autoQuality = true;
      _manualTrackId = null;
      unawaited(player.setVideoTrack(VideoTrack.auto()));
      return true;
    }
    var next = tracks[idx - 1];
    final codec = (tracks[idx].codec ?? '').toLowerCase();
    if (codec.contains('hevc') || codec.contains('265')) {
      // HEVC/HDR falhou: prefere a maior faixa não-HEVC abaixo dela
      final nonHevc = tracks.take(idx).where((t) {
        final c = (t.codec ?? '').toLowerCase();
        return !c.contains('hevc') && !c.contains('265');
      }).toList();
      if (nonHevc.isNotEmpty) next = nonHevc.last;
    }
    _qualityFallbacks++;
    _debugQuality('fallback p/ ${_qualityLabelOf(next)} ($reason)');
    _say('Ajustando qualidade: ${_qualityLabelOf(next).split(' • ').first}');
    unawaited(_applyManualQuality(next));
    return true;
  }

  // Qualidade adaptativa: teto 1080p na Automática; se travar, desce
  // um degrau e não oscila de volta. Manual desliga o automático.
  void _capQualityOnce() {
    if (_qualityCapped || !_autoQuality) return;
    final tracks = _videoTracks();
    if (tracks.isEmpty) return;
    _qualityCapped = true;
    final over = tracks.where((t) => (t.h ?? 0) > 1080).toList();
    if (over.isEmpty) return;
    final ok = tracks.where((t) => (t.h ?? 0) <= 1080).toList();
    if (ok.isNotEmpty) player.setVideoTrack(ok.last);
  }

  /// Ajusta o buffer à faixa atual sem passar do teto do Lite:
  /// 480p guarda ~30s, 720p ~20s, 1080p+ ~12s (bytes limitados).
  void _tuneBufferForTrack() {
    final h = player.state.track.video.h ?? 0;
    if (h <= 0 || h == _bufferTunedFor) return;
    _bufferTunedFor = h;
    final secs = h <= 480 ? 30 : (h <= 720 ? 20 : 12);
    unawaited(() async {
      try {
        final native = player.platform;
        if (native is NativePlayer) {
          await native.setProperty('cache-secs', '$secs');
          await native.setProperty(
              'demuxer-readahead-secs', '${(secs * 2) ~/ 3}');
        }
      } catch (_) {}
    }());
  }

  /// Automática sobe de novo quando a conexão prova que aguenta:
  /// 45s sem travar, buffer folgado à frente, um degrau por vez,
  /// nunca acima de 1080p no Lite. Sem oscilar (espera longa).
  void _maybeStepUpQuality() {
    if (!_autoQuality || _opening || _buffering || error || _closing) {
      return;
    }
    if (!player.state.playing || _bufferAheadSec < 10) return;
    final now = DateTime.now();
    if (now.difference(_lastStall) < const Duration(seconds: 45)) return;
    if (now.difference(_qualityChangedAt) < const Duration(seconds: 45)) {
      return;
    }
    final tracks = _videoTracks();
    if (tracks.length <= 1) return;
    final idx = tracks.indexWhere((t) => t.id == player.state.track.video.id);
    if (idx < 0 || idx >= tracks.length - 1) return;
    final next = tracks[idx + 1];
    if ((next.h ?? 0) > 1080) return; // teto do Lite
    _qualityChangedAt = now;
    _debugQuality('conexão estável: subindo p/ ${_qualityLabelOf(next)}');
    unawaited(player.setVideoTrack(next));
  }

  void _onBuffering(bool buffering) {
    if (!mounted) return;
    if (buffering) {
      _keepScreenAwake();
      _lastStall = DateTime.now();
      _stableSince = null;
    }
    if (_buffering != buffering) setState(() => _buffering = buffering);
    if (!buffering) {
      if (player.state.playing) {
        _keepScreenAwake();
      } else {
        _scheduleScreenRelease();
      }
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
    // travou com buffer folgado à frente = soluço passageiro, não desce
    if (_bufferAheadSec > 8) return;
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
    _debugQuality('travou: descendo p/ ${_qualityLabelOf(tracks[idx - 1])}');
    player.setVideoTrack(tracks[idx - 1]);
  }

  void _prefetchNext() {
    // enriquecimento do próximo episódio entra na fila de baixa
    // prioridade, que pausa durante a reprodução — nada disputa
    // rede/CPU com o vídeo no Fire TV Lite
    if (queue.isEmpty) return;
    EnrichmentQueue.enqueue([queue.first]);
  }

  DateTime _resumeStartedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool get _resumePending =>
      _resumeTargetMs > 10000 &&
      !_userSeeked &&
      DateTime.now().difference(_resumeStartedAt) <
          const Duration(seconds: 60) &&
      player.state.position.inMilliseconds < _resumeTargetMs - 8000;

  void _saveProgress({bool forceWrite = false}) {
    if (isLive || _resumePending) return;
    final pos = player.state.position.inMilliseconds;
    // nunca sobrescreve ponto salvo bem à frente com posição perto
    // do começo (stream que ignorou o start), salvo busca manual
    if (!_userSeeked &&
        _resumeTargetMs > 10000 &&
        pos < _resumeTargetMs - 15000) {
      return;
    }
    if (pos > 0) _lastKnownPosMs = pos;
    AppState.saveProgressMs(
      item,
      pos,
      player.state.duration.inMilliseconds,
      forceWrite: forceWrite,
    );
  }

  Future<void> _open(Item it, {bool resume = false, int? resumeMs}) async {
    final token = ++_openToken;
    _keepScreenAwake();
    setState(() {
      error = false;
      _opening = true;
      _errorSel = 0;
      nextCountdown = -1;
    });
    // retoma no ponto exato: start na abertura + seek de confirmação
    // (stream que ignora o start não volta mais para o começo)
    var startMs = (resume && it.kind != Kind.live)
        ? (resumeMs ?? AppState.progressMsOf(it))
        : 0;
    if (resume && startMs <= 3000) {
      // reconexão sem posição conhecida não apaga o ponto salvo
      startMs = AppState.progressMsOf(it);
    }
    _resumeTargetMs = startMs;
    _resumeSeeks = 0;
    _userSeeked = false;
    if (startMs > _lastKnownPosMs) _lastKnownPosMs = startMs;
    _resumeStartedAt = DateTime.now();
    _qualityCapped = false;
    // fallbacks só zeram em conteúdo novo: reabrir o mesmo vídeo por
    // erro mantém a contagem (teto real, sem loop de recuperação)
    if (_lastOpenedKey != it.key) {
      _lastOpenedKey = it.key;
      _qualityFallbacks = 0;
      _triedAltFormat = false;
    }
    // abertura travada (rede/mídia): recupera uma vez por abertura —
    // desce a qualidade se houver faixa menor, senão cai p/ o erro
    // com "Tentar de novo" (sem girar para sempre)
    _openWatchdog?.cancel();
    _openWatchdog = Timer(const Duration(seconds: 30), () {
      if (!mounted || _closing || token != _openToken) return;
      if (_opening && !player.state.playing && !error) {
        if (!_fallbackQuality('abertura demorou demais')) _onError();
      }
    });
    await player.open(
      Media(
        _streamUrl(it, alternate: _triedAltFormat),
        start: startMs > 3000 ? Duration(milliseconds: startMs) : null,
      ),
    );
    if (!mounted || token != _openToken) return;
    if (startMs > 3000) {
      _say('Continuando de ${fmtDur(Duration(milliseconds: startMs))}');
      // confirmação repetida: stream lento que ignora o start ainda
      // é levado ao ponto salvo quando finalmente abre
      for (final wait in [600, 1600, 3200, 6000, 10000, 16000, 24000]) {
        Future.delayed(Duration(milliseconds: wait), () {
          if (!mounted || token != _openToken) return;
          if (_resumePending && _resumeSeeks < 20) {
            _resumeSeeks++;
            player.seek(Duration(milliseconds: _resumeTargetMs));
          }
        });
      }
    }
  }

  void _onError() {
    if (!mounted || _closing) return;
    _saveProgress(); // ponto exato antes de qualquer reconexão
    if (isLive &&
        PlayerSettings.streamFormat != 'padrao' &&
        !_triedAltFormat &&
        _streamUrl(item, alternate: true) != _streamUrl(item)) {
      _triedAltFormat = true;
      _say('Tentando outro formato de fluxo…');
      Future.delayed(const Duration(seconds: 1), () {
        if (mounted && !_closing) _open(item, resume: true);
      });
      return;
    }
    // faixa alta/HEVC/HDR que o Lite não deu conta: desce e reabre
    // no ponto, antes de gastar as tentativas de reconexão
    if (_fallbackQuality('erro de reprodução')) {
      Future.delayed(const Duration(seconds: 1), () {
        if (mounted && !_closing) {
          _open(item, resume: true, resumeMs: _lastKnownPosMs);
        }
      });
      return;
    }
    final token = ++_errorToken;
    if (retries < 3) {
      retries++;
      setState(() => error = true);
      // backoff 2s/5s/10s, retomando no ponto exato onde caiu
      final wait = [2, 5, 10][retries - 1];
      Future.delayed(Duration(seconds: wait), () {
        // só a última tentativa agendada reabre (sem duplicar player)
        if (mounted && token == _errorToken && !_closing) {
          _open(item, resume: true, resumeMs: _lastKnownPosMs);
        }
      });
    } else {
      setState(() => error = true);
    }
  }

  void _startNextCountdown({bool immediate = false}) {
    if (queue.isEmpty || nextCountdown >= 0 || !mounted || _closing) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _keepScreenAwake();
    setState(() {
      nextCountdown = immediate ? 5 : 10;
      _countdownSel = 0;
    });
    countdownTimer?.cancel();
    countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _closing) {
        t.cancel();
        return;
      }
      // pausou durante a contagem: não pula sozinho por cima da pausa
      if (!player.state.playing && !immediate) return;
      setState(() => nextCountdown--);
      if (nextCountdown <= 0) {
        t.cancel();
        unawaited(_playNext());
      }
    });
  }

  void _cancelCountdown() {
    countdownTimer?.cancel();
    setState(() {
      nextCountdown = -1;
      nextCancelled = true;
    });
    _scheduleScreenRelease();
    _feedback('Próximo episódio cancelado.');
  }

  void _goEpisode(Item next, String verb) {
    if (_goingNext || !mounted) return;
    _goingNext = true;
    PlayerRouteGuard.keepOpenForReplacement();
    _teardownOverlays();
    _say(
      next.season != item.season && next.season > 0
          ? '$verb temporada: ${next.name}'
          : '$verb episódio: ${next.name}',
    );
    Navigator.pushReplacement(
      context,
      playerRoute(item: next, episodes: episodesAll),
    );
  }

  /// Garante a lista completa de episódios da série atual. Quem abre
  /// pelo Continuar assistindo/destaque pode chegar sem ela (Xtream
  /// guarda os episódios fora do catálogo) — era por isso que não
  /// pulava para o próximo episódio.
  Future<void> _ensureEpisodes() async {
    if (item.kind != Kind.series || _episodesLoading) return;
    if (episodesAll.length > 1 && queue.isNotEmpty) return;
    _episodesLoading = true;
    try {
      var eps = episodesAll;
      if (eps.length <= 1) {
        final key = seriesKey(item.series.isNotEmpty ? item.series : item.name);
        eps = AppState.catalog?.episodesBySeries[key] ?? const <Item>[];
      }
      if (eps.length <= 1 && AppState.source?.type == 'xtream') {
        // acha a série no catálogo (o episódio retomado pode não
        // carregar o id da série) e busca os episódios no servidor
        final key = seriesKey(item.series.isNotEmpty ? item.series : item.name);
        Item? show;
        for (final c in AppState.catalog?.series ?? const <Item>[]) {
          if (c.xtreamSeriesId.isEmpty) continue;
          if (c.xtreamSeriesId == item.xtreamSeriesId ||
              seriesKey(c.series.isNotEmpty ? c.series : c.name) == key) {
            show = c;
            break;
          }
        }
        if (show != null) {
          final pwd = await sourcePassword(AppState.source!);
          eps = await loadXtreamEpisodes(AppState.source!, pwd, show);
        }
      }
      if (eps.length > 1 && mounted && !_closing) {
        final seen = <String>{};
        final clean = eps
            .where(
                (e) => e.episode == 0 || seen.add('${e.season}x${e.episode}'))
            .toList();
        setState(() {
          episodesAll = _sortedEps(clean);
          queue = _buildQueue();
        });
        _prefetchNext();
      }
    } catch (_) {
      // sem rede/servidor: segue com o que tem, sem travar o vídeo
    } finally {
      _episodesLoading = false;
    }
  }

  Future<void> _playNext() async {
    if (queue.isEmpty) await _ensureEpisodes();
    if (!mounted || _closing) return;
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
    if (_liveChannels.isEmpty) return;
    var idx = _liveChannels.indexWhere((i) => i.key == item.key);
    idx = (idx + dir) % _liveChannels.length;
    if (idx < 0) idx += _liveChannels.length;
    setState(() {
      item = _liveChannels[idx];
      retries = 0;
    });
    _autoQuality = true;
    _manualTrackId = null;
    _qualityWatchdog?.cancel();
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
    _userSeeked = true;
    _lastKnownPosMs = t.inMilliseconds;
    player.seek(t);
    // busca manual salva na hora, no ponto novo
    AppState.saveProgressMs(
        item, t.inMilliseconds, player.state.duration.inMilliseconds,
        forceWrite: true);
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

  /// Encerra mídia, timers e overlays ANTES de sair da rota: nada de
  /// áudio fantasma, contagem ou menu vazando p/ a tela anterior.
  void _teardownOverlays() {
    _msgTimer?.cancel();
    _backArmTimer?.cancel();
    hideTimer?.cancel();
    countdownTimer?.cancel();
    _qualityWatchdog?.cancel();
    _openWatchdog?.cancel();
    _osdMsg = '';
    _menuTitle = null;
    _menuApply = null;
    _menuAlt = null;
    showChannels = false;
    nextCountdown = -1;
    controls = false;
    _scrubMode = false;
    _scrubPreview = null;
  }

  void _closePlayer() {
    if (_closing || !mounted) return;
    _closing = true;
    PlayerRouteGuard.markTransition();
    _saveProgress();
    _teardownOverlays();
    saveTimer?.cancel();
    playerPlaying.value = false;
    _releaseScreenAwake();
    unawaited(player.stop());
    Navigator.of(context).pop();
  }

  // Voltar com dois cliques: controles visíveis -> só esconde;
  // escondidos -> avisa e só fecha no segundo Voltar em até 2s.
  // Menu/contagem/canais abertos fecham primeiro. O aviso de sair do
  // APP ("Aperte Voltar novamente para sair") é só da Home/catálogo,
  // nunca aparece sobre o player.
  void _handleBack() {
    final now = DateTime.now();
    // o mesmo aperto pode chegar pelo teclado e pelo PopScope
    if (now.difference(_lastBackAt) < const Duration(milliseconds: 600)) {
      return;
    }
    _lastBackAt = now;
    if (_menuTitle != null) {
      _closeMenu();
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
      _closePlayer();
      return;
    }
    _backArmedAt = now;
    _say('Aperte Voltar novamente para fechar o vídeo',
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
    int initialSel = 0,
    String hint =
        '↑ ↓ escolher • ← → trocar de aba • OK confirmar • Voltar fechar',
  }) {
    if (labels.isEmpty) {
      _feedback(emptyMsg);
      return;
    }
    _menuReturnSel = _sel;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_menuScroll.hasClients) {
        _menuScroll.jumpTo(
          (_menuSel * 58.0 - 140)
              .clamp(0.0, _menuScroll.position.maxScrollExtent),
        );
      }
    });
    setState(() {
      _menuTitle = title;
      _menuLabels = labels;
      _menuSel = initialSel.clamp(0, labels.length - 1);
      _menuApply = apply;
      _menuAlt = alt;
      _menuHint = hint;
      controls = true;
    });
    hideTimer?.cancel();
  }

  void _scrollMenuToSel() {
    if (!_menuScroll.hasClients) return;
    _menuScroll.jumpTo(
      (_menuSel * 58.0 - 140).clamp(0.0, _menuScroll.position.maxScrollExtent),
    );
  }

  /// Fecha só o menu e devolve o foco p/ onde estava (badge de
  /// qualidade, ícone Áudio/Legenda/Qualidade etc.). O vídeo segue.
  void _closeMenu() {
    setState(() {
      _menuTitle = null;
      _menuApply = null;
      _menuAlt = null;
      _sel = _menuReturnSel;
    });
    _showControls();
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
      _sel = _menuReturnSel;
    });
    // troca de faixa no MESMO player: tempo e buffer preservados,
    // sem reabrir o stream nem duplicar player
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

  // Áudio, Legenda e Qualidade numa opção só: ←/→ alterna entre os
  // três (sem botão "Qualidade" grande competindo nos controles).
  void _audioSubtitleMenu({int tab = 0}) {
    if (tab == 0) {
      final tracks = player.state.tracks.audio
          .where((t) => t.id != 'auto' && t.id != 'no')
          .toList();
      final cur = tracks.indexWhere(
        (t) => t.id == player.state.track.audio.id,
      );
      _openMenu(
        'Áudio  (→ Legenda)',
        tracks.isEmpty
            ? ['Áudio padrão']
            : [for (final t in tracks) _trackLabel(t.title, t.language, t.id)],
        (i) async {
          if (tracks.isNotEmpty) await player.setAudioTrack(tracks[i]);
        },
        'Sem opção de áudio neste vídeo.',
        alt: () => _audioSubtitleMenu(tab: 1),
        initialSel: cur < 0 ? 0 : cur,
      );
    } else if (tab == 1) {
      final tracks = player.state.tracks.subtitle
          .where((t) => t.id != 'auto' && t.id != 'no')
          .toList();
      final curId = player.state.track.subtitle.id;
      final cur =
          curId == 'no' ? 0 : tracks.indexWhere((t) => t.id == curId) + 1;
      _openMenu(
        'Legenda  (→ Tamanho)',
        [
          'Desligadas',
          for (final t in tracks) _trackLabel(t.title, t.language, t.id),
        ],
        (i) => player
            .setSubtitleTrack(i == 0 ? SubtitleTrack.no() : tracks[i - 1]),
        'Sem legenda neste vídeo.',
        alt: () => _audioSubtitleMenu(tab: 3),
        initialSel: cur < 0 ? 0 : cur,
      );
    } else if (tab == 3) {
      // Tamanho da legenda (salvo, vale p/ próximos vídeos)
      _openMenu(
        'Tamanho da legenda  (→ Cor)',
        [
          for (var i = 0; i < _subSizeNames.length; i++)
            '${_subSizeNames[i]}${i == _subSizeIdx ? '  ✓' : ''}',
        ],
        (i) async {
          setState(() => _subSizeIdx = i);
          prefs.setInt('sub_size', i);
        },
        'Sem opção de tamanho.',
        alt: () => _audioSubtitleMenu(tab: 4),
        initialSel: _subSizeIdx,
      );
    } else if (tab == 4) {
      // Cor da legenda (salva)
      _openMenu(
        'Cor da legenda  (→ Qualidade)',
        [
          for (var i = 0; i < _subColorNames.length; i++)
            '${_subColorNames[i]}${i == _subColorIdx ? '  ✓' : ''}',
        ],
        (i) async {
          setState(() => _subColorIdx = i);
          prefs.setInt('sub_color', i);
        },
        'Sem opção de cor.',
        alt: () => _audioSubtitleMenu(tab: 2),
        initialSel: _subColorIdx,
      );
    } else {
      // Qualidade: Automática + todas as faixas reais detectadas.
      // Se o media_kit/mpv não expuser variantes (ex.: stream único
      // sem HLS adaptativo), só aparece a Automática com o teto —
      // nenhuma qualidade falsa é inventada.
      final tracks = _videoTracks().reversed.toList(); // maior primeiro
      final curId = _manualTrackId ?? player.state.track.video.id;
      final curIdx = tracks.indexWhere((t) => t.id == curId);
      final single = tracks.length <= 1;
      _openMenu(
        'Qualidade  (→ Áudio)',
        [
          'Automática (recomendado)${_autoQuality ? '  ✓' : ''}',
          if (single)
            'Fonte única${tracks.isNotEmpty ? ' • ${_qualityLabelOf(tracks.first)}' : ''}'
          else
            for (final t in tracks)
              '${_qualityLabelOf(t)}${!_autoQuality && t.id == _manualTrackId ? '  ✓' : ''}',
        ],
        (i) async {
          if (i == 0 || single) {
            await _applyAutoQuality();
          } else if (i - 1 < tracks.length) {
            _qualityFallbacks = 0;
            await _applyManualQuality(tracks[i - 1]);
          }
        },
        'Sem opção de qualidade neste vídeo.',
        alt: () => _audioSubtitleMenu(tab: 0),
        initialSel: _autoQuality || curIdx < 0 ? 0 : curIdx + 1,
        hint: single
            ? 'Este vídeo tem uma qualidade só • Voltar fechar'
            : '↑ ↓ escolher • ← → Áudio/Legenda • OK confirmar • Voltar fechar',
      );
    }
  }

  void _volumeMenu() {
    const levels = [0.0, 25.0, 50.0, 75.0, 100.0];
    var cur = levels.indexWhere((v) => v >= _volume);
    if (cur < 0) cur = levels.length - 1;
    _openMenu(
      'Volume',
      [
        for (final v in levels)
          v == 0 ? 'Mudo' : '${v.round()}%${v == _volume ? '  ✓' : ''}',
      ],
      (i) async {
        _volume = levels[i];
        prefs.setDouble('player_volume', _volume);
        await player.setVolume(_volume);
      },
      'Sem opção de volume.',
      alt: null,
      initialSel: cur,
      hint: '↑ ↓ escolher • OK confirmar • Voltar fechar',
    );
  }

  // Barra inferior limpa (pedido do Fábio: sem Episódios e sem
  // Você também pode gostar no player): centro voltar/pausa/
  // avançar, direita volume/legendas/tela cheia. Seta ← de sair e
  // badge de qualidade continuam no topo. Próximo episódio
  // automático/manual continua funcionando.
  List<_PlayerAction> _actions() {
    final playing = player.state.playing;
    return [
      if (item.kind == Kind.series)
        _PlayerAction(Icons.skip_previous, 'Anterior', _playPrev),
      if (!isLive)
        _PlayerAction(Icons.replay_5, 'Voltar 5s', () => _seekBy(-seekStep)),
      _PlayerAction(
        playing ? Icons.pause : Icons.play_arrow,
        playing ? 'Pausar' : 'Reproduzir',
        _togglePlay,
      ),
      if (!isLive)
        _PlayerAction(Icons.forward_5, 'Avançar 5s', () => _seekBy(seekStep)),
      if (item.kind == Kind.series)
        _PlayerAction(
          Icons.skip_next,
          'Próximo',
          () => unawaited(_playNext()),
        ),
      if (isLive) ...[
        _PlayerAction(Icons.keyboard_arrow_up, 'Canal +', () => _zap(1)),
        _PlayerAction(Icons.keyboard_arrow_down, 'Canal −', () => _zap(-1)),
        _PlayerAction(Icons.list, 'Canais', () {
          setState(() {
            showChannels = !showChannels;
            final idx = _liveChannels.indexWhere((i) => i.key == item.key);
            _channelSel = idx < 0 ? 0 : idx;
          });
          _showControls();
        }),
      ],
      _PlayerAction(
        _volume == 0 ? Icons.volume_off : Icons.volume_up,
        'Volume',
        _volumeMenu,
        group: 2,
      ),
      _PlayerAction(
        Icons.subtitles,
        'Legendas',
        () => _audioSubtitleMenu(tab: 1),
        group: 2,
      ),
      _PlayerAction(
        Icons.fullscreen,
        'Tela cheia: ${fitNames[aspectIdx]}',
        _cycleFit,
        group: 2,
      ),
    ];
  }

  @override
  void dispose() {
    _closing = true;
    playerFullscreen.value = false;
    playerPlaying.value = false;
    FocusManager.instance.removeEarlyKeyEventHandler(_consumeFocusKey);
    HardwareKeyboard.instance.removeHandler(_hardwareKeys);
    _keyFocusNode.dispose();
    _teardownOverlays();
    saveTimer?.cancel();
    _channelScroll.dispose();
    _menuScroll.dispose();
    for (final s in subs) {
      s.cancel();
    }
    _saveProgress(forceWrite: true);
    _releaseScreenAwake();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.black,
      systemNavigationBarColor: Colors.black,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
    ));
    player.stop();
    player.dispose();
    super.dispose();
  }

  /// Consome toda tecla no sistema de foco enquanto o player é a
  /// rota atual (e durante o fechamento, até o dispose): setas não
  /// movem card atrás, OK não ativa Assistir/card/Trailer de outra
  /// tela e Voltar não cai na Home. Se um diálogo/rota legítima
  /// estiver acima do player, não interfere nela.
  KeyEventResult _consumeFocusKey(KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    final route = ModalRoute.of(context);
    if (!_closing && route != null && !route.isCurrent) {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  bool _hardwareKeys(KeyEvent event) {
    if (!mounted || _closing) return false;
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
    if (!repeat &&
        (isSelect ||
            k == LogicalKeyboardKey.arrowUp ||
            k == LogicalKeyboardKey.arrowDown ||
            k == LogicalKeyboardKey.arrowLeft ||
            k == LogicalKeyboardKey.arrowRight)) {
      navClick();
    }
    final isBack = k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.browserBack ||
        k == LogicalKeyboardKey.goBack;
    // O mesmo OK/Voltar que abriu o player (ou repetição imediata do
    // controle) não pode pausar, fechar nem ativar a tela de baixo.
    if (DateTime.now().difference(_openedAt) <
            const Duration(milliseconds: 600) &&
        (isSelect || isBack)) {
      return true;
    }

    // menu aberto: foco preso nele; Voltar fecha só o menu e
    // devolve o foco p/ o botão que abriu (badge/ícone)
    if (_menuTitle != null) {
      if (isBack) {
        if (!repeat) _closeMenu();
      } else if ((k == LogicalKeyboardKey.arrowLeft ||
              k == LogicalKeyboardKey.arrowRight) &&
          _menuAlt != null) {
        if (!repeat) _menuAlt!.call();
      } else if (k == LogicalKeyboardKey.arrowDown ||
          k == LogicalKeyboardKey.arrowRight) {
        setState(
          () => _menuSel = min(_menuLabels.length - 1, _menuSel + 1),
        );
        _scrollMenuToSel();
      } else if (k == LogicalKeyboardKey.arrowUp ||
          k == LogicalKeyboardKey.arrowLeft) {
        setState(() => _menuSel = max(0, _menuSel - 1));
        _scrollMenuToSel();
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
          _open(item, resume: true, resumeMs: _lastKnownPosMs);
          _showControls();
        } else {
          _closePlayer();
        }
      } else if (isBack && !repeat) {
        _closePlayer();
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

    // lista de canais aberta: ↑/↓ escolhe, OK troca, Voltar fecha
    if (showChannels) {
      if (isBack && !repeat) {
        setState(() => showChannels = false);
        _showControls();
      } else if (k == LogicalKeyboardKey.arrowDown ||
          k == LogicalKeyboardKey.arrowUp) {
        final dir = k == LogicalKeyboardKey.arrowDown ? 1 : -1;
        setState(() {
          _channelSel =
              (_channelSel + dir).clamp(0, max(0, _liveChannels.length - 1));
        });
        if (_channelScroll.hasClients) {
          final target = (_channelSel * 64.0 - 160)
              .clamp(0.0, _channelScroll.position.maxScrollExtent);
          _channelScroll.jumpTo(target);
        }
        _showControls();
      } else if (isSelect && !repeat && _channelSel < _liveChannels.length) {
        final ch = _liveChannels[_channelSel];
        setState(() {
          item = ch;
          showChannels = false;
          retries = 0;
        });
        _autoQuality = true;
        _manualTrackId = null;
        AppState.pushHistory(item);
        _open(ch);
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
    if (k == LogicalKeyboardKey.mediaStop) {
      if (!repeat) {
        player.pause();
        _say('Pausado');
        _showControls();
      }
      return true;
    }
    if (k == LogicalKeyboardKey.mediaTrackNext) {
      if (!repeat) isLive ? _zap(1) : _playNext();
      return true;
    }
    if (k == LogicalKeyboardKey.mediaTrackPrevious) {
      if (!repeat) isLive ? _zap(-1) : _playPrev();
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
      } else if (controls && _sel == -2) {
        _closePlayer(); // seta ←: saída garantida, destrói mídia/timers
      } else if (controls && _sel == -3) {
        _audioSubtitleMenu(tab: 2); // badge Auto·720p abre a Qualidade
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
      } else if (controls && _sel == -2) {
        if (dir > 0) setState(() => _sel = -3);
        _showControls();
      } else if (controls && _sel == -3) {
        if (dir < 0) setState(() => _sel = -2);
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
      if (_sel == -2 || _sel == -3) {
        // desce do topo p/ a barra de progresso (ou ícones, ao vivo)
        if (!isLive) {
          setState(() {
            _sel = -1;
            _scrubMode = true;
            _scrubPreview = player.state.position.inSeconds.toDouble();
          });
          _say('Barra de progresso: use ← → e OK');
        } else {
          setState(() => _sel = 0);
        }
      } else if (_scrubMode) {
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
      // ↑ vai primeiro para a seta ← de sair (canto superior
      // esquerdo); de lá, → vai ao badge de qualidade e ↓ desce
      // p/ a barra de progresso e os ícones
      setState(() {
        _scrubMode = false;
        _scrubPreview = null;
        _sel = -2;
      });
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
          child: Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              // ícone limpo sobre o vídeo (referência); só o
              // foco ganha o círculo escuro com borda branca
              color: selected ? darkButton : Colors.transparent,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? Colors.white : Colors.transparent,
                width: 2,
              ),
            ),
            child: Icon(
              a.icon,
              size:
                  a.icon == Icons.pause || a.icon == Icons.play_arrow ? 34 : 28,
              color: Colors.white,
              shadows: selected
                  ? null
                  : const [Shadow(color: Colors.black, blurRadius: 8)],
            ),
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
    if (!playerFullscreen.value && !_closing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closing) playerFullscreen.value = true;
      });
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBack();
      },
      // Foco primário é do player (nó raiz, sem contorno visível);
      // controles internos continuam ExcludeFocus e a navegação é
      // própria via _sel. onKeyEvent handled é a terceira trava:
      // nenhuma tecla sobe p/ atalhos globais da tela de baixo.
      child: Focus(
        focusNode: _keyFocusNode,
        autofocus: true,
        onKeyEvent: (_, __) => KeyEventResult.handled,
        child: ExcludeFocus(
          child: Scaffold(
            backgroundColor: Colors.black,
            // player é sempre preto: fonte branca legível nos dois modos
            body: DefaultTextStyle(
              style: const TextStyle(color: Colors.white, fontSize: 16),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _togglePlay,
                onDoubleTapDown: (d) => doubleTapPos = d.globalPosition,
                onDoubleTap: () {
                  final w = MediaQuery.of(context).size.width;
                  _seekBy(
                      (doubleTapPos?.dx ?? 0) > w / 2 ? seekStep : -seekStep);
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // mídia em 100% da área, sem margem/padding/proporção
                    // conflitante no pai; overflow escondido e escala
                    // centralizada no Zoom — sem vazamento de borda
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black,
                        child: ClipRect(
                          child: IgnorePointer(
                            child: Transform.scale(
                              scale: aspectIdx == 3 ? 1.35 : 1,
                              alignment: Alignment.center,
                              child: Video(
                                controller: controller,
                                controls: NoVideoControls,
                                subtitleViewConfiguration:
                                    SubtitleViewConfiguration(
                                  style: TextStyle(
                                    height: 1.35,
                                    fontSize: _subSizes[_subSizeIdx],
                                    color: _subColors[_subColorIdx],
                                    fontWeight: FontWeight.w600,
                                    backgroundColor: Colors.black54,
                                  ),
                                  // legenda um pouco mais embaixo, sem
                                  // cobrir a barra nem os botões: com o
                                  // HUD aberto fica logo acima da barra;
                                  // sem HUD, perto da borda inferior
                                  padding: EdgeInsets.fromLTRB(
                                    24,
                                    0,
                                    24,
                                    controls ? 140 : 24,
                                  ),
                                ),
                                width: MediaQuery.of(context).size.width,
                                height: MediaQuery.of(context).size.height,
                                fit: fits[aspectIdx],
                                alignment: Alignment.center,
                                fill: Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if ((_opening || (_buffering && _bufferAheadSec < 0.5)) &&
                        !error)
                      IgnorePointer(
                        child: Center(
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
                                        backgroundColor: _errorSel == 0
                                            ? accent
                                            : Colors.white24,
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
                                        backgroundColor: _errorSel == 1
                                            ? accent
                                            : Colors.white24,
                                        foregroundColor:
                                            _errorSel == 1 ? ink : Colors.white,
                                        side: _errorSel == 1
                                            ? const BorderSide(
                                                color: Colors.white,
                                                width: 2,
                                              )
                                            : BorderSide.none,
                                      ),
                                      onPressed: _closePlayer,
                                      child: const Text('Voltar'),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                '← → escolher • OK confirmar',
                                style: TextStyle(
                                    color: Colors.white70, fontSize: 13),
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
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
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
                                        foregroundColor: _countdownSel == 0
                                            ? ink
                                            : Colors.white,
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
                                        foregroundColor: _countdownSel == 1
                                            ? ink
                                            : Colors.white,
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
                        width: 360,
                        child: Material(
                          color: const Color(0xF2000000),
                          child: ExcludeFocus(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.fromLTRB(20, 24, 20, 12),
                                  child: Text(
                                    'Canais',
                                    maxLines: 1,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: ListView.builder(
                                    padding: const EdgeInsets.only(bottom: 150),
                                    controller: _channelScroll,
                                    itemExtent: 64,
                                    itemCount: _liveChannels.length,
                                    itemBuilder: (_, i) {
                                      final ch = _liveChannels[i];
                                      final now = AppState.epgNow(ch);
                                      final sel = i == _channelSel;
                                      final current = ch.key == item.key;
                                      return InkWell(
                                        onTap: () {
                                          setState(() {
                                            item = ch;
                                            _channelSel = i;
                                            showChannels = false;
                                            retries = 0;
                                          });
                                          _open(ch);
                                          _showControls();
                                        },
                                        child: Container(
                                          height: 64,
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 20, vertical: 8),
                                          color: sel
                                              ? accent
                                              : current
                                                  ? Colors.white24
                                                  : Colors.transparent,
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                ch.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color:
                                                      sel ? ink : Colors.white,
                                                  fontSize: 17,
                                                  height: 1.1,
                                                  fontWeight: sel
                                                      ? FontWeight.w800
                                                      : FontWeight.w600,
                                                ),
                                              ),
                                              if (now != null)
                                                Text(
                                                  now.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: sel
                                                        ? ink
                                                        : Colors.white70,
                                                    fontSize: 13,
                                                    height: 1.1,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (_osdMsg.isNotEmpty)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: controls ? 150 : 64,
                        child: IgnorePointer(
                          child: Center(
                            child: AnimatedOpacity(
                              opacity: 1,
                              duration: const Duration(milliseconds: 150),
                              child: Container(
                                constraints:
                                    const BoxConstraints(maxWidth: 720),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 22,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Text(
                                  _osdMsg,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    // logo discreto ao lado da seta de sair, só com os
                    // controles; seta e badge de qualidade ficam por cima
                    // de tudo no fim da pilha (saída sempre alcançável)
                    Positioned(
                      top: 30,
                      left: 96,
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: controls ? 0.9 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: controls
                              ? const Text(
                                  'Cinemax',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.5,
                                    color: Colors.white70,
                                    shadows: [
                                      Shadow(
                                          color: Colors.black, blurRadius: 8),
                                    ],
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                    if (controls) ...[
                      const Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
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
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Padding(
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
                                  color: Colors.white,
                                  shadows: [
                                    Shadow(color: Colors.black, blurRadius: 10),
                                  ],
                                ),
                              ),
                              Text(
                                item.kind == Kind.series && item.episode > 0
                                    ? 'T${item.season} E${item.episode}: ${cleanEpisodeTitle(item)}'
                                        '${AppState.isWatched(item) ? '  ✓ Assistido' : ''}'
                                    : (isLive
                                        ? 'Ao vivo • ${item.group}'
                                        : item.group),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  color: Colors.white70,
                                ),
                              ),
                              if (epgNow != null)
                                Text('Agora: ${epgNow.title}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        const TextStyle(color: Colors.white)),
                              if (epgNext != null)
                                Text('A seguir: ${epgNext.title}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        const TextStyle(color: Colors.white70)),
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
                                    // buffer baixado atrás do progresso
                                    final bufferedSec =
                                        (player.state.buffer.inSeconds)
                                            .toDouble()
                                            .clamp(0, maxV);
                                    return Row(
                                      children: [
                                        Expanded(
                                          child: Stack(
                                            alignment: Alignment.centerLeft,
                                            children: [
                                              Positioned(
                                                left: 24,
                                                right: 24,
                                                child: LayoutBuilder(
                                                  builder: (_, box) => Stack(
                                                    children: [
                                                      Container(
                                                        height:
                                                            _scrubMode ? 6 : 3,
                                                        decoration:
                                                            BoxDecoration(
                                                          color: Colors.white24,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(99),
                                                        ),
                                                      ),
                                                      Container(
                                                        height:
                                                            _scrubMode ? 6 : 3,
                                                        width: box.maxWidth *
                                                            (bufferedSec /
                                                                maxV),
                                                        decoration:
                                                            BoxDecoration(
                                                          color: Colors.white60,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(99),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              ExcludeFocus(
                                                child: SliderTheme(
                                                  data: SliderThemeData(
                                                    activeTrackColor: _scrubMode
                                                        ? accent
                                                        : Colors.white,
                                                    inactiveTrackColor:
                                                        Colors.transparent,
                                                    thumbColor: _scrubMode
                                                        ? accent
                                                        : Colors.white,
                                                    overlayColor:
                                                        accent.withValues(
                                                            alpha: 0.25),
                                                    trackHeight:
                                                        _scrubMode ? 6 : 3,
                                                    thumbShape:
                                                        const RoundSliderThumbShape(
                                                            enabledThumbRadius:
                                                                7),
                                                  ),
                                                  child: Slider(
                                                    value:
                                                        shownSec.clamp(0, maxV),
                                                    max: maxV,
                                                    onChangeStart: (v) {
                                                      hideTimer?.cancel();
                                                      setState(
                                                          () => scrubValue = v);
                                                    },
                                                    onChanged: (v) => setState(
                                                        () => scrubValue = v),
                                                    onChangeEnd: (v) {
                                                      setState(() =>
                                                          scrubValue = null);
                                                      _seekTo(
                                                        Duration(
                                                            seconds: v.round()),
                                                        'Ir para',
                                                      );
                                                    },
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          _scrubMode
                                              ? 'Ir para ${fmtDur(Duration(seconds: shownSec.round()))}'
                                              : '-${fmtDur(dur - Duration(seconds: shownSec.round()))}',
                                          style: TextStyle(
                                            color: _scrubMode
                                                ? accent
                                                : Colors.white70,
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
                                  // centro / direita, barra limpa
                                  // Grupo central EXATAMENTE no centro da
                                  // largura total: Stack em largura cheia,
                                  // sem Spacer/grupo direito empurrando.
                                  // Gap uniforme só ENTRE botões (sem
                                  // espaço sobrando nas pontas).
                                  Widget group(int g) {
                                    final idx = [
                                      for (var i = 0; i < list.length; i++)
                                        if (list[i].group == g) i,
                                    ];
                                    return Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (var j = 0;
                                            j < idx.length;
                                            j++) ...[
                                          if (j > 0) const SizedBox(width: 12),
                                          _actionButton(idx[j], list[idx[j]]),
                                        ],
                                      ],
                                    );
                                  }

                                  return SizedBox(
                                    height: 52,
                                    width: double.infinity,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Positioned.fill(
                                          child: Center(child: group(1)),
                                        ),
                                        Align(
                                          alignment: Alignment.centerRight,
                                          child: group(2),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (_menuTitle != null)
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _closeMenu,
                          child: ColoredBox(
                            color: Colors.black54,
                            child: Center(
                              child: Container(
                                width: min(460.0,
                                    MediaQuery.of(context).size.width - 48),
                                constraints: BoxConstraints(
                                  maxHeight:
                                      MediaQuery.of(context).size.height - 64,
                                ),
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
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Flexible(
                                      child: ListView.builder(
                                        controller: _menuScroll,
                                        shrinkWrap: true,
                                        itemExtent: 58,
                                        itemCount: _menuLabels.length,
                                        itemBuilder: (_, i) => GestureDetector(
                                          onTap: () {
                                            setState(() => _menuSel = i);
                                            _applyMenu();
                                          },
                                          child: Container(
                                            width: double.infinity,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 10,
                                            ),
                                            margin: const EdgeInsets.only(
                                                bottom: 6),
                                            decoration: BoxDecoration(
                                              color: i == _menuSel
                                                  ? accent
                                                  : Colors.white
                                                      .withValues(alpha: 0.10),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              _menuLabels[i],
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.w700,
                                                color: i == _menuSel
                                                    ? ink
                                                    : Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      _menuHint,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    // Seta ← de sair + badge de qualidade: acima de
                    // qualquer overlay, aparecem com os controles, somem
                    // junto. ↑ vai primeiro p/ a seta; → p/ a qualidade.
                    if (controls) ...[
                      Positioned(
                        top: 18,
                        left: 24,
                        child: ExcludeFocus(
                          child: Tooltip(
                            message: 'Sair do vídeo',
                            child: InkWell(
                              onTap: _closePlayer,
                              borderRadius: BorderRadius.circular(999),
                              child: Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(
                                  color: _sel == -2 ? accent : Colors.black54,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: _sel == -2
                                        ? Colors.white
                                        : Colors.white38,
                                    width: _sel == -2 ? 3 : 1,
                                  ),
                                ),
                                child: Icon(
                                  Icons.arrow_back,
                                  size: 30,
                                  color: _sel == -2 ? ink : Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 24,
                        right: 28,
                        child: ExcludeFocus(
                          child: Tooltip(
                            message: 'Qualidade',
                            child: InkWell(
                              onTap: () {
                                setState(() => _sel = -3);
                                _audioSubtitleMenu(tab: 2);
                              },
                              borderRadius: BorderRadius.circular(999),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: _sel == -3 ? accent : Colors.black54,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: _sel == -3
                                        ? Colors.white
                                        : Colors.white38,
                                    width: _sel == -3 ? 3 : 1,
                                  ),
                                ),
                                child: Text(
                                  _qualityHud,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: _sel == -3 ? ink : Colors.white,
                                  ),
                                ),
                              ),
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

// ---------------- detalhe (filme/série) ----------------
class DetailPage extends StatefulWidget {
  const DetailPage({super.key, required this.item});
  final Item item;
  @override
  State<DetailPage> createState() => _DetailPageState();
}

// Detalhes no padrão da referência enviada pelo Fábio, em português
// e sem copiar marca nenhuma: backdrop grande, título à esquerda,
// classificação/temporadas/qualidade, Assistir T1 E1, Minha lista /
// Avaliar / Trailer, sinopse, gêneros e as abas Episódios / Relacionados / Extras.
class _DetailPageState extends State<DetailPage> {
  List<Item> episodes = [];
  Map<int, List<Item>> seasons = {};
  List<int> seasonKeys = [];
  List<Item> suggested = [];
  bool loading = true;
  String error = '';
  String plot = '';
  int? selectedSeason;
  int _tab = 0; // aba atual (troca só com OK, nunca só com o foco)
  MetaInfo? meta; // enriquecimento automático (sem chave) + prêmios
  bool _playerOpen = false; // detalhes sem foco/eventos com player aberto

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_loadMeta());
  }

  Future<void> _loadMeta() async {
    // Detalhe resolve TMDB se ainda não tentou; se já tentou e não
    // casou, mantém o pôster da lista sem reconsultar a cada abertura.
    // Troca de chave invalida a tentativa e volta a buscar.
    final current = MetadataCache.forItem(widget.item);
    final m = await fetchMeta(
      widget.item,
      forceTmdb: current == null,
    );
    if (m != null && mounted) {
      meta = m;
      if (!_playerOpen) setState(() {});
    }
  }

  Future<void> _load() async {
    final it = widget.item;
    plot = it.plot;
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
        // Arte do servidor/lista é preservada como fallback do TMDB.
        final imdbInfo = '${info['imdb_id'] ?? info['imdb'] ?? ''}';
        if (RegExp(r'^tt\d{5,}$').hasMatch(imdbInfo) &&
            it.catalogImdbId.isEmpty) {
          // cruza pelo IMDb ID que o próprio servidor informou
          final withId = Item(
            name: it.name,
            group: it.group,
            url: it.url,
            logo: it.logo,
            kind: it.kind,
            series: it.series,
            season: it.season,
            episode: it.episode,
            plot: plot,
            rating: it.rating,
            epgId: it.epgId,
            xtreamSeriesId: it.xtreamSeriesId,
            added: it.added,
            imdbId: imdbInfo,
            backdrop: it.backdrop,
          );
          unawaited(fetchMeta(withId, forceTmdb: true).then((m) {
            if (m != null && mounted) {
              meta = m;
              if (!_playerOpen) setState(() {});
            }
          }));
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
      error = 'Não consegui carregar os episódios. Tente de novo.';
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
    if (mounted) {
      loading = false;
      if (!_playerOpen) setState(() {});
    }
  }

  Future<void> _play(Item it, List<Item> queue) async {
    if (_playerOpen ||
        PlayerRouteGuard.isOpen ||
        PlayerRouteGuard.transitioning) {
      return;
    }
    setState(() => _playerOpen = true);
    // Sem unfocus: o player assume o foco primário e consome a tecla;
    // desfocar entregava o OK ao escopo/botão atrás do vídeo.
    try {
      await pushPlayer(context, item: it, queue: queue, episodes: episodes);
    } finally {
      if (mounted) setState(() => _playerOpen = false);
    }
  }

  /// Qualidade anunciada no nome/categoria da lista (nada inventado:
  /// sem etiqueta na fonte, não mostra selo nenhum).
  String get _qualityLabel {
    final it = widget.item;
    final t = ' ${it.name} ${it.group} '.toUpperCase();
    if (RegExp(r'\b(4K|UHD|2160P)\b').hasMatch(t)) return '4K UHD';
    if (RegExp(r'\b(FHD|1080P)\b').hasMatch(t)) return 'Full HD';
    if (RegExp(r'\b(HD|720P)\b').hasMatch(t)) return 'HD';
    if (RegExp(r'\b(SD|480P)\b').hasMatch(t)) return 'SD';
    return '';
  }

  /// Relacionados: mesmo gênero das fileiras pré-calculadas, sem
  /// repetir "Você também pode gostar"; sem gênero, cai p/ Em alta.
  List<Item> _related(Set<String> excludeKeys) {
    final cat = AppState.catalog;
    if (cat == null) return const [];
    final out = <Item>[];
    final seen = {...excludeKeys, widget.item.key};
    void addAll(List<Item> list) {
      for (final e in list) {
        if (out.length >= 24) return;
        if (e.kind != widget.item.kind) continue;
        if (seen.add(e.key)) out.add(e);
      }
    }

    addAll(suggested);
    final genres = (meta?.genres ?? '')
        .split('•')
        .map((g) => seriesKey(g.trim()))
        .where((g) => g.isNotEmpty)
        .toSet();
    if (genres.isNotEmpty) {
      for (final r in cat.genreRows) {
        if (genres.contains(seriesKey(r.$1))) addAll(r.$2);
      }
    }
    if (out.isEmpty) addAll(cat.trending);
    return out;
  }

  Future<void> _rate() async {
    final it = widget.item;
    final current = AppState.ratingOf(it);
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Avaliar'),
        content: const Text('O que você achou deste título?'),
        actions: [
          TextButton.icon(
            autofocus: current >= 0,
            onPressed: () => Navigator.pop(context, 1),
            icon: const Icon(Icons.thumb_up),
            label: Text(current == 1 ? 'Gostei ✓' : 'Gostei'),
          ),
          TextButton.icon(
            autofocus: current < 0,
            onPressed: () => Navigator.pop(context, -1),
            icon: const Icon(Icons.thumb_down),
            label: Text(current == -1 ? 'Não gostei ✓' : 'Não gostei'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 0),
            child: const Text('Voltar'),
          ),
        ],
      ),
    );
    if (choice != null && choice != 0 && mounted) {
      setState(() => AppState.toggleRating(it, choice));
    }
  }

  void _trailer() {
    // a lista não traz trailer: avisa sem inventar vídeo nenhum
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Trailer'),
        content: const Text(
          'Este título não trouxe trailer na sua lista. '
          'Use o botão Assistir para ver o conteúdo.',
        ),
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('Entendi'),
          ),
        ],
      ),
    );
  }

  Widget _actionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return FocusBox(
      ensureAlignment: 0.12,
      onTap: onTap,
      child: Container(
        width: 84,
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: darkButton,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: Colors.white),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppType.secondaryButtonSize,
                fontWeight: AppType.secondaryWeight,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _posterRow(List<Item> list, String emptyText) {
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(tvSafeX, 18, tvSafeX, 28),
        child: Text(emptyText, style: TextStyle(fontSize: 16, color: muted)),
      );
    }
    return SizedBox(
      height: 222,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        cacheExtent: 180, // Lite
        padding: const EdgeInsets.symmetric(horizontal: tvSafeX - 6),
        itemCount: list.length,
        itemBuilder: (_, j) => Poster(
          key: ValueKey('detalhe-${list[j].key}'),
          item: list[j],
          onTap: () {
            if (_playerOpen ||
                PlayerRouteGuard.isOpen ||
                PlayerRouteGuard.transitioning) {
              return;
            }
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => DetailPage(item: list[j])),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    final it = widget.item;
    final isSeries = it.kind == Kind.series;
    final title = displayTitleOf(it);
    final tags = titleTagsOf(it);
    // backdrop grande e limpo (16:9): pôster/comprida não entra;
    // sem candidata, degradê neutro enquanto busca em background
    final backdrops = AppState.backdropCandidates(it);
    final effectivePlot = plot.isNotEmpty ? plot : (meta?.plot ?? '');
    // Continuar sincronizado com a Home: episódio em andamento, ou o
    // próximo depois do último com progresso, retomando no ponto exato
    var continueIdx = episodes.indexWhere(
        (e) => AppState.progressOf(e) > 0 && !AppState.isWatched(e));
    if (continueIdx < 0 && episodes.isNotEmpty) {
      var last = -1;
      for (var i = 0; i < episodes.length; i++) {
        if (AppState.isWatched(episodes[i]) ||
            AppState.durationMsOf(episodes[i]) > 0) {
          last = i;
        }
      }
      continueIdx = (last + 1).clamp(0, episodes.length - 1);
    }
    final continueEp =
        continueIdx >= 0 && episodes.isNotEmpty ? episodes[continueIdx] : null;
    final hasProgress = AppState.progressOf(it) > 0 ||
        episodes.any((e) => AppState.progressOf(e) > 0);
    final seriesProgress = episodes.isEmpty
        ? AppState.progressFraction(it)
        : episodes.fold<double>(
              0,
              (sum, e) =>
                  sum +
                  (AppState.isWatched(e)
                      ? 1
                      : (AppState.progressOf(e) > 0
                          ? AppState.progressFraction(e)
                          : (AppState.durationMsOf(e) > 0 ? 1 : 0))),
            ) /
            episodes.length;
    // linha de classificação/temporadas/qualidade (só o que a fonte
    // informa: nota, ano, nº de temporadas, qualidade e áudio)
    final rating = it.rating.isNotEmpty && it.rating != '0'
        ? it.rating
        : (meta?.rating ?? '');
    final metaLine = [
      if (rating.isNotEmpty) '⭐ $rating',
      if (meta != null && meta!.year.isNotEmpty) meta!.year,
      if (isSeries && seasonKeys.isNotEmpty)
        seasonKeys.length == 1
            ? '1 temporada'
            : '${seasonKeys.length} temporadas',
      if (_qualityLabel.isNotEmpty) _qualityLabel,
      if (audioLabelOf(continueEp ?? it) != 'Áudio não informado')
        audioLabelOf(continueEp ?? it),
    ].join('   ');
    final tabs = [
      if (isSeries) 'Episódios',
      'Relacionados',
      'Extras',
    ];
    final tab = _tab.clamp(0, tabs.length - 1);
    final tabName = tabs[tab];
    final currentSeason = seasons.isEmpty
        ? 0
        : (selectedSeason != null && seasons.containsKey(selectedSeason))
            ? selectedSeason!
            : seasonKeys.first;
    final eps = seasons[currentSeason] ?? const <Item>[];
    final size = MediaQuery.of(context).size;
    // cabeçalho cabe na tela do Lite (540p) com as abas aparecendo
    final headerH = (size.height * 0.86).clamp(400.0, 640.0);

    Widget episodeTile(Item ep) {
      final epWatched = AppState.isWatched(ep);
      final epProg = epWatched ? 0.0 : AppState.progressFraction(ep);
      final epDurMs = AppState.durationMsOf(ep);
      final epPosMs = AppState.progressMsOf(ep);
      final thumbs = AppState.backdropCandidates(ep);
      return Padding(
        padding: const EdgeInsets.fromLTRB(tvSafeX, 0, tvSafeX, 8),
        child: FocusBox(
          onTap: () {
            final idx = episodes.indexOf(ep);
            _play(ep, episodes.skip(idx + 1).toList());
          },
          // segurar OK marca/desmarca assistido
          onLongPress: () =>
              setState(() => AppState.setWatched(ep, !epWatched)),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                      child: epWatched
                          ? const Icon(
                              Icons.check_circle,
                              color: accent,
                              size: 26,
                            )
                          : Text(
                              ep.episode > 0 ? '${ep.episode}' : '▶',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w600,
                                color: accent,
                              ),
                            ),
                    ),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 88,
                        height: 50,
                        child: ArtworkImage(
                          item: ep,
                          candidates: thumbs,
                          backdrop: true,
                          cacheWidth: 132,
                          cacheHeight: 75,
                          fallback: ColoredBox(
                            color: panel,
                            child: const Center(
                              child: Icon(Icons.play_circle_outline),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ep.episode > 0
                                ? 'Episódio ${ep.episode} — ${cleanEpisodeTitle(ep)}'
                                : cleanEpisodeTitle(ep),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                              // assistido: título apagado
                              color: epWatched ? muted : fg,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              AudioBadge(item: ep, compact: true),
                              Text(
                                epWatched
                                    ? '✓ Assistido'
                                    : (epDurMs > 0
                                        ? (epPosMs > 0
                                            ? 'Faltam ${fmtDur(Duration(milliseconds: epDurMs - epPosMs))} de ${fmtDur(Duration(milliseconds: epDurMs))}'
                                            : fmtDur(Duration(
                                                milliseconds: epDurMs)))
                                        : (epProg > 0
                                            ? 'Em andamento'
                                            : 'Não assistido')),
                                style: TextStyle(fontSize: 14, color: muted),
                              ),
                            ],
                          ),
                          if (ep.plot.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              ep.plot,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14, color: muted),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Tooltip(
                      message: epWatched
                          ? 'Desmarcar assistido'
                          : 'Marcar como assistido',
                      child: IconButton(
                        icon: Icon(
                          epWatched
                              ? Icons.check_circle
                              : Icons.check_circle_outline,
                          color: epWatched ? accent : muted,
                          size: 26,
                        ),
                        onPressed: () =>
                            setState(() => AppState.setWatched(ep, !epWatched)),
                      ),
                    ),
                    Icon(
                      epPosMs > 0 && !epWatched
                          ? Icons.play_circle_fill
                          : Icons.play_circle_outline,
                      color: epPosMs > 0 && !epWatched ? accent : muted,
                      size: 22,
                    ),
                  ],
                ),
                if (epProg > 0) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: epProg,
                    minHeight: 5,
                    backgroundColor: const Color(0x3310233B),
                    valueColor: const AlwaysStoppedAnimation(accent),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    Widget extras() {
      final m = meta;
      final lines = <(String, String)>[
        if (m != null && m.awards.isNotEmpty) ('Prêmios', '🏆 ${m.awards}'),
        if (m != null && m.cast.isNotEmpty) ('Elenco', m.cast),
        if (m != null && m.director.isNotEmpty) ('Direção', m.director),
        if (m != null && m.rottenTomatoes.isNotEmpty)
          ('Rotten Tomatoes', '🍅 ${m.rottenTomatoes}'),
        if (m != null && m.imdb.isNotEmpty) ('IMDb', '⭐ ${m.imdb}'),
        if (m != null && m.metacritic.isNotEmpty) ('Metacritic', m.metacritic),
        if (m != null && m.tmdbRating.isNotEmpty) ('TMDB', m.tmdbRating),
        if (seriesProgress > 0)
          (
            isSeries ? 'Progresso da série' : 'Progresso',
            '${(seriesProgress * 100).round()}%'
          ),
      ];
      return Padding(
        padding: const EdgeInsets.fromLTRB(tvSafeX, 16, tvSafeX, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (lines.isEmpty)
              Text(
                'Sem extras para este título ainda. Elenco, prêmios e '
                'notas aparecem aqui quando forem encontrados.',
                style: TextStyle(fontSize: 16, color: muted),
              ),
            for (final (label, value) in lines) ...[
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: muted,
                ),
              ),
              const SizedBox(height: 3),
              Text(value, style: TextStyle(fontSize: 17, color: fg)),
              const SizedBox(height: 14),
            ],
            if (m != null && m.altPosters.where(isTmdbImageUrl).length > 1) ...[
              Text(
                'Capas',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: muted,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 144,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  cacheExtent: 120,
                  itemCount: m.altPosters.where(isTmdbImageUrl).length,
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        optimizedArtworkUrl(
                          m.altPosters.where(isTmdbImageUrl).elementAt(i),
                          backdrop: false,
                        ),
                        width: 96,
                        height: 144,
                        fit: BoxFit.cover,
                        cacheWidth: 128,
                        cacheHeight: 192,
                        filterQuality: FilterQuality.low,
                        errorBuilder: (_, __, ___) => ColoredBox(
                            color: panel,
                            child: const SizedBox(width: 96, height: 144)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return UnderPlayerIsolation(
      child: ExcludeFocus(
        excluding: _playerOpen,
        child: IgnorePointer(
          ignoring: _playerOpen,
          child: Scaffold(
            backgroundColor: opaqueBg,
            body: CustomScrollView(
              physics: const ClampingScrollPhysics(),
              cacheExtent: 220,
              slivers: [
                // ---- cabeçalho: backdrop grande + título à esquerda ----
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: headerH,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: overlayScrim),
                        ArtworkImage(
                          item: it,
                          candidates: backdrops,
                          backdrop: true,
                          fallback: const SizedBox.shrink(),
                          cacheWidth: 768,
                          cacheHeight: 432,
                        ),
                        // Overlay translúcido só aqui: arte full-bleed com
                        // scrim escuro forte atrás de título/sinopse/botões,
                        // legível em cena clara ou escura e em qualquer tema.
                        // Embaixo fecha no fundo opaco das abas/fileiras.
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                overlayScrim.withValues(alpha: 0.94),
                                overlayScrim.withValues(alpha: 0.72),
                                overlayScrim.withValues(alpha: 0.16),
                              ],
                              stops: const [0.0, 0.58, 1.0],
                            ),
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                overlayScrim.withValues(alpha: 0.28),
                                Colors.transparent,
                                opaqueBg,
                              ],
                              stops: const [0.0, 0.42, 1.0],
                            ),
                          ),
                        ),
                        Positioned(
                          left: tvSafeX,
                          top: 14,
                          child: FocusBox(
                            ensureAlignment: 0,
                            onTap: () => Navigator.pop(context),
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: const BoxDecoration(
                                color: Color(0xB305070D),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.arrow_back,
                                  color: Colors.white, size: 21),
                            ),
                          ),
                        ),
                        Padding(
                          padding:
                              EdgeInsets.fromLTRB(tvSafeX + 4, 56, tvSafeX, 14),
                          child: FractionallySizedBox(
                            widthFactor: 0.62,
                            alignment: Alignment.bottomLeft,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.detailTitle(),
                                ),
                                if (tags.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    children: [
                                      for (final t in tags)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xB305070D),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(t,
                                              style: const TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w500,
                                                  color: Colors.white)),
                                        ),
                                    ],
                                  ),
                                ],
                                if (metaLine.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    metaLine,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppType.overlayMetadata(),
                                  ),
                                ],
                                const SizedBox(height: 12),
                                SizedBox(
                                  width: 240,
                                  child: FilledButton.icon(
                                    autofocus: true,
                                    style: ButtonStyle(
                                      minimumSize: const WidgetStatePropertyAll(
                                          Size(240, 40)),
                                      backgroundColor:
                                          const WidgetStatePropertyAll(
                                              darkButton),
                                      foregroundColor:
                                          const WidgetStatePropertyAll(
                                              Colors.white),
                                      side: WidgetStateProperty.resolveWith(
                                        (states) => BorderSide(
                                          color: states
                                                  .contains(WidgetState.focused)
                                              ? Colors.white
                                              : Colors.transparent,
                                          width: 3,
                                        ),
                                      ),
                                    ),
                                    onPressed: () {
                                      if (!isSeries) {
                                        _play(it, const []);
                                      } else if (continueEp != null) {
                                        _play(
                                          continueEp,
                                          episodes
                                              .skip(continueIdx + 1)
                                              .toList(),
                                        );
                                      }
                                    },
                                    icon:
                                        const Icon(Icons.play_arrow, size: 19),
                                    label: Text(
                                      continueEp != null &&
                                              continueEp.episode > 0
                                          ? '${hasProgress ? 'Continuar' : 'Assistir'} '
                                              'T${continueEp.season} E${continueEp.episode}'
                                          : (hasProgress
                                              ? 'Continuar'
                                              : 'Assistir'),
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: AppType.buttonWeight,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    _actionButton(
                                      icon: AppState.isFav(it)
                                          ? Icons.check
                                          : Icons.add,
                                      label: 'Minha lista',
                                      active: AppState.isFav(it),
                                      onTap: () => setState(
                                          () => AppState.toggleFav(it)),
                                    ),
                                    const SizedBox(width: 12),
                                    _actionButton(
                                      icon: AppState.ratingOf(it) == -1
                                          ? Icons.thumb_down
                                          : Icons.thumb_up,
                                      label: AppState.ratingOf(it) == 0
                                          ? 'Avaliar'
                                          : 'Avaliar ✓',
                                      active: AppState.ratingOf(it) != 0,
                                      onTap: _rate,
                                    ),
                                    const SizedBox(width: 12),
                                    _actionButton(
                                      icon: Icons.movie_outlined,
                                      label: 'Trailer',
                                      onTap: _trailer,
                                    ),
                                  ],
                                ),
                                if (effectivePlot.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    effectivePlot,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppType.overlaySynopsis(),
                                  ),
                                ],
                                if (meta != null &&
                                    meta!.genres.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    meta!.genres.replaceAll('•', '  '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppType.overlayMetadata(),
                                  ),
                                ],
                                if (seriesProgress > 0) ...[
                                  const SizedBox(height: 12),
                                  SizedBox(
                                    width: 300,
                                    child: LinearProgressIndicator(
                                      value: seriesProgress.clamp(0.0, 1.0),
                                      minHeight: 5,
                                      backgroundColor: const Color(0x3310233B),
                                      valueColor:
                                          const AlwaysStoppedAnimation(accent),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // ---- abas (troca só com OK) ----
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(tvSafeX, 6, tvSafeX, 10),
                    child: Row(
                      children: [
                        for (var i = 0; i < tabs.length; i++) ...[
                          FocusBox(
                            ensureAlignment: 0.08,
                            onTap: () => setState(() => _tab = i),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color:
                                        i == tab ? accent : Colors.transparent,
                                    width: 3,
                                  ),
                                ),
                              ),
                              child: Text(
                                tabs[i],
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: AppType.tabSize,
                                  fontWeight: i == tab
                                      ? AppType.tabSelectedWeight
                                      : AppType.tabWeight,
                                  color: i == tab ? fg : muted,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                ),
                // ---- conteúdo da aba ----
                if (tabName == 'Episódios') ...[
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (loading)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(
                              child: CircularProgressIndicator(color: accent),
                            ),
                          ),
                        if (error.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                tvSafeX, 8, tvSafeX, 8),
                            child: Text(error, style: TextStyle(color: fg)),
                          ),
                        if (seasons.isNotEmpty) ...[
                          SizedBox(
                            height: 58,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: tvSafeX),
                              itemCount: seasonKeys.length,
                              itemBuilder: (_, si) {
                                final season = seasonKeys[si];
                                final selected = season == currentSeason;
                                return Padding(
                                  padding: const EdgeInsets.only(
                                      right: 8, top: 4, bottom: 4),
                                  child: FocusBox(
                                    ensureAlignment: 0.2,
                                    onTap: () =>
                                        setState(() => selectedSeason = season),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: selected ? darkButton : panel,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                          color: selected
                                              ? accent
                                              : Colors.transparent,
                                        ),
                                      ),
                                      child: Text(
                                        season == 0
                                            ? 'Episódios'
                                            : '${selected ? '✓ ' : ''}Temporada $season',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: selected
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          color: selected ? Colors.white : fg,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                tvSafeX, 8, tvSafeX, 10),
                            child: Text(
                              '${eps.length} ${eps.length == 1 ? 'episódio' : 'episódios'}',
                              style: TextStyle(color: muted),
                            ),
                          ),
                        ],
                        if (!loading && seasons.isEmpty && error.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                tvSafeX, 8, tvSafeX, 24),
                            child: Text(
                              'Nenhum episódio encontrado para esta série.',
                              style: TextStyle(fontSize: 16, color: muted),
                            ),
                          ),
                      ],
                    ),
                  ),
                  SliverList.builder(
                    itemCount: eps.length,
                    itemBuilder: (_, i) => episodeTile(eps[i]),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 28)),
                ] else if (tabName == 'Relacionados')
                  SliverToBoxAdapter(
                    child: _posterRow(
                      _related(const {}),
                      'Sem títulos relacionados ainda.',
                    ),
                  )
                else
                  SliverToBoxAdapter(child: extras()),
              ],
            ),
          ),
        ),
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
  if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) return;
  if (it.kind == Kind.live) {
    unawaited(pushPlayer(context, item: it, liveList: liveList));
  } else {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DetailPage(item: it)),
    );
  }
}

// ---------------- barra superior compacta ----------------
// Navegação principal pedida: Início, Séries, Filmes, Ao vivo,
// Buscar, Configurações. Novidades/Minha lista vivem como trilhas
// da Home; Adicionar lista/Trocar perfil ficam em Configurações.
class TopNavLayout extends StatelessWidget {
  const TopNavLayout({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.child,
    this.autofocusSelected = false,
    this.focusNodes,
    this.onFocusIndex,
    this.overlay = false,
  });
  final String selected;
  final ValueChanged<String> onSelect;
  final Widget child;
  final bool autofocusSelected;
  final List<FocusNode>? focusNodes;
  final ValueChanged<int>? onFocusIndex;
  final bool overlay;
  static const height = 56.0;

  @override
  Widget build(BuildContext context) {
    final bar = TopMenu(
      selected: selected,
      onSelect: onSelect,
      autofocusSelected: autofocusSelected,
      focusNodes: focusNodes,
      onFocusIndex: onFocusIndex,
      overlay: overlay,
    );
    if (overlay) {
      return Stack(
        children: [
          Positioned.fill(child: child),
          Positioned(left: 0, right: 0, top: 0, child: bar),
        ],
      );
    }
    return Column(
      children: [
        bar,
        Expanded(child: child),
      ],
    );
  }
}

class TopMenu extends StatelessWidget {
  const TopMenu({
    super.key,
    required this.selected,
    required this.onSelect,
    this.autofocusSelected = false,
    this.focusNodes,
    this.onFocusIndex,
    this.overlay = false,
  });
  final String selected;
  final ValueChanged<String> onSelect;
  final bool autofocusSelected;
  final List<FocusNode>? focusNodes;
  final ValueChanged<int>? onFocusIndex;
  final bool overlay;

  static const items = <(String, IconData, String)>[
    ('inicio', Icons.home_outlined, 'Início'),
    ('series', Icons.video_library_outlined, 'Séries'),
    ('movie', Icons.movie_outlined, 'Filmes'),
    ('live', Icons.live_tv_outlined, 'Ao vivo'),
    ('search', Icons.search, 'Buscar'),
    ('settings', Icons.settings_outlined, 'Configurações'),
  ];

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final profileName = AppState.profile?.name ?? '';
    return RepaintBoundary(
      child: Container(
        height: TopNavLayout.height,
        padding: const EdgeInsets.symmetric(horizontal: tvSafeX),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: overlay
                ? [
                    overlayScrim.withValues(alpha: 0.88),
                    overlayScrim.withValues(alpha: 0.42),
                    Colors.transparent,
                  ]
                : [opaqueBg, opaqueBg],
            stops: overlay ? const [0.0, 0.72, 1.0] : null,
          ),
        ),
        child: Row(
          children: [
            Image.asset(
              'assets/icon.png',
              width: 24,
              height: 24,
              errorBuilder: (_, __, ___) => Icon(
                Icons.movie_outlined,
                size: 28,
                color: overlay ? Colors.white : fg,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'Cinemax',
              maxLines: 1,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: overlay ? Colors.white : fg,
              ),
            ),
            const SizedBox(width: 20),
            for (var i = 0; i < items.length; i++)
              _TopMenuItem(
                icon: items[i].$2,
                label: items[i].$3,
                selected: items[i].$1 == selected,
                overlay: overlay,
                autofocus: autofocusSelected && items[i].$1 == selected,
                focusNode: focusNodes != null && i < focusNodes!.length
                    ? focusNodes![i]
                    : null,
                onFocus: () => onFocusIndex?.call(i),
                onTap: () => onSelect(items[i].$1),
              ),
            const Spacer(),
            if (profileName.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 11,
                    backgroundColor: deep,
                    child: Text(
                      profileName.characters.first.toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    profileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: overlay ? Colors.white : fg,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _TopMenuItem extends StatefulWidget {
  const _TopMenuItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.overlay = false,
    this.autofocus = false,
    this.focusNode,
    this.onFocus,
  });
  final IconData icon;
  final String label;
  final bool selected, autofocus, overlay;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final VoidCallback? onFocus;
  @override
  State<_TopMenuItem> createState() => _TopMenuItemState();
}

class _TopMenuItemState extends State<_TopMenuItem> {
  bool focused = false;
  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final base = widget.overlay ? Colors.white : fg;
    final color = focused ? Colors.white : base;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        canRequestFocus: true,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        focusColor: Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        onTap: widget.onTap,
        onFocusChange: (v) {
          setState(() => focused = v);
          if (v) {
            navClick();
            widget.onFocus?.call();
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: focused
                ? darkButton
                : (widget.selected
                    ? (widget.overlay
                        ? Colors.white.withValues(alpha: 0.18)
                        : panel)
                    : Colors.transparent),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: focused
                  ? Colors.white
                  : (widget.selected
                      ? Colors.white.withValues(alpha: 0.75)
                      : Colors.transparent),
              width: focused ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 16, color: color),
              const SizedBox(width: 7),
              Text(
                widget.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: AppType.topNavSize,
                  fontWeight: focused || widget.selected
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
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
  if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) return;
  if (!TvNav.tryTransition()) return; // anti-rebote 400ms da transição
  TvNav.report(screen: id, zone: 'header');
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
    case 'novidades':
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => const BrowsePage(
              title: 'Novidades', kind: null, recentOnly: true),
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
    this.recentOnly = false,
  });
  final String title;
  final Kind? kind; // null = tudo
  final bool favOnly;
  final bool recentOnly; // Novidades: adicionados recentemente
  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

// Filmes/Séries separados por categoria da lista: categorias à
// esquerda (cima/baixo troca e já mostra), grade à direita
// (setas andam de forma determinística, sem animação). Voltar
// retorna à tela inicial.
class _BrowsePageState extends State<BrowsePage> {
  String? group;
  List<Item>? _favList;
  int _favVersion = -1;
  int _catIdx = 0, _gridIdx = 0;
  final _catNodes = <int, FocusNode>{};
  final _gridNodes = <int, FocusNode>{};
  final _catScroll = ScrollController();
  final _gridScroll = ScrollController();

  List<Item> get _base {
    final cat = AppState.catalog;
    if (cat == null) return const [];
    if (widget.recentOnly) return cat.recent;
    if (!widget.favOnly) return cat.ofKind(widget.kind);
    if (_favList == null || _favVersion != AppState.catalogVersion) {
      _favVersion = AppState.catalogVersion;
      final favs = AppState.favs;
      _favList = cat.searchPool
          .where((i) => favs.contains(i.contentId) || favs.contains(i.key))
          .toList();
    }
    return _favList!;
  }

  String get _kindKey => switch (widget.kind) {
        Kind.live => 'live',
        Kind.movie => 'movie',
        Kind.series => 'series',
        null => 'all',
      };

  List<String> get _groups => widget.favOnly || widget.recentOnly
      ? const []
      : (AppState.catalog?.groups[_kindKey] ?? const []);

  List<Item> get _shown => group == null
      ? _base
      : (AppState
              .catalog?.groupItems['${widget.kind?.index ?? 'all'}|$group'] ??
          const <Item>[]);

  int get _cols {
    final w = MediaQuery.of(context).size.width;
    if (widget.kind == Kind.live) return w >= 1400 ? 5 : 4;
    // cards menores (pedido do Fábio + Lite): mais colunas, pôster
    // perto de 132px em vez dos cards grandes da v71.
    return w >= 1700 ? 9 : (w >= 1400 ? 8 : (w >= 1150 ? 6 : 5));
  }

  FocusNode _catNode(int i) => _catNodes.putIfAbsent(i, FocusNode.new);
  FocusNode _gridNode(int i) => _gridNodes.putIfAbsent(i, FocusNode.new);

  @override
  void initState() {
    super.initState();
    // Navegação simples, como nos primeiros APKs: só a travessia de
    // foco do Flutter. O tratador próprio de setas andava junto com
    // ela (o retorno do HardwareKeyboard não bloqueia os atalhos de
    // foco), e cada toque pulava um item.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) EnrichmentQueue.enqueue(_base.take(8));
    });
  }

  @override
  void dispose() {
    for (final n in _catNodes.values) {
      n.dispose();
    }
    for (final n in _gridNodes.values) {
      n.dispose();
    }
    _catScroll.dispose();
    _gridScroll.dispose();
    super.dispose();
  }

  void _focusCat(int i) {
    final total = _groups.length + 1;
    _catIdx = i.clamp(0, total - 1);
    final g = _catIdx == 0 ? null : _groups[_catIdx - 1];
    if (g != group) {
      setState(() {
        group = g;
        _gridIdx = 0;
      });
      if (_gridScroll.hasClients) _gridScroll.jumpTo(0);
    }
    if (_catScroll.hasClients) {
      final target = (_catIdx * 56.0 - 180)
          .clamp(0.0, _catScroll.position.maxScrollExtent);
      _catScroll.animateTo(target,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !topRouteIsPlayer.value) {
        _catNode(_catIdx).requestFocus();
      }
    });
  }

  void _focusGrid(int i) {
    final total = min(_shown.length, 360);
    if (total == 0) return;
    _gridIdx = i.clamp(0, total - 1);
    if (_gridScroll.hasClients) {
      final w = MediaQuery.of(context).size.width - 40 - 292 - 0;
      final cardW = (w - 24 - (_cols - 1) * 8) / _cols;
      final aspect = widget.kind == Kind.live ? 1.66 : 0.66;
      final rowH = cardW / aspect + 8;
      final row = _gridIdx ~/ _cols;
      final target =
          (row * rowH - 120).clamp(0.0, _gridScroll.position.maxScrollExtent);
      _gridScroll.animateTo(target,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !topRouteIsPlayer.value) {
        _gridNode(_gridIdx).requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    final groups = _groups;
    final shown = _shown;
    final liveList = widget.kind == Kind.live ? shown : const <Item>[];
    return UnderPlayerIsolation(
      child: Scaffold(
        backgroundColor: opaqueBg,
        body: TopNavLayout(
          overlay: false,
          selected: widget.favOnly
              ? 'favs'
              : widget.recentOnly
                  ? 'novidades'
                  : switch (widget.kind) {
                      Kind.live => 'live',
                      Kind.movie => 'movie',
                      Kind.series => 'series',
                      null => 'inicio',
                    },
          onSelect: (id) => navigateFromMenu(
            context,
            id,
            onReturn: () {
              if (mounted) setState(() {});
            },
          ),
          child: ColoredBox(
            color: opaqueBg,
            child: Padding(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(tvSafeX, 16, tvSafeX, 8),
                    child: Row(
                      children: [
                        Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w600,
                            color: fg,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Flexible(
                          child: Text(
                            group ??
                                (widget.recentOnly
                                    ? 'Adicionados recentemente'
                                    : 'Todas as categorias'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 17, color: muted),
                          ),
                        ),
                        // estado contido só na aba Ao vivo, nunca vazando
                        // como barra fantasma nas outras telas
                        if (widget.kind == Kind.live && AppState.loading) ...[
                          const SizedBox(width: 16),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: panel,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Organizando canais…',
                              maxLines: 1,
                              style: TextStyle(fontSize: 14, color: muted),
                            ),
                          ),
                        ],
                        const Spacer(),
                        Text(
                          'Voltar retorna ao início',
                          maxLines: 1,
                          style: TextStyle(fontSize: 14, color: muted),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!widget.favOnly && !widget.recentOnly)
                          SizedBox(
                            width: 292,
                            child: ListView.builder(
                              controller: _catScroll,
                              padding: const EdgeInsets.fromLTRB(12, 6, 8, 20),
                              itemExtent: 56,
                              itemCount: groups.length + 1,
                              itemBuilder: (_, i) {
                                final g = i == 0 ? null : groups[i - 1];
                                final selected = group == g;
                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 3),
                                  child: InkWell(
                                    focusNode: _catNode(i),
                                    autofocus: i == 0,
                                    canRequestFocus: true,
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () {
                                      _focusCat(i);
                                      _focusGrid(0);
                                    },
                                    onFocusChange: (v) {
                                      if (v && _catIdx != i) _focusCat(i);
                                    },
                                    child: Container(
                                      alignment: Alignment.centerLeft,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14),
                                      decoration: BoxDecoration(
                                        color: selected ? accent : panel,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        g ?? 'Todas',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: selected
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          color: selected ? ink : fg,
                                        ),
                                      ),
                                    ),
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
                                              : remoteAccountsEnabled
                                                  ? 'Nada em ${widget.title} ainda. A lista é gerenciada remotamente pelo painel.'
                                                  : 'Nada em ${widget.title} ainda. Adicione uma lista para ver o conteúdo aqui.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              fontSize: 18, color: fg),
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
                                          icon: Icon(remoteAccountsEnabled
                                              ? Icons.account_circle_outlined
                                              : Icons.playlist_add),
                                          label: Text(remoteAccountsEnabled
                                              ? 'Conta e lista remota'
                                              : 'Adicionar lista'),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : GridView.builder(
                                  controller: _gridScroll,
                                  cacheExtent: 70,
                                  padding:
                                      const EdgeInsets.fromLTRB(12, 12, 12, 48),
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: _cols,
                                    // aspecto casado com o card (pôster 2:3 /
                                    // banner 16:9 + respiro de foco); o gap
                                    // vem só do padding do card, consistente
                                    childAspectRatio:
                                        widget.kind == Kind.live ? 1.66 : 0.66,
                                    crossAxisSpacing: 0,
                                    mainAxisSpacing: 0,
                                  ),
                                  itemCount: min(shown.length, 360),
                                  itemBuilder: (_, i) => Poster(
                                    key: ValueKey('grade-${shown[i].key}'),
                                    item: shown[i],
                                    horizontal: widget.kind == Kind.live,
                                    width: posterCardWidth,
                                    focusNode: _gridNode(i),
                                    autofocus:
                                        (widget.favOnly || widget.recentOnly) &&
                                            i == 0,
                                    ensureVisibleOnFocus: true,
                                    onFocus: () {
                                      _gridIdx = i;
                                    },
                                    onTap: () => openItem(context, shown[i],
                                        liveList: liveList),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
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
        // Fatias com respiro: busca rara não congela a UI varrendo
        // 293 mil itens de uma vez; metadados só nos já resolvidos.
        for (var start = 0;
            start < cat.searchPool.length && out.length < 120;
            start += 4000) {
          if (token != _searchToken) return;
          final end = min(start + 4000, cat.searchPool.length);
          for (var i = start; i < end && out.length < 120; i++) {
            final it = cat.searchPool[i];
            if (it.searchText.contains(needle) ||
                MetadataCache.searchTextFor(it).contains(needle)) {
              if (seen.add(it.key)) out.add(it);
            }
          }
          await Future<void>.delayed(Duration.zero);
        }
      }
      if (!mounted || token != _searchToken) return;
      setState(() {
        results = out;
        searchingRemote = needle.length >= 3;
      });
      EnrichmentQueue.enqueue(out.take(6));
      if (needle.length < 3) return;
      final remote = await tmdbSearchCatalog(q.trim());
      if (!mounted || token != _searchToken) return;
      setState(() {
        searchingRemote = false;
        results = [
          ...out,
          for (final it in remote)
            if (seen.add(it.key)) it,
        ].take(120).toList();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    return UnderPlayerIsolation(
      child: Scaffold(
        backgroundColor: opaqueBg,
        body: TopNavLayout(
          overlay: false,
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
          child: ColoredBox(
            color: opaqueBg,
            child: Padding(
              padding: EdgeInsets.zero,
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
                          SizedBox(height: 8),
                          Text(
                            searchingRemote
                                ? 'Buscando também por ator, diretor e gênero…'
                                : 'Busque por título, ator, diretor ou gênero.',
                            style: TextStyle(color: muted, fontSize: 13),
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
                            cacheExtent: 70,
                            padding: const EdgeInsets.fromLTRB(
                              24,
                              16,
                              tvSafeX,
                              24,
                            ),
                            gridDelegate:
                                const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 150,
                              childAspectRatio: 0.66,
                              crossAxisSpacing: 0,
                              mainAxisSpacing: 0,
                            ),
                            itemCount: min(results.length, 120),
                            itemBuilder: (_, i) => Poster(
                              key: ValueKey('busca-${results[i].key}'),
                              item: results[i],
                              width: posterCardWidth,
                              onTap: () => openItem(context, results[i]),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------- perfis ----------------
const profileColors = [
  0xFFE50914,
  0xFF1E90FF,
  0xFF2ECC71,
  0xFF9E9E9E,
  0xFF9B59B6,
];

class ProfilesPage extends StatefulWidget {
  const ProfilesPage({super.key});
  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<ProfilesPage> {
  List<Profile> profiles = loadProfiles();
  bool _manage = false;
  DateTime? _backArmedAt;
  Timer? _backHintTimer;
  bool _showExitHint = false;

  @override
  void dispose() {
    _backHintTimer?.cancel();
    super.dispose();
  }

  int get _initialFocus {
    final lastId = prefs.getString('last_profile_id');
    final i = profiles.indexWhere((p) => p.id == lastId);
    return i < 0 ? 0 : i;
  }

  void _enter(Profile p) {
    // troca limpa: sem overlay/player/snackbar do perfil anterior;
    // histórico/favoritos/progresso são por perfil (chave pid)
    ScaffoldMessenger.of(context).clearSnackBars();
    AppState.switchProfile(p);
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const HomePage()),
    );
  }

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
    if (r == null || r[0].trim().isEmpty || !mounted) return;
    final firstProfile = p == null && profiles.isEmpty;
    setState(() {
      if (p == null) {
        profiles.add(
          Profile(
            id: newId(),
            name: r[0].trim(),
            color: profileColors[profiles.length % profileColors.length],
          ),
        );
      } else {
        final idx = profiles.indexOf(p);
        profiles[idx] = Profile(id: p.id, name: r[0].trim(), color: p.color);
      }
      saveProfiles(profiles);
    });
    if (firstProfile && mounted) _enter(profiles.first);
  }

  Future<void> _manageProfile(Profile p) async {
    final action = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: panel,
        title: Text('Perfil ${p.name}'),
        content: const Text('Editar ou apagar este perfil?'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, 'edit'),
            child: const Text('Editar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: const Text(
              'Apagar',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'edit') {
      await _addOrEdit(p);
    } else if (action == 'delete') {
      if (!await confirm(context, 'Apagar', 'Apagar o perfil ${p.name}?')) {
        return;
      }
      setState(() {
        profiles.remove(p);
        saveProfiles(profiles);
      });
      // limpa os dados desse perfil e o "último perfil" se era ele
      prefs.remove('hist_${p.id}');
      prefs.remove('favs_${p.id}');
      prefs.remove('liked_${p.id}');
      prefs.remove('disliked_${p.id}');
      if (prefs.getString('last_profile_id') == p.id) {
        prefs.remove('last_profile_id');
      }
      if (AppState.profile?.id == p.id) AppState.profile = null;
    }
  }

  void _handleBack() {
    if (_manage) {
      setState(() => _manage = false);
      return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    // raiz (abertura/troca de perfil): Voltar 2x sai, sem resíduo
    final now = DateTime.now();
    if (_backArmedAt != null &&
        now.difference(_backArmedAt!) <= const Duration(seconds: 2)) {
      _backHintTimer?.cancel();
      SystemNavigator.pop();
      return;
    }
    _backArmedAt = now;
    setState(() => _showExitHint = true);
    _backHintTimer?.cancel();
    _backHintTimer = Timer(const Duration(seconds: 2), () {
      _backArmedAt = null;
      if (mounted) setState(() => _showExitHint = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _manage ? 'Gerenciar perfis' : 'Quem está assistindo?',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 26),
                // fileira contida com respiro: o anel de foco do
                // avatar nunca corta o vizinho
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < profiles.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: onMenu(
                            () => _manageProfile(profiles[i]),
                            _ProfileTile(
                              key: ValueKey('perfil-${profiles[i].id}'),
                              name: profiles[i].name,
                              color: Color(profiles[i].color),
                              manage: _manage,
                              autofocus: i == _initialFocus,
                              onTap: () => _manage
                                  ? _manageProfile(profiles[i])
                                  : _enter(profiles[i]),
                            ),
                          ),
                        ),
                      if (profiles.length < 5)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: _ProfileTile(
                            key: const ValueKey('perfil-adicionar'),
                            name: 'Adicionar',
                            color: panel,
                            add: true,
                            autofocus: profiles.isEmpty,
                            onTap: () => _addOrEdit(),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _manage = !_manage),
                      icon: Icon(_manage ? Icons.check : Icons.edit),
                      label: Text(_manage ? 'Concluir' : 'Gerenciar perfis'),
                    ),
                    if (remoteAccountsEnabled)
                      OutlinedButton.icon(
                        onPressed: () async {
                          try {
                            await RemoteAccount.signOut();
                          } catch (_) {
                            await RemoteAccount.signOut(pushFirst: false);
                          }
                          if (!mounted) return;
                          Navigator.pushAndRemoveUntil(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const AccountGatePage()),
                            (r) => false,
                          );
                        },
                        icon: const Icon(Icons.logout),
                        label: const Text('Sair da conta'),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => setState(() {
                        AppState.rememberLastProfile =
                            !AppState.rememberLastProfile;
                      }),
                      icon: Icon(
                        AppState.rememberLastProfile
                            ? Icons.check_box
                            : Icons.check_box_outline_blank,
                      ),
                      label: Text(
                        AppState.rememberLastProfile
                            ? 'Entrar direto no último perfil: ligado'
                            : 'Entrar direto no último perfil: desligado',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 26,
                  child: _showExitHint
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: deep,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'Aperte Voltar novamente para sair',
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: Colors.white,
                            ),
                          ),
                        )
                      : Text(
                          _manage
                              ? 'OK sobre um perfil: editar/apagar • Voltar conclui'
                              : 'Setas escolhem • OK entra • histórico e favoritos são de cada perfil',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: muted, fontSize: 14),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Avatar redondo estilo Netflix: anel de foco nítido ao redor do
/// círculo (sem escalar, sem cortar vizinhos), nome abaixo truncado.
class _ProfileTile extends StatefulWidget {
  const _ProfileTile({
    super.key,
    required this.name,
    required this.color,
    required this.onTap,
    this.autofocus = false,
    this.manage = false,
    this.add = false,
  });
  final String name;
  final Color color;
  final VoidCallback onTap;
  final bool autofocus, manage, add;
  @override
  State<_ProfileTile> createState() => _ProfileTileState();
}

class _ProfileTileState extends State<_ProfileTile> {
  bool _focused = false;
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    final initial = widget.name.trim().isEmpty
        ? '?'
        : widget.name.trim().characters.first.toUpperCase();
    return InkWell(
      autofocus: widget.autofocus,
      canRequestFocus: true,
      borderRadius: BorderRadius.circular(24),
      onTap: widget.onTap,
      onFocusChange: (v) {
        setState(() => _focused = v);
        if (v) {
          navClick();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              Scrollable.ensureVisible(
                context,
                alignment: 0.5,
                duration: Duration.zero,
              );
            }
          });
        }
      },
      child: SizedBox(
        width: 148,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 124,
                  height: 124,
                  decoration: BoxDecoration(
                    color: widget.color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _focused ? accent : Colors.transparent,
                      width: 5,
                    ),
                    boxShadow: _focused
                        ? const [
                            BoxShadow(
                              color: Colors.black45,
                              blurRadius: 16,
                              offset: Offset(0, 6),
                            ),
                          ]
                        : null,
                  ),
                  child: Center(
                    child: widget.add
                        ? Icon(Icons.add, size: 58, color: muted)
                        : Text(
                            initial,
                            style: const TextStyle(
                              fontSize: 52,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                  ),
                ),
                if (widget.manage && !widget.add)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.edit, size: 18, color: ink),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              widget.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: _focused ? fg : muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- início ----------------

// ---------------- Top 10 + trilhas sazonais (da própria lista) ----
// Calculados só do catálogo já carregado/cacheado: nenhuma chamada
// de rede, nenhuma sobrescrita da lista. Sem itens válidos
// suficientes, a faixa simplesmente não entra na Home.

/// Top 10 separados: sinais TMDB (trending da semana +
/// popularidade) de filmes e séries, nunca misturados, cruzados
/// somente com itens existentes na lista. Não varre/resolve 293
/// mil itens: usa índice por título do catálogo, cache local de
/// trending por tipo (12h) e fila em segundo plano p/ candidatos.
/// Sem correspondências suficientes, só aquela faixa fica oculta.
const top10MoviesTitle = 'Top 10 filmes hoje';
const top10SeriesTitle = 'Top 10 séries hoje';

bool isTop10Title(String title) =>
    title == top10MoviesTitle || title == top10SeriesTitle;

typedef Top10Rows = ({List<Item> movies, List<Item> series});

String _tmdbTitleKey(String raw) => seriesKey(raw)
    .replaceAll(RegExp(r'\b(19|20)\d{2}\b'), ' ')
    .replaceAll(_spaceRe, ' ')
    .trim();

List<Item> _crossTmdbTrending(
  Catalog catalog,
  List<Map<String, dynamic>> entries,
  Kind kind,
) {
  final expectedType = kind == Kind.movie ? 'movie' : 'tv';
  final scored = <(Item, double)>[];
  final seen = <String>{};
  // Teto duro por tipo: 2 páginas TMDB. Consulta direta no índice
  // byTitle; nunca varredura do catálogo na thread da interface.
  final capped = entries.take(40).toList();
  for (var entryIndex = 0; entryIndex < capped.length; entryIndex++) {
    final entry = capped[entryIndex];
    final type = '${entry['type'] ?? ''}';
    if (type != expectedType) continue;
    final year = '${entry['year'] ?? ''}';
    final popularity = (entry['popularity'] as num?)?.toDouble() ?? 0;
    // Rank próprio do tipo (filme não empurra série e vice-versa).
    // Também normaliza o cache antigo v1, onde tv vinha após movie.
    final rank = entryIndex + 1;
    Item? best;
    var bestScore = -1.0;
    for (final title in (entry['titles'] as List?) ?? const []) {
      final titleKey = seriesKey('$title');
      final candidates = <Item>{
        ...?catalog.byTitle[titleKey],
        ...?catalog.byTitle[_tmdbTitleKey('$title')],
      };
      for (final it in candidates) {
        if (it.kind != kind) continue;
        var score = popularity + (200 - rank).clamp(0, 200);
        final (_, itemYear) = cleanTitleYear(it);
        if (year.isNotEmpty && itemYear == year) score += 80;
        if (year.isNotEmpty && itemYear.isNotEmpty && itemYear != year) {
          score -= 60;
        }
        if (score > bestScore) {
          bestScore = score;
          best = it;
        }
      }
    }
    if (best == null || !seen.add(best.contentId)) continue;
    scored.add((best, bestScore));
    // Semeia cache com arte/popularidade TMDB do trending: card já
    // nasce com poster TMDB e ranking persiste entre aberturas.
    final (title, itemYear) = cleanTitleYear(best);
    final cacheKey = '${best.kind.index}|${seriesKey(title)}|$itemYear';
    final meta = MetadataCache.forItem(best) ?? MetaInfo(found: true);
    final before =
        '${meta.tmdbId}|${meta.tmdbTrendRank}|${meta.popularity}|${meta.poster}|${meta.backdrop}';
    meta.found = true;
    meta.source = 'TMDb';
    meta.tmdbId = (entry['id'] as num?)?.toInt() ?? meta.tmdbId;
    meta.tmdbType = type;
    meta.tmdbTrendRank = rank;
    if (popularity > 0) meta.popularity = popularity;
    final poster = '${entry['poster'] ?? ''}';
    final backdrop = '${entry['backdrop'] ?? ''}';
    if (isTmdbImageUrl(poster)) meta.poster = poster;
    if (isTmdbImageUrl(backdrop)) meta.backdrop = backdrop;
    if (meta.year.isEmpty) meta.year = year;
    final after =
        '${meta.tmdbId}|${meta.tmdbTrendRank}|${meta.popularity}|${meta.poster}|${meta.backdrop}';
    if (before != after) MetadataCache.remember(cacheKey, best, meta);
  }
  scored.sort((a, b) => b.$2.compareTo(a.$2));
  return [for (final e in scored.take(10)) e.$1];
}

/// Cache TMDB separado por tipo. v2 guarda movie/tv em listas
/// próprias (máx. 40 entradas cada); v1 antigo é lido e repartido
/// por `type`, sem rede e sem misturar as fileiras.
({int ts, Map<String, List<Map<String, dynamic>>> entries})
    _readTmdbTrendingCache() {
  final empty = <String, List<Map<String, dynamic>>>{
    'movie': const [],
    'tv': const [],
  };
  try {
    final rawV2 = prefs.getString('tmdb_trending_v2');
    if (rawV2 != null) {
      final decoded = jsonDecode(rawV2);
      if (decoded is Map) {
        List<Map<String, dynamic>> readList(Object? value) => [
              for (final e in (value as List?) ?? const [])
                if (e is Map) e.cast<String, dynamic>(),
            ].take(40).toList();
        return (
          ts: (decoded['ts'] as num?)?.toInt() ?? 0,
          entries: {
            'movie': readList(decoded['movie']),
            'tv': readList(decoded['tv']),
          },
        );
      }
    }
    final rawV1 = prefs.getString('tmdb_trending_v1');
    if (rawV1 != null) {
      final decoded = jsonDecode(rawV1);
      if (decoded is Map && decoded['entries'] is List) {
        final entries = <String, List<Map<String, dynamic>>>{
          'movie': [],
          'tv': [],
        };
        for (final e in decoded['entries'] as List) {
          if (e is! Map) continue;
          final entry = e.cast<String, dynamic>();
          final type = '${entry['type'] ?? ''}';
          final list = entries[type];
          if (list != null && list.length < 40) list.add(entry);
        }
        return (
          ts: (decoded['ts'] as num?)?.toInt() ?? 0,
          entries: entries,
        );
      }
    }
  } catch (_) {}
  return (ts: 0, entries: empty);
}

void _clearTmdbTrendingCache() {
  prefs.remove('tmdb_trending_v1');
  prefs.remove('tmdb_trending_v2');
}

/// Fallback só com popularidade TMDB já resolvida em cache, do
/// mesmo tipo; nunca ranking inventado só pela lista. Pool curto e
/// pré-calculado (trending/recentes + início de filmes/séries),
/// sem varrer o catálogo.
List<Item> _top10Fallback(Catalog catalog, Kind kind) {
  final seen = <String>{};
  final scored = <(Item, double)>[];
  final pool = <Item>[
    ...catalog.trending.where((it) => it.kind == kind),
    ...catalog.recent.where((it) => it.kind == kind),
    ...(kind == Kind.movie ? catalog.movies : catalog.series).take(96),
  ];
  for (final it in pool) {
    if (it.kind != kind || !seen.add(it.contentId)) continue;
    final meta = MetadataCache.forItem(it);
    if (meta == null) continue;
    final expectedType = kind == Kind.movie ? 'movie' : 'tv';
    if (meta.tmdbType.isNotEmpty && meta.tmdbType != expectedType) {
      continue;
    }
    final pop = meta.popularity;
    final rank = meta.tmdbTrendRank;
    if (pop <= 0 && rank <= 0) continue;
    scored.add((it, pop + (rank > 0 ? (200 - rank).clamp(0, 200) : 0)));
  }
  scored.sort((a, b) => b.$2.compareTo(a.$2));
  final out = [for (final e in scored.take(10)) e.$1];
  return out.length >= 3 ? out : const [];
}

List<Item> top10Items(Catalog? catalog, Kind kind) {
  if (catalog == null || kind == Kind.live) return const [];
  final type = kind == Kind.movie ? 'movie' : 'tv';
  final entries = _readTmdbTrendingCache().entries[type] ?? const [];
  if (entries.isNotEmpty) {
    final crossed = _crossTmdbTrending(catalog, entries, kind);
    if (crossed.length >= 3) return crossed;
  }
  return _top10Fallback(catalog, kind);
}

Top10Rows top10Rows(Catalog? catalog) => (
      movies: top10Items(catalog, Kind.movie),
      series: top10Items(catalog, Kind.series),
    );

Future<Top10Rows> refreshTmdbTop10(Catalog? catalog,
    {bool force = false}) async {
  if (catalog == null) {
    return (movies: const <Item>[], series: const <Item>[]);
  }
  final key = await apiKey('tmdb_api_key');
  if (key.isEmpty) return top10Rows(catalog);
  final cached = _readTmdbTrendingCache();
  if (!force && cached.ts > 0) {
    final age = DateTime.now().millisecondsSinceEpoch - cached.ts;
    if (age < const Duration(hours: 12).inMilliseconds) {
      return top10Rows(catalog);
    }
  }
  // Mesmas 4 chamadas de antes (2 páginas movie + 2 tv), sempre
  // sequenciais e fora do caminho do foco: nada por passo de seta.
  final fetched = <String, List<Map<String, dynamic>>>{
    'movie': [],
    'tv': [],
  };
  for (final type in const ['movie', 'tv']) {
    var rank = 0; // rank reinicia por tipo
    for (var page = 1; page <= 2; page++) {
      final data = await _tmdbGet(key, '/3/trending/$type/week', {
        'language': 'pt-BR',
        'page': '$page',
      });
      for (final r in (data?['results'] as List?) ?? const []) {
        if (r is! Map || fetched[type]!.length >= 40) continue;
        rank++;
        final date = '${r['release_date'] ?? r['first_air_date'] ?? ''}';
        final posterPath = _na(r['poster_path']);
        final backdropPath = _na(r['backdrop_path']);
        fetched[type]!.add({
          'id': (r['id'] as num?)?.toInt() ?? 0,
          'type': type,
          'rank': rank,
          'popularity': (r['popularity'] as num?)?.toDouble() ?? 0,
          'year': date.length >= 4 ? date.substring(0, 4) : '',
          'titles': [
            for (final n in [
              r['title'],
              r['name'],
              r['original_title'],
              r['original_name'],
            ])
              if (_na(n).isNotEmpty) _na(n),
          ],
          'poster': posterPath.isEmpty
              ? ''
              : 'https://image.tmdb.org/t/p/w342$posterPath',
          'backdrop': backdropPath.isEmpty
              ? ''
              : 'https://image.tmdb.org/t/p/w780$backdropPath',
        });
      }
    }
  }
  if (fetched['movie']!.isEmpty && fetched['tv']!.isEmpty) {
    return top10Rows(catalog);
  }
  // Se um tipo falhar nesta rodada, preserva o cache anterior dele
  // em vez de apagar a fileira; o outro tipo atualiza normalmente.
  final entries = <String, List<Map<String, dynamic>>>{
    'movie': fetched['movie']!.isNotEmpty
        ? fetched['movie']!
        : (cached.entries['movie'] ?? const []),
    'tv': fetched['tv']!.isNotEmpty
        ? fetched['tv']!
        : (cached.entries['tv'] ?? const []),
  };
  try {
    prefs.setString(
      'tmdb_trending_v2',
      jsonEncode({
        'ts': DateTime.now().millisecondsSinceEpoch,
        'movie': entries['movie'],
        'tv': entries['tv'],
      }),
    );
    prefs.remove('tmdb_trending_v1');
  } catch (_) {}
  final crossedMovies =
      _crossTmdbTrending(catalog, entries['movie']!, Kind.movie);
  final crossedSeries =
      _crossTmdbTrending(catalog, entries['tv']!, Kind.series);
  final movies = crossedMovies.length >= 3
      ? crossedMovies
      : _top10Fallback(catalog, Kind.movie);
  final series = crossedSeries.length >= 3
      ? crossedSeries
      : _top10Fallback(catalog, Kind.series);
  if (movies.isNotEmpty || series.isNotEmpty) metaVersion.value++;
  // Poucas correspondências num tipo: resolve popularidade de
  // poucos candidatos daquele tipo em segundo plano (fila já
  // limitada/cooldown), sem travar a Home nem misturar os tipos.
  if (movies.length < 3) {
    EnrichmentQueue.enqueue([
      ...catalog.trending.where((it) => it.kind == Kind.movie).take(6),
      ...catalog.movies.take(6),
    ]);
  }
  if (series.length < 3) {
    EnrichmentQueue.enqueue([
      ...catalog.trending.where((it) => it.kind == Kind.series).take(6),
      ...catalog.series.take(6),
    ]);
  }
  return (movies: movies, series: series);
}

class SeasonalRow {
  const SeasonalRow(this.title, this.items);
  final String title;
  final List<Item> items;
}

/// Janelas sazonais (mês/dia). Sobreposição: vence a temporada cujo
/// centro está mais perto do dia atual.
const _seasonWindows = <(String, String, int, int, int, int)>[
  // id, título da faixa, início mês/dia, fim mês/dia
  ('halloween', 'Especial de Halloween', 10, 15, 11, 2),
  ('natal', 'Especial de Natal', 12, 1, 12, 26),
  ('ano-novo', 'Especial de Ano Novo', 12, 27, 1, 5),
];

String? activeSeasonId(DateTime now) {
  // simulação p/ teste (prévia/ajuste interno): 'MM-DD' salvo
  try {
    final o = prefs.getString('seasonal_override') ?? '';
    final m = RegExp(r'^(\d{2})-(\d{2})$').firstMatch(o);
    if (m != null) {
      now = DateTime(now.year, int.parse(m.group(1)!), int.parse(m.group(2)!));
    }
  } catch (_) {}
  int dayOfYear(int month, int day) =>
      DateTime(now.year, month, day).difference(DateTime(now.year)).inDays;
  final today = dayOfYear(now.month, now.day);
  String? best;
  var bestDist = 1 << 30;
  for (final (id, _, sm, sd, em, ed) in _seasonWindows) {
    var start = dayOfYear(sm, sd);
    var end = dayOfYear(em, ed);
    if (end < start) end += 365; // janela que vira o ano (Ano Novo)
    var t = today;
    if (t < start - 182) t += 365;
    if (t < start || t > end) continue;
    final center = (start + end) ~/ 2;
    final dist = (t - center).abs();
    if (dist < bestDist) {
      bestDist = dist;
      best = id;
    }
  }
  return best;
}

const _seasonWords = <String, (List<String>, List<String>)>{
  // id -> (palavras fortes no título/categoria, palavras de apoio)
  'halloween': (
    ['halloween', 'dia das bruxas'],
    ['terror', 'horror', 'bruxa', 'fantasma', 'assombrad'],
  ),
  'natal': (
    ['natal', 'christmas', 'xmas', 'papai noel', 'noite feliz'],
    ['noel', 'rena', 'sino de natal'],
  ),
  'ano-novo': (
    ['ano novo', 'new year', 'reveillon', 'virada do ano'],
    ['retrospectiva', 'festa de fim de ano', 'contagem regressiva'],
  ),
};

/// Faixa sazonal ativa: filmes/séries + episódios especiais achados
/// dentro das temporadas. Episódio entra pelo próprio item (abre
/// direto nos detalhes/reprodução, histórico por perfil intacto).
/// Calculado uma vez dentro do buildCatalog (isolate), nunca no
/// build da Home. Usa searchText memoizado e teto de candidatos.
(String, List<Item>) _seasonalForCatalog(
  List<Item> searchPool,
  Map<String, List<Item>> episodesBySeries,
) {
  final season = activeSeasonId(DateTime.now());
  if (season == null) return ('', const []);
  final title = _seasonWindows.firstWhere((w) => w.$1 == season).$2;
  final (strong, support) = _seasonWords[season]!;
  final scored = <(int, Item)>[];
  final seen = <String>{};
  void consider(Item it, {int bonus = 0}) {
    if (it.kind == Kind.live || !seen.add(it.key)) return;
    final t = it.searchText;
    var score = bonus;
    if (strong.any(t.contains)) score += 5;
    if (support.any(t.contains)) score += 2;
    if (score >= 3) scored.add((score, it));
  }

  for (final it in searchPool) {
    consider(it);
    if (scored.length >= 96) break;
  }
  if (scored.length < 24) {
    outer:
    for (final eps in episodesBySeries.values) {
      for (final ep in eps) {
        if (scored.length >= 48) break outer;
        final raw = ep.name.toLowerCase();
        if (!strong.any(raw.contains) && !raw.contains('especial')) continue;
        consider(ep, bonus: 1);
      }
    }
  }
  if (scored.length < 4) return ('', const []);
  scored.sort((a, b) => b.$1.compareTo(a.$1));
  return (title, [for (final e in scored.take(18)) e.$2]);
}

SeasonalRow? seasonalRow(Catalog? catalog, DateTime now) {
  if (catalog == null || catalog.seasonalItems.isEmpty) return null;
  return SeasonalRow(catalog.seasonalTitle, catalog.seasonalItems);
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // Navegação determinística por D-pad (ordem fixa: menu superior ->
  // Assistir/Detalhes -> fileiras). A travessia automática do Flutter
  // cortava o destaque ao subir e perdia o item de cada fileira.
  // _zone: 0 menu, 1 destaque, 2+ fileira (_zone - 2).
  int _zone = 1, _menuIdx = 0, _heroIdx = 0, _colIdx = 0;
  final _scroll = ScrollController();
  final _menuNodes = [for (var i = 0; i < 6; i++) FocusNode()]; // topo
  final _heroNodes = [
    for (var i = 0; i < 2; i++) FocusNode()
  ]; // Assistir/Detalhes
  final _cardNodes = <String, FocusNode>{};
  final _rowKeys = <String, GlobalKey>{};
  final _rowScrolls = <String, ScrollController>{};
  final _rowRemembered = <String, int>{}; // fileira -> último item focado
  List<(String, List<Item>, bool)> _homeRows = const [];
  // fileiras de gênero do enriquecimento memoizadas: varrer todo o
  // cache de metadados a cada build pesava a navegação no Lite
  List<MapEntry<String, List<Item>>> _metaGenreCache = const [];
  int _metaGenreStamp = -1;
  // recomendações inteligentes do perfil (cache; isolate, Lite)
  ({
    List<Item> forYou,
    String becauseTitle,
    List<Item> because,
    bool hasTaste
  })? _recs;
  String _recStamp = '';
  bool _recRunning = false;
  final _precachedUrls = <String>{};
  String _lastRowTitle = ''; // restaura foco pela fileira, não pelo índice
  bool _showBackToTop = false;
  // sazonal/Top 10 memoizados: varrer a lista a cada build pesava
  String _seasonalKey = '';
  SeasonalRow? _seasonalCache;
  String _top10Key = '';
  List<Item> _top10MoviesCache = const [];
  List<Item> _top10SeriesCache = const [];
  DateTime _lastArrowAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _arrowRapid = false; // segurando a seta: sem fila de animação
  Timer? _metaRefreshTimer;
  // carrossel do destaque: gira devagar, pausa com vídeo/outra tela
  int _heroPage = 0;
  Timer? _heroTimer;
  // Card focado manda no Hero via notifier: trocar o foco redesenha
  // só o destaque, não a Home inteira com todas as fileiras/cards.
  final _focusedHeroItem = ValueNotifier<Item?>(null);
  bool _top10Refreshing = false;
  Timer? _focusDwellTimer;
  Timer? _delayedRefreshTimer;
  Timer? _delayedWorkTimer;
  Timer? _accountCheckTimer;
  final _heroPageNotifier = ValueNotifier<int>(0);

  /// Ao voltar de outra tela, o foco volta exatamente para onde estava
  /// (menu, destaque ou card lembrado) — nunca para um lugar aleatório.
  void _restoreFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Nunca roubar o foco de volta enquanto o player está no topo
      // ou outra rota está acima da Home.
      if (!mounted ||
          AppState.items.isEmpty ||
          topRouteIsPlayer.value ||
          !(ModalRoute.of(context)?.isCurrent ?? false)) {
        return;
      }
      if (_zone == 0) {
        _menuNodes[_menuIdx].requestFocus();
      } else if (_zone == 1) {
        _heroNodes[_heroIdx].requestFocus();
      } else if (_homeRows.isNotEmpty) {
        // fileiras dinâmicas podem mudar de índice: volta pelo título
        var idx = _homeRows.indexWhere((r) => r.$1 == _lastRowTitle);
        if (idx < 0) idx = (_zone - 2).clamp(0, _homeRows.length - 1);
        _focusRow(idx, _colIdx);
      } else {
        _focusMenu(_menuIdx);
      }
    });
  }

  FocusNode _cardNode(String title, int i) =>
      _cardNodes.putIfAbsent('$title#$i', FocusNode.new);
  GlobalKey _rowKey(String title) => _rowKeys.putIfAbsent(title, GlobalKey.new);
  ScrollController _rowScroll(String title) =>
      _rowScrolls.putIfAbsent(title, ScrollController.new);

  /// Rolagem até o topo de verdade (sem trava no meio): menu e
  /// destaque sempre com a Home no início, foco nunca atrás do
  /// cabeçalho fixo.
  void _scrollToTop({bool smooth = false}) {
    if (!_scroll.hasClients || _scroll.offset <= 0) return;
    if (smooth) {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic);
    } else {
      _scroll.jumpTo(0);
    }
  }

  void _focusMenu(int i) {
    TvNav.report(screen: 'home', zone: 'header', column: i);
    _zone = 0;
    _menuIdx = i.clamp(0, _menuNodes.length - 1);
    _menuNodes[_menuIdx].requestFocus();
  }

  /// Navegação determinística das setas na Home (corrige o bug do
  /// "Para cima" que não subia de fileira): zonas fixas barra superior ->
  /// destaque -> fileiras, linha a linha em qualquer coluna,
  /// preservando a coluna aproximada. Só a primeira fileira sobe
  /// p/ o destaque; primeira trilha sobe ao Hero e depois à barra superior. Elementos
  /// ocultos/setas laterais/botão flutuante são ExcludeFocus e
  /// nunca capturam. Retornar handled impede a travessia espacial
  /// do Flutter de andar junto (um toque = um passo).
  KeyEventResult _handleArrow(LogicalKeyboardKey k) {
    TvNav.report(screen: 'home', key: k);
    if (topRouteIsPlayer.value ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return KeyEventResult.handled;
    }
    final now = DateTime.now();
    _arrowRapid =
        now.difference(_lastArrowAt) < const Duration(milliseconds: 190);
    _lastArrowAt = now;
    final up = k == LogicalKeyboardKey.arrowUp;
    final down = k == LogicalKeyboardKey.arrowDown;
    final left = k == LogicalKeyboardKey.arrowLeft;
    final right = k == LogicalKeyboardKey.arrowRight;
    if (_zone == 0) {
      // barra superior: esquerda/direita anda; baixo volta ao Hero
      if (left) _focusMenu(_menuIdx - 1);
      if (right) _focusMenu(_menuIdx + 1);
      if (down) _focusHero(_heroIdx);
      return KeyEventResult.handled;
    }
    if (_zone == 1) {
      // Hero: cima barra superior; esquerda/direita botões;
      // baixo primeira trilha
      if (up) _focusMenu(_menuIdx);
      if (left) _focusHero(max(_heroIdx - 1, 0));
      if (right) _focusHero(min(_heroIdx + 1, _heroNodes.length - 1));
      if (down && _homeRows.isNotEmpty) {
        final idx = _homeRows.indexWhere((r) => r.$1 == _lastRowTitle);
        _focusRow(idx >= 0 ? idx : 0, idx >= 0 ? _colIdx : 0);
      }
      return KeyEventResult.handled;
    }
    final rowIdx = _zone - 2;
    if (rowIdx < 0 || rowIdx >= _homeRows.length) {
      return KeyEventResult.ignored;
    }
    final list = _homeRows[rowIdx].$2;
    final maxCol = min(list.length, 18) - 1;
    if (left) {
      if (_colIdx > 0) _focusRow(rowIdx, _colIdx - 1);
    } else if (right) {
      if (_colIdx < maxCol) _focusRow(rowIdx, _colIdx + 1);
    } else if (up) {
      // linha a linha, mesma coluna aproximada; primeira fileira
      // sobe p/ o destaque (topo real), nunca salto lateral
      if (rowIdx > 0) {
        // volta p/ última coluna usada naquela trilha (não a atual)
        _focusRow(
            rowIdx - 1, _rowRemembered[_homeRows[rowIdx - 1].$1] ?? _colIdx, -1);
      } else {
        _focusHero(_heroIdx);
      }
    } else if (down) {
      if (rowIdx < _homeRows.length - 1) {
        _focusRow(
            rowIdx + 1, _rowRemembered[_homeRows[rowIdx + 1].$1] ?? _colIdx);
      }
    }
    return KeyEventResult.handled;
  }

  void _focusHero([int? i]) {
    TvNav.report(screen: 'home', zone: 'hero', column: i ?? _heroIdx);
    _zone = 1;
    if (i != null) _heroIdx = i.clamp(0, _heroNodes.length - 1);
    _scrollToTop();
    _heroNodes[_heroIdx].requestFocus();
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
        (col ?? _rowRemembered[title] ?? 0).clamp(0, min(list.length, 18) - 1);
    _zone = 2 + r;
    _colIdx = c;
    _lastRowTitle = title;
    _rowRemembered[title] = c;
    TvNav.report(
        screen: 'home', zone: title, column: c, element: list[c].name);
    _ensureRowVisible(title);
    // card focado sempre dentro da tela na horizontal (desconta a
    // segurando a seta, pula sem animar p/ não
    // empilhar animações concorrentes atrás do foco
    final rc = _rowScroll(title);
    if (rc.hasClients) {
      final step = horizontal ? 244.0 : (isTop10Title(title) ? 214.0 : 144.0);
      final viewW = MediaQuery.of(context).size.width;
      var target = rc.offset;
      if (c * step < target + 26) target = c * step - 26;
      if (c * step + step > target + viewW - 26) {
        target = c * step + step - viewW + 26;
      }
      target = target.clamp(0, rc.position.maxScrollExtent);
      if ((target - rc.offset).abs() > 1) {
        if (_arrowRapid) {
          rc.jumpTo(target);
        } else {
          rc.animateTo(
            target,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
          );
        }
      }
    }
    _cardNode(title, c).requestFocus();
    // fileira virtualizada pode montar o card só no próximo frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !topRouteIsPlayer.value &&
          _zone == 2 + r &&
          _colIdx == c) {
        final node = _cardNode(title, c);
        if (!node.hasFocus) node.requestFocus();
      }
    });
    // sem pré-carga de fileira inteira no Lite
  }

  // Com muitas fileiras a Home é virtualizada: garante que a
  // fileira do foco esteja montada/visível, com compensação do
  // cabeçalho fixo (que fica fora da área rolável).
  void _ensureRowVisible(String title) {
    final ctx = _rowKey(title).currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx,
          alignment: 0.12,
          duration:
              _arrowRapid ? Duration.zero : const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic);
      return;
    }
    if (!_scroll.hasClients) return;
    final idx = _homeRows.indexWhere((r) => r.$1 == title);
    if (idx < 0) return;
    var offset = 0.0;
    for (var i = 0; i < idx; i++) {
      offset +=
          _homeRows[i].$3 ? 196 : (isTop10Title(_homeRows[i].$1) ? 286 : 260);
    }
    _scroll.jumpTo(
      (offset - 80).clamp(0.0, _scroll.position.maxScrollExtent),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c2 = _rowKey(title).currentContext;
      if (mounted && c2 != null) {
        Scrollable.ensureVisible(c2,
            alignment: 0.35,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic);
      }
    });
  }

  @override
  void dispose() {
    _exitHintTimer?.cancel();
    _metaRefreshTimer?.cancel();
    _heroTimer?.cancel();
    _focusDwellTimer?.cancel();
    _delayedRefreshTimer?.cancel();
    _delayedWorkTimer?.cancel();
    _accountCheckTimer?.cancel();
    _heroPageNotifier.dispose();
    _focusedHeroItem.dispose();
    metaVersion.removeListener(_onMetaVersion);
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
  DateTime? _exitArmedAt; // Voltar 2x na Home p/ sair do app
  Timer? _exitHintTimer;
  bool _showExitHint = false;
  bool hasSources = remoteAccountsEnabled || loadSources().isNotEmpty;
  String status = '';
  String loadStage = '';
  String loadError = '';

  Future<void> _addList([String? action]) async {
    // Modo remoto: lista não se cadastra na TV; abre Configurações
    // (conta/status/sincronizar), sem formulário de lista.
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            SettingsPage(initialAction: remoteAccountsEnabled ? null : action),
      ),
    );
    if (!mounted) return;
    setState(
        () => hasSources = remoteAccountsEnabled || loadSources().isNotEmpty);
    if (hasSources && AppState.items.isEmpty) _boot();
  }

  void _onMetaVersion() {
    // capas enriquecidas aparecem sozinhas, com respiro p/ não
    // redesenhar a Home a cada título do lote
    _metaRefreshTimer?.cancel();
    _metaRefreshTimer = Timer(const Duration(seconds: 4), () {
      if (mounted &&
          !playerPlaying.value &&
          !topRouteIsPlayer.value &&
          (ModalRoute.of(context)?.isCurrent ?? true)) {
        setState(() {});
      }
    });
  }

  @override
  void initState() {
    super.initState();
    // Sem tratador próprio de setas: só a travessia de foco do
    // Flutter, como nos primeiros APKs (um toque = um item).
    metaVersion.addListener(_onMetaVersion);
    _heroTimer = Timer.periodic(const Duration(seconds: 9), (_) {
      if (!mounted ||
          playerPlaying.value ||
          topRouteIsPlayer.value ||
          _focusedHeroItem.value != null) {
        return;
      }
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
      _heroPageNotifier.value++;
    });
    // atualização disponível: checa atrás, sem travar a abertura
    // Repositório privado: atualização dentro do app não baixa mais.
    // Nova versão entra por APK enviado do celular (guia do painel).
    if (remoteAccountsEnabled) {
      // Bloqueio/troca de lista no painel valem sem reiniciar o app:
      // confere status+hash a cada 5 min, fora do player.
      _accountCheckTimer =
          Timer.periodic(const Duration(minutes: 1), (_) async {
        if (!mounted) return;
        // expiração offline (expires_at salvo) vale mesmo no player
        if (RemoteAccount.expiredStatus || RemoteAccount.blockedStatus) {
          await RemoteAccount.clearCatalogForRevocation();
          RemoteAccount.enforceGate();
          return;
        }
        try {
          final st = await RemoteAccount.fetchStatus();
          if (!mounted) return;
          if (st != 'active' || RemoteAccount.planExpired) {
            await RemoteAccount.clearCatalogForRevocation();
            RemoteAccount.enforceGate();
            return;
          }
          if (playerPlaying.value || topRouteIsPlayer.value) return;
          final fresh = await RemoteAccount.fetchPlaylistSource();
          if (!mounted) return;
          if (fresh == null) {
            setState(() => hasSources = false);
          } else if (RemoteAccount.lastPlaylistChanged) {
            await loadSourceItems(fresh, force: true, refresh: true);
            if (mounted) setState(() {});
          }
        } on AccountHttpError catch (e) {
          // 401/403 revoga e limpa; 5xx/rede mantém o SWR intacto
          if (e.revoked) {
            await RemoteAccount.clearCatalogForRevocation();
            RemoteAccount.enforceGate();
          }
        } catch (_) {
          // offline/timeout: catálogo salvo continua
        }
      });
    }
    _scroll.addListener(() {
      final show = _scroll.hasClients && _scroll.offset > 700;
      if (show != _showBackToTop && mounted) {
        setState(() => _showBackToTop = show);
      }
    });
    _boot();
  }

  Future<void> _boot({bool force = false}) async {
    if (_booting) return;
    Source s;
    var remoteChanged = false;
    if (remoteAccountsEnabled) {
      // Lista vem do painel (conta ativa). Hash igual = não baixa a
      // lista de novo; erro/timeout = cache local (SWR) segura;
      // painel sem lista = aguardando, sem apagar dados da conta.
      Source? remote;
      try {
        remote = await RemoteAccount.fetchPlaylistSource();
        remoteChanged = RemoteAccount.lastPlaylistChanged;
      } catch (_) {
        remote = await RemoteAccount.cachedPlaylistSource();
      }
      if (!mounted) return;
      if (remote == null) {
        hasSources = false;
        setState(() {
          status = '';
          loadError = '';
          loadStage = '';
        });
        return;
      }
      hasSources = true;
      s = remote;
      force = force || remoteChanged;
    } else {
      final sources = loadSources();
      hasSources = sources.isNotEmpty;
      if (sources.isEmpty) {
        setState(() => status = '');
        return;
      }
      final lastId = prefs.getString('last_source');
      s = sources.firstWhere(
        (e) => e.id == lastId,
        orElse: () => sources.first,
      );
    }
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
        // Abre pelo cache; atualização completa só após 45 s de Home
        // estável (ou manual), sem disputar com a navegação inicial.
        refresh: force,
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
      if (!force && PlayerSettings.autoCatalog && !stabilitySafeMode) {
        _delayedRefreshTimer?.cancel();
        _delayedRefreshTimer = Timer(const Duration(seconds: 45), () {
          if (!mounted || playerPlaying.value || topRouteIsPlayer.value) {
            return;
          }
          unawaited(() async {
            var target = s;
            if (remoteAccountsEnabled) {
              // Só baixa a lista de novo se o hash do painel mudou;
              // erro de rede mantém o catálogo salvo (SWR).
              try {
                final fresh = await RemoteAccount.fetchPlaylistSource();
                if (fresh == null) {
                  if (mounted) setState(() => hasSources = false);
                  return;
                }
                // Mesmo com hash igual, completa o catálogo uma vez:
                // a abertura pode ter vindo do cache enxuto.
                target = fresh;
              } catch (_) {
                return;
              }
            }
            await loadSourceItems(target, refresh: true);
            if (mounted) setState(() {});
          }()
              .catchError((_) {}));
        });
        _delayedWorkTimer?.cancel();
        _delayedWorkTimer = Timer(const Duration(seconds: 20), () {
          if (!mounted || playerPlaying.value) return;
          unawaited(refreshEpg(s));
          final cat = AppState.catalog;
          if (cat != null) {
            EnrichmentQueue.enqueue([
              ...cat.trending.take(6),
              ...cat.recent.take(4),
              ...cat.movies.take(6),
              ...cat.series.take(6),
            ]);
          }
        });
      }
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

  void _tapRowItem(String title, List<Item> list, int i, {bool live = false}) {
    if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) return;
    // Continuar assistindo: retomada direta no ponto exato
    if (title == 'Continuar assistindo') {
      final it = list[i];
      final eps = it.kind == Kind.series
          ? (AppState.catalog?.episodesBySeries[
                  seriesKey(it.series.isNotEmpty ? it.series : it.name)] ??
              const <Item>[])
          : const <Item>[];
      pushPlayer(context, item: it, episodes: eps).then((_) {
        if (mounted) {
          setState(() {});
          _restoreFocus();
        }
      });
    } else if (live) {
      pushPlayer(context, item: list[i], liveList: list).then((_) {
        if (mounted) {
          setState(() {});
          _restoreFocus();
        }
      });
    } else {
      // OK abre detalhes com backdrop 16:9 limpo (Top 10, sazonal
      // e demais fileiras); episódio especial abre direto nele
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DetailPage(item: list[i]),
        ),
      ).then((_) {
        if (mounted) {
          setState(() {});
          _restoreFocus();
        }
      });
    }
  }

  void _cardFocused(String title, List<Item> list, int i, int rowIdx,
      {bool horizontal = false}) {
    if (topRouteIsPlayer.value) return;
    if (rowIdx >= 0) {
      _zone = 2 + rowIdx;
      _colIdx = i;
      _lastRowTitle = title;
      _rowRemembered[title] = i;
    }
    final item = list[i];
    // Segurar a seta: nenhum decode de Hero, rede ou precache por
    // passo. Só quando o foco para: Hero 180 ms, enriquecimento e
    // próxima capa 700 ms.
    _focusDwellTimer?.cancel();
    _focusDwellTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted || _lastRowTitle != title || _colIdx != i) return;
      if (_focusedHeroItem.value?.key != item.key) {
        _focusedHeroItem.value = item;
      }
      _focusDwellTimer = Timer(const Duration(milliseconds: 520), () {
        if (!mounted || _lastRowTitle != title || _colIdx != i) return;
        EnrichmentQueue.enqueue([item], priority: true);
        if (!stabilitySafeMode) {
          _precacheItems(list.skip(i + 1).take(1).toList(),
              horizontal: horizontal);
        }
      });
    });
  }

  /// Cartão do Top 10 (referência): numeral grande vazado encostado
  /// à esquerda, leve sobreposição na borda do cartaz vertical 2:3.
  /// Foco só no cartão (escala leve), sem borda azul global.
  Widget _top10Card(String title, List<Item> list, int i, int rowIdx) {
    final rank = i + 1;
    final twoDigits = rank >= 10;
    return SizedBox(
      width: 202,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: FocusBox(
          scaleOnFocus: true,
          focusNode: _cardNode(title, i),
          ensureVisibleOnFocus: false,
          onFocus: () => _cardFocused(title, list, i, rowIdx),
          onTap: () => _tapRowItem(title, list, i),
          child: SizedBox(
            height: 214,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: twoDigits ? -6 : 2,
                  bottom: -14,
                  child: IgnorePointer(
                    child: Stack(
                      children: [
                        // contorno nítido do numeral vazado
                        Text(
                          '$rank',
                          style: TextStyle(
                            fontSize: twoDigits ? 112 : 132,
                            height: 0.82,
                            fontWeight: FontWeight.w600,
                            letterSpacing: twoDigits ? -12 : 0,
                            foreground: Paint()
                              ..style = PaintingStyle.stroke
                              ..strokeWidth = 3.5
                              ..color = Colors.white.withValues(alpha: 0.92),
                          ),
                        ),
                        Text(
                          '$rank',
                          style: TextStyle(
                            fontSize: twoDigits ? 112 : 132,
                            height: 0.82,
                            fontWeight: FontWeight.w600,
                            letterSpacing: twoDigits ? -12 : 0,
                            color: Colors.black.withValues(alpha: 0.55),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: twoDigits ? 70 : 56,
                  top: 6,
                  width: 124,
                  child: IgnorePointer(
                    child: AspectRatio(
                      aspectRatio: 2 / 3,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF101826),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ArtworkImage(
                          key: ValueKey('$title-${list[i].key}'),
                          item: list[i],
                          candidates: AppState.posterCandidates(list[i]),
                          backdrop: false,
                          cacheWidth: 152,
                          cacheHeight: 228,
                          fallback: ColoredBox(
                            color: const Color(0xFF101826),
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  displayTitleOf(list[i]),
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w500,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget row(String title, List<Item> list,
      {bool live = false,
      bool horizontal = false,
      bool compactContinue = false,
      bool top10 = false,
      int rowIdx = -1}) {
    if (list.isEmpty) return const SizedBox.shrink();
    final content = Column(
      key: _rowKey(title),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(tvSafeX, 16, tvSafeX, 2),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.rowTitle(top10 ? Colors.white : fg),
                    ),
                    if (top10)
                      Text(
                        title == top10MoviesTitle
                            ? 'Filmes em alta no TMDB, da sua lista'
                            : 'Séries em alta no TMDB, da sua lista',
                        maxLines: 1,
                        style: const TextStyle(
                            fontSize: 11, color: Colors.white70),
                      ),
                  ],
                ),
              ),
              if (title == 'Continuar assistindo')
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Text(
                    'Segure OK p/ remover',
                    style: TextStyle(fontSize: 13, color: muted),
                  ),
                ),
              const SizedBox(width: 18),
              ExcludeFocus(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final dir in [-1, 1])
                      InkWell(
                        onTap: () {
                          final rc = _rowScroll(title);
                          if (!rc.hasClients) return;
                          final page = MediaQuery.of(context).size.width * 0.8;
                          rc.animateTo(
                            (rc.offset + dir * page)
                                .clamp(0.0, rc.position.maxScrollExtent),
                            duration: const Duration(milliseconds: 280),
                            curve: Curves.easeOutCubic,
                          );
                        },
                        splashColor: Colors.transparent,
                        highlightColor: Colors.transparent,
                        hoverColor: Colors.transparent,
                        focusColor: Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: top10 ? Colors.white24 : panel,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            dir < 0 ? Icons.chevron_left : Icons.chevron_right,
                            size: 20,
                            color: top10 ? Colors.white : fg,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          // altura com folga p/ o card maior e o foco não cortarem
          height: top10 ? 238 : (horizontal ? 158 : 222),
          child: ListView.builder(
            controller: _rowScroll(title),
            scrollDirection: Axis.horizontal,
            physics: const ClampingScrollPhysics(),
            cacheExtent: 72, // Lite: monta só o que está perto da tela
            padding: const EdgeInsets.symmetric(horizontal: tvSafeX - 6),
            itemCount: min(list.length, 18),
            itemBuilder: (_, i) => top10
                ? _top10Card(title, list, i, rowIdx)
                : Poster(
                    key: ValueKey('$title-${list[i].key}'),
                    item: list[i],
                    width: posterCardWidth,
                    horizontal: horizontal,
                    focusNode: _cardNode(title, i),
                    ensureVisibleOnFocus: false,
                    onLongPress: title == 'Continuar assistindo'
                        ? () => _removeContinueItem(list[i])
                        : null,
                    onFocus: () => _cardFocused(title, list, i, rowIdx,
                        horizontal: horizontal),
                    onTap: () => _tapRowItem(title, list, i, live: live),
                  ),
          ),
        ),
      ],
    );
    // Trilhas sempre opacas. Top 10 mantém gradiente opaco.
    return RepaintBoundary(
      child: Container(
        padding: EdgeInsets.only(top: top10 ? 10 : 0, bottom: top10 ? 10 : 0),
        decoration: top10
            ? const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Color(0xFF0A1E3C),
                    Color(0xFF05070D),
                    Color(0xFF2A0A12),
                  ],
                  stops: [0.0, 0.55, 1.0],
                ),
              )
            : BoxDecoration(color: opaqueBg),
        child: content,
      ),
    );
  }

  // Seção vazia (sem lista ou sem itens do tipo): o título continua
  // visível na Home, com o convite para adicionar a lista.
  Widget emptyRow(String title) {
    return ColoredBox(
      color: opaqueBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(tvSafeX, 20, tvSafeX, 2),
            child: Text(
              title,
              style: AppType.rowTitle(fg),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(tvSafeX, 4, tvSafeX, 8),
            child: Text(
              hasSources
                  ? 'Nada aqui ainda nesta lista.'
                  : 'Adicione uma lista para ver $title aqui.',
              style: TextStyle(color: muted, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }

  // Em alta: popularidade TMDB em cache na frente, catálogo completa.

  // Pré-carrega capas (poucas, pequenas, com cache) p/ rolagem suave
  // sem estourar a memória do Fire Stick 32 bits.
  void _precacheItems(List<Item> items, {bool horizontal = false}) {
    if (playerPlaying.value) return; // vídeo rodando: nada em segundo plano
    if (_precachedUrls.length > 128) _precachedUrls.clear();
    for (final it in items.take(1)) {
      final cover =
          horizontal ? AppState.heroCover(it) : AppState.preferredCover(it);
      if (cover.isEmpty || !_precachedUrls.add('$cover|$horizontal')) {
        continue;
      }
      precacheImage(
        ResizeImage(
          NetworkImage(cover),
          // mesmo tamanho de decode do card: pré-carga aproveitada
          width: horizontal ? 267 : 152,
          height: horizontal ? 150 : 228,
          policy: ResizeImagePolicy.fit,
        ),
        context,
      ).catchError((_) {});
    }
  }

  void _menuSelect(String id) {
    if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) return;
    switch (id) {
      case 'inicio':
        if (_scroll.hasClients) _scroll.jumpTo(0);
        _focusHero(0);
      case 'live':
        _go(const BrowsePage(title: 'Ao vivo', kind: Kind.live));
      case 'movie':
        _go(const BrowsePage(title: 'Filmes', kind: Kind.movie));
      case 'series':
        _go(const BrowsePage(title: 'Séries', kind: Kind.series));
      case 'novidades':
        _go(const BrowsePage(title: 'Novidades', kind: null, recentOnly: true));
      case 'favs':
        _go(const BrowsePage(title: 'Minha lista', kind: null, favOnly: true));
      case 'search':
        _go(const SearchPage());
      case 'add':
        _addList().then((_) {
          if (mounted) _restoreFocus();
        });
      case 'settings':
        _go(const SettingsPage());
      case 'profile':
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const ProfilesPage()),
        );
    }
  }

  void _afterReturn() {
    if (mounted) {
      setState(() {});
      _restoreFocus();
    }
  }

  void _playHero(Item it) {
    if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) return;
    if (it.kind == Kind.movie) {
      pushPlayer(context, item: it).then((_) => _afterReturn());
      return;
    }
    final key = seriesKey(it.series.isNotEmpty ? it.series : it.name);
    final episodes = AppState.catalog?.episodesBySeries[key] ?? const <Item>[];
    if (episodes.isEmpty) {
      // Série do Xtream: os episódios carregam na tela de detalhes.
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailPage(item: it)),
      ).then((_) => _afterReturn());
      return;
    }
    var idx = episodes.indexWhere((e) => AppState.progressOf(e) > 0);
    if (idx < 0) {
      var last = -1;
      for (var i = 0; i < episodes.length; i++) {
        if (AppState.durationMsOf(episodes[i]) > 0) last = i;
      }
      idx = (last + 1).clamp(0, episodes.length - 1);
    }
    pushPlayer(
      context,
      item: episodes[idx],
      queue: episodes.skip(idx + 1).toList(),
      episodes: episodes,
    ).then((_) => _afterReturn());
  }

  // Destaque grande em tela cheia (referência da tela inicial):
  // backdrop ocupando a largura toda, título à esquerda com selo,
  // sinopse curta, botão "Ir para a série/filme" + Assistir e
  // indicadores do carrossel embaixo. A fileira Destaques vem logo
  // abaixo; as outras fileiras seguem como estavam.
  Widget _hero(List<Item> pool, Set<String> recentKeys) {
    final size = MediaQuery.of(context).size;
    final heroH = (size.height * 0.56).clamp(380.0, 540.0);
    if (pool.isEmpty) {
      return Container(
        // sem mídia: bloco contido, sem espaço vazio no centro
        height: 212,
        margin: const EdgeInsets.fromLTRB(tvSafeX, 66, tvSafeX, 6),
        padding: const EdgeInsets.fromLTRB(34, 24, 34, 24),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Cinemax',
              maxLines: 1,
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              loadError.isNotEmpty
                  ? loadError
                  : loading
                      ? (loadStage.isNotEmpty
                          ? loadStage
                          : 'O conteúdo está sendo carregado pela primeira vez, demora mais um pouco…')
                      : hasSources
                          ? 'Nenhum filme ou série nesta lista ainda. Ao vivo, Filmes e Séries ficam na barra superior, separados por categoria.'
                          : remoteAccountsEnabled
                              ? 'Aguardando a lista do painel. Assim que o administrador salvar a lista, toque em Verificar lista.'
                              : 'Adicione uma lista para ver o destaque, as fileiras de filmes e séries e continuar de onde parou.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 17, color: muted),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              focusNode: _heroNodes[0],
              autofocus: true,
              onFocusChange: (v) {
                if (v) {
                  _zone = 1;
                  _heroIdx = 0;
                  _scrollToTop();
                }
              },
              onPressed: () => remoteAccountsEnabled
                  ? _boot(force: true)
                  : _addList().then((_) {
                      if (mounted) _restoreFocus();
                    }),
              icon: Icon(
                  remoteAccountsEnabled ? Icons.refresh : Icons.playlist_add),
              label: Text(remoteAccountsEnabled
                  ? 'Verificar lista'
                  : 'Adicionar lista'),
            ),
          ],
        ),
      );
    }
    final page = _heroPage % pool.length;
    final it = _focusedHeroItem.value ?? pool[page];
    final title = displayTitleOf(it);
    final covers = AppState.backdropCandidates(it);
    final cover = covers.firstOrNull ?? '';
    final meta = MetadataCache.forItem(it);
    final plot = (meta?.plot.isNotEmpty ?? false) ? meta!.plot : it.plot;
    final audio = audioLabelOf(it);
    final metaLine = [
      if (meta != null && meta.year.isNotEmpty) meta.year,
      if (meta != null && meta.tmdbRating.isNotEmpty)
        'TMDB ${meta.tmdbRating}'
      else if (it.rating.isNotEmpty && it.rating != '0')
        '★ ${it.rating}',
      if (meta != null && meta.genres.isNotEmpty)
        meta.genres.split('•').first.trim(),
      if (audio != 'Áudio não informado') audio,
    ].join('  •  ');
    // selo honesto: "Novo episódio"/"Novidade" só p/ item recente
    final badge = _focusedHeroItem.value != null
        ? (it.kind == Kind.series ? 'SÉRIE' : 'FILME')
        : recentKeys.contains(it.key)
            ? (it.kind == Kind.series ? 'NOVO EPISÓDIO' : 'NOVIDADE')
            : 'EM ALTA';
    return SizedBox(
      height: heroH,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: overlayScrim),
          // troca do carrossel com fade leve (Lite: uma imagem só);
          // só backdrop limpo 16:9, nunca pôster esticado
          // Sem AnimatedSwitcher: segurar a seta não empilha vários
          // backdrops grandes decodificando ao mesmo tempo no Lite.
          ArtworkImage(
            key: ValueKey('destaque-${it.key}-$cover'),
            item: it,
            candidates: covers,
            backdrop: true,
            fallback: const SizedBox.shrink(),
            cacheWidth: stabilitySafeMode ? 640 : 768,
            cacheHeight: stabilitySafeMode ? 360 : 432,
          ),
          // Arte full-bleed sob a barra superior. Scrim escuro forte à
          // esquerda/embaixo p/ título, sinopse e botões brancos
          // legíveis em cena clara ou escura; fecha no fundo opaco
          // das trilhas. Só gradiente/alpha, sem blur (Lite).
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  overlayScrim.withValues(alpha: 0.96),
                  overlayScrim.withValues(alpha: 0.72),
                      overlayScrim.withValues(alpha: 0.12),
                ],
                stops: const [0.0, 0.45, 1.0],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  overlayScrim.withValues(alpha: 0.24),
                  Colors.transparent,
                  opaqueBg,
                ],
                stops: const [0.0, 0.58, 1.0],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(tvSafeX + 4, 54, tvSafeX, 18),
            child: FractionallySizedBox(
              widthFactor: 0.58,
              alignment: Alignment.bottomLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.heroTitle(),
                  ),
                  if (metaLine.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      metaLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.overlayMetadata(),
                    ),
                  ],
                  if (plot.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      plot,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.overlaySynopsis(),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      FilledButton.icon(
                        focusNode: _heroNodes[0],
                        autofocus: true,
                        onFocusChange: (v) {
                          if (v) {
                            _zone = 1;
                            _heroIdx = 0;
                            _scrollToTop();
                          }
                        },
                        onPressed: () => _playHero(it),
                        icon: const Icon(Icons.play_arrow, size: 19),
                        label: const Text('Assistir'),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        focusNode: _heroNodes[1],
                        onFocusChange: (v) {
                          if (v) {
                            navClick();
                            _zone = 1;
                            _heroIdx = 1;
                            _scrollToTop();
                          }
                        },
                        style: ButtonStyle(
                          backgroundColor: WidgetStateProperty.resolveWith(
                            (states) => darkButton,
                          ),
                          foregroundColor: WidgetStateProperty.resolveWith(
                            (states) => Colors.white,
                          ),
                          side: WidgetStateProperty.resolveWith(
                            (states) => BorderSide(
                              color: states.contains(WidgetState.focused)
                                  ? accent
                                  : Colors.white70,
                              width:
                                  states.contains(WidgetState.focused) ? 3 : 1,
                            ),
                          ),
                        ),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DetailPage(item: it),
                          ),
                        ).then((_) => _afterReturn()),
                        icon: const Icon(Icons.info_outline, size: 18),
                        label: const Text('Detalhes'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          // indicadores do carrossel (só leitura, fora do foco)
          if (_focusedHeroItem.value == null && pool.length > 1)
            Positioned(
              right: tvSafeX + 6,
              bottom: 26,
              child: ExcludeFocus(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < pool.length; i++)
                      Container(
                        width: i == page ? 22 : 8,
                        height: 8,
                        margin: const EdgeInsets.only(left: 6),
                        decoration: BoxDecoration(
                          color: i == page
                              ? accent
                              : Colors.white.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Recalcula "Para você"/"Porque você assistiu" só quando perfil,
  /// catálogo ou sinais de gosto mudam; roda em isolate com pool
  /// limitado e nunca durante o vídeo (Lite, sem travar a navegação).
  void _maybeComputeRecs() {
    final cat = AppState.catalog;
    if (stabilitySafeMode ||
        cat == null ||
        _recRunning ||
        playerPlaying.value ||
        topRouteIsPlayer.value) return;
    final stamp = [
      AppState.pid,
      AppState.catalogVersion,
      metaVersion.value ~/ 100,
      AppState.history.length,
      AppState.history.isEmpty ? '' : AppState.history.first,
      AppState.favs.length,
      AppState.liked.length,
      AppState.disliked.length,
      AppState.watched.length,
    ].join('|');
    if (stamp == _recStamp) return;
    _recStamp = stamp;
    _recRunning = true;
    // pool limitado: tendências, recentes, fileiras e um recorte do
    // catálogo, mais as sementes do perfil (mesmo fora do recorte)
    final poolByKey = <String, Item>{};
    void addAll(Iterable<Item> list) {
      for (final i in list) {
        if (poolByKey.length >= 800) return;
        if (i.kind != Kind.live) poolByKey[i.key] = i;
      }
    }

    addAll(cat.trending);
    addAll(cat.recent);
    for (final r in cat.genreRows) {
      addAll(r.$2);
    }
    for (final r in cat.categoryRows) {
      addAll(r.$2);
    }
    addAll(cat.classics);
    addAll(cat.movies.take(250));
    addAll(cat.series.take(250));
    final seedKeys = <String>{
      ...AppState.favs,
      ...AppState.liked,
      ...AppState.disliked,
      ...AppState.history,
    };
    for (final k in seedKeys) {
      final it = AppState.byKey(k) ?? AppState.rememberedContinueItem(k);
      if (it != null && it.kind != Kind.live) poolByKey[it.key] = it;
    }
    final pool = poolByKey.values.toList();
    final progress = <String, double>{};
    for (final k in AppState.history) {
      final it = poolByKey[k] ?? AppState.byKey(k);
      if (it != null) progress[k] = AppState.progressFraction(it);
    }
    final features = <String, (String, int, String, double, double)>{};
    for (final i in pool) {
      final m = MetadataCache.forItem(i);
      if (m != null && m.found) {
        features[i.key] = (
          m.genres,
          int.tryParse(m.year) ?? 0,
          m.cast,
          m.popularity,
          m.score,
        );
      }
    }
    final trendRank = <String, int>{};
    var rank = 0;
    for (final i in [...cat.trending, ...cat.recent]) {
      trendRank.putIfAbsent(i.key, () => rank++);
    }
    final args = (
      pool: pool,
      favKeys: AppState.favs.toList(),
      likedKeys: AppState.liked.toList(),
      dislikedKeys: AppState.disliked.toList(),
      historyKeys: List<String>.of(AppState.history),
      watchedSeries: [
        for (final c in AppState.watched)
          if (c.startsWith('s|')) c.split('|')[1],
      ],
      progress: progress,
      features: features,
      trendRank: trendRank,
    );
    compute(buildRecommendations, args).then((recs) {
      _recRunning = false;
      if (!mounted) return;
      setState(() => _recs = recs);
    }).catchError((_) {
      _recRunning = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    _maybeComputeRecs();
    final continueSeen = <String>{};
    final continueItems = <Item>[];
    for (final k in AppState.history) {
      final it = AppState.byKey(k) ?? AppState.rememberedContinueItem(k);
      if (it == null || it.kind == Kind.live) continue;
      if (!continueSeen.add(it.contentId)) continue;
      if (AppState.isWatched(it)) continue;
      if (AppState.progressOf(it) > 0) {
        if (!topRouteIsPlayer.value &&
            AppState.backdropCandidates(it).isEmpty) {
          EnrichmentQueue.enqueue([it]);
        }
        continueItems.add(it);
      }
    }
    final catalog = AppState.catalog;
    final trending = catalog?.trending ?? const <Item>[];
    final movies = catalog?.movies.take(24).toList() ?? const <Item>[];
    final series = catalog?.series.take(24).toList() ?? const <Item>[];
    // Muitas fileiras dinâmicas, ordem estável: Continuar (por
    // perfil, horizontal), Em alta, recentes, Filmes/Séries,
    // gêneros e categorias da lista, Clássicos. Só entra fileira
    // com itens suficientes (pré-calculado no catálogo); título
    // repetido não entra duas vezes. Teto p/ o Lite.
    final seenTitles = <String>{};
    final rows = <(String, List<Item>, bool)>[];
    void addRow(String title, List<Item> list, [bool horizontal = false]) {
      if (list.isEmpty || rows.length >= (stabilitySafeMode ? 6 : 10)) return;
      if (!seenTitles.add(seriesKey(title))) return;
      rows.add((title, list, horizontal));
    }

    // faixa sazonal ativa logo no topo das fileiras (data de hoje;
    // oculta sozinha sem itens suficientes na lista)
    final seasonId = activeSeasonId(DateTime.now());
    final seasonalKey = '${AppState.catalogVersion}|$seasonId';
    if (seasonalKey != _seasonalKey) {
      _seasonalKey = seasonalKey;
      _seasonalCache = seasonalRow(catalog, DateTime.now());
    }
    if (_seasonalCache != null) {
      addRow(_seasonalCache!.title, _seasonalCache!.items);
    }
    // Destaques logo abaixo do hero (referência); depois Continuar
    // assistindo e as demais fileiras, na ordem de sempre
    addRow('Destaques', trending);
    // Continuar assistindo: horizontal 16:9 com progresso.
    addRow('Continuar assistindo', continueItems, true);
    // Top 10 separados: filmes e séries em fileiras próprias,
    // trending/popularidade TMDB por tipo cruzado com a lista.
    // Calculados uma vez por versão do catálogo (cache/índice);
    // foco/seta não dispara rede nem recálculo. Em modo seguro,
    // só o cache local entra e nenhum refresh de fundo é iniciado.
    final top10Key = '${AppState.catalogVersion}';
    if (top10Key != _top10Key) {
      _top10Key = top10Key;
      final cachedRows = top10Rows(catalog);
      _top10MoviesCache = cachedRows.movies;
      _top10SeriesCache = cachedRows.series;
      if (!stabilitySafeMode && catalog != null && !_top10Refreshing) {
        _top10Refreshing = true;
        unawaited(refreshTmdbTop10(catalog).then((rows) {
          _top10Refreshing = false;
          if (!mounted) return;
          if (rows.movies.length < 3 && rows.series.length < 3) return;
          setState(() {
            if (rows.movies.length >= 3) _top10MoviesCache = rows.movies;
            if (rows.series.length >= 3) _top10SeriesCache = rows.series;
          });
        }).catchError((_) {
          _top10Refreshing = false;
        }));
      }
    }
    // Teto de fileiras da Home continua o mesmo (10; seguro 6):
    // a segunda fileira desloca uma dinâmica, não monta mais UI.
    addRow(top10MoviesTitle, _top10MoviesCache);
    addRow(top10SeriesTitle, _top10SeriesCache);
    // Acesso preservado fora da barra superior de seis itens.
    addRow('Novidades', catalog?.recent ?? const []);
    final favItems = <Item>[];
    for (final k in AppState.favs) {
      final it = AppState.byKey(k);
      if (it != null && it.kind != Kind.live) favItems.add(it);
      if (favItems.length >= 24) break;
    }
    addRow('Minha lista', favItems);
    // IA local do perfil: só com gosto aprendido (perfil novo fica
    // com Destaques/tendências, sem fileira vazia ou repetida)
    final recs = _recs;
    if (recs != null && recs.hasTaste) {
      if (recs.forYou.length >= 6) addRow('Para você', recs.forYou);
      if (recs.becauseTitle.isNotEmpty && recs.because.length >= 6) {
        addRow('Porque você assistiu ${recs.becauseTitle}', recs.because);
      }
    }
    addRow('Filmes', movies);
    addRow('Séries', series);
    for (final r in catalog?.genreRows ?? const <(String, List<Item>)>[]) {
      addRow(r.$1, r.$2);
    }
    // gêneros vindos do enriquecimento já em cache (sem chamar rede),
    // recalculados só quando metadados/catálogo mudam
    final stamp = (metaVersion.value ~/ 100) * 100000 + AppState.catalogVersion;
    if (stamp != _metaGenreStamp) {
      _metaGenreStamp = stamp;
      final metaGenres = <String, List<Item>>{};
      for (final e in MetadataCache._map.values) {
        if (!e.meta.found || e.meta.genres.isEmpty) continue;
        final it = AppState.byKey(e.itemKey);
        if (it == null || it.kind == Kind.live) continue;
        for (final g in e.meta.genres.split('•')) {
          final title = g.trim();
          if (title.isEmpty) continue;
          final list = metaGenres[title] ??= [];
          if (list.length < 24 && !list.any((x) => x.key == it.key)) {
            list.add(it);
          }
        }
      }
      _metaGenreCache = metaGenres.entries
          .where((e) => e.value.length >= 6)
          .toList()
        ..sort((a, b) => b.value.length.compareTo(a.value.length));
    }
    final metaGenreRows = _metaGenreCache;
    for (final e in metaGenreRows.take(4)) {
      addRow(e.key, e.value);
    }
    for (final r in catalog?.categoryRows ?? const <(String, List<Item>)>[]) {
      addRow(r.$1, r.$2);
    }
    addRow('Clássicos', catalog?.classics ?? const []);
    _homeRows = rows;
    // carrossel do destaque: recentes primeiro (selo Novo episódio),
    // depois Em alta/Filmes/Séries, só com arte, sem repetir título
    final recent = catalog?.recent ?? const <Item>[];
    final recentKeys = {for (final it in recent) it.key};
    final heroPool = <Item>[];
    final heroSeen = <String>{};
    for (final it in [...recent, ...trending, ...movies, ...series]) {
      if (heroPool.length >= 5) break;
      if (it.kind == Kind.live) continue;
      if (!heroSeen.add(it.contentId)) continue;
      if (AppState.heroBackdrop(it).isEmpty) continue;
      heroPool.add(it);
    }
    if (heroPool.isEmpty) {
      // Sem backdrop TMDB/lista ainda: scrim e fila de resolução.
      for (final it in [...trending, ...movies, ...series]) {
        heroPool.add(it);
        EnrichmentQueue.enqueue([it]);
        break;
      }
    }
    // Etapa de carregamento fica contida no destaque (hero), nunca
    // como barra fantasma no topo. Aqui só aviso/erro já concluído.
    final statusText = loading
        ? ''
        : (AppState.loadWarning.isNotEmpty
            ? AppState.loadWarning
            : (loadError.isNotEmpty ? loadError : ''));
    return Focus(
      // Setas: navegação determinística linha a linha (_handleArrow).
      // Menu/Delete: remover o item focado do Continuar assistindo.
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        final k = event.logicalKey;
        if (k == LogicalKeyboardKey.arrowUp ||
            k == LogicalKeyboardKey.arrowDown ||
            k == LogicalKeyboardKey.arrowLeft ||
            k == LogicalKeyboardKey.arrowRight) {
          return _handleArrow(k);
        }
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (k != LogicalKeyboardKey.contextMenu &&
            k != LogicalKeyboardKey.delete) {
          return KeyEventResult.ignored;
        }
        if (_lastRowTitle != 'Continuar assistindo' || _homeRows.isEmpty) {
          return KeyEventResult.ignored;
        }
        final row =
            _homeRows.where((r) => r.$1 == 'Continuar assistindo').firstOrNull;
        if (row == null || _colIdx >= row.$2.length) {
          return KeyEventResult.ignored;
        }
        _removeContinueItem(row.$2[_colIdx]);
        return KeyEventResult.handled;
      },
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          // Voltar 2x p/ sair: só na Home (nunca sobre o player)
          final now = DateTime.now();
          if (_exitArmedAt != null &&
              now.difference(_exitArmedAt!) <= const Duration(seconds: 2)) {
            _exitHintTimer?.cancel();
            markCleanExit();
            SystemNavigator.pop();
            return;
          }
          _exitArmedAt = now;
          setState(() => _showExitHint = true);
          _exitHintTimer?.cancel();
          _exitHintTimer = Timer(const Duration(seconds: 2), () {
            _exitArmedAt = null;
            if (mounted) setState(() => _showExitHint = false);
          });
        },
        child: UnderPlayerIsolation(
          child: Scaffold(
            backgroundColor: opaqueBg,
            body: TopNavLayout(
              overlay: true,
              selected: 'inicio',
              focusNodes: _menuNodes,
              onFocusIndex: (i) {
                _zone = 0;
                _menuIdx = i;
              },
              onSelect: _menuSelect,
              child: ColoredBox(
                color: opaqueBg,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_showExitHint)
                      Padding(
                        padding:
                            const EdgeInsets.fromLTRB(tvSafeX, 62, tvSafeX, 2),
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: deep,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'Aperte Voltar novamente para sair',
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (statusText.isNotEmpty)
                      Padding(
                        padding:
                            const EdgeInsets.fromLTRB(tvSafeX, 60, tvSafeX, 2),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            statusText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, color: muted),
                          ),
                        ),
                      ),
                    ValueListenableBuilder<int>(
                      valueListenable: _heroPageNotifier,
                      builder: (_, page, __) {
                        _heroPage = page;
                        return ValueListenableBuilder<Item?>(
                          valueListenable: _focusedHeroItem,
                          builder: (_, __, ___) => _hero(heroPool, recentKeys),
                        );
                      },
                    ),
                    Expanded(
                      child: Stack(
                        children: [
                          ListView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.only(bottom: 48),
                            physics: const ClampingScrollPhysics(),
                            cacheExtent: 100,
                            itemCount: _homeRows.length +
                                (_homeRows.isEmpty && hasSources && !loading
                                    ? 1
                                    : 0),
                            itemBuilder: (_, i) {
                              if (i < _homeRows.length) {
                                final r = _homeRows[i];
                                return row(
                                  r.$1,
                                  r.$2,
                                  horizontal: r.$3,
                                  top10: isTop10Title(r.$1),
                                  rowIdx: i,
                                );
                              }
                              return emptyRow('Filmes e séries');
                            },
                          ),
                          if (_showBackToTop)
                            Positioned(
                              right: tvSafeX + 16,
                              bottom: 24,
                              child: ExcludeFocus(
                                child: FilledButton.icon(
                                  onPressed: () {
                                    _scrollToTop(smooth: true);
                                    _focusHero(0);
                                  },
                                  icon: const Icon(Icons.arrow_upward),
                                  label: const Text('Voltar ao topo'),
                                ),
                              ),
                            ),
                        ],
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

  Future<void> _removeContinueItem(Item it) async {
    final name =
        it.kind == Kind.series && it.series.isNotEmpty ? it.series : it.name;
    if (!await confirm(
      context,
      'Remover do Continuar assistindo',
      'Remover "$name" e apagar o progresso?',
    )) {
      _restoreFocus();
      return;
    }
    AppState.removeFromHistory(it);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Removido do Continuar assistindo')),
    );
    _restoreFocus();
  }

  Future<void> _go(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) {
      setState(() {});
      _restoreFocus();
    }
  }
}

// ---------------- atualização dentro do app ----------------
/// Verifica a release mais recente no GitHub, compara com a versão
/// instalada (versionCode = número da compilação) e, se houver nova,
/// baixa o APK arm e abre o instalador do Android. Assinatura fixa:
/// instala por cima, sem perder lista/perfis/progresso. Offline ou
/// erro de rede nunca trava a abertura (silencioso na checagem
/// automática; aviso só na manual, em Configurações).
class UpdateChecker {
  static const _channel = MethodChannel('fsociedade/update');
  static bool _checking = false;

  static Future<int> installedVersion() async {
    try {
      return await _channel.invokeMethod<int>('versionCode') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> check(BuildContext context, {bool manual = false}) async {
    if (_checking) return;
    if (!manual && (playerPlaying.value || stabilitySafeMode)) return;
    if (!manual) {
      final last = prefs.getInt('last_update_check') ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - last <
          const Duration(hours: 24).inMilliseconds) {
        return;
      }
    }
    // Sem trava de horas: verifica a cada abertura da Home (atrás,
    // sem travar). Era a trava de 6h que fazia a versão nova não
    // avisar quando o app abria minutos depois dela sair.
    _checking = true;
    try {
      final installed = await installedVersion();
      if (installed <= 0) return;
      final res = await http.get(
        Uri.parse(
            'https://api.github.com/repos/iamfabiogaldino-oss/Cinema-/releases/latest'),
        headers: const {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        if (manual && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Não consegui verificar agora. Tente de novo.')),
          );
        }
        return;
      }
      prefs.setInt('last_update_check', DateTime.now().millisecondsSinceEpoch);
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final tag = '${j['tag_name'] ?? ''}';
      final latest = int.tryParse(tag.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      String apkUrl = '';
      for (final a in (j['assets'] as List? ?? const [])) {
        if (a is Map && a['name'] == 'fsociedade-firestick-arm.apk') {
          apkUrl = '${a['browser_download_url'] ?? ''}';
        }
      }
      if (!context.mounted) return;
      if (latest <= installed || apkUrl.isEmpty) {
        if (manual) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content:
                    Text('Você já está na versão mais recente (v$installed).')),
          );
        }
        return;
      }
      final go = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: panel,
          title: const Text('Atualização disponível'),
          content: Text(
            'A versão v$latest do Cinemax já saiu '
            '(você está na v$installed).\n\n'
            'Atualizar pelo próprio app mantém sua lista, perfis e '
            'Continuar assistindo.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Depois'),
            ),
            FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Atualizar agora'),
            ),
          ],
        ),
      );
      if (go == true && context.mounted) {
        await _downloadAndInstall(context, apkUrl, latest);
      }
    } catch (_) {
      if (manual && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Sem conexão para verificar. Confira a internet e tente de novo.'),
          ),
        );
      }
    } finally {
      _checking = false;
    }
  }

  static Future<void> _downloadAndInstall(
      BuildContext context, String url, int version) async {
    var progress = 0.0;
    var status = 'Baixando a versão v$version…';
    void Function(void Function())? setDialog;
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (_, setState) {
          setDialog = setState;
          return AlertDialog(
            backgroundColor: panel,
            title: const Text('Atualizando o Cinemax'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(status),
                const SizedBox(height: 14),
                LinearProgressIndicator(
                  value: progress > 0 ? progress : null,
                  minHeight: 8,
                  backgroundColor: const Color(0x3310233B),
                  valueColor: const AlwaysStoppedAnimation(accent),
                ),
                const SizedBox(height: 8),
                Text('${(progress * 100).round()}%',
                    style: TextStyle(color: muted)),
              ],
            ),
          );
        },
      ),
    );
    try {
      final file =
          File('${Directory.systemTemp.path}/fsociedade-v$version.apk');
      final client = http.Client();
      final req = http.Request('GET', Uri.parse(url));
      final res = await client.send(req).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
      final total = res.contentLength ?? 0;
      var received = 0;
      final sink = file.openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          final p = received / total;
          if ((p - progress).abs() > 0.02 || p >= 1) {
            progress = p;
            setDialog?.call(() {});
          }
        }
      }
      await sink.close();
      client.close();
      status = 'Download concluído. Abrindo o instalador…';
      progress = 1;
      setDialog?.call(() {});
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (context.mounted) Navigator.of(context).pop(); // fecha o diálogo
      await dialog;
      final result = await _channel
          .invokeMethod<String>('installApk', {'path': file.path});
      if (result == 'permission' && context.mounted) {
        final open = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            backgroundColor: panel,
            title: const Text('Permitir instalação'),
            content: const Text(
              'O Fire TV precisa da sua permissão para o Cinemax '
              'instalar a atualização. Ative "Permitir desta fonte" e '
              'volte: toque de novo em Verificar atualização.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Depois'),
              ),
              FilledButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Abrir permissão'),
              ),
            ],
          ),
        );
        if (open == true) {
          await _channel.invokeMethod('openInstallSettings');
        }
      }
    } catch (_) {
      if (context.mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Não consegui baixar a atualização. Confira a internet e tente de novo.'),
          ),
        );
      }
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
  String tmdbKeyStatus = '';
  // rascunho de Player e fluxo: só grava em "Salvar alterações"
  late String _draftFormat = PlayerSettings.streamFormat;
  late bool _draftAutoCatalog = PlayerSettings.autoCatalog;
  late int _draftEpgDays = PlayerSettings.epgDays;
  late String _draftDecoder = PlayerSettings.decoder;
  late int _draftBufferMb = PlayerSettings.bufferLimitMb;
  late bool _draftAudioHw = PlayerSettings.audioHardware;
  late bool _draftPixelGl = PlayerSettings.pixelOpenGl;

  void _savePlayerSettings() {
    prefs.setString('stream_format', _draftFormat);
    prefs.setBool('auto_catalog', _draftAutoCatalog);
    prefs.setInt('epg_days', _draftEpgDays);
    prefs.setString('decoder', _draftDecoder);
    prefs.setInt('buffer_limit_mb', _draftBufferMb);
    prefs.setBool('audio_hardware', _draftAudioHw);
    prefs.setBool('pixel_opengl', _draftPixelGl);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
            'Alterações salvas. Valem para os próximos vídeos e aberturas.'),
      ),
    );
    final src = AppState.source;
    if (_draftAutoCatalog && src != null) unawaited(refreshEpg(src));
  }

  Widget _choiceRow(
      String title,
      String subtitle,
      List<(String, String)> options,
      String value,
      ValueChanged<String> onPick) {
    return ListTile(
      title: Text(title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitle, style: TextStyle(color: muted)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final o in options)
                ChoiceChip(
                  label: Text(o.$2),
                  selected: value == o.$1,
                  onSelected: (_) => setState(() => onPick(o.$1)),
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
    unawaited(_loadKeyStatus());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || remoteAccountsEnabled) return;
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
    final value = r.first.trim();
    if (storageKey == 'tmdb_api_key' && value.isNotEmpty) {
      if (mounted) setState(() => tmdbKeyStatus = 'Validando a chave TMDB…');
      final status = await validateTmdbCredential(value);
      if (status == TmdbKeyStatus.invalid) {
        if (mounted) {
          setState(() => tmdbKeyStatus =
              'Chave TMDB inválida. A chave anterior foi mantida.');
        }
        return;
      }
      await setApiKey(storageKey, value);
      MetadataCache.invalidateTmdbAttempts();
      if (mounted) {
        setState(() => tmdbKeyStatus = status == TmdbKeyStatus.valid
            ? 'Chave TMDB válida e salva. Capas e Top 10 serão atualizados.'
            : 'Chave TMDB salva. Não consegui validar agora; ela será testada ao buscar capas.');
      }
    } else {
      await setApiKey(storageKey, value);
      if (storageKey == 'tmdb_api_key') {
        MetadataCache.invalidateTmdbAttempts();
        if (mounted) setState(() => tmdbKeyStatus = 'Chave TMDB apagada.');
      }
    }
    await _loadKeyStatus();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            value.isEmpty
                ? 'Chave apagada'
                : 'Chave salva com segurança neste aparelho',
          ),
        ),
      );
    }
  }

  Future<void> _addM3u([Source? s]) async {
    // O link nunca aparece na tela (ele carrega usuário/senha):
    // campo oculto e, ao editar, vazio mantém o link atual.
    final r = await ask(
      context,
      s == null ? 'Adicionar lista M3U' : 'Editar lista',
      [
        'Nome',
        s == null
            ? 'Link da lista (M3U)'
            : 'Novo link da lista (vazio mantém o atual)',
      ],
      initial: [s?.name ?? '', ''],
      obscure: const [false, true],
    );
    if (r == null || (r[1].isEmpty && s == null)) return;
    final src = Source(
      id: s?.id ?? newId(),
      name: r[0].isEmpty ? 'Minha lista' : r[0],
      type: 'm3u',
      url: r[1].isEmpty ? s!.url : r[1],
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
    // Servidor/usuário/senha nunca aparecem na tela: campos ocultos
    // e, ao editar, vazio mantém o cadastro atual.
    final r = await ask(
      context,
      s == null ? 'Adicionar Xtream Codes' : 'Editar Xtream Codes',
      [
        'Nome',
        s == null
            ? 'Servidor (ex.: http://servidor.com:8080)'
            : 'Novo servidor (vazio mantém o atual)',
        s == null ? 'Usuário' : 'Novo usuário (vazio mantém o atual)',
        s == null ? 'Senha' : 'Nova senha (vazio mantém a atual)',
      ],
      initial: [s?.name ?? '', '', '', ''],
      obscure: const [false, true, true, true],
    );
    if (r == null || (s == null && (r[1].isEmpty || r[2].isEmpty))) return;
    final src = Source(
      id: s?.id ?? newId(),
      name: r[0].isEmpty ? 'Xtream' : r[0],
      type: 'xtream',
      server: r[1].isEmpty ? s!.server : r[1],
      user: r[2].isEmpty ? s!.user : r[2],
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${s.name} carregada')));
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
          name: (form['name'] ?? '').isEmpty
              ? 'Lista do celular'
              : form['name']!,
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
<title>Cinemax — adicionar lista</title>
<body style="font-family:sans-serif;background:#D9E4EA;color:#10233B;padding:20px">
<h2>Adicionar lista ao Cinemax</h2>
<form method="POST">
<p>Nome<br><input name="name" style="width:100%;padding:10px"></p>
<p>Tipo<br><select name="type" style="width:100%;padding:10px">
<option value="m3u">Link M3U</option><option value="xtream">Xtream Codes</option></select></p>
<p>Link M3U<br><input name="url" style="width:100%;padding:10px"></p>
<p>Servidor Xtream<br><input name="server" style="width:100%;padding:10px"></p>
<p>Usuário<br><input name="user" style="width:100%;padding:10px"></p>
<p>Senha<br><input name="pass" type="password" style="width:100%;padding:10px"></p>
<button style="width:100%;padding:14px;background:#16324F;color:#fff;border:0;font-size:18px">Salvar no Cinemax</button>
</form></body>''');
        await req.response.close();
      }
    });
  }


  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    return Scaffold(
      backgroundColor: opaqueBg,
      appBar:
          AppBar(backgroundColor: opaqueBg, title: const Text('Configurações')),
      bottomNavigationBar: ColoredBox(
        color: opaqueBg,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 14),
            child: Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () => Navigator.maybePop(context),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Voltar'),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _savePlayerSettings,
                  icon: const Icon(Icons.save),
                  label: const Text('Salvar alterações'),
                ),
              ],
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Controle',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            secondary: const Icon(Icons.bug_report_outlined),
            title: const Text('Diagnóstico do controle'),
            subtitle: Text(
              'Mostra tela, zona, coluna, última tecla e item focado '
              'para validar o D-pad no Fire Stick.',
              style: TextStyle(color: muted),
            ),
            value: prefs.getBool('tv_nav_debug') ?? false,
            onChanged: (v) => setState(() {
              prefs.setBool('tv_nav_debug', v);
              TvNav.refreshDebug();
            }),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.volume_up),
            title: const Text('Som ao navegar'),
            subtitle: Text(
              'Clique discreto ao mover o foco com o controle.',
              style: TextStyle(color: muted),
            ),
            value: prefs.getBool('nav_sound') ?? true,
            onChanged: (v) => setState(() {
              prefs.setBool('nav_sound', v);
              if (v) navClick();
            }),
          ),
          const ListTile(
            leading: Icon(Icons.system_update),
            title: Text('Atualização do aplicativo'),
            subtitle: Text(
              'O repositório é privado: nova versão entra pelo APK '
              'baixado no celular e enviado ao Fire Stick, instalando '
              'por cima sem perder conta, lista nem progresso.',
            ),
          ),
          const Divider(height: 48),
          const Text(
            'Player e fluxo',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            'Ajuste com o controle e toque em "Salvar alterações" '
            'embaixo. Se algo não funcionar no seu aparelho, volte '
            'para Padrão/Hardware: o app tem fallback seguro.',
            style: TextStyle(color: muted, height: 1.4),
          ),
          _choiceRow(
            'Formato de fluxo (ao vivo)',
            'Padrão usa o link da lista. MPEGTS/HLS troca o formato '
                'e, se falhar, tenta o outro sozinho.',
            const [
              ('padrao', 'Padrão'),
              ('ts', 'MPEGTS (.ts)'),
              ('hls', 'HLS (.m3u8)'),
            ],
            _draftFormat,
            (v) => _draftFormat = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.sync),
            title: const Text('Atualização automática do catálogo e EPG'),
            subtitle: Text(
              'Ao vivo, filmes e séries atualizam atrás, sem zerar a '
              'tela (cache salvo abre na hora). Desligado: abre só o '
              'catálogo salvo.',
              style: TextStyle(color: muted),
            ),
            value: _draftAutoCatalog,
            onChanged: (v) => setState(() => _draftAutoCatalog = v),
          ),
          _choiceRow(
            'Grade de TV (EPG)',
            'Quantos dias de programação guardar.',
            const [
              ('1', '1 dia'),
              ('3', '3 dias'),
              ('7', '7 dias'),
              ('14', '14 dias')
            ],
            '$_draftEpgDays',
            (v) => _draftEpgDays = int.parse(v),
          ),
          _choiceRow(
            'Decoder do player interno',
            'Hardware é o recomendado no Fire TV. Software só se '
                'algum canal travar a imagem.',
            const [
              ('hardware', 'Hardware Decoder'),
              ('software', 'Software Decoder'),
            ],
            _draftDecoder,
            (v) => _draftDecoder = v,
          ),
          _choiceRow(
            'Limite de buffer',
            'Teto de memória do buffer. 20 é o equilíbrio do Lite.',
            const [
              ('8', '8 MB'),
              ('12', '12 MB'),
              ('20', '20 MB'),
              ('32', '32 MB')
            ],
            '$_draftBufferMb',
            (v) => _draftBufferMb = int.parse(v),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.speaker),
            title: const Text('Áudio acelerado por hardware (OpenSL ES)'),
            subtitle: Text(
              'Desligado usa a saída de áudio padrão do Android.',
              style: TextStyle(color: muted),
            ),
            value: _draftAudioHw,
            onChanged: (v) => setState(() => _draftAudioHw = v),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.brightness_6),
            title: const Text('Formato de pixel OpenGL'),
            subtitle: Text(
              'Só ligue se a imagem sair com cores erradas. '
              'Desligado é o padrão seguro.',
              style: TextStyle(color: muted),
            ),
            value: _draftPixelGl,
            onChanged: (v) => setState(() => _draftPixelGl = v),
          ),
          if (remoteAccountsEnabled) ...[
            const Divider(height: 48),
            const Text(
              'Conta',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.account_circle_outlined),
              title: Text(RemoteAccount.email.isEmpty
                  ? 'Conta conectada'
                  : RemoteAccount.email),
              subtitle: Text(
                'Status: ${RemoteAccount.planExpired ? 'plano vencido' : RemoteAccount.status == 'active' ? 'ativa' : RemoteAccount.status}\n${RemoteAccount.planLabel}'
                ' • ID ${RemoteAccount.userId}\n'
                'Lista gerenciada remotamente pelo painel'
                '${RemoteAccount.playlistVersion > 0 ? ' • versão ${RemoteAccount.playlistVersion}' : ''}. '
                'Ela não aparece nem é editada nesta TV.',
                style: TextStyle(color: muted),
              ),
            ),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton.icon(
                  onPressed: () async {
                    try {
                      await RemoteAccount.pullAndMerge();
                      await RemoteAccount.fetchPlaylistSource();
                      if (mounted) {
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Conta sincronizada')),
                        );
                      }
                    } catch (_) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Sem conexão agora. Seus dados locais foram mantidos.'),
                          ),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.sync),
                  label: const Text('Sincronizar agora'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    if (!await confirm(context, 'Sair da conta',
                        'Sair desta conta neste aparelho? Seus dados ficam salvos na conta.')) {
                      return;
                    }
                    try {
                      await RemoteAccount.signOut();
                    } catch (_) {
                      if (!mounted) return;
                      if (!await confirm(context, 'Sem conexão',
                          'Não consegui salvar os dados na conta agora. Sair mesmo assim? Alterações recentes podem não sincronizar.')) {
                        return;
                      }
                      await RemoteAccount.signOut(pushFirst: false);
                    }
                    if (!mounted) return;
                    Navigator.pushAndRemoveUntil(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AccountGatePage()),
                      (r) => false,
                    );
                  },
                  icon: const Icon(Icons.logout),
                  label: const Text('Sair da conta'),
                ),
              ],
            ),
          ],
          if (!remoteAccountsEnabled) ...[
            const Divider(height: 48),
            const Text(
              'Minhas listas',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton.icon(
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
                // Nunca mostrar servidor, usuário ou link na tela:
                // o link da lista carrega as credenciais.
                subtitle: Text(
                  s.type == 'xtream'
                      ? 'Xtream Codes • credenciais ocultas'
                      : 'Lista M3U • link oculto',
                  style: TextStyle(color: muted),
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
          ],
          const Divider(height: 48),
          const Text(
            'Imagens pelo TMDB',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            'Pôsteres de filmes e séries dependem da lista e do TMDB: a capa válida da lista aparece na hora e, quando o TMDB encontra o título com confiança, a imagem dele substitui/melhorar. Sem chave, sem correspondência ou se o TMDB falhar, fica a capa da lista. Backdrop 16:9 segue a mesma ideia quando a lista traz arte larga.\n\n'
            'Cole aqui a chave curta do TMDB ou o token longo de leitura. Ela fica salva só neste aparelho, em armazenamento seguro, sem proxy e sem entrar no código. Ao salvar, o app valida a chave e força a atualização de capas/detalhes. OMDb continua opcional para prêmios/Oscar, Rotten Tomatoes, IMDb e Metacritic.',
            style: TextStyle(color: muted, height: 1.4),
          ),
          if (tmdbKeyStatus.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              tmdbKeyStatus,
              style: TextStyle(color: fg, fontWeight: FontWeight.w500),
            ),
          ],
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
                      content: Text('Cache TMDB/avaliações limpo'),
                    ),
                  );
                },
                icon: const Icon(Icons.cleaning_services),
                label: const Text('Limpar cache TMDB/avaliações'),
              ),
            ],
          ),
          const Divider(height: 48),
          const Text(
            'Perfis',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          ListTile(
            leading: const Icon(Icons.switch_account),
            title: const Text('Trocar perfil / gerenciar perfis'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ProfilesPage()),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.login),
            title: const Text('Entrar direto no último perfil'),
            subtitle: Text(
              'Ligado: abre já no último perfil (a troca continua no '
              'Configurações > Trocar perfil). Desligado: pergunta '
              '"Quem está assistindo?" ao abrir.',
              style: TextStyle(color: muted),
            ),
            value: AppState.rememberLastProfile,
            onChanged: (v) => setState(() {
              AppState.rememberLastProfile = v;
            }),
          ),
          ListTile(
            leading: const Icon(Icons.history),
            title: const Text('Apagar histórico do Continuar assistindo'),
            subtitle: Text(
              'Remove todos os itens e o progresso deste perfil. '
              'Um item só: segure OK sobre ele na Home.',
              style: TextStyle(color: muted),
            ),
            onTap: () async {
              if (await confirm(
                context,
                'Apagar histórico',
                'Apagar todo o Continuar assistindo deste perfil?',
              )) {
                AppState.clearHistory();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content:
                          Text('Histórico do Continuar assistindo apagado'),
                    ),
                  );
                }
              }
            },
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
                AppState.clearHistory(); // memória + disco (antes só o disco)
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

// ---------------- contas + lista remota (Supabase) ----------------
// Ativa só quando supabaseUrl/supabaseAnonKey (topo do arquivo) estão
// preenchidos. Vazio = app exatamente como a v75 (lista local).
// Conta nova nasce pendente no painel e não lê a lista; só conta
// ativa recebe a lista remota. A lista nunca aparece na UI da TV:
// fica em armazenamento seguro e só o nome/versão são exibidos.
// Dados da conta (perfis/histórico/progresso/favoritos/avaliações/
// preferências) sincronizam em JSON sem URL de stream: favoritos e
// avaliações usam a identidade estável do conteúdo, nunca o link.
class AccountHttpError implements Exception {
  const AccountHttpError(this.statusCode);
  final int statusCode;
  bool get revoked => statusCode == 401 || statusCode == 403;
  bool get serverError => statusCode >= 500;
  @override
  String toString() => 'o servidor respondeu erro $statusCode';
}

class RemoteAccount {
  static String userId = '';
  static String email = '';
  static String status = ''; // pending | active | blocked
  static DateTime? planExpiresAt;
  static String playlistHash = '';
  static int playlistVersion = 0;
  static bool lastPlaylistChanged = false;
  static Timer? _syncTimer;
  static bool _pushing = false;

  static bool get signedIn => userId.isNotEmpty;
  static bool get planExpired =>
      planExpiresAt != null && !planExpiresAt!.isAfter(DateTime.now());
  static bool get blockedStatus => status == 'blocked' || status == 'revoked';
  static bool get expiredStatus => status == 'expired' || planExpired;

  /// Limpeza por expiração/revogação (NUNCA por erro de rede/5xx):
  /// catálogo, listas/streams remotos e caches EPG saem do aparelho;
  /// perfis/progresso da conta ficam p/ quando renovar.
  static Future<void> clearCatalogForRevocation() async {
    playlistHash = '';
    playlistVersion = 0;
    prefs.remove('remote_playlist_hash');
    prefs.remove('remote_playlist_version');
    for (final k in prefs.getKeys().toList()) {
      if (k.startsWith('cache2_remote_') ||
          k.startsWith('cache_remote_') ||
          k.startsWith('last_fetch_remote_') ||
          k.startsWith('epg_cache_remote_') ||
          k.startsWith('epg_stamp_remote_')) {
        prefs.remove(k);
      }
    }
    try {
      await secure.delete(key: 'remote_source');
    } catch (_) {}
    AppState.items = [];
    AppState.catalog = null;
    AppState.catalogVersion++;
    AppState.loadedSourceId = '';
    AppState.source = null;
  }

  /// Encerra player/telas e volta à porta da conta (tela expirado/
  /// bloqueada). Usado quando vence/revoga com o app aberto.
  static void enforceGate() {
    final nav = appNavigatorKey.currentState;
    if (nav == null) return;
    PlayerRouteGuard.markTransition();
    nav.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const AccountGatePage()),
      (r) => false,
    );
  }
  static bool get active => status == 'active' && !planExpired;
  static String get planLabel {
    if (planExpiresAt == null) return 'Plano sem validade';
    final d = planExpiresAt!;
    final date = '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/${d.year}';
    if (planExpired) return 'Seu plano expirou em $date';
    final days = d.difference(DateTime.now()).inDays + 1;
    return 'Você tem $days dia(s) de uso • vence em $date';
  }

  static Map<String, String> _headers([String? token]) => {
        'apikey': supabaseAnonKey,
        'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  static Future<Map<String, dynamic>?> _session() async {
    try {
      final raw = await secure.read(key: 'account_session');
      if (raw == null || raw.isEmpty) return null;
      final j = jsonDecode(raw);
      return j is Map ? j.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _saveSession(Map<String, dynamic> data) async {
    final user = (data['user'] as Map?)?.cast<String, dynamic>() ?? {};
    userId = '${user['id'] ?? ''}';
    email = '${user['email'] ?? ''}';
    final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 3600;
    await secure.write(
      key: 'account_session',
      value: jsonEncode({
        'access_token': data['access_token'],
        'refresh_token': data['refresh_token'],
        'user_id': userId,
        'email': email,
        'expires_at': DateTime.now().millisecondsSinceEpoch + expiresIn * 1000,
      }),
    );
    prefs.setString('account_email_cache', email);
  }

  /// Sessão salva válida (renova o token se estiver vencendo).
  /// Offline com sessão salva: mantém a identidade p/ o fallback.
  static Future<bool> restoreSession() async {
    final s = await _session();
    if (s == null) return false;
    userId = '${s['user_id'] ?? ''}';
    email = '${s['email'] ?? ''}';
    status = prefs.getString('account_status_cache') ?? '';
    planExpiresAt =
        DateTime.tryParse(prefs.getString('account_expires_at_cache') ?? '')
            ?.toLocal();
    playlistHash = prefs.getString('remote_playlist_hash') ?? '';
    playlistVersion = prefs.getInt('remote_playlist_version') ?? 0;
    final expiresAt = (s['expires_at'] as num?)?.toInt() ?? 0;
    if (DateTime.now().millisecondsSinceEpoch > expiresAt - 60000) {
      try {
        await _refresh('${s['refresh_token'] ?? ''}');
      } catch (_) {
        // sem rede: segue com a identidade salva; as chamadas que
        // precisam de token falham e o cache local segura a tela
      }
    }
    return signedIn;
  }

  static Future<void> _refresh(String refreshToken) async {
    final res = await http
        .post(
          Uri.parse('$supabaseUrl/auth/v1/token?grant_type=refresh_token'),
          headers: _headers(),
          body: jsonEncode({'refresh_token': refreshToken}),
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) throw AccountHttpError(res.statusCode);
    await _saveSession((jsonDecode(res.body) as Map).cast<String, dynamic>());
  }

  static Future<String> _accessToken() async {
    final s = await _session();
    if (s == null) throw 'sem sessão';
    final expiresAt = (s['expires_at'] as num?)?.toInt() ?? 0;
    if (DateTime.now().millisecondsSinceEpoch > expiresAt - 60000) {
      await _refresh('${s['refresh_token'] ?? ''}');
      final s2 = await _session();
      return '${s2?['access_token'] ?? ''}';
    }
    return '${s['access_token'] ?? ''}';
  }

  static Future<dynamic> _request(
    String method,
    String path, {
    Object? body,
    Map<String, String>? extraHeaders,
  }) async {
    final token = await _accessToken();
    final uri = Uri.parse('$supabaseUrl$path');
    final headers = {..._headers(token), ...?extraHeaders};
    final encoded = body == null ? null : jsonEncode(body);
    final res = await switch (method) {
      'POST' => http.post(uri, headers: headers, body: encoded),
      'PATCH' => http.patch(uri, headers: headers, body: encoded),
      'DELETE' => http.delete(uri, headers: headers),
      _ => http.get(uri, headers: headers),
    }
        .timeout(const Duration(seconds: 25));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      // nunca ecoar corpo/URL: pode carregar dado sensível
      throw AccountHttpError(res.statusCode);
    }
    if (res.body.trim().isEmpty) return null;
    return jsonDecode(res.body);
  }

  static String _authError(http.Response res) {
    try {
      final j = jsonDecode(res.body);
      final msg = '${j['msg'] ?? j['message'] ?? j['error_description'] ?? ''}'
          .toLowerCase();
      if (msg.contains('invalid login')) return 'E-mail ou senha incorretos.';
      if (msg.contains('already registered') ||
          msg.contains('already been registered')) {
        return 'Este e-mail já tem conta. Use Entrar.';
      }
      if (msg.contains('password')) {
        return 'Senha recusada. Use pelo menos 6 caracteres.';
      }
      if (msg.contains('email')) return 'Confira o e-mail digitado.';
    } catch (_) {}
    return 'Não consegui falar com o servidor. Confira a internet.';
  }

  static Future<void> signIn(String mail, String password) async {
    final res = await http
        .post(
          Uri.parse('$supabaseUrl/auth/v1/token?grant_type=password'),
          headers: _headers(),
          body: jsonEncode({'email': mail.trim(), 'password': password}),
        )
        .timeout(const Duration(seconds: 25));
    if (res.statusCode != 200) throw _authError(res);
    await _saveSession((jsonDecode(res.body) as Map).cast<String, dynamic>());
  }

  /// Cria a conta no próprio app. Ela nasce PENDENTE no painel.
  /// Retorna false se o projeto exigir confirmação por e-mail antes
  /// de abrir sessão (o guia manda desligar isso; a ativação manual
  /// no painel é a trava de verdade).
  static Future<bool> signUp(String name, String mail, String password) async {
    final res = await http
        .post(
          Uri.parse('$supabaseUrl/auth/v1/signup'),
          headers: _headers(),
          body: jsonEncode({
            'email': mail.trim(),
            'password': password,
            'data': {'display_name': name.trim()},
          }),
        )
        .timeout(const Duration(seconds: 25));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw _authError(res);
    }
    final data = (jsonDecode(res.body) as Map).cast<String, dynamic>();
    if (data['access_token'] == null) return false;
    await _saveSession(data);
    return true;
  }

  /// Status atual da conta (pending/active/blocked) + ID próprio.
  static Future<String> fetchStatus() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final rows = await _request(
        'GET',
        '/rest/v1/accounts?select=user_id,email,display_name,status,expires_at'
            '&user_id=eq.$userId',
      );
      if (rows is List && rows.isNotEmpty) {
        final row = (rows.first as Map).cast<String, dynamic>();
        status = '${row['status'] ?? 'pending'}';
        planExpiresAt =
            DateTime.tryParse('${row['expires_at'] ?? ''}')?.toLocal();
        email = '${row['email'] ?? email}';
        prefs.setString('account_status_cache', status);
        prefs.setString('account_email_cache', email);
        if (planExpiresAt != null) {
          prefs.setString(
              'account_expires_at_cache', planExpiresAt!.toIso8601String());
        } else {
          prefs.remove('account_expires_at_cache');
        }
        if (expiredStatus || blockedStatus) {
          await clearCatalogForRevocation();
        }
        return status;
      }
      // trigger de signup pode atrasar um instante
      await Future<void>.delayed(const Duration(milliseconds: 900));
    }
    throw 'conta ainda não apareceu no painel. Tente de novo.';
  }

  /// Lista remota da conta ativa (override dela, senão a global).
  /// Erro/timeout NÃO apaga nada: quem chama usa o cache local.
  /// Retorno null = painel sem lista (remoção explícita).
  static Future<Source?> fetchPlaylistSource() async {
    final rows = await _request(
      'GET',
      '/rest/v1/playlist_configs?select=owner_id,kind,name,m3u_url,'
          'server,username,password,version,content_hash'
          '&order=owner_id.asc.nullslast&limit=2',
    );
    Map<String, dynamic>? row;
    if (rows is List) {
      for (final r in rows) {
        if (r is Map && '${r['owner_id'] ?? ''}' == userId) {
          row = r.cast<String, dynamic>();
          break;
        }
      }
      if (row == null && rows.isNotEmpty && rows.first is Map) {
        row = (rows.first as Map).cast<String, dynamic>();
      }
    }
    if (row == null) {
      // Remoção explícita no painel: limpa catálogo E todo cache
      // remoto (cache2_remote_*), senão a lista antiga voltava do
      // cache na próxima abertura. Erro de rede não passa aqui.
      lastPlaylistChanged = true;
      playlistHash = '';
      playlistVersion = 0;
      prefs.remove('remote_playlist_hash');
      prefs.remove('remote_playlist_version');
      for (final k in prefs.getKeys().toList()) {
        if (k.startsWith('cache2_remote_') ||
            k.startsWith('cache_remote_') ||
            k.startsWith('last_fetch_remote_') ||
            k.startsWith('epg_cache_remote_') ||
            k.startsWith('epg_stamp_remote_')) {
          prefs.remove(k);
        }
      }
      await secure.delete(key: 'remote_source');
      AppState.items = [];
      AppState.catalog = null;
      AppState.catalogVersion++;
      AppState.loadedSourceId = '';
      AppState.source = null;
      return null;
    }
    final hash = '${row['content_hash'] ?? ''}';
    final version = (row['version'] as num?)?.toInt() ?? 0;
    // Identidade da fonte inclui o hash: trocar a lista no painel
    // gera outra fonte/cache, sem reusar catálogo nem anti-shrink
    // da lista antiga. Sem hash, versão+tipo servem de identidade.
    final identity = hash.isNotEmpty
        ? hash.substring(0, hash.length.clamp(0, 16))
        : 'v$version-${row['kind'] ?? 'm3u'}';
    lastPlaylistChanged = identity != playlistHash;
    if (lastPlaylistChanged) {
      for (final k in prefs.getKeys().toList()) {
        if ((k.startsWith('cache2_remote_') || k.startsWith('cache_remote_')) &&
            !k.endsWith(identity)) {
          prefs.remove(k);
        }
      }
      if (AppState.loadedSourceId.startsWith('remote_') &&
          !AppState.loadedSourceId.endsWith(identity)) {
        AppState.items = [];
        AppState.catalog = null;
        AppState.catalogVersion++;
        AppState.loadedSourceId = '';
        AppState.source = null;
      }
    }
    playlistHash = identity;
    playlistVersion = version;
    prefs.setString('remote_playlist_hash', identity);
    prefs.setInt('remote_playlist_version', playlistVersion);
    final source = Source(
      id: '${row['owner_id'] == null ? 'remote_global' : 'remote_user'}_$identity',
      name: '${row['name'] ?? 'Minha lista'}',
      type: '${row['kind'] ?? 'm3u'}',
      url: '${row['m3u_url'] ?? ''}',
      server: '${row['server'] ?? ''}',
      user: '${row['username'] ?? ''}',
    );
    await secure.write(
        key: 'remote_source', value: jsonEncode(source.toJson()));
    await setSourcePassword(source, '${row['password'] ?? ''}');
    return source;
  }

  /// Última lista remota salva neste aparelho (fallback offline).
  static Future<Source?> cachedPlaylistSource() async {
    try {
      final raw = await secure.read(key: 'remote_source');
      if (raw == null || raw.isEmpty) return null;
      final j = jsonDecode(raw);
      if (j is Map) return Source.fromJson(j.cast<String, dynamic>());
    } catch (_) {}
    return null;
  }

  // ---------- dados da conta (sincronização) ----------
  static const _prefKeys = [
    'nav_sound',
    'remember_last_profile',
    'last_profile_id',
    'stream_format',
    'auto_catalog',
    'epg_days',
    'decoder',
    'buffer_limit_mb',
    'audio_hardware',
    'pixel_opengl',
    'player_fit_mode',
    'player_volume',
    'sub_color',
    'sub_size',
  ];

  /// Favoritos/avaliações antigos guardavam a URL do stream (com
  /// credencial). P/ nuvem vão só identidades estáveis: o que já é
  /// contentId fica; URL antiga é traduzida pelo catálogo em memória
  /// quando ele existe, senão fica só neste aparelho.
  static List<String> _stableIds(Iterable<String> raw) {
    final out = <String>{};
    Map<String, String>? byUrl;
    for (final e in raw) {
      if (!e.contains('://')) {
        out.add(e);
      } else {
        byUrl ??= {for (final i in AppState.items) i.key: i.contentId};
        final id = byUrl[e];
        if (id != null) out.add(id);
      }
    }
    return out.toList()..sort();
  }

  static Map<String, dynamic> snapshotLocal() {
    final profiles = loadProfiles();
    final perProfile = <String, dynamic>{};
    for (final p in profiles) {
      final progress = <String, dynamic>{};
      final continueItems = <String, dynamic>{};
      for (final k in prefs.getKeys()) {
        if (k.startsWith('progms2_${p.id}_')) {
          final hash = k.substring('progms2_${p.id}_'.length);
          progress[hash] = {
            'pos': prefs.getInt(k) ?? 0,
            'dur': prefs.getInt('durms2_${p.id}_$hash') ?? 0,
          };
        } else if (k.startsWith('contitem_${p.id}_')) {
          final hash = k.substring('contitem_${p.id}_'.length);
          try {
            final j = jsonDecode(prefs.getString(k) ?? '');
            if (j is Map) {
              final item = j.cast<String, dynamic>();
              item.remove('u'); // URL do stream nunca vai p/ nuvem
              continueItems[hash] = item;
            }
          } catch (_) {}
        }
      }
      perProfile[p.id] = {
        'favs': _stableIds(prefs.getStringList('favs_${p.id}') ?? const []),
        'liked': _stableIds(prefs.getStringList('liked_${p.id}') ?? const []),
        'disliked':
            _stableIds(prefs.getStringList('disliked_${p.id}') ?? const []),
        'watched': (prefs.getStringList('watched_${p.id}') ?? const []).toList()
          ..sort(),
        'history': prefs.getStringList('hist_${p.id}') ?? const [],
        'progress': progress,
        'continue_items': continueItems,
      };
    }
    return {
      'schema': 1,
      'profiles': [for (final p in profiles) p.toJson()],
      'profile_data': perProfile,
      'preferences': {
        for (final k in _prefKeys)
          if (prefs.containsKey(k)) k: prefs.get(k),
      },
    };
  }

  static void _mergeSnapshot(Map<String, dynamic> remote) {
    final local = loadProfiles();
    final byId = {for (final p in local) p.id: p};
    final remoteProfiles = remote['profiles'];
    if (remoteProfiles is List) {
      for (final j in remoteProfiles) {
        if (j is! Map) continue;
        final p = Profile.fromJson(j.cast<String, dynamic>());
        byId.putIfAbsent(p.id, () => p);
      }
    }
    final merged = byId.values.take(10).toList();
    saveProfiles(merged);
    final remoteData = (remote['profile_data'] as Map?) ?? {};
    for (final p in merged) {
      final rd = (remoteData[p.id] as Map?)?.cast<String, dynamic>();
      if (rd == null) continue;
      void mergeSet(String prefKey, String field) {
        final cur = (prefs.getStringList(prefKey) ?? const []).toSet();
        final inc = rd[field];
        if (inc is List) {
          cur.addAll(inc.map((e) => '$e').where((e) => !e.contains('://')));
        }
        prefs.setStringList(prefKey, cur.toList());
      }

      mergeSet('favs_${p.id}', 'favs');
      mergeSet('liked_${p.id}', 'liked');
      mergeSet('disliked_${p.id}', 'disliked');
      mergeSet('watched_${p.id}', 'watched');
      // histórico: ordem da nuvem primeiro, locais que faltam depois
      final hist = <String>[];
      final remoteHist = rd['history'];
      if (remoteHist is List) {
        hist.addAll(remoteHist.map((e) => '$e'));
      }
      for (final h in prefs.getStringList('hist_${p.id}') ?? const []) {
        if (!hist.contains(h)) hist.add(h);
      }
      prefs.setStringList('hist_${p.id}', hist.take(60).toList());
      // progresso: fica o maior ponto (nunca volta p/ trás no merge)
      final prog = (rd['progress'] as Map?) ?? {};
      prog.forEach((hash, v) {
        if (v is! Map) return;
        final pos = (v['pos'] as num?)?.toInt() ?? 0;
        final dur = (v['dur'] as num?)?.toInt() ?? 0;
        final cur = prefs.getInt('progms2_${p.id}_$hash') ?? 0;
        if (pos > cur) {
          prefs.setInt('progms2_${p.id}_$hash', pos);
          if (dur > 0) prefs.setInt('durms2_${p.id}_$hash', dur);
        }
      });
      final cont = (rd['continue_items'] as Map?) ?? {};
      cont.forEach((hash, v) {
        if (v is Map && !prefs.containsKey('contitem_${p.id}_$hash')) {
          final item = v.cast<String, dynamic>();
          item.remove('u');
          prefs.setString('contitem_${p.id}_$hash', jsonEncode(item));
        }
      });
    }
    // preferências da nuvem só entram em aparelho "novo" (sem perfis
    // locais antes do merge): depois disso quem manda é este aparelho
    if (local.isEmpty && remote['preferences'] is Map) {
      (remote['preferences'] as Map).forEach((k, v) {
        if (!_prefKeys.contains(k)) return;
        if (v is bool) {
          prefs.setBool('$k', v);
        } else if (v is int) {
          prefs.setInt('$k', v);
        } else if (v is double) {
          prefs.setDouble('$k', v);
        } else if (v is String) {
          prefs.setString('$k', v);
        }
      });
    }
    AppState.resetProfileCaches();
    final current = AppState.profile;
    if (current != null && !merged.any((p) => p.id == current.id)) {
      AppState.profile = null;
    }
  }

  static String _snapshotHash(Map<String, dynamic> snap) {
    final raw = jsonEncode(snap);
    var h = 0x811c9dc5;
    for (final c in raw.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return '${raw.length}-${h.toRadixString(36)}';
  }

  /// Baixa os dados da conta, mistura com os deste aparelho (sem
  /// apagar nada local) e devolve o resultado p/ nuvem se mudou.
  /// Primeiro login associa os dados locais existentes à conta.
  static Future<void> pullAndMerge() async {
    final owner = prefs.getString('account_data_owner') ?? '';
    if (owner.isNotEmpty && owner != 'local' && owner != userId) {
      // dados materializados são de OUTRA conta: não mistura
      clearLocalAccountData();
    }
    final rows = await _request(
      'GET',
      '/rest/v1/user_data?select=data,schema_version,updated_at'
          '&user_id=eq.$userId',
    );
    if (rows is List && rows.isNotEmpty && rows.first is Map) {
      final data = (rows.first as Map)['data'];
      if (data is Map && data.isNotEmpty) {
        _mergeSnapshot(data.cast<String, dynamic>());
      }
    }
    prefs.setString('account_data_owner', userId);
    await pushIfChanged(force: true);
  }

  static Future<bool> pushIfChanged({bool force = false}) async {
    if (!signedIn || _pushing) return false;
    final snap = snapshotLocal();
    final hash = _snapshotHash(snap);
    if (!force && hash == prefs.getString('account_last_sync_hash')) {
      return false;
    }
    _pushing = true;
    try {
      await _request(
        'POST',
        '/rest/v1/user_data',
        body: {'user_id': userId, 'data': snap, 'schema_version': 1},
        extraHeaders: const {
          'Prefer': 'resolution=merge-duplicates,return=minimal',
        },
      );
      prefs.setString('account_last_sync_hash', hash);
      return true;
    } finally {
      _pushing = false;
    }
  }

  static void startPeriodicSync() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      unawaited(pushIfChanged().catchError((_) => false));
    });
  }

  /// Limpa só os dados materializados da conta neste aparelho
  /// (perfis/histórico/progresso). Lista local antiga, chaves TMDB e
  /// preferências do aparelho ficam. A cópia da conta está na nuvem.
  static void clearLocalAccountData() {
    final profiles = loadProfiles();
    final ids = {for (final p in profiles) p.id, 'default'};
    for (final id in ids) {
      for (final prefix in [
        'hist_',
        'favs_',
        'liked_',
        'disliked_',
        'watched_'
      ]) {
        prefs.remove('$prefix$id');
      }
    }
    for (final k in prefs.getKeys().toList()) {
      if (k.startsWith('progms2_') ||
          k.startsWith('durms2_') ||
          k.startsWith('contitem_')) {
        prefs.remove(k);
      }
    }
    prefs.remove('profiles');
    prefs.remove('last_profile_id');
    prefs.remove('account_last_sync_hash');
    prefs.setString('account_data_owner', 'none');
    AppState.profile = null;
    AppState.resetProfileCaches();
  }

  static Future<void> signOut({bool pushFirst = true}) async {
    if (pushFirst) await pushIfChanged(force: true);
    _syncTimer?.cancel();
    try {
      await _request('POST', '/auth/v1/logout');
    } catch (_) {}
    await secure.delete(key: 'account_session');
    await secure.delete(key: 'remote_source');
    prefs.remove('account_status_cache');
    prefs.remove('account_expires_at_cache');
    planExpiresAt = null;
    for (final k in prefs.getKeys().toList()) {
      if (k.startsWith('cache2_remote_') || k.startsWith('cache_remote_')) {
        prefs.remove(k);
      }
    }
    prefs.remove('remote_playlist_hash');
    prefs.remove('remote_playlist_version');
    userId = '';
    email = '';
    status = '';
    playlistHash = '';
    playlistVersion = 0;
    AppState.items = [];
    AppState.catalog = null;
    AppState.catalogVersion++;
    AppState.loadedSourceId = '';
    AppState.source = null;
    clearLocalAccountData();
  }
}

/// Porta de entrada das contas: Entrar / Criar conta / aguardando
/// ativação / bloqueada. Só aparece com o backend configurado.
class AccountGatePage extends StatefulWidget {
  const AccountGatePage({super.key});
  @override
  State<AccountGatePage> createState() => _AccountGatePageState();
}

class _AccountGatePageState extends State<AccountGatePage> {
  String _phase = 'loading'; // loading | auth | pending | blocked | error
  bool _createMode = false;
  bool _busy = false;
  String _error = '';
  String _notice = '';
  DateTime? _backArmedAt;
  // Formulário de TV (padrão AskPage): campos são cartões FocusBox
  // navegáveis com setas; OK abre a edição de UM campo com o teclado
  // da TV. TextField cru com autofocus prendia o controle na v77.
  int _editing = -1; // -1 lista | 0 nome | 1 e-mail | 2 senha
  final _editController = TextEditingController();
  final _editFocus = FocusNode();
  final _nameFocus = FocusNode();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    _boot();
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _editController.dispose();
    _editFocus.dispose();
    _nameFocus.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    setState(() {
      _phase = 'loading';
      _error = '';
    });
    final restored = await RemoteAccount.restoreSession();
    if (!mounted) return;
    if (!restored) {
      setState(() => _phase = 'auth');
      return;
    }
    await _checkStatus();
  }

  Future<void> _checkStatus() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final st = await RemoteAccount.fetchStatus();
      if (!mounted) return;
      if (st == 'active' && !RemoteAccount.planExpired) {
        await _enter();
      } else {
        setState(() => _phase = RemoteAccount.expiredStatus
            ? 'expired'
            : RemoteAccount.blockedStatus
                ? 'blocked'
                : 'pending');
      }
    } catch (e) {
      if (!mounted) return;
      // 401/403 = revogado: limpa catálogo e bloqueia. Rede/timeout/
      // 5xx = mantém SWR; offline, expires_at salvo decide.
      if (e is AccountHttpError && e.revoked) {
        await RemoteAccount.clearCatalogForRevocation();
        if (!mounted) return;
        setState(() => _phase =
            RemoteAccount.blockedStatus ? 'blocked' : 'expired');
        return;
      }
      final cached = RemoteAccount.status;
      if (RemoteAccount.expiredStatus) {
        await RemoteAccount.clearCatalogForRevocation();
        if (mounted) setState(() => _phase = 'expired');
      } else if (RemoteAccount.blockedStatus) {
        await RemoteAccount.clearCatalogForRevocation();
        if (mounted) setState(() => _phase = 'blocked');
      } else if (cached == 'active') {
        await _enter(offline: true);
      } else if (cached == 'pending') {
        setState(() => _phase = cached);
      } else {
        setState(() {
          _phase = 'error';
          _error = 'Não consegui falar com o servidor. '
              'Confira a internet e tente de novo.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enter({bool offline = false}) async {
    if (!offline) {
      try {
        await RemoteAccount.pullAndMerge();
      } catch (_) {
        // dados locais seguem valendo; sincroniza depois
      }
      try {
        await RemoteAccount.fetchPlaylistSource();
      } catch (_) {
        // lista salva neste aparelho segura a abertura (SWR)
      }
    }
    RemoteAccount.startPeriodicSync();
    if (!mounted) return;
    final last = AppState.rememberLastProfile ? AppState.lastProfile : null;
    if (last != null) {
      AppState.switchProfile(last);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const HomePage()),
      );
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const ProfilesPage()),
      );
    }
  }

  Future<void> _submit() async {
    final mail = _email.text.trim();
    final pass = _password.text;
    if (!mail.contains('@') || pass.length < 6) {
      setState(() => _error =
          'Digite um e-mail válido e uma senha com pelo menos 6 caracteres.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      if (_createMode) {
        final hasSession = await RemoteAccount.signUp(_name.text, mail, pass);
        if (!hasSession) {
          setState(() {
            _createMode = false;
            _notice = 'Conta criada. Confirme o e-mail e depois entre; '
                'a ativação é feita pelo administrador no painel.';
          });
          return;
        }
      } else {
        await RemoteAccount.signIn(mail, pass);
      }
      _password.clear();
      await _checkStatus();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    try {
      await RemoteAccount.signOut(pushFirst: false);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _phase = 'auth';
      _busy = false;
      _notice = '';
      _error = '';
    });
  }

  void _handleBack() {
    final now = DateTime.now();
    if (_backArmedAt != null &&
        now.difference(_backArmedAt!) <= const Duration(seconds: 2)) {
      markCleanExit();
      SystemNavigator.pop();
      return;
    }
    _backArmedAt = now;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Aperte Voltar novamente para sair')),
    );
  }

  TextEditingController _controllerOf(int field) => field == 0
      ? _name
      : field == 1
          ? _email
          : _password;

  FocusNode _focusOf(int field) => field == 0
      ? _nameFocus
      : field == 1
          ? _emailFocus
          : _passwordFocus;

  String _labelOf(int field) => field == 0
      ? 'Seu nome'
      : field == 1
          ? 'E-mail'
          : 'Senha';

  void _startEdit(int field) {
    if (_busy) return;
    setState(() {
      _editing = field;
      _editController.text = _controllerOf(field).text;
      _editController.selection = TextSelection.collapsed(
        offset: _editController.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _editFocus.requestFocus(),
    );
  }

  void _endEdit({required bool save}) {
    final field = _editing;
    if (field < 0) return;
    setState(() {
      if (save) {
        // nome/e-mail sem espaços nas pontas; senha como digitada
        _controllerOf(field).text =
            field == 2 ? _editController.text : _editController.text.trim();
        _error = '';
      }
      _editing = -1;
    });
    // volta para a lista com foco no mesmo campo
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _focusOf(field).requestFocus(),
    );
  }

  String _shownValue(int field) {
    final v = _controllerOf(field).text;
    if (v.isEmpty) return 'OK para digitar';
    if (field == 2) return '••••••';
    return v;
  }

  // Campo como cartão navegável: setas sobem/descem, OK edita.
  Widget _fieldCard(int field, {bool autofocus = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: FocusBox(
        focusNode: _focusOf(field),
        autofocus: autofocus,
        onTap: () => _startEdit(field),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _labelOf(field),
                style: TextStyle(color: muted, fontSize: 14),
              ),
              const SizedBox(height: 4),
              Text(
                _shownValue(field),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 19,
                  color: _controllerOf(field).text.isEmpty ? muted : fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Edição de um campo só: TextField único + teclado da TV.
  // OK/Enter ou "Salvar campo" confirma; Voltar cancela a edição.
  List<Widget> _editFieldView() {
    final field = _editing;
    return [
      Text(
        _labelOf(field),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
      const SizedBox(height: 18),
      TextField(
        controller: _editController,
        focusNode: _editFocus,
        autofocus: true,
        obscureText: field == 2,
        keyboardType:
            field == 1 ? TextInputType.emailAddress : TextInputType.text,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _endEdit(save: true),
        style: TextStyle(color: fg, fontSize: 20),
        decoration: InputDecoration(
          filled: true,
          fillColor: panel,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: fg, width: 2),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Colors.white, width: 3),
          ),
        ),
      ),
      const SizedBox(height: 16),
      Text(
        'Digite com o teclado da TV. OK/Enter confirma o campo. '
        'Voltar cancela.',
        textAlign: TextAlign.center,
        style: TextStyle(color: muted, fontSize: 15),
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: () => _endEdit(save: true),
        icon: const Icon(Icons.check),
        label: const Text('Salvar campo'),
      ),
      const SizedBox(height: 10),
      OutlinedButton(
        onPressed: () => _endEdit(save: false),
        child: const Text('Cancelar'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_editing >= 0) {
          _endEdit(save: false);
        } else {
          _handleBack();
        }
      },
      child: Scaffold(
        backgroundColor: opaqueBg,
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Cinemax',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                  const SizedBox(height: 22),
                  if (_phase == 'loading') ...[
                    const Center(child: CircularProgressIndicator()),
                    const SizedBox(height: 16),
                    Text(
                      'Verificando sua conta…',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted, fontSize: 16),
                    ),
                  ] else if (_phase == 'auth') ...[
                    if (_editing >= 0)
                      ..._editFieldView()
                    else ...[
                      Text(
                        _createMode ? 'Criar conta' : 'Entrar',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Use as setas do controle para navegar e OK '
                        'para digitar em cada campo.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted, fontSize: 15),
                      ),
                      const SizedBox(height: 18),
                      if (_createMode) _fieldCard(0),
                      _fieldCard(1, autofocus: !_createMode),
                      _fieldCard(2),
                      if (_error.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            _error,
                            style: const TextStyle(
                                color: Color(0xFFFF8A8A), fontSize: 15),
                          ),
                        ),
                      if (_notice.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            _notice,
                            style: TextStyle(color: muted, fontSize: 15),
                          ),
                        ),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: Text(_busy
                            ? 'Aguarde…'
                            : _createMode
                                ? 'Criar conta'
                                : 'Entrar'),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                  _createMode = !_createMode;
                                  _error = '';
                                }),
                        child: Text(_createMode
                            ? 'Já tenho conta — Entrar'
                            : 'Ainda não tenho conta — Criar conta'),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Conta nova fica aguardando ativação do '
                        'administrador. Seus dados ficam salvos na sua conta.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted, fontSize: 14),
                      ),
                    ],
                  ] else if (_phase == 'pending' ||
                      _phase == 'blocked' ||
                      _phase == 'expired') ...[
                    Icon(
                      _phase == 'blocked' ? Icons.block : Icons.hourglass_top,
                      size: 44,
                      color: fg,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _phase == 'expired'
                          ? 'Seu plano expirou'
                          : _phase == 'blocked'
                              ? 'Conta bloqueada'
                              : 'Aguardando ativação',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _phase == 'expired'
                          ? 'Seu plano expirou. Renove para continuar '
                              'assistindo.'
                          : _phase == 'blocked'
                              ? 'O administrador bloqueou esta conta. '
                                  'Fale com ele para reativar.'
                              : 'Sua conta foi criada e está no painel do '
                                  'administrador. Assim que ele ativar, '
                                  'toque em Verificar novamente.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted, fontSize: 16),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '${RemoteAccount.email}\nID ${RemoteAccount.userId}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted, fontSize: 14),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      autofocus: true,
                      onPressed: _busy ? null : _checkStatus,
                      child:
                          Text(_busy ? 'Verificando…' : 'Verificar novamente'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: _busy ? null : _signOut,
                      child: const Text('Sair desta conta'),
                    ),
                  ] else ...[
                    Text(
                      _error,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: fg, fontSize: 17),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      autofocus: true,
                      onPressed: _busy ? null : _boot,
                      child: const Text('Tentar de novo'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: _busy ? null : _signOut,
                      child: const Text('Sair desta conta'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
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
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    playerFullscreen.value = true; // logo em tela cheia, sem margem
    _timer = Timer(const Duration(milliseconds: 1800), () {
      if (!mounted) return;
      playerFullscreen.value = false;
      // Modo contas: Splash -> Entrar/Criar conta/aguardando ativação.
      if (remoteAccountsEnabled) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const AccountGatePage()),
        );
        return;
      }
      // Fluxo: Splash -> Perfis ("Quem está assistindo?"), com o
      // último perfil pré-focado. Só pula a seleção se o usuário
      // ligou "Entrar direto no último perfil" e ele ainda existe.
      final last = AppState.rememberLastProfile ? AppState.lastProfile : null;
      if (last != null) {
        AppState.switchProfile(last);
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const HomePage()),
        );
      } else {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const ProfilesPage()),
        );
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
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
            'Cinemax',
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
  // Fire TV Lite: cache de imagens bem enxuto (cards menores e
  // decode limitado; Hero/detalhes no máximo 960x540).
  PaintingBinding.instance.imageCache.maximumSize = 48;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 12 << 20;
  MediaKit.ensureInitialized();
  // Erro inesperado de UI/imagem não fecha o app no Fire Stick:
  // registra, mostra fallback discreto e segue navegável.
  FlutterError.onError = (d) => FlutterError.presentError(d);
  PlatformDispatcher.instance.onError = (error, stack) {
    FlutterError.presentError(
      FlutterErrorDetails(exception: error, stack: stack),
    );
    return true;
  };
  ErrorWidget.builder = (_) => const ColoredBox(
        color: Color(0xFF101826),
        child: Center(
          child: Text(
            'Cinemax',
            style: TextStyle(color: Colors.white, fontSize: 18),
          ),
        ),
      );
  prefs = await SharedPreferences.getInstance();
  _initStabilityMode();
  if (stabilitySafeMode) {
    PaintingBinding.instance.imageCache.maximumSize = 24;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 8 << 20;
  }
  // tema único clean: apaga escolha antiga de tema, se existir
  prefs.remove('theme_id');
  prefs.remove('dark_mode');
  // barras do sistema pretas: nenhuma cor de tema vaza nas bordas
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.black,
    systemNavigationBarColor: Colors.black,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(
    ValueListenableBuilder<bool>(
      valueListenable: darkMode,
      builder: (_, dark, __) => MaterialApp(
        title: 'Cinemax',
        navigatorKey: appNavigatorKey,
        navigatorObservers: [PlayerRouteObserver()],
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
          SingleActivator(LogicalKeyboardKey.arrowRight):
              DirectionalFocusIntent(
            TraversalDirection.right,
          ),
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        debugShowCheckedModeBanner: false,
        // troca claro/escuro de uma vez, sem interpolar o tema:
        // a animação padrão deixava a tela roxa no modo claro ao
        // sair de um conteúdo, até o próximo toque redesenhar
        themeAnimationDuration: Duration.zero,
        // Invólucro global SEM moldura: nada de margem/padding em
        // volta do app (era isso — gradiente do tema + Padding
        // 20x10 aqui — que pintava a borda azul/arroxeada ao redor
        // de Home e telas internas e, quando o sinal de
        // tela cheia atrasava, do player; a cor mudava com o tema
        // porque o gradiente lia o modo). Agora o fundo do tema
        // preenche a tela de ponta a ponta atrás do conteúdo, e
        // player/splash são preto absoluto sem margem. A área
        // segura de TV continua dentro de cada tela (tvSafeX).
        builder: (context, child) {
          final content = Stack(
            children: [
              Positioned.fill(child: child ?? const SizedBox.shrink()),
              if (TvNav.debugEnabled)
                Positioned(
                  left: 12,
                  top: 12,
                  child: IgnorePointer(
                    child: ValueListenableBuilder<String>(
                      valueListenable: TvNav.debugText,
                      builder: (_, text, __) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        color: const Color(0xCC000000),
                        child: Text(
                          text.isEmpty ? 'D-pad debug' : text,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
          return ValueListenableBuilder<bool>(
            valueListenable: topRouteIsPlayer,
            builder: (_, playerRoute, __) => ValueListenableBuilder<bool>(
              valueListenable: playerFullscreen,
              builder: (_, fullscreen, __) => (playerRoute || fullscreen)
                  ? ColoredBox(color: Colors.black, child: content)
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: palette.gradient,
                          stops: const [0.0, 0.55, 1.0],
                        ),
                      ),
                      child: content,
                    ),
            ),
          );
        },
        theme: (dark ? ThemeData.dark() : ThemeData.light()).copyWith(
          visualDensity: VisualDensity.comfortable,
          textTheme:
              (dark ? ThemeData.dark() : ThemeData.light()).textTheme.copyWith(
                    bodyMedium: TextStyle(fontSize: 16, color: fg),
                    bodyLarge: TextStyle(fontSize: 18, color: fg),
                    titleMedium: TextStyle(fontSize: 18, color: fg),
                    titleLarge: TextStyle(color: fg),
                    headlineMedium: TextStyle(color: fg),
                  ),
          iconTheme: IconThemeData(color: fg),
          scaffoldBackgroundColor: Colors.transparent,
          appBarTheme: AppBarTheme(
            backgroundColor: Colors.transparent,
            foregroundColor: fg,
            titleTextStyle: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
          dialogTheme: DialogThemeData(
            backgroundColor: panel,
            titleTextStyle: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
            contentTextStyle: TextStyle(fontSize: 17, color: fg),
          ),
          snackBarTheme: SnackBarThemeData(
            backgroundColor: deep,
            contentTextStyle:
                const TextStyle(fontSize: 16, color: Colors.white),
          ),
          // nenhum destaque estrutural: foco visível só na decoração
          // explícita do item ativo (card/botão amarelo). focusColor/
          // hover/splash do Material pintavam contêineres inteiros.
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          // esquema montado da paleta, sem fromSeed: o seed roxo
          // (deep) gerava outline/superfícies arroxeadas em diálogos,
          // chips e menus conforme o tema
          colorScheme: ColorScheme(
            brightness: dark ? Brightness.dark : Brightness.light,
            primary: accent,
            onPrimary: ink,
            secondary: accent,
            onSecondary: ink,
            error: const Color(0xFFFF6B6B),
            onError: Colors.black,
            surface: panel,
            onSurface: fg,
            surfaceContainerHighest: panel,
            onSurfaceVariant: muted,
            // sem outline estrutural com cor do tema em raiz,
            // barra superior, trilhas, modais ou player
            outline: Colors.transparent,
            outlineVariant: Colors.transparent,
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(56, 40)),
              textStyle: const WidgetStatePropertyAll(
                TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              backgroundColor: const WidgetStatePropertyAll(darkButton),
              foregroundColor: const WidgetStatePropertyAll(Colors.white),
              shape: const WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(14)),
                ),
              ),
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? const BorderSide(color: Colors.white, width: 3)
                    : BorderSide.none,
              ),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(56, 40)),
              textStyle: const WidgetStatePropertyAll(
                TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              shape: const WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(14)),
                ),
              ),
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? darkButton
                    : Colors.transparent,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) ? Colors.white : fg,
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
                (states) =>
                    states.contains(WidgetState.focused) ? darkButton : glass,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) ? Colors.white : fg,
              ),
            ),
          ),
          iconButtonTheme: IconButtonThemeData(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) ? darkButton : glass,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) ? Colors.white : fg,
              ),
            ),
          ),
          chipTheme: ChipThemeData(
            labelStyle: TextStyle(fontSize: 16, color: fg),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            backgroundColor: panel,
            selectedColor: darkButton,
            checkmarkColor: Colors.white,
            side: WidgetStateBorderSide.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? const BorderSide(color: accent, width: 3)
                  : BorderSide.none,
            ),
          ),
          listTileTheme: ListTileThemeData(
            selectedTileColor: panel,
            selectedColor: fg,
            titleTextStyle: TextStyle(fontSize: 18, color: fg),
            subtitleTextStyle: TextStyle(fontSize: 15, color: muted),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            minTileHeight: 60,
          ),
        ),
        home: const SplashPage(),
      ),
    ),
  );
}
