import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/auth/presentation/sign_out_phase_text.dart';
import 'package:navis/src/features/database_repair/database_repair_provider.dart';
import 'package:navis/src/features/database_repair/database_repair_screen.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_provider.dart';
import 'package:navis/src/features/settings/domain/auto_theme.dart';
import 'package:navis/src/features/settings/presentation/auto_looks_coordinator.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/navigation_history_provider.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/desktop_presentation_host.dart';
import 'package:navis/src/theme/dynamic_accent_provider.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/corner_style_provider.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_density_scope.dart';

/// Root application widget for Navis.
class NavisApp extends ConsumerStatefulWidget {
  /// Creates a new [NavisApp].
  const new({
    super.key,
    this.requirePlaybackBootstrap = false,
    this.schedulePlaybackBootstrap = true,
    this.splashFactory,
    this.onAppReady,
    this.debugTextDirection,
  });

  final bool requirePlaybackBootstrap;
  final bool schedulePlaybackBootstrap;
  final InteractiveInkFeatureFactory? splashFactory;
  final VoidCallback? onAppReady;

  /// Forces a layout direction for tests: the app ships English only, so no
  /// locale is right-to-left.
  final TextDirection? debugTextDirection;

  @override
  ConsumerState<NavisApp> createState() => _NavisAppState();
}

