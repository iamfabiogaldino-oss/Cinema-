import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CinemaxTvApp());
}

class _TvPalette {
  const _TvPalette({
    required this.isDark,
    required this.bgApp,
    required this.bgSurface,
    required this.bgChip,
    required this.textPrimary,
    required this.textMuted,
    required this.focusRing,
    required this.focusFill,
    required this.accent,
  });

  final bool isDark;
  final Color bgApp;
  final Color bgSurface;
  final Color bgChip;
  final Color textPrimary;
  final Color textMuted;
  final Color focusRing;
  final Color focusFill;
  final Color accent;
}

const _kDarkPalette = _TvPalette(
  isDark: true,
  bgApp: Color(0xFF090B10),
  bgSurface: Color(0xFF141923),
  bgChip: Color(0xFF1D2432),
  textPrimary: Color(0xFFF4F6F9),
  textMuted: Color(0xB8F4F6F9),
  focusRing: Color(0xFFFFFFFF),
  focusFill: Color(0x26FFFFFF),
  accent: Color(0xFFFF4D6D),
);

const _kLightPalette = _TvPalette(
  isDark: false,
  bgApp: Color(0xFFE9EFF4),
  bgSurface: Color(0xFFFFFFFF),
  bgChip: Color(0xFFD9E2EC),
  textPrimary: Color(0xFF10233B),
  textMuted: Color(0xB310233B),
  focusRing: Color(0xFF10233B),
  focusFill: Color(0x1F10233B),
  accent: Color(0xFFFF4D6D),
);

final ValueNotifier<bool> _darkThemeNotifier = ValueNotifier<bool>(false);
final ValueNotifier<Color> _accentNotifier =
    ValueNotifier<Color>(const Color(0xFFFF4D6D));

class CinemaxTvApp extends StatelessWidget {
  const CinemaxTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_darkThemeNotifier, _accentNotifier]),
      builder: (_, __) {
        final base = _darkThemeNotifier.value ? _kDarkPalette : _kLightPalette;
        final palette = _TvPalette(
          isDark: base.isDark,
          bgApp: base.bgApp,
          bgSurface: base.bgSurface,
          bgChip: base.bgChip,
          textPrimary: base.textPrimary,
          textMuted: base.textMuted,
          focusRing: base.focusRing,
          focusFill: base.focusFill,
          accent: _accentNotifier.value,
        );

        SystemChrome.setSystemUIOverlayStyle(
          SystemUiOverlayStyle(
            statusBarColor: palette.bgApp,
            systemNavigationBarColor: palette.bgApp,
            statusBarIconBrightness:
                palette.isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarIconBrightness:
                palette.isDark ? Brightness.light : Brightness.dark,
          ),
        );

        final themeBase = palette.isDark
            ? ThemeData.dark(useMaterial3: true)
            : ThemeData.light(useMaterial3: true);

        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Cinemax',
          theme: themeBase.copyWith(
            scaffoldBackgroundColor: palette.bgApp,
            colorScheme: themeBase.colorScheme.copyWith(
              primary: palette.focusRing,
              secondary: palette.accent,
              surface: palette.bgSurface,
              onSurface: palette.textPrimary,
            ),
            focusColor: Colors.transparent,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            splashColor: Colors.transparent,
          ),
          home: _FireTvHomePage(palette: palette),
        );
      },
    );
  }
}

class _MediaCardData {
  const _MediaCardData({
    required this.title,
    required this.subtitle,
    required this.badge,
    this.progress,
  });

  final String title;
  final String subtitle;
  final String badge;
  final double? progress;
}

class _FireTvHomePage extends StatefulWidget {
  const _FireTvHomePage({required this.palette});
  final _TvPalette palette;

  @override
  State<_FireTvHomePage> createState() => _FireTvHomePageState();
}

class _FireTvHomePageState extends State<_FireTvHomePage> {
  final ScrollController _verticalScroll = ScrollController();

