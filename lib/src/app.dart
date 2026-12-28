import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/sign_out_phase_text.dart';
import 'package:navis/src/features/database_repair/database_repair_provider.dart';
import 'package:navis/src/features/database_repair/database_repair_screen.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_provider.dart';
import 'package:navis/src/features/settings/domain/auto_theme.dart';
import 'package:navis/src/features/settings/presentation/auto_looks_coordinator.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/navigation_history_provider.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/desktop_presentation_host.dart';
import 'package:navis/src/theme/dynamic_accent_provider.dart';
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
    this.onBootstrapOverlayDismissed,
  });

  final bool requirePlaybackBootstrap;
  final bool schedulePlaybackBootstrap;
  final InteractiveInkFeatureFactory? splashFactory;
  final VoidCallback? onBootstrapOverlayDismissed;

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
    // Media info is ready before the dialog opens (desktop and mobile).
    ref.listen(mediaInfoPrefetchProvider, (_, _) {});
    if (isDesktopRuntime) {
      // Keep history recording from launch, not from the first Back press.
      ref.listen(navigationHistoryProvider, (_, _) {});
    }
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
    final themeAnimationDuration =
        colorStyle != NavisColorStyle.neutral &&
            ref.watch(dynamicAlbumColorEnabledProvider)
        ? const Duration(milliseconds: 250)
        : kThemeAnimationDuration;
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
        if (isDesktopRuntime) {
          content = DesktopPresentationHost(child: content);
        }
        content = NavisDensityScope(
          density: density,
          keepTitleVersion: keepTitleVersion,
          child: content,
        );
        if (widget.requirePlaybackBootstrap) {
          content = _AppBootstrapOverlay(
            onDismissed: widget.onBootstrapOverlayDismissed,
            child: content,
          );
        }
        // Flutter reads the navigation bar from the region under the bottom
        // edge; without one the bar falls back to the platform's black.
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: navisSystemBarStyle(brightness),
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
// Bootstrap splash overlay — shown on app start while the audio engine
// initialises.  Rendered on top of the fully-themed MaterialApp.router so it
// inherits the user's chosen theme automatically.
// ---------------------------------------------------------------------------

/// The destructive action the recovery screen is asking about. It asks in
/// place: the screen lies above the router's Navigator, so no dialog can open.
enum _RecoveryQuestion { resetCache, wipe }

class _AppBootstrapOverlay extends ConsumerStatefulWidget {
  const new({required this.child, this.onDismissed});

  final Widget child;
  final VoidCallback? onDismissed;

  @override
  ConsumerState<_AppBootstrapOverlay> createState() =>
      _AppBootstrapOverlayState();
}