class _NavisAppState extends ConsumerState<NavisApp>
    with WidgetsBindingObserver {
  bool _didScheduleBootstrap = false;
  final _themeCache = NavisThemeCache();
  final ShortcutManager _desktopActivationShortcutManager =
      _DesktopActivationShortcutManager();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Pushes the haptics choices into the static every haptic call reads. Null
    // (loading or a stream error) keeps the last known choices, so an error
    // never turns vibration back on for someone who switched it off.
    ref.listenManual(
      appSettingsProvider.select((s) => s.asData?.value.hapticsPrefs),
      (_, prefs) {
        if (prefs != null) NavisHaptics.prefs = prefs;
      },
      fireImmediately: true,
    );
    // Applies the Light or Dark Look Auto presets choose; lives for the app.
    ref.listenManual(autoLooksCoordinatorProvider, (_, _) {});
    // Waveform peaks cleanup: startup sweep and after cached_tracks deletes.
    ref.listenManual(waveformSweepProvider, (_, _) {});
    if (!widget.requirePlaybackBootstrap ||
        !widget.schedulePlaybackBootstrap ||
        _didScheduleBootstrap) {
      return;
    }
    _didScheduleBootstrap = true;
    unawaited(
      Future<void>.microtask(() {
        if (!mounted) return;
        ref.read(audioBootstrapControllerProvider.notifier).ensureInitialized();
      }),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    ref
        .read(platformBrightnessProvider.notifier)
        .set(WidgetsBinding.instance.platformDispatcher.platformBrightness);
    setState(() {});
  }

  @override
  void didChangeAccessibilityFeatures() => setState(() {});

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android may delay the schedule timer while suspended.
    if (state == AppLifecycleState.resumed) {
      // A brightness callback can be missed while suspended.
      ref
          .read(platformBrightnessProvider.notifier)
          .set(WidgetsBinding.instance.platformDispatcher.platformBrightness);
      ref
        ..invalidate(effectiveColorStyleProvider)
        ..invalidate(effectiveDarkProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    // A newer or proven-damaged database makes every setting unreadable, so a
    // page replaces the app before anything below is watched. The repair page
    // stays up through the repair's last step, the session refresh.
    final newer = ref.watch(databaseNewerProvider);
    if (newer ||
        ref.watch(databaseDamageProvider) != null ||
        ref.watch(databaseRepairControllerProvider) ==
            DatabaseRepairStatus.repairing) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        onGenerateTitle: (context) =>
            AppLocalizations.of(context)?.appName ?? 'Navis',
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildLightTheme(defaultColorSchemeSeedColor),
        darkTheme: buildDarkTheme(defaultColorSchemeSeedColor),
        home: newer
            ? const DatabaseNewerScreen()
            : const DatabaseRepairScreen(),
      );
    }
    final router = ref.watch(appRouterProvider);
    // Media info is ready before Track Info opens (desktop and mobile).
    ref.listen(mediaInfoPrefetchProvider, (_, _) {});
    if (isDesktopRuntime) {
      // Keep history recording from launch, not from the first Back press.
      ref.listen(navigationHistoryProvider, (_, _) {});
    }
    final performanceActive = ref.watch(performanceModeActiveProvider);
    // Android only: the cap is released on deactivation. Native re-applies it
    // on resume itself.
    ref.listen(performanceModeActiveProvider, (_, active) {
      if (defaultTargetPlatform == TargetPlatform.android) {
        unawaited(
          ref
              .read(performanceChannelProvider)
              .setRefreshRateCap(capped: active),
        );
      }
    });
    final themeModeName = ref.watch(themeModeProvider);
    final colorStyle = ref.watch(effectiveColorStyleProvider);
    final oledForAuto = ref.watch(oledForAutoProvider);
    final flat = ref.watch(flatSurfacesProvider);
    final flatAreas = ref.watch(flatAreasProvider);
    final tuning = ref.watch(effectiveColorTuningProvider);
    final density = ref.watch(densityProvider);
    final keepTitleVersion = ref.watch(keepTitleVersionVisibleProvider);
    final corners = ref.watch(cornerStyleProvider);
    final colorSeed = ref.watch(effectiveColorSchemeSeedProvider);
    ref.watch(dynamicAccentNextPrefetchProvider);
    // With Dynamic Album Colour, styled schemes repaint backgrounds as well as
    // accents on every track change, so they ease over a slightly longer
    // transition. The seed is held while the next one loads, so one fade
    // covers the whole change.
    // Corner Style, Flat and colour changes ease through the theme; Reduce
    // Motion makes them instant. No MediaQuery exists above MaterialApp, so
    // the platform flag is the fallback (and the real source in the app).
    final reduceMotion =
        performanceActive ||
        (MediaQuery.maybeDisableAnimationsOf(context) ??
            WidgetsBinding
                .instance
                .platformDispatcher
                .accessibilityFeatures
                .disableAnimations);
    final styledDuration =
        colorStyle != NavisColorStyle.neutral &&
            ref.watch(effectiveDynamicAlbumColorProvider)
        ? const Duration(milliseconds: 250)
        : kThemeAnimationDuration;
    final themeAnimationDuration = reduceMotion
        ? Duration.zero
        : styledDuration;
    final localeCode = ref.watch(appLocaleProvider);
    final seedColor = resolveColorSchemeSeedColor(colorSeed);
    // Scheduled Auto picks light or dark itself; following the device keeps the
    // system mode.
    final scheduledDark =
        ref.watch(autoThemeSourceProvider) == AutoThemeSource.schedule
        ? ref.watch(effectiveDarkProvider)
        : null;
    final resolvedThemeMode = scheduledDark == null
        ? resolveThemeMode(themeModeName)
        : (scheduledDark ? ThemeMode.dark : ThemeMode.light);
    final isOled =
        themeModeName == 'oled' || (themeModeName == 'system' && oledForAuto);
    final appLocale = localeCode == null || localeCode.trim().isEmpty
        ? null
        : Locale(localeCode);

    final brightness = switch (resolvedThemeMode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system =>
        MediaQuery.maybePlatformBrightnessOf(context) ??
            WidgetsBinding.instance.platformDispatcher.platformBrightness,
    };
    final theme = _themeCache
        .resolve(
          seed: seedColor,
          brightness: brightness,
          oled: brightness == Brightness.dark && isOled,
          style: colorStyle,
          flat: flat,
          flatAreas: flatAreas,
          adjustment: tuning.forMode(dark: brightness == Brightness.dark),
          corners: corners,
        )
        .copyWith(splashFactory: widget.splashFactory);

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) =>
          AppLocalizations.of(context)?.appName ?? 'Navis',
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: appLocale,
      theme: brightness == Brightness.light ? theme : null,
      darkTheme: brightness == Brightness.dark ? theme : null,
      themeMode: resolvedThemeMode,
      themeAnimationDuration: themeAnimationDuration,
      builder: (context, child) {
        var content = _wrapWithDesktopInputBoundary(
          child ?? const SizedBox.shrink(),
        );
        final direction = widget.debugTextDirection;
        if (direction != null) {
          content = Directionality(textDirection: direction, child: content);
        }
        content = OfflineGlyphScopeHost(child: content);
        if (isDesktopRuntime) {
          content = DesktopPresentationHost(child: content);
        }
        content = NavisDensityScope(
          density: density,
          keepTitleVersion: keepTitleVersion,
          child: content,
        );
        if (widget.requirePlaybackBootstrap) {
          content = _StartupSessionHold(
            onAppReady: widget.onAppReady,
            child: content,
          );
        }
        // Flutter reads the navigation bar from the region under the bottom
        // edge; without one the bar falls back to the platform's black.
        content = AnnotatedRegion<SystemUiOverlayStyle>(
          value: navisSystemBarStyle(brightness),
          child: content,
        );
        // Outermost, so every MotionPolicy below sees Performance Mode as
        // Reduce Motion.
        // Always wrapped: a conditional wrapper would change the element
        // type on toggle and remount the whole app subtree.
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            disableAnimations: performanceActive || mq.disableAnimations,
          ),
          child: content,
        );
      },
      routerConfig: router,
    );
  }

  Widget _wrapWithDesktopInputBoundary(Widget child) {
    if (!isDesktopRuntime) {
      return child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        FocusManager.instance.primaryFocus?.unfocus();
        if (event.buttons & kBackMouseButton != 0) {
          unawaited(NavService.navigateHistory(ref, forward: false));
        } else if (event.buttons & kForwardMouseButton != 0) {
          unawaited(NavService.navigateHistory(ref, forward: true));
        }
      },
      child: Shortcuts.manager(
        manager: _desktopActivationShortcutManager,
        child: child,
      ),
    );
  }
}