  int _selectedTab = 0; // 0: Filmes, 1: Séries, 2: Ao vivo
  int _selectedCategory = 0;
  String _statusMessage = 'Pronto para navegação D-pad no Fire TV';

  final List<String> _tabs = const ['Filmes', 'Séries', 'Ao vivo'];
  final List<String> _categories = const [
    'Em alta',
    'Clássicos',
    'Netflix',
    'HBO',
    'Rede TV',
    'Doramas',
  ];

  final List<_MediaCardData> _continueWatching = const [
    _MediaCardData(
      title: 'Big Bang: A Teoria',
      subtitle: 'T2 • E10',
      badge: 'SÉRIE',
      progress: 0.62,
    ),
    _MediaCardData(
      title: '2 Garotas em Apuros',
      subtitle: 'T2 • E2',
      badge: 'SÉRIE',
      progress: 0.35,
    ),
    _MediaCardData(
      title: 'The Chosen: Os Escolhidos',
      subtitle: 'T4 • E6',
      badge: 'SÉRIE',
      progress: 0.80,
    ),
    _MediaCardData(
      title: 'Três Homens em Conflito',
      subtitle: 'Legendado',
      badge: 'FILME',
      progress: 0.48,
    ),
  ];

  final List<_MediaCardData> _featured = const [
    _MediaCardData(
      title: 'Eu e Meu Avô Nihonjin',
      subtitle: '★ 10.0 • 2026',
      badge: 'Filme • Lançamentos 2026',
    ),
    _MediaCardData(
      title: 'BEAT RUNNERS',
      subtitle: '★ 10.0',
      badge: 'Série • Doramas [Leg]',
    ),
  ];

  final List<Color> _accentChoices = const [
    Color(0xFFFF4D6D),
    Color(0xFF00B4D8),
    Color(0xFFFF9F1C),
    Color(0xFF2EC4B6),
  ];

  @override
  void dispose() {
    _verticalScroll.dispose();
    super.dispose();
  }

