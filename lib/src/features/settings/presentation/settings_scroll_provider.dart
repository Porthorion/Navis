import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Incremented when the Settings tab is re-selected. `SettingsScreen`
/// scrolls its list back to the top when the value changes.
class _SettingsScrollToTopNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

final settingsScrollToTopRequestProvider =
    NotifierProvider<_SettingsScrollToTopNotifier, int>(
      _SettingsScrollToTopNotifier.new,
    );

/// Incremented by Ctrl/Cmd+F while Settings is the page on screen. The Settings
/// search field (the list's or the two-pane index's) takes the focus.
class _SettingsSearchFocusNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

final settingsSearchFocusRequestProvider =
    NotifierProvider<_SettingsSearchFocusNotifier, int>(
      _SettingsSearchFocusNotifier.new,
    );
