import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/common_widgets/quick_panel.dart';
import 'package:navis/src/common_widgets/status_card.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_aware_volume_slider.dart';
import 'package:navis/src/features/settings/data/battery_optimization_service.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the device picker: a sheet on touch, a popover anchored to the cast
/// button on desktop. Discovery runs only while it is open.
Future<void> showCastDevicePicker(
  BuildContext anchorContext,
  WidgetRef ref,
) async {
  final controller = ref.read(castControllerProvider);
  final l10n = AppLocalizations.of(anchorContext)!;
  unawaited(controller.startDiscovery());
  // A block card's Add asks the footer's address field to open.
  final addRequest = ValueNotifier<int>(0);
  try {
    await showQuickPanel(
      anchorContext,
      panelKey: const ValueKey<String>('castDevicePicker'),
      title: l10n.castPickerSheetTitle,
      width: 380,
      bodyBuilder: (_) => _PickerBody(addRequest: addRequest),
      footerBuilder: (_) => _ManualAddFooter(addRequest: addRequest),
    );
  } finally {
    addRequest.dispose();
    unawaited(controller.stopDiscovery());
  }
}

/// Android's Wi-Fi settings; iOS has no public equivalent, so no block card
/// offers it there.
Future<void> _openWifiSettings() async {
  try {
    await powerChannel.invokeMethod<void>('openWifiSettings');
  } on Object catch (error) {
    AppLogger.debug('Wi-Fi settings did not open: $error');
  }
}

/// Navis's page in the iOS Settings app, where Local Network is switched on.
Future<void> _openAppSettings() async {
  try {
    await launchUrl(Uri.parse('app-settings:'));
  } on Object catch (error) {
    AppLogger.debug('App settings did not open: $error');
  }
}

String _kindLabel(AppLocalizations l10n, CastDeviceKind kind) => switch (kind) {
  CastDeviceKind.upnp => l10n.castDeviceKindUpnp,
  CastDeviceKind.cast => l10n.castDeviceKindCast,
  CastDeviceKind.sonos => l10n.castDeviceKindSonos,
};

/// A receiver's kind icon on a round tile; tinted with the accent for the
/// device being cast to.
class _KindBadge extends StatelessWidget {
  const new(this.icon, {this.size = 40, this.active = false});

