import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'core/asset_precache.dart';
import 'core/design.dart';
import 'core/internal_page.dart';
import 'core/launch_screen.dart';
import 'core/native_tab_bar.dart';
import 'core/native_glass.dart';
import 'core/route_surface.dart';
import 'core/notifications.dart';
import 'data/auth_state.dart';
import 'data/database.dart';
import 'data/providers.dart';
import 'data/repository.dart';
import 'features/auth/auth_screen.dart';
import 'features/home/home_screen.dart';
import 'features/dreams/journal_screen.dart';
import 'features/dreams/editor_screen.dart';
import 'features/dreams/dictation_screen.dart';
import 'features/dreams/processing_screen.dart';
import 'features/dreams/detail_screen.dart';
import 'features/characters/characters_screen.dart';
import 'features/dream_map/map_screen.dart';
import 'features/elements/elements_screen.dart';
import 'features/insights/insights_screen.dart';
import 'features/calendar/calendar_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/onboarding/onboarding_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  LicenseRegistry.addLicense(() async* {
    for (final font in ['Lora', 'Inter']) {
      yield LicenseEntryWithLineBreaks([
        font,
      ], await rootBundle.loadString('assets/licenses/$font-OFL.txt'));
    }
  });
  final binding = WidgetsBinding.instance;
  binding.deferFirstFrame();
  runApp(
    DreamLaunch(
      initialize: initializeDreamSpace,
      onBackgroundReady: binding.allowFirstFrame,
    ),
  );
}

Future<LaunchDestination> initializeDreamSpace() async {
  await initializeDateFormatting('ru');
  final repo = DreamRepository(AppDatabase());
  try {
    await repo.initialize();
    final settings = {
      for (final row in await repo.db.select(repo.db.preferences).get())
        row.key: row.value,
    };
    final container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(repo)],
    );
    container.read(settingsProvider.notifier).load(settings);
    final onboarded = settings['onboarded'] == 'true';
    final hasSession = (settings['authUserJson'] ?? '').isNotEmpty;
    final skippedAuth = settings['authSkipped'] == 'true';
    final router = createRouter(
      onboarded,
      needsAuth: onboarded && !hasSession && !skippedAuth,
    );
    // Start auth refresh & offline-first sync engine non-blockingly after launch.
    unawaited(container.read(authProvider.notifier).bootstrap());
    // Notification setup can take longer than local database setup. It must not
    // hold the first frame or add another wait after the launch animation.
    unawaited(initializeReminders(settings, router));
    return LaunchDestination(
      haptics: settings['haptics'] != 'false',
      reducedMotion: settings['animations'] == 'reduced',
      app: UncontrolledProviderScope(
        container: container,
        child: DreamSpaceApp(router: router),
      ),
    );
  } catch (_) {
    await repo.db.close();
    rethrow;
  }
}

Future<void> initializeReminders(
  Map<String, String> settings,
  GoRouter router,
) async {
  try {
    await reminders.initialize(() {
      if (router.routeInformationProvider.value.uri.path != '/record') {
        router.push('/record');
      }
    });
    if (settings['reminder'] == 'true') {
      await reminders.schedule(
        int.parse(settings['hour'] ?? '8'),
        int.parse(settings['minute'] ?? '0'),
        en: settings['language'] == 'en',
        request: false,
      );
    }
    if (reminders.openedFromNotification && settings['onboarded'] == 'true') {
      router.go('/home');
      router.push('/record');
    }
  } catch (e) {
    debugPrint('Reminder initialization: $e');
  }
}

final _rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

