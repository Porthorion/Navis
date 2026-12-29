import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/artist_ref.dart';

const _separator = ' \u2022 ';

/// Least width of a name or "+N", so each is a fair touch target.
const _minLinkWidth = 48.0;

/// How many of [names] go on each line, and how many are left for "+N".
({List<int> perLine, int hidden}) fitArtistNames(
  List<String> names, {
  required double Function(String text) measure,
  required double maxWidth,
  required int maxLines,
}) {
  double link(String text) => math.max(_minLinkWidth, measure(text));
  final separator = measure(_separator);
  for (var shown = names.length; shown > 1; shown--) {
    final hidden = names.length - shown;
    final perLine = <int>[0];
    var used = 0.0;
    for (var i = 0; i < shown + (hidden > 0 ? 1 : 0); i++) {
      final isMore = i == shown;
      // A separator stays on the line of the name before it.
      final width = isMore
          ? link('+$hidden')
          : link(names[i]) + (i < shown - 1 || hidden > 0 ? separator : 0);
      if (used > 0 && used + width > maxWidth) {
        perLine.add(0);
        used = 0;
      }
      used += width;
      if (!isMore) perLine.last++;
    }
    if (perLine.length <= maxLines) {
      return (perLine: perLine, hidden: hidden);
    }
  }
  // One name, cut with an ellipsis if it must, is always shown.
  return (perLine: <int>[1], hidden: names.length - 1);
}

/// Width of one line of [text] as a [Text] with [style] draws it here.
double measureTextWidth(BuildContext context, String text, TextStyle style) {
  var effective = DefaultTextStyle.of(context).style.merge(style);
  if (MediaQuery.boldTextOf(context)) {
    effective = effective.copyWith(fontWeight: FontWeight.bold);
  }
  final painter = TextPainter(
    text: TextSpan(text: text, style: effective),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.maxIntrinsicWidth.ceilToDouble();
  painter.dispose();
  return width;
}

/// The artists of a song, each its own link, on at most [maxLines] lines,
/// then "+N" for the rest. Each link is one text line high and at least 48 dp
/// wide. An artist without an id is plain text.
class ArtistLinksLine extends StatelessWidget {
  const new({
    super.key,
    required this.artists,
    required this.style,
    required this.onArtistTap,
    required this.onMore,
    this.strutStyle,
    this.maxLines = 1,
    this.moreColor,
    this.alignment = CrossAxisAlignment.center,
  });

  final List<ArtistRef> artists;
  final TextStyle style;
  final StrutStyle? strutStyle;
  final int maxLines;
  final void Function(ArtistRef artist) onArtistTap;

  /// "+N" was tapped.
  final VoidCallback onMore;
  final Color? moreColor;

  /// Where the lines sit: centred, or at the start as in a player bar.
  final CrossAxisAlignment alignment;

  /// The lines [artists] would take in [maxWidth].
  static ({List<int> perLine, int hidden}) fit(
    BuildContext context, {
    required List<ArtistRef> artists,
    required TextStyle style,
    required double maxWidth,
    required int maxLines,
  }) => fitArtistNames(
    <String>[for (final artist in artists) artist.name],
    measure: (text) => measureTextWidth(context, text, style),
    maxWidth: maxWidth,
    maxLines: maxLines,
  );

  // Names and "+N" centre in their 48 dp; the separator must not, as centring
  // drops its trailing space and pushes the bullet off the middle.
  Widget _text(
    String text, {
    Color? color,
    String? semanticsLabel,
    TextAlign? textAlign = TextAlign.center,
  }) => Text(
    text,
    style: color == null ? style : style.copyWith(color: color),
    strutStyle: strutStyle,
    semanticsLabel: semanticsLabel,
    textAlign: textAlign,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );

  Widget _link(VoidCallback? onTap, Widget text) {
    final box = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: _minLinkWidth),
      child: text,
    );
    return onTap == null
        ? box
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: box,
          );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final (:perLine, :hidden) = fit(
          context,
          artists: artists,
          style: style,
          maxWidth: constraints.maxWidth,
          maxLines: maxLines,
        );
        final shown = artists.length - hidden;
        final more = hidden == 0
            ? null
            : _link(
                onMore,
                _text(
                  '+$hidden',
                  color: moreColor,
                  semanticsLabel: AppLocalizations.of(context)!
                      .mediaInfoShowAllArtists(artists.length),
                ),
              );
        // Too narrow for a 48 dp name, the bullet and "+N": a plain gap
        // leaves the name its room.
        final tight =
            perLine.length == 1 &&
            shown == 1 &&
            more != null &&
            constraints.maxWidth <
                _minLinkWidth +
                    measureTextWidth(context, _separator, style) +
                    math.max(
                      _minLinkWidth,
                      measureTextWidth(context, '+$hidden', style),
                    );
        final rows = <List<Widget>>[];
        var next = 0;
        for (final count in perLine) {
          final row = <Widget>[];
          for (var i = next; i < next + count; i++) {
            final artist = artists[i];
            final name = _link(
              artist.id.trim().isEmpty ? null : () => onArtistTap(artist),
              _text(artist.name),
            );
            // Only a name alone on its line can be too long for it.
            row.add(count == 1 ? Flexible(child: name) : name);
            if (i < shown - 1 || more != null) {
              row.add(
                tight
                    ? const SizedBox(width: 4)
                    : _text(_separator, textAlign: null),
              );
            }
          }
          next += count;
          rows.add(row);
        }
        // After the last name, or alone on the last line.
        if (more != null) rows.last.add(more);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: alignment,
          children: <Widget>[
            for (final row in rows)
              Row(mainAxisSize: MainAxisSize.min, children: row),
          ],
        );
      },
    );
  }
}