  final IconData icon;
  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: active
            ? colors.primary.withValues(alpha: 0.2)
            : colors.surfaceContainerHighest,
      ),
      child: SizedBox.square(
        dimension: size,
        child: Icon(
          icon,
          size: size / 2,
          color: active ? colors.primary : colors.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _PickerBody extends ConsumerStatefulWidget {
  const new({required this.addRequest});

  /// Bumped to ask the footer to open its address field.
  final ValueNotifier<int> addRequest;

  @override
  ConsumerState<_PickerBody> createState() => _PickerBodyState();
}

class _PickerBodyState extends ConsumerState<_PickerBody> {
  /// A connect started from this picker is pending; only it closes the picker,
  /// so a reconnecting-to-casting recovery never does.
  bool _connectStarted = false;

  /// Rooms whose Add or Remove was tapped, each with its safety timer; the
  /// button stays disabled until that room's membership changes.
  final _pending = <String, Timer>{};

  /// The last refused join or leave, shown until the next tap or 6 s pass.
  String? _groupError;
  Timer? _groupErrorTimer;

  @override
  void dispose() {
    _groupErrorTimer?.cancel();
    for (final timer in _pending.values) {
      timer.cancel();
    }
    super.dispose();
  }

  Future<void> _act(
    String id,
    String failed,
    Future<void> Function(String) action,
  ) async {
    setState(() {
      _pending.remove(id)?.cancel();
      _groupErrorTimer?.cancel();
      _groupError = null;
      // ponytail: 10 s safety re-enable; S5b tunes against real join latency
      _pending[id] = Timer(const Duration(seconds: 10), () {
        if (mounted) setState(() => _pending.remove(id));
      });
    });
    try {
      await action(id);
    } on Object {
      // The receiver refused (S1 into S2, group changing, fault): say so
      // here, because the controller emits no notice for join/leave.
      if (!mounted) return;
      setState(() {
        _pending.remove(id)?.cancel();
        _groupError = failed;
        _groupErrorTimer?.cancel();
        _groupErrorTimer = Timer(const Duration(seconds: 6), () {
          if (mounted) setState(() => _groupError = null);
        });
      });
    }
  }

  Future<void> _connect(String deviceId) async {
    _connectStarted = true;
    try {
      await ref.read(castControllerProvider).connect(deviceId);
    } on Object {
      // The controller reports failures through session state and notices; an
      // unknown device just leaves the row tappable.
      _connectStarted = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final session = ref.watch(castSessionProvider);
    final discovery = ref.watch(castDiscoveryProvider);
    ref.listen(castSessionProvider, (previous, next) {
      if (_pending.isNotEmpty) {
        final before = {
          for (final m in previous?.members ?? const []) m.deviceId,
        };
        final after = {for (final m in next.members) m.deviceId};
        // Only the rooms that actually joined or left are spent.
        final landed = next.status == CastStatus.casting
            ? before.difference(after).union(after.difference(before))
            : _pending.keys.toSet();
        if (landed.any(_pending.containsKey)) {
          setState(() {
            for (final id in landed) {
              _pending.remove(id)?.cancel();
            }
          });
        }
      }
      if (!_connectStarted) return;
      if (next.status == CastStatus.casting) {
        _connectStarted = false;
        Navigator.of(context).pop();
      } else if (next.status == CastStatus.idle) {
        _connectStarted = false;
      }
    });
    final casting = session.status == CastStatus.casting;
    final devices = [
      for (final d in discovery.devices)
        if (!casting ||
            (!(session.device != null && d.matches(session.device!.id)) &&
                !session.members.any((m) => m.deviceId == d.id)))
          d,
    ];
    final controller = ref.read(castControllerProvider);
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    // The Settings link is `app-settings:`, which only iOS opens.
    final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    // Glyph, message, action label and action of the block card.
    final block = switch (discovery.block) {
      CastDiscoveryBlock.noWifi => (
        Icons.wifi_off,
        l10n.castBlockNoWifi,
        android ? l10n.navSettings : null,
        () => unawaited(_openWifiSettings()),
      ),
      CastDiscoveryBlock.localNetworkDenied => (
        Icons.shield_outlined,
        l10n.castBlockLocalNetworkDenied,
        ios ? l10n.navSettings : null,
        () => unawaited(_openAppSettings()),
      ),
      CastDiscoveryBlock.multicastUnavailable => (
        Icons.info_outline,
        l10n.castBlockMulticastUnavailable,
        l10n.castAddByAddress,
        () => widget.addRequest.value++,
      ),
      CastDiscoveryBlock.none => null,
    };
    final busy = session.status != CastStatus.idle && !casting;
    final connectingNow =
        session.status == CastStatus.connecting ||
        session.status == CastStatus.reconnecting;
    final textTheme = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    Widget empty(List<Widget> children) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(children: children),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (casting)
          _CastingHeader(
            session: session,
            pending: _pending.keys,
            onLeave: (id, name) => unawaited(
              _act(id, l10n.castLeaveGroupFailed(name), controller.leaveGroup),
            ),
          ),
        if (casting && _groupError != null)
          Semantics(
            key: const ValueKey<String>('castGroupError'),
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _groupError!,
                style: textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          ),
        if (discovery.scanning && block == null)
          const LinearProgressIndicator(
            key: ValueKey<String>('castScanningIndicator'),
            minHeight: 2,
          ),
        if (casting)
          ListTile(
            key: const ValueKey<String>('castThisPhone'),
            leading: const _KindBadge(Icons.smartphone),
            title: Text(l10n.castThisPhone),
            subtitle: Text(l10n.castThisPhoneSubtitle),
            onTap: () {
              unawaited(controller.disconnect());
              Navigator.of(context).pop();
            },
          ),
        if (block != null)
          StatusCard(
            glyph: Icon(block.$1),
            title: block.$2,
            // A footer, not the trailing action: that one squeezes the title
            // at large text scales.
            footer: block.$3 == null
                ? null
                : Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: const ValueKey<String>('castBlockAction'),
                      onPressed: block.$4,
                      child: Text(block.$3!),
                    ),
                  ),
          )
        else if (devices.isNotEmpty)
          for (final device in devices)
            _DeviceRow(
              device: device,
              groupedWith: _groupedWith(device, discovery.devices),
              connecting:
                  connectingNow &&
                  session.device != null &&
                  device.matches(session.device!.id),
              enabled: !busy,
              onTap: () => unawaited(_connect(device.id)),
              // Another room can join the group being cast to.
              joinable:
                  casting &&
                  session.capabilities.groups &&
                  device.kind == CastDeviceKind.sonos &&
                  device.issue == null,
              onJoin: _pending.containsKey(device.id)
                  ? null
                  : () => unawaited(
                      _act(
                        device.id,
                        l10n.castJoinGroupFailed(device.name),
                        controller.joinGroup,
                      ),
                    ),
            )
        else if (!casting && discovery.scanning)
          empty([
            Text(
              l10n.castLookingForDevices,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(color: muted),
            ),
          ])
        else if (!casting)
          empty([
            const _KindBadge(Icons.cast, size: 56),
            const SizedBox(height: 12),
            Text(l10n.castNoDevicesFound, style: textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              l10n.castNoDevicesHint,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              key: const ValueKey<String>('castSearchAgain'),
              onPressed: () =>
                  unawaited(ref.read(castControllerProvider).startDiscovery()),
              icon: const Icon(Icons.refresh),
              label: Text(l10n.castSearchAgain),
            ),
          ]),
      ],
    );
  }
}

