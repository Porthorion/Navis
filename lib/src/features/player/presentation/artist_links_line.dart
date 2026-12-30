import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/artist_ref.dart';

const _separator = ' \u2022 ';

/// How many of [names] go on each line, and how many are left for "+N".
({List<int> perLine, int hidden}) fitArtistNames(
  List<String> names, {
  required double Function(String text) measure,
  required double maxWidth,
  required int maxLines,
}) {
  final separator = measure(_separator);
  for (var shown = names.length; shown > 1; shown--) {
    final hidden = names.length - shown;
    final perLine = <int>[0];
    var used = 0.0;
    for (var i = 0; i < shown + (hidden > 0 ? 1 : 0); i++) {
      final isMore = i == shown;
      // A separator stays on the line of the name before it.
      final width = isMore
          ? measure('+$hidden')
          : measure(names[i]) + (i < shown - 1 || hidden > 0 ? separator : 0);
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
/// then "+N" for the rest. The gap between names is exactly the separator: a
/// name is tapped on its text and the separator after it, "+N" on its text and
/// the separator before it. An artist without an id is plain text.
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
    this.buttonStyle,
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

  /// Set where a pointer hovers: each link is then a [TextButton] of this
  /// style, with its hover highlight and keyboard focus.
  final ButtonStyle? buttonStyle;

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

  Widget _text(String text, {Color? color, String? semanticsLabel}) => Text(
    text,
    style: color == null ? style : style.copyWith(color: color),
    strutStyle: strutStyle,
    semanticsLabel: semanticsLabel,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );

  /// One tap target: [text] with the separator it owns, which screen readers
  /// skip. Only [text] is cut when the line is too narrow.
  Widget _link(
    VoidCallback? onTap,
    Widget text, {
    bool separatorBefore = false,
    bool separatorAfter = false,
  }) {
    final separator = ExcludeSemantics(child: _text(_separator));
    final box = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (separatorBefore) separator,
        Flexible(child: text),
        if (separatorAfter) separator,
      ],
    );
    if (onTap == null) return box;
    if (buttonStyle == null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: box,
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: TextButton(style: buttonStyle, onPressed: onTap, child: box),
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
        // Too narrow even for a separator and "+N" (a player bar at large
        // text): the separator goes rather than overflowing.
        final squeezed =
            hidden > 0 &&
            shown == 1 &&
            constraints.maxWidth <
                measureTextWidth(context, '$_separator+$hidden', style);
        // "+N" alone on its line leaves the separator with the name above.
        final moreOwnsSeparator = hidden > 0 && perLine.last > 0;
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
                separatorBefore: moreOwnsSeparator && !squeezed,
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
              separatorAfter:
                  i < shown - 1 || (hidden > 0 && !moreOwnsSeparator),
            );
            // Only a name alone on its line can be too long for it.
            row.add(count == 1 ? Flexible(child: name) : name);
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
