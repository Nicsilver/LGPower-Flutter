// Logic without a TV or a screen.
//
// Every test file is its own process with over a second of startup, so the
// short ones run together here. One alone: flutter test test/logic/core.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'logic/button_actions.dart' as button_actions;
import 'logic/button_layout.dart' as button_layout;
import 'logic/button_store.dart' as button_store;
import 'logic/conn_report.dart' as conn_report;
import 'logic/contact_mail.dart' as contact_mail;
import 'logic/core.dart' as core;
import 'logic/field_watch.dart' as field_watch;
import 'logic/input_choices.dart' as input_choices;
import 'logic/ir.dart' as ir;
import 'logic/keyboard_logic.dart' as keyboard_logic;
import 'logic/keyboard_session.dart' as keyboard_session;
import 'logic/layout_math.dart' as layout_math;
import 'logic/layout_store.dart' as layout_store;
import 'logic/level_follow.dart' as level_follow;
import 'logic/level_writes.dart' as level_writes;
import 'logic/mac.dart' as mac;
import 'logic/now_playing.dart' as now_playing;
import 'logic/picker_catalog.dart' as picker_catalog;
import 'logic/play_toggle.dart' as play_toggle;
import 'logic/test_log.dart' as test_log;
import 'logic/theme.dart' as theme;
import 'logic/tip_service.dart' as tip_service;

void main() {
  group('button_actions', button_actions.main);
  group('button_layout', button_layout.main);
  group('button_store', button_store.main);
  group('conn_report', conn_report.main);
  group('contact_mail', contact_mail.main);
  group('core', core.main);
  group('field_watch', field_watch.main);
  group('input_choices', input_choices.main);
  group('ir', ir.main);
  group('keyboard_logic', keyboard_logic.main);
  group('keyboard_session', keyboard_session.main);
  group('layout_math', layout_math.main);
  group('layout_store', layout_store.main);
  group('level_follow', level_follow.main);
  group('level_writes', level_writes.main);
  group('mac', mac.main);
  group('now_playing', now_playing.main);
  group('picker_catalog', picker_catalog.main);
  group('play_toggle', play_toggle.main);
  group('test_log', test_log.main);
  group('theme', theme.main);
  group('tip_service', tip_service.main);

  test('every file in test/logic is listed here', () {
    final runner = File('test/logic_test.dart').readAsStringSync();
    for (final file in Directory('test/logic').listSync()) {
      expect(runner, contains("'logic/${file.uri.pathSegments.last}'"));
    }
  });
}
