import 'dart:math' as math;

import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/features/player/presentation/artist_links_line.dart';
import 'package:material_ui/material_ui.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_scope.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart';
import 'package:navis/src/features/player/presentation/now_playing_phone_layout.dart';

/// A single artist entry for [NowPlayingTitleBlock.artistLinks].
typedef NowPlayingArtistLink = ({String name, VoidCallback? onTap});

/// What the title block shows: radio prefers the live title, then the station
/// name; a song row beats the media item, which beats the "unknown" strings.
({String title, String artist, String album}) nowPlayingTrackText({
  required bool isRadio,
  RadioStationMetadata? radio,
  SongsTableData? song,
  MediaItem? mediaItem,
  required AppLocalizations l10n,
}) => (
  title: isRadio
      ? (radio?.nowPlayingTitle ?? radio?.stationName ?? l10n.radioTitle)
      : (song?.title ?? mediaItem?.title ?? l10n.nowPlayingUnknownTrack),
  artist: isRadio
      ? (radio?.nowPlayingArtist ?? radio?.stationName ?? '')
      : (song?.artistName ?? mediaItem?.artist ?? l10n.nowPlayingUnknownArtist),
  album: isRadio
      ? l10n.radioLive
      : (song?.albumName ?? mediaItem?.album ?? l10n.nowPlayingUnknownAlbum),
);

/// The title, artist and album block. Provider-free: the strings come in as
/// values and the navigation as callbacks.
class NowPlayingTitleBlock extends StatelessWidget {
  const new({
    super.key,
    required this.title,
    required this.artist,
    required this.album,
    this.compact = false,
    this.onTitleTap,
    this.onTitleLongPress,
    this.onArtistTap,
    this.onAlbumTap,
    this.onShowUpNext,
    this.artistLinks,
    this.songArtists,
    this.artistLines = 1,
    this.onSongArtistTap,
    this.onMoreArtists,
    this.isExternalSource = false,
    this.phone,
    this.startAligned = false,
    this.scriptAligned = false,
    this.plainTitle = false,
    this.showAlbum = true,
    this.radioFlow = false,
  });

  final String title;
  final String artist;
  final String album;
  final bool compact;
  final VoidCallback? onTitleTap;

  /// Holding the title (Modern: opens the track info). Announced to
  /// screen readers as a hint and a custom action; null changes nothing.
  final Future<void> Function()? onTitleLongPress;

  /// Used when the artist is a single entity (regular tracks, non-split radio).
  final VoidCallback? onArtistTap;
  final VoidCallback? onAlbumTap;

  /// Offered to screen readers as a "Show Up Next" action on the title node
  /// (the phone Up Next sheet has no pull for them); null changes nothing.
  final VoidCallback? onShowUpNext;

  /// When non-null, the artist row renders each entry as an individual
  /// tappable link separated by commas. Takes precedence over [onArtistTap].
  final List<NowPlayingArtistLink>? artistLinks;

  /// Every artist of a song that has more than one: each its own link on up
  /// to [artistLines] lines, then "+N" ([onMoreArtists]).
  final List<ArtistRef>? songArtists;
  final int artistLines;
  final void Function(ArtistRef artist)? onSongArtistTap;
  final VoidCallback? onMoreArtists;
  final bool isExternalSource;

  /// The portrait phone layout; its type steps replace [compact]'s and its
  /// short class folds the album into the artist line.
  final NowPlayingPhoneLayout? phone;

  /// Every line starts at the block's start edge (the desktop stage's lyrics
  /// mode, where the title shares the cover's left edge) instead of centring.
  final bool startAligned;

  /// With [startAligned]: each line starts at the edge of its own script
  /// (Latin left, Arabic or Hebrew right), whatever the app's locale. The
  /// phone's "Aligned" Title Align setting; the title and the artist line are
  /// separate lines, the folded "Artist · Album" one is a single line.
  final bool scriptAligned;