/// The other rooms of a Sonos room's group that discovery still knows, in
/// group order; ids discovery lost are skipped.
List<String> _groupedWith(CastDevice device, List<CastDevice> all) => [
  for (final id in device.group?.memberIds ?? const <String>[])
    if (id != device.id)
      for (final d in all)
        if (d.id == id) d.name,
];

class _CastingHeader extends ConsumerWidget {
  const new({
    required this.session,
    required this.pending,
    required this.onLeave,
  });

  final CastSessionState session;
  final Iterable<String> pending;
  final void Function(String id, String name) onLeave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    // S5a: the receiver reports rooms and per-room volume before join/leave
    // (groups) lands, so the rows follow the members, not that capability.
    final grouped = session.members.length > 1;
    final device = session.device;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MiniDockCard(
        radius: NavisShapeData.of(context).control,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _KindBadge(
                    device == null
                        ? Icons.cast_connected
                        : castDeviceIcon(device),
                    size: 48,
                    active: true,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.castPlayingOn(
                            ref.watch(castActiveDeviceNameProvider) ??
                                device?.name ??
                                '',
                          ),
                          style: theme.textTheme.titleSmall,
                        ),
                        if (device != null)
                          Text(
                            [
                              _kindLabel(l10n, device.kind),
                              if (device.manual) l10n.castDeviceAddedManually,
                            ].join(' · '),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (session.capabilities.volume && grouped)
                Text(l10n.castGroupVolume, style: theme.textTheme.labelMedium),
              // A receiver with a fixed volume keeps the row, disabled, with
              // the reason under it.
              Semantics(
                label: grouped ? l10n.castGroupVolume : l10n.castVolume,
                // Stable across the Group Volume label appearing, so a join or
                // leave keeps the slider's drag and hold.
                key: const ValueKey<String>('castGroupVolumeRow'),
                // Casting only: the hold-until-answered logic is shared with
                // the other cast volume controls.
                child: CastVolumeBuilder(
                  volume: session.volume,
                  onChanged: (_) {},
                  onChangeEnd: (_) {},
                  onMuteToggle: () {},
                  builder: (context, view) => Column(
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.volume_up,
                            color: view.enabled ? null : theme.disabledColor,
                          ),
                          Expanded(
                            child: NavisSlider(
                              sliderKey: const ValueKey<String>(
                                'castVolumeSlider',
                              ),
                              value: view.volume.clamp(0.0, 1.0),
                              onChanged: view.enabled ? view.onChanged : null,
                              onChangeEnd: view.enabled
                                  ? view.onChangeEnd
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      if (view.disabledReason case final reason?)
                        Text(
                          reason,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (grouped)
                for (final member in session.members)
                  Row(
                    key: ValueKey<String>('castMember-${member.deviceId}'),
                    children: [
                      Expanded(
                        flex: 2,
                        child: Text(
                          member.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (session.capabilities.memberVolume)
                        Expanded(
                          flex: 3,
                          child: Semantics(
                            label: l10n.castMemberVolume(member.name),
                            child: CastVolumeBuilder(
                              memberId: member.deviceId,
                              volume: member.volume,
                              onChanged: (_) {},
                              onChangeEnd: (_) {},
                              onMuteToggle: () {},
                              builder: (context, view) => Tooltip(
                                message: view.disabledReason ?? '',
                                child: NavisSlider(
                                  value: view.volume.clamp(0.0, 1.0),
                                  onChanged: view.enabled
                                      ? view.onChanged
                                      : null,
                                  onChangeEnd: view.enabled
                                      ? view.onChangeEnd
                                      : null,
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        const Spacer(flex: 3),
                      // Join/leave is S5b: without it there is no Remove button,
                      // not a disabled one.
                      if (session.capabilities.groups)
                        IconButton(
                          tooltip: l10n.castLeaveGroup(member.name),
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: pending.contains(member.deviceId)
                              ? null
                              : () => onLeave(member.deviceId, member.name),
                        ),
                    ],
                  ),
              if (device != null) ...[
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  key: const ValueKey<String>('castDeviceSettingsAction'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  // Navigation closes the panel itself.
                  onPressed: () => NavService.openCastDeviceSettings(
                    context,
                    ref,
                    device.id,
                  ),
                  icon: const Icon(Icons.tune),
                  label: Text(l10n.castDeviceSettings),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DeviceRow extends StatelessWidget {
  const new({
    required this.device,
    required this.groupedWith,
    required this.connecting,
    required this.enabled,
    required this.onTap,
    required this.joinable,
    required this.onJoin,
  });

  final CastDevice device;

  /// Names of the other rooms in this Sonos room's group.
  final List<String> groupedWith;
  final bool connecting;
  final bool enabled;
  final VoidCallback onTap;

  /// Casting to a Sonos group this room could join; [onJoin] null while the
  /// last tap is still settling.
  final bool joinable;
  final VoidCallback? onJoin;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final kind = _kindLabel(l10n, device.kind);
    final sonos = device.kind == CastDeviceKind.sonos;
    // A room with UPnP off cannot be cast to until the user acts.
    final tappable = enabled && device.issue == null;
    final subtitle = switch (device) {
      CastDevice(issue: != null) => l10n.castSonosUpnpOffRow,
      _ when groupedWith.isNotEmpty => l10n.castSonosGroupedWith(
        groupedWith.first,
        groupedWith.length - 1,
      ),
      _ when device.manual => l10n.castDeviceAddedManually,
      _ => null,
    };
    final row = connecting
        ? l10n.castDeviceRowConnectingLabel(device.name, kind)
        : l10n.castDeviceRowLabel(device.name, kind);
    final tile = Semantics(
      button: true,
      enabled: tappable,
      excludeSemantics: true,
      label: [
        row,
        if (sonos) l10n.castBeta.toLowerCase(),
        ?subtitle,
      ].join(', '),
      onTap: tappable ? onTap : null,
      child: ListTile(
        key: ValueKey<String>('castDevice-${device.id}'),
        leading: _KindBadge(castDeviceIcon(device)),
        title: Text(device.name),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: connecting
            ? CastBusyIndicator(
                semanticsLabel: l10n.castConnectingTo(device.name),
              )
            : sonos
            ? DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: NavisRadius.pillAll,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  child: Text(
                    l10n.castBeta,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            : null,
        enabled: tappable,
        onTap: onTap,
      ),
    );
    // Outside the row's merged semantics so the button stays reachable.
    return joinable
        ? Row(
            children: [
              Expanded(child: tile),
              IconButton(
                tooltip: l10n.castJoinGroup(device.name),
                icon: const Icon(Icons.add_circle_outline),
                onPressed: onJoin,
              ),
            ],
          )
        : tile;
  }
}

class _ManualAddFooter extends ConsumerStatefulWidget {
  const new({required this.addRequest});

  /// Bumped by a block card's Add to open and focus the address field.
  final ValueNotifier<int> addRequest;

  @override
  ConsumerState<_ManualAddFooter> createState() => _ManualAddFooterState();
}

class _ManualAddFooterState extends ConsumerState<_ManualAddFooter> {
  final _address = TextEditingController();
  final _focus = FocusNode();
  late bool _expanded;
  bool _userExpanded = false;
  bool _adding = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Until discovery works on iOS, entering an address is the main path.
    _expanded =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        ref.read(castDiscoveryProvider).devices.isEmpty;
    widget.addRequest.addListener(_onAddRequest);
  }

  void _onAddRequest() {
    setState(() {
      _expanded = true;
      _userExpanded = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    widget.addRequest.removeListener(_onAddRequest);
    _focus.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final text = _address.text.trim();
    if (text.isEmpty || _adding) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _adding = true);
    ManualDeviceResult result;
    try {
      result = await ref.read(castControllerProvider).addManualDevice(text);
    } on Object {
      result = ManualDeviceResult.unreachable;
    }
    if (!mounted) return;
    setState(() {
      _adding = false;
      _error = switch (result) {
        ManualDeviceResult.ok => null,
        ManualDeviceResult.invalidAddress => l10n.castAddressInvalid,
        ManualDeviceResult.unreachable => l10n.castAddressUnreachable,
        ManualDeviceResult.notARenderer => l10n.castAddressNotRenderer,
        ManualDeviceResult.notLocal => l10n.castAddressNotLocal,
        ManualDeviceResult.upnpDisabled => l10n.castAddressUpnpDisabled,
      };
      if (result == ManualDeviceResult.ok) {
        _address.clear();
        _expanded = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (!_expanded) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const ValueKey<String>('castAddByAddress'),
          onPressed: () => setState(() {
            _expanded = true;
            _userExpanded = true;
          }),
          icon: const Icon(Icons.add),
          label: Text(l10n.castAddByAddress),
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey<String>('castAddressField'),
            controller: _address,
            focusNode: _focus,
            autofocus: _userExpanded,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => unawaited(_add()),
            decoration: InputDecoration(
              labelText: l10n.castAddByAddress,
              hintText: l10n.castAddressHint,
              errorText: _error,
              errorMaxLines: 2,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FilledButton(
            key: const ValueKey<String>('castAddAddress'),
            onPressed: _adding ? null : () => unawaited(_add()),
            child: _adding
                ? CastBusyIndicator(
                    semanticsLabel: l10n.castAddAddress,
                    size: 16,
                  )
                : Text(l10n.castAddAddress),
          ),
        ),
      ],
    );
  }
}
