import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

late SharedPreferences prefs;
const accent = Color(0xFFFF4D5E);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  prefs = await SharedPreferences.getInstance();
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorSchemeSeed: accent,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xFF0D0D12),
      focusColor: Colors.white24,
      filledButtonTheme: FilledButtonThemeData(
          style: ButtonStyle(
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
    ),
    home: const ListsPage(),
  ));
}

class Channel {
  Channel(this.name, this.group, this.url, this.logo);
  final String name, group, url, logo;
}

List<Channel> parseM3u(String text) {
  final out = <Channel>[];
  String? name;
  var logo = '';
  var group = 'Sem categoria';
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('#EXTINF')) {
      group = RegExp(r'group-title="([^"]*)"').firstMatch(line)?.group(1) ??
          'Sem categoria';
      logo = RegExp(r'tvg-logo="([^"]*)"').firstMatch(line)?.group(1) ?? '';
      name = line.substring(line.lastIndexOf(',') + 1).trim();
    } else if (line.isNotEmpty && !line.startsWith('#') && name != null) {
      out.add(Channel(name, group, line, logo));
      name = null;
    }
  }
  return out;
}

// Atalho do controle: botão Menu (três linhas)
Widget onMenu(VoidCallback action, Widget child) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.contextMenu): action},
    child: child);

// Correção D-pad (Fire TV): formulário em tela cheia pensado para o controle.
// - foco inicial no primeiro campo (cartão), nunca preso num TextField;
// - setas navegam entre campos e botões Confirmar/Cancelar, foco com borda branca;
// - OK/Select no campo abre a edição com o teclado da TV;
// - Enter confirma o campo; Voltar cancela a edição ou fecha o formulário.
Future<List<String>?> ask(
    BuildContext context, String title, List<String> labels) {
  return Navigator.push<List<String>>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => AskPage(title: title, labels: labels),
    ),
  );
}

class AskPage extends StatefulWidget {
  const AskPage({super.key, required this.title, required this.labels});
  final String title;
  final List<String> labels;
  @override
  State<AskPage> createState() => _AskPageState();
}

class _AskPageState extends State<AskPage> {
  late final values = [for (final _ in widget.labels) ''];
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

  void _saveEdit() => setState(() {
        values[editing] = editController.text.trim();
        editing = -1;
      });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: editing < 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && editing >= 0) setState(() => editing = -1);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.title)),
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
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _saveEdit(),
                            style: const TextStyle(fontSize: 20),
                            decoration: const InputDecoration(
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
                              'Digite com o teclado da TV. Enter confirma o campo. Voltar cancela.',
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
                          child: _FieldCard(
                            autofocus: i == 0,
                            label: widget.labels[i],
                            value: values[i],
                            onTap: () => _startEdit(i),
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

class _FieldCard extends StatefulWidget {
  const _FieldCard(
      {required this.label,
      required this.value,
      required this.onTap,
      this.autofocus = false});
  final String label, value;
  final VoidCallback onTap;
  final bool autofocus;
  @override
  State<_FieldCard> createState() => _FieldCardState();
}

class _FieldCardState extends State<_FieldCard> {
  bool on = false;
  @override
  Widget build(BuildContext context) => InkWell(
        autofocus: widget.autofocus,
        onTap: widget.onTap,
        onFocusChange: (v) => setState(() => on = v),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF17171F),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                width: 3, color: on ? Colors.white : Colors.transparent),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.label,
                style: const TextStyle(color: Colors.white54, fontSize: 14)),
            const SizedBox(height: 4),
            Text(widget.value.isEmpty ? 'Toque OK para digitar' : widget.value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 19,
                    color:
                        widget.value.isEmpty ? Colors.white38 : Colors.white)),
          ]),
        ),
      );
}

class ListsPage extends StatefulWidget {
  const ListsPage({super.key});
  @override
  State<ListsPage> createState() => _ListsPageState();
}

class _ListsPageState extends State<ListsPage> {
  // cada item: "nome\turl"
  List<String> lists = prefs.getStringList('lists') ?? [];

  void save() {
    prefs.setStringList('lists', lists);
    setState(() {});
  }

  Future<void> add() async {
    final r = await ask(context, 'Nova lista', ['Nome', 'Link M3U']);
    if (r == null || r[1].isEmpty) return;
    lists.add('${r[0].isEmpty ? 'Lista' : r[0]}\t${r[1]}');
    save();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Minhas listas')),
        body: ListView(padding: const EdgeInsets.all(32), children: [
          ListTile(
              autofocus: true,
              leading: const Icon(Icons.add),
              title: const Text('Adicionar lista'),
              onTap: add),
          for (final item in lists)
            onMenu(() {
              lists.remove(item);
              save();
            },
                ListTile(
                  leading: const Icon(Icons.live_tv),
                  title: Text(item.split('\t').first),
                  subtitle: const Text('Botão Menu apaga a lista'),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              ChannelsPage(url: item.split('\t').last))),
                )),
        ]),
      );
}

class ChannelsPage extends StatefulWidget {
  const ChannelsPage({super.key, required this.url});
  final String url;
  @override
  State<ChannelsPage> createState() => _ChannelsPageState();
}