GoRouter createRouter(bool onboarded, {bool needsAuth = false}) => GoRouter(
  navigatorKey: _rootNavigatorKey,
  initialLocation: !onboarded
      ? '/onboarding'
      : (needsAuth ? '/auth' : '/home'),
  routes: [
    GoRoute(
      path: '/onboarding',
      parentNavigatorKey: _rootNavigatorKey,
      pageBuilder: (context, state) =>
          dreamRoute(context, state, const OnboardingScreen()),
    ),
    GoRoute(
      path: '/auth',
      parentNavigatorKey: _rootNavigatorKey,
      pageBuilder: (context, state) => dreamRoute(
        context,
        state,
        AuthScreen(
          fromSettings: state.uri.queryParameters['from'] == 'settings',
        ),
      ),
    ),
    StatefulShellRoute(
      navigatorContainerBuilder: (context, shell, children) => Stack(
        children: [
          for (var i = 0; i < children.length; i++)
            Offstage(
              offstage: i != shell.currentIndex,
              child: TickerMode(
                enabled: i == shell.currentIndex,
                child: HeroMode(
                  enabled: i == shell.currentIndex,
                  child: children[i],
                ),
              ),
            ),
        ],
      ),
      pageBuilder: (context, state, shell) =>
          dreamRoute(context, state, DreamShell(shell: shell)),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/home',
              pageBuilder: (_, state) => NoTransitionPage<void>(
                key: state.pageKey,
                child: const HomeScreen(),
              ),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/journal',
              pageBuilder: (_, state) => NoTransitionPage<void>(
                key: state.pageKey,
                child: JournalScreen(mood: state.uri.queryParameters['mood']),
              ),
              routes: [
                GoRoute(
                  path: 'calendar',
                  pageBuilder: (context, state) =>
                      dreamRoute(context, state, const CalendarScreen()),
                ),
              ],
            ),
            GoRoute(
              path: '/calendar',
              pageBuilder: (context, state) =>
                  dreamRoute(context, state, const CalendarScreen()),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/map',
              pageBuilder: (_, state) => NoTransitionPage<void>(
                key: state.pageKey,
                child: MapScreen(focus: state.uri.queryParameters['focus']),
              ),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/profile',
              pageBuilder: (_, state) => NoTransitionPage<void>(
                key: state.pageKey,
                child: const ProfileScreen(),
              ),
              routes: [
                GoRoute(
                  path: 'calendar',
                  pageBuilder: (context, state) =>
                      dreamRoute(context, state, const CalendarScreen()),
                ),
              ],
            ),
            GoRoute(
              path: '/characters',
              pageBuilder: (context, state) =>
                  dreamRoute(context, state, const CharactersScreen()),
            ),
            GoRoute(
              path: '/characters/:id',
              pageBuilder: (context, state) => dreamRoute(
                context,
                state,
                CharacterDetailScreen(id: state.pathParameters['id']!),
              ),
            ),
            GoRoute(
              path: '/elements',
              pageBuilder: (context, state) =>
                  dreamRoute(context, state, const ElementsScreen()),
            ),
            GoRoute(
              path: '/elements/:id',
              pageBuilder: (context, state) => dreamRoute(
                context,
                state,
                ElementDetailScreen(id: state.pathParameters['id']!),
              ),
            ),
            GoRoute(
              path: '/insights',
              pageBuilder: (context, state) =>
                  dreamRoute(context, state, const InsightsScreen()),
            ),
            GoRoute(
              path: '/settings',
              pageBuilder: (context, state) =>
                  dreamRoute(context, state, const SettingsScreen()),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/record',
      parentNavigatorKey: _rootNavigatorKey,
      pageBuilder: (context, state) => dreamModalRoute(
        context,
        state,
        EditorScreen(
          id: state.uri.queryParameters['id'],
          date: state.uri.queryParameters['date'],
        ),
      ),
    ),
    GoRoute(
      path: '/record/dictate',
      parentNavigatorKey: _rootNavigatorKey,
      pageBuilder: (context, state) => dreamModalRoute(
        context,
        state,
        const DictationScreen(),
      ),
    ),
    GoRoute(
      path: '/processing/:id',
      parentNavigatorKey: _rootNavigatorKey,
      pageBuilder: (context, state) => dreamModalRoute(
        context,
        state,
        ProcessingScreen(dreamId: state.pathParameters['id']!),
      ),
    ),
    GoRoute(
      path: '/dream/:id',
      parentNavigatorKey: _rootNavigatorKey,
      pageBuilder: (context, state) => dreamRoute(
        context,
        state,
        DetailScreen(id: state.pathParameters['id']!),
      ),
    ),
  ],
);

class DreamSpaceApp extends ConsumerStatefulWidget {
  const DreamSpaceApp({super.key, required this.router});
  final GoRouter router;
  @override
  ConsumerState<DreamSpaceApp> createState() => _DreamSpaceAppState();
}

