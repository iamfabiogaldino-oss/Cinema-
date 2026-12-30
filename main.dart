// Cinemax — app de IPTV para TV (M3U + Xtream Codes)
// Etapas: player completo, filmes/séries, perfis, EPG e QR code local.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageFilter, PlatformDispatcher;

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

// Conta do painel (opcional, caminho a mais): quem já usa com
// listas locais continua igual, sem login forçado. Quem cria
// conta (e-mail + senha) recebe a lista que o dono adiciona
// remotamente no painel, sem a lista aparecer na TV. Só a chave
// pública (publishable) vai no app; nenhuma chave secreta aqui.
const supabaseUrl = 'https://hmoqbjxomegfgmpqchte.supabase.co';
const supabaseAnonKey = 'sb_publishable_gnD2heZONdC61NBkT68Raw_BctXuI1H';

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

/// Temas do Cinemax: Azul-marinho bem escuro (padrão, id
/// 'preto' de sempre, referência 2026-12-30) e Claro manual
/// (fundo cinza-azulado claro, painéis claros arredondados,
/// texto escuro). Troca em Configurações, salva em theme_id
/// e persiste ao reabrir. Player sempre preto.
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
    required this.gradient,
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
  final List<Color> gradient;
}

const darkPalette = AppPalette(
  id: 'preto',
  name: 'Azul-marinho',
  isDark: true,
  bgApp: Color(0xFF070B24),
  bgSurface: Color(0xFF101736),
  bgSidebar: Color(0xF2070B24),
  textPrimary: Color(0xFFF4F6F9),
  textMuted: Color(0xBDF4F6F9),
  deep: Color(0xFF1B2350),
  glass: Color(0x26FFFFFF),
  scrim: Color(0xFF070B24),
  gradient: [Color(0xFF070B24), Color(0xFF0A1030), Color(0xFF101736)],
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
  gradient: [Color(0xFF9FB8C6), Color(0xFFB9CBD5), Color(0xFFD3E0E7)],
);

final darkMode = ValueNotifier<bool>(true);
bool get isDark => darkMode.value;
AppPalette get palette => isDark ? darkPalette : lightPalette;

/// Foco bem visível nos dois temas, sem azul do sistema: branco
/// no Preto, azul-marinho bem escuro no Claro.
Color get focusAccent => isDark ? Colors.white : const Color(0xFF10233B);
Color get onFocusAccent => isDark ? Colors.black : Colors.white;
Color get focusFill =>
    isDark ? const Color(0x22FFFFFF) : const Color(0x2210233B);
Color get unfocusedFill =>
    isDark ? const Color(0x14FFFFFF) : const Color(0x1410233B);
const pinkAccent = Color(0xFFFF4D6D);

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

void applySystemBars() {
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
    statusBarColor: isDark ? Colors.black : palette.bgApp,
    systemNavigationBarColor: isDark ? Colors.black : palette.bgApp,
    statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    systemNavigationBarIconBrightness:
        isDark ? Brightness.light : Brightness.dark,
  ));
}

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

  /// Interruptor do debug (Configurações > Controle > Debug de
  /// navegação), desligado por padrão e salvo em tv_nav_debug.
  /// Reativo: ligar/desligar mostra/esconde a faixa na hora, sem
  /// reiniciar. Desligado, nada é publicado nem desenhado.
  static final debugOn = ValueNotifier<bool>(false);
  static bool get debugEnabled => debugOn.value;

  static void initDebug() {
    try {
      debugOn.value = prefs.getBool('tv_nav_debug') ?? false;
    } catch (_) {
      debugOn.value = false;
    }
    if (debugOn.value) _publish();
  }

  static void setDebug(bool v) {
    try {
      prefs.setBool('tv_nav_debug', v);
    } catch (_) {}
    debugOn.value = v;
    if (v) _publish();
  }

  static void refreshDebug() => _publish();

  static String _screenLabel(String v) => switch (v) {
        'home' => 'Home',
        'detail' => 'Detalhes',
        'settings' => 'Configurações',
        'search' => 'Busca',
        'account' => 'Conta',
        'profiles' => 'Perfis',
        'onboarding' => 'Primeira entrada',
        _ => v,
      };

  static String _zoneLabel(String v) => switch (v) {
        'hero' => 'destaques',
        'header' => 'topo',
        'opcoes' => 'opções',
        _ => v,
      };

  /// Nome da tecla em português. Só teclas de navegação entram:
  /// letra/dígito digitado (busca, e-mail, senha) nunca aparece.
  static String? keyLabel(LogicalKeyboardKey k) {
    if (k == LogicalKeyboardKey.arrowUp) return 'Cima';
    if (k == LogicalKeyboardKey.arrowDown) return 'Baixo';
    if (k == LogicalKeyboardKey.arrowLeft) return 'Esquerda';
    if (k == LogicalKeyboardKey.arrowRight) return 'Direita';
    if (isSelect(k) ||
        k == LogicalKeyboardKey.gameButtonSelect ||
        k == LogicalKeyboardKey.space) {
      return 'OK';
    }
    if (isBack(k) || k == LogicalKeyboardKey.gameButtonB) return 'Voltar';
    if (k == LogicalKeyboardKey.contextMenu) return 'Menu';
    return null;
  }

  /// Observador global do debug: só registra a última tecla de
  /// navegação e NUNCA consome o evento (retorna sempre false) —
  /// a matriz de cada tela continua dona das setas, igual à v122.
  static bool observeKey(KeyEvent event) {
    if (!debugOn.value || event is KeyUpEvent) return false;
    final label = keyLabel(event.logicalKey);
    if (label != null && label != lastKey) {
      lastKey = label;
      _publish();
    }
    return false;
  }

  static void _publish() {
    // Item é título/zona, nunca endereço: se algo parecer URL ou
    // credencial, não entra na faixa.
    var item = element;
    if (item.contains('://') || item.contains('@')) item = '-';
    if (item.length > 42) item = '${item.substring(0, 42)}…';
    debugText.value = 'tela=${_screenLabel(screen)} '
        'zona=${_zoneLabel(zone)} coluna=$column '
        'tecla=$lastKey item=$item';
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
    if (key != null) lastKey = keyLabel(key) ?? lastKey;
    if (element != null) TvNav.element = element;
    if (debugEnabled) _publish();
  }

  /// Lock de transição (Select/Voltar que trocam de tela): true se
  /// pode seguir; repetições dentro de 400ms são rebote e caem.
  static bool tryTransition() {
    final now = DateTime.now();
    if (now.difference(_lastTransition) < const Duration(milliseconds: 400)) {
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
  String u;
  try {
    u = Uri.decodeComponent(url).toLowerCase();
  } catch (_) {
    u = url.toLowerCase();
  }
  // Só rejeita arte promocional óbvia. Termos como banner/dublado/
  // 1080p aparecem no caminho de capas válidas da lista e estavam
  // deixando filme/série sem capa tendo imagem.
  const promo = [
    'watermark',
    'marca-dagua',
    'marca_dagua',
    'now-playing',
    'coming-soon',
    // placeholders de hospedagem de imagem (ex.: imgbox
    // "Thumbnail Temporarily Unavailable"): não é capa, cai p/
    // próxima candidata (TMDB) ou p/ fallback local limpo.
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
  if (audio != 'Áudio não informado') {
    tags.add(audio);
  }
  if (RegExp(r'\b(4K|UHD|2160P)\b', caseSensitive: false).hasMatch(raw)) {
    tags.add('4K');
  } else if (RegExp(r'\b(FHD|1080P)\b', caseSensitive: false).hasMatch(raw)) {
    tags.add('Full HD');
  }
  return tags.take(3).toList();
}

/// Nota exibível: metadado real manda; nota da lista só entra se
/// for plausível. Painel Xtream costuma mandar rating=10 p/ tudo
/// (padrão, não nota) — era o "10.0 em tudo" da Home. Sem nota
/// real, retorna null e a linha some (nada de nota inventada).
double? _parseRatingValue(String raw, {required bool fromList}) {
  final v = double.tryParse(raw.split('/').first.trim().replaceAll(',', '.'));
  if (v == null || v <= 0) return null;
  if (v > 10 && v <= 100) return v / 10; // escala 0-100 da lista
  if (v > 10) return null;
  if (fromList && v >= 9.95) return null; // padrão do painel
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
      backdrop, // arte larga da lista, separada do pôster
      sourceId; // lista dona do item (várias listas ativas)
  // Cópias do MESMO título/episódio/canal e do MESMO áudio
  // vindas de listas diferentes, agrupadas num card só; a troca
  // é no player (Servidor). Dublado e legendado são cards
  // separados (pedido do Fábio 2026-12-29: sem troca de versão).
  // Vazio = título numa lista só. Não vai p/ cache em disco:
  // o agrupamento é refeito ao montar o catálogo.
  final List<Item> variants;
  final Kind kind;
  final int season, episode;
  final int added; // unix (Xtream); 0 = lista não informa
  String get key => url.isNotEmpty ? url : 'series:$xtreamSeriesId';

  /// Chave do CARD: dublado e legendado do mesmo título (até com
  /// o mesmo series_id/stream em categorias diferentes) são
  /// cards distintos — deduplicar só por [key] derrubava um dos
  /// dois na busca/grade/fileiras.
  String get cardKey => '$key|$audioLabel|$group';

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
    // Nome manda, categoria completa: antes nome+categoria juntos
    // viravam "Dual Áudio" quando a categoria citava os dois
    // ("Séries Dubladas e Legendadas") ou estava trocada — dublado
    // e legendado caíam no mesmo áudio e um card sumia no
    // agrupamento. Marcador só de um lado no nome decide.
    String? scan(String raw) {
      final t = ' ${raw.toLowerCase()} ';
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
        'nacional',
        'pt-br',
        'pt br',
        'português',
        'portugues',
      ]);
      final leg = has([
        'legendado',
        'legendada',
        'legendados',
        'legendadas',
        'leg',
        'subtitulado',
        'subtitulada',
        'original',
      ]);
      if (dual || (dub && leg)) return 'Dual Áudio';
      if (dub) return 'Dublado';
      if (leg) return 'Legendado';
      return null;
    }

    return scan('$name $series') ?? scan(group) ?? 'Áudio não informado';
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

  Item withArtwork(
          {String? logo,
          String? backdrop,
          String? plot,
          String? rating,
          String? imdbId}) =>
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

  Item withSourceId(String id) => sourceId == id
      ? this
      : Item(
          name: name,
          group: group,
          url: url,
          logo: logo,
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
          backdrop: backdrop,
          sourceId: id,
          variants: variants,
        );

  Item withVariants(List<Item> v) => Item(
        name: name,
        group: group,
        url: url,
        logo: logo,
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
        backdrop: backdrop,
        sourceId: sourceId,
        variants: v,
      );

  /// Todas as cópias deste título (ele mesmo + as de outra
  /// lista, mesmo áudio).
  List<Item> get allVersions => variants.isEmpty ? [this] : variants;

  /// Identidade da VERSÃO exata assistida (dublado/legendado/
  /// dual): histórico, progresso e assistido são por versão,
  /// sem misturar. Áudio não informado e ao vivo mantêm o
  /// contentId de sempre (histórico antigo continua valendo).
  String get versionId =>
      kind == Kind.live || audioLabel == 'Áudio não informado'
          ? contentId
          : '$contentId|$audioLabel';

  /// Listas (servidores) que têm este mesmo título/episódio/canal.
  Set<String> get versionSourceIds => {
        for (final v in allVersions)
          if (v.sourceId.isNotEmpty) v.sourceId,
      };

  bool get hasOtherServer => versionSourceIds.length > 1;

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
        'src': sourceId,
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
        sourceId: '${j['src'] ?? ''}',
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
    this.enabled = true,
  });
  final String id, name, type, url, server, user; // type: m3u | xtream
  final bool enabled; // várias listas ativas ao mesmo tempo
  Source copyWith({String? name, bool? enabled}) => Source(
        id: id,
        name: name ?? this.name,
        type: type,
        url: url,
        server: server,
        user: user,
        enabled: enabled ?? this.enabled,
      );
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type,
        'url': url,
        'server': server,
        'user': user,
        'enabled': enabled,
      };
  factory Source.fromJson(Map<String, dynamic> j) => Source(
        id: '${j['id'] ?? newId()}',
        name: '${j['name'] ?? 'Lista'}',
        type: '${j['type'] ?? 'm3u'}',
        url: '${j['url'] ?? ''}',
        server: '${j['server'] ?? ''}',
        user: '${j['user'] ?? ''}',
        enabled: j['enabled'] != false,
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

List<Source> enabledSources() {
  final local = loadSources().where((e) => e.enabled).toList();
  // Lista da conta (painel) entra junto das locais, sem aparecer
  // em Minhas listas nem exibir URL/credenciais. Só com conta
  // ativa e dentro da validade (cache offline vale; expirado/
  // bloqueado sai do catálogo). Sem conta: exatamente como antes.
  if (RemoteAccount.signedIn && RemoteAccount.active) {
    final remote = [
      for (final e in RemoteAccount.remoteSources)
        if (!local.any((l) => l.id == e.id)) e,
    ];
    if (remote.isNotEmpty) return [...remote, ...local];
  }
  return local;
}

/// Migração do painel p/ listas locais: a última lista remota
/// salva no aparelho vira lista local gerenciável (mesmo id, p/
/// reaproveitar cache completo/enxuto, senha guardada e validade
/// já salvos), sem exibir credenciais. Perfis/progresso/favoritos
/// não são tocados. Roda uma vez; depois apaga o resíduo da conta.
Future<void> migratePanelListToLocal() async {
  if (prefs.getBool('panel_migrated_v1') ?? false) return;
  try {
    final raw = await secure.read(key: 'remote_source');
    if (raw != null && raw.isNotEmpty) {
      final j = jsonDecode(raw);
      if (j is Map) {
        final remote = Source.fromJson(j.cast<String, dynamic>());
        final valid = remote.type == 'xtream'
            ? remote.server.isNotEmpty && remote.user.isNotEmpty
            : remote.url.isNotEmpty;
        if (valid) {
          final sources = loadSources();
          final idx = sources.indexWhere((e) =>
              e.id == remote.id ||
              (e.type == remote.type &&
                  e.url == remote.url &&
                  e.server == remote.server &&
                  e.user == remote.user));
          if (idx >= 0) {
            // já cadastrada: garante ativa (era a lista principal)
            sources[idx] = sources[idx].copyWith(enabled: true);
            saveSources(sources);
          } else {
            // entra primeiro: era a lista principal do painel
            saveSources([remote.copyWith(enabled: true), ...sources]);
          }
          await _adoptLegacyFullCache(remote);
          // só conclui depois de confirmar o cadastro relido
          if (!loadSources().any((e) =>
              e.id == remote.id ||
              (e.type == remote.type &&
                  e.url == remote.url &&
                  e.server == remote.server &&
                  e.user == remote.user))) {
            return; // tenta de novo na próxima abertura
          }
        }
      }
    }
  } catch (_) {
    return; // falha não apaga a fonte salva: tenta de novo depois
  }
  prefs.setBool('panel_migrated_v1', true);
  try {
    await secure.delete(key: 'remote_source');
    await secure.delete(key: 'account_session');
  } catch (_) {}
  for (final k in prefs.getKeys().toList()) {
    if (k.startsWith('remote_playlist_') ||
        k == 'account_data_owner' ||
        k == 'account_status_cache' ||
        k == 'account_expires_at_cache' ||
        k == 'account_email_cache' ||
        k == 'account_last_sync_hash') {
      prefs.remove(k);
    }
  }
}

/// Renomeia o cache completo da era do painel (metadado com o
/// mesmo source id) p/ a chave local atual da lista migrada.
Future<void> _adoptLegacyFullCache(Source s) async {
  try {
    final dir = await _fullCacheDir();
    if (dir == null) return;
    final newKey = await _fullCacheKey(s);
    final dest = File('${dir.path}/catalog_$newKey.gz');
    if (await dest.exists()) return;
    for (final k in prefs.getKeys().toList()) {
      if (!k.startsWith('fullcache_meta_')) continue;
      final oldKey = k.substring('fullcache_meta_'.length);
      if (oldKey == newKey) continue;
      final meta = _fullCacheMeta(oldKey);
      if ('${meta?['source'] ?? ''}' != s.id) continue;
      final oldFile = File('${dir.path}/catalog_$oldKey.gz');
      if (await oldFile.exists()) {
        await oldFile.rename(dest.path);
        final m = Map<String, dynamic>.from(meta ?? {});
        m['owner'] = 'local';
        m['source'] = s.id;
        _saveFullCacheMeta(newKey, m);
        prefs.remove(k);
      }
      return;
    }
  } catch (_) {}
}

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
        for (final e in entries.take(600)) {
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
          .where((t) =>
              t.isNotEmpty && t != 'tmdb' && t != 'tmdb2' && t != 'tmdb3')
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
      // teto de 600 títulos: remove os mais antigos
      if (_map.length > 600) {
        final keys = _map.keys.toList()
          ..sort((a, b) => _map[a]!.ts.compareTo(_map[b]!.ts));
        for (final k in keys.take(_map.length - 600)) {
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
  var matchIsSeries = isSeries;
  // Melhor resultado com correspondência confiável, ou null.
  // Sem casamento confiável, não usa arte de outro título: o card
  // mantém o pôster da lista/outra lista.
  Map? pickBest(List results, String wantTitle, {bool requireYear = false}) {
    final want = seriesKey(wantTitle);
    if (want.isEmpty) return null;
    Map? best;
    var bestScore = -1.0;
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
    if (requireYear && year.isNotEmpty && !bestDate.startsWith(year)) {
      return null;
    }
    return best;
  }

  Map? best;
  // IMDb ID do catálogo manda: /find/{tt...} oficial do TMDb.
  // ID exato dispensa casamento de título (tradução pode diferir).
  final imdbId = it.catalogImdbId;
  if (imdbId.isNotEmpty) {
    final found = await _tmdbGet(key, '/3/find/$imdbId', {
      'external_source': 'imdb_id',
      'language': 'pt-BR',
    });
    final results =
        (found?[isSeries ? 'tv_results' : 'movie_results'] as List?) ??
            const [];
    if (results.isNotEmpty && results.first is Map) {
      best = results.first as Map;
    } else {
      // tipo classificado errado na lista: tenta o outro lado
      final other =
          (found?[isSeries ? 'movie_results' : 'tv_results'] as List?) ??
              const [];
      if (other.isNotEmpty && other.first is Map) {
        best = other.first as Map;
        matchIsSeries = !isSeries;
      }
    }
  }
  if (best == null) {
    // Novas tentativas quando a primeira não casa: sem filtro de
    // ano (ano da lista às vezes é do lançamento local), título
    // curto antes de ":"/"-" (subtítulo atrapalha) e, por último,
    // o outro tipo (filme classificado como série e vice-versa).
    final shortTitle = title.split(RegExp(r'\s*[:\-]\s+')).first.trim();
    final attempts = <(String, String, bool, bool)>[
      (title, year, isSeries, false),
      if (year.isNotEmpty) (title, '', isSeries, false),
      // título curto e outro tipo só com ano p/ confirmar: sem ano,
      // capa de outro título com nome parecido é risco real
      if (shortTitle.length >= 3 && shortTitle != title && year.isNotEmpty)
        (shortTitle, year, isSeries, true),
      if (year.isNotEmpty) (title, year, !isSeries, true),
    ];
    final seenAttempts = <String>{};
    for (final (query, queryYear, asSeries, requireYear) in attempts) {
      if (!seenAttempts.add('$query|$queryYear|$asSeries')) continue;
      final search =
          await _tmdbGet(key, '/3/search/${asSeries ? 'tv' : 'movie'}', {
        'query': query,
        'language': 'pt-BR',
        if (queryYear.isNotEmpty)
          (asSeries ? 'first_air_date_year' : 'year'): queryYear,
      });
      final results = (search?['results'] as List?) ?? const [];
      best = pickBest(results, query, requireYear: requireYear);
      if (best != null) {
        matchIsSeries = asSeries;
        break;
      }
    }
  }
  if (best == null) return null;
  final id = best['id'];
  final append = [
    'credits',
    'images',
    'external_ids',
    if (isSeries && matchIsSeries && it.season > 0) 'season/${it.season}',
  ].join(',');
  final details =
      await _tmdbGet(key, '/3/${matchIsSeries ? 'tv' : 'movie'}/$id', {
    'language': 'pt-BR',
    'append_to_response': append,
    'include_image_language': 'pt,null,en',
  });
  final d = details ?? best;
  final meta = MetaInfo(found: true, source: 'TMDb');
  meta.tmdbId = (d['id'] as num?)?.toInt() ?? (id as num?)?.toInt() ?? 0;
  meta.tmdbType = matchIsSeries ? 'tv' : 'movie';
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
  if (isSeries && matchIsSeries && it.season > 0) {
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
        final missingSource = (tmdbKey.isNotEmpty &&
                (!cached.tried.contains('tmdb2') ||
                    (!cached.meta.hasTmdbArtwork &&
                        !cached.tried.contains('tmdb3')))) ||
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
        // forceTmdb é só abertura de detalhe/troca de chave. Quem
        // ficou sem arte TMDB ganha UMA nova rodada (tmdb3) com as
        // tentativas novas de título/ano/tipo; depois disso, só
        // troca de chave ou detalhe forçam de novo.
        if (!tried.contains('tmdb2') ||
            (!meta.hasTmdbArtwork && !tried.contains('tmdb3'))) {
          tried.add('tmdb2');
          tried.add('tmdb3');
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

      // TVmaze/OMDb podem ter descoberto o IMDb ID: com ele o TMDB
      // casa pelo ID exato e a capa aparece mesmo sem casamento de
      // título. Só quando ainda falta arte TMDB.
      if (tmdbKey.isNotEmpty &&
          !meta.hasTmdbArtwork &&
          meta.imdbId.isNotEmpty &&
          it.catalogImdbId.isEmpty) {
        final r = await _fetchTmdb(
            tmdbKey, it.withArtwork(imdbId: meta.imdbId), title, year);
        if (r != null) _mergeMeta(meta, r.$1, preferTmdbArtwork: true);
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
      final last0 = _lastQueuedAt[it.contentId];
      if (last0 != null &&
          now.difference(last0) < const Duration(minutes: 10)) {
        continue; // cooldown: nem consulta metadado de novo
      }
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

  static void clearPending() {
    _queue.clear();
    _queued.clear();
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
      if (seen.add(it.cardKey)) out.add(it);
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
  r'\b(?:HD|FHD|UHD|4K|1080p|720p|480p|LEG|LEGENDADOS?|LEGENDADAS?|DUB|DUBLADOS?|DUBLADAS?|DUAL(?:\s+(?:AUDIO|ÁUDIO))?|COMPLETA?|TEMPORADA\s*\d+)\b',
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

/// Rótulo certo do episódio em todas as séries/temporadas:
/// "Temporada 1 · Episódio 1" (antes repetia "Episódio 1 — Episódio 1").
/// Nome real do episódio entra depois, sem duplicar quando o nome é
/// só "Episódio N"/"Episode N" ou o próprio nome da série.
String episodeLabel(Item ep) {
  if (ep.episode <= 0) return cleanEpisodeTitle(ep);
  final season = ep.season > 0 ? ep.season : 1;
  final base = 'Temporada $season · Episódio ${ep.episode}';
  var title = cleanEpisodeTitle(ep).trim();
  // tira prefixo temporada/episódio que a lista embutiu no nome
  title = title
      .replaceFirst(
        RegExp(
          r'^(temporada|season)\s*\d+\s*[·\-–—:|]?\s*'
          r'(epis[oó]dio|episode|ep)\s*\d+\s*[·\-–—:|]?\s*',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  final norm = seriesKey(title);
  final generic = RegExp(
    r'^(episodio|episode|ep|capitulo|parte) \d+$',
  ).hasMatch(norm);
  if (title.isEmpty || generic || norm == seriesKey(ep.series)) return base;
  return '$base — $title';
}

final _digitRe = RegExp(r'\d');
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
      final m = name.contains(_digitRe)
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

/// Parse + catálogo no MESMO isolate: antes os ~293 mil itens
/// voltavam p/ a UI e eram copiados de novo p/ outro isolate só
/// p/ montar o catálogo — duas cópias gigantes do grafo no Lite.
Future<Catalog> parseM3uFileCatalog(String path) async =>
    buildCatalog(await parseM3uFile(path));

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
      if (seen.add('${c['stream_id']}|${c['category_id']}'))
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
      if (seen.add('${c['series_id']}|${c['category_id']}'))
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
      if (seen.add('${c['stream_id']}|${c['category_id']}'))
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
typedef XtreamResult = ({
  Catalog catalog,
  Set<Kind> failed,
  bool categoriesFailed
});

typedef _XtreamAllArgs = ({
  List<List<int>?> bodies,
  List<Map<String, String>> cats,
  String base,
  String user,
  String pwd,
});

/// Parse dos 3 tipos + catálogo num isolate só (antes: 3 isolates
/// sequenciais, cada um copiando itens de volta p/ a UI, e depois
/// outro isolate copiando tudo p/ montar o catálogo).
XtreamResult _parseXtreamAll(_XtreamAllArgs a) {
  final failed = <Kind>{};
  final parts = <List<Item>>[];
  const kinds = [Kind.movie, Kind.series, Kind.live];
  for (var i = 0; i < 3; i++) {
    final body = a.bodies[i];
    if (body == null) {
      failed.add(kinds[i]);
      parts.add(const []);
      continue;
    }
    try {
      final args = (
        bytes: body,
        cats: a.cats[i],
        base: a.base,
        user: a.user,
        pwd: a.pwd
      );
      parts.add(i == 0
          ? _parseXtreamVod(args)
          : (i == 1 ? _parseXtreamSeries(args) : _parseXtreamLive(args)));
    } catch (_) {
      failed.add(kinds[i]);
      parts.add(const []);
    }
  }
  return (
    catalog: buildCatalog([...parts[0], ...parts[1], ...parts[2]]),
    failed: failed,
    categoriesFailed: false,
  );
}

Future<XtreamResult> loadXtream(Source s, String pwd) async {
  final base = xtreamBase(s);
  var categoriesFailed = false;
  Future<Map<String, String>> cats(String action) async {
    // Categoria que falha 1x tenta de novo: sem isso os itens caíam
    // nos grupos genéricos e o catálogo era dado como completo.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final data = await xtreamApi(
            s, pwd, action, const {}, const Duration(seconds: 20));
        return {
          for (final c in data as List)
            '${c['category_id']}': '${c['category_name'] ?? 'Sem categoria'}',
        };
      } catch (_) {
        if (attempt == 1) categoriesFailed = true;
      }
    }
    return {};
  }

  Future<List<int>?> raw(String action) async {
    try {
      return await xtreamApiRaw(s, pwd, action);
    } catch (_) {
      return null;
    }
  }

  // Categorias e streams em paralelo: baixar um tipo por vez
  // somava os três tempos de rede do servidor. Se algum falhar no
  // paralelo (limite de conexões do painel), tenta de novo
  // sequencial antes de marcar o tipo como falho.
  const actions = ['get_vod_streams', 'get_series', 'get_live_streams'];
  final catListFuture = Future.wait([
    cats('get_vod_categories'),
    cats('get_series_categories'),
    cats('get_live_categories'),
  ]);
  final bodies = await Future.wait([for (final a in actions) raw(a)]);
  for (var i = 0; i < 3; i++) {
    bodies[i] ??= await raw(actions[i]);
  }
  final catList = await catListFuture;
  final result = await compute(
    _parseXtreamAll,
    (bodies: bodies, cats: catList, base: base, user: s.user, pwd: pwd),
  );
  if (result.catalog.allItems.isEmpty) {
    throw 'o servidor não respondeu ou a lista veio vazia. '
        'Confira servidor, usuário e senha e tente de novo.';
  }
  return (
    catalog: result.catalog,
    failed: result.failed,
    categoriesFailed: categoriesFailed,
  );
}

/// Temporada declarada no cadastro da série ("Nome - Temporada 2",
/// "Season 2", "S02"): painel que separa temporada em series_id
/// próprio anuncia assim qual temporada aquela entrada guarda.
int? seasonMarkerOf(Item it) {
  if (it.season > 0) return it.season;
  final t = '${it.name} ${it.group}';
  final m = RegExp(
    r'(?:temporada|season)\s*(\d{1,2})\b|\bS(\d{1,2})(?:\s*E\d|\b)',
    caseSensitive: false,
  ).firstMatch(t);
  if (m == null) return null;
  return int.tryParse(m.group(1) ?? m.group(2) ?? '');
}

int _intOf(dynamic v) =>
    v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim()) ?? 0;

/// Episódios de uma série Xtream, tolerante às variantes de painel:
/// episodes como mapa temporada->lista, lista solta (temporada no
/// episódio ou no título S02E03), lista de temporadas com episodes
/// dentro, chave "season_2"/"Temporada 2", campos id/stream_id,
/// episode_num/episode, info ausente ou não-mapa. Antes, qualquer
/// variante fora do mapa simples caía em temporada 0 e a deduplicação
/// por episódio descartava as temporadas seguintes.
Future<List<Item>> loadXtreamEpisodes(Source s, String pwd, Item show) async {
  final base = xtreamBase(s);
  final data = await xtreamApi(s, pwd, 'get_series_info', {
    'series_id': show.xtreamSeriesId,
  });
  final out = <Item>[];
  if (data is! Map) return out;
  final showInfo = data['info'] is Map ? data['info'] as Map : const {};
  final showLogo = '${showInfo['cover'] ?? showInfo['movie_image'] ?? ''}';

  void addEpisode(Map ep, int inheritedSeason) {
    final id = '${ep['id'] ?? ep['stream_id'] ?? ''}'.trim();
    if (id.isEmpty || id == 'null') return;
    final title = '${ep['title'] ?? ep['name'] ?? ''}'.trim();
    var season =
        _intOf(ep['season'] ?? ep['season_num'] ?? ep['season_number']);
    if (season <= 0) season = inheritedSeason;
    var episode =
        _intOf(ep['episode_num'] ?? ep['episode'] ?? ep['ep_num'] ?? ep['num']);
    final sx = RegExp(r'\bS(\d{1,2})[\s._-]*E(\d{1,3})\b', caseSensitive: false)
        .firstMatch(title);
    if (sx != null) {
      if (season <= 0) season = int.parse(sx.group(1)!);
      if (episode <= 0) episode = int.parse(sx.group(2)!);
    }
    if (episode <= 0) {
      final em = RegExp(r'(?:epis[oó]dio|episode|ep|cap[ií]tulo)\s*(\d{1,3})',
              caseSensitive: false)
          .firstMatch(title);
      if (em != null) episode = int.parse(em.group(1)!);
    }
    final info = ep['info'] is Map ? ep['info'] as Map : const {};
    final ext =
        '${ep['container_extension'] ?? ep['extension'] ?? 'mp4'}'.trim();
    out.add(
      Item(
        name: title.isEmpty ? 'Episódio $episode' : title,
        // Áudio da entrada da série (dublado/legendado) vai no
        // grupo do episódio: cleanSeriesName apaga o marcador do
        // nome e o episódio nascia "áudio não informado" dos dois
        // lados — dublado e legendado se misturavam no Continuar.
        group: audioLabelOf(show) == 'Áudio não informado'
            ? show.group
            : '${show.group} • ${audioLabelOf(show)}',
        url: '$base/series/${s.user}/$pwd/$id.${ext.isEmpty ? 'mp4' : ext}',
        logo: '${info['movie_image'] ?? info['cover'] ?? ''}'.isNotEmpty
            ? '${info['movie_image'] ?? info['cover']}'
            : (show.logo.isNotEmpty ? show.logo : showLogo),
        kind: Kind.series,
        series: cleanSeriesName(show.name),
        season: season,
        episode: episode,
        plot: '${info['plot'] ?? ''}',
        sourceId: show.sourceId,
      ),
    );
  }

  void collect(dynamic node, int inheritedSeason) {
    if (node is Map) {
      // episódio solto tem id; temporada-objeto tem episodes dentro
      final inner = node['episodes'];
      if (inner != null && node['id'] == null && node['stream_id'] == null) {
        var season = _intOf(
            node['season_number'] ?? node['season_num'] ?? node['season']);
        if (season <= 0) {
          final named = RegExp(r'(\d{1,2})')
              .firstMatch('${node['name'] ?? node['title'] ?? ''}');
          season = named == null ? inheritedSeason : int.parse(named.group(1)!);
        }
        collect(inner, season);
        return;
      }
      if (node['id'] != null || node['stream_id'] != null) {
        addEpisode(node, inheritedSeason);
        return;
      }
      // mapa temporada -> lista (chave "1", "season_2", "Temporada 3")
      node.forEach((key, value) {
        final km = RegExp(r'(\d{1,2})').firstMatch('$key');
        collect(value, km == null ? inheritedSeason : int.parse(km.group(1)!));
      });
    } else if (node is List) {
      for (final e in node) {
        collect(e, inheritedSeason);
      }
    }
  }

  collect(data['episodes'], 0);
  if (out.isEmpty) collect(data['seasons'], 0);
  // Entrada de temporada separada: o painel devolve os episódios
  // como temporada 1 (ou 0) dentro do cadastro da Temporada N.
  // Remapeia p/ a temporada declarada, senão todas colidem na 1.
  final declared = seasonMarkerOf(show);
  if (declared != null && declared > 1 && out.isNotEmpty) {
    final returned = out.map((e) => e.season).toSet();
    if (returned.every((v) => v <= 1)) {
      for (var i = 0; i < out.length; i++) {
        final e = out[i];
        out[i] = Item(
          name: e.name,
          group: e.group,
          url: e.url,
          logo: e.logo,
          kind: e.kind,
          series: e.series,
          season: declared,
          episode: e.episode,
          plot: e.plot,
          rating: e.rating,
          sourceId: e.sourceId,
        );
      }
    }
  }
  out.sort(
    (a, b) => a.season != b.season
        ? a.season.compareTo(b.season)
        : a.episode.compareTo(b.episode),
  );
  return out;
}

/// Todos os episódios da série, reunindo as temporadas mesmo quando
/// o painel cadastra cada temporada como uma série separada (um
/// series_id por temporada) ou distribui entre listas ativas.
/// Também soma episódios M3U já agrupados no catálogo. Deduplica
/// por temporada x episódio preferindo a entrada aberta.
Future<List<Item>> loadSeriesEpisodesMerged(Item it) async {
  final titleKey = seriesKey(it.series.isNotEmpty ? it.series : it.name);
  final catalog = AppState.catalog;
  final merged = <Item>[];
  // Só a versão aberta (dublado continua dublado, legendado
  // continua legendado): episódio da outra versão não entra,
  // nem misturado nem como troca no player. O mesmo episódio
  // na outra lista (mesmo áudio) vira servidor dentro do item.
  bool sameVersion(Item e) =>
      it.audioLabel == 'Áudio não informado' || e.audioLabel == it.audioLabel;
  final epVersions = <String, List<Item>>{};
  void addAll(List<Item> eps) {
    for (final e in eps) {
      if (!sameVersion(e)) continue;
      if (e.episode > 0) {
        final list = epVersions['${e.season}x${e.episode}'] ??= [];
        if (!list.any((x) => x.key == e.key)) list.add(e);
      } else if (!merged.any((x) => x.key == e.key)) {
        merged.add(e);
      }
    }
  }

  String yearOf(Item e) => _yearAnyRe.firstMatch(e.name)?.group(0) ?? '';

  // irmãs Xtream: mesmo título limpo, mesmo ano (quando
  // informado) e MESMA versão (dublado/legendado/dual) —
  // temporadas separadas e a mesma série na outra lista;
  // a aberta primeiro. A outra versão é outro card.
  final siblings = <Item>[
    if (it.xtreamSeriesId.isNotEmpty) it,
    for (final e in catalog?.seriesEntriesByTitle[titleKey] ?? const <Item>[])
      if (!(e.xtreamSeriesId == it.xtreamSeriesId &&
              e.sourceId == it.sourceId) &&
          sameVersion(e) &&
          (yearOf(e).isEmpty || yearOf(it).isEmpty || yearOf(e) == yearOf(it)))
        e,
  ].take(24).toList();

  Object? primaryError;
  final pwdBySource = <String, Future<String>>{};
  Future<void> fetchSibling(Item show, {required bool primary}) async {
    final src = AppState.sourceForItem(show);
    if (src == null || src.type != 'xtream') return;
    try {
      final pwd = await (pwdBySource[src.id] ??= sourcePassword(src));
      addAll(await loadXtreamEpisodes(src, pwd, show));
    } catch (e) {
      if (primary) primaryError = e;
      // irmã que falhou não derruba as temporadas que vieram
    }
  }

  if (siblings.isNotEmpty) {
    await fetchSibling(siblings.first, primary: true);
    // demais em lotes pequenos: painel limita conexões simultâneas
    for (var i = 1; i < siblings.length; i += 4) {
      await Future.wait([
        for (final show in siblings.skip(i).take(4))
          fetchSibling(show, primary: false),
      ]);
    }
  }
  // episódios M3U do catálogo completam o que o Xtream não trouxe
  // (desmonta as cópias de servidor p/ reunir com Xtream;
  // addAll filtra a outra versão)
  addAll([
    for (final e in catalog?.episodesBySeries[titleKey] ?? const <Item>[])
      ...e.allVersions,
  ]);
  for (final g in epVersions.values) {
    final multiSource =
        g.map((e) => e.sourceId).where((x) => x.isNotEmpty).toSet().length > 1;
    if (multiSource) {
      merged.add(_groupVersions(g));
    } else {
      merged.addAll(g);
    }
  }
  if (merged.isEmpty && primaryError != null) throw primaryError!;
  merged.sort(
    (a, b) => a.season != b.season
        ? a.season.compareTo(b.season)
        : a.episode.compareTo(b.episode),
  );
  return merged;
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
          ...AppState.epg,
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
    AppState.epg = {...AppState.epg, ...parsed};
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
    this.categoryRows, [
    this.cacheSubset = const [],
    this.seriesEntriesByTitle = const {},
  ]);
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
  // (título, itens da fileira, tipo, categoria, total da categoria)
  // TODAS as categorias da lista (filmes, séries e ao vivo), p/
  // fileiras da Home com "Ver tudo" abrindo a categoria inteira.
  final List<(String, List<Item>, Kind, String, int)> categoryRows;
  // Cache enxuto de abertura, escolhido no isolate do catálogo
  // (antes a UI varria a lista inteira p/ montar o subconjunto).
  final List<Item> cacheSubset;
  // Entradas Xtream de série por título limpo: painel que cadastra
  // cada temporada como uma série separada ("Nome - Temporada 1",
  // "Nome - Temporada 2", cada uma com seu series_id) mantém aqui
  // TODAS as irmãs, p/ a tela de detalhes reunir as temporadas.
  final Map<String, List<Item>> seriesEntriesByTitle;

  List<Item> ofKind(Kind? kind) => switch (kind) {
        Kind.live => live,
        Kind.movie => movies,
        Kind.series => series,
        null => searchPool,
      };
}

/// Agrupa cópias do mesmo título/episódio/canal e do MESMO
/// áudio vindas de listas diferentes num item só, com todas
/// as cópias em [Item.variants] — nenhum servidor é cortado
/// do catálogo; a troca é no player (Servidor). Dublado e
/// legendado nunca entram no mesmo grupo: são cards separados.
Item _groupVersions(List<Item> group) {
  final seenKeys = <String>{};
  group = [
    for (final e in group)
      if (seenKeys.add(e.key)) e,
  ];
  if (group.length < 2) return group.first;
  final versions = group;
  var rep = versions.first;
  // capa boa de qualquer cópia fica no card agrupado
  for (final v in versions.skip(1)) {
    rep = rep.withArtwork(
      logo: isBadArtworkUrl(rep.logo, backdrop: false) &&
              !isBadArtworkUrl(v.logo, backdrop: false)
          ? v.logo
          : null,
      backdrop: isBadArtworkUrl(rep.backdrop, backdrop: true) &&
              !isBadArtworkUrl(v.backdrop, backdrop: true)
          ? v.backdrop
          : null,
      plot: rep.plot.isEmpty && v.plot.isNotEmpty ? v.plot : null,
      rating: rep.rating.isEmpty && v.rating.isNotEmpty ? v.rating : null,
      imdbId: rep.catalogImdbId.isEmpty && v.catalogImdbId.isNotEmpty
          ? v.catalogImdbId
          : null,
    );
  }
  return rep.withVariants(versions);
}

/// Nome da lista dona do item p/ o seletor de servidor: só o
/// nome que ele deu (ou o nome no painel), nunca URL/credencial.
String sourceNameOf(Item it) {
  for (final s in loadSources()) {
    if (s.id == it.sourceId) return s.name;
  }
  for (final s in RemoteAccount.remoteSources) {
    if (s.id == it.sourceId) return s.name;
  }
  return it.sourceId.startsWith('remote_') ? 'Lista do painel' : 'Outra lista';
}

Catalog buildCatalog(List<Item> items) {
  final liveRaw = <Item>[], moviesRaw = <Item>[], seriesRaw = <Item>[];
  final byKey = <String, Item>{};
  final byContentId = <String, Item>{};
  for (final i in items) {
    byKey.putIfAbsent(i.key, () => i);
    byContentId.putIfAbsent(i.contentId, () => i);
    switch (i.kind) {
      case Kind.live:
        liveRaw.add(i);
      case Kind.movie:
        moviesRaw.add(i);
      case Kind.series:
        seriesRaw.add(i);
    }
  }
  // Canais duplicados (mesmo nome repetido na lista, ex.: várias
  // entradas do mesmo canal): um card só, preferindo a entrada
  // com logo. Ordem da lista preservada.
  final live = <Item>[];
  final liveGroups = <String, List<Item>>{};
  final liveOrder = <String>[];
  for (final i in liveRaw) {
    final k = seriesKey(i.name);
    if (k.isEmpty) {
      live.add(i);
      continue;
    }
    if (!liveGroups.containsKey(k)) liveOrder.add(k);
    (liveGroups[k] ??= []).add(i);
  }
  for (final k in liveOrder) {
    final g = liveGroups[k]!;
    final multiSource =
        g.map((e) => e.sourceId).where((s) => s.isNotEmpty).toSet().length > 1;
    if (multiSource) {
      // mesmo canal nas duas listas: um card, troca de servidor
      // no player quando o sinal falhar
      live.add(_groupVersions(g));
    } else {
      // duplicata na mesma lista: um card, preferindo com logo
      var best = g.first;
      for (final i in g.skip(1)) {
        if (best.logo.isEmpty && i.logo.isNotEmpty) best = i;
      }
      live.add(best);
    }
  }
  // Filmes: dublado/legendado/dual do mesmo título+ano são
  // cards SEPARADOS (sem troca de versão). Só o mesmo filme,
  // mesmo áudio, vindo de outra lista vira um card com
  // servidores. Título diferente não mistura.
  final movies = <Item>[];
  final movieGroups = <String, List<Item>>{};
  final movieOrder = <String>[];
  // Agrupa por título sem ano e separa só quando os dois lados
  // informam anos diferentes: "Filme (2024) Dublado" e "Filme
  // Legendado" são o mesmo título; remake de outro ano, não.
  String movieTitleKey(Item i) {
    final base = seriesKey(i.name);
    final year = _yearAnyRe.firstMatch(i.name)?.group(0) ?? '';
    if (year.isEmpty) return base;
    return base
        .replaceAll(RegExp('\\b$year\\b'), ' ')
        .replaceAll(_spaceRe, ' ')
        .trim();
  }

  for (final i in moviesRaw) {
    final k = movieTitleKey(i);
    if (!movieGroups.containsKey(k)) movieOrder.add(k);
    (movieGroups[k] ??= []).add(i);
  }
  for (final k in movieOrder) {
    final all = movieGroups[k]!;
    final years = <String>{
      for (final e in all)
        if ((_yearAnyRe.firstMatch(e.name)?.group(0) ?? '').isNotEmpty)
          _yearAnyRe.firstMatch(e.name)!.group(0)!,
    };
    final subgroups = <List<Item>>[
      if (years.length <= 1)
        all
      else ...[
        for (final y in years)
          [
            for (final e in all)
              if ((_yearAnyRe.firstMatch(e.name)?.group(0) ?? '') == y) e,
          ],
        [
          for (final e in all)
            if ((_yearAnyRe.firstMatch(e.name)?.group(0) ?? '').isEmpty) e,
        ],
      ],
    ];
    for (final g in subgroups) {
      if (g.isEmpty) continue;
      // separa por versão: dublado num card, legendado noutro,
      // dual noutro; dentro da mesma versão, outra lista vira
      // servidor do mesmo card
      final byAudio = <String, List<Item>>{};
      final audioOrder = <String>[];
      for (final e in g) {
        if (!byAudio.containsKey(e.audioLabel)) audioOrder.add(e.audioLabel);
        (byAudio[e.audioLabel] ??= []).add(e);
      }
      for (final audio in audioOrder) {
        final same = byAudio[audio]!;
        final flat = [for (final e in same) ...e.allVersions];
        final multiSource = flat
                .map((e) => e.sourceId)
                .where((s) => s.isNotEmpty)
                .toSet()
                .length >
            1;
        if (multiSource) {
          movies.add(_groupVersions(flat));
        } else {
          // mesmo stream em duas categorias (ex.: Dublados e
          // Netflix): um card só, presente nas duas categorias
          // via variantes; título/áudio diferentes nunca colapsam
          final byCard = <String, Item>{};
          final cardOrder = <String>[];
          for (final e in same) {
            final cur = byCard[e.key];
            if (cur == null) {
              byCard[e.key] = e;
              cardOrder.add(e.key);
            } else if (cur.group != e.group &&
                !cur.allVersions.any((v) => v.group == e.group)) {
              byCard[e.key] = cur.withVariants([...cur.allVersions, e]);
            }
          }
          movies.addAll([for (final k in cardOrder) byCard[k]!]);
        }
      }
    }
  }
  // Séries: card único por série E por versão (dedupeSeries);
  // dublado e legendado são cards separados. Só a mesma série,
  // mesma versão, vinda de outra lista vira um card com
  // servidores.
  final seriesCards = dedupeSeries(seriesRaw);
  final series = <Item>[];
  final seriesGroups = <String, List<Item>>{};
  final seriesOrder = <String>[];
  String seriesGroupKey(Item i) {
    final title = seriesKey(i.series.isNotEmpty ? i.series : i.name);
    final year = _yearAnyRe.firstMatch(i.name)?.group(0) ?? '';
    return '$title|$year|${i.audioLabel}';
  }

  for (final i in seriesCards) {
    final k = seriesGroupKey(i);
    if (!seriesGroups.containsKey(k)) seriesOrder.add(k);
    (seriesGroups[k] ??= []).add(i);
  }
  for (final k in seriesOrder) {
    final g = seriesGroups[k]!;
    final multiSource =
        g.map((e) => e.sourceId).where((s) => s.isNotEmpty).toSet().length > 1;
    if (g.length == 1 || !multiSource) {
      final seenCards = <String>{};
      series.addAll([
        for (final e in g)
          if (seenCards.add(e.cardKey)) e,
      ]);
    } else {
      series.add(_groupVersions(g));
    }
  }
  // identidade estável aponta p/ um card do título (leitura
  // antiga); a versão exata é resolvida por áudio em
  // exactCatalogVersion — byContentId sozinho misturava
  // dublado com legendado no Continuar.
  for (final i in [...movies, ...series]) {
    if (i.variants.isNotEmpty) byContentId.putIfAbsent(i.contentId, () => i);
  }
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
      // cópia de outra lista em outra categoria: o mesmo card
      // aparece lá também, sem duplicar na mesma fileira nem
      // esvaziar a categoria
      for (final v in i.variants) {
        if (v.group == i.group) continue;
        gs.add(v.group);
        final list = groupItems['$kindIdx|${v.group}'] ??= [];
        if (!list.any((e) => e.cardKey == i.cardKey)) list.add(i);
      }
      final sug = suggested['$kindIdx|${i.group}'] ??= [];
      if (sug.length < 18) sug.add(i);
    }
    groups[e.key] = gs.toList()..sort();
  }
  groups['all'] = const [];
  // episódios por série, ordenados; dublado e legendado do
  // mesmo episódio ficam separados — só a cópia da outra
  // lista (mesmo áudio) vira servidor dentro do episódio
  final episodesBySeries = <String, List<Item>>{};
  final epGroups = <String, Map<String, List<Item>>>{};
  for (final e in seriesRaw) {
    if (e.url.isEmpty) continue;
    final k = seriesKey(e.series.isNotEmpty ? e.series : e.name);
    if (e.episode > 0) {
      ((epGroups[k] ??= {})['${e.season}x${e.episode}|${e.audioLabel}'] ??= [])
          .add(e);
    } else {
      (episodesBySeries[k] ??= []).add(e);
    }
  }
  epGroups.forEach((k, byEp) {
    final list = episodesBySeries[k] ??= [];
    for (final g in byEp.values) {
      final multiSource =
          g.map((e) => e.sourceId).where((x) => x.isNotEmpty).toSet().length >
              1;
      if (multiSource) {
        list.add(_groupVersions(g));
      } else {
        list.addAll(g);
      }
    }
  });
  for (final list in episodesBySeries.values) {
    list.sort((a, b) {
      if (a.season != b.season) return a.season.compareTo(b.season);
      if (a.episode != b.episode) return a.episode.compareTo(b.episode);
      return a.audioLabel.compareTo(b.audioLabel);
    });
  }
  final searchPool = [...series, ...movies];
  final byTitle = <String, List<Item>>{};
  for (final i in searchPool) {
    final t = seriesKey(i.series.isNotEmpty ? i.series : i.name);
    if (t.isEmpty) continue;
    final list = byTitle[t] ??= [];
    if (list.length < 12) list.add(i);
  }
  // "Em alta" sem API: nota da lista, capa e ano recente no nome.
  // Com chave TMDB, a Home mistura a popularidade já em cache.
  double trendScore(Item i) {
    var sc = (_parseRatingValue(i.rating, fromList: true) ?? 0) * 10;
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
    final r = _parseRatingValue(i.rating, fromList: true) ?? 0;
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
      if ((genreSeen[title] ??= {}).add(i.cardKey)) {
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
      if (test(i) && seen.add(i.cardKey)) list.add(i);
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

  // TODAS as categorias da lista viram fileiras da Home (pedido
  // do Fábio): Netflix, HBO, Prime Video, Fantasia, Família,
  // Aventura e qualquer outra que a lista tiver. Fileira leva só
  // 12 itens (leve no Lite); "Ver tudo" abre a categoria inteira.
  // Prioridade: categorias conhecidas primeiro, depois filmes,
  // séries e ao vivo, maiores primeiro dentro de cada tipo.
  const priorityWords = [
    'melhores',
    'classicos',
    'netflix',
    'hbo',
    'prime video',
    'amazon',
    'disney',
    'apple',
    'paramount',
    'star',
    'globoplay',
    'lancamentos',
    'novidades',
    'fantasia',
    'familia',
    'aventura',
  ];
  int catPriority(String norm) {
    for (var i = 0; i < priorityWords.length; i++) {
      if (norm.contains(priorityWords[i])) return i;
    }
    return priorityWords.length;
  }

  final rawCats = <(String, List<Item>, Kind, String, int)>[];
  final titleKinds = <String, Set<int>>{};
  for (final e in groupItems.entries) {
    if (e.key.startsWith('all|')) continue;
    final sep = e.key.indexOf('|');
    final kindIdx = int.tryParse(e.key.substring(0, sep)) ?? -1;
    if (kindIdx < 0 || kindIdx >= Kind.values.length) continue;
    final title = e.key.substring(sep + 1).trim();
    if (title.isEmpty || e.value.length < 2) continue;
    final norm = seriesKey(title);
    if (const {'filmes', 'series', 'filme', 'serie', 'vod', 'sem categoria'}
        .contains(norm)) {
      continue;
    }
    (titleKinds[norm] ??= {}).add(kindIdx);
    rawCats.add((
      title,
      e.value.take(12).toList(),
      Kind.values[kindIdx],
      title,
      e.value.length,
    ));
  }
  String kindSuffix(Kind k) => switch (k) {
        Kind.movie => 'Filmes',
        Kind.series => 'Séries',
        Kind.live => 'Ao vivo',
      };
  final categoryRows = <(String, List<Item>, Kind, String, int)>[
    for (final c in rawCats)
      (
        (titleKinds[seriesKey(c.$4)]?.length ?? 0) > 1
            ? '${c.$1} • ${kindSuffix(c.$3)}'
            : c.$1,
        c.$2,
        c.$3,
        c.$4,
        c.$5,
      ),
  ]..sort((a, b) {
      final pa = catPriority(seriesKey(a.$4));
      final pb = catPriority(seriesKey(b.$4));
      if (pa != pb) return pa.compareTo(pb);
      // filmes, depois séries, depois ao vivo
      int kindOrder(Kind k) => switch (k) {
            Kind.movie => 0,
            Kind.series => 1,
            Kind.live => 2,
          };
      final ka = kindOrder(a.$3), kb = kindOrder(b.$3);
      if (ka != kb) return ka.compareTo(kb);
      final bySize = b.$5.compareTo(a.$5);
      return bySize != 0 ? bySize : a.$1.compareTo(b.$1);
    });

  final seasonal = _seasonalForCatalog(searchPool, episodesBySeries);
  // Cache de abertura intercalado por categoria (600/900/900):
  // pegar só os primeiros escondia categorias inteiras.
  List<Item> cachePick(List<Item> src, int cap) {
    final byGroup = <String, List<Item>>{};
    for (final i in src) {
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
    ...cachePick(liveRaw, 600),
    ...cachePick(moviesRaw, 900),
    ...cachePick(seriesRaw, 900),
  ];
  final seriesEntriesByTitle = <String, List<Item>>{};
  for (final i in seriesRaw) {
    if (i.xtreamSeriesId.isEmpty || i.url.isNotEmpty) continue;
    final k = seriesKey(i.series.isNotEmpty ? i.series : i.name);
    if (k.isEmpty) continue;
    final list = seriesEntriesByTitle[k] ??= [];
    if (list.length < 32 &&
        !list.any((e) =>
            e.xtreamSeriesId == i.xtreamSeriesId &&
            e.sourceId == i.sourceId &&
            e.audioLabel == i.audioLabel &&
            e.group == i.group)) {
      list.add(i);
    }
  }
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
    cacheSubset,
    seriesEntriesByTitle,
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

// ---------------- cache COMPLETO persistido ----------------
// A lista inteira (não só o cache enxuto de abertura) fica salva
// compactada num arquivo do próprio app: reabrir mostra o
// catálogo completo na hora, sem baixar/montar de novo. Em
// segundo plano o app só confere se o provedor mudou (conteúdo
// novo entra sozinho); erro de rede mantém o salvo. O arquivo é
// chaveado por conta + identidade da lista (hash do painel p/
// remota; hash do cadastro p/ local) e nunca exibe URL nem
// credencial — só hashes vão p/ nome do arquivo e metadados.
const _fullCacheMaxBytes = 120 * 1024 * 1024; // teto por lista
const _fullCacheTotalMaxBytes = 192 * 1024 * 1024; // teto no Lite
const _providerCheckInterval =
    Duration(hours: 12); // lista salva manda; novidade só 2x/dia

String _fnvHex(String input) {
  // FNV-1a 32 bits em dois canais (chave curta e estável)
  var h1 = 0x811c9dc5, h2 = 0x01000193;
  for (final c in input.codeUnits) {
    h1 = ((h1 ^ c) * 0x01000193) & 0xffffffff;
    h2 = ((h2 ^ (c + 0x9e37)) * 0x85ebca6b) & 0xffffffff;
  }
  return '${h1.toRadixString(16).padLeft(8, '0')}'
      '${h2.toRadixString(16).padLeft(8, '0')}';
}

String _fullCacheOwner(Source s) => 'local';

/// Chave do cache completo: conta + lista. Lista local editada
/// (outro link/servidor/usuário/senha) gera outra chave e não
/// reaproveita catálogo da lista antiga.
Future<String> _fullCacheKey(Source s) async {
  var identity = s.id;
  if (!s.id.startsWith('remote_')) {
    // lista migrada do painel mantém id: identidade estável
    final pwd = s.type == 'xtream' ? await sourcePassword(s) : '';
    identity = '${s.id}|${s.type}|${s.url}|${s.server}|${s.user}|$pwd';
  }
  return _fnvHex('${_fullCacheOwner(s)}|$identity');
}

Future<Directory?> _fullCacheDir() async {
  // Android: systemTemp é o cacheDir do app; ../files é o
  // diretório privado persistente (filesDir). Fora do Android
  // esse caminho pode não existir: cai p/ dentro do temp.
  for (final base in [
    '${Directory.systemTemp.parent.path}/files/cinemax_cache',
    '${Directory.systemTemp.path}/cinemax_cache',
  ]) {
    try {
      final dir = Directory(base);
      await dir.create(recursive: true);
      return dir;
    } catch (_) {}
  }
  return null;
}

Map<String, dynamic>? _fullCacheMeta(String key) {
  try {
    final raw = prefs.getString('fullcache_meta_$key');
    if (raw == null) return null;
    final j = jsonDecode(raw);
    return j is Map ? j.cast<String, dynamic>() : null;
  } catch (_) {
    return null;
  }
}

void _saveFullCacheMeta(String key, Map<String, dynamic> meta) {
  prefs.setString('fullcache_meta_$key', jsonEncode(meta));
}

/// Impressão digital do conteúdo (contagens + maior "added" +
/// hash de identidade/nome/categoria de todos os itens): é ela
/// que detecta conteúdo novo do provedor mesmo sem troca de
/// lista no painel. Em lotes com respiro p/ não travar a UI.
Future<String> catalogFingerprint(List<Item> items) async {
  var live = 0, movies = 0, series = 0, maxAdded = 0;
  var h = 0x811c9dc5;
  void mix(String v) {
    for (final c in v.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    h = ((h ^ 0x1f) * 0x01000193) & 0xffffffff;
  }

  for (var i = 0; i < items.length; i++) {
    final it = items[i];
    switch (it.kind) {
      case Kind.live:
        live++;
      case Kind.movie:
        movies++;
      case Kind.series:
        series++;
    }
    if (it.added > maxAdded) maxAdded = it.added;
    mix(it.key);
    mix(it.name);
    mix(it.group);
    mix(it.versionId);
    mix(it.logo);
    mix(it.backdrop);
    if (i % 4000 == 3999) await Future<void>.delayed(Duration.zero);
  }
  return '$live/$movies/$series/$maxAdded/'
      '${h.toRadixString(16).padLeft(8, '0')}';
}

String _cacheField(String v) => v.replaceAll(RegExp(r'[\x1f\n\r]'), ' ').trim();

Future<void>? _fullCacheSaving;

/// Salva o catálogo COMPLETO compactado, escrita atômica
/// (temporário + rename): queda no meio nunca corrompe o salvo
/// anterior. Uma gravação por vez; falha de disco é silenciosa
/// (o catálogo em memória e o cache enxuto continuam valendo).
Future<void> saveFullCatalogCache(
  Source s,
  List<Item> items,
  String fingerprint, {
  bool complete = true,
}) {
  final previous = _fullCacheSaving;
  final future = () async {
    if (previous != null) {
      try {
        await previous;
      } catch (_) {}
    }
    try {
      final dir = await _fullCacheDir();
      if (dir == null) return;
      final key = await _fullCacheKey(s);
      final tmp = File('${dir.path}/catalog_$key.tmp');
      final dest = File('${dir.path}/catalog_$key.gz');
      final sink = tmp.openWrite();
      final gz = gzip.encoder.startChunkedConversion(sink);
      void addLine(String line) => gz.add(utf8.encode('$line\n'));

      addLine('#CINEMAX1\t${jsonEncode({
            'v': 2,
            'source': s.id,
            'owner': _fullCacheOwner(s),
            'total': items.length,
            'fp': fingerprint,
          })}');
      final batch = StringBuffer();
      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        batch.writeln([
          it.kind.index,
          _cacheField(it.name),
          _cacheField(it.group),
          _cacheField(it.url),
          _cacheField(it.logo),
          _cacheField(it.series),
          it.season,
          it.episode,
          _cacheField(
              it.plot.length > 500 ? it.plot.substring(0, 500) : it.plot),
          _cacheField(it.rating),
          _cacheField(it.epgId),
          _cacheField(it.xtreamSeriesId),
          it.added,
          _cacheField(it.imdbId),
          _cacheField(it.backdrop),
        ].join('\x1f'));
        if (i % 1000 == 999 || i == items.length - 1) {
          addLine(batch.toString().trimRight());
          batch.clear();
          await Future<void>.delayed(Duration.zero);
        }
      }
      gz.close();
      await sink.flush();
      await sink.close();
      final size = await tmp.length();
      if (size > _fullCacheMaxBytes) {
        await tmp.delete().catchError((_) => tmp);
        return; // gigante demais p/ o Lite: mantém o anterior
      }
      await tmp.rename(dest.path);
      final now = DateTime.now().millisecondsSinceEpoch;
      _saveFullCacheMeta(key, {
        'cacheVersion': 2,
        'source': s.id,
        'owner': _fullCacheOwner(s),
        'fp': fingerprint,
        'total': items.length,
        'bytes': size,
        'savedAt': now,
        'checkedAt': now,
        'complete': complete,
      });
      await _pruneFullCaches(dir, keep: dest.path);
    } catch (_) {
      // sem espaço/permissão: abertura segue pelo cache enxuto
    }
  }();
  _fullCacheSaving = future;
  future.whenComplete(() {
    if (identical(_fullCacheSaving, future)) _fullCacheSaving = null;
  });
  return future;
}

/// Teto de disco: apaga caches completos mais antigos além do
/// limite total, nunca o que acabou de salvar.
Future<void> _pruneFullCaches(Directory dir, {required String keep}) async {
  try {
    final files = <File>[];
    var total = 0;
    await for (final e in dir.list()) {
      if (e is File && e.path.endsWith('.gz')) {
        files.add(e);
        total += await e.length();
      }
    }
    if (total <= _fullCacheTotalMaxBytes) return;
    final stats = <(File, DateTime, int)>[];
    for (final f in files) {
      final st = await f.stat();
      stats.add((f, st.modified, st.size));
    }
    stats.sort((a, b) => a.$2.compareTo(b.$2));
    for (final (f, _, size) in stats) {
      if (total <= _fullCacheTotalMaxBytes) break;
      if (f.path == keep) continue;
      await f.delete().catchError((_) => f);
      total -= size;
    }
  } catch (_) {}
}

/// Leitura do cache completo num isolate: descompacta em fluxo,
/// valida cabeçalho (conta+lista+total) e monta o catálogo.
Future<(Catalog, String)> _decodeFullCacheFile(
  ({String path, String sourceId, String owner}) a,
) async {
  final items = <Item>[];
  var fingerprint = '';
  var expectedTotal = -1;
  var headerOk = false;
  final lines = File(a.path)
      .openRead()
      .transform(gzip.decoder)
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (final line in lines) {
    if (!headerOk) {
      if (!line.startsWith('#CINEMAX1\t')) throw 'cache inválido';
      final meta =
          (jsonDecode(line.substring(10)) as Map).cast<String, dynamic>();
      if (meta['source'] != a.sourceId) {
        // owner legado do painel aceito
        throw 'cache de outra lista/conta';
      }
      // Cache v1 foi salvo quando dublado/legendado podiam cair
      // no mesmo card e uma versão sumia do salvo: rejeita p/
      // baixar uma vez e salvar completo com as duas versões.
      // Histórico/perfis/listas não são tocados.
      if (((meta['v'] as num?)?.toInt() ?? 1) < 2) {
        throw 'cache antigo sem as duas versões';
      }
      expectedTotal = (meta['total'] as num?)?.toInt() ?? -1;
      fingerprint = '${meta['fp'] ?? ''}';
      headerOk = true;
      continue;
    }
    if (line.isEmpty) continue;
    final f = line.split('\x1f');
    if (f.length < 15) continue;
    items.add(Item(
      kind: Kind.values[(int.tryParse(f[0]) ?? 0).clamp(0, 2)],
      name: f[1],
      group: f[2].isEmpty ? 'Sem categoria' : f[2],
      url: f[3],
      logo: f[4],
      series: f[5],
      season: int.tryParse(f[6]) ?? 0,
      episode: int.tryParse(f[7]) ?? 0,
      plot: f[8],
      rating: f[9],
      epgId: f[10],
      xtreamSeriesId: f[11],
      added: int.tryParse(f[12]) ?? 0,
      imdbId: f[13],
      backdrop: f[14],
    ));
  }
  if (!headerOk || items.isEmpty || items.length != expectedTotal) {
    throw 'cache incompleto';
  }
  return (buildCatalog(items), fingerprint);
}

/// Tenta abrir pelo catálogo completo salvo. null = não há ou
/// está corrompido (apaga e quem chama recarrega sem travar).
Future<(Catalog, bool)?> loadFullCatalogCache(Source s) async {
  try {
    final dir = await _fullCacheDir();
    if (dir == null) return null;
    final key = await _fullCacheKey(s);
    final file = File('${dir.path}/catalog_$key.gz');
    if (!await file.exists()) return null;
    if (await file.length() > _fullCacheMaxBytes) {
      await file.delete().catchError((_) => file);
      prefs.remove('fullcache_meta_$key');
      return null;
    }
    final (catalog, fingerprint) = await compute(
      _decodeFullCacheFile,
      (path: file.path, sourceId: s.id, owner: _fullCacheOwner(s)),
    ).timeout(const Duration(seconds: 180));
    final meta = _fullCacheMeta(key) ?? {};
    meta['fp'] = fingerprint;
    meta['source'] = s.id;
    meta['owner'] = _fullCacheOwner(s);
    _saveFullCacheMeta(key, meta);
    // Cache salvo com aviso menor (ex.: uma categoria falhou)
    // abre igual; 'complete' diz se ainda falta completar atrás.
    return (catalog, meta['complete'] != false);
  } on TimeoutException {
    return null; // lento não é corrompido: mantém p/ a próxima
  } catch (_) {
    try {
      final dir = await _fullCacheDir();
      final key = await _fullCacheKey(s);
      if (dir != null) {
        await File('${dir.path}/catalog_$key.gz')
            .delete()
            .catchError((_) => File('${dir.path}/catalog_$key.gz'));
      }
      prefs.remove('fullcache_meta_$key');
    } catch (_) {}
    return null;
  }
}

/// Apaga caches completos: só remotos (remoção/bloqueio/sair da
/// conta), de uma lista, ou todos. Metadados em prefs dizem a
/// que lista/conta cada arquivo pertence.
Future<void> clearFullCatalogCaches({
  bool remoteOnly = false,
  String? sourceId,
}) async {
  try {
    final dir = await _fullCacheDir();
    for (final k in prefs.getKeys().toList()) {
      if (!k.startsWith('fullcache_meta_')) continue;
      final key = k.substring('fullcache_meta_'.length);
      final meta = _fullCacheMeta(key);
      final src = '${meta?['source'] ?? ''}';
      if (remoteOnly && !src.startsWith('remote_')) continue;
      if (sourceId != null && src != sourceId) continue;
      prefs.remove(k);
      if (dir != null) {
        final f = File('${dir.path}/catalog_$key.gz');
        await f.delete().catchError((_) => f);
      }
    }
  } catch (_) {}
}

bool providerCheckDue(Source s) {
  final last = prefs.getInt('last_fetch_${s.id}') ?? 0;
  if (last <= 0) return true;
  return DateTime.now().millisecondsSinceEpoch - last >=
      _providerCheckInterval.inMilliseconds;
}

Timer? _providerCheckTimer;

/// Conferência periódica do provedor com o app aberto: conteúdo
/// novo adicionado à lista entra sozinho, sem forçar e sem
/// travar a tela. Fora do player; erro de rede mantém o salvo
/// e tenta de novo mais tarde.
void scheduleProviderCheck({Duration? delay}) {
  _providerCheckTimer?.cancel();
  if (enabledSources().isEmpty) return;
  var wait = delay;
  if (wait == null) {
    // dispara quando a conferência vence (12 h da última),
    // não a cada abertura
    final actives = enabledSources();
    final last = actives.isEmpty
        ? 0
        : actives
            .map((e) => prefs.getInt('last_fetch_${e.id}') ?? 0)
            .reduce((a, b) => a < b ? a : b);
    final elapsed = DateTime.now().millisecondsSinceEpoch - last;
    final remaining = _providerCheckInterval.inMilliseconds - elapsed;
    wait = Duration(
        milliseconds:
            remaining.clamp(60000, _providerCheckInterval.inMilliseconds));
  }
  _providerCheckTimer = Timer(wait, () async {
    if (playerPlaying.value || topRouteIsPlayer.value) {
      scheduleProviderCheck(delay: const Duration(minutes: 5));
      return;
    }
    if (!PlayerSettings.autoCatalog) {
      scheduleProviderCheck();
      return;
    }
    // Só baixa se a conferência venceu (12 h) ou o catálogo está
    // incompleto E vencido: o timer de 10 min pós-abertura não
    // pode virar download completo a cada entrada no app.
    final due = enabledSources().any(providerCheckDue);
    if (!due) {
      scheduleProviderCheck();
      return;
    }
    try {
      await loadAllEnabledSources(refresh: true, background: true);
    } catch (_) {
      // rede caiu: catálogo salvo continua, tenta de novo
      scheduleProviderCheck(delay: const Duration(minutes: 10));
      return;
    }
    scheduleProviderCheck();
  });
}

/// M3U com validadores (ETag/Last-Modified/tamanho): se o
/// servidor confirma que nada mudou, nem baixa a lista de novo.
Future<bool> _m3uUnchanged(Source s) async {
  if (s.type == 'xtream') return false;
  try {
    final raw = prefs.getString('list_validators_${s.id}');
    if (raw == null) return false;
    final saved = (jsonDecode(raw) as Map).cast<String, dynamic>();
    final etag = '${saved['etag'] ?? ''}';
    final modified = '${saved['modified'] ?? ''}';
    if (etag.isEmpty && modified.isEmpty) return false;
    final res =
        await http.head(Uri.parse(s.url)).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) return false;
    final etagNow = res.headers['etag'] ?? '';
    final modifiedNow = res.headers['last-modified'] ?? '';
    final lengthNow = res.headers['content-length'] ?? '';
    final lengthSaved = '${saved['length'] ?? ''}';
    if (etag.isNotEmpty && etagNow.isNotEmpty) {
      return etag == etagNow &&
          (lengthSaved.isEmpty ||
              lengthNow.isEmpty ||
              lengthSaved == lengthNow);
    }
    if (modified.isNotEmpty && modifiedNow.isNotEmpty) {
      return modified == modifiedNow &&
          (lengthSaved.isEmpty ||
              lengthNow.isEmpty ||
              lengthSaved == lengthNow);
    }
    return false;
  } catch (_) {
    return false;
  }
}

// ---------------- estado global simples ----------------
class AppState {
  static Profile? profile;
  static List<Item> items = [];
  static Catalog? catalog;
  static int catalogVersion = 0;
  static final catalogVersionNotifier = ValueNotifier<int>(0);
  // false quando a tela abriu pelo cache enxuto de abertura: a
  // lista completa ainda precisa baixar uma vez (senão categorias
  // ficam com poucos itens). true após download completo.
  static bool catalogComplete = false;
  static Source? source;
  // Várias listas ativas ao mesmo tempo: itens/completude por
  // lista; o catálogo exibido é a união deduplicada de todas.
  static final Map<String, List<Item>> sourceItems = {};
  static final Map<String, bool> sourceComplete = {};
  // erro da última tentativa de cada lista (nome da lista + erro
  // nosso, sem URL/credencial): lista que não carregou aparece
  // como problema nas Configurações/Home, não some em silêncio
  static final Map<String, String> sourceLoadErrors = {};
  static Map<String, List<EpgEntry>> epg = {};
  static bool loading = false;
  static String loadWarning = '';
  static String loadedSourceId = ''; // lista dona dos itens em memória
  // Validade DA LISTA (provedor), separada da validade da conta no
  // painel. null = provedor não informou (nunca inventar data).
  static DateTime? listExpiresAt;
  static bool listExpiryChecked = false;
  // Etapa atual do carregamento (baixando X MB / organizando),
  // visível na Home e nas Configurações enquanto completa.
  static final loadStageLabel = ValueNotifier<String>('');

  static String fmtCount(int n) {
    final t = '$n';
    final b = StringBuffer();
    for (var i = 0; i < t.length; i++) {
      if (i > 0 && (t.length - i) % 3 == 0) b.write('.');
      b.write(t[i]);
    }
    return b.toString();
  }

  static String get countsLabel {
    final c = catalog;
    if (c == null) return 'Nenhum conteúdo carregado ainda';
    return '${fmtCount(c.movies.length)} filmes • '
        '${fmtCount(c.series.length)} séries • '
        '${fmtCount(c.live.length)} canais';
  }

  static String get listValidityLabel {
    final d = listExpiresAt;
    if (d == null) return 'validade da lista não informada';
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    return 'lista vence em $dd/$mm/${d.year}';
  }

  static String get catalogStatusLabel => catalogComplete
      ? '$countsLabel • lista completa salva • $listValidityLabel'
      : '$countsLabel • carregando lista completa… • $listValidityLabel';

  static Future<void> setItems(List<Item> list) async {
    // Ao vivo fica separado no catálogo (aba própria), fora de
    // Filmes/Séries, busca e recomendações.
    // sem teto de itens: lista grande entra inteira. O que é limitado é
    // cache (4.000), fileiras/grades renderizadas e imagens — nunca a
    // entrada. Catálogo fora da UI, com prazo folgado p/ lista gigante.
    final built =
        await compute(buildCatalog, list).timeout(const Duration(seconds: 300));
    // Um grafo só: items aponta p/ os objetos do catálogo retornado;
    // a lista original (outro grafo de 293 mil) é liberada.
    items = built.allItems;
    catalog = built;
    catalogVersion++;
    catalogVersionNotifier.value = catalogVersion;
  }

  /// Catálogo já montado no isolate do parse: entra direto, sem
  /// copiar a lista inteira p/ outro isolate.
  static void setCatalog(Catalog built) {
    items = built.allItems;
    catalog = built;
    catalogVersion++;
    catalogVersionNotifier.value = catalogVersion;
  }

  static String get pid => profile?.id ?? 'default';

  /// Lista dona do item (Xtream: info/episódios no servidor certo
  /// mesmo com várias listas ativas).
  static Source? sourceForItem(Item it) {
    if (it.sourceId.isNotEmpty) {
      for (final remote in RemoteAccount.remoteSources) {
        if (remote.id == it.sourceId) return remote;
      }
      for (final e in loadSources()) {
        if (e.id == it.sourceId) return e;
      }
    }
    return source;
  }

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
      favs.contains(it.versionId) ||
      favs.contains(it.contentId) ||
      favs.contains(it.key);

  static void toggleFav(Item it) {
    final f = favs;
    if (isFav(it)) {
      f.remove(it.versionId);
      f.remove(it.contentId);
      f.remove(it.key);
    } else {
      f.add(it.versionId);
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

  /// Mesmo título (tipo + nome limpo + ano compatível) vindo de
  /// outra lista ativa, p/ doar capa quando a deste item falta ou
  /// está quebrada. Consulta só o índice byTitle (sem varredura).
  static List<Item> _sameTitleItems(Item it) {
    final cat = catalog;
    if (cat == null || it.kind == Kind.live) return const [];
    final out = <Item>[];
    final seen = <String>{it.key};
    for (final key in {
      seriesKey(it.series.isNotEmpty ? it.series : it.name),
      seriesKey(it.titleYear.$1),
    }) {
      for (final other in cat.byTitle[key] ?? const <Item>[]) {
        if (other.kind != it.kind || !seen.add(other.key)) continue;
        final y1 = it.titleYear.$2, y2 = other.titleYear.$2;
        if (y1.isNotEmpty && y2.isNotEmpty && y1 != y2) continue;
        out.add(other);
      }
    }
    return out;
  }

  /// Pôster 2:3 de filme/série depende da LISTA e do TMDB
  /// JUNTOS (regra reafirmada pelo Fábio): arte boa/presente
  /// da lista entra primeiro; TMDB completa/melhorando quando
  /// a lista não tem, tem arte quebrada/proporção errada (o
  /// probe descarta e cai p/ próxima candidata) ou falha.
  /// Nunca TMDB sozinho apagando a da lista: Item.logo fica
  /// preservado e sempre é candidata. Placeholder só se
  /// lista e TMDB não tiverem imagem utilizável.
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
    // 1) Lista: capa própria boa/presente primeiro; mesmo
    // título em outra lista ativa doa a capa que esta não tem
    // (ano diferente não doa).
    add(it.logo, tmdbOnly: false);
    for (final other in _sameTitleItems(it)) {
      add(other.logo, tmdbOnly: false);
    }
    // 2) TMDB completando/melhorando: pôster e alternativas
    // entram como fallback imediato se a arte da lista
    // falhar, for placeholder ou tiver proporção errada.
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
    // 3) Arte larga das duas fontes por último (contain no
    // probe), antes do placeholder.
    add(it.backdrop, tmdbOnly: false);
    for (final other in _sameTitleItems(it)) {
      add(other.backdrop, tmdbOnly: false);
    }
    add(meta?.backdrop, tmdbOnly: true);
    if (out.isEmpty) {
      // Último recurso: capa da lista mesmo fora do padrão ideal.
      // Placeholder só quando não existe imagem utilizável nenhuma.
      final raw = validCoverUrl(it.logo);
      if (raw.isNotEmpty) out.add(optimizedArtworkUrl(raw, backdrop: false));
    }
    return out;
  }

  /// Backdrop/still 16:9 também é lista + TMDB juntos: arte
  /// larga boa da lista primeiro, TMDB (backdrop/still do
  /// episódio) completando/melhorando como fallback, e
  /// pôster das duas fontes por último. Logo da lista só
  /// entra cedo se parecer arte larga, p/ não esticar pôster
  /// vertical no Hero/detalhes.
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
      // Logo normal do canal é a arte dele: entra como candidata
      // (contain no probe, sem esticar). Antes só logo com nome de
      // backdrop entrava e o card ficava no ícone genérico.
      add(it.logo, tmdbOnly: false);
      return out;
    }
    final meta = MetadataCache.forItem(it);
    // 1) Lista: backdrop próprio e de outra lista ativa.
    add(it.backdrop, tmdbOnly: false);
    if (_backdropHintRe.hasMatch(it.logo)) {
      add(it.logo, tmdbOnly: false);
    }
    for (final other in _sameTitleItems(it)) {
      add(other.backdrop, tmdbOnly: false);
      if (_backdropHintRe.hasMatch(other.logo)) {
        add(other.logo, tmdbOnly: false);
      }
    }
    // 2) TMDB completando: still do episódio, backdrop e
    // alternativas como fallback se a arte da lista falhar.
    if (it.kind == Kind.series && it.episode > 0) {
      add(meta?.episodeStills['${it.season}x${it.episode}'], tmdbOnly: true);
    }
    add(meta?.backdrop, tmdbOnly: true);
    for (final a in meta?.altBackdrops ?? const <String>[]) {
      add(a, tmdbOnly: true);
    }
    // 3) Sem arte larga em nenhuma fonte: capa da lista e
    // pôster TMDB por último (contain, sem distorcer), em
    // vez de card vazio tendo capa do título.
    add(it.logo, tmdbOnly: false);
    add(meta?.poster, tmdbOnly: true);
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

  /// Assistido por versão exata. Registro antigo (sem versão,
  /// de quando dublado/legendado se misturavam) continua
  /// valendo como estava até marcar/desmarcar de novo — aí
  /// grava só na versão tocada e o legado daquele episódio sai.
  static bool isWatched(Item it) =>
      it.kind == Kind.series &&
      (watched.contains(it.versionId) || watched.contains(it.contentId));

  /// Marca/desmarca episódio como assistido (salvo por perfil).
  /// Marcar limpa o progresso: sai do Continuar e o próximo episódio
  /// vira o ponto de retomada da série.
  static void setWatched(Item it, bool value) {
    if (it.kind != Kind.series) return;
    if (value) {
      watched.add(it.versionId);
      watched.remove(it.contentId); // legado misturado vira exato
      _progressMs['${pid}_${it.versionId}'] = (0, durationMsOf(it));
      for (final k in [_stableKey(it), _legacyKey(it)]) {
        prefs.remove('progms2_${pid}_$k');
      }
      history.remove(it.versionId);
      history.remove(it.contentId);
      history.remove(it.key);
      prefs.setStringList('hist_$pid', history);
    } else {
      watched.remove(it.versionId);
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
    // remove só esta versão do Continuar; a outra versão do
    // mesmo título/episódio fica
    history
      ..remove(it.versionId)
      ..remove(it.key);
    prefs.setStringList('hist_$pid', history);
    _progressMs.remove('${pid}_${it.versionId}');
    for (final k in [_stableKey(it), _legacyKey(it)]) {
      prefs.remove('progms2_${pid}_$k');
      prefs.remove('durms2_${pid}_$k');
    }
    prefs.remove('contitem_${pid}_${_stableKey(it)}');
    _rememberedCache.remove('${pid}_${it.versionId}');
  }

  /// Apaga TODO o histórico do Continuar assistindo deste perfil
  /// (histórico + progresso + itens lembrados). Favoritos ficam.
  static void clearHistory() {
    for (final k in List<String>.of(history)) {
      final it = rememberedContinueItem(k) ?? byKey(k);
      if (it != null) {
        _progressMs.remove('${pid}_${it.versionId}');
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
    // histórico guarda a versão exata assistida (dublado não
    // vira legendado no Continuar). Entrada antiga misturada
    // (contentId sem versão) é substituída pela exata ao
    // assistir de novo; a outra versão mantém a entrada dela.
    final h = history
      ..remove(it.key)
      ..remove(it.versionId)
      ..remove(it.contentId);
    h.insert(0, it.versionId);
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

  static String _stableKey(Item it) => _hashOf(it.versionId);
  static String _legacyKey(Item it) => _hashOf(it.key);
  static String _legacyStableKey(Item it) => _hashOf(it.contentId);

  static (int, int) _progMsOf(Item it) => _progressMs.putIfAbsent(
        '${pid}_${it.versionId}',
        () {
          // novo: versão exata. Migração: progresso antigo
          // misturado (contentId sem versão) ou amarrado ao
          // link é lido como estava; ao salvar de novo, grava
          // só nesta versão e o legado sai (sem apagar o ponto
          // antes da hora).
          for (final k in [
            _stableKey(it),
            _legacyStableKey(it),
            _legacyKey(it),
          ]) {
            final ms = prefs.getInt('progms2_${pid}_$k');
            if (ms != null) {
              return (ms, prefs.getInt('durms2_${pid}_$k') ?? 0);
            }
          }
          return (0, 0);
        },
      );

  /// Item do catálogo na MESMA versão (áudio) e, se der, na
  /// mesma lista — p/ o Continuar abrir dublado quando ele
  /// assistiu dublado, com os servidores daquela versão.
  static Item? exactCatalogVersion(Item it) {
    final cat = catalog;
    if (cat == null) return null;
    final candidates = <Item>[];
    if (it.kind == Kind.series && it.episode > 0) {
      candidates.addAll(cat.episodesBySeries[
              seriesKey(it.series.isNotEmpty ? it.series : it.name)] ??
          const <Item>[]);
    } else {
      for (final key in {
        seriesKey(it.series.isNotEmpty ? it.series : it.name),
        seriesKey(it.titleYear.$1),
      }) {
        candidates.addAll(cat.byTitle[key] ?? const <Item>[]);
      }
    }
    Item? best;
    for (final e in candidates) {
      if (e.kind != it.kind || e.contentId != it.contentId) continue;
      if (e.audioLabel != it.audioLabel) continue;
      if (e.key == it.key) return e;
      if (best == null ||
          (e.sourceId == it.sourceId && best.sourceId != it.sourceId) ||
          (e.variants.isNotEmpty && best.variants.isEmpty)) {
        best = e;
      }
    }
    return best;
  }

  /// Item mínimo salvo do Continuar assistindo: mesmo fora do cache
  /// inicial de 4.000 itens, o card continua visível e retomável.
  static void rememberContinueItem(Item it) {
    if (it.kind == Kind.live) return;
    prefs.setString(
      'contitem_${pid}_${_stableKey(it)}',
      jsonEncode(it.toJson()),
    );
    _rememberedCache['${pid}_${it.versionId}'] = it;
  }

  static final _rememberedCache = <String, Item?>{};
  static Item? rememberedContinueItem(String entry) {
    final cacheKey = '${pid}_$entry';
    if (_rememberedCache.containsKey(cacheKey)) {
      return _rememberedCache[cacheKey];
    }
    // entrada nova = versionId; antiga = contentId misturado.
    // O item lembrado guarda nome/lista da versão assistida.
    var raw = prefs.getString('contitem_${pid}_${_hashOf(entry)}');
    if (raw == null) {
      for (final audio in const ['Dublado', 'Legendado', 'Dual Áudio']) {
        if (entry.endsWith('|$audio')) {
          raw = prefs.getString(
              'contitem_${pid}_${_hashOf(entry.substring(0, entry.length - audio.length - 1))}');
          break;
        }
      }
    }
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

  /// Volta o progresso salvo p/ o começo (botão "Começar do início"
  /// do player): sem apagar histórico/Continuar assistindo, e o
  /// episódio deixa de contar como assistido p/ o novo progresso
  /// aparecer. saveProgressMs(0) sozinho não apagava o ponto antigo.
  static void resetProgress(Item it, int durationMs) {
    final dur = durationMs > 0 ? durationMs : durationMsOf(it);
    _progressMs['${pid}_${it.versionId}'] = (0, dur);
    for (final k in [_stableKey(it), _legacyStableKey(it), _legacyKey(it)]) {
      prefs.remove('progms2_${pid}_$k');
      if (dur > 0 && k == _stableKey(it)) {
        prefs.setInt('durms2_${pid}_$k', dur);
      }
    }
    if (it.kind == Kind.series && isWatched(it)) setWatched(it, false);
    rememberContinueItem(it);
  }

  static void saveProgressMs(Item it, int positionMs, int durationMs,
      {bool forceWrite = false}) {
    if (durationMs > 0 && positionMs > durationMs - 30000) {
      if (it.kind == Kind.series && it.episode > 0) setWatched(it, true);
      _progressMs['${pid}_${it.versionId}'] = (0, durationMs);
      prefs.remove('progms2_${pid}_${_stableKey(it)}');
      prefs.remove('progms2_${pid}_${_legacyStableKey(it)}');
      prefs.remove('progms2_${pid}_${_legacyKey(it)}');
    } else if (positionMs > 3000) {
      _progressMs['${pid}_${it.versionId}'] = (positionMs, durationMs);
      // ponto antigo misturado sai do disco/memória das outras
      // versões: daqui pra frente cada versão tem o seu
      _progressMs.remove('${pid}_${it.contentId}');
      _progressMs.removeWhere((k, _) =>
          k.startsWith('${pid}_${it.contentId}|') &&
          k != '${pid}_${it.versionId}');
      final now = DateTime.now();
      // Memória a cada 2 s; disco no máx. a cada 15 s (pausa/fechar
      // forçam). Antes: 5 writes/2 s reescrevendo prefs de MBs.
      if (!forceWrite &&
          now.difference(_lastProgressWrite) < const Duration(seconds: 15)) {
        return;
      }
      _lastProgressWrite = now;
      prefs.setInt('progms2_${pid}_${_stableKey(it)}', positionMs);
      prefs.remove('progms2_${pid}_${_legacyStableKey(it)}');
      if (durationMs > 0) {
        prefs.setInt('durms2_${pid}_${_stableKey(it)}', durationMs);
      }
      final contKey = '${pid}_${it.versionId}';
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
  bool background = false,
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
  final future = _loadSourceItems(s,
      force: force, refresh: refresh, background: background, onStage: onStage);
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
  bool background = false,
  void Function(String stage)? onStage,
}) async {
  final requestId = ++_loadSeq;
  void stage(String v) {
    AppState.loadStageLabel.value = v;
    onStage?.call(v);
  }

  AppState.source = s;
  // Completude é DESTA lista: flag global da união/outra lista
  // não pode fazer esta pular a rede nem parecer completa.
  AppState.catalogComplete = AppState.sourceComplete[s.id] ??
      (AppState.loadedSourceId == s.id && AppState.catalogComplete);
  AppState.listExpiresAt =
      DateTime.tryParse(prefs.getString('list_exp_${s.id}') ?? '');
  unawaited(refreshListExpiry(s));
  AppState.loading = true;
  AppState.loadWarning = '';
  final cacheKey = 'cache2_${s.id}';
  // catálogo anterior DESTA lista (memória) é a rede de segurança
  final previous = AppState.sourceItems[s.id] ??
      (AppState.loadedSourceId == s.id ? AppState.items : const <Item>[]);
  var showingStale = previous.isNotEmpty;
  // Migração única do cache v1->v2: mesmo com lista salva e
  // conferência não vencida, baixa uma vez p/ a versão que o
  // cache antigo escondia (dublado) voltar ao catálogo.
  var cacheMigrationDue = prefs.getBool('catalog_v2_${s.id}') != true;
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
          stage('Abrindo sua lista salva…');
          try {
            final items = await compute(decodeCache, cached)
                .timeout(const Duration(seconds: 15));
            if (items.isNotEmpty) {
              // registra os itens DESTA lista mesmo se outra busca
              // assumiu a tela: a união não pode perder esta lista
              AppState.sourceItems[s.id] =
                  items.map((e) => e.withSourceId(s.id)).toList();
              AppState.sourceComplete[s.id] = false;
              showingStale = true;
              if (requestId == _loadSeq) {
                await AppState.setItems(items)
                    .timeout(const Duration(seconds: 45));
                AppState.catalogComplete = false; // cache enxuto
                AppState.loadedSourceId = s.id;
                AppState.sourceItems[s.id] =
                    AppState.items.map((e) => e.withSourceId(s.id)).toList();
                stage('Atualizando a lista…');
              }
            }
          } on TimeoutException {
            // cache lento não é cache corrompido: mantém p/ a próxima
          } catch (_) {
            unawaited(prefs.remove(cacheKey));
          }
        }
      }
    }
    // Catálogo COMPLETO salvo no aparelho: abre direto completo
    // (contagem cheia), sem baixar nem montar de novo. Vem depois
    // do cache enxuto só p/ a tela aparecer na hora enquanto o
    // completo decodifica atrás.
    if (previous.isEmpty) {
      stage('Abrindo lista completa salva…');
      final full = await loadFullCatalogCache(s);
      if (full != null) {
        prefs.setBool('catalog_v2_${s.id}', true);
        cacheMigrationDue = false;
        AppState.sourceItems[s.id] =
            full.$1.allItems.map((e) => e.withSourceId(s.id)).toList();
        AppState.sourceComplete[s.id] = full.$2;
        showingStale = true;
        if (requestId == _loadSeq) {
          AppState.setCatalog(full.$1);
          AppState.catalogComplete = full.$2;
          AppState.loadedSourceId = s.id;
          stage('Lista completa salva');
        }
      }
    }
    // Só pula a rede se o catálogo já está completo. Cache enxuto
    // (incompleto) completa uma vez mesmo em modo seguro/auto off:
    // senão categorias ficam para sempre com poucos itens.
    // Completo salvo e conferência ainda não vencida: nem toca
    // na rede. Vencida, a conferência de novidade roda atrás.
    // Abertura (refresh=false) com catálogo salvo nunca baixa:
    // entra direto no salvo. Fundo só baixa com conferência
    // vencida; manual (force) sempre pode.
    if (showingStale &&
        !cacheMigrationDue &&
        !force &&
        (!refresh || !providerCheckDue(s))) {
      scheduleProviderCheck();
      return;
    }
    if (showingStale &&
        !cacheMigrationDue &&
        !force &&
        AppState.catalogComplete &&
        stabilitySafeMode) {
      // Modo seguro/automação desligada: fica no catálogo salvo e
      // não dispara o pico de download+parse que fechava o app.
      if (stabilitySafeMode) {
        AppState.loadWarning =
            'Modo seguro ativo: lista salva, sem atualização de fundo.';
      }
      return;
    }
    stage(
      background
          ? 'Conferindo novidades da lista…'
          : showingStale
              ? 'Atualizando a lista…'
              : 'Baixando sua lista…',
    );
    // Servidor confirma pelos validadores que nada mudou:
    // conteúdo é o mesmo, não baixa a lista inteira de novo.
    if (background &&
        !force &&
        AppState.catalogComplete &&
        await _m3uUnchanged(s)) {
      prefs.setInt('last_fetch_${s.id}', DateTime.now().millisecondsSinceEpoch);
      scheduleProviderCheck();
      return;
    }

    Future<XtreamResult> fetchOnce() async {
      if (s.type == 'xtream') {
        final pwd = await sourcePassword(s);
        stage('Baixando sua lista…');
        return loadXtream(s, pwd);
      }
      // M3U em fluxo p/ arquivo temporário: qualquer tamanho entra,
      // sem segurar tudo na memória e sem recusa por tamanho.
      final client = http.Client();
      final tmp = File(
          '${Directory.systemTemp.path}/fsociedade_lista_${s.id}_${newId()}.m3u');
      try {
        final req = http.Request('GET', Uri.parse(s.url));
        final res = await client.send(req).timeout(const Duration(seconds: 45));
        if (res.statusCode != 200) {
          throw 'o servidor respondeu erro ${res.statusCode}';
        }
        // validadores p/ a próxima conferência não baixar tudo
        // de novo se o provedor não mudou nada
        prefs.setString(
          'list_validators_${s.id}',
          jsonEncode({
            'etag': res.headers['etag'] ?? '',
            'modified': res.headers['last-modified'] ?? '',
            'length': res.headers['content-length'] ?? '',
          }),
        );
        final sink = tmp.openWrite();
        var downloaded = 0;
        var lastStageMb = -1;
        var sinceFlush = 0;
        try {
          await for (final chunk
              in res.stream.timeout(const Duration(seconds: 60))) {
            sink.add(chunk);
            downloaded += chunk.length;
            sinceFlush += chunk.length;
            // Sem flush, o IOSink acumula a lista na memória quando
            // o disco do Lite atrasa; 4 MB mantém o fluxo andando.
            if (sinceFlush >= 4 * 1024 * 1024) {
              sinceFlush = 0;
              await sink.flush();
            }
            final mb = downloaded ~/ (1024 * 1024);
            if (mb >= lastStageMb + 2) {
              lastStageMb = mb;
              stage('Baixando sua lista… $mb MB');
            }
          }
        } finally {
          await sink.close();
        }
        stage('Organizando filmes, séries e canais…');
        final catalog = await compute(parseM3uFileCatalog, tmp.path)
            .timeout(const Duration(seconds: 180));
        return (
          catalog: catalog,
          failed: const <Kind>{},
          categoriesFailed: false
        );
      } finally {
        client.close();
        unawaited(tmp.delete().catchError((_) => tmp));
      }
    }

    // Tentativas com backoff só quando a falha é rápida (rede caiu):
    // falha lenta já consumiu o prazo, repetir só travaria a tela.
    // Com catálogo válido na tela, uma tentativa basta.
    XtreamResult? result;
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
        stage('Tentando de novo…');
        await Future<void>.delayed(Duration(seconds: attempt * 3));
      }
    }
    if (result == null) throw lastError ?? 'erro ao baixar a lista';
    var items = result.catalog.allItems;
    var merged = false;
    if (items.isEmpty) {
      throw 'a lista veio vazia. Confira o cadastro e tente de novo.';
    }

    // ---- proteção contra parcial: nunca encolher o catálogo ----
    final stale = AppState.sourceItems[s.id] ?? previous;
    final warnings = <String>[];
    String kindName(Kind k) => switch (k) {
          Kind.live => 'ao vivo',
          Kind.movie => 'filmes',
          Kind.series => 'séries',
        };
    // tipo que falhou ou veio vazio tendo conteúdo antes: preserva
    final staleCounts = <Kind, int>{};
    for (final i in stale) {
      staleCounts[i.kind] = (staleCounts[i.kind] ?? 0) + 1;
    }
    final newCounts = <Kind, int>{};
    for (final i in items) {
      newCounts[i.kind] = (newCounts[i.kind] ?? 0) + 1;
    }
    if (result.categoriesFailed) {
      warnings.add('as categorias não vieram do servidor; '
          'vou conferir de novo em seguida');
    }
    final preserve = <Kind>{
      ...result.failed,
      for (final k in Kind.values)
        if ((staleCounts[k] ?? 0) > 0 && (newCounts[k] ?? 0) == 0) k,
    };
    if (preserve.isNotEmpty && stale.isNotEmpty) {
      merged = true;
      items = [
        ...items.where((i) => !preserve.contains(i.kind)),
        ...stale.where((i) => preserve.contains(i.kind)),
      ];
      warnings.add(
        'o servidor falhou em '
        '${preserve.map(kindName).join(', ')}; mantive o que já estava salvo',
      );
    }
    // tipo que encolheu demais (parcial por categoria): preserva o
    // tipo inteiro do catálogo anterior, sem perder os outros.
    if (stale.isNotEmpty) {
      final shrunk = <Kind>{};
      for (final k in Kind.values) {
        final before = staleCounts[k] ?? 0;
        final now = newCounts[k] ?? 0;
        if (before > 100 && now > 0 && now < before * 0.5) shrunk.add(k);
      }
      if (shrunk.isNotEmpty) {
        merged = true;
        items = [
          ...items.where((i) => !shrunk.contains(i.kind)),
          ...stale.where((i) => shrunk.contains(i.kind)),
        ];
        warnings.add(
            '${shrunk.map(kindName).join(', ')} veio incompleto; mantive o salvo');
      }
    }
    // resposta muito menor que o catálogo válido = parcial disfarçado:
    // mantém o catálogo inteiro e avisa (não grava cache por cima)
    if (stale.length > 100 && items.length < stale.length * 0.3) {
      AppState.loadWarning =
          'A atualização veio incompleta (${items.length} de '
          '${stale.length} itens). Mantive sua lista salva.';
      scheduleProviderCheck(delay: const Duration(minutes: 10));
      return;
    }

    // Conteúdo igual ao salvo (conferência de novidade sem
    // novidade): não substitui o catálogo nem redesenha a tela,
    // só renova a hora da conferência. Conteúdo novo (ou lista
    // trocada) cai no caminho normal e é salvo completo.
    // Fingerprint sempre: mesmo com aviso menor o catálogo é
    // salvo completo no aparelho. Antes, qualquer aviso (ex.:
    // uma categoria que falhou) impedia salvar — e toda abertura
    // baixava a lista inteira de novo.
    final fingerprint = await catalogFingerprint(items);
    {
      if (background &&
          !cacheMigrationDue &&
          !force &&
          showingStale &&
          (AppState.sourceComplete[s.id] ?? AppState.catalogComplete)) {
        final key = await _fullCacheKey(s);
        final savedFp = '${_fullCacheMeta(key)?['fp'] ?? ''}';
        if (savedFp.isNotEmpty && savedFp == fingerprint) {
          prefs.setInt(
              'last_fetch_${s.id}', DateTime.now().millisecondsSinceEpoch);
          final meta = _fullCacheMeta(key) ?? {};
          meta['checkedAt'] = DateTime.now().millisecondsSinceEpoch;
          _saveFullCacheMeta(key, meta);
          AppState.loadWarning = '';
          scheduleProviderCheck();
          return;
        }
      }
    }
    stage('Organizando filmes, séries e canais…');
    // registra os itens DESTA lista antes de qualquer troca de
    // tela: busca substituída não apaga esta lista da união
    AppState.sourceItems[s.id] =
        items.map((e) => e.withSourceId(s.id)).toList();
    AppState.sourceComplete[s.id] = warnings.isEmpty;
    AppState.sourceLoadErrors.remove(s.id);
    if (requestId != _loadSeq) return; // outra busca assumiu a tela
    if (merged) {
      await AppState.setItems(items).timeout(const Duration(seconds: 360));
    } else {
      // Catálogo já montado no isolate do parse: sem segunda cópia.
      AppState.setCatalog(result.catalog);
    }
    if (requestId != _loadSeq) return;
    // Parcial preservado do cache NÃO é completo: continua
    // elegível p/ completar (senão categorias ficam ~10).
    AppState.catalogComplete = warnings.isEmpty;
    if (!AppState.catalogComplete) {
      ensureCatalogComplete(delay: const Duration(seconds: 10));
    }
    AppState.loadedSourceId = s.id;
    AppState.sourceItems[s.id] =
        AppState.items.map((e) => e.withSourceId(s.id)).toList();
    AppState.sourceComplete[s.id] = AppState.catalogComplete;
    prefs.setInt('last_fetch_${s.id}', DateTime.now().millisecondsSinceEpoch);
    if (warnings.isNotEmpty) {
      AppState.loadWarning =
          'Lista atualizada em parte: ${warnings.join('; ')}.';
    }
    // Catálogo salvo no aparelho (completo ou com aviso menor):
    // a próxima abertura entra direto nele, sem baixar de novo.
    {
      await saveFullCatalogCache(s, AppState.items, fingerprint,
          complete: AppState.catalogComplete);
      prefs.setBool('catalog_v2_${s.id}', true);
      scheduleProviderCheck();
    }
    // cache enxuto p/ a próxima abertura imediata (escolhido no
    // isolate do catálogo, sem varrer a lista na UI)
    final cacheSubset = AppState.catalog?.cacheSubset ?? const <Item>[];
    if (cacheSubset.isNotEmpty) {
      unawaited(
        compute(encodeCache, cacheSubset)
            .then((raw) => prefs.setString(cacheKey, raw))
            .catchError((_) => false),
      );
    }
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
      if (!AppState.catalogComplete) {
        ensureCatalogComplete(delay: const Duration(seconds: 10));
      } else {
        // erro de rede não apaga o salvo; confere de novo depois
        scheduleProviderCheck(delay: const Duration(minutes: 10));
      }
    } else {
      throw msg;
    }
  } finally {
    if (requestId == _loadSeq) {
      AppState.loading = false;
      AppState.loadStageLabel.value = '';
    }
  }
}

/// Carrega TODAS as listas ativas e une o conteúdo num catálogo
/// só (distribuição de conteúdo entre listas). Cada lista usa o
/// seu cache completo/conferência próprios; erro numa lista não
/// derruba as outras nem apaga o que já estava salvo dela.
/// Duplicados entre listas: um só, preferindo capa/logo/backdrop.
Future<void> _loadAllChain = Future<void>.value();

/// Chamadas simultâneas (abertura + completação + conferência)
/// rodam em fila, nunca entrelaçadas: o entrelaçamento fazia uma
/// lista terminar "substituída" e sumir da união.
Future<void> loadAllEnabledSources({
  bool force = false,
  bool refresh = true,
  bool background = false,
  void Function(String stage)? onStage,
  String? onlySourceId,
}) {
  final run = _loadAllChain.then((_) => _loadAllEnabledSourcesNow(
        force: force,
        refresh: refresh,
        background: background,
        onStage: onStage,
        onlySourceId: onlySourceId,
      ));
  _loadAllChain = run.catchError((_) {});
  return run;
}

Future<void> _loadAllEnabledSourcesNow({
  bool force = false,
  bool refresh = true,
  bool background = false,
  void Function(String stage)? onStage,
  String? onlySourceId,
}) async {
  await migratePanelListToLocal();
  final sources = enabledSources();
  // atualizar uma lista desativada baixa/salva o cache dela, mas
  // o conteúdo dela NÃO entra no catálogo enquanto desativada
  final loadTargets = [
    ...sources,
    if (onlySourceId != null && !sources.any((e) => e.id == onlySourceId))
      ...loadSources().where((e) => e.id == onlySourceId),
  ];
  if (loadTargets.isEmpty) {
    AppState.items = [];
    AppState.catalog = null;
    AppState.catalogComplete = false;
    AppState.loadedSourceId = '';
    AppState.source = null;
    AppState.catalogVersion++;
    AppState.catalogVersionNotifier.value = AppState.catalogVersion;
    return;
  }
  Object? firstError;
  for (final src in loadTargets) {
    // atualizar/adicionar UMA lista não recarrega as outras que
    // já estão em memória (cache por lista manda)
    if (onlySourceId != null &&
        src.id != onlySourceId &&
        (AppState.sourceItems[src.id]?.isNotEmpty ?? false)) {
      continue;
    }
    try {
      await loadSourceItems(
        src,
        force: force && (onlySourceId == null || src.id == onlySourceId),
        refresh:
            (onlySourceId == null || src.id == onlySourceId) ? refresh : false,
        background: background,
        onStage: onStage,
      );
      if (AppState.loadedSourceId == src.id) {
        AppState.sourceItems[src.id] =
            AppState.items.map((e) => e.withSourceId(src.id)).toList();
        AppState.sourceComplete[src.id] = AppState.catalogComplete;
      }
      if (AppState.sourceItems[src.id]?.isNotEmpty ?? false) {
        AppState.sourceLoadErrors.remove(src.id);
      } else if (src.enabled) {
        AppState.sourceLoadErrors[src.id] =
            'não carregou conteúdo. Toque em Atualizar nesta lista.';
      }
    } catch (e) {
      firstError ??= e;
      // mantém itens salvos desta lista, se houver; segue as outras
      // e registra o problema pelo nome da lista (sem credencial)
      AppState.sourceLoadErrors[src.id] = '$e';
    }
  }
  if (sources.isEmpty) {
    AppState.items = [];
    AppState.catalog = null;
    AppState.catalogComplete = false;
    AppState.loadedSourceId = '';
    AppState.source = null;
    AppState.catalogVersion++;
    AppState.catalogVersionNotifier.value = AppState.catalogVersion;
    return;
  }
  // descarta resíduo de listas desativadas/apagadas
  final activeIds = sources.map((e) => e.id).toSet();
  AppState.sourceItems.removeWhere((k, _) => !activeIds.contains(k));
  AppState.sourceComplete.removeWhere((k, _) => !activeIds.contains(k));
  final complete = sources.every((e) =>
      (AppState.sourceComplete[e.id] ?? false) &&
      (AppState.sourceItems[e.id]?.isNotEmpty ?? false));
  AppState.source = sources.first;
  if (sources.length == 1) {
    final only = sources.first;
    final items = AppState.sourceItems[only.id] ?? const <Item>[];
    if (items.isEmpty && firstError != null) throw firstError;
    if (AppState.loadedSourceId != only.id && items.isNotEmpty) {
      await AppState.setItems(items);
    }
    AppState.catalogComplete = complete;
    AppState.loadedSourceId = only.id;
    return;
  }
  // Capa válida (não placeholder/quebrada) pontua; a duplicada de
  // outra lista doa logo/backdrop/sinopse/nota p/ a vencedora, em
  // vez de a arte boa ser descartada junto com a cópia.
  int score(Item i) =>
      (!isBadArtworkUrl(i.logo, backdrop: false) ? 4 : 0) +
      (!isBadArtworkUrl(i.backdrop, backdrop: true) ? 2 : 0) +
      (i.plot.isNotEmpty ? 1 : 0) +
      (i.catalogImdbId.isNotEmpty ? 1 : 0);
  Item donateArtwork(Item winner, Item donor) => winner.withArtwork(
        logo: isBadArtworkUrl(winner.logo, backdrop: false) &&
                !isBadArtworkUrl(donor.logo, backdrop: false)
            ? donor.logo
            : null,
        backdrop: isBadArtworkUrl(winner.backdrop, backdrop: true) &&
                !isBadArtworkUrl(donor.backdrop, backdrop: true)
            ? donor.backdrop
            : null,
        plot: winner.plot.isEmpty && donor.plot.isNotEmpty ? donor.plot : null,
        rating: winner.rating.isEmpty && donor.rating.isNotEmpty
            ? donor.rating
            : null,
        imdbId: winner.catalogImdbId.isEmpty && donor.catalogImdbId.isNotEmpty
            ? donor.catalogImdbId
            : null,
      );
  final copiesById = <String, List<Item>>{};
  final unionOrder = <String>[];
  for (final src in sources) {
    for (final raw in AppState.sourceItems[src.id] ?? const <Item>[]) {
      final it = raw.withSourceId(src.id);
      // Entrada Xtream de série (temporada cadastrada separada):
      // contentId limpa "Temporada N" e a união descartava as
      // outras temporadas, sobrando só a 1ª. Mantém todas as
      // entradas; o card único é trabalho do dedupeSeries.
      final key = it.kind == Kind.series &&
              it.xtreamSeriesId.isNotEmpty &&
              it.url.isEmpty
          ? 'xshow|${it.sourceId}|${it.xtreamSeriesId}|${it.audioLabel}|${it.group}'
          : '${it.contentId}|${it.audioLabel}|${it.group}';
      if (!copiesById.containsKey(key)) unionOrder.add(key);
      (copiesById[key] ??= []).add(it);
    }
  }
  final union = <Item>[];
  for (final key in unionOrder) {
    final copies = copiesById[key]!;
    if (copies.length == 1) {
      union.add(copies.first);
      continue;
    }
    // mesmo título em mais de uma lista: um card só, com a cópia
    // de cada lista dentro (seletor de servidor no player) —
    // antes a união descartava a outra lista e ela "não aparecia"
    var winner = copies.first;
    for (final c in copies.skip(1)) {
      if (score(c) > score(winner)) winner = donateArtwork(c, winner);
    }
    for (final c in copies) {
      if (!identical(c, winner)) winner = donateArtwork(winner, c);
    }
    final multiSource = copies.map((e) => e.sourceId).toSet().length > 1;
    union.add(multiSource
        ? winner.withVariants([
            winner,
            for (final c in copies)
              if (!identical(c, winner) && c.cardKey != winner.cardKey) c,
          ])
        : winner);
  }
  if (union.isEmpty && firstError != null) throw firstError;
  await AppState.setItems(union);
  AppState.catalogComplete = complete;
  AppState.loadedSourceId = 'multi:${activeIds.join(',')}';
  if (!complete) ensureCatalogComplete(delay: const Duration(seconds: 10));
}

// Completação do catálogo com novas tentativas (backoff), até a
// lista inteira substituir o cache enxuto. Uma tentativa só e
// silenciosa deixava Filmes/Séries/Pesquisa presos no cache.
Timer? _completeTimer;
DateTime? _completeDueAt;
int _completeAttempt = 0;
Future<bool>? _completeFuture;

/// Uma completação por vez: quem pedir de novo (Home, Filmes,
/// Pesquisa, botão das Configurações) entra na MESMA busca, sem
/// duplicar download. Retorna true se a lista ficou completa.
bool get _allSourcesComplete {
  final sources = enabledSources();
  return sources.isNotEmpty &&
      sources.every((e) =>
          (AppState.sourceComplete[e.id] ?? false) &&
          (AppState.sourceItems[e.id]?.isNotEmpty ?? false));
}

Future<bool> _runCatalogComplete({bool force = false}) {
  final running = _completeFuture;
  if (running != null) return running;
  if (_allSourcesComplete && !force) return Future.value(true);
  final future = () async {
    try {
      await loadAllEnabledSources(force: force, refresh: true);
    } catch (_) {
      // erro mantém o salvo (SWR); quem chamou decide o aviso
    }
    return AppState.catalogComplete;
  }();
  _completeFuture = future;
  future.whenComplete(() {
    if (identical(_completeFuture, future)) _completeFuture = null;
  });
  return future;
}

void ensureCatalogComplete({Duration delay = Duration.zero}) {
  if (enabledSources().isEmpty) return;
  // completa é TODAS as listas completas: a flag global da
  // primeira lista não pode esconder a segunda incompleta
  if (_allSourcesComplete || _completeFuture != null) return;
  // Já há catálogo salvo e a conferência não venceu: não fica
  // tentando completar a cada abertura (regra dele: só carrega
  // de novo com conteúdo novo ou no botão manual).
  if (AppState.items.isNotEmpty && !enabledSources().any(providerCheckDue)) {
    return;
  }
  final due = DateTime.now().add(delay);
  // Pedido mais urgente (abrir Filmes/Busca) antecipa o timer que
  // já estava armado p/ depois, em vez de ser ignorado.
  if ((_completeTimer?.isActive ?? false) &&
      _completeDueAt != null &&
      !_completeDueAt!.isAfter(due)) {
    return;
  }
  _completeTimer?.cancel();
  _completeDueAt = due;
  _completeTimer = Timer(delay, () async {
    _completeDueAt = null;
    if (_allSourcesComplete || _completeFuture != null) return;
    if (playerPlaying.value || topRouteIsPlayer.value) {
      ensureCatalogComplete(delay: const Duration(seconds: 10));
      return;
    }
    await _runCatalogComplete();
    if (!AppState.catalogComplete) {
      // Retentativas mais curtas: lista incompleta não espera
      // minutos p/ tentar de novo (era 30/60/120/300 s).
      const waits = [10, 20, 45, 90];
      final w = waits[_completeAttempt.clamp(0, waits.length - 1)];
      _completeAttempt++;
      ensureCatalogComplete(delay: Duration(seconds: w));
    } else {
      _completeAttempt = 0;
    }
  });
}

/// Botão "Carregar lista completa agora" das Configurações:
/// cancela a espera, completa já (ou recarrega se já completa) e
/// devolve se ficou completa. Sem duplicar download em andamento.
Future<bool> loadFullCatalogNow() async {
  _completeTimer?.cancel();
  _completeTimer = null;
  _completeAttempt = 0;
  final ok = await _runCatalogComplete(force: true);
  if (!ok) ensureCatalogComplete(delay: const Duration(seconds: 10));
  return ok;
}

bool get catalogCompleting => _completeFuture != null;

/// Validade da lista no provedor (Xtream user_info.exp_date), também
/// quando a lista M3U veio de um servidor Xtream (get.php). Só lê a
/// data; URL/credenciais nunca aparecem na tela. Sem data = não
/// informada, sem inventar.
Future<void> refreshListExpiry(Source s) async {
  try {
    String base = '', user = '', pwd = '';
    if (s.type == 'xtream') {
      base = xtreamBase(s);
      user = s.user;
      pwd = await sourcePassword(s);
    } else {
      final uri = Uri.tryParse(s.url);
      user = uri?.queryParameters['username'] ?? '';
      pwd = uri?.queryParameters['password'] ?? '';
      if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
        base = '${uri.scheme}://${uri.host}'
            '${uri.hasPort ? ':${uri.port}' : ''}';
      }
    }
    if (base.isEmpty || user.isEmpty || pwd.isEmpty) {
      AppState.listExpiryChecked = true;
      return;
    }
    final uri = Uri.parse('$base/player_api.php').replace(
      queryParameters: {'username': user, 'password': pwd},
    );
    final res = await http.get(uri).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return;
    final data = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
    final info = data is Map ? data['user_info'] : null;
    final exp = info is Map ? '${info['exp_date'] ?? ''}' : '';
    final secs = int.tryParse(exp);
    AppState.listExpiresAt = (secs != null && secs > 0)
        ? DateTime.fromMillisecondsSinceEpoch(secs * 1000)
        : null;
    AppState.listExpiryChecked = true;
    if (AppState.listExpiresAt != null) {
      prefs.setString(
          'list_exp_${s.id}', AppState.listExpiresAt!.toIso8601String());
    } else {
      prefs.remove('list_exp_${s.id}');
    }
    AppState.catalogVersionNotifier.value = AppState.catalogVersion;
  } catch (_) {
    // validade é só informação: falha não afeta o catálogo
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
          child: SingleChildScrollView(
            child: SizedBox(
              width: min(640.0, MediaQuery.of(context).size.width - 32),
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

/// Cache de capas em disco: capa baixada uma vez fica no aparelho
/// (files/cinemax_covers) e nas próximas aberturas entra do arquivo,
/// sem rede nem espera. Teto com poda dos mais antigos.
class CoverDiskCache {
  static Directory? _dir;
  static final _fetching = <String>{};
  // Arquivos já confirmados em disco nesta sessão: o card não
  // faz existsSync/lengthSync (stat) a cada build/rebuild.
  static final _known = <String>{};

  static bool isKnown(File f) => _known.contains(f.path);
  static void markKnown(File f) {
    if (_known.length > 3000) _known.clear();
    _known.add(f.path);
  }

  static int _sincePrune = 0;

  static Future<void> init() async {
    for (final base in [
      '${Directory.systemTemp.parent.path}/files/cinemax_covers',
      '${Directory.systemTemp.path}/cinemax_covers',
    ]) {
      try {
        final d = Directory(base);
        await d.create(recursive: true);
        _dir = d;
        return;
      } catch (_) {}
    }
  }

  static File? fileFor(String url) {
    final d = _dir;
    if (d == null) return null;
    // hash estável simples (2 canais FNV) — nome sem URL/credencial
    var h1 = 0x811c9dc5, h2 = 0x01000193;
    for (final c in url.codeUnits) {
      h1 = ((h1 ^ c) * 0x01000193) & 0xffffffff;
      h2 = ((h2 ^ (c + 0x9e37)) * 0x85ebca6b) & 0xffffffff;
    }
    return File(
        '${d.path}/${h1.toRadixString(16)}_${h2.toRadixString(16)}.img');
  }

  static void fetch(String url) {
    final f = fileFor(url);
    if (f == null || !_fetching.add(url)) return;
    unawaited(() async {
      try {
        if (await f.exists() && await f.length() > 0) {
          markKnown(f);
          return;
        }
        final res = await http.get(Uri.parse(url), headers: const {
          'User-Agent': 'Cinemax/3.0 (Android TV)',
        }).timeout(const Duration(seconds: 20));
        final type = res.headers['content-type'] ?? '';
        if (res.statusCode != 200 ||
            res.bodyBytes.length < 500 ||
            res.bodyBytes.length > 4 * 1024 * 1024 ||
            (type.isNotEmpty && !type.startsWith('image/'))) {
          return;
        }
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsBytes(res.bodyBytes, flush: true);
        await tmp.rename(f.path);
        markKnown(f);
        if (++_sincePrune >= 100) {
          _sincePrune = 0;
          unawaited(_prune());
        }
      } catch (_) {
        // sem disco/rede: capa segue pela rede, sem travar
      } finally {
        _fetching.remove(url);
      }
    }());
  }

  static Future<void> _prune() async {
    try {
      final d = _dir;
      if (d == null) return;
      final files = <File>[];
      var total = 0;
      await for (final e in d.list()) {
        if (e is File && e.path.endsWith('.img')) {
          files.add(e);
          total += await e.length();
        }
      }
      const cap = 150 * 1024 * 1024;
      if (total <= cap && files.length <= 2500) return;
      final stats = <(File, DateTime, int)>[];
      for (final f in files) {
        final st = await f.stat();
        stats.add((f, st.modified, st.size));
      }
      stats.sort((a, b) => a.$2.compareTo(b.$2));
      var count = files.length;
      for (final (f, _, size) in stats) {
        if (total <= cap && count <= 2500) break;
        await f.delete().catchError((_) => f);
        total -= size;
        count--;
      }
    } catch (_) {}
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
    this.fillFrame = false,
  });
  final Item item;
  final List<String> candidates;
  final bool backdrop;
  final Widget fallback;
  final int? cacheWidth, cacheHeight;
  // Destaque da Home: capa vertical preenche o quadro horizontal
  // com fundo desfocado/ampliado, sem vazio dos lados.
  final bool fillFrame;
  @override
  State<ArtworkImage> createState() => _ArtworkImageState();
}

class _ArtworkImageState extends State<ArtworkImage> {
  int _idx = 0;
  String _sig = '';
  String _probed = '';
  bool _contain = false;
  bool _broken = false; // última candidata era placeholder quebrado
  Timer? _loadTimer;
  ImageStream? _probeStream;
  ImageStreamListener? _probeListener;

  void _armLoadTimeout() {
    _loadTimer?.cancel();
    // Servidor de imagem pendurado não segura o card/destaque:
    // sem frame em 6s, cai p/ próxima candidata (ou fallback).
    _loadTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted || _broken) return;
      if (_idx < widget.candidates.length - 1) {
        _next();
      } else {
        setState(() => _broken = true);
      }
    });
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    if (_probeListener != null) {
      _probeStream?.removeListener(_probeListener!);
    }
    super.dispose();
  }

  bool _ratioOk(double ratio) => widget.backdrop ? ratio >= 1.2 : ratio <= 1.35;

  ImageProvider _provider(String url) {
    final cached = CoverDiskCache.fileFor(url);
    final ImageProvider base;
    if (cached != null &&
        (CoverDiskCache.isKnown(cached) ||
            (cached.existsSync() && cached.lengthSync() > 0))) {
      CoverDiskCache.markKnown(cached);
      base = FileImage(cached); // capa salva: sem rede, na hora
    } else {
      CoverDiskCache.fetch(url); // baixa 1x e guarda p/ próximas
      base = NetworkImage(url);
    }
    return ResizeImage(
      base,
      width: widget.cacheWidth,
      height: widget.cacheHeight,
      // fit: limita os dois lados sem distorcer nem decodificar a
      // imagem original gigante da lista. exact esticava o decode
      // e ainda escondia a proporção real do probe.
      policy: ResizeImagePolicy.fit,
    );
  }

  void _next() {
    _loadTimer?.cancel();
    // Erro de imagem não derruba o app: tenta a próxima candidata
    // (TMDB -> lista) e só enfileira enriquecimento com cooldown.
    if (_idx >= widget.candidates.length - 1) {
      // Todas as capas falharam/quebradas: busca TMDB p/ este
      // título (fila com cooldown, nunca TMDB só: a capa da lista
      // continua candidata quando voltar a funcionar).
      if (widget.item.kind != Kind.live) {
        EnrichmentQueue.enqueue([widget.item], priority: true);
      }
    }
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
      _broken = false;
      _probed = '';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _probe();
          _armLoadTimeout();
        }
      });
    }
    if (_broken || _idx >= widget.candidates.length) {
      return widget.fallback;
    }
    final url = widget.candidates[_idx];
    if (widget.fillFrame && _contain) {
      // Só pôster vertical: fundo horizontal = mesma capa ampliada
      // e desfocada (cover), pôster inteiro por cima, sem distorcer
      // e sem vazio. Decode limitado pelo cacheWidth/Height.
      return Stack(
        fit: StackFit.expand,
        children: [
          ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
            child: Image(
              image: _provider(url),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              filterQuality: FilterQuality.low,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
          const ColoredBox(color: Color(0x33000000)),
          Image(
            image: _provider(url),
            fit: BoxFit.contain,
            alignment: Alignment.centerRight,
            width: double.infinity,
            height: double.infinity,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _next());
              return widget.fallback;
            },
          ),
        ],
      );
    }
    return Image(
      image: _provider(url),
      key: ValueKey('arte-${widget.item.key}-$url'),
      fit: _contain ? BoxFit.contain : BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      // medium (trilinear): low borrava a capa no tamanho da TV.
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      // Enquanto carrega, fundo limpo (não placeholder com título
      // piscando quando a capa existe).
      frameBuilder: (_, child, frame, __) {
        if (frame != null) _loadTimer?.cancel();
        return frame == null ? ColoredBox(color: panel) : child;
      },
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
    _probeStream = stream;
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        _loadTimer?.cancel();
        stream.removeListener(listener);
        final w = info.image.width.toDouble();
        final h = info.image.height.toDouble();
        // Placeholder de hospedagem (imgbox e afins) carrega como
        // imagem válida, mas minúscula: trata como capa quebrada e
        // cai p/ próxima candidata/TMDB. Logo de canal ao vivo
        // pode ser pequeno de verdade: fica fora desta regra.
        // info.image já vem reduzido pelo ResizeImage p/ o slot
        // (~112x169 no pôster): limiar antigo rejeitava TODA capa.
        // Só imagem realmente minúscula é placeholder quebrado.
        final tinyPlaceholder = w < 40 && h < 40;
        if (widget.item.kind != Kind.live && tinyPlaceholder && mounted) {
          if (_idx < widget.candidates.length - 1) {
            _next();
          } else {
            EnrichmentQueue.enqueue([widget.item], priority: true);
            if (!_broken) setState(() => _broken = true);
          }
          return;
        }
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
    _probeListener = listener;
    stream.addListener(listener);
    _armLoadTimeout();
  }
}

/// Foco impossível de perder de vista: fundo branco sólido, borda
/// branca grossa e texto/ícones escuros enquanto qualquer filho
/// estiver focado. Também rola o item para dentro da área visível.
class VisibleFocus extends StatefulWidget {
  const VisibleFocus({super.key, required this.child});
  final Widget child;
  @override
  State<VisibleFocus> createState() => _VisibleFocusState();
}

class _VisibleFocusState extends State<VisibleFocus> {
  bool focused = false;
  @override
  Widget build(BuildContext context) {
    // Mesmo foco dos cards da Home: só borda branca de 5px e sombra,
    // sem preencher a linha de branco e sem trocar a cor do texto.
    return Focus(
      canRequestFocus: false,
      onFocusChange: (v) {
        if (focused != v) setState(() => focused = v);
      },
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: focused ? focusAccent : Colors.transparent,
            width: 5,
          ),
        ),
        child: widget.child,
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
    this.onLongPress,
    this.scaleOnFocus = false,
    this.focusScale = 1.06,
    this.tvFocusStyle = false,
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
  // Escala do foco (pedido dele: 1.06). Só transform, sem
  // relayout: o card cresce por cima do respiro ao redor.
  final double focusScale;
  // Estilo TV pedido (Home): borda branca 3px, fundo branco
  // transparente (#22FFFFFF focado / #14FFFFFF sem foco),
  // cantos 14. Fora da Home o visual antigo fica como estava.
  final bool tvFocusStyle;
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
          // Home (tvFocusStyle): NUNCA ensureVisible no
          // onFocusChange de card horizontal — quem rola é a
          // matriz, só na mudança de zona vertical (com
          // debounce). ensureVisible aqui brigava com o foco
          // e vazava entre Continuar/Categorias/Destaques.
          if (!widget.ensureVisibleOnFocus || widget.tvFocusStyle) return;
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
                  rapid ? Duration.zero : const Duration(milliseconds: 90),
              curve: Curves.easeOutCubic,
            );
          });
        }
      },
      // Foco rápido e leve p/ Fire TV Lite (confirmação dele):
      // escala 1.06 em 120ms SÓ em transform (AnimatedScale não
      // relayouta nem redesenha a fileira/Home; a imagem do card
      // já está em camada própria pelo RepaintBoundary), sombra
      // sólida deslocada SEM blur e sem animação de sombra.
      // Nada de blur contínuo durante a navegação.
      child: AnimatedScale(
        scale: on && widget.scaleOnFocus ? widget.focusScale : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: RepaintBoundary(
          child: Container(
            decoration: widget.tvFocusStyle
                ? BoxDecoration(
                    color: on ? focusFill : unfocusedFill,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: on
                        ? const [
                            BoxShadow(
                              color: Color(0x66000000),
                              offset: Offset(0, 6),
                              blurRadius: 0,
                            ),
                          ]
                        : null,
                  )
                : BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      width: 5,
                      color: on ? focusAccent : Colors.transparent,
                    ),
                  ),
            // Borda por cima do conteúdo (foreground): fica inteira
            // mesmo com capa opaca; branca 3px, sem azul do sistema
            // (focusColor do InkWell já é transparente acima).
            foregroundDecoration: widget.tvFocusStyle
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      width: 3,
                      color: on ? focusAccent : Colors.transparent,
                    ),
                  )
                : null,
            child: widget.child,
          ),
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
    this.scaleOnFocus = true,
    this.focusScale = 1.03,
    this.tvFocusStyle = false,
    this.showNameBelow = false,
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
  final bool scaleOnFocus;
  final double focusScale;
  final bool tvFocusStyle;
  // Home (referência 2026-12-29): pôster vertical com o nome
  // embaixo. Outras telas mantêm o card como estava.
  final bool showNameBelow;
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    final displayName = displayTitleOf(item);
    final fav = AppState.isFav(item);
    final prog = AppState.progressOf(item);
    final covers = horizontal
        ? AppState.backdropCandidates(item)
        : AppState.posterCandidates(item);
    if (covers.isEmpty && item.kind != Kind.live) {
      // Sem capa de lista nem TMDB: entra na fila de enriquecimento
      // (cooldown e teto da fila protegem o Lite). Antes o card
      // ficava no placeholder para sempre, sem nunca tentar.
      EnrichmentQueue.enqueue([item], priority: true);
    }
    final metaBadge = MetadataCache.forItem(item)?.badge ?? '';
    // Home (referência 2026-12-30): barra de notas colada embaixo
    // do pôster, nome embaixo dela. Só dado REAL disponível
    // (IMDb/TMDB/Metacritic/Rotten Tomatoes dos metadados quando
    // existem de verdade; senão a nota real lista/TMDB). Nada
    // inventado: segmento sem dado some, barra sem nota fica
    // vazia só p/ alinhar os nomes da fileira.
    final _meta = showNameBelow ? MetadataCache.forItem(item) : null;
    final _year =
        (_meta?.year.isNotEmpty ?? false) ? _meta!.year : item.titleYear.$2;
    final _rating = displayRatingOf(item);
    double? _score(String raw, double max) {
      final v = double.tryParse(
          raw.split('/').first.replaceAll('%', '').trim().replaceAll(',', '.'));
      if (v == null || v <= 0 || v > max) return null;
      return v;
    }

    final _imdb = _score(_meta?.imdb ?? '', 10);
    final _tmdb = _score(_meta?.tmdbRating ?? '', 10);
    final _metacritic = _score(_meta?.metacritic ?? '', 100);
    final _rotten = _score(_meta?.rottenTomatoes ?? '', 100);
    final _ratingSegments = <(String, String)>[
      if (_imdb != null) ('IMDb', '${_imdb.toStringAsFixed(1)}/10'),
      if (_tmdb != null) ('TMDB', _tmdb.toStringAsFixed(1)),
      if (_metacritic != null) ('Meta', '${_metacritic.round()}%'),
      if (_rotten != null) ('RT', '${_rotten.round()}%'),
      if (_imdb == null &&
          _tmdb == null &&
          _metacritic == null &&
          _rotten == null &&
          _rating != null &&
          _rating > 0)
        ('★', _rating.toStringAsFixed(1)),
    ];
    // metadados em 1 linha truncada; áudio desconhecido não entra
    // (nada de "Áudio não informado" repetido em todo card)
    final audio = audioLabelOf(item);
    // Card do Continuar (e os demais) mostra a versão dele:
    // Dublado/Legendado/Dual quando a lista informa.
    final metaLine = [
      if (item.kind == Kind.series && item.episode > 0)
        'T${item.season} • E${item.episode}'
      else if (item.group.isNotEmpty)
        item.group,
      if (audio != 'Áudio não informado') audio,
    ].join('  •  ');
    Widget fallback() {
      // Sem capa/logo: identidade limpa do título/canal (iniciais +
      // selo de qualidade quando o nome traz), nunca ícone solto.
      final clean = displayName.replaceAll(RegExp(r'[^A-Za-zÀ-ÿ0-9 ]'), ' ');
      final words =
          clean.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
      final initials = words.take(2).map((w) => w[0].toUpperCase()).join();
      final upper = item.name.toUpperCase();
      final badge = upper.contains('4K') || upper.contains('UHD')
          ? '4K'
          : upper.contains('H265') || upper.contains('HEVC')
              ? 'H265'
              : upper.contains('FHD') || upper.contains('1080')
                  ? 'FHD'
                  : upper.contains('HD') || upper.contains('720')
                      ? 'HD'
                      : item.kind == Kind.live
                          ? 'AO VIVO'
                          : '';
      return Container(
        key: ValueKey('sem-capa-${item.key}'),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1B2436), Color(0xFF10141F)],
          ),
        ),
        child: Stack(
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: horizontal ? 54 : 46,
                      height: horizontal ? 54 : 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        initials.isEmpty ? 'TV' : initials,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (!horizontal) ...[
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
                  ],
                ),
              ),
            ),
            if (badge.isNotEmpty)
              Positioned(
                top: 6,
                left: 6,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badge,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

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
            scaleOnFocus: scaleOnFocus,
            focusScale: focusScale,
            tvFocusStyle: tvFocusStyle,
            onLongPress: onLongPress,
            autofocus: autofocus,
            onTap: onTap,
            onFocus: onFocus,
            focusNode: focusNode,
            ensureVisibleOnFocus: ensureVisibleOnFocus,
            child: SizedBox(
              width: w,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AspectRatio(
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
                            // Decode 2x o slot lógico: na TV o card
                            // é ampliado (DPR/scale de foco 1.06) e
                            // 0.85x deixava a capa borrada. Pôster
                            // Home 132x198 -> 264x396 (TMDB w342
                            // cobre); Continuar 232x130 -> 464x261
                            // (backdrop w780 cobre). Cache de
                            // imagem limitado continua segurando
                            // a memória do Lite.
                            cacheWidth: (w * 2).round(),
                            cacheHeight:
                                (horizontal ? w * 1.125 : w * 3).round(),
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
                                  padding:
                                      const EdgeInsets.fromLTRB(10, 22, 10, 9),
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.black87
                                      ],
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
                          // Selo da versão: dublado e legendado são
                          // cards separados e precisam se distinguir
                          // na grade/busca/Home (pôster igual).
                          if (!horizontal &&
                              item.kind != Kind.live &&
                              audio != 'Áudio não informado')
                            Positioned(
                              top: 4,
                              left: 4,
                              child: IgnorePointer(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.black87,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    audio,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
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
                                child: Icon(Icons.star,
                                    color: pinkAccent, size: 18),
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
                                  valueColor:
                                      const AlwaysStoppedAnimation(pinkAccent),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (showNameBelow) ...[
                    // Barra de notas reais (referência): faixa
                    // escura colada no pôster, segmentos só com
                    // dado real; ano à direita quando existe.
                    Container(
                      height: 22,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xE60A1030)
                            : const Color(0xE6DCE7EC),
                        borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(8)),
                      ),
                      child: Row(
                        children: [
                          for (final seg
                              in _ratingSegments.take(w < 132 ? 2 : 3)) ...[
                            Text(
                              seg.$1,
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: seg.$1 == 'IMDb'
                                    ? const Color(0xFFF5C518)
                                    : muted,
                              ),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              seg.$2,
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: fg),
                            ),
                            const SizedBox(width: 7),
                          ],
                          const Spacer(),
                          if (_year.isNotEmpty &&
                              (w >= 132 || _ratingSegments.length < 2))
                            Text(
                              _year,
                              style: TextStyle(fontSize: 11, color: muted),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 30,
                      child: Text(
                        displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.15,
                          fontWeight: FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ),
                    // Versão exata (Dublado/Legendado) embaixo do
                    // nome; no Continuar, episódio + versão.
                    if (metaLine.isNotEmpty &&
                        (prog > 0 || audio != 'Áudio não informado'))
                      SizedBox(
                        height: 16,
                        child: Text(
                          metaLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: muted),
                        ),
                      ),
                  ],
                ],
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
  // Item aberto por caminho que perdeu as cópias de servidor
  // (Continuar salvo, busca, detalhe antigo): recupera o card
  // da MESMA versão (dublado não vira legendado) p/ o Servidor
  // existir no player. Variantes de outro áudio nunca entram.
  if (item.variants.isEmpty) {
    final grouped = AppState.exactCatalogVersion(item);
    if (grouped != null && grouped.variants.isNotEmpty) {
      final copies = [
        for (final v in grouped.allVersions)
          if (v.audioLabel == item.audioLabel) v,
      ];
      if (copies.length > 1) {
        final mine = copies.where((v) => v.key == item.key).firstOrNull;
        item = (mine ?? item).withVariants(copies);
      }
    }
  } else {
    // card antigo agrupado por versão: filtra p/ mesmo áudio
    final copies = [
      for (final v in item.allVersions)
        if (v.audioLabel == item.audioLabel) v,
    ];
    if (copies.length != item.allVersions.length) {
      item = item.withVariants(copies.length > 1 ? copies : const []);
    }
  }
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
  const _PlayerAction(this.icon, this.label, this.run,
      {this.group = 1, this.showLabel = false});
  final IconData icon;
  final String label;
  final VoidCallback run;
  final int group; // 1 centro, 2 direita
  final bool showLabel; // Servidor: rótulo visível, não só ícone
}

class _PlayerPageState extends State<PlayerPage> {
  // Nó de foco exclusivo do player. Sem ele, o foco primário ficava
  // no card/botão da Home/detalhes: o HardwareKeyboard tratava a
  // tecla, mas o FocusManager também a despachava e o atalho global
  // (select/enter = ActivateIntent, setas = DirectionalFocusIntent)
  // ativava/movia a tela de baixo ao mesmo tempo.
  final _keyFocusNode = FocusNode(debugLabel: 'CinemaxPlayerKeys');
  Future<void>? _mpvReady;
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
  bool _episodesMergedTried = false;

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
  // esquerdo), -4 = "Começar do início" e -3 = badge de qualidade
  // (canto superior direito, lado a lado; -4 não existe ao vivo).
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
  // legenda desligada ao abrir cada título: só liga se ele escolher
  // no menu Legenda, e a escolha vale só p/ aquela reprodução
  bool _subUserPicked = false;
  // troca de servidor (mesma versão, outra lista): mantém a
  // escolha de legenda feita nesta reprodução
  bool _preserveSubChoice = false;
  int _subSizeIdx = (prefs.getInt('sub_size') ?? 1).clamp(0, 4);
  int _subColorIdx = (prefs.getInt('sub_color') ?? 0).clamp(0, 5);
  // posição/fonte/estilo/fundo salvos; padrão continua embaixo,
  // no centro, e a legenda segue desligada ao abrir cada título
  int _subPosIdx = (prefs.getInt('sub_pos') ?? 0).clamp(0, 8);
  int _subFontIdx = (prefs.getInt('sub_font') ?? 0).clamp(0, 4);
  int _subStyleIdx = (prefs.getInt('sub_style') ?? 1).clamp(0, 3);
  int _subBgIdx = (prefs.getInt('sub_bg') ?? 2).clamp(0, 3);
  // ajuste fino de altura: -10..+10 passos (positivo = mais p/ cima)
  int _subOffset = (prefs.getInt('sub_offset') ?? 0).clamp(-10, 10);
  int _menuTab = -1; // aba do menu aberta (prévia da legenda)
  static const _subSizes = [24.0, 32.0, 40.0, 50.0, 58.0];
  static const _subSizeNames = [
    'Pequena',
    'Média',
    'Grande',
    'Extra grande',
    'Gigante',
  ];
  static const _subColors = [
    Color(0xFFFFFFFF),
    Color(0xFFFFEB3B),
    Color(0xFF4DD0E1),
    Color(0xFFA5D6A7),
    Color(0xFFF48FB1),
    Color(0xFFFFB74D),
  ];
  static const _subColorNames = [
    'Branca',
    'Amarela',
    'Ciano',
    'Verde',
    'Rosa',
    'Laranja',
  ];
  // 0-2 baixo, 3-5 meio, 6-8 cima; dentro: centro, esquerda, direita
  static const _subPosNames = [
    'Baixo (centro)',
    'Baixo (esquerda)',
    'Baixo (direita)',
    'Meio (centro)',
    'Meio (esquerda)',
    'Meio (direita)',
    'Cima (centro)',
    'Cima (esquerda)',
    'Cima (direita)',
  ];
  static const _subFonts = <String?>[
    null,
    'sans-serif',
    'serif',
    'monospace',
    'cursive',
  ];
  static const _subFontNames = [
    'Padrão',
    'Sem serifa',
    'Serifada',
    'Mono-espaçada',
    'Manuscrita',
  ];
  static const _subStyleNames = [
    'Normal',
    'Negrito',
    'Itálico',
    'Negrito itálico',
  ];
  static const _subBgNames = [
    'Sem fundo',
    'Fundo leve',
    'Fundo médio',
    'Fundo forte',
  ];
  static const _subBgAlphas = [0.0, 0.35, 0.54, 0.82];

  // Valores efetivos: com o menu de legenda aberto, a prévia usa a
  // opção destacada (antes do OK); fora dele, o salvo.
  int get _effSubPos =>
      _menuTitle != null && _menuTab == 5 ? _menuSel : _subPosIdx;
  int get _effSubFont =>
      _menuTitle != null && _menuTab == 6 ? _menuSel : _subFontIdx;
  int get _effSubStyle =>
      _menuTitle != null && _menuTab == 8 ? _menuSel : _subStyleIdx;
  int get _effSubSize =>
      _menuTitle != null && _menuTab == 3 ? _menuSel : _subSizeIdx;
  int get _effSubColor =>
      _menuTitle != null && _menuTab == 4 ? _menuSel : _subColorIdx;
  int get _effSubBg =>
      _menuTitle != null && _menuTab == 7 ? _menuSel : _subBgIdx;
  bool get _subMenuOpen =>
      _menuTitle != null && const {1, 3, 4, 5, 6, 7, 8, 9}.contains(_menuTab);
  int get _effSubOffset =>
      _menuTitle != null && _menuTab == 9 ? _menuSel - 10 : _subOffset;

  TextStyle _subtitleStyle() {
    final style = _effSubStyle;
    final bgAlpha = _subBgAlphas[_effSubBg.clamp(0, 3)];
    return TextStyle(
      height: 1.35,
      fontSize: _subSizes[_effSubSize.clamp(0, _subSizes.length - 1)],
      fontFamily: _subFonts[_effSubFont.clamp(0, _subFonts.length - 1)],
      fontWeight: style == 1 || style == 3 ? FontWeight.w700 : FontWeight.w500,
      fontStyle: style >= 2 ? FontStyle.italic : FontStyle.normal,
      color: _subColors[_effSubColor.clamp(0, _subColors.length - 1)],
      backgroundColor: Colors.black.withValues(alpha: bgAlpha),
      shadows: bgAlpha == 0
          ? const [
              Shadow(color: Colors.black, blurRadius: 6, offset: Offset(1, 1)),
              Shadow(color: Colors.black, blurRadius: 12),
            ]
          : null,
    );
  }

  /// Legenda na posição escolhida (baixo/meio/cima x centro/lado).
  /// Embaixo com HUD sobe p/ cima dos controles, como antes.
  Widget _subtitleOverlay({required bool preview}) {
    final pos = _effSubPos.clamp(0, 8);
    final vertical = pos ~/ 3; // 0 baixo, 1 meio, 2 cima
    final horizontal = pos % 3; // 0 centro, 1 esquerda, 2 direita
    final alignment = switch ((vertical, horizontal)) {
      (0, 1) => Alignment.bottomLeft,
      (0, 2) => Alignment.bottomRight,
      (1, 1) => Alignment.centerLeft,
      (1, 2) => Alignment.centerRight,
      (2, 1) => Alignment.topLeft,
      (2, 2) => Alignment.topRight,
      (1, _) => Alignment.center,
      (2, _) => Alignment.topCenter,
      _ => Alignment.bottomCenter,
    };
    final textAlign = switch (horizontal) {
      1 => TextAlign.left,
      2 => TextAlign.right,
      _ => TextAlign.center,
    };
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 200),
          padding: EdgeInsets.fromLTRB(
            24,
            ((vertical == 2 ? (controls ? 92 : 24) : 24) - _effSubOffset * 8.0)
                .clamp(0.0, 400.0),
            24,
            ((vertical == 0 ? (controls ? 196 : 18) : 24) + _effSubOffset * 8.0)
                .clamp(0.0, 400.0),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 200),
            alignment: alignment,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width *
                    (horizontal == 0 ? 0.9 : 0.68),
              ),
              child: StreamBuilder<List<String>>(
                stream: player.stream.subtitle,
                initialData: player.state.subtitle,
                builder: (_, snap) {
                  final lines = [
                    for (final line in snap.data ?? const <String>[])
                      if (line.trim().isNotEmpty) line.trim(),
                  ];
                  if (lines.isEmpty && !preview) {
                    return const SizedBox.shrink();
                  }
                  return Text(
                    lines.isEmpty ? 'Legenda de exemplo' : lines.join('\n'),
                    textAlign: textAlign,
                    style: _subtitleStyle(),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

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
    _mpvReady = _configureMpv();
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
        // Servidores IPTV costumam recusar UA generico e derrubar
        // conexao ociosa: UA de app de TV + reconexao automatica
        // do demuxer (redirecionamentos http/https o mpv ja segue).
        await safe('user-agent', 'Cinemax/3.0 (Linux; Android TV) IPTV Player');
        await safe('demuxer-lavf-o',
            'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5');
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
      // título novo: legenda volta desligada (reabrir o mesmo título
      // por erro/qualidade mantém a escolha feita na reprodução;
      // trocar de servidor também mantém)
      if (!_preserveSubChoice) _subUserPicked = false;
      _preserveSubChoice = false;
    }
    // abertura travada (rede/mídia): recupera uma vez por abertura —
    // desce a qualidade se houver faixa menor, senão cai p/ o erro
    // com "Tentar de novo" (sem girar para sempre)
    // Decoder/buffer/OpenSL/OpenGL das Configurações aplicados
    // ANTES de abrir o stream (antes corriam em paralelo e o mpv
    // podia ignorar no primeiro vídeo). Teto curto: configuração
    // travada nunca segura a abertura.
    try {
      await _mpvReady?.timeout(const Duration(seconds: 3));
    } catch (_) {}
    if (!mounted || _closing || token != _openToken) return;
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
    // legenda desligada por padrão: o motor pode auto-selecionar a
    // faixa ao carregar, então desliga já e confirma nas primeiras
    // passadas — a menos que ele já tenha escolhido no menu
    if (!_subUserPicked) {
      player.setSubtitleTrack(SubtitleTrack.no());
      for (final wait in [600, 1600, 3200]) {
        Future.delayed(Duration(milliseconds: wait), () {
          if (!mounted || token != _openToken || _subUserPicked) return;
          if (player.state.track.subtitle.id != 'no') {
            player.setSubtitleTrack(SubtitleTrack.no());
          }
        });
      }
    }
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
    // Próximo/anterior mantém a MESMA versão e, se der, a
    // mesma lista: assistindo dublado, o próximo abre dublado
    // (nunca cai no legendado). Se a fila trouxe outra versão,
    // procura o mesmo episódio na versão atual.
    if (next.audioLabel != item.audioLabel &&
        item.audioLabel != 'Áudio não informado') {
      Item? sameVersion;
      for (final e in episodesAll) {
        if (e.season != next.season ||
            e.episode != next.episode ||
            e.audioLabel != item.audioLabel) {
          continue;
        }
        if (e.sourceId == item.sourceId) {
          sameVersion = e;
          break;
        }
        sameVersion ??= e;
      }
      if (sameVersion != null) next = sameVersion;
    }
    // mesma lista primeiro entre os servidores deste episódio
    if (next.variants.length > 1 && next.sourceId != item.sourceId) {
      for (final v in next.variants) {
        if (v.sourceId == item.sourceId && v.audioLabel == item.audioLabel) {
          next = v.withVariants(next.variants);
          break;
        }
      }
    }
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
    // Já reuniu as temporadas uma vez e há fila: nada a buscar.
    if (_episodesMergedTried && queue.isNotEmpty) return;
    _episodesLoading = true;
    try {
      bool sameVersion(Item e) =>
          item.audioLabel == 'Áudio não informado' ||
          e.audioLabel == item.audioLabel;
      var eps = episodesAll.where(sameVersion).toList();
      if (eps.length <= 1) {
        final key = seriesKey(item.series.isNotEmpty ? item.series : item.name);
        eps = (AppState.catalog?.episodesBySeries[key] ?? const <Item>[])
            .where(sameVersion)
            .toList();
      }
      if (!_episodesMergedTried) {
        _episodesMergedTried = true;
        // Reúne as temporadas cadastradas separadas no painel
        // (só desta versão): sem isso o próximo episódio
        // parava no fim da Temporada 1.
        final merged = await loadSeriesEpisodesMerged(item);
        if (merged.length >= eps.length && merged.isNotEmpty) eps = merged;
      }
      if (eps.length > 1 && mounted && !_closing) {
        final seen = <String>{};
        final clean = eps
            .where((e) =>
                e.episode == 0 ||
                seen.add('${e.season}x${e.episode}|${e.audioLabel}'))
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

  /// Botão "Começar do início" (ao lado do Auto): volta o filme/
  /// episódio p/ o começo, continua tocando e o progresso salvo
  /// volta junto (reabrir não retoma do ponto antigo).
  void _restartFromBeginning() {
    if (isLive) {
      _feedback('Ao vivo não tem como voltar ao início.');
      return;
    }
    countdownTimer?.cancel();
    nextCountdown = -1;
    nextCancelled = false;
    _completedHandledKey = '';
    _scrubMode = false;
    _scrubPreview = null;
    _userSeeked = true; // retomada antiga não puxa de volta
    _resumeTargetMs = 0;
    _seekTarget = Duration.zero;
    _seekAt = DateTime.now();
    _lastKnownPosMs = 0;
    AppState.resetProgress(item, player.state.duration.inMilliseconds);
    if (error) {
      retries = 0;
      _open(item); // reabre do começo, sem retomar
    } else {
      player.seek(Duration.zero);
      player.play();
    }
    _say('Começando do início');
    _showControls();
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
      _menuTab = -1;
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
      _menuTab = -1;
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

  /// Troca de servidor: mesmo conteúdo, mesma versão, outra
  /// lista — mantendo o ponto onde estava e a legenda
  /// escolhida, sem sair do player. (Troca de versão
  /// dublado/legendado foi removida a pedido do Fábio.)
  Future<void> _switchServerCopy(Item copy, {required String sayLabel}) async {
    if (copy.key == item.key) return;
    _errorToken++; // cancela reconexão pendente da fonte que falhou
    _saveProgress(forceWrite: true);
    final posMs = player.state.position.inMilliseconds;
    final wasPlaying = player.state.playing;
    setState(() {
      item = copy.withVariants(item.allVersions);
      retries = 0;
      error = false;
    });
    _preserveSubChoice = true;
    _say(sayLabel);
    await _open(
      item,
      resume: true,
      resumeMs: posMs > 3000 ? posMs : _lastKnownPosMs,
    );
    if (!wasPlaying && mounted && !_closing) {
      await player.pause();
    }
  }

  /// Cópia deste conteúdo em outra lista, MESMA versão,
  /// p/ trocar de servidor quando o vídeo falha/trava.
  /// Outra versão (dublado x legendado) nunca é servidor.
  Item? get _otherServerCopy {
    for (final v in item.allVersions) {
      if (v.key == item.key || v.sourceId == item.sourceId) continue;
      if (v.audioLabel == item.audioLabel) return v;
    }
    return null;
  }

  Future<void> _switchServer() async {
    final other = _otherServerCopy;
    if (other == null) return;
    await _switchServerCopy(
      other,
      sayLabel: 'Servidor: ${sourceNameOf(other)}',
    );
  }

  // Áudio, Servidor (quando há outra lista), Legenda e
  // Qualidade numa opção só: ←/→ alterna entre eles. Sem
  // troca de versão dublado/legendado (removida a pedido).
  void _audioSubtitleMenu({int tab = 0}) {
    _menuTab = tab;
    final hasServers = item.hasOtherServer;
    if (tab == 11 && hasServers) {
      // Servidor: mesmo conteúdo, mesma versão, outra lista
      // (troca rápida quando o vídeo falha/trava, no ponto)
      final copies = [
        for (final v in item.allVersions)
          if (v.audioLabel == item.audioLabel) v,
      ];
      final cur = copies.indexWhere((v) => v.key == item.key);
      _openMenu(
        'Servidor  (→ Legenda)',
        [
          for (final v in copies)
            '${sourceNameOf(v)}${v.key == item.key ? '  ✓' : ''}',
        ],
        (i) async => _switchServerCopy(
          copies[i],
          sayLabel: 'Servidor: ${sourceNameOf(copies[i])}',
        ),
        'Este conteúdo só existe nesta lista.',
        alt: () => _audioSubtitleMenu(tab: 1),
        initialSel: cur < 0 ? 0 : cur,
        hint: '↑ ↓ escolher servidor • OK confirmar • Voltar fechar',
      );
    } else if (tab == 0) {
      final tracks = player.state.tracks.audio
          .where((t) => t.id != 'auto' && t.id != 'no')
          .toList();
      final cur = tracks.indexWhere(
        (t) => t.id == player.state.track.audio.id,
      );
      _openMenu(
        hasServers ? 'Áudio  (→ Servidor)' : 'Áudio  (→ Legenda)',
        tracks.isEmpty
            ? ['Áudio padrão']
            : [for (final t in tracks) _trackLabel(t.title, t.language, t.id)],
        (i) async {
          if (tracks.isNotEmpty) await player.setAudioTrack(tracks[i]);
        },
        'Sem opção de áudio neste vídeo.',
        alt: () => _audioSubtitleMenu(tab: hasServers ? 11 : 1),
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
        'Legenda  (→ Posição)',
        [
          'Desligadas',
          for (final t in tracks) _trackLabel(t.title, t.language, t.id),
        ],
        (i) async {
          // escolha dele vale p/ esta reprodução (não é desligada
          // pelas confirmações de abertura nem por reconexão)
          _subUserPicked = true;
          await player
              .setSubtitleTrack(i == 0 ? SubtitleTrack.no() : tracks[i - 1]);
        },
        'Sem legenda neste vídeo.',
        alt: () => _audioSubtitleMenu(tab: 5),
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
        'Cor da legenda  (→ Fundo)',
        [
          for (var i = 0; i < _subColorNames.length; i++)
            '${_subColorNames[i]}${i == _subColorIdx ? '  ✓' : ''}',
        ],
        (i) async {
          setState(() => _subColorIdx = i);
          prefs.setInt('sub_color', i);
        },
        'Sem opção de cor.',
        alt: () => _audioSubtitleMenu(tab: 7),
        initialSel: _subColorIdx,
      );
    } else if (tab == 5) {
      // Posição da legenda (salva): baixo/meio/cima, centro/lados.
      // A prévia atrás do menu acompanha a opção destacada.
      _openMenu(
        'Posição da legenda  (→ Altura fina)',
        [
          for (var i = 0; i < _subPosNames.length; i++)
            '${_subPosNames[i]}${i == _subPosIdx ? '  ✓' : ''}',
        ],
        (i) async {
          setState(() => _subPosIdx = i);
          prefs.setInt('sub_pos', i);
        },
        'Sem opção de posição.',
        alt: () => _audioSubtitleMenu(tab: 9),
        initialSel: _subPosIdx,
      );
    } else if (tab == 9) {
      // Altura fina da legenda: sobe/desce de pouquinho até ficar
      // onde ele quer, com prévia ao vivo e salvo p/ próximos.
      _openMenu(
        'Altura da legenda  (→ Fonte)',
        [
          for (var i = -10; i <= 10; i++)
            '${i == 0 ? 'Altura padrão' : i > 0 ? '$i passo${i == 1 ? '' : 's'} p/ cima' : '${-i} passo${i == -1 ? '' : 's'} p/ baixo'}${i == _subOffset ? '  ✓' : ''}',
        ],
        (i) async {
          setState(() => _subOffset = i - 10);
          prefs.setInt('sub_offset', i - 10);
        },
        'Sem opção de altura.',
        alt: () => _audioSubtitleMenu(tab: 6),
        initialSel: _subOffset + 10,
        hint: '↑ ↓ sobe/desce a legenda • OK confirmar • Voltar fechar',
      );
    } else if (tab == 6) {
      // Fonte da legenda (salva): famílias do próprio aparelho,
      // sem baixar nada.
      _openMenu(
        'Fonte da legenda  (→ Estilo)',
        [
          for (var i = 0; i < _subFontNames.length; i++)
            '${_subFontNames[i]}${i == _subFontIdx ? '  ✓' : ''}',
        ],
        (i) async {
          setState(() => _subFontIdx = i);
          prefs.setInt('sub_font', i);
        },
        'Sem opção de fonte.',
        alt: () => _audioSubtitleMenu(tab: 8),
        initialSel: _subFontIdx,
      );
    } else if (tab == 8) {
      _openMenu(
        'Estilo da legenda  (→ Tamanho)',
        [
          for (var i = 0; i < _subStyleNames.length; i++)
            '${_subStyleNames[i]}${i == _subStyleIdx ? '  ✓' : ''}',
        ],
        (i) async {
          setState(() => _subStyleIdx = i);
          prefs.setInt('sub_style', i);
        },
        'Sem opção de estilo.',
        alt: () => _audioSubtitleMenu(tab: 3),
        initialSel: _subStyleIdx,
      );
    } else if (tab == 7) {
      _openMenu(
        'Fundo da legenda  (→ Qualidade)',
        [
          for (var i = 0; i < _subBgNames.length; i++)
            '${_subBgNames[i]}${i == _subBgIdx ? '  ✓' : ''}',
        ],
        (i) async {
          setState(() => _subBgIdx = i);
          prefs.setInt('sub_bg', i);
        },
        'Sem opção de fundo.',
        alt: () => _audioSubtitleMenu(tab: 2),
        initialSel: _subBgIdx,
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

  // Barra inferior limpa (pedido do Fábio: sem Episódios e sem
  // Você também pode gostar no player): centro voltar/pausa/
  // avançar, direita servidor/legendas/tela cheia (sem
  // Versão e sem volume no OSD, pedidos dele: volume é do
  // controle da TV/Fire Stick). Seta ← de sair e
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
      if (item.hasOtherServer)
        _PlayerAction(
          Icons.dns_outlined,
          'Servidor',
          () => _audioSubtitleMenu(tab: 11),
          group: 2,
          showLabel: true,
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

    // erro: ←/→ escolhe, OK confirma. Com o mesmo conteúdo em
    // outra lista, "Trocar de servidor" aparece já na primeira
    // falha (sem esperar as reconexões nem sair do player).
    if (error && (retries >= 3 || item.hasOtherServer)) {
      final options = item.hasOtherServer ? 3 : 2;
      if (k == LogicalKeyboardKey.arrowLeft) {
        setState(() => _errorSel = (_errorSel - 1 + options) % options);
      } else if (k == LogicalKeyboardKey.arrowRight) {
        setState(() => _errorSel = (_errorSel + 1) % options);
      } else if (isSelect && !repeat) {
        final sel = _errorSel.clamp(0, options - 1);
        if (item.hasOtherServer && sel == 0) {
          unawaited(_switchServer());
          _showControls();
        } else if (sel == (item.hasOtherServer ? 1 : 0)) {
          _errorToken++;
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
      } else if (controls && _sel == -4) {
        _restartFromBeginning(); // botão ao lado do Auto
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
        // topo: sair ← → Começar do início ← → Auto (ao vivo pula -4)
        if (dir > 0) setState(() => _sel = isLive ? -3 : -4);
        _showControls();
      } else if (controls && _sel == -4) {
        setState(() => _sel = dir < 0 ? -2 : -3);
        _showControls();
      } else if (controls && _sel == -3) {
        if (dir < 0) setState(() => _sel = isLive ? -2 : -4);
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
      if (_sel == -2 || _sel == -4 || _sel == -3) {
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
            width: a.showLabel ? null : 52,
            height: 52,
            padding: a.showLabel
                ? const EdgeInsets.symmetric(horizontal: 14)
                : EdgeInsets.zero,
            decoration: BoxDecoration(
              // ícone limpo sobre o vídeo (referência); só o
              // foco ganha o círculo escuro com borda branca.
              // Servidor é pílula com rótulo em português:
              // ícone sozinho ele não achava.
              color: selected
                  ? darkButton
                  : (a.showLabel ? Colors.black54 : Colors.transparent),
              shape: a.showLabel ? BoxShape.rectangle : BoxShape.circle,
              borderRadius: a.showLabel ? BorderRadius.circular(999) : null,
              border: Border.all(
                color: selected
                    ? Colors.white
                    : (a.showLabel ? Colors.white38 : Colors.transparent),
                width: 2,
              ),
            ),
            child: a.showLabel
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(a.icon, size: 24, color: Colors.white),
                      const SizedBox(width: 7),
                      Text(
                        a.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  )
                : Icon(
                    a.icon,
                    size: a.icon == Icons.pause || a.icon == Icons.play_arrow
                        ? 34
                        : 28,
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
                                // legenda desenhada fora do Video (ver
                                // overlay abaixo): dentro dele ela
                                // ficava alta, longe da borda inferior
                                subtitleViewConfiguration:
                                    const SubtitleViewConfiguration(
                                  visible: false,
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
                    // legenda na posição escolhida (padrão: embaixo,
                    // centro, colada na parte inferior; com HUD sobe
                    // p/ cima dos controles). Com o menu de legenda
                    // aberto, quem desenha é a prévia após o menu.
                    if (!_subMenuOpen) _subtitleOverlay(preview: false),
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
                                textAlign: TextAlign.center,
                              ),
                              if (item.hasOtherServer) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Este mesmo conteúdo existe em outra '
                                  'lista. Troque de servidor sem sair '
                                  'do vídeo, no mesmo ponto.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 14),
                                ),
                              ],
                              const SizedBox(height: 14),
                              Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  for (var i = 0;
                                      i < (item.hasOtherServer ? 3 : 2);
                                      i++)
                                    ExcludeFocus(
                                      child: FilledButton(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: _errorSel == i
                                              ? accent
                                              : Colors.white24,
                                          foregroundColor: _errorSel == i
                                              ? ink
                                              : Colors.white,
                                          side: _errorSel == i
                                              ? const BorderSide(
                                                  color: Colors.white,
                                                  width: 2,
                                                )
                                              : BorderSide.none,
                                        ),
                                        onPressed: () {
                                          if (item.hasOtherServer && i == 0) {
                                            unawaited(_switchServer());
                                          } else if (i ==
                                              (item.hasOtherServer ? 1 : 0)) {
                                            _errorToken++;
                                            retries = 0;
                                            _open(item,
                                                resume: true,
                                                resumeMs: _lastKnownPosMs);
                                          } else {
                                            _closePlayer();
                                          }
                                        },
                                        child: Text(
                                          item.hasOtherServer && i == 0
                                              ? 'Trocar de servidor'
                                              : i ==
                                                      (item.hasOtherServer
                                                          ? 1
                                                          : 0)
                                                  ? 'Tentar de novo'
                                                  : 'Voltar',
                                        ),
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
                                    ? '${episodeLabel(item)}'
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
                    if (_subMenuOpen) _subtitleOverlay(preview: true),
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
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // "Começar do início" ao lado do Auto
                            // (pedido do Fábio); ao vivo não aparece.
                            if (!isLive) ...[
                              ExcludeFocus(
                                child: Tooltip(
                                  message: 'Começar do início',
                                  child: InkWell(
                                    onTap: () {
                                      setState(() => _sel = -4);
                                      _restartFromBeginning();
                                    },
                                    borderRadius: BorderRadius.circular(999),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _sel == -4
                                            ? accent
                                            : Colors.black54,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                          color: _sel == -4
                                              ? Colors.white
                                              : Colors.white38,
                                          width: _sel == -4 ? 3 : 1,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.replay,
                                            size: 18,
                                            color:
                                                _sel == -4 ? ink : Colors.white,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            'Começar do início',
                                            maxLines: 1,
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w600,
                                              color: _sel == -4
                                                  ? ink
                                                  : Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            ExcludeFocus(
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
                                      color:
                                          _sel == -3 ? accent : Colors.black54,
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
                          ],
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

  // Navegação dos detalhes igual à Home: matriz própria de linhas
  // (voltar -> Assistir -> ações -> abas -> temporadas -> episódios/
  // relacionados), um aperto = um item. Antes dependia só da
  // travessia geométrica do Flutter e a tela ficava sem rolar nem
  // mexer em nada ao abrir uma série.
  final _scroll = ScrollController();
  final _nodes = <String, FocusNode>{};
  List<(String, List<String>)> _rows = const [];
  final _rowCols = <String, int>{};
  int _rowIdx = 1, _colIdx = 0, _focusToken = 0;
  String? _lastFocusId;

  FocusNode _node(String id) {
    return _nodes.putIfAbsent(id, () {
      final node = FocusNode(debugLabel: 'detail-$id');
      node.addListener(() {
        if (!node.hasFocus) return;
        _lastFocusId = id;
        for (var r = 0; r < _rows.length; r++) {
          final c = _rows[r].$2.indexOf(id);
          if (c >= 0) {
            _rowIdx = r;
            _colIdx = c;
            _rowCols[_rows[r].$1] = c;
            break;
          }
        }
        TvNav.report(
            screen: 'detail',
            zone: _rowIdx < _rows.length ? _rows[_rowIdx].$1 : 'opcoes',
            column: _colIdx,
            element: id);
        _revealNode(node);
      });
      return node;
    });
  }

  // Só rola o mínimo p/ o item focado entrar na tela (vertical e
  // horizontal); item já visível não faz a tela pular.
  void _revealNode(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !node.hasFocus) return;
      final ctx = node.context;
      if (ctx == null) return;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final pos = box.localToGlobal(Offset.zero);
      final size = MediaQuery.of(context).size;
      final outY = pos.dy < 8 || pos.dy + box.size.height > size.height - 8;
      final outX = pos.dx < 8 || pos.dx + box.size.width > size.width - 8;
      if (outY || outX) {
        Scrollable.ensureVisible(
          ctx,
          alignment: outX && !outY ? 0.5 : 0.18,
          duration: Duration.zero,
        );
      }
    });
  }

  void _focusId(String id, [int attempt = 0]) {
    final token = ++_focusToken;
    if (attempt == 0 &&
        mounted &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      final node = _node(id);
      if (node.context != null) node.requestFocus();
      if (node.hasFocus) return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _focusToken || _playerOpen) return;
      if (!(ModalRoute.of(context)?.isCurrent ?? false)) {
        if (attempt < 20) {
          Future<void>.delayed(const Duration(milliseconds: 120), () {
            if (mounted && token == _focusToken) _focusId(id, attempt + 1);
          });
        }
        return;
      }
      final node = _node(id);
      if (node.context != null) node.requestFocus();
      if (!node.hasFocus && attempt < 30) {
        // Episódio ainda não montado (lista preguiçosa): rola um
        // pouco na direção dele e tenta de novo, sem perder o foco.
        if (id.startsWith('ep-') && _scroll.hasClients) {
          final target = (_scroll.offset + 240)
              .clamp(0.0, _scroll.position.maxScrollExtent);
          if (target != _scroll.offset) _scroll.jumpTo(target);
        }
        _focusId(id, attempt + 1);
      }
    });
  }

  void _restoreFocus() {
    if (!mounted || _playerOpen) return;
    final id = _lastFocusId ?? 'play';
    // id pode ter saído da tela (troca de aba/temporada): cai no
    // Assistir, nunca fica sem foco visível.
    final exists = _rows.any((r) => r.$2.contains(id));
    _focusId(exists ? id : 'play');
  }

  void _focusAt(int row, int col) {
    if (_rows.isEmpty) return;
    final r = row.clamp(0, _rows.length - 1);
    final ids = _rows[r].$2;
    if (ids.isEmpty) return;
    final c = col.clamp(0, ids.length - 1);
    _rowIdx = r;
    _colIdx = c;
    _rowCols[_rows[r].$1] = c;
    _focusId(ids[c]);
  }

  bool get _anyFocused => _nodes.values.any((n) => n.hasFocus);

  void _move(LogicalKeyboardKey k) {
    final up = k == LogicalKeyboardKey.arrowUp;
    final down = k == LogicalKeyboardKey.arrowDown;
    final left = k == LogicalKeyboardKey.arrowLeft;
    final right = k == LogicalKeyboardKey.arrowRight;
    TvNav.report(screen: 'detail', key: k);
    if (_rows.isEmpty) return;
    var found = false;
    for (var r = 0; r < _rows.length && !found; r++) {
      for (var c = 0; c < _rows[r].$2.length; c++) {
        if (_node(_rows[r].$2[c]).hasFocus) {
          _rowIdx = r;
          _colIdx = c;
          found = true;
          break;
        }
      }
    }
    if (!found) {
      _restoreFocus();
      return;
    }
    if (left) _focusAt(_rowIdx, _colIdx - 1);
    if (right) _focusAt(_rowIdx, _colIdx + 1);
    if (up) {
      // Extras rolado p/ baixo: cima volta a rolagem antes de
      // sair das abas p/ as ações.
      if (_rows[_rowIdx].$1 == 'tabs' &&
          _scroll.hasClients &&
          _scroll.offset > 420) {
        _scroll.jumpTo((_scroll.offset - 320).clamp(0.0, double.infinity));
      } else if (_rowIdx > 0) {
        final r = _rowIdx - 1;
        _focusAt(r, _rowCols[_rows[r].$1] ?? 0);
      } else if (_scroll.hasClients && _scroll.offset > 0) {
        _scroll.jumpTo(0);
      }
    }
    if (down) {
      if (_rowIdx < _rows.length - 1) {
        final r = _rowIdx + 1;
        _focusAt(r, _rowCols[_rows[r].$1] ?? 0);
      } else if (_scroll.hasClients) {
        // Última linha (ex.: Extras sem itens focáveis): baixo
        // continua rolando a tela até o fim.
        final target =
            (_scroll.offset + 320).clamp(0.0, _scroll.position.maxScrollExtent);
        if (target != _scroll.offset) _scroll.jumpTo(target);
      }
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || _playerOpen) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k != LogicalKeyboardKey.arrowUp &&
        k != LogicalKeyboardKey.arrowDown &&
        k != LogicalKeyboardKey.arrowLeft &&
        k != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    _move(k);
    return KeyEventResult.handled;
  }

  // Reserva igual às Configurações: sem foco nenhum, a seta/OK
  // restaura o foco em vez de parecer controle morto. Com foco, o
  // Focus da tela é o único tratador (nunca move duas vezes).
  bool _hardwareKeys(KeyEvent event) {
    if (event is KeyUpEvent || !mounted || _playerOpen) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    final k = event.logicalKey;
    final arrow = k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight;
    if (arrow) {
      if (_anyFocused) return false;
      _move(k);
      return true;
    }
    if (TvNav.isSelect(k) && !_anyFocused) {
      _restoreFocus();
      return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_hardwareKeys);
    _load();
    unawaited(_loadMeta());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_anyFocused) _focusId('play');
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_hardwareKeys);
    _scroll.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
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
      final itemSource = AppState.sourceForItem(it);
      if (it.kind == Kind.movie &&
          itemSource?.type == 'xtream' &&
          it.url.contains('/movie/')) {
        final pwd = await sourcePassword(itemSource!);
        final id = it.url.split('/').last.split('.').first;
        final data = await xtreamApi(itemSource, pwd, 'get_vod_info', {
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
      if (it.kind == Kind.series) {
        // Reúne TODAS as temporadas: painel que cadastra cada
        // temporada como série separada (series_id próprio) só
        // devolvia a temporada da entrada aberta — faltavam as
        // outras. Também soma episódios M3U do catálogo.
        episodes = await loadSeriesEpisodesMerged(it);
      }
      // também limpa duplicatas vindas do Xtream
      if (episodes.isNotEmpty) {
        final seen = <String>{};
        episodes = episodes
            .where(
              (e) =>
                  e.episode == 0 ||
                  seen.add('${e.season}x${e.episode}|${e.audioLabel}'),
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
      if (mounted) {
        setState(() => _playerOpen = false);
        _restoreFocus();
      }
    }
  }

  /// Servidores (listas) com este mesmo título: só os nomes.
  String get _serversLabel {
    final names = <String>[];
    void add(Item e) {
      final n = sourceNameOf(e);
      if (!names.contains(n)) names.add(n);
    }

    for (final v in widget.item.allVersions) {
      add(v);
    }
    for (final e in episodes) {
      for (final v in e.allVersions) {
        add(v);
      }
    }
    return names.length < 2 ? '' : names.join(' • ');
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
        if (seen.add(e.cardKey)) out.add(e);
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
    _restoreFocus();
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
    ).then((_) => _restoreFocus());
  }

  Widget _actionButton({
    required String id,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return FocusBox(
      focusNode: _node(id),
      ensureVisibleOnFocus: false,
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
          focusNode: _node('rel-$j'),
          ensureVisibleOnFocus: false,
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
    final ratingValue = displayRatingOf(it);
    final metaLine = [
      if (ratingValue != null) '⭐ ${ratingValue.toStringAsFixed(1)}',
      if (meta != null && meta!.year.isNotEmpty) meta!.year,
      if (isSeries && seasonKeys.isNotEmpty)
        seasonKeys.length == 1
            ? '1 temporada'
            : '${seasonKeys.length} temporadas',
      if (_qualityLabel.isNotEmpty) _qualityLabel,
      if (audioLabelOf(continueEp ?? it) != 'Áudio não informado')
        audioLabelOf(continueEp ?? it),
      if (_serversLabel.isNotEmpty)
        'Servidores: $_serversLabel (troque no player)',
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
    final related =
        tabName == 'Relacionados' ? _related(const {}) : const <Item>[];
    // Matriz de navegação na ordem visual da tela.
    _rows = [
      ('back', const ['back']),
      ('play', const ['play']),
      ('actions', const ['act-fav', 'act-rate', 'act-trailer']),
      ('tabs', [for (var i = 0; i < tabs.length; i++) 'tab-$i']),
      if (tabName == 'Episódios' && seasonKeys.isNotEmpty)
        ('seasons', [for (final s in seasonKeys) 'season-$s']),
      if (tabName == 'Episódios')
        for (var i = 0; i < eps.length; i++)
          ('ep-row-$i', ['ep-$i', 'ep-$i-check']),
      if (tabName == 'Relacionados' && related.isNotEmpty)
        ('related', [for (var i = 0; i < related.length; i++) 'rel-$i']),
    ];
    final size = MediaQuery.of(context).size;
    // cabeçalho cabe na tela do Lite (540p) com as abas aparecendo
    final headerH = (size.height * 0.86).clamp(400.0, 640.0);

    Widget episodeTile(Item ep, int epIdx) {
      final epWatched = AppState.isWatched(ep);
      final epProg = epWatched ? 0.0 : AppState.progressFraction(ep);
      final epDurMs = AppState.durationMsOf(ep);
      final epPosMs = AppState.progressMsOf(ep);
      final thumbs = AppState.backdropCandidates(ep);
      return Padding(
        padding: const EdgeInsets.fromLTRB(tvSafeX, 0, tvSafeX, 8),
        child: FocusBox(
          focusNode: _node('ep-$epIdx'),
          ensureVisibleOnFocus: false,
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
                            episodeLabel(ep),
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
                        focusNode: _node('ep-$epIdx-check'),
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

    return Focus(
      canRequestFocus: false,
      onKeyEvent: _handleKey,
      child: UnderPlayerIsolation(
        child: ExcludeFocus(
          excluding: _playerOpen,
          child: IgnorePointer(
            ignoring: _playerOpen,
            child: Scaffold(
              backgroundColor: opaqueBg,
              body: CustomScrollView(
                controller: _scroll,
                physics: const ClampingScrollPhysics(),
                cacheExtent: 320,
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
                            fallback: ColoredBox(
                              color: deep,
                              child: Center(
                                child: Icon(Icons.movie_outlined,
                                    size: 44, color: muted),
                              ),
                            ),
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
                              focusNode: _node('back'),
                              ensureVisibleOnFocus: false,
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
                            padding: EdgeInsets.fromLTRB(
                                tvSafeX + 4, 56, tvSafeX, 14),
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
                                      focusNode: _node('play'),
                                      autofocus: true,
                                      style: ButtonStyle(
                                        minimumSize:
                                            const WidgetStatePropertyAll(
                                                Size(240, 40)),
                                        backgroundColor:
                                            const WidgetStatePropertyAll(
                                                darkButton),
                                        foregroundColor:
                                            const WidgetStatePropertyAll(
                                                Colors.white),
                                        side: WidgetStateProperty.resolveWith(
                                          (states) => BorderSide(
                                            color: states.contains(
                                                    WidgetState.focused)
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
                                      icon: const Icon(Icons.play_arrow,
                                          size: 19),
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
                                        id: 'act-fav',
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
                                        id: 'act-rate',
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
                                        id: 'act-trailer',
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
                                        backgroundColor:
                                            const Color(0x3310233B),
                                        valueColor:
                                            const AlwaysStoppedAnimation(
                                                accent),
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
                      padding:
                          const EdgeInsets.fromLTRB(tvSafeX, 6, tvSafeX, 10),
                      child: Row(
                        children: [
                          for (var i = 0; i < tabs.length; i++) ...[
                            FocusBox(
                              focusNode: _node('tab-$i'),
                              ensureVisibleOnFocus: false,
                              onTap: () => setState(() => _tab = i),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(
                                      color: i == tab
                                          ? accent
                                          : Colors.transparent,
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
                                      focusNode: _node('season-$season'),
                                      ensureVisibleOnFocus: false,
                                      onTap: () => setState(
                                          () => selectedSeason = season),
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
                      itemBuilder: (_, i) => episodeTile(eps[i], i),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 28)),
                  ] else if (tabName == 'Relacionados')
                    SliverToBoxAdapter(
                      child: _posterRow(
                        related,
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
      ),
    );
  }
}

// agrupa séries em um cartão por série (chave normalizada, sem episódios
// soltos nem duplicatas por grafia), ordenado pelo nome limpo
List<Item> dedupeSeries(List<Item> list) {
  final byKey = <String, Item>{};
  for (final i in list) {
    // Temporada cadastrada como série separada no painel vira um
    // card só (mesmo título/áudio/ano); sem marcador de temporada,
    // cada series_id continua seu card (não mistura homônimas).
    // Mesmo series_id em categoria dublada e legendada são DOIS
    // cards (antes a chave era só o id e um sumia); sem marcador
    // de áudio, categorias diferentes também não colapsam.
    final k = i.xtreamSeriesId.isNotEmpty
        ? (seasonMarkerOf(i) != null
            ? 'xt|${seriesKey(i.series.isNotEmpty ? i.series : i.name)}'
                '|${i.audioLabel}|${_yearAnyRe.firstMatch(i.name)?.group(0) ?? ''}'
            : 'x${i.xtreamSeriesId}|${i.audioLabel}')
        : '${seriesKey(i.series.isNotEmpty ? i.series : i.name)}|${i.audioLabel}'
            '${i.audioLabel == 'Áudio não informado' ? '|${seriesKey(i.group)}' : ''}';
    final cur = byKey[k];
    if (cur == null) {
      byKey[k] = i;
    } else {
      // Um card por série, mas a capa boa de qualquer episódio/lista
      // fica: trocar só pelo id Xtream descartava logo válido.
      final curBad = isBadArtworkUrl(cur.logo, backdrop: false);
      final newBad = isBadArtworkUrl(i.logo, backdrop: false);
      final winner = (curBad && !newBad) ||
              (curBad == newBad &&
                  cur.xtreamSeriesId.isEmpty &&
                  i.xtreamSeriesId.isNotEmpty)
          ? i
          : cur;
      final donor = identical(winner, i) ? cur : i;
      // mesmo series_id em outra categoria: card presente nas
      // duas categorias via variantes (sem duplicar o card)
      final mergedVariants = <Item>[
        ...winner.allVersions,
        if (winner.xtreamSeriesId.isNotEmpty &&
            donor.xtreamSeriesId == winner.xtreamSeriesId &&
            donor.group != winner.group &&
            !winner.allVersions.any((v) => v.group == donor.group))
          donor,
      ];
      byKey[k] = winner
          .withVariants(mergedVariants.length > 1 ? mergedVariants : const [])
          .withArtwork(
            logo: isBadArtworkUrl(winner.logo, backdrop: false) &&
                    !isBadArtworkUrl(donor.logo, backdrop: false)
                ? donor.logo
                : null,
            backdrop: isBadArtworkUrl(winner.backdrop, backdrop: true) &&
                    !isBadArtworkUrl(donor.backdrop, backdrop: true)
                ? donor.backdrop
                : null,
          );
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

Future<void> openItem(BuildContext context, Item it,
    {List<Item> liveList = const []}) async {
  if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) return;
  if (it.kind == Kind.live) {
    await pushPlayer(context, item: it, liveList: liveList);
  } else {
    await Navigator.push(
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
                      style: TextStyle(
                        color: fg,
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
    final color = focused
        ? (widget.overlay ? const Color(0xFF090B10) : onFocusAccent)
        : base;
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
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: focused
                ? (widget.overlay ? Colors.white : focusAccent)
                : (widget.selected
                    ? (widget.overlay
                        ? Colors.white.withValues(alpha: 0.18)
                        : panel)
                    : Colors.transparent),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: focused
                  ? (widget.overlay ? Colors.white : focusAccent)
                  : (widget.selected
                      ? (widget.overlay
                          ? Colors.white.withValues(alpha: 0.75)
                          : fg.withValues(alpha: 0.65))
                      : Colors.transparent),
              width: focused ? 4 : 1,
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

class _CategoryTile extends StatefulWidget {
  const _CategoryTile({
    required this.label,
    required this.selected,
    required this.focusNode,
    required this.autofocus,
    required this.onTap,
    required this.onFocus,
  });
  final String label;
  final bool selected;
  final FocusNode focusNode;
  final bool autofocus;
  final VoidCallback onTap;
  final VoidCallback onFocus;
  @override
  State<_CategoryTile> createState() => _CategoryTileState();
}

class _CategoryTileState extends State<_CategoryTile> {
  bool focused = false;
  @override
  Widget build(BuildContext context) {
    final strong = focused;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        canRequestFocus: true,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        focusColor: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        onTap: widget.onTap,
        onFocusChange: (v) {
          setState(() => focused = v);
          if (v) {
            navClick();
            widget.onFocus();
          }
        },
        child: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: strong ? focusAccent : panel,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              // focada: branco sólido; selecionada sem foco: só a
              // borda branca fina (não parece focada)
              color: focused
                  ? focusAccent
                  : widget.selected
                      ? fg.withValues(alpha: 0.65)
                      : Colors.transparent,
              width: focused ? 4 : 2,
            ),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: strong ? FontWeight.w600 : FontWeight.w500,
              color: strong ? onFocusAccent : fg,
            ),
          ),
        ),
      ),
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
    this.initialGroup,
    this.fixedItems,
  });
  final String title;
  final Kind? kind; // null = tudo
  final bool favOnly;
  final bool recentOnly; // Novidades: adicionados recentemente
  // "Ver tudo" de uma fileira da Home: abre já nesta categoria,
  // com todos os conteúdos dela.
  final String? initialGroup;
  // Fileira curada da Home (Clássicos, Melhores filmes, gênero):
  // grade só com estes itens, sem coluna de categorias.
  final List<Item>? fixedItems;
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
  // Um único sistema de foco nesta tela: 0 menu, 1 categorias,
  // 2 grade, 3 ação da grade vazia. Sem travessia espacial nativa,
  // sem troca de categoria como efeito colateral de foco e sem
  // ensureVisible concorrendo com o tratador de setas.
  late int _zone = _hasCategories ? 1 : 2;
  late int _menuIdx = _selectedMenuIndex;
  int _gridLimit = 360;
  int _focusToken = 0;
  final _gridByGroup = <String, int>{};
  String? _pendingGroup;
  bool _hasPendingGroup = false;
  Timer? _catTimer;
  DateTime? _lastArrowAt;
  final _menuNodes = [for (var i = 0; i < 6; i++) FocusNode()];
  final _catNodes = <int, FocusNode>{};
  final _gridNodes = <int, FocusNode>{};
  final _emptyNode = FocusNode();
  final _catScroll = ScrollController();
  final _gridScroll = ScrollController();

  bool get _hasCategories =>
      !widget.favOnly && !widget.recentOnly && widget.fixedItems == null;
  int get _selectedMenuIndex => switch (widget.kind) {
        Kind.series => 1,
        Kind.movie => 2,
        Kind.live => 3,
        null => 0,
      };

  List<Item> get _base {
    if (widget.fixedItems != null) return widget.fixedItems!;
    final cat = AppState.catalog;
    if (cat == null) return const [];
    if (widget.recentOnly) return cat.recent;
    if (!widget.favOnly) return cat.ofKind(widget.kind);
    if (_favList == null || _favVersion != AppState.catalogVersion) {
      _favVersion = AppState.catalogVersion;
      final favs = AppState.favs;
      _favList = cat.searchPool
          .where((i) =>
              favs.contains(i.versionId) ||
              favs.contains(i.contentId) ||
              favs.contains(i.key))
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

  void _onCatalogChanged() {
    if (!mounted) return;
    // Catálogo completou atrás: categorias/grade ganham todos os
    // itens sem sair e voltar da tela, mantendo grupo e foco.
    setState(() {
      if (group != null && !_groups.contains(group)) group = null;
      _catIdx = _catIdx.clamp(0, _groups.length);
      final shown = _shown;
      _gridIdx = shown.isEmpty ? 0 : _gridIdx.clamp(0, shown.length - 1);
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialGroup != null && _hasCategories) {
      group = widget.initialGroup;
      final at = _groups.indexOf(group!);
      _catIdx = at >= 0 ? at + 1 : 0;
      if (at < 0) group = null;
    }
    if (!_hasCategories && _base.isEmpty) _zone = 3;
    AppState.catalogVersionNotifier.addListener(_onCatalogChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_catIdx > 0) _scrollCatTo(_catIdx);
      // Foco inicial garantido (categoria profunda do "Ver tudo"
      // pode não estar montada p/ o autofocus do tile).
      if (_hasCategories) {
        _focusCat(_catIdx, applyNow: true);
      } else if (_shown.isNotEmpty) {
        _focusGrid(_gridIdx);
      }
      EnrichmentQueue.enqueue(_base.take(8));
      // Abriu pelo cache enxuto: completa a lista agora (deduplicado
      // se já estiver baixando; erro mantém o salvo — SWR).
      if (!AppState.catalogComplete) ensureCatalogComplete();
    });
  }

  @override
  void dispose() {
    AppState.catalogVersionNotifier.removeListener(_onCatalogChanged);
    for (final n in _menuNodes) {
      n.dispose();
    }
    for (final n in _catNodes.values) {
      n.dispose();
    }
    for (final n in _gridNodes.values) {
      n.dispose();
    }
    _catTimer?.cancel();
    _emptyNode.dispose();
    _catScroll.dispose();
    _gridScroll.dispose();
    super.dispose();
  }

  // Listas preguiçosas: o destino pode ainda não estar montado no
  // frame da seta. Rolamos primeiro e tentamos de novo por alguns
  // frames; um toque mais novo cancela a tentativa anterior.
  void _requestFocus(FocusNode node, int token, [int attempt = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          token != _focusToken ||
          topRouteIsPlayer.value ||
          !(ModalRoute.of(context)?.isCurrent ?? false)) {
        return;
      }
      if (node.context != null) node.requestFocus();
      if (!node.hasFocus && attempt < 8) {
        _requestFocus(node, token, attempt + 1);
      }
    });
  }

  void _scrollCatTo(int i) {
    if (!_catScroll.hasClients) return;
    final pos = _catScroll.position;
    final target = (6 + i * 56.0 - pos.viewportDimension * 0.35)
        .clamp(0.0, pos.maxScrollExtent);
    _catScroll.jumpTo(target);
  }

  void _scrollGridTo(int i) {
    if (!_gridScroll.hasClients) return;
    final pos = _gridScroll.position;
    final screenW = MediaQuery.of(context).size.width;
    final gridW = screenW - (_hasCategories ? 292 : 0) - 24;
    final cellW = gridW / _cols;
    final aspect = widget.kind == Kind.live ? 1.66 : 0.66;
    final rowH = cellW / aspect;
    final row = i ~/ _cols;
    final target = (12 + row * rowH - pos.viewportDimension * 0.32)
        .clamp(0.0, pos.maxScrollExtent);
    _gridScroll.jumpTo(target);
  }

  void _focusMenu(int i) {
    _zone = 0;
    _menuIdx = i.clamp(0, _menuNodes.length - 1);
    TvNav.report(
        screen: widget.title, zone: 'topo', column: _menuIdx, element: 'menu');
    final token = ++_focusToken;
    _menuNodes[_menuIdx].requestFocus();
    _requestFocus(_menuNodes[_menuIdx], token);
  }

  void _applyGroup(String? g) {
    _catTimer?.cancel();
    _hasPendingGroup = false;
    _pendingGroup = null;
    if (g == group) return;
    _gridByGroup[group ?? ''] = _gridIdx;
    setState(() {
      group = g;
      _gridIdx = _gridByGroup[g ?? ''] ?? 0;
      _gridLimit = 360;
      final shown = _shown;
      if (shown.isNotEmpty) {
        _gridIdx = _gridIdx.clamp(0, shown.length - 1);
        if (_gridIdx >= _gridLimit) {
          _gridLimit = ((_gridIdx ~/ 360) + 1) * 360;
        }
      } else {
        _gridIdx = 0;
      }
    });
    if (_gridScroll.hasClients) {
      if (_gridIdx == 0) {
        _gridScroll.jumpTo(0);
      } else {
        _scrollGridTo(_gridIdx);
      }
    }
  }

  void _focusCat(int i, {bool applyNow = false}) {
    if (!_hasCategories) return;
    final total = _groups.length + 1;
    _zone = 1;
    _catIdx = i.clamp(0, total - 1);
    final g = _catIdx == 0 ? null : _groups[_catIdx - 1];
    if (g != group) {
      if (applyNow) {
        _applyGroup(g);
      } else {
        // Segurando ↓ nas categorias, a grade só troca quando parar
        // (reconstruir a cada passo travava o Lite); → aplica já.
        _pendingGroup = g;
        _hasPendingGroup = true;
        _catTimer?.cancel();
        _catTimer = Timer(const Duration(milliseconds: 240), () {
          if (mounted && _hasPendingGroup) _applyGroup(_pendingGroup);
        });
      }
    }
    TvNav.report(
        screen: widget.title,
        zone: 'categorias',
        column: _catIdx,
        element: g ?? 'Todas');
    _scrollCatTo(_catIdx);
    final token = ++_focusToken;
    _catNode(_catIdx).requestFocus();
    _requestFocus(_catNode(_catIdx), token);
  }

  void _focusGrid(int i) {
    if (_hasPendingGroup) _applyGroup(_pendingGroup);
    final shown = _shown;
    if (shown.isEmpty) {
      _focusEmpty();
      return;
    }
    _zone = 2;
    _gridIdx = i.clamp(0, shown.length - 1);
    _gridByGroup[group ?? ''] = _gridIdx;
    // Paginação: a grade monta só até o limite atual; aproximar do
    // fim libera o próximo bloco, até alcançar todos os itens.
    if (_gridIdx >= _gridLimit - _cols * 2 && _gridLimit < shown.length) {
      setState(() {
        _gridLimit = min(shown.length, _gridLimit + 360);
      });
    }
    TvNav.report(
        screen: widget.title,
        zone: 'grade',
        column: _gridIdx % _cols,
        element: shown[_gridIdx].name);
    _scrollGridTo(_gridIdx);
    final token = ++_focusToken;
    _gridNode(_gridIdx).requestFocus();
    _requestFocus(_gridNode(_gridIdx), token);
  }

  void _focusEmpty() {
    _zone = 3;
    TvNav.report(
        screen: widget.title, zone: 'grade', column: 0, element: 'vazia');
    final token = ++_focusToken;
    _emptyNode.requestFocus();
    _requestFocus(_emptyNode, token);
  }

  void _restoreFocus() {
    if (!mounted) return;
    if (_zone == 0) {
      _focusMenu(_menuIdx);
    } else if (_zone == 1 && _hasCategories) {
      _focusCat(_catIdx);
    } else if (_shown.isEmpty) {
      _focusEmpty();
    } else {
      _focusGrid(_gridIdx);
    }
  }

  Future<void> _openGridItem(
      int i, List<Item> shown, List<Item> liveList) async {
    _zone = 2;
    _gridIdx = i;
    await openItem(context, shown[i], liveList: liveList);
    if (mounted) {
      setState(() {});
      _restoreFocus();
    }
  }

  // Só keydown/repeat (nunca keyup): uma pressão = um movimento,
  // inclusive segurando a seta. Bordas são previsíveis: não salta
  // de linha nem cai em outra região sem a seta correspondente.
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (event is KeyRepeatEvent) {
      final now = DateTime.now();
      if (_lastArrowAt != null &&
          now.difference(_lastArrowAt!) < const Duration(milliseconds: 55)) {
        return KeyEventResult.handled;
      }
      _lastArrowAt = now;
    }
    final up = k == LogicalKeyboardKey.arrowUp;
    final down = k == LogicalKeyboardKey.arrowDown;
    final left = k == LogicalKeyboardKey.arrowLeft;
    final right = k == LogicalKeyboardKey.arrowRight;
    if (!up && !down && !left && !right) return KeyEventResult.ignored;
    TvNav.report(screen: widget.title, key: k);
    if (topRouteIsPlayer.value ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return KeyEventResult.handled;
    }
    switch (_zone) {
      case 0: // menu
        if (left) _focusMenu(_menuIdx - 1);
        if (right) _focusMenu(_menuIdx + 1);
        if (down) {
          if (_hasCategories) {
            _focusCat(_catIdx);
          } else {
            _focusGrid(_gridIdx);
          }
        }
      case 1: // categorias
        if (up) {
          if (_catIdx == 0) {
            _focusMenu(_menuIdx);
          } else {
            _focusCat(_catIdx - 1);
          }
        }
        if (down) _focusCat(_catIdx + 1);
        if (right) _focusGrid(_gridIdx);
      case 3: // ação da grade vazia
        if (up) _focusMenu(_menuIdx);
        if (left && _hasCategories) _focusCat(_catIdx);
      default: // grade
        final shown = _shown;
        if (shown.isEmpty) {
          _focusEmpty();
          break;
        }
        final i = _gridIdx.clamp(0, shown.length - 1);
        final col = i % _cols;
        final row = i ~/ _cols;
        final lastRow = (shown.length - 1) ~/ _cols;
        if (left) {
          if (col > 0) {
            _focusGrid(i - 1);
          } else if (_hasCategories) {
            _focusCat(_catIdx);
          }
        }
        if (right && col < _cols - 1 && i + 1 < shown.length) {
          _focusGrid(i + 1);
        }
        if (up) {
          if (row == 0) {
            _focusMenu(_menuIdx);
          } else {
            _focusGrid(i - _cols);
          }
        }
        if (down && row < lastRow) {
          _focusGrid(min(i + _cols, shown.length - 1));
        }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    final groups = _groups;
    final shown = _shown;
    final liveList = widget.kind == Kind.live ? shown : const <Item>[];
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _handleKey,
      child: UnderPlayerIsolation(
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
            focusNodes: _menuNodes,
            onFocusIndex: (i) {
              _zone = 0;
              _menuIdx = i;
            },
            onSelect: (id) => navigateFromMenu(
              context,
              id,
              onReturn: () {
                if (mounted) {
                  setState(() {});
                  _restoreFocus();
                }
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
                      padding:
                          const EdgeInsets.fromLTRB(tvSafeX, 16, tvSafeX, 8),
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
                          Flexible(
                            child: Text(
                              AppState.catalogStatusLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              style: TextStyle(fontSize: 14, color: muted),
                            ),
                          ),
                          const SizedBox(width: 16),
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
                          if (_hasCategories)
                            SizedBox(
                              width: 292,
                              child: ListView.builder(
                                controller: _catScroll,
                                cacheExtent: 240,
                                padding:
                                    const EdgeInsets.fromLTRB(12, 6, 8, 20),
                                itemExtent: 56,
                                itemCount: groups.length + 1,
                                itemBuilder: (_, i) {
                                  final g = i == 0 ? null : groups[i - 1];
                                  final selected = group == g;
                                  return _CategoryTile(
                                    label: g ?? 'Todas',
                                    selected: selected,
                                    focusNode: _catNode(i),
                                    autofocus: i == _catIdx,
                                    onFocus: () {
                                      _zone = 1;
                                      _catIdx = i;
                                    },
                                    onTap: () {
                                      _focusCat(i, applyNow: true);
                                      _focusGrid(_gridIdx);
                                    },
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
                                            style: TextStyle(
                                                fontSize: 18, color: fg),
                                          ),
                                          const SizedBox(height: 16),
                                          FilledButton.icon(
                                            focusNode: _emptyNode,
                                            autofocus: !_hasCategories,
                                            onPressed: () => navigateFromMenu(
                                              context,
                                              'add',
                                              onReturn: () {
                                                if (mounted) {
                                                  setState(() {});
                                                  _restoreFocus();
                                                }
                                              },
                                            ),
                                            icon:
                                                const Icon(Icons.playlist_add),
                                            label:
                                                const Text('Adicionar lista'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : GridView.builder(
                                    controller: _gridScroll,
                                    cacheExtent: 300,
                                    padding: const EdgeInsets.fromLTRB(
                                        12, 12, 12, 48),
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: _cols,
                                      // aspecto casado com o card (pôster 2:3 /
                                      // banner 16:9 + respiro de foco); o gap
                                      // vem só do padding do card, consistente
                                      childAspectRatio: widget.kind == Kind.live
                                          ? 1.66
                                          : 0.66,
                                      crossAxisSpacing: 0,
                                      mainAxisSpacing: 0,
                                    ),
                                    itemCount: min(shown.length, _gridLimit),
                                    itemBuilder: (_, i) => Poster(
                                      key:
                                          ValueKey('grade-${shown[i].cardKey}'),
                                      item: shown[i],
                                      horizontal: widget.kind == Kind.live,
                                      width: posterCardWidth,
                                      focusNode: _gridNode(i),
                                      autofocus: !_hasCategories && i == 0,
                                      ensureVisibleOnFocus: false,
                                      scaleOnFocus: false,
                                      onFocus: () {
                                        _zone = 2;
                                        _gridIdx = i;
                                      },
                                      onTap: () =>
                                          _openGridItem(i, shown, liveList),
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
  // Teclado com nós próprios e matriz de setas: um aperto = uma
  // tecla, fileiras de baixo (espaço/apagar/limpar) sempre
  // alcançáveis — antes o Wrap cortava fora da tela e o controle
  // não descia até elas.
  final _keyNodes = [for (var i = 0; i < keys.length + 2; i++) FocusNode()];
  final _keyScroll = ScrollController();
  DateTime? _lastKeyArrowAt;
  int _keyCols = 6;
  final _queryNode = FocusNode();
  // Resultados com matriz própria (antes era travessia geométrica:
  // voltar dos resultados p/ o teclado/campo era imprevisível).
  final _resultNodes = <int, FocusNode>{};
  int _resultIdx = 0;
  int _lastKeyIdx = 0;
  DateTime? _lastResultArrowAt;
  FocusNode _resultNode(int i) =>
      _resultNodes.putIfAbsent(i, () => FocusNode());

  // OK no campo abre o teclado do aparelho (da p/ colar texto);
  // Pesquisar/Concluir fecha e joga o foco no primeiro resultado.
  // O teclado proprio continua disponivel logo abaixo.
  Future<void> _openDeviceKeyboard() async {
    final controller = TextEditingController(text: query);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Buscar'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 1,
          textInputAction: TextInputAction.search,
          decoration:
              const InputDecoration(hintText: 'Filme, série, canal, ator...'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('Pesquisar')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    _setQuery(value.trim().toUpperCase());
    // debounce de 300ms + respiro: foca o primeiro resultado
    Timer(const Duration(milliseconds: 550), () {
      if (!mounted) return;
      if (results.isNotEmpty) {
        _resultNode(0).requestFocus();
      } else {
        _queryNode.requestFocus();
      }
    });
  }

  // Posição (fileira, coluna inicial, largura em colunas) de cada
  // tecla: letras/números/espaço ocupam 1, Apagar e Limpar ocupam 2.
  List<(int, int, int)> _keyCells(int cols) {
    final cells = <(int, int, int)>[];
    var row = 0, col = 0;
    for (var i = 0; i < keys.length + 2; i++) {
      final span = i >= keys.length ? 2 : 1;
      if (col + span > cols) {
        row++;
        col = 0;
      }
      cells.add((row, col, span));
      col += span;
      if (col >= cols) {
        row++;
        col = 0;
      }
    }
    return cells;
  }

  KeyEventResult _handleKeyArrow(KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    final isArrow = k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight;
    if (!isArrow) return KeyEventResult.ignored;
    final idx = _keyNodes.indexWhere((n) => n.hasFocus);
    if (idx < 0) return KeyEventResult.ignored;
    final now = DateTime.now();
    if (event is KeyRepeatEvent &&
        _lastKeyArrowAt != null &&
        now.difference(_lastKeyArrowAt!) < const Duration(milliseconds: 130)) {
      return KeyEventResult.handled;
    }
    _lastKeyArrowAt = now;
    final cells = _keyCells(_keyCols);
    final (row, col, span) = cells[idx];
    int? target;
    if (k == LogicalKeyboardKey.arrowLeft) {
      if (col == 0) return KeyEventResult.handled;
      target = idx - 1;
    } else if (k == LogicalKeyboardKey.arrowRight) {
      if (col + span >= _keyCols) {
        // Borda direita: destino explícito (1º resultado), nunca a
        // travessia automática do Flutter, que pulava p/ onde
        // queria. Sem resultados, fica na tecla.
        if (results.isNotEmpty) _resultNode(0).requestFocus();
        return KeyEventResult.handled;
      }
      target = idx + 1;
    } else if (k == LogicalKeyboardKey.arrowUp) {
      if (row == 0) {
        // Primeira fileira: cima vai ao campo de busca, explícito.
        _queryNode.requestFocus();
        return KeyEventResult.handled;
      }
      var bestDist = 1 << 30;
      for (var i = 0; i < cells.length; i++) {
        if (cells[i].$1 != row - 1) continue;
        final center = cells[i].$2 + cells[i].$3 / 2;
        final dist = ((center - (col + span / 2)) * 10).round().abs();
        if (dist < bestDist) {
          bestDist = dist;
          target = i;
        }
      }
    } else {
      final maxRow = cells.last.$1;
      if (row >= maxRow) return KeyEventResult.handled;
      var bestDist = 1 << 30;
      for (var i = 0; i < cells.length; i++) {
        if (cells[i].$1 != row + 1) continue;
        final center = cells[i].$2 + cells[i].$3 / 2;
        final dist = ((center - (col + span / 2)) * 10).round().abs();
        if (dist < bestDist) {
          bestDist = dist;
          target = i;
        }
      }
    }
    if (target == null || target == idx) return KeyEventResult.handled;
    _keyNodes[target].requestFocus();
    return KeyEventResult.handled;
  }

  // Setas nos resultados: um toque = um card (repeat com respiro),
  // esquerda na 1ª coluna volta à última tecla do teclado, cima
  // na 1ª fileira volta ao campo. Nunca travessia geométrica.
  KeyEventResult _handleResultArrow(KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    final isArrow = k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight;
    if (!isArrow || results.isEmpty) return KeyEventResult.ignored;
    final now = DateTime.now();
    if (event is KeyRepeatEvent &&
        _lastResultArrowAt != null &&
        now.difference(_lastResultArrowAt!) <
            const Duration(milliseconds: 55)) {
      return KeyEventResult.handled;
    }
    _lastResultArrowAt = now;
    final w = MediaQuery.of(context).size.width;
    final gridW = w - (w < 900 ? 280 : 330) - 24 - tvSafeX;
    final cols = max(1, (gridW / 150).ceil());
    final len = min(results.length, 120);
    final i = _resultIdx.clamp(0, len - 1);
    final col = i % cols;
    final row = i ~/ cols;
    if (k == LogicalKeyboardKey.arrowLeft) {
      if (col == 0) {
        _keyNodes[_lastKeyIdx].requestFocus();
      } else {
        _resultNode(i - 1).requestFocus();
      }
    } else if (k == LogicalKeyboardKey.arrowRight) {
      if (col < cols - 1 && i + 1 < len) _resultNode(i + 1).requestFocus();
    } else if (k == LogicalKeyboardKey.arrowUp) {
      if (row == 0) {
        _queryNode.requestFocus();
      } else {
        _resultNode(i - cols).requestFocus();
      }
    } else if (row < (len - 1) ~/ cols) {
      _resultNode(min(i + cols, len - 1)).requestFocus();
    }
    return KeyEventResult.handled;
  }

  // Campo de busca: baixo desce à última tecla, direita vai ao
  // primeiro resultado (explícito, sem travessia geométrica).
  KeyEventResult _handleQueryArrow(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _keyNodes[_lastKeyIdx].requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
        results.isNotEmpty) {
      _resultNode(0).requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _revealKey(BuildContext ctx) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !ctx.mounted) return;
      // rolagem mínima: só move se a tecla estiver fora da área
      Scrollable.ensureVisible(
        ctx,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    TvNav.report(screen: 'search', zone: 'teclado', column: 0, element: 'A');
    if (!AppState.catalogComplete) ensureCatalogComplete();
    AppState.catalogVersionNotifier.addListener(_onCatalogChanged);
  }

  void _onCatalogChanged() {
    if (!mounted) return;
    setState(() {});
    // catálogo completou: refaz a busca sobre a lista inteira
    if (query.isNotEmpty) _setQuery(query);
  }

  @override
  void dispose() {
    AppState.catalogVersionNotifier.removeListener(_onCatalogChanged);
    _debounce?.cancel();
    for (final n in _keyNodes) {
      n.dispose();
    }
    _keyScroll.dispose();
    _queryNode.dispose();
    for (final n in _resultNodes.values) {
      n.dispose();
    }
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
              if (seen.add(it.cardKey)) out.add(it);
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
            if (seen.add(it.cardKey)) it,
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: MediaQuery.of(context).size.width < 900 ? 280 : 330,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(tvSafeX, 16, 12, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Focus(
                            canRequestFocus: false,
                            onKeyEvent: (_, event) => _handleQueryArrow(event),
                            child: FocusBox(
                              focusNode: _queryNode,
                              onFocus: () => TvNav.report(
                                  screen: 'search',
                                  zone: 'campo',
                                  column: 0,
                                  element: 'Buscar'),
                              onTap: _openDeviceKeyboard,
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: panel,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(children: [
                                  const Icon(Icons.search, size: 20),
                                  const SizedBox(width: 8),
                                  Expanded(
                                      child: Text(
                                    query.isEmpty
                                        ? 'OK: teclado do aparelho'
                                        : query,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 20),
                                  )),
                                ]),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            searchingRemote
                                ? 'Buscando também por ator, diretor e gênero…'
                                : 'Busque por título, ator, diretor ou gênero.',
                            style: TextStyle(color: muted, fontSize: 13),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            AppState.catalogStatusLabel,
                            style: TextStyle(color: muted, fontSize: 13),
                          ),
                          const SizedBox(height: 14),
                          Expanded(
                            child: Focus(
                              canRequestFocus: false,
                              onKeyEvent: (_, event) => _handleKeyArrow(event),
                              child: SingleChildScrollView(
                                controller: _keyScroll,
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final cols =
                                        constraints.maxWidth >= 260 ? 6 : 5;
                                    _keyCols = cols;
                                    final keyW = (constraints.maxWidth -
                                            (cols - 1) * 6) /
                                        cols;
                                    final cells = _keyCells(cols);
                                    final rowCount = cells.last.$1 + 1;
                                    Widget keyButton(int i) {
                                      final span = cells[i].$3;
                                      final w = keyW * span + (span - 1) * 6;
                                      final isSpace =
                                          i < keys.length && keys[i] == ' ';
                                      return SizedBox(
                                        width: w,
                                        height: 42,
                                        child: OutlinedButton(
                                          focusNode: _keyNodes[i],
                                          autofocus: i == 0,
                                          style: OutlinedButton.styleFrom(
                                            padding: EdgeInsets.zero,
                                          ),
                                          onFocusChange: (v) {
                                            if (v) {
                                              _lastKeyIdx = i;
                                              TvNav.report(
                                                  screen: 'search',
                                                  zone: 'teclado',
                                                  column: i,
                                                  element: i < keys.length
                                                      ? (isSpace
                                                          ? 'Espaço'
                                                          : keys[i])
                                                      : i == keys.length
                                                          ? 'Apagar'
                                                          : 'Limpar');
                                              _revealKey(_keyNodes[i].context ??
                                                  context);
                                            }
                                          },
                                          onPressed: () {
                                            if (i < keys.length) {
                                              _setQuery(query + keys[i]);
                                            } else if (i == keys.length) {
                                              _setQuery(query.isEmpty
                                                  ? ''
                                                  : query.substring(
                                                      0, query.length - 1));
                                            } else {
                                              _setQuery('');
                                            }
                                          },
                                          child: i < keys.length
                                              ? Text(isSpace ? '␣' : keys[i])
                                              : i == keys.length
                                                  ? const Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(Icons.backspace,
                                                            size: 18),
                                                        SizedBox(width: 4),
                                                        Text('Apagar'),
                                                      ],
                                                    )
                                                  : const Text('Limpar'),
                                        ),
                                      );
                                    }

                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        for (var r = 0; r < rowCount; r++) ...[
                                          Row(
                                            children: [
                                              for (var i = 0;
                                                  i < cells.length;
                                                  i++)
                                                if (cells[i].$1 == r) ...[
                                                  if (cells[i].$2 > 0 &&
                                                      i > 0 &&
                                                      cells[i - 1].$1 == r)
                                                    const SizedBox(width: 6),
                                                  keyButton(i),
                                                ],
                                            ],
                                          ),
                                          if (r < rowCount - 1)
                                            const SizedBox(height: 6),
                                        ],
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: results.isEmpty
                        ? const Center(child: Text('Nenhum resultado'))
                        : Focus(
                            canRequestFocus: false,
                            onKeyEvent: (_, event) => _handleResultArrow(event),
                            child: GridView.builder(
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
                                key: ValueKey('busca-${results[i].cardKey}'),
                                item: results[i],
                                width: posterCardWidth,
                                focusNode: _resultNode(i),
                                onFocus: () {
                                  _resultIdx = i;
                                  TvNav.report(
                                      screen: 'search',
                                      zone: 'resultados',
                                      column: i,
                                      element: results[i].name);
                                },
                                onTap: () => openItem(context, results[i]),
                              ),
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
  @override
  void initState() {
    super.initState();
    TvNav.report(screen: 'profiles', zone: 'perfis', column: 0, element: '-');
  }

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
                          child: Text(
                            'Aperte Voltar novamente para sair',
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: fg,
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
                      color: _focused ? focusAccent : Colors.transparent,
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
                            style: TextStyle(
                              fontSize: 52,
                              fontWeight: FontWeight.w900,
                              color: fg,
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
    if (it.kind == Kind.live || !seen.add(it.cardKey)) return;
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

/// Fileira da Home: itens visíveis (poucos, leve no Lite) +
/// destino do card "Ver tudo" no fim (categoria inteira ou lista
/// curada). id único mesmo se duas categorias tiverem o mesmo nome.
class _HomeRow {
  const _HomeRow(
    this.id,
    this.title,
    this.items, {
    this.kind,
    this.group,
    this.fixedItems,
    this.total = 0,
  });
  final String id, title;
  final List<Item> items;
  final Kind? kind;
  final String? group; // categoria da lista; null = todas do tipo
  final List<Item>? fixedItems; // fileira curada (Clássicos etc.)
  final int total;
  bool get hasSeeAll => kind != null || fixedItems != null;
  int get cols => min(items.length, 18) + (hasSeeAll ? 1 : 0);
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // Home referência 2026-12-29 (layout Flix.id em preto): barra
  // superior (sem menu lateral), destaque grande seguindo
  // o foco, chips de categorias e
  // fileiras. Uma única matriz de setas, um dono só:
  // _zone 0 = barra superior; 1 = destaques; 2 = chips;
  // 3+ = fileira (_zone - 3). Seta NUNCA abre tela: só move o
  // foco. Abrir é só com OK (InkWell/FocusBox nativo).
  // Pôster da Home maior a pedido dele: 132 de largura
  // (era 112 na v118), passo 144 com o respiro do foco.
  static const _posterW = 132.0;
  static const _posterStep = _posterW + 12.0;
  // Continuar assistindo VERTICAL e um pouco MENOR que as
  // outras fileiras (correção dele 2026-12-30, como na
  // referência): pôster 112x168 contra 132x198 das demais.
  static const _continueW = 112.0;
  static const _continueStep = _continueW + 12.0;
  static double _stepFor(String rowId) =>
      rowId == 'continuar' ? _continueStep : _posterStep;
  static double _widthFor(String rowId) =>
      rowId == 'continuar' ? _continueW : _posterW;
  // Altura EXATA de cada fileira (título 44 + cards 288): a
  // rolagem vertical vira aritmética, sem medir fileira montada
  // nem estimar altura. Era a estimativa/medição de fileira
  // reciclada que dessincronizava foco e rolagem na subida longa
  // (descia até o fim, mas não voltava; no meio, tela vazia).
  static const _rowExtent = 332.0;
  // Continuar vertical menor: título 44 + cards 258
  // (pôster 168 + barra 22 + nome 30 + versão 16 + respiros).
  static const _continueExtent = 302.0;
  double _extentAt(int i) =>
      _homeRows[i].id == 'continuar' ? _continueExtent : _rowExtent;
  int _zone = 1, _topIdx = 1, _heroIdx = 0, _chipIdx = 0, _colIdx = 0;
  // Barra: 0 logo/Início, 1 Filmes, 2 Séries, 3 Ao vivo,
  // 4 Buscar, 5 Minha lista, 6 Perfil, 7 Configurações.
  final _topNodes = [for (var i = 0; i < 8; i++) FocusNode()];
  final _heroNodes = [for (var i = 0; i < 2; i++) FocusNode()];
  // Nó do chip pela categoria (não pelo índice): update de
  // catálogo reordena chips sem trocar o foco de dono.
  final _chipNodes = <String, FocusNode>{};
  final _chipScroll = ScrollController();
  List<Item> _featuredItems = const [];
  List<(String, IconData, int)> _chips = const []; // rótulo, ícone, fileira
  int _featuredCacheVersion = -1;
  String _rowsCacheKey = '';
  List<_HomeRow> _rowsCache = const [];
  List<(String, IconData, int)> _chipsCache = const [];
  List<Item> _featuredCache = const [];
  bool _initialFocusDone = false;
  final _scroll = ScrollController();
  final _cardNodes = <String, FocusNode>{};
  // Bypass vertical explícito (pedido dele): um FocusNode
  // ESTÁVEL por faixa (topo, hero/destaques, categorias/chips e
  // cada fileira: continuar, recentes-filmes, recentes-series,
  // melhores-filmes, classicos, categoria/gênero da lista),
  // além do mapa por item. A faixa é a âncora montada; quem
  // recebe o foco é o item lembrado/mais próximo dela, direto
  // via requestFocus — sem projeção geométrica do Flutter.
  final _bandNodes = <String, FocusNode>{};
  final _rowScrolls = <String, ScrollController>{};
  final _rowRemembered = <String, int>{};
  final _homeListKey = GlobalKey();
  int _focusToken = 0;
  // Nó que a matriz mandou focar e ainda está montando: enquanto
  // ele não pousa, a matriz é a verdade — sincronizar de volta
  // p/ o card antigo fazia segurar a seta travar na mesma fileira.
  FocusNode? _pendingNode;
  DateTime? _pendingSince;
  // Rolagem vertical da Home: só na MUDANÇA de zona vertical,
  // coalescida (debounce por frame/token). Rolar a cada seta/
  // retry brigava com o foco e sobrepunha fileiras (fantasma).
  int _lastScrolledZone = -1;
  int _verticalScrollToken = 0;
  DateTime? _lastArrowAt;
  List<_HomeRow> _homeRows = const [];
  String _lastRowTitle = '';
  // Item focado na fileira (chave, sem URL na tela): update de
  // catálogo que insere/remove o Continuar remapa a matriz
  // pela fileira/item, não pelo número da zona.
  String _focusedItemKey = '';
  String _focusedChipLabel = '';
  String _originRowId = '';
  String _originItemKey = '';
  // Posição salva antes de abrir título/detalhes/player (pedido
  // dele): zona, coluna e rolagem vertical da Home + horizontal
  // da fileira, p/ voltar rolando ao mesmo lugar e focar o
  // mesmo card.
  int _originZone = 1;
  int _originCol = 0;
  double _originHomeOffset = 0;
  double _originRowOffset = 0;
  bool _hasOrigin = false;

  void _saveOrigin(
      {required int zone,
      String rowId = '',
      String itemKey = '',
      int col = 0}) {
    _hasOrigin = true;
    _originZone = zone;
    _originRowId = rowId;
    _originItemKey = itemKey;
    _originCol = col;
    _originHomeOffset = _scroll.hasClients ? _scroll.offset : 0;
    final rc = rowId.isEmpty ? null : _rowScrolls[rowId];
    _originRowOffset = (rc != null && rc.hasClients) ? rc.offset : 0;
  }

  Timer? _metaRefreshTimer;
  bool _focusEnsureScheduled = false;
  // Destaque grande seguindo o título focado (referência
  // 2026-12-30), SEM travar o Lite: troca só após pausa da
  // seta (debounce), só o hero redesenha (ValueNotifier +
  // RepaintBoundary), imagem decode controlado 780x439.
  // Segurar a seta não decodifica backdrop a cada card —
  // era o travamento da v118.
  final _heroItem = ValueNotifier<Item?>(null);
  Timer? _heroDebounce;
  // Recuperação de foco pós-player/sessão longa: vigia e
  // tentativas escalonadas (ver _scheduleFocusRecovery).
  Timer? _focusWatchdog;
  int _recoveryToken = 0;
  Timer? _delayedRefreshTimer;
  Timer? _delayedWorkTimer;

  FocusNode _chipNode(int i) {
    final label = i >= 0 && i < _chips.length ? _chips[i].$1 : 'chip-$i';
    return _chipNodes.putIfAbsent(label, FocusNode.new);
  }

  // Altura exata do cabeçalho (destaques + chips), p/ a conta da
  // rolagem vertical não depender de medição.
  double get _headerExtent =>
      (_heroItem.value == null && _featuredItems.isEmpty ? 162.0 : 264.0) +
      (_chips.isEmpty ? 0.0 : 54.0);

  // Rola a Home até a fileira ficar INTEIRA na tela, por conta
  // exata (cabeçalho + fileiras de altura fixa). Sem salto p/ o
  // topo, sem depender de fileira montada/reciclada.
  // onFocus só adota zona/relatório se for o destino da matriz
  // (ou toque/inicial sem destino pendente). Remontagem de
  // destaque/chip/fileira durante a rolagem vertical NÃO rouba
  // zona nem relatório do card que a matriz mandou focar.
  bool _adoptFocus(FocusNode node) {
    final pending = _pendingNode;
    if (pending == null || pending == node) {
      if (pending == node) _pendingNode = null;
      return true;
    }
    final since = _pendingSince;
    if (since != null &&
        DateTime.now().difference(since) > const Duration(milliseconds: 1500)) {
      _pendingNode = null;
      return true;
    }
    return false;
  }

  void _setPending(FocusNode node) {
    _pendingNode = node;
    _pendingSince = DateTime.now();
  }

  // Agenda a rolagem vertical p/ a zona: mesma zona = nada;
  // chamadas rápidas coalescem no último destino (debounce).
  void _scheduleHomeScroll(int zoneKey, void Function() jump,
      {bool force = false}) {
    if (!force && zoneKey == _lastScrolledZone) return;
    _lastScrolledZone = zoneKey;
    final token = ++_verticalScrollToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _verticalScrollToken) return;
      jump();
    });
  }

  void _scrollHomeToRow(int rowIdx) {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    var rowTop = _headerExtent;
    for (var i = 0; i < rowIdx; i++) {
      rowTop += _extentAt(i);
    }
    final rowBottom = rowTop + _extentAt(rowIdx);
    var target = pos.pixels;
    if (rowTop < target + 6) {
      target = rowTop - 6;
    } else if (rowBottom > target + pos.viewportDimension - 6) {
      target = rowBottom - pos.viewportDimension + 6;
    }
    final clamped = target.clamp(0.0, pos.maxScrollExtent);
    if ((clamped - pos.pixels).abs() > 0.5) _scroll.jumpTo(clamped);
  }

  bool get _anyHomeFocus =>
      _topNodes.any((n) => n.hasFocus) ||
      _heroNodes.any((n) => n.hasFocus) ||
      _chipNodes.values.any((n) => n.hasFocus) ||
      _cardNodes.values.any((n) => n.hasFocus);

  void _restoreFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          topRouteIsPlayer.value ||
          !(ModalRoute.of(context)?.isCurrent ?? false)) {
        return;
      }
      if (_anyHomeFocus && !_hasOrigin) return;
      // Retorno de detalhes/player: volta à posição salva e ao
      // MESMO card (pela chave, mesmo se Continuar reordenou com
      // o progresso novo; Continuar atualizado não rouba o foco).
      if (_hasOrigin && _originZone >= 3 && _homeRows.isNotEmpty) {
        var idx = _homeRows.indexWhere((r) => r.id == _originRowId);
        if (idx < 0) idx = _homeRows.indexWhere((r) => r.id == _lastRowTitle);
        if (idx >= 0) {
          var col = _originCol;
          if (_originItemKey.isNotEmpty) {
            final at =
                _homeRows[idx].items.indexWhere((e) => e.key == _originItemKey);
            if (at >= 0) col = at;
          }
          _hasOrigin = false;
          _focusRow(idx, col);
          // Rola de volta à posição exata salva (vertical da Home
          // e horizontal do carrossel), com a margem do foco
          // reaplicada p/ o card ficar inteiro na tela.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) {
              return;
            }
            if (_scroll.hasClients) {
              _scroll.jumpTo(_originHomeOffset.clamp(
                  0.0, _scroll.position.maxScrollExtent));
            }
            final rc = _rowScroll(_homeRows[idx].id);
            if (rc.hasClients) {
              rc.jumpTo(
                  _originRowOffset.clamp(0.0, rc.position.maxScrollExtent));
            }
            _scrollRowToCol(_homeRows[idx].id, _colIdx, false);
            _cardNode(_homeRows[idx].id, _colIdx).requestFocus();
          });
          return;
        }
      }
      if (_hasOrigin && _originZone == 1) {
        // Volta ao destaque do MESMO título (botão lembrado);
        // item fora do catálogo mantém o destaque atual.
        final originItem =
            _originItemKey.isEmpty ? null : AppState.byKey(_originItemKey);
        if (originItem != null) _setHeroNow(originItem);
        final button = _originCol.clamp(0, 1);
        _hasOrigin = false;
        _focusHero(button);
        return;
      }
      if (_zone == 0) {
        _focusTop(_topIdx);
      } else if (_zone == 1 && _featuredItems.isNotEmpty) {
        _focusHero(_heroIdx);
      } else if (_zone == 2 && _chips.isNotEmpty) {
        _focusChip(_chipIdx);
      } else if (_homeRows.isEmpty) {
        _focusTop(_topIdx);
      } else {
        var idx = _homeRows.indexWhere((r) => r.id == _lastRowTitle);
        if (idx < 0) idx = (_zone - 3).clamp(0, _homeRows.length - 1);
        var col = _colIdx;
        if (_originRowId == _homeRows[idx].id && _originItemKey.isNotEmpty) {
          final at =
              _homeRows[idx].items.indexWhere((e) => e.key == _originItemKey);
          if (at >= 0) col = at;
        }
        _focusRow(idx, col);
      }
    });
  }

  // Nó ESTÁVEL por fileira+item (não por índice): catálogo que
  // reordena o Continuar mantém o mesmo nó no mesmo card, em
  // vez de o foco pousar no item que ocupou o índice antigo.
  // Duplicado exato na mesma fileira ganha sufixo de ocorrência
  // (dois cards nunca dividem o mesmo nó).
  String _cardNodeKey(String rowId, int col) {
    final row = _homeRows.where((r) => r.id == rowId).firstOrNull;
    if (row == null) return '$rowId|$col';
    final shown = min(row.items.length, 18);
    if (col >= shown) return '$rowId|ver-tudo';
    final item = row.items[col];
    final occ =
        row.items.take(col).where((e) => e.cardKey == item.cardKey).length;
    return '$rowId|${item.key}|$occ';
  }

  FocusNode _cardNode(String rowId, int col) =>
      _cardNodes.putIfAbsent(_cardNodeKey(rowId, col), FocusNode.new);

  FocusNode _bandNode(String bandId) => _bandNodes.putIfAbsent(
      bandId, () => FocusNode(debugLabel: 'faixa-$bandId'));

  // Bypass: Cima/Baixo interceptados no nível da Home
  // (_homeKeyHandler, KeyDown/KeyRepeat) chamam isto via
  // _focusTop/_focusHero/_focusChip/_focusRow. Faixa destino
  // montada + item montado e canRequestFocus = requestFocus
  // DIRETO no item da faixa, um toque = uma faixa. Destino
  // ainda não montado (fileira reciclada) cai no retry com
  // rolagem controlada de _requestFocus — nunca na travessia
  // geométrica automática (consumida em _consumeHomeArrows).
  bool _directBandFocus(String bandId, FocusNode itemNode) {
    _setPending(itemNode);
    if (_bandNode(bandId).context != null &&
        itemNode.context != null &&
        itemNode.canRequestFocus) {
      itemNode.requestFocus();
      return itemNode.hasFocus;
    }
    return false;
  }

  // Update de catálogo não acumula nós de cards que saíram:
  // descarta só nó solto da árvore, sem foco e sem destino
  // pendente da matriz.
  void _pruneCardNodes() {
    final valid = <String>{
      for (final r in _homeRows)
        for (var c = 0; c < r.cols; c++) _cardNodeKey(r.id, c),
    };
    final dead = [
      for (final e in _cardNodes.entries)
        if (!valid.contains(e.key) &&
            e.value.context == null &&
            !e.value.hasFocus &&
            e.value != _pendingNode)
          e.key,
    ];
    for (final k in dead) {
      _cardNodes.remove(k)?.dispose();
    }
    // Faixas/chips que saíram do catálogo: limpa só nó solto,
    // sem foco (descendente focado mantém a faixa viva) e sem
    // destino pendente. Nó de faixa/item presente nunca sai.
    final validBands = <String>{
      'topo',
      'hero',
      'categorias',
      for (final r in _homeRows) r.id,
    };
    final deadBands = [
      for (final e in _bandNodes.entries)
        if (!validBands.contains(e.key) &&
            e.value.context == null &&
            !e.value.hasFocus)
          e.key,
    ];
    for (final k in deadBands) {
      _bandNodes.remove(k)?.dispose();
    }
    final validChips = {for (final c in _chips) c.$1};
    final deadChips = [
      for (final e in _chipNodes.entries)
        if (!validChips.contains(e.key) &&
            e.value.context == null &&
            !e.value.hasFocus &&
            e.value != _pendingNode)
          e.key,
    ];
    for (final k in deadChips) {
      _chipNodes.remove(k)?.dispose();
    }
  }

  ScrollController _rowScroll(String title) =>
      _rowScrolls.putIfAbsent(title, ScrollController.new);

  // Destino lazy pode não estar montado no frame da seta: tenta de
  // novo por alguns frames. Token novo (segurar seta) cancela o
  // destino anterior, então o foco nunca volta para trás.
  void _requestFocus(FocusNode node, int token,
      [int attempt = 0,
      String? rowId,
      int? col,
      bool horizontal = false,
      bool rechecked = false]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          token != _focusToken ||
          topRouteIsPlayer.value ||
          !(ModalRoute.of(context)?.isCurrent ?? false)) {
        return;
      }
      // Destino ainda não montado (fileira reciclada na rolagem
      // longa): rola de novo p/ a posição exata a cada tentativa
      // até ele existir. Nunca pede foco p/ nó solto da árvore —
      // era assim que o foco caía no vazio e nenhuma seta
      // respondia mais (o tratador antigo dependia do foco).
      if (rowId != null && col != null) {
        final idx = _homeRows.indexWhere((r) => r.id == rowId);
        // Retry não rola a cada frame: só se o destino ainda não
        // montou, coalescido pelo scheduler de zona.
        if (idx >= 0 && node.context == null) {
          _scheduleHomeScroll(3 + idx, () => _scrollHomeToRow(idx),
              force: true);
        }
        _scrollRowToCol(rowId, col, horizontal);
      }
      final ctx = node.context;
      if (ctx != null && node.canRequestFocus) {
        node.requestFocus();
        if (node.hasFocus && _pendingNode == node) _pendingNode = null;
        if (!rechecked && rowId != null && col != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && token == _focusToken) {
              _scrollRowToCol(rowId, col, horizontal);
            }
          });
        }
      }
      if (!node.hasFocus && attempt < 60) {
        _requestFocus(
            node, token, attempt + 1, rowId, col, horizontal, rechecked);
      } else if (!node.hasFocus && rowId == null) {
        // Topo/destaque/chip não montou: nunca fica sem foco.
        if (!_anyHomeFocus) {
          if (_featuredItems.isNotEmpty || _heroItem.value != null) {
            _focusHero(0);
          } else {
            _focusTop(1);
          }
        }
      } else if (!node.hasFocus && rowId != null) {
        // Reserva: foca o card montado mais próximo da mesma
        // fileira; sem nenhum, volta p/ chips/destaques/topo.
        // Nunca fica sem foco respondendo a nada.
        final idx = _homeRows.indexWhere((r) => r.id == rowId);
        var placed = false;
        if (idx >= 0) {
          for (var c = 0; c < _homeRows[idx].cols && !placed; c++) {
            final n = _cardNodes[_cardNodeKey(rowId, c)];
            if (n != null && n.context != null) {
              _zone = 3 + idx;
              _colIdx = c;
              _lastRowTitle = rowId;
              _rowRemembered[rowId] = c;
              _setPending(n);
              n.requestFocus();
              placed = true;
            }
          }
        }
        if (!placed) {
          if (_chips.isNotEmpty) {
            _focusChip(_chipIdx);
          } else if (_featuredItems.isNotEmpty) {
            _focusHero(_heroIdx);
          } else {
            _focusTop(_topIdx);
          }
        }
      }
    });
  }

  // Rolagem horizontal da fileira até a coluna, com margem nas
  // pontas: o card focado (inclusive "Ver tudo") nunca fica
  // cortado nem fora da tela.
  void _scrollRowToCol(String title, int c, bool horizontal) {
    final rc = _rowScroll(title);
    if (!rc.hasClients) return;
    final step = _stepFor(title);
    final viewW = MediaQuery.of(context).size.width;
    final left = (tvSafeX - 6) + c * step;
    var target = rc.offset;
    if (left < target + 34) target = left - 34;
    if (left + step > target + viewW - 34) {
      target = left + step - viewW + 34;
    }
    final clamped = target.clamp(0.0, rc.position.maxScrollExtent);
    if ((clamped - rc.offset).abs() > 0.5) rc.jumpTo(clamped);
  }

  void _focusTop(int i) {
    // Relatório de zona só no POUSO real (onFocusChange), não na
    // intenção: reportar antes fazia o debug divergir do foco.
    _zone = 0;
    _topIdx = i.clamp(0, _topNodes.length - 1);
    _scheduleHomeScroll(0, () {
      if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    });
    final token = ++_focusToken;
    _directBandFocus('topo', _topNodes[_topIdx]);
    _requestFocus(_topNodes[_topIdx], token);
  }

  void _focusHero([int i = 0]) {
    if (_featuredItems.isEmpty && _heroItem.value == null) {
      _focusTop(_topIdx);
      return;
    }
    _zone = 1;
    _heroIdx = i.clamp(0, 1); // 0 Assistir, 1 Minha lista
    _scheduleHomeScroll(1, () {
      if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    });
    final token = ++_focusToken;
    _directBandFocus('hero', _heroNodes[_heroIdx]);
    _requestFocus(_heroNodes[_heroIdx], token);
  }

  double _chipWidth(String label) =>
      (label.length * 8.0 + 52).clamp(104.0, 196.0);

  void _focusChip(int i) {
    if (_chips.isEmpty) {
      _focusHero(_heroIdx);
      return;
    }
    _zone = 2;
    _chipIdx = i.clamp(0, _chips.length - 1);
    _focusedChipLabel = _chips[_chipIdx].$1;
    _scheduleHomeScroll(2, () {
      if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    });
    if (_chipScroll.hasClients) {
      var left = tvSafeX - 6;
      for (var c = 0; c < _chipIdx; c++) {
        left += _chipWidth(_chips[c].$1) + 12;
      }
      final w = _chipWidth(_chips[_chipIdx].$1);
      final viewW = MediaQuery.of(context).size.width;
      var target = _chipScroll.offset;
      if (left < target + 34) target = left - 34;
      if (left + w > target + viewW - 34) target = left + w - viewW + 34;
      final clamped = target.clamp(0.0, _chipScroll.position.maxScrollExtent);
      if ((clamped - _chipScroll.offset).abs() > 0.5) {
        _chipScroll.jumpTo(clamped);
      }
    }
    final token = ++_focusToken;
    _directBandFocus('categorias', _chipNode(_chipIdx));
    _requestFocus(_chipNode(_chipIdx), token);
  }

  // Um toque = um item. Sem lock, sem animação empilhada e sem
  // travessia espacial concorrente: este é o único tratador de
  // setas da Home e sempre retorna handled. Seta só move foco;
  // quem abre tela é o OK no item focado.
  bool _syncFromRealFocus() {
    // A matriz é a verdade. Antes esta sincronização varria o
    // foco real e ADOTAVA onde a travessia geométrica tinha
    // jogado o foco — cada seta virava dois movimentos e a ordem
    // das zonas se perdia. Toque/clique atualiza a matriz pelos
    // onFocus de cada item; aqui só clampamos os índices.
    _topIdx = _topIdx.clamp(0, _topNodes.length - 1);
    _heroIdx = _heroIdx.clamp(0, 1); // botões Assistir/Minha lista
    if (_chips.isNotEmpty) _chipIdx = _chipIdx.clamp(0, _chips.length - 1);
    if (_zone >= 3 && _homeRows.isNotEmpty) {
      _zone = 3 + (_zone - 3).clamp(0, _homeRows.length - 1);
      _colIdx = _colIdx.clamp(0, _homeRows[_zone - 3].cols - 1);
      _lastRowTitle = _homeRows[_zone - 3].id;
    } else if (_zone > 2) {
      _zone = 2;
    }
    return true;
  }

  // Trava da travessia geométrica do Flutter: o HardwareKeyboard
  // sozinho NÃO bloqueia o FocusManager — cada seta andava DUAS
  // vezes (matriz + travessia automática p/ o vizinho geométrico),
  // e o foco pulava entre abas/ícones/destaques/chips/fileiras
  // sem ordem e às vezes sumia. Este handler antecipado consome
  // só as setas enquanto a Home é a rota atual; quem move é a
  // matriz (_homeKeyHandler). OK/Voltar não são tocados.
  KeyEventResult _consumeHomeArrows(KeyEvent event) {
    if (!mounted ||
        topRouteIsPlayer.value ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _homeKeyHandler(KeyEvent event) {
    if (event is KeyUpEvent) return false;
    if (!mounted ||
        topRouteIsPlayer.value ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return false;
    }
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight) {
      // Segurar a seta: repeat rápido demais acumulava e o foco
      // pulava vários cards no Lite. Toque = um card; segurar
      // anda card a card, com respiro mínimo entre passos.
      final now = DateTime.now();
      if (event is KeyRepeatEvent &&
          _lastArrowAt != null &&
          now.difference(_lastArrowAt!) < const Duration(milliseconds: 55)) {
        return true;
      }
      _lastArrowAt = now;
      return _handleArrow(k) == KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return false;
    if (k != LogicalKeyboardKey.contextMenu && k != LogicalKeyboardKey.delete) {
      return false;
    }
    if (_lastRowTitle != 'continuar' || _homeRows.isEmpty) return false;
    final row = _homeRows.where((r) => r.id == 'continuar').firstOrNull;
    if (row == null || _colIdx >= row.items.length) return false;
    _removeContinueItem(row.items[_colIdx]);
    return true;
  }

  KeyEventResult _handleArrow(LogicalKeyboardKey k) {
    TvNav.report(screen: 'home', key: k);
    final synced = _syncFromRealFocus();
    if (topRouteIsPlayer.value ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return KeyEventResult.handled;
    }
    if (!synced) {
      // Foco caiu (fileira reciclada/rebuild): a seta NÃO é
      // consumida só p/ recolocar — ela move a partir da posição
      // da matriz (clampada), então cima continua subindo e
      // baixo continua descendo mesmo sem foco na tela.
      if (_homeRows.isEmpty) {
        _zone = _zone.clamp(0, 2);
      } else if (_zone >= 3) {
        _zone = 3 + (_zone - 3).clamp(0, _homeRows.length - 1);
        _colIdx = _colIdx.clamp(0, _homeRows[_zone - 3].cols - 1);
        _lastRowTitle = _homeRows[_zone - 3].id;
      }
    }
    // Destino pendente velho (sessão longa/reciclagem) não
    // pode bloquear a adoção do próximo foco real.
    if (_pendingNode != null &&
        _pendingSince != null &&
        DateTime.now().difference(_pendingSince!) >
            const Duration(milliseconds: 1500)) {
      _pendingNode = null;
      _pendingSince = null;
    }
    if (_zone == 1 && _featuredItems.isEmpty && _heroItem.value == null) {
      _zone = 0;
    }
    if (_zone == 2 && _chips.isEmpty) {
      _zone = (_featuredItems.isNotEmpty || _heroItem.value != null) ? 1 : 0;
    }
    final up = k == LogicalKeyboardKey.arrowUp;
    final down = k == LogicalKeyboardKey.arrowDown;
    final left = k == LogicalKeyboardKey.arrowLeft;
    final right = k == LogicalKeyboardKey.arrowRight;
    void firstRow([int? col]) {
      if (_homeRows.isNotEmpty) {
        _focusRow(0, col ?? _rowRemembered[_homeRows[0].id] ?? 0);
      }
    }

    // Proximidade espacial dentro da matriz (princípio do JS que
    // ele mandou, sem geometria pura pulando de fileira): entre
    // zonas vizinhas, o destino é o item mais próximo na direção.
    double chipCenterX(int i) {
      var x = tvSafeX - 6;
      for (var c = 0; c < i && c < _chips.length; c++) {
        x += _chipWidth(_chips[c].$1) + 12;
      }
      return x + _chipWidth(_chips[i.clamp(0, _chips.length - 1)].$1) / 2;
    }

    int nearestChipForX(double x) {
      var best = 0;
      var bestDist = double.infinity;
      for (var i = 0; i < _chips.length; i++) {
        final d = (chipCenterX(i) - x).abs();
        if (d < bestDist) {
          bestDist = d;
          best = i;
        }
      }
      return best;
    }

    double heroCenterX(int i) =>
        tvSafeX + 70 + i * 170; // botões Assistir/Minha lista

    if (_zone == 0) {
      // Barra superior: esquerda/direita anda entre os itens
      // (NUNCA abre). Baixo em Filmes/Séries/Ao vivo desce DIRETO
      // p/ o destaque principal ESQUERDO (pedido dele), nunca p/
      // ícones secundários nem chips; só se o banner estiver fora
      // de tela (rolagem descida) ou não existir é que cai na
      // categoria ativa (chip lembrado) / primeira fileira.
      if (left) _focusTop(_topIdx - 1);
      if (right) _focusTop(_topIdx + 1);
      if (down) {
        final bannerOffScreen = _scroll.hasClients && _scroll.offset > 140;
        if (_topIdx >= 1 && _topIdx <= 3) {
          if (_featuredItems.isNotEmpty && !bannerOffScreen) {
            _focusHero(0);
          } else if (_chips.isNotEmpty) {
            _focusChip(_chipIdx);
          } else {
            firstRow();
          }
        } else if (_featuredItems.isNotEmpty) {
          // Logo/Buscar/ícones: destaque mais próximo do lado.
          _focusHero(_topIdx <= 1 ? 0 : _featuredItems.length - 1);
        } else if (_chips.isNotEmpty) {
          _focusChip(_chipIdx);
        } else {
          firstRow();
        }
      }
      return KeyEventResult.handled;
    }
    if (_zone == 1) {
      // Destaque seguindo o foco: esquerda/direita anda entre
      // Assistir e Minha lista; esquerda no Assistir volta à
      // barra superior (categorias/filmes/séries no topo, como
      // ele pediu — sem menu lateral); cima volta à aba mais
      // próxima; baixo vai aos chips/primeira fileira.
      if (left) {
        if (_heroIdx > 0) {
          _focusHero(_heroIdx - 1);
        } else {
          _focusTop(1);
        }
      }
      if (right) _focusHero(_heroIdx + 1);
      if (up) _focusTop(_heroIdx == 0 ? 1 : 3);
      if (down) {
        if (_chips.isNotEmpty) {
          _focusChip(nearestChipForX(heroCenterX(_heroIdx)));
        } else {
          firstRow();
        }
      }
      return KeyEventResult.handled;
    }
    if (_zone == 2) {
      // Chips/categorias: esquerda/direita anda; cima destaque
      // mais próximo; baixo cai na grade/fileira de pôsteres, na
      // coluna mais próxima do chip (nextFocusDown dele).
      // OK no chip pula p/ a fileira dele.
      if (left) {
        if (_chipIdx > 0) {
          _focusChip(_chipIdx - 1);
        } else {
          _focusTop(1);
        }
      }
      if (right) _focusChip(_chipIdx + 1);
      if (up) {
        if (_featuredItems.isNotEmpty) {
          final x = chipCenterX(_chipIdx);
          var hi = 0;
          var bestDist = double.infinity;
          for (var i = 0; i < _featuredItems.length; i++) {
            final d = (heroCenterX(i) - x).abs();
            if (d < bestDist) {
              bestDist = d;
              hi = i;
            }
          }
          _focusHero(hi);
        } else {
          _focusTop(_topIdx);
        }
      }
      if (down && _homeRows.isNotEmpty) {
        final col =
            ((chipCenterX(_chipIdx) - tvSafeX) / _stepFor(_homeRows[0].id))
                .round()
                .clamp(0, _homeRows[0].cols - 1);
        firstRow(col);
      }
      return KeyEventResult.handled;
    }
    final rowIdx = _zone - 3;
    if (rowIdx < 0 || rowIdx >= _homeRows.length) {
      _focusTop(_topIdx);
      return KeyEventResult.handled;
    }
    final maxCol = _homeRows[rowIdx].cols - 1;
    if (left) {
      if (_colIdx > 0) {
        _focusRow(rowIdx, _colIdx - 1);
      } else {
        // Esquerda no 1º card sobe p/ a barra superior
        // (categorias/configurações sempre alcançáveis).
        _focusTop(1);
      }
    }
    if (right && _colIdx < maxCol) _focusRow(rowIdx, _colIdx + 1);
    if (up) {
      if (rowIdx == 0) {
        if (_chips.isNotEmpty) {
          // Chip mais próximo acima da coluna atual.
          final x = tvSafeX +
              _colIdx * _stepFor(_homeRows[0].id) +
              _widthFor(_homeRows[0].id) / 2;
          var best = 0;
          var bestDist = double.infinity;
          var cx = tvSafeX - 6;
          for (var i = 0; i < _chips.length; i++) {
            final center = cx + _chipWidth(_chips[i].$1) / 2;
            final d = (center - x).abs();
            if (d < bestDist) {
              bestDist = d;
              best = i;
            }
            cx += _chipWidth(_chips[i].$1) + 12;
          }
          _focusChip(best);
        } else if (_featuredItems.isNotEmpty) {
          _focusHero(_heroIdx);
        } else {
          _focusTop(_topIdx);
        }
      } else {
        _focusRow(rowIdx - 1, _verticalDestCol(rowIdx, rowIdx - 1));
      }
    }
    if (down && rowIdx < _homeRows.length - 1) {
      _focusRow(rowIdx + 1, _verticalDestCol(rowIdx, rowIdx + 1));
    }
    return KeyEventResult.handled;
  }

  // Coluna de destino ao trocar de fileira: a lembrada daquela
  // fileira; sem lembrança, o card mais próximo em X do atual.
  // Herdar o ÍNDICE era o salto do Continuar: subir de um
  // pôster na coluna 10 pousava no último card horizontal (ou
  // rolava a faixa inteira), parecendo pular p/ outro lado.
  int _verticalDestCol(int fromIdx, int toIdx) {
    final remembered = _rowRemembered[_homeRows[toIdx].id];
    if (remembered != null) return remembered;
    final from = _homeRows[fromIdx];
    final to = _homeRows[toIdx];
    final centerX =
        tvSafeX + _colIdx * _stepFor(from.id) + _widthFor(from.id) / 2;
    final col =
        ((centerX - tvSafeX - _widthFor(to.id) / 2) / _stepFor(to.id)).round();
    return col.clamp(0, to.cols - 1);
  }

  void _focusRow(int rowIdx, [int? col]) {
    if (rowIdx < 0 || rowIdx >= _homeRows.length) return;
    final rowData = _homeRows[rowIdx];
    final title = rowData.id;
    final list = rowData.items;
    const horizontal = false; // Continuar vertical menor
    if (list.isEmpty) return;
    final c = (col ?? _rowRemembered[title] ?? 0).clamp(0, rowData.cols - 1);
    _zone = 3 + rowIdx;
    _colIdx = c;
    _lastRowTitle = title;
    _rowRemembered[title] = c;
    _focusedItemKey = c < list.length ? list[c].key : '';
    // Vertical por conta exata, SÓ na mudança de zona vertical
    // (debounce/coalescência): andar na horizontal da mesma
    // fileira não rola a Home nem briga com o foco.
    _scheduleHomeScroll(3 + rowIdx, () => _scrollHomeToRow(rowIdx));
    _scrollRowToCol(title, c, horizontal);
    final token = ++_focusToken;
    _directBandFocus(title, _cardNode(title, c));
    _requestFocus(_cardNode(title, c), token, 0, title, c, horizontal);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_homeKeyHandler);
    FocusManager.instance.removeEarlyKeyEventHandler(_consumeHomeArrows);
    topRouteIsPlayer.removeListener(_onPlayerRouteChanged);
    _focusWatchdog?.cancel();
    _heroDebounce?.cancel();
    _heroItem.dispose();
    _exitHintTimer?.cancel();
    _metaRefreshTimer?.cancel();
    _delayedRefreshTimer?.cancel();
    _delayedWorkTimer?.cancel();
    metaVersion.removeListener(_onMetaVersion);
    _scroll.dispose();
    _chipScroll.dispose();
    for (final n in _topNodes) {
      n.dispose();
    }
    for (final n in _heroNodes) {
      n.dispose();
    }
    for (final n in _chipNodes.values) {
      n.dispose();
    }
    for (final n in _cardNodes.values) {
      n.dispose();
    }
    for (final n in _bandNodes.values) {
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
  bool hasSources = enabledSources().isNotEmpty;
  String status = '';
  String loadStage = '';
  String loadError = '';

  Future<void> _addList([String? action]) async {
    // Listas locais nas Configurações (M3U/Xtream/QR).
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SettingsPage(initialAction: action),
      ),
    );
    if (!mounted) return;
    setState(() => hasSources = enabledSources().isNotEmpty);
    if (hasSources && AppState.items.isEmpty) _boot();
  }

  void _onMetaVersion() {
    // capas enriquecidas aparecem sozinhas, com respiro p/ não
    // redesenhar a Home a cada título do lote
    _metaRefreshTimer?.cancel();
    _metaRefreshTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted ||
          playerPlaying.value ||
          topRouteIsPlayer.value ||
          !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return;
      }
      // Navegando agora: adia o redesenho da Home inteira (era
      // custo no meio da seta e fazia a Home "travar").
      if (_lastArrowAt != null &&
          DateTime.now().difference(_lastArrowAt!) <
              const Duration(seconds: 8)) {
        _onMetaVersion();
        return;
      }
      setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    // Sem tratador próprio de setas: só a travessia de foco do
    // Flutter, como nos primeiros APKs (um toque = um item).
    metaVersion.addListener(_onMetaVersion);
    // Dono único das setas da Home, no HardwareKeyboard: recebe
    // mesmo se o foco cair (card reciclado na rolagem longa).
    // Antes o tratador era descendente do foco — foco perdido,
    // nenhuma seta chegava e a Home não subia nem descia.
    HardwareKeyboard.instance.addHandler(_homeKeyHandler);
    FocusManager.instance.addEarlyKeyEventHandler(_consumeHomeArrows);
    // Volta do player: recoloca o foco (ExcludeFocus não
    // devolve sozinho) e re-registra o tratador de setas.
    topRouteIsPlayer.addListener(_onPlayerRouteChanged);
    // Vigia leve: Home atual, sem player e sem foco nenhum =
    // recoloca na matriz. Diálogo/outra rota não é a Home
    // atual, então nunca rouba foco de Configurações/busca.
    _focusWatchdog = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted ||
          topRouteIsPlayer.value ||
          !(ModalRoute.of(context)?.isCurrent ?? false) ||
          _anyHomeFocus ||
          loading) {
        return;
      }
      _scheduleFocusRecovery();
    });
    // atualização disponível: checa atrás, sem travar a abertura
    _boot();
  }

  Future<void> _boot({bool force = false}) async {
    if (_booting) return;
    await migratePanelListToLocal();
    final sources = enabledSources();
    hasSources = sources.isNotEmpty;
    if (sources.isEmpty) {
      setState(() => status = '');
      return;
    }
    final s = sources.first;
    _booting = true;
    setState(() {
      loading = true;
      loadError = '';
      loadStage = 'Abrindo sua lista…';
    });
    try {
      await loadAllEnabledSources(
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
      final loadedCount = sources
          .where((e) => AppState.sourceItems[e.id]?.isNotEmpty ?? false)
          .length;
      final failedNames = [
        for (final e in sources)
          if (AppState.sourceLoadErrors.containsKey(e.id)) e.name,
      ];
      status = failedNames.isNotEmpty
          ? 'Lista "${failedNames.first}" não carregou. '
              'Confira em Configurações > Minhas listas.'
          : AppState.loadWarning.isNotEmpty
              ? AppState.loadWarning
              : sources.length > 1
                  ? '$loadedCount de ${sources.length} listas carregadas juntas'
                  : '${s.name} carregada';
      if (!force && (PlayerSettings.autoCatalog || !AppState.catalogComplete)) {
        _delayedRefreshTimer?.cancel();
        // Cache enxuto completa logo (2s). Catálogo completo
        // salvo abre na hora e só confere novidade do provedor
        // atrás, quando a conferência vence (12 h) — conteúdo
        // novo entra sozinho, sem baixar tudo a cada abertura.
        final checkDue = sources.any(providerCheckDue);
        if (!checkDue) {
          // Lista salva (completa ou com aviso menor) abre e
          // fica: nada de baixar tudo a cada entrada. Novidade
          // só quando a conferência vence (12 h), atrás e longe
          // da abertura; manual continua no botão das
          // Configurações ("Carregar lista completa agora").
          scheduleProviderCheck();
        } else if (AppState.catalogComplete) {
          // Conferência vencida: só depois de 10 min de uso, sem
          // disputar abertura/navegação/capas no Lite.
          scheduleProviderCheck(delay: const Duration(minutes: 10));
        } else
          _delayedRefreshTimer = Timer(const Duration(seconds: 2), () {
            if (!mounted) return;
            if (playerPlaying.value || topRouteIsPlayer.value) {
              // tenta de novo depois do vídeo, sem perder a completação
              _delayedRefreshTimer = Timer(const Duration(seconds: 30), () {
                if (mounted && !AppState.catalogComplete) {
                  unawaited(
                      loadAllEnabledSources(refresh: true, background: true)
                          .then((_) {
                    if (mounted) setState(() {});
                  }).catchError((_) {}));
                }
              });
              return;
            }
            unawaited(() async {
              await loadAllEnabledSources(refresh: true, background: true);
              if (mounted) setState(() {});
            }()
                .catchError((_) {}));
          });
        _delayedWorkTimer?.cancel();
        _delayedWorkTimer = Timer(const Duration(seconds: 45), () {
          if (!mounted || playerPlaying.value) return;
          for (final src in sources) unawaited(refreshEpg(src));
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
      loadError = 'Não consegui carregar as listas: $e';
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
    // Salva card + carrossel antes de abrir (detalhes ou player):
    // a volta restaura rolagem e foco neste mesmo card.
    var rowIdx = _homeRows.indexWhere((r) => r.id == _lastRowTitle);
    if (rowIdx < 0) rowIdx = _homeRows.indexWhere((r) => r.title == title);
    _saveOrigin(
      zone: rowIdx >= 0 ? 3 + rowIdx : _zone,
      rowId: rowIdx >= 0 ? _homeRows[rowIdx].id : _lastRowTitle,
      itemKey: i < list.length ? list[i].key : '',
      col: i,
    );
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

  void _cardFocused(String rowId, List<Item> list, int i, int rowIdx,
      {bool horizontal = false}) {
    if (topRouteIsPlayer.value || rowIdx < 0) return;
    // Remontagem durante rolagem não adota zona se a matriz está
    // levando o foco p/ outro destino.
    if (!_adoptFocus(_cardNode(rowId, i))) return;
    _zone = 3 + rowIdx;
    _colIdx = i;
    _lastRowTitle = rowId;
    _rowRemembered[rowId] = i;
    if (i < list.length) _focusedItemKey = list[i].key;
    TvNav.report(
        screen: 'home',
        zone: rowIdx < _homeRows.length ? _homeRows[rowIdx].title : rowId,
        column: i,
        element: i < list.length ? list[i].name : 'Ver tudo');
    // Destaque segue o card focado com debounce: só troca
    // quando a seta para (220 ms), só o hero redesenha.
    if (i < list.length) _scheduleHeroFollow(list[i]);
  }

  void _scheduleHeroFollow(Item it) {
    if (_heroItem.value?.key == it.key) return;
    _heroDebounce?.cancel();
    _heroDebounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted || topRouteIsPlayer.value) return;
      if (_heroItem.value?.key != it.key) _heroItem.value = it;
    });
  }

  void _setHeroNow(Item? it) {
    _heroDebounce?.cancel();
    if (it != null && _heroItem.value?.key != it.key) _heroItem.value = it;
  }

  // Foco morto após voltar do player/sessão longa (defeito
  // dele): o ExcludeFocus debaixo do player desfoca a Home e
  // NÃO devolve o foco ao sair; se a restauração pousava num
  // nó reciclado ou durante a trava de transição (700 ms, em
  // que o onFocus é suprimido), nenhuma seta respondia mais
  // p/ categorias/Configurações. Correção: ao sair do player
  // e por vigia enquanto a Home é a rota atual, tentativas
  // escalonadas recolocam o foco no card de origem/matriz;
  // tratador de setas é re-registrado (remove+add, sem
  // duplicar) e a primeira seta já move (matriz é a verdade,
  // toque nunca é consumido só p/ recolocar).
  void _onPlayerRouteChanged() {
    if (!topRouteIsPlayer.value) _scheduleFocusRecovery();
  }

  void _scheduleFocusRecovery() {
    final token = ++_recoveryToken;
    HardwareKeyboard.instance.removeHandler(_homeKeyHandler);
    HardwareKeyboard.instance.addHandler(_homeKeyHandler);
    FocusManager.instance.removeEarlyKeyEventHandler(_consumeHomeArrows);
    FocusManager.instance.addEarlyKeyEventHandler(_consumeHomeArrows);
    for (final delay in const [
      Duration.zero,
      Duration(milliseconds: 300),
      Duration(milliseconds: 800),
      Duration(milliseconds: 1600),
    ]) {
      Future<void>.delayed(delay, () {
        if (!mounted ||
            token != _recoveryToken ||
            topRouteIsPlayer.value ||
            !(ModalRoute.of(context)?.isCurrent ?? false)) {
          return;
        }
        if (_anyHomeFocus && !_hasOrigin) {
          _reportMatrixFocus();
          return;
        }
        _restoreFocus();
      });
    }
  }

  // Re-reporta zona/item da matriz (debug bate com o foco
  // real mesmo se o onFocus foi suprimido na transição).
  void _reportMatrixFocus() {
    final (zone, element) = switch (_zone) {
      0 => ('topo', _topLabel(_topIdx)),
      1 => ('destaques', _heroItem.value?.name ?? '-'),
      2 => ('categorias', _chipIdx < _chips.length ? _chips[_chipIdx].$1 : '-'),
      _ => (
          _zone - 3 < _homeRows.length
              ? _homeRows[_zone - 3].title
              : _lastRowTitle,
          _focusedItemKey.isEmpty ? '-' : _focusedItemKey
        ),
    };
    TvNav.report(
        screen: 'home',
        zone: zone,
        column: switch (_zone) {
          0 => _topIdx,
          1 => _heroIdx,
          2 => _chipIdx,
          _ => _colIdx,
        },
        element: element);
  }

  String _topLabel(int i) => switch (i) {
        0 => 'Início',
        1 => 'Filmes',
        2 => 'Séries',
        3 => 'Ao vivo',
        4 => 'Buscar',
        5 => 'Minha lista',
        6 => 'Perfil',
        7 => 'Configurações',
        _ => '-',
      };

  void _openSeeAll(_HomeRow r) {
    if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) return;
    final rowIdx = _homeRows.indexWhere((e) => e.id == r.id);
    _saveOrigin(
      zone: rowIdx >= 0 ? 3 + rowIdx : _zone,
      rowId: r.id,
      col: r.cols - 1,
    );
    final kindTitle = switch (r.kind) {
      Kind.movie => 'Filmes',
      Kind.series => 'Séries',
      Kind.live => 'Ao vivo',
      null => r.title,
    };
    _go(BrowsePage(
      title: r.fixedItems != null ? r.title : kindTitle,
      kind: r.kind,
      initialGroup: r.group,
      fixedItems: r.fixedItems,
    ));
  }

  Widget _seeAllCard(_HomeRow r, int i, int rowIdx) {
    const horizontal = false;
    final total = r.total > 0 ? r.total : (r.fixedItems?.length ?? 0);
    return Padding(
      key: ValueKey('${r.id}-ver-tudo'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: FocusBox(
        scaleOnFocus: true,
        focusScale: 1.06,
        tvFocusStyle: true,
        focusNode: _cardNode(r.id, i),
        ensureVisibleOnFocus: false,
        onFocus: () =>
            _cardFocused(r.id, r.items, i, rowIdx, horizontal: horizontal),
        onTap: () => _openSeeAll(r),
        child: SizedBox(
          width: _posterW,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 2 / 3,
                child: Container(
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.grid_view_rounded, color: fg, size: 34),
                        const SizedBox(height: 10),
                        Text(
                          'Ver tudo',
                          style: TextStyle(
                            color: fg,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (total > r.items.length) ...[
                          const SizedBox(height: 4),
                          Text(
                            '${AppState.fmtCount(total)} conteúdos',
                            style: TextStyle(color: muted, fontSize: 13),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 58), // alinha com nome+nota/ano
            ],
          ),
        ),
      ),
    );
  }

  // Grupo de travessia por seção (pedido dele): organiza a
  // ordem de leitura p/ Tab/leitor de tela. As SETAS continuam
  // consumidas pela matriz única (_consumeHomeArrows), então a
  // travessia geométrica não anda junto nem compete com ela.
  Widget _section(Widget child, String bandId) => Focus(
        // Âncora estável da faixa p/ o bypass vertical: não
        // recebe foco ela mesma (canRequestFocus/skipTraversal),
        // só agrupa os itens e prova que a faixa está montada.
        focusNode: _bandNode(bandId),
        canRequestFocus: false,
        skipTraversal: true,
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: child,
        ),
      );

  Widget row(_HomeRow r, int rowIdx) {
    final title = r.id;
    final list = r.items;
    // Continuar assistindo: pôster VERTICAL um pouco menor
    // (112x168) que as outras fileiras (132x198), correção
    // dele 2026-12-30. Progresso sobre a capa, nome e versão
    // exata embaixo, um card por série e versão.
    final horizontal = false;
    final live = r.kind == Kind.live;
    if (list.isEmpty) return const SizedBox.shrink();
    final shown = min(list.length, 18);
    // Chave do card = chave do item (ocorrência só p/ duplicado
    // exato): reordenar a faixa não remonta o card focado nem
    // troca o dono do foco. Índice na chave fazia isso.
    final seenKeys = <String, int>{};
    final cardKeys = <String>[
      for (var i = 0; i < shown; i++)
        () {
          final occ = seenKeys[list[i].cardKey] ?? 0;
          seenKeys[list[i].cardKey] = occ + 1;
          return occ == 0 ? list[i].cardKey : '${list[i].cardKey}#$occ';
        }(),
    ];
    // Sem GlobalKey por fileira: na rolagem longa a lista preguiçosa
    // recicla a fileira e a mesma GlobalKey aparecia duas vezes no
    // mesmo frame — exceção de build, e a fileira virava a faixa
    // azul só com "Cinemax" (ErrorWidget) no meio da Home.
    return _section(
        RepaintBoundary(
          child: ColoredBox(
            color: opaqueBg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  // Título com altura fixa: fileira = 44 + 288 = 332
                  // exatos (conta da rolagem vertical).
                  height: 44,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(tvSafeX, 14, tvSafeX, 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            r.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.rowTitle(fg),
                          ),
                        ),
                        if (r.id == 'continuar')
                          Text(
                            'Segure OK p/ remover',
                            style: TextStyle(fontSize: 13, color: muted),
                          ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  // Vertical: 272 do card + respiro. Continuar
                  // menor: 258. Escala 1.06 e borda inteiras
                  // nos dois (sem corte no zoom).
                  height: r.id == 'continuar' ? 258 : 288,
                  child: ListView.builder(
                    controller: _rowScroll(title),
                    scrollDirection: Axis.horizontal,
                    // clipChildren/clipToPadding desligados (pedido
                    // dele): o foco ampliado não corta nas extremidades.
                    clipBehavior: Clip.none,
                    physics: const ClampingScrollPhysics(),
                    // 700 (pedido dele): o 1º card e os vizinhos não
                    // desmontam ao entrar na faixa. Preço no Lite:
                    // ~5 cards extras por fileira visível, capa com
                    // decode pequeno e cache de imagem limitado.
                    cacheExtent: 700,
                    // Largura fixa por card: a extensão total da fileira
                    // é exata desde o primeiro frame, então rolar até o
                    // fim (inclusive "Ver tudo") nunca fica curto nem
                    // esconde o card focado fora da margem lateral.
                    itemExtent: _stepFor(title),
                    padding:
                        const EdgeInsets.symmetric(horizontal: tvSafeX - 6),
                    // Último card é "Ver tudo": o foco nunca some no fim
                    // da fileira; OK abre a categoria inteira.
                    itemCount: shown + (r.hasSeeAll ? 1 : 0),
                    itemBuilder: (_, i) => i >= shown
                        ? _seeAllCard(r, i, rowIdx)
                        : Poster(
                            key: ValueKey(cardKeys[i]),
                            item: list[i],
                            width: _widthFor(title),
                            horizontal: horizontal,
                            showNameBelow: true,
                            scaleOnFocus: true,
                            focusScale: 1.06,
                            tvFocusStyle: true,
                            focusNode: _cardNode(title, i),
                            ensureVisibleOnFocus: false,
                            onLongPress: r.id == 'continuar'
                                ? () => _removeContinueItem(list[i])
                                : null,
                            onFocus: () => _cardFocused(title, list, i, rowIdx,
                                horizontal: horizontal),
                            onTap: () =>
                                _tapRowItem(r.title, list, i, live: live),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
        r.id);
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

  void _menuSelect(String id) {
    if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) return;
    switch (id) {
      case 'inicio':
        if (_scroll.hasClients) _scroll.jumpTo(0);
        _focusTop(0);
        if (AppState.items.isEmpty) _boot(force: true);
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

  // ---------- barra superior (referência em preto) ----------
  // Logo Cinemax à esquerda, pílula central Filmes/Séries/Ao
  // vivo/Buscar, Minha lista/Perfil/Configurações à direita.
  // Seta só move; OK abre. Painéis sólidos, sem vidro/blur.
  Widget _topItem(int i, String id, Widget Function(bool focused) child,
      {double? width}) {
    return ListenableBuilder(
      listenable: _topNodes[i],
      builder: (_, __) {
        final focused = _topNodes[i].hasFocus;
        return Semantics(
          button: true,
          label: switch (id) {
            'inicio' => 'Início',
            'movie' => 'Filmes',
            'series' => 'Séries',
            'live' => 'Ao vivo',
            'search' => 'Buscar',
            'favs' => 'Minha lista',
            'profile' => 'Perfil',
            'settings' => 'Configurações',
            _ => id,
          },
          child: InkWell(
            focusNode: _topNodes[i],
            canRequestFocus: true,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            onTap: () => _menuSelect(id),
            onFocusChange: (v) {
              if (v && _adoptFocus(_topNodes[i])) {
                navClick();
                _zone = 0;
                _topIdx = i;
                TvNav.report(
                    screen: 'home',
                    zone: 'topo',
                    column: i,
                    element: switch (id) {
                      'inicio' => 'Início',
                      'movie' => 'Filmes',
                      'series' => 'Séries',
                      'live' => 'Ao vivo',
                      'search' => 'Buscar',
                      'favs' => 'Minha lista',
                      'profile' => 'Perfil',
                      'settings' => 'Configurações',
                      _ => id,
                    });
              }
            },
            child: AnimatedScale(
              scale: focused ? 1.06 : 1.0,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOutCubic,
              child: Container(
                width: width,
                height: 42,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: focused ? focusAccent : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: child(focused),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _topBar() {
    TextStyle label(bool f) => TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: f ? onFocusAccent : fg,
        );
    Color iconColor(bool f) => f ? onFocusAccent : fg;
    final profileName = AppState.profile?.name ?? '';
    return _section(
        RepaintBoundary(
          child: Container(
            height: 58,
            color: opaqueBg,
            padding: const EdgeInsets.symmetric(horizontal: tvSafeX),
            child: Row(
              children: [
                _topItem(
                  0,
                  'inicio',
                  (f) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset('assets/icon.png',
                          width: 28,
                          height: 28,
                          errorBuilder: (_, __, ___) => Icon(
                              Icons.movie_outlined,
                              size: 28,
                              color: iconColor(f))),
                      const SizedBox(width: 8),
                      Text('Cinemax',
                          style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: iconColor(f))),
                    ],
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _topItem(
                          1, 'movie', (f) => Text('Filmes', style: label(f))),
                      _topItem(
                          2, 'series', (f) => Text('Séries', style: label(f))),
                      _topItem(
                          3, 'live', (f) => Text('Ao vivo', style: label(f))),
                      _topItem(
                          4,
                          'search',
                          (f) => Icon(Icons.search,
                              size: 22, color: iconColor(f))),
                    ],
                  ),
                ),
                const Spacer(),
                _topItem(
                    5,
                    'favs',
                    (f) => Icon(Icons.bookmark_outline,
                        size: 24, color: iconColor(f))),
                _topItem(
                  6,
                  'profile',
                  (f) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: deep,
                        child: Text(
                          profileName.isEmpty
                              ? '?'
                              : profileName.characters.first.toUpperCase(),
                          style: TextStyle(
                              color: fg,
                              fontSize: 12,
                              fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (profileName.isNotEmpty) ...[
                        const SizedBox(width: 7),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 110),
                          child: Text(profileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: label(f)),
                        ),
                      ],
                    ],
                  ),
                ),
                _topItem(
                    7,
                    'settings',
                    (f) => Icon(Icons.settings_outlined,
                        size: 24, color: iconColor(f))),
              ],
            ),
          ),
        ),
        'topo');
  }

  // ---------- destaque grande seguindo o foco ----------
  // Referência 2026-12-30, adaptada: barra superior continua
  // no topo (menu lateral da imagem excluído a pedido dele).
  // Imagem à direita, título/duração/ano/nota/gênero/sinopse/
  // elenco à esquerda, Assistir + Minha lista. Troca com
  // debounce e só este bloco redesenha (Lite).
  void _openFeatured(Item it) {
    if (PlayerRouteGuard.isOpen || PlayerRouteGuard.transitioning) return;
    _saveOrigin(zone: 1, itemKey: it.key, col: _heroIdx);
    if (it.kind == Kind.live || AppState.progressOf(it) > 0) {
      final eps = it.kind == Kind.series
          ? (AppState.catalog?.episodesBySeries[
                  seriesKey(it.series.isNotEmpty ? it.series : it.name)] ??
              const <Item>[])
          : const <Item>[];
      pushPlayer(context, item: it, episodes: eps).then((_) {
        if (mounted) {
          setState(() {});
          _scheduleFocusRecovery();
        }
      });
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailPage(item: it)),
      ).then((_) {
        if (mounted) {
          setState(() {});
          _scheduleFocusRecovery();
        }
      });
    }
  }

  Widget _heroButton(int i, String label, IconData icon, VoidCallback onTap,
      {bool filled = false}) {
    return FocusBox(
      focusNode: _heroNodes[i],
      ensureVisibleOnFocus: false,
      scaleOnFocus: true,
      focusScale: 1.06,
      tvFocusStyle: true,
      onFocus: () {
        if (!_adoptFocus(_heroNodes[i])) return;
        _zone = 1;
        _heroIdx = i;
        TvNav.report(
            screen: 'home',
            zone: 'destaques',
            column: i,
            element: _heroItem.value?.name ?? label);
      },
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: filled ? pinkAccent : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: filled
              ? null
              : Border.all(color: fg.withValues(alpha: 0.55), width: 1.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: filled ? Colors.white : fg, size: 22),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    color: filled ? Colors.white : fg,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  Widget _heroCards() {
    return ValueListenableBuilder<Item?>(
      valueListenable: _heroItem,
      builder: (_, heroIt, __) {
        final it =
            heroIt ?? (_featuredItems.isNotEmpty ? _featuredItems.first : null);
        if (it == null) {
          final message = loadError.isNotEmpty
              ? loadError
              : loading
                  ? (loadStage.isNotEmpty
                      ? loadStage
                      : 'O conteúdo está sendo carregado pela primeira vez, demora mais um pouco…')
                  : hasSources
                      ? 'Use a barra acima para Filmes, Séries e Ao vivo.'
                      : 'Adicione uma lista em Configurações para ver filmes e séries aqui.';
          return Padding(
            padding: const EdgeInsets.fromLTRB(tvSafeX, 8, tvSafeX, 4),
            child: Container(
              height: 150,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Cinemax',
                      style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: fg)),
                  const SizedBox(height: 8),
                  Text(message,
                      style:
                          TextStyle(fontSize: 13, height: 1.35, color: muted)),
                ],
              ),
            ),
          );
        }
        final meta = MetadataCache.forItem(it);
        final year =
            (meta?.year.isNotEmpty ?? false) ? meta!.year : it.titleYear.$2;
        final rating = displayRatingOf(it);
        final fav = AppState.isFav(it);
        final durMs = AppState.durationMsOf(it);
        final duration = durMs > 0
            ? () {
                final m = durMs ~/ 60000;
                return m >= 60 ? '${m ~/ 60}h ${m % 60}min' : '${m}min';
              }()
            : '';
        final genres = (meta?.genres.isNotEmpty ?? false)
            ? meta!.genres
            : (it.group.isNotEmpty ? it.group : '');
        final plot = (meta?.plot.isNotEmpty ?? false) ? meta!.plot : it.plot;
        final cast = (meta?.cast.isNotEmpty ?? false)
            ? meta!.cast
            : (meta?.director.isNotEmpty ?? false)
                ? 'Direção: ${meta!.director}'
                : '';
        final kindLabel = it.kind == Kind.series
            ? 'Série'
            : it.kind == Kind.live
                ? 'Ao vivo'
                : 'Filme';
        final metaLine = [
          kindLabel,
          if (it.kind == Kind.series && it.episode > 0)
            'T${it.season} • E${it.episode}',
          if (duration.isNotEmpty) duration,
          if (year.isNotEmpty) year,
          if (rating != null && rating > 0) '★ ${rating.toStringAsFixed(1)}',
          if (genres.isNotEmpty) genres,
          if (it.audioLabel != 'Áudio não informado') it.audioLabel,
        ].join('  •  ');
        return _section(
            RepaintBoundary(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(tvSafeX, 10, tvSafeX, 6),
                child: Container(
                  height: 248,
                  clipBehavior: Clip.hardEdge,
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 0,
                        width: 520,
                        child: ArtworkImage(
                          key: ValueKey('destaque-${it.key}'),
                          item: it,
                          candidates: [
                            ...AppState.backdropCandidates(it),
                            for (final c in AppState.posterCandidates(it))
                              if (!AppState.backdropCandidates(it).contains(c))
                                c,
                          ],
                          backdrop: true,
                          fillFrame: true,
                          fallback: const SizedBox.shrink(),
                          // Decode controlado: 780x439 cobre o
                          // quadro na TV sem imagem gigante.
                          cacheWidth: 780,
                          cacheHeight: 439,
                        ),
                      ),
                      // Véu sólido/gradiente p/ texto legível nos
                      // dois temas, sem blur contínuo.
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                panel,
                                panel.withValues(alpha: 0.92),
                                panel.withValues(alpha: 0.35),
                                Colors.transparent,
                              ],
                              stops: const [0, 0.42, 0.68, 1],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
                        child: SizedBox(
                          width: 560,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayTitleOf(it),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 34,
                                  height: 1.08,
                                  fontWeight: FontWeight.w800,
                                  color: fg,
                                ),
                              ),
                              const SizedBox(height: 7),
                              Text(
                                metaLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14, color: muted),
                              ),
                              if (plot.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  plot,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 14,
                                      height: 1.3,
                                      color: fg.withValues(alpha: 0.88)),
                                ),
                              ],
                              if (cast.isNotEmpty) ...[
                                const SizedBox(height: 7),
                                Text(
                                  cast,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 13, color: muted),
                                ),
                              ],
                              const Spacer(),
                              Row(
                                children: [
                                  _heroButton(0, 'Assistir', Icons.play_arrow,
                                      () => _openFeatured(it),
                                      filled: true),
                                  const SizedBox(width: 12),
                                  _heroButton(
                                      1,
                                      fav ? 'Na minha lista' : 'Minha lista',
                                      fav
                                          ? Icons.bookmark
                                          : Icons.bookmark_outline, () {
                                    AppState.toggleFav(it);
                                    setState(() {});
                                  }),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            'hero');
      },
    );
  }

  // ---------- chips de categorias ----------
  // OK no chip pula direto p/ a fileira da categoria (comportamento
  // único e previsível); seta só anda entre os chips.
  Widget _chipsRow() {
    if (_chips.isEmpty) return const SizedBox.shrink();
    return _section(
        RepaintBoundary(
          child: SizedBox(
            height: 54,
            child: ListView.builder(
              controller: _chipScroll,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              physics: const ClampingScrollPhysics(),
              cacheExtent: 700,
              padding: const EdgeInsets.symmetric(horizontal: tvSafeX - 6),
              itemCount: _chips.length,
              itemBuilder: (_, i) {
                final chip = _chips[i];
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: FocusBox(
                    focusNode: _chipNode(i),
                    ensureVisibleOnFocus: false,
                    scaleOnFocus: true,
                    focusScale: 1.06,
                    tvFocusStyle: true,
                    onFocus: () {
                      if (!_adoptFocus(_chipNode(i))) return;
                      _zone = 2;
                      _chipIdx = i;
                      _focusedChipLabel = chip.$1;
                      TvNav.report(
                          screen: 'home',
                          zone: 'categorias',
                          column: i,
                          element: chip.$1);
                    },
                    onTap: () {
                      if (chip.$3 < 0 || chip.$3 >= _homeRows.length) return;
                      _focusRow(
                          chip.$3, _rowRemembered[_homeRows[chip.$3].id] ?? 0);
                    },
                    child: Container(
                      width: _chipWidth(chip.$1) - 12,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        // Transparente: o fundo do seletor TV
                        // (#14/#22FFFFFF) é quem pinta o chip.
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(chip.$2, size: 19, color: fg),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              chip.$1,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: fg),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        'categorias');
  }

  IconData _chipIcon(String label) {
    final k = seriesKey(label);
    if (k.contains('alta') || k.contains('melhor')) return Icons.whatshot;
    if (k.contains('acao')) return Icons.bolt;
    if (k.contains('romance') || k.contains('amor')) return Icons.favorite;
    if (k.contains('anima') || k.contains('desenho')) return Icons.animation;
    if (k.contains('terror') || k.contains('horror')) return Icons.dark_mode;
    if (k.contains('comedia')) return Icons.sentiment_very_satisfied;
    if (k.contains('familia') || k.contains('infantil')) {
      return Icons.family_restroom;
    }
    if (k.contains('classico')) return Icons.star;
    if (k.contains('dorama') || k.contains('novela')) return Icons.tv;
    if (k.contains('serie')) return Icons.video_library_outlined;
    if (k.contains('filme')) return Icons.movie_outlined;
    if (k.contains('vivo') || k.contains('canal')) return Icons.live_tv;
    if (k.contains('document')) return Icons.public;
    if (k.contains('musica') || k.contains('show')) return Icons.music_note;
    if (k.contains('esporte')) return Icons.sports_soccer;
    if (k.contains('noticia')) return Icons.newspaper;
    return Icons.category_outlined;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    // Fileiras/chips/destaques cacheados: rebuild de capa ou
    // status não remonta categorias/gêneros/Continuar varrendo
    // o catálogo de novo. Chave muda com catálogo, perfil,
    // histórico, assistidos ou favoritos.
    final rowsKey = '${AppState.catalogVersion}|${AppState.pid}|'
        '${AppState.history.length}|${AppState.history.firstOrNull}|'
        '${AppState.history.lastOrNull}|${AppState.watched.length}|'
        '${Object.hashAllUnordered(AppState.favs)}|$hasSources';
    if (rowsKey == _rowsCacheKey && _rowsCache.isNotEmpty) {
      _homeRows = _rowsCache;
      _chips = _chipsCache;
      _featuredItems = _featuredCache;
      if (_heroItem.value == null && _featuredItems.isNotEmpty) {
        _setHeroNow(_featuredItems.first);
      }
    } else {
      // Posição da matriz ANTES do update: se o Continuar entrar
      // ou sair, o número da zona muda de dono — sem remapear,
      // a próxima seta pousava na fileira errada (salto p/
      // baixo/outro lado ao sair do Continuar).
      final oldZone = _zone;
      final oldRowId = _lastRowTitle;
      final oldItemKey = _focusedItemKey;
      final oldChipLabel = _focusedChipLabel;
      _rowsCacheKey = rowsKey;
      final continueSeen = <String>{};
      final continueSeriesSeen = <String>{};
      final continueItems = <Item>[];
      for (final k in AppState.history) {
        // Item lembrado primeiro: é a versão exata assistida
        // (dublado não abre legendado). Catálogo só completa
        // com a mesma versão/lista e os servidores dela.
        final remembered = AppState.rememberedContinueItem(k);
        final it = remembered == null
            ? AppState.byKey(k)
            : (AppState.exactCatalogVersion(remembered) ?? remembered);
        if (it == null || it.kind == Kind.live) continue;
        if (!continueSeen.add(it.versionId)) continue;
        if (AppState.isWatched(it)) continue;
        if (AppState.progressOf(it) <= 0) continue;
        // Um card só por série E versão: o episódio mais
        // recente daquela versão (histórico vem do mais novo
        // p/ o mais antigo).
        if (it.kind == Kind.series &&
            !continueSeriesSeen.add(
                '${seriesKey(it.series.isNotEmpty ? it.series : it.name)}|${it.audioLabel}')) {
          continue;
        }
        continueItems.add(it);
      }
      final catalog = AppState.catalog;
      final movies = catalog?.movies.take(18).toList() ?? const <Item>[];
      final series = catalog?.series.take(18).toList() ?? const <Item>[];
      final live = catalog?.live.take(18).toList() ?? const <Item>[];
      // Home curta (pedido dele): Continuar assistindo + só umas
      // CINCO categorias. Critério: Em alta (Melhores filmes) e
      // Clássicos curadas primeiro, depois as primeiras
      // categorias reais da lista na prioridade já existente
      // (Netflix/HBO/Prime/Disney...), completando com gêneros
      // se faltar. Filmes/Séries/Ao vivo e todas as outras
      // categorias continuam nas abas e na busca — nada some do
      // app, só sai da tela inicial (rolagem bem mais curta).
      final rows = <_HomeRow>[];
      final rowIds = <String>{};
      void addRow(_HomeRow r) {
        if (r.items.isEmpty || !rowIds.add(r.id)) return;
        rows.add(r);
      }

      addRow(_HomeRow('continuar', 'Continuar assistindo', continueItems));
      // “Porque você assistiu <título>” (referência): usa a
      // recomendação local já existente (histórico/favoritos/
      // gostei, gênero/elenco/categoria), pool limitado e só
      // na montagem cacheada das fileiras — navegar não
      // recalcula nada. Sem histórico ou sem parecidos
      // suficientes, a fileira não renderiza.
      if (catalog != null && AppState.history.isNotEmpty) {
        final poolByKey = <String, Item>{};
        void poolAdd(Iterable<Item> items) {
          for (final it in items) {
            if (it.kind != Kind.live && poolByKey.length < 700) {
              poolByKey.putIfAbsent(it.key, () => it);
            }
          }
        }

        Item? resolveEntry(String entry) {
          final remembered = AppState.rememberedContinueItem(entry);
          return remembered == null
              ? AppState.byKey(entry)
              : (AppState.exactCatalogVersion(remembered) ?? remembered);
        }

        final historyItems = <Item>[];
        for (final entry in AppState.history.take(30)) {
          final it = resolveEntry(entry);
          if (it != null && it.kind != Kind.live) {
            historyItems.add(it);
            poolAdd([it]);
          }
        }
        poolAdd(catalog.trending);
        poolAdd(catalog.recent);
        poolAdd(catalog.classics);
        for (final r in catalog.genreRows) {
          poolAdd(r.$2.take(24));
        }
        for (final r in catalog.categoryRows) {
          poolAdd(r.$2.take(18));
        }
        poolAdd(catalog.movies.take(140));
        poolAdd(catalog.series.take(140));
        final pool = poolByKey.values.toList();
        List<String> keysFor(Set<String> ids) => [
              for (final it in pool)
                if (ids.contains(it.contentId) || ids.contains(it.key)) it.key,
            ];
        final features = <String, (String, int, String, double, double)>{};
        for (final it in pool) {
          final m = MetadataCache.forItem(it);
          if (m == null) continue;
          features[it.key] = (
            m.genres,
            int.tryParse(m.year) ?? 0,
            m.cast,
            m.popularity,
            m.score,
          );
        }
        final rec = buildRecommendations((
          pool: pool,
          favKeys: keysFor(AppState.favs),
          likedKeys: keysFor(AppState.liked),
          dislikedKeys: keysFor(AppState.disliked),
          historyKeys: [for (final it in historyItems) it.key],
          watchedSeries: {
            for (final it in historyItems)
              if (it.kind == Kind.series)
                seriesKey(it.series.isNotEmpty ? it.series : it.name),
          }.toList(),
          progress: {
            for (final it in historyItems)
              it.key: AppState.progressFraction(it),
          },
          features: features,
          trendRank: {
            for (var i = 0; i < catalog.trending.length; i++)
              catalog.trending[i].key: i,
          },
        ));
        final seed = historyItems.firstOrNull;
        if (seed != null && rec.becauseTitle.isNotEmpty) {
          final seenBecause = <String>{};
          final becauseItems = [
            for (final it in rec.because)
              if (it.contentId != seed.contentId &&
                  seenBecause.add(it.versionId))
                it,
          ];
          if (becauseItems.length >= 4) {
            final kindLabel = seed.kind == Kind.series ? 'Séries' : 'Filmes';
            addRow(_HomeRow(
              'porque-assistiu',
              'Porque você assistiu ${rec.becauseTitle} — $kindLabel',
              becauseItems.take(18).toList(),
              kind: seed.kind,
              fixedItems: becauseItems.take(60).toList(),
              total: min(becauseItems.length, 60),
            ));
          }
        }
      }
      final bestMovies = [
        for (final it in catalog?.trending ?? const <Item>[])
          if (it.kind == Kind.movie) it,
      ];
      final classics = catalog?.classics ?? const <Item>[];
      var categoryCount = 0;
      void addCategory(_HomeRow r) {
        if (categoryCount >= 5 || r.items.isEmpty) return;
        final before = rows.length;
        addRow(r);
        if (rows.length > before) categoryCount++;
      }

      // Adicionados recentemente (pedido dele): filmes e séries
      // em fileiras separadas, logo após o Continuar. Data real
      // do Xtream (added) quando a lista informa; sem data, a
      // ordem de chegada do catálogo (sem inventar data na
      // tela). Contam nas cinco categorias da Home curta.
      // Ordem final: Continuar + Porque você assistiu (se
      // houver) + Recentes Filmes + Recentes Séries +
      // Melhores + Clássicos + 1 categoria da lista = 7
      // fileiras no máximo. Sem recentes, não renderiza e a
      // vaga volta p/ as categorias.
      List<Item> recentOf(List<Item> items) {
        final withAdded = [
          for (final it in items)
            if (it.added > 0) it,
        ]..sort((a, b) => b.added.compareTo(a.added));
        final source = withAdded.length >= 6 ? withAdded : items;
        final seen = <String>{};
        return [
          for (final it in source)
            if (seen.add(it.versionId)) it,
        ].take(60).toList();
      }

      final recentMovies = recentOf(catalog?.movies ?? const <Item>[]);
      if (recentMovies.length >= 4) {
        addCategory(_HomeRow('recentes-filmes',
            'Adicionados recentemente — Filmes', recentMovies.take(18).toList(),
            kind: Kind.movie,
            fixedItems: recentMovies,
            total: recentMovies.length));
      }
      final recentSeries = recentOf(catalog?.series ?? const <Item>[]);
      if (recentSeries.length >= 4) {
        addCategory(_HomeRow('recentes-series',
            'Adicionados recentemente — Séries', recentSeries.take(18).toList(),
            kind: Kind.series,
            fixedItems: recentSeries,
            total: recentSeries.length));
      }
      if (bestMovies.length >= 4) {
        addCategory(_HomeRow(
            'melhores-filmes', 'Melhores filmes', bestMovies.take(18).toList(),
            kind: Kind.movie,
            fixedItems: bestMovies,
            total: bestMovies.length));
      }
      if (classics.length >= 4) {
        addCategory(_HomeRow(
            'classicos', 'Clássicos', classics.take(18).toList(),
            fixedItems: classics, total: classics.length));
      }
      final catTitles = <String>{};
      for (final r in catalog?.categoryRows ??
          const <(String, List<Item>, Kind, String, int)>[]) {
        if (categoryCount >= 5) break;
        final norm = seriesKey(r.$4);
        // Sem repetir Em alta/Clássicos com outro nome.
        if ((bestMovies.length >= 4 && norm.contains('melhores')) ||
            (classics.length >= 4 && norm.contains('classico'))) {
          continue;
        }
        if (!catTitles.add(norm)) continue;
        addCategory(_HomeRow(
          'cat-${r.$3.index}-${r.$4}',
          r.$1,
          r.$2,
          kind: r.$3,
          group: r.$4,
          total: r.$5,
        ));
      }
      for (final r in catalog?.genreRows ?? const <(String, List<Item>)>[]) {
        if (categoryCount >= 5) break;
        if (catTitles.contains(seriesKey(r.$1))) continue;
        addCategory(_HomeRow('genero-${r.$1}', r.$1, r.$2.take(12).toList(),
            fixedItems: r.$2, total: r.$2.length));
      }
      // Lista sem categorias detectadas: não deixa a Home vazia.
      if (categoryCount == 0) {
        addRow(_HomeRow('filmes', 'Filmes', movies,
            kind: Kind.movie, total: catalog?.movies.length ?? 0));
        addRow(_HomeRow('series', 'Séries', series,
            kind: Kind.series, total: catalog?.series.length ?? 0));
        addRow(_HomeRow('ao-vivo', 'Ao vivo', live,
            kind: Kind.live, total: catalog?.live.length ?? 0));
      }
      // Ordem das fileiras mudou (ex.: Recentes entraram): a
      // próxima rolagem vertical não pode ser deduplicada pela
      // zona antiga de mesmo número.
      if (_homeRows.map((r) => r.id).join('|') !=
          rows.map((r) => r.id).join('|')) {
        _lastScrolledZone = -1;
      }
      _homeRows = rows;
      // Chips: só as categorias presentes na Home (Melhores
      // vira "Em alta") — nenhum chip morto nem salto p/
      // fileira inexistente.
      final chips = <(String, IconData, int)>[];
      final chipLabels = <String>{};
      for (var i = 0; i < rows.length && chips.length < 5; i++) {
        final r = rows[i];
        if (r.id == 'continuar' ||
            r.id == 'porque-assistiu' ||
            r.id == 'filmes' ||
            r.id == 'series' ||
            r.id == 'ao-vivo') {
          continue;
        }
        final label = switch (r.id) {
          'melhores-filmes' => 'Em alta',
          'recentes-filmes' => 'Filmes recentes',
          'recentes-series' => 'Séries recentes',
          _ => r.title.split(' • ').first,
        };
        if (!chipLabels.add(seriesKey(label))) continue;
        chips.add((label, _chipIcon(label), i));
      }
      _chips = chips;
      // Destaque inicial cacheado por versão do catálogo:
      // preferem arte larga, títulos distintos, tipos diferentes
      // quando der. Não trocam ao navegar (era o travamento).
      if (_featuredCacheVersion != AppState.catalogVersion) {
        _featuredCacheVersion = AppState.catalogVersion;
        final pool = <Item>[];
        final seen = <String>{};
        for (final it in [
          ...(catalog?.trending ?? const <Item>[]),
          ...movies,
          ...series,
        ]) {
          if (it.kind == Kind.live) continue;
          if (seen.add(it.contentId)) pool.add(it);
        }
        // Arte larga de verdade primeiro (backdrop da lista ou
        // TMDB); pôster entra depois. Antes qualquer candidata
        // (inclusive pôster) contava e o destaque nascia sem
        // imagem larga, só texto no card.
        bool hasRealBackdrop(Item it) {
          final m = MetadataCache.forItem(it);
          return (m?.backdrop.isNotEmpty ?? false) ||
              !isBadArtworkUrl(it.backdrop, backdrop: true) ||
              it.allVersions
                  .any((v) => !isBadArtworkUrl(v.backdrop, backdrop: true));
        }

        final withArt = [
          for (final it in pool)
            if (hasRealBackdrop(it)) it,
          for (final it in pool)
            if (!hasRealBackdrop(it) &&
                AppState.posterCandidates(it).isNotEmpty)
              it,
        ];
        final ordered = [
          ...withArt,
          ...pool.where((e) => !withArt.contains(e))
        ];
        final picked = <Item>[];
        if (ordered.isNotEmpty) {
          picked.add(ordered.first);
          final second = ordered.firstWhere(
            (e) =>
                e.contentId != picked.first.contentId &&
                e.kind != picked.first.kind,
            orElse: () => ordered.firstWhere(
                (e) => e.contentId != picked.first.contentId,
                orElse: () => ordered.first),
          );
          if (second.contentId != picked.first.contentId) picked.add(second);
        }
        _featuredCache = picked;
      }
      _featuredItems = _featuredCache;
      if (_heroItem.value == null) {
        _setHeroNow(continueItems.firstOrNull ?? _featuredItems.firstOrNull);
      }
      // Remapeia a matriz p/ a MESMA fileira/item de antes do
      // update (Continuar inserido acima desloca a zona junto).
      if (_initialFocusDone && oldZone >= 3 && oldRowId.isNotEmpty) {
        final idx = rows.indexWhere((r) => r.id == oldRowId);
        if (idx >= 0) {
          _zone = 3 + idx;
          _lastRowTitle = oldRowId;
          if (oldItemKey.isNotEmpty) {
            final at = rows[idx].items.indexWhere((e) => e.key == oldItemKey);
            if (at >= 0 && at < rows[idx].cols) _colIdx = at;
          }
          _colIdx = _colIdx.clamp(0, rows[idx].cols - 1);
          _rowRemembered[oldRowId] = _colIdx;
          _focusedItemKey = _colIdx < rows[idx].items.length
              ? rows[idx].items[_colIdx].key
              : '';
        } else if (rows.isNotEmpty) {
          // A fileira focada sumiu (Continuar esvaziou): fica na
          // fileira que ocupou o lugar, sem descer além dela.
          final idx = (oldZone - 3).clamp(0, rows.length - 1);
          _zone = 3 + idx;
          _lastRowTitle = rows[idx].id;
          _colIdx = _colIdx.clamp(0, rows[idx].cols - 1);
          _focusedItemKey = _colIdx < rows[idx].items.length
              ? rows[idx].items[_colIdx].key
              : '';
        } else {
          _zone = chips.isNotEmpty ? 2 : (_featuredItems.isNotEmpty ? 1 : 0);
        }
      } else if (_initialFocusDone && oldZone == 2 && chips.isNotEmpty) {
        final idx = chips.indexWhere((c) => c.$1 == oldChipLabel);
        if (idx >= 0) _chipIdx = idx;
        _chipIdx = _chipIdx.clamp(0, chips.length - 1);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pruneCardNodes();
      });
      _rowsCache = _homeRows;
      _chipsCache = _chips;
    }
    if (!_initialFocusDone && !loading) {
      _initialFocusDone = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (ModalRoute.of(context)?.isCurrent ?? false) &&
            !topRouteIsPlayer.value &&
            !_anyHomeFocus) {
          if (_featuredItems.isNotEmpty) {
            _focusHero(0);
          } else {
            _focusTop(1);
          }
        }
      });
    } else if (_initialFocusDone && !_focusEnsureScheduled) {
      // Rebuild (capas/catálogo) não pode roubar nem apagar o
      // foco: se ele caiu e a Home é a rota atual, recoloca.
      _focusEnsureScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusEnsureScheduled = false;
        if (!mounted ||
            topRouteIsPlayer.value ||
            !(ModalRoute.of(context)?.isCurrent ?? false)) {
          return;
        }
        if (!_anyHomeFocus) _restoreFocus();
      });
    }
    final statusText = loading
        ? ''
        : (AppState.loadWarning.isNotEmpty
            ? AppState.loadWarning
            : (loadError.isNotEmpty ? loadError : ''));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // Escada do Voltar: fileira distante -> menu/topo primeiro;
        // só no menu o Voltar 2x sai do app.
        if (_zone != 0) {
          _exitArmedAt = null;
          if (_showExitHint) setState(() => _showExitHint = false);
          _focusTop(_topIdx);
          return;
        }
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
          body: ColoredBox(
            color: opaqueBg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _topBar(),
                if (_showExitHint)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(tvSafeX, 6, tvSafeX, 2),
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
                        child: Text(
                          'Aperte Voltar novamente para sair',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ),
                    ),
                  ),
                ValueListenableBuilder<String>(
                  valueListenable: AppState.loadStageLabel,
                  builder: (_, stageLabel, __) {
                    if (stageLabel.isEmpty || loading) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding:
                          const EdgeInsets.fromLTRB(tvSafeX, 4, tvSafeX, 0),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          '$stageLabel • ${AppState.countsLabel}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: muted),
                        ),
                      ),
                    );
                  },
                ),
                if (statusText.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(tvSafeX, 4, tvSafeX, 0),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        statusText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: muted),
                      ),
                    ),
                  ),
                Expanded(
                  child: RepaintBoundary(
                    child: ClipRect(
                      child: CustomScrollView(
                        key: _homeListKey,
                        controller: _scroll,
                        physics: const ClampingScrollPhysics(),
                        // Cache moderado: só o que está perto da
                        // tela existe (Lite); fileiras fora de
                        // tela são recicladas e liberam as capas.
                        cacheExtent: 200,
                        slivers: [
                          SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _heroCards(),
                                _chipsRow(),
                              ],
                            ),
                          ),
                          // Altura fixa por fileira: extensão
                          // total exata desde o primeiro frame,
                          // subir e descer é aritmética — sem
                          // estimativa que encolhe no caminho e
                          // deixa a tela vazia/só com o nome.
                          // Extent exato por fileira (Continuar
                          // horizontal é mais baixo): subir/descer
                          // continua aritmética, sem estimativa.
                          SliverVariedExtentList(
                            itemExtentBuilder: (r, _) => _extentAt(r),
                            delegate: SliverChildBuilderDelegate(
                              (_, r) => row(_homeRows[r], r),
                              childCount: _homeRows.length,
                            ),
                          ),
                          if (_homeRows.isEmpty && hasSources && !loading)
                            SliverToBoxAdapter(
                                child: emptyRow('Filmes e séries')),
                          const SliverToBoxAdapter(child: SizedBox(height: 48)),
                        ],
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
    // Volta de grade/busca/configurações p/ onde estava na Home
    // (topo volta ao topo; "Ver tudo" volta ao card da fileira).
    _saveOrigin(
        zone: _zone, rowId: _zone >= 3 ? _lastRowTitle : '', col: _colIdx);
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
  bool _loadingFull = false;
  String _loadFullStatus = '';
  Timer? _loadFullTimer;
  // rascunho de Player e fluxo: só grava em "Salvar alterações"
  late String _draftFormat = PlayerSettings.streamFormat;
  late bool _draftAutoCatalog = PlayerSettings.autoCatalog;
  late int _draftEpgDays = PlayerSettings.epgDays;
  late String _draftDecoder = PlayerSettings.decoder;
  late int _draftBufferMb = PlayerSettings.bufferLimitMb;
  late bool _draftAudioHw = PlayerSettings.audioHardware;
  late bool _draftPixelGl = PlayerSettings.pixelOpenGl;

  // Um único sistema de foco em Configurações: linhas registradas
  // na ordem visual. Cima/baixo troca de linha lembrando a coluna;
  // esquerda/direita anda só dentro da linha (chips/botões).
  final _focusNodes = <String, FocusNode>{};
  List<(String, List<String>)> _focusRows = const [];
  final _rowCols = <String, int>{};
  int _focusRowIdx = 0, _focusColIdx = 0, _focusToken = 0;
  String? _lastFocusId;
  final _settingsScroll = ScrollController();

  FocusNode _node(String id) {
    return _focusNodes.putIfAbsent(id, () {
      final node = FocusNode(debugLabel: 'settings-$id');
      node.addListener(() {
        if (!node.hasFocus) return;
        _lastFocusId = id;
        for (var r = 0; r < _focusRows.length; r++) {
          final c = _focusRows[r].$2.indexOf(id);
          if (c >= 0) {
            _focusRowIdx = r;
            _focusColIdx = c;
            _rowCols[_focusRows[r].$1] = c;
            break;
          }
        }
        TvNav.report(
            screen: 'settings',
            zone: 'opcoes',
            column: _focusColIdx,
            element: id);
        if (!id.startsWith('bottom-')) _revealSettingsNode(node);
      });
      return node;
    });
  }

  Widget _registered(String key, List<String> ids, Widget child) {
    _focusRows = [..._focusRows, (key, ids)];
    return child;
  }

  // Igual à Home: só rola o mínimo quando o item focado está fora
  // da área visível (entre a barra do topo e a de baixo); item já
  // visível não faz a tela pular a cada toque.
  void _revealSettingsNode(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !node.hasFocus || !_settingsScroll.hasClients) return;
      final ctx = node.context;
      if (ctx == null) return;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = top + box.size.height;
      final viewH = MediaQuery.of(context).size.height;
      var delta = 0.0;
      if (top < 76) delta = top - 76;
      if (bottom > viewH - 92) delta = bottom - (viewH - 92);
      if (delta != 0) {
        _settingsScroll.jumpTo((_settingsScroll.offset + delta)
            .clamp(0.0, _settingsScroll.position.maxScrollExtent));
      }
    });
  }

  void _focusSettingsId(String id, [int attempt = 0]) {
    final token = ++_focusToken;
    // Foco imediato, como na Home: esperar o próximo frame fazia
    // toques seguidos recalcularem a partir do item antigo.
    if (attempt == 0 &&
        mounted &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      final node = _node(id);
      if (node.context != null) node.requestFocus();
      if (node.hasFocus) return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _focusToken) return;
      // Rota ainda em transição ou nó fora da tela: tenta de novo
      // em vez de desistir e deixar a tela sem foco (controle morto).
      if (!(ModalRoute.of(context)?.isCurrent ?? false)) {
        if (attempt < 20) {
          Future<void>.delayed(const Duration(milliseconds: 120), () {
            if (mounted && token == _focusToken) {
              _focusSettingsId(id, attempt + 1);
            }
          });
        }
        return;
      }
      final node = _node(id);
      if (node.context != null) node.requestFocus();
      if (!node.hasFocus && attempt < 20) {
        // destino pode ter saído da lista (ex.: lista apagada):
        // cai na linha atual, nunca fica sem foco visível.
        if (attempt == 19 && _focusRows.isNotEmpty) {
          final r = _focusRowIdx.clamp(0, _focusRows.length - 1);
          final ids = _focusRows[r].$2;
          final c = (_rowCols[_focusRows[r].$1] ?? 0).clamp(0, ids.length - 1);
          _focusSettingsId(ids[c]);
          return;
        }
        _focusSettingsId(id, attempt + 1);
      }
    });
  }

  void _restoreSettingsFocus() {
    if (!mounted) return;
    final id =
        _lastFocusId ?? (_focusRows.isEmpty ? null : _focusRows.first.$2.first);
    if (id != null) _focusSettingsId(id);
  }

  void _focusSettingsAt(int row, int col) {
    if (_focusRows.isEmpty) return;
    final r = row.clamp(0, _focusRows.length - 1);
    final ids = _focusRows[r].$2;
    final c = col.clamp(0, ids.length - 1);
    _focusRowIdx = r;
    _focusColIdx = c;
    _rowCols[_focusRows[r].$1] = c;
    _focusSettingsId(ids[c]);
  }

  bool get _anySettingsFocused => _focusNodes.values.any((n) => n.hasFocus);

  // Recebe as teclas mesmo se o foco inicial falhar: o Focus da
  // tela só ouve quando um filho está focado — sem foco, setas e
  // OK morriam. HardwareKeyboard ouve na rota ativa (diálogo por
  // cima = rota não atual = não interfere).
  bool _hardwareSettingsKeys(KeyEvent event) {
    if (event is KeyUpEvent || !mounted) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    final k = event.logicalKey;
    final arrow = k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight;
    if (arrow) {
      // Com item focado, a seta segue para o Focus da tela, que é o
      // único tratador (igual à Home). Tratar aqui também movia o
      // foco duas vezes por toque: era o controle "maluco".
      if (_anySettingsFocused) return false;
      _moveSettings(k);
      return true;
    }
    if (TvNav.isSelect(k)) {
      if (_anySettingsFocused) return false; // OK nativo ativa o item
      _restoreSettingsFocus();
      return true;
    }
    if (TvNav.isBack(k)) {
      if (_anySettingsFocused) return false; // Voltar normal da rota
      Navigator.maybePop(context);
      return true;
    }
    return false;
  }

  void _moveSettings(LogicalKeyboardKey k) {
    final up = k == LogicalKeyboardKey.arrowUp;
    final down = k == LogicalKeyboardKey.arrowDown;
    final left = k == LogicalKeyboardKey.arrowLeft;
    final right = k == LogicalKeyboardKey.arrowRight;
    TvNav.report(screen: 'settings', key: k);
    if (_focusRows.isEmpty) return;
    // Sincroniza com o foco real (toque/autofoco/diálogo) antes de
    // mover; sem foco conhecido, volta ao último item, não ao topo.
    var found = false;
    for (var r = 0; r < _focusRows.length && !found; r++) {
      for (var c = 0; c < _focusRows[r].$2.length; c++) {
        if (_node(_focusRows[r].$2[c]).hasFocus) {
          _focusRowIdx = r;
          _focusColIdx = c;
          found = true;
          break;
        }
      }
    }
    if (!found) {
      // Sem foco conhecido: primeira seta foca a linha atual e já
      // move na direção pedida (nunca parece controle morto).
      if (down && _focusRowIdx < _focusRows.length - 1) _focusRowIdx++;
      if (up && _focusRowIdx > 0) _focusRowIdx--;
      _focusSettingsAt(
          _focusRowIdx, _rowCols[_focusRows[_focusRowIdx].$1] ?? 0);
      return;
    }
    if (left) _focusSettingsAt(_focusRowIdx, _focusColIdx - 1);
    if (right) _focusSettingsAt(_focusRowIdx, _focusColIdx + 1);
    if (up && _focusRowIdx > 0) {
      final r = _focusRowIdx - 1;
      _focusSettingsAt(r, _rowCols[_focusRows[r].$1] ?? 0);
    }
    if (down && _focusRowIdx < _focusRows.length - 1) {
      final r = _focusRowIdx + 1;
      _focusSettingsAt(r, _rowCols[_focusRows[r].$1] ?? 0);
    }
  }

  // Reserva: se o evento chegar pelo foco, mesmo movimento único.
  KeyEventResult _handleSettingsKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k != LogicalKeyboardKey.arrowUp &&
        k != LogicalKeyboardKey.arrowDown &&
        k != LogicalKeyboardKey.arrowLeft &&
        k != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    _moveSettings(k);
    return KeyEventResult.handled;
  }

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
      String id,
      String title,
      String subtitle,
      List<(String, String)> options,
      String value,
      ValueChanged<String> onPick) {
    final ids = [for (final o in options) '$id-${o.$1}'];
    final selected = options.indexWhere((o) => o.$1 == value);
    if (selected >= 0) _rowCols.putIfAbsent(id, () => selected);
    return _registered(
      id,
      ids,
      VisibleFocus(
        child: ListTile(
          title: Text(title),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(subtitle),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < options.length; i++)
                    ChoiceChip(
                      focusNode: _node(ids[i]),
                      label: Text(options[i].$2),
                      selected: value == options[i].$1,
                      onSelected: (_) => setState(() {
                        _rowCols[id] = i;
                        onPick(options[i].$1);
                      }),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_hardwareSettingsKeys);
    unawaited(_loadKeyStatus());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.initialAction != null) {
        switch (widget.initialAction) {
          case 'm3u':
            _addM3u();
          case 'xtream':
            _addXtream();
          case 'qr':
            _startQr();
        }
        return;
      }
      // Foco inicial lógico e visível ao abrir Configurações.
      _restoreSettingsFocus();
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        if (mounted &&
            (ModalRoute.of(context)?.isCurrent ?? false) &&
            !_anySettingsFocused) {
          _restoreSettingsFocus();
        }
      });
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_hardwareSettingsKeys);
    _loadFullTimer?.cancel();
    _settingsScroll.dispose();
    server?.close(force: true);
    for (final n in _focusNodes.values) {
      n.dispose();
    }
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
    if (r == null) {
      _restoreSettingsFocus();
      return;
    }
    final value = r.first.trim();
    if (storageKey == 'tmdb_api_key' && value.isNotEmpty) {
      if (mounted) setState(() => tmdbKeyStatus = 'Validando a chave TMDB…');
      final status = await validateTmdbCredential(value);
      if (status == TmdbKeyStatus.invalid) {
        if (mounted) {
          setState(() => tmdbKeyStatus =
              'Chave TMDB inválida. A chave anterior foi mantida.');
        }
        _restoreSettingsFocus();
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
    _restoreSettingsFocus();
  }

  /// "Carregar lista completa agora": força a completação já,
  /// mostrando a contagem ao vivo; download em andamento é
  /// reaproveitado, nunca duplicado.
  Future<void> _loadFullNow() async {
    if (_loadingFull) return;
    setState(() {
      _loadingFull = true;
      _loadFullStatus = 'Carregando lista completa… ${AppState.countsLabel}';
    });
    _loadFullTimer?.cancel();
    _loadFullTimer = Timer.periodic(const Duration(milliseconds: 600), (_) {
      if (mounted && _loadingFull) {
        setState(() => _loadFullStatus =
            'Carregando lista completa… ${AppState.countsLabel}');
      }
    });
    final ok = await loadFullCatalogNow();
    _loadFullTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _loadingFull = false;
      _loadFullStatus = ok
          ? 'Lista completa: ${AppState.countsLabel} • '
              '${AppState.listValidityLabel}'
          : 'Não completou agora (rede/servidor). '
              '${AppState.countsLabel} • tentando de novo em segundo plano.';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok
            ? 'Lista completa carregada: ${AppState.countsLabel}'
            : 'Não consegui completar agora. Mantive o que já estava.'),
      ),
    );
    _restoreSettingsFocus();
  }

  /// Conta do painel (opcional): criar/entrar/sair e estado,
  /// sem sair das Configurações. Voltar restaura o foco aqui.
  Future<void> _openAccount([String mode = 'menu']) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AccountPage(initialMode: mode)),
    );
    if (!mounted) return;
    setState(() => sources = loadSources());
    _restoreSettingsFocus();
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
    if (r == null || (r[1].isEmpty && s == null)) {
      _restoreSettingsFocus();
      return;
    }
    final src = Source(
      id: s?.id ?? newId(),
      name: r[0].isEmpty ? 'Minha lista' : r[0],
      type: 'm3u',
      url: r[1].isEmpty ? s!.url : r[1],
      enabled: s?.enabled ?? true,
    );
    if (s != null && src.url != s.url) {
      // link trocado: catálogo salvo da lista antiga não vale
      await clearFullCatalogCaches(sourceId: s.id);
      prefs.remove('last_fetch_${s.id}');
      prefs.remove('list_validators_${s.id}');
    }
    setState(() {
      if (s == null) {
        sources.add(src);
      } else {
        sources[sources.indexOf(s)] = src;
      }
      saveSources(sources);
    });
    if (mounted) await _activate(src);
    _restoreSettingsFocus();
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
    if (r == null || (s == null && (r[1].isEmpty || r[2].isEmpty))) {
      _restoreSettingsFocus();
      return;
    }
    final src = Source(
      id: s?.id ?? newId(),
      name: r[0].isEmpty ? 'Xtream' : r[0],
      type: 'xtream',
      server: r[1].isEmpty ? s!.server : r[1],
      user: r[2].isEmpty ? s!.user : r[2],
      enabled: s?.enabled ?? true,
    );
    if (s != null &&
        (src.server != s.server || src.user != s.user || r[3].isNotEmpty)) {
      await clearFullCatalogCaches(sourceId: s.id);
      prefs.remove('last_fetch_${s.id}');
    }
    if (r[3].isNotEmpty) await setSourcePassword(src, r[3]);
    setState(() {
      if (s == null) {
        sources.add(src);
      } else {
        sources[sources.indexOf(s)] = src;
      }
      saveSources(sources);
    });
    if (mounted) await _activate(src);
    _restoreSettingsFocus();
  }

  Future<void> _toggleSource(Source s, bool enabled) async {
    setState(() {
      final i = sources.indexWhere((e) => e.id == s.id);
      if (i >= 0) sources[i] = s.copyWith(enabled: enabled);
      saveSources(sources);
    });
    try {
      await loadAllEnabledSources();
    } catch (_) {}
    if (mounted) setState(() {});
    _restoreSettingsFocus();
  }

  Future<void> _activate(Source s, {bool force = false}) async {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Carregando "${s.name}"...')));
    try {
      await loadAllEnabledSources(force: force, onlySourceId: s.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('${s.name} carregada • ${AppState.countsLabel}')));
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
    _focusRows = const [];
    final bottomBar = ColoredBox(
      color: opaqueBg,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 14),
          child: Row(
            children: [
              OutlinedButton.icon(
                focusNode: _node('bottom-back'),
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.arrow_back),
                label: const Text('Voltar'),
              ),
              const Spacer(),
              FilledButton.icon(
                focusNode: _node('bottom-save'),
                onPressed: _savePlayerSettings,
                icon: const Icon(Icons.save),
                label: const Text('Salvar alterações'),
              ),
            ],
          ),
        ),
      ),
    );
    final body = SingleChildScrollView(
      controller: _settingsScroll,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Aparência',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          _choiceRow(
            'theme',
            'Tema',
            'Azul-marinho bem escuro é o tema atual. Claro é o cinza-azulado da '
                'referência, com texto escuro. A troca vale na hora '
                'e fica salva ao reabrir o aplicativo.',
            const [
              ('preto', 'Azul-marinho'),
              ('claro', 'Claro'),
            ],
            isDark ? 'preto' : 'claro',
            (v) {
              darkMode.value = v != 'claro';
              prefs.setString('theme_id', v);
              applySystemBars();
            },
          ),
          const Divider(height: 48),
          const Text(
            'Controle',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          _registered(
              'diag',
              const ['diag'],
              VisibleFocus(
                  child: SwitchListTile(
                focusNode: _node('diag'),
                autofocus: widget.initialAction == null,
                secondary: const Icon(Icons.bug_report_outlined),
                title: const Text('Debug de navegação'),
                subtitle: Text(
                  'Ligado: faixa no canto da tela mostrando tela, zona, '
                  'coluna, última tecla e item focado. Desligado: nada '
                  'aparece e a navegação fica igual.',
                ),
                value: TvNav.debugOn.value,
                onChanged: (v) => setState(() => TvNav.setDebug(v)),
              ))),
          _registered(
              'sound',
              const ['sound'],
              VisibleFocus(
                  child: SwitchListTile(
                focusNode: _node('sound'),
                secondary: const Icon(Icons.volume_up),
                title: const Text('Som ao navegar'),
                subtitle: Text(
                  'Clique discreto ao mover o foco com o controle.',
                ),
                value: prefs.getBool('nav_sound') ?? true,
                onChanged: (v) => setState(() {
                  prefs.setBool('nav_sound', v);
                  if (v) navClick();
                }),
              ))),
          _registered(
              'update-info',
              const ['update-info'],
              VisibleFocus(
                  child: ListTile(
                focusNode: _node('update-info'),
                onTap: () {},
                leading: const Icon(Icons.system_update),
                title: Text('Atualização do aplicativo'),
                subtitle: Text(
                  'O repositório é privado: nova versão entra pelo APK '
                  'baixado no celular e enviado ao Fire Stick, instalando '
                  'por cima sem perder conta, lista nem progresso.',
                ),
              ))),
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
            'format',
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
          _registered(
              'auto-catalog',
              const ['auto-catalog'],
              VisibleFocus(
                  child: SwitchListTile(
                focusNode: _node('auto-catalog'),
                secondary: const Icon(Icons.sync),
                title: const Text('Atualização automática do catálogo e EPG'),
                subtitle: Text(
                  'Catálogo completo salvo abre na hora; conteúdo novo '
                  'do provedor é conferido atrás e entra sozinho, sem '
                  'zerar a tela. Desligado: abre só o catálogo salvo.',
                ),
                value: _draftAutoCatalog,
                onChanged: (v) => setState(() => _draftAutoCatalog = v),
              ))),
          _choiceRow(
            'epg',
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
            'decoder',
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
            'buffer',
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
          _registered(
              'audio-hw',
              const ['audio-hw'],
              VisibleFocus(
                  child: SwitchListTile(
                focusNode: _node('audio-hw'),
                secondary: const Icon(Icons.speaker),
                title: const Text('Áudio acelerado por hardware (OpenSL ES)'),
                subtitle: Text(
                  'Desligado usa a saída de áudio padrão do Android.',
                ),
                value: _draftAudioHw,
                onChanged: (v) => setState(() => _draftAudioHw = v),
              ))),
          _registered(
              'pixel-gl',
              const ['pixel-gl'],
              VisibleFocus(
                  child: SwitchListTile(
                focusNode: _node('pixel-gl'),
                secondary: const Icon(Icons.brightness_6),
                title: const Text('Formato de pixel OpenGL'),
                subtitle: Text(
                  'Só ligue se a imagem sair com cores erradas. '
                  'Desligado é o padrão seguro.',
                ),
                value: _draftPixelGl,
                onChanged: (v) => setState(() => _draftPixelGl = v),
              ))),
          const Divider(height: 48),
          const Text(
            'Lista',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          _registered(
              'load-full',
              const ['load-full'],
              VisibleFocus(
                  child: ListTile(
                focusNode: _node('load-full'),
                onTap: _loadFullNow,
                leading: const Icon(Icons.cloud_download_outlined),
                title: Text(AppState.catalogComplete
                    ? 'Recarregar lista completa agora'
                    : 'Carregar lista completa agora'),
                subtitle: Text(
                  _loadFullStatus.isNotEmpty
                      ? _loadFullStatus
                      : '${AppState.catalogStatusLabel}\n'
                          'Força baixar a lista inteira já e salvar o '
                          'catálogo completo no aparelho. Se já estiver '
                          'baixando, aproveita o mesmo download.',
                ),
              ))),
          const Divider(height: 48),
          const Text(
            'Conta',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            RemoteAccount.signedIn
                ? 'Conta: ${RemoteAccount.email} • '
                    '${RemoteAccount.statusLabel}\n'
                    '${RemoteAccount.planLabel}'
                    '${RemoteAccount.active && RemoteAccount.remoteSources.isNotEmpty ? '\n${RemoteAccount.remoteSources.length} lista(s) do painel no catálogo, junto das suas listas locais.' : ''}'
                : 'Opcional: crie uma conta ou entre com a sua e a '
                    'lista adicionada no painel chega sozinha neste '
                    'aparelho. Sem conta, suas listas locais '
                    'continuam como sempre.',
            style: TextStyle(color: muted, height: 1.4),
          ),
          const SizedBox(height: 14),
          _registered(
              'account',
              RemoteAccount.signedIn
                  ? const ['account-open']
                  : const ['account-create', 'account-signin'],
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  if (!RemoteAccount.signedIn) ...[
                    FilledButton.icon(
                      focusNode: _node('account-create'),
                      onPressed: () => _openAccount('criar'),
                      icon: const Icon(Icons.person_add_outlined),
                      label: const Text('Criar conta'),
                    ),
                    OutlinedButton.icon(
                      focusNode: _node('account-signin'),
                      onPressed: () => _openAccount('entrar'),
                      icon: const Icon(Icons.login),
                      label: const Text('Entrar'),
                    ),
                  ] else
                    FilledButton.icon(
                      focusNode: _node('account-open'),
                      onPressed: () => _openAccount(),
                      icon: const Icon(Icons.account_circle_outlined),
                      label: const Text('Minha conta'),
                    ),
                ],
              )),
          ...[
            const Divider(height: 48),
            const Text(
              'Minhas listas',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              'Adicione várias listas e use todas ao mesmo tempo: '
              'o conteúdo de todas as listas ativas aparece junto '
              'no catálogo. Link e credenciais nunca aparecem na '
              'tela depois de salvar.',
              style: TextStyle(color: muted, height: 1.4),
            ),
            const SizedBox(height: 14),
            _registered(
                'add-list',
                const ['add-m3u', 'add-xtream', 'add-qr'],
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton.icon(
                      focusNode: _node('add-m3u'),
                      onPressed: () => _addM3u(),
                      icon: const Icon(Icons.playlist_add),
                      label: const Text('Adicionar lista M3U'),
                    ),
                    FilledButton.icon(
                      focusNode: _node('add-xtream'),
                      onPressed: () => _addXtream(),
                      icon: const Icon(Icons.key),
                      label: const Text('Adicionar Xtream Codes'),
                    ),
                    FilledButton.icon(
                      focusNode: _node('add-qr'),
                      onPressed: _startQr,
                      icon: const Icon(Icons.qr_code),
                      label: const Text('Cadastrar pelo celular (QR)'),
                    ),
                  ],
                )),
            const SizedBox(height: 8),
            if (sources.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Nenhuma lista cadastrada.'),
              ),
            for (final s in sources)
              _registered(
                  'source-${s.id}',
                  [
                    'source-toggle-${s.id}',
                    'source-update-${s.id}',
                    'source-edit-${s.id}',
                    'source-delete-${s.id}',
                  ],
                  VisibleFocus(
                      child: ListTile(
                    leading: Icon(s.type == 'xtream' ? Icons.key : Icons.link),
                    title: Text(s.name),
                    // Nunca mostrar servidor, usuário ou link na tela:
                    // o link da lista carrega as credenciais.
                    subtitle: Text(
                      '${s.enabled ? 'Ativa no catálogo' : 'Desativada'} • '
                      '${s.type == 'xtream' ? 'Xtream Codes • credenciais ocultas' : 'Lista M3U • link oculto'}'
                      '${(AppState.sourceItems[s.id]?.isNotEmpty ?? false) ? '\n${AppState.fmtCount(AppState.sourceItems[s.id]!.length)} conteúdos desta lista no catálogo' : ''}'
                      '${AppState.sourceLoadErrors[s.id] != null ? '\nNão carregou: ${AppState.sourceLoadErrors[s.id]}' : ''}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          focusNode: _node('source-toggle-${s.id}'),
                          onPressed: () => _toggleSource(s, !s.enabled),
                          child: Text(s.enabled ? 'Desativar' : 'Ativar'),
                        ),
                        TextButton(
                          focusNode: _node('source-update-${s.id}'),
                          onPressed: () => _activate(s, force: true),
                          child: const Text('Atualizar'),
                        ),
                        TextButton(
                          focusNode: _node('source-edit-${s.id}'),
                          onPressed: () =>
                              s.type == 'xtream' ? _addXtream(s) : _addM3u(s),
                          child: const Text('Editar'),
                        ),
                        TextButton(
                          focusNode: _node('source-delete-${s.id}'),
                          onPressed: () async {
                            if (await confirm(
                              context,
                              'Apagar lista',
                              'Apagar "${s.name}"?',
                            )) {
                              await setSourcePassword(s, '');
                              prefs.remove('cache_${s.id}');
                              prefs.remove('cache2_${s.id}');
                              await clearFullCatalogCaches(sourceId: s.id);
                              setState(() {
                                sources.remove(s);
                                saveSources(sources);
                              });
                              AppState.sourceItems.remove(s.id);
                              AppState.sourceComplete.remove(s.id);
                              try {
                                await loadAllEnabledSources();
                              } catch (_) {}
                              if (mounted) setState(() {});
                            }
                            _restoreSettingsFocus();
                          },
                          child: const Text(
                            'Apagar',
                            style: TextStyle(color: Colors.redAccent),
                          ),
                        ),
                      ],
                    ),
                  ))),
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
          _registered(
              'api-keys',
              const ['api-tmdb', 'api-omdb', 'api-delete', 'api-clear-cache'],
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton.icon(
                    focusNode: _node('api-tmdb'),
                    onPressed: () => _editApiKey('Chave TMDB', 'tmdb_api_key'),
                    icon: const Icon(Icons.key),
                    label: Text(
                      tmdbKeySet
                          ? 'Chave TMDB salva ✓ (trocar)'
                          : 'Colar chave TMDB',
                    ),
                  ),
                  FilledButton.icon(
                    focusNode: _node('api-omdb'),
                    onPressed: () => _editApiKey('Chave OMDb', 'omdb_api_key'),
                    icon: const Icon(Icons.key),
                    label: Text(
                      omdbKeySet
                          ? 'Chave OMDb salva ✓ (trocar)'
                          : 'Colar chave OMDb',
                    ),
                  ),
                  OutlinedButton.icon(
                    focusNode: _node('api-delete'),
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
                      _restoreSettingsFocus();
                    },
                    icon: const Icon(Icons.key_off),
                    label: const Text('Apagar chaves'),
                  ),
                  OutlinedButton.icon(
                    focusNode: _node('api-clear-cache'),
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
              )),
          const Divider(height: 48),
          const Text(
            'Perfis',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          _registered(
              'profiles',
              const ['profiles'],
              VisibleFocus(
                  child: ListTile(
                focusNode: _node('profiles'),
                leading: const Icon(Icons.switch_account),
                title: const Text('Trocar perfil / gerenciar perfis'),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ProfilesPage()),
                  );
                  _restoreSettingsFocus();
                },
              ))),
          _registered(
              'remember-profile',
              const ['remember-profile'],
              VisibleFocus(
                  child: SwitchListTile(
                focusNode: _node('remember-profile'),
                secondary: const Icon(Icons.login),
                title: const Text('Entrar direto no último perfil'),
                subtitle: Text(
                  'Ligado: abre já no último perfil (a troca continua no '
                  'Configurações > Trocar perfil). Desligado: pergunta '
                  '"Quem está assistindo?" ao abrir.',
                ),
                value: AppState.rememberLastProfile,
                onChanged: (v) => setState(() {
                  AppState.rememberLastProfile = v;
                }),
              ))),
          _registered(
              'clear-history',
              const ['clear-history'],
              VisibleFocus(
                  child: ListTile(
                focusNode: _node('clear-history'),
                leading: const Icon(Icons.history),
                title: const Text('Apagar histórico do Continuar assistindo'),
                subtitle: Text(
                  'Remove todos os itens e o progresso deste perfil. '
                  'Um item só: segure OK sobre ele na Home.',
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
                  _restoreSettingsFocus();
                },
              ))),
          _registered(
              'clear-cache-history',
              const ['clear-cache-history'],
              VisibleFocus(
                  child: ListTile(
                focusNode: _node('clear-cache-history'),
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
                      await clearFullCatalogCaches(sourceId: s.id);
                    }
                    AppState
                        .clearHistory(); // memória + disco (antes só o disco)
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text('Cache e histórico limpos')),
                      );
                    }
                  }
                  _restoreSettingsFocus();
                },
              ))),
        ],
      ),
    );
    _focusRows = [
      ..._focusRows,
      ('bottom', const ['bottom-back', 'bottom-save']),
    ];
    // Tema local só de Configurações: botões/chips focados ganham
    // borda branca como os cards da Home, sem fundo branco sólido.
    final settingsTheme = Theme.of(context).copyWith(
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: const WidgetStatePropertyAll(darkButton),
          foregroundColor: const WidgetStatePropertyAll(Colors.white),
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? BorderSide(color: focusAccent, width: 5)
                : BorderSide.none,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
          foregroundColor: WidgetStatePropertyAll(fg),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.focused) ? focusAccent : muted,
              width: states.contains(WidgetState.focused) ? 5 : 1,
            ),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStatePropertyAll(glass),
          foregroundColor: WidgetStatePropertyAll(fg),
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? BorderSide(color: focusAccent, width: 5)
                : BorderSide.none,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        labelStyle: TextStyle(fontSize: 16, color: fg),
        secondaryLabelStyle: const TextStyle(fontSize: 16, color: Colors.white),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        backgroundColor: panel,
        selectedColor: darkButton,
        checkmarkColor: Colors.white,
        side: WidgetStateBorderSide.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? BorderSide(color: focusAccent, width: 5)
              : BorderSide.none,
        ),
      ),
    );
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _handleSettingsKey,
      child: Theme(
        data: settingsTheme,
        child: Scaffold(
          backgroundColor: opaqueBg,
          appBar: AppBar(
            backgroundColor: opaqueBg,
            automaticallyImplyLeading: false,
            title: const Text('Configurações'),
          ),
          bottomNavigationBar: bottomBar,
          body: body,
        ),
      ),
    );
  }
}

/// Primeira entrada: colocar o perfil e adicionar lista(s), tudo
/// pelo controle. Quem já tem perfil e lista ativa nunca cai aqui
/// (atualização não força refazer); e dá p/ continuar mesmo sem
/// completar, sem travar.
// ---------------- conta do painel (opcional) ----------------
// Restaurado do desenho 2026-12-25/27 (mesmo Supabase/painel),
// agora como caminho A MAIS: sem conta, o app é exatamente o de
// hoje (listas locais). Com conta ativa, a lista adicionada
// remotamente no painel entra junto das locais, oculta: URL e
// credenciais nunca aparecem na TV, em logs ou capturas.
// Conta nova nasce pendente e não lê a lista; o dono ativa com
// validade em dias e adiciona a lista pelo painel. Expirado/
// bloqueado/revogado remove SÓ a lista da conta do catálogo
// (listas locais, perfis, histórico e favoritos ficam intactos);
// erro de rede/timeout/5xx mantém o cache salvo.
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
  // VÁRIAS listas do painel por conta, todas ativas ao mesmo
  // tempo (ocultas na UI; só o nome aparece no seletor de
  // servidor). Conta antiga com uma lista só continua igual.
  static List<Source> remoteSources = [];
  static Source? get remoteSource =>
      remoteSources.isEmpty ? null : remoteSources.first;
  static bool _validating = false;

  static bool get signedIn => userId.isNotEmpty;
  static bool get planExpired =>
      planExpiresAt != null && !planExpiresAt!.isAfter(DateTime.now());
  static bool get blockedStatus => status == 'blocked' || status == 'revoked';
  static bool get expiredStatus => status == 'expired' || planExpired;
  static bool get active =>
      status == 'active' && !planExpired && !blockedStatus;

  static String get statusLabel => switch (status) {
        'active' => planExpired ? 'plano vencido' : 'ativa',
        'blocked' || 'revoked' => 'bloqueada',
        'expired' => 'plano vencido',
        'pending' => 'aguardando ativação',
        _ => signedIn ? 'verificando…' : 'sem conta',
      };

  static String get planLabel {
    if (!signedIn) return 'Sem conta neste aparelho';
    if (planExpiresAt == null) {
      return active ? 'Conta ativa, sem validade' : 'Conta $statusLabel';
    }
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

  /// Sessão salva neste aparelho (sem rede): identidade, status e
  /// validade em cache + última lista do painel salva. Offline, a
  /// conta ativa dentro da validade continua com o catálogo salvo;
  /// validade vencida no cache já barra a lista da conta.
  static Future<bool> restoreSession() async {
    final s = await _session();
    if (s == null) return false;
    userId = '${s['user_id'] ?? ''}';
    email = '${s['email'] ?? ''}';
    status = prefs.getString('account_status_cache') ?? '';
    planExpiresAt =
        DateTime.tryParse(prefs.getString('account_expires_at_cache') ?? '')
            ?.toLocal();
    remoteSources = await _cachedPlaylistSources();
    if (expiredStatus || blockedStatus) {
      await _clearRemoteCatalog();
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

  static Future<dynamic> _request(String method, String path) async {
    final token = await _accessToken();
    final uri = Uri.parse('$supabaseUrl$path');
    final headers = _headers(token);
    final res = await switch (method) {
      'POST' => http.post(uri, headers: headers),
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

  /// Cria a conta no próprio app (e-mail + senha). Ela nasce
  /// PENDENTE no painel, aguardando ativação e a lista. Retorna
  /// false se o projeto exigir confirmação por e-mail antes de
  /// abrir sessão (o desenho manda deixar isso desligado).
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

  /// Remove SÓ a lista da conta e seus caches (expirado/bloqueado/
  /// revogado/remoção no painel/sair). Listas locais, perfis,
  /// histórico, favoritos e progresso não são tocados.
  static Future<void> _clearRemoteCatalog() async {
    final oldIds = [for (final e in remoteSources) e.id];
    remoteSources = [];
    try {
      await secure.delete(key: 'remote_sources');
      await secure.delete(key: 'remote_source');
      for (final id in oldIds) {
        await secure.delete(key: 'pwd_$id');
      }
    } catch (_) {}
    for (final k in prefs.getKeys().toList()) {
      if (k.startsWith('cache2_remote_') ||
          k.startsWith('last_fetch_remote_') ||
          k.startsWith('epg_cache_remote_') ||
          k.startsWith('epg_stamp_remote_') ||
          k.startsWith('list_validators_remote_') ||
          k.startsWith('list_exp_remote_')) {
        prefs.remove(k);
      }
    }
    await clearFullCatalogCaches(remoteOnly: true);
    AppState.sourceItems.removeWhere((k, _) => k.startsWith('remote_'));
    AppState.sourceComplete.removeWhere((k, _) => k.startsWith('remote_'));
    if (AppState.loadedSourceId.startsWith('remote_') ||
        AppState.loadedSourceId.startsWith('multi:')) {
      // recarrega só com o que restou (locais), sem zerar a tela
      // se ainda houver lista local ativa
      unawaited(loadAllEnabledSources().catchError((_) {}));
    }
  }

  /// Status atual da conta (pending/active/blocked) + validade.
  /// Expirado/bloqueado limpa a lista da conta na hora.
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
          await _clearRemoteCatalog();
        }
        return status;
      }
      // trigger de cadastro pode atrasar um instante
      await Future<void>.delayed(const Duration(milliseconds: 900));
    }
    throw 'Sua conta ainda não apareceu no painel. Tente de novo.';
  }

  /// TODAS as listas do painel da conta ativa (as dela + a
  /// global, se houver), ativas ao mesmo tempo. Desenho antigo
  /// (uma lista por conta, sem coluna enabled) continua lendo:
  /// se a consulta nova falhar por coluna ausente, cai p/ a
  /// consulta antiga. Erro de rede/timeout/5xx NÃO apaga nada:
  /// vale o cache salvo. Nenhuma linha = nenhuma lista ainda.
  static Future<List<Source>> fetchPlaylistSources() async {
    dynamic rows;
    try {
      rows = await _request(
        'GET',
        '/rest/v1/playlist_configs?select=id,owner_id,kind,name,'
            'm3u_url,server,username,password,version,content_hash,enabled'
            '&order=created_at.asc&limit=24',
      );
    } on AccountHttpError catch (e) {
      if (e.revoked || e.serverError) rethrow;
      // painel antigo sem id/enabled na consulta: desenho de uma
      // lista só (compatibilidade até rodar o SQL novo)
      rows = await _request(
        'GET',
        '/rest/v1/playlist_configs?select=owner_id,kind,name,m3u_url,'
            'server,username,password,version,content_hash'
            '&order=owner_id.asc.nullslast&limit=2',
      );
      // no desenho antigo, a da conta substituía a global
      if (rows is List && rows.length > 1) {
        final own = rows
            .where((r) => r is Map && '${r['owner_id'] ?? ''}' == userId)
            .toList();
        if (own.isNotEmpty) rows = own;
      }
    }
    final sources = <Source>[];
    if (rows is List) {
      for (final r in rows) {
        if (r is Map) {
          final row = r.cast<String, dynamic>();
          if (row['enabled'] == false) continue; // desativada no painel
          final hash = '${row['content_hash'] ?? ''}';
          final version = (row['version'] as num?)?.toInt() ?? 0;
          final rowId = '${row['id'] ?? ''}'.replaceAll('-', '');
          // identidade = linha + hash: trocar o conteúdo de uma
          // lista gera outro cache, sem reusar o catálogo antigo;
          // as outras listas da conta não são tocadas
          final identity = [
            if (rowId.isNotEmpty) rowId.substring(0, rowId.length.clamp(0, 8)),
            if (hash.isNotEmpty)
              hash.substring(0, hash.length.clamp(0, 12))
            else
              'v$version',
          ].join('_');
          final source = Source(
            id: 'remote_${row['owner_id'] == null ? 'global' : 'user'}_$identity',
            name: '${row['name'] ?? 'Minha lista'}',
            type: '${row['kind'] ?? 'm3u'}',
            url: '${row['m3u_url'] ?? ''}',
            server: '${row['server'] ?? ''}',
            user: '${row['username'] ?? ''}',
          );
          sources.add(source);
          await setSourcePassword(source, '${row['password'] ?? ''}');
        }
      }
    }
    if (sources.isEmpty) {
      if (remoteSources.isNotEmpty) await _clearRemoteCatalog();
      return sources;
    }
    final oldIds = remoteSources.map((e) => e.id).toSet();
    final newIds = sources.map((e) => e.id).toSet();
    final changed =
        oldIds.length != newIds.length || !oldIds.containsAll(newIds);
    remoteSources = sources;
    await secure.write(
      key: 'remote_sources',
      value: jsonEncode([for (final e in sources) e.toJson()]),
    );
    await secure.delete(key: 'remote_source');
    if (changed) {
      await _pruneRemoteCaches(newIds);
      // lista nova/trocada/removida: catálogo reúne de novo
      unawaited(loadAllEnabledSources().catchError((_) {}));
    }
    return sources;
  }

  /// Apaga caches de listas do painel que saíram/foram trocadas,
  /// sem tocar nas que continuam nem nas listas locais.
  static Future<void> _pruneRemoteCaches(Set<String> keepIds) async {
    for (final k in prefs.getKeys().toList()) {
      for (final prefix in [
        'cache2_',
        'last_fetch_',
        'epg_cache_',
        'epg_stamp_',
        'list_validators_',
        'list_exp_',
      ]) {
        if (k.startsWith('${prefix}remote_') &&
            !keepIds.contains(k.substring(prefix.length))) {
          prefs.remove(k);
        }
      }
    }
    AppState.sourceItems
        .removeWhere((k, _) => k.startsWith('remote_') && !keepIds.contains(k));
    AppState.sourceComplete
        .removeWhere((k, _) => k.startsWith('remote_') && !keepIds.contains(k));
    // caches completos de listas remotas que saíram
    try {
      final dir = await _fullCacheDir();
      for (final k in prefs.getKeys().toList()) {
        if (!k.startsWith('fullcache_meta_')) continue;
        final key = k.substring('fullcache_meta_'.length);
        final meta = _fullCacheMeta(key);
        final owner = '${meta?['source'] ?? ''}';
        if (owner.startsWith('remote_') && !keepIds.contains(owner)) {
          prefs.remove(k);
          if (dir != null) {
            final f = File('${dir.path}/catalog_$key.gz');
            await f.delete().catchError((_) => f);
          }
        }
      }
    } catch (_) {}
  }

  static Future<List<Source>> _cachedPlaylistSources() async {
    try {
      final raw = await secure.read(key: 'remote_sources');
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw);
        if (j is List) {
          return [
            for (final e in j)
              if (e is Map) Source.fromJson(e.cast<String, dynamic>()),
          ];
        }
      }
      // desenho antigo: uma lista só salva
      final old = await secure.read(key: 'remote_source');
      if (old != null && old.isNotEmpty) {
        final j = jsonDecode(old);
        if (j is Map) return [Source.fromJson(j.cast<String, dynamic>())];
      }
    } catch (_) {}
    return [];
  }

  /// Valida a conta em segundo plano (abertura do app): rede/
  /// timeout/5xx mantém cache e catálogo; 401/403 (revogado) ou
  /// status expirado/bloqueado remove só a lista da conta.
  static Future<void> validateInBackground() async {
    if (!signedIn || _validating) return;
    _validating = true;
    try {
      await fetchStatus();
      if (active) await fetchPlaylistSources();
    } on AccountHttpError catch (e) {
      if (e.revoked) {
        status = 'blocked';
        prefs.setString('account_status_cache', status);
        await _clearRemoteCatalog();
      }
      // 5xx: mantém tudo como está
    } catch (_) {
      // sem rede: cache salvo continua valendo
    } finally {
      _validating = false;
    }
  }

  /// Sair da conta: remove sessão e lista do painel deste
  /// aparelho. Listas locais/perfis/histórico ficam como estão.
  static Future<void> signOut() async {
    try {
      await _request('POST', '/auth/v1/logout');
    } catch (_) {}
    await _clearRemoteCatalog();
    try {
      await secure.delete(key: 'account_session');
    } catch (_) {}
    prefs.remove('account_status_cache');
    prefs.remove('account_expires_at_cache');
    prefs.remove('account_email_cache');
    userId = '';
    email = '';
    status = '';
    planExpiresAt = null;
  }
}

/// Tela da conta: criar conta / entrar / aguardando lista /
/// expirado / bloqueado / conta ativa. Navegável por controle:
/// foco inicial visível, um toque = um item (botões do tema).
/// Campos abrem o teclado do aparelho (formulário ask, o mesmo
/// das listas); senha mascarada e nunca exibida depois.
class AccountPage extends StatefulWidget {
  const AccountPage({super.key, this.initialMode = 'menu'});
  final String initialMode; // menu | criar | entrar
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  bool _busy = false;
  String _message = '';

  @override
  void initState() {
    super.initState();
    TvNav.report(screen: 'account', zone: 'opcoes', column: 0, element: '-');
    if (RemoteAccount.signedIn) {
      _refresh();
    } else if (widget.initialMode == 'criar') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _createAccount());
    } else if (widget.initialMode == 'entrar') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _signIn());
    }
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      await RemoteAccount.fetchStatus();
      if (RemoteAccount.active) {
        await RemoteAccount.fetchPlaylistSources();
      }
    } on AccountHttpError catch (e) {
      if (e.revoked) {
        RemoteAccount.status = 'blocked';
        prefs.setString('account_status_cache', 'blocked');
        await RemoteAccount._clearRemoteCatalog();
      } else {
        _message = 'O servidor respondeu erro ${e.statusCode}. '
            'Mantive o que já estava salvo; tente de novo.';
      }
    } catch (_) {
      _message = 'Sem conexão com o servidor agora. '
          'O que já estava salvo continua valendo.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _createAccount() async {
    final r = await ask(
      context,
      'Criar conta',
      const ['Seu nome', 'E-mail', 'Senha (mínimo 6 caracteres)'],
      obscure: const [false, false, true],
    );
    if (r == null || !mounted) return;
    final name = r[0].trim(), mail = r[1].trim(), pass = r[2];
    if (mail.isEmpty || pass.length < 6) {
      setState(() => _message =
          'Confira o e-mail e use uma senha com pelo menos 6 caracteres.');
      return;
    }
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      final hasSession = await RemoteAccount.signUp(name, mail, pass);
      if (!hasSession) {
        _message = 'Conta criada. Confirme o e-mail recebido e '
            'depois use Entrar.';
      } else {
        await _refresh();
        return;
      }
    } catch (e) {
      _message = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _signIn() async {
    final r = await ask(
      context,
      'Entrar na conta',
      const ['E-mail', 'Senha'],
      obscure: const [false, true],
    );
    if (r == null || !mounted) return;
    final mail = r[0].trim(), pass = r[1];
    if (mail.isEmpty || pass.isEmpty) {
      setState(() => _message = 'Preencha e-mail e senha.');
      return;
    }
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      await RemoteAccount.signIn(mail, pass);
      await _refresh();
      return;
    } catch (e) {
      _message = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    await RemoteAccount.signOut();
    if (mounted) {
      setState(() {
        _busy = false;
        _message = 'Você saiu da conta. Suas listas locais '
            'continuam neste aparelho.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // redesenha ao trocar claro/escuro
    final signed = RemoteAccount.signedIn;
    final hasList = RemoteAccount.remoteSources.isNotEmpty;
    final String title;
    final String body;
    final IconData icon;
    if (!signed) {
      title = 'Conta do Cinemax';
      icon = Icons.account_circle_outlined;
      body = 'Crie uma conta com e-mail e senha, ou entre com a '
          'sua. A lista é adicionada remotamente pelo painel e '
          'chega sozinha neste aparelho, sem você precisar '
          'instalar nada na mão.\n\n'
          'Prefere do seu jeito? Continue sem conta, com suas '
          'listas locais, como sempre.';
    } else if (RemoteAccount.blockedStatus) {
      title = 'Conta bloqueada';
      icon = Icons.block;
      body = 'Esta conta foi bloqueada e a lista dela saiu do '
          'catálogo. Suas listas locais continuam funcionando.\n\n'
          'Conta: ${RemoteAccount.email}';
    } else if (RemoteAccount.expiredStatus) {
      title = 'Seu plano expirou';
      icon = Icons.hourglass_disabled_outlined;
      body = 'Seu plano expirou. Renove para continuar '
          'assistindo pela lista da conta. Suas listas locais '
          'continuam funcionando.\n\n'
          '${RemoteAccount.planLabel}\nConta: ${RemoteAccount.email}';
    } else if (RemoteAccount.active && hasList) {
      title = 'Conta ativa';
      icon = Icons.check_circle_outline;
      body = 'Suas listas do painel (${RemoteAccount.remoteSources.length}) '
          'já estão neste aparelho e aparecem juntas das suas '
          'listas locais no catálogo.\n\n'
          '${RemoteAccount.planLabel}\nConta: ${RemoteAccount.email}';
    } else {
      title = 'Aguardando sua lista';
      icon = Icons.hourglass_top;
      body = RemoteAccount.status == 'pending'
          ? 'Sua conta foi criada e está aguardando ativação. '
              'Assim que ela for ativada e a lista for '
              'adicionada no painel, toque em Verificar '
              'novamente e o conteúdo aparece aqui.\n\n'
              'Conta: ${RemoteAccount.email}'
          : 'Sua conta está ativa, mas nenhuma lista foi '
              'adicionada para ela ainda. Assim que a lista '
              'for adicionada no painel, toque em Verificar '
              'novamente.\n\n'
              '${RemoteAccount.planLabel}\n'
              'Conta: ${RemoteAccount.email}';
    }
    return Scaffold(
      appBar: AppBar(backgroundColor: bg, title: const Text('Conta')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 32),
          child: SizedBox(
            width: min(680.0, MediaQuery.of(context).size.width - 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 44),
                const SizedBox(height: 14),
                Text(
                  title,
                  style: const TextStyle(
                      fontSize: 32, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                Text(
                  body,
                  style: TextStyle(color: muted, fontSize: 17, height: 1.45),
                ),
                if (_busy) ...[
                  const SizedBox(height: 20),
                  const Row(children: [
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    ),
                    SizedBox(width: 12),
                    Text('Verificando…', style: TextStyle(fontSize: 16)),
                  ]),
                ],
                if (_message.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    _message,
                    style: const TextStyle(fontSize: 16, height: 1.4),
                  ),
                ],
                const SizedBox(height: 28),
                Wrap(spacing: 12, runSpacing: 12, children: [
                  if (!signed) ...[
                    FilledButton.icon(
                      autofocus: true,
                      onPressed: _busy ? null : _createAccount,
                      icon: const Icon(Icons.person_add_outlined),
                      label: const Text('Criar conta'),
                    ),
                    FilledButton.icon(
                      onPressed: _busy ? null : _signIn,
                      icon: const Icon(Icons.login),
                      label: const Text('Entrar'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.maybePop(context),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Continuar sem conta'),
                    ),
                  ] else ...[
                    FilledButton.icon(
                      autofocus: true,
                      onPressed: _busy ? null : _refresh,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Verificar novamente'),
                    ),
                    if (RemoteAccount.active && hasList)
                      FilledButton.icon(
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Ir para o catálogo'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Continuar sem a lista da conta'),
                      ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _signOut,
                      icon: const Icon(Icons.logout),
                      label: const Text('Sair desta conta'),
                    ),
                  ],
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});
  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  @override
  void initState() {
    super.initState();
    TvNav.report(screen: 'onboarding', zone: 'opcoes', column: 0, element: '-');
  }

  List<Profile> profiles = loadProfiles();
  List<Source> sources = loadSources();

  bool get _hasProfile => profiles.isNotEmpty;
  bool get _hasList => sources.any((e) => e.enabled);

  Future<void> _createProfile() async {
    final r = await ask(context, 'Seu perfil', ['Nome']);
    if (r == null || r[0].trim().isEmpty || !mounted) return;
    setState(() {
      profiles = [
        ...profiles,
        Profile(
          id: newId(),
          name: r[0].trim(),
          color: profileColors[profiles.length % profileColors.length],
        ),
      ];
      saveProfiles(profiles);
    });
  }

  Future<void> _addList(String action) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SettingsPage(initialAction: action)),
    );
    if (!mounted) return;
    setState(() {
      profiles = loadProfiles();
      sources = loadSources();
    });
  }

  void _enter() {
    if (profiles.isNotEmpty) {
      final last = AppState.lastProfile ?? profiles.first;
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Bem-vindo ao Cinemax',
                style: TextStyle(fontSize: 36, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              Text(
                'Primeira vez por aqui: coloque seu perfil e adicione '
                'sua(s) lista(s). Pode adicionar várias e usar todas '
                'ao mesmo tempo.',
                style: TextStyle(color: muted, fontSize: 17, height: 1.4),
              ),
              const SizedBox(height: 28),
              Text(
                _hasProfile
                    ? '✓ Perfil: ${profiles.map((e) => e.name).join(', ')}'
                    : '1. Seu perfil',
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              Wrap(spacing: 12, runSpacing: 12, children: [
                FilledButton.icon(
                  autofocus: !_hasProfile,
                  onPressed: _createProfile,
                  icon: const Icon(Icons.person_add_outlined),
                  label: Text(_hasProfile
                      ? 'Adicionar outro perfil'
                      : 'Criar meu perfil'),
                ),
                if (_hasProfile)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const ProfilesPage()),
                      );
                      if (mounted) {
                        setState(() => profiles = loadProfiles());
                      }
                    },
                    icon: const Icon(Icons.people_outline),
                    label: const Text('Escolher perfil'),
                  ),
              ]),
              const SizedBox(height: 28),
              Text(
                _hasList
                    ? '✓ Listas ativas: '
                        '${sources.where((e) => e.enabled).map((e) => e.name).join(', ')}'
                    : '2. Suas listas',
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              Wrap(spacing: 12, runSpacing: 12, children: [
                FilledButton.icon(
                  autofocus: _hasProfile && !_hasList,
                  onPressed: () => _addList('m3u'),
                  icon: const Icon(Icons.playlist_add),
                  label: const Text('Adicionar lista M3U'),
                ),
                FilledButton.icon(
                  onPressed: () => _addList('xtream'),
                  icon: const Icon(Icons.key),
                  label: const Text('Adicionar Xtream Codes'),
                ),
                FilledButton.icon(
                  onPressed: () => _addList('qr'),
                  icon: const Icon(Icons.qr_code),
                  label: const Text('Cadastrar pelo celular (QR)'),
                ),
              ]),
              const SizedBox(height: 28),
              Text(
                RemoteAccount.signedIn
                    ? '✓ Conta: ${RemoteAccount.email} '
                        '(${RemoteAccount.statusLabel})'
                    : 'Conta (opcional)',
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                RemoteAccount.signedIn
                    ? RemoteAccount.planLabel
                    : 'Crie uma conta ou entre com a sua: a lista '
                        'chega sozinha pelo painel, sem instalar '
                        'na mão. Ou continue só com listas locais.',
                style: TextStyle(color: muted, fontSize: 15, height: 1.4),
              ),
              const SizedBox(height: 10),
              Wrap(spacing: 12, runSpacing: 12, children: [
                if (!RemoteAccount.signedIn) ...[
                  FilledButton.icon(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              const AccountPage(initialMode: 'criar'),
                        ),
                      );
                      if (mounted) {
                        setState(() => sources = loadSources());
                      }
                    },
                    icon: const Icon(Icons.person_add_outlined),
                    label: const Text('Criar conta'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              const AccountPage(initialMode: 'entrar'),
                        ),
                      );
                      if (mounted) {
                        setState(() => sources = loadSources());
                      }
                    },
                    icon: const Icon(Icons.login),
                    label: const Text('Entrar com minha conta'),
                  ),
                ] else
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const AccountPage()),
                      );
                      if (mounted) setState(() {});
                    },
                    icon: const Icon(Icons.account_circle_outlined),
                    label: const Text('Ver minha conta'),
                  ),
              ]),
              const SizedBox(height: 36),
              FilledButton.icon(
                autofocus: _hasProfile && _hasList,
                onPressed: _enter,
                icon: const Icon(Icons.play_arrow),
                label: Text(_hasProfile && _hasList
                    ? 'Entrar no Cinemax'
                    : 'Continuar mesmo assim'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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
    _timer = Timer(const Duration(milliseconds: 1800), () async {
      await migratePanelListToLocal();
      // Conta (se houver sessão salva): restaura do cache p/ a
      // lista do painel já entrar no catálogo; a conferência com
      // o servidor roda atrás, sem travar nem forçar login.
      try {
        await RemoteAccount.restoreSession()
            .timeout(const Duration(seconds: 3), onTimeout: () => false);
      } catch (_) {}
      unawaited(RemoteAccount.validateInBackground());
      if (!mounted) return;
      playerFullscreen.value = false;
      // Primeira entrada (sem perfil ou sem lista ativa): fluxo de
      // perfil + listas. Quem já tem os dois entra direto, como
      // sempre — atualização não força refazer nada.
      if (loadProfiles().isEmpty || enabledSources().isEmpty) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const OnboardingPage()),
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
/// Pressão de memória no Lite: solta imagens/fila antes que o
/// sistema mate o app (fechando sozinho).
class _MemoryGuard with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    EnrichmentQueue.clearPending();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Fire TV Lite: cache de imagens bem enxuto (cards menores e
  // decode limitado; Hero/detalhes no máximo 960x540).
  PaintingBinding.instance.imageCache.maximumSize = 56;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 12 << 20;
  WidgetsBinding.instance.addObserver(_MemoryGuard());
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
  ErrorWidget.builder = (_) => ColoredBox(
        color: opaqueBg,
        child: Center(
          child: Text(
            'Cinemax',
            style: TextStyle(color: fg, fontSize: 18),
          ),
        ),
      );
  prefs = await SharedPreferences.getInstance();
  await CoverDiskCache.init()
      .timeout(const Duration(seconds: 2), onTimeout: () {});
  _initStabilityMode();
  if (stabilitySafeMode) {
    PaintingBinding.instance.imageCache.maximumSize = 24;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 5 << 20;
  }
  // Tema manual salvo (Configurações > Aparência): Preto é o
  // padrão; Claro só se ele tiver escolhido.
  TvNav.initDebug();
  HardwareKeyboard.instance.addHandler(TvNav.observeKey);
  darkMode.value = prefs.getString('theme_id') != 'claro';
  prefs.remove('dark_mode');
  applySystemBars();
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
          // OK só no KeyDownEvent: segurar o botão não reativa
          // card/botão/chip em loop (setas mantêm repeat p/ rolar)
          SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
              ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.gameButtonA,
              includeRepeats: false): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
              ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter,
              includeRepeats: false): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
              ActivateIntent(),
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
              // Faixa do debug de navegação: canto inferior
              // esquerdo, pequena, sem foco e sem toque; oculta
              // no player p/ não atrapalhar o vídeo. Só existe
              // com o interruptor ligado.
              Positioned(
                left: 12,
                bottom: 12,
                child: IgnorePointer(
                  child: ExcludeFocus(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: TvNav.debugOn,
                      builder: (_, on, __) => !on
                          ? const SizedBox.shrink()
                          : ValueListenableBuilder<bool>(
                              valueListenable: topRouteIsPlayer,
                              builder: (_, playerOnTop, __) => playerOnTop
                                  ? const SizedBox.shrink()
                                  : ValueListenableBuilder<String>(
                                      valueListenable: TvNav.debugText,
                                      builder: (_, text, __) => Container(
                                        constraints:
                                            const BoxConstraints(maxWidth: 640),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: const Color(0xCC000000),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          text.isEmpty
                                              ? 'Debug de navegação'
                                              : text,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 13),
                                        ),
                                      ),
                                    ),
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
            contentTextStyle: TextStyle(fontSize: 16, color: fg),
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
            primary: focusAccent,
            onPrimary: onFocusAccent,
            secondary: pinkAccent,
            onSecondary: Colors.white,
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
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? focusAccent
                    : darkButton,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? onFocusAccent
                    : Colors.white,
              ),
              shape: const WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(14)),
                ),
              ),
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? BorderSide(color: focusAccent, width: 4)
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
                    ? focusAccent
                    : Colors.transparent,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) ? onFocusAccent : fg,
              ),
              side: WidgetStateProperty.resolveWith(
                (states) => BorderSide(
                  color: states.contains(WidgetState.focused)
                      ? focusAccent
                      : muted,
                  width: states.contains(WidgetState.focused) ? 4 : 1,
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
                    states.contains(WidgetState.focused) ? focusAccent : glass,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) ? onFocusAccent : fg,
              ),
            ),
          ),
          iconButtonTheme: IconButtonThemeData(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) ? focusAccent : glass,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) ? onFocusAccent : fg,
              ),
            ),
          ),
          chipTheme: ChipThemeData(
            labelStyle: TextStyle(fontSize: 16, color: fg),
            secondaryLabelStyle:
                const TextStyle(fontSize: 16, color: Colors.white),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            backgroundColor: panel,
            selectedColor: darkButton,
            checkmarkColor: Colors.white,
            // borda do chip focado em focusAccent: branco fixo
            // sumia no tema Claro (painel claro)
            side: WidgetStateBorderSide.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? BorderSide(color: focusAccent, width: 4)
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