class _ChannelsPageState extends State<ChannelsPage> {
  List<Channel>? all;
  String? error;
  String query = '';
  final focused = ValueNotifier<Channel?>(null);
  final favs = (prefs.getStringList('favs') ?? []).toSet();

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final res = await http
          .get(Uri.parse(widget.url))
          .timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) throw 'erro ${res.statusCode}';
      final parsed = parseM3u(utf8.decode(res.bodyBytes, allowMalformed: true));
      if (!mounted) return;
      setState(() => all = parsed);
    } catch (e) {
      if (!mounted) return;
      setState(() => error = 'Não foi possível abrir a lista. Confira o link.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (all == null) {
      return Scaffold(
          appBar: AppBar(),
          body: Center(
              child: error == null
                  ? const CircularProgressIndicator()
                  : Text(error!)));
    }
    final shown =
        all!.where((c) => c.name.toLowerCase().contains(query)).toList();
    final rows = <String, List<Channel>>{};
    for (final c in shown) {
      if (favs.contains(c.url)) (rows['Minha lista'] ??= []).add(c);
    }
    for (final c in shown) {
      (rows[c.group] ??= []).add(c);
    }
    final names = rows.keys.toList();
    return Scaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ValueListenableBuilder<Channel?>(
          valueListenable: focused,
          builder: (_, value, __) {
            final c = value ?? (shown.isEmpty ? null : shown.first);
            return Container(
              height: 180,
              padding: const EdgeInsets.fromLTRB(48, 24, 48, 8),
              decoration: BoxDecoration(
                  gradient: LinearGradient(
                      colors: [accent.withOpacity(0.35), Colors.transparent])),
              child: Row(children: [
                Expanded(
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c?.name ?? 'Nenhum canal encontrado',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 32, fontWeight: FontWeight.w800)),
                        Text(c?.group ?? '',
                            style: const TextStyle(color: Colors.white70)),
                      ]),
                ),
                IconButton(
                    icon: const Icon(Icons.search),
                    onPressed: () async {
                      final r = await ask(context, 'Buscar canal', ['Nome']);
                      if (r == null) return;
                      focused.value = null;
                      setState(() => query = r[0].toLowerCase());
                    }),
              ]),
            );
          },
        ),
        Expanded(
          child: ListView.builder(
            itemCount: names.length,
            itemBuilder: (_, r) {
              final items = rows[names[r]]!;
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                        padding: const EdgeInsets.fromLTRB(48, 12, 48, 0),
                        child: Text(names[r],
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w700))),
                    SizedBox(
                      height: 130,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 40, vertical: 10),
                        itemCount: items.length,
                        itemBuilder: (_, i) {
                          final c = items[i];
                          return Poster(
                            channel: c,
                            autofocus: r == 0 && i == 0,
                            favorite: favs.contains(c.url),
                            onFocus: () => focused.value = c,
                            onMenu: () {
                              setState(() => favs.contains(c.url)
                                  ? favs.remove(c.url)
                                  : favs.add(c.url));
                              prefs.setStringList('favs', favs.toList());
                            },
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => PlayerPage(items, i))),
                          );
                        },
                      ),
                    ),
                  ]);
            },
          ),
        ),
      ]),
    );
  }
}

class Poster extends StatefulWidget {
  const Poster(
      {super.key,
      required this.channel,
      required this.autofocus,
      required this.favorite,
      required this.onFocus,
      required this.onMenu,
      required this.onTap});
  final Channel channel;
  final bool autofocus, favorite;
  final VoidCallback onFocus, onMenu, onTap;
  @override
  State<Poster> createState() => _PosterState();
}

class _PosterState extends State<Poster> {
  bool on = false;

  @override
  Widget build(BuildContext context) {
    final title = Center(
        child: Text(widget.channel.name,
            maxLines: 3,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis));
    return onMenu(
      widget.onMenu,
      AnimatedScale(
        scale: on ? 1.12 : 1,
        duration: const Duration(milliseconds: 150),
        child: InkWell(
          autofocus: widget.autofocus,
          onTap: widget.onTap,
          onFocusChange: (v) {
            setState(() => on = v);
            if (v) widget.onFocus();
          },
          child: Container(
            width: 170,
            margin: const EdgeInsets.symmetric(horizontal: 8),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C25),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  width: 3, color: on ? Colors.white : Colors.transparent),
            ),
            child: Stack(fit: StackFit.expand, children: [
              widget.channel.logo.isEmpty
                  ? title
                  : Image.network(widget.channel.logo,
                      cacheWidth: 300, errorBuilder: (_, __, ___) => title),
              if (widget.favorite)
                const Align(
                    alignment: Alignment.topRight,
                    child: Icon(Icons.star, color: accent, size: 18)),
            ]),
          ),
        ),
      ),
    );
  }
}

class PlayerPage extends StatefulWidget {
  const PlayerPage(this.channels, this.start, {super.key});
  final List<Channel> channels;
  final int start;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  final player = Player();
  late final video = VideoController(player);
  late int index = widget.start;

  @override
  void initState() {
    super.initState();
    player.open(Media(widget.channels[index].url));
  }

  void zap(int step) {
    setState(() => index = (index + step) % widget.channels.length);
    player.open(Media(widget.channels[index].url));
  }

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => zap(1),
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => zap(-1),
            const SingleActivator(LogicalKeyboardKey.select):
                player.playOrPause,
          },
          child: Focus(
            autofocus: true,
            child: Stack(children: [
              Video(controller: video, controls: NoVideoControls),
              Positioned(
                  left: 32,
                  top: 24,
                  child: Text(widget.channels[index].name,
                      style: const TextStyle(
                          fontSize: 22, shadows: [Shadow(blurRadius: 6)]))),
            ]),
          ),
        ),
      );
}
