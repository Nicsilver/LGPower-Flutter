import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/theme/theme_manager.dart';
import 'package:lgpower/ui/widgets/picker_sheet.dart';

import 'fake_path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  installFakePathProvider();

  late List<String> picked;
  late List<String> held;

  Future<void> openSheet(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    picked = [];
    held = [];
    final theme = await AppThemeController.load();
    await tester.pumpWidget(AppTheme(
      controller: theme,
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPickerSheet(
              context,
              title: 'Picture mode',
              rows: const [('a', 'Cinema', false), ('b', 'Expert', true)],
              onSelect: picked.add,
              onLongPress: held.add,
            ),
            child: const Text('Remote'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();
  }

  testWidgets('a second tap before the sheet closes picks nothing and keeps the remote', (tester) async {
    await openSheet(tester);
    await tester.tap(find.text('Cinema'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Expert'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(picked, ['a']);
    expect(find.text('Cinema'), findsNothing);
    expect(find.text('Remote'), findsOneWidget);
  });

  testWidgets('dismissing the sheet right after a tap keeps the remote and the pick', (tester) async {
    await openSheet(tester);
    await tester.tap(find.text('Cinema'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(20, 20));
    await tester.pump(const Duration(milliseconds: 70));
    await tester.pumpAndSettle();
    expect(picked, ['a']);
    expect(find.text('Remote'), findsOneWidget);
  });

  testWidgets('holding a row still closes the sheet and reports it', (tester) async {
    await openSheet(tester);
    await tester.longPress(find.text('Cinema'));
    await tester.pumpAndSettle();
    expect(held, ['a']);
    expect(picked, isEmpty);
    expect(find.text('Cinema'), findsNothing);
    expect(find.text('Remote'), findsOneWidget);
  });
}