class _DesktopActivationShortcutManager extends ShortcutManager {
  new()
    : super(
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        },
      );

  @override
  KeyEventResult handleKeypress(BuildContext context, KeyEvent event) {
    if (desktopCommandBlockedByTextInput()) {
      return KeyEventResult.ignored;
    }
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    return super.handleKeypress(focusedContext ?? context, event);
  }
}

// ---------------------------------------------------------------------------
// Startup session hold: a plain cover over the router while a signed-in (or
// not yet known) session would otherwise show the sign-in form, because the
// router starts at /login until the session and first-run data resolve. It
// is not tied to audio bootstrap, which never gates the UI. Credentials that
// cannot be read stay "loading", so after 5 s the hold offers recovery
// instead of looking like a sign-out.
// ---------------------------------------------------------------------------

class _StartupSessionHold extends ConsumerStatefulWidget {
  const new({required this.child, this.onAppReady});

  final Widget child;

  /// Fires once, post-frame, when the hold is gone and bootstrap is ready.
  final VoidCallback? onAppReady;

  @override
  ConsumerState<_StartupSessionHold> createState() =>
      _StartupSessionHoldState();
}

class _StartupSessionHoldState extends ConsumerState<_StartupSessionHold> {
  /// Latched for the process once the hold is not needed: it can never paint
  /// over a sign-in that starts from a signed-out cold start.
  bool _off = false;
  bool _readyScheduled = false;
  late final GoRouter _router = ref.read(appRouterProvider);
  Timer? _recoveryTimer;
  bool _recoveryAvailable = false;
  bool _isRecovering = false;
  String? _recoveryError;
  bool _detailsCopied = false;

  /// The wipe confirmation is inline: the hold sits above the Navigator, so a
  /// dialog would open underneath it.
  bool _confirmingWipe = false;
  final _cancelFocus = FocusNode();
  final _appFocus = FocusScopeNode();
  final _coverFocus = FocusScopeNode();
  final _errorKey = GlobalKey();
  bool _holdPresses = false;
  Timer? _holdTimer;

