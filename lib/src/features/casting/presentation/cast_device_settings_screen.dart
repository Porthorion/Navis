import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/common_widgets/status_card.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_notices.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/routing/offline_glyph.dart';

const _volumeSteps = <int>[2, 5, 10];

/// Compatibility flag ids are frozen, so each maps to a real title and
/// subtitle. An unknown id (a newer receiver) falls back to its raw text.
(String, String?) _flagLabels(AppLocalizations l10n, String id) {
  switch (id) {
    case 'poll_only':
      return (l10n.castFlagPollOnlyTitle, l10n.castFlagPollOnlySubtitle);
    case 'stop_before_load':
      return (
        l10n.castFlagStopBeforeLoadTitle,
        l10n.castFlagStopBeforeLoadSubtitle,
      );
    case 'plain_protocol_info':
      return (
        l10n.castFlagPlainProtocolInfoTitle,
        l10n.castFlagPlainProtocolInfoSubtitle,
      );
    case 'always_transcode_mp3':
      return (
        l10n.castFlagAlwaysTranscodeMp3Title,
        l10n.castFlagAlwaysTranscodeMp3Subtitle,
      );
    case 'no_volume':
      return (l10n.castFlagNoVolumeTitle, l10n.castFlagNoVolumeSubtitle);
    default:
      return (id, null);
  }
}

/// The live kind of [deviceId]: the session's device, then discovery. Callers
/// pass `ref.read` state, never a watch: a watch here would refetch and reset
/// the form whenever discovery updates.
CastDeviceKind? _liveDeviceKind(
  CastSessionState session,
  CastDiscoveryState discovery,
  String deviceId,
) {
  final active = session.device;
  if (active?.id == deviceId) return active?.kind;
  for (final d in discovery.devices) {
    if (d.id == deviceId) return d.kind;
    // A merged dual-protocol row keeps the other protocol in alt.
    if (d.alt?.id == deviceId) return d.alt!.kind;
  }
  return null;
}

final _deviceSettingsProvider = FutureProvider.autoDispose
    .family<CastDeviceSettings, String>(
      (ref, deviceId) => ref
          .read(castDeviceSettingsStoreProvider)
          .read(
            deviceId,
            kind: _liveDeviceKind(
              ref.read(castSessionProvider),
              ref.read(castDiscoveryProvider),
              deviceId,
            ),
          ),
    );

/// Per-device cast settings: gapless, compatibility flags, volume step,
/// stream mode and (for Direct (API Key)) the server's cast key.
class CastDeviceSettingsScreen extends ConsumerStatefulWidget {
  const new({required this.deviceId, super.key});

  final String deviceId;

  @override
  ConsumerState<CastDeviceSettingsScreen> createState() =>
      _CastDeviceSettingsScreenState();
}

