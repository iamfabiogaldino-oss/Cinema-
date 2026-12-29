import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'core/theme.dart';
import 'data/models/models.dart';
import 'features/home/home_page.dart';
import 'tv/player_route_observer.dart';
import 'tv/tv_focus_box.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const CinemaxApp());
}

class CinemaxApp extends StatelessWidget {
  const CinemaxApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable:
          Listenable.merge([appThemeMode, appAccentColor, topRouteIsPlayer]),
      builder: (_, __) {
        final palette = currentPalette;
        final isPlayer = topRouteIsPlayer.value;
        applySystemBars(palette, playerMode: isPlayer);
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Cinemax',
          theme: buildTvTheme(palette),
          navigatorObservers: [PlayerRouteObserver()],
          home: const ProfilesGatePage(),
        );
      },
    );
  }
}

class ProfilesGatePage extends StatelessWidget {
  const ProfilesGatePage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = currentPalette;
    const profiles = [
      Profile(id: 'p1', name: 'Principal'),
      Profile(id: 'p2', name: 'Família'),
      Profile(id: 'p3', name: 'Infantil', kids: true),
    ];
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Quem está assistindo?',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  TvFocusBox(
                    onTap: () => appThemeMode.value = !appThemeMode.value,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Text(
                        'Tema: ${p.name}',
                        style: TextStyle(
                          color: p.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 32),
              Wrap(
                spacing: 20,
                runSpacing: 20,
                children: [
                  for (var i = 0; i < profiles.length; i++)
                    TvFocusBox(
                      autofocus: i == 0,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => HomePage(profile: profiles[i]),
                        ),
                      ),
                      child: Container(
                        width: 190,
                        height: 140,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: p.bgSurface,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          profiles[i].name,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
