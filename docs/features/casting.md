# Casting (1.6, in progress)

Casting is behind the compile-time flag `NAVIS_CASTING`
(`--dart-define=NAVIS_CASTING=true`, `AppConstants.castingEnabled`). It
defaults to off: `castingEnabledProvider` is false and all cast UI is hidden.
Issue #2 holds the design.

## Contract

UI talks only to the providers in `lib/src/features/casting/casting_providers.dart`:
`castingEnabledProvider`, `castControllerProvider`, `castSessionProvider`,
`castDiscoveryProvider`, `castNoticesProvider`, `castDeviceSettingsStoreProvider`
and `castApiKeyControllerProvider`. The types live in `domain/cast_models.dart`
and the interfaces in `domain/cast_controller.dart`. Until the real UPnP/Cast
implementations land, every provider defaults to the in-memory
`FakeCastController` (`data/fake_cast_controller.dart`), which tests script
directly. A real implementation must override `castControllerProvider`,
`castDeviceSettingsStoreProvider` and `castApiKeyControllerProvider` together;
the last two otherwise keep pointing at the fake. The only user-visible events are the three `CastNotice` types.

## Casting state on player surfaces

While the session is not idle (flag on), `presentation/cast_availability.dart`
is the single gate: `castActiveDeviceNameProvider`, `castActiveProvider` and
`castFeatureUnavailableProvider(CastFeature)`, which is true only when casting
and the receiver's `CastCapabilities` lacks the feature. Surfaces: the "Playing
on {device}" Now Playing line and queue subtitle (`CastTitleWithStatus`), the
phone mini-bar `CastButton(onlyWhileActive: true)`, the desktop mini-window
"Cast to Device" overflow entry, and the EQ/speed quick buttons (the desktop
bar keeps an empty slot for each so the transport stays centred), the EQ,
speed, crossfade and ReplayGain settings rows ("Not available while casting";
the ReplayGain coverage block is hidden), the Speed & Pitch and ReplayGain info
lines, mini-window Speed & Pitch (disabled, with the reason as its subtitle),
and seek bars and lyrics tap-to-seek. `CastButton` is disabled with "Radio
can't be cast yet" while a radio station plays and nothing is cast.

Volume goes through `CastVolumeBuilder` (`cast_aware_volume_slider.dart`):
`CastAwareVolumeSlider` (every desktop volume slider) and the Now Playing
settings-sheet slider both use it. While casting it shows the receiver volume
and drives `setVolume` on the receiver, never the local player. A value just
set holds until the receiver reports a new volume or 2 s pass, so the slider
does not snap back. While connecting it shows the local volume, disabled; with
no receiver volume control the slider and mute button are disabled with
"Volume is set on {device}". `castRestoreVolumeProvider` keeps the pre-mute
level for all of them and resets when casting ends or the device changes.

On the phone info chip, tapping cycles pages and holding "Playing on {device}"
opens the picker; when casting starts the chip jumps to that page. In the wide
grid a click or hold on the cell opens the picker.
