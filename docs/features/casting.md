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
