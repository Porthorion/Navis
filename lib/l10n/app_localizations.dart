import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en')];

  /// No description provided for @appName.
  ///
  /// In en, this message translates to:
  /// **'Navis'**
  String get appName;

  /// No description provided for @navHome.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get navHome;

  /// No description provided for @navLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get navLibrary;

  /// No description provided for @navSearch.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get navSearch;

  /// No description provided for @navRadio.
  ///
  /// In en, this message translates to:
  /// **'Radio'**
  String get navRadio;

  /// No description provided for @navPlaylists.
  ///
  /// In en, this message translates to:
  /// **'Playlists'**
  String get navPlaylists;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @navigationBackToExitPrompt.
  ///
  /// In en, this message translates to:
  /// **'Press back again to exit'**
  String get navigationBackToExitPrompt;

  /// No description provided for @loginSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Connect to your Subsonic or Navidrome server.'**
  String get loginSubtitle;

  /// No description provided for @loginServerUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get loginServerUrlLabel;

  /// No description provided for @loginUsernameLabel.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get loginUsernameLabel;

  /// No description provided for @loginPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get loginPasswordLabel;

  /// No description provided for @loginShowPassword.
  ///
  /// In en, this message translates to:
  /// **'Show Password'**
  String get loginShowPassword;

  /// No description provided for @loginHidePassword.
  ///
  /// In en, this message translates to:
  /// **'Hide Password'**
  String get loginHidePassword;

  /// No description provided for @loginConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get loginConnect;

  /// No description provided for @loginConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting...'**
  String get loginConnecting;

  /// No description provided for @loginConnectSuccess.
  ///
  /// In en, this message translates to:
  /// **'Connected successfully.'**
  String get loginConnectSuccess;

  /// No description provided for @loginValidationServerUrlRequired.
  ///
  /// In en, this message translates to:
  /// **'Server URL is required.'**
  String get loginValidationServerUrlRequired;

  /// No description provided for @loginValidationServerUrlInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid server URL.'**
  String get loginValidationServerUrlInvalid;

  /// No description provided for @loginAlternateUserInfo.
  ///
  /// In en, this message translates to:
  /// **'The second address cannot contain a username or password.'**
  String get loginAlternateUserInfo;

  /// No description provided for @loginAlternateSameAsPrimary.
  ///
  /// In en, this message translates to:
  /// **'The second address must differ from the first.'**
  String get loginAlternateSameAsPrimary;

  /// No description provided for @loginAddOutsideAddress.
  ///
  /// In en, this message translates to:
  /// **'Also reachable from outside your home? Add an outside address'**
  String get loginAddOutsideAddress;

  /// No description provided for @loginAddHomeAddress.
  ///
  /// In en, this message translates to:
  /// **'Have a faster address at home? Add a home address'**
  String get loginAddHomeAddress;

  /// No description provided for @loginSecondAddressTitle.
  ///
  /// In en, this message translates to:
  /// **'Second Address'**
  String get loginSecondAddressTitle;

  /// No description provided for @loginRemoveSecondAddress.
  ///
  /// In en, this message translates to:
  /// **'Remove Second Address'**
  String get loginRemoveSecondAddress;

  /// No description provided for @loginSecondAddressLabel.
  ///
  /// In en, this message translates to:
  /// **'Second Address URL'**
  String get loginSecondAddressLabel;

  /// No description provided for @loginRoleHome.
  ///
  /// In en, this message translates to:
  /// **'Home Network'**
  String get loginRoleHome;

  /// No description provided for @loginRoleOutside.
  ///
  /// In en, this message translates to:
  /// **'Outside Address'**
  String get loginRoleOutside;

  /// No description provided for @loginRoleHomeHint.
  ///
  /// In en, this message translates to:
  /// **'Used on Wi-Fi when it answers'**
  String get loginRoleHomeHint;

  /// No description provided for @loginRoleOutsideHint.
  ///
  /// In en, this message translates to:
  /// **'Used everywhere else'**
  String get loginRoleOutsideHint;

  /// No description provided for @loginSecondAddressHelp.
  ///
  /// In en, this message translates to:
  /// **'Navis uses your home address when it can and switches by itself.'**
  String get loginSecondAddressHelp;

  /// No description provided for @loginSecondAddressAuthRejected.
  ///
  /// In en, this message translates to:
  /// **'This address did not accept your username and password.'**
  String get loginSecondAddressAuthRejected;

  /// No description provided for @loginSecondAddressDifferentServer.
  ///
  /// In en, this message translates to:
  /// **'This address answers as a different server.'**
  String get loginSecondAddressDifferentServer;

  /// No description provided for @serverSettingsAddressInUse.
  ///
  /// In en, this message translates to:
  /// **'In Use'**
  String get serverSettingsAddressInUse;

  /// No description provided for @serverSettingsAddressReachable.
  ///
  /// In en, this message translates to:
  /// **'Reachable'**
  String get serverSettingsAddressReachable;

  /// No description provided for @serverSettingsAddressNotReachable.
  ///
  /// In en, this message translates to:
  /// **'Not reachable from here'**
  String get serverSettingsAddressNotReachable;

  /// No description provided for @serverSettingsAddressSignInFailed.
  ///
  /// In en, this message translates to:
  /// **'Sign-in failed'**
  String get serverSettingsAddressSignInFailed;

  /// No description provided for @serverSettingsAddressUnverified.
  ///
  /// In en, this message translates to:
  /// **'Could not confirm it is the same server'**
  String get serverSettingsAddressUnverified;

  /// No description provided for @serverSettingsAddressDifferentServer.
  ///
  /// In en, this message translates to:
  /// **'A different server answers here'**
  String get serverSettingsAddressDifferentServer;

  /// No description provided for @serverSettingsAddSecondAddress.
  ///
  /// In en, this message translates to:
  /// **'Add a Home or Outside Address'**
  String get serverSettingsAddSecondAddress;

  /// No description provided for @serverSettingsEditSecondAddress.
  ///
  /// In en, this message translates to:
  /// **'Edit Second Address'**
  String get serverSettingsEditSecondAddress;

  /// No description provided for @serverSettingsConnectedVia.
  ///
  /// In en, this message translates to:
  /// **'Connected via {address}'**
  String serverSettingsConnectedVia(String address);

  /// No description provided for @serverSettingsYourOutsideAddressLabel.
  ///
  /// In en, this message translates to:
  /// **'Your Outside Address'**
  String get serverSettingsYourOutsideAddressLabel;

  /// No description provided for @serverSettingsYourHomeAddressLabel.
  ///
  /// In en, this message translates to:
  /// **'Your Home Address'**
  String get serverSettingsYourHomeAddressLabel;

  /// No description provided for @serverSettingsFirstAddressNote.
  ///
  /// In en, this message translates to:
  /// **'To change this address, sign out and sign in again.'**
  String get serverSettingsFirstAddressNote;

  /// No description provided for @loginInsecureHttpWarning.
  ///
  /// In en, this message translates to:
  /// **'HTTP does not encrypt traffic. Use HTTPS when possible.'**
  String get loginInsecureHttpWarning;

  /// Small permanent reminder on the server settings page when the server URL is http:// to a non-local host.
  ///
  /// In en, this message translates to:
  /// **'This server uses HTTP. HTTPS is safer.'**
  String get serverSettingsHttpReminder;

  /// Stronger permanent reminder on the server settings page when an http:// non-local server also uses legacy password authentication.
  ///
  /// In en, this message translates to:
  /// **'This server uses HTTP and your password is sent in readable form. Switch the server to HTTPS.'**
  String get serverSettingsHttpLegacyReminder;

  /// No description provided for @loginValidationUsernameRequired.
  ///
  /// In en, this message translates to:
  /// **'Username is required.'**
  String get loginValidationUsernameRequired;

  /// No description provided for @loginValidationPasswordRequired.
  ///
  /// In en, this message translates to:
  /// **'Password is required.'**
  String get loginValidationPasswordRequired;

  /// No description provided for @loginErrorAuthentication.
  ///
  /// In en, this message translates to:
  /// **'Authentication failed. Check your credentials.'**
  String get loginErrorAuthentication;

  /// No description provided for @loginErrorConnection.
  ///
  /// In en, this message translates to:
  /// **'Could not reach server. Check URL and network.'**
  String get loginErrorConnection;

  /// No description provided for @loginErrorInsecureLegacyAuth.
  ///
  /// In en, this message translates to:
  /// **'Check your password. If it is correct, this server needs an HTTPS address to sign in safely.'**
  String get loginErrorInsecureLegacyAuth;

  /// No description provided for @loginErrorUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unexpected error while connecting.'**
  String get loginErrorUnknown;

  /// No description provided for @loginErrorCredentialSave.
  ///
  /// In en, this message translates to:
  /// **'Navis couldn\'t save your password securely on this device. Try again.'**
  String get loginErrorCredentialSave;

  /// No description provided for @loginErrorReplaceFailed.
  ///
  /// In en, this message translates to:
  /// **'Navis couldn\'t remove the previous server\'s data. Try again.'**
  String get loginErrorReplaceFailed;

  /// No description provided for @loginSignOutWipeFailed.
  ///
  /// In en, this message translates to:
  /// **'Signed out, but some local data is still on this device. To remove it, sign in again, then choose Sign Out and Clear Local Data.'**
  String get loginSignOutWipeFailed;

  /// No description provided for @loginReplaceServerTitle.
  ///
  /// In en, this message translates to:
  /// **'Replace Local Server Data?'**
  String get loginReplaceServerTitle;

  /// No description provided for @loginReplaceServerMessage.
  ///
  /// In en, this message translates to:
  /// **'This device keeps one local server catalog. Continuing will remove the retained library, downloads, caches, history, playlists, and Match Flows from the previous server account.'**
  String get loginReplaceServerMessage;

  /// No description provided for @loginReplaceServerAction.
  ///
  /// In en, this message translates to:
  /// **'Replace Local Data'**
  String get loginReplaceServerAction;

  /// No description provided for @initialSyncWaitingForNetwork.
  ///
  /// In en, this message translates to:
  /// **'Waiting for your server. This will continue by itself.'**
  String get initialSyncWaitingForNetwork;

  /// No description provided for @initialSyncMobileDataRequired.
  ///
  /// In en, this message translates to:
  /// **'Initial setup requires a full library download. Confirm to use this metered connection.'**
  String get initialSyncMobileDataRequired;

  /// No description provided for @initialSyncUseMobileData.
  ///
  /// In en, this message translates to:
  /// **'Sync Using Mobile Data'**
  String get initialSyncUseMobileData;

  /// No description provided for @initialSyncFailed.
  ///
  /// In en, this message translates to:
  /// **'Your library could not be set up.'**
  String get initialSyncFailed;

  /// No description provided for @initialSyncCancelling.
  ///
  /// In en, this message translates to:
  /// **'Cancelling and signing out...'**
  String get initialSyncCancelling;

  /// No description provided for @signOutStoppingSync.
  ///
  /// In en, this message translates to:
  /// **'Stopping sync…'**
  String get signOutStoppingSync;

  /// No description provided for @signOutClearingData.
  ///
  /// In en, this message translates to:
  /// **'Clearing data…'**
  String get signOutClearingData;

  /// No description provided for @signOutFinishing.
  ///
  /// In en, this message translates to:
  /// **'Signing out…'**
  String get signOutFinishing;

  /// No description provided for @requiredSyncInitialTitle.
  ///
  /// In en, this message translates to:
  /// **'Building Your Library'**
  String get requiredSyncInitialTitle;

  /// No description provided for @requiredSyncRebuildTitle.
  ///
  /// In en, this message translates to:
  /// **'Rebuilding Your Library'**
  String get requiredSyncRebuildTitle;

  /// No description provided for @requiredSyncInitialBody.
  ///
  /// In en, this message translates to:
  /// **'Navis is preparing this server for the first time.'**
  String get requiredSyncInitialBody;

  /// No description provided for @requiredSyncRebuildBody.
  ///
  /// In en, this message translates to:
  /// **'Navis is clearing recoverable library data and downloading a fresh library. Your downloads are kept.'**
  String get requiredSyncRebuildBody;

  /// No description provided for @requiredSyncClearingCache.
  ///
  /// In en, this message translates to:
  /// **'Clearing library cache'**
  String get requiredSyncClearingCache;

  /// No description provided for @requiredSyncRebuildFailed.
  ///
  /// In en, this message translates to:
  /// **'Library rebuild could not complete.'**
  String get requiredSyncRebuildFailed;

  /// No description provided for @requiredSyncFailureCacheReset.
  ///
  /// In en, this message translates to:
  /// **'The library cache could not be cleared.'**
  String get requiredSyncFailureCacheReset;

  /// No description provided for @requiredSyncFailureCacheRenewal.
  ///
  /// In en, this message translates to:
  /// **'The library cache still needs to be renewed.'**
  String get requiredSyncFailureCacheRenewal;

  /// No description provided for @requiredSyncFailureSignOut.
  ///
  /// In en, this message translates to:
  /// **'Signing out did not finish. Try again.'**
  String get requiredSyncFailureSignOut;

  /// No description provided for @requiredSyncWaitingToRetry.
  ///
  /// In en, this message translates to:
  /// **'Waiting to try again. Your library will finish loading by itself.'**
  String get requiredSyncWaitingToRetry;

  /// Status on the library setup screen, instead of the waiting message, while the server refuses the saved password. Setup continues by itself if the server accepts it again. The sign-out button below has two different labels, so do not name it.
  ///
  /// In en, this message translates to:
  /// **'Your server did not accept your password. If you changed it, sign out below and sign in again.'**
  String get requiredSyncPasswordRefused;

  /// No description provided for @requiredSyncSignOut.
  ///
  /// In en, this message translates to:
  /// **'Sign Out'**
  String get requiredSyncSignOut;

  /// No description provided for @requiredSyncCancelAndSignOut.
  ///
  /// In en, this message translates to:
  /// **'Cancel and Sign Out'**
  String get requiredSyncCancelAndSignOut;

  /// No description provided for @requiredSyncStagePreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing library'**
  String get requiredSyncStagePreparing;

  /// No description provided for @requiredSyncStageArtistIndex.
  ///
  /// In en, this message translates to:
  /// **'Getting artist index'**
  String get requiredSyncStageArtistIndex;

  /// No description provided for @requiredSyncStageSongIndex.
  ///
  /// In en, this message translates to:
  /// **'Getting song index'**
  String get requiredSyncStageSongIndex;

  /// No description provided for @requiredSyncStageAlbums.
  ///
  /// In en, this message translates to:
  /// **'Syncing albums'**
  String get requiredSyncStageAlbums;

  /// No description provided for @requiredSyncStageSongs.
  ///
  /// In en, this message translates to:
  /// **'Syncing songs'**
  String get requiredSyncStageSongs;

  /// No description provided for @requiredSyncStageFinalizing.
  ///
  /// In en, this message translates to:
  /// **'Finalizing library'**
  String get requiredSyncStageFinalizing;

  /// No description provided for @initialSyncComplete.
  ///
  /// In en, this message translates to:
  /// **'Library ready'**
  String get initialSyncComplete;

  /// No description provided for @initialSyncCompletedWithWarnings.
  ///
  /// In en, this message translates to:
  /// **'Your library is ready. A few items are still syncing in the background.'**
  String get initialSyncCompletedWithWarnings;

  /// No description provided for @serverOfflineChip.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get serverOfflineChip;

  /// No description provided for @serverBackOnline.
  ///
  /// In en, this message translates to:
  /// **'Back Online'**
  String get serverBackOnline;

  /// No description provided for @offlineGlyphRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry Connection'**
  String get offlineGlyphRetry;

  /// No description provided for @offlineGlyphShowDetails.
  ///
  /// In en, this message translates to:
  /// **'Show Offline Details'**
  String get offlineGlyphShowDetails;

  /// No description provided for @offlineCardBody.
  ///
  /// In en, this message translates to:
  /// **'Showing downloads and saved music. Navis keeps retrying.'**
  String get offlineCardBody;

  /// No description provided for @offlineCardLastOnline.
  ///
  /// In en, this message translates to:
  /// **'Last online {time}'**
  String offlineCardLastOnline(String time);

  /// No description provided for @offlineCardRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get offlineCardRetry;

  /// No description provided for @offlineCardViewDownloads.
  ///
  /// In en, this message translates to:
  /// **'View Downloads'**
  String get offlineCardViewDownloads;

  /// No description provided for @batteryOptimizationPromptTitle.
  ///
  /// In en, this message translates to:
  /// **'Keep Background Sync Alive'**
  String get batteryOptimizationPromptTitle;

  /// No description provided for @batteryOptimizationPromptBody.
  ///
  /// In en, this message translates to:
  /// **'Battery optimization is still enabled for Navis. Disabling it helps background sync finish reliably without the system shutting the app down early.'**
  String get batteryOptimizationPromptBody;

  /// No description provided for @batteryOptimizationPromptRecommendation.
  ///
  /// In en, this message translates to:
  /// **'Recommended if you rely on automatic library scans.'**
  String get batteryOptimizationPromptRecommendation;

  /// No description provided for @batteryOptimizationPromptLaterAction.
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get batteryOptimizationPromptLaterAction;

  /// No description provided for @batteryOptimizationPromptOpenSettingsAction.
  ///
  /// In en, this message translates to:
  /// **'Open Settings'**
  String get batteryOptimizationPromptOpenSettingsAction;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @settingsServerTitle.
  ///
  /// In en, this message translates to:
  /// **'Server Information'**
  String get settingsServerTitle;

  /// No description provided for @settingsServerSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Server connection and account.'**
  String get settingsServerSubtitle;

  /// No description provided for @settingsCacheTitle.
  ///
  /// In en, this message translates to:
  /// **'Storage & Cache'**
  String get settingsCacheTitle;

  /// No description provided for @settingsCacheSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Manage on-device audio, artwork, and download storage.'**
  String get settingsCacheSubtitle;

  /// No description provided for @settingsDownloadsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Manage offline downloads and queue.'**
  String get settingsDownloadsSubtitle;

  /// No description provided for @settingsSyncTitle.
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get settingsSyncTitle;

  /// No description provided for @settingsSyncSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sync progress, history, and manual controls.'**
  String get settingsSyncSubtitle;

  /// No description provided for @settingsPlaybackTitle.
  ///
  /// In en, this message translates to:
  /// **'Playback'**
  String get settingsPlaybackTitle;

  /// No description provided for @settingsPlaybackSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Stream quality, gapless, crossfade and equalizer.'**
  String get settingsPlaybackSubtitle;

  /// No description provided for @settingsAppearanceTitle.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsAppearanceTitle;

  /// No description provided for @settingsAppearanceSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Looks, colors, shapes and layout.'**
  String get settingsAppearanceSubtitle;

  /// No description provided for @appearanceColorsTitle.
  ///
  /// In en, this message translates to:
  /// **'Colors'**
  String get appearanceColorsTitle;

  /// No description provided for @appearanceColorsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Looks, mode, accent and album color.'**
  String get appearanceColorsSubtitle;

  /// No description provided for @appearanceLayoutTitle.
  ///
  /// In en, this message translates to:
  /// **'Layout'**
  String get appearanceLayoutTitle;

  /// No description provided for @appearanceLayoutSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Now Playing, density and artwork size.'**
  String get appearanceLayoutSubtitle;

  /// No description provided for @appearanceShapeTitle.
  ///
  /// In en, this message translates to:
  /// **'Shape'**
  String get appearanceShapeTitle;

  /// No description provided for @appearanceShapeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Corners, artwork shapes and flat surfaces.'**
  String get appearanceShapeSubtitle;

  /// No description provided for @settingsInterfaceTitle.
  ///
  /// In en, this message translates to:
  /// **'Home & Library'**
  String get settingsInterfaceTitle;

  /// No description provided for @settingsInterfaceSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Home sections, library pages and navigation.'**
  String get settingsInterfaceSubtitle;

  /// No description provided for @hapticsTitle.
  ///
  /// In en, this message translates to:
  /// **'Haptics'**
  String get hapticsTitle;

  /// No description provided for @hapticsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Vibration for taps and gestures.'**
  String get hapticsSubtitle;

  /// No description provided for @notificationsSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notificationsSettingsTitle;

  /// No description provided for @notificationsSettingsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Choose which messages appear'**
  String get notificationsSettingsSubtitle;

  /// No description provided for @notificationsGroupConnection.
  ///
  /// In en, this message translates to:
  /// **'Connection'**
  String get notificationsGroupConnection;

  /// No description provided for @notificationsGroupPlayback.
  ///
  /// In en, this message translates to:
  /// **'Playback'**
  String get notificationsGroupPlayback;

  /// No description provided for @notificationsGroupLibraryDownloads.
  ///
  /// In en, this message translates to:
  /// **'Library And Downloads'**
  String get notificationsGroupLibraryDownloads;

  /// No description provided for @notificationsGroupApp.
  ///
  /// In en, this message translates to:
  /// **'App'**
  String get notificationsGroupApp;

  /// No description provided for @notificationsLoadError.
  ///
  /// In en, this message translates to:
  /// **'Notification settings could not be loaded.'**
  String get notificationsLoadError;

  /// No description provided for @notificationsSaveError.
  ///
  /// In en, this message translates to:
  /// **'Notification settings could not be saved.'**
  String get notificationsSaveError;

  /// No description provided for @settingsSearchKeywordsNotifications.
  ///
  /// In en, this message translates to:
  /// **'notifications messages toasts alerts mute pop-ups notices'**
  String get settingsSearchKeywordsNotifications;

  /// No description provided for @notificationsBackOnlineTitle.
  ///
  /// In en, this message translates to:
  /// **'Back Online'**
  String get notificationsBackOnlineTitle;

  /// No description provided for @notificationsBackOnlineSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Brief message when the server is reachable again.'**
  String get notificationsBackOnlineSubtitle;

  /// No description provided for @notificationsAddedToQueueTitle.
  ///
  /// In en, this message translates to:
  /// **'Added To Queue'**
  String get notificationsAddedToQueueTitle;

  /// No description provided for @notificationsAddedToQueueSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Confirms Add To Queue and Play Next.'**
  String get notificationsAddedToQueueSubtitle;

  /// No description provided for @notificationsCastingTipsTitle.
  ///
  /// In en, this message translates to:
  /// **'Casting Tips'**
  String get notificationsCastingTipsTitle;

  /// No description provided for @notificationsCastingTipsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Setup hints when you cast, such as Sonos proxy or keeping the app open.'**
  String get notificationsCastingTipsSubtitle;

  /// No description provided for @notificationsDownloadQueuedTitle.
  ///
  /// In en, this message translates to:
  /// **'Download Queued'**
  String get notificationsDownloadQueuedTitle;

  /// No description provided for @notificationsDownloadQueuedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Confirms a download or re-download was added.'**
  String get notificationsDownloadQueuedSubtitle;

  /// No description provided for @notificationsDownloadCompleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Download Complete'**
  String get notificationsDownloadCompleteTitle;

  /// No description provided for @notificationsDownloadCompleteSubtitle.
  ///
  /// In en, this message translates to:
  /// **'One message when a batch of downloads finishes.'**
  String get notificationsDownloadCompleteSubtitle;

  /// No description provided for @notificationsDownloadFailedTitle.
  ///
  /// In en, this message translates to:
  /// **'Download Failed'**
  String get notificationsDownloadFailedTitle;

  /// No description provided for @notificationsDownloadFailedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'When a background download cannot finish.'**
  String get notificationsDownloadFailedSubtitle;

  /// No description provided for @notificationsPlaylistCreatedTitle.
  ///
  /// In en, this message translates to:
  /// **'Playlist Created'**
  String get notificationsPlaylistCreatedTitle;

  /// No description provided for @notificationsPlaylistCreatedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Confirms a new playlist.'**
  String get notificationsPlaylistCreatedSubtitle;

  /// No description provided for @notificationsLookAppliedTitle.
  ///
  /// In en, this message translates to:
  /// **'Look Applied'**
  String get notificationsLookAppliedTitle;

  /// No description provided for @notificationsLookAppliedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Confirms an appearance preset was applied.'**
  String get notificationsLookAppliedSubtitle;

  /// No description provided for @notificationsUpdateAvailableTitle.
  ///
  /// In en, this message translates to:
  /// **'Update Available'**
  String get notificationsUpdateAvailableTitle;

  /// No description provided for @notificationsUpdateAvailableSubtitle.
  ///
  /// In en, this message translates to:
  /// **'When a new Navis version is ready.'**
  String get notificationsUpdateAvailableSubtitle;

  /// No description provided for @hapticsMasterTitle.
  ///
  /// In en, this message translates to:
  /// **'Haptics'**
  String get hapticsMasterTitle;

  /// No description provided for @hapticsMasterOn.
  ///
  /// In en, this message translates to:
  /// **'Haptics On'**
  String get hapticsMasterOn;

  /// No description provided for @hapticsMasterOff.
  ///
  /// In en, this message translates to:
  /// **'Haptics Off'**
  String get hapticsMasterOff;

  /// No description provided for @hapticsMasterSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Vibrate on taps, gestures and alerts. Your phone\'s touch feedback setting also applies.'**
  String get hapticsMasterSubtitle;

  /// No description provided for @hapticsFeedbackHeading.
  ///
  /// In en, this message translates to:
  /// **'Feedback For'**
  String get hapticsFeedbackHeading;

  /// No description provided for @hapticsAlertsHeading.
  ///
  /// In en, this message translates to:
  /// **'Alerts'**
  String get hapticsAlertsHeading;

  /// No description provided for @hapticsPlayerGesturesTitle.
  ///
  /// In en, this message translates to:
  /// **'Player Gestures'**
  String get hapticsPlayerGesturesTitle;

  /// No description provided for @hapticsPlayerGesturesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Opening and closing the player and the queue, and swiping to skip.'**
  String get hapticsPlayerGesturesSubtitle;

  /// No description provided for @hapticsPlaybackButtonsTitle.
  ///
  /// In en, this message translates to:
  /// **'Playback Buttons'**
  String get hapticsPlaybackButtonsTitle;

  /// No description provided for @hapticsPlaybackButtonsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Play, pause, skip, repeat and shuffle.'**
  String get hapticsPlaybackButtonsSubtitle;

  /// No description provided for @hapticsSlidersAndRulersTitle.
  ///
  /// In en, this message translates to:
  /// **'Sliders & Rulers'**
  String get hapticsSlidersAndRulersTitle;

  /// No description provided for @hapticsSlidersAndRulersSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Seek bar, speed, pitch and color rulers, and the equalizer.'**
  String get hapticsSlidersAndRulersSubtitle;

  /// No description provided for @hapticsSwitchesAndSteppersTitle.
  ///
  /// In en, this message translates to:
  /// **'Switches & Steppers'**
  String get hapticsSwitchesAndSteppersTitle;

  /// No description provided for @hapticsSwitchesAndSteppersSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Switches, and the − and + buttons.'**
  String get hapticsSwitchesAndSteppersSubtitle;

  /// No description provided for @hapticsListsAndMenusTitle.
  ///
  /// In en, this message translates to:
  /// **'Lists & Menus'**
  String get hapticsListsAndMenusTitle;

  /// No description provided for @hapticsListsAndMenusSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Long-press menus, reordering, swiping a queue row away and pull to refresh.'**
  String get hapticsListsAndMenusSubtitle;

  /// No description provided for @hapticsLikesAndAlertsTitle.
  ///
  /// In en, this message translates to:
  /// **'Likes & Alerts'**
  String get hapticsLikesAndAlertsTitle;

  /// No description provided for @hapticsLikesAndAlertsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Likes, ratings, downloads, copying and actions that aren\'t available.'**
  String get hapticsLikesAndAlertsSubtitle;

  /// No description provided for @hapticsNotificationsTitle.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get hapticsNotificationsTitle;

  /// No description provided for @hapticsNotificationsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Download finished or failed.'**
  String get hapticsNotificationsSubtitle;

  /// No description provided for @hapticsLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Haptics Settings'**
  String get hapticsLoadError;

  /// No description provided for @hapticsSaveError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save this change. Try again.'**
  String get hapticsSaveError;

  /// No description provided for @settingsGroupServerAccounts.
  ///
  /// In en, this message translates to:
  /// **'Server & Accounts'**
  String get settingsGroupServerAccounts;

  /// No description provided for @settingsGroupPlayback.
  ///
  /// In en, this message translates to:
  /// **'Playback'**
  String get settingsGroupPlayback;

  /// No description provided for @settingsGroupLibraryStorage.
  ///
  /// In en, this message translates to:
  /// **'Library & Storage'**
  String get settingsGroupLibraryStorage;

  /// No description provided for @settingsGroupLookFeel.
  ///
  /// In en, this message translates to:
  /// **'Look & Feel'**
  String get settingsGroupLookFeel;

  /// No description provided for @settingsGroupHelpAbout.
  ///
  /// In en, this message translates to:
  /// **'Help & About'**
  String get settingsGroupHelpAbout;

  /// No description provided for @settingsSearchKeywordsServerConnection.
  ///
  /// In en, this message translates to:
  /// **'address url login sign out account username'**
  String get settingsSearchKeywordsServerConnection;

  /// No description provided for @settingsSearchKeywordsOnlineServices.
  ///
  /// In en, this message translates to:
  /// **'integrations internet lastfm deezer lyrics lookup privacy'**
  String get settingsSearchKeywordsOnlineServices;

  /// One line under a Settings search result that landed on the switch that enables the row the user searched for. Shown with the 2.5 s highlight.
  ///
  /// In en, this message translates to:
  /// **'Turn on {gate} to change {row}'**
  String settingsSearchGateHint(String gate, String row);

  /// One line under a Settings search result that landed on a row whose choice sheet holds the option the user searched for. The sheet is never opened for them. Shown with the 2.5 s highlight.
  ///
  /// In en, this message translates to:
  /// **'Tap to choose {option}'**
  String settingsSearchChooseHint(String option);

  /// One line under Cast Devices when a Settings search result for a per-device option landed there. Shown with the 2.5 s highlight.
  ///
  /// In en, this message translates to:
  /// **'Choose a device to change {row}'**
  String settingsSearchChooseDeviceHint(String row);

  /// No description provided for @settingsSearchKeywordsTransitions.
  ///
  /// In en, this message translates to:
  /// **'gapless crossfade fade gap'**
  String get settingsSearchKeywordsTransitions;

  /// No description provided for @settingsSearchKeywordsSpeedPitch.
  ///
  /// In en, this message translates to:
  /// **'tempo rate playback faster slower key'**
  String get settingsSearchKeywordsSpeedPitch;

  /// No description provided for @settingsSearchKeywordsStreamingQuality.
  ///
  /// In en, this message translates to:
  /// **'bitrate transcode wifi cellular mobile data format'**
  String get settingsSearchKeywordsStreamingQuality;

  /// No description provided for @settingsSearchKeywordsReplayGain.
  ///
  /// In en, this message translates to:
  /// **'volume loudness normalize level gain jumps consistent'**
  String get settingsSearchKeywordsReplayGain;

  /// No description provided for @settingsSearchKeywordsCachedPlayback.
  ///
  /// In en, this message translates to:
  /// **'offline cache downloads first'**
  String get settingsSearchKeywordsCachedPlayback;

  /// No description provided for @settingsSearchKeywordsPrefetchNext.
  ///
  /// In en, this message translates to:
  /// **'preload data mobile cellular'**
  String get settingsSearchKeywordsPrefetchNext;

  /// No description provided for @settingsSearchKeywordsCastDevices.
  ///
  /// In en, this message translates to:
  /// **'cast to tv settings chromecast google cast sonos upnp dlna speaker receiver'**
  String get settingsSearchKeywordsCastDevices;

  /// No description provided for @settingsSearchKeywordsCastGapless.
  ///
  /// In en, this message translates to:
  /// **'cast gapless preload next track tv sonos'**
  String get settingsSearchKeywordsCastGapless;

  /// No description provided for @settingsSearchKeywordsCastVolumeStep.
  ///
  /// In en, this message translates to:
  /// **'cast volume step increment tv sonos'**
  String get settingsSearchKeywordsCastVolumeStep;

  /// No description provided for @settingsSearchKeywordsCastStreamMode.
  ///
  /// In en, this message translates to:
  /// **'cast stream proxy direct token tv sonos'**
  String get settingsSearchKeywordsCastStreamMode;

  /// No description provided for @settingsSearchKeywordsCastApiKey.
  ///
  /// In en, this message translates to:
  /// **'cast direct stream key tv revoke'**
  String get settingsSearchKeywordsCastApiKey;

  /// No description provided for @settingsSearchKeywordsCastCompatibility.
  ///
  /// In en, this message translates to:
  /// **'cast compatibility flags workaround quirks tv'**
  String get settingsSearchKeywordsCastCompatibility;

  /// No description provided for @settingsSearchKeywordsCastAudioProcessing.
  ///
  /// In en, this message translates to:
  /// **'cast audio processing equalizer replaygain speed dsp tv'**
  String get settingsSearchKeywordsCastAudioProcessing;

  /// No description provided for @settingsSearchKeywordsScrobbling.
  ///
  /// In en, this message translates to:
  /// **'listenbrainz lastfm history listens'**
  String get settingsSearchKeywordsScrobbling;

  /// No description provided for @settingsSearchKeywordsSameVibesFromSearch.
  ///
  /// In en, this message translates to:
  /// **'instant mix similar songs autoplay tap search result queue radio'**
  String get settingsSearchKeywordsSameVibesFromSearch;

  /// No description provided for @settingsSearchKeywordsSyncMobileData.
  ///
  /// In en, this message translates to:
  /// **'stop using mobile data cellular data usage wifi metered battery background'**
  String get settingsSearchKeywordsSyncMobileData;

  /// No description provided for @settingsSearchKeywordsCoverArtCache.
  ///
  /// In en, this message translates to:
  /// **'images artwork covers precache'**
  String get settingsSearchKeywordsCoverArtCache;

  /// No description provided for @settingsSearchKeywordsResetCache.
  ///
  /// In en, this message translates to:
  /// **'clear delete rebuild library data'**
  String get settingsSearchKeywordsResetCache;

  /// No description provided for @settingsSearchKeywordsThemeMode.
  ///
  /// In en, this message translates to:
  /// **'dark light oled auto night system theme schedule'**
  String get settingsSearchKeywordsThemeMode;

  /// No description provided for @settingsSearchKeywordsColorScheme.
  ///
  /// In en, this message translates to:
  /// **'colour accent palette seed preset tuning'**
  String get settingsSearchKeywordsColorScheme;

  /// No description provided for @settingsSearchKeywordsControlColor.
  ///
  /// In en, this message translates to:
  /// **'controls white accent play button slider buttons colour'**
  String get settingsSearchKeywordsControlColor;

  /// No description provided for @settingsSearchKeywordsArtworkSize.
  ///
  /// In en, this message translates to:
  /// **'grid covers density'**
  String get settingsSearchKeywordsArtworkSize;

  /// No description provided for @settingsSearchKeywordsNowPlayingLayout.
  ///
  /// In en, this message translates to:
  /// **'layout, cover, full screen, player, now playing up next cover with what\'s next'**
  String get settingsSearchKeywordsNowPlayingLayout;

  /// No description provided for @settingsSearchKeywordsNowPlayingTitleAlign.
  ///
  /// In en, this message translates to:
  /// **'title left aligned centred center song name artist player now playing'**
  String get settingsSearchKeywordsNowPlayingTitleAlign;

  /// No description provided for @settingsSearchKeywordsNowPlayingFullCover.
  ///
  /// In en, this message translates to:
  /// **'full cover card whole artwork square player now playing modern'**
  String get settingsSearchKeywordsNowPlayingFullCover;

  /// No description provided for @settingsSearchKeywordsNowPlayingCardEffect.
  ///
  /// In en, this message translates to:
  /// **'card effect shadow glow cover artwork drop shadow player now playing'**
  String get settingsSearchKeywordsNowPlayingCardEffect;

  /// No description provided for @settingsSearchKeywordsNowPlayingPushStatusBar.
  ///
  /// In en, this message translates to:
  /// **'push status bar down notch top inset safe area player now playing modern'**
  String get settingsSearchKeywordsNowPlayingPushStatusBar;

  /// No description provided for @settingsSearchKeywordsLyricsModeStyle.
  ///
  /// In en, this message translates to:
  /// **'lyrics style cover stays immersive karaoke full screen'**
  String get settingsSearchKeywordsLyricsModeStyle;

  /// No description provided for @settingsSearchKeywordsPerformanceMode.
  ///
  /// In en, this message translates to:
  /// **'battery saver smooth cooler hot warm lag slow animations motion effects album colors weak device'**
  String get settingsSearchKeywordsPerformanceMode;

  /// No description provided for @settingsSearchKeywordsMiniPlayerStyle.
  ///
  /// In en, this message translates to:
  /// **'dock floating docked compact mini player'**
  String get settingsSearchKeywordsMiniPlayerStyle;

  /// No description provided for @settingsSearchKeywordsPlayerSeparation.
  ///
  /// In en, this message translates to:
  /// **'merged mini player nav bar divider plate none line separator floating capsule'**
  String get settingsSearchKeywordsPlayerSeparation;

  /// No description provided for @settingsSearchKeywordsFloatingNavLabels.
  ///
  /// In en, this message translates to:
  /// **'navigation bar labels icon only classic icons text tabs dot floating docked'**
  String get settingsSearchKeywordsFloatingNavLabels;

  /// No description provided for @settingsSearchKeywordsNavBarStyle.
  ///
  /// In en, this message translates to:
  /// **'navigation bar tabs bottom floating docked style capsule slim bar icon only'**
  String get settingsSearchKeywordsNavBarStyle;

  /// No description provided for @settingsSearchKeywordsWaveform.
  ///
  /// In en, this message translates to:
  /// **'waveform peaks seek bar scrub audio wave bars mirrored smooth rms playhead handle rounded bars'**
  String get settingsSearchKeywordsWaveform;

  /// No description provided for @settingsSearchKeywordsNavHideOnScroll.
  ///
  /// In en, this message translates to:
  /// **'hide navigation bar scroll auto hide tabs'**
  String get settingsSearchKeywordsNavHideOnScroll;

  /// No description provided for @settingsSearchKeywordsMiniPlayerArtShape.
  ///
  /// In en, this message translates to:
  /// **'floating shape capsule mini player cover art shape square rounded circle corners'**
  String get settingsSearchKeywordsMiniPlayerArtShape;

  /// No description provided for @settingsSearchKeywordsMiniPlayerProgress.
  ///
  /// In en, this message translates to:
  /// **'progress ring edge line fill cover position bar mini player ring around play cover ring edge line'**
  String get settingsSearchKeywordsMiniPlayerProgress;

  /// No description provided for @settingsAndroidAutoTitle.
  ///
  /// In en, this message translates to:
  /// **'Android Auto'**
  String get settingsAndroidAutoTitle;

  /// No description provided for @settingsAndroidAutoSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Choose Tabs and Rows in the Car'**
  String get settingsAndroidAutoSubtitle;

  /// No description provided for @settingsSearchKeywordsAndroidAuto.
  ///
  /// In en, this message translates to:
  /// **'android auto car tabs rows reorder hide show driving'**
  String get settingsSearchKeywordsAndroidAuto;

  /// No description provided for @androidAutoTabsHeading.
  ///
  /// In en, this message translates to:
  /// **'Tabs'**
  String get androidAutoTabsHeading;

  /// No description provided for @androidAutoTabLiked.
  ///
  /// In en, this message translates to:
  /// **'Liked'**
  String get androidAutoTabLiked;

  /// No description provided for @androidAutoTabRecent.
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get androidAutoTabRecent;

  /// No description provided for @androidAutoTabPlaylists.
  ///
  /// In en, this message translates to:
  /// **'Playlists'**
  String get androidAutoTabPlaylists;

  /// No description provided for @androidAutoTabLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get androidAutoTabLibrary;

  /// No description provided for @androidAutoRowShuffleLiked.
  ///
  /// In en, this message translates to:
  /// **'Shuffle Liked'**
  String get androidAutoRowShuffleLiked;

  /// No description provided for @androidAutoRowInstantMix.
  ///
  /// In en, this message translates to:
  /// **'Instant Mix'**
  String get androidAutoRowInstantMix;

  /// No description provided for @androidAutoRowInstantRadio.
  ///
  /// In en, this message translates to:
  /// **'Instant Radio'**
  String get androidAutoRowInstantRadio;

  /// No description provided for @androidAutoRowSongs.
  ///
  /// In en, this message translates to:
  /// **'Songs'**
  String get androidAutoRowSongs;

  /// No description provided for @androidAutoRowAlbums.
  ///
  /// In en, this message translates to:
  /// **'Albums'**
  String get androidAutoRowAlbums;

  /// No description provided for @androidAutoRowResumeQueue.
  ///
  /// In en, this message translates to:
  /// **'Resume Queue'**
  String get androidAutoRowResumeQueue;

  /// No description provided for @androidAutoRowRecentlyPlayed.
  ///
  /// In en, this message translates to:
  /// **'Recently Played'**
  String get androidAutoRowRecentlyPlayed;

  /// No description provided for @androidAutoRowDownloads.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get androidAutoRowDownloads;

  /// No description provided for @androidAutoRowArtists.
  ///
  /// In en, this message translates to:
  /// **'Artists'**
  String get androidAutoRowArtists;

  /// No description provided for @androidAutoKeepOneTab.
  ///
  /// In en, this message translates to:
  /// **'Keep at least one tab on'**
  String get androidAutoKeepOneTab;

  /// No description provided for @androidAutoKeepOneRow.
  ///
  /// In en, this message translates to:
  /// **'Keep at least one row on'**
  String get androidAutoKeepOneRow;

  /// No description provided for @androidAutoLoadError.
  ///
  /// In en, this message translates to:
  /// **'Android Auto settings could not be loaded.'**
  String get androidAutoLoadError;

  /// No description provided for @androidAutoSaveError.
  ///
  /// In en, this message translates to:
  /// **'Android Auto settings could not be saved.'**
  String get androidAutoSaveError;

  /// No description provided for @settingsSearchKeywordsLibraryPages.
  ///
  /// In en, this message translates to:
  /// **'genres tabs pages order visible hide show playlists albums artists'**
  String get settingsSearchKeywordsLibraryPages;

  /// No description provided for @settingsSearchKeywordsKeepVersions.
  ///
  /// In en, this message translates to:
  /// **'remaster deluxe live version titles'**
  String get settingsSearchKeywordsKeepVersions;

  /// No description provided for @settingsSearchKeywordsHapticsMaster.
  ///
  /// In en, this message translates to:
  /// **'vibration vibrate feedback touch'**
  String get settingsSearchKeywordsHapticsMaster;

  /// No description provided for @settingsSearchKeywordsMiniPlayer.
  ///
  /// In en, this message translates to:
  /// **'window compact small'**
  String get settingsSearchKeywordsMiniPlayer;

  /// No description provided for @settingsSearchKeywordsKeepOnTop.
  ///
  /// In en, this message translates to:
  /// **'pin always on top window'**
  String get settingsSearchKeywordsKeepOnTop;

  /// No description provided for @settingsSearchKeywordsNavbar.
  ///
  /// In en, this message translates to:
  /// **'sidebar rail autohide navigation'**
  String get settingsSearchKeywordsNavbar;

  /// No description provided for @settingsSearchKeywordsNavbarAutohide.
  ///
  /// In en, this message translates to:
  /// **'autohide auto hide collapse sidebar rail navigation nav bar icons'**
  String get settingsSearchKeywordsNavbarAutohide;

  /// No description provided for @settingsSearchKeywordsSidePanelStyle.
  ///
  /// In en, this message translates to:
  /// **'side panel queue info dock docked float floating overlay'**
  String get settingsSearchKeywordsSidePanelStyle;

  /// No description provided for @settingsSearchKeywordsChangelog.
  ///
  /// In en, this message translates to:
  /// **'whats new release notes version'**
  String get settingsSearchKeywordsChangelog;

  /// No description provided for @settingsSearchKeywordsPrivacy.
  ///
  /// In en, this message translates to:
  /// **'data policy tracking'**
  String get settingsSearchKeywordsPrivacy;

  /// No description provided for @settingsSearchKeywordsReportBug.
  ///
  /// In en, this message translates to:
  /// **'issue feedback github problem'**
  String get settingsSearchKeywordsReportBug;

  /// No description provided for @settingsSearchKeywordsLicenses.
  ///
  /// In en, this message translates to:
  /// **'open source legal'**
  String get settingsSearchKeywordsLicenses;

  /// No description provided for @settingsSearchKeywordsSaveLogs.
  ///
  /// In en, this message translates to:
  /// **'diagnostics debug export'**
  String get settingsSearchKeywordsSaveLogs;

  /// No description provided for @settingsSearchKeywordsAppearance.
  ///
  /// In en, this message translates to:
  /// **'themes dark light colour theme looks'**
  String get settingsSearchKeywordsAppearance;

  /// No description provided for @settingsSearchKeywordsInterface.
  ///
  /// In en, this message translates to:
  /// **'pages language home library'**
  String get settingsSearchKeywordsInterface;

  /// No description provided for @settingsSearchKeywordsCache.
  ///
  /// In en, this message translates to:
  /// **'storage space disk'**
  String get settingsSearchKeywordsCache;

  /// No description provided for @settingsSearchKeywordsCrossfadeEnable.
  ///
  /// In en, this message translates to:
  /// **'crossfade length duration seconds blend overlap'**
  String get settingsSearchKeywordsCrossfadeEnable;

  /// No description provided for @settingsSearchKeywordsEqualizer.
  ///
  /// In en, this message translates to:
  /// **'eq bass treble sound tone headphone correction autoeq'**
  String get settingsSearchKeywordsEqualizer;

  /// No description provided for @settingsSearchKeywordsHapticsLikes.
  ///
  /// In en, this message translates to:
  /// **'vibrate vibration like heart alert'**
  String get settingsSearchKeywordsHapticsLikes;

  /// Space-separated filler words Settings search ignores in a query of two or more words ("how do I change the theme" searches "theme"). A query made only of these words matches nothing. Each language supplies its own list; the matcher stems English only.
  ///
  /// In en, this message translates to:
  /// **'a an the i me my we you your it its is are was were be been am do does did can could should would will to of in on at for from with by and or but not no so as if than then too very just also how what why when where which who this that these those there here into onto off up over again please want need get got let make turn set change stop using use between about after before while each other all any some more less song songs'**
  String get settingsSearchStopWords;

  /// Groups of related words for Settings search, groups separated by | and words by spaces. A query word also matches settings that mention any other word of its group, ranked below a direct match.
  ///
  /// In en, this message translates to:
  /// **'volume loud quiet loudness louder quieter|battery power background|data mobile cellular wifi|dark night oled black|text font size bigger larger smaller|offline download downloads cached'**
  String get settingsSearchConcepts;

  /// No description provided for @settingsSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search settings'**
  String get settingsSearchHint;

  /// No description provided for @settingsSearchNoResultsTitle.
  ///
  /// In en, this message translates to:
  /// **'Nothing Matches “{query}”'**
  String settingsSearchNoResultsTitle(String query);

  /// No description provided for @settingsSearchNoResultsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Try describing what you want to change.'**
  String get settingsSearchNoResultsSubtitle;

  /// No description provided for @settingsSearchTryTitle.
  ///
  /// In en, this message translates to:
  /// **'Try Searching For'**
  String get settingsSearchTryTitle;

  /// The six chips of the empty Settings search, separated by |. Each is a phrase that finds a setting; a tap fills the field.
  ///
  /// In en, this message translates to:
  /// **'Make Songs Louder|Save Mobile Data|Dark Mode|Free Up Space|Fade Between Songs|Stop Volume Jumps'**
  String get settingsSearchSuggestions;

  /// The two chips under a Settings search with no match, separated by |.
  ///
  /// In en, this message translates to:
  /// **'Dark Mode|Album Colors'**
  String get settingsSearchNoneSuggestions;

  /// No description provided for @settingsSearchResultCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 setting} other{{count} settings}}'**
  String settingsSearchResultCount(int count);

  /// No description provided for @settingsSearchMatched.
  ///
  /// In en, this message translates to:
  /// **'Matched “{words}”'**
  String settingsSearchMatched(String words);

  /// No description provided for @settingsSearchValueOn.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get settingsSearchValueOn;

  /// No description provided for @settingsSearchValueOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get settingsSearchValueOff;

  /// No description provided for @settingsSearchOpensHint.
  ///
  /// In en, this message translates to:
  /// **'Opens a list'**
  String get settingsSearchOpensHint;

  /// No description provided for @settingsUnavailableItemsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 item waiting for review} other{{count} items waiting for review}}'**
  String settingsUnavailableItemsSubtitle(int count);

  /// No description provided for @settingsRunQuickCustomizationTitle.
  ///
  /// In en, this message translates to:
  /// **'Run Quick Customization'**
  String get settingsRunQuickCustomizationTitle;

  /// No description provided for @settingsRunQuickCustomizationSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Review your listening and appearance preferences.'**
  String get settingsRunQuickCustomizationSubtitle;

  /// No description provided for @desktopSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Desktop'**
  String get desktopSettingsTitle;

  /// No description provided for @desktopSettingsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Window, navigation and keyboard shortcuts.'**
  String get desktopSettingsSubtitle;

  /// No description provided for @desktopSettingsWindowSection.
  ///
  /// In en, this message translates to:
  /// **'Window'**
  String get desktopSettingsWindowSection;

  /// No description provided for @desktopSettingsKeyboardSection.
  ///
  /// In en, this message translates to:
  /// **'Keyboard'**
  String get desktopSettingsKeyboardSection;

  /// No description provided for @settingsDesktopShortcutsTitle.
  ///
  /// In en, this message translates to:
  /// **'Keyboard Shortcuts'**
  String get settingsDesktopShortcutsTitle;

  /// No description provided for @settingsDesktopShortcutsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Customize desktop key bindings'**
  String get settingsDesktopShortcutsSubtitle;

  /// No description provided for @desktopShortcutsReset.
  ///
  /// In en, this message translates to:
  /// **'Reset to Defaults'**
  String get desktopShortcutsReset;

  /// No description provided for @desktopShortcutsResetConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset Shortcuts?'**
  String get desktopShortcutsResetConfirmTitle;

  /// No description provided for @desktopShortcutsResetConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'Every shortcut goes back to its default key.'**
  String get desktopShortcutsResetConfirmMessage;

  /// No description provided for @desktopShortcutsCustomizable.
  ///
  /// In en, this message translates to:
  /// **'Customizable'**
  String get desktopShortcutsCustomizable;

  /// No description provided for @desktopShortcutsBuiltIn.
  ///
  /// In en, this message translates to:
  /// **'Built-In'**
  String get desktopShortcutsBuiltIn;

  /// No description provided for @desktopShortcutsCaptureSaved.
  ///
  /// In en, this message translates to:
  /// **'Enter to save · Backspace to clear · Esc to cancel'**
  String get desktopShortcutsCaptureSaved;

  /// No description provided for @desktopShortcutsCapturePrompt.
  ///
  /// In en, this message translates to:
  /// **'Hold modifiers then press a key (e.g. Ctrl+Shift+F)'**
  String get desktopShortcutsCapturePrompt;

  /// No description provided for @desktopShortcutsWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for new input…'**
  String get desktopShortcutsWaiting;

  /// No description provided for @desktopShortcutsNotSet.
  ///
  /// In en, this message translates to:
  /// **'Not Set'**
  String get desktopShortcutsNotSet;

  /// No description provided for @desktopShortcutsQuickSearchTitle.
  ///
  /// In en, this message translates to:
  /// **'Quick Search'**
  String get desktopShortcutsQuickSearchTitle;

  /// No description provided for @desktopShortcutsQuickSearchDescription.
  ///
  /// In en, this message translates to:
  /// **'Open the quick-search overlay'**
  String get desktopShortcutsQuickSearchDescription;

  /// No description provided for @desktopShortcutsFocusSearchTitle.
  ///
  /// In en, this message translates to:
  /// **'Focus Search'**
  String get desktopShortcutsFocusSearchTitle;

  /// No description provided for @desktopShortcutsFocusSearchDescription.
  ///
  /// In en, this message translates to:
  /// **'Navigate to search and focus the input'**
  String get desktopShortcutsFocusSearchDescription;

  /// No description provided for @desktopShortcutsToggleQueueTitle.
  ///
  /// In en, this message translates to:
  /// **'Toggle Queue'**
  String get desktopShortcutsToggleQueueTitle;

  /// No description provided for @desktopShortcutsToggleQueueDescription.
  ///
  /// In en, this message translates to:
  /// **'Show or hide the playback queue'**
  String get desktopShortcutsToggleQueueDescription;

  /// No description provided for @desktopShortcutsGoHomeTitle.
  ///
  /// In en, this message translates to:
  /// **'Go to Home'**
  String get desktopShortcutsGoHomeTitle;

  /// No description provided for @desktopShortcutsGoHomeDescription.
  ///
  /// In en, this message translates to:
  /// **'Navigate to the home screen'**
  String get desktopShortcutsGoHomeDescription;

  /// No description provided for @desktopShortcutsGoLibraryTitle.
  ///
  /// In en, this message translates to:
  /// **'Go to Library'**
  String get desktopShortcutsGoLibraryTitle;

  /// No description provided for @desktopShortcutsGoLibraryDescription.
  ///
  /// In en, this message translates to:
  /// **'Navigate to the library'**
  String get desktopShortcutsGoLibraryDescription;

  /// No description provided for @desktopShortcutsGoSearchTitle.
  ///
  /// In en, this message translates to:
  /// **'Go to Search'**
  String get desktopShortcutsGoSearchTitle;

  /// No description provided for @desktopShortcutsGoSearchDescription.
  ///
  /// In en, this message translates to:
  /// **'Navigate to search'**
  String get desktopShortcutsGoSearchDescription;

  /// No description provided for @desktopShortcutsGoSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Go to Settings'**
  String get desktopShortcutsGoSettingsTitle;

  /// No description provided for @desktopShortcutsGoSettingsDescription.
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get desktopShortcutsGoSettingsDescription;

  /// No description provided for @desktopShortcutsToggleNowPlayingTitle.
  ///
  /// In en, this message translates to:
  /// **'Close Overlay'**
  String get desktopShortcutsToggleNowPlayingTitle;

  /// No description provided for @desktopShortcutsToggleNowPlayingDescription.
  ///
  /// In en, this message translates to:
  /// **'Close the top-most panel, overlay or dialog'**
  String get desktopShortcutsToggleNowPlayingDescription;

  /// No description provided for @desktopShortcutsPlayPauseTitle.
  ///
  /// In en, this message translates to:
  /// **'Play / Pause'**
  String get desktopShortcutsPlayPauseTitle;

  /// No description provided for @desktopShortcutsTogglePlaybackDescription.
  ///
  /// In en, this message translates to:
  /// **'Toggle playback'**
  String get desktopShortcutsTogglePlaybackDescription;

  /// No description provided for @desktopShortcutsNextTrackTitle.
  ///
  /// In en, this message translates to:
  /// **'Next Track'**
  String get desktopShortcutsNextTrackTitle;

  /// No description provided for @desktopShortcutsNextTrackDescription.
  ///
  /// In en, this message translates to:
  /// **'Skip to next track'**
  String get desktopShortcutsNextTrackDescription;

  /// No description provided for @desktopShortcutsPreviousTrackTitle.
  ///
  /// In en, this message translates to:
  /// **'Previous Track'**
  String get desktopShortcutsPreviousTrackTitle;

  /// No description provided for @desktopShortcutsPreviousTrackDescription.
  ///
  /// In en, this message translates to:
  /// **'Skip to previous track'**
  String get desktopShortcutsPreviousTrackDescription;

  /// No description provided for @desktopShortcutsRefreshLibraryTitle.
  ///
  /// In en, this message translates to:
  /// **'Refresh Library'**
  String get desktopShortcutsRefreshLibraryTitle;

  /// No description provided for @desktopShortcutsRefreshLibraryDescription.
  ///
  /// In en, this message translates to:
  /// **'Sync new changes to the library'**
  String get desktopShortcutsRefreshLibraryDescription;

  /// No description provided for @desktopShortcutsForceRescanTitle.
  ///
  /// In en, this message translates to:
  /// **'Force Full Rescan'**
  String get desktopShortcutsForceRescanTitle;

  /// No description provided for @desktopShortcutsForceRescanDescription.
  ///
  /// In en, this message translates to:
  /// **'Force a complete rescan of all library files'**
  String get desktopShortcutsForceRescanDescription;

  /// No description provided for @desktopShortcutsSpeedUpTitle.
  ///
  /// In en, this message translates to:
  /// **'Increase Playback Speed'**
  String get desktopShortcutsSpeedUpTitle;

  /// No description provided for @desktopShortcutsSpeedUpDescription.
  ///
  /// In en, this message translates to:
  /// **'Speed up playback by 0.10×'**
  String get desktopShortcutsSpeedUpDescription;

  /// No description provided for @desktopShortcutsSpeedDownTitle.
  ///
  /// In en, this message translates to:
  /// **'Decrease Playback Speed'**
  String get desktopShortcutsSpeedDownTitle;

  /// No description provided for @desktopShortcutsSpeedDownDescription.
  ///
  /// In en, this message translates to:
  /// **'Slow down playback by 0.10×'**
  String get desktopShortcutsSpeedDownDescription;

  /// No description provided for @desktopShortcutsSpeedResetTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset Playback Speed'**
  String get desktopShortcutsSpeedResetTitle;

  /// No description provided for @desktopShortcutsSpeedResetDescription.
  ///
  /// In en, this message translates to:
  /// **'Return playback to 1.00× speed'**
  String get desktopShortcutsSpeedResetDescription;

  /// No description provided for @desktopShortcutsSpace.
  ///
  /// In en, this message translates to:
  /// **'Space'**
  String get desktopShortcutsSpace;

  /// No description provided for @desktopShortcutsPreviousBindingMac.
  ///
  /// In en, this message translates to:
  /// **'← or Option+,'**
  String get desktopShortcutsPreviousBindingMac;

  /// No description provided for @desktopShortcutsPreviousBinding.
  ///
  /// In en, this message translates to:
  /// **'← or Alt+'**
  String get desktopShortcutsPreviousBinding;

  /// No description provided for @desktopShortcutsNextBindingMac.
  ///
  /// In en, this message translates to:
  /// **'→ or Option+.'**
  String get desktopShortcutsNextBindingMac;

  /// No description provided for @desktopShortcutsNextBinding.
  ///
  /// In en, this message translates to:
  /// **'→ or Alt+.'**
  String get desktopShortcutsNextBinding;

  /// No description provided for @desktopShortcutsDismissOverlayTitle.
  ///
  /// In en, this message translates to:
  /// **'Dismiss Overlay'**
  String get desktopShortcutsDismissOverlayTitle;

  /// No description provided for @desktopShortcutsDismissOverlayDescription.
  ///
  /// In en, this message translates to:
  /// **'Close the topmost overlay or dialog'**
  String get desktopShortcutsDismissOverlayDescription;

  /// No description provided for @desktopShortcutsEscape.
  ///
  /// In en, this message translates to:
  /// **'Esc'**
  String get desktopShortcutsEscape;

  /// No description provided for @settingsDesktopWorkspaceSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Desktop workspace controls and app preferences'**
  String get settingsDesktopWorkspaceSubtitle;

  /// No description provided for @privacyAccountsTitle.
  ///
  /// In en, this message translates to:
  /// **'Accounts and Credentials'**
  String get privacyAccountsTitle;

  /// No description provided for @privacyAccountsBody.
  ///
  /// In en, this message translates to:
  /// **'Navis connects directly to the Subsonic or OpenSubsonic servers you configure. Server addresses and usernames are stored in the app database. Your server password and ListenBrainz token are stored in the platform\'s secure credential store when available. A Last.fm API key you enter yourself is stored in the app database.'**
  String get privacyAccountsBody;

  /// No description provided for @privacyScrobblingTitle.
  ///
  /// In en, this message translates to:
  /// **'External Scrobbling'**
  String get privacyScrobblingTitle;

  /// No description provided for @privacyScrobblingBody.
  ///
  /// In en, this message translates to:
  /// **'With a validated ListenBrainz token, Navis sends listening activity for played tracks to ListenBrainz while Scrobbling is on. This can include track title, artist, album, duration, play time and now-playing status. While Likes is on, songs you like are sent as loved. Your ListenBrainz token stays on your device.'**
  String get privacyScrobblingBody;

  /// No description provided for @privacyDownloadsTitle.
  ///
  /// In en, this message translates to:
  /// **'Downloads and Cache'**
  String get privacyDownloadsTitle;

  /// No description provided for @privacyDownloadsBody.
  ///
  /// In en, this message translates to:
  /// **'Offline downloads, playback cache, artwork, lyrics, and library metadata are stored on your device so playback and browsing can work without repeatedly fetching the same data. You can clear cache data from Settings.'**
  String get privacyDownloadsBody;

  /// No description provided for @privacyDiagnosticsTitle.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get privacyDiagnosticsTitle;

  /// No description provided for @privacyDiagnosticsBody.
  ///
  /// In en, this message translates to:
  /// **'Navis avoids logging raw credentials and redacts sensitive authentication values from diagnostics. Network errors may still include service names or non-secret request context needed to troubleshoot failures. Startup details stay on this device until you copy them. Recent warnings and errors stay in memory on this device until you save them.'**
  String get privacyDiagnosticsBody;

  /// No description provided for @privacySummary.
  ///
  /// In en, this message translates to:
  /// **'Navis does not operate a central account service for your music library. Data is exchanged with your servers and with the online services you leave on in Settings › Integrations.'**
  String get privacySummary;

  /// Link at the end of the in-app Privacy page that opens the full policy on the Navis website.
  ///
  /// In en, this message translates to:
  /// **'Full Privacy Policy'**
  String get privacyReadFullPolicy;

  /// No description provided for @syncSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Sync Settings'**
  String get syncSettingsTitle;

  /// No description provided for @syncSettingsNeverSynced.
  ///
  /// In en, this message translates to:
  /// **'Never synced'**
  String get syncSettingsNeverSynced;

  /// No description provided for @syncSettingsAutomaticSection.
  ///
  /// In en, this message translates to:
  /// **'Automatic Sync'**
  String get syncSettingsAutomaticSection;

  /// No description provided for @syncSettingsLibrarySection.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get syncSettingsLibrarySection;

  /// No description provided for @syncSettingsDetailsTitle.
  ///
  /// In en, this message translates to:
  /// **'Sync details'**
  String get syncSettingsDetailsTitle;

  /// No description provided for @syncSettingsReviewAction.
  ///
  /// In en, this message translates to:
  /// **'Review'**
  String get syncSettingsReviewAction;

  /// No description provided for @syncSettingsHeroLastChecked.
  ///
  /// In en, this message translates to:
  /// **'Last checked {when}'**
  String syncSettingsHeroLastChecked(Object when);

  /// No description provided for @syncSettingsHeroNeverChecked.
  ///
  /// In en, this message translates to:
  /// **'Not checked yet'**
  String get syncSettingsHeroNeverChecked;

  /// No description provided for @syncSettingsHeroNextCheck.
  ///
  /// In en, this message translates to:
  /// **'Next check {when}'**
  String syncSettingsHeroNextCheck(Object when);

  /// No description provided for @syncSettingsHeroManualOnly.
  ///
  /// In en, this message translates to:
  /// **'Manual checks only'**
  String get syncSettingsHeroManualOnly;

  /// No description provided for @syncSettingsStatusIdle.
  ///
  /// In en, this message translates to:
  /// **'Idle'**
  String get syncSettingsStatusIdle;

  /// No description provided for @syncSettingsStatusSucceeded.
  ///
  /// In en, this message translates to:
  /// **'Last sync succeeded'**
  String get syncSettingsStatusSucceeded;

  /// No description provided for @syncSettingsStatusPartial.
  ///
  /// In en, this message translates to:
  /// **'Sync paused with work remaining'**
  String get syncSettingsStatusPartial;

  /// No description provided for @syncSettingsStatusDeferred.
  ///
  /// In en, this message translates to:
  /// **'Sync deferred'**
  String get syncSettingsStatusDeferred;

  /// No description provided for @syncSettingsStatusCancelled.
  ///
  /// In en, this message translates to:
  /// **'Sync cancelled; work saved'**
  String get syncSettingsStatusCancelled;

  /// No description provided for @syncSettingsStatusFailed.
  ///
  /// In en, this message translates to:
  /// **'Last sync failed'**
  String get syncSettingsStatusFailed;

  /// No description provided for @syncSettingsFailureDescription.
  ///
  /// In en, this message translates to:
  /// **'Could not refresh your library. Check your connection and try again.'**
  String get syncSettingsFailureDescription;

  /// No description provided for @syncSettingsPlanLabel.
  ///
  /// In en, this message translates to:
  /// **'Sync Plan'**
  String get syncSettingsPlanLabel;

  /// No description provided for @syncSettingsPendingWorkLabel.
  ///
  /// In en, this message translates to:
  /// **'Pending Work'**
  String get syncSettingsPendingWorkLabel;

  /// No description provided for @syncSettingsPendingWorkValue.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 task pending} other{{count} tasks pending}}'**
  String syncSettingsPendingWorkValue(int count);

  /// No description provided for @syncSettingsCatalogUpdateLabel.
  ///
  /// In en, this message translates to:
  /// **'Catalog Update'**
  String get syncSettingsCatalogUpdateLabel;

  /// No description provided for @syncSettingsCatalogUpdateValue.
  ///
  /// In en, this message translates to:
  /// **'{milliseconds} ms'**
  String syncSettingsCatalogUpdateValue(Object milliseconds);

  /// No description provided for @syncSettingsLastRunLabel.
  ///
  /// In en, this message translates to:
  /// **'Last Run'**
  String get syncSettingsLastRunLabel;

  /// No description provided for @syncSettingsLastRunValue.
  ///
  /// In en, this message translates to:
  /// **'{requests, plural, =1{1 request} other{{requests} requests}} • {bytes}'**
  String syncSettingsLastRunValue(int requests, String bytes);

  /// No description provided for @syncSettingsNextAutomaticCheckScheduling.
  ///
  /// In en, this message translates to:
  /// **'Scheduling…'**
  String get syncSettingsNextAutomaticCheckScheduling;

  /// No description provided for @syncSettingsNextRetryLabel.
  ///
  /// In en, this message translates to:
  /// **'Automatic Retry After Failure'**
  String get syncSettingsNextRetryLabel;

  /// No description provided for @syncSettingsLastCatalogUpdateLabel.
  ///
  /// In en, this message translates to:
  /// **'Last Catalog Update'**
  String get syncSettingsLastCatalogUpdateLabel;

  /// No description provided for @syncSettingsLastAuxiliaryUpdateLabel.
  ///
  /// In en, this message translates to:
  /// **'Starred and Playlist Headers'**
  String get syncSettingsLastAuxiliaryUpdateLabel;

  /// No description provided for @syncSettingsLastLibraryChangeLabel.
  ///
  /// In en, this message translates to:
  /// **'Last Library Change'**
  String get syncSettingsLastLibraryChangeLabel;

  /// No description provided for @syncSettingsAndroidBackgroundTitle.
  ///
  /// In en, this message translates to:
  /// **'Android Background Sync'**
  String get syncSettingsAndroidBackgroundTitle;

  /// No description provided for @syncSettingsAndroidBackgroundDisabled.
  ///
  /// In en, this message translates to:
  /// **'Foreground checks remain available. Android background scheduling is disabled for this app build while its reliability certification is incomplete.'**
  String get syncSettingsAndroidBackgroundDisabled;

  /// No description provided for @syncSettingsAndroidBackgroundManual.
  ///
  /// In en, this message translates to:
  /// **'Manual-only sync has no Android background schedule.'**
  String get syncSettingsAndroidBackgroundManual;

  /// No description provided for @syncSettingsAndroidBackgroundCadence.
  ///
  /// In en, this message translates to:
  /// **'Requested cadence: every {minutes} minutes. Android may delay runs to meet system conditions.'**
  String syncSettingsAndroidBackgroundCadence(Object minutes);

  /// No description provided for @syncSettingsAndroidBackgroundLastAttempt.
  ///
  /// In en, this message translates to:
  /// **'Last Android Attempt'**
  String get syncSettingsAndroidBackgroundLastAttempt;

  /// No description provided for @syncSettingsAndroidBackgroundNoAttempt.
  ///
  /// In en, this message translates to:
  /// **'No Android attempt recorded yet.'**
  String get syncSettingsAndroidBackgroundNoAttempt;

  /// No description provided for @syncSettingsAndroidBackgroundWaitingUnmetered.
  ///
  /// In en, this message translates to:
  /// **'Waiting for an unmetered network.'**
  String get syncSettingsAndroidBackgroundWaitingUnmetered;

  /// No description provided for @syncSettingsAndroidBackgroundDeferredSetup.
  ///
  /// In en, this message translates to:
  /// **'waiting for first setup'**
  String get syncSettingsAndroidBackgroundDeferredSetup;

  /// No description provided for @syncSettingsAndroidBackgroundOutcome.
  ///
  /// In en, this message translates to:
  /// **'Outcome: {outcome}'**
  String syncSettingsAndroidBackgroundOutcome(Object outcome);

  /// No description provided for @syncSettingsCatalogPromotionRemovalSummary.
  ///
  /// In en, this message translates to:
  /// **'The last library update removed {artists, plural, =1{1 artist} other{{artists} artists}}, {albums, plural, =1{1 album} other{{albums} albums}} and {songs, plural, =1{1 song} other{{songs} songs}}.'**
  String syncSettingsCatalogPromotionRemovalSummary(
    int artists,
    int albums,
    int songs,
  );

  /// No description provided for @syncSettingsStarredReconciliationRemovalSummary.
  ///
  /// In en, this message translates to:
  /// **'Removed from Liked after the server confirmed the change: {artists, plural, =1{1 artist} other{{artists} artists}}, {albums, plural, =1{1 album} other{{albums} albums}} and {songs, plural, =1{1 song} other{{songs} songs}}.'**
  String syncSettingsStarredReconciliationRemovalSummary(
    int artists,
    int albums,
    int songs,
  );

  /// No description provided for @syncSettingsDegradation.
  ///
  /// In en, this message translates to:
  /// **'Degraded domain: {category}'**
  String syncSettingsDegradation(Object category);

  /// No description provided for @syncSettingsStrategy.
  ///
  /// In en, this message translates to:
  /// **'Strategy: {strategy} — {reason}'**
  String syncSettingsStrategy(Object strategy, Object reason);

  /// No description provided for @syncSettingsPendingWork.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 resumable task pending} other{{count} resumable tasks pending}}'**
  String syncSettingsPendingWork(int count);

  /// Sync settings status line shown between syncs while some albums still lack their track lists.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 album\'s track list hasn\'t been fetched yet. It loads when you open it or during the next check.} other{{count} albums\' track lists haven\'t been fetched yet. They load when you open them or during upcoming checks.}}'**
  String syncSettingsPendingAlbumDetails(int count);

  /// Sync settings status line shown between syncs when every album still lacking its track list was rejected because the server returned incomplete album details.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 album\'s track list couldn\'t be loaded because the server\'s details for it are incomplete, such as a song count that doesn\'t match its songs. A server rescan usually fixes this.} other{{count} albums\' track lists couldn\'t be loaded because the server\'s details for them are incomplete, such as a song count that doesn\'t match their songs. A server rescan usually fixes this.}}'**
  String syncSettingsIncompleteAlbumDetails(int count);

  /// No description provided for @syncSettingsCandidate.
  ///
  /// In en, this message translates to:
  /// **'Prepared library update: {status}'**
  String syncSettingsCandidate(String status);

  /// No description provided for @syncSettingsCarriedForward.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 unavailable album kept from the previous catalog} other{{count} unavailable albums kept from the previous catalog}}'**
  String syncSettingsCarriedForward(int count);

  /// No description provided for @syncSettingsApplyDuration.
  ///
  /// In en, this message translates to:
  /// **'Catalog applied in {milliseconds} ms'**
  String syncSettingsApplyDuration(Object milliseconds);

  /// No description provided for @syncSettingsUsage.
  ///
  /// In en, this message translates to:
  /// **'Last run: {requests, plural, =1{1 request} other{{requests} requests}} • {bytes}'**
  String syncSettingsUsage(int requests, String bytes);

  /// No description provided for @syncSettingsSyncLibraryNow.
  ///
  /// In en, this message translates to:
  /// **'Sync Library Now'**
  String get syncSettingsSyncLibraryNow;

  /// No description provided for @syncSettingsFreshnessCurrent.
  ///
  /// In en, this message translates to:
  /// **'Current'**
  String get syncSettingsFreshnessCurrent;

  /// No description provided for @syncSettingsFreshnessPending.
  ///
  /// In en, this message translates to:
  /// **'Verification Pending'**
  String get syncSettingsFreshnessPending;

  /// No description provided for @syncSettingsFreshnessRepair.
  ///
  /// In en, this message translates to:
  /// **'Repair Recommended'**
  String get syncSettingsFreshnessRepair;

  /// No description provided for @syncSettingsRemainingVerification.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 artist remains to verify} other{{count} artists remain to verify}}'**
  String syncSettingsRemainingVerification(int count);

  /// No description provided for @syncSettingsIdentitySummary.
  ///
  /// In en, this message translates to:
  /// **'{canonicalized, plural, =1{1 cached song canonicalized} other{{canonicalized} cached songs canonicalized}}; {ambiguous, plural, =1{1 ambiguous match retained} other{{ambiguous} ambiguous matches retained}}'**
  String syncSettingsIdentitySummary(int canonicalized, int ambiguous);

  /// No description provided for @syncSettingsIntervalLabel.
  ///
  /// In en, this message translates to:
  /// **'Auto-Sync Interval'**
  String get syncSettingsIntervalLabel;

  /// No description provided for @syncSettingsIntervalManual.
  ///
  /// In en, this message translates to:
  /// **'Manual Only'**
  String get syncSettingsIntervalManual;

  /// No description provided for @syncSettingsIntervalMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes, plural, =1{Every minute} other{Every {minutes} minutes}}'**
  String syncSettingsIntervalMinutes(int minutes);

  /// No description provided for @syncSettingsIntervalHours.
  ///
  /// In en, this message translates to:
  /// **'{hours, plural, =1{Every hour} other{Every {hours} hours}}'**
  String syncSettingsIntervalHours(int hours);

  /// No description provided for @syncSettingsIntervalDescription.
  ///
  /// In en, this message translates to:
  /// **'How often the library syncs automatically in the background.'**
  String get syncSettingsIntervalDescription;

  /// No description provided for @syncSettingsBackgroundUnmeteredOnlyLabel.
  ///
  /// In en, this message translates to:
  /// **'Background Sync Only on Unmetered Networks'**
  String get syncSettingsBackgroundUnmeteredOnlyLabel;

  /// No description provided for @syncSettingsBackgroundUnmeteredOnlyDescription.
  ///
  /// In en, this message translates to:
  /// **'On mobile or metered Wi-Fi, Navis checks for updates with a single lightweight request and waits for unmetered data before downloading catalog changes.'**
  String get syncSettingsBackgroundUnmeteredOnlyDescription;

  /// No description provided for @syncSettingsUpdatesAvailable.
  ///
  /// In en, this message translates to:
  /// **'Library updates are available and waiting for an unmetered connection.'**
  String get syncSettingsUpdatesAvailable;

  /// No description provided for @syncSettingsUpdatesAvailableMetered.
  ///
  /// In en, this message translates to:
  /// **'Library updates are available. Use mobile data now or wait for unmetered Wi-Fi.'**
  String get syncSettingsUpdatesAvailableMetered;

  /// No description provided for @syncSettingsSyncUsingMobileData.
  ///
  /// In en, this message translates to:
  /// **'Sync Using Mobile Data'**
  String get syncSettingsSyncUsingMobileData;

  /// No description provided for @syncSettingsRepairLibraryMetadata.
  ///
  /// In en, this message translates to:
  /// **'Repair Library'**
  String get syncSettingsRepairLibraryMetadata;

  /// No description provided for @syncSettingsRepairLibraryMetadataDescription.
  ///
  /// In en, this message translates to:
  /// **'Reconcile your local library with the server. Keeps downloads, streaming cache, and artwork.'**
  String get syncSettingsRepairLibraryMetadataDescription;

  /// No description provided for @syncSettingsRepairLibraryMetadataRunning.
  ///
  /// In en, this message translates to:
  /// **'Repairing library...'**
  String get syncSettingsRepairLibraryMetadataRunning;

  /// No description provided for @syncSettingsRepairDeletionConfirmationPending.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 item the server no longer has is waiting for your confirmation before Navis removes it from the local library.} other{{count} items the server no longer has are waiting for your confirmation before Navis removes them from the local library.}}'**
  String syncSettingsRepairDeletionConfirmationPending(int count);

  /// No description provided for @syncSettingsRepairDeletionConfirmationTitle.
  ///
  /// In en, this message translates to:
  /// **'Confirm Library Repair'**
  String get syncSettingsRepairDeletionConfirmationTitle;

  /// No description provided for @syncSettingsRepairDeletionConfirmationBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{The server no longer reports 1 item. Applying this repair will remove it from Navis\'s local library.} other{The server no longer reports {count} items. Applying this repair will remove them from Navis\'s local library.}} Downloads and cached audio are kept.'**
  String syncSettingsRepairDeletionConfirmationBody(int count);

  /// No description provided for @syncSettingsRepairDeletionConfirmationAction.
  ///
  /// In en, this message translates to:
  /// **'Apply Library Repair'**
  String get syncSettingsRepairDeletionConfirmationAction;

  /// No description provided for @syncSettingsRepairDiscardCandidate.
  ///
  /// In en, this message translates to:
  /// **'Discard Repair Candidate'**
  String get syncSettingsRepairDiscardCandidate;

  /// No description provided for @syncSettingsRepairDiscardCandidateTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard Pending Library Repair?'**
  String get syncSettingsRepairDiscardCandidateTitle;

  /// No description provided for @syncSettingsRepairDiscardCandidateBody.
  ///
  /// In en, this message translates to:
  /// **'This removes the uncommitted repair candidate and its deletion confirmation. Your current local library, downloads, and cached audio stay unchanged.'**
  String get syncSettingsRepairDiscardCandidateBody;

  /// No description provided for @syncSettingsRepairDiscardCandidateBusy.
  ///
  /// In en, this message translates to:
  /// **'The repair candidate could not be discarded. It may have changed or a sync may be running.'**
  String get syncSettingsRepairDiscardCandidateBusy;

  /// No description provided for @syncSettingsRepairMeteredConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Repair Library on Mobile Data?'**
  String get syncSettingsRepairMeteredConfirmTitle;

  /// No description provided for @syncSettingsRepairMeteredConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'Repairing your library can download a large amount of metadata over your current connection.'**
  String get syncSettingsRepairMeteredConfirmBody;

  /// No description provided for @syncSettingsRepairMeteredConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Repair on Mobile Data'**
  String get syncSettingsRepairMeteredConfirmAction;

  /// No description provided for @cacheSettingsResetLibraryCache.
  ///
  /// In en, this message translates to:
  /// **'Reset Caches & Rebuild Library'**
  String get cacheSettingsResetLibraryCache;

  /// No description provided for @cacheSettingsResetLibraryCacheDescription.
  ///
  /// In en, this message translates to:
  /// **'Clear local streaming and artwork caches plus library metadata, then rebuild from the server. Downloaded music is kept.'**
  String get cacheSettingsResetLibraryCacheDescription;

  /// No description provided for @cacheSettingsResetLibraryCacheConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset Caches & Rebuild Library?'**
  String get cacheSettingsResetLibraryCacheConfirmTitle;

  /// No description provided for @cacheSettingsResetLibraryCacheConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes your streaming cache, cover art cache, and local library metadata. Downloaded music will be kept. Navis will then rebuild your library from the server.'**
  String get cacheSettingsResetLibraryCacheConfirmBody;

  /// No description provided for @cacheSettingsResetLibraryCacheConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Reset Caches & Rebuild'**
  String get cacheSettingsResetLibraryCacheConfirmAction;

  /// No description provided for @cacheSettingsResetLibraryCacheMeteredConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Rebuild Library on Mobile Data?'**
  String get cacheSettingsResetLibraryCacheMeteredConfirmTitle;

  /// No description provided for @cacheSettingsResetLibraryCacheMeteredConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'Rebuilding your library can download a large amount of metadata over your current connection.'**
  String get cacheSettingsResetLibraryCacheMeteredConfirmBody;

  /// No description provided for @cacheSettingsResetLibraryCacheMeteredConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Rebuild on Mobile Data'**
  String get cacheSettingsResetLibraryCacheMeteredConfirmAction;

  /// No description provided for @playbackSettingsLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Playback Settings'**
  String get playbackSettingsLoadError;

  /// No description provided for @playbackSettingsSoundSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Sound'**
  String get playbackSettingsSoundSectionTitle;

  /// No description provided for @playbackSettingsWifiSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi Streaming'**
  String get playbackSettingsWifiSectionTitle;

  /// No description provided for @playbackSettingsWifiQualityLabel.
  ///
  /// In en, this message translates to:
  /// **'Max Bitrate'**
  String get playbackSettingsWifiQualityLabel;

  /// No description provided for @playbackSettingsWifiFormatLabel.
  ///
  /// In en, this message translates to:
  /// **'Preferred Format'**
  String get playbackSettingsWifiFormatLabel;

  /// No description provided for @playbackSettingsCellularSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Cellular Streaming'**
  String get playbackSettingsCellularSectionTitle;

  /// No description provided for @playbackSettingsCellularQualityLabel.
  ///
  /// In en, this message translates to:
  /// **'Max Bitrate'**
  String get playbackSettingsCellularQualityLabel;

  /// No description provided for @playbackSettingsCellularFormatLabel.
  ///
  /// In en, this message translates to:
  /// **'Preferred Format'**
  String get playbackSettingsCellularFormatLabel;

  /// No description provided for @playbackSettingsMeteredSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Metered Connection'**
  String get playbackSettingsMeteredSectionTitle;

  /// No description provided for @playbackSettingsCachedFirstTitle.
  ///
  /// In en, this message translates to:
  /// **'Play Cached Copies at Any Quality'**
  String get playbackSettingsCachedFirstTitle;

  /// No description provided for @playbackSettingsCachedFirstSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Use a song already cached on this device even if its quality differs from your streaming setting. Downloads always play from your device. On mobile data a cached copy is always preferred.'**
  String get playbackSettingsCachedFirstSubtitle;

  /// No description provided for @playbackSettingsCachedFirstMeteredSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Use a song already cached on this device even if its quality differs from your streaming setting. Downloads always play from your device. On a metered connection a cached copy is always preferred.'**
  String get playbackSettingsCachedFirstMeteredSubtitle;

  /// No description provided for @playbackSettingsScrobbleTitle.
  ///
  /// In en, this message translates to:
  /// **'Enable Scrobbling'**
  String get playbackSettingsScrobbleTitle;

  /// No description provided for @playbackSettingsScrobbleSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Report tracks you play to the server (now-playing and play counts). Disable to listen anonymously.'**
  String get playbackSettingsScrobbleSubtitle;

  /// No description provided for @playbackSettingsFastSeekingTitle.
  ///
  /// In en, this message translates to:
  /// **'Fast Seeking'**
  String get playbackSettingsFastSeekingTitle;

  /// No description provided for @playbackSettingsFastSeekingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Seeking ahead in a lossless song that is still downloading plays a high-quality compressed stream right away. Lossless returns on the next play.'**
  String get playbackSettingsFastSeekingSubtitle;

  /// No description provided for @playbackSettingsLyricWhileSeekingTitle.
  ///
  /// In en, this message translates to:
  /// **'Show Lyric Line While Seeking'**
  String get playbackSettingsLyricWhileSeekingTitle;

  /// No description provided for @playbackSettingsLyricWhileSeekingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Dragging the seek bar shows the lyric line at that position, when the song has synced lyrics.'**
  String get playbackSettingsLyricWhileSeekingSubtitle;

  /// No description provided for @playbackSettingsLyricFollowSeekingTitle.
  ///
  /// In en, this message translates to:
  /// **'Lyrics Follow Seeking'**
  String get playbackSettingsLyricFollowSeekingTitle;

  /// No description provided for @playbackSettingsLyricFollowSeekingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Dragging the seek bar moves synced lyrics on screen to that position.'**
  String get playbackSettingsLyricFollowSeekingSubtitle;

  /// No description provided for @playbackSettingsLargeSeekTimeTitle.
  ///
  /// In en, this message translates to:
  /// **'Large Seek Time'**
  String get playbackSettingsLargeSeekTimeTitle;

  /// No description provided for @playbackSettingsLargeSeekTimeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'With lyrics open, dragging the seek bar shows the time in place of the title.'**
  String get playbackSettingsLargeSeekTimeSubtitle;

  /// No description provided for @playbackSettingsPrefetchNextTitle.
  ///
  /// In en, this message translates to:
  /// **'Prefetch the next song on mobile data'**
  String get playbackSettingsPrefetchNextTitle;

  /// No description provided for @playbackSettingsPrefetchNextSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Download the next song ahead of time even on mobile data or a metered connection, so the song change is seamless.'**
  String get playbackSettingsPrefetchNextSubtitle;

  /// No description provided for @playbackSettingsPrefetchNextMeteredTitle.
  ///
  /// In en, this message translates to:
  /// **'Prefetch the next song on a metered connection'**
  String get playbackSettingsPrefetchNextMeteredTitle;

  /// No description provided for @playbackSettingsPrefetchNextMeteredSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Download the next song ahead of time even on a metered connection, so the song change is seamless.'**
  String get playbackSettingsPrefetchNextMeteredSubtitle;

  /// No description provided for @playbackSettingsPrefetchNextOffTitle.
  ///
  /// In en, this message translates to:
  /// **'Turn off prefetching?'**
  String get playbackSettingsPrefetchNextOffTitle;

  /// No description provided for @playbackSettingsPrefetchNextOffMessage.
  ///
  /// In en, this message translates to:
  /// **'Playback will feel worse on mobile data: the next song starts slower, and seeking right after a song change may wait on the network.'**
  String get playbackSettingsPrefetchNextOffMessage;

  /// No description provided for @playbackSettingsPrefetchNextOffMeteredMessage.
  ///
  /// In en, this message translates to:
  /// **'Playback will feel worse on a metered connection: the next song starts slower, and seeking right after a song change may wait on the network.'**
  String get playbackSettingsPrefetchNextOffMeteredMessage;

  /// No description provided for @playbackSettingsPrefetchNextOffConfirm.
  ///
  /// In en, this message translates to:
  /// **'Turn off'**
  String get playbackSettingsPrefetchNextOffConfirm;

  /// No description provided for @playbackSettingsGaplessTitle.
  ///
  /// In en, this message translates to:
  /// **'Enable Gapless Playback'**
  String get playbackSettingsGaplessTitle;

  /// No description provided for @playbackSettingsGaplessSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Preload tracks to reduce gaps between songs.'**
  String get playbackSettingsGaplessSubtitle;

  /// No description provided for @playbackSettingsResetAction.
  ///
  /// In en, this message translates to:
  /// **'Reset Defaults'**
  String get playbackSettingsResetAction;

  /// No description provided for @playbackSettingsQualityOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original Quality'**
  String get playbackSettingsQualityOriginal;

  /// No description provided for @playbackSettingsQualityKbps.
  ///
  /// In en, this message translates to:
  /// **'{kbps} kbps'**
  String playbackSettingsQualityKbps(int kbps);

  /// No description provided for @playbackSettingsFormatOriginal.
  ///
  /// In en, this message translates to:
  /// **'Server Default'**
  String get playbackSettingsFormatOriginal;

  /// No description provided for @playbackSettingsSaveFailure.
  ///
  /// In en, this message translates to:
  /// **'Could not save playback settings. Try again.'**
  String get playbackSettingsSaveFailure;

  /// No description provided for @playbackSettingsResetFailure.
  ///
  /// In en, this message translates to:
  /// **'Could not reset playback settings. Try again.'**
  String get playbackSettingsResetFailure;

  /// No description provided for @playbackSettingsCrossfadeEnableTitle.
  ///
  /// In en, this message translates to:
  /// **'Enable Cross-Fade'**
  String get playbackSettingsCrossfadeEnableTitle;

  /// No description provided for @playbackSettingsCrossfadeEnableSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Smoothly blend the end of one track into the start of the next. On mobile data it only blends into downloaded or cached songs.'**
  String get playbackSettingsCrossfadeEnableSubtitle;

  /// No description provided for @playbackSettingsCrossfadeEnableMeteredSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Smoothly blend the end of one track into the start of the next. On a metered connection it only blends into downloaded or cached songs.'**
  String get playbackSettingsCrossfadeEnableMeteredSubtitle;

  /// No description provided for @playbackSettingsCrossfadeDurationLabel.
  ///
  /// In en, this message translates to:
  /// **'Duration: {seconds}s'**
  String playbackSettingsCrossfadeDurationLabel(int seconds);

  /// No description provided for @playbackSettingsCrossfadeTypeLabel.
  ///
  /// In en, this message translates to:
  /// **'Cross-Fade Mode'**
  String get playbackSettingsCrossfadeTypeLabel;

  /// No description provided for @playbackSettingsCrossfadeTypeNormal.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get playbackSettingsCrossfadeTypeNormal;

  /// No description provided for @playbackSettingsCrossfadeTypeNormalDescription.
  ///
  /// In en, this message translates to:
  /// **'Cross-fade between every track.'**
  String get playbackSettingsCrossfadeTypeNormalDescription;

  /// No description provided for @playbackSettingsCrossfadeTypeSmart.
  ///
  /// In en, this message translates to:
  /// **'Smart'**
  String get playbackSettingsCrossfadeTypeSmart;

  /// No description provided for @playbackSettingsCrossfadeTypeSmartDescription.
  ///
  /// In en, this message translates to:
  /// **'Only cross-fade between tracks from different albums.'**
  String get playbackSettingsCrossfadeTypeSmartDescription;

  /// No description provided for @playbackSettingsVolumeSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get playbackSettingsVolumeSectionTitle;

  /// No description provided for @playbackVolumeSemanticLabel.
  ///
  /// In en, this message translates to:
  /// **'Playback volume'**
  String get playbackVolumeSemanticLabel;

  /// No description provided for @playbackMuteTooltip.
  ///
  /// In en, this message translates to:
  /// **'Mute Playback'**
  String get playbackMuteTooltip;

  /// No description provided for @playbackUnmuteTooltip.
  ///
  /// In en, this message translates to:
  /// **'Unmute Playback'**
  String get playbackUnmuteTooltip;

  /// No description provided for @playbackSettingsReplayGainModeLabel.
  ///
  /// In en, this message translates to:
  /// **'ReplayGain Mode'**
  String get playbackSettingsReplayGainModeLabel;

  /// No description provided for @playbackSettingsReplayGainModeOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get playbackSettingsReplayGainModeOff;

  /// No description provided for @playbackSettingsReplayGainModeOffDescription.
  ///
  /// In en, this message translates to:
  /// **'No volume normalization applied.'**
  String get playbackSettingsReplayGainModeOffDescription;

  /// No description provided for @playbackSettingsReplayGainModeSmart.
  ///
  /// In en, this message translates to:
  /// **'Smart'**
  String get playbackSettingsReplayGainModeSmart;

  /// No description provided for @playbackSettingsReplayGainModeSmartDescription.
  ///
  /// In en, this message translates to:
  /// **'Uses album levels when songs from one album play in a row, and track levels otherwise.'**
  String get playbackSettingsReplayGainModeSmartDescription;

  /// No description provided for @playbackSettingsReplayGainModeTrack.
  ///
  /// In en, this message translates to:
  /// **'Track'**
  String get playbackSettingsReplayGainModeTrack;

  /// No description provided for @playbackSettingsReplayGainModeTrackDescription.
  ///
  /// In en, this message translates to:
  /// **'Every song is levelled on its own. Best for shuffle and playlists.'**
  String get playbackSettingsReplayGainModeTrackDescription;

  /// No description provided for @playbackSettingsReplayGainModeAlbum.
  ///
  /// In en, this message translates to:
  /// **'Album'**
  String get playbackSettingsReplayGainModeAlbum;

  /// No description provided for @playbackSettingsReplayGainModeAlbumDescription.
  ///
  /// In en, this message translates to:
  /// **'A whole album is levelled together, so its quiet and loud songs stay as the artist set them. Best for playing whole albums.'**
  String get playbackSettingsReplayGainModeAlbumDescription;

  /// No description provided for @playbackSettingsReplayGainIntro.
  ///
  /// In en, this message translates to:
  /// **'ReplayGain turns loud songs down so they all play at a similar volume. It never turns songs up, so overall volume may sound lower: turn the volume up to compensate.'**
  String get playbackSettingsReplayGainIntro;

  /// No description provided for @playbackSettingsReplayGainIntroBoost.
  ///
  /// In en, this message translates to:
  /// **'ReplayGain plays every song at a similar volume. It turns loud songs down, and turns quiet songs up only as far as their peak level allows without distortion. Loud goes further, using a limiter to keep peaks from clipping. Songs without ReplayGain data are never turned up.'**
  String get playbackSettingsReplayGainIntroBoost;

  /// No description provided for @playbackSettingsReplayGainIntroBoostNoLimiter.
  ///
  /// In en, this message translates to:
  /// **'ReplayGain plays every song at a similar volume. It turns loud songs down, and turns quiet songs up only as far as their peak level allows without distortion. Songs without ReplayGain data are never turned up.'**
  String get playbackSettingsReplayGainIntroBoostNoLimiter;

  /// No description provided for @playbackSettingsLoudnessLabel.
  ///
  /// In en, this message translates to:
  /// **'Loudness'**
  String get playbackSettingsLoudnessLabel;

  /// No description provided for @playbackSettingsLoudnessQuiet.
  ///
  /// In en, this message translates to:
  /// **'Quiet'**
  String get playbackSettingsLoudnessQuiet;

  /// No description provided for @playbackSettingsLoudnessQuietSubtitle.
  ///
  /// In en, this message translates to:
  /// **'−18 LUFS · ReplayGain reference level, most headroom'**
  String get playbackSettingsLoudnessQuietSubtitle;

  /// No description provided for @playbackSettingsLoudnessNormal.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get playbackSettingsLoudnessNormal;

  /// No description provided for @playbackSettingsLoudnessNormalSubtitle.
  ///
  /// In en, this message translates to:
  /// **'−14 LUFS · Like Spotify and YouTube\'s default level'**
  String get playbackSettingsLoudnessNormalSubtitle;

  /// No description provided for @playbackSettingsLoudnessLoud.
  ///
  /// In en, this message translates to:
  /// **'Loud'**
  String get playbackSettingsLoudnessLoud;

  /// No description provided for @playbackSettingsLoudnessLoudSubtitle.
  ///
  /// In en, this message translates to:
  /// **'−11 LUFS · A limiter keeps peaks from clipping'**
  String get playbackSettingsLoudnessLoudSubtitle;

  /// No description provided for @playbackSettingsLoudnessLoudSubtitleNoLimiter.
  ///
  /// In en, this message translates to:
  /// **'−11 LUFS · Raises songs as far as their peaks allow'**
  String get playbackSettingsLoudnessLoudSubtitleNoLimiter;

  /// No description provided for @playbackSettingsLoudnessLoudSubtitleNoBoost.
  ///
  /// In en, this message translates to:
  /// **'−11 LUFS'**
  String get playbackSettingsLoudnessLoudSubtitleNoBoost;

  /// No description provided for @playbackSettingsLoudnessCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get playbackSettingsLoudnessCustom;

  /// No description provided for @playbackSettingsLoudnessCustomSubtitle.
  ///
  /// In en, this message translates to:
  /// **'{lufs} LUFS · {offset} dB from the ReplayGain reference'**
  String playbackSettingsLoudnessCustomSubtitle(String lufs, String offset);

  /// No description provided for @playbackSettingsLoudnessNoBoost.
  ///
  /// In en, this message translates to:
  /// **'This device can only turn songs down, so louder presets reduce the turn-down.'**
  String get playbackSettingsLoudnessNoBoost;

  /// No description provided for @playbackSettingsReplayGainCoverage.
  ///
  /// In en, this message translates to:
  /// **'{percent}% of your {total, plural, =1{song has} other{songs have}} ReplayGain data ({withData} of {total}).'**
  String playbackSettingsReplayGainCoverage(
    int percent,
    int total,
    int withData,
  );

  /// No description provided for @playbackSettingsReplayGainCoverageRest.
  ///
  /// In en, this message translates to:
  /// **'{kind, select, automatic{The rest, and online songs, play at {level} dB (Automatic).} other{The rest, and online songs, play at {level} dB (fixed level).}}'**
  String playbackSettingsReplayGainCoverageRest(String kind, String level);

  /// No description provided for @playbackSettingsReplayGainCoverageOff.
  ///
  /// In en, this message translates to:
  /// **'ReplayGain is off.'**
  String get playbackSettingsReplayGainCoverageOff;

  /// No description provided for @playbackSettingsReplayGainCoverageTip.
  ///
  /// In en, this message translates to:
  /// **'Tag your files with rsgain or MusicBrainz Picard, then rescan your library, to cover the rest.'**
  String get playbackSettingsReplayGainCoverageTip;

  /// No description provided for @playbackSettingsReplayGainUntaggedLabel.
  ///
  /// In en, this message translates to:
  /// **'Untagged songs'**
  String get playbackSettingsReplayGainUntaggedLabel;

  /// No description provided for @playbackSettingsReplayGainUntaggedAutomatic.
  ///
  /// In en, this message translates to:
  /// **'Automatic ({level} dB)'**
  String playbackSettingsReplayGainUntaggedAutomatic(String level);

  /// No description provided for @playbackSettingsReplayGainUntaggedFixed.
  ///
  /// In en, this message translates to:
  /// **'{level} dB'**
  String playbackSettingsReplayGainUntaggedFixed(String level);

  /// No description provided for @playbackSettingsReplayGainUntaggedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Level for songs with no ReplayGain data, including songs from online sources, so they don\'t play louder than tagged ones. Automatic uses your library\'s typical level.'**
  String get playbackSettingsReplayGainUntaggedSubtitle;

  /// No description provided for @playbackSettingsPlaybackSpeedLabel.
  ///
  /// In en, this message translates to:
  /// **'Playback Speed'**
  String get playbackSettingsPlaybackSpeedLabel;

  /// No description provided for @playbackSettingsFullscreenLyricsTitle.
  ///
  /// In en, this message translates to:
  /// **'Fullscreen Mode Lyrics'**
  String get playbackSettingsFullscreenLyricsTitle;

  /// No description provided for @playbackSettingsFullscreenLyricsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Open lyrics in fullscreen directly from Now Playing.'**
  String get playbackSettingsFullscreenLyricsSubtitle;

  /// No description provided for @playbackSettingsQueueSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get playbackSettingsQueueSectionTitle;

  /// No description provided for @playbackSettingsTransitionsSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Transitions'**
  String get playbackSettingsTransitionsSectionTitle;

  /// No description provided for @playbackSettingsStreamingSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Streaming Quality'**
  String get playbackSettingsStreamingSectionTitle;

  /// No description provided for @playbackSettingsLyricsSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Lyrics'**
  String get playbackSettingsLyricsSectionTitle;

  /// No description provided for @playbackSettingsScrobblingSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Scrobbling'**
  String get playbackSettingsScrobblingSectionTitle;

  /// No description provided for @playbackSettingsFooterSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving changes…'**
  String get playbackSettingsFooterSaving;

  /// No description provided for @playbackSettingsFooterIdle.
  ///
  /// In en, this message translates to:
  /// **'Changes save automatically'**
  String get playbackSettingsFooterIdle;

  /// No description provided for @playbackSettingsQueueEndLabel.
  ///
  /// In en, this message translates to:
  /// **'When the queue ends'**
  String get playbackSettingsQueueEndLabel;

  /// No description provided for @playbackSettingsQueueEndStartAgain.
  ///
  /// In en, this message translates to:
  /// **'Start again from the top'**
  String get playbackSettingsQueueEndStartAgain;

  /// No description provided for @playbackSettingsQueueEndStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get playbackSettingsQueueEndStop;

  /// No description provided for @playbackSettingsQueueEndHint.
  ///
  /// In en, this message translates to:
  /// **'Sets the repeat mode a new queue starts with. You can still change repeat for the queue that is playing.'**
  String get playbackSettingsQueueEndHint;

  /// No description provided for @playbackSettingsAlbumQueueTitle.
  ///
  /// In en, this message translates to:
  /// **'Album Queue'**
  String get playbackSettingsAlbumQueueTitle;

  /// No description provided for @playbackSettingsAlbumQueueSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Tapping a track in an album or playlist queues the whole list and starts playback at that track.'**
  String get playbackSettingsAlbumQueueSubtitle;

  /// No description provided for @playbackSettingsExperimentalTitle.
  ///
  /// In en, this message translates to:
  /// **'Experimental'**
  String get playbackSettingsExperimentalTitle;

  /// No description provided for @playbackSettingsLikedQueueTitle.
  ///
  /// In en, this message translates to:
  /// **'Liked Queue'**
  String get playbackSettingsLikedQueueTitle;

  /// No description provided for @playbackSettingsLikedQueueSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Tapping a track on the Liked page queues all your liked songs and starts at that track.'**
  String get playbackSettingsLikedQueueSubtitle;

  /// No description provided for @homeLoadErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Section'**
  String get homeLoadErrorTitle;

  /// No description provided for @weeklyPlaylistTitle.
  ///
  /// In en, this message translates to:
  /// **'ListenBrainz Weekly'**
  String get weeklyPlaylistTitle;

  /// No description provided for @weeklyPlaylistJamsTitle.
  ///
  /// In en, this message translates to:
  /// **'Weekly Jams'**
  String get weeklyPlaylistJamsTitle;

  /// No description provided for @weeklyPlaylistExplorationTitle.
  ///
  /// In en, this message translates to:
  /// **'Weekly Exploration'**
  String get weeklyPlaylistExplorationTitle;

  /// No description provided for @weeklyPlaylistServiceName.
  ///
  /// In en, this message translates to:
  /// **'ListenBrainz'**
  String get weeklyPlaylistServiceName;

  /// No description provided for @weeklyPlaylistLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Weekly Playlist'**
  String get weeklyPlaylistLoadError;

  /// No description provided for @weeklyPlaylistUnavailableTitle.
  ///
  /// In en, this message translates to:
  /// **'No Weekly Playlist Available'**
  String get weeklyPlaylistUnavailableTitle;

  /// No description provided for @weeklyPlaylistUnavailableSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Refresh to check for a new playlist.'**
  String get weeklyPlaylistUnavailableSubtitle;

  /// No description provided for @weeklyPlaylistMatchAction.
  ///
  /// In en, this message translates to:
  /// **'Match'**
  String get weeklyPlaylistMatchAction;

  /// No description provided for @weeklyPlaylistMatchError.
  ///
  /// In en, this message translates to:
  /// **'Could not match this playlist. Try again.'**
  String get weeklyPlaylistMatchError;

  /// No description provided for @weeklyPlaylistTrackCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No tracks} =1{1 track} other{{count} tracks}}'**
  String weeklyPlaylistTrackCount(int count);

  /// No description provided for @weeklyPlaylistAvailableMatching.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No tracks available, matching} =1{1 track available, matching} other{{count} tracks available, matching}}'**
  String weeklyPlaylistAvailableMatching(int count);

  /// No description provided for @weeklyPlaylistAvailableCount.
  ///
  /// In en, this message translates to:
  /// **'{matched} of {total} available'**
  String weeklyPlaylistAvailableCount(int matched, int total);

  /// No description provided for @weeklyPlaylistMatching.
  ///
  /// In en, this message translates to:
  /// **'Matching'**
  String get weeklyPlaylistMatching;

  /// No description provided for @weeklyPlaylistMatchingProgress.
  ///
  /// In en, this message translates to:
  /// **'Matching {done} of {total}'**
  String weeklyPlaylistMatchingProgress(int done, int total);

  /// No description provided for @weeklyPlaylistSearchAction.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get weeklyPlaylistSearchAction;

  /// No description provided for @weeklyPlaylistAmbiguousMatch.
  ///
  /// In en, this message translates to:
  /// **'Ambiguous Match'**
  String get weeklyPlaylistAmbiguousMatch;

  /// No description provided for @weeklyPlaylistTrackUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Not available on your server'**
  String get weeklyPlaylistTrackUnavailable;

  /// No description provided for @weeklyPlaylistTrackUnavailableShort.
  ///
  /// In en, this message translates to:
  /// **'Not on Server'**
  String get weeklyPlaylistTrackUnavailableShort;

  /// No description provided for @weeklyPlaylistAmbiguousMatchShort.
  ///
  /// In en, this message translates to:
  /// **'Unclear Match'**
  String get weeklyPlaylistAmbiguousMatchShort;

  /// No description provided for @homeTrendingTitle.
  ///
  /// In en, this message translates to:
  /// **'Trending Now'**
  String get homeTrendingTitle;

  /// No description provided for @trendingPlaylistMeta.
  ///
  /// In en, this message translates to:
  /// **'Deezer chart • {count, plural, =1{1 song} other{{count} songs}}'**
  String trendingPlaylistMeta(int count);

  /// No description provided for @trendingServiceName.
  ///
  /// In en, this message translates to:
  /// **'Deezer'**
  String get trendingServiceName;

  /// No description provided for @trendingEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Trending Songs'**
  String get trendingEmptyTitle;

  /// No description provided for @trendingEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Trending Now appears once your library has synced and Deezer\'s chart can be read.'**
  String get trendingEmptySubtitle;

  /// No description provided for @trendingErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Trending'**
  String get trendingErrorTitle;

  /// No description provided for @homeShowcasePlayTooltip.
  ///
  /// In en, this message translates to:
  /// **'Play {album}'**
  String homeShowcasePlayTooltip(String album);

  /// No description provided for @homeShowcaseAlbumSemantics.
  ///
  /// In en, this message translates to:
  /// **'Album, {album} by {artist}'**
  String homeShowcaseAlbumSemantics(String album, String artist);

  /// No description provided for @homeRecentlyLikedAlbumsTitle.
  ///
  /// In en, this message translates to:
  /// **'Recently Liked Albums'**
  String get homeRecentlyLikedAlbumsTitle;

  /// No description provided for @homeRecentlyAddedTitle.
  ///
  /// In en, this message translates to:
  /// **'Recently Added'**
  String get homeRecentlyAddedTitle;

  /// No description provided for @homeRandomAlbumListTitle.
  ///
  /// In en, this message translates to:
  /// **'Random Albums'**
  String get homeRandomAlbumListTitle;

  /// No description provided for @homeNewReleasesTitle.
  ///
  /// In en, this message translates to:
  /// **'New Releases'**
  String get homeNewReleasesTitle;

  /// No description provided for @homeFrequentTitle.
  ///
  /// In en, this message translates to:
  /// **'Frequent Albums'**
  String get homeFrequentTitle;

  /// No description provided for @homeRandomTitle.
  ///
  /// In en, this message translates to:
  /// **'You Might Like'**
  String get homeRandomTitle;

  /// No description provided for @homeRandomEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Like more songs or pull to refresh to discover new picks.'**
  String get homeRandomEmptySubtitle;

  /// No description provided for @homeStarredTitle.
  ///
  /// In en, this message translates to:
  /// **'Liked Tracks'**
  String get homeStarredTitle;

  /// No description provided for @homeMostPlayedTracksTitle.
  ///
  /// In en, this message translates to:
  /// **'Most Played Tracks'**
  String get homeMostPlayedTracksTitle;

  /// No description provided for @homeRecentlyPlayedTracksTitle.
  ///
  /// In en, this message translates to:
  /// **'Recently Played Tracks'**
  String get homeRecentlyPlayedTracksTitle;

  /// No description provided for @homeRecentlyPlayedAlbumsTitle.
  ///
  /// In en, this message translates to:
  /// **'Recently Played Albums'**
  String get homeRecentlyPlayedAlbumsTitle;

  /// No description provided for @radioTitle.
  ///
  /// In en, this message translates to:
  /// **'Radio'**
  String get radioTitle;

  /// No description provided for @radioEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Radio Stations Found'**
  String get radioEmptyTitle;

  /// No description provided for @radioEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Add a station to this device, or add internet radio stations on your server.'**
  String get radioEmptySubtitle;

  /// No description provided for @radioFilteredEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Stations Match “{query}”'**
  String radioFilteredEmptyTitle(String query);

  /// No description provided for @radioFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Search stations...'**
  String get radioFilterHint;

  /// No description provided for @radioFilteredEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Try a different filter, or show all stations.'**
  String get radioFilteredEmptySubtitle;

  /// No description provided for @radioFilteredEmptyAction.
  ///
  /// In en, this message translates to:
  /// **'Show All Stations'**
  String get radioFilteredEmptyAction;

  /// No description provided for @radioLoadErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Radio Stations'**
  String get radioLoadErrorTitle;

  /// No description provided for @radioUnsupportedMessage.
  ///
  /// In en, this message translates to:
  /// **'This server does not expose internet radio station endpoints.'**
  String get radioUnsupportedMessage;

  /// No description provided for @radioStopStation.
  ///
  /// In en, this message translates to:
  /// **'Stop Radio'**
  String get radioStopStation;

  /// No description provided for @radioAddStation.
  ///
  /// In en, this message translates to:
  /// **'Add Station'**
  String get radioAddStation;

  /// No description provided for @radioEditStation.
  ///
  /// In en, this message translates to:
  /// **'Edit Station'**
  String get radioEditStation;

  /// No description provided for @radioDeleteStation.
  ///
  /// In en, this message translates to:
  /// **'Delete Station'**
  String get radioDeleteStation;

  /// No description provided for @radioSectionDevice.
  ///
  /// In en, this message translates to:
  /// **'On This Device'**
  String get radioSectionDevice;

  /// No description provided for @radioSectionServer.
  ///
  /// In en, this message translates to:
  /// **'On Your Server'**
  String get radioSectionServer;

  /// No description provided for @radioEditorNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get radioEditorNameLabel;

  /// No description provided for @radioEditorStreamUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Stream URL'**
  String get radioEditorStreamUrlLabel;

  /// No description provided for @radioEditorHomepageLabel.
  ///
  /// In en, this message translates to:
  /// **'Homepage (Optional)'**
  String get radioEditorHomepageLabel;

  /// No description provided for @radioEditorNameError.
  ///
  /// In en, this message translates to:
  /// **'Enter a name for this station.'**
  String get radioEditorNameError;

  /// No description provided for @radioEditorUrlError.
  ///
  /// In en, this message translates to:
  /// **'Enter a full address starting with http:// or https://.'**
  String get radioEditorUrlError;

  /// No description provided for @radioEditorSaveToServer.
  ///
  /// In en, this message translates to:
  /// **'Save on Server'**
  String get radioEditorSaveToServer;

  /// No description provided for @radioEditorSaveToServerHint.
  ///
  /// In en, this message translates to:
  /// **'Visible to every user on this server. Off keeps the station on this device only.'**
  String get radioEditorSaveToServerHint;

  /// No description provided for @radioChangedWhileSaving.
  ///
  /// In en, this message translates to:
  /// **'Station changed while saving; the device copy was kept'**
  String get radioChangedWhileSaving;

  /// No description provided for @radioEditorSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save this station. Try again.'**
  String get radioEditorSaveFailed;

  /// No description provided for @radioDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete Station?'**
  String get radioDeleteTitle;

  /// No description provided for @radioDeleteScopeDevice.
  ///
  /// In en, this message translates to:
  /// **'Saved on this device only.'**
  String get radioDeleteScopeDevice;

  /// No description provided for @radioDeleteScopeServer.
  ///
  /// In en, this message translates to:
  /// **'This removes the station from the server for everyone.'**
  String get radioDeleteScopeServer;

  /// No description provided for @radioDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not delete this station. Try again.'**
  String get radioDeleteFailed;

  /// No description provided for @radioPlaybackError.
  ///
  /// In en, this message translates to:
  /// **'Could not play this radio station.'**
  String get radioPlaybackError;

  /// No description provided for @radioStreamUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Radio stream unavailable.'**
  String get radioStreamUnavailable;

  /// No description provided for @radioNowPlaying.
  ///
  /// In en, this message translates to:
  /// **'Now playing on radio'**
  String get radioNowPlaying;

  /// No description provided for @radioLive.
  ///
  /// In en, this message translates to:
  /// **'LIVE'**
  String get radioLive;

  /// No description provided for @serverSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Server Information'**
  String get serverSettingsTitle;

  /// No description provided for @serverSettingsLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Server Settings.'**
  String get serverSettingsLoadError;

  /// No description provided for @serverSettingsSaveError.
  ///
  /// In en, this message translates to:
  /// **'Failed to save. Please try again.'**
  String get serverSettingsSaveError;

  /// No description provided for @serverSettingsNotAuthenticated.
  ///
  /// In en, this message translates to:
  /// **'No active server session. Sign in to manage server settings.'**
  String get serverSettingsNotAuthenticated;

  /// No description provided for @serverSettingsAddressesSection.
  ///
  /// In en, this message translates to:
  /// **'Addresses'**
  String get serverSettingsAddressesSection;

  /// No description provided for @serverSettingsAccountSection.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get serverSettingsAccountSection;

  /// No description provided for @serverSettingsTechnicalDetails.
  ///
  /// In en, this message translates to:
  /// **'Technical Details'**
  String get serverSettingsTechnicalDetails;

  /// No description provided for @serverSettingsRemoveSecondAddressTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove Second Address?'**
  String get serverSettingsRemoveSecondAddressTitle;

  /// No description provided for @serverSettingsRemoveSecondAddressMessage.
  ///
  /// In en, this message translates to:
  /// **'Navis will stop using this address. You can add it again at any time.'**
  String get serverSettingsRemoveSecondAddressMessage;

  /// No description provided for @serverSettingsUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'URL'**
  String get serverSettingsUrlLabel;

  /// No description provided for @serverSettingsUsernameLabel.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get serverSettingsUsernameLabel;

  /// No description provided for @serverSettingsApiVersionLabel.
  ///
  /// In en, this message translates to:
  /// **'API Version'**
  String get serverSettingsApiVersionLabel;

  /// No description provided for @serverSettingsAuthModeLabel.
  ///
  /// In en, this message translates to:
  /// **'Auth Mode'**
  String get serverSettingsAuthModeLabel;

  /// No description provided for @serverSettingsAuthModeToken.
  ///
  /// In en, this message translates to:
  /// **'Token'**
  String get serverSettingsAuthModeToken;

  /// No description provided for @serverSettingsAuthModeLegacy.
  ///
  /// In en, this message translates to:
  /// **'Legacy Password'**
  String get serverSettingsAuthModeLegacy;

  /// No description provided for @serverSettingsTestConnection.
  ///
  /// In en, this message translates to:
  /// **'Test Connection'**
  String get serverSettingsTestConnection;

  /// No description provided for @serverSettingsSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get serverSettingsSave;

  /// No description provided for @serverSettingsSignOut.
  ///
  /// In en, this message translates to:
  /// **'Sign Out'**
  String get serverSettingsSignOut;

  /// No description provided for @serverSettingsSignOutKeepData.
  ///
  /// In en, this message translates to:
  /// **'Sign Out (Keep Local Data)'**
  String get serverSettingsSignOutKeepData;

  /// No description provided for @serverSettingsSignOutWipeData.
  ///
  /// In en, this message translates to:
  /// **'Sign Out and Clear Local Data'**
  String get serverSettingsSignOutWipeData;

  /// No description provided for @serverSettingsSignOutSuccess.
  ///
  /// In en, this message translates to:
  /// **'Signed out. Local data was preserved.'**
  String get serverSettingsSignOutSuccess;

  /// No description provided for @serverSettingsSignOutWipeSuccess.
  ///
  /// In en, this message translates to:
  /// **'Signed out and local data cleared.'**
  String get serverSettingsSignOutWipeSuccess;

  /// No description provided for @serverSettingsSignOutError.
  ///
  /// In en, this message translates to:
  /// **'Could not complete sign out. Try again.'**
  String get serverSettingsSignOutError;

  /// No description provided for @configurationLastFmApiKeyLabel.
  ///
  /// In en, this message translates to:
  /// **'API Key'**
  String get configurationLastFmApiKeyLabel;

  /// No description provided for @configurationLastFmApiKeyHint.
  ///
  /// In en, this message translates to:
  /// **'Paste your Last.fm API key here'**
  String get configurationLastFmApiKeyHint;

  /// No description provided for @configurationLastFmGetApiKey.
  ///
  /// In en, this message translates to:
  /// **'Get API Key'**
  String get configurationLastFmGetApiKey;

  /// No description provided for @configurationLastFmApiKeySaved.
  ///
  /// In en, this message translates to:
  /// **'Last.fm API key saved.'**
  String get configurationLastFmApiKeySaved;

  /// No description provided for @configurationLastFmApiKeyInvalid.
  ///
  /// In en, this message translates to:
  /// **'Invalid Last.fm API key.'**
  String get configurationLastFmApiKeyInvalid;

  /// No description provided for @configurationLastFmApiKeyRateLimited.
  ///
  /// In en, this message translates to:
  /// **'Last.fm is rate limiting validation. Try again later.'**
  String get configurationLastFmApiKeyRateLimited;

  /// No description provided for @configurationLastFmApiKeyValidationFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not validate this Last.fm API key.'**
  String get configurationLastFmApiKeyValidationFailed;

  /// No description provided for @configurationShowSecret.
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get configurationShowSecret;

  /// No description provided for @configurationHideSecret.
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get configurationHideSecret;

  /// No description provided for @configurationClearSecret.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get configurationClearSecret;

  /// No description provided for @configurationListenBrainzTokenLabel.
  ///
  /// In en, this message translates to:
  /// **'User Token'**
  String get configurationListenBrainzTokenLabel;

  /// No description provided for @configurationListenBrainzTokenRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter a ListenBrainz user token.'**
  String get configurationListenBrainzTokenRequired;

  /// No description provided for @configurationListenBrainzTokenInvalid.
  ///
  /// In en, this message translates to:
  /// **'Invalid ListenBrainz token.'**
  String get configurationListenBrainzTokenInvalid;

  /// No description provided for @configurationListenBrainzUnavailable.
  ///
  /// In en, this message translates to:
  /// **'ListenBrainz is unavailable right now. Your token was not rejected. Check your connection or try again later.'**
  String get configurationListenBrainzUnavailable;

  /// No description provided for @configurationListenBrainzValidateAndSave.
  ///
  /// In en, this message translates to:
  /// **'Validate and Save'**
  String get configurationListenBrainzValidateAndSave;

  /// No description provided for @configurationListenBrainzGetToken.
  ///
  /// In en, this message translates to:
  /// **'Get Token'**
  String get configurationListenBrainzGetToken;

  /// No description provided for @privacyOnlineServicesTitle.
  ///
  /// In en, this message translates to:
  /// **'Online Services'**
  String get privacyOnlineServicesTitle;

  /// No description provided for @privacyOnlineServicesBody.
  ///
  /// In en, this message translates to:
  /// **'Besides your server, Navis can contact Deezer (artist, album and track names, plus images from Deezer\'s image servers), Last.fm (track and artist names, using your own API key), ListenBrainz (your listens and likes), LRCLIB (track details, to find lyrics), downloads.porthorion.com or GitHub (github.com, objects.githubusercontent.com and release-assets.githubusercontent.com for update checks and downloads, using your chosen source), GitHub (raw.githubusercontent.com and api.github.com for AutoEQ headphone profiles, only when you ask), internet radio stations (streams and now-playing info) and the sites your server links images from. You can turn each one off in Settings › Integrations. With Online services off, Navis only talks to your server.'**
  String get privacyOnlineServicesBody;

  /// No description provided for @privacyOpenIntegrations.
  ///
  /// In en, this message translates to:
  /// **'Open Integrations'**
  String get privacyOpenIntegrations;

  /// No description provided for @integrationsTitle.
  ///
  /// In en, this message translates to:
  /// **'Integrations'**
  String get integrationsTitle;

  /// No description provided for @integrationsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Deezer, Last.fm, ListenBrainz and other online services.'**
  String get integrationsSubtitle;

  /// No description provided for @integrationsMasterTitle.
  ///
  /// In en, this message translates to:
  /// **'Online Services'**
  String get integrationsMasterTitle;

  /// No description provided for @integrationsMasterSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Off: Navis only talks to your server.'**
  String get integrationsMasterSubtitle;

  /// No description provided for @integrationsGroupDiscovery.
  ///
  /// In en, this message translates to:
  /// **'Discovery'**
  String get integrationsGroupDiscovery;

  /// No description provided for @integrationsGroupListeningHistory.
  ///
  /// In en, this message translates to:
  /// **'Listening History'**
  String get integrationsGroupListeningHistory;

  /// No description provided for @integrationsGroupLyricsRadio.
  ///
  /// In en, this message translates to:
  /// **'Lyrics & Radio'**
  String get integrationsGroupLyricsRadio;

  /// No description provided for @integrationsGroupNavis.
  ///
  /// In en, this message translates to:
  /// **'Navis'**
  String get integrationsGroupNavis;

  /// No description provided for @integrationsFeaturesOn.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No features on} =1{1 feature on} other{{count} features on}}'**
  String integrationsFeaturesOn(int count);

  /// No description provided for @playbackSettingsScrobblingManagedIn.
  ///
  /// In en, this message translates to:
  /// **'Managed in Integrations'**
  String get playbackSettingsScrobblingManagedIn;

  /// No description provided for @integrationsServiceUpdates.
  ///
  /// In en, this message translates to:
  /// **'Updates'**
  String get integrationsServiceUpdates;

  /// No description provided for @integrationsServiceRadio.
  ///
  /// In en, this message translates to:
  /// **'Internet Radio'**
  String get integrationsServiceRadio;

  /// No description provided for @integrationsServiceArtwork.
  ///
  /// In en, this message translates to:
  /// **'Artwork'**
  String get integrationsServiceArtwork;

  /// No description provided for @integrationsServiceSwitchLabel.
  ///
  /// In en, this message translates to:
  /// **'Use {service}'**
  String integrationsServiceSwitchLabel(String service);

  /// No description provided for @integrationsDeezerSends.
  ///
  /// In en, this message translates to:
  /// **'Sends artist, album and track names, and what you type in Search, to {host} and loads images from Deezer\'s image servers.'**
  String integrationsDeezerSends(String host);

  /// No description provided for @integrationsLastFmSends.
  ///
  /// In en, this message translates to:
  /// **'Sends track and artist names to {host}, using your own API key.'**
  String integrationsLastFmSends(String host);

  /// No description provided for @integrationsListenBrainzSends.
  ///
  /// In en, this message translates to:
  /// **'Sends your listens and likes to {host}.'**
  String integrationsListenBrainzSends(String host);

  /// No description provided for @integrationsLrclibSends.
  ///
  /// In en, this message translates to:
  /// **'Sends track title, artist, album and duration to {host}.'**
  String integrationsLrclibSends(String host);

  /// No description provided for @integrationsUpdatesSends.
  ///
  /// In en, this message translates to:
  /// **'Sends an app version check to {host}.'**
  String integrationsUpdatesSends(String host);

  /// No description provided for @integrationsUpdateSourceTitle.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get integrationsUpdateSourceTitle;

  /// No description provided for @integrationsUpdateSourcePorthorion.
  ///
  /// In en, this message translates to:
  /// **'Porthorion Downloads (downloads.porthorion.com)'**
  String get integrationsUpdateSourcePorthorion;

  /// No description provided for @integrationsUpdateSourceGithub.
  ///
  /// In en, this message translates to:
  /// **'GitHub (github.com)'**
  String get integrationsUpdateSourceGithub;

  /// No description provided for @integrationsUpdateSourceHelper.
  ///
  /// In en, this message translates to:
  /// **'GitHub can lag behind slightly. Updates are verified the same way.'**
  String get integrationsUpdateSourceHelper;

  /// No description provided for @integrationsUpdateSourceDevNote.
  ///
  /// In en, this message translates to:
  /// **'Dev builds always update from downloads.porthorion.com.'**
  String get integrationsUpdateSourceDevNote;

  /// AutoEQ network hosts disclosed to the user.
  ///
  /// In en, this message translates to:
  /// **'Downloads headphone profiles from {host}, only when you ask.'**
  String integrationsAutoEqSends(String host);

  /// No description provided for @integrationsRadioSends.
  ///
  /// In en, this message translates to:
  /// **'Reads now-playing info from the station\'s server.'**
  String get integrationsRadioSends;

  /// No description provided for @integrationsArtworkSends.
  ///
  /// In en, this message translates to:
  /// **'Loads images your server links from other sites, such as artist photos.'**
  String get integrationsArtworkSends;

  /// No description provided for @integrationsFeatureDeezerTopSongsTitle.
  ///
  /// In en, this message translates to:
  /// **'Top Songs'**
  String get integrationsFeatureDeezerTopSongsTitle;

  /// No description provided for @integrationsFeatureDeezerTopSongsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Popular songs on artist pages.'**
  String get integrationsFeatureDeezerTopSongsSubtitle;

  /// No description provided for @integrationsFeatureDeezerArtistImagesTitle.
  ///
  /// In en, this message translates to:
  /// **'Artist Photos'**
  String get integrationsFeatureDeezerArtistImagesTitle;

  /// No description provided for @integrationsFeatureDeezerArtistImagesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Header photo and fan count on artist pages.'**
  String get integrationsFeatureDeezerArtistImagesSubtitle;

  /// No description provided for @integrationsFeatureDeezerSimilarArtistsTitle.
  ///
  /// In en, this message translates to:
  /// **'Fans Also Like'**
  String get integrationsFeatureDeezerSimilarArtistsTitle;

  /// No description provided for @integrationsFeatureDeezerSimilarArtistsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Related artists on artist pages.'**
  String get integrationsFeatureDeezerSimilarArtistsSubtitle;

  /// No description provided for @integrationsFeatureDeezerMissingAlbumsTitle.
  ///
  /// In en, this message translates to:
  /// **'Missing Albums'**
  String get integrationsFeatureDeezerMissingAlbumsTitle;

  /// No description provided for @integrationsFeatureDeezerMissingAlbumsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'An artist\'s albums that aren\'t on your server.'**
  String get integrationsFeatureDeezerMissingAlbumsSubtitle;

  /// No description provided for @integrationsFeatureDeezerNewReleasesTitle.
  ///
  /// In en, this message translates to:
  /// **'New Releases'**
  String get integrationsFeatureDeezerNewReleasesTitle;

  /// No description provided for @integrationsFeatureDeezerNewReleasesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'New releases from your artists on Home.'**
  String get integrationsFeatureDeezerNewReleasesSubtitle;

  /// No description provided for @integrationsFeatureDeezerTrendingTitle.
  ///
  /// In en, this message translates to:
  /// **'Trending'**
  String get integrationsFeatureDeezerTrendingTitle;

  /// No description provided for @integrationsFeatureDeezerTrendingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Deezer\'s chart in Made for You and your playlists.'**
  String get integrationsFeatureDeezerTrendingSubtitle;

  /// No description provided for @integrationsFeatureDeezerSearchRankingTitle.
  ///
  /// In en, this message translates to:
  /// **'Rank search results by popularity'**
  String get integrationsFeatureDeezerSearchRankingTitle;

  /// No description provided for @integrationsFeatureDeezerSearchRankingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Puts the most popular matches first and shows Top Results. Sends what you type in Search to Deezer.'**
  String get integrationsFeatureDeezerSearchRankingSubtitle;

  /// No description provided for @integrationsFeatureDeezerSameVibesTitle.
  ///
  /// In en, this message translates to:
  /// **'Same Vibes through Deezer'**
  String get integrationsFeatureDeezerSameVibesTitle;

  /// No description provided for @integrationsFeatureDeezerSameVibesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Lets Instant Mix find similar songs through Deezer.'**
  String get integrationsFeatureDeezerSameVibesSubtitle;

  /// No description provided for @integrationsFeatureDeezerRadioTitle.
  ///
  /// In en, this message translates to:
  /// **'Personal Radio through Deezer'**
  String get integrationsFeatureDeezerRadioTitle;

  /// No description provided for @integrationsFeatureDeezerRadioSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Lets Personal Radio add songs by artists related to the one playing, found through Deezer.'**
  String get integrationsFeatureDeezerRadioSubtitle;

  /// No description provided for @integrationsFeatureLastFmSameVibesTitle.
  ///
  /// In en, this message translates to:
  /// **'Same Vibes through Last.fm'**
  String get integrationsFeatureLastFmSameVibesTitle;

  /// No description provided for @integrationsFeatureLastFmSameVibesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Lets Instant Mix find similar songs through Last.fm when you choose it under Instant Mix.'**
  String get integrationsFeatureLastFmSameVibesSubtitle;

  /// No description provided for @integrationsSameVibesFromSearchTitle.
  ///
  /// In en, this message translates to:
  /// **'Same Vibes From Search'**
  String get integrationsSameVibesFromSearchTitle;

  /// No description provided for @integrationsSameVibesFromSearchSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Tap a song in Search to play it and fill the queue with similar songs.'**
  String get integrationsSameVibesFromSearchSubtitle;

  /// No description provided for @integrationsMixModeTitle.
  ///
  /// In en, this message translates to:
  /// **'Instant Mix'**
  String get integrationsMixModeTitle;

  /// No description provided for @integrationsMixModeHelper.
  ///
  /// In en, this message translates to:
  /// **'Same Vibes finds similar songs through the service you pick. Server Mix uses your server\'s own mix.'**
  String get integrationsMixModeHelper;

  /// No description provided for @integrationsMixModeDeezer.
  ///
  /// In en, this message translates to:
  /// **'Same Vibes (Deezer)'**
  String get integrationsMixModeDeezer;

  /// No description provided for @integrationsMixModeLastFm.
  ///
  /// In en, this message translates to:
  /// **'Same Vibes (Last.fm)'**
  String get integrationsMixModeLastFm;

  /// No description provided for @integrationsMixModeServer.
  ///
  /// In en, this message translates to:
  /// **'Server Mix'**
  String get integrationsMixModeServer;

  /// No description provided for @integrationsMixModeSwitchedOff.
  ///
  /// In en, this message translates to:
  /// **'Switched off under {service} below.'**
  String integrationsMixModeSwitchedOff(String service);

  /// No description provided for @integrationsFeatureLastFmRadioTitle.
  ///
  /// In en, this message translates to:
  /// **'Instant Radio'**
  String get integrationsFeatureLastFmRadioTitle;

  /// No description provided for @integrationsFeatureLastFmRadioSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Adds similar songs from Last.fm when your server\'s suggestions run short.'**
  String get integrationsFeatureLastFmRadioSubtitle;

  /// No description provided for @integrationsFeatureLastFmTopSongsTitle.
  ///
  /// In en, this message translates to:
  /// **'Top Songs'**
  String get integrationsFeatureLastFmTopSongsTitle;

  /// No description provided for @integrationsFeatureLastFmTopSongsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Popular songs on artist pages when Deezer has none.'**
  String get integrationsFeatureLastFmTopSongsSubtitle;

  /// No description provided for @integrationsFeatureListenBrainzScrobblingTitle.
  ///
  /// In en, this message translates to:
  /// **'Scrobbling'**
  String get integrationsFeatureListenBrainzScrobblingTitle;

  /// No description provided for @integrationsFeatureListenBrainzScrobblingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sends the songs you play.'**
  String get integrationsFeatureListenBrainzScrobblingSubtitle;

  /// No description provided for @integrationsFeatureListenBrainzFeedbackTitle.
  ///
  /// In en, this message translates to:
  /// **'Likes'**
  String get integrationsFeatureListenBrainzFeedbackTitle;

  /// No description provided for @integrationsFeatureListenBrainzFeedbackSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sends the songs you like as loved.'**
  String get integrationsFeatureListenBrainzFeedbackSubtitle;

  /// No description provided for @integrationsFeatureListenBrainzWeeklyPlaylistsTitle.
  ///
  /// In en, this message translates to:
  /// **'Weekly Playlists'**
  String get integrationsFeatureListenBrainzWeeklyPlaylistsTitle;

  /// No description provided for @integrationsFeatureListenBrainzWeeklyPlaylistsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Your weekly ListenBrainz playlists on Home and in Library.'**
  String get integrationsFeatureListenBrainzWeeklyPlaylistsSubtitle;

  /// No description provided for @integrationsFeatureListenBrainzSmartYouMightLikeTitle.
  ///
  /// In en, this message translates to:
  /// **'Smart You Might Like'**
  String get integrationsFeatureListenBrainzSmartYouMightLikeTitle;

  /// No description provided for @integrationsFeatureListenBrainzSmartYouMightLikeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Fills You Might Like on Home with albums from your weekly playlists, minus the ones you already know.'**
  String get integrationsFeatureListenBrainzSmartYouMightLikeSubtitle;

  /// No description provided for @integrationsFeatureListenBrainzSmartYouMightLikeNeeds.
  ///
  /// In en, this message translates to:
  /// **'Needs a ListenBrainz account with weekly playlists'**
  String get integrationsFeatureListenBrainzSmartYouMightLikeNeeds;

  /// No description provided for @integrationsFeatureLrclibLyricsTitle.
  ///
  /// In en, this message translates to:
  /// **'Synced Lyrics'**
  String get integrationsFeatureLrclibLyricsTitle;

  /// No description provided for @integrationsFeatureLrclibLyricsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Server lyrics first; LRCLIB adds synced lyrics when the server has none or only plain text.'**
  String get integrationsFeatureLrclibLyricsSubtitle;

  /// No description provided for @integrationsFeatureUpdatesAutomaticTitle.
  ///
  /// In en, this message translates to:
  /// **'Check Automatically'**
  String get integrationsFeatureUpdatesAutomaticTitle;

  /// No description provided for @integrationsFeatureUpdatesAutomaticSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Looks for a new version when Navis starts. Check now is in About.'**
  String get integrationsFeatureUpdatesAutomaticSubtitle;

  /// No description provided for @integrationsFeatureAutoEqCatalogueTitle.
  ///
  /// In en, this message translates to:
  /// **'Headphone Profiles'**
  String get integrationsFeatureAutoEqCatalogueTitle;

  /// No description provided for @integrationsFeatureAutoEqCatalogueSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Refresh the catalogue and download profiles in the equalizer.'**
  String get integrationsFeatureAutoEqCatalogueSubtitle;

  /// No description provided for @integrationsFeatureRadioNowPlayingTitle.
  ///
  /// In en, this message translates to:
  /// **'Now Playing'**
  String get integrationsFeatureRadioNowPlayingTitle;

  /// No description provided for @integrationsFeatureRadioNowPlayingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Song and artwork from the station while you listen.'**
  String get integrationsFeatureRadioNowPlayingSubtitle;

  /// No description provided for @integrationsFeatureArtworkServerLinkedTitle.
  ///
  /// In en, this message translates to:
  /// **'Linked Images'**
  String get integrationsFeatureArtworkServerLinkedTitle;

  /// No description provided for @integrationsFeatureArtworkServerLinkedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Artist photos and other images hosted outside your server.'**
  String get integrationsFeatureArtworkServerLinkedSubtitle;

  /// No description provided for @integrationsLockedMasterOff.
  ///
  /// In en, this message translates to:
  /// **'Online services are off.'**
  String get integrationsLockedMasterOff;

  /// No description provided for @integrationsLockedServiceOff.
  ///
  /// In en, this message translates to:
  /// **'{service} is off.'**
  String integrationsLockedServiceOff(String service);

  /// No description provided for @integrationsLockedNeedsLastFmKey.
  ///
  /// In en, this message translates to:
  /// **'Needs a verified Last.fm API key.'**
  String get integrationsLockedNeedsLastFmKey;

  /// No description provided for @integrationsLockedNeedsListenBrainzToken.
  ///
  /// In en, this message translates to:
  /// **'Needs a verified ListenBrainz token.'**
  String get integrationsLockedNeedsListenBrainzToken;

  /// No description provided for @integrationsLastFmKeyIncluded.
  ///
  /// In en, this message translates to:
  /// **'Key included with this build'**
  String get integrationsLastFmKeyIncluded;

  /// No description provided for @integrationsSaveError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save this change. Try again.'**
  String get integrationsSaveError;

  /// No description provided for @integrationsLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Integrations'**
  String get integrationsLoadError;

  /// No description provided for @integrationsNoticeTitle.
  ///
  /// In en, this message translates to:
  /// **'New in {version}'**
  String integrationsNoticeTitle(String version);

  /// No description provided for @integrationsNoticeBody.
  ///
  /// In en, this message translates to:
  /// **'Navis can now use Deezer for top songs, artist photos and new releases. Review integrations.'**
  String get integrationsNoticeBody;

  /// No description provided for @setupHighlightsCardTitle.
  ///
  /// In en, this message translates to:
  /// **'New Appearance Options'**
  String get setupHighlightsCardTitle;

  /// No description provided for @setupHighlightsCardBody.
  ///
  /// In en, this message translates to:
  /// **'Color styles, corner style, Now Playing background and more. Try them in Quick Customization.'**
  String get setupHighlightsCardBody;

  /// No description provided for @setupHighlightsCardDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get setupHighlightsCardDismiss;

  /// No description provided for @settingsAppearanceNewOptionsSemantics.
  ///
  /// In en, this message translates to:
  /// **'Has new options'**
  String get settingsAppearanceNewOptionsSemantics;

  /// No description provided for @appearanceSectionTheme.
  ///
  /// In en, this message translates to:
  /// **'Mode'**
  String get appearanceSectionTheme;

  /// No description provided for @appearanceSectionColor.
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get appearanceSectionColor;

  /// No description provided for @appearanceSectionNowPlaying.
  ///
  /// In en, this message translates to:
  /// **'Now Playing'**
  String get appearanceSectionNowPlaying;

  /// No description provided for @newFeatureTagSemantics.
  ///
  /// In en, this message translates to:
  /// **'New option'**
  String get newFeatureTagSemantics;

  /// No description provided for @integrationsNoticeDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get integrationsNoticeDismiss;

  /// No description provided for @listenBrainzConnectedTitle.
  ///
  /// In en, this message translates to:
  /// **'ListenBrainz Connected'**
  String get listenBrainzConnectedTitle;

  /// No description provided for @listenBrainzConnectedAs.
  ///
  /// In en, this message translates to:
  /// **'Connected as {account}.'**
  String listenBrainzConnectedAs(String account);

  /// No description provided for @listenBrainzConnectedNoAccount.
  ///
  /// In en, this message translates to:
  /// **'Your token is valid.'**
  String get listenBrainzConnectedNoAccount;

  /// No description provided for @listenBrainzUpdateToken.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get listenBrainzUpdateToken;

  /// No description provided for @updateCheckOffInIntegrations.
  ///
  /// In en, this message translates to:
  /// **'Update checks are off in Integrations.'**
  String get updateCheckOffInIntegrations;

  /// No description provided for @commonQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get commonQueued;

  /// No description provided for @commonRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get commonRetry;

  /// No description provided for @commonErrorRecoveryHint.
  ///
  /// In en, this message translates to:
  /// **'Check your connection and try again.'**
  String get commonErrorRecoveryHint;

  /// No description provided for @detailUnavailableBackToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Back to Library'**
  String get detailUnavailableBackToLibrary;

  /// No description provided for @commonCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// No description provided for @commonUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get commonUndo;

  /// No description provided for @libraryTitle.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get libraryTitle;

  /// No description provided for @libraryFilteringLabel.
  ///
  /// In en, this message translates to:
  /// **'Filtering: \"{query}\"'**
  String libraryFilteringLabel(String query);

  /// No description provided for @libraryFilterNoResults.
  ///
  /// In en, this message translates to:
  /// **'No results for \"{query}\"'**
  String libraryFilterNoResults(String query);

  /// No description provided for @libraryFilterNoResultsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Try a different search'**
  String get libraryFilterNoResultsSubtitle;

  /// No description provided for @libraryTabArtists.
  ///
  /// In en, this message translates to:
  /// **'Artists'**
  String get libraryTabArtists;

  /// No description provided for @librarySwitchToArtistGrid.
  ///
  /// In en, this message translates to:
  /// **'Switch to Artist Grid View'**
  String get librarySwitchToArtistGrid;

  /// No description provided for @librarySwitchToArtistList.
  ///
  /// In en, this message translates to:
  /// **'Switch to Artist List View'**
  String get librarySwitchToArtistList;

  /// No description provided for @librarySwitchToAlbumGrid.
  ///
  /// In en, this message translates to:
  /// **'Switch to Album Grid View'**
  String get librarySwitchToAlbumGrid;

  /// No description provided for @librarySwitchToAlbumList.
  ///
  /// In en, this message translates to:
  /// **'Switch to Album List View'**
  String get librarySwitchToAlbumList;

  /// No description provided for @libraryTableSortedAscending.
  ///
  /// In en, this message translates to:
  /// **'Sorted ascending'**
  String get libraryTableSortedAscending;

  /// No description provided for @libraryTableSortedDescending.
  ///
  /// In en, this message translates to:
  /// **'Sorted descending'**
  String get libraryTableSortedDescending;

  /// No description provided for @libraryTabAlbums.
  ///
  /// In en, this message translates to:
  /// **'Albums'**
  String get libraryTabAlbums;

  /// No description provided for @libraryTabLiked.
  ///
  /// In en, this message translates to:
  /// **'Liked'**
  String get libraryTabLiked;

  /// No description provided for @librarySyncRunning.
  ///
  /// In en, this message translates to:
  /// **'Syncing library metadata...'**
  String get librarySyncRunning;

  /// No description provided for @librarySyncRunningStage.
  ///
  /// In en, this message translates to:
  /// **'Syncing: {stage}'**
  String librarySyncRunningStage(Object stage);

  /// No description provided for @librarySyncRunningWithProgress.
  ///
  /// In en, this message translates to:
  /// **'Syncing library metadata ({processed}/{total})'**
  String librarySyncRunningWithProgress(int processed, int total);

  /// No description provided for @librarySyncDetailsTitle.
  ///
  /// In en, this message translates to:
  /// **'Syncing Your Library'**
  String get librarySyncDetailsTitle;

  /// No description provided for @librarySyncMinutesLeft.
  ///
  /// In en, this message translates to:
  /// **'About {minutes} min left'**
  String librarySyncMinutesLeft(int minutes);

  /// No description provided for @librarySyncHoursLeft.
  ///
  /// In en, this message translates to:
  /// **'About {hours} hr left'**
  String librarySyncHoursLeft(int hours);

  /// No description provided for @librarySyncStepArtists.
  ///
  /// In en, this message translates to:
  /// **'Artists'**
  String get librarySyncStepArtists;

  /// No description provided for @librarySyncStepAlbums.
  ///
  /// In en, this message translates to:
  /// **'Albums'**
  String get librarySyncStepAlbums;

  /// No description provided for @librarySyncStepSongDetails.
  ///
  /// In en, this message translates to:
  /// **'Song Details'**
  String get librarySyncStepSongDetails;

  /// No description provided for @librarySyncStepLikedAndPlaylists.
  ///
  /// In en, this message translates to:
  /// **'Liked Items and Playlists'**
  String get librarySyncStepLikedAndPlaylists;

  /// No description provided for @librarySyncStepAlbumsOf.
  ///
  /// In en, this message translates to:
  /// **'{total, plural, =1{{processed} of {total} album} other{{processed} of {total} albums}}'**
  String librarySyncStepAlbumsOf(int processed, int total);

  /// No description provided for @librarySyncStepSongsFound.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song found} other{{count} songs found}}'**
  String librarySyncStepSongsFound(int count);

  /// No description provided for @librarySyncStepDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get librarySyncStepDone;

  /// No description provided for @librarySyncStepRunning.
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get librarySyncStepRunning;

  /// No description provided for @librarySyncStepWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get librarySyncStepWaiting;

  /// No description provided for @librarySyncUpToDate.
  ///
  /// In en, this message translates to:
  /// **'Your library is up to date.'**
  String get librarySyncUpToDate;

  /// No description provided for @librarySyncDownloadsStillPlay.
  ///
  /// In en, this message translates to:
  /// **'Your downloads still play.'**
  String get librarySyncDownloadsStillPlay;

  /// No description provided for @librarySyncKeepOpen.
  ///
  /// In en, this message translates to:
  /// **'You can keep this open or close it.'**
  String get librarySyncKeepOpen;

  /// No description provided for @librarySyncStagePreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing'**
  String get librarySyncStagePreparing;

  /// No description provided for @librarySyncStageArtists.
  ///
  /// In en, this message translates to:
  /// **'Fetching artists'**
  String get librarySyncStageArtists;

  /// No description provided for @librarySyncStageAlbums.
  ///
  /// In en, this message translates to:
  /// **'Fetching albums'**
  String get librarySyncStageAlbums;

  /// No description provided for @librarySyncStagePersisting.
  ///
  /// In en, this message translates to:
  /// **'Persisting metadata'**
  String get librarySyncStagePersisting;

  /// No description provided for @librarySyncStageSongs.
  ///
  /// In en, this message translates to:
  /// **'Scanning songs'**
  String get librarySyncStageSongs;

  /// No description provided for @librarySyncStageStarred.
  ///
  /// In en, this message translates to:
  /// **'Updating liked items'**
  String get librarySyncStageStarred;

  /// No description provided for @librarySyncStagePlaylists.
  ///
  /// In en, this message translates to:
  /// **'Updating playlists'**
  String get librarySyncStagePlaylists;

  /// No description provided for @librarySyncStageFinalizing.
  ///
  /// In en, this message translates to:
  /// **'Finalizing'**
  String get librarySyncStageFinalizing;

  /// No description provided for @librarySyncFailureFallback.
  ///
  /// In en, this message translates to:
  /// **'Library sync failed.'**
  String get librarySyncFailureFallback;

  /// No description provided for @librarySyncScanningSongIndex.
  ///
  /// In en, this message translates to:
  /// **'Metadata ready. Scanning song index ({count, plural, =1{1 song found} other{{count} songs found}})'**
  String librarySyncScanningSongIndex(int count);

  /// No description provided for @librarySyncHydratingUnknown.
  ///
  /// In en, this message translates to:
  /// **'Metadata ready. Fetching remaining album details...'**
  String get librarySyncHydratingUnknown;

  /// No description provided for @librarySyncHydratingProgress.
  ///
  /// In en, this message translates to:
  /// **'Metadata ready. Fetching remaining album details ({processed}/{total}, {pending} remaining)'**
  String librarySyncHydratingProgress(int processed, int total, int pending);

  /// No description provided for @librarySyncHydratingProgressWithRate.
  ///
  /// In en, this message translates to:
  /// **'Metadata ready. Fetching remaining album details ({processed}/{total}, {pending} remaining, {rate} albums/s)'**
  String librarySyncHydratingProgressWithRate(
    int processed,
    int total,
    int pending,
    Object rate,
  );

  /// No description provided for @libraryArtistsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Artists Found'**
  String get libraryArtistsEmptyTitle;

  /// No description provided for @libraryArtistsEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Run a sync to populate your library.'**
  String get libraryArtistsEmptySubtitle;

  /// No description provided for @libraryArtistsErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Artists'**
  String get libraryArtistsErrorTitle;

  /// No description provided for @libraryLikedArtistsSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Liked Artists'**
  String get libraryLikedArtistsSectionTitle;

  /// No description provided for @libraryLikedAlbumsSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Liked Albums'**
  String get libraryLikedAlbumsSectionTitle;

  /// No description provided for @libraryLikedAlbumsSeeAll.
  ///
  /// In en, this message translates to:
  /// **'See All'**
  String get libraryLikedAlbumsSeeAll;

  /// No description provided for @libraryLikedAlbumsAllTitle.
  ///
  /// In en, this message translates to:
  /// **'Liked Albums'**
  String get libraryLikedAlbumsAllTitle;

  /// No description provided for @libraryLikedSongsSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Liked Songs'**
  String get libraryLikedSongsSectionTitle;

  /// No description provided for @libraryLikedEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Nothing Liked Yet'**
  String get libraryLikedEmptyTitle;

  /// No description provided for @libraryLikedEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Like albums or songs to see them here.'**
  String get libraryLikedEmptySubtitle;

  /// No description provided for @libraryLikedOnlyFilter.
  ///
  /// In en, this message translates to:
  /// **'Liked'**
  String get libraryLikedOnlyFilter;

  /// No description provided for @libraryLikedOnlyEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Liked Matches'**
  String get libraryLikedOnlyEmptyTitle;

  /// No description provided for @libraryNoPagesEnabledTitle.
  ///
  /// In en, this message translates to:
  /// **'No Library Pages Enabled'**
  String get libraryNoPagesEnabledTitle;

  /// No description provided for @libraryNoPagesEnabledSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Turn on a page in Settings › Home & Library to browse your library.'**
  String get libraryNoPagesEnabledSubtitle;

  /// No description provided for @libraryNoPagesEnabledAction.
  ///
  /// In en, this message translates to:
  /// **'Open Home & Library'**
  String get libraryNoPagesEnabledAction;

  /// No description provided for @libraryPagePickerLabel.
  ///
  /// In en, this message translates to:
  /// **'Choose a page, current page {page}'**
  String libraryPagePickerLabel(String page);

  /// No description provided for @libraryEditPages.
  ///
  /// In en, this message translates to:
  /// **'Edit Pages'**
  String get libraryEditPages;

  /// No description provided for @libraryCountAlbums.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 album} other{{count} albums}}'**
  String libraryCountAlbums(int count);

  /// No description provided for @libraryCountLikedSongs.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 liked song} other{{count} liked songs}}'**
  String libraryCountLikedSongs(int count);

  /// No description provided for @libraryCountArtists.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 artist} other{{count} artists}}'**
  String libraryCountArtists(int count);

  /// No description provided for @libraryCountGenres.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 genre} other{{count} genres}}'**
  String libraryCountGenres(int count);

  /// No description provided for @libraryCountPlaylists.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 playlist} other{{count} playlists}}'**
  String libraryCountPlaylists(int count);

  /// No description provided for @libraryCountStations.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 station} other{{count} stations}}'**
  String libraryCountStations(int count);

  /// No description provided for @librarySearchPageAction.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get librarySearchPageAction;

  /// No description provided for @libraryLikedOnlyEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Try turning off the liked filter or like more content.'**
  String get libraryLikedOnlyEmptySubtitle;

  /// No description provided for @libraryAlbumsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Albums Found'**
  String get libraryAlbumsEmptyTitle;

  /// No description provided for @libraryAlbumsEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Run a sync to populate your library.'**
  String get libraryAlbumsEmptySubtitle;

  /// No description provided for @libraryAlbumsErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Albums'**
  String get libraryAlbumsErrorTitle;

  /// No description provided for @libraryAlbumsByYearEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Albums with Year Data'**
  String get libraryAlbumsByYearEmptyTitle;

  /// No description provided for @libraryAlbumsByYearEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sync more metadata or change filters to browse by year.'**
  String get libraryAlbumsByYearEmptySubtitle;

  /// No description provided for @sortPillLabel.
  ///
  /// In en, this message translates to:
  /// **'Sort'**
  String get sortPillLabel;

  /// No description provided for @libraryAlbumsSortLabel.
  ///
  /// In en, this message translates to:
  /// **'Sort Albums By'**
  String get libraryAlbumsSortLabel;

  /// No description provided for @libraryAlbumsPagingProgress.
  ///
  /// In en, this message translates to:
  /// **'Loaded {loaded} of {total, plural, =1{1 album} other{{total} albums}}'**
  String libraryAlbumsPagingProgress(int loaded, int total);

  /// No description provided for @librarySortRecentlyAdded.
  ///
  /// In en, this message translates to:
  /// **'Recently Added'**
  String get librarySortRecentlyAdded;

  /// No description provided for @librarySortNewest.
  ///
  /// In en, this message translates to:
  /// **'Newest (Year)'**
  String get librarySortNewest;

  /// No description provided for @librarySortByYear.
  ///
  /// In en, this message translates to:
  /// **'By Year'**
  String get librarySortByYear;

  /// No description provided for @librarySortName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get librarySortName;

  /// No description provided for @librarySortArtist.
  ///
  /// In en, this message translates to:
  /// **'Artist'**
  String get librarySortArtist;

  /// No description provided for @libraryArtistMenuOpen.
  ///
  /// In en, this message translates to:
  /// **'Open Artist'**
  String get libraryArtistMenuOpen;

  /// No description provided for @libraryAlbumMenuOpen.
  ///
  /// In en, this message translates to:
  /// **'Open Album'**
  String get libraryAlbumMenuOpen;

  /// No description provided for @librarySongMenuPlayNow.
  ///
  /// In en, this message translates to:
  /// **'Play Now'**
  String get librarySongMenuPlayNow;

  /// No description provided for @librarySongMenuAddToQueue.
  ///
  /// In en, this message translates to:
  /// **'Add to Queue'**
  String get librarySongMenuAddToQueue;

  /// No description provided for @librarySongMenuPlayNext.
  ///
  /// In en, this message translates to:
  /// **'Play Next'**
  String get librarySongMenuPlayNext;

  /// No description provided for @librarySongMenuOpenAlbum.
  ///
  /// In en, this message translates to:
  /// **'Open Album'**
  String get librarySongMenuOpenAlbum;

  /// No description provided for @librarySongMenuOpenArtist.
  ///
  /// In en, this message translates to:
  /// **'Open Artist'**
  String get librarySongMenuOpenArtist;

  /// No description provided for @librarySongAddedToQueue.
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" added to queue.'**
  String librarySongAddedToQueue(Object title);

  /// No description provided for @librarySongPlayNextQueued.
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" added to play next.'**
  String librarySongPlayNextQueued(Object title);

  /// No description provided for @artistCardAlbumCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 album} other{{count} albums}}'**
  String artistCardAlbumCount(int count);

  /// No description provided for @artistDetailTitle.
  ///
  /// In en, this message translates to:
  /// **'Artist'**
  String get artistDetailTitle;

  /// No description provided for @artistDetailNotFoundTitle.
  ///
  /// In en, this message translates to:
  /// **'Artist Not Found'**
  String get artistDetailNotFoundTitle;

  /// No description provided for @artistDetailNotFoundSubtitle.
  ///
  /// In en, this message translates to:
  /// **'This artist is not available in local data.'**
  String get artistDetailNotFoundSubtitle;

  /// No description provided for @artistDetailAlbumCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 album} other{{count} albums}}'**
  String artistDetailAlbumCount(int count);

  /// No description provided for @artistDetailAlbumsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Albums for This Artist'**
  String get artistDetailAlbumsEmptyTitle;

  /// No description provided for @artistDetailAlbumsEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sync your library to load artist albums.'**
  String get artistDetailAlbumsEmptySubtitle;

  /// No description provided for @artistDetailAlbumsSection.
  ///
  /// In en, this message translates to:
  /// **'Albums'**
  String get artistDetailAlbumsSection;

  /// No description provided for @artistDetailFeaturedSection.
  ///
  /// In en, this message translates to:
  /// **'Featured In'**
  String get artistDetailFeaturedSection;

  /// No description provided for @artistDetailBioSection.
  ///
  /// In en, this message translates to:
  /// **'Biography'**
  String get artistDetailBioSection;

  /// No description provided for @artistDetailSimilarSection.
  ///
  /// In en, this message translates to:
  /// **'Similar Artists'**
  String get artistDetailSimilarSection;

  /// No description provided for @artistDetailFansAlsoLikeSection.
  ///
  /// In en, this message translates to:
  /// **'Fans Also Like'**
  String get artistDetailFansAlsoLikeSection;

  /// No description provided for @artistDetailMissingAlbumsSection.
  ///
  /// In en, this message translates to:
  /// **'Missing Albums'**
  String get artistDetailMissingAlbumsSection;

  /// Deezer fans of the artist, after the album count in the artist page header. The number is compact, such as 4.1M.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 fan on Deezer} other{{count} fans on Deezer}}'**
  String artistDetailFanCount(int count);

  /// Small credit under a section title whose content comes from Deezer, such as similar artists or new releases. Deezer is a product name.
  ///
  /// In en, this message translates to:
  /// **'From Deezer'**
  String get sourceFromDeezer;

  /// Small credit under a section title whose content comes from Last.fm; tapping it opens the artist on Last.fm. Last.fm is a product name.
  ///
  /// In en, this message translates to:
  /// **'From Last.fm'**
  String get sourceFromLastFm;

  /// Small credit under the artist page's top songs when the list combines Deezer and Last.fm; tapping it opens the artist on Last.fm.
  ///
  /// In en, this message translates to:
  /// **'From Deezer and Last.fm'**
  String get sourceFromDeezerAndLastFm;

  /// No description provided for @deezerReleaseTypeAlbum.
  ///
  /// In en, this message translates to:
  /// **'Album'**
  String get deezerReleaseTypeAlbum;

  /// No description provided for @deezerReleaseTypeEp.
  ///
  /// In en, this message translates to:
  /// **'EP'**
  String get deezerReleaseTypeEp;

  /// No description provided for @deezerReleaseTypeSingle.
  ///
  /// In en, this message translates to:
  /// **'Single'**
  String get deezerReleaseTypeSingle;

  /// No description provided for @deezerReleaseTypeCompilation.
  ///
  /// In en, this message translates to:
  /// **'Compilation'**
  String get deezerReleaseTypeCompilation;

  /// No description provided for @artistDetailAlbumsErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Artist Albums'**
  String get artistDetailAlbumsErrorTitle;

  /// No description provided for @artistDetailLoadErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Artist Details'**
  String get artistDetailLoadErrorTitle;

  /// No description provided for @artistDetailLoadingLabel.
  ///
  /// In en, this message translates to:
  /// **'Loading Artist Details'**
  String get artistDetailLoadingLabel;

  /// Shown while an artist from the server's remote catalogue (such as a Deezer-backed server) is fetched before its page can show.
  ///
  /// In en, this message translates to:
  /// **'Loading Remote Artist…'**
  String get artistDetailLoadingRemote;

  /// Shown while an artist the library has not stored yet is fetched from the server before its page can show.
  ///
  /// In en, this message translates to:
  /// **'Loading Artist…'**
  String get artistDetailLoadingServer;

  /// No description provided for @artistDetailLoadFailedTitle.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load This Artist'**
  String get artistDetailLoadFailedTitle;

  /// No description provided for @artistDetailRefreshError.
  ///
  /// In en, this message translates to:
  /// **'Could not refresh this artist. Check your connection and try again.'**
  String get artistDetailRefreshError;

  /// Under 'Could Not Load This Artist/Album' when the server did not return a remote or unsynced artist or album.
  ///
  /// In en, this message translates to:
  /// **'Your server could not provide it right now.'**
  String get detailLoadFailedMessage;

  /// Fallback action on an artist or album page that could not be loaded: searches for the artist or album by name.
  ///
  /// In en, this message translates to:
  /// **'Search for {name}'**
  String detailSearchFor(String name);

  /// No description provided for @detailRefreshAction.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get detailRefreshAction;

  /// No description provided for @artistTopTracksSection.
  ///
  /// In en, this message translates to:
  /// **'Top Tracks'**
  String get artistTopTracksSection;

  /// No description provided for @artistTopTracksShowMore.
  ///
  /// In en, this message translates to:
  /// **'Show More'**
  String get artistTopTracksShowMore;

  /// No description provided for @artistTopTracksShowLess.
  ///
  /// In en, this message translates to:
  /// **'Show Less'**
  String get artistTopTracksShowLess;

  /// Formatted listener count for a Last.fm top track, e.g. '1.2M listeners'.
  ///
  /// In en, this message translates to:
  /// **'{count} listeners'**
  String artistTopTracksListeners(String count);

  /// No description provided for @artistTopTracksNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'Track not available in your library.'**
  String get artistTopTracksNotAvailable;

  /// No description provided for @artistTopTracksPlayError.
  ///
  /// In en, this message translates to:
  /// **'Could not play track. Try again.'**
  String get artistTopTracksPlayError;

  /// No description provided for @artistTopTracksPlaylistTitle.
  ///
  /// In en, this message translates to:
  /// **'This Is {artist}'**
  String artistTopTracksPlaylistTitle(String artist);

  /// No description provided for @artistTopTracksPlaylistEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Top Tracks'**
  String get artistTopTracksPlaylistEmptyTitle;

  /// No description provided for @artistTopTracksPlaylistEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'No top songs are available for this artist.'**
  String get artistTopTracksPlaylistEmptySubtitle;

  /// No description provided for @artistTopTracksPlaylistErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Failed to Load Top Tracks'**
  String get artistTopTracksPlaylistErrorTitle;

  /// No description provided for @albumDetailTitle.
  ///
  /// In en, this message translates to:
  /// **'Album'**
  String get albumDetailTitle;

  /// No description provided for @albumDetailUnknownArtist.
  ///
  /// In en, this message translates to:
  /// **'Unknown artist'**
  String get albumDetailUnknownArtist;

  /// No description provided for @albumDetailTracksEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Tracks for This Album'**
  String get albumDetailTracksEmptyTitle;

  /// No description provided for @albumDetailTracksEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sync your library to load album tracks.'**
  String get albumDetailTracksEmptySubtitle;

  /// No description provided for @albumDetailLikedTracksEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Liked Tracks in This Album'**
  String get albumDetailLikedTracksEmptyTitle;

  /// No description provided for @albumDetailLikedTracksEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'None of the tracks in this album have been liked yet.'**
  String get albumDetailLikedTracksEmptySubtitle;

  /// No description provided for @playlistDetailLikedTracksEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Liked Tracks in This Playlist'**
  String get playlistDetailLikedTracksEmptyTitle;

  /// No description provided for @playlistDetailLikedTracksEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'None of the tracks in this playlist have been liked yet.'**
  String get playlistDetailLikedTracksEmptySubtitle;

  /// No description provided for @albumDetailShowAllTracksAction.
  ///
  /// In en, this message translates to:
  /// **'Show All Tracks'**
  String get albumDetailShowAllTracksAction;

  /// No description provided for @albumDetailFiltersEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Tracks Match the Filters'**
  String get albumDetailFiltersEmptyTitle;

  /// Label above the filter chips in the album detail screen
  ///
  /// In en, this message translates to:
  /// **'Filters'**
  String get albumDetailFilterLabel;

  /// No description provided for @albumDetailRefreshError.
  ///
  /// In en, this message translates to:
  /// **'Could not refresh this album. Check your connection and try again.'**
  String get albumDetailRefreshError;

  /// Shown while an album from the server's remote catalogue (such as a Deezer-backed server) and its tracks are fetched before its page can show.
  ///
  /// In en, this message translates to:
  /// **'Loading Remote Album…'**
  String get albumDetailLoadingRemote;

  /// Shown while an album the library has not stored yet is fetched from the server before its page can show.
  ///
  /// In en, this message translates to:
  /// **'Loading Album…'**
  String get albumDetailLoadingServer;

  /// No description provided for @albumDetailLoadFailedTitle.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load This Album'**
  String get albumDetailLoadFailedTitle;

  /// No description provided for @albumDetailPlayAction.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get albumDetailPlayAction;

  /// No description provided for @albumDetailShuffleAction.
  ///
  /// In en, this message translates to:
  /// **'Shuffle'**
  String get albumDetailShuffleAction;

  /// No description provided for @albumDetailStarAction.
  ///
  /// In en, this message translates to:
  /// **'Like'**
  String get albumDetailStarAction;

  /// No description provided for @albumDetailDownloadAction.
  ///
  /// In en, this message translates to:
  /// **'Download Album'**
  String get albumDetailDownloadAction;

  /// No description provided for @albumDetailStarFailure.
  ///
  /// In en, this message translates to:
  /// **'Could not update like status.'**
  String get albumDetailStarFailure;

  /// No description provided for @albumDetailAboutSection.
  ///
  /// In en, this message translates to:
  /// **'About This Album'**
  String get albumDetailAboutSection;

  /// No description provided for @albumDetailAboutCredit.
  ///
  /// In en, this message translates to:
  /// **'Notes from your server. Links open in the browser.'**
  String get albumDetailAboutCredit;

  /// No description provided for @albumDetailMenuShowAlbumArt.
  ///
  /// In en, this message translates to:
  /// **'Show Album Art'**
  String get albumDetailMenuShowAlbumArt;

  /// No description provided for @albumDetailTitleCopied.
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get albumDetailTitleCopied;

  /// No description provided for @albumDetailLastFm.
  ///
  /// In en, this message translates to:
  /// **'Last.fm'**
  String get albumDetailLastFm;

  /// No description provided for @albumDetailMusicBrainz.
  ///
  /// In en, this message translates to:
  /// **'MusicBrainz'**
  String get albumDetailMusicBrainz;

  /// No description provided for @albumDetailDiscHeader.
  ///
  /// In en, this message translates to:
  /// **'Disc {number}'**
  String albumDetailDiscHeader(int number);

  /// No description provided for @miniPlayerUnknownTrack.
  ///
  /// In en, this message translates to:
  /// **'Unknown track'**
  String get miniPlayerUnknownTrack;

  /// No description provided for @miniPlayerUnknownArtist.
  ///
  /// In en, this message translates to:
  /// **'Unknown artist'**
  String get miniPlayerUnknownArtist;

  /// No description provided for @miniPlayerPlay.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get miniPlayerPlay;

  /// No description provided for @miniPlayerPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get miniPlayerPause;

  /// No description provided for @miniPlayerSkipNext.
  ///
  /// In en, this message translates to:
  /// **'Skip to Next'**
  String get miniPlayerSkipNext;

  /// No description provided for @playbackBootstrapRecoveryTitle.
  ///
  /// In en, this message translates to:
  /// **'Navis Is Taking Longer Than Usual'**
  String get playbackBootstrapRecoveryTitle;

  /// No description provided for @playbackBootstrapRecoverySubtitle.
  ///
  /// In en, this message translates to:
  /// **'You can restart Navis, copy details, or sign out.'**
  String get playbackBootstrapRecoverySubtitle;

  /// No description provided for @playbackRecoveryRestart.
  ///
  /// In en, this message translates to:
  /// **'Restart Navis'**
  String get playbackRecoveryRestart;

  /// No description provided for @startupCopyDetails.
  ///
  /// In en, this message translates to:
  /// **'Copy Details'**
  String get startupCopyDetails;

  /// No description provided for @startupDetailsCopied.
  ///
  /// In en, this message translates to:
  /// **'Startup details copied'**
  String get startupDetailsCopied;

  /// No description provided for @playbackRecoveryRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry Playback'**
  String get playbackRecoveryRetry;

  /// No description provided for @playbackRecoveryResetCache.
  ///
  /// In en, this message translates to:
  /// **'Reset Library Cache and Retry'**
  String get playbackRecoveryResetCache;

  /// No description provided for @playbackRecoveryResetConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset Library Cache?'**
  String get playbackRecoveryResetConfirmTitle;

  /// No description provided for @playbackRecoveryResetConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes your streaming cache, cover art cache, and local library metadata. Downloaded music and your sign-in will be kept.'**
  String get playbackRecoveryResetConfirmBody;

  /// No description provided for @playbackRecoveryResetConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Reset Cache'**
  String get playbackRecoveryResetConfirmAction;

  /// No description provided for @playbackRecoveryWipeConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Sign Out and Clear Local Data?'**
  String get playbackRecoveryWipeConfirmTitle;

  /// No description provided for @playbackRecoveryWipeConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes your sign-in, downloaded music, caches, library metadata, and history from this device, including playlists and radio stations saved on this device.'**
  String get playbackRecoveryWipeConfirmBody;

  /// No description provided for @playbackRecoveryWipeConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Clear Local Data'**
  String get playbackRecoveryWipeConfirmAction;

  /// No description provided for @playbackRecoveryActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not complete playback recovery. Try again.'**
  String get playbackRecoveryActionFailed;

  /// No description provided for @playbackRecoverySheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Playback Unavailable'**
  String get playbackRecoverySheetTitle;

  /// No description provided for @playbackRecoverySheetSubtitle.
  ///
  /// In en, this message translates to:
  /// **'You can keep browsing Navis. Choose a recovery action before trying playback again.'**
  String get playbackRecoverySheetSubtitle;

  /// No description provided for @playbackUnavailableInitializing.
  ///
  /// In en, this message translates to:
  /// **'Playback is still initializing. Try again in a moment.'**
  String get playbackUnavailableInitializing;

  /// No description provided for @playbackUnavailableStartupFailed.
  ///
  /// In en, this message translates to:
  /// **'Playback is restarting. Try again in a moment.'**
  String get playbackUnavailableStartupFailed;

  /// No description provided for @playbackUnavailableSource.
  ///
  /// In en, this message translates to:
  /// **'Could not resolve an audio source. Check server session and connection.'**
  String get playbackUnavailableSource;

  /// No description provided for @playbackUnavailableGeneric.
  ///
  /// In en, this message translates to:
  /// **'Playback is unavailable right now.'**
  String get playbackUnavailableGeneric;

  /// No description provided for @playbackActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Playback action failed. Please try again.'**
  String get playbackActionFailed;

  /// No description provided for @playbackSongDidNotStart.
  ///
  /// In en, this message translates to:
  /// **'Could not play {title}. Try again.'**
  String playbackSongDidNotStart(String title);

  /// No description provided for @aboutCopyPlaybackTrace.
  ///
  /// In en, this message translates to:
  /// **'Copy Playback Trace'**
  String get aboutCopyPlaybackTrace;

  /// No description provided for @aboutCopyPlaybackTraceSub.
  ///
  /// In en, this message translates to:
  /// **'Copies recent playback events for a bug report. No passwords or server address.'**
  String get aboutCopyPlaybackTraceSub;

  /// No description provided for @aboutPlaybackTraceCopied.
  ///
  /// In en, this message translates to:
  /// **'Playback trace copied'**
  String get aboutPlaybackTraceCopied;

  /// No description provided for @aboutSavePlaybackTrace.
  ///
  /// In en, this message translates to:
  /// **'Save Playback Trace'**
  String get aboutSavePlaybackTrace;

  /// No description provided for @aboutSavePlaybackTraceSub.
  ///
  /// In en, this message translates to:
  /// **'Save the full trace as a file when copying cuts it short'**
  String get aboutSavePlaybackTraceSub;

  /// No description provided for @aboutPlaybackTraceSaved.
  ///
  /// In en, this message translates to:
  /// **'Playback trace saved'**
  String get aboutPlaybackTraceSaved;

  /// No description provided for @aboutSaveRecentLogs.
  ///
  /// In en, this message translates to:
  /// **'Save Recent Logs'**
  String get aboutSaveRecentLogs;

  /// No description provided for @aboutSaveRecentLogsSub.
  ///
  /// In en, this message translates to:
  /// **'Save recent warnings and errors as a text file for a bug report. Server addresses and credentials are removed.'**
  String get aboutSaveRecentLogsSub;

  /// No description provided for @aboutRecentLogsSaved.
  ///
  /// In en, this message translates to:
  /// **'Recent logs saved'**
  String get aboutRecentLogsSaved;

  /// No description provided for @commonLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading…'**
  String get commonLoading;

  /// No description provided for @queueTitle.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get queueTitle;

  /// No description provided for @sidePanelInfoTab.
  ///
  /// In en, this message translates to:
  /// **'Info'**
  String get sidePanelInfoTab;

  /// No description provided for @queueUnknownTrack.
  ///
  /// In en, this message translates to:
  /// **'Unknown track'**
  String get queueUnknownTrack;

  /// Label revealed behind a Queue row as it is swiped left, and the screen-reader action that removes the row.
  ///
  /// In en, this message translates to:
  /// **'Remove from Queue'**
  String get queueSwipeRemoveLabel;

  /// Notice after a song is removed from the Queue; has an Undo action.
  ///
  /// In en, this message translates to:
  /// **'Removed “{title}”'**
  String queueRemovedNotice(String title);

  /// No description provided for @queueUnavailableTrackDescription.
  ///
  /// In en, this message translates to:
  /// **'This track is no longer available in your library.'**
  String get queueUnavailableTrackDescription;

  /// No description provided for @queueUnknownArtist.
  ///
  /// In en, this message translates to:
  /// **'Unknown artist'**
  String get queueUnknownArtist;

  /// No description provided for @queueTrackLoadError.
  ///
  /// In en, this message translates to:
  /// **'Error loading track'**
  String get queueTrackLoadError;

  /// No description provided for @queueTrackLoadErrorDescription.
  ///
  /// In en, this message translates to:
  /// **'This track couldn\'t be loaded. You can remove it from the queue or try again later.'**
  String get queueTrackLoadErrorDescription;

  /// No description provided for @queueClearAction.
  ///
  /// In en, this message translates to:
  /// **'Clear Queue'**
  String get queueClearAction;

  /// No description provided for @queueClearShortAction.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get queueClearShortAction;

  /// No description provided for @queueClearConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Clear Queue?'**
  String get queueClearConfirmTitle;

  /// No description provided for @queueClearConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'This will remove all tracks from the queue.'**
  String get queueClearConfirmMessage;

  /// No description provided for @queueEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Queue Is Empty'**
  String get queueEmptyTitle;

  /// No description provided for @queueEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Add tracks to start playing.'**
  String get queueEmptySubtitle;

  /// No description provided for @cancelAction.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancelAction;

  /// No description provided for @nowPlayingTitle.
  ///
  /// In en, this message translates to:
  /// **'Now Playing'**
  String get nowPlayingTitle;

  /// No description provided for @nowPlayingUnknownTrack.
  ///
  /// In en, this message translates to:
  /// **'Unknown track'**
  String get nowPlayingUnknownTrack;

  /// No description provided for @nowPlayingUnknownArtist.
  ///
  /// In en, this message translates to:
  /// **'Unknown artist'**
  String get nowPlayingUnknownArtist;

  /// No description provided for @nowPlayingUnknownAlbum.
  ///
  /// In en, this message translates to:
  /// **'Unknown album'**
  String get nowPlayingUnknownAlbum;

  /// No description provided for @nowPlayingShuffle.
  ///
  /// In en, this message translates to:
  /// **'Shuffle'**
  String get nowPlayingShuffle;

  /// No description provided for @nowPlayingShuffleOff.
  ///
  /// In en, this message translates to:
  /// **'Shuffle Off'**
  String get nowPlayingShuffleOff;

  /// No description provided for @queueShuffleOnStatus.
  ///
  /// In en, this message translates to:
  /// **'{queue}, shuffle on'**
  String queueShuffleOnStatus(String queue);

  /// No description provided for @nowPlayingPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous'**
  String get nowPlayingPrevious;

  /// No description provided for @nowPlayingRestartCurrent.
  ///
  /// In en, this message translates to:
  /// **'Restarting current track'**
  String get nowPlayingRestartCurrent;

  /// No description provided for @nowPlayingPlay.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get nowPlayingPlay;

  /// No description provided for @nowPlayingPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get nowPlayingPause;

  /// No description provided for @nowPlayingNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get nowPlayingNext;

  /// No description provided for @macosMenuControls.
  ///
  /// In en, this message translates to:
  /// **'Controls'**
  String get macosMenuControls;

  /// No description provided for @nowPlayingNoNextTrack.
  ///
  /// In en, this message translates to:
  /// **'No next track'**
  String get nowPlayingNoNextTrack;

  /// No description provided for @nowPlayingRepeatOff.
  ///
  /// In en, this message translates to:
  /// **'Repeat Off'**
  String get nowPlayingRepeatOff;

  /// No description provided for @nowPlayingRepeatAll.
  ///
  /// In en, this message translates to:
  /// **'Repeat All'**
  String get nowPlayingRepeatAll;

  /// No description provided for @nowPlayingRepeatOne.
  ///
  /// In en, this message translates to:
  /// **'Repeat One'**
  String get nowPlayingRepeatOne;

  /// No description provided for @nowPlayingLyrics.
  ///
  /// In en, this message translates to:
  /// **'Lyrics'**
  String get nowPlayingLyrics;

  /// No description provided for @nowPlayingFullScreenLyrics.
  ///
  /// In en, this message translates to:
  /// **'Full-Screen Lyrics'**
  String get nowPlayingFullScreenLyrics;

  /// No description provided for @nowPlayingQueue.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get nowPlayingQueue;

  /// No description provided for @nowPlayingUpNextTitle.
  ///
  /// In en, this message translates to:
  /// **'Up Next'**
  String get nowPlayingUpNextTitle;

  /// No description provided for @nowPlayingUpNextEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nothing Up Next'**
  String get nowPlayingUpNextEmpty;

  /// No description provided for @queueHistoryPlayed.
  ///
  /// In en, this message translates to:
  /// **'History · {count} played'**
  String queueHistoryPlayed(int count);

  /// No description provided for @nowPlayingQueueCollapse.
  ///
  /// In en, this message translates to:
  /// **'Collapse Queue'**
  String get nowPlayingQueueCollapse;

  /// No description provided for @nowPlayingQueueExpand.
  ///
  /// In en, this message translates to:
  /// **'Expand Queue'**
  String get nowPlayingQueueExpand;

  /// No description provided for @nowPlayingQueuePeek.
  ///
  /// In en, this message translates to:
  /// **'Show Up Next'**
  String get nowPlayingQueuePeek;

  /// No description provided for @nowPlayingUpNextCollapsed.
  ///
  /// In en, this message translates to:
  /// **'Collapsed'**
  String get nowPlayingUpNextCollapsed;

  /// No description provided for @nowPlayingUpNextExpanded.
  ///
  /// In en, this message translates to:
  /// **'Expanded'**
  String get nowPlayingUpNextExpanded;

  /// No description provided for @nowPlayingQueuePosition.
  ///
  /// In en, this message translates to:
  /// **'Playing {current} of {total}'**
  String nowPlayingQueuePosition(int current, int total);

  /// No description provided for @nowPlayingQueuePositionShort.
  ///
  /// In en, this message translates to:
  /// **'{current} of {total}'**
  String nowPlayingQueuePositionShort(int current, int total);

  /// No description provided for @nowPlayingInstantMix.
  ///
  /// In en, this message translates to:
  /// **'Start Instant Mix'**
  String get nowPlayingInstantMix;

  /// No description provided for @nowPlayingInstantMixLabel.
  ///
  /// In en, this message translates to:
  /// **'Instant Mix'**
  String get nowPlayingInstantMixLabel;

  /// No description provided for @nowPlayingInstantMixUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Your server doesn\'t support Instant Mix.'**
  String get nowPlayingInstantMixUnsupported;

  /// No description provided for @nowPlayingInstantMixError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start Instant Mix.'**
  String get nowPlayingInstantMixError;

  /// No description provided for @nowPlayingSameVibesLabel.
  ///
  /// In en, this message translates to:
  /// **'Same Vibes'**
  String get nowPlayingSameVibesLabel;

  /// No description provided for @nowPlayingSameVibesUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Your server doesn\'t support similar-track lookups.'**
  String get nowPlayingSameVibesUnsupported;

  /// No description provided for @nowPlayingSameVibesError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start Same Vibes.'**
  String get nowPlayingSameVibesError;

  /// No description provided for @nowPlayingMore.
  ///
  /// In en, this message translates to:
  /// **'More Options'**
  String get nowPlayingMore;

  /// No description provided for @nowPlayingGoToAlbum.
  ///
  /// In en, this message translates to:
  /// **'Go to Album'**
  String get nowPlayingGoToAlbum;

  /// No description provided for @nowPlayingGoToArtist.
  ///
  /// In en, this message translates to:
  /// **'Go to Artist'**
  String get nowPlayingGoToArtist;

  /// No description provided for @nowPlayingAudioQuality.
  ///
  /// In en, this message translates to:
  /// **'Audio Quality'**
  String get nowPlayingAudioQuality;

  /// No description provided for @nowPlayingTranscodedPlayback.
  ///
  /// In en, this message translates to:
  /// **'Transcoded Playback'**
  String get nowPlayingTranscodedPlayback;

  /// No description provided for @nowPlayingReleaseDate.
  ///
  /// In en, this message translates to:
  /// **'Release Date'**
  String get nowPlayingReleaseDate;

  /// No description provided for @lyricsTitle.
  ///
  /// In en, this message translates to:
  /// **'Lyrics'**
  String get lyricsTitle;

  /// No description provided for @lyricsInstrumental.
  ///
  /// In en, this message translates to:
  /// **'Instrumental'**
  String get lyricsInstrumental;

  /// No description provided for @lyricsNoneAvailable.
  ///
  /// In en, this message translates to:
  /// **'No Lyrics Available'**
  String get lyricsNoneAvailable;

  /// No description provided for @lyricsError.
  ///
  /// In en, this message translates to:
  /// **'Could not load lyrics. Check your connection.'**
  String get lyricsError;

  /// No description provided for @lyricsUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Lyrics not supported by this server.'**
  String get lyricsUnsupported;

  /// No description provided for @lyricsSourceServerSynced.
  ///
  /// In en, this message translates to:
  /// **'Lyrics source: Server (synced)'**
  String get lyricsSourceServerSynced;

  /// No description provided for @lyricsSourceServerPlain.
  ///
  /// In en, this message translates to:
  /// **'Lyrics source: Server'**
  String get lyricsSourceServerPlain;

  /// No description provided for @lyricsSourceLrclibSynced.
  ///
  /// In en, this message translates to:
  /// **'Lyrics source: LRCLIB (synced)'**
  String get lyricsSourceLrclibSynced;

  /// No description provided for @lyricsSourceLrclibPlain.
  ///
  /// In en, this message translates to:
  /// **'Lyrics source: LRCLIB'**
  String get lyricsSourceLrclibPlain;

  /// No description provided for @lyricsAttributionLrclib.
  ///
  /// In en, this message translates to:
  /// **'Lyrics provided by LRCLIB'**
  String get lyricsAttributionLrclib;

  /// No description provided for @ratingTitle.
  ///
  /// In en, this message translates to:
  /// **'Rating'**
  String get ratingTitle;

  /// No description provided for @ratingHint.
  ///
  /// In en, this message translates to:
  /// **'Tap a star to set or clear'**
  String get ratingHint;

  /// No description provided for @ratingNoValue.
  ///
  /// In en, this message translates to:
  /// **'No Rating'**
  String get ratingNoValue;

  /// No description provided for @ratingNotLiked.
  ///
  /// In en, this message translates to:
  /// **'Not Liked'**
  String get ratingNotLiked;

  /// No description provided for @ratingActionLabel.
  ///
  /// In en, this message translates to:
  /// **'Rate'**
  String get ratingActionLabel;

  /// No description provided for @ratingValueShort.
  ///
  /// In en, this message translates to:
  /// **'{rating}/5'**
  String ratingValueShort(int rating);

  /// No description provided for @ratingStarLabel.
  ///
  /// In en, this message translates to:
  /// **'Rate {count, plural, =1{1 star} other{{count} stars}}'**
  String ratingStarLabel(int count);

  /// No description provided for @ratingUpdateFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not update rating.'**
  String get ratingUpdateFailed;

  /// No description provided for @queueSaveAsPlaylist.
  ///
  /// In en, this message translates to:
  /// **'Save as Playlist'**
  String get queueSaveAsPlaylist;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search artists, albums, songs...'**
  String get searchHint;

  /// No description provided for @quickSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search library...'**
  String get quickSearchHint;

  /// No description provided for @quickSearchSubmitTooltip.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get quickSearchSubmitTooltip;

  /// No description provided for @quickSearchEverything.
  ///
  /// In en, this message translates to:
  /// **'Search Everything'**
  String get quickSearchEverything;

  /// No description provided for @quickSearchKeyEnter.
  ///
  /// In en, this message translates to:
  /// **'Enter'**
  String get quickSearchKeyEnter;

  /// No description provided for @quickSearchKeyEsc.
  ///
  /// In en, this message translates to:
  /// **'Esc'**
  String get quickSearchKeyEsc;

  /// No description provided for @quickSearchFooterSearch.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get quickSearchFooterSearch;

  /// No description provided for @quickSearchFooterShowAll.
  ///
  /// In en, this message translates to:
  /// **'Show all results in Search'**
  String get quickSearchFooterShowAll;

  /// No description provided for @quickSearchFooterOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get quickSearchFooterOpen;

  /// No description provided for @quickSearchFooterClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get quickSearchFooterClose;

  /// Screen-reader label of a keyboard hint in the quick-search footer, such as 'Enter: Search'.
  ///
  /// In en, this message translates to:
  /// **'{key}: {action}'**
  String quickSearchFooterHintSemantics(String key, String action);

  /// No description provided for @instantRadioAction.
  ///
  /// In en, this message translates to:
  /// **'Instant Radio'**
  String get instantRadioAction;

  /// No description provided for @homeMoreShelvesFooter.
  ///
  /// In en, this message translates to:
  /// **'More shelves appear as you listen.'**
  String get homeMoreShelvesFooter;

  /// No description provided for @instantRadioLoading.
  ///
  /// In en, this message translates to:
  /// **'Starting radio…'**
  String get instantRadioLoading;

  /// No description provided for @instantRadioStop.
  ///
  /// In en, this message translates to:
  /// **'Stop Radio'**
  String get instantRadioStop;

  /// No description provided for @instantRadioEmpty.
  ///
  /// In en, this message translates to:
  /// **'No playable songs match these filters.'**
  String get instantRadioEmpty;

  /// No description provided for @instantRadioError.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t start radio. Check your connection or try again.'**
  String get instantRadioError;

  /// No description provided for @instantRadioFallback.
  ///
  /// In en, this message translates to:
  /// **'Radio is using music from your library.'**
  String get instantRadioFallback;

  /// No description provided for @instantRadioRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry Radio'**
  String get instantRadioRetry;

  /// No description provided for @sameVibesInvalidKey.
  ///
  /// In en, this message translates to:
  /// **'Last.fm rejected the API key. Update it in Settings and retry.'**
  String get sameVibesInvalidKey;

  /// No description provided for @sameVibesRateLimited.
  ///
  /// In en, this message translates to:
  /// **'Last.fm is limiting requests. Try again later.'**
  String get sameVibesRateLimited;

  /// No description provided for @searchRecentTitle.
  ///
  /// In en, this message translates to:
  /// **'Recent Searches'**
  String get searchRecentTitle;

  /// No description provided for @searchClearRecent.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get searchClearRecent;

  /// No description provided for @searchRemoveRecent.
  ///
  /// In en, this message translates to:
  /// **'Remove {query}'**
  String searchRemoveRecent(String query);

  /// No description provided for @searchClearQuery.
  ///
  /// In en, this message translates to:
  /// **'Clear Search'**
  String get searchClearQuery;

  /// No description provided for @searchNoResultsForQuery.
  ///
  /// In en, this message translates to:
  /// **'No results for \"{query}\"'**
  String searchNoResultsForQuery(String query);

  /// No description provided for @searchNoResultsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Try a different search term.'**
  String get searchNoResultsSubtitle;

  /// No description provided for @searchLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Search Results'**
  String get searchLoadError;

  /// No description provided for @searchTopResultsSection.
  ///
  /// In en, this message translates to:
  /// **'Top Results'**
  String get searchTopResultsSection;

  /// No description provided for @searchTopArtist.
  ///
  /// In en, this message translates to:
  /// **'Artist'**
  String get searchTopArtist;

  /// No description provided for @searchTopArtistAlbums.
  ///
  /// In en, this message translates to:
  /// **'Artist · {count, plural, =1{1 album} other{{count} albums}}'**
  String searchTopArtistAlbums(int count);

  /// No description provided for @searchTopAlbum.
  ///
  /// In en, this message translates to:
  /// **'Album'**
  String get searchTopAlbum;

  /// No description provided for @searchTopAlbumYear.
  ///
  /// In en, this message translates to:
  /// **'Album · {year}'**
  String searchTopAlbumYear(String year);

  /// No description provided for @searchTopSong.
  ///
  /// In en, this message translates to:
  /// **'Song'**
  String get searchTopSong;

  /// No description provided for @searchTopSongDuration.
  ///
  /// In en, this message translates to:
  /// **'Song · {duration}'**
  String searchTopSongDuration(String duration);

  /// No description provided for @searchTopSongAlbum.
  ///
  /// In en, this message translates to:
  /// **'Song · {album}'**
  String searchTopSongAlbum(String album);

  /// No description provided for @searchTopSongAlbumDuration.
  ///
  /// In en, this message translates to:
  /// **'Song · {album} · {duration}'**
  String searchTopSongAlbumDuration(String album, String duration);

  /// No description provided for @searchArtistsSection.
  ///
  /// In en, this message translates to:
  /// **'Artists'**
  String get searchArtistsSection;

  /// No description provided for @searchAlbumsSection.
  ///
  /// In en, this message translates to:
  /// **'Albums'**
  String get searchAlbumsSection;

  /// No description provided for @searchSongsSection.
  ///
  /// In en, this message translates to:
  /// **'Songs'**
  String get searchSongsSection;

  /// No description provided for @searchPlaylistsSection.
  ///
  /// In en, this message translates to:
  /// **'Playlists'**
  String get searchPlaylistsSection;

  /// No description provided for @searchRadioSection.
  ///
  /// In en, this message translates to:
  /// **'Radio'**
  String get searchRadioSection;

  /// No description provided for @searchShowAll.
  ///
  /// In en, this message translates to:
  /// **'Show All'**
  String get searchShowAll;

  /// No description provided for @searchAlbumCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 album} other{{count} albums}}'**
  String searchAlbumCount(int count);

  /// No description provided for @searchPlayNext.
  ///
  /// In en, this message translates to:
  /// **'Play Next'**
  String get searchPlayNext;

  /// No description provided for @searchAddToQueue.
  ///
  /// In en, this message translates to:
  /// **'Add to Queue'**
  String get searchAddToQueue;

  /// No description provided for @searchFilterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get searchFilterAll;

  /// No description provided for @searchLocalOfflineBanner.
  ///
  /// In en, this message translates to:
  /// **'Searching local library (offline)'**
  String get searchLocalOfflineBanner;

  /// No description provided for @playlistsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No Playlists Yet'**
  String get playlistsEmpty;

  /// No description provided for @playlistsEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Create a playlist to get started.'**
  String get playlistsEmptySubtitle;

  /// No description provided for @playlistsLoadError.
  ///
  /// In en, this message translates to:
  /// **'Failed to load playlists'**
  String get playlistsLoadError;

  /// No description provided for @entityTotalDurationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String entityTotalDurationMinutes(int minutes);

  /// No description provided for @entityTotalDurationHours.
  ///
  /// In en, this message translates to:
  /// **'{hours} hr {minutes} min'**
  String entityTotalDurationHours(int hours, int minutes);

  /// No description provided for @playlistsSongCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No songs} =1{1 song} other{{count} songs}}'**
  String playlistsSongCount(int count);

  /// No description provided for @playlistsCreateAction.
  ///
  /// In en, this message translates to:
  /// **'New Playlist'**
  String get playlistsCreateAction;

  /// No description provided for @playlistsCreateTitle.
  ///
  /// In en, this message translates to:
  /// **'Create Playlist'**
  String get playlistsCreateTitle;

  /// No description provided for @playlistsCreateNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Playlist Name'**
  String get playlistsCreateNameLabel;

  /// No description provided for @playlistsCreateSuccess.
  ///
  /// In en, this message translates to:
  /// **'Playlist created'**
  String get playlistsCreateSuccess;

  /// No description provided for @playlistsCreateFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to create playlist'**
  String get playlistsCreateFailed;

  /// No description provided for @playlistsDeleteConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete Playlist?'**
  String get playlistsDeleteConfirmTitle;

  /// No description provided for @playlistsDeleteConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'This will permanently delete \"{name}\".'**
  String playlistsDeleteConfirmMessage(String name);

  /// No description provided for @playlistsDeleteLocalConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'This will permanently delete \"{name}\" from this device. It is not saved on your server.'**
  String playlistsDeleteLocalConfirmMessage(String name);

  /// No description provided for @playlistsOnDevice.
  ///
  /// In en, this message translates to:
  /// **'On This Device'**
  String get playlistsOnDevice;

  /// No description provided for @playlistsSaveToServerLabel.
  ///
  /// In en, this message translates to:
  /// **'Save to Server'**
  String get playlistsSaveToServerLabel;

  /// No description provided for @playlistsSaveToServerSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Off keeps this playlist on this device only'**
  String get playlistsSaveToServerSubtitle;

  /// No description provided for @playlistsSaveToServerOfflineSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Unavailable offline. The playlist stays on this device'**
  String get playlistsSaveToServerOfflineSubtitle;

  /// No description provided for @playlistsEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit Playlist'**
  String get playlistsEditTitle;

  /// No description provided for @playlistsRenameFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to rename playlist'**
  String get playlistsRenameFailed;

  /// No description provided for @playlistsSaveOnServerTitle.
  ///
  /// In en, this message translates to:
  /// **'Save on Server'**
  String get playlistsSaveOnServerTitle;

  /// No description provided for @playlistsSaveOnServerHint.
  ///
  /// In en, this message translates to:
  /// **'Moves this playlist to the server so every device you sign in on has it. This cannot be undone.'**
  String get playlistsSaveOnServerHint;

  /// No description provided for @playlistsSaveOnServerOffline.
  ///
  /// In en, this message translates to:
  /// **'Connect to the server to save this playlist on it.'**
  String get playlistsSaveOnServerOffline;

  /// No description provided for @playlistsChangedWhileSaving.
  ///
  /// In en, this message translates to:
  /// **'Playlist changed while saving; the device copy was kept'**
  String get playlistsChangedWhileSaving;

  /// No description provided for @playlistsSavedSongCount.
  ///
  /// In en, this message translates to:
  /// **'Saved on server: {kept} of {total} songs'**
  String playlistsSavedSongCount(int kept, int total);

  /// No description provided for @playlistsSaveOnServerFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to save playlist on server'**
  String get playlistsSaveOnServerFailed;

  /// No description provided for @playlistsDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to delete playlist'**
  String get playlistsDeleteFailed;

  /// No description provided for @playlistsFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Search playlists...'**
  String get playlistsFilterHint;

  /// No description provided for @artistDetailFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Filter albums and songs...'**
  String get artistDetailFilterHint;

  /// No description provided for @playlistDetailFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Filter songs...'**
  String get playlistDetailFilterHint;

  /// No description provided for @albumDetailFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Filter songs...'**
  String get albumDetailFilterHint;

  /// No description provided for @libraryLikedFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Filter liked music...'**
  String get libraryLikedFilterHint;

  /// No description provided for @libraryLikedAlbumsFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Filter albums...'**
  String get libraryLikedAlbumsFilterHint;

  /// No description provided for @libraryLikedArtistsFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Filter artists...'**
  String get libraryLikedArtistsFilterHint;

  /// No description provided for @libraryAlbumsFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Search albums...'**
  String get libraryAlbumsFilterHint;

  /// No description provided for @libraryArtistsFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Search artists...'**
  String get libraryArtistsFilterHint;

  /// No description provided for @playlistsSectionYours.
  ///
  /// In en, this message translates to:
  /// **'Your Playlists'**
  String get playlistsSectionYours;

  /// No description provided for @playlistsSectionMadeForYou.
  ///
  /// In en, this message translates to:
  /// **'Made for You'**
  String get playlistsSectionMadeForYou;

  /// No description provided for @playlistsSectionOther.
  ///
  /// In en, this message translates to:
  /// **'Other Playlists'**
  String get playlistsSectionOther;

  /// No description provided for @playlistDetailTitle.
  ///
  /// In en, this message translates to:
  /// **'Playlist'**
  String get playlistDetailTitle;

  /// No description provided for @playlistDetailMeta.
  ///
  /// In en, this message translates to:
  /// **'{owner} · {count, plural, =0{No songs} =1{1 song} other{{count} songs}}'**
  String playlistDetailMeta(String owner, int count);

  /// Tooltip and screen-reader label for the delete button on a playlist filter pill.
  ///
  /// In en, this message translates to:
  /// **'Remove {filter} Filter'**
  String playlistDetailRemoveFilter(String filter);

  /// Playlist header while a filter hides songs: how many of the playlist's songs show
  ///
  /// In en, this message translates to:
  /// **'{owner} · {count} of {total, plural, =1{1 song} other{{total} songs}}'**
  String playlistDetailMetaFiltered(String owner, int count, int total);

  /// No description provided for @playlistDetailNotFound.
  ///
  /// In en, this message translates to:
  /// **'Playlist Not Found'**
  String get playlistDetailNotFound;

  /// No description provided for @playlistDetailNotFoundSubtitle.
  ///
  /// In en, this message translates to:
  /// **'It may have been deleted.'**
  String get playlistDetailNotFoundSubtitle;

  /// No description provided for @playlistDetailLoadError.
  ///
  /// In en, this message translates to:
  /// **'Failed to load playlist'**
  String get playlistDetailLoadError;

  /// No description provided for @playlistDetailEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Tracks'**
  String get playlistDetailEmptyTitle;

  /// No description provided for @playlistDetailEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Add songs from the library.'**
  String get playlistDetailEmptySubtitle;

  /// No description provided for @playlistDetailRemoveTrack.
  ///
  /// In en, this message translates to:
  /// **'Remove from Playlist'**
  String get playlistDetailRemoveTrack;

  /// No description provided for @playlistDetailTrackRemoveFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to remove track'**
  String get playlistDetailTrackRemoveFailed;

  /// No description provided for @playlistDetailReorderFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to reorder tracks'**
  String get playlistDetailReorderFailed;

  /// No description provided for @playlistUnavailableSongsTitle.
  ///
  /// In en, this message translates to:
  /// **'Songs Are Unavailable'**
  String get playlistUnavailableSongsTitle;

  /// No description provided for @playlistUnavailableSongsMessage.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song in this playlist is unavailable on the server. Saving this change removes it from the playlist for good.} other{{count} songs in this playlist are unavailable on the server. Saving this change removes them from the playlist for good.}}'**
  String playlistUnavailableSongsMessage(int count);

  /// No description provided for @playlistUnavailableSongsAction.
  ///
  /// In en, this message translates to:
  /// **'Remove and Save'**
  String get playlistUnavailableSongsAction;

  /// No description provided for @addToPlaylistTitle.
  ///
  /// In en, this message translates to:
  /// **'Add to Playlist'**
  String get addToPlaylistTitle;

  /// No description provided for @addToPlaylistSuccess.
  ///
  /// In en, this message translates to:
  /// **'Added to \"{name}\"'**
  String addToPlaylistSuccess(String name);

  /// No description provided for @addToPlaylistPartial.
  ///
  /// In en, this message translates to:
  /// **'Added to \"{name}\"; {skipped, plural, =1{1 song was} other{{skipped} songs were}} skipped'**
  String addToPlaylistPartial(String name, int skipped);

  /// No description provided for @addToPlaylistAlreadyThere.
  ///
  /// In en, this message translates to:
  /// **'Already in the playlist'**
  String get addToPlaylistAlreadyThere;

  /// No description provided for @addToPlaylistSomeAlreadyThere.
  ///
  /// In en, this message translates to:
  /// **'Added {added, plural, =1{1 song} other{{added} songs}} · {existing} already in the playlist'**
  String addToPlaylistSomeAlreadyThere(int added, int existing);

  /// No description provided for @addToPlaylistNewPlaylist.
  ///
  /// In en, this message translates to:
  /// **'New Playlist'**
  String get addToPlaylistNewPlaylist;

  /// No description provided for @addToPlaylistFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to add to playlist'**
  String get addToPlaylistFailed;

  /// No description provided for @librarySongMenuAddToPlaylist.
  ///
  /// In en, this message translates to:
  /// **'Add to Playlist'**
  String get librarySongMenuAddToPlaylist;

  /// No description provided for @cacheSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Storage & Cache'**
  String get cacheSettingsTitle;

  /// No description provided for @cacheSettingsRollingSection.
  ///
  /// In en, this message translates to:
  /// **'Streaming Cache'**
  String get cacheSettingsRollingSection;

  /// No description provided for @cacheSettingsRollingDescription.
  ///
  /// In en, this message translates to:
  /// **'Recently streamed tracks are cached automatically. Oldest tracks are evicted when the budget is exceeded.'**
  String get cacheSettingsRollingDescription;

  /// No description provided for @cacheSettingsRollingBudgetLabel.
  ///
  /// In en, this message translates to:
  /// **'Cache Budget'**
  String get cacheSettingsRollingBudgetLabel;

  /// No description provided for @cacheSettingsHeroTitle.
  ///
  /// In en, this message translates to:
  /// **'{size} in use'**
  String cacheSettingsHeroTitle(String size);

  /// No description provided for @cacheSettingsHeroSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Streaming cache, cover art and downloads on this device'**
  String get cacheSettingsHeroSubtitle;

  /// No description provided for @cacheSettingsLegendStreaming.
  ///
  /// In en, this message translates to:
  /// **'Streaming {size}'**
  String cacheSettingsLegendStreaming(String size);

  /// No description provided for @cacheSettingsLegendCoverArt.
  ///
  /// In en, this message translates to:
  /// **'Cover art {size}'**
  String cacheSettingsLegendCoverArt(String size);

  /// No description provided for @cacheSettingsLegendDownloads.
  ///
  /// In en, this message translates to:
  /// **'Downloads {size}'**
  String cacheSettingsLegendDownloads(String size);

  /// No description provided for @cacheSettingsClearAction.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get cacheSettingsClearAction;

  /// No description provided for @cacheSettingsResetAction.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get cacheSettingsResetAction;

  /// No description provided for @cacheSettingsRollingTrackCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No cached tracks} =1{1 cached track} other{{count} cached tracks}}'**
  String cacheSettingsRollingTrackCount(int count);

  /// No description provided for @cacheSettingsRollingCaching.
  ///
  /// In en, this message translates to:
  /// **'Caching current track…'**
  String get cacheSettingsRollingCaching;

  /// No description provided for @cacheSettingsRollingCachingProgress.
  ///
  /// In en, this message translates to:
  /// **'Caching current track… {percent}%'**
  String cacheSettingsRollingCachingProgress(int percent);

  /// No description provided for @cacheSettingsClearRolling.
  ///
  /// In en, this message translates to:
  /// **'Clear Streaming Cache'**
  String get cacheSettingsClearRolling;

  /// No description provided for @cacheSettingsClearRollingConfirm.
  ///
  /// In en, this message translates to:
  /// **'Clear all cached streaming audio? This cannot be undone.'**
  String get cacheSettingsClearRollingConfirm;

  /// No description provided for @cacheSettingsPermanentTrackCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No downloaded tracks} =1{1 downloaded track} other{{count} downloaded tracks}}'**
  String cacheSettingsPermanentTrackCount(int count);

  /// No description provided for @cacheSettingsClearPermanent.
  ///
  /// In en, this message translates to:
  /// **'Remove All Downloads'**
  String get cacheSettingsClearPermanent;

  /// No description provided for @cacheSettingsClearPermanentConfirm.
  ///
  /// In en, this message translates to:
  /// **'Remove all downloaded tracks? This cannot be undone.'**
  String get cacheSettingsClearPermanentConfirm;

  /// No description provided for @cacheSettingsClearCoverArt.
  ///
  /// In en, this message translates to:
  /// **'Clear Cover Art Cache'**
  String get cacheSettingsClearCoverArt;

  /// No description provided for @cacheSettingsClearCoverArtConfirm.
  ///
  /// In en, this message translates to:
  /// **'Clear all cached cover art images?'**
  String get cacheSettingsClearCoverArtConfirm;

  /// No description provided for @cacheSettingsClearing.
  ///
  /// In en, this message translates to:
  /// **'Clearing cache…'**
  String get cacheSettingsClearing;

  /// No description provided for @downloadsRemoving.
  ///
  /// In en, this message translates to:
  /// **'Removing downloads…'**
  String get downloadsRemoving;

  /// No description provided for @cacheSettingsBudgetGb.
  ///
  /// In en, this message translates to:
  /// **'{gb} GB'**
  String cacheSettingsBudgetGb(String gb);

  /// No description provided for @downloadQualityTitle.
  ///
  /// In en, this message translates to:
  /// **'Download Quality'**
  String get downloadQualityTitle;

  /// No description provided for @downloadQualityOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original Quality'**
  String get downloadQualityOriginal;

  /// No description provided for @downloadQualityOriginalSub.
  ///
  /// In en, this message translates to:
  /// **'Lossless / as stored on server'**
  String get downloadQualityOriginalSub;

  /// No description provided for @downloadQualityTranscoded.
  ///
  /// In en, this message translates to:
  /// **'{kbps} kbps {format}'**
  String downloadQualityTranscoded(int kbps, String format);

  /// No description provided for @downloadQualityAlwaysTitle.
  ///
  /// In en, this message translates to:
  /// **'Always download in {quality}?'**
  String downloadQualityAlwaysTitle(String quality);

  /// No description provided for @downloadQualityAlwaysBody.
  ///
  /// In en, this message translates to:
  /// **'Navis will stop asking and download everything in this quality. You can change this anytime in Downloads settings.'**
  String get downloadQualityAlwaysBody;

  /// No description provided for @downloadQualityAlwaysAsk.
  ///
  /// In en, this message translates to:
  /// **'Ask Every Time'**
  String get downloadQualityAlwaysAsk;

  /// No description provided for @downloadQualityAlwaysUse.
  ///
  /// In en, this message translates to:
  /// **'Always Use'**
  String get downloadQualityAlwaysUse;

  /// No description provided for @downloadQueuedWithQuality.
  ///
  /// In en, this message translates to:
  /// **'{message} · {quality}'**
  String downloadQueuedWithQuality(String message, String quality);

  /// No description provided for @downloadsSettingsUsageTitle.
  ///
  /// In en, this message translates to:
  /// **'{size} downloaded'**
  String downloadsSettingsUsageTitle(String size);

  /// No description provided for @downloadsSettingsOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get downloadsSettingsOpen;

  /// No description provided for @downloadsSettingsAutomaticSection.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get downloadsSettingsAutomaticSection;

  /// No description provided for @downloadsSettingsAdvancedTitle.
  ///
  /// In en, this message translates to:
  /// **'Advanced'**
  String get downloadsSettingsAdvancedTitle;

  /// No description provided for @downloadsSettingsRemoveAllBody.
  ///
  /// In en, this message translates to:
  /// **'Deletes every downloaded track ({size}) from this device. Streaming and your library stay.'**
  String downloadsSettingsRemoveAllBody(String size);

  /// No description provided for @downloadsSettingsRemoveAllAction.
  ///
  /// In en, this message translates to:
  /// **'Remove All'**
  String get downloadsSettingsRemoveAllAction;

  /// No description provided for @downloadsSettingsQualitySection.
  ///
  /// In en, this message translates to:
  /// **'Quality'**
  String get downloadsSettingsQualitySection;

  /// No description provided for @downloadsSettingsQualityLabel.
  ///
  /// In en, this message translates to:
  /// **'Download Quality'**
  String get downloadsSettingsQualityLabel;

  /// No description provided for @downloadsSettingsQualityAsk.
  ///
  /// In en, this message translates to:
  /// **'Ask Every Time'**
  String get downloadsSettingsQualityAsk;

  /// No description provided for @downloadsSettingsFormatLabel.
  ///
  /// In en, this message translates to:
  /// **'Transcode Format'**
  String get downloadsSettingsFormatLabel;

  /// No description provided for @downloadsSettingsConcurrentTitle.
  ///
  /// In en, this message translates to:
  /// **'Concurrent Downloads'**
  String get downloadsSettingsConcurrentTitle;

  /// No description provided for @downloadsSettingsConcurrentValue.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 download at a time} other{{count} downloads at a time}}'**
  String downloadsSettingsConcurrentValue(int count);

  /// No description provided for @downloadsSettingsConcurrentCellular.
  ///
  /// In en, this message translates to:
  /// **'{value} · 1 on mobile data'**
  String downloadsSettingsConcurrentCellular(String value);

  /// No description provided for @downloadsPauseAll.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get downloadsPauseAll;

  /// No description provided for @downloadsResumeAll.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get downloadsResumeAll;

  /// No description provided for @downloadsPausedBanner.
  ///
  /// In en, this message translates to:
  /// **'Downloads are paused. Resume to continue the queue.'**
  String get downloadsPausedBanner;

  /// No description provided for @downloadAction.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get downloadAction;

  /// No description provided for @downloadSongQueued.
  ///
  /// In en, this message translates to:
  /// **'Download queued.'**
  String get downloadSongQueued;

  /// No description provided for @downloadAlbumQueued.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{All tracks already downloaded} =1{1 track queued for download} other{{count} tracks queued for download}}'**
  String downloadAlbumQueued(int count);

  /// No description provided for @downloadPlaylistQueued.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{All tracks already downloaded} =1{1 track queued for download} other{{count} tracks queued for download}}'**
  String downloadPlaylistQueued(int count);

  /// No description provided for @downloadsTitle.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get downloadsTitle;

  /// No description provided for @downloadsTabQueue.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get downloadsTabQueue;

  /// No description provided for @downloadsTabDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get downloadsTabDownloaded;

  /// No description provided for @downloadsQueueEmpty.
  ///
  /// In en, this message translates to:
  /// **'No Pending Downloads'**
  String get downloadsQueueEmpty;

  /// No description provided for @downloadsQueueEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Download tracks from albums or playlists for offline listening.'**
  String get downloadsQueueEmptySubtitle;

  /// No description provided for @downloadsDownloadedEmpty.
  ///
  /// In en, this message translates to:
  /// **'No Downloaded Tracks'**
  String get downloadsDownloadedEmpty;

  /// No description provided for @downloadsDownloadedEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Downloaded tracks will appear here.'**
  String get downloadsDownloadedEmptySubtitle;

  /// No description provided for @downloadsRemoveAction.
  ///
  /// In en, this message translates to:
  /// **'Remove Download'**
  String get downloadsRemoveAction;

  /// No description provided for @databaseNewerMessage.
  ///
  /// In en, this message translates to:
  /// **'This library was used by a newer Navis. Update Navis to open it.'**
  String get databaseNewerMessage;

  /// No description provided for @databaseRepairTitle.
  ///
  /// In en, this message translates to:
  /// **'Navis Needs to Repair Itself'**
  String get databaseRepairTitle;

  /// No description provided for @databaseRepairIntro.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong with the information Navis keeps on this device, and it can\'t be fixed in place. Navis can rebuild it for you.'**
  String get databaseRepairIntro;

  /// No description provided for @databaseRepairListHeading.
  ///
  /// In en, this message translates to:
  /// **'Repairing Will:'**
  String get databaseRepairListHeading;

  /// No description provided for @databaseRepairStepLibrary.
  ///
  /// In en, this message translates to:
  /// **'Reload your library from your server'**
  String get databaseRepairStepLibrary;

  /// No description provided for @databaseRepairStepSettings.
  ///
  /// In en, this message translates to:
  /// **'Reset your settings, including the equaliser, to the defaults'**
  String get databaseRepairStepSettings;

  /// No description provided for @databaseRepairStepHistory.
  ///
  /// In en, this message translates to:
  /// **'Clear your play queue, recent history and searches on this device'**
  String get databaseRepairStepHistory;

  /// No description provided for @databaseRepairStepSignIn.
  ///
  /// In en, this message translates to:
  /// **'Ask you to sign in again, and to reconnect ListenBrainz or Last.fm if you use them'**
  String get databaseRepairStepSignIn;

  /// No description provided for @databaseRepairStepLocal.
  ///
  /// In en, this message translates to:
  /// **'Remove playlists and radio stations you kept only on this device'**
  String get databaseRepairStepLocal;

  /// No description provided for @databaseRepairServerSafe.
  ///
  /// In en, this message translates to:
  /// **'Your music, server playlists, favourites and play counts are safe on your server. Plays and favourites from offline listening that hadn\'t reached it yet may be lost.'**
  String get databaseRepairServerSafe;

  /// No description provided for @databaseRepairDownloads.
  ///
  /// In en, this message translates to:
  /// **'Your downloads stay on this device. After your library reloads, Navis matches them to your library again. Any it can\'t match stay in Downloads marked \"Not on your server\", with the details Navis can read from the file, and they still play. You can remove them there.'**
  String get databaseRepairDownloads;

  /// No description provided for @databaseRepairCustomFolder.
  ///
  /// In en, this message translates to:
  /// **'If you chose your own downloads folder, choose it again in Settings › Downloads.'**
  String get databaseRepairCustomFolder;

  /// No description provided for @databaseRepairBackupDesktop.
  ///
  /// In en, this message translates to:
  /// **'The damaged copy is kept as a backup in the data folder.'**
  String get databaseRepairBackupDesktop;

  /// No description provided for @databaseRepairBackupMobile.
  ///
  /// In en, this message translates to:
  /// **'The damaged copy is kept as a backup.'**
  String get databaseRepairBackupMobile;

  /// No description provided for @databaseRepairAction.
  ///
  /// In en, this message translates to:
  /// **'Repair'**
  String get databaseRepairAction;

  /// No description provided for @databaseRepairRepairing.
  ///
  /// In en, this message translates to:
  /// **'Repairing…'**
  String get databaseRepairRepairing;

  /// No description provided for @databaseRepairGetHelp.
  ///
  /// In en, this message translates to:
  /// **'Get Help'**
  String get databaseRepairGetHelp;

  /// No description provided for @databaseRepairGetHelpCaptionDesktop.
  ///
  /// In en, this message translates to:
  /// **'Get help: copies the error details and opens the data folder'**
  String get databaseRepairGetHelpCaptionDesktop;

  /// No description provided for @databaseRepairGetHelpCaptionMobile.
  ///
  /// In en, this message translates to:
  /// **'Get help: copies the error details'**
  String get databaseRepairGetHelpCaptionMobile;

  /// No description provided for @databaseRepairDetailsCopied.
  ///
  /// In en, this message translates to:
  /// **'Details copied'**
  String get databaseRepairDetailsCopied;

  /// No description provided for @databaseRepairFailed.
  ///
  /// In en, this message translates to:
  /// **'Navis couldn\'t finish the repair. Close any other Navis windows and try again.'**
  String get databaseRepairFailed;

  /// No description provided for @downloadsNotOnServerBadge.
  ///
  /// In en, this message translates to:
  /// **'Not on your server'**
  String get downloadsNotOnServerBadge;

  /// No description provided for @downloadsOpenFolderAction.
  ///
  /// In en, this message translates to:
  /// **'Open Downloaded Folder'**
  String get downloadsOpenFolderAction;

  /// No description provided for @downloadsOpenFolderError.
  ///
  /// In en, this message translates to:
  /// **'Could not open the downloaded folder.'**
  String get downloadsOpenFolderError;

  /// No description provided for @downloadsRedownloadQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued for re-download'**
  String get downloadsRedownloadQueued;

  /// Title of the question before a quality change replaces a file that may be the person's own
  ///
  /// In en, this message translates to:
  /// **'Replace This File?'**
  String get downloadsReplaceOwnTitle;

  /// Body of that question
  ///
  /// In en, this message translates to:
  /// **'It is in a folder you can add music to. If you put it there yourself, your own file is deleted once the new download is finished.'**
  String get downloadsReplaceOwnMessage;

  /// Destructive button of that question
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get downloadsReplaceOwnAction;

  /// Error notice when the download changed while the person was being asked
  ///
  /// In en, this message translates to:
  /// **'This download changed in the meantime. Try again.'**
  String get downloadsChangedMeanwhile;

  /// No description provided for @downloadsChangeQuality.
  ///
  /// In en, this message translates to:
  /// **'Change Download Quality'**
  String get downloadsChangeQuality;

  /// No description provided for @downloadsChangeQualityCurrent.
  ///
  /// In en, this message translates to:
  /// **'Current: {quality}'**
  String downloadsChangeQualityCurrent(String quality);

  /// No description provided for @downloadsCancelAction.
  ///
  /// In en, this message translates to:
  /// **'Cancel Download'**
  String get downloadsCancelAction;

  /// No description provided for @downloadsRetryFailed.
  ///
  /// In en, this message translates to:
  /// **'Retry Failed'**
  String get downloadsRetryFailed;

  /// No description provided for @downloadsErrorDetailsCopied.
  ///
  /// In en, this message translates to:
  /// **'Error details copied'**
  String get downloadsErrorDetailsCopied;

  /// No description provided for @downloadsStatusFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get downloadsStatusFailed;

  /// Column label of the wide Downloads queue table, above each download's progress or state.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get downloadsColumnStatus;

  /// Column label of the wide Downloaded table, above each file's audio format.
  ///
  /// In en, this message translates to:
  /// **'Format'**
  String get downloadsColumnFormat;

  /// No description provided for @downloadsRetryAllFailed.
  ///
  /// In en, this message translates to:
  /// **'Retry All Failed Downloads'**
  String get downloadsRetryAllFailed;

  /// No description provided for @downloadsErrorLoadingQueue.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Download Queue.'**
  String get downloadsErrorLoadingQueue;

  /// No description provided for @downloadsClearQueue.
  ///
  /// In en, this message translates to:
  /// **'Clear Queue'**
  String get downloadsClearQueue;

  /// No description provided for @downloadsClearShort.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get downloadsClearShort;

  /// No description provided for @downloadsClearQueueConfirm.
  ///
  /// In en, this message translates to:
  /// **'Remove all queued downloads? Active downloads will be cancelled.'**
  String get downloadsClearQueueConfirm;

  /// No description provided for @downloadsQueueSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search queue...'**
  String get downloadsQueueSearchHint;

  /// No description provided for @downloadsSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search downloads...'**
  String get downloadsSearchHint;

  /// No description provided for @downloadsCustomFolderTitle.
  ///
  /// In en, this message translates to:
  /// **'Custom Folder'**
  String get downloadsCustomFolderTitle;

  /// No description provided for @downloadsCustomFolderSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Store permanent downloads in a folder you choose. Navis moves its downloads there into artist folders; files already in the folder keep their names.'**
  String get downloadsCustomFolderSubtitle;

  /// No description provided for @downloadsCustomFolderUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Custom download folders are not available on this platform.'**
  String get downloadsCustomFolderUnsupported;

  /// No description provided for @downloadsFilesAppTitle.
  ///
  /// In en, this message translates to:
  /// **'Downloads in Files'**
  String get downloadsFilesAppTitle;

  /// No description provided for @downloadsFilesAppSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Downloads appear in the Files app under On My iPhone › Navis.'**
  String get downloadsFilesAppSubtitle;

  /// No description provided for @downloadsCustomFolderChooseAction.
  ///
  /// In en, this message translates to:
  /// **'Choose Folder'**
  String get downloadsCustomFolderChooseAction;

  /// No description provided for @downloadsCustomFolderDisableTitle.
  ///
  /// In en, this message translates to:
  /// **'Turn Off Custom Folder?'**
  String get downloadsCustomFolderDisableTitle;

  /// No description provided for @downloadsCustomFolderDisableConfirm.
  ///
  /// In en, this message translates to:
  /// **'Files in this folder stay where they are, and Navis stops listing them as downloads. Turn the folder back on to pick them up again. New downloads are stored by Navis.'**
  String get downloadsCustomFolderDisableConfirm;

  /// No description provided for @downloadsCustomFolderDisableAction.
  ///
  /// In en, this message translates to:
  /// **'Turn Off'**
  String get downloadsCustomFolderDisableAction;

  /// No description provided for @downloadsCustomFolderUpdating.
  ///
  /// In en, this message translates to:
  /// **'Moving downloaded tracks...'**
  String get downloadsCustomFolderUpdating;

  /// No description provided for @downloadsImporting.
  ///
  /// In en, this message translates to:
  /// **'Importing downloads…'**
  String get downloadsImporting;

  /// No description provided for @downloadsScanError.
  ///
  /// In en, this message translates to:
  /// **'Could not scan the downloads folder.'**
  String get downloadsScanError;

  /// No description provided for @downloadsRescanTitle.
  ///
  /// In en, this message translates to:
  /// **'Rescan Existing Downloads'**
  String get downloadsRescanTitle;

  /// No description provided for @downloadsRescanSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Import tracks already in this folder'**
  String get downloadsRescanSubtitle;

  /// No description provided for @downloadsManualMatchingTitle.
  ///
  /// In en, this message translates to:
  /// **'Manual Matching'**
  String get downloadsManualMatchingTitle;

  /// No description provided for @downloadsManualMatchingPending.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song from the last scan needs to be matched by hand.} other{{count} songs from the last scan need to be matched by hand.}}'**
  String downloadsManualMatchingPending(int count);

  /// No description provided for @downloadsManualMatchingNone.
  ///
  /// In en, this message translates to:
  /// **'No songs need manual matching from the most recent scan.'**
  String get downloadsManualMatchingNone;

  /// No description provided for @downloadsMissingCheckError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t check missing artwork and lyrics'**
  String get downloadsMissingCheckError;

  /// No description provided for @downloadsMissingTitle.
  ///
  /// In en, this message translates to:
  /// **'Missing Artwork and Lyrics'**
  String get downloadsMissingTitle;

  /// No description provided for @downloadsMissingNone.
  ///
  /// In en, this message translates to:
  /// **'Nothing Missing'**
  String get downloadsMissingNone;

  /// No description provided for @downloadsMissingLyricsCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song without lyrics} other{{count} songs without lyrics}}'**
  String downloadsMissingLyricsCount(int count);

  /// No description provided for @downloadsMissingArtworkCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 album without artwork} other{{count} albums without artwork}}'**
  String downloadsMissingArtworkCount(int count);

  /// No description provided for @downloadsMissingSongsTitle.
  ///
  /// In en, this message translates to:
  /// **'Songs Without Lyrics'**
  String get downloadsMissingSongsTitle;

  /// No description provided for @downloadsMissingAlbumsTitle.
  ///
  /// In en, this message translates to:
  /// **'Albums Without Artwork'**
  String get downloadsMissingAlbumsTitle;

  /// No description provided for @downloadsBackfillNow.
  ///
  /// In en, this message translates to:
  /// **'Backfill Now'**
  String get downloadsBackfillNow;

  /// No description provided for @downloadsBackfillLyrics.
  ///
  /// In en, this message translates to:
  /// **'Finding lyrics'**
  String get downloadsBackfillLyrics;

  /// No description provided for @downloadsBackfillArtwork.
  ///
  /// In en, this message translates to:
  /// **'Finding artwork'**
  String get downloadsBackfillArtwork;

  /// No description provided for @downloadsBackfillProgress.
  ///
  /// In en, this message translates to:
  /// **'{done} of {total}'**
  String downloadsBackfillProgress(int done, int total);

  /// No description provided for @downloadsBackfillOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline. Connect to the server and try again.'**
  String get downloadsBackfillOffline;

  /// No description provided for @downloadsBackfillWifiOnly.
  ///
  /// In en, this message translates to:
  /// **'Waiting for Wi-Fi.'**
  String get downloadsBackfillWifiOnly;

  /// No description provided for @downloadsBackfillLyricsPaused.
  ///
  /// In en, this message translates to:
  /// **'Lyrics paused, resuming in {remaining}'**
  String downloadsBackfillLyricsPaused(String remaining);

  /// No description provided for @downloadsBackfillResult.
  ///
  /// In en, this message translates to:
  /// **'Last run found {lyrics} lyrics and {artwork} covers.'**
  String downloadsBackfillResult(int lyrics, int artwork);

  /// No description provided for @downloadsCustomFolderSelected.
  ///
  /// In en, this message translates to:
  /// **'Selected Folder'**
  String get downloadsCustomFolderSelected;

  /// No description provided for @downloadsRescanImported.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No existing downloads imported.} =1{1 existing download imported.} other{{count} existing downloads imported.}}'**
  String downloadsRescanImported(int count);

  /// No description provided for @downloadsCustomFolderError.
  ///
  /// In en, this message translates to:
  /// **'Could not update download folder: {message}'**
  String downloadsCustomFolderError(String message);

  /// No description provided for @libraryDownloadedFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Filter downloaded music...'**
  String get libraryDownloadedFilterHint;

  /// No description provided for @libraryDownloadedSongsTitle.
  ///
  /// In en, this message translates to:
  /// **'Songs'**
  String get libraryDownloadedSongsTitle;

  /// No description provided for @libraryDownloadedStorageToggle.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song} other{{count} songs}} · {size}'**
  String libraryDownloadedStorageToggle(int count, String size);

  /// No description provided for @libraryDownloadedStorageUsed.
  ///
  /// In en, this message translates to:
  /// **'{size} Used'**
  String libraryDownloadedStorageUsed(String size);

  /// No description provided for @libraryDownloadedStorageFree.
  ///
  /// In en, this message translates to:
  /// **'{size} Free'**
  String libraryDownloadedStorageFree(String size);

  /// No description provided for @libraryDownloadedStorageFormat.
  ///
  /// In en, this message translates to:
  /// **'{format} {size} · {count}'**
  String libraryDownloadedStorageFormat(String format, String size, int count);

  /// No description provided for @libraryDownloadedStorageSettings.
  ///
  /// In en, this message translates to:
  /// **'Download Settings'**
  String get libraryDownloadedStorageSettings;

  /// No description provided for @libraryDownloadedDownloadingTitle.
  ///
  /// In en, this message translates to:
  /// **'Downloading'**
  String get libraryDownloadedDownloadingTitle;

  /// No description provided for @libraryDownloadedMoreWaiting.
  ///
  /// In en, this message translates to:
  /// **'+ {count} More Waiting'**
  String libraryDownloadedMoreWaiting(int count);

  /// No description provided for @libraryDownloadedDownloadingSummary.
  ///
  /// In en, this message translates to:
  /// **'Downloading {count} · {percent}%'**
  String libraryDownloadedDownloadingSummary(int count, int percent);

  /// No description provided for @libraryDownloadedEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Download Your First Track'**
  String get libraryDownloadedEmptyTitle;

  /// No description provided for @libraryDownloadedEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Tap the download icon on any song or album. Downloaded music plays without a connection.'**
  String get libraryDownloadedEmptySubtitle;

  /// No description provided for @libraryDownloadedBrowse.
  ///
  /// In en, this message translates to:
  /// **'Browse {section}'**
  String libraryDownloadedBrowse(String section);

  /// No description provided for @downloadsSearchNoResults.
  ///
  /// In en, this message translates to:
  /// **'No results for \"{query}\"'**
  String downloadsSearchNoResults(String query);

  /// No description provided for @libraryDownloadedOnlyFilter.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get libraryDownloadedOnlyFilter;

  /// No description provided for @libraryDownloadedOnlyEmpty.
  ///
  /// In en, this message translates to:
  /// **'No Downloaded Content'**
  String get libraryDownloadedOnlyEmpty;

  /// No description provided for @libraryDownloadedOnlyEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Download albums or tracks to see them here.'**
  String get libraryDownloadedOnlyEmptySubtitle;

  /// No description provided for @libraryClearFiltersAction.
  ///
  /// In en, this message translates to:
  /// **'Show All'**
  String get libraryClearFiltersAction;

  /// No description provided for @libraryUnknownYear.
  ///
  /// In en, this message translates to:
  /// **'Unknown year'**
  String get libraryUnknownYear;

  /// No description provided for @cacheSettingsWifiOnlyDownloads.
  ///
  /// In en, this message translates to:
  /// **'Download on Wi-Fi Only'**
  String get cacheSettingsWifiOnlyDownloads;

  /// No description provided for @cacheSettingsWifiOnlyDownloadsSub.
  ///
  /// In en, this message translates to:
  /// **'Pause downloads when not connected to Wi-Fi.'**
  String get cacheSettingsWifiOnlyDownloadsSub;

  /// No description provided for @cacheSettingsAutoDownloadStarred.
  ///
  /// In en, this message translates to:
  /// **'Auto-Download Liked'**
  String get cacheSettingsAutoDownloadStarred;

  /// No description provided for @cacheSettingsAutoDownloadStarredSub.
  ///
  /// In en, this message translates to:
  /// **'Queue liked albums and songs for download automatically.'**
  String get cacheSettingsAutoDownloadStarredSub;

  /// No description provided for @cacheSettingsAutoDownloadCellularWarningTitle.
  ///
  /// In en, this message translates to:
  /// **'Allow Liked Downloads on Mobile Data?'**
  String get cacheSettingsAutoDownloadCellularWarningTitle;

  /// No description provided for @cacheSettingsAutoDownloadCellularWarning.
  ///
  /// In en, this message translates to:
  /// **'Your liked library can use a large amount of storage and mobile data when Wi-Fi-only downloads are off.'**
  String get cacheSettingsAutoDownloadCellularWarning;

  /// No description provided for @cacheSettingsAutoDownloadCellularWarningContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get cacheSettingsAutoDownloadCellularWarningContinue;

  /// No description provided for @downloadsAutoDownloadLikedConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Download 1 liked song?} other{Download {count} liked songs?}}'**
  String downloadsAutoDownloadLikedConfirmTitle(int count);

  /// No description provided for @downloadsAutoDownloadLikedConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'About {size} will be downloaded to this device. Songs you have already downloaded are skipped.'**
  String downloadsAutoDownloadLikedConfirmMessage(String size);

  /// No description provided for @downloadsAutoDownloadLikedConfirmMessageNoSize.
  ///
  /// In en, this message translates to:
  /// **'Your liked songs will be downloaded to this device. Songs you have already downloaded are skipped.'**
  String get downloadsAutoDownloadLikedConfirmMessageNoSize;

  /// No description provided for @downloadsAutoDownloadLikedConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get downloadsAutoDownloadLikedConfirmAction;

  /// No description provided for @externalSourceBadgeLabel.
  ///
  /// In en, this message translates to:
  /// **'Remote source — not in your server library.'**
  String get externalSourceBadgeLabel;

  /// No description provided for @remoteSourceLabel.
  ///
  /// In en, this message translates to:
  /// **'Remote'**
  String get remoteSourceLabel;

  /// No description provided for @appearanceThemeModeLabel.
  ///
  /// In en, this message translates to:
  /// **'Theme Mode'**
  String get appearanceThemeModeLabel;

  /// No description provided for @appearanceThemeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get appearanceThemeLight;

  /// No description provided for @appearanceThemeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get appearanceThemeDark;

  /// No description provided for @appearanceThemeOled.
  ///
  /// In en, this message translates to:
  /// **'OLED'**
  String get appearanceThemeOled;

  /// No description provided for @appearanceThemeSystem.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get appearanceThemeSystem;

  /// No description provided for @appearanceColorStyleLabel.
  ///
  /// In en, this message translates to:
  /// **'Color Style'**
  String get appearanceColorStyleLabel;

  /// No description provided for @appearanceColorStyleNeutral.
  ///
  /// In en, this message translates to:
  /// **'Neutral'**
  String get appearanceColorStyleNeutral;

  /// No description provided for @appearanceColorStylePastel.
  ///
  /// In en, this message translates to:
  /// **'Pastel'**
  String get appearanceColorStylePastel;

  /// No description provided for @appearanceColorStyleImmersive.
  ///
  /// In en, this message translates to:
  /// **'Immersive'**
  String get appearanceColorStyleImmersive;

  /// No description provided for @appearanceColorStyleNight.
  ///
  /// In en, this message translates to:
  /// **'Night'**
  String get appearanceColorStyleNight;

  /// No description provided for @appearanceColorStyleNeutralSub.
  ///
  /// In en, this message translates to:
  /// **'Neutral backgrounds. Color comes from your accent and album art.'**
  String get appearanceColorStyleNeutralSub;

  /// No description provided for @appearanceColorStylePastelSub.
  ///
  /// In en, this message translates to:
  /// **'Soft pastel accents on gently tinted backgrounds.'**
  String get appearanceColorStylePastelSub;

  /// No description provided for @appearanceColorStyleImmersiveSub.
  ///
  /// In en, this message translates to:
  /// **'Your accent color fills the backgrounds in deep, rich tones.'**
  String get appearanceColorStyleImmersiveSub;

  /// No description provided for @appearanceColorStyleNightSub.
  ///
  /// In en, this message translates to:
  /// **'Warm colors with less blue light, for evening listening.'**
  String get appearanceColorStyleNightSub;

  /// No description provided for @appearanceColorTuningLabel.
  ///
  /// In en, this message translates to:
  /// **'Fine-Tune Colors'**
  String get appearanceColorTuningLabel;

  /// No description provided for @appearanceColorTuningColor.
  ///
  /// In en, this message translates to:
  /// **'Intensity'**
  String get appearanceColorTuningColor;

  /// No description provided for @appearanceColorTuningBrightness.
  ///
  /// In en, this message translates to:
  /// **'Brightness'**
  String get appearanceColorTuningBrightness;

  /// No description provided for @appearanceColorTuningMuted.
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get appearanceColorTuningMuted;

  /// No description provided for @appearanceColorTuningVivid.
  ///
  /// In en, this message translates to:
  /// **'Vivid'**
  String get appearanceColorTuningVivid;

  /// No description provided for @appearanceColorTuningLighter.
  ///
  /// In en, this message translates to:
  /// **'Lighter'**
  String get appearanceColorTuningLighter;

  /// No description provided for @appearanceColorTuningDeeper.
  ///
  /// In en, this message translates to:
  /// **'Deeper'**
  String get appearanceColorTuningDeeper;

  /// No description provided for @appearanceColorTuningDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get appearanceColorTuningDefault;

  /// No description provided for @appearanceColorTuningMoreMuted.
  ///
  /// In en, this message translates to:
  /// **'Make colors more muted'**
  String get appearanceColorTuningMoreMuted;

  /// No description provided for @appearanceColorTuningMoreVivid.
  ///
  /// In en, this message translates to:
  /// **'Make colors more vivid'**
  String get appearanceColorTuningMoreVivid;

  /// No description provided for @appearanceColorTuningLighterBackgrounds.
  ///
  /// In en, this message translates to:
  /// **'Make backgrounds lighter'**
  String get appearanceColorTuningLighterBackgrounds;

  /// No description provided for @appearanceColorTuningDeeperBackgrounds.
  ///
  /// In en, this message translates to:
  /// **'Make backgrounds deeper'**
  String get appearanceColorTuningDeeperBackgrounds;

  /// No description provided for @appearanceColorTuningReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get appearanceColorTuningReset;

  /// No description provided for @appearanceColorTuningSummaryIntensity.
  ///
  /// In en, this message translates to:
  /// **'Intensity {value}'**
  String appearanceColorTuningSummaryIntensity(String value);

  /// No description provided for @appearanceColorTuningSummaryBrightness.
  ///
  /// In en, this message translates to:
  /// **'Brightness {value}'**
  String appearanceColorTuningSummaryBrightness(String value);

  /// No description provided for @appearanceColorTuningSummaryModeBrightness.
  ///
  /// In en, this message translates to:
  /// **'{mode} Brightness {value}'**
  String appearanceColorTuningSummaryModeBrightness(String mode, String value);

  /// No description provided for @appearanceColorTuningAppliesLight.
  ///
  /// In en, this message translates to:
  /// **'Applies in Light mode'**
  String get appearanceColorTuningAppliesLight;

  /// No description provided for @appearanceColorTuningAppliesDark.
  ///
  /// In en, this message translates to:
  /// **'Applies in Dark and OLED'**
  String get appearanceColorTuningAppliesDark;

  /// No description provided for @appearanceColorTuningLooksHint.
  ///
  /// In en, this message translates to:
  /// **'Save this as part of a Look in Appearance.'**
  String get appearanceColorTuningLooksHint;

  /// No description provided for @appearanceColorTuningHintNoAccent.
  ///
  /// In en, this message translates to:
  /// **'Pick an accent color to see Intensity.'**
  String get appearanceColorTuningHintNoAccent;

  /// No description provided for @appearanceColorTuningHintMaxed.
  ///
  /// In en, this message translates to:
  /// **'This style is already close to its most colorful here.'**
  String get appearanceColorTuningHintMaxed;

  /// No description provided for @appearanceColorTuningBackgrounds.
  ///
  /// In en, this message translates to:
  /// **'Backgrounds'**
  String get appearanceColorTuningBackgrounds;

  /// No description provided for @appearanceColorTuningTint.
  ///
  /// In en, this message translates to:
  /// **'Tint'**
  String get appearanceColorTuningTint;

  /// No description provided for @appearanceColorTuningNone.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get appearanceColorTuningNone;

  /// No description provided for @appearanceColorTuningFull.
  ///
  /// In en, this message translates to:
  /// **'Full'**
  String get appearanceColorTuningFull;

  /// No description provided for @appearanceColorTuningLessTint.
  ///
  /// In en, this message translates to:
  /// **'Use less tint'**
  String get appearanceColorTuningLessTint;

  /// No description provided for @appearanceColorTuningMoreTint.
  ///
  /// In en, this message translates to:
  /// **'Use more tint'**
  String get appearanceColorTuningMoreTint;

  /// No description provided for @appearanceColorTuningTintOled.
  ///
  /// In en, this message translates to:
  /// **'OLED keeps pure black, so Tint only colors the panels.'**
  String get appearanceColorTuningTintOled;

  /// No description provided for @appearanceColorTuningControls.
  ///
  /// In en, this message translates to:
  /// **'Controls'**
  String get appearanceColorTuningControls;

  /// No description provided for @appearanceColorTuningControlsAccent.
  ///
  /// In en, this message translates to:
  /// **'Accent'**
  String get appearanceColorTuningControlsAccent;

  /// No description provided for @appearanceColorTuningControlsWhite.
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get appearanceColorTuningControlsWhite;

  /// No description provided for @appearanceColorTuningControlsHint.
  ///
  /// In en, this message translates to:
  /// **'White fills Play and sliders instead of the accent color. In Light, selected controls use the page ink.'**
  String get appearanceColorTuningControlsHint;

  /// No description provided for @appearanceColorTuningSummaryTint.
  ///
  /// In en, this message translates to:
  /// **'Tint {value}'**
  String appearanceColorTuningSummaryTint(String value);

  /// No description provided for @appearanceColorTuningSummaryModeTint.
  ///
  /// In en, this message translates to:
  /// **'{mode} Tint {value}'**
  String appearanceColorTuningSummaryModeTint(String mode, String value);

  /// No description provided for @appearanceLooksLabel.
  ///
  /// In en, this message translates to:
  /// **'Looks'**
  String get appearanceLooksLabel;

  /// No description provided for @appearanceLooksSub.
  ///
  /// In en, this message translates to:
  /// **'Save and switch your whole appearance.'**
  String get appearanceLooksSub;

  /// No description provided for @appearanceLooksPicker.
  ///
  /// In en, this message translates to:
  /// **'Look'**
  String get appearanceLooksPicker;

  /// No description provided for @appearanceLooksActions.
  ///
  /// In en, this message translates to:
  /// **'Look Actions'**
  String get appearanceLooksActions;

  /// No description provided for @appearanceLooksSaveNew.
  ///
  /// In en, this message translates to:
  /// **'Save Current as New Look'**
  String get appearanceLooksSaveNew;

  /// No description provided for @appearanceLooksUnsaved.
  ///
  /// In en, this message translates to:
  /// **'Unsaved'**
  String get appearanceLooksUnsaved;

  /// No description provided for @appearanceLooksSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved to {name}'**
  String appearanceLooksSaved(String name);

  /// No description provided for @appearanceLooksSavedAs.
  ///
  /// In en, this message translates to:
  /// **'Saved as {name}'**
  String appearanceLooksSavedAs(String name);

  /// No description provided for @appearanceLooksSaveAsNew.
  ///
  /// In en, this message translates to:
  /// **'Save as New Look'**
  String get appearanceLooksSaveAsNew;

  /// No description provided for @appearanceLooksName.
  ///
  /// In en, this message translates to:
  /// **'Look Name'**
  String get appearanceLooksName;

  /// No description provided for @appearanceLooksMissing.
  ///
  /// In en, this message translates to:
  /// **'That Look no longer exists.'**
  String get appearanceLooksMissing;

  /// No description provided for @appearanceLooksApplied.
  ///
  /// In en, this message translates to:
  /// **'Applied {name}'**
  String appearanceLooksApplied(String name);

  /// No description provided for @presetDiscardTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard changes?'**
  String get presetDiscardTitle;

  /// No description provided for @presetDiscardConfirm.
  ///
  /// In en, this message translates to:
  /// **'Discard your changes and go back to “{name}”?'**
  String presetDiscardConfirm(String name);

  /// No description provided for @appearancePresetCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get appearancePresetCustom;

  /// No description provided for @appearancePresetRenameNamed.
  ///
  /// In en, this message translates to:
  /// **'Rename “{name}”…'**
  String appearancePresetRenameNamed(String name);

  /// No description provided for @appearancePresetDeleteNamed.
  ///
  /// In en, this message translates to:
  /// **'Delete “{name}”'**
  String appearancePresetDeleteNamed(String name);

  /// No description provided for @appearancePresetDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete “{name}”?'**
  String appearancePresetDeleteConfirm(String name);

  /// No description provided for @appearancePresetNameEmpty.
  ///
  /// In en, this message translates to:
  /// **'Enter a name.'**
  String get appearancePresetNameEmpty;

  /// No description provided for @appearancePresetNameTaken.
  ///
  /// In en, this message translates to:
  /// **'That name is already in use.'**
  String get appearancePresetNameTaken;

  /// No description provided for @appearancePresetNameReserved.
  ///
  /// In en, this message translates to:
  /// **'That name is reserved. Choose another name.'**
  String get appearancePresetNameReserved;

  /// No description provided for @appearanceStarterLookNavis.
  ///
  /// In en, this message translates to:
  /// **'Navis'**
  String get appearanceStarterLookNavis;

  /// No description provided for @appearanceStarterLookPaper.
  ///
  /// In en, this message translates to:
  /// **'Paper'**
  String get appearanceStarterLookPaper;

  /// No description provided for @appearanceStarterLookCinema.
  ///
  /// In en, this message translates to:
  /// **'Cinema'**
  String get appearanceStarterLookCinema;

  /// No description provided for @appearanceStarterLookEvening.
  ///
  /// In en, this message translates to:
  /// **'Evening'**
  String get appearanceStarterLookEvening;

  /// No description provided for @appearanceStarterLookSemantics.
  ///
  /// In en, this message translates to:
  /// **'{name}, starter Look'**
  String appearanceStarterLookSemantics(String name);

  /// No description provided for @appearancePresetMissing.
  ///
  /// In en, this message translates to:
  /// **'That preset no longer exists.'**
  String get appearancePresetMissing;

  /// No description provided for @appearancePresetSaveFailure.
  ///
  /// In en, this message translates to:
  /// **'Could not save your changes. Try again.'**
  String get appearancePresetSaveFailure;

  /// No description provided for @appearanceLanguageLabel.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get appearanceLanguageLabel;

  /// No description provided for @appearanceLanguageSystemDefault.
  ///
  /// In en, this message translates to:
  /// **'System Default'**
  String get appearanceLanguageSystemDefault;

  /// No description provided for @appearanceLanguageUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Language switching is disabled in this build.'**
  String get appearanceLanguageUnavailable;

  /// No description provided for @appearanceLanguageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get appearanceLanguageEnglish;

  /// No description provided for @appearanceColorSchemeLabel.
  ///
  /// In en, this message translates to:
  /// **'Accent Color'**
  String get appearanceColorSchemeLabel;

  /// No description provided for @appearanceColorSchemeSub.
  ///
  /// In en, this message translates to:
  /// **'Choose the accent color your color style is built from.'**
  String get appearanceColorSchemeSub;

  /// No description provided for @appearanceColorSchemeDynamicSub.
  ///
  /// In en, this message translates to:
  /// **'Dynamic Album Color is on: album art replaces your accent when a cover has one.'**
  String get appearanceColorSchemeDynamicSub;

  /// No description provided for @appearanceColorDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get appearanceColorDefault;

  /// No description provided for @appearanceColorCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get appearanceColorCustom;

  /// No description provided for @appearanceColorSelected.
  ///
  /// In en, this message translates to:
  /// **'Selected: {name}'**
  String appearanceColorSelected(Object name);

  /// No description provided for @appearanceColorCustomSemantics.
  ///
  /// In en, this message translates to:
  /// **'{label}, custom color'**
  String appearanceColorCustomSemantics(Object label);

  /// No description provided for @appearanceColorPickerTitle.
  ///
  /// In en, this message translates to:
  /// **'Pick a Custom Color'**
  String get appearanceColorPickerTitle;

  /// No description provided for @appearanceColorPickerHexLabel.
  ///
  /// In en, this message translates to:
  /// **'Hex'**
  String get appearanceColorPickerHexLabel;

  /// No description provided for @appearanceColorPickerSave.
  ///
  /// In en, this message translates to:
  /// **'Save as Preset'**
  String get appearanceColorPickerSave;

  /// No description provided for @appearanceColorPickerApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get appearanceColorPickerApply;

  /// No description provided for @appearanceColorDeletePreset.
  ///
  /// In en, this message translates to:
  /// **'Delete Preset'**
  String get appearanceColorDeletePreset;

  /// No description provided for @appearanceColorDeletePresetConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this custom color preset?'**
  String get appearanceColorDeletePresetConfirm;

  /// No description provided for @appearanceLongPressHint.
  ///
  /// In en, this message translates to:
  /// **'{label} (long-press to delete)'**
  String appearanceLongPressHint(Object label);

  /// No description provided for @appearanceNowPlayingBackgroundLabel.
  ///
  /// In en, this message translates to:
  /// **'Now Playing Background'**
  String get appearanceNowPlayingBackgroundLabel;

  /// No description provided for @appearanceNowPlayingBackgroundTinted.
  ///
  /// In en, this message translates to:
  /// **'Tinted'**
  String get appearanceNowPlayingBackgroundTinted;

  /// No description provided for @appearanceNowPlayingBackgroundArtwork.
  ///
  /// In en, this message translates to:
  /// **'Artwork'**
  String get appearanceNowPlayingBackgroundArtwork;

  /// No description provided for @appearanceNowPlayingBackgroundPlain.
  ///
  /// In en, this message translates to:
  /// **'Plain'**
  String get appearanceNowPlayingBackgroundPlain;

  /// No description provided for @appearanceNowPlayingBackgroundTintedSub.
  ///
  /// In en, this message translates to:
  /// **'A soft gradient in the album art color, or one solid color when Flat Surfaces is on.'**
  String get appearanceNowPlayingBackgroundTintedSub;

  /// No description provided for @appearanceNowPlayingBackgroundArtworkSub.
  ///
  /// In en, this message translates to:
  /// **'The album art, blurred and veiled so text stays easy to read. Flat Surfaces uses one solid color instead.'**
  String get appearanceNowPlayingBackgroundArtworkSub;

  /// No description provided for @appearanceNowPlayingBackgroundOledFlatNote.
  ///
  /// In en, this message translates to:
  /// **'With OLED and Flat Surfaces, Now Playing stays black.'**
  String get appearanceNowPlayingBackgroundOledFlatNote;

  /// No description provided for @appearanceNowPlayingBackgroundPlainSub.
  ///
  /// In en, this message translates to:
  /// **'The plain background of your theme, with no album color.'**
  String get appearanceNowPlayingBackgroundPlainSub;

  /// No description provided for @appearanceOledForAutoLabel.
  ///
  /// In en, this message translates to:
  /// **'Use OLED When Dark'**
  String get appearanceOledForAutoLabel;

  /// No description provided for @appearanceOledForAutoSub.
  ///
  /// In en, this message translates to:
  /// **'In Auto, use pure black instead of Dark whenever the dark theme is on.'**
  String get appearanceOledForAutoSub;

  /// No description provided for @appearanceAutoSourceDevice.
  ///
  /// In en, this message translates to:
  /// **'Follow Device'**
  String get appearanceAutoSourceDevice;

  /// No description provided for @appearanceAutoSourceSchedule.
  ///
  /// In en, this message translates to:
  /// **'Scheduled'**
  String get appearanceAutoSourceSchedule;

  /// No description provided for @appearanceAutoDarkWindow.
  ///
  /// In en, this message translates to:
  /// **'Dark from {start} to {end}, light the rest of the day.'**
  String appearanceAutoDarkWindow(Object start, Object end);

  /// No description provided for @appearanceAutoDarkNever.
  ///
  /// In en, this message translates to:
  /// **'Start and end are the same, so it is never dark.'**
  String get appearanceAutoDarkNever;

  /// No description provided for @appearanceAutoDarkStartsAt.
  ///
  /// In en, this message translates to:
  /// **'Dark starts at {time}'**
  String appearanceAutoDarkStartsAt(Object time);

  /// No description provided for @appearanceAutoDarkEndsAt.
  ///
  /// In en, this message translates to:
  /// **'Dark ends at {time}'**
  String appearanceAutoDarkEndsAt(Object time);

  /// No description provided for @appearanceAutoLooksLabel.
  ///
  /// In en, this message translates to:
  /// **'Use Different Presets for Auto'**
  String get appearanceAutoLooksLabel;

  /// No description provided for @appearanceAutoLooksSub.
  ///
  /// In en, this message translates to:
  /// **'Apply a saved preset each time Auto switches between light and dark.'**
  String get appearanceAutoLooksSub;

  /// No description provided for @appearanceAutoLooksSaveFirst.
  ///
  /// In en, this message translates to:
  /// **'Save a preset first'**
  String get appearanceAutoLooksSaveFirst;

  /// No description provided for @appearanceAutoLooksLight.
  ///
  /// In en, this message translates to:
  /// **'Light Mode'**
  String get appearanceAutoLooksLight;

  /// No description provided for @appearanceAutoLooksDark.
  ///
  /// In en, this message translates to:
  /// **'Dark Mode'**
  String get appearanceAutoLooksDark;

  /// No description provided for @appearanceAutoLooksNone.
  ///
  /// In en, this message translates to:
  /// **'None (keep current look)'**
  String get appearanceAutoLooksNone;

  /// No description provided for @appearanceNightScheduleLabel.
  ///
  /// In en, this message translates to:
  /// **'Night Schedule'**
  String get appearanceNightScheduleLabel;

  /// No description provided for @appearanceNightScheduleSub.
  ///
  /// In en, this message translates to:
  /// **'Switches the color style to Night from {start} to {end}. Theme mode stays as set.'**
  String appearanceNightScheduleSub(Object start, Object end);

  /// No description provided for @appearanceNightScheduleStartsAt.
  ///
  /// In en, this message translates to:
  /// **'Starts at {time}'**
  String appearanceNightScheduleStartsAt(Object time);

  /// No description provided for @appearanceNightScheduleEndsAt.
  ///
  /// In en, this message translates to:
  /// **'Ends at {time}'**
  String appearanceNightScheduleEndsAt(Object time);

  /// No description provided for @appearanceNightScheduleActiveNote.
  ///
  /// In en, this message translates to:
  /// **'Night is on until {time}.'**
  String appearanceNightScheduleActiveNote(Object time);

  /// No description provided for @appearanceNightScheduleAlreadyNight.
  ///
  /// In en, this message translates to:
  /// **'Your color style is already Night.'**
  String get appearanceNightScheduleAlreadyNight;

  /// No description provided for @appearanceNightScheduleSameTimes.
  ///
  /// In en, this message translates to:
  /// **'Pick different start and end times.'**
  String get appearanceNightScheduleSameTimes;

  /// No description provided for @appearanceFlatSurfacesLabel.
  ///
  /// In en, this message translates to:
  /// **'Flat Surfaces'**
  String get appearanceFlatSurfacesLabel;

  /// No description provided for @appearanceFlatSurfacesSub.
  ///
  /// In en, this message translates to:
  /// **'Solid colors without glows, gradients, shadows or blur. Now Playing Artwork becomes a solid color.'**
  String get appearanceFlatSurfacesSub;

  /// No description provided for @appearanceFlatAreaSurfacesLabel.
  ///
  /// In en, this message translates to:
  /// **'Panels and Shadows'**
  String get appearanceFlatAreaSurfacesLabel;

  /// No description provided for @appearanceFlatAreaSurfacesSub.
  ///
  /// In en, this message translates to:
  /// **'Solid panels and washes with no shadows, gradients or blur.'**
  String get appearanceFlatAreaSurfacesSub;

  /// No description provided for @appearanceFlatAreaNowPlayingLabel.
  ///
  /// In en, this message translates to:
  /// **'Now Playing'**
  String get appearanceFlatAreaNowPlayingLabel;

  /// No description provided for @appearanceFlatAreaNowPlayingSub.
  ///
  /// In en, this message translates to:
  /// **'A solid Now Playing screen and mini player.'**
  String get appearanceFlatAreaNowPlayingSub;

  /// No description provided for @appearanceFlatAreaArtworkTextLabel.
  ///
  /// In en, this message translates to:
  /// **'Text Over Artwork'**
  String get appearanceFlatAreaArtworkTextLabel;

  /// No description provided for @appearanceFlatAreaArtworkTextSub.
  ///
  /// In en, this message translates to:
  /// **'Keep album art clear, with titles below the cover.'**
  String get appearanceFlatAreaArtworkTextSub;

  /// No description provided for @appearanceCornerStyleLabel.
  ///
  /// In en, this message translates to:
  /// **'Corner Style'**
  String get appearanceCornerStyleLabel;

  /// No description provided for @appearanceCornerStyleRounded.
  ///
  /// In en, this message translates to:
  /// **'Pill'**
  String get appearanceCornerStyleRounded;

  /// No description provided for @appearanceCornerStyleSoft.
  ///
  /// In en, this message translates to:
  /// **'Soft'**
  String get appearanceCornerStyleSoft;

  /// No description provided for @appearanceCornerStyleSquare.
  ///
  /// In en, this message translates to:
  /// **'Square'**
  String get appearanceCornerStyleSquare;

  /// No description provided for @appearanceCornerStyleRoundedSub.
  ///
  /// In en, this message translates to:
  /// **'Pill-shaped buttons, chips and tags; gently rounded cards.'**
  String get appearanceCornerStyleRoundedSub;

  /// No description provided for @appearanceCornerStyleSoftSub.
  ///
  /// In en, this message translates to:
  /// **'Larger, softer corners on cards, buttons and sheets.'**
  String get appearanceCornerStyleSoftSub;

  /// No description provided for @appearanceCornerStyleSquareSub.
  ///
  /// In en, this message translates to:
  /// **'Crisp corners on cards, buttons and chips.'**
  String get appearanceCornerStyleSquareSub;

  /// No description provided for @appearanceCornerStyleArtworkNote.
  ///
  /// In en, this message translates to:
  /// **'Artwork follows the art shapes below.'**
  String get appearanceCornerStyleArtworkNote;

  /// No description provided for @appearanceDynamicAlbumColorLabel.
  ///
  /// In en, this message translates to:
  /// **'Dynamic Album Color'**
  String get appearanceDynamicAlbumColorLabel;

  /// No description provided for @appearanceDynamicAlbumColorSub.
  ///
  /// In en, this message translates to:
  /// **'Album art replaces your accent when a cover has one.'**
  String get appearanceDynamicAlbumColorSub;

  /// No description provided for @appearanceDynamicAlbumColorPerformanceSub.
  ///
  /// In en, this message translates to:
  /// **'Off while Performance Mode is on'**
  String get appearanceDynamicAlbumColorPerformanceSub;

  /// No description provided for @performanceModeTitle.
  ///
  /// In en, this message translates to:
  /// **'Performance Mode'**
  String get performanceModeTitle;

  /// No description provided for @performanceModeDescription.
  ///
  /// In en, this message translates to:
  /// **'Turns off motion effects and album colors so Navis runs smoother and cooler.'**
  String get performanceModeDescription;

  /// No description provided for @performanceModeAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get performanceModeAuto;

  /// No description provided for @performanceModeOn.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get performanceModeOn;

  /// No description provided for @performanceModeOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get performanceModeOff;

  /// No description provided for @performanceModeStatusWeakDevice.
  ///
  /// In en, this message translates to:
  /// **'On now: weak device'**
  String get performanceModeStatusWeakDevice;

  /// No description provided for @performanceModeStatusThermal.
  ///
  /// In en, this message translates to:
  /// **'On now: device is warm'**
  String get performanceModeStatusThermal;

  /// No description provided for @performanceModeStatusBatterySaver.
  ///
  /// In en, this message translates to:
  /// **'On now: battery saver'**
  String get performanceModeStatusBatterySaver;

  /// No description provided for @performanceModeStatusFullEffects.
  ///
  /// In en, this message translates to:
  /// **'Full effects on this device'**
  String get performanceModeStatusFullEffects;

  /// No description provided for @appearanceAlbumArtShadeLabel.
  ///
  /// In en, this message translates to:
  /// **'Album Art Shade'**
  String get appearanceAlbumArtShadeLabel;

  /// No description provided for @appearanceAlbumArtShadeSub.
  ///
  /// In en, this message translates to:
  /// **'A solid shade behind album titles for easier reading.'**
  String get appearanceAlbumArtShadeSub;

  /// No description provided for @appearanceAlbumArtShadeFlatNote.
  ///
  /// In en, this message translates to:
  /// **'Album titles sit below the art while Flat text over artwork is on.'**
  String get appearanceAlbumArtShadeFlatNote;

  /// No description provided for @appearanceAlbumArtCoverColorLabel.
  ///
  /// In en, this message translates to:
  /// **'Use Cover Color'**
  String get appearanceAlbumArtCoverColorLabel;

  /// No description provided for @appearanceAlbumArtCoverColorSub.
  ///
  /// In en, this message translates to:
  /// **'Tint the shade with a color from each cover.'**
  String get appearanceAlbumArtCoverColorSub;

  /// No description provided for @cacheSettingsCoverArtSection.
  ///
  /// In en, this message translates to:
  /// **'Cover Art Cache'**
  String get cacheSettingsCoverArtSection;

  /// No description provided for @cacheSettingsCoverArtDescription.
  ///
  /// In en, this message translates to:
  /// **'Cached album artwork images. Larger limits reduce network requests but use more storage.'**
  String get cacheSettingsCoverArtDescription;

  /// No description provided for @cacheSettingsCoverArtMaxLabel.
  ///
  /// In en, this message translates to:
  /// **'Maximum Images'**
  String get cacheSettingsCoverArtMaxLabel;

  /// No description provided for @cacheSettingsCoverArtMaxValue.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 image} other{{count} images}}'**
  String cacheSettingsCoverArtMaxValue(int count);

  /// No description provided for @cacheSettingsCoverArtRestart.
  ///
  /// In en, this message translates to:
  /// **'Changes take effect after restarting the app.'**
  String get cacheSettingsCoverArtRestart;

  /// No description provided for @cacheSettingsCoverArtUnlimitedLabel.
  ///
  /// In en, this message translates to:
  /// **'No Limit'**
  String get cacheSettingsCoverArtUnlimitedLabel;

  /// No description provided for @cacheSettingsCoverArtUnlimitedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Store all cover art on disk without restriction.'**
  String get cacheSettingsCoverArtUnlimitedSubtitle;

  /// No description provided for @aboutTitle.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get aboutTitle;

  /// No description provided for @aboutVersion.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get aboutVersion;

  /// No description provided for @aboutChangelog.
  ///
  /// In en, this message translates to:
  /// **'Changelog'**
  String get aboutChangelog;

  /// No description provided for @aboutChangelogSub.
  ///
  /// In en, this message translates to:
  /// **'See every version\'s changes and bug fixes.'**
  String get aboutChangelogSub;

  /// About tile that opens the Navis website in the browser.
  ///
  /// In en, this message translates to:
  /// **'Website'**
  String get aboutWebsite;

  /// About tile that opens the full Navis app privacy policy on the website.
  ///
  /// In en, this message translates to:
  /// **'Privacy Policy'**
  String get aboutPrivacyPolicy;

  /// No description provided for @aboutPrivacyPolicySub.
  ///
  /// In en, this message translates to:
  /// **'The full policy on the Navis website.'**
  String get aboutPrivacyPolicySub;

  /// About tile that opens the Navis GPL licence text on GitHub.
  ///
  /// In en, this message translates to:
  /// **'License'**
  String get aboutLicense;

  /// No description provided for @aboutLicenseSub.
  ///
  /// In en, this message translates to:
  /// **'GNU GPL v3.0 or later'**
  String get aboutLicenseSub;

  /// About tile that opens the Navis source repository on GitHub.
  ///
  /// In en, this message translates to:
  /// **'Source Code'**
  String get aboutSourceCode;

  /// About tile that opens the Navis issue tracker on GitHub.
  ///
  /// In en, this message translates to:
  /// **'Report a Bug'**
  String get aboutReportBug;

  /// About tile that starts an email to Navis support.
  ///
  /// In en, this message translates to:
  /// **'Contact Support'**
  String get aboutContact;

  /// Notice shown when the system can't open a link or start an email from About or Privacy.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open {target}.'**
  String aboutLinkOpenFailed(String target);

  /// No description provided for @changelogSpecialThanks.
  ///
  /// In en, this message translates to:
  /// **'Special Thanks'**
  String get changelogSpecialThanks;

  /// No description provided for @changelogDiscoveryDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss Update Notes'**
  String get changelogDiscoveryDismiss;

  /// No description provided for @changelogDiscoverySemanticLabel.
  ///
  /// In en, this message translates to:
  /// **'What’s new in version {version}'**
  String changelogDiscoverySemanticLabel(String version);

  /// No description provided for @changelogDiscoveryCheckOut.
  ///
  /// In en, this message translates to:
  /// **'Meet Navis {version}'**
  String changelogDiscoveryCheckOut(String version);

  /// No description provided for @changelogDiscoveryCheckOutNamed.
  ///
  /// In en, this message translates to:
  /// **'Meet Navis {version} “{codename}”'**
  String changelogDiscoveryCheckOutNamed(String version, String codename);

  /// No description provided for @changelogDiscoveryUpdatedTo.
  ///
  /// In en, this message translates to:
  /// **'Updated to {version}'**
  String changelogDiscoveryUpdatedTo(String version);

  /// No description provided for @changelogEmpty.
  ///
  /// In en, this message translates to:
  /// **'No Changelog Entries Yet.'**
  String get changelogEmpty;

  /// No description provided for @changelogEntryTypeNew.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get changelogEntryTypeNew;

  /// No description provided for @changelogEntryTypeImproved.
  ///
  /// In en, this message translates to:
  /// **'Improved'**
  String get changelogEntryTypeImproved;

  /// No description provided for @changelogEntryTypeFixed.
  ///
  /// In en, this message translates to:
  /// **'Fixed'**
  String get changelogEntryTypeFixed;

  /// No description provided for @changelogFilterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get changelogFilterAll;

  /// No description provided for @changelogChangeCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 change} other{{count} changes}}'**
  String changelogChangeCount(int count);

  /// No description provided for @changelogShowAllFixes.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Show 1 more fix} other{Show {count} more fixes}}'**
  String changelogShowAllFixes(int count);

  /// No description provided for @changelogShowFewerFixes.
  ///
  /// In en, this message translates to:
  /// **'Show Fewer Fixes'**
  String get changelogShowFewerFixes;

  /// No description provided for @changelogOtherPlatforms.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 change for other platforms} other{{count} changes for other platforms}}'**
  String changelogOtherPlatforms(int count);

  /// No description provided for @changelogHideOtherPlatforms.
  ///
  /// In en, this message translates to:
  /// **'Hide changes for other platforms'**
  String get changelogHideOtherPlatforms;

  /// No description provided for @changelogEarlierReleases.
  ///
  /// In en, this message translates to:
  /// **'Earlier Releases'**
  String get changelogEarlierReleases;

  /// No description provided for @changelogReleases.
  ///
  /// In en, this message translates to:
  /// **'Releases'**
  String get changelogReleases;

  /// No description provided for @changelogPartOf.
  ///
  /// In en, this message translates to:
  /// **'Part of {version}'**
  String changelogPartOf(String version);

  /// No description provided for @changelogPartOfNamed.
  ///
  /// In en, this message translates to:
  /// **'Part of {version} “{codename}”'**
  String changelogPartOfNamed(String version, String codename);

  /// No description provided for @changelogHighlights.
  ///
  /// In en, this message translates to:
  /// **'Highlights'**
  String get changelogHighlights;

  /// No description provided for @changelogAllChanges.
  ///
  /// In en, this message translates to:
  /// **'All Changes'**
  String get changelogAllChanges;

  /// No description provided for @changelogDiscoveryAndMore.
  ///
  /// In en, this message translates to:
  /// **'{list} and {count} more'**
  String changelogDiscoveryAndMore(String list, int count);

  /// No description provided for @aboutHelpLinksSection.
  ///
  /// In en, this message translates to:
  /// **'Help and Links'**
  String get aboutHelpLinksSection;

  /// No description provided for @aboutLicenses.
  ///
  /// In en, this message translates to:
  /// **'Open-Source Licenses'**
  String get aboutLicenses;

  /// No description provided for @aboutLicensesSub.
  ///
  /// In en, this message translates to:
  /// **'Navis is GPL v3.0 or later. Third-party licenses.'**
  String get aboutLicensesSub;

  /// No description provided for @licensesLead.
  ///
  /// In en, this message translates to:
  /// **'© 2026 Khalifa (Porthorion). Packages with the same license text are grouped together.'**
  String get licensesLead;

  /// No description provided for @licensesPackageCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 package} other{{count} packages}}'**
  String licensesPackageCount(int count);

  /// No description provided for @privacyTitle.
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get privacyTitle;

  /// No description provided for @privacySub.
  ///
  /// In en, this message translates to:
  /// **'How Navis handles your data. Includes the full policy.'**
  String get privacySub;

  /// No description provided for @aboutDataUsageTitle.
  ///
  /// In en, this message translates to:
  /// **'Network Usage'**
  String get aboutDataUsageTitle;

  /// No description provided for @aboutDataUsageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Local network usage estimates by feature and network type.'**
  String get aboutDataUsageSubtitle;

  /// No description provided for @aboutDataUsageToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get aboutDataUsageToday;

  /// No description provided for @aboutDataUsageSevenDays.
  ///
  /// In en, this message translates to:
  /// **'Last 7 Days'**
  String get aboutDataUsageSevenDays;

  /// No description provided for @aboutDataUsageThirtyDays.
  ///
  /// In en, this message translates to:
  /// **'Last 30 Days'**
  String get aboutDataUsageThirtyDays;

  /// No description provided for @aboutDataUsageBreakdown.
  ///
  /// In en, this message translates to:
  /// **'Last 7 Days by Feature'**
  String get aboutDataUsageBreakdown;

  /// No description provided for @aboutDataUsageEmpty.
  ///
  /// In en, this message translates to:
  /// **'No Usage Recorded Yet.'**
  String get aboutDataUsageEmpty;

  /// No description provided for @aboutDataUsageUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Usage stats unavailable.'**
  String get aboutDataUsageUnavailable;

  /// No description provided for @aboutDataUsageRequests.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No requests} =1{1 request} other{{count} requests}}'**
  String aboutDataUsageRequests(int count);

  /// No description provided for @aboutDataUsageReset.
  ///
  /// In en, this message translates to:
  /// **'Reset Usage Stats'**
  String get aboutDataUsageReset;

  /// No description provided for @aboutDataUsageResetConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset Usage Stats?'**
  String get aboutDataUsageResetConfirmTitle;

  /// No description provided for @aboutDataUsageResetConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'This clears local network usage totals on this device.'**
  String get aboutDataUsageResetConfirmMessage;

  /// No description provided for @aboutDataUsageResetCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get aboutDataUsageResetCancel;

  /// No description provided for @aboutDataUsageResetConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get aboutDataUsageResetConfirmAction;

  /// No description provided for @aboutDataUsageResetFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not reset usage stats.'**
  String get aboutDataUsageResetFailed;

  /// No description provided for @aboutDataUsageNetworkWifi.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi'**
  String get aboutDataUsageNetworkWifi;

  /// No description provided for @aboutDataUsageNetworkMobile.
  ///
  /// In en, this message translates to:
  /// **'Mobile'**
  String get aboutDataUsageNetworkMobile;

  /// No description provided for @aboutDataUsageNetworkOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get aboutDataUsageNetworkOffline;

  /// No description provided for @aboutDataUsageNetworkOther.
  ///
  /// In en, this message translates to:
  /// **'Other Network'**
  String get aboutDataUsageNetworkOther;

  /// No description provided for @aboutDataUsageCategoryAudioStreaming.
  ///
  /// In en, this message translates to:
  /// **'Audio Streaming'**
  String get aboutDataUsageCategoryAudioStreaming;

  /// No description provided for @aboutDataUsageCategoryDownloads.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get aboutDataUsageCategoryDownloads;

  /// No description provided for @aboutDataUsageCategoryCoverArt.
  ///
  /// In en, this message translates to:
  /// **'Cover Art'**
  String get aboutDataUsageCategoryCoverArt;

  /// No description provided for @aboutDataUsageCategoryLibrarySync.
  ///
  /// In en, this message translates to:
  /// **'Library Sync'**
  String get aboutDataUsageCategoryLibrarySync;

  /// No description provided for @aboutDataUsageCategoryLyrics.
  ///
  /// In en, this message translates to:
  /// **'Lyrics'**
  String get aboutDataUsageCategoryLyrics;

  /// No description provided for @aboutDataUsageCategoryScrobbling.
  ///
  /// In en, this message translates to:
  /// **'Scrobbling'**
  String get aboutDataUsageCategoryScrobbling;

  /// No description provided for @aboutDataUsageCategoryRecommendations.
  ///
  /// In en, this message translates to:
  /// **'Recommendations'**
  String get aboutDataUsageCategoryRecommendations;

  /// No description provided for @aboutDataUsageCategoryUpdates.
  ///
  /// In en, this message translates to:
  /// **'Updates'**
  String get aboutDataUsageCategoryUpdates;

  /// No description provided for @aboutDataUsageCategoryOtherApi.
  ///
  /// In en, this message translates to:
  /// **'Other API'**
  String get aboutDataUsageCategoryOtherApi;

  /// No description provided for @updateCheckTitle.
  ///
  /// In en, this message translates to:
  /// **'Check for Updates'**
  String get updateCheckTitle;

  /// No description provided for @updateCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t check for updates. Check your connection and try again.'**
  String get updateCheckFailed;

  /// No description provided for @updateChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get updateChecking;

  /// No description provided for @updatePillUpToDate.
  ///
  /// In en, this message translates to:
  /// **'Up to date · Check again'**
  String get updatePillUpToDate;

  /// No description provided for @updatePillFailed.
  ///
  /// In en, this message translates to:
  /// **'Check failed · Try again'**
  String get updatePillFailed;

  /// No description provided for @updatePillInstall.
  ///
  /// In en, this message translates to:
  /// **'Update to {version}'**
  String updatePillInstall(String version);

  /// No description provided for @updatePillDownload.
  ///
  /// In en, this message translates to:
  /// **'Download {version}'**
  String updatePillDownload(String version);

  /// No description provided for @updateCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get updateCheckAgain;

  /// No description provided for @updateAvailableTitle.
  ///
  /// In en, this message translates to:
  /// **'Update Available'**
  String get updateAvailableTitle;

  /// No description provided for @updateAvailableBody.
  ///
  /// In en, this message translates to:
  /// **'{version} is ready to download.'**
  String updateAvailableBody(String version);

  /// No description provided for @updateReadyTitle.
  ///
  /// In en, this message translates to:
  /// **'Navis {version} Is Ready'**
  String updateReadyTitle(String version);

  /// No description provided for @updateReadyBodyInstall.
  ///
  /// In en, this message translates to:
  /// **'Installs in a minute.'**
  String get updateReadyBodyInstall;

  /// No description provided for @updateReadyBodyDownload.
  ///
  /// In en, this message translates to:
  /// **'Opens the download page.'**
  String get updateReadyBodyDownload;

  /// No description provided for @updateDownload.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get updateDownload;

  /// No description provided for @updateDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get updateDismiss;

  /// No description provided for @updateAvailableNotice.
  ///
  /// In en, this message translates to:
  /// **'Update available'**
  String get updateAvailableNotice;

  /// No description provided for @updateView.
  ///
  /// In en, this message translates to:
  /// **'View'**
  String get updateView;

  /// No description provided for @updateUpToDate.
  ///
  /// In en, this message translates to:
  /// **'Navis is up to date.'**
  String get updateUpToDate;

  /// No description provided for @updateInstall.
  ///
  /// In en, this message translates to:
  /// **'Install'**
  String get updateInstall;

  /// No description provided for @updateRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get updateRetry;

  /// No description provided for @updateReleaseNotes.
  ///
  /// In en, this message translates to:
  /// **'Release Notes'**
  String get updateReleaseNotes;

  /// No description provided for @updateDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading {version}…'**
  String updateDownloading(String version);

  /// No description provided for @updateReadyToInstall.
  ///
  /// In en, this message translates to:
  /// **'Download complete. Ready to install.'**
  String get updateReadyToInstall;

  /// No description provided for @updateDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Download failed. Please try again.'**
  String get updateDownloadFailed;

  /// Shown when a downloaded update fails the signed manifest size or SHA-256 integrity check.
  ///
  /// In en, this message translates to:
  /// **'The update download was damaged. Try again.'**
  String get updateDownloadDamaged;

  /// No description provided for @updateApplyFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not apply the update automatically.'**
  String get updateApplyFailed;

  /// No description provided for @updateReadyToRestart.
  ///
  /// In en, this message translates to:
  /// **'Download complete. Restart the app to apply the update.'**
  String get updateReadyToRestart;

  /// No description provided for @updateRestartAndUpdate.
  ///
  /// In en, this message translates to:
  /// **'Restart & Update'**
  String get updateRestartAndUpdate;

  /// No description provided for @updateApplying.
  ///
  /// In en, this message translates to:
  /// **'Applying update…'**
  String get updateApplying;

  /// Shown in the update dialog while the Linux package manager (apt or dnf) installs a downloaded deb/rpm update, including while the system authentication prompt is open.
  ///
  /// In en, this message translates to:
  /// **'Installing the update. This can take a minute.'**
  String get updateInstallingPackage;

  /// No description provided for @updateNoWriteAccess.
  ///
  /// In en, this message translates to:
  /// **'Navis cannot update itself from this location. Please download manually.'**
  String get updateNoWriteAccess;

  /// No description provided for @updateMoveToApplications.
  ///
  /// In en, this message translates to:
  /// **'Move Navis to the Applications folder to update it.'**
  String get updateMoveToApplications;

  /// No description provided for @updateUsePackageManager.
  ///
  /// In en, this message translates to:
  /// **'Navis was installed by your system\'s package manager. Update it from there, for example with your software updater or AUR helper.'**
  String get updateUsePackageManager;

  /// No description provided for @updateSignatureMismatch.
  ///
  /// In en, this message translates to:
  /// **'This update is signed with a different key than your installed version. Uninstall Navis, then install the new version manually.'**
  String get updateSignatureMismatch;

  /// No description provided for @updateDownloadManually.
  ///
  /// In en, this message translates to:
  /// **'Download Manually'**
  String get updateDownloadManually;

  /// No description provided for @updatePlayStoreTitle.
  ///
  /// In en, this message translates to:
  /// **'Update on Google Play'**
  String get updatePlayStoreTitle;

  /// No description provided for @updatePlayStoreBody.
  ///
  /// In en, this message translates to:
  /// **'{version} is available on Google Play. Update there to get the latest release.'**
  String updatePlayStoreBody(String version);

  /// No description provided for @updateOpenPlayStore.
  ///
  /// In en, this message translates to:
  /// **'Open in Play Store'**
  String get updateOpenPlayStore;

  /// No description provided for @updatePlayStoreFallbackNotice.
  ///
  /// In en, this message translates to:
  /// **'Could not open Google Play. Opening the release page instead.'**
  String get updatePlayStoreFallbackNotice;

  /// No description provided for @appearancePagesSectionLabel.
  ///
  /// In en, this message translates to:
  /// **'Page Visibility'**
  String get appearancePagesSectionLabel;

  /// No description provided for @appearanceShowRadioPageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Show the Radio tab in the Library screen.'**
  String get appearanceShowRadioPageSubtitle;

  /// No description provided for @appearanceShowDownloadedPageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Show the Downloaded tab in the Library screen.'**
  String get appearanceShowDownloadedPageSubtitle;

  /// No description provided for @appearanceShowPlaylistsPageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Show the Playlists tab in the Library screen.'**
  String get appearanceShowPlaylistsPageSubtitle;

  /// No description provided for @appearanceShowArtistsPageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Show the Artists tab in the Library screen.'**
  String get appearanceShowArtistsPageSubtitle;

  /// No description provided for @appearanceShowLikedPageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Show the Liked tab in the Library screen.'**
  String get appearanceShowLikedPageSubtitle;

  /// No description provided for @appearanceGridDensityAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get appearanceGridDensityAuto;

  /// No description provided for @appearancePreviewLabel.
  ///
  /// In en, this message translates to:
  /// **'Preview · {section}'**
  String appearancePreviewLabel(String section);

  /// Position of the shown section among the page's sections, beside the preview label.
  ///
  /// In en, this message translates to:
  /// **'{index} / {count}'**
  String appearancePreviewCounter(int index, int count);

  /// No description provided for @appearancePreviewButton.
  ///
  /// In en, this message translates to:
  /// **'Button'**
  String get appearancePreviewButton;

  /// No description provided for @appearancePreviewSheet.
  ///
  /// In en, this message translates to:
  /// **'Sheet Corner'**
  String get appearancePreviewSheet;

  /// No description provided for @appearancePreviewCard.
  ///
  /// In en, this message translates to:
  /// **'Card'**
  String get appearancePreviewCard;

  /// No description provided for @appearanceNpArtShapeSub.
  ///
  /// In en, this message translates to:
  /// **'Changes the cover on Now Playing. The floating nav and player have their own Floating Shape in Layout.'**
  String get appearanceNpArtShapeSub;

  /// No description provided for @appearanceNpArtShapeDesktopSub.
  ///
  /// In en, this message translates to:
  /// **'Changes the cover on Now Playing. The separate Mini Player window has its own Mini Player Shape in Layout.'**
  String get appearanceNpArtShapeDesktopSub;

  /// No description provided for @appearanceMiniPlayerArtShapeLabel.
  ///
  /// In en, this message translates to:
  /// **'Floating Shape'**
  String get appearanceMiniPlayerArtShapeLabel;

  /// No description provided for @appearanceMiniPlayerArtShapeSub.
  ///
  /// In en, this message translates to:
  /// **'Shape of the floating nav and player.'**
  String get appearanceMiniPlayerArtShapeSub;

  /// No description provided for @appearanceMiniPlayerArtShapeDesktopLabel.
  ///
  /// In en, this message translates to:
  /// **'Mini Player Shape'**
  String get appearanceMiniPlayerArtShapeDesktopLabel;

  /// No description provided for @appearanceMiniPlayerArtShapeDesktopSub.
  ///
  /// In en, this message translates to:
  /// **'Shape of the cover in the separate Mini Player window.'**
  String get appearanceMiniPlayerArtShapeDesktopSub;

  /// No description provided for @appearanceDesktopWideNote.
  ///
  /// In en, this message translates to:
  /// **'Applies to Now Playing in a wide window.'**
  String get appearanceDesktopWideNote;

  /// No description provided for @appearanceCoverArtShapeSub.
  ///
  /// In en, this message translates to:
  /// **'The cover shape in album grids and carousels.'**
  String get appearanceCoverArtShapeSub;

  /// No description provided for @appearanceArtistCardShapeSub.
  ///
  /// In en, this message translates to:
  /// **'The shape of artist pictures in grids and carousels.'**
  String get appearanceArtistCardShapeSub;

  /// No description provided for @appearanceCoverArtShapeSubLabel.
  ///
  /// In en, this message translates to:
  /// **'Library & Carousel Art'**
  String get appearanceCoverArtShapeSubLabel;

  /// No description provided for @appearanceNpArtShapeLabel.
  ///
  /// In en, this message translates to:
  /// **'Cover Shape'**
  String get appearanceNpArtShapeLabel;

  /// No description provided for @appearanceNowPlayingLayoutLabel.
  ///
  /// In en, this message translates to:
  /// **'Now Playing Layout'**
  String get appearanceNowPlayingLayoutLabel;

  /// No description provided for @appearanceNowPlayingLayoutSub.
  ///
  /// In en, this message translates to:
  /// **'How the full player arranges the cover and controls.'**
  String get appearanceNowPlayingLayoutSub;

  /// No description provided for @appearanceNowPlayingLayoutClassic.
  ///
  /// In en, this message translates to:
  /// **'Classic'**
  String get appearanceNowPlayingLayoutClassic;

  /// No description provided for @appearanceNowPlayingLayoutClassicSub.
  ///
  /// In en, this message translates to:
  /// **'Framed cover above the controls.'**
  String get appearanceNowPlayingLayoutClassicSub;

  /// No description provided for @appearanceNowPlayingLayoutModern.
  ///
  /// In en, this message translates to:
  /// **'Modern'**
  String get appearanceNowPlayingLayoutModern;

  /// No description provided for @appearanceNowPlayingLayoutModernSub.
  ///
  /// In en, this message translates to:
  /// **'The cover fills the top of the screen. Artwork shape does not apply.'**
  String get appearanceNowPlayingLayoutModernSub;

  /// No description provided for @appearanceNowPlayingLayoutModernHint.
  ///
  /// In en, this message translates to:
  /// **'Looks best with Background set to Artwork.'**
  String get appearanceNowPlayingLayoutModernHint;

  /// No description provided for @appearanceNowPlayingLayoutUpNext.
  ///
  /// In en, this message translates to:
  /// **'Up Next'**
  String get appearanceNowPlayingLayoutUpNext;

  /// No description provided for @appearanceNowPlayingLayoutUpNextSub.
  ///
  /// In en, this message translates to:
  /// **'A large cover with the next songs in a sheet you can pull up.'**
  String get appearanceNowPlayingLayoutUpNextSub;

  /// No description provided for @appearanceNowPlayingLayoutClassicSubDesktop.
  ///
  /// In en, this message translates to:
  /// **'Cover beside the controls.'**
  String get appearanceNowPlayingLayoutClassicSubDesktop;

  /// No description provided for @appearanceNowPlayingLayoutModernSubDesktop.
  ///
  /// In en, this message translates to:
  /// **'A big centred cover with the controls beneath.'**
  String get appearanceNowPlayingLayoutModernSubDesktop;

  /// No description provided for @appearanceNowPlayingLayoutUpNextSubDesktop.
  ///
  /// In en, this message translates to:
  /// **'Classic, with the next songs beside it on wide windows and under the controls otherwise.'**
  String get appearanceNowPlayingLayoutUpNextSubDesktop;

  /// No description provided for @appearanceNowPlayingTitleAlign.
  ///
  /// In en, this message translates to:
  /// **'Title Alignment'**
  String get appearanceNowPlayingTitleAlign;

  /// No description provided for @appearanceNowPlayingTitleAlignCenter.
  ///
  /// In en, this message translates to:
  /// **'Centred'**
  String get appearanceNowPlayingTitleAlignCenter;

  /// No description provided for @appearanceNowPlayingTitleAlignStart.
  ///
  /// In en, this message translates to:
  /// **'Aligned'**
  String get appearanceNowPlayingTitleAlignStart;

  /// No description provided for @appearanceNowPlayingFullCoverLabel.
  ///
  /// In en, this message translates to:
  /// **'Show Full Cover'**
  String get appearanceNowPlayingFullCoverLabel;

  /// No description provided for @appearanceNowPlayingFullCoverSub.
  ///
  /// In en, this message translates to:
  /// **'The whole cover as a card instead of filling the top of the screen.'**
  String get appearanceNowPlayingFullCoverSub;

  /// No description provided for @appearanceNowPlayingCardEffect.
  ///
  /// In en, this message translates to:
  /// **'Card Effect'**
  String get appearanceNowPlayingCardEffect;

  /// No description provided for @appearanceNowPlayingCardEffectShadow.
  ///
  /// In en, this message translates to:
  /// **'Shadow'**
  String get appearanceNowPlayingCardEffectShadow;

  /// No description provided for @appearanceNowPlayingCardEffectGlow.
  ///
  /// In en, this message translates to:
  /// **'Glow'**
  String get appearanceNowPlayingCardEffectGlow;

  /// No description provided for @appearanceNowPlayingCardEffectFlatNote.
  ///
  /// In en, this message translates to:
  /// **'No shadow or glow while Flat Now Playing is on.'**
  String get appearanceNowPlayingCardEffectFlatNote;

  /// No description provided for @appearanceNowPlayingPushStatusBarLabel.
  ///
  /// In en, this message translates to:
  /// **'Push Status Bar Down'**
  String get appearanceNowPlayingPushStatusBarLabel;

  /// No description provided for @appearanceNowPlayingPushStatusBarSub.
  ///
  /// In en, this message translates to:
  /// **'Starts the player below the status bar.'**
  String get appearanceNowPlayingPushStatusBarSub;

  /// No description provided for @appearanceLyricsModeStyleLabel.
  ///
  /// In en, this message translates to:
  /// **'Lyrics Style'**
  String get appearanceLyricsModeStyleLabel;

  /// No description provided for @appearanceLyricsModeStyleSub.
  ///
  /// In en, this message translates to:
  /// **'How Now Playing looks when you turn on Lyrics.'**
  String get appearanceLyricsModeStyleSub;

  /// No description provided for @appearanceLyricsModeStyleCoverStays.
  ///
  /// In en, this message translates to:
  /// **'Cover'**
  String get appearanceLyricsModeStyleCoverStays;

  /// No description provided for @appearanceLyricsModeStyleImmersive.
  ///
  /// In en, this message translates to:
  /// **'Immersive'**
  String get appearanceLyricsModeStyleImmersive;

  /// No description provided for @appearanceLyricsModeStyleCoverStaysSub.
  ///
  /// In en, this message translates to:
  /// **'The cover moves aside and the lyrics fill the rest.'**
  String get appearanceLyricsModeStyleCoverStaysSub;

  /// No description provided for @appearanceLyricsModeStyleImmersiveSub.
  ///
  /// In en, this message translates to:
  /// **'The lyrics fill the stage over your artwork.'**
  String get appearanceLyricsModeStyleImmersiveSub;

  /// No description provided for @appearanceMiniPlayerStyleLabel.
  ///
  /// In en, this message translates to:
  /// **'Mini Player Style'**
  String get appearanceMiniPlayerStyleLabel;

  /// No description provided for @appearanceMiniPlayerStyleSub.
  ///
  /// In en, this message translates to:
  /// **'The player above the nav bar. Its card always fits around the cover.'**
  String get appearanceMiniPlayerStyleSub;

  /// No description provided for @appearanceMiniPlayerStyleFloating.
  ///
  /// In en, this message translates to:
  /// **'Floating'**
  String get appearanceMiniPlayerStyleFloating;

  /// No description provided for @appearanceMiniPlayerStyleFloatingSub.
  ///
  /// In en, this message translates to:
  /// **'A rounded card that floats above the nav bar.'**
  String get appearanceMiniPlayerStyleFloatingSub;

  /// No description provided for @appearanceMiniPlayerStyleCompact.
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get appearanceMiniPlayerStyleCompact;

  /// No description provided for @appearanceMiniPlayerStyleCompactSub.
  ///
  /// In en, this message translates to:
  /// **'A slimmer player: cover, title and play.'**
  String get appearanceMiniPlayerStyleCompactSub;

  /// No description provided for @appearanceMiniPlayerStyleDocked.
  ///
  /// In en, this message translates to:
  /// **'Docked'**
  String get appearanceMiniPlayerStyleDocked;

  /// No description provided for @appearanceMiniPlayerStyleDockedSub.
  ///
  /// In en, this message translates to:
  /// **'A full-width strip, sitting on the navigation bar.'**
  String get appearanceMiniPlayerStyleDockedSub;

  /// No description provided for @appearanceMiniPlayerStyleDockedNeedsNavBar.
  ///
  /// In en, this message translates to:
  /// **'Docked needs the Docked Nav Bar.'**
  String get appearanceMiniPlayerStyleDockedNeedsNavBar;

  /// No description provided for @appearanceMiniPlayerProgressLabel.
  ///
  /// In en, this message translates to:
  /// **'Mini Player Progress'**
  String get appearanceMiniPlayerProgressLabel;

  /// No description provided for @appearanceMiniPlayerProgressSub.
  ///
  /// In en, this message translates to:
  /// **'Where the song position shows. Radio never shows one.'**
  String get appearanceMiniPlayerProgressSub;

  /// No description provided for @appearanceMiniPlayerProgressRing.
  ///
  /// In en, this message translates to:
  /// **'Play Ring'**
  String get appearanceMiniPlayerProgressRing;

  /// No description provided for @appearanceMiniPlayerProgressRingSub.
  ///
  /// In en, this message translates to:
  /// **'A thin ring around the play button fills as the song plays.'**
  String get appearanceMiniPlayerProgressRingSub;

  /// No description provided for @appearanceMiniPlayerProgressEdgeLine.
  ///
  /// In en, this message translates to:
  /// **'Edge'**
  String get appearanceMiniPlayerProgressEdgeLine;

  /// No description provided for @appearanceMiniPlayerProgressEdgeLineSub.
  ///
  /// In en, this message translates to:
  /// **'A line along the bottom edge of the card, following its curve.'**
  String get appearanceMiniPlayerProgressEdgeLineSub;

  /// No description provided for @appearanceMiniPlayerProgressFill.
  ///
  /// In en, this message translates to:
  /// **'Fill'**
  String get appearanceMiniPlayerProgressFill;

  /// No description provided for @appearanceMiniPlayerProgressFillSub.
  ///
  /// In en, this message translates to:
  /// **'The card fills with your accent from left to right.'**
  String get appearanceMiniPlayerProgressFillSub;

  /// No description provided for @appearanceMiniPlayerProgressCoverRing.
  ///
  /// In en, this message translates to:
  /// **'Cover'**
  String get appearanceMiniPlayerProgressCoverRing;

  /// No description provided for @appearanceMiniPlayerProgressCoverRingSub.
  ///
  /// In en, this message translates to:
  /// **'A ring around the cover fills as the song plays.'**
  String get appearanceMiniPlayerProgressCoverRingSub;

  /// No description provided for @appearanceMiniPlayerProgressOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get appearanceMiniPlayerProgressOff;

  /// No description provided for @appearanceMiniPlayerProgressOffSub.
  ///
  /// In en, this message translates to:
  /// **'No progress on the mini player.'**
  String get appearanceMiniPlayerProgressOffSub;

  /// No description provided for @appearanceMiniPlayerCaption.
  ///
  /// In en, this message translates to:
  /// **'Mini Player'**
  String get appearanceMiniPlayerCaption;

  /// No description provided for @appearanceNavigationCaption.
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get appearanceNavigationCaption;

  /// No description provided for @appearanceNavBarStyleLabel.
  ///
  /// In en, this message translates to:
  /// **'Nav Bar Style'**
  String get appearanceNavBarStyleLabel;

  /// No description provided for @appearanceNavBarStyleSub.
  ///
  /// In en, this message translates to:
  /// **'How you move between Home, Library, Search and Settings.'**
  String get appearanceNavBarStyleSub;

  /// No description provided for @appearanceNavBarStyleFloating.
  ///
  /// In en, this message translates to:
  /// **'Floating'**
  String get appearanceNavBarStyleFloating;

  /// No description provided for @appearanceNavBarStyleFloatingSub.
  ///
  /// In en, this message translates to:
  /// **'A floating bar. The page scrolls visibly around it.'**
  String get appearanceNavBarStyleFloatingSub;

  /// No description provided for @appearanceNavBarStyleDocked.
  ///
  /// In en, this message translates to:
  /// **'Docked'**
  String get appearanceNavBarStyleDocked;

  /// No description provided for @appearanceNavBarStyleDockedSub.
  ///
  /// In en, this message translates to:
  /// **'A full-width bar on the bottom edge.'**
  String get appearanceNavBarStyleDockedSub;

  /// No description provided for @appearancePlayerSeparationLabel.
  ///
  /// In en, this message translates to:
  /// **'Player Separation'**
  String get appearancePlayerSeparationLabel;

  /// No description provided for @appearancePlayerSeparationSub.
  ///
  /// In en, this message translates to:
  /// **'How the mini player and the nav bar divide the merged floating bar.'**
  String get appearancePlayerSeparationSub;

  /// No description provided for @appearancePlayerSeparationDivider.
  ///
  /// In en, this message translates to:
  /// **'Divider'**
  String get appearancePlayerSeparationDivider;

  /// No description provided for @appearancePlayerSeparationPlate.
  ///
  /// In en, this message translates to:
  /// **'Plate'**
  String get appearancePlayerSeparationPlate;

  /// No description provided for @appearancePlayerSeparationNone.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get appearancePlayerSeparationNone;

  /// No description provided for @appearanceFloatingNavLabelsLabel.
  ///
  /// In en, this message translates to:
  /// **'Nav Bar Labels'**
  String get appearanceFloatingNavLabelsLabel;

  /// No description provided for @appearanceFloatingNavLabelsSub.
  ///
  /// In en, this message translates to:
  /// **'Labels under every tab, icons only with a dot under the current one, or Classic: icons with the label of the current tab only.'**
  String get appearanceFloatingNavLabelsSub;

  /// No description provided for @appearanceFloatingNavLabelsLabels.
  ///
  /// In en, this message translates to:
  /// **'Labels'**
  String get appearanceFloatingNavLabelsLabels;

  /// No description provided for @appearanceFloatingNavLabelsIcons.
  ///
  /// In en, this message translates to:
  /// **'Icon Only'**
  String get appearanceFloatingNavLabelsIcons;

  /// No description provided for @appearanceFloatingNavLabelsClassic.
  ///
  /// In en, this message translates to:
  /// **'Classic'**
  String get appearanceFloatingNavLabelsClassic;

  /// No description provided for @appearanceWaveformSeekBarLabel.
  ///
  /// In en, this message translates to:
  /// **'Waveform Seek Bar'**
  String get appearanceWaveformSeekBarLabel;

  /// No description provided for @appearanceWaveformSeekBarSub.
  ///
  /// In en, this message translates to:
  /// **'Draw the song\'s waveform on the seek bar once it is downloaded or cached.'**
  String get appearanceWaveformSeekBarSub;

  /// No description provided for @appearanceWaveformModeOn.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get appearanceWaveformModeOn;

  /// No description provided for @appearanceWaveformModeOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get appearanceWaveformModeOff;

  /// No description provided for @appearanceWaveformStyleLabel.
  ///
  /// In en, this message translates to:
  /// **'Waveform Style'**
  String get appearanceWaveformStyleLabel;

  /// No description provided for @appearanceWaveformStyleBars.
  ///
  /// In en, this message translates to:
  /// **'Bars'**
  String get appearanceWaveformStyleBars;

  /// No description provided for @appearanceWaveformStyleMirrored.
  ///
  /// In en, this message translates to:
  /// **'Mirrored'**
  String get appearanceWaveformStyleMirrored;

  /// No description provided for @appearanceWaveformStyleSmooth.
  ///
  /// In en, this message translates to:
  /// **'Smooth'**
  String get appearanceWaveformStyleSmooth;

  /// No description provided for @appearanceWaveformShowHandleLabel.
  ///
  /// In en, this message translates to:
  /// **'Show Seek Handle'**
  String get appearanceWaveformShowHandleLabel;

  /// No description provided for @appearanceWaveformShowHandleSub.
  ///
  /// In en, this message translates to:
  /// **'Draw a playhead on the waveform. Off shows the played part only.'**
  String get appearanceWaveformShowHandleSub;

  /// No description provided for @desktopPlayerBarSectionLabel.
  ///
  /// In en, this message translates to:
  /// **'Player Bar'**
  String get desktopPlayerBarSectionLabel;

  /// No description provided for @desktopWaveformBarLabel.
  ///
  /// In en, this message translates to:
  /// **'Waveform in the Player Bar'**
  String get desktopWaveformBarLabel;

  /// No description provided for @desktopWaveformBarSub.
  ///
  /// In en, this message translates to:
  /// **'Draw the waveform on the bottom bar\'s seek line. Follows Waveform Seek Bar in Appearance.'**
  String get desktopWaveformBarSub;

  /// No description provided for @appearanceNavHideOnScrollLabel.
  ///
  /// In en, this message translates to:
  /// **'Hide on Scroll'**
  String get appearanceNavHideOnScrollLabel;

  /// No description provided for @appearanceNavHideOnScrollSub.
  ///
  /// In en, this message translates to:
  /// **'Hide the nav bar while scrolling down.'**
  String get appearanceNavHideOnScrollSub;

  /// No description provided for @appearanceArtistCardShapeLabel.
  ///
  /// In en, this message translates to:
  /// **'Artist Card Art'**
  String get appearanceArtistCardShapeLabel;

  /// No description provided for @shapeSquare.
  ///
  /// In en, this message translates to:
  /// **'Square'**
  String get shapeSquare;

  /// No description provided for @shapeRounded.
  ///
  /// In en, this message translates to:
  /// **'Rounded'**
  String get shapeRounded;

  /// No description provided for @shapeCircle.
  ///
  /// In en, this message translates to:
  /// **'Circle'**
  String get shapeCircle;

  /// No description provided for @appearanceArtistViewModeLabel.
  ///
  /// In en, this message translates to:
  /// **'Artist View Mode'**
  String get appearanceArtistViewModeLabel;

  /// No description provided for @appearanceArtistViewModeGrid.
  ///
  /// In en, this message translates to:
  /// **'Grid'**
  String get appearanceArtistViewModeGrid;

  /// No description provided for @appearanceArtistViewModeList.
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get appearanceArtistViewModeList;

  /// No description provided for @appearanceHomeSectionsLabel.
  ///
  /// In en, this message translates to:
  /// **'Home Sections'**
  String get appearanceHomeSectionsLabel;

  /// No description provided for @interfaceHomeSectionsGroupTitle.
  ///
  /// In en, this message translates to:
  /// **'Show and Order Sections'**
  String get interfaceHomeSectionsGroupTitle;

  /// No description provided for @interfaceHomeSectionsCount.
  ///
  /// In en, this message translates to:
  /// **'{shown} of {total} shown'**
  String interfaceHomeSectionsCount(int shown, int total);

  /// No description provided for @appearanceDensityLabel.
  ///
  /// In en, this message translates to:
  /// **'Density'**
  String get appearanceDensityLabel;

  /// No description provided for @appearanceDensitySub.
  ///
  /// In en, this message translates to:
  /// **'Spacing for Home, track lists, playlists and artist lists.'**
  String get appearanceDensitySub;

  /// No description provided for @appearanceDensityComfortable.
  ///
  /// In en, this message translates to:
  /// **'Comfortable'**
  String get appearanceDensityComfortable;

  /// No description provided for @appearanceDensityCompact.
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get appearanceDensityCompact;

  /// No description provided for @appearanceKeepTitleVersionLabel.
  ///
  /// In en, this message translates to:
  /// **'Keep Song Versions Visible'**
  String get appearanceKeepTitleVersionLabel;

  /// No description provided for @appearanceKeepTitleVersionSub.
  ///
  /// In en, this message translates to:
  /// **'Long titles keep tags like (Remastered) or (Radio Edit) whole and shorten the name instead.'**
  String get appearanceKeepTitleVersionSub;

  /// No description provided for @interfaceSearchHeading.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get interfaceSearchHeading;

  /// No description provided for @searchShowRemoteResultsLabel.
  ///
  /// In en, this message translates to:
  /// **'Show Remote Results'**
  String get searchShowRemoteResultsLabel;

  /// No description provided for @searchShowRemoteResultsSub.
  ///
  /// In en, this message translates to:
  /// **'Include songs, albums and artists from your server\'s remote catalogue in Search.'**
  String get searchShowRemoteResultsSub;

  /// No description provided for @settingsSearchKeywordsShowRemoteResults.
  ///
  /// In en, this message translates to:
  /// **'search remote results catalogue external octo-fiesta deezer hide'**
  String get settingsSearchKeywordsShowRemoteResults;

  /// No description provided for @interfaceSongTitlesHeading.
  ///
  /// In en, this message translates to:
  /// **'Song Titles'**
  String get interfaceSongTitlesHeading;

  /// No description provided for @desktopNavbarSectionLabel.
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get desktopNavbarSectionLabel;

  /// No description provided for @desktopNavbarStyleLabel.
  ///
  /// In en, this message translates to:
  /// **'Navigation Style'**
  String get desktopNavbarStyleLabel;

  /// No description provided for @desktopNavbarStyleDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get desktopNavbarStyleDefault;

  /// No description provided for @desktopNavbarStyleIcons.
  ///
  /// In en, this message translates to:
  /// **'Icons'**
  String get desktopNavbarStyleIcons;

  /// No description provided for @desktopNavbarStyleSub.
  ///
  /// In en, this message translates to:
  /// **'Windows narrower than 1100 points always show icons.'**
  String get desktopNavbarStyleSub;

  /// No description provided for @desktopSidePanelSectionLabel.
  ///
  /// In en, this message translates to:
  /// **'Queue and Info Panel'**
  String get desktopSidePanelSectionLabel;

  /// No description provided for @desktopSidePanelStyleLabel.
  ///
  /// In en, this message translates to:
  /// **'Panel Style'**
  String get desktopSidePanelStyleLabel;

  /// No description provided for @desktopSidePanelStyleDocked.
  ///
  /// In en, this message translates to:
  /// **'Docked'**
  String get desktopSidePanelStyleDocked;

  /// No description provided for @desktopSidePanelStyleFloating.
  ///
  /// In en, this message translates to:
  /// **'Floating'**
  String get desktopSidePanelStyleFloating;

  /// No description provided for @desktopSidePanelStyleSub.
  ///
  /// In en, this message translates to:
  /// **'Docked sits beside the page in windows 1200 points and wider; narrower windows always float it.'**
  String get desktopSidePanelStyleSub;

  /// No description provided for @desktopNavbarAutohideLabel.
  ///
  /// In en, this message translates to:
  /// **'Collapse Sidebar'**
  String get desktopNavbarAutohideLabel;

  /// No description provided for @desktopNavbarAutohideSub.
  ///
  /// In en, this message translates to:
  /// **'When inactive, the sidebar collapses to icons. Hover it to expand.'**
  String get desktopNavbarAutohideSub;

  /// No description provided for @desktopNavbarLockTooltip.
  ///
  /// In en, this message translates to:
  /// **'Keep Sidebar Expanded'**
  String get desktopNavbarLockTooltip;

  /// No description provided for @desktopNavbarUnlockTooltip.
  ///
  /// In en, this message translates to:
  /// **'Collapse Sidebar When Inactive'**
  String get desktopNavbarUnlockTooltip;

  /// No description provided for @homeSectionRecentlyLikedAlbums.
  ///
  /// In en, this message translates to:
  /// **'Recently Liked Albums'**
  String get homeSectionRecentlyLikedAlbums;

  /// No description provided for @homeSectionLikedTracks.
  ///
  /// In en, this message translates to:
  /// **'Liked Tracks'**
  String get homeSectionLikedTracks;

  /// No description provided for @homeSectionRecentlyAdded.
  ///
  /// In en, this message translates to:
  /// **'Recently Added'**
  String get homeSectionRecentlyAdded;

  /// No description provided for @homeSectionRecentlyPlayed.
  ///
  /// In en, this message translates to:
  /// **'Recently Played'**
  String get homeSectionRecentlyPlayed;

  /// No description provided for @homeSectionRandomAlbums.
  ///
  /// In en, this message translates to:
  /// **'You Might Like'**
  String get homeSectionRandomAlbums;

  /// No description provided for @homeSectionRandomAlbumList.
  ///
  /// In en, this message translates to:
  /// **'Random Albums'**
  String get homeSectionRandomAlbumList;

  /// No description provided for @homeSectionMostPlayed.
  ///
  /// In en, this message translates to:
  /// **'Most Played'**
  String get homeSectionMostPlayed;

  /// No description provided for @homeSectionRecentlyPlayedTracks.
  ///
  /// In en, this message translates to:
  /// **'Recently Played Tracks'**
  String get homeSectionRecentlyPlayedTracks;

  /// No description provided for @homeSectionFrequentAlbums.
  ///
  /// In en, this message translates to:
  /// **'Frequent Albums'**
  String get homeSectionFrequentAlbums;

  /// No description provided for @homeSectionNewReleases.
  ///
  /// In en, this message translates to:
  /// **'New Releases'**
  String get homeSectionNewReleases;

  /// No description provided for @homeSectionQuickActions.
  ///
  /// In en, this message translates to:
  /// **'Quick Actions'**
  String get homeSectionQuickActions;

  /// No description provided for @homeSectionJumpBackIn.
  ///
  /// In en, this message translates to:
  /// **'Jump Back In'**
  String get homeSectionJumpBackIn;

  /// No description provided for @homeSectionQuickPicks.
  ///
  /// In en, this message translates to:
  /// **'Quick Picks'**
  String get homeSectionQuickPicks;

  /// No description provided for @homeSectionYourArtists.
  ///
  /// In en, this message translates to:
  /// **'Your Artists'**
  String get homeSectionYourArtists;

  /// No description provided for @homeSectionBrowseByGenre.
  ///
  /// In en, this message translates to:
  /// **'Browse by Genre'**
  String get homeSectionBrowseByGenre;

  /// No description provided for @homeSectionNeedsGenresPage.
  ///
  /// In en, this message translates to:
  /// **'Needs the Genres page.'**
  String get homeSectionNeedsGenresPage;

  /// No description provided for @homeSectionNeedsArtistsPage.
  ///
  /// In en, this message translates to:
  /// **'Needs the Artists page.'**
  String get homeSectionNeedsArtistsPage;

  /// No description provided for @homeJumpBackInDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get homeJumpBackInDismiss;

  /// No description provided for @homeJumpBackInPlayedJustNow.
  ///
  /// In en, this message translates to:
  /// **'Played just now'**
  String get homeJumpBackInPlayedJustNow;

  /// No description provided for @homeJumpBackInPlayedMinutes.
  ///
  /// In en, this message translates to:
  /// **'Played {count, plural, =1{1 minute} other{{count} minutes}} ago'**
  String homeJumpBackInPlayedMinutes(int count);

  /// No description provided for @homeJumpBackInPlayedHours.
  ///
  /// In en, this message translates to:
  /// **'Played {count, plural, =1{1 hour} other{{count} hours}} ago'**
  String homeJumpBackInPlayedHours(int count);

  /// No description provided for @homeJumpBackInPlayedDays.
  ///
  /// In en, this message translates to:
  /// **'Played {count, plural, =1{1 day} other{{count} days}} ago'**
  String homeJumpBackInPlayedDays(int count);

  /// No description provided for @homeJumpBackInPlayedWeeks.
  ///
  /// In en, this message translates to:
  /// **'Played {count, plural, =1{1 week} other{{count} weeks}} ago'**
  String homeJumpBackInPlayedWeeks(int count);

  /// No description provided for @homeSectionTurnOnPage.
  ///
  /// In en, this message translates to:
  /// **'Turn On'**
  String get homeSectionTurnOnPage;

  /// No description provided for @homeSectionByDecade.
  ///
  /// In en, this message translates to:
  /// **'By Decade'**
  String get homeSectionByDecade;

  /// No description provided for @homeSectionRadio.
  ///
  /// In en, this message translates to:
  /// **'Radio'**
  String get homeSectionRadio;

  /// No description provided for @homeSectionOnThisDay.
  ///
  /// In en, this message translates to:
  /// **'On This Day'**
  String get homeSectionOnThisDay;

  /// No description provided for @homeSectionNeedsRadioPage.
  ///
  /// In en, this message translates to:
  /// **'Needs the Radio page.'**
  String get homeSectionNeedsRadioPage;

  /// By Decade shelf title; {decade} is the chip label, such as 2010s.
  ///
  /// In en, this message translates to:
  /// **'From the {decade}'**
  String homeByDecadeTitle(String decade);

  /// A By Decade chip: the decade's first year, such as 2010, then s.
  ///
  /// In en, this message translates to:
  /// **'{decade}s'**
  String homeDecadeLabel(String decade);

  /// No description provided for @homePlayedToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get homePlayedToday;

  /// No description provided for @homePlayedYesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get homePlayedYesterday;

  /// No description provided for @cacheSettingsCoverArtSizeLabel.
  ///
  /// In en, this message translates to:
  /// **'Storage used: {size}'**
  String cacheSettingsCoverArtSizeLabel(String size);

  /// No description provided for @cacheSettingsPrecacheTitle.
  ///
  /// In en, this message translates to:
  /// **'Pre-Cache All Album Art'**
  String get cacheSettingsPrecacheTitle;

  /// No description provided for @cacheSettingsPrecacheMeteredConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Download Art on Mobile Data?'**
  String get cacheSettingsPrecacheMeteredConfirmTitle;

  /// No description provided for @cacheSettingsPrecacheMeteredConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This downloads artwork for every album and can use a lot of data on your current connection.'**
  String get cacheSettingsPrecacheMeteredConfirmBody;

  /// No description provided for @cacheSettingsPrecacheMeteredConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Download Anyway'**
  String get cacheSettingsPrecacheMeteredConfirmAction;

  /// No description provided for @cacheSettingsPrecacheSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Download artwork for every album to the device now. Only available when cover art cache has no limit.'**
  String get cacheSettingsPrecacheSubtitle;

  /// No description provided for @cacheSettingsPrecachingProgress.
  ///
  /// In en, this message translates to:
  /// **'Caching {done} of {total}...'**
  String cacheSettingsPrecachingProgress(int done, int total);

  /// No description provided for @serverSettingsSignOutConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Sign Out'**
  String get serverSettingsSignOutConfirmTitle;

  /// No description provided for @serverSettingsSignOutConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'How would you like to handle your local library data? Clearing local data permanently deletes your downloads, caches, library metadata, and history, including playlists and radio stations saved on this device.'**
  String get serverSettingsSignOutConfirmMessage;

  /// Paragraph under each warning that local data gets deleted, not on iOS
  ///
  /// In en, this message translates to:
  /// **'Files in a folder you chose, and files Navis no longer keeps track of or cannot delete, can stay on this device.'**
  String get signOutKeptFilesNote;

  /// The same paragraph on iOS
  ///
  /// In en, this message translates to:
  /// **'Music you added to the Navis folder yourself is deleted too if Navis lists it as a download. Other files there can stay.'**
  String get signOutKeptFilesNoteIOS;

  /// No description provided for @songStatusQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued for download'**
  String get songStatusQueued;

  /// No description provided for @songStatusDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading…'**
  String get songStatusDownloading;

  /// No description provided for @songStatusDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get songStatusDownloaded;

  /// No description provided for @songStatusCachedTooltip.
  ///
  /// In en, this message translates to:
  /// **'Cached — tap to download'**
  String get songStatusCachedTooltip;

  /// No description provided for @downloadsRemoveConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove Download?'**
  String get downloadsRemoveConfirmTitle;

  /// No description provided for @downloadsRemoveConfirmContent.
  ///
  /// In en, this message translates to:
  /// **'The downloaded file will be permanently deleted.'**
  String get downloadsRemoveConfirmContent;

  /// Body of the remove-download question for more than one song, such as an album
  ///
  /// In en, this message translates to:
  /// **'Downloaded files will be permanently deleted.'**
  String get downloadsRemoveConfirmContentSeveral;

  /// Added to the remove-download question when its one file may be the person's own
  ///
  /// In en, this message translates to:
  /// **'This file is in a folder you can add music to. If you put it there yourself, your own file is deleted too.'**
  String get downloadsRemoveOwnFile;

  /// Added to the remove-downloads question when some of the files may be the person's own
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 of these files is in a folder you can add music to. If you put it there yourself, your own file is deleted too.} other{{count} of these files are in a folder you can add music to. If you put them there yourself, your own files are deleted too.}}'**
  String downloadsRemoveOwnFiles(int count);

  /// Error notice after removing downloads when some of them stayed
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 download is still on this device. Try again.} other{{count} downloads are still on this device. Try again.}}'**
  String downloadsRemoveKept(int count);

  /// Error notice after removing downloads failed and the number left is not known
  ///
  /// In en, this message translates to:
  /// **'Some downloads are still on this device. Try again.'**
  String get downloadsRemoveIncomplete;

  /// No description provided for @deleteDownloadAction.
  ///
  /// In en, this message translates to:
  /// **'Delete Download'**
  String get deleteDownloadAction;

  /// No description provided for @libraryAlbumMenuPlay.
  ///
  /// In en, this message translates to:
  /// **'Play Album'**
  String get libraryAlbumMenuPlay;

  /// No description provided for @libraryAlbumMenuAddToQueue.
  ///
  /// In en, this message translates to:
  /// **'Add to Queue'**
  String get libraryAlbumMenuAddToQueue;

  /// No description provided for @libraryAlbumMenuDownload.
  ///
  /// In en, this message translates to:
  /// **'Download Album'**
  String get libraryAlbumMenuDownload;

  /// No description provided for @libraryAlbumAddedToQueue.
  ///
  /// In en, this message translates to:
  /// **'Album added to queue'**
  String get libraryAlbumAddedToQueue;

  /// No description provided for @actionLike.
  ///
  /// In en, this message translates to:
  /// **'Like'**
  String get actionLike;

  /// No description provided for @actionLikeUnavailableRemote.
  ///
  /// In en, this message translates to:
  /// **'Like unavailable for remote songs'**
  String get actionLikeUnavailableRemote;

  /// No description provided for @actionLiked.
  ///
  /// In en, this message translates to:
  /// **'Liked'**
  String get actionLiked;

  /// No description provided for @actionMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get actionMore;

  /// No description provided for @remoteSourceActionUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Not available for remote tracks.'**
  String get remoteSourceActionUnavailable;

  /// No description provided for @remoteSourceInstantMixUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Instant Mix requires a locally scanned track.'**
  String get remoteSourceInstantMixUnavailable;

  /// No description provided for @commonSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get commonSave;

  /// No description provided for @commonDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get commonDelete;

  /// No description provided for @commonRename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get commonRename;

  /// No description provided for @commonRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get commonRemove;

  /// No description provided for @commonReorder.
  ///
  /// In en, this message translates to:
  /// **'Reorder'**
  String get commonReorder;

  /// No description provided for @matchFlowTitle.
  ///
  /// In en, this message translates to:
  /// **'Match Flow'**
  String get matchFlowTitle;

  /// No description provided for @matchFlowPlaybackSettingsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Expand a selected master song into a saved local playback flow.'**
  String get matchFlowPlaybackSettingsSubtitle;

  /// No description provided for @matchFlowManageTitle.
  ///
  /// In en, this message translates to:
  /// **'Manage Match Flows'**
  String get matchFlowManageTitle;

  /// No description provided for @matchFlowCreateAction.
  ///
  /// In en, this message translates to:
  /// **'New Flow'**
  String get matchFlowCreateAction;

  /// No description provided for @matchFlowEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Match Flows Yet'**
  String get matchFlowEmptyTitle;

  /// No description provided for @matchFlowEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Create a flow, choose a master song, then add the songs that should follow it.'**
  String get matchFlowEmptySubtitle;

  /// No description provided for @matchFlowLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Match Flow'**
  String get matchFlowLoadError;

  /// No description provided for @matchFlowSaveError.
  ///
  /// In en, this message translates to:
  /// **'Could not save Match Flow. Try again.'**
  String get matchFlowSaveError;

  /// No description provided for @matchFlowSongAlreadyInFlow.
  ///
  /// In en, this message translates to:
  /// **'This song is already in the flow.'**
  String get matchFlowSongAlreadyInFlow;

  /// No description provided for @matchFlowMissing.
  ///
  /// In en, this message translates to:
  /// **'Match Flow no longer exists.'**
  String get matchFlowMissing;

  /// No description provided for @matchFlowMasterSongInAnotherFlow.
  ///
  /// In en, this message translates to:
  /// **'This song is already the master song in another flow.'**
  String get matchFlowMasterSongInAnotherFlow;

  /// No description provided for @matchFlowSongCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No songs} =1{1 song} other{{count} songs}}'**
  String matchFlowSongCount(int count);

  /// No description provided for @matchFlowContentsTitle.
  ///
  /// In en, this message translates to:
  /// **'Flow Contents'**
  String get matchFlowContentsTitle;

  /// No description provided for @matchFlowExpandContents.
  ///
  /// In en, this message translates to:
  /// **'Expand Flow Contents'**
  String get matchFlowExpandContents;

  /// No description provided for @matchFlowCollapseContents.
  ///
  /// In en, this message translates to:
  /// **'Collapse Flow Contents'**
  String get matchFlowCollapseContents;

  /// No description provided for @matchFlowNoSongs.
  ///
  /// In en, this message translates to:
  /// **'Add a song to set the master.'**
  String get matchFlowNoSongs;

  /// No description provided for @matchFlowAddSongAction.
  ///
  /// In en, this message translates to:
  /// **'Add Song'**
  String get matchFlowAddSongAction;

  /// No description provided for @matchFlowAddSongTitle.
  ///
  /// In en, this message translates to:
  /// **'Add Song'**
  String get matchFlowAddSongTitle;

  /// No description provided for @matchFlowSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search songs'**
  String get matchFlowSearchHint;

  /// No description provided for @matchFlowNoSearchResults.
  ///
  /// In en, this message translates to:
  /// **'No Songs Found'**
  String get matchFlowNoSearchResults;

  /// No description provided for @matchFlowRenameTitle.
  ///
  /// In en, this message translates to:
  /// **'Rename Flow'**
  String get matchFlowRenameTitle;

  /// No description provided for @matchFlowNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Flow Name'**
  String get matchFlowNameLabel;

  /// No description provided for @matchFlowDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete Flow?'**
  String get matchFlowDeleteTitle;

  /// No description provided for @matchFlowDeleteMessage.
  ///
  /// In en, this message translates to:
  /// **'Delete “{name}” and its song order?'**
  String matchFlowDeleteMessage(String name);

  /// No description provided for @matchFlowMasterLabel.
  ///
  /// In en, this message translates to:
  /// **'Master'**
  String get matchFlowMasterLabel;

  /// No description provided for @matchFlowUnresolvedSong.
  ///
  /// In en, this message translates to:
  /// **'Unresolved Song {songId}'**
  String matchFlowUnresolvedSong(String songId);

  /// No description provided for @desktopViewTitle.
  ///
  /// In en, this message translates to:
  /// **'Desktop View'**
  String get desktopViewTitle;

  /// No description provided for @desktopWindowUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Desktop window controls are only available in the desktop app.'**
  String get desktopWindowUnavailable;

  /// No description provided for @desktopMiniPlayerTitle.
  ///
  /// In en, this message translates to:
  /// **'Mini Player'**
  String get desktopMiniPlayerTitle;

  /// No description provided for @desktopMiniPlayerDescription.
  ///
  /// In en, this message translates to:
  /// **'Use a compact, playback-focused Navis window.'**
  String get desktopMiniPlayerDescription;

  /// No description provided for @desktopMiniPlayerOpen.
  ///
  /// In en, this message translates to:
  /// **'Open Mini Player'**
  String get desktopMiniPlayerOpen;

  /// No description provided for @desktopReturnToView.
  ///
  /// In en, this message translates to:
  /// **'Return to Desktop View'**
  String get desktopReturnToView;

  /// No description provided for @desktopMiniPlayerKeepOnTop.
  ///
  /// In en, this message translates to:
  /// **'Keep Mini Player on Top'**
  String get desktopMiniPlayerKeepOnTop;

  /// No description provided for @desktopMiniPlayerStopOnTop.
  ///
  /// In en, this message translates to:
  /// **'Stop Keeping Mini Player on Top'**
  String get desktopMiniPlayerStopOnTop;

  /// No description provided for @desktopMiniPlayerKeepOnTopDescription.
  ///
  /// In en, this message translates to:
  /// **'Keep the compact player above other windows. This only applies in Mini Player.'**
  String get desktopMiniPlayerKeepOnTopDescription;

  /// No description provided for @desktopMiniPlayerKeepOnTopUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Always-on-top is unavailable in this Linux Wayland session. Your desktop compositor controls window stacking.'**
  String get desktopMiniPlayerKeepOnTopUnavailable;

  /// No description provided for @desktopMiniPlayerTooSmallTitle.
  ///
  /// In en, this message translates to:
  /// **'Mini Player Is Too Small'**
  String get desktopMiniPlayerTooSmallTitle;

  /// No description provided for @desktopMiniPlayerTooSmallDescription.
  ///
  /// In en, this message translates to:
  /// **'Mini Player needs at least 560 by 360 logical pixels. Restoring its last valid size.'**
  String get desktopMiniPlayerTooSmallDescription;

  /// No description provided for @desktopNothingPlaying.
  ///
  /// In en, this message translates to:
  /// **'Nothing playing'**
  String get desktopNothingPlaying;

  /// No description provided for @desktopChooseSomething.
  ///
  /// In en, this message translates to:
  /// **'Choose something to play'**
  String get desktopChooseSomething;

  /// No description provided for @desktopNothingPlayingPrompt.
  ///
  /// In en, this message translates to:
  /// **'Return to Desktop View to choose something to play.'**
  String get desktopNothingPlayingPrompt;

  /// No description provided for @desktopPlaybackUnavailableTooltip.
  ///
  /// In en, this message translates to:
  /// **'Unavailable Until Something Is Playing'**
  String get desktopPlaybackUnavailableTooltip;

  /// No description provided for @desktopFavoriteUnavailableForRadio.
  ///
  /// In en, this message translates to:
  /// **'Favorite is unavailable for radio'**
  String get desktopFavoriteUnavailableForRadio;

  /// No description provided for @desktopLyricsUnavailableForRadio.
  ///
  /// In en, this message translates to:
  /// **'Lyrics are unavailable for radio'**
  String get desktopLyricsUnavailableForRadio;

  /// No description provided for @desktopQueueUnavailableForRadio.
  ///
  /// In en, this message translates to:
  /// **'Queue is unavailable for radio'**
  String get desktopQueueUnavailableForRadio;

  /// No description provided for @desktopWindowTooSmallTitle.
  ///
  /// In en, this message translates to:
  /// **'This Window Is Too Small for Desktop View'**
  String get desktopWindowTooSmallTitle;

  /// No description provided for @desktopWindowMinimumDescription.
  ///
  /// In en, this message translates to:
  /// **'Desktop View needs at least 800 by 600 logical pixels.'**
  String get desktopWindowMinimumDescription;

  /// No description provided for @desktopReturnQuestion.
  ///
  /// In en, this message translates to:
  /// **'Return to Desktop View?'**
  String get desktopReturnQuestion;

  /// No description provided for @desktopReturnDescription.
  ///
  /// In en, this message translates to:
  /// **'The window is now large enough for the full desktop interface.'**
  String get desktopReturnDescription;

  /// No description provided for @desktopSwitchToMiniPlayer.
  ///
  /// In en, this message translates to:
  /// **'Switch to Mini Player'**
  String get desktopSwitchToMiniPlayer;

  /// No description provided for @desktopRestoreSize.
  ///
  /// In en, this message translates to:
  /// **'Restore Desktop Size'**
  String get desktopRestoreSize;

  /// No description provided for @desktopKeepMiniPlayer.
  ///
  /// In en, this message translates to:
  /// **'Keep Mini Player'**
  String get desktopKeepMiniPlayer;

  /// No description provided for @desktopViewUnavailableOnDisplay.
  ///
  /// In en, this message translates to:
  /// **'This display cannot fit Desktop View. Mini Player is available until Navis moves to a larger display.'**
  String get desktopViewUnavailableOnDisplay;

  /// No description provided for @unavailableReviewTitle.
  ///
  /// In en, this message translates to:
  /// **'Unavailable Items'**
  String get unavailableReviewTitle;

  /// No description provided for @unavailableReviewEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Nothing Unavailable'**
  String get unavailableReviewEmptyTitle;

  /// No description provided for @unavailableReviewEmpty.
  ///
  /// In en, this message translates to:
  /// **'Songs that disappear from your server show up here, so you can remove them from your likes.'**
  String get unavailableReviewEmpty;

  /// No description provided for @unavailableReviewLead.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 item unavailable} other{{count} items unavailable}}'**
  String unavailableReviewLead(int count);

  /// No description provided for @unavailableReviewGroupRemoveAll.
  ///
  /// In en, this message translates to:
  /// **'Remove All'**
  String get unavailableReviewGroupRemoveAll;

  /// No description provided for @unavailableReviewGroupSongs.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song} other{{count} songs}}'**
  String unavailableReviewGroupSongs(int count);

  /// No description provided for @unavailableReviewIntro.
  ///
  /// In en, this message translates to:
  /// **'These items are no longer on your server. Your likes, ratings and playlists still keep them, and nothing is deleted unless you choose.'**
  String get unavailableReviewIntro;

  /// No description provided for @unavailableReviewLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load the review list.'**
  String get unavailableReviewLoadError;

  /// No description provided for @unavailableReviewUnknownTitle.
  ///
  /// In en, this message translates to:
  /// **'Unknown Item'**
  String get unavailableReviewUnknownTitle;

  /// No description provided for @unavailableReviewReasonMissing.
  ///
  /// In en, this message translates to:
  /// **'No longer on your server. It stays in your likes, ratings and playlists until you decide.'**
  String get unavailableReviewReasonMissing;

  /// No description provided for @unavailableReviewReasonAmbiguous.
  ///
  /// In en, this message translates to:
  /// **'More than one match was possible. Check the replacement before anything is relinked.'**
  String get unavailableReviewReasonAmbiguous;

  /// No description provided for @unavailableReviewReasonConflicting.
  ///
  /// In en, this message translates to:
  /// **'The library shows conflicting details for this item. Check before anything is relinked.'**
  String get unavailableReviewReasonConflicting;

  /// No description provided for @unavailableReviewSectionAlbums.
  ///
  /// In en, this message translates to:
  /// **'Albums'**
  String get unavailableReviewSectionAlbums;

  /// No description provided for @unavailableReviewSectionArtists.
  ///
  /// In en, this message translates to:
  /// **'Artists'**
  String get unavailableReviewSectionArtists;

  /// No description provided for @unavailableReviewSectionOtherSongs.
  ///
  /// In en, this message translates to:
  /// **'Other Songs'**
  String get unavailableReviewSectionOtherSongs;

  /// No description provided for @unavailableReviewKeepAll.
  ///
  /// In en, this message translates to:
  /// **'Keep All'**
  String get unavailableReviewKeepAll;

  /// No description provided for @unavailableReviewRemoveAllFromLiked.
  ///
  /// In en, this message translates to:
  /// **'Remove All from Liked'**
  String get unavailableReviewRemoveAllFromLiked;

  /// No description provided for @unavailableReviewRemoveConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove from Liked?'**
  String get unavailableReviewRemoveConfirmTitle;

  /// No description provided for @unavailableReviewRemoveConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{This song leaves your Liked list. Downloads and playlists keep it.} other{These {count} songs leave your Liked list. Downloads and playlists keep them.}}'**
  String unavailableReviewRemoveConfirmMessage(int count);

  /// No description provided for @unavailableReviewRemoveConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get unavailableReviewRemoveConfirmAction;

  /// No description provided for @unavailableReviewFindMatch.
  ///
  /// In en, this message translates to:
  /// **'Find Match'**
  String get unavailableReviewFindMatch;

  /// No description provided for @unavailableReviewKeepForLater.
  ///
  /// In en, this message translates to:
  /// **'Keep for Later'**
  String get unavailableReviewKeepForLater;

  /// No description provided for @unavailableReviewRemoveFromLiked.
  ///
  /// In en, this message translates to:
  /// **'Remove from Liked'**
  String get unavailableReviewRemoveFromLiked;

  /// No description provided for @unavailableReviewNoMatchFound.
  ///
  /// In en, this message translates to:
  /// **'No matching item found in the current library.'**
  String get unavailableReviewNoMatchFound;

  /// No description provided for @unavailableReviewRelinkTitle.
  ///
  /// In en, this message translates to:
  /// **'Relink Item'**
  String get unavailableReviewRelinkTitle;

  /// No description provided for @unavailableReviewRelinkOld.
  ///
  /// In en, this message translates to:
  /// **'Unavailable Item'**
  String get unavailableReviewRelinkOld;

  /// No description provided for @unavailableReviewRelinkNew.
  ///
  /// In en, this message translates to:
  /// **'Selected Replacement'**
  String get unavailableReviewRelinkNew;

  /// No description provided for @unavailableReviewReferences.
  ///
  /// In en, this message translates to:
  /// **'References Carried Over'**
  String get unavailableReviewReferences;

  /// No description provided for @unavailableReviewRelinkApply.
  ///
  /// In en, this message translates to:
  /// **'Relink'**
  String get unavailableReviewRelinkApply;

  /// No description provided for @unavailableReviewRelinkDismiss.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get unavailableReviewRelinkDismiss;

  /// No description provided for @unavailableReviewPossibleReplacements.
  ///
  /// In en, this message translates to:
  /// **'Possible Replacements'**
  String get unavailableReviewPossibleReplacements;

  /// No description provided for @unavailableReviewStaleSelection.
  ///
  /// In en, this message translates to:
  /// **'This selection is no longer current. Nothing was changed; the list was refreshed.'**
  String get unavailableReviewStaleSelection;

  /// No description provided for @unavailableReviewRelinkFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t relink this item. Try again.'**
  String get unavailableReviewRelinkFailed;

  /// No description provided for @unavailableReviewAlreadyResolved.
  ///
  /// In en, this message translates to:
  /// **'This entry was already resolved.'**
  String get unavailableReviewAlreadyResolved;

  /// No description provided for @unavailableReviewRefCopies.
  ///
  /// In en, this message translates to:
  /// **'Downloads and cached copies: {count}'**
  String unavailableReviewRefCopies(int count);

  /// No description provided for @unavailableReviewRefPlaylists.
  ///
  /// In en, this message translates to:
  /// **'Playlist entries: {count}'**
  String unavailableReviewRefPlaylists(int count);

  /// No description provided for @unavailableReviewRefHistory.
  ///
  /// In en, this message translates to:
  /// **'Played before: {count}'**
  String unavailableReviewRefHistory(int count);

  /// No description provided for @unavailableReviewRefQueue.
  ///
  /// In en, this message translates to:
  /// **'Play queue entries: {count}'**
  String unavailableReviewRefQueue(int count);

  /// No description provided for @unavailableReviewRefLikes.
  ///
  /// In en, this message translates to:
  /// **'Pending like or rating actions: {count}'**
  String unavailableReviewRefLikes(int count);

  /// No description provided for @unavailableReviewRefSongs.
  ///
  /// In en, this message translates to:
  /// **'Songs that follow this item: {count}'**
  String unavailableReviewRefSongs(int count);

  /// No description provided for @unavailableReviewRefNone.
  ///
  /// In en, this message translates to:
  /// **'No local references to carry over.'**
  String get unavailableReviewRefNone;

  /// No description provided for @appearanceSectionArtwork.
  ///
  /// In en, this message translates to:
  /// **'Artwork'**
  String get appearanceSectionArtwork;

  /// No description provided for @appearanceArtworkSizeLabel.
  ///
  /// In en, this message translates to:
  /// **'Artwork Size'**
  String get appearanceArtworkSizeLabel;

  /// No description provided for @appearanceArtworkSizeSub.
  ///
  /// In en, this message translates to:
  /// **'Controls artwork size in album and artist grids. Columns adjust to the available space.'**
  String get appearanceArtworkSizeSub;

  /// No description provided for @appearanceArtworkSizeSmall.
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get appearanceArtworkSizeSmall;

  /// No description provided for @appearanceArtworkSizeMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get appearanceArtworkSizeMedium;

  /// No description provided for @appearanceArtworkSizeLarge.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get appearanceArtworkSizeLarge;

  /// No description provided for @appearanceRecommendationsAutoAdvance.
  ///
  /// In en, this message translates to:
  /// **'Auto-Advance Recommendations'**
  String get appearanceRecommendationsAutoAdvance;

  /// No description provided for @appearanceRecommendationsAutoAdvanceSub.
  ///
  /// In en, this message translates to:
  /// **'Move through You Might Like automatically. You can always swipe manually.'**
  String get appearanceRecommendationsAutoAdvanceSub;

  /// No description provided for @appearanceRecommendationsInterval.
  ///
  /// In en, this message translates to:
  /// **'Advance Every'**
  String get appearanceRecommendationsInterval;

  /// No description provided for @appearanceRecommendationsIntervalSeconds.
  ///
  /// In en, this message translates to:
  /// **'{seconds}s'**
  String appearanceRecommendationsIntervalSeconds(int seconds);

  /// No description provided for @contentShelfPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous Items'**
  String get contentShelfPrevious;

  /// No description provided for @contentShelfNext.
  ///
  /// In en, this message translates to:
  /// **'Next Items'**
  String get contentShelfNext;

  /// No description provided for @trackColumnTitle.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get trackColumnTitle;

  /// No description provided for @trackColumnNumber.
  ///
  /// In en, this message translates to:
  /// **'#'**
  String get trackColumnNumber;

  /// No description provided for @trackColumnNumberDescription.
  ///
  /// In en, this message translates to:
  /// **'Track number'**
  String get trackColumnNumberDescription;

  /// No description provided for @trackColumnArtist.
  ///
  /// In en, this message translates to:
  /// **'Artist'**
  String get trackColumnArtist;

  /// No description provided for @trackColumnAlbum.
  ///
  /// In en, this message translates to:
  /// **'Album'**
  String get trackColumnAlbum;

  /// No description provided for @trackColumnDuration.
  ///
  /// In en, this message translates to:
  /// **'Time'**
  String get trackColumnDuration;

  /// No description provided for @playbackSpeedPitchTitle.
  ///
  /// In en, this message translates to:
  /// **'Speed & Pitch'**
  String get playbackSpeedPitchTitle;

  /// No description provided for @playbackPitchLabel.
  ///
  /// In en, this message translates to:
  /// **'Pitch'**
  String get playbackPitchLabel;

  /// No description provided for @playbackPresetLabel.
  ///
  /// In en, this message translates to:
  /// **'Preset'**
  String get playbackPresetLabel;

  /// No description provided for @playbackPresetNone.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get playbackPresetNone;

  /// No description provided for @playbackPresetCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get playbackPresetCustom;

  /// No description provided for @playbackPresetSaveNew.
  ///
  /// In en, this message translates to:
  /// **'Save as New'**
  String get playbackPresetSaveNew;

  /// No description provided for @playbackPresetName.
  ///
  /// In en, this message translates to:
  /// **'Preset Name'**
  String get playbackPresetName;

  /// No description provided for @playbackPresetRename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get playbackPresetRename;

  /// No description provided for @playbackPresetDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get playbackPresetDelete;

  /// No description provided for @playbackPresetNameInvalid.
  ///
  /// In en, this message translates to:
  /// **'Choose a unique name. Normal is reserved.'**
  String get playbackPresetNameInvalid;

  /// No description provided for @playbackPitchUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Pitch control is unavailable on this audio backend.'**
  String get playbackPitchUnavailable;

  /// No description provided for @playbackAdjustmentUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This adjustment is outside the audio backend’s supported range.'**
  String get playbackAdjustmentUnsupported;

  /// No description provided for @playbackAdjustmentApplyFailure.
  ///
  /// In en, this message translates to:
  /// **'Could not apply the adjustment. The previous values have been restored.'**
  String get playbackAdjustmentApplyFailure;

  /// No description provided for @playbackAdjustmentSaveFailure.
  ///
  /// In en, this message translates to:
  /// **'Could not save your changes. Retry to keep them after restart.'**
  String get playbackAdjustmentSaveFailure;

  /// No description provided for @playbackAdjustmentLoadFailure.
  ///
  /// In en, this message translates to:
  /// **'Could not load playback adjustments.'**
  String get playbackAdjustmentLoadFailure;

  /// No description provided for @playbackAdjustmentRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get playbackAdjustmentRetry;

  /// No description provided for @playbackAdjustmentResetBoth.
  ///
  /// In en, this message translates to:
  /// **'Reset Speed & Pitch'**
  String get playbackAdjustmentResetBoth;

  /// No description provided for @playbackAdjustmentCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get playbackAdjustmentCancel;

  /// No description provided for @playbackAdjustmentApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get playbackAdjustmentApply;

  /// No description provided for @playbackAdjustmentSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get playbackAdjustmentSave;

  /// No description provided for @playbackPitchSemitonesValue.
  ///
  /// In en, this message translates to:
  /// **'{value} semitones'**
  String playbackPitchSemitonesValue(String value);

  /// No description provided for @playbackAdjustmentReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get playbackAdjustmentReset;

  /// No description provided for @playbackAdjustmentInvalidNumber.
  ///
  /// In en, this message translates to:
  /// **'Enter a finite decimal number.'**
  String get playbackAdjustmentInvalidNumber;

  /// No description provided for @playbackSpeedMultiplierValue.
  ///
  /// In en, this message translates to:
  /// **'{value}×'**
  String playbackSpeedMultiplierValue(String value);

  /// No description provided for @playbackPitchLock.
  ///
  /// In en, this message translates to:
  /// **'Pitch Lock'**
  String get playbackPitchLock;

  /// No description provided for @playbackPitchLockSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Match pitch to speed.'**
  String get playbackPitchLockSubtitle;

  /// No description provided for @playbackPitchFollowsSpeed.
  ///
  /// In en, this message translates to:
  /// **'Follows playback speed'**
  String get playbackPitchFollowsSpeed;

  /// No description provided for @playbackPitchLockUnsupportedRange.
  ///
  /// In en, this message translates to:
  /// **'Pitch cannot follow this speed on this audio backend. Choose a speed within the supported linked range.'**
  String get playbackPitchLockUnsupportedRange;

  /// No description provided for @playbackAdjustmentPrecision.
  ///
  /// In en, this message translates to:
  /// **'Enter a number with no more than two decimal places.'**
  String get playbackAdjustmentPrecision;

  /// No description provided for @playbackPresetUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Unavailable on this audio backend'**
  String get playbackPresetUnsupported;

  /// No description provided for @playbackPresetActions.
  ///
  /// In en, this message translates to:
  /// **'Preset actions'**
  String get playbackPresetActions;

  /// No description provided for @playbackPresetRenameNamed.
  ///
  /// In en, this message translates to:
  /// **'Rename “{name}”…'**
  String playbackPresetRenameNamed(String name);

  /// No description provided for @playbackPresetDeleteNamed.
  ///
  /// In en, this message translates to:
  /// **'Delete “{name}”'**
  String playbackPresetDeleteNamed(String name);

  /// No description provided for @playbackPresetDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete “{name}”?'**
  String playbackPresetDeleteConfirm(String name);

  /// No description provided for @playbackAdjustmentRange.
  ///
  /// In en, this message translates to:
  /// **'Available range: {minimum} to {maximum}'**
  String playbackAdjustmentRange(String minimum, String maximum);

  /// No description provided for @playbackAdjustmentMinimum.
  ///
  /// In en, this message translates to:
  /// **'Minimum: {value}'**
  String playbackAdjustmentMinimum(String value);

  /// No description provided for @playbackAdjustmentMaximum.
  ///
  /// In en, this message translates to:
  /// **'Maximum: {value}'**
  String playbackAdjustmentMaximum(String value);

  /// No description provided for @playbackSpeedMinimumReached.
  ///
  /// In en, this message translates to:
  /// **'Minimum supported speed reached'**
  String get playbackSpeedMinimumReached;

  /// No description provided for @playbackSpeedMaximumReached.
  ///
  /// In en, this message translates to:
  /// **'Maximum supported speed reached'**
  String get playbackSpeedMaximumReached;

  /// No description provided for @playbackPitchMinimumReached.
  ///
  /// In en, this message translates to:
  /// **'Minimum supported pitch reached'**
  String get playbackPitchMinimumReached;

  /// No description provided for @playbackPitchMaximumReached.
  ///
  /// In en, this message translates to:
  /// **'Maximum supported pitch reached'**
  String get playbackPitchMaximumReached;

  /// No description provided for @playbackAdjustmentIncreaseBy.
  ///
  /// In en, this message translates to:
  /// **'Increase by {step}'**
  String playbackAdjustmentIncreaseBy(String step);

  /// No description provided for @playbackAdjustmentDecreaseBy.
  ///
  /// In en, this message translates to:
  /// **'Decrease by {step}'**
  String playbackAdjustmentDecreaseBy(String step);

  /// No description provided for @playbackQuickAdjustmentsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Speed & Pitch: {summary}'**
  String playbackQuickAdjustmentsTooltip(String summary);

  /// No description provided for @playbackQuickEqualizerTooltip.
  ///
  /// In en, this message translates to:
  /// **'Equalizer: {preset}'**
  String playbackQuickEqualizerTooltip(String preset);

  /// No description provided for @playbackQuickEqualizerOff.
  ///
  /// In en, this message translates to:
  /// **'Equalizer: Off'**
  String get playbackQuickEqualizerOff;

  /// No description provided for @playbackSpeedChangedNotice.
  ///
  /// In en, this message translates to:
  /// **'Playback speed {value}'**
  String playbackSpeedChangedNotice(String value);

  /// No description provided for @desktopMiniPlayerSpeedPitchAction.
  ///
  /// In en, this message translates to:
  /// **'Speed & Pitch…'**
  String get desktopMiniPlayerSpeedPitchAction;

  /// No description provided for @eqQuickOpen.
  ///
  /// In en, this message translates to:
  /// **'Open Equalizer'**
  String get eqQuickOpen;

  /// No description provided for @eqQuickClose.
  ///
  /// In en, this message translates to:
  /// **'Close Equalizer'**
  String get eqQuickClose;

  /// No description provided for @eqQuickEditHint.
  ///
  /// In en, this message translates to:
  /// **'Open Equalizer to edit'**
  String get eqQuickEditHint;

  /// No description provided for @nowPlayingSoundSection.
  ///
  /// In en, this message translates to:
  /// **'Sound'**
  String get nowPlayingSoundSection;

  /// No description provided for @nowPlayingQuickSpeed.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get nowPlayingQuickSpeed;

  /// No description provided for @eqTitle.
  ///
  /// In en, this message translates to:
  /// **'Equalizer'**
  String get eqTitle;

  /// No description provided for @eqSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Shape your sound and save headphone presets'**
  String get eqSubtitle;

  /// No description provided for @eqUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Equalizer is unavailable with this audio engine.'**
  String get eqUnavailable;

  /// No description provided for @eqEnable.
  ///
  /// In en, this message translates to:
  /// **'Enable Equalizer'**
  String get eqEnable;

  /// No description provided for @eqCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get eqCustom;

  /// No description provided for @eqSimple.
  ///
  /// In en, this message translates to:
  /// **'Simple · 5 Bands'**
  String get eqSimple;

  /// No description provided for @eqTenBand.
  ///
  /// In en, this message translates to:
  /// **'10 Bands'**
  String get eqTenBand;

  /// No description provided for @eqAdvanced.
  ///
  /// In en, this message translates to:
  /// **'Advanced'**
  String get eqAdvanced;

  /// No description provided for @eqImportedFixed.
  ///
  /// In en, this message translates to:
  /// **'Imported Fixed Bands'**
  String get eqImportedFixed;

  /// No description provided for @eqMode.
  ///
  /// In en, this message translates to:
  /// **'Editing Mode'**
  String get eqMode;

  /// No description provided for @eqBuiltIn.
  ///
  /// In en, this message translates to:
  /// **'Built In'**
  String get eqBuiltIn;

  /// No description provided for @eqSaveAs.
  ///
  /// In en, this message translates to:
  /// **'Save as New'**
  String get eqSaveAs;

  /// No description provided for @eqRename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get eqRename;

  /// No description provided for @eqDuplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get eqDuplicate;

  /// No description provided for @eqDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get eqDelete;

  /// No description provided for @eqExport.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get eqExport;

  /// No description provided for @eqImport.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get eqImport;

  /// No description provided for @eqImportFile.
  ///
  /// In en, this message translates to:
  /// **'From File'**
  String get eqImportFile;

  /// No description provided for @eqImportPaste.
  ///
  /// In en, this message translates to:
  /// **'Paste Settings'**
  String get eqImportPaste;

  /// No description provided for @eqAutoEq.
  ///
  /// In en, this message translates to:
  /// **'Find Headphones in AutoEQ'**
  String get eqAutoEq;

  /// No description provided for @eqName.
  ///
  /// In en, this message translates to:
  /// **'Preset Name'**
  String get eqName;

  /// No description provided for @eqSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get eqSave;

  /// No description provided for @eqSaveEnable.
  ///
  /// In en, this message translates to:
  /// **'Save and Enable'**
  String get eqSaveEnable;

  /// No description provided for @eqCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get eqCancel;

  /// No description provided for @eqUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get eqUndo;

  /// No description provided for @eqRedo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get eqRedo;

  /// No description provided for @eqReset.
  ///
  /// In en, this message translates to:
  /// **'Reset to Flat'**
  String get eqReset;

  /// No description provided for @eqPreamp.
  ///
  /// In en, this message translates to:
  /// **'Preamp'**
  String get eqPreamp;

  /// No description provided for @eqAutoHeadroom.
  ///
  /// In en, this message translates to:
  /// **'Automatic Headroom'**
  String get eqAutoHeadroom;

  /// No description provided for @eqAutoHeadroomDescription.
  ///
  /// In en, this message translates to:
  /// **'Lowers the volume slightly when your EQ boosts sound enough to distort it.'**
  String get eqAutoHeadroomDescription;

  /// No description provided for @eqClippingRisk.
  ///
  /// In en, this message translates to:
  /// **'Positive gain may clip. Lower preamp or enable automatic headroom.'**
  String get eqClippingRisk;

  /// No description provided for @eqResponse.
  ///
  /// In en, this message translates to:
  /// **'Configured frequency response'**
  String get eqResponse;

  /// No description provided for @eqApplied.
  ///
  /// In en, this message translates to:
  /// **'Applied'**
  String get eqApplied;

  /// No description provided for @eqBypassed.
  ///
  /// In en, this message translates to:
  /// **'Not applied'**
  String get eqBypassed;

  /// No description provided for @eqPending.
  ///
  /// In en, this message translates to:
  /// **'Waiting for audio'**
  String get eqPending;

  /// No description provided for @eqApplying.
  ///
  /// In en, this message translates to:
  /// **'Applying…'**
  String get eqApplying;

  /// No description provided for @eqLegacyReset.
  ///
  /// In en, this message translates to:
  /// **'The experimental equalizer and loudness booster have been replaced. Equalizer starts disabled with a flat curve; please create or import your new presets.'**
  String get eqLegacyReset;

  /// No description provided for @eqDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get eqDismiss;

  /// No description provided for @eqFrequency.
  ///
  /// In en, this message translates to:
  /// **'Frequency'**
  String get eqFrequency;

  /// No description provided for @eqGain.
  ///
  /// In en, this message translates to:
  /// **'Gain'**
  String get eqGain;

  /// No description provided for @eqQ.
  ///
  /// In en, this message translates to:
  /// **'Q'**
  String get eqQ;

  /// No description provided for @eqType.
  ///
  /// In en, this message translates to:
  /// **'Filter Type'**
  String get eqType;

  /// No description provided for @eqPeaking.
  ///
  /// In en, this message translates to:
  /// **'Peaking'**
  String get eqPeaking;

  /// No description provided for @eqLowShelf.
  ///
  /// In en, this message translates to:
  /// **'Low Shelf'**
  String get eqLowShelf;

  /// No description provided for @eqHighShelf.
  ///
  /// In en, this message translates to:
  /// **'High Shelf'**
  String get eqHighShelf;

  /// No description provided for @eqLowPass.
  ///
  /// In en, this message translates to:
  /// **'Low Pass'**
  String get eqLowPass;

  /// No description provided for @eqHighPass.
  ///
  /// In en, this message translates to:
  /// **'High Pass'**
  String get eqHighPass;

  /// No description provided for @eqNotch.
  ///
  /// In en, this message translates to:
  /// **'Notch'**
  String get eqNotch;

  /// No description provided for @eqImportText.
  ///
  /// In en, this message translates to:
  /// **'AutoEQ ParametricEQ / FixedBandEQ text, or Navis preset JSON'**
  String get eqImportText;

  /// No description provided for @eqFixedImport.
  ///
  /// In en, this message translates to:
  /// **'This is a FixedBandEQ preset'**
  String get eqFixedImport;

  /// No description provided for @eqImportPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview Preset'**
  String get eqImportPreview;

  /// No description provided for @eqPreviewDescription.
  ///
  /// In en, this message translates to:
  /// **'Review before saving. Importing does not change playback until you choose Save and enable.'**
  String get eqPreviewDescription;

  /// No description provided for @eqSource.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get eqSource;

  /// No description provided for @eqTarget.
  ///
  /// In en, this message translates to:
  /// **'Target'**
  String get eqTarget;

  /// No description provided for @eqOriginalSource.
  ///
  /// In en, this message translates to:
  /// **'Original source settings are retained with this preset. Your edits do not change its source attribution.'**
  String get eqOriginalSource;

  /// No description provided for @eqSearch.
  ///
  /// In en, this message translates to:
  /// **'Search Headphones'**
  String get eqSearch;

  /// No description provided for @eqRecommendedOnly.
  ///
  /// In en, this message translates to:
  /// **'Recommended Results Only'**
  String get eqRecommendedOnly;

  /// No description provided for @eqRefreshCatalogue.
  ///
  /// In en, this message translates to:
  /// **'Refresh Catalogue'**
  String get eqRefreshCatalogue;

  /// No description provided for @eqCatalogueOffline.
  ///
  /// In en, this message translates to:
  /// **'Search is available offline. Downloading a new preset requires a connection. Saved presets always work offline.'**
  String get eqCatalogueOffline;

  /// No description provided for @eqAttribution.
  ///
  /// In en, this message translates to:
  /// **'AutoEQ by Jaakko Pasanen and contributors · MIT licence'**
  String get eqAttribution;

  /// No description provided for @eqNoResults.
  ///
  /// In en, this message translates to:
  /// **'No matching headphones. Try the full index or import a preset.'**
  String get eqNoResults;

  /// No description provided for @eqDownloadError.
  ///
  /// In en, this message translates to:
  /// **'Could not download this preset. Check your connection and try again.'**
  String get eqDownloadError;

  /// Shown in the AutoEQ dialog when the AutoEQ integration or the online services switch is off.
  ///
  /// In en, this message translates to:
  /// **'Refreshing and downloading are turned off in Integrations settings. Search still works from the built-in catalogue.'**
  String get eqAutoEqOnlineOff;

  /// No description provided for @eqRefreshError.
  ///
  /// In en, this message translates to:
  /// **'Could not refresh. The existing catalogue is still available.'**
  String get eqRefreshError;

  /// No description provided for @eqImportDefaultName.
  ///
  /// In en, this message translates to:
  /// **'Imported preset'**
  String get eqImportDefaultName;

  /// No description provided for @eqImportErrorTooLarge.
  ///
  /// In en, this message translates to:
  /// **'EQ files must be smaller than 1 MB.'**
  String get eqImportErrorTooLarge;

  /// No description provided for @eqImportErrorEmpty.
  ///
  /// In en, this message translates to:
  /// **'The EQ file is empty.'**
  String get eqImportErrorEmpty;

  /// No description provided for @eqImportErrorUnreadable.
  ///
  /// In en, this message translates to:
  /// **'The text in this file could not be read.'**
  String get eqImportErrorUnreadable;

  /// No description provided for @eqImportErrorNavisPreset.
  ///
  /// In en, this message translates to:
  /// **'This Navis preset is damaged or from a newer version.'**
  String get eqImportErrorNavisPreset;

  /// No description provided for @eqImportErrorUnsupportedJson.
  ///
  /// In en, this message translates to:
  /// **'This JSON file is not an EQ format Navis can import.'**
  String get eqImportErrorUnsupportedJson;

  /// No description provided for @eqImportErrorLine.
  ///
  /// In en, this message translates to:
  /// **'Line {line} is not an EQ setting Navis understands.'**
  String eqImportErrorLine(int line);

  /// No description provided for @eqImportErrorValue.
  ///
  /// In en, this message translates to:
  /// **'Line {line} has a value outside the supported range.'**
  String eqImportErrorValue(int line);

  /// No description provided for @eqImportErrorValueNoLine.
  ///
  /// In en, this message translates to:
  /// **'A value is outside the supported range.'**
  String get eqImportErrorValueNoLine;

  /// No description provided for @eqImportErrorTooMany.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{EQ presets can have at most 1 filter.} other{EQ presets can have at most {count} filters.}}'**
  String eqImportErrorTooMany(int count);

  /// No description provided for @eqImportErrorNoFilters.
  ///
  /// In en, this message translates to:
  /// **'No EQ filters were found in this file.'**
  String get eqImportErrorNoFilters;

  /// No description provided for @eqImportErrorPreamp.
  ///
  /// In en, this message translates to:
  /// **'The preamp is outside the supported range.'**
  String get eqImportErrorPreamp;

  /// No description provided for @eqImportErrorFixedBand.
  ///
  /// In en, this message translates to:
  /// **'Fixed-band presets can only contain peaking filters.'**
  String get eqImportErrorFixedBand;

  /// No description provided for @eqImportErrorGraphic.
  ///
  /// In en, this message translates to:
  /// **'A GraphicEQ curve needs at least two points.'**
  String get eqImportErrorGraphic;

  /// No description provided for @eqImportWarningsTitle.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get eqImportWarningsTitle;

  /// No description provided for @eqImportWarningPreampSummed.
  ///
  /// In en, this message translates to:
  /// **'Several preamp lines were added together.'**
  String get eqImportWarningPreampSummed;

  /// No description provided for @eqImportWarningPreampMissing.
  ///
  /// In en, this message translates to:
  /// **'No preamp was set; automatic headroom prevents clipping.'**
  String get eqImportWarningPreampMissing;

  /// No description provided for @eqImportWarningIgnored.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 setting that does not affect the curve was ignored.} other{{count} settings that do not affect the curve were ignored.}}'**
  String eqImportWarningIgnored(int count);

  /// No description provided for @eqImportWarningDropped.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 filter of an unsupported type was left out.} other{{count} filters of unsupported types were left out.}}'**
  String eqImportWarningDropped(int count);

  /// No description provided for @eqImportWarningChannels.
  ///
  /// In en, this message translates to:
  /// **'Only the first channel’s settings were imported.'**
  String get eqImportWarningChannels;

  /// No description provided for @eqImportWarningSplitChannels.
  ///
  /// In en, this message translates to:
  /// **'Left and right differ; the left channel was imported.'**
  String get eqImportWarningSplitChannels;

  /// No description provided for @eqImportWarningGraphic.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{The curve was matched with 1 filter (average difference {rms} dB).} other{The curve was matched with {count} filters (average difference {rms} dB).}}'**
  String eqImportWarningGraphic(int count, String rms);

  /// No description provided for @eqImportError.
  ///
  /// In en, this message translates to:
  /// **'Could not read the preset file.'**
  String get eqImportError;

  /// No description provided for @eqExportError.
  ///
  /// In en, this message translates to:
  /// **'Could not export the preset.'**
  String get eqExportError;

  /// No description provided for @eqNameInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a name of 1–120 characters.'**
  String get eqNameInvalid;

  /// No description provided for @eqNumberInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a finite number in the supported range.'**
  String get eqNumberInvalid;

  /// No description provided for @eqFilterCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 filter} other{{count} filters}}'**
  String eqFilterCount(int count);

  /// No description provided for @eqFiltersAdded.
  ///
  /// In en, this message translates to:
  /// **'({count} added)'**
  String eqFiltersAdded(int count);

  /// No description provided for @eqCatalogueRevision.
  ///
  /// In en, this message translates to:
  /// **'Catalogue revision: {revision}'**
  String eqCatalogueRevision(String revision);

  /// No description provided for @eqRange.
  ///
  /// In en, this message translates to:
  /// **'Supported range: {min} to {max}'**
  String eqRange(String min, String max);

  /// No description provided for @eqDraftSaved.
  ///
  /// In en, this message translates to:
  /// **'Unsaved Changes'**
  String get eqDraftSaved;

  /// No description provided for @eqDraftSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving draft…'**
  String get eqDraftSaving;

  /// No description provided for @eqDiscardChanges.
  ///
  /// In en, this message translates to:
  /// **'Discard Changes'**
  String get eqDiscardChanges;

  /// No description provided for @eqDiscardDescription.
  ///
  /// In en, this message translates to:
  /// **'Discard all mode drafts for this preset and restore its saved settings?'**
  String get eqDiscardDescription;

  /// No description provided for @eqDiscardDelete.
  ///
  /// In en, this message translates to:
  /// **'Discard and Delete'**
  String get eqDiscardDelete;

  /// No description provided for @eqDeleteDraftDescription.
  ///
  /// In en, this message translates to:
  /// **'This preset has drafts. Save them as a new preset or discard them before deleting.'**
  String get eqDeleteDraftDescription;

  /// No description provided for @eqEditAdvanced.
  ///
  /// In en, this message translates to:
  /// **'Edit in Advanced'**
  String get eqEditAdvanced;

  /// No description provided for @eqBand.
  ///
  /// In en, this message translates to:
  /// **'Band {number}'**
  String eqBand(int number);

  /// No description provided for @eqDraftNotSaved.
  ///
  /// In en, this message translates to:
  /// **'Draft could not be saved'**
  String get eqDraftNotSaved;

  /// No description provided for @artistPlaybackPreparing.
  ///
  /// In en, this message translates to:
  /// **'Loading artist queue'**
  String get artistPlaybackPreparing;

  /// No description provided for @artistPlaybackProgress.
  ///
  /// In en, this message translates to:
  /// **'Loaded {completed} of {total, plural, =1{1 album} other{{total} albums}}'**
  String artistPlaybackProgress(int completed, int total);

  /// No description provided for @queueTrackUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Unavailable · skipped automatically'**
  String get queueTrackUnavailable;

  /// No description provided for @eqChooseBand.
  ///
  /// In en, this message translates to:
  /// **'Select Band'**
  String get eqChooseBand;

  /// No description provided for @eqFilterResponse.
  ///
  /// In en, this message translates to:
  /// **'Filter Response'**
  String get eqFilterResponse;

  /// No description provided for @eqFitResponse.
  ///
  /// In en, this message translates to:
  /// **'Fit Response'**
  String get eqFitResponse;

  /// No description provided for @eqOutputResponse.
  ///
  /// In en, this message translates to:
  /// **'Output Response'**
  String get eqOutputResponse;

  /// No description provided for @eqWider.
  ///
  /// In en, this message translates to:
  /// **'Wider'**
  String get eqWider;

  /// No description provided for @eqNarrower.
  ///
  /// In en, this message translates to:
  /// **'Narrower'**
  String get eqNarrower;

  /// No description provided for @eqCalculatingOutput.
  ///
  /// In en, this message translates to:
  /// **'Calculating output response…'**
  String get eqCalculatingOutput;

  /// No description provided for @eqAttenuation.
  ///
  /// In en, this message translates to:
  /// **'Automatic Attenuation'**
  String get eqAttenuation;

  /// No description provided for @eqEffectiveOutput.
  ///
  /// In en, this message translates to:
  /// **'Effective Output Gain'**
  String get eqEffectiveOutput;

  /// No description provided for @eqNumericPreview.
  ///
  /// In en, this message translates to:
  /// **'Live preview. Choose Done to keep this value or Cancel to restore it.'**
  String get eqNumericPreview;

  /// No description provided for @eqNotApplicable.
  ///
  /// In en, this message translates to:
  /// **'Not Applicable'**
  String get eqNotApplicable;

  /// No description provided for @eqFixed.
  ///
  /// In en, this message translates to:
  /// **'Fixed'**
  String get eqFixed;

  /// No description provided for @eqBandEnabled.
  ///
  /// In en, this message translates to:
  /// **'Band Enabled'**
  String get eqBandEnabled;

  /// No description provided for @eqNoBands.
  ///
  /// In en, this message translates to:
  /// **'Add a band to start shaping your sound.'**
  String get eqNoBands;

  /// No description provided for @eqAddBand.
  ///
  /// In en, this message translates to:
  /// **'Add Band'**
  String get eqAddBand;

  /// No description provided for @eqDeleteBand.
  ///
  /// In en, this message translates to:
  /// **'Delete Band'**
  String get eqDeleteBand;

  /// No description provided for @eqGraphDescription.
  ///
  /// In en, this message translates to:
  /// **'Drag a band on the graph, or tap a value to enter it exactly. The graph is a calculated filter response, not a measurement of your headphones.'**
  String get eqGraphDescription;

  /// No description provided for @eqDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get eqDone;

  /// No description provided for @eqAdvancedDraftExists.
  ///
  /// In en, this message translates to:
  /// **'This preset already has an Advanced draft. Resume it or create a new preset from the current curve to keep both.'**
  String get eqAdvancedDraftExists;

  /// No description provided for @eqResumeAdvanced.
  ///
  /// In en, this message translates to:
  /// **'Resume Advanced Draft'**
  String get eqResumeAdvanced;

  /// No description provided for @eqCreateCurvePreset.
  ///
  /// In en, this message translates to:
  /// **'Create a New Preset from This Curve'**
  String get eqCreateCurvePreset;

  /// No description provided for @eqPreampDrag.
  ///
  /// In en, this message translates to:
  /// **'Drag up or down to adjust preamp, or tap to enter a value'**
  String get eqPreampDrag;

  /// No description provided for @eqIncrease.
  ///
  /// In en, this message translates to:
  /// **'Increase Value'**
  String get eqIncrease;

  /// No description provided for @eqDecrease.
  ///
  /// In en, this message translates to:
  /// **'Decrease Value'**
  String get eqDecrease;

  /// No description provided for @eqBandOff.
  ///
  /// In en, this message translates to:
  /// **'Band Off'**
  String get eqBandOff;

  /// No description provided for @eqEnterExact.
  ///
  /// In en, this message translates to:
  /// **'Tap to enter an exact value'**
  String get eqEnterExact;

  /// No description provided for @eqFixedInMode.
  ///
  /// In en, this message translates to:
  /// **'Fixed in this mode. Use Edit in Advanced to change it.'**
  String get eqFixedInMode;

  /// No description provided for @eqBandwidth.
  ///
  /// In en, this message translates to:
  /// **'Bandwidth'**
  String get eqBandwidth;

  /// No description provided for @eqBands.
  ///
  /// In en, this message translates to:
  /// **'Bands'**
  String get eqBands;

  /// No description provided for @eqDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get eqDiscard;

  /// No description provided for @eqYourPresets.
  ///
  /// In en, this message translates to:
  /// **'Your Presets'**
  String get eqYourPresets;

  /// No description provided for @eqBuiltInPresets.
  ///
  /// In en, this message translates to:
  /// **'Built In'**
  String get eqBuiltInPresets;

  /// No description provided for @eqUnsavedWork.
  ///
  /// In en, this message translates to:
  /// **'Unsaved Work'**
  String get eqUnsavedWork;

  /// No description provided for @eqEditHint.
  ///
  /// In en, this message translates to:
  /// **'Double-tap to edit'**
  String get eqEditHint;

  /// No description provided for @eqResumeEditing.
  ///
  /// In en, this message translates to:
  /// **'Resume Editing'**
  String get eqResumeEditing;

  /// No description provided for @eqPresetDeleted.
  ///
  /// In en, this message translates to:
  /// **'Deleted {name}'**
  String eqPresetDeleted(String name);

  /// No description provided for @eqOutput.
  ///
  /// In en, this message translates to:
  /// **'Output'**
  String get eqOutput;

  /// No description provided for @eqPresetLabel.
  ///
  /// In en, this message translates to:
  /// **'Preset'**
  String get eqPresetLabel;

  /// No description provided for @eqChoosePreset.
  ///
  /// In en, this message translates to:
  /// **'Choose a Preset'**
  String get eqChoosePreset;

  /// No description provided for @eqChoosePresetHint.
  ///
  /// In en, this message translates to:
  /// **'Tap a preset to switch to it. The switch at the top turns the equalizer on or off.'**
  String get eqChoosePresetHint;

  /// No description provided for @eqStatusOn.
  ///
  /// In en, this message translates to:
  /// **'On · {status}'**
  String eqStatusOn(String status);

  /// No description provided for @eqStatusOff.
  ///
  /// In en, this message translates to:
  /// **'Off · The equalizer is not being applied'**
  String get eqStatusOff;

  /// No description provided for @eqZoneBass.
  ///
  /// In en, this message translates to:
  /// **'Bass'**
  String get eqZoneBass;

  /// No description provided for @eqZoneMids.
  ///
  /// In en, this message translates to:
  /// **'Mids'**
  String get eqZoneMids;

  /// No description provided for @eqZoneTreble.
  ///
  /// In en, this message translates to:
  /// **'Treble'**
  String get eqZoneTreble;

  /// No description provided for @eqFaderHint.
  ///
  /// In en, this message translates to:
  /// **'Drag up to boost, down to cut'**
  String get eqFaderHint;

  /// No description provided for @eqFaderHintDesktop.
  ///
  /// In en, this message translates to:
  /// **'Drag, scroll or press ↑ ↓ to change by 0.5 dB. Click a value to type it.'**
  String get eqFaderHintDesktop;

  /// No description provided for @eqTypeValue.
  ///
  /// In en, this message translates to:
  /// **'Type a value'**
  String get eqTypeValue;

  /// No description provided for @eqShortcutTooltip.
  ///
  /// In en, this message translates to:
  /// **'{action} ({keys})'**
  String eqShortcutTooltip(String action, String keys);

  /// No description provided for @eqBandLabel.
  ///
  /// In en, this message translates to:
  /// **'{zone} · {frequency}'**
  String eqBandLabel(String zone, String frequency);

  /// No description provided for @eqFaderSemantics.
  ///
  /// In en, this message translates to:
  /// **'{zone}, {frequency} hertz'**
  String eqFaderSemantics(String zone, String frequency);

  /// No description provided for @eqDecreaseGain.
  ///
  /// In en, this message translates to:
  /// **'Lower gain'**
  String get eqDecreaseGain;

  /// No description provided for @eqIncreaseGain.
  ///
  /// In en, this message translates to:
  /// **'Raise gain'**
  String get eqIncreaseGain;

  /// No description provided for @eqEditPreset.
  ///
  /// In en, this message translates to:
  /// **'Edit Preset'**
  String get eqEditPreset;

  /// No description provided for @eqEditCopy.
  ///
  /// In en, this message translates to:
  /// **'Edit a Copy'**
  String get eqEditCopy;

  /// No description provided for @eqBuiltInNote.
  ///
  /// In en, this message translates to:
  /// **'Built-in presets can\'t be changed. Edit makes your own copy; Save as New keeps it.'**
  String get eqBuiltInNote;

  /// No description provided for @eqFindInAutoEq.
  ///
  /// In en, this message translates to:
  /// **'Find in AutoEQ'**
  String get eqFindInAutoEq;

  /// No description provided for @eqPresetActions.
  ///
  /// In en, this message translates to:
  /// **'More options for {name}'**
  String eqPresetActions(String name);

  /// No description provided for @eqEditingPreset.
  ///
  /// In en, this message translates to:
  /// **'Editing preset'**
  String get eqEditingPreset;

  /// No description provided for @eqEditingCopyOf.
  ///
  /// In en, this message translates to:
  /// **'Editing a copy of {name}'**
  String eqEditingCopyOf(String name);

  /// No description provided for @eqDiscardSessionTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard Changes?'**
  String get eqDiscardSessionTitle;

  /// No description provided for @eqDiscardSessionBody.
  ///
  /// In en, this message translates to:
  /// **'Keep your edits as a draft to resume later, or discard them.'**
  String get eqDiscardSessionBody;

  /// No description provided for @eqKeepEditing.
  ///
  /// In en, this message translates to:
  /// **'Keep Editing'**
  String get eqKeepEditing;

  /// No description provided for @eqKeepDraft.
  ///
  /// In en, this message translates to:
  /// **'Keep Draft'**
  String get eqKeepDraft;

  /// No description provided for @eqAutoEqHint.
  ///
  /// In en, this message translates to:
  /// **'Search measured headphone corrections. Works offline.'**
  String get eqAutoEqHint;

  /// No description provided for @eqRecommended.
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get eqRecommended;

  /// No description provided for @eqResultCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 result} other{{count} results}}'**
  String eqResultCount(int count);

  /// No description provided for @eqAuthoredPreamp.
  ///
  /// In en, this message translates to:
  /// **'Preamp You Set'**
  String get eqAuthoredPreamp;

  /// No description provided for @eqOutputExplanation.
  ///
  /// In en, this message translates to:
  /// **'Output gain combines your preamp with any automatic attenuation. The band curve on the graph does not include it.'**
  String get eqOutputExplanation;

  /// No description provided for @eqFilterOn.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get eqFilterOn;

  /// No description provided for @eqFilterOffShort.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get eqFilterOffShort;

  /// No description provided for @eqEditingValue.
  ///
  /// In en, this message translates to:
  /// **'{band} · {parameter}'**
  String eqEditingValue(String band, String parameter);

  /// No description provided for @onboardingSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save setup. Try again.'**
  String get onboardingSaveFailed;

  /// No description provided for @onboardingSkipDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Skip Customization?'**
  String get onboardingSkipDialogTitle;

  /// No description provided for @onboardingSkipDialogMessage.
  ///
  /// In en, this message translates to:
  /// **'Your current settings will be kept. You can reopen this from Settings at any time.'**
  String get onboardingSkipDialogMessage;

  /// Body of the Skip setup dialog before the last step: skipping still shows the Integrations step so the user sees every online service before Navis uses it.
  ///
  /// In en, this message translates to:
  /// **'Your current settings will be kept. Before you start, choose which online services Navis may use. You can reopen setup from Settings at any time.'**
  String get onboardingSkipToIntegrationsDialogMessage;

  /// No description provided for @onboardingKeepCustomizing.
  ///
  /// In en, this message translates to:
  /// **'Keep Customizing'**
  String get onboardingKeepCustomizing;

  /// No description provided for @onboardingSkipSetup.
  ///
  /// In en, this message translates to:
  /// **'Skip Setup'**
  String get onboardingSkipSetup;

  /// No description provided for @onboardingTitle.
  ///
  /// In en, this message translates to:
  /// **'Make Navis Yours'**
  String get onboardingTitle;

  /// No description provided for @onboardingReviewTitle.
  ///
  /// In en, this message translates to:
  /// **'Customize Navis'**
  String get onboardingReviewTitle;

  /// No description provided for @onboardingStepProgress.
  ///
  /// In en, this message translates to:
  /// **'Step {current} of {total}'**
  String onboardingStepProgress(int current, int total);

  /// No description provided for @onboardingStepProgressSemantics.
  ///
  /// In en, this message translates to:
  /// **'Customization step {current} of {total}'**
  String onboardingStepProgressSemantics(int current, int total);

  /// No description provided for @onboardingBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get onboardingBack;

  /// No description provided for @onboardingContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get onboardingContinue;

  /// No description provided for @onboardingFinish.
  ///
  /// In en, this message translates to:
  /// **'Finish'**
  String get onboardingFinish;

  /// No description provided for @onboardingScrollForMore.
  ///
  /// In en, this message translates to:
  /// **'Scroll for more options'**
  String get onboardingScrollForMore;

  /// No description provided for @onboardingAppearanceTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose Your Look'**
  String get onboardingAppearanceTitle;

  /// No description provided for @onboardingAppearanceDescription.
  ///
  /// In en, this message translates to:
  /// **'Choose your theme, style, accent and layout. You can change them later in Settings › Appearance.'**
  String get onboardingAppearanceDescription;

  /// No description provided for @onboardingMoreAppearanceOptions.
  ///
  /// In en, this message translates to:
  /// **'More Appearance Options'**
  String get onboardingMoreAppearanceOptions;

  /// No description provided for @onboardingAccentColor.
  ///
  /// In en, this message translates to:
  /// **'Accent Color'**
  String get onboardingAccentColor;

  /// No description provided for @onboardingAppearanceColorPickerHint.
  ///
  /// In en, this message translates to:
  /// **'This is the full color picker from Appearance settings. You can revisit it there at any time.'**
  String get onboardingAppearanceColorPickerHint;

  /// No description provided for @onboardingListeningTitle.
  ///
  /// In en, this message translates to:
  /// **'Tune Your Listening'**
  String get onboardingListeningTitle;

  /// No description provided for @onboardingListeningDescription.
  ///
  /// In en, this message translates to:
  /// **'Choose stream quality, formats, local playback priority, and track transitions.'**
  String get onboardingListeningDescription;

  /// No description provided for @onboardingWifiQuality.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi Quality'**
  String get onboardingWifiQuality;

  /// No description provided for @onboardingWifiFormat.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi Format'**
  String get onboardingWifiFormat;

  /// No description provided for @onboardingMobileQuality.
  ///
  /// In en, this message translates to:
  /// **'Mobile Quality'**
  String get onboardingMobileQuality;

  /// No description provided for @onboardingMobileFormat.
  ///
  /// In en, this message translates to:
  /// **'Mobile Format'**
  String get onboardingMobileFormat;

  /// No description provided for @onboardingPreferLocalTitle.
  ///
  /// In en, this message translates to:
  /// **'Play Cached Copies at Any Quality'**
  String get onboardingPreferLocalTitle;

  /// No description provided for @onboardingPreferLocalSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Use a song already cached on this device even if its quality differs from your streaming setting. Downloads always play from your device.'**
  String get onboardingPreferLocalSubtitle;

  /// No description provided for @onboardingScrobbleTitle.
  ///
  /// In en, this message translates to:
  /// **'Scrobble to Your Music Server'**
  String get onboardingScrobbleTitle;

  /// No description provided for @onboardingScrobbleSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Report now-playing and completed plays to your Subsonic server.'**
  String get onboardingScrobbleSubtitle;

  /// No description provided for @onboardingGaplessTitle.
  ///
  /// In en, this message translates to:
  /// **'Gapless Playback'**
  String get onboardingGaplessTitle;

  /// No description provided for @onboardingGaplessSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Move between tracks without an added pause.'**
  String get onboardingGaplessSubtitle;

  /// No description provided for @onboardingCrossfadeTitle.
  ///
  /// In en, this message translates to:
  /// **'Crossfade'**
  String get onboardingCrossfadeTitle;

  /// No description provided for @onboardingCrossfadeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Blend the end of a track into the next one.'**
  String get onboardingCrossfadeSubtitle;

  /// No description provided for @onboardingCrossfadeDuration.
  ///
  /// In en, this message translates to:
  /// **'{seconds, plural, =1{Crossfade duration: 1 second} other{Crossfade duration: {seconds} seconds}}'**
  String onboardingCrossfadeDuration(int seconds);

  /// No description provided for @onboardingCrossfadeSecondsShort.
  ///
  /// In en, this message translates to:
  /// **'{seconds}s'**
  String onboardingCrossfadeSecondsShort(int seconds);

  /// No description provided for @onboardingCrossfadeType.
  ///
  /// In en, this message translates to:
  /// **'Crossfade Type'**
  String get onboardingCrossfadeType;

  /// No description provided for @onboardingCrossfadeTypeSmart.
  ///
  /// In en, this message translates to:
  /// **'Smart — only between different albums'**
  String get onboardingCrossfadeTypeSmart;

  /// No description provided for @onboardingCrossfadeSmartDescription.
  ///
  /// In en, this message translates to:
  /// **'Smart avoids blending tracks from the same album.'**
  String get onboardingCrossfadeSmartDescription;

  /// No description provided for @onboardingCrossfadeNormalDescription.
  ///
  /// In en, this message translates to:
  /// **'Normal blends every eligible track transition.'**
  String get onboardingCrossfadeNormalDescription;

  /// No description provided for @onboardingQueueTitle.
  ///
  /// In en, this message translates to:
  /// **'Queue and Downloads'**
  String get onboardingQueueTitle;

  /// No description provided for @onboardingQueueDescription.
  ///
  /// In en, this message translates to:
  /// **'Control what happens when you play a track and when downloads can run.'**
  String get onboardingQueueDescription;

  /// No description provided for @onboardingAlbumQueueTitle.
  ///
  /// In en, this message translates to:
  /// **'Queue Whole Albums'**
  String get onboardingAlbumQueueTitle;

  /// No description provided for @onboardingAlbumQueueSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Playing a track from an album queues the album from that track.'**
  String get onboardingAlbumQueueSubtitle;

  /// No description provided for @onboardingLikedQueueTitle.
  ///
  /// In en, this message translates to:
  /// **'Queue All Liked Songs'**
  String get onboardingLikedQueueTitle;

  /// No description provided for @onboardingLikedQueueSubtitle.
  ///
  /// In en, this message translates to:
  /// **'On the Liked page, start from the selected song.'**
  String get onboardingLikedQueueSubtitle;

  /// No description provided for @onboardingLikedQueueDisabledSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Enable album queueing to use this option.'**
  String get onboardingLikedQueueDisabledSubtitle;

  /// No description provided for @onboardingWifiOnlyDownloadsTitle.
  ///
  /// In en, this message translates to:
  /// **'Download Only on Wi-Fi'**
  String get onboardingWifiOnlyDownloadsTitle;

  /// No description provided for @onboardingWifiOnlyDownloadsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Avoid downloading music over a metered connection.'**
  String get onboardingWifiOnlyDownloadsSubtitle;

  /// No description provided for @onboardingIntegrationsTitle.
  ///
  /// In en, this message translates to:
  /// **'Integrations'**
  String get onboardingIntegrationsTitle;

  /// No description provided for @onboardingIntegrationsDescription.
  ///
  /// In en, this message translates to:
  /// **'Navis can use these online services as well as your server. Turn off any you don\'t want.'**
  String get onboardingIntegrationsDescription;

  /// No description provided for @onboardingIntegrationsFineTune.
  ///
  /// In en, this message translates to:
  /// **'Fine-tune per feature in Settings › Integrations.'**
  String get onboardingIntegrationsFineTune;

  /// No description provided for @onboardingIntegrationsStoredOff.
  ///
  /// In en, this message translates to:
  /// **'Online services are off on this device. Finish setup with them on, then connect in Settings › Integrations.'**
  String get onboardingIntegrationsStoredOff;

  /// No description provided for @onboardingValidating.
  ///
  /// In en, this message translates to:
  /// **'Validating…'**
  String get onboardingValidating;

  /// No description provided for @onboardingListenBrainzValidate.
  ///
  /// In en, this message translates to:
  /// **'Validate and Connect'**
  String get onboardingListenBrainzValidate;

  /// No description provided for @onboardingLastFmValidateKey.
  ///
  /// In en, this message translates to:
  /// **'Validate Key'**
  String get onboardingLastFmValidateKey;

  /// No description provided for @routeNotFoundTitle.
  ///
  /// In en, this message translates to:
  /// **'Page Not Found'**
  String get routeNotFoundTitle;

  /// No description provided for @routeNotFoundMessage.
  ///
  /// In en, this message translates to:
  /// **'This page is no longer available.'**
  String get routeNotFoundMessage;

  /// No description provided for @routeNotFoundGoHome.
  ///
  /// In en, this message translates to:
  /// **'Go to Home'**
  String get routeNotFoundGoHome;

  /// No description provided for @navigationBackTooltip.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get navigationBackTooltip;

  /// No description provided for @navigationForwardTooltip.
  ///
  /// In en, this message translates to:
  /// **'Forward'**
  String get navigationForwardTooltip;

  /// No description provided for @desktopShortcutsNavigateBackTitle.
  ///
  /// In en, this message translates to:
  /// **'Go Back'**
  String get desktopShortcutsNavigateBackTitle;

  /// No description provided for @desktopShortcutsNavigateBackDescription.
  ///
  /// In en, this message translates to:
  /// **'Return to the previous page; the mouse Back button does the same'**
  String get desktopShortcutsNavigateBackDescription;

  /// No description provided for @desktopShortcutsNavigateForwardTitle.
  ///
  /// In en, this message translates to:
  /// **'Go Forward'**
  String get desktopShortcutsNavigateForwardTitle;

  /// No description provided for @desktopShortcutsNavigateForwardDescription.
  ///
  /// In en, this message translates to:
  /// **'Go to the next page after going back; the mouse Forward button does the same'**
  String get desktopShortcutsNavigateForwardDescription;

  /// Explains why an external radio station cannot play with the master online services switch off.
  ///
  /// In en, this message translates to:
  /// **'Online services are off. Turn them on in Integrations to play stations outside your server.'**
  String get radioPlaybackBlockedOnlineServicesOff;

  /// Error when secure storage cannot delete the ListenBrainz credential; connection remains unchanged.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the ListenBrainz token. Try again.'**
  String get integrationsListenBrainzDisconnectFailed;

  /// System notification: name of the Android channel for library scan notifications.
  ///
  /// In en, this message translates to:
  /// **'Library Scan'**
  String get notificationLibraryScanChannelName;

  /// System notification: description of the library scan channel in system settings.
  ///
  /// In en, this message translates to:
  /// **'Library scan progress and completion updates'**
  String get notificationLibraryScanChannelDescription;

  /// System notification: title of the ongoing library scan progress notification.
  ///
  /// In en, this message translates to:
  /// **'Scanning Library'**
  String get notificationLibraryScanProgressTitle;

  /// System notification: progress body: stage label then processed and total counts.
  ///
  /// In en, this message translates to:
  /// **'{stage} • {processed}/{total}'**
  String notificationLibraryScanProgressBody(
    Object stage,
    int processed,
    int total,
  );

  /// System notification: title when a library scan finishes.
  ///
  /// In en, this message translates to:
  /// **'Library Scan Complete'**
  String get notificationLibraryScanCompleteTitle;

  /// System notification: body when a scan finished and hydrated albums.
  ///
  /// In en, this message translates to:
  /// **'Updated metadata and hydrated {count, plural, =1{1 album} other{{count} albums}}.'**
  String notificationLibraryScanCompleteHydrated(int count);

  /// System notification: body when a scan refreshed metadata without hydrating albums.
  ///
  /// In en, this message translates to:
  /// **'Metadata refresh finished successfully.'**
  String get notificationLibraryScanCompleteRefreshed;

  /// System notification: body when a scan found nothing to change.
  ///
  /// In en, this message translates to:
  /// **'Library is already up to date.'**
  String get notificationLibraryScanCompleteUpToDate;

  /// System notification: title when a library scan fails.
  ///
  /// In en, this message translates to:
  /// **'Library Scan Failed'**
  String get notificationLibraryScanFailedTitle;

  /// System notification: safe recovery body for a failed scan; never includes server detail.
  ///
  /// In en, this message translates to:
  /// **'The scan could not finish. Open Navis to try again.'**
  String get notificationLibraryScanFailedBody;

  /// System notification: title when a library scan is cancelled.
  ///
  /// In en, this message translates to:
  /// **'Library Scan Cancelled'**
  String get notificationLibraryScanCancelledTitle;

  /// System notification: recovery body for a cancelled scan.
  ///
  /// In en, this message translates to:
  /// **'The scan stopped before it finished. Open Navis to try again.'**
  String get notificationLibraryScanCancelledBody;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Preparing scan'**
  String get notificationLibraryScanStagePreparing;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Refreshing artists'**
  String get notificationLibraryScanStageFetchingArtists;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Refreshing albums'**
  String get notificationLibraryScanStageFetchingAlbums;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Saving metadata'**
  String get notificationLibraryScanStagePersistingMetadata;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Hydrating songs'**
  String get notificationLibraryScanStageFetchingSongs;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Updating liked items'**
  String get notificationLibraryScanStageFetchingStarred;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Updating playlists'**
  String get notificationLibraryScanStageFetchingPlaylists;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Building catalog update'**
  String get notificationLibraryScanStageCollectingCandidate;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Validating catalog update'**
  String get notificationLibraryScanStageValidatingCandidate;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Applying catalog update'**
  String get notificationLibraryScanStageApplyingCandidate;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Cleaning up catalog update'**
  String get notificationLibraryScanStageCleaningCandidate;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Finalizing scan'**
  String get notificationLibraryScanStageFinalizing;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Scan complete'**
  String get notificationLibraryScanStageCompleted;

  /// System notification: library scan stage label shown in the progress notification.
  ///
  /// In en, this message translates to:
  /// **'Waiting to scan'**
  String get notificationLibraryScanStageIdle;

  /// System notification: name of the Android channel for the media playback notification.
  ///
  /// In en, this message translates to:
  /// **'Playback'**
  String get notificationPlaybackChannelName;

  /// System notification: description of the playback channel in system settings.
  ///
  /// In en, this message translates to:
  /// **'Media playback controls and status'**
  String get notificationPlaybackChannelDescription;

  /// System notification: name of the Android channel for download notifications.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get notificationDownloadsChannelName;

  /// System notification: description of the downloads channel in system settings.
  ///
  /// In en, this message translates to:
  /// **'Download queue and progress updates'**
  String get notificationDownloadsChannelDescription;

  /// In-app notice when a batch of downloads has finished.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 Song Downloaded} other{{count} Songs Downloaded}}'**
  String downloadsNoticeComplete(int count);

  /// In-app download failed notice: opens the Downloads page.
  ///
  /// In en, this message translates to:
  /// **'View'**
  String get downloadsNoticeViewAction;

  /// System notification: title when a download fails; must not include song IDs or backend detail.
  ///
  /// In en, this message translates to:
  /// **'Download Failed'**
  String get notificationDownloadFailedTitle;

  /// System notification: title when a song finishes downloading.
  ///
  /// In en, this message translates to:
  /// **'Downloaded: {title}'**
  String notificationDownloadCompleteTitle(Object title);

  /// System notification: progress title while several songs download at once.
  ///
  /// In en, this message translates to:
  /// **'Downloading {count} Songs'**
  String notificationDownloadProgressMultiple(int count);

  /// System notification: download progress body, a whole percentage.
  ///
  /// In en, this message translates to:
  /// **'{percent}%'**
  String notificationDownloadProgressPercent(int percent);

  /// No description provided for @cacheSettingsResetSection.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get cacheSettingsResetSection;

  /// No description provided for @cacheSettingsDeleteAllPresets.
  ///
  /// In en, this message translates to:
  /// **'Delete All Presets'**
  String get cacheSettingsDeleteAllPresets;

  /// No description provided for @cacheSettingsDeleteAllPresetsDescription.
  ///
  /// In en, this message translates to:
  /// **'Remove all saved Looks and Speed & Pitch presets.'**
  String get cacheSettingsDeleteAllPresetsDescription;

  /// No description provided for @cacheSettingsDeleteAllPresetsConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete all presets?'**
  String get cacheSettingsDeleteAllPresetsConfirmTitle;

  /// No description provided for @cacheSettingsDeleteAllPresetsConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes every saved appearance Look and Speed & Pitch preset, their selections, and any older Fine-Tune color presets. Your current speed, pitch and appearance values stay as they are.'**
  String get cacheSettingsDeleteAllPresetsConfirmBody;

  /// No description provided for @cacheSettingsDeleteAllPresetsSuccess.
  ///
  /// In en, this message translates to:
  /// **'All presets deleted. Your current values are unchanged.'**
  String get cacheSettingsDeleteAllPresetsSuccess;

  /// No description provided for @cacheSettingsDeleteAllPresetsFailure.
  ///
  /// In en, this message translates to:
  /// **'Could not delete presets. Try again.'**
  String get cacheSettingsDeleteAllPresetsFailure;

  /// No description provided for @playbackPresetDeleteFailure.
  ///
  /// In en, this message translates to:
  /// **'Could not delete the preset. It may have changed or could not be saved. Try again.'**
  String get playbackPresetDeleteFailure;

  /// No description provided for @configurationListenBrainzOnlineServicesOff.
  ///
  /// In en, this message translates to:
  /// **'Online services is switched off. Turn it on before connecting to ListenBrainz.'**
  String get configurationListenBrainzOnlineServicesOff;

  /// No description provided for @configurationListenBrainzRateLimited.
  ///
  /// In en, this message translates to:
  /// **'ListenBrainz is limiting requests right now. Your token was not rejected. Try again later.'**
  String get configurationListenBrainzRateLimited;

  /// No description provided for @configurationListenBrainzUnavailableHttp.
  ///
  /// In en, this message translates to:
  /// **'ListenBrainz isn\'t accepting connections right now (HTTP {status}). This is on their side; your token wasn\'t rejected. Try again later.'**
  String configurationListenBrainzUnavailableHttp(int status);

  /// No description provided for @downloadsFolderHoldUnset.
  ///
  /// In en, this message translates to:
  /// **'Downloads are queued. Choose a custom folder or use app storage to continue.'**
  String get downloadsFolderHoldUnset;

  /// No description provided for @downloadsFolderHoldMissing.
  ///
  /// In en, this message translates to:
  /// **'Downloads are queued because the custom folder is missing. Reconnect the storage, choose a folder or use app storage.'**
  String get downloadsFolderHoldMissing;

  /// No description provided for @downloadsFolderHoldInaccessible.
  ///
  /// In en, this message translates to:
  /// **'Downloads are queued because Navis cannot write to the download folder. Allow access again and tap Try Again in Downloads, or choose the folder again, another one or app storage.'**
  String get downloadsFolderHoldInaccessible;

  /// Downloads page banner and notification when the download queue waits because the server answered 401 or 403 for several songs in a row.
  ///
  /// In en, this message translates to:
  /// **'The server refused several songs in a row. Check your account and server, then try again.'**
  String get downloadsHoldServerRefused;

  /// No description provided for @downloadsFolderHoldTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try Again'**
  String get downloadsFolderHoldTryAgain;

  /// No description provided for @downloadsFolderHoldChoose.
  ///
  /// In en, this message translates to:
  /// **'Choose folder'**
  String get downloadsFolderHoldChoose;

  /// No description provided for @downloadsFolderHoldUseAppStorage.
  ///
  /// In en, this message translates to:
  /// **'Use App Storage'**
  String get downloadsFolderHoldUseAppStorage;

  /// No description provided for @downloadsFolderHoldOpenAction.
  ///
  /// In en, this message translates to:
  /// **'Open Downloads'**
  String get downloadsFolderHoldOpenAction;

  /// No description provided for @downloadsFailureNotFound.
  ///
  /// In en, this message translates to:
  /// **'This song is no longer available on the server.'**
  String get downloadsFailureNotFound;

  /// No description provided for @downloadsFailureServerError.
  ///
  /// In en, this message translates to:
  /// **'The server could not send this song. Try again later.'**
  String get downloadsFailureServerError;

  /// No description provided for @downloadsFailureNetwork.
  ///
  /// In en, this message translates to:
  /// **'The connection was lost. Check your network and try again.'**
  String get downloadsFailureNetwork;

  /// No description provided for @downloadsFailureTimeout.
  ///
  /// In en, this message translates to:
  /// **'The server took too long to respond. Try again.'**
  String get downloadsFailureTimeout;

  /// No description provided for @downloadsFailureNotAudio.
  ///
  /// In en, this message translates to:
  /// **'The server sent a page or error message instead of audio.'**
  String get downloadsFailureNotAudio;

  /// No description provided for @downloadsFailureTruncated.
  ///
  /// In en, this message translates to:
  /// **'The download was cut short. Try again.'**
  String get downloadsFailureTruncated;

  /// No description provided for @downloadsFailureNoSpace.
  ///
  /// In en, this message translates to:
  /// **'There is not enough free space for this download.'**
  String get downloadsFailureNoSpace;

  /// No description provided for @downloadsFailureFolderUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The download folder is unavailable. Reconnect it or choose another folder.'**
  String get downloadsFailureFolderUnavailable;

  /// No description provided for @downloadsFailurePermission.
  ///
  /// In en, this message translates to:
  /// **'Navis does not have permission to save this download.'**
  String get downloadsFailurePermission;

  /// No description provided for @downloadsFailureUnknown.
  ///
  /// In en, this message translates to:
  /// **'The download could not be completed. Try again.'**
  String get downloadsFailureUnknown;

  /// No description provided for @downloadsFolderHoldNoSpace.
  ///
  /// In en, this message translates to:
  /// **'Downloads are queued because storage is full. Free some space or choose another folder to continue.'**
  String get downloadsFolderHoldNoSpace;

  /// No description provided for @notificationDownloadHeldTitle.
  ///
  /// In en, this message translates to:
  /// **'Downloads Waiting for Storage or Access'**
  String get notificationDownloadHeldTitle;

  /// No description provided for @libraryTabGenres.
  ///
  /// In en, this message translates to:
  /// **'Genres'**
  String get libraryTabGenres;

  /// No description provided for @appearanceShowGenresPageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Show the Genres tab in the Library screen.'**
  String get appearanceShowGenresPageSubtitle;

  /// No description provided for @genresSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search genres'**
  String get genresSearchHint;

  /// No description provided for @genresSortLabel.
  ///
  /// In en, this message translates to:
  /// **'Sort Genres By'**
  String get genresSortLabel;

  /// No description provided for @genresSortName.
  ///
  /// In en, this message translates to:
  /// **'Name (A-Z)'**
  String get genresSortName;

  /// No description provided for @genresSortSongs.
  ///
  /// In en, this message translates to:
  /// **'Most Songs'**
  String get genresSortSongs;

  /// No description provided for @genresSortAlbums.
  ///
  /// In en, this message translates to:
  /// **'Most Albums'**
  String get genresSortAlbums;

  /// No description provided for @genresLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could Not Load Genres'**
  String get genresLoadError;

  /// No description provided for @genresEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No Genres Yet'**
  String get genresEmptyTitle;

  /// No description provided for @genresEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Genres come from the tags on your server\'s songs. Tag them there, then sync.'**
  String get genresEmptySubtitle;

  /// No description provided for @genresSyncingTitle.
  ///
  /// In en, this message translates to:
  /// **'Reading Genres'**
  String get genresSyncingTitle;

  /// No description provided for @genresSyncingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Genres appear once the library finishes syncing.'**
  String get genresSyncingSubtitle;

  /// No description provided for @genreDisabledNotice.
  ///
  /// In en, this message translates to:
  /// **'Genre page disabled'**
  String get genreDisabledNotice;

  /// No description provided for @genreDisabledShowAction.
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get genreDisabledShowAction;

  /// No description provided for @genreNotFound.
  ///
  /// In en, this message translates to:
  /// **'This genre is no longer in your library.'**
  String get genreNotFound;

  /// No description provided for @genreAlbumsSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search albums'**
  String get genreAlbumsSearchHint;

  /// No description provided for @genreSongsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No Songs Found'**
  String get genreSongsEmpty;

  /// No description provided for @genreSongsSortLabel.
  ///
  /// In en, this message translates to:
  /// **'Sort Songs By'**
  String get genreSongsSortLabel;

  /// No description provided for @genreSongsSortTitle.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get genreSongsSortTitle;

  /// No description provided for @genreSongsSortAlbum.
  ///
  /// In en, this message translates to:
  /// **'Album'**
  String get genreSongsSortAlbum;

  /// No description provided for @searchGenresSection.
  ///
  /// In en, this message translates to:
  /// **'Genres'**
  String get searchGenresSection;

  /// No description provided for @mediaInfoSize.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get mediaInfoSize;

  /// No description provided for @mediaInfoPlayCount.
  ///
  /// In en, this message translates to:
  /// **'Play count'**
  String get mediaInfoPlayCount;

  /// No description provided for @mediaInfoMoreDetails.
  ///
  /// In en, this message translates to:
  /// **'More Details'**
  String get mediaInfoMoreDetails;

  /// No description provided for @mediaInfoYear.
  ///
  /// In en, this message translates to:
  /// **'Year'**
  String get mediaInfoYear;

  /// No description provided for @mediaInfoTrackNumber.
  ///
  /// In en, this message translates to:
  /// **'Track number'**
  String get mediaInfoTrackNumber;

  /// No description provided for @mediaInfoDiscNumber.
  ///
  /// In en, this message translates to:
  /// **'Disc'**
  String get mediaInfoDiscNumber;

  /// No description provided for @mediaInfoChannels.
  ///
  /// In en, this message translates to:
  /// **'Channels'**
  String get mediaInfoChannels;

  /// No description provided for @mediaInfoDuration.
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get mediaInfoDuration;

  /// No description provided for @mediaInfoBpm.
  ///
  /// In en, this message translates to:
  /// **'BPM'**
  String get mediaInfoBpm;

  /// No description provided for @mediaInfoComment.
  ///
  /// In en, this message translates to:
  /// **'Comment'**
  String get mediaInfoComment;

  /// No description provided for @mediaInfoOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get mediaInfoOriginal;

  /// No description provided for @mediaInfoRecordingId.
  ///
  /// In en, this message translates to:
  /// **'MusicBrainz recording ID'**
  String get mediaInfoRecordingId;

  /// No description provided for @mediaInfoAlbumId.
  ///
  /// In en, this message translates to:
  /// **'MusicBrainz release ID'**
  String get mediaInfoAlbumId;

  /// No description provided for @mediaInfoArtistId.
  ///
  /// In en, this message translates to:
  /// **'MusicBrainz artist ID'**
  String get mediaInfoArtistId;

  /// No description provided for @mediaInfoServerPath.
  ///
  /// In en, this message translates to:
  /// **'File path on server'**
  String get mediaInfoServerPath;

  /// No description provided for @mediaInfoReplayGain.
  ///
  /// In en, this message translates to:
  /// **'ReplayGain'**
  String get mediaInfoReplayGain;

  /// No description provided for @nowPlayingReplayGainValue.
  ///
  /// In en, this message translates to:
  /// **'{db} dB · {kind, select, track{track} album{album} smartTrack{track (Smart)} smartAlbum{album (Smart)} untaggedAutomatic{untagged (Automatic)} other{untagged (fixed level)}}'**
  String nowPlayingReplayGainValue(String db, String kind);

  /// No description provided for @nowPlayingHoldForReplayGainSettings.
  ///
  /// In en, this message translates to:
  /// **'Hold for ReplayGain settings'**
  String get nowPlayingHoldForReplayGainSettings;

  /// No description provided for @nowPlayingReplayGainSettingsAction.
  ///
  /// In en, this message translates to:
  /// **'ReplayGain settings'**
  String get nowPlayingReplayGainSettingsAction;

  /// No description provided for @mediaInfoReplayGainTrack.
  ///
  /// In en, this message translates to:
  /// **'Track {gain}'**
  String mediaInfoReplayGainTrack(String gain);

  /// No description provided for @mediaInfoReplayGainAlbum.
  ///
  /// In en, this message translates to:
  /// **'Album {gain}'**
  String mediaInfoReplayGainAlbum(String gain);

  /// No description provided for @mediaInfoClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get mediaInfoClose;

  /// No description provided for @mediaInfoDetailsLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading server details…'**
  String get mediaInfoDetailsLoading;

  /// No description provided for @mediaInfoDetailsUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Server details unavailable'**
  String get mediaInfoDetailsUnavailable;

  /// No description provided for @mediaInfoNoTrack.
  ///
  /// In en, this message translates to:
  /// **'No track information'**
  String get mediaInfoNoTrack;

  /// No description provided for @mediaInfoArtistsTitle.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Artist} other{Artists}}'**
  String mediaInfoArtistsTitle(int count);

  /// No description provided for @mediaInfoShowAllArtists.
  ///
  /// In en, this message translates to:
  /// **'Show All {count}'**
  String mediaInfoShowAllArtists(int count);

  /// No description provided for @mediaInfoShowLessArtists.
  ///
  /// In en, this message translates to:
  /// **'Show Less'**
  String get mediaInfoShowLessArtists;

  /// No description provided for @mediaInfoNowPlaying.
  ///
  /// In en, this message translates to:
  /// **'Now playing'**
  String get mediaInfoNowPlaying;

  /// No description provided for @mediaInfoShortcuts.
  ///
  /// In en, this message translates to:
  /// **'Shortcuts'**
  String get mediaInfoShortcuts;

  /// No description provided for @mediaInfoSourceDownloadedNote.
  ///
  /// In en, this message translates to:
  /// **'Plays from this device'**
  String get mediaInfoSourceDownloadedNote;

  /// No description provided for @mediaInfoSourceServerNote.
  ///
  /// In en, this message translates to:
  /// **'Streamed from your server'**
  String get mediaInfoSourceServerNote;

  /// No description provided for @mediaInfoSourceTranscodedNote.
  ///
  /// In en, this message translates to:
  /// **'Converted by the server while streaming'**
  String get mediaInfoSourceTranscodedNote;

  /// No description provided for @mediaInfoSourceRemoteNote.
  ///
  /// In en, this message translates to:
  /// **'Not in your library, streamed'**
  String get mediaInfoSourceRemoteNote;

  /// No description provided for @mediaInfoFileDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Downloaded file'**
  String get mediaInfoFileDownloaded;

  /// No description provided for @mediaInfoFileServer.
  ///
  /// In en, this message translates to:
  /// **'Server file'**
  String get mediaInfoFileServer;

  /// No description provided for @mediaInfoFileRemote.
  ///
  /// In en, this message translates to:
  /// **'Remote file'**
  String get mediaInfoFileRemote;

  /// No description provided for @mediaInfoBitDepthValue.
  ///
  /// In en, this message translates to:
  /// **'{bits}-bit'**
  String mediaInfoBitDepthValue(int bits);

  /// No description provided for @mediaInfoTrackInfoAction.
  ///
  /// In en, this message translates to:
  /// **'Track info'**
  String get mediaInfoTrackInfoAction;

  /// No description provided for @mediaInfoTrackInfoRow.
  ///
  /// In en, this message translates to:
  /// **'Track Info'**
  String get mediaInfoTrackInfoRow;

  /// No description provided for @mediaInfoTrackInfoRowHint.
  ///
  /// In en, this message translates to:
  /// **'Source, quality and file details'**
  String get mediaInfoTrackInfoRowHint;

  /// No description provided for @nowPlayingHoldForTrackInfo.
  ///
  /// In en, this message translates to:
  /// **'Hold for track info'**
  String get nowPlayingHoldForTrackInfo;

  /// No description provided for @nowPlayingHoldForQueue.
  ///
  /// In en, this message translates to:
  /// **'Hold for the queue'**
  String get nowPlayingHoldForQueue;

  /// No description provided for @nowPlayingHoldForSpeedPitch.
  ///
  /// In en, this message translates to:
  /// **'Hold for Speed & Pitch'**
  String get nowPlayingHoldForSpeedPitch;

  /// No description provided for @castDeviceSettings.
  ///
  /// In en, this message translates to:
  /// **'Device Settings'**
  String get castDeviceSettings;

  /// No description provided for @castDeviceSettingsLoadError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load device settings.'**
  String get castDeviceSettingsLoadError;

  /// No description provided for @castDeviceSettingsSaveError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save that change.'**
  String get castDeviceSettingsSaveError;

  /// No description provided for @castPlaybackHeader.
  ///
  /// In en, this message translates to:
  /// **'Playback'**
  String get castPlaybackHeader;

  /// No description provided for @castStreamingHeader.
  ///
  /// In en, this message translates to:
  /// **'Streaming'**
  String get castStreamingHeader;

  /// No description provided for @castGaplessTitle.
  ///
  /// In en, this message translates to:
  /// **'Gapless Playback'**
  String get castGaplessTitle;

  /// No description provided for @castGaplessSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Preload the next track on the device.'**
  String get castGaplessSubtitle;

  /// No description provided for @castGaplessUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This device can\'t do gapless playback.'**
  String get castGaplessUnsupported;

  /// No description provided for @castCompatibilityHeader.
  ///
  /// In en, this message translates to:
  /// **'Compatibility'**
  String get castCompatibilityHeader;

  /// No description provided for @castFlagPollOnlyTitle.
  ///
  /// In en, this message translates to:
  /// **'Poll for Status'**
  String get castFlagPollOnlyTitle;

  /// No description provided for @castFlagPollOnlySubtitle.
  ///
  /// In en, this message translates to:
  /// **'For devices that don\'t report playback progress.'**
  String get castFlagPollOnlySubtitle;

  /// No description provided for @castFlagStopBeforeLoadTitle.
  ///
  /// In en, this message translates to:
  /// **'Stop Before Next Track'**
  String get castFlagStopBeforeLoadTitle;

  /// No description provided for @castFlagStopBeforeLoadSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Try this if the device doesn\'t change tracks.'**
  String get castFlagStopBeforeLoadSubtitle;

  /// No description provided for @castFlagPlainProtocolInfoTitle.
  ///
  /// In en, this message translates to:
  /// **'Simple Format Info'**
  String get castFlagPlainProtocolInfoTitle;

  /// No description provided for @castFlagPlainProtocolInfoSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Try this if tracks won\'t start on the device.'**
  String get castFlagPlainProtocolInfoSubtitle;

  /// No description provided for @castFlagAlwaysTranscodeMp3Title.
  ///
  /// In en, this message translates to:
  /// **'Always Send MP3'**
  String get castFlagAlwaysTranscodeMp3Title;

  /// No description provided for @castFlagAlwaysTranscodeMp3Subtitle.
  ///
  /// In en, this message translates to:
  /// **'Converts every track to MP3. Try this if some formats won\'t play.'**
  String get castFlagAlwaysTranscodeMp3Subtitle;

  /// No description provided for @castFlagNoVolumeTitle.
  ///
  /// In en, this message translates to:
  /// **'Disable Volume Control'**
  String get castFlagNoVolumeTitle;

  /// No description provided for @castFlagNoVolumeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Use the device\'s own volume controls instead.'**
  String get castFlagNoVolumeSubtitle;

  /// No description provided for @castVolumeStepTitle.
  ///
  /// In en, this message translates to:
  /// **'Volume Step'**
  String get castVolumeStepTitle;

  /// No description provided for @castVolumeStepOption.
  ///
  /// In en, this message translates to:
  /// **'{percent}%'**
  String castVolumeStepOption(int percent);

  /// No description provided for @castStreamModeTitle.
  ///
  /// In en, this message translates to:
  /// **'Stream Mode'**
  String get castStreamModeTitle;

  /// No description provided for @castStreamModeProxy.
  ///
  /// In en, this message translates to:
  /// **'Proxy'**
  String get castStreamModeProxy;

  /// No description provided for @castStreamModeDirectApiKey.
  ///
  /// In en, this message translates to:
  /// **'Direct (API Key)'**
  String get castStreamModeDirectApiKey;

  /// No description provided for @castStreamModeDirectToken.
  ///
  /// In en, this message translates to:
  /// **'Direct (Password Token)'**
  String get castStreamModeDirectToken;

  /// No description provided for @castStreamModeProxyDescription.
  ///
  /// In en, this message translates to:
  /// **'Navis relays the music, so the device never talks to your server.'**
  String get castStreamModeProxyDescription;

  /// No description provided for @castStreamModeDirectApiKeyDescription.
  ///
  /// In en, this message translates to:
  /// **'The device streams from your server with a key made for casting.'**
  String get castStreamModeDirectApiKeyDescription;

  /// No description provided for @castStreamModeDirectTokenDescription.
  ///
  /// In en, this message translates to:
  /// **'The TV gets a sign-in token that can replay your account access. It\'s not the most secure method; use it only on networks you trust.'**
  String get castStreamModeDirectTokenDescription;

  /// No description provided for @castApiKeyHeader.
  ///
  /// In en, this message translates to:
  /// **'API Key'**
  String get castApiKeyHeader;

  /// No description provided for @castApiKeyManaged.
  ///
  /// In en, this message translates to:
  /// **'Navis manages a cast key on {server}.'**
  String castApiKeyManaged(String server);

  /// No description provided for @castApiKeyNeeded.
  ///
  /// In en, this message translates to:
  /// **'Direct casting needs an API key for {server}.'**
  String castApiKeyNeeded(String server);

  /// No description provided for @castApiKeyUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This server doesn\'t support API keys.'**
  String get castApiKeyUnsupported;

  /// No description provided for @castApiKeyRejected.
  ///
  /// In en, this message translates to:
  /// **'The server no longer accepts this key.'**
  String get castApiKeyRejected;

  /// No description provided for @castApiKeyRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove Key'**
  String get castApiKeyRemove;

  /// No description provided for @castApiKeyRemoveMessage.
  ///
  /// In en, this message translates to:
  /// **'Direct casting stops working until you create or paste a new key.'**
  String get castApiKeyRemoveMessage;

  /// No description provided for @castApiKeyCreate.
  ///
  /// In en, this message translates to:
  /// **'Create Key'**
  String get castApiKeyCreate;

  /// No description provided for @castApiKeyPasteLabel.
  ///
  /// In en, this message translates to:
  /// **'Paste an API Key'**
  String get castApiKeyPasteLabel;

  /// No description provided for @castApiKeySave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get castApiKeySave;

  /// No description provided for @castApiKeyEmpty.
  ///
  /// In en, this message translates to:
  /// **'Enter a key to save.'**
  String get castApiKeyEmpty;

  /// No description provided for @castApiKeyError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the key. Try again.'**
  String get castApiKeyError;

  /// No description provided for @castButtonTooltip.
  ///
  /// In en, this message translates to:
  /// **'Cast to Device'**
  String get castButtonTooltip;

  /// No description provided for @castPickerTitle.
  ///
  /// In en, this message translates to:
  /// **'Cast to Device'**
  String get castPickerTitle;

  /// No description provided for @castPickerSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Cast to'**
  String get castPickerSheetTitle;

  /// No description provided for @castConnectingTo.
  ///
  /// In en, this message translates to:
  /// **'Connecting to {device}'**
  String castConnectingTo(String device);

  /// No description provided for @castCastingTo.
  ///
  /// In en, this message translates to:
  /// **'Casting to {device}'**
  String castCastingTo(String device);

  /// No description provided for @castPlayingOn.
  ///
  /// In en, this message translates to:
  /// **'Playing on {device}'**
  String castPlayingOn(String device);

  /// No description provided for @castVolume.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get castVolume;

  /// No description provided for @castPlayingKind.
  ///
  /// In en, this message translates to:
  /// **'Playing · {kind}'**
  String castPlayingKind(String kind);

  /// No description provided for @castOtherDevices.
  ///
  /// In en, this message translates to:
  /// **'Other devices'**
  String get castOtherDevices;

  /// No description provided for @castThisPhone.
  ///
  /// In en, this message translates to:
  /// **'This phone'**
  String get castThisPhone;

  /// No description provided for @castThisPhoneSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Stop casting and play here'**
  String get castThisPhoneSubtitle;

  /// No description provided for @castLookingForDevices.
  ///
  /// In en, this message translates to:
  /// **'Looking for devices on your network…'**
  String get castLookingForDevices;

  /// No description provided for @castNoDevicesFound.
  ///
  /// In en, this message translates to:
  /// **'No devices found'**
  String get castNoDevicesFound;

  /// No description provided for @castNoDevicesHint.
  ///
  /// In en, this message translates to:
  /// **'Make sure the TV or speaker is on and on the same Wi-Fi.'**
  String get castNoDevicesHint;

  /// No description provided for @castSearchAgain.
  ///
  /// In en, this message translates to:
  /// **'Search Again'**
  String get castSearchAgain;

  /// No description provided for @castBlockNoWifi.
  ///
  /// In en, this message translates to:
  /// **'Connect to Wi-Fi to find devices.'**
  String get castBlockNoWifi;

  /// No description provided for @castBlockLocalNetworkDenied.
  ///
  /// In en, this message translates to:
  /// **'Allow local network access for Navis in Settings to find devices.'**
  String get castBlockLocalNetworkDenied;

  /// No description provided for @castBlockMulticastUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This network hides devices. Add one by address instead.'**
  String get castBlockMulticastUnavailable;

  /// No description provided for @castAddByAddress.
  ///
  /// In en, this message translates to:
  /// **'Add by Address'**
  String get castAddByAddress;

  /// No description provided for @castAddressHint.
  ///
  /// In en, this message translates to:
  /// **'192.168.1.20'**
  String get castAddressHint;

  /// No description provided for @castAddAddress.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get castAddAddress;

  /// No description provided for @castAddressInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter an address like 192.168.1.20.'**
  String get castAddressInvalid;

  /// No description provided for @castAddressUnreachable.
  ///
  /// In en, this message translates to:
  /// **'No device answered at that address.'**
  String get castAddressUnreachable;

  /// No description provided for @castAddressNotRenderer.
  ///
  /// In en, this message translates to:
  /// **'That device can\'t play music from Navis.'**
  String get castAddressNotRenderer;

  /// No description provided for @castAddressNotLocal.
  ///
  /// In en, this message translates to:
  /// **'This device isn\'t on your local network.'**
  String get castAddressNotLocal;

  /// No description provided for @castDeviceAddedManually.
  ///
  /// In en, this message translates to:
  /// **'Added manually'**
  String get castDeviceAddedManually;

  /// No description provided for @castKnownDevicesSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Cast Devices'**
  String get castKnownDevicesSectionTitle;

  /// No description provided for @castForgetDeviceTooltip.
  ///
  /// In en, this message translates to:
  /// **'Forget {name}'**
  String castForgetDeviceTooltip(String name);

  /// No description provided for @castForgetDeviceTitle.
  ///
  /// In en, this message translates to:
  /// **'Forget Device?'**
  String get castForgetDeviceTitle;

  /// No description provided for @castForgetDeviceMessage.
  ///
  /// In en, this message translates to:
  /// **'Navis will forget {name} and its settings. It shows up again when it\'s found on your network.'**
  String castForgetDeviceMessage(String name);

  /// No description provided for @castForgetDeviceConfirm.
  ///
  /// In en, this message translates to:
  /// **'Forget'**
  String get castForgetDeviceConfirm;

  /// No description provided for @castRevokeKeysTitle.
  ///
  /// In en, this message translates to:
  /// **'Revoke Cast Keys'**
  String get castRevokeKeysTitle;

  /// No description provided for @castRevokeKeysSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Removes the keys Navis created for casting on {server}.'**
  String castRevokeKeysSubtitle(String server);

  /// No description provided for @castRevokeKeysConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Revoke Cast Keys?'**
  String get castRevokeKeysConfirmTitle;

  /// No description provided for @castRevokeKeysConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'Navis will remove every cast key it created on {server}. A cast that uses one may stop.'**
  String castRevokeKeysConfirmMessage(String server);

  /// No description provided for @castRevokeKeysConfirm.
  ///
  /// In en, this message translates to:
  /// **'Revoke'**
  String get castRevokeKeysConfirm;

  /// No description provided for @castRevokedKeys.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No cast keys to revoke} =1{Revoked 1 cast key} other{Revoked {count} cast keys}}'**
  String castRevokedKeys(int count);

  /// No description provided for @castRevokeKeysFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t revoke cast keys. Try again.'**
  String get castRevokeKeysFailed;

  /// No description provided for @castDeviceKindUpnp.
  ///
  /// In en, this message translates to:
  /// **'UPnP'**
  String get castDeviceKindUpnp;

  /// No description provided for @castDeviceKindCast.
  ///
  /// In en, this message translates to:
  /// **'Google Cast (Beta)'**
  String get castDeviceKindCast;

  /// No description provided for @castDeviceRowLabel.
  ///
  /// In en, this message translates to:
  /// **'{name}, {kind}'**
  String castDeviceRowLabel(String name, String kind);

  /// No description provided for @castDeviceRowConnectingLabel.
  ///
  /// In en, this message translates to:
  /// **'{name}, {kind}, connecting'**
  String castDeviceRowConnectingLabel(String name, String kind);

  /// No description provided for @castVolumeSetOnDevice.
  ///
  /// In en, this message translates to:
  /// **'Volume is set on {device}'**
  String castVolumeSetOnDevice(String device);

  /// No description provided for @castNotAvailableWhileCasting.
  ///
  /// In en, this message translates to:
  /// **'Not available while casting'**
  String get castNotAvailableWhileCasting;

  /// No description provided for @castPitchUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Pitch isn\'t available while casting.'**
  String get castPitchUnavailable;

  /// No description provided for @castNextTrackHint.
  ///
  /// In en, this message translates to:
  /// **'Applies from the next track'**
  String get castNextTrackHint;

  /// No description provided for @castApplyNow.
  ///
  /// In en, this message translates to:
  /// **'Apply now'**
  String get castApplyNow;

  /// No description provided for @castApplyNowHint.
  ///
  /// In en, this message translates to:
  /// **'Restarts this track with the new settings'**
  String get castApplyNowHint;

  /// No description provided for @castSeekUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This device can\'t seek'**
  String get castSeekUnsupported;

  /// No description provided for @castAudioProcessingTitle.
  ///
  /// In en, this message translates to:
  /// **'Navis audio processing'**
  String get castAudioProcessingTitle;

  /// No description provided for @castAudioProcessingAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get castAudioProcessingAuto;

  /// No description provided for @castAudioProcessingOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get castAudioProcessingOff;

  /// No description provided for @castAudioProcessingDescription.
  ///
  /// In en, this message translates to:
  /// **'Auto applies your equalizer, speed and ReplayGain while casting. Off plays the original file.'**
  String get castAudioProcessingDescription;

  /// No description provided for @castRadioUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This station can\'t be cast'**
  String get castRadioUnavailable;

  /// No description provided for @castNoticeHandedBack.
  ///
  /// In en, this message translates to:
  /// **'Lost connection to {device}. Playback moved back to this device.'**
  String castNoticeHandedBack(String device);

  /// No description provided for @castNoticeApiKeyRejected.
  ///
  /// In en, this message translates to:
  /// **'{server} no longer accepts the cast key.'**
  String castNoticeApiKeyRejected(String server);

  /// No description provided for @castNoticeFix.
  ///
  /// In en, this message translates to:
  /// **'Fix'**
  String get castNoticeFix;

  /// No description provided for @castNoticeDirectToken.
  ///
  /// In en, this message translates to:
  /// **'Casting with a password token, which is less secure. You can change this in device settings.'**
  String get castNoticeDirectToken;

  /// No description provided for @castServerFallback.
  ///
  /// In en, this message translates to:
  /// **'Your server'**
  String get castServerFallback;

  /// No description provided for @castYourServer.
  ///
  /// In en, this message translates to:
  /// **'your server'**
  String get castYourServer;

  /// No description provided for @castDeviceKindSonos.
  ///
  /// In en, this message translates to:
  /// **'Sonos (Beta)'**
  String get castDeviceKindSonos;

  /// No description provided for @castSonosGroupedWith.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{With {name}} other{With {name} + {count}}}'**
  String castSonosGroupedWith(String name, int count);

  /// No description provided for @castGroupVolume.
  ///
  /// In en, this message translates to:
  /// **'Group Volume'**
  String get castGroupVolume;

  /// No description provided for @castJoinGroup.
  ///
  /// In en, this message translates to:
  /// **'Add {room} to Group'**
  String castJoinGroup(String room);

  /// No description provided for @castJoinGroupFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t add {room} to the group'**
  String castJoinGroupFailed(String room);

  /// No description provided for @castLeaveGroupFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove {room} from the group'**
  String castLeaveGroupFailed(String room);

  /// No description provided for @castLeaveGroup.
  ///
  /// In en, this message translates to:
  /// **'Remove {room} from Group'**
  String castLeaveGroup(String room);

  /// No description provided for @castMemberVolume.
  ///
  /// In en, this message translates to:
  /// **'{room} volume'**
  String castMemberVolume(String room);

  /// No description provided for @castSonosUpnpOffRow.
  ///
  /// In en, this message translates to:
  /// **'Turn on UPnP in the Sonos app to cast here.'**
  String get castSonosUpnpOffRow;

  /// No description provided for @castAddressUpnpDisabled.
  ///
  /// In en, this message translates to:
  /// **'This Sonos has UPnP turned off. Turn it on in the Sonos app, then try again.'**
  String get castAddressUpnpDisabled;

  /// No description provided for @castNoticeSonosUpnpDisabled.
  ///
  /// In en, this message translates to:
  /// **'{device} has UPnP turned off. Turn it on in the Sonos app to cast there.'**
  String castNoticeSonosUpnpDisabled(String device);

  /// No description provided for @castNoticeSonosProxy.
  ///
  /// In en, this message translates to:
  /// **'Sonos plays through Navis, so {device} streams through this device instead of using your sign-in token.'**
  String castNoticeSonosProxy(String device);

  /// No description provided for @castNoticeSonosTokenIos.
  ///
  /// In en, this message translates to:
  /// **'Sonos can\'t use a sign-in token. Choose Direct (API Key) for {device} in device settings.'**
  String castNoticeSonosTokenIos(String device);

  /// No description provided for @castNoticeTokenProxy.
  ///
  /// In en, this message translates to:
  /// **'{device} can\'t use your sign-in token, so it plays through this device instead.'**
  String castNoticeTokenProxy(String device);

  /// No description provided for @castNoticeKeepAppOpen.
  ///
  /// In en, this message translates to:
  /// **'Keep Navis open while casting to {device}. Playback stops if Navis closes.'**
  String castNoticeKeepAppOpen(String device);

  /// No description provided for @castNoticeFirstCastKey.
  ///
  /// In en, this message translates to:
  /// **'{device} plays with a cast key. Others on your network can see the stream link until casting stops.'**
  String castNoticeFirstCastKey(String device);

  /// No description provided for @castBetaNote.
  ///
  /// In en, this message translates to:
  /// **'Google Cast and Sonos are in beta and may not work with every device. If something doesn\'t work, please tell us.'**
  String get castBetaNote;

  /// No description provided for @castSonosTokenUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Sonos plays through Navis, so password token mode isn\'t available.'**
  String get castSonosTokenUnavailable;

  /// No description provided for @eqShowBandControls.
  ///
  /// In en, this message translates to:
  /// **'Show Band Controls'**
  String get eqShowBandControls;

  /// No description provided for @eqHideBandControls.
  ///
  /// In en, this message translates to:
  /// **'Hide Band Controls'**
  String get eqHideBandControls;

  /// No description provided for @eqDiscardDraft.
  ///
  /// In en, this message translates to:
  /// **'Discard Draft'**
  String get eqDiscardDraft;

  /// No description provided for @settingsSearchKeywordsGapless.
  ///
  /// In en, this message translates to:
  /// **'no gap between songs seamless silence between tracks continuous'**
  String get settingsSearchKeywordsGapless;

  /// No description provided for @settingsSearchKeywordsLoudness.
  ///
  /// In en, this message translates to:
  /// **'make it louder boost amplify'**
  String get settingsSearchKeywordsLoudness;

  /// No description provided for @settingsSearchKeywordsWifiBitrate.
  ///
  /// In en, this message translates to:
  /// **'better sound quality higher quality kbps lossless streaming over wifi'**
  String get settingsSearchKeywordsWifiBitrate;

  /// No description provided for @settingsSearchKeywordsCellularBitrate.
  ///
  /// In en, this message translates to:
  /// **'save data stop using mobile data cellular lower quality kbps bandwidth'**
  String get settingsSearchKeywordsCellularBitrate;

  /// No description provided for @settingsSearchKeywordsAudioFormat.
  ///
  /// In en, this message translates to:
  /// **'flac mp3 aac opus codec transcode audio format'**
  String get settingsSearchKeywordsAudioFormat;

  /// No description provided for @settingsSearchKeywordsFastSeeking.
  ///
  /// In en, this message translates to:
  /// **'seek scrub skip jump position faster'**
  String get settingsSearchKeywordsFastSeeking;

  /// No description provided for @settingsSearchKeywordsLyricWhileSeeking.
  ///
  /// In en, this message translates to:
  /// **'lyrics lyric line scrub seek drag subtitle karaoke preview synced'**
  String get settingsSearchKeywordsLyricWhileSeeking;

  /// No description provided for @settingsSearchKeywordsLyricFollowSeeking.
  ///
  /// In en, this message translates to:
  /// **'lyrics follow scrub seek drag scroll karaoke synced'**
  String get settingsSearchKeywordsLyricFollowSeeking;

  /// No description provided for @settingsSearchKeywordsLargeSeekTime.
  ///
  /// In en, this message translates to:
  /// **'large big time scrub seek drag lyrics title position'**
  String get settingsSearchKeywordsLargeSeekTime;

  /// No description provided for @settingsSearchKeywordsResetPlayback.
  ///
  /// In en, this message translates to:
  /// **'restore defaults reset playback settings'**
  String get settingsSearchKeywordsResetPlayback;

  /// No description provided for @settingsSearchKeywordsRollingBudget.
  ///
  /// In en, this message translates to:
  /// **'cache size free up space storage limit streaming cache disk'**
  String get settingsSearchKeywordsRollingBudget;

  /// No description provided for @settingsSearchKeywordsClearRolling.
  ///
  /// In en, this message translates to:
  /// **'free up space delete clear streaming cache storage'**
  String get settingsSearchKeywordsClearRolling;

  /// No description provided for @settingsSearchKeywordsCoverArtMax.
  ///
  /// In en, this message translates to:
  /// **'album art takes too much space cover images storage limit'**
  String get settingsSearchKeywordsCoverArtMax;

  /// No description provided for @settingsSearchKeywordsCoverArtUnlimited.
  ///
  /// In en, this message translates to:
  /// **'unlimited keep all cover images album art storage'**
  String get settingsSearchKeywordsCoverArtUnlimited;

  /// No description provided for @settingsSearchKeywordsClearCoverArt.
  ///
  /// In en, this message translates to:
  /// **'free up space album art delete cover images'**
  String get settingsSearchKeywordsClearCoverArt;

  /// No description provided for @settingsSearchKeywordsDeletePresets.
  ///
  /// In en, this message translates to:
  /// **'remove saved looks presets delete'**
  String get settingsSearchKeywordsDeletePresets;

  /// No description provided for @settingsSearchKeywordsResetLibraryCache.
  ///
  /// In en, this message translates to:
  /// **'rebuild library fix missing songs reset broken'**
  String get settingsSearchKeywordsResetLibraryCache;

  /// No description provided for @settingsSearchKeywordsSpeed.
  ///
  /// In en, this message translates to:
  /// **'speed up playback faster slower tempo audiobook podcast'**
  String get settingsSearchKeywordsSpeed;

  /// No description provided for @settingsSearchKeywordsPitch.
  ///
  /// In en, this message translates to:
  /// **'chipmunk pitch higher lower semitones key'**
  String get settingsSearchKeywordsPitch;

  /// No description provided for @settingsSearchKeywordsSyncNow.
  ///
  /// In en, this message translates to:
  /// **'sync library refresh update rescan'**
  String get settingsSearchKeywordsSyncNow;

  /// No description provided for @settingsSearchKeywordsSyncInterval.
  ///
  /// In en, this message translates to:
  /// **'how often does it sync automatic background schedule every hours'**
  String get settingsSearchKeywordsSyncInterval;

  /// No description provided for @settingsSearchKeywordsRepairLibrary.
  ///
  /// In en, this message translates to:
  /// **'library is broken missing songs fix rebuild repair metadata'**
  String get settingsSearchKeywordsRepairLibrary;

  /// No description provided for @settingsSearchKeywordsSyncDetails.
  ///
  /// In en, this message translates to:
  /// **'sync status planner worker troubleshooting'**
  String get settingsSearchKeywordsSyncDetails;

  /// No description provided for @settingsSearchKeywordsSignOut.
  ///
  /// In en, this message translates to:
  /// **'log out logout sign off switch account disconnect'**
  String get settingsSearchKeywordsSignOut;

  /// No description provided for @settingsSearchKeywordsTechnicalDetails.
  ///
  /// In en, this message translates to:
  /// **'api version auth mode troubleshooting server info'**
  String get settingsSearchKeywordsTechnicalDetails;

  /// No description provided for @settingsSearchKeywordsDownloadQuality.
  ///
  /// In en, this message translates to:
  /// **'download bitrate quality transcode smaller files save space offline'**
  String get settingsSearchKeywordsDownloadQuality;

  /// No description provided for @settingsSearchKeywordsAutoDownloadLiked.
  ///
  /// In en, this message translates to:
  /// **'auto download liked songs favorites starred offline automatically'**
  String get settingsSearchKeywordsAutoDownloadLiked;

  /// No description provided for @settingsSearchKeywordsWifiOnlyDownloads.
  ///
  /// In en, this message translates to:
  /// **'download on wifi only mobile data cellular metered'**
  String get settingsSearchKeywordsWifiOnlyDownloads;

  /// No description provided for @settingsSearchKeywordsDownloadsAdvanced.
  ///
  /// In en, this message translates to:
  /// **'concurrent folder rescan manual matching storage'**
  String get settingsSearchKeywordsDownloadsAdvanced;

  /// No description provided for @settingsSearchKeywordsConcurrentDownloads.
  ///
  /// In en, this message translates to:
  /// **'parallel simultaneous downloads at once speed'**
  String get settingsSearchKeywordsConcurrentDownloads;

  /// No description provided for @settingsSearchKeywordsCustomFolder.
  ///
  /// In en, this message translates to:
  /// **'where are my downloads saved location storage directory folder sd card'**
  String get settingsSearchKeywordsCustomFolder;

  /// No description provided for @settingsSearchKeywordsRescanDownloads.
  ///
  /// In en, this message translates to:
  /// **'import existing files find downloads in folder scan'**
  String get settingsSearchKeywordsRescanDownloads;

  /// No description provided for @settingsSearchKeywordsManualMatching.
  ///
  /// In en, this message translates to:
  /// **'match files unmatched songs missing downloads'**
  String get settingsSearchKeywordsManualMatching;

  /// No description provided for @settingsSearchKeywordsRemoveAllDownloads.
  ///
  /// In en, this message translates to:
  /// **'delete downloads free up space remove offline songs clear'**
  String get settingsSearchKeywordsRemoveAllDownloads;

  /// No description provided for @settingsSearchKeywordsAutoHeadroom.
  ///
  /// In en, this message translates to:
  /// **'distortion clipping loud overload prevent volume boost'**
  String get settingsSearchKeywordsAutoHeadroom;

  /// No description provided for @settingsSearchKeywordsEqReset.
  ///
  /// In en, this message translates to:
  /// **'flat reset equalizer default undo bands'**
  String get settingsSearchKeywordsEqReset;

  /// No description provided for @settingsSearchKeywordsEqEdit.
  ///
  /// In en, this message translates to:
  /// **'edit copy preset bands customize adjust equalizer'**
  String get settingsSearchKeywordsEqEdit;

  /// No description provided for @settingsSearchKeywordsCornerStyle.
  ///
  /// In en, this message translates to:
  /// **'rounded corners pill soft square sharp buttons cards chips shape'**
  String get settingsSearchKeywordsCornerStyle;

  /// No description provided for @settingsSearchKeywordsNowPlayingArtShape.
  ///
  /// In en, this message translates to:
  /// **'now playing cover shape square rounded circle player corners'**
  String get settingsSearchKeywordsNowPlayingArtShape;

  /// No description provided for @settingsSearchKeywordsCoverArtShape.
  ///
  /// In en, this message translates to:
  /// **'square album art cover shape rounded grid carousel library covers corners'**
  String get settingsSearchKeywordsCoverArtShape;

  /// No description provided for @settingsSearchKeywordsArtistCardShape.
  ///
  /// In en, this message translates to:
  /// **'artist picture photo shape circle round square rounded grid carousel'**
  String get settingsSearchKeywordsArtistCardShape;

  /// No description provided for @settingsSearchKeywordsFlatSurfaces.
  ///
  /// In en, this message translates to:
  /// **'flat solid colors gradients shadows blur glow plain minimal panels now playing artwork text'**
  String get settingsSearchKeywordsFlatSurfaces;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