class _AppBootstrapOverlayState extends ConsumerState<_AppBootstrapOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _ringController;
  late final AnimationController _exitController;
  late final Animation<double> _ringFill;
  late final Animation<double> _exit;

  bool _overlayDismissed = false;
  bool _completionTriggered = false;
  Timer? _recoveryTimer;
  bool _recoveryAvailable = false;
  bool _allowRouterWhilePlaybackUnavailable = false;
  bool _isRecovering = false;
  String? _recoveryError;
  bool _detailsCopied = false;
  _RecoveryQuestion? _question;
  final _cancelFocus = FocusNode();
  final _errorKey = GlobalKey();
  final _coverFocus = FocusScopeNode();
  final _appFocus = FocusScopeNode();
  bool _appExcluded = false;
  bool _holdPresses = false;
  Timer? _holdTimer;

  @override
  void initState() {
    super.initState();
    _ringController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _exitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
    );
    _ringFill = CurvedAnimation(
      parent: _ringController,
      curve: Curves.easeOutCubic,
    );
    _exit = CurvedAnimation(parent: _exitController, curve: Curves.easeInCubic);
    _exitController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _overlayDismissed = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onDismissed?.call();
        });
      }
    });
    _recoveryTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && !_overlayDismissed && !_completionTriggered) {
        setState(() => _recoveryAvailable = true);
        _focusAfterFrame(_coverFocus);
      }
    });
  }

  @override
  void dispose() {
    _ringController.dispose();
    _exitController.dispose();
    _recoveryTimer?.cancel();
    _holdTimer?.cancel();
    _cancelFocus.dispose();
    _coverFocus.dispose();
    _appFocus.dispose();
    super.dispose();
  }

  void _focusAfterFrame(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) node.requestFocus();
    });
  }

  void _onBootstrapReady() {
    // Not during an action, and not before its failure was answered.
    if (_completionTriggered || _isRecovering || _recoveryError != null) return;
    _completionTriggered = true;
    _recoveryTimer?.cancel();
    unawaited(
      _ringController.forward().then<void>((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 260));
        if (mounted) _exitController.forward();
      }),
    );
  }

  Future<void> _runRecovery(
    Future<void> Function(PlaybackRecoveryService service) action,
  ) async {
    // Not while the screen is leaving either: a failure could not be shown.
    if (_isRecovering || _completionTriggered) {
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
          if (shown != null) Scrollable.ensureVisible(shown);
        });
      }
    } finally {
      if (mounted) {
        _holdButtons();
        setState(() => _isRecovering = false);
      }
    }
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

  void _ask(_RecoveryQuestion question) {
    _holdButtons();
    setState(() => _question = question);
    // Never the destructive button, so a held Enter cannot confirm.
    _cancelFocus.requestFocus();
  }

  void _confirmQuestion() {
    final question = _question;
    // Playback got ready while the question was open: the screen is leaving.
    // After a failure it stays, so Confirm must work.
    if (question == null ||
        (_recoveryError == null &&
            ref.read(audioBootstrapControllerProvider).status ==
                AudioBootstrapStatus.ready)) {
      return;
    }
    setState(() => _question = null);
    switch (question) {
      case _RecoveryQuestion.resetCache:
        unawaited(
          _runThenReveal((service) => service.resetLibraryCacheAndRetry()),
        );
      case _RecoveryQuestion.wipe:
        unawaited(_signOut(wipeLocalData: true));
    }
  }

  Future<void> _signOut({required bool wipeLocalData}) {
    return _runThenReveal(
      (service) => service.signOut(wipeLocalData: wipeLocalData),
    );
  }

  /// Runs an action that ends on a page of its own, then uncovers the router.
  Future<void> _runThenReveal(
    Future<void> Function(PlaybackRecoveryService service) action,
  ) {
    return _runRecovery((service) async {
      await action(service);
      if (mounted) {
        setState(() => _allowRouterWhilePlaybackUnavailable = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final covering =
        !_overlayDismissed && !_allowRouterWhilePlaybackUnavailable;
    // The covered app takes no keys once there are buttons to press. Before
    // that it keeps its own focus, as on any start.
    final exclude = covering && _recoveryAvailable;
    if (_appExcluded && !exclude) _focusAfterFrame(_appFocus);
    _appExcluded = exclude;
    // The app keeps one place in the tree.
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ExcludeFocus(
          excluding: exclude,
          child: FocusScope(node: _appFocus, child: widget.child),
        ),
        if (covering) FocusScope(node: _coverFocus, child: _buildSplash()),
      ],
    );
  }

  Widget _buildSplash() {
    final bootstrap = ref.watch(audioBootstrapControllerProvider);
    final serverConfig = ref.watch(serverConfigStateProvider);
    final hasAuthenticatedSession =
        !(serverConfig.hasValue && serverConfig.value == null);

    if (bootstrap.status == AudioBootstrapStatus.ready) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onBootstrapReady();
      });
    }

    return AnimatedBuilder(
      animation: Listenable.merge([_ringFill, _exit]),
      builder: (context, _) => _BootstrapSplashScreen(
        ringFill: _ringFill.value,
        isRingCompleting: _completionTriggered,
        exitProgress: _exit.value,
        showRecovery: _recoveryAvailable,
        hasAuthenticatedSession: hasAuthenticatedSession,
        isRecovering: _isRecovering,
        recoveryError: _recoveryError,
        errorKey: _errorKey,
        question: _question,
        cancelFocus: _cancelFocus,
        onConfirm: _confirmQuestion,
        onCancel: () {
          _holdButtons();
          setState(() => _question = null);
        },
        holdPresses: _holdPresses,
        onHeldPress: _holdButtons,
        onContinueToSignIn: () {
          _recoveryTimer?.cancel();
          setState(() => _allowRouterWhilePlaybackUnavailable = true);
        },
        onRestart: () => _runRecovery((service) => service.restartNavis()),
        onCopyDetails: () => _runRecovery((service) async {
          await service.copyDetails();
          if (mounted) setState(() => _detailsCopied = true);
        }),
        detailsCopied: _detailsCopied,
        onResetCache: () => _ask(_RecoveryQuestion.resetCache),
        onSignOutKeepData: () => _signOut(wipeLocalData: false),
        onSignOutWipeData: () => _ask(_RecoveryQuestion.wipe),
      ),
    );
  }
}

