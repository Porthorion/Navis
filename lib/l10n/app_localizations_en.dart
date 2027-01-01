// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'Navis';

  @override
  String get navHome => 'Home';

  @override
  String get navLibrary => 'Library';

  @override
  String get navSearch => 'Search';

  @override
  String get navRadio => 'Radio';

  @override
  String get navPlaylists => 'Playlists';

  @override
  String get navSettings => 'Settings';

  @override
  String get navigationBackToExitPrompt => 'Press back again to exit';

  @override
  String get loginSubtitle => 'Connect to your Subsonic or Navidrome server.';

  @override
  String get loginServerUrlLabel => 'Server URL';

  @override
  String get loginUsernameLabel => 'Username';

  @override
  String get loginPasswordLabel => 'Password';

  @override
  String get loginShowPassword => 'Show Password';

  @override
  String get loginHidePassword => 'Hide Password';

  @override
  String get loginConnect => 'Connect';

  @override
  String get loginConnecting => 'Connecting...';

  @override
  String get loginConnectSuccess => 'Connected successfully.';

  @override
  String get loginValidationServerUrlRequired => 'Server URL is required.';

  @override
  String get loginValidationServerUrlInvalid => 'Enter a valid server URL.';

  @override
  String get loginAlternateUserInfo =>
      'The second address cannot contain a username or password.';

  @override
  String get loginAlternateSameAsPrimary =>
      'The second address must differ from the first.';

  @override
  String get loginAddOutsideAddress =>
      'Also reachable from outside your home? Add an outside address';

  @override
  String get loginAddHomeAddress =>
      'Have a faster address at home? Add a home address';

  @override
  String get loginSecondAddressTitle => 'Second Address';

  @override
  String get loginRemoveSecondAddress => 'Remove Second Address';

  @override
  String get loginSecondAddressLabel => 'Second Address URL';

  @override
  String get loginRoleHome => 'Home Network';

  @override
  String get loginRoleOutside => 'Outside Address';

  @override
  String get loginRoleHomeHint => 'Used on Wi-Fi when it answers';

  @override
  String get loginRoleOutsideHint => 'Used everywhere else';

  @override
  String get loginSecondAddressHelp =>
      'Navis uses your home address when it can and switches by itself.';

  @override
  String get loginSecondAddressAuthRejected =>
      'This address did not accept your username and password.';

  @override
  String get loginSecondAddressDifferentServer =>
      'This address answers as a different server.';

  @override
  String get serverSettingsAddressInUse => 'In Use';

  @override
  String get serverSettingsAddressReachable => 'Reachable';

  @override
  String get serverSettingsAddressNotReachable => 'Not reachable from here';

  @override
  String get serverSettingsAddressSignInFailed => 'Sign-in failed';

  @override
  String get serverSettingsAddressUnverified =>
      'Could not confirm it is the same server';

  @override
  String get serverSettingsAddressDifferentServer =>
      'A different server answers here';

  @override
  String get serverSettingsAddSecondAddress => 'Add a Home or Outside Address';

  @override
  String get serverSettingsEditSecondAddress => 'Edit Second Address';

  @override
  String serverSettingsConnectedVia(String address) {
    return 'Connected via $address';
  }

  @override
  String get serverSettingsYourOutsideAddressLabel => 'Your Outside Address';

  @override
  String get serverSettingsYourHomeAddressLabel => 'Your Home Address';

  @override
  String get serverSettingsFirstAddressNote =>
      'To change this address, sign out and sign in again.';

  @override
  String get loginInsecureHttpWarning =>
      'HTTP does not encrypt traffic. Use HTTPS when possible.';

  @override
  String get serverSettingsHttpReminder =>
      'This server uses HTTP. HTTPS is safer.';

  @override
  String get serverSettingsHttpLegacyReminder =>
      'This server uses HTTP and your password is sent in readable form. Switch the server to HTTPS.';

  @override
  String get loginValidationUsernameRequired => 'Username is required.';

  @override
  String get loginValidationPasswordRequired => 'Password is required.';

  @override
  String get loginErrorAuthentication =>
      'Authentication failed. Check your credentials.';

  @override
  String get loginErrorConnection =>
      'Could not reach server. Check URL and network.';

  @override
  String get loginErrorInsecureLegacyAuth =>
      'Check your password. If it is correct, this server needs an HTTPS address to sign in safely.';

  @override
  String get loginErrorUnknown => 'Unexpected error while connecting.';

  @override
  String get loginErrorCredentialSave =>
      'Navis couldn\'t save your password securely on this device. Try again.';

  @override
  String get loginErrorReplaceFailed =>
      'Navis couldn\'t remove the previous server\'s data. Try again.';

  @override
  String get loginSignOutWipeFailed =>
      'Signed out, but some local data is still on this device. To remove it, sign in again, then choose Sign Out and Clear Local Data.';

  @override
  String get loginReplaceServerTitle => 'Replace Local Server Data?';

  @override
  String get loginReplaceServerMessage =>
      'This device keeps one local server catalog. Continuing will remove the retained library, downloads, caches, history, playlists, and Match Flows from the previous server account.';

  @override
  String get loginReplaceServerAction => 'Replace Local Data';

  @override
  String get initialSyncWaitingForNetwork =>
      'Waiting for your server. This will continue by itself.';

  @override
  String get initialSyncMobileDataRequired =>
      'Initial setup requires a full library download. Confirm to use this metered connection.';

  @override
  String get initialSyncUseMobileData => 'Sync Using Mobile Data';

  @override
  String get initialSyncFailed => 'Your library could not be set up.';

  @override
  String get initialSyncCancelling => 'Cancelling and signing out...';

  @override
  String get signOutStoppingSync => 'Stopping sync…';

  @override
  String get signOutClearingData => 'Clearing data…';

  @override
  String get signOutFinishing => 'Signing out…';

  @override
  String get requiredSyncInitialTitle => 'Building Your Library';

  @override
  String get requiredSyncRebuildTitle => 'Rebuilding Your Library';

  @override
  String get requiredSyncInitialBody =>
      'Navis is preparing this server for the first time.';

  @override
  String get requiredSyncRebuildBody =>
      'Navis is clearing recoverable library data and downloading a fresh library. Your downloads are kept.';

  @override
  String get requiredSyncClearingCache => 'Clearing library cache';

  @override
  String get requiredSyncRebuildFailed => 'Library rebuild could not complete.';

  @override
  String get requiredSyncFailureCacheReset =>
      'The library cache could not be cleared.';

  @override
  String get requiredSyncFailureCacheRenewal =>
      'The library cache still needs to be renewed.';

  @override
  String get requiredSyncFailureSignOut =>
      'Signing out did not finish. Try again.';

  @override
  String get requiredSyncWaitingToRetry =>
      'Waiting to try again. Your library will finish loading by itself.';

  @override
  String get requiredSyncPasswordRefused =>
      'Your server did not accept your password. If you changed it, sign out below and sign in again.';

  @override
  String get requiredSyncSignOut => 'Sign Out';

  @override
  String get requiredSyncCancelAndSignOut => 'Cancel and Sign Out';

  @override
  String get requiredSyncStagePreparing => 'Preparing library';

  @override
  String get requiredSyncStageArtistIndex => 'Getting artist index';

  @override
  String get requiredSyncStageSongIndex => 'Getting song index';

  @override
  String get requiredSyncStageAlbums => 'Syncing albums';

  @override
  String get requiredSyncStageSongs => 'Syncing songs';

  @override
  String get requiredSyncStageFinalizing => 'Finalizing library';

  @override
  String get initialSyncComplete => 'Library ready';

  @override
  String get initialSyncCompletedWithWarnings =>
      'Your library is ready. A few items are still syncing in the background.';

  @override
  String get serverOfflineChip => 'Offline';

  @override
  String get serverBackOnline => 'Back Online';

  @override
  String get offlineGlyphRetry => 'Retry Connection';

  @override
  String get offlineGlyphShowDetails => 'Show Offline Details';

  @override
  String get offlineCardBody =>
      'Showing downloads and saved music. Navis keeps retrying.';

  @override
  String offlineCardLastOnline(String time) {
    return 'Last online $time';
  }

  @override
  String get offlineCardRetry => 'Retry';

  @override
  String get offlineCardViewDownloads => 'View Downloads';

  @override
  String get batteryOptimizationPromptTitle => 'Keep Background Sync Alive';

  @override
  String get batteryOptimizationPromptBody =>
      'Battery optimization is still enabled for Navis. Disabling it helps background sync finish reliably without the system shutting the app down early.';

  @override
  String get batteryOptimizationPromptRecommendation =>
      'Recommended if you rely on automatic library scans.';

  @override
  String get batteryOptimizationPromptLaterAction => 'Later';

  @override
  String get batteryOptimizationPromptOpenSettingsAction => 'Open Settings';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsServerTitle => 'Server Information';

  @override
  String get settingsServerSubtitle => 'Server connection and account.';

  @override
  String get settingsCacheTitle => 'Storage & Cache';

  @override
  String get settingsCacheSubtitle =>
      'Manage on-device audio, artwork, and download storage.';

  @override
  String get settingsDownloadsSubtitle => 'Manage offline downloads and queue.';

  @override
  String get settingsSyncTitle => 'Sync';

  @override
  String get settingsSyncSubtitle =>
      'Sync progress, history, and manual controls.';

  @override
  String get settingsPlaybackTitle => 'Playback';

  @override
  String get settingsPlaybackSubtitle =>
      'Stream quality, gapless, crossfade and equalizer.';

  @override
  String get settingsAppearanceTitle => 'Appearance';

  @override
  String get settingsAppearanceSubtitle => 'Looks, colors, shapes and layout.';

  @override
  String get appearanceColorsTitle => 'Colors';

  @override
  String get appearanceColorsSubtitle => 'Looks, mode, accent and album color.';

  @override
  String get appearanceLayoutTitle => 'Layout';

  @override
  String get appearanceLayoutSubtitle =>
      'Now Playing, density and artwork size.';

  @override
  String get appearanceShapeTitle => 'Shape';

  @override
  String get appearanceShapeSubtitle =>
      'Corners, artwork shapes and flat surfaces.';

  @override
  String get settingsInterfaceTitle => 'Home & Library';

  @override
  String get settingsInterfaceSubtitle =>
      'Home sections, library pages and navigation.';

  @override
  String get hapticsTitle => 'Haptics';

  @override
  String get hapticsSubtitle => 'Vibration for taps and gestures.';

  @override
  String get notificationsSettingsTitle => 'Notifications';

  @override
  String get notificationsSettingsSubtitle => 'Choose which messages appear';

  @override
  String get notificationsGroupConnection => 'Connection';

  @override
  String get notificationsGroupPlayback => 'Playback';

  @override
  String get notificationsGroupLibraryDownloads => 'Library And Downloads';

  @override
  String get notificationsGroupApp => 'App';

  @override
  String get notificationsLoadError =>
      'Notification settings could not be loaded.';

  @override
  String get notificationsSaveError =>
      'Notification settings could not be saved.';

  @override
  String get settingsSearchKeywordsNotifications =>
      'notifications messages toasts alerts mute pop-ups notices';

  @override
  String get notificationsBackOnlineTitle => 'Back Online';

  @override
  String get notificationsBackOnlineSubtitle =>
      'Brief message when the server is reachable again.';

  @override
  String get notificationsAddedToQueueTitle => 'Added To Queue';

  @override
  String get notificationsAddedToQueueSubtitle =>
      'Confirms Add To Queue and Play Next.';

  @override
  String get notificationsCastingTipsTitle => 'Casting Tips';

  @override
  String get notificationsCastingTipsSubtitle =>
      'Setup hints when you cast, such as Sonos proxy or keeping the app open.';

  @override
  String get notificationsDownloadQueuedTitle => 'Download Queued';

  @override
  String get notificationsDownloadQueuedSubtitle =>
      'Confirms a download or re-download was added.';

  @override
  String get notificationsDownloadCompleteTitle => 'Download Complete';

  @override
  String get notificationsDownloadCompleteSubtitle =>
      'One message when a batch of downloads finishes.';

  @override
  String get notificationsDownloadFailedTitle => 'Download Failed';

  @override
  String get notificationsDownloadFailedSubtitle =>
      'When a background download cannot finish.';

  @override
  String get notificationsPlaylistCreatedTitle => 'Playlist Created';

  @override
  String get notificationsPlaylistCreatedSubtitle => 'Confirms a new playlist.';

  @override
  String get notificationsLookAppliedTitle => 'Look Applied';

  @override
  String get notificationsLookAppliedSubtitle =>
      'Confirms an appearance preset was applied.';

  @override
  String get notificationsUpdateAvailableTitle => 'Update Available';

  @override
  String get notificationsUpdateAvailableSubtitle =>
      'When a new Navis version is ready.';

  @override
  String get hapticsMasterTitle => 'Haptics';

  @override
  String get hapticsMasterOn => 'Haptics On';

  @override
  String get hapticsMasterOff => 'Haptics Off';

  @override
  String get hapticsMasterSubtitle =>
      'Vibrate on taps, gestures and alerts. Your phone\'s touch feedback setting also applies.';

  @override
  String get hapticsFeedbackHeading => 'Feedback For';

  @override
  String get hapticsAlertsHeading => 'Alerts';

  @override
  String get hapticsPlayerGesturesTitle => 'Player Gestures';

  @override
  String get hapticsPlayerGesturesSubtitle =>
      'Opening and closing the player and the queue, and swiping to skip.';

  @override
  String get hapticsPlaybackButtonsTitle => 'Playback Buttons';

  @override
  String get hapticsPlaybackButtonsSubtitle =>
      'Play, pause, skip, repeat and shuffle.';

  @override
  String get hapticsSlidersAndRulersTitle => 'Sliders & Rulers';

  @override
  String get hapticsSlidersAndRulersSubtitle =>
      'Seek bar, speed, pitch and color rulers, and the equalizer.';

  @override
  String get hapticsSwitchesAndSteppersTitle => 'Switches & Steppers';

  @override
  String get hapticsSwitchesAndSteppersSubtitle =>
      'Switches, and the − and + buttons.';

  @override
  String get hapticsListsAndMenusTitle => 'Lists & Menus';

  @override
  String get hapticsListsAndMenusSubtitle =>
      'Long-press menus, reordering, swiping a queue row away and pull to refresh.';

  @override
  String get hapticsLikesAndAlertsTitle => 'Likes & Alerts';

  @override
  String get hapticsLikesAndAlertsSubtitle =>
      'Likes, ratings, downloads, copying and actions that aren\'t available.';

  @override
  String get hapticsNotificationsTitle => 'Notifications';

  @override
  String get hapticsNotificationsSubtitle => 'Download finished or failed.';

  @override
  String get hapticsLoadError => 'Could Not Load Haptics Settings';

  @override
  String get hapticsSaveError => 'Couldn\'t save this change. Try again.';

  @override
  String get settingsGroupServerAccounts => 'Server & Accounts';

  @override
  String get settingsGroupPlayback => 'Playback';

  @override
  String get settingsGroupLibraryStorage => 'Library & Storage';

  @override
  String get settingsGroupLookFeel => 'Look & Feel';

  @override
  String get settingsGroupHelpAbout => 'Help & About';

  @override
  String get settingsSearchKeywordsServerConnection =>
      'address url login sign out account username';

  @override
  String get settingsSearchKeywordsOnlineServices =>
      'integrations internet lastfm deezer lyrics lookup privacy';

  @override
  String settingsSearchGateHint(String gate, String row) {
    return 'Turn on $gate to change $row';
  }

  @override
  String settingsSearchChooseHint(String option) {
    return 'Tap to choose $option';
  }

  @override
  String settingsSearchChooseDeviceHint(String row) {
    return 'Choose a device to change $row';
  }

  @override
  String get settingsSearchKeywordsTransitions => 'gapless crossfade fade gap';

  @override
  String get settingsSearchKeywordsSpeedPitch =>
      'tempo rate playback faster slower key';

  @override
  String get settingsSearchKeywordsStreamingQuality =>
      'bitrate transcode wifi cellular mobile data format';

  @override
  String get settingsSearchKeywordsReplayGain =>
      'volume loudness normalize level gain jumps consistent';

  @override
  String get settingsSearchKeywordsCachedPlayback =>
      'offline cache downloads first';

  @override
  String get settingsSearchKeywordsPrefetchNext =>
      'preload data mobile cellular';

  @override
  String get settingsSearchKeywordsCastDevices =>
      'cast to tv settings chromecast google cast sonos upnp dlna speaker receiver';

  @override
  String get settingsSearchKeywordsCastGapless =>
      'cast gapless preload next track tv sonos';

  @override
  String get settingsSearchKeywordsCastVolumeStep =>
      'cast volume step increment tv sonos';

  @override
  String get settingsSearchKeywordsCastStreamMode =>
      'cast stream proxy direct token tv sonos';

  @override
  String get settingsSearchKeywordsCastApiKey =>
      'cast direct stream key tv revoke';

  @override
  String get settingsSearchKeywordsCastCompatibility =>
      'cast compatibility flags workaround quirks tv';

  @override
  String get settingsSearchKeywordsCastAudioProcessing =>
      'cast audio processing equalizer replaygain speed dsp tv';

  @override
  String get settingsSearchKeywordsScrobbling =>
      'listenbrainz lastfm history listens';

  @override
  String get settingsSearchKeywordsSameVibesFromSearch =>
      'instant mix similar songs autoplay tap search result queue radio';

  @override
  String get settingsSearchKeywordsSyncMobileData =>
      'stop using mobile data cellular data usage wifi metered battery background';

  @override
  String get settingsSearchKeywordsCoverArtCache =>
      'images artwork covers precache';

  @override
  String get settingsSearchKeywordsResetCache =>
      'clear delete rebuild library data';

  @override
  String get settingsSearchKeywordsThemeMode =>
      'dark light oled auto night system theme schedule';

  @override
  String get settingsSearchKeywordsColorScheme =>
      'colour accent palette seed preset tuning';

  @override
  String get settingsSearchKeywordsControlColor =>
      'controls white accent play button slider buttons colour';

  @override
  String get settingsSearchKeywordsArtworkSize => 'grid covers density';

  @override
  String get settingsSearchKeywordsNowPlayingLayout =>
      'layout, cover, full screen, player, now playing up next cover with what\'s next';

  @override
  String get settingsSearchKeywordsNowPlayingTitleAlign =>
      'title left aligned centred center song name artist player now playing';

  @override
  String get settingsSearchKeywordsNowPlayingFullCover =>
      'full cover card whole artwork square player now playing modern';

  @override
  String get settingsSearchKeywordsNowPlayingCardEffect =>
      'card effect shadow glow cover artwork drop shadow player now playing';

  @override
  String get settingsSearchKeywordsNowPlayingPushStatusBar =>
      'push status bar down notch top inset safe area player now playing modern';

  @override
  String get settingsSearchKeywordsLyricsModeStyle =>
      'lyrics style cover stays immersive karaoke full screen';

  @override
  String get settingsSearchKeywordsPerformanceMode =>
      'battery saver smooth cooler hot warm lag slow animations motion effects album colors weak device';

  @override
  String get settingsSearchKeywordsMiniPlayerStyle =>
      'dock floating docked compact mini player';

  @override
  String get settingsSearchKeywordsPlayerSeparation =>
      'merged mini player nav bar divider plate none line separator floating capsule';

  @override
  String get settingsSearchKeywordsFloatingNavLabels =>
      'navigation bar labels icon only classic icons text tabs dot floating docked';

  @override
  String get settingsSearchKeywordsNavBarStyle =>
      'navigation bar tabs bottom floating docked style capsule slim bar icon only';

  @override
  String get settingsSearchKeywordsWaveform =>
      'waveform peaks seek bar scrub audio wave bars mirrored smooth rms playhead handle rounded bars';

  @override
  String get settingsSearchKeywordsNavHideOnScroll =>
      'hide navigation bar scroll auto hide tabs';

  @override
  String get settingsSearchKeywordsMiniPlayerArtShape =>
      'floating shape capsule mini player cover art shape square rounded circle corners';

  @override
  String get settingsSearchKeywordsMiniPlayerProgress =>
      'progress ring edge line fill cover position bar mini player ring around play cover ring edge line';

  @override
  String get settingsAndroidAutoTitle => 'Android Auto';

  @override
  String get settingsAndroidAutoSubtitle => 'Choose Tabs and Rows in the Car';

  @override
  String get settingsSearchKeywordsAndroidAuto =>
      'android auto car tabs rows reorder hide show driving';

  @override
  String get androidAutoTabsHeading => 'Tabs';

  @override
  String get androidAutoTabLiked => 'Liked';

  @override
  String get androidAutoTabRecent => 'Recent';

  @override
  String get androidAutoTabPlaylists => 'Playlists';

  @override
  String get androidAutoTabLibrary => 'Library';

  @override
  String get androidAutoRowShuffleLiked => 'Shuffle Liked';

  @override
  String get androidAutoRowInstantMix => 'Instant Mix';

  @override
  String get androidAutoRowInstantRadio => 'Instant Radio';

  @override
  String get androidAutoRowSongs => 'Songs';

  @override
  String get androidAutoRowAlbums => 'Albums';

  @override
  String get androidAutoRowResumeQueue => 'Resume Queue';

  @override
  String get androidAutoRowRecentlyPlayed => 'Recently Played';

  @override
  String get androidAutoRowDownloads => 'Downloads';

  @override
  String get androidAutoRowArtists => 'Artists';

  @override
  String get androidAutoKeepOneTab => 'Keep at least one tab on';

  @override
  String get androidAutoKeepOneRow => 'Keep at least one row on';

  @override
  String get androidAutoLoadError =>
      'Android Auto settings could not be loaded.';

  @override
  String get androidAutoSaveError =>
      'Android Auto settings could not be saved.';

  @override
  String get settingsSearchKeywordsLibraryPages =>
      'genres tabs pages order visible hide show playlists albums artists';

  @override
  String get settingsSearchKeywordsKeepVersions =>
      'remaster deluxe live version titles';

  @override
  String get settingsSearchKeywordsHapticsMaster =>
      'vibration vibrate feedback touch';

  @override
  String get settingsSearchKeywordsMiniPlayer => 'window compact small';

  @override
  String get settingsSearchKeywordsKeepOnTop => 'pin always on top window';

  @override
  String get settingsSearchKeywordsNavbar => 'sidebar rail autohide navigation';

  @override
  String get settingsSearchKeywordsNavbarAutohide =>
      'autohide auto hide collapse sidebar rail navigation nav bar icons';

  @override
  String get settingsSearchKeywordsSidePanelStyle =>
      'side panel queue info dock docked float floating overlay';

  @override
  String get settingsSearchKeywordsChangelog =>
      'whats new release notes version';

  @override
  String get settingsSearchKeywordsPrivacy => 'data policy tracking';

  @override
  String get settingsSearchKeywordsReportBug => 'issue feedback github problem';

  @override
  String get settingsSearchKeywordsLicenses => 'open source legal';

  @override
  String get settingsSearchKeywordsSaveLogs => 'diagnostics debug export';

  @override
  String get settingsSearchKeywordsAppearance =>
      'themes dark light colour theme looks';

  @override
  String get settingsSearchKeywordsInterface => 'pages language home library';

  @override
  String get settingsSearchKeywordsCache => 'storage space disk';

  @override
  String get settingsSearchKeywordsCrossfadeEnable =>
      'crossfade length duration seconds blend overlap';

  @override
  String get settingsSearchKeywordsEqualizer =>
      'eq bass treble sound tone headphone correction autoeq';

  @override
  String get settingsSearchKeywordsHapticsLikes =>
      'vibrate vibration like heart alert';

  @override
  String get settingsSearchStopWords =>
      'a an the i me my we you your it its is are was were be been am do does did can could should would will to of in on at for from with by and or but not no so as if than then too very just also how what why when where which who this that these those there here into onto off up over again please want need get got let make turn set change stop using use between about after before while each other all any some more less song songs';

  @override
  String get settingsSearchConcepts =>
      'volume loud quiet loudness louder quieter|battery power background|data mobile cellular wifi|dark night oled black|text font size bigger larger smaller|offline download downloads cached';

  @override
  String get settingsSearchHint => 'Search settings';

  @override
  String settingsSearchNoResultsTitle(String query) {
    return 'Nothing Matches “$query”';
  }

  @override
  String get settingsSearchNoResultsSubtitle =>
      'Try describing what you want to change.';

  @override
  String get settingsSearchTryTitle => 'Try Searching For';

  @override
  String get settingsSearchSuggestions =>
      'Make Songs Louder|Save Mobile Data|Dark Mode|Free Up Space|Fade Between Songs|Stop Volume Jumps';

  @override
  String get settingsSearchNoneSuggestions => 'Dark Mode|Album Colors';

  @override
  String settingsSearchResultCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count settings',
      one: '1 setting',
    );
    return '$_temp0';
  }

  @override
  String settingsSearchMatched(String words) {
    return 'Matched “$words”';
  }

  @override
  String get settingsSearchValueOn => 'On';

  @override
  String get settingsSearchValueOff => 'Off';

  @override
  String get settingsSearchOpensHint => 'Opens a list';

  @override
  String settingsUnavailableItemsSubtitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items waiting for review',
      one: '1 item waiting for review',
    );
    return '$_temp0';
  }

  @override
  String get settingsRunQuickCustomizationTitle => 'Run Quick Customization';

  @override
  String get settingsRunQuickCustomizationSubtitle =>
      'Review your listening and appearance preferences.';

  @override
  String get desktopSettingsTitle => 'Desktop';

  @override
  String get desktopSettingsSubtitle =>
      'Window, navigation and keyboard shortcuts.';

  @override
  String get desktopSettingsWindowSection => 'Window';

  @override
  String get desktopSettingsKeyboardSection => 'Keyboard';

  @override
  String get settingsDesktopShortcutsTitle => 'Keyboard Shortcuts';

  @override
  String get settingsDesktopShortcutsSubtitle =>
      'Customize desktop key bindings';

  @override
  String get desktopShortcutsReset => 'Reset to Defaults';

  @override
  String get desktopShortcutsResetConfirmTitle => 'Reset Shortcuts?';

  @override
  String get desktopShortcutsResetConfirmMessage =>
      'Every shortcut goes back to its default key.';

  @override
  String get desktopShortcutsCustomizable => 'Customizable';

  @override
  String get desktopShortcutsBuiltIn => 'Built-In';

  @override
  String get desktopShortcutsCaptureSaved =>
      'Enter to save · Backspace to clear · Esc to cancel';

  @override
  String get desktopShortcutsCapturePrompt =>
      'Hold modifiers then press a key (e.g. Ctrl+Shift+F)';

  @override
  String get desktopShortcutsWaiting => 'Waiting for new input…';

  @override
  String get desktopShortcutsNotSet => 'Not Set';

  @override
  String get desktopShortcutsQuickSearchTitle => 'Quick Search';

  @override
  String get desktopShortcutsQuickSearchDescription =>
      'Open the quick-search overlay';

  @override
  String get desktopShortcutsFocusSearchTitle => 'Focus Search';

  @override
  String get desktopShortcutsFocusSearchDescription =>
      'Navigate to search and focus the input';

  @override
  String get desktopShortcutsToggleQueueTitle => 'Toggle Queue';

  @override
  String get desktopShortcutsToggleQueueDescription =>
      'Show or hide the playback queue';

  @override
  String get desktopShortcutsGoHomeTitle => 'Go to Home';

  @override
  String get desktopShortcutsGoHomeDescription => 'Navigate to the home screen';

  @override
  String get desktopShortcutsGoLibraryTitle => 'Go to Library';

  @override
  String get desktopShortcutsGoLibraryDescription => 'Navigate to the library';

  @override
  String get desktopShortcutsGoSearchTitle => 'Go to Search';

  @override
  String get desktopShortcutsGoSearchDescription => 'Navigate to search';

  @override
  String get desktopShortcutsGoSettingsTitle => 'Go to Settings';

  @override
  String get desktopShortcutsGoSettingsDescription => 'Open settings';

  @override
  String get desktopShortcutsToggleNowPlayingTitle => 'Close Overlay';

  @override
  String get desktopShortcutsToggleNowPlayingDescription =>
      'Close the top-most panel, overlay or dialog';

  @override
  String get desktopShortcutsPlayPauseTitle => 'Play / Pause';

  @override
  String get desktopShortcutsTogglePlaybackDescription => 'Toggle playback';

  @override
  String get desktopShortcutsNextTrackTitle => 'Next Track';

  @override
  String get desktopShortcutsNextTrackDescription => 'Skip to next track';

  @override
  String get desktopShortcutsPreviousTrackTitle => 'Previous Track';

  @override
  String get desktopShortcutsPreviousTrackDescription =>
      'Skip to previous track';

  @override
  String get desktopShortcutsRefreshLibraryTitle => 'Refresh Library';

  @override
  String get desktopShortcutsRefreshLibraryDescription =>
      'Sync new changes to the library';

  @override
  String get desktopShortcutsForceRescanTitle => 'Force Full Rescan';

  @override
  String get desktopShortcutsForceRescanDescription =>
      'Force a complete rescan of all library files';

  @override
  String get desktopShortcutsSpeedUpTitle => 'Increase Playback Speed';

  @override
  String get desktopShortcutsSpeedUpDescription => 'Speed up playback by 0.10×';

  @override
  String get desktopShortcutsSpeedDownTitle => 'Decrease Playback Speed';

  @override
  String get desktopShortcutsSpeedDownDescription =>
      'Slow down playback by 0.10×';

  @override
  String get desktopShortcutsSpeedResetTitle => 'Reset Playback Speed';

  @override
  String get desktopShortcutsSpeedResetDescription =>
      'Return playback to 1.00× speed';

  @override
  String get desktopShortcutsSpace => 'Space';

  @override
  String get desktopShortcutsPreviousBindingMac => '← or Option+,';

  @override
  String get desktopShortcutsPreviousBinding => '← or Alt+';

  @override
  String get desktopShortcutsNextBindingMac => '→ or Option+.';

  @override
  String get desktopShortcutsNextBinding => '→ or Alt+.';

  @override
  String get desktopShortcutsDismissOverlayTitle => 'Dismiss Overlay';

  @override
  String get desktopShortcutsDismissOverlayDescription =>
      'Close the topmost overlay or dialog';

  @override
  String get desktopShortcutsEscape => 'Esc';

  @override
  String get settingsDesktopWorkspaceSubtitle =>
      'Desktop workspace controls and app preferences';

  @override
  String get privacyAccountsTitle => 'Accounts and Credentials';

  @override
  String get privacyAccountsBody =>
      'Navis connects directly to the Subsonic or OpenSubsonic servers you configure. Server addresses and usernames are stored in the app database. Your server password and ListenBrainz token are stored in the platform\'s secure credential store when available. A Last.fm API key you enter yourself is stored in the app database.';

  @override
  String get privacyScrobblingTitle => 'External Scrobbling';

  @override
  String get privacyScrobblingBody =>
      'With a validated ListenBrainz token, Navis sends listening activity for played tracks to ListenBrainz while Scrobbling is on. This can include track title, artist, album, duration, play time and now-playing status. While Likes is on, songs you like are sent as loved. Your ListenBrainz token stays on your device.';

  @override
  String get privacyDownloadsTitle => 'Downloads and Cache';

  @override
  String get privacyDownloadsBody =>
      'Offline downloads, playback cache, artwork, lyrics, and library metadata are stored on your device so playback and browsing can work without repeatedly fetching the same data. You can clear cache data from Settings.';

  @override
  String get privacyDiagnosticsTitle => 'Diagnostics';

  @override
  String get privacyDiagnosticsBody =>
      'Navis avoids logging raw credentials and redacts sensitive authentication values from diagnostics. Network errors may still include service names or non-secret request context needed to troubleshoot failures. Startup details stay on this device until you copy them. Recent warnings and errors stay in memory on this device until you save them.';

  @override
  String get privacySummary =>
      'Navis does not operate a central account service for your music library. Data is exchanged with your servers and with the online services you leave on in Settings › Integrations.';

  @override
  String get privacyReadFullPolicy => 'Full Privacy Policy';

  @override
  String get syncSettingsTitle => 'Sync Settings';

  @override
  String get syncSettingsNeverSynced => 'Never synced';

  @override
  String get syncSettingsAutomaticSection => 'Automatic Sync';

  @override
  String get syncSettingsLibrarySection => 'Library';

  @override
  String get syncSettingsDetailsTitle => 'Sync details';

  @override
  String get syncSettingsReviewAction => 'Review';

  @override
  String syncSettingsHeroLastChecked(Object when) {
    return 'Last checked $when';
  }

  @override
  String get syncSettingsHeroNeverChecked => 'Not checked yet';

  @override
  String syncSettingsHeroNextCheck(Object when) {
    return 'Next check $when';
  }

  @override
  String get syncSettingsHeroManualOnly => 'Manual checks only';

  @override
  String get syncSettingsStatusIdle => 'Idle';

  @override
  String get syncSettingsStatusSucceeded => 'Last sync succeeded';

  @override
  String get syncSettingsStatusPartial => 'Sync paused with work remaining';

  @override
  String get syncSettingsStatusDeferred => 'Sync deferred';

  @override
  String get syncSettingsStatusCancelled => 'Sync cancelled; work saved';

  @override
  String get syncSettingsStatusFailed => 'Last sync failed';

  @override
  String get syncSettingsFailureDescription =>
      'Could not refresh your library. Check your connection and try again.';

  @override
  String get syncSettingsPlanLabel => 'Sync Plan';

  @override
  String get syncSettingsPendingWorkLabel => 'Pending Work';

  @override
  String syncSettingsPendingWorkValue(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString tasks pending',
      one: '1 task pending',
    );
    return '$_temp0';
  }

  @override
  String get syncSettingsCatalogUpdateLabel => 'Catalog Update';

  @override
  String syncSettingsCatalogUpdateValue(Object milliseconds) {
    return '$milliseconds ms';
  }

  @override
  String get syncSettingsLastRunLabel => 'Last Run';

  @override
  String syncSettingsLastRunValue(int requests, String bytes) {
    final intl.NumberFormat requestsNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String requestsString = requestsNumberFormat.format(requests);

    String _temp0 = intl.Intl.pluralLogic(
      requests,
      locale: localeName,
      other: '$requestsString requests',
      one: '1 request',
    );
    return '$_temp0 • $bytes';
  }

  @override
  String get syncSettingsNextAutomaticCheckScheduling => 'Scheduling…';

  @override
  String get syncSettingsNextRetryLabel => 'Automatic Retry After Failure';

  @override
  String get syncSettingsLastCatalogUpdateLabel => 'Last Catalog Update';

  @override
  String get syncSettingsLastAuxiliaryUpdateLabel =>
      'Starred and Playlist Headers';

  @override
  String get syncSettingsLastLibraryChangeLabel => 'Last Library Change';

  @override
  String get syncSettingsAndroidBackgroundTitle => 'Android Background Sync';

  @override
  String get syncSettingsAndroidBackgroundDisabled =>
      'Foreground checks remain available. Android background scheduling is disabled for this app build while its reliability certification is incomplete.';

  @override
  String get syncSettingsAndroidBackgroundManual =>
      'Manual-only sync has no Android background schedule.';

  @override
  String syncSettingsAndroidBackgroundCadence(Object minutes) {
    return 'Requested cadence: every $minutes minutes. Android may delay runs to meet system conditions.';
  }

  @override
  String get syncSettingsAndroidBackgroundLastAttempt => 'Last Android Attempt';

  @override
  String get syncSettingsAndroidBackgroundNoAttempt =>
      'No Android attempt recorded yet.';

  @override
  String get syncSettingsAndroidBackgroundWaitingUnmetered =>
      'Waiting for an unmetered network.';

  @override
  String get syncSettingsAndroidBackgroundDeferredSetup =>
      'waiting for first setup';

  @override
  String syncSettingsAndroidBackgroundOutcome(Object outcome) {
    return 'Outcome: $outcome';
  }

  @override
  String syncSettingsCatalogPromotionRemovalSummary(
    int artists,
    int albums,
    int songs,
  ) {
    final intl.NumberFormat artistsNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String artistsString = artistsNumberFormat.format(artists);
    final intl.NumberFormat albumsNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String albumsString = albumsNumberFormat.format(albums);
    final intl.NumberFormat songsNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String songsString = songsNumberFormat.format(songs);

    String _temp0 = intl.Intl.pluralLogic(
      artists,
      locale: localeName,
      other: '$artistsString artists',
      one: '1 artist',
    );
    String _temp1 = intl.Intl.pluralLogic(
      albums,
      locale: localeName,
      other: '$albumsString albums',
      one: '1 album',
    );
    String _temp2 = intl.Intl.pluralLogic(
      songs,
      locale: localeName,
      other: '$songsString songs',
      one: '1 song',
    );
    return 'The last library update removed $_temp0, $_temp1 and $_temp2.';
  }

  @override
  String syncSettingsStarredReconciliationRemovalSummary(
    int artists,
    int albums,
    int songs,
  ) {
    final intl.NumberFormat artistsNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String artistsString = artistsNumberFormat.format(artists);
    final intl.NumberFormat albumsNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String albumsString = albumsNumberFormat.format(albums);
    final intl.NumberFormat songsNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String songsString = songsNumberFormat.format(songs);

    String _temp0 = intl.Intl.pluralLogic(
      artists,
      locale: localeName,
      other: '$artistsString artists',
      one: '1 artist',
    );
    String _temp1 = intl.Intl.pluralLogic(
      albums,
      locale: localeName,
      other: '$albumsString albums',
      one: '1 album',
    );
    String _temp2 = intl.Intl.pluralLogic(
      songs,
      locale: localeName,
      other: '$songsString songs',
      one: '1 song',
    );
    return 'Removed from Liked after the server confirmed the change: $_temp0, $_temp1 and $_temp2.';
  }

  @override
  String syncSettingsDegradation(Object category) {
    return 'Degraded domain: $category';
  }

  @override
  String syncSettingsStrategy(Object strategy, Object reason) {
    return 'Strategy: $strategy — $reason';
  }

  @override
  String syncSettingsPendingWork(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString resumable tasks pending',
      one: '1 resumable task pending',
    );
    return '$_temp0';
  }

  @override
  String syncSettingsPendingAlbumDetails(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$countString albums\' track lists haven\'t been fetched yet. They load when you open them or during upcoming checks.',
      one: '1 album\'s track list hasn\'t been fetched yet. It loads when you open it or during the next check.',
    );
    return '$_temp0';
  }

  @override
  String syncSettingsIncompleteAlbumDetails(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$countString albums\' track lists couldn\'t be loaded because the server\'s details for them are incomplete, such as a song count that doesn\'t match their songs. A server rescan usually fixes this.',
      one: '1 album\'s track list couldn\'t be loaded because the server\'s details for it are incomplete, such as a song count that doesn\'t match its songs. A server rescan usually fixes this.',
    );
    return '$_temp0';
  }

  @override
  String syncSettingsCandidate(String status) {
    return 'Prepared library update: $status';
  }

  @override
  String syncSettingsCarriedForward(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString unavailable albums kept from the previous catalog',
      one: '1 unavailable album kept from the previous catalog',
    );
    return '$_temp0';
  }

  @override
  String syncSettingsApplyDuration(Object milliseconds) {
    return 'Catalog applied in $milliseconds ms';
  }

  @override
  String syncSettingsUsage(int requests, String bytes) {
    final intl.NumberFormat requestsNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String requestsString = requestsNumberFormat.format(requests);

    String _temp0 = intl.Intl.pluralLogic(
      requests,
      locale: localeName,
      other: '$requestsString requests',
      one: '1 request',
    );
    return 'Last run: $_temp0 • $bytes';
  }

  @override
  String get syncSettingsSyncLibraryNow => 'Sync Library Now';

  @override
  String get syncSettingsFreshnessCurrent => 'Current';

  @override
  String get syncSettingsFreshnessPending => 'Verification Pending';

  @override
  String get syncSettingsFreshnessRepair => 'Repair Recommended';

  @override
  String syncSettingsRemainingVerification(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString artists remain to verify',
      one: '1 artist remains to verify',
    );
    return '$_temp0';
  }

  @override
  String syncSettingsIdentitySummary(int canonicalized, int ambiguous) {
    final intl.NumberFormat canonicalizedNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String canonicalizedString = canonicalizedNumberFormat.format(
      canonicalized,
    );
    final intl.NumberFormat ambiguousNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String ambiguousString = ambiguousNumberFormat.format(ambiguous);

    String _temp0 = intl.Intl.pluralLogic(
      canonicalized,
      locale: localeName,
      other: '$canonicalizedString cached songs canonicalized',
      one: '1 cached song canonicalized',
    );
    String _temp1 = intl.Intl.pluralLogic(
      ambiguous,
      locale: localeName,
      other: '$ambiguousString ambiguous matches retained',
      one: '1 ambiguous match retained',
    );
    return '$_temp0; $_temp1';
  }

  @override
  String get syncSettingsIntervalLabel => 'Auto-Sync Interval';

  @override
  String get syncSettingsIntervalManual => 'Manual Only';

  @override
  String syncSettingsIntervalMinutes(int minutes) {
    final intl.NumberFormat minutesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String minutesString = minutesNumberFormat.format(minutes);

    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: 'Every $minutesString minutes',
      one: 'Every minute',
    );
    return '$_temp0';
  }

  @override
  String syncSettingsIntervalHours(int hours) {
    final intl.NumberFormat hoursNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String hoursString = hoursNumberFormat.format(hours);

    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'Every $hoursString hours',
      one: 'Every hour',
    );
    return '$_temp0';
  }

  @override
  String get syncSettingsIntervalDescription =>
      'How often the library syncs automatically in the background.';

  @override
  String get syncSettingsBackgroundUnmeteredOnlyLabel =>
      'Background Sync Only on Unmetered Networks';

  @override
  String get syncSettingsBackgroundUnmeteredOnlyDescription =>
      'On mobile or metered Wi-Fi, Navis checks for updates with a single lightweight request and waits for unmetered data before downloading catalog changes.';

  @override
  String get syncSettingsUpdatesAvailable =>
      'Library updates are available and waiting for an unmetered connection.';

  @override
  String get syncSettingsUpdatesAvailableMetered =>
      'Library updates are available. Use mobile data now or wait for unmetered Wi-Fi.';

  @override
  String get syncSettingsSyncUsingMobileData => 'Sync Using Mobile Data';

  @override
  String get syncSettingsRepairLibraryMetadata => 'Repair Library';

  @override
  String get syncSettingsRepairLibraryMetadataDescription =>
      'Reconcile your local library with the server. Keeps downloads, streaming cache, and artwork.';

  @override
  String get syncSettingsRepairLibraryMetadataRunning => 'Repairing library...';

  @override
  String syncSettingsRepairDeletionConfirmationPending(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$countString items the server no longer has are waiting for your confirmation before Navis removes them from the local library.',
      one: '1 item the server no longer has is waiting for your confirmation before Navis removes it from the local library.',
    );
    return '$_temp0';
  }

  @override
  String get syncSettingsRepairDeletionConfirmationTitle =>
      'Confirm Library Repair';

  @override
  String syncSettingsRepairDeletionConfirmationBody(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'The server no longer reports $countString items. Applying this repair will remove them from Navis\'s local library.',
      one: 'The server no longer reports 1 item. Applying this repair will remove it from Navis\'s local library.',
    );
    return '$_temp0 Downloads and cached audio are kept.';
  }

  @override
  String get syncSettingsRepairDeletionConfirmationAction =>
      'Apply Library Repair';

  @override
  String get syncSettingsRepairDiscardCandidate => 'Discard Repair Candidate';

  @override
  String get syncSettingsRepairDiscardCandidateTitle =>
      'Discard Pending Library Repair?';

  @override
  String get syncSettingsRepairDiscardCandidateBody =>
      'This removes the uncommitted repair candidate and its deletion confirmation. Your current local library, downloads, and cached audio stay unchanged.';

  @override
  String get syncSettingsRepairDiscardCandidateBusy =>
      'The repair candidate could not be discarded. It may have changed or a sync may be running.';

  @override
  String get syncSettingsRepairMeteredConfirmTitle =>
      'Repair Library on Mobile Data?';

  @override
  String get syncSettingsRepairMeteredConfirmBody =>
      'Repairing your library can download a large amount of metadata over your current connection.';

  @override
  String get syncSettingsRepairMeteredConfirmAction => 'Repair on Mobile Data';

  @override
  String get cacheSettingsResetLibraryCache => 'Reset Caches & Rebuild Library';

  @override
  String get cacheSettingsResetLibraryCacheDescription =>
      'Clear local streaming and artwork caches plus library metadata, then rebuild from the server. Downloaded music is kept.';

  @override
  String get cacheSettingsResetLibraryCacheConfirmTitle =>
      'Reset Caches & Rebuild Library?';

  @override
  String get cacheSettingsResetLibraryCacheConfirmBody =>
      'This permanently deletes your streaming cache, cover art cache, and local library metadata. Downloaded music will be kept. Navis will then rebuild your library from the server.';

  @override
  String get cacheSettingsResetLibraryCacheConfirmAction =>
      'Reset Caches & Rebuild';

  @override
  String get cacheSettingsResetLibraryCacheMeteredConfirmTitle =>
      'Rebuild Library on Mobile Data?';

  @override
  String get cacheSettingsResetLibraryCacheMeteredConfirmBody =>
      'Rebuilding your library can download a large amount of metadata over your current connection.';

  @override
  String get cacheSettingsResetLibraryCacheMeteredConfirmAction =>
      'Rebuild on Mobile Data';

  @override
  String get playbackSettingsLoadError => 'Could Not Load Playback Settings';

  @override
  String get playbackSettingsSoundSectionTitle => 'Sound';

  @override
  String get playbackSettingsWifiSectionTitle => 'Wi-Fi Streaming';

  @override
  String get playbackSettingsWifiQualityLabel => 'Max Bitrate';

  @override
  String get playbackSettingsWifiFormatLabel => 'Preferred Format';

  @override
  String get playbackSettingsCellularSectionTitle => 'Cellular Streaming';

  @override
  String get playbackSettingsCellularQualityLabel => 'Max Bitrate';

  @override
  String get playbackSettingsCellularFormatLabel => 'Preferred Format';

  @override
  String get playbackSettingsMeteredSectionTitle => 'Metered Connection';

  @override
  String get playbackSettingsCachedFirstTitle =>
      'Play Cached Copies at Any Quality';

  @override
  String get playbackSettingsCachedFirstSubtitle =>
      'Use a song already cached on this device even if its quality differs from your streaming setting. Downloads always play from your device. On mobile data a cached copy is always preferred.';

  @override
  String get playbackSettingsCachedFirstMeteredSubtitle =>
      'Use a song already cached on this device even if its quality differs from your streaming setting. Downloads always play from your device. On a metered connection a cached copy is always preferred.';

  @override
  String get playbackSettingsScrobbleTitle => 'Enable Scrobbling';

  @override
  String get playbackSettingsScrobbleSubtitle =>
      'Report tracks you play to the server (now-playing and play counts). Disable to listen anonymously.';

  @override
  String get playbackSettingsFastSeekingTitle => 'Fast Seeking';

  @override
  String get playbackSettingsFastSeekingSubtitle =>
      'Seeking ahead in a lossless song that is still downloading plays a high-quality compressed stream right away. Lossless returns on the next play.';

  @override
  String get playbackSettingsLyricWhileSeekingTitle =>
      'Show Lyric Line While Seeking';

  @override
  String get playbackSettingsLyricWhileSeekingSubtitle =>
      'Dragging the seek bar shows the lyric line at that position, when the song has synced lyrics.';

  @override
  String get playbackSettingsLyricFollowSeekingTitle => 'Lyrics Follow Seeking';

  @override
  String get playbackSettingsLyricFollowSeekingSubtitle =>
      'Dragging the seek bar moves synced lyrics on screen to that position.';

  @override
  String get playbackSettingsLargeSeekTimeTitle => 'Large Seek Time';

  @override
  String get playbackSettingsLargeSeekTimeSubtitle =>
      'With lyrics open, dragging the seek bar shows the time in place of the title.';

  @override
  String get playbackSettingsPrefetchNextTitle =>
      'Prefetch the next song on mobile data';

  @override
  String get playbackSettingsPrefetchNextSubtitle =>
      'Download the next song ahead of time even on mobile data or a metered connection, so the song change is seamless.';

  @override
  String get playbackSettingsPrefetchNextMeteredTitle =>
      'Prefetch the next song on a metered connection';

  @override
  String get playbackSettingsPrefetchNextMeteredSubtitle =>
      'Download the next song ahead of time even on a metered connection, so the song change is seamless.';

  @override
  String get playbackSettingsPrefetchNextOffTitle => 'Turn off prefetching?';

  @override
  String get playbackSettingsPrefetchNextOffMessage =>
      'Playback will feel worse on mobile data: the next song starts slower, and seeking right after a song change may wait on the network.';

  @override
  String get playbackSettingsPrefetchNextOffMeteredMessage =>
      'Playback will feel worse on a metered connection: the next song starts slower, and seeking right after a song change may wait on the network.';

  @override
  String get playbackSettingsPrefetchNextOffConfirm => 'Turn off';

  @override
  String get playbackSettingsGaplessTitle => 'Enable Gapless Playback';

  @override
  String get playbackSettingsGaplessSubtitle =>
      'Preload tracks to reduce gaps between songs.';

  @override
  String get playbackSettingsResetAction => 'Reset Defaults';

  @override
  String get playbackSettingsQualityOriginal => 'Original Quality';

  @override
  String playbackSettingsQualityKbps(int kbps) {
    return '$kbps kbps';
  }

  @override
  String get playbackSettingsFormatOriginal => 'Server Default';

  @override
  String get playbackSettingsSaveFailure =>
      'Could not save playback settings. Try again.';

  @override
  String get playbackSettingsResetFailure =>
      'Could not reset playback settings. Try again.';

  @override
  String get playbackSettingsCrossfadeEnableTitle => 'Enable Cross-Fade';

  @override
  String get playbackSettingsCrossfadeEnableSubtitle =>
      'Smoothly blend the end of one track into the start of the next. On mobile data it only blends into downloaded or cached songs.';

  @override
  String get playbackSettingsCrossfadeEnableMeteredSubtitle =>
      'Smoothly blend the end of one track into the start of the next. On a metered connection it only blends into downloaded or cached songs.';

  @override
  String playbackSettingsCrossfadeDurationLabel(int seconds) {
    return 'Duration: ${seconds}s';
  }

  @override
  String get playbackSettingsCrossfadeTypeLabel => 'Cross-Fade Mode';

  @override
  String get playbackSettingsCrossfadeTypeNormal => 'Normal';

  @override
  String get playbackSettingsCrossfadeTypeNormalDescription =>
      'Cross-fade between every track.';

  @override
  String get playbackSettingsCrossfadeTypeSmart => 'Smart';

  @override
  String get playbackSettingsCrossfadeTypeSmartDescription =>
      'Only cross-fade between tracks from different albums.';

  @override
  String get playbackSettingsVolumeSectionTitle => 'Volume';

  @override
  String get playbackVolumeSemanticLabel => 'Playback volume';

  @override
  String get playbackMuteTooltip => 'Mute Playback';

  @override
  String get playbackUnmuteTooltip => 'Unmute Playback';

  @override
  String get playbackSettingsReplayGainModeLabel => 'ReplayGain Mode';

  @override
  String get playbackSettingsReplayGainModeOff => 'Off';

  @override
  String get playbackSettingsReplayGainModeOffDescription =>
      'No volume normalization applied.';

  @override
  String get playbackSettingsReplayGainModeSmart => 'Smart';

  @override
  String get playbackSettingsReplayGainModeSmartDescription =>
      'Uses album levels when songs from one album play in a row, and track levels otherwise.';

  @override
  String get playbackSettingsReplayGainModeTrack => 'Track';

  @override
  String get playbackSettingsReplayGainModeTrackDescription =>
      'Every song is levelled on its own. Best for shuffle and playlists.';

  @override
  String get playbackSettingsReplayGainModeAlbum => 'Album';

  @override
  String get playbackSettingsReplayGainModeAlbumDescription =>
      'A whole album is levelled together, so its quiet and loud songs stay as the artist set them. Best for playing whole albums.';

  @override
  String get playbackSettingsReplayGainIntro =>
      'ReplayGain turns loud songs down so they all play at a similar volume. It never turns songs up, so overall volume may sound lower: turn the volume up to compensate.';

  @override
  String get playbackSettingsReplayGainIntroBoost =>
      'ReplayGain plays every song at a similar volume. It turns loud songs down, and turns quiet songs up only as far as their peak level allows without distortion. Loud goes further, using a limiter to keep peaks from clipping. Songs without ReplayGain data are never turned up.';

  @override
  String get playbackSettingsReplayGainIntroBoostNoLimiter =>
      'ReplayGain plays every song at a similar volume. It turns loud songs down, and turns quiet songs up only as far as their peak level allows without distortion. Songs without ReplayGain data are never turned up.';

  @override
  String get playbackSettingsLoudnessLabel => 'Loudness';

  @override
  String get playbackSettingsLoudnessQuiet => 'Quiet';

  @override
  String get playbackSettingsLoudnessQuietSubtitle =>
      '−18 LUFS · ReplayGain reference level, most headroom';

  @override
  String get playbackSettingsLoudnessNormal => 'Normal';

  @override
  String get playbackSettingsLoudnessNormalSubtitle =>
      '−14 LUFS · Like Spotify and YouTube\'s default level';

  @override
  String get playbackSettingsLoudnessLoud => 'Loud';

  @override
  String get playbackSettingsLoudnessLoudSubtitle =>
      '−11 LUFS · A limiter keeps peaks from clipping';

  @override
  String get playbackSettingsLoudnessLoudSubtitleNoLimiter =>
      '−11 LUFS · Raises songs as far as their peaks allow';

  @override
  String get playbackSettingsLoudnessLoudSubtitleNoBoost => '−11 LUFS';

  @override
  String get playbackSettingsLoudnessCustom => 'Custom';

  @override
  String playbackSettingsLoudnessCustomSubtitle(String lufs, String offset) {
    return '$lufs LUFS · $offset dB from the ReplayGain reference';
  }

  @override
  String get playbackSettingsLoudnessNoBoost =>
      'This device can only turn songs down, so louder presets reduce the turn-down.';

  @override
  String playbackSettingsReplayGainCoverage(
    int percent,
    int total,
    int withData,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'songs have',
      one: 'song has',
    );
    return '$percent% of your $_temp0 ReplayGain data ($withData of $total).';
  }

  @override
  String playbackSettingsReplayGainCoverageRest(String kind, String level) {
    String _temp0 = intl.Intl.selectLogic(kind, {
      'automatic': 'The rest, and online songs, play at $level dB (Automatic).',
      'other': 'The rest, and online songs, play at $level dB (fixed level).',
    });
    return '$_temp0';
  }

  @override
  String get playbackSettingsReplayGainCoverageOff => 'ReplayGain is off.';

  @override
  String get playbackSettingsReplayGainCoverageTip =>
      'Tag your files with rsgain or MusicBrainz Picard, then rescan your library, to cover the rest.';

  @override
  String get playbackSettingsReplayGainUntaggedLabel => 'Untagged songs';

  @override
  String playbackSettingsReplayGainUntaggedAutomatic(String level) {
    return 'Automatic ($level dB)';
  }

  @override
  String playbackSettingsReplayGainUntaggedFixed(String level) {
    return '$level dB';
  }

  @override
  String get playbackSettingsReplayGainUntaggedSubtitle =>
      'Level for songs with no ReplayGain data, including songs from online sources, so they don\'t play louder than tagged ones. Automatic uses your library\'s typical level.';

  @override
  String get playbackSettingsPlaybackSpeedLabel => 'Playback Speed';

  @override
  String get playbackSettingsFullscreenLyricsTitle => 'Fullscreen Mode Lyrics';

  @override
  String get playbackSettingsFullscreenLyricsSubtitle =>
      'Open lyrics in fullscreen directly from Now Playing.';

  @override
  String get playbackSettingsQueueSectionTitle => 'Queue';

  @override
  String get playbackSettingsTransitionsSectionTitle => 'Transitions';

  @override
  String get playbackSettingsStreamingSectionTitle => 'Streaming Quality';

  @override
  String get playbackSettingsLyricsSectionTitle => 'Lyrics';

  @override
  String get playbackSettingsScrobblingSectionTitle => 'Scrobbling';

  @override
  String get playbackSettingsFooterSaving => 'Saving changes…';

  @override
  String get playbackSettingsFooterIdle => 'Changes save automatically';

  @override
  String get playbackSettingsQueueEndLabel => 'When the queue ends';

  @override
  String get playbackSettingsQueueEndStartAgain => 'Start again from the top';

  @override
  String get playbackSettingsQueueEndStop => 'Stop';

  @override
  String get playbackSettingsQueueEndHint =>
      'Sets the repeat mode a new queue starts with. You can still change repeat for the queue that is playing.';

  @override
  String get playbackSettingsAlbumQueueTitle => 'Album Queue';

  @override
  String get playbackSettingsAlbumQueueSubtitle =>
      'Tapping a track in an album or playlist queues the whole list and starts playback at that track.';

  @override
  String get playbackSettingsExperimentalTitle => 'Experimental';

  @override
  String get playbackSettingsLikedQueueTitle => 'Liked Queue';

  @override
  String get playbackSettingsLikedQueueSubtitle =>
      'Tapping a track on the Liked page queues all your liked songs and starts at that track.';

  @override
  String get homeLoadErrorTitle => 'Could Not Load Section';

  @override
  String get weeklyPlaylistTitle => 'ListenBrainz Weekly';

  @override
  String get weeklyPlaylistJamsTitle => 'Weekly Jams';

  @override
  String get weeklyPlaylistExplorationTitle => 'Weekly Exploration';

  @override
  String get weeklyPlaylistServiceName => 'ListenBrainz';

  @override
  String get weeklyPlaylistLoadError => 'Could Not Load Weekly Playlist';

  @override
  String get weeklyPlaylistUnavailableTitle => 'No Weekly Playlist Available';

  @override
  String get weeklyPlaylistUnavailableSubtitle =>
      'Refresh to check for a new playlist.';

  @override
  String get weeklyPlaylistMatchAction => 'Match';

  @override
  String get weeklyPlaylistMatchError =>
      'Could not match this playlist. Try again.';

  @override
  String weeklyPlaylistTrackCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tracks',
      one: '1 track',
      zero: 'No tracks',
    );
    return '$_temp0';
  }

  @override
  String weeklyPlaylistAvailableMatching(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tracks available, matching',
      one: '1 track available, matching',
      zero: 'No tracks available, matching',
    );
    return '$_temp0';
  }

  @override
  String weeklyPlaylistAvailableCount(int matched, int total) {
    return '$matched of $total available';
  }

  @override
  String get weeklyPlaylistMatching => 'Matching';

  @override
  String weeklyPlaylistMatchingProgress(int done, int total) {
    return 'Matching $done of $total';
  }

  @override
  String get weeklyPlaylistSearchAction => 'Search';

  @override
  String get weeklyPlaylistAmbiguousMatch => 'Ambiguous Match';

  @override
  String get weeklyPlaylistTrackUnavailable => 'Not available on your server';

  @override
  String get weeklyPlaylistTrackUnavailableShort => 'Not on Server';

  @override
  String get weeklyPlaylistAmbiguousMatchShort => 'Unclear Match';

  @override
  String get homeTrendingTitle => 'Trending Now';

  @override
  String trendingPlaylistMeta(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs',
      one: '1 song',
    );
    return 'Deezer chart • $_temp0';
  }

  @override
  String get trendingServiceName => 'Deezer';

  @override
  String get trendingEmptyTitle => 'No Trending Songs';

  @override
  String get trendingEmptySubtitle =>
      'Trending Now appears once your library has synced and Deezer\'s chart can be read.';

  @override
  String get trendingErrorTitle => 'Could Not Load Trending';

  @override
  String homeShowcasePlayTooltip(String album) {
    return 'Play $album';
  }

  @override
  String homeShowcaseAlbumSemantics(String album, String artist) {
    return 'Album, $album by $artist';
  }

  @override
  String get homeRecentlyLikedAlbumsTitle => 'Recently Liked Albums';

  @override
  String get homeRecentlyAddedTitle => 'Recently Added';

  @override
  String get homeRandomAlbumListTitle => 'Random Albums';

  @override
  String get homeNewReleasesTitle => 'New Releases';

  @override
  String get homeFrequentTitle => 'Frequent Albums';

  @override
  String get homeRandomTitle => 'You Might Like';

  @override
  String get homeRandomEmptySubtitle =>
      'Like more songs or pull to refresh to discover new picks.';

  @override
  String get homeStarredTitle => 'Liked Tracks';

  @override
  String get homeMostPlayedTracksTitle => 'Most Played Tracks';

  @override
  String get homeRecentlyPlayedTracksTitle => 'Recently Played Tracks';

  @override
  String get homeRecentlyPlayedAlbumsTitle => 'Recently Played Albums';

  @override
  String get radioTitle => 'Radio';

  @override
  String get radioEmptyTitle => 'No Radio Stations Found';

  @override
  String get radioEmptySubtitle =>
      'Add a station to this device, or add internet radio stations on your server.';

  @override
  String radioFilteredEmptyTitle(String query) {
    return 'No Stations Match “$query”';
  }

  @override
  String get radioFilterHint => 'Search stations...';

  @override
  String get radioFilteredEmptySubtitle =>
      'Try a different filter, or show all stations.';

  @override
  String get radioFilteredEmptyAction => 'Show All Stations';

  @override
  String get radioLoadErrorTitle => 'Could Not Load Radio Stations';

  @override
  String get radioUnsupportedMessage =>
      'This server does not expose internet radio station endpoints.';

  @override
  String get radioStopStation => 'Stop Radio';

  @override
  String get radioAddStation => 'Add Station';

  @override
  String get radioEditStation => 'Edit Station';

  @override
  String get radioDeleteStation => 'Delete Station';

  @override
  String get radioSectionDevice => 'On This Device';

  @override
  String get radioSectionServer => 'On Your Server';

  @override
  String get radioEditorNameLabel => 'Name';

  @override
  String get radioEditorStreamUrlLabel => 'Stream URL';

  @override
  String get radioEditorHomepageLabel => 'Homepage (Optional)';

  @override
  String get radioEditorNameError => 'Enter a name for this station.';

  @override
  String get radioEditorUrlError =>
      'Enter a full address starting with http:// or https://.';

  @override
  String get radioEditorSaveToServer => 'Save on Server';

  @override
  String get radioEditorSaveToServerHint =>
      'Visible to every user on this server. Off keeps the station on this device only.';

  @override
  String get radioChangedWhileSaving =>
      'Station changed while saving; the device copy was kept';

  @override
  String get radioEditorSaveFailed => 'Could not save this station. Try again.';

  @override
  String get radioDeleteTitle => 'Delete Station?';

  @override
  String get radioDeleteScopeDevice => 'Saved on this device only.';

  @override
  String get radioDeleteScopeServer =>
      'This removes the station from the server for everyone.';

  @override
  String get radioDeleteFailed => 'Could not delete this station. Try again.';

  @override
  String get radioPlaybackError => 'Could not play this radio station.';

  @override
  String get radioStreamUnavailable => 'Radio stream unavailable.';

  @override
  String get radioNowPlaying => 'Now playing on radio';

  @override
  String get radioLive => 'LIVE';

  @override
  String get serverSettingsTitle => 'Server Information';

  @override
  String get serverSettingsLoadError => 'Could Not Load Server Settings.';

  @override
  String get serverSettingsSaveError => 'Failed to save. Please try again.';

  @override
  String get serverSettingsNotAuthenticated =>
      'No active server session. Sign in to manage server settings.';

  @override
  String get serverSettingsAddressesSection => 'Addresses';

  @override
  String get serverSettingsAccountSection => 'Account';

  @override
  String get serverSettingsTechnicalDetails => 'Technical Details';

  @override
  String get serverSettingsRemoveSecondAddressTitle => 'Remove Second Address?';

  @override
  String get serverSettingsRemoveSecondAddressMessage =>
      'Navis will stop using this address. You can add it again at any time.';

  @override
  String get serverSettingsUrlLabel => 'URL';

  @override
  String get serverSettingsUsernameLabel => 'Username';

  @override
  String get serverSettingsApiVersionLabel => 'API Version';

  @override
  String get serverSettingsAuthModeLabel => 'Auth Mode';

  @override
  String get serverSettingsAuthModeToken => 'Token';

  @override
  String get serverSettingsAuthModeLegacy => 'Legacy Password';

  @override
  String get serverSettingsTestConnection => 'Test Connection';

  @override
  String get serverSettingsSave => 'Save';

  @override
  String get serverSettingsSignOut => 'Sign Out';

  @override
  String get serverSettingsSignOutKeepData => 'Sign Out (Keep Local Data)';

  @override
  String get serverSettingsSignOutWipeData => 'Sign Out and Clear Local Data';

  @override
  String get serverSettingsSignOutSuccess =>
      'Signed out. Local data was preserved.';

  @override
  String get serverSettingsSignOutWipeSuccess =>
      'Signed out and local data cleared.';

  @override
  String get serverSettingsSignOutError =>
      'Could not complete sign out. Try again.';

  @override
  String get configurationLastFmApiKeyLabel => 'API Key';

  @override
  String get configurationLastFmApiKeyHint => 'Paste your Last.fm API key here';

  @override
  String get configurationLastFmGetApiKey => 'Get API Key';

  @override
  String get configurationLastFmApiKeySaved => 'Last.fm API key saved.';

  @override
  String get configurationLastFmApiKeyInvalid => 'Invalid Last.fm API key.';

  @override
  String get configurationLastFmApiKeyRateLimited =>
      'Last.fm is rate limiting validation. Try again later.';

  @override
  String get configurationLastFmApiKeyValidationFailed =>
      'Could not validate this Last.fm API key.';

  @override
  String get configurationShowSecret => 'Show';

  @override
  String get configurationHideSecret => 'Hide';

  @override
  String get configurationClearSecret => 'Clear';

  @override
  String get configurationListenBrainzTokenLabel => 'User Token';

  @override
  String get configurationListenBrainzTokenRequired =>
      'Enter a ListenBrainz user token.';

  @override
  String get configurationListenBrainzTokenInvalid =>
      'Invalid ListenBrainz token.';

  @override
  String get configurationListenBrainzUnavailable =>
      'ListenBrainz is unavailable right now. Your token was not rejected. Check your connection or try again later.';

  @override
  String get configurationListenBrainzValidateAndSave => 'Validate and Save';

  @override
  String get configurationListenBrainzGetToken => 'Get Token';

  @override
  String get privacyOnlineServicesTitle => 'Online Services';

  @override
  String get privacyOnlineServicesBody =>
      'Besides your server, Navis can contact Deezer (artist, album and track names, plus images from Deezer\'s image servers), Last.fm (track and artist names, using your own API key), ListenBrainz (your listens and likes), LRCLIB (track details, to find lyrics), downloads.porthorion.com or GitHub (github.com, objects.githubusercontent.com and release-assets.githubusercontent.com for update checks and downloads, using your chosen source), GitHub (raw.githubusercontent.com and api.github.com for AutoEQ headphone profiles, only when you ask), internet radio stations (streams and now-playing info) and the sites your server links images from. You can turn each one off in Settings › Integrations. With Online services off, Navis only talks to your server.';

  @override
  String get privacyOpenIntegrations => 'Open Integrations';

  @override
  String get integrationsTitle => 'Integrations';

  @override
  String get integrationsSubtitle =>
      'Deezer, Last.fm, ListenBrainz and other online services.';

  @override
  String get integrationsMasterTitle => 'Online Services';

  @override
  String get integrationsMasterSubtitle =>
      'Off: Navis only talks to your server.';

  @override
  String get integrationsGroupDiscovery => 'Discovery';

  @override
  String get integrationsGroupListeningHistory => 'Listening History';

  @override
  String get integrationsGroupLyricsRadio => 'Lyrics & Radio';

  @override
  String get integrationsGroupNavis => 'Navis';

  @override
  String integrationsFeaturesOn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count features on',
      one: '1 feature on',
      zero: 'No features on',
    );
    return '$_temp0';
  }

  @override
  String get playbackSettingsScrobblingManagedIn => 'Managed in Integrations';

  @override
  String get integrationsServiceUpdates => 'Updates';

  @override
  String get integrationsServiceRadio => 'Internet Radio';

  @override
  String get integrationsServiceArtwork => 'Artwork';

  @override
  String integrationsServiceSwitchLabel(String service) {
    return 'Use $service';
  }

  @override
  String integrationsDeezerSends(String host) {
    return 'Sends artist, album and track names, and what you type in Search, to $host and loads images from Deezer\'s image servers.';
  }

  @override
  String integrationsLastFmSends(String host) {
    return 'Sends track and artist names to $host, using your own API key.';
  }

  @override
  String integrationsListenBrainzSends(String host) {
    return 'Sends your listens and likes to $host.';
  }

  @override
  String integrationsLrclibSends(String host) {
    return 'Sends track title, artist, album and duration to $host.';
  }

  @override
  String integrationsUpdatesSends(String host) {
    return 'Sends an app version check to $host.';
  }

  @override
  String get integrationsUpdateSourceTitle => 'Source';

  @override
  String get integrationsUpdateSourcePorthorion =>
      'Porthorion Downloads (downloads.porthorion.com)';

  @override
  String get integrationsUpdateSourceGithub => 'GitHub (github.com)';

  @override
  String get integrationsUpdateSourceHelper =>
      'GitHub can lag behind slightly. Updates are verified the same way.';

  @override
  String get integrationsUpdateSourceDevNote =>
      'Dev builds always update from downloads.porthorion.com.';

  @override
  String integrationsAutoEqSends(String host) {
    return 'Downloads headphone profiles from $host, only when you ask.';
  }

  @override
  String get integrationsRadioSends =>
      'Reads now-playing info from the station\'s server.';

  @override
  String get integrationsArtworkSends =>
      'Loads images your server links from other sites, such as artist photos.';

  @override
  String get integrationsFeatureDeezerTopSongsTitle => 'Top Songs';

  @override
  String get integrationsFeatureDeezerTopSongsSubtitle =>
      'Popular songs on artist pages.';

  @override
  String get integrationsFeatureDeezerArtistImagesTitle => 'Artist Photos';

  @override
  String get integrationsFeatureDeezerArtistImagesSubtitle =>
      'Header photo and fan count on artist pages.';

  @override
  String get integrationsFeatureDeezerSimilarArtistsTitle => 'Fans Also Like';

  @override
  String get integrationsFeatureDeezerSimilarArtistsSubtitle =>
      'Related artists on artist pages.';

  @override
  String get integrationsFeatureDeezerMissingAlbumsTitle => 'Missing Albums';

  @override
  String get integrationsFeatureDeezerMissingAlbumsSubtitle =>
      'An artist\'s albums that aren\'t on your server.';

  @override
  String get integrationsFeatureDeezerNewReleasesTitle => 'New Releases';

  @override
  String get integrationsFeatureDeezerNewReleasesSubtitle =>
      'New releases from your artists on Home.';

  @override
  String get integrationsFeatureDeezerTrendingTitle => 'Trending';

  @override
  String get integrationsFeatureDeezerTrendingSubtitle =>
      'Deezer\'s chart in Made for You and your playlists.';

  @override
  String get integrationsFeatureDeezerSearchRankingTitle =>
      'Rank search results by popularity';

  @override
  String get integrationsFeatureDeezerSearchRankingSubtitle =>
      'Puts the most popular matches first and shows Top Results. Sends what you type in Search to Deezer.';

  @override
  String get integrationsFeatureDeezerSameVibesTitle =>
      'Same Vibes through Deezer';

  @override
  String get integrationsFeatureDeezerSameVibesSubtitle =>
      'Lets Instant Mix find similar songs through Deezer.';

  @override
  String get integrationsFeatureDeezerRadioTitle =>
      'Personal Radio through Deezer';

  @override
  String get integrationsFeatureDeezerRadioSubtitle =>
      'Lets Personal Radio add songs by artists related to the one playing, found through Deezer.';

  @override
  String get integrationsFeatureLastFmSameVibesTitle =>
      'Same Vibes through Last.fm';

  @override
  String get integrationsFeatureLastFmSameVibesSubtitle =>
      'Lets Instant Mix find similar songs through Last.fm when you choose it under Instant Mix.';

  @override
  String get integrationsSameVibesFromSearchTitle => 'Same Vibes From Search';

  @override
  String get integrationsSameVibesFromSearchSubtitle =>
      'Tap a song in Search to play it and fill the queue with similar songs.';

  @override
  String get integrationsMixModeTitle => 'Instant Mix';

  @override
  String get integrationsMixModeHelper =>
      'Same Vibes finds similar songs through the service you pick. Server Mix uses your server\'s own mix.';

  @override
  String get integrationsMixModeDeezer => 'Same Vibes (Deezer)';

  @override
  String get integrationsMixModeLastFm => 'Same Vibes (Last.fm)';

  @override
  String get integrationsMixModeServer => 'Server Mix';

  @override
  String integrationsMixModeSwitchedOff(String service) {
    return 'Switched off under $service below.';
  }

  @override
  String get integrationsFeatureLastFmRadioTitle => 'Instant Radio';

  @override
  String get integrationsFeatureLastFmRadioSubtitle =>
      'Adds similar songs from Last.fm when your server\'s suggestions run short.';

  @override
  String get integrationsFeatureLastFmTopSongsTitle => 'Top Songs';

  @override
  String get integrationsFeatureLastFmTopSongsSubtitle =>
      'Popular songs on artist pages when Deezer has none.';

  @override
  String get integrationsFeatureListenBrainzScrobblingTitle => 'Scrobbling';

  @override
  String get integrationsFeatureListenBrainzScrobblingSubtitle =>
      'Sends the songs you play.';

  @override
  String get integrationsFeatureListenBrainzFeedbackTitle => 'Likes';

  @override
  String get integrationsFeatureListenBrainzFeedbackSubtitle =>
      'Sends the songs you like as loved.';

  @override
  String get integrationsFeatureListenBrainzWeeklyPlaylistsTitle =>
      'Weekly Playlists';

  @override
  String get integrationsFeatureListenBrainzWeeklyPlaylistsSubtitle =>
      'Your weekly ListenBrainz playlists on Home and in Library.';

  @override
  String get integrationsFeatureListenBrainzSmartYouMightLikeTitle =>
      'Smart You Might Like';

  @override
  String get integrationsFeatureListenBrainzSmartYouMightLikeSubtitle =>
      'Fills You Might Like on Home with albums from your weekly playlists, minus the ones you already know.';

  @override
  String get integrationsFeatureListenBrainzSmartYouMightLikeNeeds =>
      'Needs a ListenBrainz account with weekly playlists';

  @override
  String get integrationsFeatureLrclibLyricsTitle => 'Synced Lyrics';

  @override
  String get integrationsFeatureLrclibLyricsSubtitle =>
      'Server lyrics first; LRCLIB adds synced lyrics when the server has none or only plain text.';

  @override
  String get integrationsFeatureUpdatesAutomaticTitle => 'Check Automatically';

  @override
  String get integrationsFeatureUpdatesAutomaticSubtitle =>
      'Looks for a new version when Navis starts. Check now is in About.';

  @override
  String get integrationsFeatureAutoEqCatalogueTitle => 'Headphone Profiles';

  @override
  String get integrationsFeatureAutoEqCatalogueSubtitle =>
      'Refresh the catalogue and download profiles in the equalizer.';

  @override
  String get integrationsFeatureRadioNowPlayingTitle => 'Now Playing';

  @override
  String get integrationsFeatureRadioNowPlayingSubtitle =>
      'Song and artwork from the station while you listen.';

  @override
  String get integrationsFeatureArtworkServerLinkedTitle => 'Linked Images';

  @override
  String get integrationsFeatureArtworkServerLinkedSubtitle =>
      'Artist photos and other images hosted outside your server.';

  @override
  String get integrationsLockedMasterOff => 'Online services are off.';

  @override
  String integrationsLockedServiceOff(String service) {
    return '$service is off.';
  }

  @override
  String get integrationsLockedNeedsLastFmKey =>
      'Needs a verified Last.fm API key.';

  @override
  String get integrationsLockedNeedsListenBrainzToken =>
      'Needs a verified ListenBrainz token.';

  @override
  String get integrationsLastFmKeyIncluded => 'Key included with this build';

  @override
  String get integrationsSaveError => 'Couldn\'t save this change. Try again.';

  @override
  String get integrationsLoadError => 'Could Not Load Integrations';

  @override
  String integrationsNoticeTitle(String version) {
    return 'New in $version';
  }

  @override
  String get integrationsNoticeBody =>
      'Navis can now use Deezer for top songs, artist photos and new releases. Review integrations.';

  @override
  String get setupHighlightsCardTitle => 'New Appearance Options';

  @override
  String get setupHighlightsCardBody =>
      'Color styles, corner style, Now Playing background and more. Try them in Quick Customization.';

  @override
  String get setupHighlightsCardDismiss => 'Dismiss';

  @override
  String get settingsAppearanceNewOptionsSemantics => 'Has new options';

  @override
  String get appearanceSectionTheme => 'Mode';

  @override
  String get appearanceSectionColor => 'Color';

  @override
  String get appearanceSectionNowPlaying => 'Now Playing';

  @override
  String get newFeatureTagSemantics => 'New option';

  @override
  String get integrationsNoticeDismiss => 'Dismiss';

  @override
  String get listenBrainzConnectedTitle => 'ListenBrainz Connected';

  @override
  String listenBrainzConnectedAs(String account) {
    return 'Connected as $account.';
  }

  @override
  String get listenBrainzConnectedNoAccount => 'Your token is valid.';

  @override
  String get listenBrainzUpdateToken => 'Update';

  @override
  String get updateCheckOffInIntegrations =>
      'Update checks are off in Integrations.';

  @override
  String get commonQueued => 'Queued';

  @override
  String get commonRetry => 'Retry';

  @override
  String get commonErrorRecoveryHint => 'Check your connection and try again.';

  @override
  String get detailUnavailableBackToLibrary => 'Back to Library';

  @override
  String get commonCancel => 'Cancel';

  @override
  String get commonUndo => 'Undo';

  @override
  String get libraryTitle => 'Library';

  @override
  String libraryFilteringLabel(String query) {
    return 'Filtering: \"$query\"';
  }

  @override
  String libraryFilterNoResults(String query) {
    return 'No results for \"$query\"';
  }

  @override
  String get libraryFilterNoResultsSubtitle => 'Try a different search';

  @override
  String get libraryTabArtists => 'Artists';

  @override
  String get librarySwitchToArtistGrid => 'Switch to Artist Grid View';

  @override
  String get librarySwitchToArtistList => 'Switch to Artist List View';

  @override
  String get librarySwitchToAlbumGrid => 'Switch to Album Grid View';

  @override
  String get librarySwitchToAlbumList => 'Switch to Album List View';

  @override
  String get libraryTableSortedAscending => 'Sorted ascending';

  @override
  String get libraryTableSortedDescending => 'Sorted descending';

  @override
  String get libraryTabAlbums => 'Albums';

  @override
  String get libraryTabLiked => 'Liked';

  @override
  String get librarySyncRunning => 'Syncing library metadata...';

  @override
  String librarySyncRunningStage(Object stage) {
    return 'Syncing: $stage';
  }

  @override
  String librarySyncRunningWithProgress(int processed, int total) {
    return 'Syncing library metadata ($processed/$total)';
  }

  @override
  String get librarySyncDetailsTitle => 'Syncing Your Library';

  @override
  String librarySyncMinutesLeft(int minutes) {
    final intl.NumberFormat minutesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String minutesString = minutesNumberFormat.format(minutes);

    return 'About $minutesString min left';
  }

  @override
  String librarySyncHoursLeft(int hours) {
    final intl.NumberFormat hoursNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String hoursString = hoursNumberFormat.format(hours);

    return 'About $hoursString hr left';
  }

  @override
  String get librarySyncStepArtists => 'Artists';

  @override
  String get librarySyncStepAlbums => 'Albums';

  @override
  String get librarySyncStepSongDetails => 'Song Details';

  @override
  String get librarySyncStepLikedAndPlaylists => 'Liked Items and Playlists';

  @override
  String librarySyncStepAlbumsOf(int processed, int total) {
    final intl.NumberFormat processedNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String processedString = processedNumberFormat.format(processed);
    final intl.NumberFormat totalNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String totalString = totalNumberFormat.format(total);

    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$processedString of $totalString albums',
      one: '$processedString of $totalString album',
    );
    return '$_temp0';
  }

  @override
  String librarySyncStepSongsFound(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString songs found',
      one: '1 song found',
    );
    return '$_temp0';
  }

  @override
  String get librarySyncStepDone => 'Done';

  @override
  String get librarySyncStepRunning => 'Running';

  @override
  String get librarySyncStepWaiting => 'Waiting';

  @override
  String get librarySyncUpToDate => 'Your library is up to date.';

  @override
  String get librarySyncDownloadsStillPlay => 'Your downloads still play.';

  @override
  String get librarySyncKeepOpen => 'You can keep this open or close it.';

  @override
  String get librarySyncStagePreparing => 'Preparing';

  @override
  String get librarySyncStageArtists => 'Fetching artists';

  @override
  String get librarySyncStageAlbums => 'Fetching albums';

  @override
  String get librarySyncStagePersisting => 'Persisting metadata';

  @override
  String get librarySyncStageSongs => 'Scanning songs';

  @override
  String get librarySyncStageStarred => 'Updating liked items';

  @override
  String get librarySyncStagePlaylists => 'Updating playlists';

  @override
  String get librarySyncStageFinalizing => 'Finalizing';

  @override
  String get librarySyncFailureFallback => 'Library sync failed.';

  @override
  String librarySyncScanningSongIndex(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString songs found',
      one: '1 song found',
    );
    return 'Metadata ready. Scanning song index ($_temp0)';
  }

  @override
  String get librarySyncHydratingUnknown =>
      'Metadata ready. Fetching remaining album details...';

  @override
  String librarySyncHydratingProgress(int processed, int total, int pending) {
    return 'Metadata ready. Fetching remaining album details ($processed/$total, $pending remaining)';
  }

  @override
  String librarySyncHydratingProgressWithRate(
    int processed,
    int total,
    int pending,
    Object rate,
  ) {
    return 'Metadata ready. Fetching remaining album details ($processed/$total, $pending remaining, $rate albums/s)';
  }

  @override
  String get libraryArtistsEmptyTitle => 'No Artists Found';

  @override
  String get libraryArtistsEmptySubtitle =>
      'Run a sync to populate your library.';

  @override
  String get libraryArtistsErrorTitle => 'Could Not Load Artists';

  @override
  String get libraryLikedArtistsSectionTitle => 'Liked Artists';

  @override
  String get libraryLikedAlbumsSectionTitle => 'Liked Albums';

  @override
  String get libraryLikedAlbumsSeeAll => 'See All';

  @override
  String get libraryLikedAlbumsAllTitle => 'Liked Albums';

  @override
  String get libraryLikedSongsSectionTitle => 'Liked Songs';

  @override
  String get libraryLikedEmptyTitle => 'Nothing Liked Yet';

  @override
  String get libraryLikedEmptySubtitle =>
      'Like albums or songs to see them here.';

  @override
  String get libraryLikedOnlyFilter => 'Liked';

  @override
  String get libraryLikedOnlyEmptyTitle => 'No Liked Matches';

  @override
  String get libraryNoPagesEnabledTitle => 'No Library Pages Enabled';

  @override
  String get libraryNoPagesEnabledSubtitle =>
      'Turn on a page in Settings › Home & Library to browse your library.';

  @override
  String get libraryNoPagesEnabledAction => 'Open Home & Library';

  @override
  String libraryPagePickerLabel(String page) {
    return 'Choose a page, current page $page';
  }

  @override
  String get libraryEditPages => 'Edit Pages';

  @override
  String libraryCountAlbums(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count albums',
      one: '1 album',
    );
    return '$_temp0';
  }

  @override
  String libraryCountLikedSongs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count liked songs',
      one: '1 liked song',
    );
    return '$_temp0';
  }

  @override
  String libraryCountArtists(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count artists',
      one: '1 artist',
    );
    return '$_temp0';
  }

  @override
  String libraryCountGenres(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count genres',
      one: '1 genre',
    );
    return '$_temp0';
  }

  @override
  String libraryCountPlaylists(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count playlists',
      one: '1 playlist',
    );
    return '$_temp0';
  }

  @override
  String libraryCountStations(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count stations',
      one: '1 station',
    );
    return '$_temp0';
  }

  @override
  String get librarySearchPageAction => 'Search';

  @override
  String get libraryLikedOnlyEmptySubtitle =>
      'Try turning off the liked filter or like more content.';

  @override
  String get libraryAlbumsEmptyTitle => 'No Albums Found';

  @override
  String get libraryAlbumsEmptySubtitle =>
      'Run a sync to populate your library.';

  @override
  String get libraryAlbumsErrorTitle => 'Could Not Load Albums';

  @override
  String get libraryAlbumsByYearEmptyTitle => 'No Albums with Year Data';

  @override
  String get libraryAlbumsByYearEmptySubtitle =>
      'Sync more metadata or change filters to browse by year.';

  @override
  String get sortPillLabel => 'Sort';

  @override
  String get libraryAlbumsSortLabel => 'Sort Albums By';

  @override
  String libraryAlbumsPagingProgress(int loaded, int total) {
    final intl.NumberFormat loadedNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String loadedString = loadedNumberFormat.format(loaded);
    final intl.NumberFormat totalNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String totalString = totalNumberFormat.format(total);

    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$totalString albums',
      one: '1 album',
    );
    return 'Loaded $loadedString of $_temp0';
  }

  @override
  String get librarySortRecentlyAdded => 'Recently Added';

  @override
  String get librarySortNewest => 'Newest (Year)';

  @override
  String get librarySortByYear => 'By Year';

  @override
  String get librarySortName => 'Name';

  @override
  String get librarySortArtist => 'Artist';

  @override
  String get libraryArtistMenuOpen => 'Open Artist';

  @override
  String get libraryAlbumMenuOpen => 'Open Album';

  @override
  String get librarySongMenuPlayNow => 'Play Now';

  @override
  String get librarySongMenuAddToQueue => 'Add to Queue';

  @override
  String get librarySongMenuPlayNext => 'Play Next';

  @override
  String get librarySongMenuOpenAlbum => 'Open Album';

  @override
  String get librarySongMenuOpenArtist => 'Open Artist';

  @override
  String librarySongAddedToQueue(Object title) {
    return '\"$title\" added to queue.';
  }

  @override
  String librarySongPlayNextQueued(Object title) {
    return '\"$title\" added to play next.';
  }

  @override
  String artistCardAlbumCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count albums',
      one: '1 album',
    );
    return '$_temp0';
  }

  @override
  String get artistDetailTitle => 'Artist';

  @override
  String get artistDetailNotFoundTitle => 'Artist Not Found';

  @override
  String get artistDetailNotFoundSubtitle =>
      'This artist is not available in local data.';

  @override
  String artistDetailAlbumCount(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString albums',
      one: '1 album',
    );
    return '$_temp0';
  }

  @override
  String get artistDetailAlbumsEmptyTitle => 'No Albums for This Artist';

  @override
  String get artistDetailAlbumsEmptySubtitle =>
      'Sync your library to load artist albums.';

  @override
  String get artistDetailAlbumsSection => 'Albums';

  @override
  String get artistDetailFeaturedSection => 'Featured In';

  @override
  String get artistDetailBioSection => 'Biography';

  @override
  String get artistDetailSimilarSection => 'Similar Artists';

  @override
  String get artistDetailFansAlsoLikeSection => 'Fans Also Like';

  @override
  String get artistDetailMissingAlbumsSection => 'Missing Albums';

  @override
  String artistDetailFanCount(int count) {
    final intl.NumberFormat countNumberFormat = intl.NumberFormat.compact(
      locale: localeName,
    );
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString fans on Deezer',
      one: '1 fan on Deezer',
    );
    return '$_temp0';
  }

  @override
  String get sourceFromDeezer => 'From Deezer';

  @override
  String get sourceFromLastFm => 'From Last.fm';

  @override
  String get sourceFromDeezerAndLastFm => 'From Deezer and Last.fm';

  @override
  String get deezerReleaseTypeAlbum => 'Album';

  @override
  String get deezerReleaseTypeEp => 'EP';

  @override
  String get deezerReleaseTypeSingle => 'Single';

  @override
  String get deezerReleaseTypeCompilation => 'Compilation';

  @override
  String get artistDetailAlbumsErrorTitle => 'Could Not Load Artist Albums';

  @override
  String get artistDetailLoadErrorTitle => 'Could Not Load Artist Details';

  @override
  String get artistDetailLoadingLabel => 'Loading Artist Details';

  @override
  String get artistDetailLoadingRemote => 'Loading Remote Artist…';

  @override
  String get artistDetailLoadingServer => 'Loading Artist…';

  @override
  String get artistDetailLoadFailedTitle => 'Could Not Load This Artist';

  @override
  String get artistDetailRefreshError =>
      'Could not refresh this artist. Check your connection and try again.';

  @override
  String get detailLoadFailedMessage =>
      'Your server could not provide it right now.';

  @override
  String detailSearchFor(String name) {
    return 'Search for $name';
  }

  @override
  String get detailRefreshAction => 'Refresh';

  @override
  String get artistTopTracksSection => 'Top Tracks';

  @override
  String get artistTopTracksShowMore => 'Show More';

  @override
  String get artistTopTracksShowLess => 'Show Less';

  @override
  String artistTopTracksListeners(String count) {
    return '$count listeners';
  }

  @override
  String get artistTopTracksNotAvailable =>
      'Track not available in your library.';

  @override
  String get artistTopTracksPlayError => 'Could not play track. Try again.';

  @override
  String artistTopTracksPlaylistTitle(String artist) {
    return 'This Is $artist';
  }

  @override
  String get artistTopTracksPlaylistEmptyTitle => 'No Top Tracks';

  @override
  String get artistTopTracksPlaylistEmptySubtitle =>
      'No top songs are available for this artist.';

  @override
  String get artistTopTracksPlaylistErrorTitle => 'Failed to Load Top Tracks';

  @override
  String get albumDetailTitle => 'Album';

  @override
  String get albumDetailUnknownArtist => 'Unknown artist';

  @override
  String get albumDetailTracksEmptyTitle => 'No Tracks for This Album';

  @override
  String get albumDetailTracksEmptySubtitle =>
      'Sync your library to load album tracks.';

  @override
  String get albumDetailLikedTracksEmptyTitle =>
      'No Liked Tracks in This Album';

  @override
  String get albumDetailLikedTracksEmptySubtitle =>
      'None of the tracks in this album have been liked yet.';

  @override
  String get playlistDetailLikedTracksEmptyTitle =>
      'No Liked Tracks in This Playlist';

  @override
  String get playlistDetailLikedTracksEmptySubtitle =>
      'None of the tracks in this playlist have been liked yet.';

  @override
  String get albumDetailShowAllTracksAction => 'Show All Tracks';

  @override
  String get albumDetailFiltersEmptyTitle => 'No Tracks Match the Filters';

  @override
  String get albumDetailFilterLabel => 'Filters';

  @override
  String get albumDetailRefreshError =>
      'Could not refresh this album. Check your connection and try again.';

  @override
  String get albumDetailLoadingRemote => 'Loading Remote Album…';

  @override
  String get albumDetailLoadingServer => 'Loading Album…';

  @override
  String get albumDetailLoadFailedTitle => 'Could Not Load This Album';

  @override
  String get albumDetailPlayAction => 'Play';

  @override
  String get albumDetailShuffleAction => 'Shuffle';

  @override
  String get albumDetailStarAction => 'Like';

  @override
  String get albumDetailDownloadAction => 'Download Album';

  @override
  String get albumDetailStarFailure => 'Could not update like status.';

  @override
  String get albumDetailAboutSection => 'About This Album';

  @override
  String get albumDetailAboutCredit =>
      'Notes from your server. Links open in the browser.';

  @override
  String get albumDetailMenuShowAlbumArt => 'Show Album Art';

  @override
  String get albumDetailTitleCopied => 'Copied to clipboard';

  @override
  String get albumDetailLastFm => 'Last.fm';

  @override
  String get albumDetailMusicBrainz => 'MusicBrainz';

  @override
  String albumDetailDiscHeader(int number) {
    return 'Disc $number';
  }

  @override
  String get miniPlayerUnknownTrack => 'Unknown track';

  @override
  String get miniPlayerUnknownArtist => 'Unknown artist';

  @override
  String get miniPlayerPlay => 'Play';

  @override
  String get miniPlayerPause => 'Pause';

  @override
  String get miniPlayerSkipNext => 'Skip to Next';

  @override
  String get playbackBootstrapRecoveryTitle =>
      'Navis Is Taking Longer Than Usual';

  @override
  String get playbackBootstrapRecoverySubtitle =>
      'You can restart Navis, copy details, or sign out.';

  @override
  String get playbackRecoveryRestart => 'Restart Navis';

  @override
  String get startupCopyDetails => 'Copy Details';

  @override
  String get startupDetailsCopied => 'Startup details copied';

  @override
  String get playbackRecoveryRetry => 'Retry Playback';

  @override
  String get playbackRecoveryResetCache => 'Reset Library Cache and Retry';

  @override
  String get playbackRecoveryResetConfirmTitle => 'Reset Library Cache?';

  @override
  String get playbackRecoveryResetConfirmBody =>
      'This permanently deletes your streaming cache, cover art cache, and local library metadata. Downloaded music and your sign-in will be kept.';

  @override
  String get playbackRecoveryResetConfirmAction => 'Reset Cache';

  @override
  String get playbackRecoveryWipeConfirmTitle =>
      'Sign Out and Clear Local Data?';

  @override
  String get playbackRecoveryWipeConfirmBody =>
      'This permanently deletes your sign-in, downloaded music, caches, library metadata, and history from this device, including playlists and radio stations saved on this device.';

  @override
  String get playbackRecoveryWipeConfirmAction => 'Clear Local Data';

  @override
  String get playbackRecoveryActionFailed =>
      'Could not complete playback recovery. Try again.';

  @override
  String get playbackRecoverySheetTitle => 'Playback Unavailable';

  @override
  String get playbackRecoverySheetSubtitle =>
      'You can keep browsing Navis. Choose a recovery action before trying playback again.';

  @override
  String get playbackUnavailableInitializing =>
      'Playback is still initializing. Try again in a moment.';

  @override
  String get playbackUnavailableStartupFailed =>
      'Playback is restarting. Try again in a moment.';

  @override
  String get playbackUnavailableSource =>
      'Could not resolve an audio source. Check server session and connection.';

  @override
  String get playbackUnavailableGeneric => 'Playback is unavailable right now.';

  @override
  String get playbackActionFailed =>
      'Playback action failed. Please try again.';

  @override
  String playbackSongDidNotStart(String title) {
    return 'Could not play $title. Try again.';
  }

  @override
  String get aboutCopyPlaybackTrace => 'Copy Playback Trace';

  @override
  String get aboutCopyPlaybackTraceSub =>
      'Copies recent playback events for a bug report. No passwords or server address.';

  @override
  String get aboutPlaybackTraceCopied => 'Playback trace copied';

  @override
  String get aboutSavePlaybackTrace => 'Save Playback Trace';

  @override
  String get aboutSavePlaybackTraceSub =>
      'Save the full trace as a file when copying cuts it short';

  @override
  String get aboutPlaybackTraceSaved => 'Playback trace saved';

  @override
  String get aboutSaveRecentLogs => 'Save Recent Logs';

  @override
  String get aboutSaveRecentLogsSub =>
      'Save recent warnings and errors as a text file for a bug report. Server addresses and credentials are removed.';

  @override
  String get aboutRecentLogsSaved => 'Recent logs saved';

  @override
  String get commonLoading => 'Loading…';

  @override
  String get queueTitle => 'Queue';

  @override
  String get sidePanelInfoTab => 'Info';

  @override
  String get queueUnknownTrack => 'Unknown track';

  @override
  String get queueSwipeRemoveLabel => 'Remove from Queue';

  @override
  String queueRemovedNotice(String title) {
    return 'Removed “$title”';
  }

  @override
  String get queueUnavailableTrackDescription =>
      'This track is no longer available in your library.';

  @override
  String get queueUnknownArtist => 'Unknown artist';

  @override
  String get queueTrackLoadError => 'Error loading track';

  @override
  String get queueTrackLoadErrorDescription =>
      'This track couldn\'t be loaded. You can remove it from the queue or try again later.';

  @override
  String get queueClearAction => 'Clear Queue';

  @override
  String get queueClearShortAction => 'Clear';

  @override
  String get queueClearConfirmTitle => 'Clear Queue?';

  @override
  String get queueClearConfirmMessage =>
      'This will remove all tracks from the queue.';

  @override
  String get queueEmptyTitle => 'Queue Is Empty';

  @override
  String get queueEmptySubtitle => 'Add tracks to start playing.';

  @override
  String get cancelAction => 'Cancel';

  @override
  String get nowPlayingTitle => 'Now Playing';

  @override
  String get nowPlayingUnknownTrack => 'Unknown track';

  @override
  String get nowPlayingUnknownArtist => 'Unknown artist';

  @override
  String get nowPlayingUnknownAlbum => 'Unknown album';

  @override
  String get nowPlayingShuffle => 'Shuffle';

  @override
  String get nowPlayingShuffleOff => 'Shuffle Off';

  @override
  String queueShuffleOnStatus(String queue) {
    return '$queue, shuffle on';
  }

  @override
  String get nowPlayingPrevious => 'Previous';

  @override
  String get nowPlayingRestartCurrent => 'Restarting current track';

  @override
  String get nowPlayingPlay => 'Play';

  @override
  String get nowPlayingPause => 'Pause';

  @override
  String get nowPlayingNext => 'Next';

  @override
  String get macosMenuControls => 'Controls';

  @override
  String get nowPlayingNoNextTrack => 'No next track';

  @override
  String get nowPlayingRepeatOff => 'Repeat Off';

  @override
  String get nowPlayingRepeatAll => 'Repeat All';

  @override
  String get nowPlayingRepeatOne => 'Repeat One';

  @override
  String get nowPlayingLyrics => 'Lyrics';

  @override
  String get nowPlayingFullScreenLyrics => 'Full-Screen Lyrics';

  @override
  String get nowPlayingQueue => 'Queue';

  @override
  String get nowPlayingUpNextTitle => 'Up Next';

  @override
  String get nowPlayingUpNextEmpty => 'Nothing Up Next';

  @override
  String queueHistoryPlayed(int count) {
    return 'History · $count played';
  }

  @override
  String get nowPlayingQueueCollapse => 'Collapse Queue';

  @override
  String get nowPlayingQueueExpand => 'Expand Queue';

  @override
  String get nowPlayingQueuePeek => 'Show Up Next';

  @override
  String get nowPlayingUpNextCollapsed => 'Collapsed';

  @override
  String get nowPlayingUpNextExpanded => 'Expanded';

  @override
  String nowPlayingQueuePosition(int current, int total) {
    return 'Playing $current of $total';
  }

  @override
  String nowPlayingQueuePositionShort(int current, int total) {
    return '$current of $total';
  }

  @override
  String get nowPlayingInstantMix => 'Start Instant Mix';

  @override
  String get nowPlayingInstantMixLabel => 'Instant Mix';

  @override
  String get nowPlayingInstantMixUnsupported =>
      'Your server doesn\'t support Instant Mix.';

  @override
  String get nowPlayingInstantMixError => 'Couldn\'t start Instant Mix.';

  @override
  String get nowPlayingSameVibesLabel => 'Same Vibes';

  @override
  String get nowPlayingSameVibesUnsupported =>
      'Your server doesn\'t support similar-track lookups.';

  @override
  String get nowPlayingSameVibesError => 'Couldn\'t start Same Vibes.';

  @override
  String get nowPlayingMore => 'More Options';

  @override
  String get nowPlayingGoToAlbum => 'Go to Album';

  @override
  String get nowPlayingGoToArtist => 'Go to Artist';

  @override
  String get nowPlayingAudioQuality => 'Audio Quality';

  @override
  String get nowPlayingTranscodedPlayback => 'Transcoded Playback';

  @override
  String get nowPlayingReleaseDate => 'Release Date';

  @override
  String get lyricsTitle => 'Lyrics';

  @override
  String get lyricsInstrumental => 'Instrumental';

  @override
  String get lyricsNoneAvailable => 'No Lyrics Available';

  @override
  String get lyricsError => 'Could not load lyrics. Check your connection.';

  @override
  String get lyricsUnsupported => 'Lyrics not supported by this server.';

  @override
  String get lyricsSourceServerSynced => 'Lyrics source: Server (synced)';

  @override
  String get lyricsSourceServerPlain => 'Lyrics source: Server';

  @override
  String get lyricsSourceLrclibSynced => 'Lyrics source: LRCLIB (synced)';

  @override
  String get lyricsSourceLrclibPlain => 'Lyrics source: LRCLIB';

  @override
  String get lyricsAttributionLrclib => 'Lyrics provided by LRCLIB';

  @override
  String get ratingTitle => 'Rating';

  @override
  String get ratingHint => 'Tap a star to set or clear';

  @override
  String get ratingNoValue => 'No Rating';

  @override
  String get ratingNotLiked => 'Not Liked';

  @override
  String get ratingActionLabel => 'Rate';

  @override
  String ratingValueShort(int rating) {
    return '$rating/5';
  }

  @override
  String ratingStarLabel(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count stars',
      one: '1 star',
    );
    return 'Rate $_temp0';
  }

  @override
  String get ratingUpdateFailed => 'Could not update rating.';

  @override
  String get queueSaveAsPlaylist => 'Save as Playlist';

  @override
  String get searchHint => 'Search artists, albums, songs...';

  @override
  String get quickSearchHint => 'Search library...';

  @override
  String get quickSearchSubmitTooltip => 'Search';

  @override
  String get quickSearchEverything => 'Search Everything';

  @override
  String get quickSearchKeyEnter => 'Enter';

  @override
  String get quickSearchKeyEsc => 'Esc';

  @override
  String get quickSearchFooterSearch => 'Search';

  @override
  String get quickSearchFooterShowAll => 'Show all results in Search';

  @override
  String get quickSearchFooterOpen => 'Open';

  @override
  String get quickSearchFooterClose => 'Close';

  @override
  String quickSearchFooterHintSemantics(String key, String action) {
    return '$key: $action';
  }

  @override
  String get instantRadioAction => 'Instant Radio';

  @override
  String get homeMoreShelvesFooter => 'More shelves appear as you listen.';

  @override
  String get instantRadioLoading => 'Starting radio…';

  @override
  String get instantRadioStop => 'Stop Radio';

  @override
  String get instantRadioEmpty => 'No playable songs match these filters.';

  @override
  String get instantRadioError =>
      'Couldn’t start radio. Check your connection or try again.';

  @override
  String get instantRadioFallback => 'Radio is using music from your library.';

  @override
  String get instantRadioRetry => 'Retry Radio';

  @override
  String get sameVibesInvalidKey =>
      'Last.fm rejected the API key. Update it in Settings and retry.';

  @override
  String get sameVibesRateLimited =>
      'Last.fm is limiting requests. Try again later.';

  @override
  String get searchRecentTitle => 'Recent Searches';

  @override
  String get searchClearRecent => 'Clear';

  @override
  String searchRemoveRecent(String query) {
    return 'Remove $query';
  }

  @override
  String get searchClearQuery => 'Clear Search';

  @override
  String searchNoResultsForQuery(String query) {
    return 'No results for \"$query\"';
  }

  @override
  String get searchNoResultsSubtitle => 'Try a different search term.';

  @override
  String get searchLoadError => 'Could Not Load Search Results';

  @override
  String get searchTopResultsSection => 'Top Results';

  @override
  String get searchTopArtist => 'Artist';

  @override
  String searchTopArtistAlbums(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString albums',
      one: '1 album',
    );
    return 'Artist · $_temp0';
  }

  @override
  String get searchTopAlbum => 'Album';

  @override
  String searchTopAlbumYear(String year) {
    return 'Album · $year';
  }

  @override
  String get searchTopSong => 'Song';

  @override
  String searchTopSongDuration(String duration) {
    return 'Song · $duration';
  }

  @override
  String searchTopSongAlbum(String album) {
    return 'Song · $album';
  }

  @override
  String searchTopSongAlbumDuration(String album, String duration) {
    return 'Song · $album · $duration';
  }

  @override
  String get searchArtistsSection => 'Artists';

  @override
  String get searchAlbumsSection => 'Albums';

  @override
  String get searchSongsSection => 'Songs';

  @override
  String get searchPlaylistsSection => 'Playlists';

  @override
  String get searchRadioSection => 'Radio';

  @override
  String get searchShowAll => 'Show All';

  @override
  String searchAlbumCount(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString albums',
      one: '1 album',
    );
    return '$_temp0';
  }

  @override
  String get searchPlayNext => 'Play Next';

  @override
  String get searchAddToQueue => 'Add to Queue';

  @override
  String get searchFilterAll => 'All';

  @override
  String get searchLocalOfflineBanner => 'Searching local library (offline)';

  @override
  String get playlistsEmpty => 'No Playlists Yet';

  @override
  String get playlistsEmptySubtitle => 'Create a playlist to get started.';

  @override
  String get playlistsLoadError => 'Failed to load playlists';

  @override
  String entityTotalDurationMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String entityTotalDurationHours(int hours, int minutes) {
    return '$hours hr $minutes min';
  }

  @override
  String playlistsSongCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs',
      one: '1 song',
      zero: 'No songs',
    );
    return '$_temp0';
  }

  @override
  String get playlistsCreateAction => 'New Playlist';

  @override
  String get playlistsCreateTitle => 'Create Playlist';

  @override
  String get playlistsCreateNameLabel => 'Playlist Name';

  @override
  String get playlistsCreateSuccess => 'Playlist created';

  @override
  String get playlistsCreateFailed => 'Failed to create playlist';

  @override
  String get playlistsDeleteConfirmTitle => 'Delete Playlist?';

  @override
  String playlistsDeleteConfirmMessage(String name) {
    return 'This will permanently delete \"$name\".';
  }

  @override
  String playlistsDeleteLocalConfirmMessage(String name) {
    return 'This will permanently delete \"$name\" from this device. It is not saved on your server.';
  }

  @override
  String get playlistsOnDevice => 'On This Device';

  @override
  String get playlistsSaveToServerLabel => 'Save to Server';

  @override
  String get playlistsSaveToServerSubtitle =>
      'Off keeps this playlist on this device only';

  @override
  String get playlistsSaveToServerOfflineSubtitle =>
      'Unavailable offline. The playlist stays on this device';

  @override
  String get playlistsEditTitle => 'Edit Playlist';

  @override
  String get playlistsRenameFailed => 'Failed to rename playlist';

  @override
  String get playlistsSaveOnServerTitle => 'Save on Server';

  @override
  String get playlistsSaveOnServerHint =>
      'Moves this playlist to the server so every device you sign in on has it. This cannot be undone.';

  @override
  String get playlistsSaveOnServerOffline =>
      'Connect to the server to save this playlist on it.';

  @override
  String get playlistsChangedWhileSaving =>
      'Playlist changed while saving; the device copy was kept';

  @override
  String playlistsSavedSongCount(int kept, int total) {
    return 'Saved on server: $kept of $total songs';
  }

  @override
  String get playlistsSaveOnServerFailed => 'Failed to save playlist on server';

  @override
  String get playlistsDeleteFailed => 'Failed to delete playlist';

  @override
  String get playlistsFilterHint => 'Search playlists...';

  @override
  String get artistDetailFilterHint => 'Filter albums and songs...';

  @override
  String get playlistDetailFilterHint => 'Filter songs...';

  @override
  String get albumDetailFilterHint => 'Filter songs...';

  @override
  String get libraryLikedFilterHint => 'Filter liked music...';

  @override
  String get libraryLikedAlbumsFilterHint => 'Filter albums...';

  @override
  String get libraryLikedArtistsFilterHint => 'Filter artists...';

  @override
  String get libraryAlbumsFilterHint => 'Search albums...';

  @override
  String get libraryArtistsFilterHint => 'Search artists...';

  @override
  String get playlistsSectionYours => 'Your Playlists';

  @override
  String get playlistsSectionMadeForYou => 'Made for You';

  @override
  String get playlistsSectionOther => 'Other Playlists';

  @override
  String get playlistDetailTitle => 'Playlist';

  @override
  String playlistDetailMeta(String owner, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs',
      one: '1 song',
      zero: 'No songs',
    );
    return '$owner · $_temp0';
  }

  @override
  String playlistDetailRemoveFilter(String filter) {
    return 'Remove $filter Filter';
  }

  @override
  String playlistDetailMetaFiltered(String owner, int count, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total songs',
      one: '1 song',
    );
    return '$owner · $count of $_temp0';
  }

  @override
  String get playlistDetailNotFound => 'Playlist Not Found';

  @override
  String get playlistDetailNotFoundSubtitle => 'It may have been deleted.';

  @override
  String get playlistDetailLoadError => 'Failed to load playlist';

  @override
  String get playlistDetailEmptyTitle => 'No Tracks';

  @override
  String get playlistDetailEmptySubtitle => 'Add songs from the library.';

  @override
  String get playlistDetailRemoveTrack => 'Remove from Playlist';

  @override
  String get playlistDetailTrackRemoveFailed => 'Failed to remove track';

  @override
  String get playlistDetailReorderFailed => 'Failed to reorder tracks';

  @override
  String get playlistUnavailableSongsTitle => 'Songs Are Unavailable';

  @override
  String playlistUnavailableSongsMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count songs in this playlist are unavailable on the server. Saving this change removes them from the playlist for good.',
      one: '1 song in this playlist is unavailable on the server. Saving this change removes it from the playlist for good.',
    );
    return '$_temp0';
  }

  @override
  String get playlistUnavailableSongsAction => 'Remove and Save';

  @override
  String get addToPlaylistTitle => 'Add to Playlist';

  @override
  String addToPlaylistSuccess(String name) {
    return 'Added to \"$name\"';
  }

  @override
  String addToPlaylistPartial(String name, int skipped) {
    String _temp0 = intl.Intl.pluralLogic(
      skipped,
      locale: localeName,
      other: '$skipped songs were',
      one: '1 song was',
    );
    return 'Added to \"$name\"; $_temp0 skipped';
  }

  @override
  String get addToPlaylistAlreadyThere => 'Already in the playlist';

  @override
  String addToPlaylistSomeAlreadyThere(int added, int existing) {
    String _temp0 = intl.Intl.pluralLogic(
      added,
      locale: localeName,
      other: '$added songs',
      one: '1 song',
    );
    return 'Added $_temp0 · $existing already in the playlist';
  }

  @override
  String get addToPlaylistNewPlaylist => 'New Playlist';

  @override
  String get addToPlaylistFailed => 'Failed to add to playlist';

  @override
  String get librarySongMenuAddToPlaylist => 'Add to Playlist';

  @override
  String get cacheSettingsTitle => 'Storage & Cache';

  @override
  String get cacheSettingsRollingSection => 'Streaming Cache';

  @override
  String get cacheSettingsRollingDescription =>
      'Recently streamed tracks are cached automatically. Oldest tracks are evicted when the budget is exceeded.';

  @override
  String get cacheSettingsRollingBudgetLabel => 'Cache Budget';

  @override
  String cacheSettingsHeroTitle(String size) {
    return '$size in use';
  }

  @override
  String get cacheSettingsHeroSubtitle =>
      'Streaming cache, cover art and downloads on this device';

  @override
  String cacheSettingsLegendStreaming(String size) {
    return 'Streaming $size';
  }

  @override
  String cacheSettingsLegendCoverArt(String size) {
    return 'Cover art $size';
  }

  @override
  String cacheSettingsLegendDownloads(String size) {
    return 'Downloads $size';
  }

  @override
  String get cacheSettingsClearAction => 'Clear';

  @override
  String get cacheSettingsResetAction => 'Reset';

  @override
  String cacheSettingsRollingTrackCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count cached tracks',
      one: '1 cached track',
      zero: 'No cached tracks',
    );
    return '$_temp0';
  }

  @override
  String get cacheSettingsRollingCaching => 'Caching current track…';

  @override
  String cacheSettingsRollingCachingProgress(int percent) {
    return 'Caching current track… $percent%';
  }

  @override
  String get cacheSettingsClearRolling => 'Clear Streaming Cache';

  @override
  String get cacheSettingsClearRollingConfirm =>
      'Clear all cached streaming audio? This cannot be undone.';

  @override
  String cacheSettingsPermanentTrackCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count downloaded tracks',
      one: '1 downloaded track',
      zero: 'No downloaded tracks',
    );
    return '$_temp0';
  }

  @override
  String get cacheSettingsClearPermanent => 'Remove All Downloads';

  @override
  String get cacheSettingsClearPermanentConfirm =>
      'Remove all downloaded tracks? This cannot be undone.';

  @override
  String get cacheSettingsClearCoverArt => 'Clear Cover Art Cache';

  @override
  String get cacheSettingsClearCoverArtConfirm =>
      'Clear all cached cover art images?';

  @override
  String get cacheSettingsClearing => 'Clearing cache…';

  @override
  String get downloadsRemoving => 'Removing downloads…';

  @override
  String cacheSettingsBudgetGb(String gb) {
    return '$gb GB';
  }

  @override
  String get downloadQualityTitle => 'Download Quality';

  @override
  String get downloadQualityOriginal => 'Original Quality';

  @override
  String get downloadQualityOriginalSub => 'Lossless / as stored on server';

  @override
  String downloadQualityTranscoded(int kbps, String format) {
    return '$kbps kbps $format';
  }

  @override
  String downloadQualityAlwaysTitle(String quality) {
    return 'Always download in $quality?';
  }

  @override
  String get downloadQualityAlwaysBody =>
      'Navis will stop asking and download everything in this quality. You can change this anytime in Downloads settings.';

  @override
  String get downloadQualityAlwaysAsk => 'Ask Every Time';

  @override
  String get downloadQualityAlwaysUse => 'Always Use';

  @override
  String downloadQueuedWithQuality(String message, String quality) {
    return '$message · $quality';
  }

  @override
  String downloadsSettingsUsageTitle(String size) {
    return '$size downloaded';
  }

  @override
  String get downloadsSettingsOpen => 'Open';

  @override
  String get downloadsSettingsAutomaticSection => 'Automatic';

  @override
  String get downloadsSettingsAdvancedTitle => 'Advanced';

  @override
  String downloadsSettingsRemoveAllBody(String size) {
    return 'Deletes every downloaded track ($size) from this device. Streaming and your library stay.';
  }

  @override
  String get downloadsSettingsRemoveAllAction => 'Remove All';

  @override
  String get downloadsSettingsQualitySection => 'Quality';

  @override
  String get downloadsSettingsQualityLabel => 'Download Quality';

  @override
  String get downloadsSettingsQualityAsk => 'Ask Every Time';

  @override
  String get downloadsSettingsFormatLabel => 'Transcode Format';

  @override
  String get downloadsSettingsConcurrentTitle => 'Concurrent Downloads';

  @override
  String downloadsSettingsConcurrentValue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count downloads at a time',
      one: '1 download at a time',
    );
    return '$_temp0';
  }

  @override
  String downloadsSettingsConcurrentCellular(String value) {
    return '$value · 1 on mobile data';
  }

  @override
  String get downloadsPauseAll => 'Pause';

  @override
  String get downloadsResumeAll => 'Resume';

  @override
  String get downloadsPausedBanner =>
      'Downloads are paused. Resume to continue the queue.';

  @override
  String get downloadAction => 'Download';

  @override
  String get downloadSongQueued => 'Download queued.';

  @override
  String downloadAlbumQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tracks queued for download',
      one: '1 track queued for download',
      zero: 'All tracks already downloaded',
    );
    return '$_temp0';
  }

  @override
  String downloadPlaylistQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tracks queued for download',
      one: '1 track queued for download',
      zero: 'All tracks already downloaded',
    );
    return '$_temp0';
  }

  @override
  String get downloadsTitle => 'Downloads';

  @override
  String get downloadsTabQueue => 'Queue';

  @override
  String get downloadsTabDownloaded => 'Downloaded';

  @override
  String get downloadsQueueEmpty => 'No Pending Downloads';

  @override
  String get downloadsQueueEmptySubtitle =>
      'Download tracks from albums or playlists for offline listening.';

  @override
  String get downloadsDownloadedEmpty => 'No Downloaded Tracks';

  @override
  String get downloadsDownloadedEmptySubtitle =>
      'Downloaded tracks will appear here.';

  @override
  String get downloadsRemoveAction => 'Remove Download';

  @override
  String get databaseNewerMessage =>
      'This library was used by a newer Navis. Update Navis to open it.';

  @override
  String get databaseRepairTitle => 'Navis Needs to Repair Itself';

  @override
  String get databaseRepairIntro =>
      'Something went wrong with the information Navis keeps on this device, and it can\'t be fixed in place. Navis can rebuild it for you.';

  @override
  String get databaseRepairListHeading => 'Repairing Will:';

  @override
  String get databaseRepairStepLibrary =>
      'Reload your library from your server';

  @override
  String get databaseRepairStepSettings =>
      'Reset your settings, including the equaliser, to the defaults';

  @override
  String get databaseRepairStepHistory =>
      'Clear your play queue, recent history and searches on this device';

  @override
  String get databaseRepairStepSignIn =>
      'Ask you to sign in again, and to reconnect ListenBrainz or Last.fm if you use them';

  @override
  String get databaseRepairStepLocal =>
      'Remove playlists and radio stations you kept only on this device';

  @override
  String get databaseRepairServerSafe =>
      'Your music, server playlists, favourites and play counts are safe on your server. Plays and favourites from offline listening that hadn\'t reached it yet may be lost.';

  @override
  String get databaseRepairDownloads =>
      'Your downloads stay on this device. After your library reloads, Navis matches them to your library again. Any it can\'t match stay in Downloads marked \"Not on your server\", with the details Navis can read from the file, and they still play. You can remove them there.';

  @override
  String get databaseRepairCustomFolder =>
      'If you chose your own downloads folder, choose it again in Settings › Downloads.';

  @override
  String get databaseRepairBackupDesktop =>
      'The damaged copy is kept as a backup in the data folder.';

  @override
  String get databaseRepairBackupMobile =>
      'The damaged copy is kept as a backup.';

  @override
  String get databaseRepairAction => 'Repair';

  @override
  String get databaseRepairRepairing => 'Repairing…';

  @override
  String get databaseRepairGetHelp => 'Get Help';

  @override
  String get databaseRepairGetHelpCaptionDesktop =>
      'Get help: copies the error details and opens the data folder';

  @override
  String get databaseRepairGetHelpCaptionMobile =>
      'Get help: copies the error details';

  @override
  String get databaseRepairDetailsCopied => 'Details copied';

  @override
  String get databaseRepairFailed =>
      'Navis couldn\'t finish the repair. Close any other Navis windows and try again.';

  @override
  String get downloadsNotOnServerBadge => 'Not on your server';

  @override
  String get downloadsOpenFolderAction => 'Open Downloaded Folder';

  @override
  String get downloadsOpenFolderError =>
      'Could not open the downloaded folder.';

  @override
  String get downloadsRedownloadQueued => 'Queued for re-download';

  @override
  String get downloadsReplaceOwnTitle => 'Replace This File?';

  @override
  String get downloadsReplaceOwnMessage =>
      'It is in a folder you can add music to. If you put it there yourself, your own file is deleted once the new download is finished.';

  @override
  String get downloadsReplaceOwnAction => 'Replace';

  @override
  String get downloadsChangedMeanwhile =>
      'This download changed in the meantime. Try again.';

  @override
  String get downloadsChangeQuality => 'Change Download Quality';

  @override
  String downloadsChangeQualityCurrent(String quality) {
    return 'Current: $quality';
  }

  @override
  String get downloadsCancelAction => 'Cancel Download';

  @override
  String get downloadsRetryFailed => 'Retry Failed';

  @override
  String get downloadsErrorDetailsCopied => 'Error details copied';

  @override
  String get downloadsStatusFailed => 'Failed';

  @override
  String get downloadsColumnStatus => 'Status';

  @override
  String get downloadsColumnFormat => 'Format';

  @override
  String get downloadsRetryAllFailed => 'Retry All Failed Downloads';

  @override
  String get downloadsErrorLoadingQueue => 'Could Not Load Download Queue.';

  @override
  String get downloadsClearQueue => 'Clear Queue';

  @override
  String get downloadsClearShort => 'Clear';

  @override
  String get downloadsClearQueueConfirm =>
      'Remove all queued downloads? Active downloads will be cancelled.';

  @override
  String get downloadsQueueSearchHint => 'Search queue...';

  @override
  String get downloadsSearchHint => 'Search downloads...';

  @override
  String get downloadsCustomFolderTitle => 'Custom Folder';

  @override
  String get downloadsCustomFolderSubtitle =>
      'Store permanent downloads in a folder you choose. Navis moves its downloads there into artist folders; files already in the folder keep their names.';

  @override
  String get downloadsCustomFolderUnsupported =>
      'Custom download folders are not available on this platform.';

  @override
  String get downloadsFilesAppTitle => 'Downloads in Files';

  @override
  String get downloadsFilesAppSubtitle =>
      'Downloads appear in the Files app under On My iPhone › Navis.';

  @override
  String get downloadsCustomFolderChooseAction => 'Choose Folder';

  @override
  String get downloadsCustomFolderDisableTitle => 'Turn Off Custom Folder?';

  @override
  String get downloadsCustomFolderDisableConfirm =>
      'Files in this folder stay where they are, and Navis stops listing them as downloads. Turn the folder back on to pick them up again. New downloads are stored by Navis.';

  @override
  String get downloadsCustomFolderDisableAction => 'Turn Off';

  @override
  String get downloadsCustomFolderUpdating => 'Moving downloaded tracks...';

  @override
  String get downloadsImporting => 'Importing downloads…';

  @override
  String get downloadsScanError => 'Could not scan the downloads folder.';

  @override
  String get downloadsRescanTitle => 'Rescan Existing Downloads';

  @override
  String get downloadsRescanSubtitle => 'Import tracks already in this folder';

  @override
  String get downloadsManualMatchingTitle => 'Manual Matching';

  @override
  String downloadsManualMatchingPending(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs from the last scan need to be matched by hand.',
      one: '1 song from the last scan needs to be matched by hand.',
    );
    return '$_temp0';
  }

  @override
  String get downloadsManualMatchingNone =>
      'No songs need manual matching from the most recent scan.';

  @override
  String get downloadsMissingCheckError =>
      'Couldn\'t check missing artwork and lyrics';

  @override
  String get downloadsMissingTitle => 'Missing Artwork and Lyrics';

  @override
  String get downloadsMissingNone => 'Nothing Missing';

  @override
  String downloadsMissingLyricsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs without lyrics',
      one: '1 song without lyrics',
    );
    return '$_temp0';
  }

  @override
  String downloadsMissingArtworkCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count albums without artwork',
      one: '1 album without artwork',
    );
    return '$_temp0';
  }

  @override
  String get downloadsMissingSongsTitle => 'Songs Without Lyrics';

  @override
  String get downloadsMissingAlbumsTitle => 'Albums Without Artwork';

  @override
  String get downloadsBackfillNow => 'Backfill Now';

  @override
  String get downloadsBackfillLyrics => 'Finding lyrics';

  @override
  String get downloadsBackfillArtwork => 'Finding artwork';

  @override
  String downloadsBackfillProgress(int done, int total) {
    return '$done of $total';
  }

  @override
  String get downloadsBackfillOffline =>
      'Offline. Connect to the server and try again.';

  @override
  String get downloadsBackfillWifiOnly => 'Waiting for Wi-Fi.';

  @override
  String downloadsBackfillLyricsPaused(String remaining) {
    return 'Lyrics paused, resuming in $remaining';
  }

  @override
  String downloadsBackfillResult(int lyrics, int artwork) {
    return 'Last run found $lyrics lyrics and $artwork covers.';
  }

  @override
  String get downloadsCustomFolderSelected => 'Selected Folder';

  @override
  String downloadsRescanImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count existing downloads imported.',
      one: '1 existing download imported.',
      zero: 'No existing downloads imported.',
    );
    return '$_temp0';
  }

  @override
  String downloadsCustomFolderError(String message) {
    return 'Could not update download folder: $message';
  }

  @override
  String get libraryDownloadedFilterHint => 'Filter downloaded music...';

  @override
  String get libraryDownloadedSongsTitle => 'Songs';

  @override
  String libraryDownloadedStorageToggle(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs',
      one: '1 song',
    );
    return '$_temp0 · $size';
  }

  @override
  String libraryDownloadedStorageUsed(String size) {
    return '$size Used';
  }

  @override
  String libraryDownloadedStorageFree(String size) {
    return '$size Free';
  }

  @override
  String libraryDownloadedStorageFormat(String format, String size, int count) {
    return '$format $size · $count';
  }

  @override
  String get libraryDownloadedStorageSettings => 'Download Settings';

  @override
  String get libraryDownloadedDownloadingTitle => 'Downloading';

  @override
  String libraryDownloadedMoreWaiting(int count) {
    return '+ $count More Waiting';
  }

  @override
  String libraryDownloadedDownloadingSummary(int count, int percent) {
    return 'Downloading $count · $percent%';
  }

  @override
  String get libraryDownloadedEmptyTitle => 'Download Your First Track';

  @override
  String get libraryDownloadedEmptySubtitle =>
      'Tap the download icon on any song or album. Downloaded music plays without a connection.';

  @override
  String libraryDownloadedBrowse(String section) {
    return 'Browse $section';
  }

  @override
  String downloadsSearchNoResults(String query) {
    return 'No results for \"$query\"';
  }

  @override
  String get libraryDownloadedOnlyFilter => 'Downloaded';

  @override
  String get libraryDownloadedOnlyEmpty => 'No Downloaded Content';

  @override
  String get libraryDownloadedOnlyEmptySubtitle =>
      'Download albums or tracks to see them here.';

  @override
  String get libraryClearFiltersAction => 'Show All';

  @override
  String get libraryUnknownYear => 'Unknown year';

  @override
  String get cacheSettingsWifiOnlyDownloads => 'Download on Wi-Fi Only';

  @override
  String get cacheSettingsWifiOnlyDownloadsSub =>
      'Pause downloads when not connected to Wi-Fi.';

  @override
  String get cacheSettingsAutoDownloadStarred => 'Auto-Download Liked';

  @override
  String get cacheSettingsAutoDownloadStarredSub =>
      'Queue liked albums and songs for download automatically.';

  @override
  String get cacheSettingsAutoDownloadCellularWarningTitle =>
      'Allow Liked Downloads on Mobile Data?';

  @override
  String get cacheSettingsAutoDownloadCellularWarning =>
      'Your liked library can use a large amount of storage and mobile data when Wi-Fi-only downloads are off.';

  @override
  String get cacheSettingsAutoDownloadCellularWarningContinue => 'Continue';

  @override
  String downloadsAutoDownloadLikedConfirmTitle(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Download $countString liked songs?',
      one: 'Download 1 liked song?',
    );
    return '$_temp0';
  }

  @override
  String downloadsAutoDownloadLikedConfirmMessage(String size) {
    return 'About $size will be downloaded to this device. Songs you have already downloaded are skipped.';
  }

  @override
  String get downloadsAutoDownloadLikedConfirmMessageNoSize =>
      'Your liked songs will be downloaded to this device. Songs you have already downloaded are skipped.';

  @override
  String get downloadsAutoDownloadLikedConfirmAction => 'Download';

  @override
  String get externalSourceBadgeLabel =>
      'Remote source — not in your server library.';

  @override
  String get remoteSourceLabel => 'Remote';

  @override
  String get appearanceThemeModeLabel => 'Theme Mode';

  @override
  String get appearanceThemeLight => 'Light';

  @override
  String get appearanceThemeDark => 'Dark';

  @override
  String get appearanceThemeOled => 'OLED';

  @override
  String get appearanceThemeSystem => 'Auto';

  @override
  String get appearanceColorStyleLabel => 'Color Style';

  @override
  String get appearanceColorStyleNeutral => 'Neutral';

  @override
  String get appearanceColorStylePastel => 'Pastel';

  @override
  String get appearanceColorStyleImmersive => 'Immersive';

  @override
  String get appearanceColorStyleNight => 'Night';

  @override
  String get appearanceColorStyleNeutralSub =>
      'Neutral backgrounds. Color comes from your accent and album art.';

  @override
  String get appearanceColorStylePastelSub =>
      'Soft pastel accents on gently tinted backgrounds.';

  @override
  String get appearanceColorStyleImmersiveSub =>
      'Your accent color fills the backgrounds in deep, rich tones.';

  @override
  String get appearanceColorStyleNightSub =>
      'Warm colors with less blue light, for evening listening.';

  @override
  String get appearanceColorTuningLabel => 'Fine-Tune Colors';

  @override
  String get appearanceColorTuningColor => 'Intensity';

  @override
  String get appearanceColorTuningBrightness => 'Brightness';

  @override
  String get appearanceColorTuningMuted => 'Muted';

  @override
  String get appearanceColorTuningVivid => 'Vivid';

  @override
  String get appearanceColorTuningLighter => 'Lighter';

  @override
  String get appearanceColorTuningDeeper => 'Deeper';

  @override
  String get appearanceColorTuningDefault => 'Default';

  @override
  String get appearanceColorTuningMoreMuted => 'Make colors more muted';

  @override
  String get appearanceColorTuningMoreVivid => 'Make colors more vivid';

  @override
  String get appearanceColorTuningLighterBackgrounds =>
      'Make backgrounds lighter';

  @override
  String get appearanceColorTuningDeeperBackgrounds =>
      'Make backgrounds deeper';

  @override
  String get appearanceColorTuningReset => 'Reset';

  @override
  String appearanceColorTuningSummaryIntensity(String value) {
    return 'Intensity $value';
  }

  @override
  String appearanceColorTuningSummaryBrightness(String value) {
    return 'Brightness $value';
  }

  @override
  String appearanceColorTuningSummaryModeBrightness(String mode, String value) {
    return '$mode Brightness $value';
  }

  @override
  String get appearanceColorTuningAppliesLight => 'Applies in Light mode';

  @override
  String get appearanceColorTuningAppliesDark => 'Applies in Dark and OLED';

  @override
  String get appearanceColorTuningLooksHint =>
      'Save this as part of a Look in Appearance.';

  @override
  String get appearanceColorTuningHintNoAccent =>
      'Pick an accent color to see Intensity.';

  @override
  String get appearanceColorTuningHintMaxed =>
      'This style is already close to its most colorful here.';

  @override
  String get appearanceColorTuningBackgrounds => 'Backgrounds';

  @override
  String get appearanceColorTuningTint => 'Tint';

  @override
  String get appearanceColorTuningNone => 'None';

  @override
  String get appearanceColorTuningFull => 'Full';

  @override
  String get appearanceColorTuningLessTint => 'Use less tint';

  @override
  String get appearanceColorTuningMoreTint => 'Use more tint';

  @override
  String get appearanceColorTuningTintOled =>
      'OLED keeps pure black, so Tint only colors the panels.';

  @override
  String get appearanceColorTuningControls => 'Controls';

  @override
  String get appearanceColorTuningControlsAccent => 'Accent';

  @override
  String get appearanceColorTuningControlsWhite => 'White';

  @override
  String get appearanceColorTuningControlsHint =>
      'White fills Play and sliders instead of the accent color. In Light, selected controls use the page ink.';

  @override
  String appearanceColorTuningSummaryTint(String value) {
    return 'Tint $value';
  }

  @override
  String appearanceColorTuningSummaryModeTint(String mode, String value) {
    return '$mode Tint $value';
  }

  @override
  String get appearanceLooksLabel => 'Looks';

  @override
  String get appearanceLooksSub => 'Save and switch your whole appearance.';

  @override
  String get appearanceLooksPicker => 'Look';

  @override
  String get appearanceLooksActions => 'Look Actions';

  @override
  String get appearanceLooksSaveNew => 'Save Current as New Look';

  @override
  String get appearanceLooksUnsaved => 'Unsaved';

  @override
  String appearanceLooksSaved(String name) {
    return 'Saved to $name';
  }

  @override
  String appearanceLooksSavedAs(String name) {
    return 'Saved as $name';
  }

  @override
  String get appearanceLooksSaveAsNew => 'Save as New Look';

  @override
  String get appearanceLooksName => 'Look Name';

  @override
  String get appearanceLooksMissing => 'That Look no longer exists.';

  @override
  String appearanceLooksApplied(String name) {
    return 'Applied $name';
  }

  @override
  String get presetDiscardTitle => 'Discard changes?';

  @override
  String presetDiscardConfirm(String name) {
    return 'Discard your changes and go back to “$name”?';
  }

  @override
  String get appearancePresetCustom => 'Custom';

  @override
  String appearancePresetRenameNamed(String name) {
    return 'Rename “$name”…';
  }

  @override
  String appearancePresetDeleteNamed(String name) {
    return 'Delete “$name”';
  }

  @override
  String appearancePresetDeleteConfirm(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get appearancePresetNameEmpty => 'Enter a name.';

  @override
  String get appearancePresetNameTaken => 'That name is already in use.';

  @override
  String get appearancePresetNameReserved =>
      'That name is reserved. Choose another name.';

  @override
  String get appearanceStarterLookNavis => 'Navis';

  @override
  String get appearanceStarterLookPaper => 'Paper';

  @override
  String get appearanceStarterLookCinema => 'Cinema';

  @override
  String get appearanceStarterLookEvening => 'Evening';

  @override
  String appearanceStarterLookSemantics(String name) {
    return '$name, starter Look';
  }

  @override
  String get appearancePresetMissing => 'That preset no longer exists.';

  @override
  String get appearancePresetSaveFailure =>
      'Could not save your changes. Try again.';

  @override
  String get appearanceLanguageLabel => 'Language';

  @override
  String get appearanceLanguageSystemDefault => 'System Default';

  @override
  String get appearanceLanguageUnavailable =>
      'Language switching is disabled in this build.';

  @override
  String get appearanceLanguageEnglish => 'English';

  @override
  String get appearanceColorSchemeLabel => 'Accent Color';

  @override
  String get appearanceColorSchemeSub =>
      'Choose the accent color your color style is built from.';

  @override
  String get appearanceColorSchemeDynamicSub =>
      'Dynamic Album Color is on: album art replaces your accent when a cover has one.';

  @override
  String get appearanceColorDefault => 'Default';

  @override
  String get appearanceColorCustom => 'Custom';

  @override
  String appearanceColorSelected(Object name) {
    return 'Selected: $name';
  }

  @override
  String appearanceColorCustomSemantics(Object label) {
    return '$label, custom color';
  }

  @override
  String get appearanceColorPickerTitle => 'Pick a Custom Color';

  @override
  String get appearanceColorPickerHexLabel => 'Hex';

  @override
  String get appearanceColorPickerSave => 'Save as Preset';

  @override
  String get appearanceColorPickerApply => 'Apply';

  @override
  String get appearanceColorDeletePreset => 'Delete Preset';

  @override
  String get appearanceColorDeletePresetConfirm =>
      'Delete this custom color preset?';

  @override
  String appearanceLongPressHint(Object label) {
    return '$label (long-press to delete)';
  }

  @override
  String get appearanceNowPlayingBackgroundLabel => 'Now Playing Background';

  @override
  String get appearanceNowPlayingBackgroundTinted => 'Tinted';

  @override
  String get appearanceNowPlayingBackgroundArtwork => 'Artwork';

  @override
  String get appearanceNowPlayingBackgroundPlain => 'Plain';

  @override
  String get appearanceNowPlayingBackgroundTintedSub =>
      'A soft gradient in the album art color, or one solid color when Flat Surfaces is on.';

  @override
  String get appearanceNowPlayingBackgroundArtworkSub =>
      'The album art, blurred and veiled so text stays easy to read. Flat Surfaces uses one solid color instead.';

  @override
  String get appearanceNowPlayingBackgroundOledFlatNote =>
      'With OLED and Flat Surfaces, Now Playing stays black.';

  @override
  String get appearanceNowPlayingBackgroundPlainSub =>
      'The plain background of your theme, with no album color.';

  @override
  String get appearanceOledForAutoLabel => 'Use OLED When Dark';

  @override
  String get appearanceOledForAutoSub =>
      'In Auto, use pure black instead of Dark whenever the dark theme is on.';

  @override
  String get appearanceAutoSourceDevice => 'Follow Device';

  @override
  String get appearanceAutoSourceSchedule => 'Scheduled';

  @override
  String appearanceAutoDarkWindow(Object start, Object end) {
    return 'Dark from $start to $end, light the rest of the day.';
  }

  @override
  String get appearanceAutoDarkNever =>
      'Start and end are the same, so it is never dark.';

  @override
  String appearanceAutoDarkStartsAt(Object time) {
    return 'Dark starts at $time';
  }

  @override
  String appearanceAutoDarkEndsAt(Object time) {
    return 'Dark ends at $time';
  }

  @override
  String get appearanceAutoLooksLabel => 'Use Different Presets for Auto';

  @override
  String get appearanceAutoLooksSub =>
      'Apply a saved preset each time Auto switches between light and dark.';

  @override
  String get appearanceAutoLooksSaveFirst => 'Save a preset first';

  @override
  String get appearanceAutoLooksLight => 'Light Mode';

  @override
  String get appearanceAutoLooksDark => 'Dark Mode';

  @override
  String get appearanceAutoLooksNone => 'None (keep current look)';

  @override
  String get appearanceNightScheduleLabel => 'Night Schedule';

  @override
  String appearanceNightScheduleSub(Object start, Object end) {
    return 'Switches the color style to Night from $start to $end. Theme mode stays as set.';
  }

  @override
  String appearanceNightScheduleStartsAt(Object time) {
    return 'Starts at $time';
  }

  @override
  String appearanceNightScheduleEndsAt(Object time) {
    return 'Ends at $time';
  }

  @override
  String appearanceNightScheduleActiveNote(Object time) {
    return 'Night is on until $time.';
  }

  @override
  String get appearanceNightScheduleAlreadyNight =>
      'Your color style is already Night.';

  @override
  String get appearanceNightScheduleSameTimes =>
      'Pick different start and end times.';

  @override
  String get appearanceFlatSurfacesLabel => 'Flat Surfaces';

  @override
  String get appearanceFlatSurfacesSub =>
      'Solid colors without glows, gradients, shadows or blur. Now Playing Artwork becomes a solid color.';

  @override
  String get appearanceFlatAreaSurfacesLabel => 'Panels and Shadows';

  @override
  String get appearanceFlatAreaSurfacesSub =>
      'Solid panels and washes with no shadows, gradients or blur.';

  @override
  String get appearanceFlatAreaNowPlayingLabel => 'Now Playing';

  @override
  String get appearanceFlatAreaNowPlayingSub =>
      'A solid Now Playing screen and mini player.';

  @override
  String get appearanceFlatAreaArtworkTextLabel => 'Text Over Artwork';

  @override
  String get appearanceFlatAreaArtworkTextSub =>
      'Keep album art clear, with titles below the cover.';

  @override
  String get appearanceCornerStyleLabel => 'Corner Style';

  @override
  String get appearanceCornerStyleRounded => 'Pill';

  @override
  String get appearanceCornerStyleSoft => 'Soft';

  @override
  String get appearanceCornerStyleSquare => 'Square';

  @override
  String get appearanceCornerStyleRoundedSub =>
      'Pill-shaped buttons, chips and tags; gently rounded cards.';

  @override
  String get appearanceCornerStyleSoftSub =>
      'Larger, softer corners on cards, buttons and sheets.';

  @override
  String get appearanceCornerStyleSquareSub =>
      'Crisp corners on cards, buttons and chips.';

  @override
  String get appearanceCornerStyleArtworkNote =>
      'Artwork follows the art shapes below.';

  @override
  String get appearanceDynamicAlbumColorLabel => 'Dynamic Album Color';

  @override
  String get appearanceDynamicAlbumColorSub =>
      'Album art replaces your accent when a cover has one.';

  @override
  String get appearanceDynamicAlbumColorPerformanceSub =>
      'Off while Performance Mode is on';

  @override
  String get performanceModeTitle => 'Performance Mode';

  @override
  String get performanceModeDescription =>
      'Turns off motion effects and album colors so Navis runs smoother and cooler.';

  @override
  String get performanceModeAuto => 'Auto';

  @override
  String get performanceModeOn => 'On';

  @override
  String get performanceModeOff => 'Off';

  @override
  String get performanceModeStatusWeakDevice => 'On now: weak device';

  @override
  String get performanceModeStatusThermal => 'On now: device is warm';

  @override
  String get performanceModeStatusBatterySaver => 'On now: battery saver';

  @override
  String get performanceModeStatusFullEffects => 'Full effects on this device';

  @override
  String get appearanceAlbumArtShadeLabel => 'Album Art Shade';

  @override
  String get appearanceAlbumArtShadeSub =>
      'A solid shade behind album titles for easier reading.';

  @override
  String get appearanceAlbumArtShadeFlatNote =>
      'Album titles sit below the art while Flat text over artwork is on.';

  @override
  String get appearanceAlbumArtCoverColorLabel => 'Use Cover Color';

  @override
  String get appearanceAlbumArtCoverColorSub =>
      'Tint the shade with a color from each cover.';

  @override
  String get cacheSettingsCoverArtSection => 'Cover Art Cache';

  @override
  String get cacheSettingsCoverArtDescription =>
      'Cached album artwork images. Larger limits reduce network requests but use more storage.';

  @override
  String get cacheSettingsCoverArtMaxLabel => 'Maximum Images';

  @override
  String cacheSettingsCoverArtMaxValue(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString images',
      one: '1 image',
    );
    return '$_temp0';
  }

  @override
  String get cacheSettingsCoverArtRestart =>
      'Changes take effect after restarting the app.';

  @override
  String get cacheSettingsCoverArtUnlimitedLabel => 'No Limit';

  @override
  String get cacheSettingsCoverArtUnlimitedSubtitle =>
      'Store all cover art on disk without restriction.';

  @override
  String get aboutTitle => 'About';

  @override
  String get aboutVersion => 'Version';

  @override
  String get aboutChangelog => 'Changelog';

  @override
  String get aboutChangelogSub => 'See every version\'s changes and bug fixes.';

  @override
  String get aboutWebsite => 'Website';

  @override
  String get aboutPrivacyPolicy => 'Privacy Policy';

  @override
  String get aboutPrivacyPolicySub => 'The full policy on the Navis website.';

  @override
  String get aboutLicense => 'License';

  @override
  String get aboutLicenseSub => 'GNU GPL v3.0 or later';

  @override
  String get aboutSourceCode => 'Source Code';

  @override
  String get aboutReportBug => 'Report a Bug';

  @override
  String get aboutContact => 'Contact Support';

  @override
  String aboutLinkOpenFailed(String target) {
    return 'Couldn\'t open $target.';
  }

  @override
  String get changelogSpecialThanks => 'Special Thanks';

  @override
  String get changelogDiscoveryDismiss => 'Dismiss Update Notes';

  @override
  String changelogDiscoverySemanticLabel(String version) {
    return 'What’s new in version $version';
  }

  @override
  String changelogDiscoveryCheckOut(String version) {
    return 'Meet Navis $version';
  }

  @override
  String changelogDiscoveryCheckOutNamed(String version, String codename) {
    return 'Meet Navis $version “$codename”';
  }

  @override
  String changelogDiscoveryUpdatedTo(String version) {
    return 'Updated to $version';
  }

  @override
  String get changelogEmpty => 'No Changelog Entries Yet.';

  @override
  String get changelogEntryTypeNew => 'New';

  @override
  String get changelogEntryTypeImproved => 'Improved';

  @override
  String get changelogEntryTypeFixed => 'Fixed';

  @override
  String get changelogFilterAll => 'All';

  @override
  String changelogChangeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count changes',
      one: '1 change',
    );
    return '$_temp0';
  }

  @override
  String changelogShowAllFixes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Show $count more fixes',
      one: 'Show 1 more fix',
    );
    return '$_temp0';
  }

  @override
  String get changelogShowFewerFixes => 'Show Fewer Fixes';

  @override
  String changelogOtherPlatforms(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count changes for other platforms',
      one: '1 change for other platforms',
    );
    return '$_temp0';
  }

  @override
  String get changelogHideOtherPlatforms => 'Hide changes for other platforms';

  @override
  String get changelogEarlierReleases => 'Earlier Releases';

  @override
  String get changelogReleases => 'Releases';

  @override
  String changelogPartOf(String version) {
    return 'Part of $version';
  }

  @override
  String changelogPartOfNamed(String version, String codename) {
    return 'Part of $version “$codename”';
  }

  @override
  String get changelogHighlights => 'Highlights';

  @override
  String get changelogAllChanges => 'All Changes';

  @override
  String changelogDiscoveryAndMore(String list, int count) {
    return '$list and $count more';
  }

  @override
  String get aboutHelpLinksSection => 'Help and Links';

  @override
  String get aboutLicenses => 'Open-Source Licenses';

  @override
  String get aboutLicensesSub =>
      'Navis is GPL v3.0 or later. Third-party licenses.';

  @override
  String get licensesLead =>
      '© 2026 Khalifa (Porthorion). Packages with the same license text are grouped together.';

  @override
  String licensesPackageCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count packages',
      one: '1 package',
    );
    return '$_temp0';
  }

  @override
  String get privacyTitle => 'Privacy';

  @override
  String get privacySub =>
      'How Navis handles your data. Includes the full policy.';

  @override
  String get aboutDataUsageTitle => 'Network Usage';

  @override
  String get aboutDataUsageSubtitle =>
      'Local network usage estimates by feature and network type.';

  @override
  String get aboutDataUsageToday => 'Today';

  @override
  String get aboutDataUsageSevenDays => 'Last 7 Days';

  @override
  String get aboutDataUsageThirtyDays => 'Last 30 Days';

  @override
  String get aboutDataUsageBreakdown => 'Last 7 Days by Feature';

  @override
  String get aboutDataUsageEmpty => 'No Usage Recorded Yet.';

  @override
  String get aboutDataUsageUnavailable => 'Usage stats unavailable.';

  @override
  String aboutDataUsageRequests(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count requests',
      one: '1 request',
      zero: 'No requests',
    );
    return '$_temp0';
  }

  @override
  String get aboutDataUsageReset => 'Reset Usage Stats';

  @override
  String get aboutDataUsageResetConfirmTitle => 'Reset Usage Stats?';

  @override
  String get aboutDataUsageResetConfirmMessage =>
      'This clears local network usage totals on this device.';

  @override
  String get aboutDataUsageResetCancel => 'Cancel';

  @override
  String get aboutDataUsageResetConfirmAction => 'Reset';

  @override
  String get aboutDataUsageResetFailed => 'Could not reset usage stats.';

  @override
  String get aboutDataUsageNetworkWifi => 'Wi-Fi';

  @override
  String get aboutDataUsageNetworkMobile => 'Mobile';

  @override
  String get aboutDataUsageNetworkOffline => 'Offline';

  @override
  String get aboutDataUsageNetworkOther => 'Other Network';

  @override
  String get aboutDataUsageCategoryAudioStreaming => 'Audio Streaming';

  @override
  String get aboutDataUsageCategoryDownloads => 'Downloads';

  @override
  String get aboutDataUsageCategoryCoverArt => 'Cover Art';

  @override
  String get aboutDataUsageCategoryLibrarySync => 'Library Sync';

  @override
  String get aboutDataUsageCategoryLyrics => 'Lyrics';

  @override
  String get aboutDataUsageCategoryScrobbling => 'Scrobbling';

  @override
  String get aboutDataUsageCategoryRecommendations => 'Recommendations';

  @override
  String get aboutDataUsageCategoryUpdates => 'Updates';

  @override
  String get aboutDataUsageCategoryOtherApi => 'Other API';

  @override
  String get updateCheckTitle => 'Check for Updates';

  @override
  String get updateCheckFailed =>
      'Couldn\'t check for updates. Check your connection and try again.';

  @override
  String get updateChecking => 'Checking…';

  @override
  String get updatePillUpToDate => 'Up to date · Check again';

  @override
  String get updatePillFailed => 'Check failed · Try again';

  @override
  String updatePillInstall(String version) {
    return 'Update to $version';
  }

  @override
  String updatePillDownload(String version) {
    return 'Download $version';
  }

  @override
  String get updateCheckAgain => 'Check again';

  @override
  String get updateAvailableTitle => 'Update Available';

  @override
  String updateAvailableBody(String version) {
    return '$version is ready to download.';
  }

  @override
  String updateReadyTitle(String version) {
    return 'Navis $version Is Ready';
  }

  @override
  String get updateReadyBodyInstall => 'Installs in a minute.';

  @override
  String get updateReadyBodyDownload => 'Opens the download page.';

  @override
  String get updateDownload => 'Download';

  @override
  String get updateDismiss => 'Dismiss';

  @override
  String get updateAvailableNotice => 'Update available';

  @override
  String get updateView => 'View';

  @override
  String get updateUpToDate => 'Navis is up to date.';

  @override
  String get updateInstall => 'Install';

  @override
  String get updateRetry => 'Retry';

  @override
  String get updateReleaseNotes => 'Release Notes';

  @override
  String updateDownloading(String version) {
    return 'Downloading $version…';
  }

  @override
  String get updateReadyToInstall => 'Download complete. Ready to install.';

  @override
  String get updateDownloadFailed => 'Download failed. Please try again.';

  @override
  String get updateDownloadDamaged =>
      'The update download was damaged. Try again.';

  @override
  String get updateApplyFailed => 'Could not apply the update automatically.';

  @override
  String get updateReadyToRestart =>
      'Download complete. Restart the app to apply the update.';

  @override
  String get updateRestartAndUpdate => 'Restart & Update';

  @override
  String get updateApplying => 'Applying update…';

  @override
  String get updateInstallingPackage =>
      'Installing the update. This can take a minute.';

  @override
  String get updateNoWriteAccess =>
      'Navis cannot update itself from this location. Please download manually.';

  @override
  String get updateMoveToApplications =>
      'Move Navis to the Applications folder to update it.';

  @override
  String get updateUsePackageManager =>
      'Navis was installed by your system\'s package manager. Update it from there, for example with your software updater or AUR helper.';

  @override
  String get updateSignatureMismatch =>
      'This update is signed with a different key than your installed version. Uninstall Navis, then install the new version manually.';

  @override
  String get updateDownloadManually => 'Download Manually';

  @override
  String get updatePlayStoreTitle => 'Update on Google Play';

  @override
  String updatePlayStoreBody(String version) {
    return '$version is available on Google Play. Update there to get the latest release.';
  }

  @override
  String get updateOpenPlayStore => 'Open in Play Store';

  @override
  String get updatePlayStoreFallbackNotice =>
      'Could not open Google Play. Opening the release page instead.';

  @override
  String get appearancePagesSectionLabel => 'Page Visibility';

  @override
  String get appearanceShowRadioPageSubtitle =>
      'Show the Radio tab in the Library screen.';

  @override
  String get appearanceShowDownloadedPageSubtitle =>
      'Show the Downloaded tab in the Library screen.';

  @override
  String get appearanceShowPlaylistsPageSubtitle =>
      'Show the Playlists tab in the Library screen.';

  @override
  String get appearanceShowArtistsPageSubtitle =>
      'Show the Artists tab in the Library screen.';

  @override
  String get appearanceShowLikedPageSubtitle =>
      'Show the Liked tab in the Library screen.';

  @override
  String get appearanceGridDensityAuto => 'Auto';

  @override
  String appearancePreviewLabel(String section) {
    return 'Preview · $section';
  }

  @override
  String appearancePreviewCounter(int index, int count) {
    return '$index / $count';
  }

  @override
  String get appearancePreviewButton => 'Button';

  @override
  String get appearancePreviewSheet => 'Sheet Corner';

  @override
  String get appearancePreviewCard => 'Card';

  @override
  String get appearanceNpArtShapeSub =>
      'Changes the cover on Now Playing. The floating nav and player have their own Floating Shape in Layout.';

  @override
  String get appearanceNpArtShapeDesktopSub =>
      'Changes the cover on Now Playing. The separate Mini Player window has its own Mini Player Shape in Layout.';

  @override
  String get appearanceMiniPlayerArtShapeLabel => 'Floating Shape';

  @override
  String get appearanceMiniPlayerArtShapeSub =>
      'Shape of the floating nav and player.';

  @override
  String get appearanceMiniPlayerArtShapeDesktopLabel => 'Mini Player Shape';

  @override
  String get appearanceMiniPlayerArtShapeDesktopSub =>
      'Shape of the cover in the separate Mini Player window.';

  @override
  String get appearanceDesktopWideNote =>
      'Applies to Now Playing in a wide window.';

  @override
  String get appearanceCoverArtShapeSub =>
      'The cover shape in album grids and carousels.';

  @override
  String get appearanceArtistCardShapeSub =>
      'The shape of artist pictures in grids and carousels.';

  @override
  String get appearanceCoverArtShapeSubLabel => 'Library & Carousel Art';

  @override
  String get appearanceNpArtShapeLabel => 'Cover Shape';

  @override
  String get appearanceNowPlayingLayoutLabel => 'Now Playing Layout';

  @override
  String get appearanceNowPlayingLayoutSub =>
      'How the full player arranges the cover and controls.';

  @override
  String get appearanceNowPlayingLayoutClassic => 'Classic';

  @override
  String get appearanceNowPlayingLayoutClassicSub =>
      'Framed cover above the controls.';

  @override
  String get appearanceNowPlayingLayoutModern => 'Modern';

  @override
  String get appearanceNowPlayingLayoutModernSub =>
      'The cover fills the top of the screen. Artwork shape does not apply.';

  @override
  String get appearanceNowPlayingLayoutModernHint =>
      'Looks best with Background set to Artwork.';

  @override
  String get appearanceNowPlayingLayoutUpNext => 'Up Next';

  @override
  String get appearanceNowPlayingLayoutUpNextSub =>
      'A large cover with the next songs in a sheet you can pull up.';

  @override
  String get appearanceNowPlayingLayoutClassicSubDesktop =>
      'Cover beside the controls.';

  @override
  String get appearanceNowPlayingLayoutModernSubDesktop =>
      'A big centred cover with the controls beneath.';

  @override
  String get appearanceNowPlayingLayoutUpNextSubDesktop =>
      'Classic, with the next songs beside it on wide windows and under the controls otherwise.';

  @override
  String get appearanceNowPlayingTitleAlign => 'Title Alignment';

  @override
  String get appearanceNowPlayingTitleAlignCenter => 'Centred';

  @override
  String get appearanceNowPlayingTitleAlignStart => 'Aligned';

  @override
  String get appearanceNowPlayingFullCoverLabel => 'Show Full Cover';

  @override
  String get appearanceNowPlayingFullCoverSub =>
      'The whole cover as a card instead of filling the top of the screen.';

  @override
  String get appearanceNowPlayingCardEffect => 'Card Effect';

  @override
  String get appearanceNowPlayingCardEffectShadow => 'Shadow';

  @override
  String get appearanceNowPlayingCardEffectGlow => 'Glow';

  @override
  String get appearanceNowPlayingCardEffectFlatNote =>
      'No shadow or glow while Flat Now Playing is on.';

  @override
  String get appearanceNowPlayingPushStatusBarLabel => 'Push Status Bar Down';

  @override
  String get appearanceNowPlayingPushStatusBarSub =>
      'Starts the player below the status bar.';

  @override
  String get appearanceLyricsModeStyleLabel => 'Lyrics Style';

  @override
  String get appearanceLyricsModeStyleSub =>
      'How Now Playing looks when you turn on Lyrics.';

  @override
  String get appearanceLyricsModeStyleCoverStays => 'Cover';

  @override
  String get appearanceLyricsModeStyleImmersive => 'Immersive';

  @override
  String get appearanceLyricsModeStyleCoverStaysSub =>
      'The cover moves aside and the lyrics fill the rest.';

  @override
  String get appearanceLyricsModeStyleImmersiveSub =>
      'The lyrics fill the stage over your artwork.';

  @override
  String get appearanceMiniPlayerStyleLabel => 'Mini Player Style';

  @override
  String get appearanceMiniPlayerStyleSub =>
      'The player above the nav bar. Its card always fits around the cover.';

  @override
  String get appearanceMiniPlayerStyleFloating => 'Floating';

  @override
  String get appearanceMiniPlayerStyleFloatingSub =>
      'A rounded card that floats above the nav bar.';

  @override
  String get appearanceMiniPlayerStyleCompact => 'Compact';

  @override
  String get appearanceMiniPlayerStyleCompactSub =>
      'A slimmer player: cover, title and play.';

  @override
  String get appearanceMiniPlayerStyleDocked => 'Docked';

  @override
  String get appearanceMiniPlayerStyleDockedSub =>
      'A full-width strip, sitting on the navigation bar.';

  @override
  String get appearanceMiniPlayerStyleDockedNeedsNavBar =>
      'Docked needs the Docked Nav Bar.';

  @override
  String get appearanceMiniPlayerProgressLabel => 'Mini Player Progress';

  @override
  String get appearanceMiniPlayerProgressSub =>
      'Where the song position shows. Radio never shows one.';

  @override
  String get appearanceMiniPlayerProgressRing => 'Play Ring';

  @override
  String get appearanceMiniPlayerProgressRingSub =>
      'A thin ring around the play button fills as the song plays.';

  @override
  String get appearanceMiniPlayerProgressEdgeLine => 'Edge';

  @override
  String get appearanceMiniPlayerProgressEdgeLineSub =>
      'A line along the bottom edge of the card, following its curve.';

  @override
  String get appearanceMiniPlayerProgressFill => 'Fill';

  @override
  String get appearanceMiniPlayerProgressFillSub =>
      'The card fills with your accent from left to right.';

  @override
  String get appearanceMiniPlayerProgressCoverRing => 'Cover';

  @override
  String get appearanceMiniPlayerProgressCoverRingSub =>
      'A ring around the cover fills as the song plays.';

  @override
  String get appearanceMiniPlayerProgressOff => 'Off';

  @override
  String get appearanceMiniPlayerProgressOffSub =>
      'No progress on the mini player.';

  @override
  String get appearanceMiniPlayerCaption => 'Mini Player';

  @override
  String get appearanceNavigationCaption => 'Navigation';

  @override
  String get appearanceNavBarStyleLabel => 'Nav Bar Style';

  @override
  String get appearanceNavBarStyleSub =>
      'How you move between Home, Library, Search and Settings.';

  @override
  String get appearanceNavBarStyleFloating => 'Floating';

  @override
  String get appearanceNavBarStyleFloatingSub =>
      'A floating bar. The page scrolls visibly around it.';

  @override
  String get appearanceNavBarStyleDocked => 'Docked';

  @override
  String get appearanceNavBarStyleDockedSub =>
      'A full-width bar on the bottom edge.';

  @override
  String get appearancePlayerSeparationLabel => 'Player Separation';

  @override
  String get appearancePlayerSeparationSub =>
      'How the mini player and the nav bar divide the merged floating bar.';

  @override
  String get appearancePlayerSeparationDivider => 'Divider';

  @override
  String get appearancePlayerSeparationPlate => 'Plate';

  @override
  String get appearancePlayerSeparationNone => 'None';

  @override
  String get appearanceFloatingNavLabelsLabel => 'Nav Bar Labels';

  @override
  String get appearanceFloatingNavLabelsSub =>
      'Labels under every tab, icons only with a dot under the current one, or Classic: icons with the label of the current tab only.';

  @override
  String get appearanceFloatingNavLabelsLabels => 'Labels';

  @override
  String get appearanceFloatingNavLabelsIcons => 'Icon Only';

  @override
  String get appearanceFloatingNavLabelsClassic => 'Classic';

  @override
  String get appearanceWaveformSeekBarLabel => 'Waveform Seek Bar';

  @override
  String get appearanceWaveformSeekBarSub =>
      'Draw the song\'s waveform on the seek bar once it is downloaded or cached.';

  @override
  String get appearanceWaveformModeOn => 'On';

  @override
  String get appearanceWaveformModeOff => 'Off';

  @override
  String get appearanceWaveformStyleLabel => 'Waveform Style';

  @override
  String get appearanceWaveformStyleBars => 'Bars';

  @override
  String get appearanceWaveformStyleMirrored => 'Mirrored';

  @override
  String get appearanceWaveformStyleSmooth => 'Smooth';

  @override
  String get appearanceWaveformShowHandleLabel => 'Show Seek Handle';

  @override
  String get appearanceWaveformShowHandleSub =>
      'Draw a playhead on the waveform. Off shows the played part only.';

  @override
  String get desktopPlayerBarSectionLabel => 'Player Bar';

  @override
  String get desktopWaveformBarLabel => 'Waveform in the Player Bar';

  @override
  String get desktopWaveformBarSub =>
      'Draw the waveform on the bottom bar\'s seek line. Follows Waveform Seek Bar in Appearance.';

  @override
  String get appearanceNavHideOnScrollLabel => 'Hide on Scroll';

  @override
  String get appearanceNavHideOnScrollSub =>
      'Hide the nav bar while scrolling down.';

  @override
  String get appearanceArtistCardShapeLabel => 'Artist Card Art';

  @override
  String get shapeSquare => 'Square';

  @override
  String get shapeRounded => 'Rounded';

  @override
  String get shapeCircle => 'Circle';

  @override
  String get appearanceArtistViewModeLabel => 'Artist View Mode';

  @override
  String get appearanceArtistViewModeGrid => 'Grid';

  @override
  String get appearanceArtistViewModeList => 'List';

  @override
  String get appearanceHomeSectionsLabel => 'Home Sections';

  @override
  String get interfaceHomeSectionsGroupTitle => 'Show and Order Sections';

  @override
  String interfaceHomeSectionsCount(int shown, int total) {
    return '$shown of $total shown';
  }

  @override
  String get appearanceDensityLabel => 'Density';

  @override
  String get appearanceDensitySub =>
      'Spacing for Home, track lists, playlists and artist lists.';

  @override
  String get appearanceDensityComfortable => 'Comfortable';

  @override
  String get appearanceDensityCompact => 'Compact';

  @override
  String get appearanceKeepTitleVersionLabel => 'Keep Song Versions Visible';

  @override
  String get appearanceKeepTitleVersionSub =>
      'Long titles keep tags like (Remastered) or (Radio Edit) whole and shorten the name instead.';

  @override
  String get interfaceSearchHeading => 'Search';

  @override
  String get searchShowRemoteResultsLabel => 'Show Remote Results';

  @override
  String get searchShowRemoteResultsSub =>
      'Include songs, albums and artists from your server\'s remote catalogue in Search.';

  @override
  String get settingsSearchKeywordsShowRemoteResults =>
      'search remote results catalogue external octo-fiesta deezer hide';

  @override
  String get interfaceSongTitlesHeading => 'Song Titles';

  @override
  String get desktopNavbarSectionLabel => 'Navigation';

  @override
  String get desktopNavbarStyleLabel => 'Navigation Style';

  @override
  String get desktopNavbarStyleDefault => 'Default';

  @override
  String get desktopNavbarStyleIcons => 'Icons';

  @override
  String get desktopNavbarStyleSub =>
      'Windows narrower than 1100 points always show icons.';

  @override
  String get desktopSidePanelSectionLabel => 'Queue and Info Panel';

  @override
  String get desktopSidePanelStyleLabel => 'Panel Style';

  @override
  String get desktopSidePanelStyleDocked => 'Docked';

  @override
  String get desktopSidePanelStyleFloating => 'Floating';

  @override
  String get desktopSidePanelStyleSub =>
      'Docked sits beside the page in windows 1200 points and wider; narrower windows always float it.';

  @override
  String get desktopNavbarAutohideLabel => 'Collapse Sidebar';

  @override
  String get desktopNavbarAutohideSub =>
      'When inactive, the sidebar collapses to icons. Hover it to expand.';

  @override
  String get desktopNavbarLockTooltip => 'Keep Sidebar Expanded';

  @override
  String get desktopNavbarUnlockTooltip => 'Collapse Sidebar When Inactive';

  @override
  String get homeSectionRecentlyLikedAlbums => 'Recently Liked Albums';

  @override
  String get homeSectionLikedTracks => 'Liked Tracks';

  @override
  String get homeSectionRecentlyAdded => 'Recently Added';

  @override
  String get homeSectionRecentlyPlayed => 'Recently Played';

  @override
  String get homeSectionRandomAlbums => 'You Might Like';

  @override
  String get homeSectionRandomAlbumList => 'Random Albums';

  @override
  String get homeSectionMostPlayed => 'Most Played';

  @override
  String get homeSectionRecentlyPlayedTracks => 'Recently Played Tracks';

  @override
  String get homeSectionFrequentAlbums => 'Frequent Albums';

  @override
  String get homeSectionNewReleases => 'New Releases';

  @override
  String get homeSectionQuickActions => 'Quick Actions';

  @override
  String get homeSectionJumpBackIn => 'Jump Back In';

  @override
  String get homeSectionQuickPicks => 'Quick Picks';

  @override
  String get homeSectionYourArtists => 'Your Artists';

  @override
  String get homeSectionBrowseByGenre => 'Browse by Genre';

  @override
  String get homeSectionNeedsGenresPage => 'Needs the Genres page.';

  @override
  String get homeSectionNeedsArtistsPage => 'Needs the Artists page.';

  @override
  String get homeJumpBackInDismiss => 'Dismiss';

  @override
  String get homeJumpBackInPlayedJustNow => 'Played just now';

  @override
  String homeJumpBackInPlayedMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count minutes',
      one: '1 minute',
    );
    return 'Played $_temp0 ago';
  }

  @override
  String homeJumpBackInPlayedHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hours',
      one: '1 hour',
    );
    return 'Played $_temp0 ago';
  }

  @override
  String homeJumpBackInPlayedDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: '1 day',
    );
    return 'Played $_temp0 ago';
  }

  @override
  String homeJumpBackInPlayedWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count weeks',
      one: '1 week',
    );
    return 'Played $_temp0 ago';
  }

  @override
  String get homeSectionTurnOnPage => 'Turn On';

  @override
  String get homeSectionByDecade => 'By Decade';

  @override
  String get homeSectionRadio => 'Radio';

  @override
  String get homeSectionOnThisDay => 'On This Day';

  @override
  String get homeSectionNeedsRadioPage => 'Needs the Radio page.';

  @override
  String homeByDecadeTitle(String decade) {
    return 'From the $decade';
  }

  @override
  String homeDecadeLabel(String decade) {
    return '${decade}s';
  }

  @override
  String get homePlayedToday => 'Today';

  @override
  String get homePlayedYesterday => 'Yesterday';

  @override
  String cacheSettingsCoverArtSizeLabel(String size) {
    return 'Storage used: $size';
  }

  @override
  String get cacheSettingsPrecacheTitle => 'Pre-Cache All Album Art';

  @override
  String get cacheSettingsPrecacheMeteredConfirmTitle =>
      'Download Art on Mobile Data?';

  @override
  String get cacheSettingsPrecacheMeteredConfirmBody =>
      'This downloads artwork for every album and can use a lot of data on your current connection.';

  @override
  String get cacheSettingsPrecacheMeteredConfirmAction => 'Download Anyway';

  @override
  String get cacheSettingsPrecacheSubtitle =>
      'Download artwork for every album to the device now. Only available when cover art cache has no limit.';

  @override
  String cacheSettingsPrecachingProgress(int done, int total) {
    return 'Caching $done of $total...';
  }

  @override
  String get serverSettingsSignOutConfirmTitle => 'Sign Out';

  @override
  String get serverSettingsSignOutConfirmMessage =>
      'How would you like to handle your local library data? Clearing local data permanently deletes your downloads, caches, library metadata, and history, including playlists and radio stations saved on this device.';

  @override
  String get signOutKeptFilesNote =>
      'Files in a folder you chose, and files Navis no longer keeps track of or cannot delete, can stay on this device.';

  @override
  String get signOutKeptFilesNoteIOS =>
      'Music you added to the Navis folder yourself is deleted too if Navis lists it as a download. Other files there can stay.';

  @override
  String get songStatusQueued => 'Queued for download';

  @override
  String get songStatusDownloading => 'Downloading…';

  @override
  String get songStatusDownloaded => 'Downloaded';

  @override
  String get songStatusCachedTooltip => 'Cached — tap to download';

  @override
  String get downloadsRemoveConfirmTitle => 'Remove Download?';

  @override
  String get downloadsRemoveConfirmContent =>
      'The downloaded file will be permanently deleted.';

  @override
  String get downloadsRemoveConfirmContentSeveral =>
      'Downloaded files will be permanently deleted.';

  @override
  String get downloadsRemoveOwnFile =>
      'This file is in a folder you can add music to. If you put it there yourself, your own file is deleted too.';

  @override
  String downloadsRemoveOwnFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count of these files are in a folder you can add music to. If you put them there yourself, your own files are deleted too.',
      one: '1 of these files is in a folder you can add music to. If you put it there yourself, your own file is deleted too.',
    );
    return '$_temp0';
  }

  @override
  String downloadsRemoveKept(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count downloads are still on this device. Try again.',
      one: '1 download is still on this device. Try again.',
    );
    return '$_temp0';
  }

  @override
  String get downloadsRemoveIncomplete =>
      'Some downloads are still on this device. Try again.';

  @override
  String get deleteDownloadAction => 'Delete Download';

  @override
  String get libraryAlbumMenuPlay => 'Play Album';

  @override
  String get libraryAlbumMenuAddToQueue => 'Add to Queue';

  @override
  String get libraryAlbumMenuDownload => 'Download Album';

  @override
  String get libraryAlbumAddedToQueue => 'Album added to queue';

  @override
  String get actionLike => 'Like';

  @override
  String get actionLikeUnavailableRemote => 'Like unavailable for remote songs';

  @override
  String get actionLiked => 'Liked';

  @override
  String get actionMore => 'More';

  @override
  String get remoteSourceActionUnavailable =>
      'Not available for remote tracks.';

  @override
  String get remoteSourceInstantMixUnavailable =>
      'Instant Mix requires a locally scanned track.';

  @override
  String get commonSave => 'Save';

  @override
  String get commonDelete => 'Delete';

  @override
  String get commonRename => 'Rename';

  @override
  String get commonRemove => 'Remove';

  @override
  String get commonReorder => 'Reorder';

  @override
  String get matchFlowTitle => 'Match Flow';

  @override
  String get matchFlowPlaybackSettingsSubtitle =>
      'Expand a selected master song into a saved local playback flow.';

  @override
  String get matchFlowManageTitle => 'Manage Match Flows';

  @override
  String get matchFlowCreateAction => 'New Flow';

  @override
  String get matchFlowEmptyTitle => 'No Match Flows Yet';

  @override
  String get matchFlowEmptySubtitle =>
      'Create a flow, choose a master song, then add the songs that should follow it.';

  @override
  String get matchFlowLoadError => 'Could Not Load Match Flow';

  @override
  String get matchFlowSaveError => 'Could not save Match Flow. Try again.';

  @override
  String get matchFlowSongAlreadyInFlow => 'This song is already in the flow.';

  @override
  String get matchFlowMissing => 'Match Flow no longer exists.';

  @override
  String get matchFlowMasterSongInAnotherFlow =>
      'This song is already the master song in another flow.';

  @override
  String matchFlowSongCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs',
      one: '1 song',
      zero: 'No songs',
    );
    return '$_temp0';
  }

  @override
  String get matchFlowContentsTitle => 'Flow Contents';

  @override
  String get matchFlowExpandContents => 'Expand Flow Contents';

  @override
  String get matchFlowCollapseContents => 'Collapse Flow Contents';

  @override
  String get matchFlowNoSongs => 'Add a song to set the master.';

  @override
  String get matchFlowAddSongAction => 'Add Song';

  @override
  String get matchFlowAddSongTitle => 'Add Song';

  @override
  String get matchFlowSearchHint => 'Search songs';

  @override
  String get matchFlowNoSearchResults => 'No Songs Found';

  @override
  String get matchFlowRenameTitle => 'Rename Flow';

  @override
  String get matchFlowNameLabel => 'Flow Name';

  @override
  String get matchFlowDeleteTitle => 'Delete Flow?';

  @override
  String matchFlowDeleteMessage(String name) {
    return 'Delete “$name” and its song order?';
  }

  @override
  String get matchFlowMasterLabel => 'Master';

  @override
  String matchFlowUnresolvedSong(String songId) {
    return 'Unresolved Song $songId';
  }

  @override
  String get desktopViewTitle => 'Desktop View';

  @override
  String get desktopWindowUnavailable =>
      'Desktop window controls are only available in the desktop app.';

  @override
  String get desktopMiniPlayerTitle => 'Mini Player';

  @override
  String get desktopMiniPlayerDescription =>
      'Use a compact, playback-focused Navis window.';

  @override
  String get desktopMiniPlayerOpen => 'Open Mini Player';

  @override
  String get desktopReturnToView => 'Return to Desktop View';

  @override
  String get desktopMiniPlayerKeepOnTop => 'Keep Mini Player on Top';

  @override
  String get desktopMiniPlayerStopOnTop => 'Stop Keeping Mini Player on Top';

  @override
  String get desktopMiniPlayerKeepOnTopDescription =>
      'Keep the compact player above other windows. This only applies in Mini Player.';

  @override
  String get desktopMiniPlayerKeepOnTopUnavailable =>
      'Always-on-top is unavailable in this Linux Wayland session. Your desktop compositor controls window stacking.';

  @override
  String get desktopMiniPlayerTooSmallTitle => 'Mini Player Is Too Small';

  @override
  String get desktopMiniPlayerTooSmallDescription =>
      'Mini Player needs at least 560 by 360 logical pixels. Restoring its last valid size.';

  @override
  String get desktopNothingPlaying => 'Nothing playing';

  @override
  String get desktopChooseSomething => 'Choose something to play';

  @override
  String get desktopNothingPlayingPrompt =>
      'Return to Desktop View to choose something to play.';

  @override
  String get desktopPlaybackUnavailableTooltip =>
      'Unavailable Until Something Is Playing';

  @override
  String get desktopFavoriteUnavailableForRadio =>
      'Favorite is unavailable for radio';

  @override
  String get desktopLyricsUnavailableForRadio =>
      'Lyrics are unavailable for radio';

  @override
  String get desktopQueueUnavailableForRadio =>
      'Queue is unavailable for radio';

  @override
  String get desktopWindowTooSmallTitle =>
      'This Window Is Too Small for Desktop View';

  @override
  String get desktopWindowMinimumDescription =>
      'Desktop View needs at least 800 by 600 logical pixels.';

  @override
  String get desktopReturnQuestion => 'Return to Desktop View?';

  @override
  String get desktopReturnDescription =>
      'The window is now large enough for the full desktop interface.';

  @override
  String get desktopSwitchToMiniPlayer => 'Switch to Mini Player';

  @override
  String get desktopRestoreSize => 'Restore Desktop Size';

  @override
  String get desktopKeepMiniPlayer => 'Keep Mini Player';

  @override
  String get desktopViewUnavailableOnDisplay =>
      'This display cannot fit Desktop View. Mini Player is available until Navis moves to a larger display.';

  @override
  String get unavailableReviewTitle => 'Unavailable Items';

  @override
  String get unavailableReviewEmptyTitle => 'Nothing Unavailable';

  @override
  String get unavailableReviewEmpty =>
      'Songs that disappear from your server show up here, so you can remove them from your likes.';

  @override
  String unavailableReviewLead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items unavailable',
      one: '1 item unavailable',
    );
    return '$_temp0';
  }

  @override
  String get unavailableReviewGroupRemoveAll => 'Remove All';

  @override
  String unavailableReviewGroupSongs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs',
      one: '1 song',
    );
    return '$_temp0';
  }

  @override
  String get unavailableReviewIntro =>
      'These items are no longer on your server. Your likes, ratings and playlists still keep them, and nothing is deleted unless you choose.';

  @override
  String get unavailableReviewLoadError => 'Could not load the review list.';

  @override
  String get unavailableReviewUnknownTitle => 'Unknown Item';

  @override
  String get unavailableReviewReasonMissing =>
      'No longer on your server. It stays in your likes, ratings and playlists until you decide.';

  @override
  String get unavailableReviewReasonAmbiguous =>
      'More than one match was possible. Check the replacement before anything is relinked.';

  @override
  String get unavailableReviewReasonConflicting =>
      'The library shows conflicting details for this item. Check before anything is relinked.';

  @override
  String get unavailableReviewSectionAlbums => 'Albums';

  @override
  String get unavailableReviewSectionArtists => 'Artists';

  @override
  String get unavailableReviewSectionOtherSongs => 'Other Songs';

  @override
  String get unavailableReviewKeepAll => 'Keep All';

  @override
  String get unavailableReviewRemoveAllFromLiked => 'Remove All from Liked';

  @override
  String get unavailableReviewRemoveConfirmTitle => 'Remove from Liked?';

  @override
  String unavailableReviewRemoveConfirmMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'These $count songs leave your Liked list. Downloads and playlists keep them.',
      one: 'This song leaves your Liked list. Downloads and playlists keep it.',
    );
    return '$_temp0';
  }

  @override
  String get unavailableReviewRemoveConfirmAction => 'Remove';

  @override
  String get unavailableReviewFindMatch => 'Find Match';

  @override
  String get unavailableReviewKeepForLater => 'Keep for Later';

  @override
  String get unavailableReviewRemoveFromLiked => 'Remove from Liked';

  @override
  String get unavailableReviewNoMatchFound =>
      'No matching item found in the current library.';

  @override
  String get unavailableReviewRelinkTitle => 'Relink Item';

  @override
  String get unavailableReviewRelinkOld => 'Unavailable Item';

  @override
  String get unavailableReviewRelinkNew => 'Selected Replacement';

  @override
  String get unavailableReviewReferences => 'References Carried Over';

  @override
  String get unavailableReviewRelinkApply => 'Relink';

  @override
  String get unavailableReviewRelinkDismiss => 'Cancel';

  @override
  String get unavailableReviewPossibleReplacements => 'Possible Replacements';

  @override
  String get unavailableReviewStaleSelection =>
      'This selection is no longer current. Nothing was changed; the list was refreshed.';

  @override
  String get unavailableReviewRelinkFailed =>
      'Couldn’t relink this item. Try again.';

  @override
  String get unavailableReviewAlreadyResolved =>
      'This entry was already resolved.';

  @override
  String unavailableReviewRefCopies(int count) {
    return 'Downloads and cached copies: $count';
  }

  @override
  String unavailableReviewRefPlaylists(int count) {
    return 'Playlist entries: $count';
  }

  @override
  String unavailableReviewRefHistory(int count) {
    return 'Played before: $count';
  }

  @override
  String unavailableReviewRefQueue(int count) {
    return 'Play queue entries: $count';
  }

  @override
  String unavailableReviewRefLikes(int count) {
    return 'Pending like or rating actions: $count';
  }

  @override
  String unavailableReviewRefSongs(int count) {
    return 'Songs that follow this item: $count';
  }

  @override
  String get unavailableReviewRefNone => 'No local references to carry over.';

  @override
  String get appearanceSectionArtwork => 'Artwork';

  @override
  String get appearanceArtworkSizeLabel => 'Artwork Size';

  @override
  String get appearanceArtworkSizeSub =>
      'Controls artwork size in album and artist grids. Columns adjust to the available space.';

  @override
  String get appearanceArtworkSizeSmall => 'Small';

  @override
  String get appearanceArtworkSizeMedium => 'Medium';

  @override
  String get appearanceArtworkSizeLarge => 'Large';

  @override
  String get appearanceRecommendationsAutoAdvance =>
      'Auto-Advance Recommendations';

  @override
  String get appearanceRecommendationsAutoAdvanceSub =>
      'Move through You Might Like automatically. You can always swipe manually.';

  @override
  String get appearanceRecommendationsInterval => 'Advance Every';

  @override
  String appearanceRecommendationsIntervalSeconds(int seconds) {
    return '${seconds}s';
  }

  @override
  String get contentShelfPrevious => 'Previous Items';

  @override
  String get contentShelfNext => 'Next Items';

  @override
  String get trackColumnTitle => 'Title';

  @override
  String get trackColumnNumber => '#';

  @override
  String get trackColumnNumberDescription => 'Track number';

  @override
  String get trackColumnArtist => 'Artist';

  @override
  String get trackColumnAlbum => 'Album';

  @override
  String get trackColumnDuration => 'Time';

  @override
  String get playbackSpeedPitchTitle => 'Speed & Pitch';

  @override
  String get playbackPitchLabel => 'Pitch';

  @override
  String get playbackPresetLabel => 'Preset';

  @override
  String get playbackPresetNone => 'Normal';

  @override
  String get playbackPresetCustom => 'Custom';

  @override
  String get playbackPresetSaveNew => 'Save as New';

  @override
  String get playbackPresetName => 'Preset Name';

  @override
  String get playbackPresetRename => 'Rename';

  @override
  String get playbackPresetDelete => 'Delete';

  @override
  String get playbackPresetNameInvalid =>
      'Choose a unique name. Normal is reserved.';

  @override
  String get playbackPitchUnavailable =>
      'Pitch control is unavailable on this audio backend.';

  @override
  String get playbackAdjustmentUnsupported =>
      'This adjustment is outside the audio backend’s supported range.';

  @override
  String get playbackAdjustmentApplyFailure =>
      'Could not apply the adjustment. The previous values have been restored.';

  @override
  String get playbackAdjustmentSaveFailure =>
      'Could not save your changes. Retry to keep them after restart.';

  @override
  String get playbackAdjustmentLoadFailure =>
      'Could not load playback adjustments.';

  @override
  String get playbackAdjustmentRetry => 'Retry';

  @override
  String get playbackAdjustmentResetBoth => 'Reset Speed & Pitch';

  @override
  String get playbackAdjustmentCancel => 'Cancel';

  @override
  String get playbackAdjustmentApply => 'Apply';

  @override
  String get playbackAdjustmentSave => 'Save';

  @override
  String playbackPitchSemitonesValue(String value) {
    return '$value semitones';
  }

  @override
  String get playbackAdjustmentReset => 'Reset';

  @override
  String get playbackAdjustmentInvalidNumber =>
      'Enter a finite decimal number.';

  @override
  String playbackSpeedMultiplierValue(String value) {
    return '$value×';
  }

  @override
  String get playbackPitchLock => 'Pitch Lock';

  @override
  String get playbackPitchLockSubtitle => 'Match pitch to speed.';

  @override
  String get playbackPitchFollowsSpeed => 'Follows playback speed';

  @override
  String get playbackPitchLockUnsupportedRange =>
      'Pitch cannot follow this speed on this audio backend. Choose a speed within the supported linked range.';

  @override
  String get playbackAdjustmentPrecision =>
      'Enter a number with no more than two decimal places.';

  @override
  String get playbackPresetUnsupported => 'Unavailable on this audio backend';

  @override
  String get playbackPresetActions => 'Preset actions';

  @override
  String playbackPresetRenameNamed(String name) {
    return 'Rename “$name”…';
  }

  @override
  String playbackPresetDeleteNamed(String name) {
    return 'Delete “$name”';
  }

  @override
  String playbackPresetDeleteConfirm(String name) {
    return 'Delete “$name”?';
  }

  @override
  String playbackAdjustmentRange(String minimum, String maximum) {
    return 'Available range: $minimum to $maximum';
  }

  @override
  String playbackAdjustmentMinimum(String value) {
    return 'Minimum: $value';
  }

  @override
  String playbackAdjustmentMaximum(String value) {
    return 'Maximum: $value';
  }

  @override
  String get playbackSpeedMinimumReached => 'Minimum supported speed reached';

  @override
  String get playbackSpeedMaximumReached => 'Maximum supported speed reached';

  @override
  String get playbackPitchMinimumReached => 'Minimum supported pitch reached';

  @override
  String get playbackPitchMaximumReached => 'Maximum supported pitch reached';

  @override
  String playbackAdjustmentIncreaseBy(String step) {
    return 'Increase by $step';
  }

  @override
  String playbackAdjustmentDecreaseBy(String step) {
    return 'Decrease by $step';
  }

  @override
  String playbackQuickAdjustmentsTooltip(String summary) {
    return 'Speed & Pitch: $summary';
  }

  @override
  String playbackQuickEqualizerTooltip(String preset) {
    return 'Equalizer: $preset';
  }

  @override
  String get playbackQuickEqualizerOff => 'Equalizer: Off';

  @override
  String playbackSpeedChangedNotice(String value) {
    return 'Playback speed $value';
  }

  @override
  String get desktopMiniPlayerSpeedPitchAction => 'Speed & Pitch…';

  @override
  String get eqQuickOpen => 'Open Equalizer';

  @override
  String get eqQuickClose => 'Close Equalizer';

  @override
  String get eqQuickEditHint => 'Open Equalizer to edit';

  @override
  String get nowPlayingSoundSection => 'Sound';

  @override
  String get nowPlayingQuickSpeed => 'Speed';

  @override
  String get eqTitle => 'Equalizer';

  @override
  String get eqSubtitle => 'Shape your sound and save headphone presets';

  @override
  String get eqUnavailable =>
      'Equalizer is unavailable with this audio engine.';

  @override
  String get eqEnable => 'Enable Equalizer';

  @override
  String get eqCustom => 'Custom';

  @override
  String get eqSimple => 'Simple · 5 Bands';

  @override
  String get eqTenBand => '10 Bands';

  @override
  String get eqAdvanced => 'Advanced';

  @override
  String get eqImportedFixed => 'Imported Fixed Bands';

  @override
  String get eqMode => 'Editing Mode';

  @override
  String get eqBuiltIn => 'Built In';

  @override
  String get eqSaveAs => 'Save as New';

  @override
  String get eqRename => 'Rename';

  @override
  String get eqDuplicate => 'Duplicate';

  @override
  String get eqDelete => 'Delete';

  @override
  String get eqExport => 'Export';

  @override
  String get eqImport => 'Import';

  @override
  String get eqImportFile => 'From File';

  @override
  String get eqImportPaste => 'Paste Settings';

  @override
  String get eqAutoEq => 'Find Headphones in AutoEQ';

  @override
  String get eqName => 'Preset Name';

  @override
  String get eqSave => 'Save';

  @override
  String get eqSaveEnable => 'Save and Enable';

  @override
  String get eqCancel => 'Cancel';

  @override
  String get eqUndo => 'Undo';

  @override
  String get eqRedo => 'Redo';

  @override
  String get eqReset => 'Reset to Flat';

  @override
  String get eqPreamp => 'Preamp';

  @override
  String get eqAutoHeadroom => 'Automatic Headroom';

  @override
  String get eqAutoHeadroomDescription =>
      'Lowers the volume slightly when your EQ boosts sound enough to distort it.';

  @override
  String get eqClippingRisk =>
      'Positive gain may clip. Lower preamp or enable automatic headroom.';

  @override
  String get eqResponse => 'Configured frequency response';

  @override
  String get eqApplied => 'Applied';

  @override
  String get eqBypassed => 'Not applied';

  @override
  String get eqPending => 'Waiting for audio';

  @override
  String get eqApplying => 'Applying…';

  @override
  String get eqLegacyReset =>
      'The experimental equalizer and loudness booster have been replaced. Equalizer starts disabled with a flat curve; please create or import your new presets.';

  @override
  String get eqDismiss => 'Dismiss';

  @override
  String get eqFrequency => 'Frequency';

  @override
  String get eqGain => 'Gain';

  @override
  String get eqQ => 'Q';

  @override
  String get eqType => 'Filter Type';

  @override
  String get eqPeaking => 'Peaking';

  @override
  String get eqLowShelf => 'Low Shelf';

  @override
  String get eqHighShelf => 'High Shelf';

  @override
  String get eqLowPass => 'Low Pass';

  @override
  String get eqHighPass => 'High Pass';

  @override
  String get eqNotch => 'Notch';

  @override
  String get eqImportText =>
      'AutoEQ ParametricEQ / FixedBandEQ text, or Navis preset JSON';

  @override
  String get eqFixedImport => 'This is a FixedBandEQ preset';

  @override
  String get eqImportPreview => 'Preview Preset';

  @override
  String get eqPreviewDescription =>
      'Review before saving. Importing does not change playback until you choose Save and enable.';

  @override
  String get eqSource => 'Source';

  @override
  String get eqTarget => 'Target';

  @override
  String get eqOriginalSource =>
      'Original source settings are retained with this preset. Your edits do not change its source attribution.';

  @override
  String get eqSearch => 'Search Headphones';

  @override
  String get eqRecommendedOnly => 'Recommended Results Only';

  @override
  String get eqRefreshCatalogue => 'Refresh Catalogue';

  @override
  String get eqCatalogueOffline =>
      'Search is available offline. Downloading a new preset requires a connection. Saved presets always work offline.';

  @override
  String get eqAttribution =>
      'AutoEQ by Jaakko Pasanen and contributors · MIT licence';

  @override
  String get eqNoResults =>
      'No matching headphones. Try the full index or import a preset.';

  @override
  String get eqDownloadError =>
      'Could not download this preset. Check your connection and try again.';

  @override
  String get eqAutoEqOnlineOff =>
      'Refreshing and downloading are turned off in Integrations settings. Search still works from the built-in catalogue.';

  @override
  String get eqRefreshError =>
      'Could not refresh. The existing catalogue is still available.';

  @override
  String get eqImportDefaultName => 'Imported preset';

  @override
  String get eqImportErrorTooLarge => 'EQ files must be smaller than 1 MB.';

  @override
  String get eqImportErrorEmpty => 'The EQ file is empty.';

  @override
  String get eqImportErrorUnreadable =>
      'The text in this file could not be read.';

  @override
  String get eqImportErrorNavisPreset =>
      'This Navis preset is damaged or from a newer version.';

  @override
  String get eqImportErrorUnsupportedJson =>
      'This JSON file is not an EQ format Navis can import.';

  @override
  String eqImportErrorLine(int line) {
    return 'Line $line is not an EQ setting Navis understands.';
  }

  @override
  String eqImportErrorValue(int line) {
    return 'Line $line has a value outside the supported range.';
  }

  @override
  String get eqImportErrorValueNoLine =>
      'A value is outside the supported range.';

  @override
  String eqImportErrorTooMany(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'EQ presets can have at most $count filters.',
      one: 'EQ presets can have at most 1 filter.',
    );
    return '$_temp0';
  }

  @override
  String get eqImportErrorNoFilters => 'No EQ filters were found in this file.';

  @override
  String get eqImportErrorPreamp =>
      'The preamp is outside the supported range.';

  @override
  String get eqImportErrorFixedBand =>
      'Fixed-band presets can only contain peaking filters.';

  @override
  String get eqImportErrorGraphic =>
      'A GraphicEQ curve needs at least two points.';

  @override
  String get eqImportWarningsTitle => 'Notes';

  @override
  String get eqImportWarningPreampSummed =>
      'Several preamp lines were added together.';

  @override
  String get eqImportWarningPreampMissing =>
      'No preamp was set; automatic headroom prevents clipping.';

  @override
  String eqImportWarningIgnored(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count settings that do not affect the curve were ignored.',
      one: '1 setting that does not affect the curve was ignored.',
    );
    return '$_temp0';
  }

  @override
  String eqImportWarningDropped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count filters of unsupported types were left out.',
      one: '1 filter of an unsupported type was left out.',
    );
    return '$_temp0';
  }

  @override
  String get eqImportWarningChannels =>
      'Only the first channel’s settings were imported.';

  @override
  String get eqImportWarningSplitChannels =>
      'Left and right differ; the left channel was imported.';

  @override
  String eqImportWarningGraphic(int count, String rms) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'The curve was matched with $count filters (average difference $rms dB).',
      one: 'The curve was matched with 1 filter (average difference $rms dB).',
    );
    return '$_temp0';
  }

  @override
  String get eqImportError => 'Could not read the preset file.';

  @override
  String get eqExportError => 'Could not export the preset.';

  @override
  String get eqNameInvalid => 'Enter a name of 1–120 characters.';

  @override
  String get eqNumberInvalid => 'Enter a finite number in the supported range.';

  @override
  String eqFilterCount(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString filters',
      one: '1 filter',
    );
    return '$_temp0';
  }

  @override
  String eqFiltersAdded(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '($countString added)';
  }

  @override
  String eqCatalogueRevision(String revision) {
    return 'Catalogue revision: $revision';
  }

  @override
  String eqRange(String min, String max) {
    return 'Supported range: $min to $max';
  }

  @override
  String get eqDraftSaved => 'Unsaved Changes';

  @override
  String get eqDraftSaving => 'Saving draft…';

  @override
  String get eqDiscardChanges => 'Discard Changes';

  @override
  String get eqDiscardDescription =>
      'Discard all mode drafts for this preset and restore its saved settings?';

  @override
  String get eqDiscardDelete => 'Discard and Delete';

  @override
  String get eqDeleteDraftDescription =>
      'This preset has drafts. Save them as a new preset or discard them before deleting.';

  @override
  String get eqEditAdvanced => 'Edit in Advanced';

  @override
  String eqBand(int number) {
    return 'Band $number';
  }

  @override
  String get eqDraftNotSaved => 'Draft could not be saved';

  @override
  String get artistPlaybackPreparing => 'Loading artist queue';

  @override
  String artistPlaybackProgress(int completed, int total) {
    final intl.NumberFormat completedNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String completedString = completedNumberFormat.format(completed);
    final intl.NumberFormat totalNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String totalString = totalNumberFormat.format(total);

    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$totalString albums',
      one: '1 album',
    );
    return 'Loaded $completedString of $_temp0';
  }

  @override
  String get queueTrackUnavailable => 'Unavailable · skipped automatically';

  @override
  String get eqChooseBand => 'Select Band';

  @override
  String get eqFilterResponse => 'Filter Response';

  @override
  String get eqFitResponse => 'Fit Response';

  @override
  String get eqOutputResponse => 'Output Response';

  @override
  String get eqWider => 'Wider';

  @override
  String get eqNarrower => 'Narrower';

  @override
  String get eqCalculatingOutput => 'Calculating output response…';

  @override
  String get eqAttenuation => 'Automatic Attenuation';

  @override
  String get eqEffectiveOutput => 'Effective Output Gain';

  @override
  String get eqNumericPreview =>
      'Live preview. Choose Done to keep this value or Cancel to restore it.';

  @override
  String get eqNotApplicable => 'Not Applicable';

  @override
  String get eqFixed => 'Fixed';

  @override
  String get eqBandEnabled => 'Band Enabled';

  @override
  String get eqNoBands => 'Add a band to start shaping your sound.';

  @override
  String get eqAddBand => 'Add Band';

  @override
  String get eqDeleteBand => 'Delete Band';

  @override
  String get eqGraphDescription =>
      'Drag a band on the graph, or tap a value to enter it exactly. The graph is a calculated filter response, not a measurement of your headphones.';

  @override
  String get eqDone => 'Done';

  @override
  String get eqAdvancedDraftExists =>
      'This preset already has an Advanced draft. Resume it or create a new preset from the current curve to keep both.';

  @override
  String get eqResumeAdvanced => 'Resume Advanced Draft';

  @override
  String get eqCreateCurvePreset => 'Create a New Preset from This Curve';

  @override
  String get eqPreampDrag =>
      'Drag up or down to adjust preamp, or tap to enter a value';

  @override
  String get eqIncrease => 'Increase Value';

  @override
  String get eqDecrease => 'Decrease Value';

  @override
  String get eqBandOff => 'Band Off';

  @override
  String get eqEnterExact => 'Tap to enter an exact value';

  @override
  String get eqFixedInMode =>
      'Fixed in this mode. Use Edit in Advanced to change it.';

  @override
  String get eqBandwidth => 'Bandwidth';

  @override
  String get eqBands => 'Bands';

  @override
  String get eqDiscard => 'Discard';

  @override
  String get eqYourPresets => 'Your Presets';

  @override
  String get eqBuiltInPresets => 'Built In';

  @override
  String get eqUnsavedWork => 'Unsaved Work';

  @override
  String get eqEditHint => 'Double-tap to edit';

  @override
  String get eqResumeEditing => 'Resume Editing';

  @override
  String eqPresetDeleted(String name) {
    return 'Deleted $name';
  }

  @override
  String get eqOutput => 'Output';

  @override
  String get eqPresetLabel => 'Preset';

  @override
  String get eqChoosePreset => 'Choose a Preset';

  @override
  String get eqChoosePresetHint =>
      'Tap a preset to switch to it. The switch at the top turns the equalizer on or off.';

  @override
  String eqStatusOn(String status) {
    return 'On · $status';
  }

  @override
  String get eqStatusOff => 'Off · The equalizer is not being applied';

  @override
  String get eqZoneBass => 'Bass';

  @override
  String get eqZoneMids => 'Mids';

  @override
  String get eqZoneTreble => 'Treble';

  @override
  String get eqFaderHint => 'Drag up to boost, down to cut';

  @override
  String get eqFaderHintDesktop =>
      'Drag, scroll or press ↑ ↓ to change by 0.5 dB. Click a value to type it.';

  @override
  String get eqTypeValue => 'Type a value';

  @override
  String eqShortcutTooltip(String action, String keys) {
    return '$action ($keys)';
  }

  @override
  String eqBandLabel(String zone, String frequency) {
    return '$zone · $frequency';
  }

  @override
  String eqFaderSemantics(String zone, String frequency) {
    return '$zone, $frequency hertz';
  }

  @override
  String get eqDecreaseGain => 'Lower gain';

  @override
  String get eqIncreaseGain => 'Raise gain';

  @override
  String get eqEditPreset => 'Edit Preset';

  @override
  String get eqEditCopy => 'Edit a Copy';

  @override
  String get eqBuiltInNote =>
      'Built-in presets can\'t be changed. Edit makes your own copy; Save as New keeps it.';

  @override
  String get eqFindInAutoEq => 'Find in AutoEQ';

  @override
  String eqPresetActions(String name) {
    return 'More options for $name';
  }

  @override
  String get eqEditingPreset => 'Editing preset';

  @override
  String eqEditingCopyOf(String name) {
    return 'Editing a copy of $name';
  }

  @override
  String get eqDiscardSessionTitle => 'Discard Changes?';

  @override
  String get eqDiscardSessionBody =>
      'Keep your edits as a draft to resume later, or discard them.';

  @override
  String get eqKeepEditing => 'Keep Editing';

  @override
  String get eqKeepDraft => 'Keep Draft';

  @override
  String get eqAutoEqHint =>
      'Search measured headphone corrections. Works offline.';

  @override
  String get eqRecommended => 'Recommended';

  @override
  String eqResultCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count results',
      one: '1 result',
    );
    return '$_temp0';
  }

  @override
  String get eqAuthoredPreamp => 'Preamp You Set';

  @override
  String get eqOutputExplanation =>
      'Output gain combines your preamp with any automatic attenuation. The band curve on the graph does not include it.';

  @override
  String get eqFilterOn => 'On';

  @override
  String get eqFilterOffShort => 'Off';

  @override
  String eqEditingValue(String band, String parameter) {
    return '$band · $parameter';
  }

  @override
  String get onboardingSaveFailed => 'Could not save setup. Try again.';

  @override
  String get onboardingSkipDialogTitle => 'Skip Customization?';

  @override
  String get onboardingSkipDialogMessage =>
      'Your current settings will be kept. You can reopen this from Settings at any time.';

  @override
  String get onboardingSkipToIntegrationsDialogMessage =>
      'Your current settings will be kept. Before you start, choose which online services Navis may use. You can reopen setup from Settings at any time.';

  @override
  String get onboardingKeepCustomizing => 'Keep Customizing';

  @override
  String get onboardingSkipSetup => 'Skip Setup';

  @override
  String get onboardingTitle => 'Make Navis Yours';

  @override
  String get onboardingReviewTitle => 'Customize Navis';

  @override
  String onboardingStepProgress(int current, int total) {
    return 'Step $current of $total';
  }

  @override
  String onboardingStepProgressSemantics(int current, int total) {
    return 'Customization step $current of $total';
  }

  @override
  String get onboardingBack => 'Back';

  @override
  String get onboardingContinue => 'Continue';

  @override
  String get onboardingFinish => 'Finish';

  @override
  String get onboardingScrollForMore => 'Scroll for more options';

  @override
  String get onboardingAppearanceTitle => 'Choose Your Look';

  @override
  String get onboardingAppearanceDescription =>
      'Choose your theme, style, accent and layout. You can change them later in Settings › Appearance.';

  @override
  String get onboardingMoreAppearanceOptions => 'More Appearance Options';

  @override
  String get onboardingAccentColor => 'Accent Color';

  @override
  String get onboardingAppearanceColorPickerHint =>
      'This is the full color picker from Appearance settings. You can revisit it there at any time.';

  @override
  String get onboardingListeningTitle => 'Tune Your Listening';

  @override
  String get onboardingListeningDescription =>
      'Choose stream quality, formats, local playback priority, and track transitions.';

  @override
  String get onboardingWifiQuality => 'Wi-Fi Quality';

  @override
  String get onboardingWifiFormat => 'Wi-Fi Format';

  @override
  String get onboardingMobileQuality => 'Mobile Quality';

  @override
  String get onboardingMobileFormat => 'Mobile Format';

  @override
  String get onboardingPreferLocalTitle => 'Play Cached Copies at Any Quality';

  @override
  String get onboardingPreferLocalSubtitle =>
      'Use a song already cached on this device even if its quality differs from your streaming setting. Downloads always play from your device.';

  @override
  String get onboardingScrobbleTitle => 'Scrobble to Your Music Server';

  @override
  String get onboardingScrobbleSubtitle =>
      'Report now-playing and completed plays to your Subsonic server.';

  @override
  String get onboardingGaplessTitle => 'Gapless Playback';

  @override
  String get onboardingGaplessSubtitle =>
      'Move between tracks without an added pause.';

  @override
  String get onboardingCrossfadeTitle => 'Crossfade';

  @override
  String get onboardingCrossfadeSubtitle =>
      'Blend the end of a track into the next one.';

  @override
  String onboardingCrossfadeDuration(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Crossfade duration: $seconds seconds',
      one: 'Crossfade duration: 1 second',
    );
    return '$_temp0';
  }

  @override
  String onboardingCrossfadeSecondsShort(int seconds) {
    return '${seconds}s';
  }

  @override
  String get onboardingCrossfadeType => 'Crossfade Type';

  @override
  String get onboardingCrossfadeTypeSmart =>
      'Smart — only between different albums';

  @override
  String get onboardingCrossfadeSmartDescription =>
      'Smart avoids blending tracks from the same album.';

  @override
  String get onboardingCrossfadeNormalDescription =>
      'Normal blends every eligible track transition.';

  @override
  String get onboardingQueueTitle => 'Queue and Downloads';

  @override
  String get onboardingQueueDescription =>
      'Control what happens when you play a track and when downloads can run.';

  @override
  String get onboardingAlbumQueueTitle => 'Queue Whole Albums';

  @override
  String get onboardingAlbumQueueSubtitle =>
      'Playing a track from an album queues the album from that track.';

  @override
  String get onboardingLikedQueueTitle => 'Queue All Liked Songs';

  @override
  String get onboardingLikedQueueSubtitle =>
      'On the Liked page, start from the selected song.';

  @override
  String get onboardingLikedQueueDisabledSubtitle =>
      'Enable album queueing to use this option.';

  @override
  String get onboardingWifiOnlyDownloadsTitle => 'Download Only on Wi-Fi';

  @override
  String get onboardingWifiOnlyDownloadsSubtitle =>
      'Avoid downloading music over a metered connection.';

  @override
  String get onboardingIntegrationsTitle => 'Integrations';

  @override
  String get onboardingIntegrationsDescription =>
      'Navis can use these online services as well as your server. Turn off any you don\'t want.';

  @override
  String get onboardingIntegrationsFineTune =>
      'Fine-tune per feature in Settings › Integrations.';

  @override
  String get onboardingIntegrationsStoredOff =>
      'Online services are off on this device. Finish setup with them on, then connect in Settings › Integrations.';

  @override
  String get onboardingValidating => 'Validating…';

  @override
  String get onboardingListenBrainzValidate => 'Validate and Connect';

  @override
  String get onboardingLastFmValidateKey => 'Validate Key';

  @override
  String get routeNotFoundTitle => 'Page Not Found';

  @override
  String get routeNotFoundMessage => 'This page is no longer available.';

  @override
  String get routeNotFoundGoHome => 'Go to Home';

  @override
  String get navigationBackTooltip => 'Back';

  @override
  String get navigationForwardTooltip => 'Forward';

  @override
  String get desktopShortcutsNavigateBackTitle => 'Go Back';

  @override
  String get desktopShortcutsNavigateBackDescription =>
      'Return to the previous page; the mouse Back button does the same';

  @override
  String get desktopShortcutsNavigateForwardTitle => 'Go Forward';

  @override
  String get desktopShortcutsNavigateForwardDescription =>
      'Go to the next page after going back; the mouse Forward button does the same';

  @override
  String get radioPlaybackBlockedOnlineServicesOff =>
      'Online services are off. Turn them on in Integrations to play stations outside your server.';

  @override
  String get integrationsListenBrainzDisconnectFailed =>
      'Couldn\'t remove the ListenBrainz token. Try again.';

  @override
  String get notificationLibraryScanChannelName => 'Library Scan';

  @override
  String get notificationLibraryScanChannelDescription =>
      'Library scan progress and completion updates';

  @override
  String get notificationLibraryScanProgressTitle => 'Scanning Library';

  @override
  String notificationLibraryScanProgressBody(
    Object stage,
    int processed,
    int total,
  ) {
    return '$stage • $processed/$total';
  }

  @override
  String get notificationLibraryScanCompleteTitle => 'Library Scan Complete';

  @override
  String notificationLibraryScanCompleteHydrated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count albums',
      one: '1 album',
    );
    return 'Updated metadata and hydrated $_temp0.';
  }

  @override
  String get notificationLibraryScanCompleteRefreshed =>
      'Metadata refresh finished successfully.';

  @override
  String get notificationLibraryScanCompleteUpToDate =>
      'Library is already up to date.';

  @override
  String get notificationLibraryScanFailedTitle => 'Library Scan Failed';

  @override
  String get notificationLibraryScanFailedBody =>
      'The scan could not finish. Open Navis to try again.';

  @override
  String get notificationLibraryScanCancelledTitle => 'Library Scan Cancelled';

  @override
  String get notificationLibraryScanCancelledBody =>
      'The scan stopped before it finished. Open Navis to try again.';

  @override
  String get notificationLibraryScanStagePreparing => 'Preparing scan';

  @override
  String get notificationLibraryScanStageFetchingArtists =>
      'Refreshing artists';

  @override
  String get notificationLibraryScanStageFetchingAlbums => 'Refreshing albums';

  @override
  String get notificationLibraryScanStagePersistingMetadata =>
      'Saving metadata';

  @override
  String get notificationLibraryScanStageFetchingSongs => 'Hydrating songs';

  @override
  String get notificationLibraryScanStageFetchingStarred =>
      'Updating liked items';

  @override
  String get notificationLibraryScanStageFetchingPlaylists =>
      'Updating playlists';

  @override
  String get notificationLibraryScanStageCollectingCandidate =>
      'Building catalog update';

  @override
  String get notificationLibraryScanStageValidatingCandidate =>
      'Validating catalog update';

  @override
  String get notificationLibraryScanStageApplyingCandidate =>
      'Applying catalog update';

  @override
  String get notificationLibraryScanStageCleaningCandidate =>
      'Cleaning up catalog update';

  @override
  String get notificationLibraryScanStageFinalizing => 'Finalizing scan';

  @override
  String get notificationLibraryScanStageCompleted => 'Scan complete';

  @override
  String get notificationLibraryScanStageIdle => 'Waiting to scan';

  @override
  String get notificationPlaybackChannelName => 'Playback';

  @override
  String get notificationPlaybackChannelDescription =>
      'Media playback controls and status';

  @override
  String get notificationDownloadsChannelName => 'Downloads';

  @override
  String get notificationDownloadsChannelDescription =>
      'Download queue and progress updates';

  @override
  String downloadsNoticeComplete(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Songs Downloaded',
      one: '1 Song Downloaded',
    );
    return '$_temp0';
  }

  @override
  String get downloadsNoticeViewAction => 'View';

  @override
  String get notificationDownloadFailedTitle => 'Download Failed';

  @override
  String notificationDownloadCompleteTitle(Object title) {
    return 'Downloaded: $title';
  }

  @override
  String notificationDownloadProgressMultiple(int count) {
    return 'Downloading $count Songs';
  }

  @override
  String notificationDownloadProgressPercent(int percent) {
    return '$percent%';
  }

  @override
  String get cacheSettingsResetSection => 'Reset';

  @override
  String get cacheSettingsDeleteAllPresets => 'Delete All Presets';

  @override
  String get cacheSettingsDeleteAllPresetsDescription =>
      'Remove all saved Looks and Speed & Pitch presets.';

  @override
  String get cacheSettingsDeleteAllPresetsConfirmTitle => 'Delete all presets?';

  @override
  String get cacheSettingsDeleteAllPresetsConfirmBody =>
      'This permanently deletes every saved appearance Look and Speed & Pitch preset, their selections, and any older Fine-Tune color presets. Your current speed, pitch and appearance values stay as they are.';

  @override
  String get cacheSettingsDeleteAllPresetsSuccess =>
      'All presets deleted. Your current values are unchanged.';

  @override
  String get cacheSettingsDeleteAllPresetsFailure =>
      'Could not delete presets. Try again.';

  @override
  String get playbackPresetDeleteFailure =>
      'Could not delete the preset. It may have changed or could not be saved. Try again.';

  @override
  String get configurationListenBrainzOnlineServicesOff =>
      'Online services is switched off. Turn it on before connecting to ListenBrainz.';

  @override
  String get configurationListenBrainzRateLimited =>
      'ListenBrainz is limiting requests right now. Your token was not rejected. Try again later.';

  @override
  String configurationListenBrainzUnavailableHttp(int status) {
    return 'ListenBrainz isn\'t accepting connections right now (HTTP $status). This is on their side; your token wasn\'t rejected. Try again later.';
  }

  @override
  String get downloadsFolderHoldUnset =>
      'Downloads are queued. Choose a custom folder or use app storage to continue.';

  @override
  String get downloadsFolderHoldMissing =>
      'Downloads are queued because the custom folder is missing. Reconnect the storage, choose a folder or use app storage.';

  @override
  String get downloadsFolderHoldInaccessible =>
      'Downloads are queued because Navis cannot write to the download folder. Allow access again and tap Try Again in Downloads, or choose the folder again, another one or app storage.';

  @override
  String get downloadsHoldServerRefused =>
      'The server refused several songs in a row. Check your account and server, then try again.';

  @override
  String get downloadsFolderHoldTryAgain => 'Try Again';

  @override
  String get downloadsFolderHoldChoose => 'Choose folder';

  @override
  String get downloadsFolderHoldUseAppStorage => 'Use App Storage';

  @override
  String get downloadsFolderHoldOpenAction => 'Open Downloads';

  @override
  String get downloadsFailureNotFound =>
      'This song is no longer available on the server.';

  @override
  String get downloadsFailureServerError =>
      'The server could not send this song. Try again later.';

  @override
  String get downloadsFailureNetwork =>
      'The connection was lost. Check your network and try again.';

  @override
  String get downloadsFailureTimeout =>
      'The server took too long to respond. Try again.';

  @override
  String get downloadsFailureNotAudio =>
      'The server sent a page or error message instead of audio.';

  @override
  String get downloadsFailureTruncated =>
      'The download was cut short. Try again.';

  @override
  String get downloadsFailureNoSpace =>
      'There is not enough free space for this download.';

  @override
  String get downloadsFailureFolderUnavailable =>
      'The download folder is unavailable. Reconnect it or choose another folder.';

  @override
  String get downloadsFailurePermission =>
      'Navis does not have permission to save this download.';

  @override
  String get downloadsFailureUnknown =>
      'The download could not be completed. Try again.';

  @override
  String get downloadsFolderHoldNoSpace =>
      'Downloads are queued because storage is full. Free some space or choose another folder to continue.';

  @override
  String get notificationDownloadHeldTitle =>
      'Downloads Waiting for Storage or Access';

  @override
  String get libraryTabGenres => 'Genres';

  @override
  String get appearanceShowGenresPageSubtitle =>
      'Show the Genres tab in the Library screen.';

  @override
  String get genresSearchHint => 'Search genres';

  @override
  String get genresSortLabel => 'Sort Genres By';

  @override
  String get genresSortName => 'Name (A-Z)';

  @override
  String get genresSortSongs => 'Most Songs';

  @override
  String get genresSortAlbums => 'Most Albums';

  @override
  String get genresLoadError => 'Could Not Load Genres';

  @override
  String get genresEmptyTitle => 'No Genres Yet';

  @override
  String get genresEmptySubtitle =>
      'Genres come from the tags on your server\'s songs. Tag them there, then sync.';

  @override
  String get genresSyncingTitle => 'Reading Genres';

  @override
  String get genresSyncingSubtitle =>
      'Genres appear once the library finishes syncing.';

  @override
  String get genreDisabledNotice => 'Genre page disabled';

  @override
  String get genreDisabledShowAction => 'Show';

  @override
  String get genreNotFound => 'This genre is no longer in your library.';

  @override
  String get genreAlbumsSearchHint => 'Search albums';

  @override
  String get genreSongsEmpty => 'No Songs Found';

  @override
  String get genreSongsSortLabel => 'Sort Songs By';

  @override
  String get genreSongsSortTitle => 'Title';

  @override
  String get genreSongsSortAlbum => 'Album';

  @override
  String get searchGenresSection => 'Genres';

  @override
  String get mediaInfoSize => 'Size';

  @override
  String get mediaInfoPlayCount => 'Play count';

  @override
  String get mediaInfoMoreDetails => 'More Details';

  @override
  String get mediaInfoYear => 'Year';

  @override
  String get mediaInfoTrackNumber => 'Track number';

  @override
  String get mediaInfoDiscNumber => 'Disc';

  @override
  String get mediaInfoChannels => 'Channels';

  @override
  String get mediaInfoDuration => 'Duration';

  @override
  String get mediaInfoBpm => 'BPM';

  @override
  String get mediaInfoComment => 'Comment';

  @override
  String get mediaInfoOriginal => 'Original';

  @override
  String get mediaInfoRecordingId => 'MusicBrainz recording ID';

  @override
  String get mediaInfoAlbumId => 'MusicBrainz release ID';

  @override
  String get mediaInfoArtistId => 'MusicBrainz artist ID';

  @override
  String get mediaInfoServerPath => 'File path on server';

  @override
  String get mediaInfoReplayGain => 'ReplayGain';

  @override
  String nowPlayingReplayGainValue(String db, String kind) {
    String _temp0 = intl.Intl.selectLogic(kind, {
      'track': 'track',
      'album': 'album',
      'smartTrack': 'track (Smart)',
      'smartAlbum': 'album (Smart)',
      'untaggedAutomatic': 'untagged (Automatic)',
      'other': 'untagged (fixed level)',
    });
    return '$db dB · $_temp0';
  }

  @override
  String get nowPlayingHoldForReplayGainSettings =>
      'Hold for ReplayGain settings';

  @override
  String get nowPlayingReplayGainSettingsAction => 'ReplayGain settings';

  @override
  String mediaInfoReplayGainTrack(String gain) {
    return 'Track $gain';
  }

  @override
  String mediaInfoReplayGainAlbum(String gain) {
    return 'Album $gain';
  }

  @override
  String get mediaInfoClose => 'Close';

  @override
  String get mediaInfoDetailsLoading => 'Loading server details…';

  @override
  String get mediaInfoDetailsUnavailable => 'Server details unavailable';

  @override
  String get mediaInfoNoTrack => 'No track information';

  @override
  String mediaInfoArtistsTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Artists',
      one: 'Artist',
    );
    return '$_temp0';
  }

  @override
  String mediaInfoShowAllArtists(int count) {
    return 'Show All $count';
  }

  @override
  String get mediaInfoShowLessArtists => 'Show Less';

  @override
  String get mediaInfoNowPlaying => 'Now playing';

  @override
  String get mediaInfoShortcuts => 'Shortcuts';

  @override
  String get mediaInfoSourceDownloadedNote => 'Plays from this device';

  @override
  String get mediaInfoSourceServerNote => 'Streamed from your server';

  @override
  String get mediaInfoSourceTranscodedNote =>
      'Converted by the server while streaming';

  @override
  String get mediaInfoSourceRemoteNote => 'Not in your library, streamed';

  @override
  String get mediaInfoFileDownloaded => 'Downloaded file';

  @override
  String get mediaInfoFileServer => 'Server file';

  @override
  String get mediaInfoFileRemote => 'Remote file';

  @override
  String mediaInfoBitDepthValue(int bits) {
    return '$bits-bit';
  }

  @override
  String get mediaInfoTrackInfoAction => 'Track info';

  @override
  String get mediaInfoTrackInfoRow => 'Track Info';

  @override
  String get mediaInfoTrackInfoRowHint => 'Source, quality and file details';

  @override
  String get nowPlayingHoldForTrackInfo => 'Hold for track info';

  @override
  String get nowPlayingHoldForQueue => 'Hold for the queue';

  @override
  String get nowPlayingHoldForSpeedPitch => 'Hold for Speed & Pitch';

  @override
  String get castDeviceSettings => 'Device Settings';

  @override
  String get castDeviceSettingsLoadError => 'Couldn\'t load device settings.';

  @override
  String get castDeviceSettingsSaveError => 'Couldn\'t save that change.';

  @override
  String get castPlaybackHeader => 'Playback';

  @override
  String get castStreamingHeader => 'Streaming';

  @override
  String get castGaplessTitle => 'Gapless Playback';

  @override
  String get castGaplessSubtitle => 'Preload the next track on the device.';

  @override
  String get castGaplessUnsupported =>
      'This device can\'t do gapless playback.';

  @override
  String get castCompatibilityHeader => 'Compatibility';

  @override
  String get castFlagPollOnlyTitle => 'Poll for Status';

  @override
  String get castFlagPollOnlySubtitle =>
      'For devices that don\'t report playback progress.';

  @override
  String get castFlagStopBeforeLoadTitle => 'Stop Before Next Track';

  @override
  String get castFlagStopBeforeLoadSubtitle =>
      'Try this if the device doesn\'t change tracks.';

  @override
  String get castFlagPlainProtocolInfoTitle => 'Simple Format Info';

  @override
  String get castFlagPlainProtocolInfoSubtitle =>
      'Try this if tracks won\'t start on the device.';

  @override
  String get castFlagAlwaysTranscodeMp3Title => 'Always Send MP3';

  @override
  String get castFlagAlwaysTranscodeMp3Subtitle =>
      'Converts every track to MP3. Try this if some formats won\'t play.';

  @override
  String get castFlagNoVolumeTitle => 'Disable Volume Control';

  @override
  String get castFlagNoVolumeSubtitle =>
      'Use the device\'s own volume controls instead.';

  @override
  String get castVolumeStepTitle => 'Volume Step';

  @override
  String castVolumeStepOption(int percent) {
    return '$percent%';
  }

  @override
  String get castStreamModeTitle => 'Stream Mode';

  @override
  String get castStreamModeProxy => 'Proxy';

  @override
  String get castStreamModeDirectApiKey => 'Direct (API Key)';

  @override
  String get castStreamModeDirectToken => 'Direct (Password Token)';

  @override
  String get castStreamModeProxyDescription =>
      'Navis relays the music, so the device never talks to your server.';

  @override
  String get castStreamModeDirectApiKeyDescription =>
      'The device streams from your server with a key made for casting.';

  @override
  String get castStreamModeDirectTokenDescription =>
      'The TV gets a sign-in token that can replay your account access. It\'s not the most secure method; use it only on networks you trust.';

  @override
  String get castApiKeyHeader => 'API Key';

  @override
  String castApiKeyManaged(String server) {
    return 'Navis manages a cast key on $server.';
  }

  @override
  String castApiKeyNeeded(String server) {
    return 'Direct casting needs an API key for $server.';
  }

  @override
  String get castApiKeyUnsupported => 'This server doesn\'t support API keys.';

  @override
  String get castApiKeyRejected => 'The server no longer accepts this key.';

  @override
  String get castApiKeyRemove => 'Remove Key';

  @override
  String get castApiKeyRemoveMessage =>
      'Direct casting stops working until you create or paste a new key.';

  @override
  String get castApiKeyCreate => 'Create Key';

  @override
  String get castApiKeyPasteLabel => 'Paste an API Key';

  @override
  String get castApiKeySave => 'Save';

  @override
  String get castApiKeyEmpty => 'Enter a key to save.';

  @override
  String get castApiKeyError => 'Couldn\'t update the key. Try again.';

  @override
  String get castButtonTooltip => 'Cast to Device';

  @override
  String get castPickerTitle => 'Cast to Device';

  @override
  String get castPickerSheetTitle => 'Cast to';

  @override
  String castConnectingTo(String device) {
    return 'Connecting to $device';
  }

  @override
  String castCastingTo(String device) {
    return 'Casting to $device';
  }

  @override
  String castPlayingOn(String device) {
    return 'Playing on $device';
  }

  @override
  String get castVolume => 'Volume';

  @override
  String castPlayingKind(String kind) {
    return 'Playing · $kind';
  }

  @override
  String get castOtherDevices => 'Other devices';

  @override
  String get castThisPhone => 'This phone';

  @override
  String get castThisPhoneSubtitle => 'Stop casting and play here';

  @override
  String get castLookingForDevices => 'Looking for devices on your network…';

  @override
  String get castNoDevicesFound => 'No devices found';

  @override
  String get castNoDevicesHint =>
      'Make sure the TV or speaker is on and on the same Wi-Fi.';

  @override
  String get castSearchAgain => 'Search Again';

  @override
  String get castBlockNoWifi => 'Connect to Wi-Fi to find devices.';

  @override
  String get castBlockLocalNetworkDenied =>
      'Allow local network access for Navis in Settings to find devices.';

  @override
  String get castBlockMulticastUnavailable =>
      'This network hides devices. Add one by address instead.';

  @override
  String get castAddByAddress => 'Add by Address';

  @override
  String get castAddressHint => '192.168.1.20';

  @override
  String get castAddAddress => 'Add';

  @override
  String get castAddressInvalid => 'Enter an address like 192.168.1.20.';

  @override
  String get castAddressUnreachable => 'No device answered at that address.';

  @override
  String get castAddressNotRenderer =>
      'That device can\'t play music from Navis.';

  @override
  String get castAddressNotLocal => 'This device isn\'t on your local network.';

  @override
  String get castDeviceAddedManually => 'Added manually';

  @override
  String get castKnownDevicesSectionTitle => 'Cast Devices';

  @override
  String castForgetDeviceTooltip(String name) {
    return 'Forget $name';
  }

  @override
  String get castForgetDeviceTitle => 'Forget Device?';

  @override
  String castForgetDeviceMessage(String name) {
    return 'Navis will forget $name and its settings. It shows up again when it\'s found on your network.';
  }

  @override
  String get castForgetDeviceConfirm => 'Forget';

  @override
  String get castRevokeKeysTitle => 'Revoke Cast Keys';

  @override
  String castRevokeKeysSubtitle(String server) {
    return 'Removes the keys Navis created for casting on $server.';
  }

  @override
  String get castRevokeKeysConfirmTitle => 'Revoke Cast Keys?';

  @override
  String castRevokeKeysConfirmMessage(String server) {
    return 'Navis will remove every cast key it created on $server. A cast that uses one may stop.';
  }

  @override
  String get castRevokeKeysConfirm => 'Revoke';

  @override
  String castRevokedKeys(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Revoked $count cast keys',
      one: 'Revoked 1 cast key',
      zero: 'No cast keys to revoke',
    );
    return '$_temp0';
  }

  @override
  String get castRevokeKeysFailed => 'Couldn\'t revoke cast keys. Try again.';

  @override
  String get castDeviceKindUpnp => 'UPnP';

  @override
  String get castDeviceKindCast => 'Google Cast (Beta)';

  @override
  String castDeviceRowLabel(String name, String kind) {
    return '$name, $kind';
  }

  @override
  String castDeviceRowConnectingLabel(String name, String kind) {
    return '$name, $kind, connecting';
  }

  @override
  String castVolumeSetOnDevice(String device) {
    return 'Volume is set on $device';
  }

  @override
  String get castNotAvailableWhileCasting => 'Not available while casting';

  @override
  String get castPitchUnavailable => 'Pitch isn\'t available while casting.';

  @override
  String get castNextTrackHint => 'Applies from the next track';

  @override
  String get castApplyNow => 'Apply now';

  @override
  String get castApplyNowHint => 'Restarts this track with the new settings';

  @override
  String get castSeekUnsupported => 'This device can\'t seek';

  @override
  String get castAudioProcessingTitle => 'Navis audio processing';

  @override
  String get castAudioProcessingAuto => 'Auto';

  @override
  String get castAudioProcessingOff => 'Off';

  @override
  String get castAudioProcessingDescription =>
      'Auto applies your equalizer, speed and ReplayGain while casting. Off plays the original file.';

  @override
  String get castRadioUnavailable => 'This station can\'t be cast';

  @override
  String castNoticeHandedBack(String device) {
    return 'Lost connection to $device. Playback moved back to this device.';
  }

  @override
  String castNoticeApiKeyRejected(String server) {
    return '$server no longer accepts the cast key.';
  }

  @override
  String get castNoticeFix => 'Fix';

  @override
  String get castNoticeDirectToken =>
      'Casting with a password token, which is less secure. You can change this in device settings.';

  @override
  String get castServerFallback => 'Your server';

  @override
  String get castYourServer => 'your server';

  @override
  String get castDeviceKindSonos => 'Sonos (Beta)';

  @override
  String castSonosGroupedWith(String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'With $name + $count',
      zero: 'With $name',
    );
    return '$_temp0';
  }

  @override
  String get castGroupVolume => 'Group Volume';

  @override
  String castJoinGroup(String room) {
    return 'Add $room to Group';
  }

  @override
  String castJoinGroupFailed(String room) {
    return 'Couldn\'t add $room to the group';
  }

  @override
  String castLeaveGroupFailed(String room) {
    return 'Couldn\'t remove $room from the group';
  }

  @override
  String castLeaveGroup(String room) {
    return 'Remove $room from Group';
  }

  @override
  String castMemberVolume(String room) {
    return '$room volume';
  }

  @override
  String get castSonosUpnpOffRow =>
      'Turn on UPnP in the Sonos app to cast here.';

  @override
  String get castAddressUpnpDisabled =>
      'This Sonos has UPnP turned off. Turn it on in the Sonos app, then try again.';

  @override
  String castNoticeSonosUpnpDisabled(String device) {
    return '$device has UPnP turned off. Turn it on in the Sonos app to cast there.';
  }

  @override
  String castNoticeSonosProxy(String device) {
    return 'Sonos plays through Navis, so $device streams through this device instead of using your sign-in token.';
  }

  @override
  String castNoticeSonosTokenIos(String device) {
    return 'Sonos can\'t use a sign-in token. Choose Direct (API Key) for $device in device settings.';
  }

  @override
  String castNoticeTokenProxy(String device) {
    return '$device can\'t use your sign-in token, so it plays through this device instead.';
  }

  @override
  String castNoticeKeepAppOpen(String device) {
    return 'Keep Navis open while casting to $device. Playback stops if Navis closes.';
  }

  @override
  String castNoticeFirstCastKey(String device) {
    return '$device plays with a cast key. Others on your network can see the stream link until casting stops.';
  }

  @override
  String get castBetaNote =>
      'Google Cast and Sonos are in beta and may not work with every device. If something doesn\'t work, please tell us.';

  @override
  String get castSonosTokenUnavailable =>
      'Sonos plays through Navis, so password token mode isn\'t available.';

  @override
  String get eqShowBandControls => 'Show Band Controls';

  @override
  String get eqHideBandControls => 'Hide Band Controls';

  @override
  String get eqDiscardDraft => 'Discard Draft';

  @override
  String get settingsSearchKeywordsGapless =>
      'no gap between songs seamless silence between tracks continuous';

  @override
  String get settingsSearchKeywordsLoudness => 'make it louder boost amplify';

  @override
  String get settingsSearchKeywordsWifiBitrate =>
      'better sound quality higher quality kbps lossless streaming over wifi';

  @override
  String get settingsSearchKeywordsCellularBitrate =>
      'save data stop using mobile data cellular lower quality kbps bandwidth';

  @override
  String get settingsSearchKeywordsAudioFormat =>
      'flac mp3 aac opus codec transcode audio format';

  @override
  String get settingsSearchKeywordsFastSeeking =>
      'seek scrub skip jump position faster';

  @override
  String get settingsSearchKeywordsLyricWhileSeeking =>
      'lyrics lyric line scrub seek drag subtitle karaoke preview synced';

  @override
  String get settingsSearchKeywordsLyricFollowSeeking =>
      'lyrics follow scrub seek drag scroll karaoke synced';

  @override
  String get settingsSearchKeywordsLargeSeekTime =>
      'large big time scrub seek drag lyrics title position';

  @override
  String get settingsSearchKeywordsResetPlayback =>
      'restore defaults reset playback settings';

  @override
  String get settingsSearchKeywordsRollingBudget =>
      'cache size free up space storage limit streaming cache disk';

  @override
  String get settingsSearchKeywordsClearRolling =>
      'free up space delete clear streaming cache storage';

  @override
  String get settingsSearchKeywordsCoverArtMax =>
      'album art takes too much space cover images storage limit';

  @override
  String get settingsSearchKeywordsCoverArtUnlimited =>
      'unlimited keep all cover images album art storage';

  @override
  String get settingsSearchKeywordsClearCoverArt =>
      'free up space album art delete cover images';

  @override
  String get settingsSearchKeywordsDeletePresets =>
      'remove saved looks presets delete';

  @override
  String get settingsSearchKeywordsResetLibraryCache =>
      'rebuild library fix missing songs reset broken';

  @override
  String get settingsSearchKeywordsSpeed =>
      'speed up playback faster slower tempo audiobook podcast';

  @override
  String get settingsSearchKeywordsPitch =>
      'chipmunk pitch higher lower semitones key';

  @override
  String get settingsSearchKeywordsSyncNow =>
      'sync library refresh update rescan';

  @override
  String get settingsSearchKeywordsSyncInterval =>
      'how often does it sync automatic background schedule every hours';

  @override
  String get settingsSearchKeywordsRepairLibrary =>
      'library is broken missing songs fix rebuild repair metadata';

  @override
  String get settingsSearchKeywordsSyncDetails =>
      'sync status planner worker troubleshooting';

  @override
  String get settingsSearchKeywordsSignOut =>
      'log out logout sign off switch account disconnect';

  @override
  String get settingsSearchKeywordsTechnicalDetails =>
      'api version auth mode troubleshooting server info';

  @override
  String get settingsSearchKeywordsDownloadQuality =>
      'download bitrate quality transcode smaller files save space offline';

  @override
  String get settingsSearchKeywordsAutoDownloadLiked =>
      'auto download liked songs favorites starred offline automatically';

  @override
  String get settingsSearchKeywordsWifiOnlyDownloads =>
      'download on wifi only mobile data cellular metered';

  @override
  String get settingsSearchKeywordsDownloadsAdvanced =>
      'concurrent folder rescan manual matching storage';

  @override
  String get settingsSearchKeywordsConcurrentDownloads =>
      'parallel simultaneous downloads at once speed';

  @override
  String get settingsSearchKeywordsCustomFolder =>
      'where are my downloads saved location storage directory folder sd card';

  @override
  String get settingsSearchKeywordsRescanDownloads =>
      'import existing files find downloads in folder scan';

  @override
  String get settingsSearchKeywordsManualMatching =>
      'match files unmatched songs missing downloads';

  @override
  String get settingsSearchKeywordsRemoveAllDownloads =>
      'delete downloads free up space remove offline songs clear';

  @override
  String get settingsSearchKeywordsAutoHeadroom =>
      'distortion clipping loud overload prevent volume boost';

  @override
  String get settingsSearchKeywordsEqReset =>
      'flat reset equalizer default undo bands';

  @override
  String get settingsSearchKeywordsEqEdit =>
      'edit copy preset bands customize adjust equalizer';

  @override
  String get settingsSearchKeywordsCornerStyle =>
      'rounded corners pill soft square sharp buttons cards chips shape';

  @override
  String get settingsSearchKeywordsNowPlayingArtShape =>
      'now playing cover shape square rounded circle player corners';

  @override
  String get settingsSearchKeywordsCoverArtShape =>
      'square album art cover shape rounded grid carousel library covers corners';

  @override
  String get settingsSearchKeywordsArtistCardShape =>
      'artist picture photo shape circle round square rounded grid carousel';

  @override
  String get settingsSearchKeywordsFlatSurfaces =>
      'flat solid colors gradients shadows blur glow plain minimal panels now playing artwork text';
}
