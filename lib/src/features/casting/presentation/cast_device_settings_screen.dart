import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_tokens.dart';

const _volumeSteps = <int>[2, 5, 10];

final _deviceSettingsProvider = FutureProvider.autoDispose
    .family<CastDeviceSettings, String>(
      (ref, deviceId) =>
          ref.read(castDeviceSettingsStoreProvider).read(deviceId),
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

  /// Server-level key state; the active server's account scope is its id.
  late final String? _serverId = ref.read(integrationAccountScopeProvider);
  CastApiKeyState _keyState = CastApiKeyState.unsupported;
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
        .listen((s) => setState(() => _keyState = s));
    _keyState = keys.stateFor(serverId);
  }

  @override
  void dispose() {
    unawaited(_keySub?.cancel());
    super.dispose();
  }

  Future<void> _save(CastDeviceSettings next) async {
    final previous = _settings;
    setState(() {
      _settings = next;
      _saveFailed = false;
    });
    try {
      await ref.read(castDeviceSettingsStoreProvider).write(next);
    } on Object {
      if (!mounted) return;
      setState(() {
        _settings = previous;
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
  }) => CastDeviceSettings(
    deviceId: s.deviceId,
    gapless: gapless ?? s.gapless,
    enabledFlagIds: enabledFlagIds ?? s.enabledFlagIds,
    volumeStep: volumeStep ?? s.volumeStep,
    streamMode: streamMode ?? s.streamMode,
    supportsSetNext: s.supportsSetNext,
    availableFlags: s.availableFlags,
  );

  String? _deviceName() {
    final session = ref.watch(castSessionProvider);
    if (session.device?.id == widget.deviceId) return session.device!.name;
    for (final d in ref.watch(castDiscoveryProvider).devices) {
      if (d.id == widget.deviceId) return d.name;
    }
    return null;
  }

  String _serverLabel() {
    final config = ref.watch(serverConfigStateProvider).asData?.value;
    if (config == null) return '';
    final name = config.name;
    if (name != null && name.isNotEmpty) return name;
    return Uri.tryParse(config.url)?.host ?? config.url;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final async = ref.watch(_deviceSettingsProvider(widget.deviceId));
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final name = _deviceName() ?? widget.deviceId;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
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
            Text(l10n.castDeviceSettings),
            Text(
              name,
              key: const ValueKey<String>('castDeviceSettingsDeviceName'),
              style: textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      body: AsyncBody<CastDeviceSettings>(
        value: async,
        data: (loaded) => _form(context, l10n, _settings ??= loaded),
        errorTitle: l10n.castDeviceSettingsLoadError,
        onRetry: () => ref.invalidate(_deviceSettingsProvider(widget.deviceId)),
      ),
    );
  }

  Widget _form(
    BuildContext context,
    AppLocalizations l10n,
    CastDeviceSettings s,
  ) {
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final gaplessSupported = s.supportsSetNext != false;
    final keyUnsupported = _keyState == CastApiKeyState.unsupported;
    final description = switch (s.streamMode) {
      CastStreamMode.proxy => l10n.castStreamModeProxyDescription,
      CastStreamMode.directApiKey => l10n.castStreamModeDirectApiKeyDescription,
      CastStreamMode.directToken => l10n.castStreamModeDirectTokenDescription,
    };
    Widget header(String title) => NavisSectionHeader(
      title: title,
      compact: true,
      maxLines: null,
      padding: const EdgeInsetsDirectional.only(
        top: NavisSpace.xl,
        bottom: NavisSpace.xs,
      ),
    );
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
        style: SegmentedButton.styleFrom(
          minimumSize: const Size(0, kMinInteractiveDimension),
        ),
        segments: segments,
        selected: <T>{selected},
        onSelectionChanged: (selection) {
          if (selection.isNotEmpty) onChanged(selection.first);
        },
      ),
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            desktopMode ? NavisSpace.xl : NavisSpace.md,
            desktopMode ? NavisSpace.xl : NavisSpace.md,
            desktopMode ? NavisSpace.xl : NavisSpace.md,
            NavisSpace.md,
          ),
          children: [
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
                  // The contract carries a label key with no catalog behind
                  // it yet (Dart cannot look up a getter by name), so the
                  // key is shown as-is until flags define real strings.
                  title: Text(flag.labelKey),
                ),
            ],
            header(l10n.castVolumeStepTitle),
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
            header(l10n.castStreamModeTitle),
            segmented<CastStreamMode>(
              key: const ValueKey<String>('castStreamMode'),
              label: l10n.castStreamModeTitle,
              segments: [
                ButtonSegment<CastStreamMode>(
                  value: CastStreamMode.proxy,
                  label: _modeLabel(l10n.castStreamModeProxy),
                ),
                ButtonSegment<CastStreamMode>(
                  value: CastStreamMode.directApiKey,
                  enabled: !keyUnsupported,
                  label: _modeLabel(l10n.castStreamModeDirectApiKey),
                ),
                ButtonSegment<CastStreamMode>(
                  value: CastStreamMode.directToken,
                  label: _modeLabel(l10n.castStreamModeDirectToken),
                ),
              ],
              selected: s.streamMode,
              onChanged: (v) => unawaited(_save(_copy(s, streamMode: v))),
            ),
            Padding(
              padding: const EdgeInsets.only(top: NavisSpace.sm),
              child: Text(
                description,
                key: const ValueKey<String>('castStreamModeDescription'),
                style: textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            if (keyUnsupported)
              _note(textTheme, scheme, l10n.castApiKeyUnsupported)
            else if (s.streamMode == CastStreamMode.directApiKey) ...[
              header(l10n.castApiKeyHeader),
              _ApiKeySection(
                serverId: _serverId!,
                serverLabel: _serverLabel(),
                state: _keyState,
              ),
            ],
            if (_saveFailed)
              Padding(
                padding: const EdgeInsets.only(top: NavisSpace.md),
                child: Text(
                  l10n.castDeviceSettingsSaveError,
                  key: const ValueKey<String>('castDeviceSettingsSaveError'),
                  style: textTheme.bodyMedium?.copyWith(color: scheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _modeLabel(String text) =>
      Text(text, maxLines: 2, textAlign: TextAlign.center);

  Widget _note(TextTheme textTheme, ColorScheme scheme, String text) => Padding(
    padding: const EdgeInsets.only(top: NavisSpace.sm),
    child: Text(
      text,
      key: const ValueKey<String>('castApiKeyUnsupported'),
      style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
  );
}

class _ApiKeySection extends ConsumerStatefulWidget {
  const new({
    required this.serverId,
    required this.serverLabel,
    required this.state,
  });

  final String serverId;
  final String serverLabel;
  final CastApiKeyState state;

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

  Future<void> _run(
    Future<void> Function(CastApiKeyController c) action,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await action(ref.read(castApiKeyControllerProvider));
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
    if (mounted) setState(() => _busy = false);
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
    final text = _key.text.trim();
    if (text.isEmpty) {
      setState(
        () => _fieldError = AppLocalizations.of(context)!.castApiKeyEmpty,
      );
      return;
    }
    await _run((c) => c.pasteKey(widget.serverId, text));
    if (mounted && !_failed) _key.clear();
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
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.tonal(
            key: const ValueKey<String>('castApiKeyCreate'),
            onPressed: _busy
                ? null
                : () => unawaited(
                    _run((c) => c.createNavisCastKey(widget.serverId)),
                  ),
            child: Text(l10n.castApiKeyCreate),
          ),
        ),
        const SizedBox(height: NavisSpace.sm),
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
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  if (_fieldError != null) setState(() => _fieldError = null);
                },
                onSubmitted: (_) => unawaited(_save()),
                decoration: InputDecoration(
                  labelText: l10n.castApiKeyPasteLabel,
                  errorText: _fieldError,
                ),
              ),
            ),
            const SizedBox(width: NavisSpace.xs),
            Padding(
              padding: const EdgeInsets.only(top: NavisSpace.xs),
              child: FilledButton(
                key: const ValueKey<String>('castApiKeySave'),
                onPressed: _busy ? null : () => unawaited(_save()),
                child: Text(l10n.castApiKeySave),
              ),
            ),
          ],
        ),
      ],
      if (_failed)
        Padding(
          padding: const EdgeInsets.only(top: NavisSpace.sm),
          child: Text(
            l10n.castApiKeyError,
            key: const ValueKey<String>('castApiKeyError'),
            style: textTheme.bodyMedium?.copyWith(color: scheme.error),
          ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}