class _DreamSpaceAppState extends ConsumerState<DreamSpaceApp> {
  bool _precacheScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_precacheScheduled) {
      _precacheScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(DreamImageCache.warmUp(context));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final lang = settings['language'];
    return MaterialApp.router(
      title: 'DreamSpace',
      debugShowCheckedModeBanner: false,
      routerConfig: widget.router,
      locale: lang != null ? Locale(lang) : null,
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: dreamTheme(light: true),
      darkTheme: dreamTheme(),
      themeMode: switch (settings['theme']) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: Theme.of(context).brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: ColoredBox(
          color: Theme.of(context).brightness == Brightness.dark
              ? Palette.night
              : const Color(0xfff3f1fa),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: child!,
            ),
          ),
        ),
      ),
    );
  }
}

class DreamShell extends ConsumerWidget {
  const DreamShell({super.key, required this.shell});
  final StatefulNavigationShell shell;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final en = ref.watch(englishProvider);
    final labels = en
        ? ['Home', 'Journal', 'Map', 'Profile']
        : ['Главная', 'Дневник', 'Карта', 'Профиль'];
    final opaque = ref.watch(settingsProvider)['opaque'] == 'true';
    final reducedMotion =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider)['animations'] == 'reduced';
    final secondary = ModalRoute.of(context)?.secondaryAnimation;
    final tabBar = DreamTabBar(
      index: shell.currentIndex,
      labels: labels,
      opaque: opaque,
      onSelected: (i) {
        if (ref.read(settingsProvider)['haptics'] != 'false') {
          HapticFeedback.selectionClick();
        }
        shell.goBranch(i, initialLocation: i == shell.currentIndex);
      },
    );
    return DreamTabBarScope(
      visible: true,
      child: Scaffold(
        body: Stack(
          children: [
            shell,
            Positioned(
              left: usesNativeGlass ? 0 : 22,
              right: usesNativeGlass ? 0 : 22,
              bottom: usesNativeGlass
                  ? 0
                  : MediaQuery.viewPaddingOf(context).bottom + 10,
              child: secondary == null
                  ? tabBar
                  : usesNativeGlass
                  ? _NativeTabTransitionVisibility(
                      animation: secondary,
                      reducedMotion: reducedMotion,
                      proxy: DreamTabBarProxy(
                        index: shell.currentIndex,
                        labels: labels,
                        opaque: opaque,
                      ),
                      child: tabBar,
                    )
                  : AnimatedBuilder(
                      animation: secondary,
                      child: tabBar,
                      builder: (context, child) => IgnorePointer(
                        ignoring: secondary.value > 0.01,
                        child: child,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NativeTabTransitionVisibility extends StatefulWidget {
  const _NativeTabTransitionVisibility({
    required this.animation,
    required this.reducedMotion,
    required this.proxy,
    required this.child,
  });
  final Animation<double> animation;
  final bool reducedMotion;
  final Widget proxy;
  final Widget child;
  @override
  State<_NativeTabTransitionVisibility> createState() =>
      _NativeTabTransitionVisibilityState();
}

class _NativeTabTransitionVisibilityState
    extends State<_NativeTabTransitionVisibility> {
  late bool _hidden = widget.animation.value > 0.0;
  bool _fadingOutProxy = false;

  @override
  void initState() {
    super.initState();
    widget.animation.addListener(_tick);
  }

  @override
  void didUpdateWidget(covariant _NativeTabTransitionVisibility oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeListener(_tick);
      widget.animation.addListener(_tick);
      _hidden = widget.animation.value > 0.0;
      _fadingOutProxy = false;
    }
  }

  void _tick() {
    final next = widget.animation.value > 0.0;
    if (next == _hidden || !mounted) return;
    setState(() {
      final wasHidden = _hidden;
      _hidden = next;
      if (next) {
        _fadingOutProxy = false;
      } else if (wasHidden && !widget.reducedMotion) {
        _fadingOutProxy = true;
      }
    });
  }

  @override
  void dispose() {
    widget.animation.removeListener(_tick);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keepProxy = _hidden || (_fadingOutProxy && !widget.reducedMotion);
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        IgnorePointer(
          ignoring: _hidden,
          child: Offstage(offstage: _hidden, child: widget.child),
        ),
        if (keepProxy)
          AnimatedOpacity(
            opacity: _hidden ? 1.0 : 0.0,
            duration: _hidden || widget.reducedMotion
                ? Duration.zero
                : const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            onEnd: () {
              if (mounted && !_hidden && _fadingOutProxy) {
                setState(() => _fadingOutProxy = false);
              }
            },
            child: widget.proxy,
          ),
      ],
    );
  }
}