class _BootstrapSplashScreen extends StatelessWidget {
  const new({
    required this.ringFill,
    required this.isRingCompleting,
    required this.exitProgress,
    required this.showRecovery,
    required this.hasAuthenticatedSession,
    required this.isRecovering,
    required this.recoveryError,
    required this.errorKey,
    required this.question,
    required this.cancelFocus,
    required this.onConfirm,
    required this.onCancel,
    required this.holdPresses,
    required this.onHeldPress,
    required this.onContinueToSignIn,
    required this.onResetCache,
    required this.onRestart,
    required this.onCopyDetails,
    required this.detailsCopied,
    required this.onSignOutKeepData,
    required this.onSignOutWipeData,
  });

  // 0.0–1.0 value for the determinate ring once completion is triggered.
  final double ringFill;

  // True once the bootstrap has completed and the ring is filling.
  final bool isRingCompleting;

  // 0.0 = fully visible, 1.0 = fully gone (exit animation).
  final double exitProgress;
  final bool showRecovery;
  final bool hasAuthenticatedSession;
  final bool isRecovering;
  final String? recoveryError;
  final Key errorKey;
  final _RecoveryQuestion? question;
  final FocusNode cancelFocus;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final bool holdPresses;
  final VoidCallback onHeldPress;
  final VoidCallback onContinueToSignIn;
  final VoidCallback onResetCache;
  final VoidCallback onRestart;
  final VoidCallback onCopyDetails;
  final bool detailsCopied;
  final VoidCallback onSignOutKeepData;
  final VoidCallback onSignOutWipeData;