  @override
  void initState() {
    super.initState();
    _router.routerDelegate.addListener(_onRoute);
    _recoveryTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted || _off) return;
      setState(() => _recoveryAvailable = true);
      // Keys reach nothing until a scope up there has the focus.
      _focusAfterFrame(_coverFocus);
    });
  }

  @override
  void dispose() {
    _router.routerDelegate.removeListener(_onRoute);
    _recoveryTimer?.cancel();
    _holdTimer?.cancel();
    _cancelFocus.dispose();
    _appFocus.dispose();
    _coverFocus.dispose();
    super.dispose();
  }

  void _focusAfterFrame(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) node.requestFocus();
    });
  }

  /// Called when buttons are swapped, and by every press during the hold: quick
  /// taps on one spot must not press the button that moved under the finger.
  void _holdButtons() {
    _holdTimer?.cancel();
    setState(() => _holdPresses = true);
    _holdTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _holdPresses = false);
    });
  }

  void _askWipe() {
    _holdButtons();
    setState(() => _confirmingWipe = true);
    // Never the destructive button, so a held Enter cannot confirm.
    _cancelFocus.requestFocus();
  }

  void _cancelWipe() {
    _holdButtons();
    setState(() => _confirmingWipe = false);
  }

  /// The session needs no cover any more: signed out, or the router has left
  /// sign-in. A resolved session can still wait there for first-run data.
  bool get _leaving {
    final route = _router.routerDelegate.currentConfiguration;
    // An empty configuration is the router before its first resolve.
    final atLogin = route.isEmpty || route.uri.path == AppRoutes.login;
    return ref.read(sessionRoutePhaseProvider) ==
            SessionRoutePhase.unauthenticated ||
        !atLogin;
  }

  void _onRoute() {
    if (_off) return;
    // The router also notifies from inside its own first build, which on a
    // real cold start runs outside any frame. Never rebuild synchronously.
    scheduleMicrotask(() {
      if (mounted && !_off) setState(() {});
    });
  }

  Future<void> _runRecovery(
    Future<void> Function(PlaybackRecoveryService service) action,
  ) async {
    if (_isRecovering) {
      return;
    }
    setState(() {
      _isRecovering = true;
      _recoveryError = null;
    });
    try {
      await action(ref.read(playbackRecoveryServiceProvider));
    } on Object {
      if (mounted) {
        setState(
          () =>
              _recoveryError = AppLocalizations.of(context)!
                  .playbackRecoveryActionFailed,
        );
        // It is the last line, below the screen at large text.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final shown = _errorKey.currentContext;
          if (shown != null) unawaited(Scrollable.ensureVisible(shown));
        });
      }
    } finally {
      if (mounted) {
        _holdButtons();
        setState(() => _isRecovering = false);
      }
    }
  }

  /// Signing out resolves the session to unauthenticated, which ends the hold.
  Future<void> _signOut({required bool wipeLocalData}) async {
    setState(() => _confirmingWipe = false);
    // The cover is about to go: sign nothing out of a session that now works.
    // After a failure it stays, so its buttons must work.
    if (_recoveryError == null && _leaving) return;
    await _runRecovery(
      (service) => service.signOut(wipeLocalData: wipeLocalData),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phase = ref.watch(sessionRoutePhaseProvider);
    final bootstrap = ref.watch(audioBootstrapControllerProvider);
    // It stays until an action is done and a failure is answered. A signed-out
    // session ends it at once: that is how a sign-out succeeds, and the sign-in
    // page says what a wipe left behind.
    final idle = !_isRecovering && _recoveryError == null;
    if (!_off &&
        (phase == SessionRoutePhase.unauthenticated || (idle && _leaving))) {
      _off = true;
      _recoveryTimer?.cancel();
      _router.routerDelegate.removeListener(_onRoute);
      // The buttons or the excluded app had no focus to keep: give it back, or
      // keys reach nothing, also in a dialog opened under the cover.
      _focusAfterFrame(_appFocus);
    }
    if (_off &&
        bootstrap.status == AudioBootstrapStatus.ready &&
        !_readyScheduled) {
      _readyScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onAppReady?.call();
      });
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // Always wrapped (no remount): the covered app is neither announced
        // nor focusable while the hold is up.
        ExcludeFocus(
          excluding: !_off,
          child: ExcludeSemantics(
            excluding: !_off,
            child: FocusScope(node: _appFocus, child: widget.child),
          ),
        ),
        if (!_off)
          _StartupHoldCover(
            key: const ValueKey<String>('startup-session-hold'),
            showRecovery: _recoveryAvailable,
            isRecovering: _isRecovering,
            recoveryError: _recoveryError,
            detailsCopied: _detailsCopied,
            confirmingWipe: _confirmingWipe,
            onRestart: () => _runRecovery((service) {
              // Retrying alone would join the attempt that is still waiting
              // on the unreadable credential, so read it again first.
              if (ref.read(serverConfigStateProvider).error
                  is CredentialReadException) {
                ref.invalidate(serverConfigProvider);
              }
              return service.restartNavis();
            }),
            onCopyDetails: () => _runRecovery((service) async {
              await service.copyDetails();
              if (mounted) setState(() => _detailsCopied = true);
            }),
            onSignOutKeepData: () => _signOut(wipeLocalData: false),
            onSignOutWipeData: _askWipe,
            onConfirmWipe: () => _signOut(wipeLocalData: true),
            onCancelWipe: _cancelWipe,
            holdPresses: _holdPresses,
            onHeldPress: _holdButtons,
            coverFocus: _coverFocus,
            cancelFocus: _cancelFocus,
            errorKey: _errorKey,
          ),
      ],
    );
  }
}

