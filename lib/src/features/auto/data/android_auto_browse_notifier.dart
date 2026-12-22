import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:rxdart/rxdart.dart';

/// Owns Android Auto browse invalidations for the parents Navis exposes.
///
/// `audio_service` forwards [ValueStream] emissions through
/// `MediaBrowserServiceCompat.notifyChildrenChanged` with non-null options.
/// This avoids the deprecated static bridge, which sends null options and is
/// rejected by current AndroidX media services.
class AndroidAutoBrowseNotifier {
  new()
    : _parents = <String, BehaviorSubject<Map<String, dynamic>>>{
        for (final parentMediaId in _notifiedParentMediaIds)
          parentMediaId: BehaviorSubject<Map<String, dynamic>>.seeded(
            const <String, dynamic>{},
          ),
      };

  static const List<String> _notifiedParentMediaIds = <String>[
    AutoMediaRoot.root,
    AutoMediaRoot.liked,
    AutoMediaRoot.recent,
    AutoMediaRoot.library,
    AudioService.recentRootId,
  ];

  final Map<String, BehaviorSubject<Map<String, dynamic>>> _parents;

  /// Returns a non-null-options stream for a parent Navis actively refreshes.
  ValueStream<Map<String, dynamic>>? streamFor(String parentMediaId) =>
      _parents[parentMediaId];

  /// Refreshes the parents when the stored Android Auto layout changes.
  void followLayout(Stream<String?> layout) {
    // The first value is the one the car already browses.
    _layout = layout
        .distinct()
        .skip(1)
        .listen(
          (_) => notifyParentsChanged(),
          onError: (Object error) =>
              AppLogger.warning('Android Auto layout watch failed: $error'),
        );
  }

  StreamSubscription<String?>? _layout;

  /// Invalidates all Android Auto parents whose contents can change.
  void notifyParentsChanged() {
    for (final stream in _parents.values) {
      if (!stream.isClosed) {
        stream.add(const <String, dynamic>{});
      }
    }
  }

  Future<void> dispose() async {
    await _layout?.cancel();
    await Future.wait<void>(_parents.values.map((stream) => stream.close()));
  }
}
