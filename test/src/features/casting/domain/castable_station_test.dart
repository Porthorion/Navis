import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/features/casting/domain/castable_station.dart';

InternetRadioStation _s(String url) =>
    InternetRadioStation(id: '1', name: 'S', streamUrl: url);

void main() {
  const table = {
    'https://radio.example/live.mp3': true,
    'http://radio.example:8000/stream': true,
    'http://radio.example/list.pls': true,
    'https://radio.example/hls/index.M3U8?x=1': false,
    'http://radio.example/a.m3u8': false,
    'rtsp://radio.example/live': false,
    'not a url': false,
    '': false,
  };
  table.forEach((url, castable) {
    test('$url -> $castable', () {
      expect(isCastableStation(_s(url)), castable);
    });
  });
}
