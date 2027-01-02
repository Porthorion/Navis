/// Static changelog entries for each version.
///
/// This file is the single source of truth for both the in-app changelog and
/// the Forgejo release notes (`tool/generate_release_notes.dart` imports it),
/// so it must stay plain Dart with no imports.
///
/// When work on a new version starts, add its [ChangelogVersion] at the top
/// of [changelogs] together with the `pubspec.yaml` bump (see "Versioning" in
/// `docs/development/agentic-engineering.md`). Every `x.y.0` release is a major
/// release:
/// give it 3–5 [ChangelogVersion.highlights] and, optionally, a
/// [ChangelogVersion.codename] and [ChangelogVersion.iconAsset].
///
/// An entry that applies to some platforms only sets
/// [ChangelogEntry.platforms]; never start its text with a platform prefix
/// such as "iOS:". The app shows other platforms' entries collapsed and the
/// release notes group them under the platform's name.
class ChangelogVersion {
  const new({
    required this.version,
    required this.entries,
    this.released,
    this.codename,
    this.iconAsset,
    this.summary,
    this.highlights = const <ChangelogHighlight>[],
    this.specialThanks = const <String>[],
  });

  /// Semver string without the leading 'v' (e.g. '0.2.8').
  final String version;

  /// Bullet-point style change descriptions.
  final List<ChangelogEntry> entries;

  /// Release date as `YYYY-MM-DD`, or null when unknown or not yet released.
  final String? released;

  /// Optional name for a major release, shown as "Meet Navis 1.4 “Navi”".
  final String? codename;

  /// Optional bundled SVG or PNG under `assets/changelog/`, shown as the
  /// release's cover. It is a single-colour glyph: the UI keeps only its shape
  /// and paints it in the theme's on-accent colour on the accent colour. The
  /// UI falls back to a typographic cover when it is null or fails to load.
  final String? iconAsset;

  /// Optional one or two sentences, shown only in the changelog banner.
  final String? summary;

  /// The headline changes of a major release, shown as cards and badges.
  final List<ChangelogHighlight> highlights;

  /// People to thank for feedback or ideas that shaped this release.
  ///
  /// This is displayed in its own section after the release entries.
  final List<String> specialThanks;

  List<int>? get _parts {
    final parts = version.split('.');
    if (parts.length != 3) return null;
    final numbers = parts.map(int.tryParse).toList();
    if (numbers.any((n) => n == null)) return null;
    return numbers.cast<int>();
  }

  /// Every `x.y.0` release is a major release and gets the banner treatment.
  bool get isMajor => _parts?[2] == 0;

  /// `1.4` for a major release, the full version otherwise.
  String get displayVersion {
    final parts = _parts;
    if (parts == null || parts[2] != 0) return version;
    return '${parts[0]}.${parts[1]}';
  }

  /// The `x.y` series this release belongs to, e.g. `1.4` for `1.4.2`.
  String? get series {
    final parts = _parts;
    return parts == null ? null : '${parts[0]}.${parts[1]}';
  }

  /// [released] as a date, or null when absent or malformed.
  DateTime? get releasedDate =>
      released == null ? null : DateTime.tryParse(released!);

  /// How many entries are relevant on [platform].
  int countFor(ChangelogPlatform platform) =>
      entries.where((entry) => entry.appliesTo(platform)).length;
}

class ChangelogEntry {
  const new(
    this.text, {
    this.type = ChangelogEntryType.improvement,
    this.platforms = const <ChangelogPlatform>{},
  });

  final String text;
  final ChangelogEntryType type;

  /// The platforms this change applies to; empty means all of them.
  final Set<ChangelogPlatform> platforms;

  /// Whether this change is relevant on [platform]. The one place that
  /// decides relevance: the app, its counts and the release notes use it.
  bool appliesTo(ChangelogPlatform platform) =>
      platforms.isEmpty || platforms.contains(platform);

  /// "macOS", "Android and iOS", "Desktop" for the three desktop platforms,
  /// or null when the entry applies everywhere.
  String? get platformsLabel {
    if (platforms.isEmpty) return null;
    final sorted = platforms.toList()..sort((a, b) => a.index - b.index);
    if (sorted.length == 3 &&
        sorted.every(
          (platform) => ChangelogPlatform.desktop.contains(platform),
        )) {
      return 'Desktop';
    }
    final labels = sorted.map((platform) => platform.label).toList();
    if (labels.length == 1) return labels.first;
    return '${labels.sublist(0, labels.length - 1).join(', ')} and '
        '${labels.last}';
  }
}

/// Groups the platform-limited [entries] by [ChangelogEntry.platformsLabel],
/// keeping data order within a group. Groups run by their first platform,
/// then fewer platforms first: Android, iOS, macOS, Desktop. The release
/// notes and the in-app "other platforms" list share this.
List<(String label, List<ChangelogEntry> entries)> groupByPlatforms(
  Iterable<ChangelogEntry> entries,
) {
  final groups = <String, List<ChangelogEntry>>{};
  for (final entry in entries.where((e) => e.platforms.isNotEmpty)) {
    (groups[entry.platformsLabel!] ??= []).add(entry);
  }
  int order(ChangelogEntry entry) {
    final indexes = entry.platforms.map((p) => p.index).toList()..sort();
    return indexes.first * 10 + entry.platforms.length;
  }

  return <(String, List<ChangelogEntry>)>[
    for (final label
        in groups.keys.toList()
          ..sort((a, b) => order(groups[a]!.first) - order(groups[b]!.first)))
      (label, groups[label]!),
  ];
}

/// A platform a changelog entry can be limited to.
enum ChangelogPlatform(final String label) {
  android('Android'),
  ios('iOS'),
  macos('macOS'),
  windows('Windows'),
  linux('Linux');

  /// The desktop platforms.
  static const Set<ChangelogPlatform> desktop = {macos, windows, linux};
}

enum ChangelogEntryType { fix, improvement, newFeature }

/// A headline change of a major release.
class ChangelogHighlight {
  const new({required this.icon, required this.title, required this.body});

  final ChangelogHighlightIcon icon;

  /// A short name, two or three words.
  final String title;

  /// One short line describing the change.
  final String body;
}

/// Icons a highlight can use. Presentation maps them to Material icons so
/// this file needs no Flutter import.
enum ChangelogHighlightIcon {
  sparkle,
  equalizer,
  speed,
  headphones,
  performance,
  search,
  library,
  sync,
  desktop,
  player,
  download,
  setup,
  audio,
  queue,
}