class _CastDeviceSettingsScreenState
    extends ConsumerState<CastDeviceSettingsScreen> {
  CastDeviceSettings? _settings;
  bool _saveFailed = false;

  /// Writes run one after another; each writes the latest local state.
  Future<void> _writeChain = Future<void>.value();

  /// Server-level key state; the active server's account scope is its id.
  late final String? _serverId = ref.read(integrationAccountScopeProvider);
  CastApiKeyState _keyState = CastApiKeyState.unsupported;
  bool _keyStreamFailed = false;
  StreamSubscription<CastApiKeyState>? _keySub;

  @override
  void initState() {
    super.initState();
    final serverId = _serverId;
    if (serverId == null) return;
    final keys = ref.read(castApiKeyControllerProvider);
    // Subscribe before reading so no change slips between the two.
    _keySub = keys
        .changesFor(serverId)
        .listen(
          (s) => setState(() {
            _keyState = s;
            _keyStreamFailed = false;
          }),
          onError: (Object _) => setState(() => _keyStreamFailed = true),
        );
    _keyState = keys.stateFor(serverId);
  }

  @override
  void didUpdateWidget(CastDeviceSettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deviceId != widget.deviceId) {
      _settings = null;
      _saveFailed = false;
    }
  }

  @override
  void dispose() {
    unawaited(_keySub?.cancel());
    super.dispose();
  }

  Future<void> _save(CastDeviceSettings next) {
    setState(() {
      _settings = next;
      _saveFailed = false;
    });
    final store = ref.read(castDeviceSettingsStoreProvider);
    final deviceId = next.deviceId;
    return _writeChain = _writeChain.then((_) => _flush(store, deviceId));
  }

  /// Writes the latest local state; never throws, so the chain survives. On
  /// failure the screen shows what the store actually holds.
  Future<void> _flush(CastDeviceSettingsStore store, String deviceId) async {
    final latest = _settings;
    if (latest == null || latest.deviceId != deviceId) return;
    try {
      await store.write(latest);
    } on Object {
      CastDeviceSettings? actual;
      try {
        actual = await store.read(
          deviceId,
          kind: _liveDeviceKind(
            ref.read(castSessionProvider),
            ref.read(castDiscoveryProvider),
            deviceId,
          ),
        );
      } on Object {
        // ponytail: an unreadable store keeps the local state; the error shows.
      }
      if (!mounted || widget.deviceId != deviceId) return;
      setState(() {
        _settings = actual ?? _settings;
        _saveFailed = true;
      });
    }
  }

  CastDeviceSettings _copy(
    CastDeviceSettings s, {
    bool? gapless,
    Set<String>? enabledFlagIds,
    int? volumeStep,
    CastStreamMode? streamMode,
    CastAudioProcessing? audioProcessing,
  }) => CastDeviceSettings(
    deviceId: s.deviceId,
    gapless: gapless ?? s.gapless,
    enabledFlagIds: enabledFlagIds ?? s.enabledFlagIds,
    volumeStep: volumeStep ?? s.volumeStep,
    streamMode: streamMode ?? s.streamMode,
    supportsSetNext: s.supportsSetNext,
    availableFlags: s.availableFlags,
    audioProcessing: audioProcessing ?? s.audioProcessing,
  );

  /// The device from the session, then discovery, then the remembered list.
  CastDevice? _device() {
    final session = ref.watch(castSessionProvider);
    if (session.device?.id == widget.deviceId) return session.device;
    for (final d in ref.watch(castDiscoveryProvider).devices) {
      if (d.id == widget.deviceId) return d;
      // A merged dual-protocol row keeps the other protocol in alt.
      if (d.alt?.id == widget.deviceId) return d.alt;
    }
    for (final d
        in ref.watch(castKnownDevicesProvider).value ?? const <CastDevice>[]) {
      if (d.id == widget.deviceId) return d;
    }
    return null;
  }

  String _serverLabel() =>
      castServerLabel(ref.watch(serverConfigStateProvider).asData?.value) ?? '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final async = ref.watch(_deviceSettingsProvider(widget.deviceId));
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final device = _device();
    final name = device?.name;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
        automaticallyImplyLeading: !desktopMode,
        leading: desktopMode
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () =>
                    NavService.back(context, fallback: AppRoutes.settings),
              )
            : null,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.castDeviceSettings,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (name != null)
              Text(
                name,
                key: const ValueKey<String>('castDeviceSettingsDeviceName'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
      body: AsyncBody<CastDeviceSettings>(
        value: async,
        data: (loaded) => _form(
          context,
          l10n,
          _settings ??= loaded,
          sonos: device?.kind == CastDeviceKind.sonos,
          beta: device != null && castDeviceIsBeta(device),
        ),
        errorTitle: l10n.castDeviceSettingsLoadError,
        onRetry: () => ref.invalidate(_deviceSettingsProvider(widget.deviceId)),
      ),
    );
  }

  Widget _form(
    BuildContext context,
    AppLocalizations l10n,
    CastDeviceSettings s, {
    required bool sonos,
    required bool beta,
  }) {
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final gaplessSupported = s.supportsSetNext != false;
    final keyUnsupported = _keyState == CastApiKeyState.unsupported;
    // A stale token setting on Sonos falls back to the proxy.
    final mode = sonos && s.streamMode == CastStreamMode.directToken
        ? CastStreamMode.proxy
        : s.streamMode;
    final description = switch (mode) {
      CastStreamMode.proxy => l10n.castStreamModeProxyDescription,
      CastStreamMode.directApiKey => l10n.castStreamModeDirectApiKeyDescription,
      CastStreamMode.directToken => l10n.castStreamModeDirectTokenDescription,
    };
    // Flat ST1 headings: the large title style, the first one flush to the top.
    Widget header(String title, {bool first = false}) => NavisSectionHeader(
      title: title,
      maxLines: null,
      padding: EdgeInsetsDirectional.only(
        top: first ? 0 : NavisSpace.xl,
        bottom: NavisSpace.xs,
      ),
    );
    // Flutter clips every segment to a rectangle, so a selected middle segment
    // would sit as a hard block in a rounded track. Every segment keeps the
    // unselected track fill and the selected segment is drawn as an inset control-shaped pill
    // inside its label instead.
    final segmentTheme = Theme.of(context).segmentedButtonTheme.style;
    final themeFill = segmentTheme?.backgroundColor;
    final selectedFill = themeFill?.resolve({WidgetState.selected});
    final selectedInk = segmentTheme?.foregroundColor?.resolve({
      WidgetState.selected,
    });
    final controlShape = NavisShapeData.of(context).controlShape;
    Widget segmented<T>({
      required Key key,
      required String label,
      required List<ButtonSegment<T>> segments,
      required T selected,
      required ValueChanged<T> onChanged,
    }) => Semantics(
      container: true,
      label: label,
      child: SegmentedButton<T>(
        key: key,
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        style:
            SegmentedButton.styleFrom(
              minimumSize: const Size(0, kMinInteractiveDimension),
              padding: EdgeInsets.zero,
            ).copyWith(
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => themeFill?.resolve({
                  ...states.difference({WidgetState.selected}),
                }),
              ),
            ),
        segments: [
          for (final segment in segments)
            ButtonSegment<T>(
              value: segment.value,
              enabled: segment.enabled,
              tooltip: segment.tooltip,
              label: Padding(
                padding: const EdgeInsets.all(NavisSpace.xxs),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: controlShape,
                    color: segment.value == selected ? selectedFill : null,
                  ),
                  child: Container(
                    alignment: Alignment.center,
                    width: double.infinity,
                    constraints: const BoxConstraints(
                      minHeight: NavisSpace.xxl,
                    ),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        color: segment.value == selected ? selectedInk : null,
                      ),
                      child: segment.label!,
                    ),
                  ),
                ),
              ),
            ),
        ],
        selected: <T>{selected},
        onSelectionChanged: (selection) {
          if (selection.isNotEmpty) onChanged(selection.first);
        },
      ),
    );
    Widget modeRow(CastStreamMode value, String label, {bool enabled = true}) =>
        RadioListTile<CastStreamMode>(
          key: ValueKey<String>('castStreamMode-${value.name}'),
          contentPadding: EdgeInsets.zero,
          minTileHeight: 56,
          enabled: enabled,
          value: value,
          title: Text(label),
        );
    final edge = desktopMode ? NavisSpace.xl : NavisSpace.md;
    // The list has no side padding so the Sonos status card, which brings its
    // own 12 dp inset, lines up with the rows at [edge].
    final body = <Widget>[
      NavisSwitchListTile(
        key: const ValueKey<String>('castGaplessSwitch'),
        contentPadding: EdgeInsets.zero,
        value: gaplessSupported && s.gapless,
        onChanged: gaplessSupported
            ? (v) => unawaited(_save(_copy(s, gapless: v)))
            : null,
        title: Text(l10n.castGaplessTitle),
        subtitle: Text(
          gaplessSupported
              ? l10n.castGaplessSubtitle
              : l10n.castGaplessUnsupported,
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(
          top: NavisSpace.md,
          bottom: NavisSpace.sm,
        ),
        child: Text(l10n.castVolumeStepTitle, style: textTheme.bodyLarge),
      ),
      segmented<int>(
        key: const ValueKey<String>('castVolumeStep'),
        label: l10n.castVolumeStepTitle,
        segments: [
          for (final step in _volumeSteps)
            ButtonSegment<int>(
              value: step,
              label: Text(l10n.castVolumeStepOption(step), maxLines: 1),
            ),
        ],
        selected: _volumeSteps.contains(s.volumeStep) ? s.volumeStep : 5,
        onChanged: (v) => unawaited(_save(_copy(s, volumeStep: v))),
      ),
      header(l10n.castStreamingHeader),
      Semantics(
        container: true,
        label: l10n.castStreamModeTitle,
        child: RadioGroup<CastStreamMode>(
          key: const ValueKey<String>('castStreamMode'),
          // A disabled selected row would make the group unfocusable; show none
          // selected so Proxy stays reachable (nothing is written by rendering).
          groupValue: keyUnsupported && mode == CastStreamMode.directApiKey
              ? null
              : mode,
          onChanged: (v) {
            if (v != null) unawaited(_save(_copy(s, streamMode: v)));
          },
          child: Column(
            children: [
              modeRow(CastStreamMode.proxy, l10n.castStreamModeProxy),
              modeRow(
                CastStreamMode.directApiKey,
                l10n.castStreamModeDirectApiKey,
                enabled: !keyUnsupported,
              ),
              modeRow(
                CastStreamMode.directToken,
                l10n.castStreamModeDirectToken,
                enabled: !sonos,
              ),
            ],
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: NavisSpace.sm),
        child: Text(
          description,
          key: const ValueKey<String>('castStreamModeDescription'),
          style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ),
      if (sonos)
        _note(
          textTheme,
          scheme,
          l10n.castSonosTokenUnavailable,
          noteKey: 'castSonosTokenUnavailable',
        ),
      if (keyUnsupported)
        _note(textTheme, scheme, l10n.castApiKeyUnsupported)
      else if (s.streamMode == CastStreamMode.directApiKey) ...[
        header(l10n.castApiKeyHeader),
        _ApiKeySection(
          serverId: _serverId!,
          serverLabel: _serverLabel(),
          state: _keyState,
          streamFailed: _keyStreamFailed,
        ),
      ],
      if (s.availableFlags.isNotEmpty) ...[
        header(l10n.castCompatibilityHeader),
        for (final flag in s.availableFlags)
          NavisSwitchListTile(
            key: ValueKey<String>('castFlag-${flag.id}'),
            contentPadding: EdgeInsets.zero,
            value: s.enabledFlagIds.contains(flag.id),
            onChanged: (v) => unawaited(
              _save(
                _copy(
                  s,
                  enabledFlagIds: {
                    for (final id in s.enabledFlagIds)
                      if (id != flag.id) id,
                    if (v) flag.id,
                  },
                ),
              ),
            ),
            title: Text(_flagLabels(l10n, flag.id).$1),
            subtitle: switch (_flagLabels(l10n, flag.id).$2) {
              final text? => Text(text),
              _ => null,
            },
          ),
      ],
      if (mode == CastStreamMode.proxy) ...[
        header(l10n.castAudioProcessingTitle),
        segmented<CastAudioProcessing>(
          key: const ValueKey<String>('castAudioProcessing'),
          label: l10n.castAudioProcessingTitle,
          segments: [
            ButtonSegment<CastAudioProcessing>(
              value: CastAudioProcessing.auto,
              label: _modeLabel(l10n.castAudioProcessingAuto),
            ),
            ButtonSegment<CastAudioProcessing>(
              value: CastAudioProcessing.off,
              label: _modeLabel(l10n.castAudioProcessingOff),
            ),
          ],
          selected: s.audioProcessing,
          onChanged: (v) => unawaited(_save(_copy(s, audioProcessing: v))),
        ),
        _note(
          textTheme,
          scheme,
          l10n.castAudioProcessingDescription,
          noteKey: 'castAudioProcessingDescription',
        ),
      ],
      if (_saveFailed)
        Padding(
          padding: const EdgeInsets.only(top: NavisSpace.md),
          child: Semantics(
            liveRegion: true,
            child: Text(
              l10n.castDeviceSettingsSaveError,
              key: const ValueKey<String>('castDeviceSettingsSaveError'),
              style: textTheme.bodyMedium?.copyWith(color: scheme.error),
            ),
          ),
        ),
    ];
    // Playback heading first (flush), below the beta card when there is one.
    final first = header(l10n.castPlaybackHeader, first: !beta);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            padding: EdgeInsets.only(
              top: desktopMode ? NavisSpace.xl : NavisSpace.md,
              bottom: NavisSpace.md + dockInset,
            ),
            children: [
              if (beta)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: edge - 12),
                  child: StatusCard(
                    key: const ValueKey<String>('castBetaNote'),
                    glyph: const Icon(Icons.info_outline, size: 20),
                    title: l10n.castBetaNote,
                  ),
                ),
              for (final w in [first, ...body])
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: edge),
                  child: w,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeLabel(String text) =>
      Text(text, maxLines: 2, textAlign: TextAlign.center);

  Widget _note(
    TextTheme textTheme,
    ColorScheme scheme,
    String text, {
    String noteKey = 'castApiKeyUnsupported',
  }) => Padding(
    padding: const EdgeInsets.only(top: NavisSpace.sm),
    child: Text(
      text,
      key: ValueKey<String>(noteKey),
      style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
  );
}

class _ApiKeySection extends ConsumerStatefulWidget {
  const new({
    required this.serverId,
    required this.serverLabel,
    required this.state,
    required this.streamFailed,
  });

  final String serverId;
  final String serverLabel;
  final CastApiKeyState state;

  /// The controller's change stream reported an error.
  final bool streamFailed;

  @override
  ConsumerState<_ApiKeySection> createState() => _ApiKeySectionState();
}

class _ApiKeySectionState extends ConsumerState<_ApiKeySection> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _fieldError;
  bool _failed = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  /// Whether [action] completed without error.
  Future<bool> _run(
    Future<void> Function(CastApiKeyController c) action,
  ) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _failed = false;
    });
    var ok = false;
    try {
      await action(ref.read(castApiKeyControllerProvider));
      ok = true;
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
    if (mounted) setState(() => _busy = false);
    return ok;
  }

  Future<void> _remove() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.castApiKeyRemove,
      message: l10n.castApiKeyRemoveMessage,
      confirmLabel: l10n.castApiKeyRemove,
      destructive: true,
      confirmKey: const ValueKey<String>('castApiKeyRemoveConfirm'),
    );
    if (!confirmed || !mounted) return;
    await _run((c) => c.revokeKey(widget.serverId));
  }

  Future<void> _save() async {
    if (_busy) return;
    final text = _key.text.trim();
    if (text.isEmpty) {
      setState(
        () => _fieldError = AppLocalizations.of(context)!.castApiKeyEmpty,
      );
      return;
    }
    final ok = await _run((c) => c.pasteKey(widget.serverId, text));
    if (ok && mounted) _key.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final muted = textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final managed = widget.state == CastApiKeyState.navisManaged;
    // Read per build: the controller fills this in asynchronously before its
    // first state change, and every state change rebuilds this section.
    final canCreate = ref
        .read(castApiKeyControllerProvider)
        .canCreateNavisKey(widget.serverId);
    final showError = _failed || widget.streamFailed;
    final errorLine = Semantics(
      liveRegion: true,
      child: Text(
        l10n.castApiKeyError,
        key: const ValueKey<String>('castApiKeyError'),
        style: textTheme.bodyMedium?.copyWith(color: scheme.error),
      ),
    );
    final children = <Widget>[
      if (managed) ...[
        Text(l10n.castApiKeyManaged(widget.serverLabel), style: muted),
        const SizedBox(height: NavisSpace.xs),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            key: const ValueKey<String>('castApiKeyRemove'),
            onPressed: _busy ? null : () => unawaited(_remove()),
            child: Text(l10n.castApiKeyRemove),
          ),
        ),
      ] else ...[
        Text(
          widget.state == CastApiKeyState.rejected
              ? l10n.castApiKeyRejected
              : l10n.castApiKeyNeeded(widget.serverLabel),
          style: muted,
        ),
        const SizedBox(height: NavisSpace.sm),
        if (canCreate) ...[
          FilledButton.tonal(
            key: const ValueKey<String>('castApiKeyCreate'),
            onPressed: _busy
                ? null
                : () => unawaited(
                    _run((c) => c.createNavisCastKey(widget.serverId)),
                  ),
            child: Text(l10n.castApiKeyCreate),
          ),
          const SizedBox(height: NavisSpace.sm),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey<String>('castApiKeyField'),
                controller: _key,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                autofillHints: const <String>[],
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  if (_fieldError != null) setState(() => _fieldError = null);
                },
                onSubmitted: (_) => unawaited(_save()),
                decoration: InputDecoration(
                  labelText: l10n.castApiKeyPasteLabel,
                  errorText: _fieldError,
                  // A failed call reads under the field, like a field error.
                  error: _fieldError == null && showError ? errorLine : null,
                ),
              ),
            ),
            const SizedBox(width: NavisSpace.xs),
            // As tall as the field, which is 56 dp.
            FilledButton(
              key: const ValueKey<String>('castApiKeySave'),
              style: FilledButton.styleFrom(minimumSize: const Size(64, 56)),
              onPressed: _busy ? null : () => unawaited(_save()),
              child: Text(l10n.castApiKeySave),
            ),
          ],
        ),
      ],
      if (managed && showError)
        Padding(
          padding: const EdgeInsets.only(top: NavisSpace.sm),
          child: errorLine,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}
