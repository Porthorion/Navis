import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'navis_audio_handler_navigation_harness.dart';
import 'navis_player_contract_test.dart'
    show NavisPlayerScript, navisPlayerContract;

/// The handler harness's fake deck must honour the same contract as the
/// on-device player, or the handler tests would assert against semantics the
/// real player does not have.
void main() {
  group('ControllableAudioPlayer', () {
    late ControllableAudioPlayer fake;
    navisPlayerContract(
      () => fake = ControllableAudioPlayer(),
      // The fake has no native backend, so an emitted event is mapped onto its
      // own hooks: a new index or a wrap under LoopMode.one is its native
      // end-of-track transition (discontinuity first, then the index event),
      // `completed` is the end of the last item, anything else just reports.
      script: () => NavisPlayerScript(
        emit:
            ({
              int? index,
              ProcessingState state = ProcessingState.ready,
              Duration position = Duration.zero,
              Duration? duration,
            }) {
              if (duration != null) fake.simulatedDuration = duration;
              if (state == ProcessingState.completed) {
                fake.finishCurrentTrack(endPosition: position);
              } else if (index != fake.index ||
                  (fake.loopMode == LoopMode.one &&
                      position < fake.simulatedPosition)) {
                fake.finishCurrentTrack(discontinuityFirst: true);
              } else {
                fake.simulatedPosition = position;
                fake.state = state;
                fake.playbackEvents.add(fake.playbackEvent);
              }
            },
        failNextLoad: () =>
            fake.loadErrorAfterApply = StateError('load failed'),
      ),
      cannotHonour: {
        'duration':
            'the fake reports a three-minute duration by default, which the '
            'handler tests rely on, so it is never unknown',
      },
    );
  });
}
