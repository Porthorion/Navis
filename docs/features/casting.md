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
phone mini-bar `CastButton(onlyWhileActive: true)`, `CastAwareVolumeSlider`
(every desktop volume slider; drives `setVolume` on the receiver, never the
local player), the desktop mini-window "Cast to Device" overflow entry, and the
EQ/speed quick buttons, EQ/speed/crossfade/ReplayGain settings rows ("Not
available while casting") and seek bars. `CastButton` is disabled with "Radio
can't be cast yet" while a radio station plays and nothing is cast.