  @override
  Widget build(BuildContext context) {
    final accentColors = NavisAccentColors.of(context);
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final bgColor = theme.scaffoldBackgroundColor;
    final (questionTitle, questionBody, questionAction) = switch (question) {
      null => (null, null, null),
      _RecoveryQuestion.resetCache => (
        l10n.playbackRecoveryResetConfirmTitle,
        l10n.playbackRecoveryResetConfirmBody,
        l10n.playbackRecoveryResetConfirmAction,
      ),
      _RecoveryQuestion.wipe => (
        l10n.playbackRecoveryWipeConfirmTitle,
        withKeptFilesNote(context, l10n.playbackRecoveryWipeConfirmBody),
        l10n.playbackRecoveryWipeConfirmAction,
      ),
    };
    final screenSize = MediaQuery.sizeOf(context);

    final logoSize = screenSize.width >= 1200 ? 80.0 : 120.0;
    final strokeWidth = (logoSize * 0.055).clamp(2.2, 5.2);
    final ringColor = accentColors.brand;
    final ringTrackColor = accentColors.brandTrack;
    // Exit animation — logo lifts upward and fades out.
    final opacity = (1.0 - exitProgress).clamp(0.0, 1.0);
    final translateY = -screenSize.height * 0.35 * exitProgress;
    final scale = 1.0 - 0.15 * exitProgress;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // Solid background that fades away.
        Opacity(
          opacity: opacity,
          child: ColoredBox(color: bgColor),
        ),
        // Logo + ring that lifts toward the top while fading.
        Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, translateY),
            child: Transform.scale(
              scale: scale,
              child: Center(
                child: SingleChildScrollView(
                  // A question opens at its title, not where the list was.
                  key: ValueKey(question),
                  padding: MediaQuery.paddingOf(context),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Stack(
                        alignment: Alignment.center,
                        children: <Widget>[
                          SizedBox.square(
                            dimension: logoSize,
                            child: Padding(
                              padding: EdgeInsets.all(strokeWidth / 2),
                              child: CircularProgressIndicator(
                                value: isRingCompleting
                                    ? ringFill.clamp(0.0, 1.0)
                                    : null,
                                strokeWidth: strokeWidth,
                                color: ringColor,
                                backgroundColor: ringTrackColor,
                              ),
                            ),
                          ),
                          NavisIcon(
                            key: const ValueKey<String>('bootstrap-logo'),
                            size: logoSize,
                            tintWithAccent: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        // Long lines stay readable on a wide window.
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          // No Material up here to give plain text a style.
                          child: DefaultTextStyle(
                            style: theme.textTheme.bodyMedium!,
                            textAlign: TextAlign.center,
                            child: Column(
                              children: <Widget>[
                                Text(
                                  questionTitle ??
                                      (showRecovery
                                          ? l10n.playbackBootstrapRecoveryTitle
                                          : l10n.playbackBootstrapLoadingTitle),
                                  style: theme.textTheme.titleLarge,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  questionBody ??
                                      (showRecovery
                                          ? l10n.playbackBootstrapRecoverySubtitle
                                          : l10n.playbackBootstrapLoadingSubtitle),
                                ),
                                if (showRecovery) ...<Widget>[
                                  const SizedBox(height: 20),
                                  Listener(
                                    onPointerDown: holdPresses
                                        ? (_) => onHeldPress()
                                        : null,
                                    child: AbsorbPointer(
                                      absorbing: holdPresses,
                                      child: Column(
                                        children: <Widget>[
                                          if (questionAction !=
                                              null) ...<Widget>[
                                            FilledButton(
                                              key: const ValueKey<String>(
                                                'startup-question-confirm',
                                              ),
                                              style: FilledButton.styleFrom(
                                                backgroundColor:
                                                    theme.colorScheme.error,
                                                foregroundColor:
                                                    theme.colorScheme.onError,
                                              ),
                                              onPressed: onConfirm,
                                              child: Text(
                                                questionAction,
                                                textAlign: TextAlign.center,
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            TextButton(
                                              key: const ValueKey<String>(
                                                'startup-question-cancel',
                                              ),
                                              focusNode: cancelFocus,
                                              onPressed: onCancel,
                                              child: Text(
                                                l10n.cancelAction,
                                                textAlign: TextAlign.center,
                                              ),
                                            ),
                                          ] else ...<Widget>[
                                            if (!isRecovering) ...<Widget>[
                                              FilledButton(
                                                onPressed: onRestart,
                                                child: Text(
                                                  Theme.of(context).platform ==
                                                          TargetPlatform.android
                                                      ? AppLocalizations.of(
                                                          context,
                                                        )!.playbackRecoveryRestart
                                                      : AppLocalizations.of(
                                                          context,
                                                        )!.playbackRecoveryRetry,
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                              TextButton(
                                                onPressed: onCopyDetails,
                                                child: Text(
                                                  AppLocalizations.of(context)!
                                                      .startupCopyDetails,
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                              if (detailsCopied)
                                                Text(
                                                  AppLocalizations.of(context)!
                                                      .startupDetailsCopied,
                                                ),
                                            ],
                                            if (isRecovering)
                                              const CircularProgressIndicator()
                                            else if (hasAuthenticatedSession) ...<
                                              Widget
                                            >[
                                              const SizedBox(height: 8),
                                              OutlinedButton(
                                                onPressed: onResetCache,
                                                child: Text(
                                                  AppLocalizations.of(
                                                    context,
                                                  )!.playbackRecoveryResetCache,
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                              const SizedBox(height: 8),
                                              TextButton(
                                                onPressed: onSignOutKeepData,
                                                child: Text(
                                                  AppLocalizations.of(
                                                    context,
                                                  )!.serverSettingsSignOutKeepData,
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                              TextButton(
                                                onPressed: onSignOutWipeData,
                                                child: Text(
                                                  AppLocalizations.of(
                                                    context,
                                                  )!.serverSettingsSignOutWipeData,
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                            ] else
                                              FilledButton(
                                                onPressed: onContinueToSignIn,
                                                child: Text(
                                                  AppLocalizations.of(
                                                    context,
                                                  )!.playbackBootstrapContinueToSignIn,
                                                  textAlign: TextAlign.center,
                                                ),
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
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error,
                                          ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ],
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
          ),
        ),
      ],
    );
  }
}
