import 'dart:async';

/// Owns one cancellable deadline; callers supply current visibility eligibility.
class RecommendationAutoAdvance {
  new({
    required this.onAdvance,
    Duration interval = const Duration(seconds: 8),
    DateTime Function()? now,
  }) : _interval = interval,
       _now = now ?? DateTime.now;

  final void Function() onAdvance;
  final DateTime Function() _now;
  Duration _interval;
  Timer? _timer;
  DateTime? _manualDeadline;
  bool _eligible = false;
  bool _disposed = false;

  /// Restarts a pending timer so the new interval counts from now; the
  /// 10 s pause after a touch still applies.
  set interval(Duration value) {
    if (_disposed || value == _interval) return;
    _interval = value;
    if (_timer == null) return;
    _timer!.cancel();
    _timer = null;
    _schedule();
  }

  void setEligible({required bool eligible}) {
    if (_disposed) return;
    _eligible = eligible;
    if (!eligible) {
      _timer?.cancel();
      _timer = null;
    } else {
      _schedule();
    }
  }

  void recordInteraction() {
    if (_disposed) return;
    _manualDeadline = _now().add(const Duration(seconds: 10));
    _timer?.cancel();
    _timer = null;
    _schedule();
  }

  void _schedule() {
    if (_disposed || !_eligible || _timer != null) return;
    var delay = _interval;
    final remaining = _manualDeadline?.difference(_now());
    if (remaining != null && remaining > delay) delay = remaining;
    _timer = Timer(delay, () {
      _timer = null;
      if (_disposed || !_eligible) return;
      onAdvance();
      _schedule();
    });
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
