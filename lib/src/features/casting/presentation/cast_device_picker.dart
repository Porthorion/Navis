import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/common_widgets/quick_panel.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_aware_volume_slider.dart';
import 'package:navis/src/routing/navigation_service.dart';

/// Opens the device picker: a sheet on touch, a popover anchored to the cast
/// button on desktop. Discovery runs only while it is open.
Future<void> showCastDevicePicker(
  BuildContext anchorContext,
  WidgetRef ref,
) async {
  final controller = ref.read(castControllerProvider);
  final l10n = AppLocalizations.of(anchorContext)!;
  unawaited(controller.startDiscovery());
  try {
    await showQuickPanel(
      anchorContext,
      panelKey: const ValueKey<String>('castDevicePicker'),
      title: l10n.castPickerTitle,
      width: 380,
      bodyBuilder: (_) => const _PickerBody(),
      footerBuilder: (_) => const _ManualAddFooter(),
    );
  } finally {
    unawaited(controller.stopDiscovery());
  }
}

class _PickerBody extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_PickerBody> createState() => _PickerBodyState();
}

class _PickerBodyState extends ConsumerState<_PickerBody> {
  /// A connect started from this picker is pending; only it closes the picker,
  /// so a reconnecting-to-casting recovery never does.
  bool _connectStarted = false;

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
        if (!casting || d.id != session.device?.id) d,
    ];
    final message = switch (discovery.block) {
      CastDiscoveryBlock.noWifi => l10n.castBlockNoWifi,
      CastDiscoveryBlock.localNetworkDenied => l10n.castBlockLocalNetworkDenied,
      CastDiscoveryBlock.multicastUnavailable =>
        l10n.castBlockMulticastUnavailable,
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
        if (casting) _CastingHeader(session: session),
        if (discovery.scanning && message == null)
          const LinearProgressIndicator(
            key: ValueKey<String>('castScanningIndicator'),
            minHeight: 2,
          ),
        if (message != null)
          empty([
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            ),
          ])
        else if (devices.isNotEmpty)
          for (final device in devices)
            _DeviceRow(
              device: device,
              groupedWith: _groupedWith(device, discovery.devices),
              connecting: connectingNow && session.device?.id == device.id,
              enabled: !busy,
              onTap: () => unawaited(_connect(device.id)),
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
            Text(l10n.castNoDevicesFound, style: textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              l10n.castNoDevicesHint,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const ValueKey<String>('castSearchAgain'),
              onPressed: () =>
                  unawaited(ref.read(castControllerProvider).startDiscovery()),
              child: Text(l10n.castSearchAgain),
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
  const new({required this.session});

  final CastSessionState session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final controller = ref.read(castControllerProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.castPlayingOn(
              ref.watch(castActiveDeviceNameProvider) ??
                  session.device?.name ??
                  '',
            ),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (session.capabilities.volume)
            Row(
              children: [
                const Icon(Icons.volume_up),
                Expanded(
                  child: Semantics(
                    label: l10n.castVolume,
                    // Casting only: the hold-until-answered logic is shared with
                    // the other cast volume controls.
                    child: CastVolumeBuilder(
                      volume: session.volume,
                      onChanged: (_) {},
                      onChangeEnd: (_) {},
                      onMuteToggle: () {},
                      builder: (context, view) => NavisSlider(
                        sliderKey: const ValueKey<String>('castVolumeSlider'),
                        value: view.volume.clamp(0.0, 1.0),
                        onChanged: view.enabled ? view.onChanged : null,
                        onChangeEnd: view.enabled ? view.onChangeEnd : null,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          Wrap(
            children: [
              if (session.device case final device?)
                TextButton.icon(
                  key: const ValueKey<String>('castDeviceSettingsAction'),
                  // Navigation closes the panel itself.
                  onPressed: () => NavService.openCastDeviceSettings(
                    context,
                    ref,
                    device.id,
                  ),
                  icon: const Icon(Icons.tune),
                  label: Text(l10n.castDeviceSettings),
                ),
              TextButton.icon(
                key: const ValueKey<String>('castStopCasting'),
                onPressed: () {
                  unawaited(controller.disconnect());
                  Navigator.of(context).pop();
                },
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(l10n.castStopCasting),
              ),
            ],
          ),
          const Divider(),
        ],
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
  });

  final CastDevice device;

  /// Names of the other rooms in this Sonos room's group.
  final List<String> groupedWith;
  final bool connecting;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final kind = switch (device.kind) {
      CastDeviceKind.upnp => l10n.castDeviceKindUpnp,
      CastDeviceKind.cast => l10n.castDeviceKindCast,
      CastDeviceKind.sonos => l10n.castDeviceKindSonos,
    };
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
    return Semantics(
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
        leading: Icon(castDeviceIcon(device)),
        title: Text(device.name),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: connecting
            ? CastBusyIndicator(
                semanticsLabel: l10n.castConnectingTo(device.name),
              )
            : sonos
            ? Text(
                l10n.castBeta,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              )
            : null,
        enabled: tappable,
        onTap: onTap,
      ),
    );
  }
}

class _ManualAddFooter extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_ManualAddFooter> createState() => _ManualAddFooterState();
}

class _ManualAddFooterState extends ConsumerState<_ManualAddFooter> {
  final _address = TextEditingController();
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
  }

  @override
  void dispose() {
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
