import 'package:flutter_test/flutter_test.dart';

import 'navis_audio_handler_navigation_harness.dart';
import 'navis_player_contract_test.dart' show navisPlayerContract;

/// The handler harness's fake deck must honour the same contract as the
/// on-device player, or the handler tests would assert against semantics the
/// real player does not have.
void main() {
  group('ControllableAudioPlayer', () {
    // No `script`: the fake has no scriptable native backend (its tests set
    // state and emit events directly), so the scripted cases skip themselves.
    navisPlayerContract(
      ControllableAudioPlayer.new,
      cannotHonour: {
        'duration':
            'the fake reports a three-minute duration by default, which the '
            'handler tests rely on, so it is never unknown',
      },
    );
  });
}