/// All changelogs, newest first.
const List<ChangelogVersion> changelogs = [
  ChangelogVersion(
    version: '2.0.0',
    highlights: [
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.headphones,
        title: 'Cast Anywhere (Beta)',
        body: 'Play to TVs and speakers on your network',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.sparkle,
        title: 'A Fresh Look',
        body: 'A redesigned player and app on phones, tablets and desktop',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.speed,
        title: 'Quicker Speed Picks',
        body: 'One tap for 0.6×, 0.8×, 1×, 1.2× or 1.4×',
      ),
    ],
    entries: [
      ChangelogEntry(
        'A switch that is on shows its knob with White Controls, and keeps it while you hover over or press it.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Rating an album on a phone now opens a small window, so the stars no longer run past the edge of the screen.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'If Navis is closed during Reset Caches & Rebuild, it finishes the rebuild the next time it opens.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Flat Surfaces now also removes the shadows, glows and gradients it missed, such as on the Genre and Radio tiles, the cast icon, sliders and the full cover on Now Playing.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Removing a song from a playlist no longer takes its other copy when a move fails while the song menu is open.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Playing your liked songs now queues only those songs, not every song from your liked albums.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song that fails just as you move to it is tried again instead of staying silent at 0:00.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song you match by hand, and later match back, plays when you tap it and keeps its place in the queue.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A replacement you pick in Unavailable Items counts even when a sync finishes while you choose, and the song that plays keeps its file.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Two downloaded copies of the same recording both keep their file after the library is rebuilt.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Jumping to another song no longer adds a song you never heard to your listening history or shows it as now playing.',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Tapping a song the moment a jump in it fails now tries it again instead of doing nothing.',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Signing in right after the app starts no longer skips the first library check.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Retry on the first sync page now asks your server at once.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Covers from a former server no longer show after you sign in to another one.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'With two server addresses, a short connection blip no longer shows the app as offline.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library setup now says when your server does not accept your password, instead of waiting for the server.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A setting you change right before closing Navis, such as volume, speed or a playback option, is now saved.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A redesigned sync window and first sync page that show the steps of a full sync and the time left.',
      ),
      ChangelogEntry(
        'A skip to a song that cannot be loaded no longer holds up your next taps.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Songs with several artists now name all of them, in song lists, on album pages and in the player. On Now Playing, the desktop player bar and Track Info, tap a name to open that artist, whose page now also lists, under Featured In, the releases they only feature on.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'A playlist you delete now leaves the list even when the connection drops right after.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The Playlists page now has a Refresh button, so you can fetch your playlists from the server with a mouse or keyboard.',
        type: ChangelogEntryType.improvement,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Pressing Play while a jump far through a long queue was still loading could stop all playback, and moving a song then removed many others from the queue.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A playlist refresh that fails now says so every time, not only the first time.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Ctrl/Cmd+F in Settings jumps to the Settings search field instead of opening the global quick search.',
        type: ChangelogEntryType.improvement,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'A song you drag to a new place in a server playlist now stays there, instead of jumping back until your server has answered.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A changed password now works right after you sign in, also when the system password storage refuses to save it.',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Quitting Navis while casting now stops the speaker or TV, instead of leaving it on a song it can no longer play.',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Closing the Equalizer preset list with Escape or Enter now puts keyboard focus on the Preset field, also when you opened it with the mouse.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'If the data on your device cannot be removed when you sign out or switch to another server, Navis now says so and what to do next.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'After an update that rebuilds your library, you can still open Navis and play your downloads when your server cannot be reached or is scanning its library. The rebuild runs later, when the server is ready, nothing is playing and you are not on mobile data, and it clears your library only once. If something temporary interrupts it, it says so and tries again by itself, and Retry starts it at once. An album your server cannot read no longer keeps you on the rebuild screen.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Sign Out and Clear Local Data now also removes the search index of your old library, and its confirmation, like the one for replacing another server\'s data, says that downloads in a folder you chose yourself stay there.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Sign Out and Clear Local Data now also clears the list Navis keeps of the downloaded files it removes, which names their artists, albums and songs.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'If Android refuses the playback notification when music starts from a headset or car, Navis now tries again while it plays, so the notification comes back once Android allows it, for example after you open the app.',
        type: ChangelogEntryType.fix,
        platforms: <ChangelogPlatform>{ChangelogPlatform.android},
      ),
      ChangelogEntry(
        'An open Playback settings page now shows choices made elsewhere, such as in setup, instead of writing its old values back over them on the next change.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A playback setting switched back right before you leave its page is now kept, instead of the choice you had just taken back.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'While the download folder card shows on a small screen or with large '
        'text, the Downloads page scrolls so the queue and downloads stay '
        'reachable, and a song whose artwork fails to load no longer shows a '
        'radio icon.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Holding the seek bar while the song changes no longer jumps the next song to that spot when you let go.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Tapping a single song that cannot start, for example while your server is out of reach, now leaves your queue as it was instead of replacing it with that song.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Play no longer replaces your last queue with other songs when some of its songs cannot be played, for example while you are offline. It skips those songs and plays the rest.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Songs you add to the queue while they cannot be played, for example while you are offline, stay in it and play once they can.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Pressing Play again while the last queue is still loading no longer leaves it paused.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Changes to the queue are saved again after a song in it was removed from your library. Before, the old queue came back when you next opened Navis.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Android Auto no longer keeps showing an old error message after music plays again, and a search that finds nothing no longer shows the current song as stopped.',
        type: ChangelogEntryType.fix,
        platforms: <ChangelogPlatform>{ChangelogPlatform.android},
      ),
      ChangelogEntry(
        'The seek bar no longer jumps back to the time of the old song while the next one opens, and removing the last song in the queue no longer leaves its time behind.',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Tapping a tab in the bottom navigation bar on a phone or tablet no longer flashes a shape behind its icon.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The waveform seek bar works on iPhone and iPad.',
        type: ChangelogEntryType.newFeature,
        platforms: <ChangelogPlatform>{ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'The Downloads screen no longer overflows at large text sizes while the download folder notice shows: the notice scrolls when space is short.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Radio stations without artwork now show the same quiet tile as songs without a cover, instead of a bright one in Dark and OLED.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Closing Now Playing on a phone or tablet now shrinks it into the mini player and navigation bar, instead of the card and bar appearing all at once at the end. Opening it grows out of them the same way.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Songs you have downloaded now show the same download mark in every song list on a phone or tablet: Home sections such as Liked Tracks and Most Played, Genre pages and Search results join the Library, Liked and playlist lists. Songs that are only in the temporary cache stay unmarked.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Dragging the seek bar now shows the lyric line at that position when the song has synced lyrics: under the big time on the Now Playing art, and in a bubble over the seek bar on the desktop player bar, the desktop Mini Player and in lyrics mode. Instrumental breaks show a music note. Turn it off in Settings > Playback > Lyrics > Show Lyric Line While Seeking.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Synced lyrics on screen now follow the seek bar while you drag it, and stay at the new position when you let go. Turn it off in Settings > Playback > Lyrics > Lyrics Follow Seeking.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'With lyrics open in Now Playing, dragging the seek bar shows the time in large digits in place of the title. Turn it off in Settings > Playback > Lyrics > Large Seek Time.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Choose which tabs and rows Android Auto shows, and the order of the tabs, in Settings > Interface > Android Auto. Some cars need a reconnect to show the change.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The phone navigation bar now has two settings in Settings > Appearance > Layout > Navigation: Nav Bar Style, Floating or Docked, and Nav Bar Labels, Icon Only, Labels or Classic (icons with only the current page labelled). Docked replaces the Slim Bar and Icon Only styles and is shorter, with no line above it; your old choice carries over.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Words such as Downloaded on a Home Quick Picks tile, or ReplayGain in Track Info, no longer break across two lines on a phone.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'On a phone or tablet, the queue reorders only from the drag grip after a short hold, so scrolling no longer moves songs by accident. Long-pressing a row no longer picks it up.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'On a phone with the Docked navigation bar, the mini player card no longer drops onto the Android system buttons or the home indicator when Hide on Scroll hides the bar.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Quick Picks on Home now has a Downloaded tile, right after Liked Songs, that opens your downloads. It appears only while the Downloaded page is on in Settings, Home & Library.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'You Might Like on Home now looks the same on a phone turned sideways or in car mode as in portrait: a left-aligned row of cards with the title and artist below and a Play button on each, without the page dots and colour wash that only tablets keep.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The preview at the top of each Appearance section now shows what your settings do: Navigation and Mini Player draw the real bottom of the app (Nav Bar Style, Nav Bar Labels, Player Separation and Mini Player Style), and Now Playing draws the waveform seek bar in its style with or without the handle, Title Alignment, Show Full Cover with its Shadow or Glow, and Push Status Bar Down.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The Top Result card for a song in Search now shows the artist: a small SONG label, the title on up to two lines, the artist, then the album with the duration, and the cover is a little larger.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Search no longer reshuffles after it shows: the first artist and the Top result stay put when the server and Deezer answer late, and a well-known artist you abbreviate (CAS for Cigarettes After Sex) now leads an obscure artist literally named CAS, unless that one is starred.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The Floating mini player no longer sits on a black strip over the Slim Bar and Icon Only navigation styles: the card hovers above the bar and the page shows in the gap.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'With Hide on Scroll on, the Floating bar now closes into itself: its icons stay put and fade inside the shrinking bar instead of sliding down the screen.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The Docked mini player is back in Settings > Appearance > Layout, next to Floating and Compact: a full-width strip sitting right on the navigation bar. On phones it goes with the Docked Nav Bar: with the Floating bar it is greyed out and the player floats, and a Docked choice comes back with the Docked bar. With Hide on Scroll the strip and the page slide down together with the bar.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings on desktop now say what they do: the mobile-data rows read Metered Connection, Floating Shape is Mini Player Shape, Now Playing Layout and Lyrics Style note that they apply to a wide window, Full-Screen Lyrics is hidden because desktop ignores it, and Settings search follows what each page shows, including Navigation Style, Collapse Sidebar and Panel Style.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Cross-Fade gets the next song ready in advance again after an earlier one failed to load for a fade.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Settings now match what they do: Gapless Playback stays on over mobile data when you turn it on, Cross-Fade and Play Cached Copies say how they behave on mobile data, Pre-Cache All Album Art asks before downloading on mobile data, and the Casting Tips and Update Available notification switches only show where they apply.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The Compact mini player now joins the Floating Capsule bar the same way the Floating one does: one piece with the player row above the tabs, and Player Separation applies to it too.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The waveform seek bar now shows loudness: quiet intros read low and choruses tall, instead of every song looking like a flat wall. Waveform Seek Bar is simply On or Off now (it never used data), and the style and handle options hide when it is Off.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Shorter option names in Settings > Appearance: Floating, Slim and Icon Only for the Nav Bar Style, Up Next for the Now Playing layout, Tinted for the Now Playing background, Play Ring, Edge, Fill and Cover for the Mini Player progress, Cover for Lyrics Style, and Bars and Smooth for the Waveform Style. Searching the old names still finds them.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Searching an artist\'s initials, such as "rhcp", now puts that artist first, followed by its albums and songs, instead of ranking below other matches.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The Equalizer editor saves like Looks now. Edits show a cross to discard them, a Save button and a menu with Save as New, and saving says "Saved to" the preset name.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Saving a Look or a speed preset is simpler. Changes now show a small Save pill with a cross to discard them, a Save button and a menu for Save as New Look. Saving over a Look says "Saved to" its name, and a new copy starts with a name like "Paper 2". Speed & Pitch presets get the same cross and Save next to their menu.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Two new Modern player options, both off by default (Settings > Look & Feel > Appearance > Layout > Now Playing). Show Full Cover shows the whole cover as a centred card with rounded corners instead of the cropped banner; once it is on, Card Effect appears and gives the card a soft Shadow or a Glow in the cover\'s colour. On a very short phone the card shrinks, and below a small size the banner comes back. Push Status Bar Down starts the cover below the clock and battery, over a darkened strip in the cover\'s top colour. The title, seek bar and buttons stay exactly where they are.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Grey, black and white covers no longer give the app a blue accent: with Dynamic Accent on, art without a real colour now keeps your chosen colour.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'With Hide on Scroll on, the floating mini player\'s shadow now slides away with it instead of staying behind.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Controls are white by default. Play, sliders and selected controls now use white instead of your accent color, and everyone is switched to White once on update. To get Accent back, choose it under Controls in Settings > Look & Feel > Appearance > Colors; the Controls choice moved there from Fine-Tune Colors.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Smart You Might Like: with a ListenBrainz account and Weekly Playlists on, Home\'s You Might Like now starts with albums from your weekly playlists, strongest first, leaving out albums you have liked, have a liked song on, or have played a lot. Albums your server lacks can appear too, marked Remote, when your server has a remote catalogue, Show Remote Results is on and Deezer is allowed. Switch it off in Settings > Integrations > ListenBrainz > Smart You Might Like. Home no longer waits for the server\'s similar-song suggestions either: it shows the last ones at once and swaps in fresh ones when they arrive.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Now Playing no longer shows a "Playing on" pill above the cover while you cast, so the cover sits where it does when you are not casting. The glowing cast button is the indicator, and its label still names the device for screen readers.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The waveform seek bar now draws a fixed set of bars, and they grow in one after another from left to right (a short fade with Reduce Motion on). While you drag the seek bar the time over the cover is bigger, and the plus/minus change pill is gone.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The waveform seek bar now has more, finer bars: 48 on a phone and 64 on a tablet or desktop (it was 32 and 48), so the shape of the song reads in more detail.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On the waveform seek bar, the bars ahead of the playhead no longer fade into a grey or light background: they now keep enough contrast with whatever is behind them, while the played bars stay as they were.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The seek bar can now draw the song as a waveform. Songs that are downloaded or cached get it automatically (or never, with Waveform Seek Bar set to Off in Settings > Look & Feel > Appearance > Layout > Now Playing), in Rounded Bars, Mirrored or Smooth RMS, with an optional seek handle. The style travels with your Looks. Performance Mode turns it off, and on desktop the bottom player bar can show it too (Settings > Desktop). Downloaded songs get their waveform in the background, even when you are offline.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Show Remote Results in Settings > Home & Library > Search hides the songs, albums and artists a server adds from its remote catalogue (an Octo-Fiesta setup, say) from Search and the quick search preview. It is on by default and only appears once a search on your server has returned a remote result.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The offline banner is gone. A small cloud-off glyph now sits at the end of each page header (beside Settings on desktop) while the server is unreachable: tap it to retry, long press for details. Nothing moves when it appears, and a short Back Online notice confirms the return.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings > Look & Feel > Notifications lets you turn each routine in-app notice on or off, including the new Download Complete ("3 Songs Downloaded", off by default) and Download Failed notices.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Nav Bar Style in Settings > Appearance > Layout gives the phone bottom bar three looks: Icon Only, Slim Bar and the new Floating Capsule, which is the default and floats over the page. Hide on Scroll hides the bar as you scroll down and brings it back as you scroll up, and the mini player drops to the bottom edge with it. The bar and mini player also step aside while the keyboard is up. Mini Player Art Shape is now Floating Shape and shapes the capsule too. Docked and Docked Compact mini players are retired and become Floating and Compact.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On phones the Floating Capsule bar and the Floating mini player now merge into one piece: the player sits above the tabs and they slide, hide and appear together. Player Separation in Settings > Appearance > Layout > Navigation sets how the two rows divide: None (default), a Divider line or a Plate behind the player. With Hide on Scroll on, scrolling down tucks the tabs away and the player stays. Floating Nav Labels lets the capsule show icons only, with a small dot under the active tab.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The Downloaded page matches the other Library pages: Play, Shuffle and search sit in the toolbar, the count line (songs and size) opens the storage breakdown with the free space, rows use the same layout as Albums, and desktop shows a table with Format, Size and Time, with a More button on hover.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Dragging the seek bar in the player dims the cover and shows the time you are moving to over it, with how far that is from where you started. The bar and its thumb grow while you drag, and you feel a tick at 0:00 and at the end.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Radio in the Modern player keeps the station title right above the controls, lets a long title wrap to two lines and shows the station name once when a stream sends no track info.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The Speed & Pitch preset menu opens as wide as the picker, so every preset is a wide tap target.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings search understands typos, plurals and related words, ignores filler words and matches several words across a setting\'s name, helper text and synonyms.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'A Settings search result for an option that is switched off opens the switch that turns it on, with a short hint.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The playback recovery sheet can restart Navis and copy details.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Navis opens straight to your music: the startup splash is gone.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings search results show where a setting lives, why it matched and its current value, and a search with no match suggests things to try.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Searching Settings for a choice such as ReplayGain Album opens the right page, highlights the setting and tells you which option to pick, and a per-device Cast option opens Cast Devices with a hint to choose a device.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The Storage & Cache bar uses fixed colours with a small gap between parts, and even a tiny part stays visible.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The cover shows sooner while you drag the player open.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The Equalizer page is one preset card: pick a preset, see its curve '
        'with Bass, Mids and Treble levels, and tap Edit Preset to open the '
        'curve in a full-window editor with a compact top bar. Simple and 10 '
        'Bands edit with vertical faders; Advanced keeps the graph and a band '
        'panel docked under it. Close, Back or Escape ask before throwing '
        'your changes away. On wide desktop and tablet screens the preset and '
        'Output sit side by side, and on desktop you edit in place inside the '
        'preset card, with Ctrl/Cmd+Z, Shift+Z and S for Undo, Redo and Save, '
        'the mouse wheel and click-to-type on the faders.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Lyrics in the player fill the space above the title, from the drag '
        'handle down, and fade softly at the top and bottom instead of '
        'sitting in a square over the cover.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Cover with What\'s Next is retired on phones and moves to Cover '
        'First, which gets the same larger cover; tablets keep it where the '
        'screen is wide enough, and so does desktop.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Crossfade now works while casting to a TV or speaker on Linux and '
        'Windows, including Google Cast devices: with crossfade on, tracks '
        'are sent as 16-bit WAV so the fade is part of the audio the device '
        'plays. A Cast device that pauses between songs turns it off for the '
        'session.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Playback settings is one flat page: choices such as the queue end, '
        'ReplayGain mode, loudness and streaming quality are rows that open a '
        'short list, and an Equalizer row sits at the top.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Integrations is a tidy list of services with a switch each; tap one '
        'for its features, key or token. The Scrobbling switch moved here '
        'from Playback.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Downloads settings is its own page: usage with an Open button, '
        'quality, automatic downloads, an Advanced group and Remove All '
        'Downloads in a box of its own. The Queue and Downloaded lists open '
        'from Open.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Keeping a cached song as a download, or moving your downloads to another folder, no longer replaces a file that arrived there meanwhile.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Keeping two cached songs of the same artist and title as downloads '
        'no longer gives one of them the audio of the other.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The offline, paused downloads and download folder notices share one '
        'calm card, and the paused downloads card has a Resume button.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On Android 11 and newer, the output button in the media notification '
        'shows the name of the speaker or TV you are casting to, and the '
        'system volume slider controls its volume.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Casting from Android keeps your ReplayGain, Equalizer and speed: '
        'Navis prepares each track on the phone first, and plays it as it is '
        'when the speaker cannot take that.',
        type: ChangelogEntryType.newFeature,
        platforms: <ChangelogPlatform>{ChangelogPlatform.android},
      ),
      ChangelogEntry(
        'With Android\'s three-button navigation, the page no longer scrolls '
        'visibly behind the back, home and recents buttons: a band in the page '
        'colour sits there while the Floating Capsule floats above it.',
        type: ChangelogEntryType.improvement,
        platforms: <ChangelogPlatform>{ChangelogPlatform.android},
      ),
      ChangelogEntry(
        'Home is more consistent: one title style for every section, track '
        'rows with a More button, larger Jump Back In and Quick Picks art, '
        'steadier Genre and Radio tiles, a By Decade row that opens on the '
        'selected decade, an update notice with Install, Release Notes '
        'and Dismiss in reading order, and You Might Like as a swipeable '
        'row of cards with titles below on phones.',
      ),
      ChangelogEntry(
        'The player opens in Modern with an Artwork background on new '
        'installs. If you never changed the player layout or background, '
        'updating moves you to them once; change either in Settings, '
        'Appearance. Anyone who picked their own, or has a Look selected, '
        'keeps it.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Speed & Pitch preset icons show what each preset does: the gauge '
        'points left for slower and right for faster, and a music note marks '
        'a change of pitch only.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Home sections return to the new default order once after updating '
        'to 2.0; rearrange or hide them again in Settings, Home & Library.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Playlist, This Is and Trending pages on phones put the cover beside '
        'the title with quieter Play, Shuffle and Download actions, artist '
        'pages run their photo up behind the status bar, and Top Tracks shows '
        'its source on the title row.',
      ),
      ChangelogEntry(
        'Fewer pop-up messages: Navis no longer announces what the screen '
        'already shows, such as a saved setting, a download started on an '
        'album page, a song removed from a playlist, or Instant Mix and Same '
        'Vibes starting and stopping. Problems you can fix now offer a button: a paused download '
        'folder opens Downloads and a rejected Last.fm key opens Integrations.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Cover art is rounded by default on new installs; existing installs '
        'keep their setting.',
      ),
      ChangelogEntry(
        'Starter Looks: four ready-made Looks (Navis, Paper, Cinema, Evening) '
        'in Appearance › Colors.',
      ),
      ChangelogEntry(
        'Editing a Look you are on now shows "Modified" with Save to Look, '
        'Save as New Look and Revert on Appearance › Colors, Layout and Shape, '
        'whichever setting you changed. The Looks row keeps its Save button '
        'under the chips with the menu at the end.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Lyrics stay readable over a light cover on the Artwork background: '
        'the active line and the faded lines keep their contrast, with or '
        'without dynamic colours.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Back still closes lyrics before the player after a brief playback '
        'gap.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Saving your appearance works from every state: the bar stays in view '
        'while you edit Appearance, a starter Look offers Save as a named '
        'copy, and a custom appearance offers Save as New Look.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Looks now remember the Now Playing layout, title alignment and '
        'lyrics style, and a fresh install no longer shows the Custom '
        'Appearance bar before you change anything.',
      ),
      ChangelogEntry(
        'On small phones with large text, the Downloads tabs scroll instead '
        'of cutting their names short.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Cover with What\'s Next on phones keeps two upcoming songs with the '
        'status and navigation bars showing (the rows are a little more '
        'compact), and lyrics now use the full width of the screen there and '
        'on foldables.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Appearance › Colors now previews your choices on a sample screen as '
        'you scroll: Theme Mode, Color Style, Accent Color, Dynamic Album '
        'Color, Fine-Tune Colors, Night Schedule and Album Art Shade. Corner '
        'Style fits on one line on small phones.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The desktop Mini Player is tidier: the controls sit on one grid '
        'under the seek bar, the volume shares the row of Like, Queue and '
        'the other buttons, Play stays centred in both window sizes, the '
        'title and artist start-align, the cover follows Cover Shape, and '
        'Pin and Return are round buttons.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Search redesigned: on phones the field sits at the bottom within '
        'thumb reach with your recent searches above it, and each recent search '
        'has its own remove button. Clear now empties only the recent searches '
        'and leaves Recently Played alone. Results stay on screen while the next '
        'query loads, and tablets and desktop show them in three columns. On '
        'the desktop, quick search (Ctrl/Cmd+F) previews matches from your '
        'library as you type: press Down and Enter to open one, or Enter to '
        'see every result in Search.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Phones: one queue sheet from peek to full. Swiping up from the '
        'title, info row or controls on Classic and Modern, or tapping Queue, '
        'raises it; History '
        'folds and the playing song stays pinned. '
        'Screen readers get a Show Up Next action.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Phones: a light tick when the queue locks at Peek (not on a fast '
        'flick to full, and not when Haptics is off).',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Phones: the open Up Next panel now reaches the top of the screen. The '
        'player\'s own handle and cast pill make way for it, its handle sits '
        'under the status bar, and you can pull it down from there.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Tablets: the Up Next list in Now Playing fills the height it has '
        '(at least two rows, no longer capped at six). On the desktop, Just '
        'the Music puts Cast at the top right, before the side panel and Mini '
        'Player buttons, and the volume sits at the end of the buttons row.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Track Info is one sheet: who is playing it (cast device), Queue '
        'position, speed and rating chips, then the format, bit depth, '
        'sample rate, bitrate, size, play count and ReplayGain. It opens as a '
        'popover on tablets and desktop. Year, track and disc number, genres, '
        'BPM, comment, MusicBrainz IDs and the server path sit behind a '
        'More Details expander.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Downloads and first-run setup restyled for phones, tablets and '
        'desktop: Queue actions in a bar at your thumb on phones, a table of '
        'songs and progress on wide screens, Downloaded with Format and Size '
        'columns, two-column Settings, and a framed panel over a quiet '
        'backdrop for setup, sign-in and the first sync.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Fields, chips, segmented buttons and the phone navigation bar are '
        'restyled: filled with no outline (focused fields keep one), the '
        'selected chip or segment in your control colour, and the selected '
        'tab shown by its coloured icon instead of a pill.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'New setting, Title Alignment in Appearance, Layout: on the phone Now '
        'Playing, Aligned puts the title and the artist line at the edge of '
        'their own script (left for Latin text, right for Arabic or Hebrew) '
        'instead of the centre.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'New setting, Performance Mode in Appearance: on a weak, warm or '
        'battery-saving device Auto turns off motion effects and album colors '
        'so Navis runs smoother and cooler. Choose On or Off to decide '
        'yourself.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The Equalizer page is cleaner: Editing Mode is a row that opens a '
        'list, and Frequency, Gain and Q are plain rows at every text size. '
        'Values that Simple and 10-Band fix show an info icon.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Track Info now starts with a Shortcuts card: Queue, Release Date, '
        'Speed & Pitch and Rating in one place. Tap a row to jump to it, tap a '
        'star to rate, or hold the Rating row for larger stars. The Rating row '
        'stays on one line.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'New setting, Mini Player Art Shape in Appearance, Layout: Square, '
        'Rounded or Circle for the mini player, separate from Cover Shape on '
        'Now Playing. Your current mini player look carries over.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist page: sort the discography by Newest, Name or Recently Added; '
        'the biography moves below the albums; the app bar turns compact '
        '(with Play and Like on wider panes) once you scroll past the header.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Appearance › Layout now previews each section as you scroll: the Now '
        'Playing layout and background, the mini player and its progress, '
        'Density, and the artwork grid and artists.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings › Home & Library now previews your choices as you scroll: '
        'Keep Song Versions Visible on a song row, Home Sections as the shelves '
        'Home will show, and Page Visibility as the Library page picker.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On phones, Now Playing has one row of five actions (Queue, Like, '
        'Lyrics, Cast and Settings) that sits on the bottom edge in every '
        'layout.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Playlist page: a small Liked/Downloaded filter with removable pills. '
        'Queue on phones: Shuffle, Save as Playlist and Clear move to a bottom '
        'bar clear of the gesture area.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Now Playing settings open as a popover beside their button on tablets '
        'and desktop, and song menus do on tablets, instead of a sheet.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album page: About collapses with source links, Liked/Downloaded '
        'filter, wide two-column layout.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'New Modern layout for Now Playing: the album art fills the top '
        'of the screen. Pick it in Appearance › Layout.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'New Cover with What\'s Next layout for tablets and desktop: see the '
        'next songs under the controls and tap one to play it.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Lyrics on the desktop Now Playing stage become a mode: the cover '
        'moves aside and the lyrics take the stage, or pick Immersive in '
        'Appearance.',
        type: ChangelogEntryType.improvement,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'On tablets in landscape, Lyrics becomes a mode: the cover moves aside '
        'and the lyrics fill the page, with the Queue one tap away.',
        type: ChangelogEntryType.improvement,
        platforms: <ChangelogPlatform>{
          ChangelogPlatform.android,
          ChangelogPlatform.ios,
        },
      ),
      ChangelogEntry(
        'On tablets, Now Playing puts the cover beside the controls in '
        'landscape, and the cast button moves to the top right, showing the '
        'device you are playing on.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Click the cover on the player bar to open a full Now Playing view '
        'with the cover beside the controls. The bar slides away while it is '
        'open, and Esc closes it.',
        type: ChangelogEntryType.improvement,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'On wide desktop windows and landscape tablets the queue and track info '
        'now dock in a side panel beside the page instead of covering it.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On desktop you can keep the queue and track info floating over the '
        'page at any window size. Choose Docked or Floating in Settings › '
        'Desktop.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings › Desktop and Keyboard Shortcuts are redesigned: styles open '
        'a short choice list, shortcut keys sit in chips at the right, and '
        'Reset to Defaults asks before it resets.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings › About, Privacy and Open-Source Licenses are redesigned: '
        'the update check sits under the version, network usage shows Today, '
        'Last 7 Days and Last 30 Days side by side, Privacy topics open on '
        'tap and end with the full policy, and licenses are grouped by '
        'license text on their own page.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On phones the mini player is now a card that floats above the '
        'navigation bar and fits around the cover. Choose Floating or Docked '
        'in Settings › Appearance › Layout; Compact is now a switch that works '
        'with both.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Pages now scroll under the floating mini player, with a soft fade at '
        'the bottom, instead of ending above it.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The floating mini player comes to tablets: a centred card above the '
        'navigation bar, or beside the rail in landscape, with skip and queue '
        'buttons.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The mini player shows the song\'s progress as a ring around Play; '
        'choose Edge Line, Fill, Cover Ring or Off in Settings › Appearance › '
        'Layout.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The mini player rises in when playback starts, its heart bounces '
        'when you like a song, and tapping it or opening the queue gives a '
        'light haptic.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Now Playing Art is now Cover Shape, and the mini player cover '
        'follows it on every device, including the tablet and landscape '
        'strips.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On tablets with the side rail, Now Playing now fills the whole '
        'window.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The desktop Now Playing screen now follows the Layout setting in '
        'Appearance: a big centred cover, three columns with the next songs '
        'beside it.',
        type: ChangelogEntryType.improvement,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'The desktop player bar is now 72 points tall at every window size, '
        'with the song on the left, transport and progress in the centre and '
        'actions and volume on the right, and Play stays on the window\'s '
        'centre line.',
        type: ChangelogEntryType.improvement,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Settings on desktop sit beside the sidebar with pages on the left, '
        'and long pages such as Playback and Sync use columns on wide '
        'windows. Tablets in portrait now show Settings beside its pages',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Shape settings show a live preview of each section, with a section list to jump between them',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Fixed songs disappearing from the queue when playback was interrupted, stopped or could not load while Navis was still adding the rest of the queue.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Haptics settings open with a status card and group their switches '
        'under Feedback For and Alerts, and Home & Library folds the Home '
        'sections into one list with the song title preview beside its switch',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The Speed & Pitch quick picks now step by 0.2: 0.6×, 0.8×, 1×, 1.2× '
        'and 1.4×',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Opening an album no longer flies the cover across the screen. The '
        'album header now eases in, and Reduce Motion now also stops the '
        'loading shimmer, the artist playlist cover rotation, sheet '
        'animations and the iOS page slide.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Themes is now Appearance, split into Colors, Layout and Shape, and '
        'Home & Library lists Language last.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings has a search field: type a setting or a word like loudness '
        'to jump to it.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'On tablets, navigation is now a slim rail with Home, Library, Search '
        'and Settings; Library\'s sections are tabs at the top of the Library '
        'page. Windows narrower than 840 points use the bottom tabs, and the '
        'Sidebar on medium screens setting is gone',
        type: ChangelogEntryType.improvement,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'Reduce Motion now also stops the player strip slides, the tab bar '
        'highlight, the desktop sidebar animation and the startup animation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On desktop the sidebar is 240 points wide and lists your playlists and mixes, '
        'with a button for a new one. Windows narrower than 1100 points show '
        'icons. The Large sidebar style is gone',
        type: ChangelogEntryType.improvement,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Now Playing opens with a smoother rise, track changes fade in place, '
        'and the current lyric line lights up without jumping.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'After a song or station that could not start, a paused player now stays paused.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Home and radio lists that could not load while your server was away now load by themselves once it is back.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Switching radio stations while the previous one is dropping or stopping no longer leaves the app stuck loading or silent.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Home is calmer: sections group with more space between them, empty '
        'sections hide, and Instant Radio is quieter.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Home has new shelves: Jump Back In, Quick Picks, Made for You, Your '
        'Artists, Browse by Genre, By Decade, Radio and On This Day. Each one '
        'follows your hidden pages and hides when it has nothing to show. On '
        'wide screens Recently Played sits beside Jump Back In.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Jump Back In is now a welcome-back card: it appears when you return '
        'after an hour away, offers the album you played last (never the one '
        'already loaded in the player), and you can dismiss it with the close '
        'button or a swipe.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Library: tap the page title to switch pages, or swipe between them.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library pages have one toolbar: the page count, search, Filters and '
        'a plus for New Playlist and Add Station. Albums and Artists switch '
        'between a grid and a list, and on desktop the list is a sortable table.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Storage & Cache shows how much space Navis uses for streaming, cover '
        'art and downloads, with a Clear button on each cache. Unavailable '
        'Items has a Remove All button for each album.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Downloads that are still waiting no longer disappear when the library is reset.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'When two entries of the same song are joined, your latest like reaches ListenBrainz and a waiting download is kept.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song joined to another one while it downloads keeps its download.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A Match Flow keeps its songs when the library is reset after the server gave them new ids.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song you relink in Unavailable Items now stays in your queue.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Likes and ratings made while the server could not be reached are now sent as soon as it is back, not up to an hour later.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Recently Played keeps your other albums and songs when you play one of them over and over.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Data usage counts from the right day each time you open the page, even if Navis has been running for days.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Play in a playlist\'s song menu now starts the song you picked, even if the playlist changed while the menu was open.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Likes, ratings and automatic sync no longer stall after the device clock was set back.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A new interval for the automatic library check counts at once, not only after the next check.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'All your waiting likes now reach ListenBrainz, in their latest state, and failed ones are tried again on their own.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'ListenBrainz stays connected when a network filter or block page answers in its place, and the like or listen is kept.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'ListenBrainz no longer loses a like after a bad answer or while the saved token cannot be read, and an old token cannot switch off your new one.',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.5.6',
    summary:
        'Steadier volume with ReplayGain, Pause is kept while a radio station '
        'starts, and removed or renamed music is noticed on more servers.',
    entries: [
      ChangelogEntry(
        'On the start-up recovery screen, Reset Library Cache and Retry and Sign Out and Clear Local Data now ask before they run, instead of doing nothing.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Navis no longer deletes files it does not know from its download folder, so your own files stay there.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Navis now asks first before it deletes or replaces a download that may be your own file, and tells you when a download could not be removed.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A finished download no longer replaces a file you copied into the download folder while it was running.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A download whose file cannot be deleted now stays listed instead of disappearing while the file stays.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A download whose quality you change is no longer fetched twice in rare cases.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Downloads in a folder on a network share now play from their files.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.windows},
      ),
      ChangelogEntry(
        'Downloads you paused now stay paused after a restart.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A sync that merged two copies of a song could delete one of the music files you had added to your download folder yourself.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Trying again after a full download folder is no longer sometimes ignored when the folder is slow to answer.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A sign-out that took very long can no longer empty the library of the next sign-in.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A library that a newer Navis has used is now left untouched: Navis asks you to update instead of opening it.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Downloaded FLAC files keep all their tags, such as several artists or genres. Files downloaded earlier need to be downloaded again to get the lost tags back.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'When your server cannot be reached and a song fails to start, the rest of your queue stays. Before, the queue could shrink to that one song.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A downloaded or cached song whose file is missing or does not open now plays from your server. When your server cannot be reached, it is usually skipped. Before, playback could stop on it.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.linux, ChangelogPlatform.windows},
      ),
      ChangelogEntry(
        'A short song on a fast connection no longer sometimes fails to start.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'Closing the window no longer sometimes ends in a crash.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.linux, ChangelogPlatform.windows},
      ),
      ChangelogEntry(
        'Quitting Navis while music plays no longer sometimes ends in a crash.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.macos},
      ),
      ChangelogEntry(
        'With a reduced streaming quality such as Opus or MP3, the song you start is the song that plays. Before, starting any song but the first of an album, playlist or queue often played another one.',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Navis reopens on the song that was playing, even if you close it right after the song changed.',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'While the download drive, SD card or network share is missing, Navis no longer forgets your downloads or downloads them again: not when it starts, when you rescan or when you choose another folder. They are back as soon as it is, and if you moved or copied the folder, choosing its new place uses the files there.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Files in a download folder you used earlier stay there when you choose another folder, or sign out and delete your local data.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'When Navis loses access to the download folder, downloads now wait until you tap Try Again on the Downloads page or come back to the app after restoring access. A downloaded file that cannot be read no longer holds up your other downloads.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song your server refuses to send no longer stops all other downloads or blames the download folder. If the server refuses several in a row, downloads wait and Navis tells you.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Download now fetches a song again when its file is gone, and a missing file no longer stops Remove All Downloads.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Auto-Download Liked no longer downloads songs again that you already have, for example after switching between Wi-Fi and mobile data.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'On Airsonic servers, rating an album no longer rates an unrelated song or folder on the server. The rating stays on your device.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Change Download Quality keeps the song you have until the new download is ready, so being offline or a failed download no longer leaves you without it.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Reordering or removing songs in a server playlist no longer silently deletes songs the server cannot list at the moment: Navis asks first.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Save on Server works again after a dropped connection without restarting Navis, and no longer takes over another playlist or radio station with the same name.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Likes, ratings and plays not sent to your music server yet are kept by Sign Out (Keep Local Data), and plays are no longer dropped after a week offline.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A rejected ListenBrainz token no longer throws away the listens and likes still waiting to be sent.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Weekly Jams and Weekly Exploration stay when ListenBrainz cannot be reached, instead of disappearing until the next successful refresh.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'With ReplayGain on, the song you are hearing no longer jumps in volume if the volume changes while the next song is still loading.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A server that answers "not found" for a moment during a library sync no longer makes Navis remove albums.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Likes and ratings are no longer lost on servers that leave them out of some of their answers.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Resetting the library cache keeps the likes and ratings of songs, albums and artists that have left the server and lists them in Unavailable Items, and a like no longer moves to another album with the same name.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        "Music no longer starts by itself after another app's audio ends when the system says it should stay paused.",
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'The pitch and Pitch Lock you set are no longer lost each time Navis starts.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'A song that left the server during a library reset no longer gets stuck, neither playable nor listed in Unavailable Items.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Resetting the library cache while a library check was unfinished no longer leaves the library empty.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Songs you play to the end are now scrobbled even when nothing else happens during the song. Before, many full plays never reached your server or ListenBrainz.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'A song on repeat is scrobbled each time you hear it, and reopening the app in the second half of a song no longer scrobbles that song twice.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song that starts by itself and is skipped after a few seconds is no longer scrobbled.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'Unavailable Items no longer lists a song that is still in your '
        'library, and nothing chosen there can remove or unlike a song, album '
        'or artist that is still there.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Approving a large library removal no longer asks a second time when some of the items were found again in the meantime.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The number shown before a large library removal now counts every song it takes away, including songs the server still names under a removed album.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A liked or rated album that left the server no longer passes its like to an album with another name, such as a compilation. Unavailable Items suggests the new album instead, also for a renamed one whose songs have the same recording tags.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Renaming a liked album no longer leaves an entry in Unavailable Items when the new album is already liked.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'On servers that do not say when they last scanned, Sync Library Now notices music that was removed or renamed. A liked or rated album that was renamed waits in Unavailable Items, unless your server already moved its like and rating.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Pause pressed while a radio station is starting is now kept, instead of the station playing anyway. Pausing right after tapping a song no longer leaves it stuck on loading.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Turning shuffle on or off while a song is paused no longer jumps to 0:00.',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Updating Navis from the .tar.gz or the install script now replaces only the program. Before, an update could delete your library, your downloads and other files in the same folder.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.linux},
      ),
      ChangelogEntry(
        'Uninstalling with the install script no longer deletes your library and downloads when they are in the same folder as the program.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.linux},
      ),
      ChangelogEntry(
        'If an update of the .tar.gz or install script version fails, the version you had opens again.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.linux},
      ),
      ChangelogEntry(
        'The message about a failed update can now be closed.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'On Linux without NetworkManager, Navis no longer thinks it is on mobile data. On connections that may be mobile data, Force Rescan now asks first instead of doing nothing.',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Starting Navis no longer deletes folders whose name ends in ".backup" next to the program.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.linux, ChangelogPlatform.windows},
      ),
      ChangelogEntry(
        'Choosing or rescanning a download folder that holds FLAC files no longer crashes the app on Android 12 and older.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android},
      ),
      ChangelogEntry(
        'A separate Pause key on a headset, car or other device no longer starts paused music, and a Play key no longer pauses music that is playing.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android},
      ),
      ChangelogEntry(
        'You can sign in to Airsonic and Airsonic-Advanced: they refused Navis as too new. Airsonic-Advanced may need an HTTPS address.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Adding a second server address no longer leaves Navis offline when the first address redirects, for example from http to https.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Pulling down on Playlists refreshes them even when you only have a few.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'On mobile data and other metered connections, your server playlists now update when you pull down on Playlists, tap Sync Library Now, or create, rename or delete a playlist.',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'If Navis is closed by force while it loads or rebuilds your library, it carries on at the next start instead of refusing for up to 10 minutes.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Playlists get their songs back after the library is reset or rebuilt, and changes made to them on the server arrive without opening each one. On restricted mobile data they wait for Wi-Fi, unless you allow mobile data for that sync.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Signing in works when the server passes the password check but cannot list its extensions, and signing in again keeps the features Navis already knew it has.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'After music fails to load, for example on a server error, you can start playing again without restarting Navis.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Very large server playlists and likes (over about 12,000 songs) now load on Wi-Fi and wired networks. A playlist that could not be loaded offers Retry instead of looking empty',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A playlist page that is still loading no longer says Playlist Not '
        'Found. It says so only once your server confirms the playlist is '
        'gone, and offers Retry when it cannot be loaded.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Long playlists (over about 260 songs) can be saved on the server and reordered when it sits behind a proxy such as nginx or Apache',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A liked, rated or listed song that left your server keeps its like, rating, history and playlist entries when Navis tries to play it, and no longer stops the rest of your saved queue from playing',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Removing the download of a song that is no longer on your server keeps its like, rating, playlist entries and listening history. Liked, rated or listed songs appear in Unavailable Items.',
        type: ChangelogEntryType.fix,
      ),
    ],
    specialThanks: ['To Tas for the theming and color suggestions.'],
  ),
  ChangelogVersion(
    version: '1.5.5',
    summary:
        'Navis 1.5.5 takes better care of your likes and ratings when music '
        'changes on the server, and lists liked or rated songs that disappear '
        'in Unavailable Items. Tap a song in Search and similar songs follow '
        'it, unless you turn that off.',
    entries: [
      ChangelogEntry(
        'Tap a song in Search and similar songs follow it, using your Instant Mix choice. Turn this off with Same Vibes From Search in Settings > Integrations.',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Searching the initials of an artist, such as "ratm", now ranks that artist higher. If your server also offers music outside your library, Deezer search can find artists you do not have yet this way, such as "nin" for Nine Inch Nails.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Liked and rated songs that disappear from their album are now listed in Unavailable Items after the next full library check.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Songs that were moved or removed from an album usually no longer stay behind when the server still reports the old song count. In some libraries this takes until after the next server scan, or up to two Repair Library runs.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Liked and rated items waiting in Unavailable Items are no longer lost when an app update or a library reset rebuilds your library.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Ratings given or changed in another app now reach Navis with the next full library check, including Repair Library.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Liked songs that get a new ID on the server now keep their like until Navis finds the new copy.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A library check no longer fails when a new or changed album belongs to an artist that was still waiting to be checked.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'When a library check finds that a rated album is gone from the server, its rating moves to the album that replaced it, or the album waits in Unavailable Items.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Liked and rated albums and liked artists that get a new ID on the server now keep their like or rating after a regular library check. When Navis cannot tell which one replaced it, the like or rating waits in Unavailable Items.',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'When Navis moves a song, album or artist to its new ID on the server, your latest like or rating now stays: an unlike or removed rating is no longer undone, and a carried-over rating is sent to the server.',
        type: ChangelogEntryType.fix,
      ),
    ],
    specialThanks: ['To Tas for the theming and color suggestions.'],
  ),
  ChangelogVersion(
    version: '1.5.4',
    summary:
        'Navis 1.5.4 adds a Downloaded page in the Library, finds artists by '
        'their initials in search, and can use your server\'s sonic '
        'similarity (AudioMuse) for Server Mix, Same Vibes and Home '
        'recommendations. It also repairs a damaged library database instead '
        'of failing to start, and fixes '
        'pitch changes dulling the sound on Android.',
    entries: [
      ChangelogEntry(
        'New Downloaded page in the Library: see every song you have '
        'downloaded, play or shuffle them all, watch downloads in progress, '
        'and open a storage breakdown by format. Turn it off or move it in '
        'Settings > Appearance > Page Visibility',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Search finds artists by their initials, such as "rhcp" for Red Hot '
        'Chili Peppers. With Deezer search on, library artists that Deezer '
        'names differently are found too',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'If your server offers sonic similarity (AudioMuse), Server Mix, '
        'Same Vibes and Home recommendations use it to pick songs that sound '
        'alike. Same Vibes still uses Deezer by default, and Navis falls back '
        'quietly when the server cannot answer',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'If the library database on your device is damaged, Navis now shows '
        'a repair page instead of failing to start. Repair keeps the damaged '
        'file aside, asks you to sign in again and picks your downloads back up',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Changing the pitch no longer dulls the treble or adds harsh '
        'distortion',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android},
      ),
    ],
    specialThanks: ['To Tas for the theming and color suggestions.'],
  ),
  ChangelogVersion(
    version: '1.5.3',
    summary:
        'Navis 1.5.3 adds a Loudness setting that controls how loud '
        'ReplayGain plays your songs, with an optional limiter, a second '
        'server address for home and away, Siri on iPhone, shuffle and '
        'repeat buttons in Android Auto, and Save Recent Logs for bug '
        'reports. It also brings background scrobble catch-up on Android '
        'and a round of streaming, sync and playback fixes.',
    entries: [
      ChangelogEntry(
        'New Save Recent Logs in Settings > About: save your recent warnings '
        'and errors as a text file to attach to a bug report. Server '
        'addresses and passwords are removed, and nothing is sent anywhere',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Scrobbles and downloaded-song lyrics and covers now catch up in the '
        'background on Android: listens queued while you were offline are sent, '
        'and missing lyrics and covers are filled in, without opening the app',
        type: ChangelogEntryType.newFeature,
        platforms: {ChangelogPlatform.android},
      ),
      ChangelogEntry(
        'Ask Siri to play a song, album, artist or playlist in Navis',
        type: ChangelogEntryType.newFeature,
        platforms: {ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'New Playback setting "When the queue ends": a queue now starts again '
        'from the top by default, or choose Stop to end after the last song',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'New Loudness setting in Playback > Volume: choose Quiet, Normal, Loud '
        'or Custom to set how loud ReplayGain plays your songs. Everyone '
        'starts on Normal, which plays songs louder than before; Quiet matches '
        'the previous default level. Loud adds a limiter on most devices to '
        'keep peaks from clipping',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Choose how fast You Might Like moves on by itself: every 3, 5, 8 or '
        '12 seconds, under Settings > Home & Library > Automatically '
        'Advance Recommendations',
        type: ChangelogEntryType.newFeature,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'Songs that stream after a crossfade on mobile data are cached again, '
        'so replaying them no longer downloads them a second time',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'A song that fails to load is no longer requested over and over from '
        'your server while the previous song plays',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song that is slow to start on mobile data no longer stalls and is '
        'requested again from your server; Navis waits for the first answer',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'Settings are reorganised into clearer groups, with a new Desktop '
        'page and the Playback page split into sections',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Give your server a second address, one for home and one for outside: '
        'add it at sign-in or in Settings > Server Information. Navis uses '
        'the home address whenever it can reach it and switches by itself '
        'when you leave or join your home Wi-Fi, even during a sync',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Android Auto and the Android 13+ media notification now have '
        'shuffle and repeat buttons, drawn with clean Material icons',
        type: ChangelogEntryType.newFeature,
        platforms: {ChangelogPlatform.android},
      ),
      ChangelogEntry(
        "Android Auto's Playlists tab lists your own playlists first, then "
        'the others, like the app',
        type: ChangelogEntryType.improvement,
        platforms: {ChangelogPlatform.android},
      ),
      ChangelogEntry(
        'Signing in with legacy authentication is now kept after a restart. '
        'If your server needs it, sign in once more after updating',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'On wide screens, Now Playing text stays readable when a cover fails '
        'to load',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A playlist that is still loading from the server now shows a loading '
        'outline instead of "No Tracks" for a few seconds',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Streaming no longer stops working until you restart Navis when the '
        'system closes its local streaming connection',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Navis re-checks what your server supports once per session, so '
        'features such as Fast Seeking turn on after a server upgrade '
        'without signing in again',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library sync keeps showing as syncing during the repair that follows '
        'startup sync, and cancelling a queued sync no longer leaves it stuck '
        'on syncing',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        "Home's Deezer sections now wait until the startup sync ends instead "
        'of starting while the library is still syncing',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library grids scroll more smoothly',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Skipping to a song that is not downloaded yet waits for its single '
        'download instead of requesting it from your server several times',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        "Crossfade keeps each song's own Smart ReplayGain level",
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'On a gapless change to the next song, the loudness boost now applies '
        'at once instead of a moment late',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.ios},
      ),
    ],
    specialThanks: [
      'To Tas for the theming and color suggestions.',
      'To Vex90x for suggesting the second server address and the Android Auto shuffle and repeat buttons.',
    ],
  ),
  ChangelogVersion(
    version: '1.5.2',
    summary:
        'Navis now runs on iPhone, iPad and Mac: a sideload IPA for iOS and '
        'iPadOS, and a notarized disk image for macOS. This release also '
        'brings Top Results in search, a Smart ReplayGain mode, scheduled '
        'light and dark themes, haptics settings, and a large round of '
        'sync, download and playback fixes.',
    entries: [
      ChangelogEntry(
        'Tablets can use the sidebar on medium-width windows (600 to 839 '
        'points, such as an iPad in portrait): turn on Settings > Interface > '
        'Sidebar on medium screens. Bottom tabs stay the default',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Hardware keyboard shortcuts now work on tablets, such as Space to '
        'play or pause and the arrow keys for the previous and next song',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'A trackpad or mouse on a tablet now right-clicks for the same menus '
        'as on desktop, and album covers show Play on hover',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library on a landscape phone drops its title and keeps search, '
        'filters and sort in one row, leaving more room for your music',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'More albums and artists are matched automatically after the server '
        'renames or re-tags them',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A liked album or artist keeps its like when the server re-tags it, '
        'even without downloads; Unavailable Items can remove such likes',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Albums you download from remote no longer keep showing remote '
        'copies of their songs',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Last.fm features now use your own Last.fm API key (Settings > '
        'Integrations); Same Vibes uses Deezer by default',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Same Vibes now finds similar songs through Deezer; add your own '
        'Last.fm key in Settings to choose Last.fm instead',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Personal Radio now finds songs by related artists through Deezer',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Same Vibes no longer repeats songs in a session, spreads out artists '
        'and plays one version of each song (no sped-up, slowed or nightcore '
        'versions unless you start from one)',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Same Vibes starts playing its songs sooner: they join the queue as '
        'they are found instead of all at once at the end',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Newly added albums now appear at the top of their year on artist pages',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Instant Mix now has a source choice under Settings > Integrations: '
        'Same Vibes (Deezer), Same Vibes (Last.fm) once you add your own '
        'Last.fm key, or your server\'s mix. If Instant Mix used your '
        'server\'s mix only because Last.fm was unavailable, it now uses Same '
        'Vibes; switch back there',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Liked songs that are removed from the server no longer lose their '
        'like',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Unavailable items now resolve on their own when a song comes back or '
        'is matched, and only list music you liked, rated or put in a '
        'playlist',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Unavailable Items moved from the Liked tab to Settings > Sync, '
        'grouped by album, with Keep All and a confirmation before removing '
        'a song from Liked',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Trending opens right away when you open it while the library syncs '
        'at launch, instead of showing a placeholder until the sync ends',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Pressing Next onto a song that already finished caching now plays '
        'the cached file instead of opening the stream again',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Desktop no longer skips a slow-to-start remote song after 12 '
        'seconds; it waits up to a minute for the first audio',
        type: ChangelogEntryType.fix,
        platforms: ChangelogPlatform.desktop,
      ),
      ChangelogEntry(
        'Songs that are not downloaded no longer refuse to play when the '
        'device reports no connection while your server is reachable, and a '
        'song reload refused for now retries instead of being skipped',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A slow song from a remote catalogue (Deezer) that plays next or is '
        'skipped to is no longer requested twice from the server on Android, '
        'and it gets up to a minute to start',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'With crossfade on, songs after the first crossfade are no longer '
        'requested twice from the server when you skip or jump to them, and '
        'they are cached again for later plays',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'Jumping to a song that has to be fetched first (Deezer) now shows '
        'it as loading and silences the previous song instead of playing it '
        'under the new title',
        type: ChangelogEntryType.fix,
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
      ),
      ChangelogEntry(
        'Automatic mixes top up less often: they add songs once four are left, '
        'and Same Vibes adds ten at a time instead of five',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'A song that streams slowly on desktop now switches to its '
        'finished cache file instead of buffering',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Signing back in after signing out with your data kept now checks '
        'for library updates right away instead of waiting for the next '
        'scheduled check',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Search puts the most popular matches first and shows Top Results '
        '(Deezer; switch in Integrations): the best match as a large card '
        'with Play, Shuffle or Like, and its artist, album or top song as '
        'tiles',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Settings › Haptics turns vibration off entirely or per kind, such '
        'as Player Gestures or Sliders & Rulers',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Auto theme can follow a schedule: in Settings › Themes choose '
        'Scheduled under Auto and set when dark starts and ends',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Auto can use a different saved preset for light and dark: turn on '
        'Use Different Presets for Auto in Settings › Themes',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Volume normalization (ReplayGain) has a new Smart mode, the '
        "default for new installs: it keeps an album's own balance when you "
        'play it in order and levels songs one by one for shuffles and '
        'mixes. Quiet songs with ReplayGain tags are turned up when there '
        "is room, stopping 1 dB below the song's peak so nothing distorts; "
        'songs without tags are levelled to a level you choose in 0.1 dB '
        'steps and are only turned down. Your current choice stays as it is',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Now Playing shows how much ReplayGain turns the song up or down; '
        'hold it (click on desktop) to open Playback settings, which '
        'explain each mode',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Track Info shows where a song plays from and what the file is: '
        'downloaded, server stream, transcoded or remote, with format, '
        'bitrate, sample rate and size. Hold the quality line in Now '
        'Playing, or use the info button on desktop',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'You can now change the pitch without changing the speed, or lock '
        'the pitch to the speed, in Speed & Pitch',
        platforms: {ChangelogPlatform.ios},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'GitHub releases now include an unsigned IPA for AltStore and '
        'SideStore. Navis tells you when a newer version is out and links to '
        'its release page; App Store and TestFlight builds do not check for '
        'updates',
        platforms: {ChangelogPlatform.ios},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The equalizer now works, with the same presets, filters and '
        'headroom protection as Android',
        platforms: {ChangelogPlatform.ios},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Downloads now appear in the Files app under On My iPhone › Navis, '
        'and stay out of iCloud and computer backups',
        platforms: {ChangelogPlatform.ios},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Closing the window keeps music playing; click the Dock icon to '
        'reopen. The Dock menu shows the current track with Play/Pause, '
        'Next and Previous, and a Controls menu in the menu bar plays, '
        'pauses and skips',
        platforms: {ChangelogPlatform.macos},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The equalizer and fast seeking now work',
        platforms: {ChangelogPlatform.macos},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'First installs now use a disk image: open it and drag Navis to '
        'Applications',
        platforms: {ChangelogPlatform.macos},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Appearance settings are now two pages: Themes (Looks, colors, '
        'shapes) and Interface (Song Titles, Home sections, pages, '
        'navigation), with every option open instead of in dropdowns',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The queue, menus and sheets now use your theme colors over Now '
        'Playing instead of its background',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Long song titles keep their version, such as (Radio Edit), visible '
        'and show a single ellipsis, with feat. credits trailing off with '
        'the title; phone lists and the queue show up to two lines, and '
        'song menus show the whole title. Turn off Settings › Interface › '
        'Keep Song Versions Visible to shorten long titles at the end '
        'instead',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Downloaded songs show a small download mark before the artist on '
        'phones, and a ring while downloading; Download and Delete Download '
        "are in the song's ⋯ menu",
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Swipe a queue song left to remove it, with Undo; the trash button '
        'is gone on phones',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The mini player shows more of the song title and keeps its height '
        'for remote songs; swipe it left or right for the next or previous '
        'song (the skip buttons are gone on an upright phone)',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Hold the Speed & Pitch or Queue line in Now Playing to open its '
        'controls, like Quality and ReplayGain',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Taps and gestures now feel like what they do: switches click, Play '
        'and Pause differ, pull to refresh ticks, and liking, skipping, '
        "reordering and long presses each have their own feel. Your phone's "
        'touch feedback setting still applies',
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Albums and downloads can be added to a playlist from their menu',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Turning on Auto-Download Liked asks first, showing how many songs '
        'and roughly how much space it will use',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Now Playing, the mini player and Settings stay usable at the '
        'largest accessibility text size, with bigger buttons, dropdowns '
        'that no longer overflow and theme mode buttons that show their '
        'whole names',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Navis now explains why it asks for local network access when your '
        'server is on your home network',
        platforms: {ChangelogPlatform.ios, ChangelogPlatform.macos},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Dynamic Album Color now fades smoothly between albums instead of '
        'stepping partway through',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Short landscape phone screens use the compact side rail and keep '
        'more of the page; Now Playing hides the format pills there',
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On short windows the player bar and the album, playlist and artist '
        'headers shrink, and the header scrolls away with the track list',
        platforms: ChangelogPlatform.desktop,
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Radio always plays at normal speed and pitch, whatever your Speed '
        '& Pitch setting, and its controls have an Equalizer button next to '
        'Play',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Radio stations you change on the server now show up after the next '
        'sync and whenever you open Radio, without pulling to refresh',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Reordering the queue no longer makes rows snap back or the playing '
        'song jump or flicker; on desktop each row shows a single drag handle',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Turning crossfade, gapless, ReplayGain, speed or pitch on or off '
        'now takes effect right away during playback',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Tag changes on the server (ReplayGain, titles, genres, removed '
        'songs) now reach Navis after the server rescans, without Repair '
        'Library, and songs already in your queue pick up changed '
        'ReplayGain from the next song. The full library check behind this '
        'runs at most once a day and only on Wi-Fi, and a large removal '
        'waits for your confirmation in Settings › Sync',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Tapping an album or playlist while a long queue plays no longer '
        'sometimes does nothing',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Same Vibes and Instant Mix keep adding songs instead of stopping '
        'after the first batch, also when it reaches songs that are only on '
        'Deezer; if Same Vibes runs out on the last song, it tells you',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song from Deezer that you already own now links to your library '
        'copy once you play, queue or download it, and Search lists it once '
        "with your file's quality. Songs only on Deezer cannot be liked, so "
        'their heart is greyed out',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Downloads are steadier: downloads at a chosen quality no longer '
        'fail partway, liked songs download from your library, and a '
        'download on a drive that is briefly unavailable is no longer '
        'replaced by a streamed copy after a sync',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Synced lyrics no longer jump around at the start of a song',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Foldables and tablets fit better: Library keeps your place when '
        'the screen folds, unfolds or rotates, the artist letter bar '
        'follows your scroll, Now Playing covers fill their space and fit '
        'shorter screens, Library tabs and Search results are no longer cut '
        'off, and Search fits short landscape screens with the keyboard '
        'open',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Album pages no longer show Could Not Load Albums while another window '
        'has focus',
        platforms: ChangelogPlatform.desktop,
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'No more click at the start of a song after a boosted Opus song',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Narrator and other screen readers no longer stop following the app '
        'after you open a page with a slider',
        platforms: {ChangelogPlatform.windows},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Navis no longer keeps your phone awake after you pause, which used '
        'battery in the background for hours',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Skipping to another song on a computer no longer stops playback '
        'and reloads the whole queue',
        platforms: ChangelogPlatform.desktop,
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A like or rating made just before a sync no longer briefly '
        'disappears',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A radio station that stalls or whose stream ends now reconnects by '
        'itself instead of staying silent until you pick it again',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A transcoded song whose connection is cut partway now carries on '
        'from where it was cut, and a song that cannot be loaded no longer '
        'empties the queue when it is the only or last song; it stays '
        'queued and Play tries it again',
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Artist, album, playlist and Liked pages can now be filtered: use the field on '
        'phones and tablets, or just start typing on desktop. Filters across '
        'the app now ignore accents, so "beyonce" finds "Beyoncé"',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The Albums and Artists tabs in Library can be filtered too: use the '
        'field on phones and tablets, or just start typing on desktop',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'On a landscape phone the mini player is the normal bar height, Now '
        'Playing keeps its artwork backdrop behind the side rail, and on '
        'Android the navigation bar stays see-through under Now Playing, '
        'Library and Settings',
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'You Might Like keeps moving on its own when system animations are '
        'off, and scrolling Home no longer pauses it',
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Playing an album, playlist or song from Android Auto now ends a '
        'running Same Vibes mix instead of adding more mix songs after it',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Check for Updates is now on the sign-in and first-run screens, so you '
        'can update Navis before signing in or while your library builds '
        '(not on App Store and TestFlight builds, which do not check for '
        'updates)',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings > About shows the full build number on dev builds; tap it to '
        'copy it for a bug report',
        type: ChangelogEntryType.improvement,
      ),
    ],
    specialThanks: ['To Tas for the theming and color suggestions.'],
  ),
  ChangelogVersion(
    version: '1.5.1',
    entries: [
      ChangelogEntry(
        'Random Albums is an optional new Home section (Settings › '
        'Appearance)',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The next song downloads as soon as the current one is saved, '
        'so song changes and the first seeks after them start without '
        'waiting. Playback settings has a new "Prefetch the next song '
        'on mobile data" switch, on by default',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Seeking is faster: transcoded songs jump straight to the new '
        'position on servers that support it, and streams start opening '
        'while you hold the thumb during a drag. On Linux and Windows, '
        'Fast Seeking plays an Opus stream when you seek past a '
        'lossless download on a slow connection, then returns to '
        'lossless; turn it off in Playback settings',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The seek bar shows exactly how much of a song is downloaded '
        'and buffered, including after seeking past the download',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Playback recovers from network stalls and connection cuts at '
        'the position you were at, instead of replaying the song, '
        'skipping it or treating it as finished. If songs really cannot '
        'play, Navis stops quietly instead of skipping through the '
        'queue',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Repeat All and Repeat One no longer restart or rewind '
        'streamed songs just before they end, seeking past a partial '
        'download keeps playing on slow connections, and a song queued '
        'twice downloads only once',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Album art shows again on Bluetooth and car displays, '
        'missing since 1.4.0',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Skipping from the middle of a song no longer jumps '
        'back to the previous song, and quick search keeps its filter '
        'chips on one line',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Crossfade on long songs now finishes with the song, without '
        'the position jumping or the next song starting underneath it',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Play always plays in order and Shuffle shuffles; the shuffle '
        'button still shuffles or restores the queue at any time',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The in-app volume slider is gone, so playback '
        'can no longer stay quietly turned down; use your phone’s '
        'volume buttons. The player settings sheet now fits its '
        'content. Desktop keeps its volume controls',
        platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Instant Radio tells you when Last.fm rejects your API key, and '
        'Same Vibes and Personal Radio find Last.fm matches for far '
        'more songs by drawing on similar artists',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library sync carries on, or resumes by itself, when the device '
        'is briefly busy instead of failing with an unknown error',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Adding an album or several songs to a playlist works again on '
        'Navidrome 0.64, and Navis names any songs that could not be '
        'added',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Long tasks show their progress, such as "Matching 3 of 12" for '
        'a weekly playlist, and a failed relink or "Check now" in About '
        'says what went wrong',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'In-app updates install Debian and Fedora packages after '
        'a system authentication prompt, and AUR and other '
        'package-managed installs show instructions. This works from '
        'the first update after 1.5.1, so update from 1.5.0 manually or '
        'through your package manager',
        platforms: {ChangelogPlatform.linux},
        type: ChangelogEntryType.fix,
      ),
    ],
    specialThanks: ['To Tas for the theming and color suggestions.'],
  ),
  ChangelogVersion(
    version: '1.5.0',
    codename: 'Chromatic',
    iconAsset: 'assets/changelog/chromatic.svg',
    summary:
        'Make Navis look the way you want with color styles, Fine-Tune '
        'Colors and saved Looks; enjoy a Now Playing screen that fits every '
        'phone; discover more with Trending Now, New Releases and richer '
        'artist pages; and get signed updates plus a large round of playback, '
        'sync and privacy fixes.',
    highlights: [
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.sparkle,
        title: 'Your look',
        body:
            'Color styles, Fine-Tune Colors, saved Looks, corners and density',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.player,
        title: 'Now Playing',
        body: 'New backgrounds and a layout that fits every phone',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.search,
        title: 'More to discover',
        body: 'Trending Now, New Releases, Fans Also Like and Missing Albums',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.download,
        title: 'Signed updates',
        body: 'Every update is checked against a signed release list',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.queue,
        title: 'Steadier playback',
        body: 'Dozens of queue, shuffle, seeking and system-control fixes',
      ),
    ],
    entries: [
      // New
      ChangelogEntry(
        'Color Styles: Pastel, Immersive and Night restyle Light, Dark and OLED, and Neutral keeps the classic look',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Fine-Tune Colors adjusts any color style with Intensity, Brightness and Tint rulers, with Brightness and Tint set separately for Light and for Dark, and White controls turn Play, sliders and selected controls white',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Looks save your whole appearance under a name (colors, style, corners, artwork shapes and size, density and artist view), so you can switch between them in one tap from Settings › Appearance, with Undo right after',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Use OLED When Dark switches Auto to pure black whenever your device is in dark mode, and Night Schedule switches to the Night style between the times you choose',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Flat Surfaces replaces glows, gradients, shadows and blur with solid colors, and can be limited to panels and shadows, Now Playing, or text over artwork, where album titles move below the cover',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Corner Style: Pill, Soft or Square corners for cards, buttons and panels; artwork keeps its own Artwork Shape',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Now Playing Background: Art-Tinted, Artwork (a soft blur of the cover) or Plain, also used by the queue and the desktop lyrics view',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Density: Comfortable or Compact spacing for Home, track lists and library rows',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Album titles stay on one line and scroll when they are long, over a see-through shade that keeps the whole cover visible; Album Art Shade makes the shade solid for easier reading, and Use Cover Color tints it from each cover',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        "Trending Now joins You Might Like and Library › Playlists: Deezer's chart matched to your library and your server, with songs your server lacks kept in place",
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        "New Releases on Home shows the last month's releases from the artists you play most",
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        "Artist pages add Fans Also Like (related artists, yours first) and Missing Albums (releases your server lacks, playable through your server's remote catalog)",
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Settings › Integrations shows what each online service receives, lets you switch any service or feature off, or turn off Online services so Navis only talks to your server',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Updates now come from downloads.porthorion.com and are checked against a signed release list before they install; Settings › Integrations › Update checks lets you choose downloads.porthorion.com or GitHub instead, and updates are verified the same way either way',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Search finds your saved playlists and radio stations, with Playlists and Radio filters that appear when your search matches them, including offline',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        "Playlists that live only on this device can be created and edited offline, show a 2x2 mosaic of their songs' covers, and work in the queue, downloads and Android Auto",
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Edit Playlist has a Save on Server switch to move a device playlist to your server; edits made during the upload are kept, Navis tells you how many songs the server accepted, and the device copy stays if the result is unclear. Saving the queue as a playlist offers the same choice and falls back to this device when offline',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Add radio stations that stay on this device; server admins can also save them on the server and edit or delete server stations. The Radio page has a search field on phones and tablets that filters stations by name',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Downloads settings lists missing lyrics and artwork with live progress, and Backfill Now fetches them whenever a server connection is set up',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Delete all saved Looks and Speed & Pitch presets from Cache & Storage without changing your current values; unsupported playback presets can also be deleted individually',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Shortcuts: tap the cached icon on a song to download it, tap the album art on an album page to view it full size, and long-press an album title to copy it',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Linux downloads now come as .deb, .rpm and a portable archive, and work on older distributions such as Ubuntu 22.04',
        platforms: {ChangelogPlatform.linux},
        type: ChangelogEntryType.newFeature,
      ),

      // Improved
      ChangelogEntry(
        'Now Playing on phones fits every screen: controls stay within thumb reach, short phones shrink the cover instead of cutting off controls, and tall phones get a larger cover and title. Dragging it open or closed is smoother and it covers the navigation bar as it rises',
      ),
      ChangelogEntry(
        'Buttons use one consistent accent: Play is the same solid color everywhere, secondary buttons and selected tabs share one softer shade, and toggles that are off are outlined',
      ),
      ChangelogEntry(
        'Titles, headings, buttons and menu items, including Android notification titles and channel names, now use Title Case across the app; notification text stays sentence case',
      ),
      ChangelogEntry(
        'Appearance is grouped into Theme, Color, Shape & Layout and Now Playing; Color Scheme is now Accent Color, its swatches preview your style, and custom accent colors have more accurate names',
      ),
      ChangelogEntry(
        'Setup shows the new appearance options and Integrations, new options are marked New after an update until you have seen them, and Home invites you to try them',
      ),
      ChangelogEntry(
        'After you change a Look or a Speed & Pitch preset, its picker shows the preset’s name with a * (like the equalizer), Discard puts the preset back, long names wrap instead of being cut off, and Update keeps working after you leave the page or restart',
      ),
      ChangelogEntry(
        'Home on phones has a slimmer header, so more of You Might Like fits on screen; You Might Like now prefers albums with at least three songs, keeps the same height whatever language the titles are in, and scrolls both ways right after opening the app',
      ),
      ChangelogEntry(
        'Update, offline and other notices share a calmer new look that follows your color style',
      ),
      ChangelogEntry(
        'The offline banner has a Retry button, no longer covers the status bar, and uses shorter wording; dismissing it, or three failed retries, shrinks it into a slim Offline strip that stays until the server is back, and tapping the strip brings the banner back',
      ),
      ChangelogEntry(
        'Navis checks for app updates when you open it or come back to it, at most once an hour, and pulling down to refresh Home or Library checks too; a found update stays on Home until you install or dismiss it, and a dismissed update stays hidden until a different one is available (you can still find it in About)',
      ),
      ChangelogEntry(
        'Navis refreshes its connection and library when you return to it, and opening it during a background library sync takes the sync over at once and continues from where it stopped',
      ),
      ChangelogEntry(
        'Your playlists appear before weekly mixes and other server playlists, under section headings, and playlists can be filtered by name',
      ),
      ChangelogEntry(
        'Clearing data when you sign out now says that playlists and radio stations saved on this device are removed too',
      ),
      ChangelogEntry(
        'Album Queue applies to every song list, including Trending Now, playlists, downloads and Home lists; with it off, tapping a song plays just that song',
      ),
      ChangelogEntry(
        'Opening the queue centers it on the song that is playing, and the Now Playing menu and Settings › Playback no longer repeat the Equalizer and Speed & Pitch entries already in the player controls',
      ),
      ChangelogEntry(
        'Normal crossfade blends a repeating song into its fresh start with Repeat One; Smart keeps the native loop',
      ),
      ChangelogEntry(
        'Renamed “Prefer Downloaded or Cached Audio” to “Play Cached Copies at Any Quality” to explain what it does',
      ),
      ChangelogEntry(
        'Downloads are more dependable: they check free space first and pause instead of failing when storage runs out, wait for a connection before retrying, stop retrying songs the server cannot provide, detect a download cut short and retry it, and say why a download failed. Large selections start more smoothly',
      ),
      ChangelogEntry(
        'Downloaded songs get their lyrics and artwork back reliably: the backfill follows your download network setting instead of always requiring Wi-Fi, paces LRCLIB requests and resumes after cooldowns with a live countdown while artwork keeps downloading, retries at startup, on resume, after library sync and when the connection returns, and skips recent misses; downloaded albums can recover missing server covers from a confident Deezer match when its artwork integration is on',
      ),
      ChangelogEntry(
        'Lyrics prefer your server, with LRCLIB used to upgrade to synced lyrics and failed upgrades retried after a week; opening server lyrics saves them for downloaded songs, and a temporary lookup failure no longer delays retries for a week',
      ),
      ChangelogEntry(
        'Artist pages show every release your server offers, the artist’s Deezer photo when your server has none, and the Deezer fan count; remote artists and albums open on a loading page and fill in as details arrive, instead of showing Not Found',
      ),
      ChangelogEntry(
        'Top Tracks come from Deezer, topped up from Last.fm, appear sooner and prefer copies in your library; songs your server lacks are marked Not on Server',
      ),
      ChangelogEntry(
        'Same Vibes starts from the song you chose, Server Mix works from remote songs with a library copy, and recommendations are remembered for a day to reduce online requests',
      ),
      ChangelogEntry(
        'ListenBrainz scrobbling, likes and weekly playlists each have their own switch, and Settings › Configuration is now Server Information',
      ),
      ChangelogEntry(
        'After updating, Navis rebuilds its library cache once from your server; downloads, sign-in, settings, listening history, your queue and playlists on this device are kept',
      ),
      ChangelogEntry(
        'Windows uses a Navis-built playback engine with complete corresponding source provided alongside the download, and Linux playback and the equalizer work without installing a separate audio library',
        platforms: {ChangelogPlatform.windows, ChangelogPlatform.linux},
      ),
      ChangelogEntry(
        'Android downloads are now available per device architecture, and updates choose the matching APK automatically',
        platforms: {ChangelogPlatform.android},
      ),
      ChangelogEntry(
        "Desktop library data moves out of Documents into Navis's app data folder, and Android keeps Navis data out of system backups",
      ),
      ChangelogEntry(
        'About links to the Navis website, source code, bug reports, support, privacy policy and licence, and lists complete third-party licence notices',
      ),
      ChangelogEntry(
        'Navis is open source under the GNU GPL v3.0 or later; the source code and bug reports live on GitHub',
      ),

      // Fixed: playback and queue
      ChangelogEntry(
        'Turning shuffle on mid-queue puts the current song first and shuffles every other song, including played songs, without restarting playback; turning it off restores the original order. Shuffled queues get a fresh order on repeat or restart and avoid starting with the song that just finished, and the song shown always matches the song playing',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Reset Defaults on the Playback settings page now resets only playback settings; appearance, Looks, downloads and service connections are left alone, and saving Playback settings keeps newer appearance, Look and Home section choices',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Brief connection checks no longer falsely report offline at launch or resume, and dismissed offline notices stay dismissed until recovery',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Dozens of queue fixes: Previous and Next at the ends of the queue, selections with missing library entries, cancelled or slow queue restores, restored queues honoring Previous and newer selections, and the Queue page while a new queue loads. The first song no longer repeats or stalls when it ends while the rest of the queue is loading',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Play starts reliably: repeated Play requests start music, Pause and Stop stay in effect while personal radio is still preparing, Play recovers when a large saved queue is unavailable, and playback and radio resume by themselves when the network or audio returns',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Navis no longer gets stuck on Preparing Playback after being idle; if starting takes too long, you can restart it from the same screen',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Now Playing, the mini player and the notification switch to the song you picked straight away instead of showing the previous song while it loads, and Now Playing on phones keeps its progress moving after a seek or a skip, including with Repeat One on',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Seeking in a song that is still streaming no longer restarts it, sticks or stops playback, and the song keeps caching afterwards; skipping to a remote song that your server is still fetching plays it instead of jumping past it',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Crossfade blends locally available songs on mobile data too, respects ReplayGain and volume changes, keeps mute and ducking, keeps the current song playing if the next one cannot fade in, and falls back to normal playback if it stalls',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Completed downloads always play before streaming and keep their offline status, and finished streams reliably join the rolling cache',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Playback stays paused after a phone call or audio interruption, the player shows Play once the queue has finished, and playback works after signing out and back in without restarting Navis',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Notification, Bluetooth and car controls keep working after Android restarts the media service, and system media controls keep the right position, queue edits and Next state; Linux media controls send one update per seek',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Instant Radio, Same Vibes and Server Mix restart cleanly and stop refilling after repeated failures; skipping quickly through Personal Radio no longer runs out of songs, and starting it no longer freezes briefly or leaves memory use high',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        "Internet radio keeps the station name until a song title arrives, shows live titles on desktop, never shows the previous station's song, keeps its metadata when a song selection fails, and no longer freezes Windows with station artwork. A station that fails to start restores your previous queue paused, including large queues, and shows one notice. Radio artist links stay on one line on phone Now Playing",
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Now Playing on phones never turns into a scrolling page, so swiping down always closes it, including with Arabic or Japanese titles; fullscreen lyrics follow the song that is playing and have a centered title',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Instrumental tracks show “Instrumental” instead of missing lyrics and are never retried by the lyrics backfill',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Brief freezes are gone: on Home after syncing a large library, when starting or skipping tracks, and during long Instant Radio and Server Mix sessions, where memory use also no longer grows. Album art on screen loads first, switching to the Artwork background no longer stutters, and pull to refresh no longer leaves a spinner on screen',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Skipping songs on a slow connection no longer leaves earlier songs downloading in the background',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),

      // Fixed: library, playlists and sync
      ChangelogEntry(
        'First setup no longer stops on albums with incomplete server details or runs a second full sync, and those albums no longer hold up later syncs; Sync settings show how many albums are still waiting for their track lists and when the library was last checked',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library checks are more reliable: they look further back after big additions, continue while playback is paused, wait for network limits or a busy database without reporting a failure, never run twice at once, rebuild their progress after an interrupted large sync, and recover cleanly after a server change',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Android background sync follows the same freshness rules as foreground sync, waits while music is playing, stays visible after a quick pause and resume, and no longer repeats its battery tip every time you open Navis after you choose Later',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library repairs keep downloads, cached audio and queue entries intact, and missing album and artist artwork refreshes once. High memory use and possible crashes while syncing large libraries on phones with less memory are fixed',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Likes, ratings and playlists refresh right after saving, and Home sections added in an update appear even if you reordered yours; showing the last hidden Home section no longer brings the default hidden sections back',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Matching is more accurate for Japanese and other non-Latin titles, language editions, featured credits, accents and punctuation in artist names',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A cover that timed out while loading is tried again instead of staying blank, a playlist saved to the server no longer keeps the Navidrome placeholder cover, and playlist and weekly recommendation rows show album artwork instead of the track number',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Device playlists and radio stations no longer briefly disappear from Library and Search while the lists reload',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Playlists you cannot edit no longer offer rename, delete, reorder or remove, and no longer appear in Add to Playlist; renaming, deleting, reordering, or adding to a playlist now tells you when it fails, and a radio station that fails to save shows the error inside the editor and keeps your input',
        type: ChangelogEntryType.fix,
      ),

      // Fixed: downloads
      ChangelogEntry(
        'Custom download folders are handled safely: downloads wait in the queue when the folder is missing or inaccessible, with clear actions to choose a folder or use app storage, and cancelling folder selection keeps your previous location. On Android the folder is no longer forgotten after an update or restart (if yours shows as unavailable, choose it once more) and is checked for usability even when its access cannot be made permanent. A full folder stays paused instead of repeatedly downloading the same song, and Use App Storage recovers your downloads when the folder is unset, missing or inaccessible',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Finished downloads survive an interrupted save, complete gzip-compressed downloads are no longer retried as truncated, downloads in temporarily inaccessible subfolders keep their offline records until access returns, and only temporary files Navis recorded are cleaned up in custom folders. Signing out waits for download recovery, and the storage-full notice clears when the last queued download is cancelled',
        type: ChangelogEntryType.fix,
      ),

      // Fixed: accounts, updates, privacy and security
      ChangelogEntry(
        'Sign-in and playback no longer get stuck, and Navis no longer shows the login screen for a signed-in profile, when secure storage is briefly unavailable; Navis also no longer signs you out after sitting in the background for a long time, and queued ListenBrainz listens are kept',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'ListenBrainz connection errors now explain whether a token was rejected, online services are off, requests are limited, or ListenBrainz is temporarily unavailable; outages keep your token and queued listens. Typing your ListenBrainz token during setup works on phones',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A damaged update download is discarded with a clear message, Windows updates roll back if copying fails, and desktop updates use private temporary folders',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Server credentials stay out of cover caches and the library on this device, and every sign-out clears the caches and disconnects ListenBrainz',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Login uses legacy authentication only when the server requires it, and Settings › Server reminds you when a connection is not using HTTPS',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Radio streams and links from servers and integrations open only valid HTTP or HTTPS addresses, and radio stream URLs stay private',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Artwork downloads have size and memory limits, and downloads safely handle malformed server filenames',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'ListenBrainz, Deezer and lyrics requests wait and retry politely when a service is busy, and Contact Support opens your email app on Android',
        type: ChangelogEntryType.fix,
      ),
    ],
    specialThanks: ['To Tas for the theming and color suggestions.'],
  ),
  ChangelogVersion(
    version: '1.4.2',
    released: '2026-10-03',
    entries: [
      ChangelogEntry(
        'Seeking while a song loads keeps your latest position and preserves Play or Pause; stalled seeks recover without losing the queue',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The compact Mini Player previews seeking while you drag and jumps once when you release',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Browsing lyrics with a mouse wheel or trackpad pauses following until you finish scrolling',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.4.1',
    released: '2026-10-03',
    entries: [
      ChangelogEntry(
        'Choose a download quality once: your next download asks whether to always use that quality, and Downloads settings let you pick Ask every time, Original, or a bitrate',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Downloads can be converted to MP3, AAC or Opus at 96 to 320 kbps, and liked songs downloaded automatically on Wi-Fi follow your saved quality',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Up to four songs download at once (two by default, one on mobile data), and the download queue can be paused and resumed',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Downloaded songs keep their cover art, so covers show offline, on the lock screen and over Bluetooth or Android Auto',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Speed & Pitch is calmer: the rulers sit flat without a glow, a line marks 1.00× and zero pitch, − and + sit at the ends of the ruler they move, numbers no longer shift while you drag, and Reset appears beside Pitch only once you change it (the 1× chip resets speed)',
      ),
      ChangelogEntry(
        'Turning off the custom download folder now asks first and explains that its files stay where they are',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Cancelling a download that is in progress now stops it, instead of the song finishing and being saved anyway',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Failed downloads now wait before retrying, songs already downloaded in original quality are no longer downloaded again, and converted downloads show their progress',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Turning off, changing or choosing your custom download folder again no longer moves or renames the files already in it: they stay where they are, and choosing that folder again picks them back up as downloads',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        "If you chose a custom download folder in a version before 1.2.8, updating no longer moves the downloads in it into Navis's own storage: they stay in that folder, and choosing it again lets Navis pick them back up",
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Changing a playback setting no longer forgets your ListenBrainz account name, turns Background Sync Only on Unmetered Networks back on, or resets the desktop volume Navis restores at launch',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Changing another setting or the desktop volume no longer restarts loading your weekly ListenBrainz playlists, so Weekly Jams and Weekly Exploration stay put in Playlists',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Bluetooth car stereos and Android Auto show cover art again after a track change, instead of staying blank for songs whose cover had not been downloaded yet',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'On phones, the volume level in the Now Playing menu no longer wraps onto two lines with larger text sizes',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Appearance shape settings now apply everywhere: Cover Art Shape also shapes song lists, the queue, the mini player and player bar, playlists and downloads, Now Playing Art Shape shapes the Now Playing cover again, and Artist Card Shape applies to artist lists and similar artists. Small covers follow the shape too, with corners scaled to their size',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Choosing a custom download folder now finishes setting it up, shows the folder as on and lists files for Manual Matching even if you switch Downloads tabs while Navis scans it',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The Custom Folder settings (Rescan, Manual Matching and the number of songs left to match) can now be translated',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Play and Shuffle on a ListenBrainz weekly playlist now include its songs that are only available remotely',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'With Album Queue on, tapping a song in a weekly playlist plays the playlist from that song, like an album',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Weekly playlists recheck your library after every sync and search the server again once a day, so a song that was only available remotely switches to your own copy once its album is added',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Weekly playlist songs that were removed from your server no longer show as available, and pulling to refresh Home no longer makes the weekly playlists match twice',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.4.0',
    released: '2026-10-02',
    codename: 'Navi',
    iconAsset: 'assets/changelog/navi.svg',
    highlights: [
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.equalizer,
        title: 'Equalizer',
        body:
            'Drag bands on a live graph, or build 10-band and advanced filters',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.headphones,
        title: 'AutoEQ',
        body: 'Import a correction profile for your headphones',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.speed,
        title: 'Speed and pitch',
        body: 'Precise speeds, independent pitch, Pitch Lock and presets',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.performance,
        title: 'Built for big libraries',
        body: 'Huge queues start instantly and browsing stays smooth',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.search,
        title: 'Search every script',
        body: 'Arabic, Japanese, Chinese and accented titles are found',
      ),
    ],
    entries: [
      ChangelogEntry(
        'Shuffling a large artist with crossfade on no longer plays a different song than the one shown, the queue no longer collapses to one song when a stream stalls (even while a long queue is still loading), and a song whose crossfade could not be prepared fades normally again the next time it plays',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Playback and the library no longer freeze when queued songs are matched to your library while an artist or album loads',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Downloaded songs in a custom Android folder now play when Android Auto starts Navis before the phone screen is opened',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Seeking from the Windows media controls lands at the chosen position instead of jumping to the end of the song',
        platforms: {ChangelogPlatform.windows},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song your server could not send is no longer cached as broken audio that keeps failing until the cache is cleared, and such entries left by earlier versions are removed',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Repair Library no longer keeps failing for up to a day when albums are added to the server while it runs',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'When a song fails to stream on desktop, Navis no longer writes your server sign-in details to the terminal or system log',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The Equalizer page no longer cuts off the preamp level or fixed values in mid-sized desktop windows',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The sidebar no longer shows a Library section such as Radio as selected while you are on an album or artist page',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Right after signing in, Navis no longer shows "Server unreachable. Retrying every 30s." for up to half a minute while it is still connecting',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'When Navis asks you to sign in again to the same server, the server address and username are already filled in',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Counts read naturally across the app: "1 album", "1 track" and "Every minute" instead of "1 albums" or "artist(s)", large numbers are grouped (63,733), and Sync Settings describes internal library-update details in plain words',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        "When first-time library setup cannot finish, the screen now says so once, in setup wording, and shows the server's own explanation when it gives one",
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Notices such as "Your library is ready" now appear above the player bar instead of covering page titles and buttons',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Pages that cannot load something from your server, such as Radio on a server without internet radio, now show why straight away instead of loading for about 40 seconds and asking the server again ten times',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Your server sign-in details are no longer shared with other apps through the media controls: the lock screen, notification, Android Auto, Linux media controls and Windows media overlay now get cover art from Navis itself instead of a server address that included your token',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        "Navis now checks your server's HTTPS certificate before streaming, so your sign-in details in the stream address cannot be read by someone intercepting the connection",
        platforms: {ChangelogPlatform.windows, ChangelogPlatform.linux},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A song that fails to stream is no longer handed to yt-dlp when it is installed, so your server sign-in details are not passed to another program or sent to your server a second time',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Navis is built on the latest Flutter hotfix and updated navigation, artwork, storage, database and Windows components, with their reliability and security fixes',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        "Desktop now has Back and Forward: buttons at the top of the sidebar, Alt+Left/Right (Cmd+[ and Cmd+] on macOS) and the mouse side buttons. They remember each tab's pages, work from the moment Navis opens, and never jump you to a different tab's copy of a page",
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Library remembers the section you were on (Albums, Liked, Artists, Playlists or Radio) when you come back to it, and on smaller desktop windows or icon-only sidebars the sections appear as tabs at the top of Library so they are always one click away',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Switching to Mini Player and back no longer resets your open pages, and clicking the album or artist in Mini Player returns to the full window to show it',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Back and Escape now close things in the same order everywhere: quick search, then the queue, then lyrics or Now Playing panels, then the page. On phones, Back closes lyrics before the player, and menus left open in a tab close when you switch tabs',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The desktop lyrics view now closes when you navigate, press Escape or playback stops, instead of covering the next page',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Back buttons on Settings pages, albums, the changelog and other pages return to where you opened them from, and \u201cBack to Library\u201d on a missing album or playlist no longer leaves that page behind in the tab you came from',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        '16:9 tablets now use the full navigation rail with Library sections instead of the compact car-style rail',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Search only raises the keyboard when you tap Search again or press Ctrl+K; tapping the current tab again scrolls Home, Library, Search and Settings back to the top, and the selected tab shows a filled icon',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Swiping from the left edge goes back from detail pages',
        platforms: {ChangelogPlatform.ios},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        "Genre tags are no longer tracked: editing only an album's genre on your server no longer makes Navis re-sync that album, and leftover genre data is cleared from the device",
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Sync Settings now always shows when the next automatic check is due, in your local time, instead of Scheduling…, after a check that stopped at its safe sync limit or after a library repair',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The equalizer is now available on Windows, and Windows playback runs on a current mpv and FFmpeg instead of a 2023 build',
        platforms: {ChangelogPlatform.windows},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The update check no longer offers repository releases that are not Navis versions as updates',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Artist top tracks and ListenBrainz playlists on Home find their songs in large libraries more than twice as fast, with the same matches as before',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'After a server rebuilds its library, downloads from the rebuilt albums are linked to the new songs in the same sync, instead of only on the next full sync',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'After a server rebuilds its library, songs and artists it still has are no longer hidden until the next full sync when you had downloads from the rebuilt albums',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Very long queues stay light: songs you have played are released from the player after a while and come back when you go back to them, and jumping far ahead or back in a long queue loads only the songs around the one you picked (if it cannot load, the song that was playing continues)',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Shuffle is now handled by Navis on every platform: the Queue shows the order songs will really play in, the song shown as playing on desktop always matches what you hear, long shuffled queues start as quickly as unshuffled ones, and a shuffled queue survives restarts in the same order; turning shuffle off returns to the original order, including songs added meanwhile',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Songs from an artist queue that turn out to be unplayable only when the player reaches them now stay visible in the Queue as unavailable rows, instead of silently disappearing',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Seeking in a streamed song that had finished caching no longer empties the rest of the queue; playback continues from the cached file with every queued song kept',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Downloads interrupted by closing Navis now resume when you open it again, instead of waiting until you next use a download control',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A download interrupted by a crash, power loss or closing the app no longer leaves a half-written song under its real name in your Downloads folder; unfinished downloads use a temporary name that Navis removes on the next start, and the retried download keeps the normal file name',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Signing out and removing local data, or switching servers, no longer deletes music files from your own Downloads folder; only files Navis keeps in its private storage are removed',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Downloads kept in a folder reached through a link, junction or mapped drive are recognised on rescan and are no longer renamed or deleted at startup, and a Downloads folder shared between Windows and other systems keeps its matches',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'EQ import reads presets from Equalizer APO, REW, EasyEffects and AutoEQ GraphicEQ as well as ParametricEQ, FixedBandEQ and Navis files, whatever text encoding or decimal separator they use; the preview explains anything it could not reproduce, and errors name the line to fix',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Setup shows a clear message when ListenBrainz or Last.fm validation fails instead of a technical error, and Home dates, track counts and weekly playlist names follow your language',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Album and artist shelves and the You Might Like cover strip can be scrolled by dragging with the mouse',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Resizing the window or rotating your phone no longer interrupts a swipe in You Might Like or rebuilds the carousel on every frame',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The changelog now reads like an album page: each major release has its own cover, name and highlights, changes are grouped into New, Improved and Fixed tabs, long fix lists fold away, and earlier releases are listed below (beside it on desktop). After an update, Home shows a compact “Check out” row with the release’s cover and highlights',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Shuffling or playing an artist with many remote albums no longer slows the app down: each newly loaded release joins the queue in one step, the Queue opens straight away while releases load, and long queues hand only the next few dozen songs to the player at a time, so starting, skipping and editing them stays instant',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Choosing a custom Downloads folder no longer freezes the app on Android: the folder is scanned in the background, your existing files are adopted as they are without being rewritten, and files with Arabic, Japanese, Chinese or accented names are now recognised',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Songs added, removed or reordered while a queue is still loading are no longer lost, and adding songs before the one that is playing no longer records it twice in play history or scrobbles it twice',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Reopening Navis on Android brings back your saved queue in Queue and Now Playing straight away, paused where you left it, instead of showing an empty queue until you press Play. If Navis starts offline or before you are signed in, the queue comes back as soon as it can play',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Queue edits made just before skipping are saved, songs later in a long queue stay queued while you are offline or signed out instead of disappearing, and artist tracks that fail to join the queue stay visible as unavailable',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Files adopted from a custom Downloads folder keep their names and folders after a restart, a finished download is kept even when its folder record cannot be written, typing on other tabs no longer sets a hidden Library filter, and Equalizer values accept a comma as the decimal separator',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Artist pages open faster on large libraries and stay smooth while their releases load',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Full-screen library setup and rebuilds now start fresh every time: after Cancel and sign out, signing in again no longer stays stuck on "Cancelling and signing out", signing in again after removing data sets the library up again, and a second Repair Library or cache reset in the same session actually runs instead of returning straight to Home. If signing out from setup fails, the screen offers Retry instead of staying on "Cancelling"',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Signing in again after an interrupted first library setup no longer leaves the full-screen setup retrying forever: Retry now rescans the whole library, so setup finishes, or opens Home with any albums the server reports incompletely continuing in the background',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Choosing a speed chip, preset or Reset now sweeps the speed and pitch rulers with haptic ticks every time; previously only the first choice animated with ticks',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'At speeds other than 1.00×, Bluetooth, car and headphone displays, the lock screen, notification and Android Auto now show real listening time, so a 3:00 song at 1.50× shows 2:00 and the elapsed time stays in step; seeking from them lands where you expect. Linux and Windows desktop media controls now follow speed changes made in the app',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Local search now finds Arabic, Japanese, Chinese and accented titles, artists and albums (for example "beyonce" finds Beyoncé), and searching only punctuation no longer shows unrelated songs. Offline and on-device search results appear in a fraction of the time on large libraries',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Large queues start instantly and finish loading in seconds: shuffling a big artist, playing thousands of liked or downloaded songs, or reopening the app with a long saved queue no longer stalls the queue, and a long saved queue is never discarded at startup',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Navis is lighter and smoother with big libraries: less CPU while music plays, lower memory while browsing albums and downloads, fewer database stalls during sync and queue changes, and lyrics, mini players and download progress update without redrawing the whole screen',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist Play and Shuffle start available tracks immediately while all releases, including remote and featured albums, fill the queue in the background; Add to Queue also fills progressively, and unavailable tracks remain visible',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'EQ now centers on an interactive graph with draggable bands, Q and preamp controls, precise inline input, grouped Undo, and live preview. Named drafts survive preset/mode changes and restarts, with explicit save/discard and protected Advanced work. Added a dedicated Equalizer on Android and Linux with Simple, 10-band and Advanced filters, live response, automatic headroom, exact local presets and import/export; other audio backends show their availability limits',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The Equalizer page is easier to read and edit on phones, tablets and desktops: the selected band has its own shaded curve and numbered handle, dense profiles stay legible, a band strip reaches every filter, and frequency, gain and Q each appear once with clear units, Fixed markers and exact entry. Dragging shows live values above your finger, the mouse wheel adjusts Q, preamp has a single control, draft status sits beside the preset name, and landscape phones place the controls beside the graph',
      ),
      ChangelogEntry(
        'Find headphone profiles in the offline AutoEQ catalogue, preview parametric or fixed-band imports, and keep original source settings with saved presets',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Replaced the experimental EQ and loudness booster; existing experimental settings reset to disabled and flat with a one-time notice, while named presets survive Playback Settings reset',
      ),
      ChangelogEntry(
        'Fixed oversized mobile song rows in Liked, albums and playlists; duration stays with track details and Download and More remain beside the track when space allows',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Playback speed now uses readable multipliers such as 1.00×, with smooth rulers, precise 0.01 steps, exact decimal entry, 0.10 speed buttons and clear supported limits in Playback Settings and Now Playing',
      ),
      ChangelogEntry(
        'Added independent pitch control on Android and desktop media-kit playback; pitch remains unavailable with the default Apple playback backend',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Added Pitch Lock for natural, record-player-style pitch changes as speed changes; turning it off keeps the exact current pitch, and existing precise settings and presets retain their sound until edited',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Save, update, rename and delete local speed and pitch presets, including their pitch lock mode, from Playback Settings or Now Playing; the built-in Normal preset restores 1.00× speed, zero pitch and an unlocked pitch control',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Speed and pitch adjustments stay active across queue changes, playback recovery, crossfades and app restarts, with limits and feedback based on what the active audio backend supports',
      ),
      ChangelogEntry(
        'Speed & Pitch and the Equalizer are one tap away in the player: Equalizer sits beside Instant Mix and a Speed button beside Repeat shows the current speed, such as 1.25×. Each opens a compact panel with its title, summary and main action always in view, as a sheet on phones or a popover pointing at the button on desktop; press the button again to close it',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The Speed & Pitch panel is quicker to use: one-tap speeds from 0.5× to 2×, a compact preset dropdown with a menu to save, update, rename or delete presets, hold-to-repeat − and + buttons, haptic ticks on every ruler line as you drag (stronger at each 0.10 and at 1.00×), supported ranges shown only at a limit, and pitch controls hidden where the audio backend cannot change pitch',
      ),
      ChangelogEntry(
        'Ctrl+. and Ctrl+, (Cmd on macOS) change playback speed by 0.10× and Ctrl+0 resets it, with a brief confirmation; all three can be reassigned in Desktop Shortcuts',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The compact desktop Mini Player menu now shows whether Shuffle and Repeat are on and adds Speed & Pitch and Equalizer',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A mini Equalizer in the player lets you turn EQ on or off, see a larger response graph and pick any of your presets or imported headphone profiles from a dropdown (choosing one turns EQ on), with Open Equalizer for detailed editing',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The Now Playing settings sheet is taller and draggable, with a Sound section holding Speed & Pitch and the mini Equalizer, and it closes before Speed & Pitch opens instead of stacking two sheets',
      ),
      ChangelogEntry(
        'Leaving the Equalizer page returns you to where you opened it, re-opening Now Playing or the Mini Player; on desktop its back arrow no longer always jumps to Settings',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The full-screen player keeps Play centred with the Equalizer and Speed buttons, including on narrow phones, and the Speed & Pitch and Equalizer sheets now sit above Android navigation buttons and gesture bars',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Desktop albums open and close with a fast fade that respects reduced motion, and the Liked Albums Next arrow keeps its accessible label without hover text',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
      ),
      ChangelogEntry(
        'Album and artist grids fit more columns on wide screens without oversized artwork; choose Auto, Small, Medium or Large artwork in Appearance, and album pages load enough items to fill the available view',
      ),
      ChangelogEntry(
        'Liked artists and albums now use compact horizontal previews with See all, bringing liked songs closer to the top; Home Recently Liked previews also adapt to the available width',
      ),
      ChangelogEntry(
        'Downloaded-only liked previews now filter the complete collection before choosing visible items, so eligible downloads beyond the old six-item preview are no longer missed',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Song rows show artist, album and duration columns when space permits, with aligned headings and a # track-number heading in full collections; repeated playlist tracks keep their individual actions',
      ),
      ChangelogEntry(
        'You Might Like stays compact on desktop; automatic recommendation cycling on touch devices is now optional, disabled by default, and pauses during interaction or when the page is inactive',
      ),
      ChangelogEntry(
        'The desktop player keeps elapsed and total playback times visible in small windows and with enlarged text, including a time preview while seeking',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
      ),
      ChangelogEntry(
        'Radio stations now use compact cards that adapt to the available width instead of stretching across wide windows',
      ),
      ChangelogEntry(
        'Desktop player action tooltips no longer corrupt accessibility state or flood logs with repeated Flutter semantics assertions while browsing',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Check for updates on mobile data now reaches its bounded newest-album check even when an automatic index probe is pending',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Repair Library now finishes large confirmed changes when unavailable songs need review, while preserving earlier review decisions',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Repair Library and full syncs recover after repeated server rescans once a stable scan is observed, instead of remaining deferred indefinitely',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Automatic checks widen their discovery window when the library is far behind the server and schedule a full reconciliation when the backlog persists',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The library screen shows a backlog notice while album details are still loading after a sync, and pending task counts now update live instead of only after a run finishes',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Most Played Tracks now orders plays with the same count deterministically by how recently a song was played, so the section stops shuffling between refreshes',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Liked content and playlists now share one freshness clock with the rest of sync, so a completed sync can no longer leave favorites stale behind a hidden timestamp',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Albums and artists whose server IDs change after a rescan now relink automatically from stable MusicBrainz identifiers or their songs, keeping favorites and ratings; unclear cases join the Unavailable Items review list',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Relinking an item manually now shows a preview of the old and new metadata plus everything that carries over, and re-checks the selection before applying it',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Unavailable Items entries show why they need review (missing, ambiguous, or conflicting evidence) and whether they are songs, albums, or artists',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'A single failed media fetch no longer hides a favorite from shuffle or Play All; only validated catalog evidence removes items from bulk selection, and offline copies always stay playable',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Corrupt cached artwork is evicted and refetched once; missing covers trigger a targeted metadata refresh, including HTTP 200 error pages, and error documents are never cached as artwork',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Navis now detects server library rescans and refreshes changed metadata automatically on the next check',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Upgrading schedules a one-time resumable library repair to apply the recovery changes to existing catalogs, while preserving downloads and respecting mobile-data consent',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Songs whose server IDs change after a rescan are relinked automatically when evidence is unambiguous; ambiguous cases stay in a new Unavailable Items review list instead of disappearing',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Recovered favorites keep their original like time and are restored to the server so other clients see them; missing-but-favorited items keep their likes and downloads',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Changed covers reload after library repairs without clearing unrelated artwork, and cached or downloaded images respect memory decode limits',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Rapid Next, Previous and queue selections track the latest requested position, and older playback work no longer overrides a later Pause command',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library sync preserves tracks and newer local edits when server responses are incomplete, and keeps external results out of the server catalog',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Remote favorites now appear in Liked with their metadata without adding external releases to your server library',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Likes and ratings sync through a durable retry queue, including album and artist favorites and offline rating changes',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Check for updates and Repair Library now refresh Likes and playlist headers even while music is playing, while scheduled sync remains conservative and unused genre metadata is no longer fetched or offered in Android Auto',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Check for updates now reports work completed within its safe sync limit and keeps the remaining library refresh queued',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Automatic checks discover new releases, refresh older track metadata in bounded batches, and resume interrupted sync work',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Full-screen setup and library repairs now open the safely rebuilt library when only incomplete server album details remain, then retry those albums during later syncs',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Playlist sync preserves repeated tracks and detects changed playlist contents even when the track count stays the same',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Android background sync correctly reads Wi-Fi metering when the app is closed',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Permanent downloads in Android custom folders now survive server removals and identity relinking instead of being mistaken for missing files',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Cancelling sync also cancels waiting repairs, while mixed local and remote album responses preserve their correct library membership',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Large library checks, repairs and album-detail loading now yield during metadata processing and avoid unnecessary database writes to keep browsing responsive',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Sync diagnostics retain bounded phase, retry and pending-work evidence across restarts to help explain incomplete checks and repairs',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The full-screen player now shows a visible loading indicator while a remote song starts',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Instant Radio now blends your likes, recent listening, and server recommendations, with playable local music when offline',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Server mix uses standard Subsonic recommendations with compatibility fallbacks, while Last.fm Same Vibes keeps partial matches and fills gaps from your server',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Mixes and Instant Radio preserve the existing queue when preparation fails, report actual track additions, and cancel stale refills when stopped or replaced',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Instant Radio respects Home Liked only and Downloaded only filters, with visible loading, fallback and retry feedback',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Android Auto Instant Radio now uses the same personal radio as Home',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Navis now ships its own typeface, Inter, so text looks the same on Android, iOS, Linux, Windows and macOS, with a consistent type scale for headings and steady, evenly spaced numbers in durations and counts',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Buttons, chips, cards, menus and text fields share one visual language: secondary buttons and filter chips use softer rounded outlines, cards sit flat on tinted surfaces, and text fields and dropdowns use the same rounded outline everywhere, including first-run setup. The phone search field is now a filled search bar with a search icon',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album, playlist, artist and Liked Songs actions follow one hierarchy on every screen: a filled Play, a tonal Shuffle and outlined secondary actions, with icon-sized versions on phones. Album headers now read like "2026 • 16 songs • 52 min", keep Like, Download, Rating and a single Filter button together, and show a badge when the track list is filtered. Section headings share one style across Home, Library, Search and artist pages',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album cards show a Play button on hover, song-row actions stay quiet until you point at or focus a row (liked and downloaded songs keep their icons), and album track lists no longer repeat the album name in every row. A failed library sync now shows a calm, dismissible notice instead of a bright red bar. Now Playing on phones shows dots under the details line so it is clear that tapping it reveals more, and the artist and album links are quieter',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Instant Mix now sits in the transport on phones as well as desktop, so Play stays centred between matching controls. Shuffle moved to the queue header because it reorders the queue, and the Queue button shows a small shuffle badge while shuffle is on',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Corner rounding, success colours and small text now come from shared design tokens, so panels, cards and confirmations look the same everywhere. Artist lists use flat, denser rows that match song lists',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Speed & Pitch rulers now glide to values picked with chips, presets, Reset or the − and + buttons, ticking as they pass each line like a swipe. The speed chips are 0.5× to 1.5× with 1× centred, the pitch toggle is now Pitch Lock ("Match pitch to speed."), and setting titles and buttons use consistent Title Case. Album headers show the artist on its own line with the year, song count and length beneath',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        "You Might Like on phones shows whole, uncropped square covers in a swipeable cover flow, with the title, artist, year, song count and why it was picked beneath, a Play button on the focused cover, and a soft wash of the cover's colours behind it. On desktop the track list gains the same reason line and Play and Shuffle buttons",
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Song tables on desktop now line up Artist, Album and Time exactly under their headings, and desktop pages use the full window width on wide displays',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'While Pitch Lock is on, the pitch control shows a link icon and keeps its values at full contrast instead of greying them out, without the inactive step buttons',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        "The You Might Like colour wash is now a smooth gradient drawn from each cover's colours, so it no longer looks pixelated on wide displays, and it blends between picks. In song lists, the Remote badge sits beside the title instead of on its own line, so remote songs line up with the rest",
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The You Might Like track lists on desktop are more compact, and unmatched weekly-playlist tracks show a short "Not on server" or "Unclear match" label beside the title (with the full explanation on hover) instead of an extra line',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Missing album artwork now shows a softly shaded tile with an icon sized to the cover, so grids, headers and the Mini Player no longer look broken where art is absent',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        "On wide Home layouts the You Might Like arrows sit beside the cover strip instead of covering the track list's menus",
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Common playback speeds stay on one row in the Speed & Pitch popover and phone sheet',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Artist album counts read "1 album", the Liked Artists heading and album Rate label are fully localizable, the search clear button is labelled Clear search, and first-run setup text can now be translated',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.3.1',
    released: '2026-08-26',
    entries: [
      ChangelogEntry(
        "Recently Added now follows your server's complete newest-feed order through manual refreshes and library rebuilds, never the time Navis synced an album",
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Opening a remote release now preserves its remote status and artist relationship even when the detail response is incomplete or inconsistent, keeps its tracks visible, and keeps it out of Home and Albums until it is on your server',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'This update performs a one-time full library resync on your next unmetered connection, preserving downloads while applying the corrected order across your catalog',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.3.0',
    released: '2026-08-26',
    highlights: [
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.setup,
        title: 'First-run setup',
        body: 'Pick appearance, playback, downloads and scrobbling up front',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.sync,
        title: 'Repair or rebuild',
        body: 'Fix the library without losing anything, or start fresh',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.library,
        title: 'Remote releases',
        body: 'Artist pages show every release, clearly labelled',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.audio,
        title: 'Vorbis streaming',
        body: 'Transcode to Vorbis alongside MP3, AAC and Opus',
      ),
    ],
    entries: [
      ChangelogEntry(
        'Now Playing shows a compact transcode indicator beside the active audio quality instead of a text prefix',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Streaming quality settings can now request Vorbis transcoding alongside MP3, AAC, and Opus',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'After a required library rebuild, first-time setup now prepares the first visible Home artwork so Home feels ready when you arrive',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Sync Settings now separates non-destructive Repair Library from Reset caches & rebuild library, clearly showing what each action keeps or removes',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library sync now keeps a redacted, restart-safe history of checks, repairs, and recovery outcomes',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Navis now offers a full-screen first-run customization flow for appearance, playback, downloads, queues, and optional ListenBrainz or Last.fm setup',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Album and liked-song queueing are now enabled by default',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist pages now load missing releases from your server and remote catalogues, while album tracks load when you open each release',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Remote releases are now clearly labelled, load their tracks with progress feedback, and stay out of your main Albums library',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Existing installations now automatically renew their library cache and rebuild before first-run setup, while keeping downloaded music',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Album titles remain readable on light artwork, and remote playback now shows its loading state consistently in the full-screen player',
        type: ChangelogEntryType.fix,
      ),
    ],
    specialThanks: ['To AJDxB for giving me the on-boarding page idea.'],
  ),
  ChangelogVersion(
    version: '1.2.10',
    released: '2026-08-25',
    entries: [
      ChangelogEntry(
        'Manual library refresh now always runs catalog discovery instead of being mistaken for a queued album-detail update',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Remote playback now retries safely at the current position before advancing, so failed seeks, interruptions, and queue loading do not restart songs unexpectedly',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry('AJ owes me livers in a cooler.'),
      ChangelogEntry(
        'Updated Navis to the current Flutter dependency release train across its supported platforms',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Linux desktop development builds now install a resolvable application launcher',
        platforms: {ChangelogPlatform.linux},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Updated the cross-platform development, diagnostics, and release workflow documentation',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.9',
    released: '2026-08-23',
    entries: [
      ChangelogEntry(
        'Existing downloads now reconcile faster, import clear matches automatically, and offer a cover-art review screen for files needing a manual match',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Titles, labels, menus, and empty states now use consistent title case throughout the app',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library and Settings now leave a little more breathing room at the top on portrait phones',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.8',
    released: '2026-08-21',
    entries: [
      ChangelogEntry(
        'Android custom download folders now work through the system folder picker, with safe import, offline playback, rescans, and preservation of unrelated files',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.7',
    released: '2026-08-21',
    entries: [
      ChangelogEntry(
        'Navis can now safely import existing permanent downloads from a custom folder, preserving files it cannot identify and remembering imported tracks for future installs',
        type: ChangelogEntryType.newFeature,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.6',
    released: '2026-08-21',
    entries: [
      ChangelogEntry(
        'First-time setup, Repair Library, and library cache rebuilds now use a dedicated full-screen progress experience and open Home only after the rebuilt catalog is ready',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Resetting or repairing the library keeps downloaded music and provides retry, mobile-data, and sign-out recovery options when rebuilding cannot finish',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Manual library refresh now reliably resumes its new-album discovery after reconnecting',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Tapping a liked track on Home now follows the same full liked-queue preference as the Library',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Desktop View now saves its size before the app closes',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Desktop Home song rows now offer direct actions instead of misleading navigation arrows',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop song lists now share responsive Like, Download, and More controls, while remote-only songs remain read-only',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album, artist, and playlist playback now keeps matched remote songs in the requested queue',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library and Settings remove redundant page titles on portrait phones while keeping their context visible',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Sync Settings now clearly distinguishes foreground checks from Android background scheduling',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Older installations now refresh their library cache and rebuild the library once while keeping downloaded music',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.5',
    released: '2026-08-17',
    entries: [
      ChangelogEntry(
        'Playback startup now offers cache reset and sign-out recovery controls instead of trapping you on a loading screen',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Now Playing transport changes are smoother on mobile, with calmer automatic advances and clearer restart and queue-edge feedback',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Fixed Windows media controls so system playback, seeking, shuffle, and repeat reliably follow Navis playback',
        platforms: {ChangelogPlatform.windows},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed desktop More and right-click menus failing to open until after navigation',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed Android Auto opening from a cold phone start and made media browse refreshes reliable',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Desktop Lyrics now keeps the current track visible',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist Top Tracks now has an artwork-led playlist detail view',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Home playlist song controls now have a clearer More label',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Liked song controls now use clearer, correctly anchored More menus',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Match Flow song controls now clearly label the remove action',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Search now clearly labels its query-clear control',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Sync Settings now presents desktop status in a clearer, safer summary',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Home recommendation actions now have clearer labels',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Recovery screens now remain usable with large text on small displays',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist view controls now clearly describe grid and list changes',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Weekly playlist recovery states are now ready for translation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library filtering and Playback headings are now ready for translation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist Top Tracks controls now have a clearer More label',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Add to Playlist controls now have a clearer close label',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Sign-in password controls now have clearer Show and Hide labels',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Queue controls now have a clearer close label',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Fullscreen artwork controls now have clearer close labels',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Phone Play and Pause controls now have clearer long-press labels',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Download failure notifications no longer expose internal track IDs',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library Sync notifications now provide safe recovery guidance',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album navigation and actions now have clearer long-press labels on phones',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Now Playing Like feedback now respects reduced-motion preferences',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Match Flow recovery notices are now ready for translation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Update download failures now provide clear recovery without technical details',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Queue loading errors now explain how to recover without technical details',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library filters and sorting now remain readable with large system text',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Missing queue tracks now explain what happened without internal IDs',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Sync status messages now use clearer resume labels',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The Android exit prompt is now ready for translation',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Battery and playback prompt labels are now ready for translation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Compact desktop album pages now keep tracks visible alongside album actions',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Weekly playlist availability and playback actions are now ready for translation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist Top Tracks now keeps the artist name visible when no tracks are available',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop quick-search and Home action labels are now ready for translation',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Playlist Detail now uses a full-width workspace header',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop About now uses a responsive overview for usage, links, and updates',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Privacy information now uses a clearer responsive desktop reading layout',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Match Flow now uses the full desktop workspace with New Flow in the header',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Appearance settings now use a focused workspace with a direct return to Settings',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Keyboard Shortcuts now uses a focused workspace with a direct return to Settings',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Window settings now use a focused workspace with a direct return to Settings',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Cache Settings now keeps storage controls focused with a direct return to Settings',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Configuration actions now stay reachable at larger system text sizes',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Configuration controls, validation feedback, and secret-field tooltips are now ready for translation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Configuration now keeps independent external services side by side on wide windows',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist pages now keep their header, actions, and album layout visible while details first load',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist pages now keep their identity, album count, and More action stable while details refresh',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Older partial library migrations no longer prevent Android playback startup',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Error messages now stay visible until dismissed and keep their Dismiss action clear',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Radio filters now explain when no stations match and offer Show all stations',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist actions now offer Play, Shuffle, Add to Queue, and Like from More, long-press, or desktop right-click',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist Top Tracks More now uses the same focused desktop menu as right-click',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album-track More and right-click actions now use one focused desktop menu',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Downloaded-track menus now separate the destructive Remove Download action',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Download Quality now uses a focused dialog on desktop while keeping the mobile sheet',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Add to playlist now uses a focused dialog on desktop while keeping the mobile sheet',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop playlist ownership actions now open a focused anchored menu from More or right-click',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Weekly playlist track actions now use the same anchored menu from the desktop More button and right-click',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Offline mode now uses a calmer status treatment while Navis retries in the background',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library now opens Appearance settings directly when all library pages are disabled',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Sync Settings now uses a continuous workspace with a clear return to Settings',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Configuration now keeps connection and external service settings in one clearer workspace',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Playback settings now has a clear return to Settings and a more focused reading width',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop About now has a direct return to Settings while keeping its app and data overview focused',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Downloads search now lets you restore the full Queue or Downloaded list directly from an empty result',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Weekly playlists now keep their track layout visible while loading and offer clearer recovery when unavailable',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop weekly playlists keep their Back button without repeating the page title',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Now Playing artwork tint now changes more quickly and respects reduced-motion preferences',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Search now clearly distinguishes no matches from a recoverable loading failure',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Fullscreen artwork now keeps its preview visible until the full-resolution, zoom-ready image is ready',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Album artwork no longer flashes when the opening or return animation settles',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'On phones, album details now fade in as a complete page without artwork motion',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Navigation and album artwork return transitions now respect your system reduced-motion preference',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Home carousels now stop auto-advancing and switch instantly when reduced motion is enabled',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The selected mobile navigation destination now stays labeled for clearer orientation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Compact landscape navigation now has accessible destination names and hover labels',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Status messages now announce themselves to assistive technology',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Search now uses an integrated command strip and continuous results workspace',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Library is now a continuous workspace, and collapsed navigation stays available as an icon rail',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Home now uses a calmer continuous desktop workspace while keeping album cards easy to scan',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Downloads now keeps its Back action, tabs, and search together in one compact workspace strip',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop Settings now uses a focused preference list with clearer group hierarchy',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Settings labels are now ready for localization across desktop and mobile',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Status messages now respect your system reduced-motion preference',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The expandable player now respects your system reduced-motion preference',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The queue now respects your system reduced-motion preference',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Like feedback now respects your system reduced-motion preference',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Fullscreen artwork now respects your system reduced-motion preference',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Now Playing metadata changes now respect your system reduced-motion preference',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Wide Now Playing panels now respect your system reduced-motion preference',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Song action menus now group playback controls and clearly separate download removal',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album refresh and radio loading errors now give clear recovery guidance',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Playback Settings and Match Flow errors now offer clear retry guidance',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album action menus now clearly separate download removal',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Playlist track actions now use the same compact desktop menu for right-click and More, while phone keeps its touch sheet',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Long mobile album titles now size down when they can fit cleanly',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album card titles and artists now fade in smoothly when returning from an album page',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Album artwork now opens with a steadier transition from Home, Library, Search, Artist, and Genre views',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Check for updates on mobile data now performs a bounded recent-album discovery, so new and changed albums can be found without downloading the full song index',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Recently Added now preserves known server album dates through full-library syncs, keeping its order stable without a cache reset',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library sync reliability has been improved.',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library sync now has stronger regression coverage for bounded mobile discovery and catalog-promotion date preservation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Android background-sync reliability work now has a documented closure plan for truthful scheduling, worker failures, live network policy, and device certification',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.4',
    released: '2026-08-13',
    entries: [
      ChangelogEntry(
        'Check for updates on mobile data now safely finds recent changed albums instead of stopping at an unchanged server cursor',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library Recently Added order now stays stable after a full sync when a server omits an album creation date',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Android can now recover eligible automatic library checks through the system scheduler after the app process exits, with Sync Settings showing the requested cadence and safe outcome',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Check for updates now always looks for recent new albums, even when a server reports no artist-library change',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Check for updates now scans a wider recent-album window, so new albums beyond the first server page are discovered',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'A Check for updates started offline now resumes its full new-album discovery after reconnecting instead of stopping at an unchanged server cursor',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library sync now honors the configured automatic interval instead of repeatedly forcing pending verification work every two minutes',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Automatic library checks now keep their next scheduled time across app restarts, so reopening Navis does not restart the sync interval',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Opening Liked now stays offline-first and no longer starts a background library synchronization',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Repair Library now uses the standard full-library song index and safely falls back to album details instead of resuming a legacy wildcard search',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Repair Library now clearly shows when a large server-side deletion needs your confirmation before changing the local library',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'You can now discard a pending Repair Library candidate without changing your current offline library',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Repair Library now completes song collection before evaluating server-missing tracks, preventing a false large-deletion warning on an existing library',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Liked music now stays visible after one incomplete server response; Navis waits for a second confirmed absence before removing a like locally',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Opening Navis no longer restarts a paused Repair Library operation; repairs resume only when you request them',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry('Already missing 1.2.3'),
      ChangelogEntry(
        'Returning to Navis no longer submits duplicate automatic sync checks for the same lifecycle event',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Sync Settings now shows when automatic catalog work is waiting for a retry cooldown after a failed sync',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'A partial server artist response can no longer remove an existing offline album during an incremental sync',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Sync Settings now shows the latest safe library removal and its aggregate counts, even after later no-op checks',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.3',
    released: '2026-08-11',
    entries: [
      ChangelogEntry('Loving you is as easy as 123'),
      ChangelogEntry(
        'Repeat repairs of very large libraries now reuse verified unchanged album tracks when a server caps its bulk song index, avoiding a long late album-by-album wait',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library recovery controls now clearly distinguish safe metadata repair from a cache reset that keeps downloaded music',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Repair Library now shows progress immediately and keeps its final album fallback faster while music is playing',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Large-library scans now continue correctly when a compatible server returns shorter catalog pages than requested',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library repair now distinguishes song-index scanning from the remaining album-detail fallback and shows a live indexed-song count',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.2',
    entries: [
      ChangelogEntry(
        'Home now keeps library-sync status on the Navis logo, while Library provides the detailed progress and recovery controls',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Startup sync now waits for its signed-in server connection to become ready instead of briefly showing a false metadata-sync failure',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Refreshing a large library now brings in newly added albums immediately instead of waiting for a long artist verification cycle',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Subsonic connections now identify Navis to work reliably with strict reverse proxies',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.1',
    released: '2026-08-11',
    entries: [
      ChangelogEntry(
        'Library sync is now more reliable: background, manual, and repair requests share one coordinated operation so progress and failures stay accurate instead of briefly disappearing',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Missing rolling-cache files are now detected and removed immediately before playback safely falls back to streaming, without requiring a manual library repair',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'New connections stay on Home while the library is syncing, with persistent progress and retryable failure feedback',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Repair Library and full sync now coordinate safely with startup work for a more dependable recovery experience',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.2.0',
    released: '2026-08-10',
    highlights: [
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.desktop,
        title: 'Desktop View',
        body: 'A consistent workspace down to 800×600',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.player,
        title: 'Mini Player',
        body: 'Playback and volume in a compact window',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.sync,
        title: 'Guided first sync',
        body: 'Clear progress, offline retry and mobile-data consent',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.queue,
        title: 'Now playing everywhere',
        body: 'The current song is highlighted in every list',
      ),
    ],
    entries: [
      ChangelogEntry(
        'New connections now open Home immediately while the initial library sync continues in the background with visible progress and retryable failures; failed automatic syncs remain visible until a meaningful retry result replaces them',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'First-time server connections now show a cancellable initial library setup with clear progress, offline retry, and mobile-data consent',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Signing back into the same server account now safely reuses its committed local library, while switching server or account requires confirmation before local data is replaced',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Signing out now reliably stops playback and radio, clears queues and pending server work, and waits for active syncs and downloads to stop',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Playback startup now keeps loading and automatically retries transient audio initialization failures',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Mini Player now opens at a balanced 720×405, returns to that size after mode prompts, keeps volume neatly beneath its controls, and shows both resize choices in short windows',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Mini Player controls are now compact transparent right-edge buttons with icon-only hover feedback and quick panel-aware fades; they stay clear of track details and hide for Queue, Lyrics, and other embedded panels. Queue now closes with a matching smooth reverse transition, and Linux Wayland clearly explains when its compositor cannot provide always-on-top',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Navis now always starts in Desktop View and restores your last Desktop window size, even if it was closed while Mini Player was active',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Favorite, Lyrics, Queue, Mini Player, and volume now stay directly visible across every supported Desktop View size',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Desktop and Mini Player layouts now stay balanced at unusual aspect ratios, with centered compact metadata and a firm 560×360 Mini Player minimum',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Desktop now stays in a consistent workspace down to 800×600, with its volume-ready bottom player always present and no phone-layout fallbacks',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The new same-window Mini Player keeps playback, volume, pinning, and a quick return to Desktop View available in compact windows',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'The current or loading song is now highlighted consistently across library, Home, search, downloads, artist, playlist, and queue views without shifting queue track numbers',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop clients now reopen at your previous Navis volume, including mute, and Unmute restores the last audible level',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Search now keeps the best matches first while preferring music already on your server, and remote results use clearer context-aware Remote labels',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Remote labels now appear consistently in weekly recommendations, Home song lists, liked songs, artist top tracks, Match Flow, queues, and downloads without changing row alignment',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Remote label tooltips no longer flood desktop logs or destabilize accessibility when repeatedly shown and hidden',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The update summary now keeps every change readable when it appears over an active player view',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library repairs now fall back to the server artist index when its separate artist-list endpoint is unavailable, so compatible servers can resume safely',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Large Library Repairs now keep a fast, bounded concurrent album fallback when a server search result window cannot return every song at once',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library Repairs now continue through server-capped song-search pages instead of needlessly falling back to slow album-by-album downloads',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Manual library refresh now includes liked music, playlist headers, and genres alongside catalog updates',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Manual library refresh now resumes queued catalog work while music is playing instead of deferring the refresh behind it',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library song hydration progress now advances only after song data is safely written, while catalog discovery uses an activity indicator instead of a misleading percentage',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library setup now waits for an already-running sync instead of briefly reporting a false failure, and completed syncs keep you on the page you are viewing',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'When a viewed album, artist, or playlist is confirmed removed, its page now stays open with a Back to Library action instead of navigating you away',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Release validation now exercises live app-owned screenshots, responsive desktop states, playback indicators, volume restoration, and authentication lifecycle in isolated profiles',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Navis now uses a refreshed, precisely centred logo and background-free circular platform icons',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.1.1',
    released: '2026-08-05',
    entries: [
      ChangelogEntry(
        'Seeking on desktop no longer hangs while a track is still caching; playback stays on a seekable stream while the rolling cache fills in the background',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Seeking back into already-heard audio on desktop is smoother and no longer forces a full stream rebuild',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.1.0',
    released: '2026-08-05',
    entries: [
      ChangelogEntry(
        'Background library sync stays on unmetered networks by default, with updates-available notices and one-time mobile-data sync when you need it',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library sync is adaptive and resumable: low-data checks, targeted updates, safer full repairs that apply only real changes, and better liked and playlist reconciliation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop playback is more responsive; streamed tracks now fill the rolling cache on Linux, Windows, and macOS',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Fixed interrupted library repairs, playback startup glitches, Home refreshes during sync, and unstable seek or duration updates',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.15',
    released: '2026-07-30',
    entries: [
      ChangelogEntry(
        'Metadata sync now keeps individual artist and album failures pending, retries only unfinished items, and preserves the server cursor until verification completes',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Previous-track restarts and end-of-queue Next presses now use distinct replay and boundary feedback instead of looking like a track change',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Android Auto now opens with Liked, Recent, Playlists, and Library, with reliable search, queue order, resume, downloads, and genre browsing',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.14',
    released: '2026-07-26',
    entries: [
      ChangelogEntry(
        'Clearing the final queue item now closes the fullscreen player smoothly and leaves phone Back navigation responsive immediately',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Syncing while a cached remote song is playing now transfers its verified server identity without interrupting playback or invalidating the active cache file',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library update checks now verify 48 artists per pass and continue quietly, while preserving older unchecked artists when newer server changes arrive',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.13',
    released: '2026-07-26',
    entries: [
      ChangelogEntry(
        'Library refreshes now use the server sync cursor, verify newest albums, and continue large updates in bounded batches instead of requiring Force Full Sync',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Cached remote songs now move to their verified server identity when an exact match becomes available, preventing duplicate local entries without risky fuzzy matching',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Sync Settings now includes Check for updates and reports whether metadata is current, still being verified, or needs repair',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Previous track now reliably restarts the current song when there is no earlier queue item, including fullscreen artwork swipes and system media controls',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Instant Mix and Same Vibes now start from a fresh queue rooted at the current song, then keep recommendations appending at the bottom',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Adding songs near the end of playback no longer leaves the player paused or stuck at the seek position when advancing to the next track',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Opening the queue during active playback no longer triggers a provider rebuild error',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Queued remote tracks now recover from stream stalls by falling back to direct playback or skipping the failed track instead of staying stuck',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Downloaded songs now pre-cache standard-size cover art so offline album and track artwork is available more reliably',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The offline server banner now switches to a quiet offline mode after repeated retry failures while continuing background checks',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'The update changelog dialog now labels bug-fix-only releases clearly and always links to the full changelog in About',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Refreshed core networking, connectivity, caching, and notification components and simplified Linux desktop media integration',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.10',
    released: '2026-07-12',
    entries: [
      ChangelogEntry(
        'Search category filters now show only matching results, so Songs no longer includes albums or artists when cached and server results are mixed',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'LRCLIB lyrics now prewarm first when songs play or enter the queue, with server lyrics used as fallback when LRCLIB has no match',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.9',
    released: '2026-07-07',
    entries: [
      ChangelogEntry(
        'Artist pages now include a virtual "This is" playlist powered by up to 50 Last.fm top tracks, with unmatched tracks kept visible for search',
        type: ChangelogEntryType.newFeature,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.8',
    released: '2026-06-30',
    entries: [
      ChangelogEntry(
        'Android stable releases now clean stale build outputs and verify APK contents before publishing so self-updates install the current app code',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Retired Listen Together and Voyage configuration strings are blocked from active Android release artifacts',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Artist Top Tracks with Album Queue keeps the ranked resolved queue and starts playback from the tapped track',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.7',
    released: '2026-06-30',
    entries: [
      ChangelogEntry(
        'Released a fresh stable version so older 1.0.6 installs detect the Listen Together retirement update correctly',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Artist Top Tracks with Album Queue now show the full ranked queue immediately on Android while playback finishes preparing in the background',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Retired Listen Together and Voyage settings are cleared during migration, including stored custom Voyage servers',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.6',
    released: '2026-06-30',
    entries: [
      ChangelogEntry(
        'Artist Top Tracks now honor Album Queue by queueing the resolved ranked top tracks and starting at the tapped song',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Now Playing and queue metadata stay on the tapped song while album-style queues finish filling in the background',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed album art loading stalling after a few covers when cached or missing artwork responses were not fully drained',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Listen Together is retired for now: Voyage backend sync has been removed and visible app entry points are hidden until the feature is redesigned',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.5',
    released: '2026-06-28',
    entries: [
      ChangelogEntry(
        'Re-introduced smart in-app updates: sideloaded Android builds can self-update, Google Play installs are redirected to the Play Store, and desktop keeps the existing updater',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Update checks now respect the auto-check setting, throttle background update checks to once every 24 hours, and record update download usage in data-usage stats',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library metadata sync tolerates missing albums and transient per-album failures instead of failing the entire scan, and automatically retries after a failed sync',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Automatic library sync now avoids daily full-library rescans, bounds noisy server index fanout, and refreshes starred/genre/playlist metadata less often to reduce background data usage',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Instant Mix now honors the legacy Subsonic instant-mix setting in Playback Settings instead of routing to Same Vibes, and active mix sessions reconcile when you switch between modes',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Listen Together now validates stored sessions on app launch — valid rooms auto-resume without a prompt, and expired or invalid sessions are cleared silently instead of showing a stale resume dialog',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Listen Together upgrades to Voyage voyage-sync.v4alpha1 for tighter multi-device sync — connection.ready handshake, explicit command frames, member status updates, and playback phase tracking',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Listen Together accepts Voyage voyage-sync.v4alpha1 and the legacy sync.v4alpha1 protocol alias during server rollout',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Voyage connection errors in Configuration now show the expected and supported protocol versions when Listen Together cannot negotiate a compatible server',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Instant Mix uses the server instant-mix endpoint for 50-track batches again, Same Vibes keeps its 5-track Last.fm fills, and both modes recover instead of staying stuck loading',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Library resync and playlist refresh now trigger ListenBrainz weekly playlist discovery and rematching, including on fresh installs after token validation',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'ListenBrainz weekly playlists stay visible after matching completes, even when none of the recommendations match your server yet',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'ListenBrainz weekly playlist details now keep unavailable recommendations aligned with playable tracks and include a Match action to retry matching for one weekly playlist',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Same Vibes and Instant Mix no longer loop through repeated startup errors when only part of a recommendation batch can be queued',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Remote search3 tracks start playing more reliably after tap, including when re-selected from the library or during Listen Together queue changes',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.4',
    released: '2026-06-22',
    entries: [
      ChangelogEntry(
        'You Might Like can now include your ListenBrainz weekly recommendations, and song likes sync to ListenBrainz recording feedback when connected',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Weekly Exploration and Weekly Jams now appear as read-only virtual playlists in the playlist library, with normal play, shuffle, queue, download, and song actions for matched server tracks',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'ListenBrainz weekly matching now checks cached local songs first, limits remote search concurrency, handles duplicate exact matches more accurately, and avoids unnecessary ambiguous results',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Desktop You Might Like panels now show complete scrollable song lists for albums and weekly recommendations instead of short previews',
        platforms: {
          ChangelogPlatform.macos,
          ChangelogPlatform.windows,
          ChangelogPlatform.linux,
        },
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library pages can now be reordered from Appearance settings, with per-page visibility controls including Albums across mobile tabs and desktop library navigation',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Weekly recommendation loading is smoother, with batched matching, database writes, and UI updates to reduce stalls while recommendations resolve',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Queued downloads now react when Wi-Fi-only settings or network type change, and compatible cached files are reused instead of downloaded again',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Rolling cache files can now be promoted to permanent downloads from the queue, stale missing-file cache records are cleaned up, and lower-quality cached files no longer block higher-quality download requests',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'The Previous control now restarts the current track when appropriate and only skips to the prior track near the start of playback',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Updated package dependencies including file picker, local notifications, and JSON annotations',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.3',
    released: '2026-06-15',
    entries: [
      ChangelogEntry(
        'Android releases are now prepared for Google Play, with Android self-updates removed, Play release tooling added, privacy information added, and release safety checks documented',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'External scrobbling now supports Last.fm and ListenBrainz alongside Subsonic/OpenSubsonic, with secure credential storage, validation, reconnect handling, and provider-aware offline retries (Last.fm scrobbling was later removed.)',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Listen Together now supports custom Voyage servers that can be added, edited, selected, and managed alongside bundled server defaults',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Voyage sync recovery is more robust, with protocol v2 support, clock-sync hardening, fewer duplicate queue seeks, and safer version negotiation',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Last.fm API key configuration has been restored in Server settings so builds can include a key while still allowing user-provided keys when needed',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Instant Mix and Same Vibes recommendations now insert after the current track so they keep your queue context instead of replacing what comes next',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Search can now prefer cached local results first, reducing network use and making repeat searches feel faster',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Mobile data usage is now tracked and reduced across artwork, sync, downloads, and playback flows, with clearer usage reporting in About',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Cached-first playback can now prefer downloaded or cached audio before remote streams when a local copy is available',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Navigation intents from album, artist, playlist, search, queue, and Now Playing actions are more stable across shell layouts and back-stack transitions',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Appearance settings, exact brand accent colors, icon rendering, and color picker behavior are more consistent across light and dark themes',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Android Auto browsing and real-car validation are more robust, with clearer media IDs, safer playback rules, diagnostic tooling, and dedicated test coverage',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Permanent downloads gained custom folders, readable artist/song paths, desktop folder actions, and safer cleanup of empty download directories',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Liked-tab play, shuffle, and queue-all actions include tracks from liked albums while deduplicating overlaps and respecting filters',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Listen Together rooms, Match Flow song chains, split artist releases, player polish, faster sync, and Android Auto reliability improvements from the 1.0 release are included',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Queue appends, cached-source seek recovery, Listen Together reconnects, room exits, and compact mini-player layout edge cases are more reliable',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.2',
    released: '2026-05-19',
    entries: [
      ChangelogEntry(
        'Custom download folders for permanent downloads — pick your own destination and Navis will move existing downloads there automatically',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Permanent downloads now use readable artist folders and song filenames instead of cache-style names, and existing downloads are migrated to match',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Downloaded-song actions now support desktop right-click and include a direct shortcut to open the containing download folder',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Removing downloads now cleans up empty artist folders without deleting your configured top-level download folder',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.1',
    released: '2026-05-19',
    entries: [
      ChangelogEntry(
        'Liked-tab play, shuffle, and queue-all actions now include tracks from liked albums, while deduplicating overlaps with individually liked songs and respecting current filters',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '1.0.0',
    released: '2026-05-19',
    entries: [
      // New
      ChangelogEntry(
        'Listen Together — host or join Voyage-backed synced rooms with shared queue control, live room status in the player bar, and collaborative or host-only room setups',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Experimental Match Flow — create song chains in Playback Settings so starting one track can automatically expand into follow-up songs',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Artist pages now split main releases from featured appearances for easier browsing',
        type: ChangelogEntryType.newFeature,
      ),
      // Improvements
      ChangelogEntry(
        'Now Playing, the mini player, and compact layouts are more polished, with richer metadata navigation and better desktop media integration',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library sync is faster and smarter — song pages load in parallel and tracks deleted from the server are reconciled locally',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Android Auto media browsing and projection support are more reliable, and cover art loading now prioritizes visible items for smoother scrolling',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.improvement,
      ),
      // Fixes
      ChangelogEntry(
        'Listen Together recovery is much more resilient — rejoin/resume, room exits, sync recovery, and listener seeking behave more reliably during disconnects',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Queue appends stay in order, cached-source seek recovery is more reliable, and compact wide mini-player layout glitches are fixed',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.9.9',
    released: '2026-04-18',
    entries: [
      ChangelogEntry(
        'Playback stays responsive while songs, radio streams, and queue changes are loading — stuck remote sources no longer trap the app until restart',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Player recovery is more resilient on Android — timed-out cached stream loads now fall back cleanly and background artwork/network tasks are isolated from playback control',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Lyrics lookup is now more consistent across remote and local playback — LRCLIB fallback can reuse the active track metadata even when the local source metadata path differs',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Recently played logging no longer crashes on duplicate history writes while tracks are switching quickly',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.9.8',
    released: '2026-04-12',
    entries: [
      // New
      ChangelogEntry(
        'User-configurable Last.fm API key — enter your own key in Settings > Configuration; no build flags required',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        "Android Auto: Search tab for finding music directly from your car's head unit",
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Android Auto: Instant Mix and Instant Radio controls added to the More tab, with an Instant Mix button in the player controls',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.newFeature,
      ),
      // Changes / improvements
      ChangelogEntry(
        'Settings page renamed from "Server" to "Configuration"',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Android Auto browse tree redesigned — Home, Recent, Playlists, and More tabs replace the previous flat layout; albums are shown at the root level',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Artist top tracks section is now hidden when none of the tracks are found in your library, rather than showing entries that cannot be played',
        type: ChangelogEntryType.improvement,
      ),
      // Fixes
      ChangelogEntry(
        'Scrobbling now records the correct listen time instead of the time the scrobble was submitted',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Artist top tracks no longer show or play songs from the wrong artists — improved matching prevents title collisions between tracks from different artists',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Android Auto album art now loads reliably — fixed a race condition that caused cover art to fail downloading',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Android Auto Instant Mix now correctly applies your album queue preference and shows accurate on/off state',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.9.7',
    released: '2026-04-10',
    entries: [
      // New
      ChangelogEntry(
        'New startup screen — the Navis logo appears centred with an animated ring that fills as the playback engine loads, then the logo flies up to its place on the home screen in a seamless transition',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Home screen quick controls redesigned — filter toggles (shuffle, favourites) sit on the left and action buttons (Instant Mix, Radio) sit on the right in a compact chip row below the Navis logo',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Album detail screen now lists all artists individually — each name is a tappable link that opens the corresponding artist page',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Full OpenSubsonic multi-artist support — albums tagged with multiple separate artists each get their own clickable chip; compound names like "Artist A & Artist B" are split into individual links even on standard Subsonic servers',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Library automatically performs a full resync on first launch after an app update so your library stays consistent with any data changes introduced by the new version',
        type: ChangelogEntryType.newFeature,
      ),
      // Fixed
      ChangelogEntry(
        "Album art on the home page's Recently Liked and Liked Tracks sections, and on the Liked page, now loads correctly — fixed a startup race condition that caused the cover art cache to crash before its database had finished opening",
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Cover art images no longer stop loading after a large amount of music is cached — fixed a background conflict that caused images to get permanently stuck until the app was restarted',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Android Auto home screen now shows album art behind the media controls',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed Android Auto home widget showing no controls or track info after playback started',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed audio downloads occasionally failing with a file-not-found error when the rolling cache was evicting files at the same time',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Artist names on the album detail screen no longer overflow — long or compound names wrap naturally across multiple lines',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Pressing play after the queue finishes now restarts playback from the beginning of the queue',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.9.6',
    released: '2026-04-08',
    entries: [
      // New
      ChangelogEntry(
        "Android Auto support — browse artists, albums, playlists, favourites, and podcasts directly from your car's head unit",
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Android Auto now playing screen adapts to car displays — large album art, oversized transport controls, and a seek bar sized for in-car interaction',
        platforms: {ChangelogPlatform.android},
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Added Album Queue setting in Playback Settings — when enabled, tapping a track in an album queues the full album and starts at that track',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Added Liked Queue sub-setting — when enabled alongside Album Queue, tapping a track on the Liked page queues all liked songs and starts at that track',
        type: ChangelogEntryType.newFeature,
      ),
      // Improved
      ChangelogEntry(
        'Redesigned login screen — new Material 3 card layout with app icon, password visibility toggle, and an insecure HTTP warning',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Login screen adapts to any screen size — portrait, landscape phone, wide tablet, and desktop each get a purpose-built layout',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Tapping a song now starts playback almost instantly — the app no longer waits for the full queue to load before you hear audio',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Tapping a different song while one is still loading now cancels the previous load and plays the new song immediately',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Library sync no longer blocks playback — large song batches are broken into smaller database writes so reads can interleave',
        type: ChangelogEntryType.improvement,
      ),
      // Fixed
      ChangelogEntry(
        'Login fields scroll up above the keyboard when tapped so the text you are typing is always visible',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Album, artist, and playlist screens stay fully interactive while a queue action is in progress',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Cached and offline songs now play immediately even while a library sync is running in the background',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.9.5',
    released: '2026-04-03',
    entries: [
      // New
      ChangelogEntry(
        'Added "Add to Queue" option in the downloaded track menu',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Artist detail screen now has Play and Shuffle buttons',
        type: ChangelogEntryType.newFeature,
      ),
      // Improved
      ChangelogEntry(
        'Download search is now shared — one search bar filters both Queue and Downloaded tabs',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        '"Re-Download" replaced with "Change Download Quality" — pick Original, 320, 192 or 128 kbps and see your current quality highlighted',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Album detail screen has a new scroll-driven header — cover art shrinks into the toolbar as you scroll, with a gradient overlay and album name animation',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Rating button now smoothly expands into a star-picker pill and collapses back with an animation',
        type: ChangelogEntryType.improvement,
      ),
      // Fixed
      ChangelogEntry(
        'Fixed search bar keeping keyboard active after pressing back',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Removed emojis from release notes for better cross-platform compatibility',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed cover art flash and hero animation glitches on album detail screen',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed back button closing the app when at the root of a navigation branch',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.9.4',
    released: '2026-04-02',
    entries: [
      // New
      ChangelogEntry(
        'Tapping a downloaded track in the Downloads page now plays it directly',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Download buttons now show "Remove Download" when a song is already saved offline',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Added search to the Downloads page — filter your queue and downloaded songs by title or artist',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        "Added What's New page in About settings showing what changed in the current version",
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        "App now shows a What's New summary on first launch after an update",
        type: ChangelogEntryType.newFeature,
      ),
      // Improved
      ChangelogEntry(
        'Improved radio station switching reliability and reduced lag when stopping radio',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Swiping to remove a queue item no longer accidentally dismisses the queue, and dismissing no longer triggers item removal',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Update notifications now display actual release notes instead of a generic link',
        type: ChangelogEntryType.improvement,
      ),
      // Fixed
      ChangelogEntry(
        'Fixed download button in the Now Playing settings panel not working',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed download action remaining visible while a song is already queued or downloading',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed songs being re-downloaded automatically after library sync without user request',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed album art flickering during navigation transitions',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed playback controls freezing when Instant Mix is active',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Fixed tooltip labels appearing on mobile after tapping icons',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.3.0',
    released: '2026-03-01',
    entries: [
      // New
      ChangelogEntry(
        'Added playback speed control in Now Playing and Playback Settings, with saved speed restored across sessions',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Added ReplayGain playback settings with track/album modes and pre-amp control for supported libraries',
        type: ChangelogEntryType.newFeature,
      ),
      // Improved
      ChangelogEntry(
        'Improved synced lyrics with full-screen live tracking, faster auto-scroll recovery, and tap-to-seek',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Added a playback warning when crossfade and gapless settings conflict',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.2.12',
    released: '2026-02-28',
    entries: [
      // Improved
      ChangelogEntry(
        'Hardened release pipeline with APK package/version/signature checks '
        'before publishing new assets',
        type: ChangelogEntryType.improvement,
      ),
      // Fixed
      ChangelogEntry(
        'Improved in-app update reliability by selecting only strictly newer '
        'release versions and deterministically preferring the matching APK '
        'asset for each tag',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Added APK pre-install validation for package/signature compatibility '
        'to prevent conflicting-package install attempts',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.2.11',
    released: '2026-02-28',
    entries: [
      // New
      ChangelogEntry(
        'Added full-screen album art viewer from album detail with smoother '
        'open/close transitions and pinch-to-zoom',
        type: ChangelogEntryType.newFeature,
      ),
      ChangelogEntry(
        'Added Appearance toggle for Dynamic Album Color to theme app accent '
        'colors from currently playing album art (off by default)',
        type: ChangelogEntryType.newFeature,
      ),
      // Fixed
      ChangelogEntry(
        'Fixed search/Now Playing navigation edge cases: closing queue no '
        'longer retriggers search, and expanding Now Playing no longer '
        'keeps the search keyboard active',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.2.10',
    released: '2026-02-27',
    entries: [
      // New
      ChangelogEntry(
        'Added configurable auto-sync interval (15m, 30m, 1h, 2h, 6h, 12h, '
        'or manual only) in Sync Settings',
        type: ChangelogEntryType.newFeature,
      ),
      // Improved
      ChangelogEntry(
        'Library now syncs automatically in the background on a periodic timer '
        'based on the chosen interval',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Sync staleness window is now driven by user settings instead of a '
        'hard-coded 1-hour window',
        type: ChangelogEntryType.improvement,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.2.9',
    released: '2026-02-27',
    entries: [
      // Improved
      ChangelogEntry(
        'Refreshing the home screen now rescans for app updates and APK '
        'availability',
        type: ChangelogEntryType.improvement,
      ),
      // Fixed
      ChangelogEntry(
        'Fixed version not being upgraded, causing an infinite update loop',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Release notes in the update dialog now render markdown formatting '
        'correctly (bold, headings, lists, etc.)',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
  ChangelogVersion(
    version: '0.2.8',
    released: '2026-02-27',
    entries: [
      // New
      ChangelogEntry(
        'Added version changelog dialog on first launch after update',
        type: ChangelogEntryType.newFeature,
      ),
      // Improved
      ChangelogEntry(
        'Added double-press-to-exit confirmation when on the Home screen',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Tapping the Home icon while already on Home now scrolls to the top',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Smoother Now Playing drag-to-dismiss gesture with better '
        'velocity and snap thresholds',
        type: ChangelogEntryType.improvement,
      ),
      ChangelogEntry(
        'Refined player expand/collapse animations for a more natural feel',
        type: ChangelogEntryType.improvement,
      ),
      // Fixed
      ChangelogEntry(
        'Fixed back button sometimes exiting the app instead of '
        'minimizing the Now Playing overlay',
        type: ChangelogEntryType.fix,
      ),
      ChangelogEntry(
        'Back button now consistently closes overlays before navigating',
        type: ChangelogEntryType.fix,
      ),
    ],
  ),
];