class _StartupHoldCover extends StatelessWidget {
  const new({
    super.key,
    required this.showRecovery,
    required this.isRecovering,
    required this.recoveryError,
    required this.detailsCopied,
    required this.confirmingWipe,
    required this.onRestart,
    required this.onCopyDetails,
    required this.onSignOutKeepData,
    required this.onSignOutWipeData,
    required this.onConfirmWipe,
    required this.onCancelWipe,
    required this.holdPresses,
    required this.onHeldPress,
    required this.coverFocus,
    required this.cancelFocus,
    required this.errorKey,
  });

  final bool showRecovery;
  final bool isRecovering;
  final String? recoveryError;
  final bool detailsCopied;
  final bool confirmingWipe;
  final VoidCallback onRestart;
  final VoidCallback onCopyDetails;
  final VoidCallback onSignOutKeepData;
  final VoidCallback onSignOutWipeData;
  final VoidCallback onConfirmWipe;
  final VoidCallback onCancelWipe;
  final bool holdPresses;
  final VoidCallback onHeldPress;
  final FocusScopeNode coverFocus;
  final FocusNode cancelFocus;
  final Key errorKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    // Opaque so the sign-in form under it can neither be seen nor tapped.
    final cover = ColoredBox(color: theme.scaffoldBackgroundColor);
    if (!showRecovery) return cover;
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: DefaultTextStyle(
        style: theme.textTheme.bodyMedium!,
        // The focus falls back to this scope when a focused button goes.
        child: FocusScope(
          node: coverFocus,
          child: Center(
            child: SingleChildScrollView(
              // The question opens at its title, not where the list was.
              key: ValueKey<bool>(confirmingWipe),
              padding: MediaQuery.paddingOf(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    NavisIcon(
                      key: const ValueKey<String>('startup-hold-logo'),
                      size: MediaQuery.sizeOf(context).width >= 1200 ? 80 : 120,
                      tintWithAccent: true,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      confirmingWipe
                          ? l10n.playbackRecoveryWipeConfirmTitle
                          : l10n.playbackBootstrapRecoveryTitle,
                      style: theme.textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      confirmingWipe
                          ? withKeptFilesNote(
                              context,
                              l10n.playbackRecoveryWipeConfirmBody,
                            )
                          : l10n.playbackBootstrapRecoverySubtitle,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    // Outside the absorber, so a blocked press extends the hold.
                    Listener(
                      onPointerDown: holdPresses ? (_) => onHeldPress() : null,
                      child: AbsorbPointer(
                        absorbing: holdPresses,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (isRecovering) ...<Widget>[
                              // Reduce Motion: nothing animates; the buttons vanishing
                              // is the acknowledgement.
                              if (!MotionPolicy.of(context).reduceMotion)
                                const CircularProgressIndicator(),
                            ] else if (confirmingWipe) ...<Widget>[
                              FilledButton(
                                key: const ValueKey<String>(
                                  'startup-question-confirm',
                                ),
                                style: FilledButton.styleFrom(
                                  backgroundColor: theme.colorScheme.error,
                                  foregroundColor: theme.colorScheme.onError,
                                ),
                                onPressed: onConfirmWipe,
                                child: Text(
                                  l10n.playbackRecoveryWipeConfirmAction,
                                ),
                              ),
                              TextButton(
                                key: const ValueKey<String>(
                                  'startup-question-cancel',
                                ),
                                focusNode: cancelFocus,
                                onPressed: onCancelWipe,
                                child: Text(l10n.cancelAction),
                              ),
                            ] else ...<Widget>[
                              FilledButton(
                                onPressed: onRestart,
                                child: Text(
                                  theme.platform == TargetPlatform.android
                                      ? l10n.playbackRecoveryRestart
                                      : l10n.playbackRecoveryRetry,
                                ),
                              ),
                              TextButton(
                                onPressed: onCopyDetails,
                                child: Text(l10n.startupCopyDetails),
                              ),
                              if (detailsCopied)
                                Text(l10n.startupDetailsCopied),
                              const SizedBox(height: 8),
                              TextButton(
                                onPressed: onSignOutKeepData,
                                child: Text(l10n.serverSettingsSignOutKeepData),
                              ),
                              TextButton(
                                onPressed: onSignOutWipeData,
                                child: Text(l10n.serverSettingsSignOutWipeData),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (recoveryError != null) ...<Widget>[
                      const SizedBox(height: 12),
                      Text(
                        recoveryError!,
                        key: errorKey,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                        textAlign: TextAlign.center,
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
