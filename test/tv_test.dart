// The client against small local fake TVs.
//
// Every test file is its own process with over a second of startup, so the
// short ones run together here. One alone: flutter test test/tv/power_watch.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'tv/icon_cache.dart' as icon_cache;
import 'tv/keyboard.dart' as keyboard;
import 'tv/level_watch.dart' as level_watch;
import 'tv/picture_modes.dart' as picture_modes;
import 'tv/power_watch.dart' as power_watch;
import 'tv/resume_check.dart' as resume_check;
import 'tv/tv_ip_heal.dart' as tv_ip_heal;
import 'tv/tv_ip_heal_flow.dart' as tv_ip_heal_flow;
import 'tv/wake_race.dart' as wake_race;

void main() {
  // The binding's HttpOverrides would turn a fake TV's WebSocket upgrade into
  // a 400. Lifted here so it does not depend on the order of the files.
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('icon_cache', icon_cache.main);
  group('keyboard', keyboard.main);
  group('level_watch', level_watch.main);
  group('picture_modes', picture_modes.main);
  group('power_watch', power_watch.main);
  group('resume_check', resume_check.main);
  group('tv_ip_heal', tv_ip_heal.main);
  group('tv_ip_heal_flow', tv_ip_heal_flow.main);
  group('wake_race', wake_race.main);

  test('every file in test/tv is listed here', () {
    final runner = File('test/tv_test.dart').readAsStringSync();
    for (final file in Directory('test/tv').listSync()) {
      expect(runner, contains("'tv/${file.uri.pathSegments.last}'"));
    }
  });
}