  void _cycleAccent() {
    final idx = _accentChoices.indexOf(_accentNotifier.value);
    final next = _accentChoices[(idx + 1) % _accentChoices.length];
    _accentNotifier.value = next;
    setState(() => _statusMessage = 'Cor de destaque atualizada');
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: widget.palette.bgSurface,
      builder: (ctx) {
        return FocusScope(
          autofocus: true,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ajustes Fire TV',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: widget.palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _TvButton(
                      autofocus: true,
                      palette: widget.palette,
                      label: widget.palette.isDark
                          ? 'Tema: Preto (trocar p/ Claro)'
                          : 'Tema: Claro (trocar p/ Preto)',
                      onActivate: () {
                        _darkThemeNotifier.value = !_darkThemeNotifier.value;
                        Navigator.pop(ctx);
                      },
                    ),
                    _TvButton(
                      palette: widget.palette,
                      label: 'Trocar cor de destaque',
                      onActivate: () {
                        _cycleAccent();
                        Navigator.pop(ctx);
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;

    return FocusScope(
      autofocus: true,
      child: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: Scaffold(
          body: SafeArea(
            child: CustomScrollView(
              controller: _verticalScroll,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(32, 18, 32, 12),
                  sliver: SliverToBoxAdapter(
                    child: _TopNavBar(
                      palette: p,
                      tabs: _tabs,
                      selectedTab: _selectedTab,
                      onSelectTab: (i) => setState(() {
                        _selectedTab = i;
                        _statusMessage = 'Aba: ${_tabs[i]}';
                      }),
                      onSearch: () => setState(
                        () => _statusMessage = 'Busca rápida selecionada',
                      ),
                      onOpenSettings: _openSettingsSheet,
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      children: [
                        for (final item in _featured)
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(
                                right: item == _featured.last ? 0 : 16,
                              ),
                              child: _HeroBannerCard(
                                palette: p,
                                item: item,
                                onWatch: () => setState(
                                  () => _statusMessage =
                                      'Abrindo: ${item.title}',
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(32, 16, 32, 8),
                  sliver: SliverToBoxAdapter(
                    child: SizedBox(
                      height: 44,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _categories.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (_, i) {
                          final active = i == _selectedCategory;
                          return _TvButton(
                            palette: p,
                            label: _categories[i],
                            selected: active,
                            compact: true,
                            onActivate: () => setState(() {
                              _selectedCategory = i;
                              _statusMessage = 'Categoria: ${_categories[i]}';
                            }),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(32, 14, 32, 8),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      children: [
                        Text(
                          'Continuar assistindo',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          'Segure OK p/ remover',
                          style: TextStyle(fontSize: 13, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(32, 4, 32, 24),
                  sliver: SliverToBoxAdapter(
                    child: SizedBox(
                      height: 236,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _continueWatching.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 14),
                        itemBuilder: (_, i) {
                          final card = _continueWatching[i];
                          return _ContinueVerticalCard(
                            palette: p,
                            card: card,
                            onTap: () => setState(
                              () => _statusMessage = 'Retomando: ${card.title}',
                            ),
                            onRemove: () => setState(
                              () => _statusMessage =
                                  'Removido de Continuar: ${card.title}',
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(32, 0, 32, 20),
                    child: Text(
                      _statusMessage,
                      style: TextStyle(fontSize: 12, color: p.textMuted),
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
}

class _TopNavBar extends StatelessWidget {
  const _TopNavBar({
    required this.palette,
    required this.tabs,
    required this.selectedTab,
    required this.onSelectTab,
    required this.onSearch,
    required this.onOpenSettings,
  });

  final _TvPalette palette;
  final List<String> tabs;
  final int selectedTab;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onSearch;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: palette.bgSurface,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            'Cinemax',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 18,
              color: palette.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 24),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: palette.bgSurface,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < tabs.length; i++) ...[
                _TvButton(
                  autofocus: i == 0,
                  palette: palette,
                  label: tabs[i],
                  selected: i == selectedTab,
                  compact: true,
                  onActivate: () => onSelectTab(i),
                ),
                if (i < tabs.length - 1) const SizedBox(width: 6),
              ],
              const SizedBox(width: 6),
              _TvIconButton(
                palette: palette,
                icon: Icons.search,
                tooltip: 'Buscar',
                onActivate: onSearch,
              ),
            ],
          ),
        ),
        const Spacer(),
        _TvIconButton(
          palette: palette,
          icon: Icons.bookmark_border,
          tooltip: 'Salvos',
          onActivate: onSearch,
        ),
        const SizedBox(width: 8),
        _TvIconButton(
          palette: palette,
          icon: Icons.palette_outlined,
          tooltip: 'Tema',
          onActivate: () => _darkThemeNotifier.value = !_darkThemeNotifier.value,
        ),
        const SizedBox(width: 8),
        _TvIconButton(
          palette: palette,
          icon: Icons.settings,
          tooltip: 'Configurações',
          onActivate: onOpenSettings,
        ),
      ],
    );
  }
}

class _HeroBannerCard extends StatelessWidget {
  const _HeroBannerCard({
    required this.palette,
    required this.item,
    required this.onWatch,
  });

  final _TvPalette palette;
  final _MediaCardData item;
  final VoidCallback onWatch;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 220,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: palette.bgSurface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.badge,
            style: TextStyle(fontSize: 13, color: palette.textMuted),
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.subtitle,
            style: TextStyle(fontSize: 14, color: palette.textMuted),
          ),
          const Spacer(),
          _TvButton(
            palette: palette,
            label: '▶  Assistir',
            filledAccent: true,
            onActivate: onWatch,
          ),
        ],
      ),
    );
  }
}

class _ContinueVerticalCard extends StatefulWidget {
  const _ContinueVerticalCard({
    required this.palette,
    required this.card,
    required this.onTap,
    required this.onRemove,
  });

  final _TvPalette palette;
  final _MediaCardData card;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  State<_ContinueVerticalCard> createState() => _ContinueVerticalCardState();
}

class _ContinueVerticalCardState extends State<_ContinueVerticalCard> {
  bool _focused = false;
  DateTime? _selectDownAt;

  void _handleSelectDown() {
    _selectDownAt = DateTime.now();
  }

  void _handleSelectUp() {
    final start = _selectDownAt;
    _selectDownAt = null;
    if (start != null &&
        DateTime.now().difference(start) >= const Duration(milliseconds: 650)) {
      widget.onRemove();
    } else {
      widget.onTap();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return FocusableActionDetector(
      onShowFocusHighlight: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap();
          return null;
        }),
      },
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (event.logicalKey == LogicalKeyboardKey.select ||
              event.logicalKey == LogicalKeyboardKey.enter) {
            if (event is KeyDownEvent) {
              _handleSelectDown();
              return KeyEventResult.handled;
            }
            if (event is KeyUpEvent) {
              _handleSelectUp();
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: widget.onRemove,
          child: AnimatedScale(
            scale: _focused ? 1.04 : 1.0,
            duration: const Duration(milliseconds: 110),
            child: Container(
              width: 156,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _focused ? p.focusFill : p.bgSurface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _focused ? p.focusRing : Colors.transparent,
                  width: 3,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: p.bgChip,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        widget.card.badge,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.card.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.card.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: p.textMuted),
                  ),
                  if (widget.card.progress != null) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: widget.card.progress,
                        minHeight: 4,
                        color: p.accent,
                        backgroundColor: p.bgChip,
                      ),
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

class _TvButton extends StatefulWidget {
  const _TvButton({
    required this.palette,
    required this.label,
    required this.onActivate,
    this.autofocus = false,
    this.selected = false,
    this.compact = false,
    this.filledAccent = false,
  });

  final _TvPalette palette;
  final String label;
  final VoidCallback onActivate;
  final bool autofocus;
  final bool selected;
  final bool compact;
  final bool filledAccent;

  @override
  State<_TvButton> createState() => _TvButtonState();
}

class _TvButtonState extends State<_TvButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final bgColor = widget.filledAccent
        ? p.accent
        : widget.selected
            ? p.focusRing
            : p.bgChip;
    final fgColor = widget.filledAccent
        ? Colors.white
        : widget.selected
            ? (p.isDark ? Colors.black : Colors.white)
            : p.textPrimary;

    return FocusableActionDetector(
      autofocus: widget.autofocus,
      onShowFocusHighlight: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onActivate();
          return null;
        }),
      },
      child: GestureDetector(
        onTap: widget.onActivate,
        child: AnimatedScale(
          scale: _focused ? 1.05 : 1.0,
          duration: const Duration(milliseconds: 100),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 14 : 20,
              vertical: widget.compact ? 8 : 12,
            ),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: _focused ? p.focusRing : Colors.transparent,
                width: 3,
              ),
            ),
            child: Text(
              widget.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: TextStyle(
                color: fgColor,
                fontWeight: FontWeight.w700,
                fontSize: widget.compact ? 13 : 15,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TvIconButton extends StatefulWidget {
  const _TvIconButton({
    required this.palette,
    required this.icon,
    required this.tooltip,
    required this.onActivate,
  });

  final _TvPalette palette;
  final IconData icon;
  final String tooltip;
  final VoidCallback onActivate;

  @override
  State<_TvIconButton> createState() => _TvIconButtonState();
}

class _TvIconButtonState extends State<_TvIconButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return FocusableActionDetector(
      onShowFocusHighlight: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onActivate();
          return null;
        }),
      },
      child: GestureDetector(
        onTap: widget.onActivate,
        child: AnimatedScale(
          scale: _focused ? 1.08 : 1.0,
          duration: const Duration(milliseconds: 100),
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: _focused ? p.focusFill : p.bgChip,
              shape: BoxShape.circle,
              border: Border.all(
                color: _focused ? p.focusRing : Colors.transparent,
                width: 2.5,
              ),
            ),
            child: Icon(widget.icon, size: 20, color: p.textPrimary),
          ),
        ),
      ),
    );
  }
}