  /// The title keeps the plain text colour instead of the accent. A [phone]
  /// layout implies it (the boards draw the phone title white); a phone-style
  /// title without a [phone] layout sets this; tablet and desktop keep the
  /// accent.
  final bool plainTitle;

  /// False drops the album line (title and artist only). Without a [phone]
  /// layout the two lines then have a fixed height (a forced strut), so a
  /// script with taller fallback metrics (Arabic, CJK) cannot grow the block.
  final bool showAlbum;

  /// Modern radio (#1320): the title may wrap to two lines and an artist line
  /// that repeats the title (no ICY metadata: both are the station name) is
  /// dropped. The block then takes its natural height.
  final bool radioFlow;

  /// A fixed-line strut for [style]: its font at its theme line height.
  static StrutStyle _fixedStrut(TextStyle style) => StrutStyle.fromTextStyle(
    style,
    height: style.height ?? 1.2,
    forceStrutHeight: true,
  );

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final links = artistLinks;
    final phone = this.phone;
    final titleSize = phone?.titleSize ?? (compact ? 20.0 : null);
    final artistSize = phone?.artistSize ?? (compact ? 15.0 : null);
    final albumSize = phone?.albumSize ?? (compact ? 13.0 : null);
    final titleGap = phone?.titleGap ?? (compact ? 2.0 : 4.0);
    final albumGap = phone?.albumGap ?? (compact ? 1.0 : 2.0);
    final foldAlbum = phone?.foldAlbum ?? false;
    final titleStyle = textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.bold,
      fontSize: titleSize,
      color: phone == null && !plainTitle && onTitleTap != null
          ? NowPlayingArtworkLayerScope.accentOf(context)
          : null,
    );
    final artistStyle = textTheme.bodyLarge?.copyWith(
      fontSize: artistSize,
      color: colorScheme.onSurfaceVariant,
    );
    final albumStyle = textTheme.bodyMedium?.copyWith(
      fontSize: albumSize,
      color: colorScheme.onSurfaceVariant,
    );
    // Phone: fixed-height lines, so Arabic or CJK fallback fonts cannot make
    // the block taller than the layout budgeted.
    final fixedLines = phone == null && compact && !showAlbum;
    final titleStrut = fixedLines
        ? _fixedStrut(titleStyle!)
        : phone?.titleStrut(titleStyle!);
    final artistStrut = fixedLines
        ? _fixedStrut(artistStyle!)
        : phone?.artistStrut(artistStyle!);
    final albumStrut = phone?.albumStrut(albumStyle!);
    final textAlign = startAligned ? TextAlign.start : TextAlign.center;
    final dropArtist =
        radioFlow && (links == null || links.isEmpty) && artist == title;
    final perLine = startAligned && scriptAligned;
    final ambient = Directionality.of(context);
    // A line that follows its own script: the ambient direction is replaced
    // for it and it hugs that direction's start edge, tap target and all.
    Widget lineOf(String text, Widget line) => perLine
        ? Directionality(
            textDirection: firstStrongDirection(text, ambient),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: line,
            ),
          )
        : line;
    final songArtists = this.songArtists;
    final songLinks = songArtists == null || songArtists.length < 2
        ? null
        : ArtistLinksLine(
            artists: songArtists,
            style: artistStyle!,
            strutStyle: artistStrut,
            maxLines: foldAlbum ? 1 : artistLines,
            moreColor: NowPlayingArtworkLayerScope.accentOf(context),
            alignment: startAligned
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            onArtistTap: onSongArtistTap!,
            onMore: onMoreArtists!,
          );
    final songNames = songArtists?.map((a) => a.name).join(', ') ?? '';
    // The folded "· Album" after the artist or artists.
    Widget foldedLine(Widget artists) => Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        artists,
        if (album.isNotEmpty) ...<Widget>[
          Text(' \u00b7 ', style: artistStyle, strutStyle: artistStrut),
          Flexible(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onAlbumTap,
              child: Text(
                album,
                style: artistStyle,
                strutStyle: artistStrut,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ],
    );
    return Column(
      crossAxisAlignment: perLine
          ? CrossAxisAlignment.stretch
          : startAligned
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: <Widget>[
        lineOf(
          title,
          withNowPlayingHoldHint(
            (
              hint: AppLocalizations.of(context)!.nowPlayingHoldForTrackInfo,
              action: AppLocalizations.of(context)!.mediaInfoTrackInfoRow,
            ),
            onTitleLongPress,
            Semantics(
              customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
                if (onShowUpNext != null)
                  CustomSemanticsAction(
                    label: AppLocalizations.of(context)!.nowPlayingQueuePeek,
                  ): onShowUpNext!,
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTitleTap,
                onLongPress: onTitleLongPress,
                child: MarqueeText(
                  title,
                  style: titleStyle!,
                  strutStyle: titleStrut,
                  maxLines: radioFlow ? 2 : 1,
                  // Repeats for as long as Now Playing is shown (#569); the
                  // artist and album lines below rest after a few passes.
                  textAlign: textAlign,
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: titleGap),
        if (isExternalSource) ...<Widget>[
          lineOf(
            title,
            const RemoteSourceIndicator(
              variant: RemoteSourceIndicatorVariant.inline,
            ),
          ),
          SizedBox(height: titleGap),
        ],
        if (dropArtist)
          const SizedBox.shrink()
        else if (songLinks != null && !foldAlbum)
          lineOf(songNames, songLinks)
        else if (songLinks != null)
          // The links take what the album does not need of the one line, and
          // at least half of it, so the album keeps the share it has beside
          // one artist.
          lineOf(
            '$songNames \u00b7 $album',
            LayoutBuilder(
              builder: (context, constraints) {
                final room =
                    constraints.maxWidth -
                    measureTextWidth(context, ' \u00b7 ', artistStyle!);
                final linksRoom = album.isEmpty
                    ? constraints.maxWidth
                    : room -
                          math.min(
                            measureTextWidth(context, album, artistStyle),
                            room / 2,
                          );
                return foldedLine(
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: linksRoom),
                    child: songLinks,
                  ),
                );
              },
            ),
          )
        else if (links != null && links.isNotEmpty && phone != null)
          lineOf(
            links.map((l) => l.name).join(', '),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, link) in links.indexed) ...<Widget>[
                  Flexible(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: link.onTap,
                      child: Text(
                        '${i > 0 ? ', ' : ''}${link.name}',
                        style: artistStyle,
                        strutStyle: artistStrut,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          )
        else if (links != null && links.isNotEmpty)
          lineOf(
            links.map((l) => l.name).join(', '),
            Wrap(
              alignment: startAligned
                  ? WrapAlignment.start
                  : WrapAlignment.center,
              spacing: 0,
              runSpacing: 0,
              children: [
                for (final (i, link) in links.indexed) ...<Widget>[
                  if (i > 0)
                    Text(', ', style: artistStyle, strutStyle: artistStrut),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: link.onTap,
                    child: Text(
                      link.name,
                      style: artistStyle,
                      strutStyle: artistStrut,
                    ),
                  ),
                ],
              ],
            ),
          )
        else if (foldAlbum)
          // One "Artist · Album" line; each part keeps its own tap target and
          // ellipsizes on its own.
          lineOf(
            '$artist \u00b7 $album',
            foldedLine(
              Flexible(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onArtistTap,
                  child: Text(
                    artist,
                    style: artistStyle,
                    strutStyle: artistStrut,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          )
        else
          lineOf(
            artist,
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onArtistTap,
              child: MarqueeText(
                artist,
                style: artistStyle!,
                strutStyle: artistStrut,
                passes: 3,
                textAlign: textAlign,
              ),
            ),
          ),
        if (!foldAlbum && showAlbum) ...<Widget>[
          SizedBox(height: dropArtist ? 0 : albumGap),
          lineOf(
            album,
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onAlbumTap,
              child: MarqueeText(
                album,
                style: albumStyle!,
                strutStyle: albumStrut,
                passes: 3,
                textAlign: textAlign,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
