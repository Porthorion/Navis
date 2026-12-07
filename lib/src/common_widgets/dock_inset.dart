import 'package:material_ui/material_ui.dart';

/// Hands a page's main scroll view the floating-dock inset (S2d).
///
/// Under the Floating/Compact mini-player dock the shell keeps the page
/// running behind the card and reports the slot as `MediaQuery` bottom
/// padding (0 everywhere else, so this is a no-op there). The page adds
/// `inset` to its trailing padding; everything below sees the padding
/// removed, so nested null-padding lists and `SafeArea`s never add it twice.
class DockInsetBuilder extends StatelessWidget {
  const new({required this.builder, super.key});

  final Widget Function(BuildContext context, double inset) builder;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).bottom;
    // Always the same wrapper, so the page below keeps its state (scroll
    // offset) when the slot appears or goes, e.g. rotating a tablet between
    // the rail (no dock) and the bottom bar (card).
    return MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: Builder(builder: (context) => builder(context, inset)),
    );
  }
}
