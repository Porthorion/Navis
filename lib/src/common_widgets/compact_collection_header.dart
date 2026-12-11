import 'package:material_ui/material_ui.dart';

/// Phone header for playlist-like pages (playlist detail, This Is, Trending):
/// the cover at the start, title and meta beside it, then the optional
/// [below] (filter pills) and the [actions] bar.
class CompactCollectionHeader extends StatelessWidget {
  const CompactCollectionHeader({
    super.key,
    required this.cover,
    required this.title,
    required this.meta,
    required this.actions,
    this.below,
  });

  final Widget cover;
  final String title;
  final String meta;
  final Widget? below;

  /// The action bar only; the title and meta are drawn here.
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              cover,
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(meta),
                  ],
                ),
              ),
            ],
          ),
          if (below != null) ...<Widget>[const SizedBox(height: 10), below!],
          const SizedBox(height: 12),
          actions,
        ],
      ),
    );
  }
}
