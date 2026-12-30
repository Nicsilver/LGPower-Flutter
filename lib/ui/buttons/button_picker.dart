import 'package:flutter/material.dart';

import '../../core/button_actions.dart';
import '../../core/input_choices.dart';
import '../../net/webos_client.dart';
import '../../theme/theme_manager.dart';

/// Whether the picked action is one more button or takes one's place.
sealed class PickMode {
  const PickMode();
}

final class PickAdd extends PickMode {
  const PickAdd();
}

final class PickSwap extends PickMode {
  const PickSwap(this.current);

  /// The action id there now; "" for an empty dial place.
  final String current;
}

enum PickResult { landed, rowFull }

/// What the editor asks of the button list, the same in the Android app.
class PickRequest {
  const PickRequest({
    required this.mode,
    required this.onRemote,
    required this.onPick,
    required this.onClosing,
    required this.onClosed,
    required this.client,
    required this.tvId,
    required this.hasIr,
    required this.onApps,
  });

  final PickMode mode;

  /// The ids on the remote right now.
  final List<String> Function() onRemote;

  /// Called at once on a tap. [name] is the title of an app or an input, which
  /// the button is named by until the TV's own list is read.
  final PickResult Function(String id, [String? name]) onPick;

  /// The page starts to leave.
  final VoidCallback onClosing;
  final VoidCallback onClosed;

  final WebOsClient client;
  final String? tvId;
  final bool hasIr;

  /// For the TV's app list when the page reads it.
  final void Function(Iterable<TvApp> apps) onApps;
}

typedef ButtonPickerPage = Future<void> Function(BuildContext context, PickRequest request);

/// The "Add a button" page. Swap closes after one pick; Add stays open until it
/// is closed.
abstract final class ButtonPicker {
  static ButtonPickerPage open = showPlainPicker;
}

/// A plain list of everything, standing in for the designed page.
Future<void> showPlainPicker(BuildContext context, PickRequest request) async {
  final route = PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 320),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, _, _) => _PlainPicker(request),
    transitionsBuilder: (context, animation, _, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero)
          .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
      child: child,
    ),
  );
  final closed = Navigator.of(context).push(route);
  var leaving = false;
  route.animation!.addStatusListener((status) {
    if (status == AnimationStatus.reverse && !leaving) {
      leaving = true;
      request.onClosing();
    }
  });
  await closed;
  await route.completed;
  if (!leaving) request.onClosing();
  request.onClosed();
}

class _PlainPicker extends StatefulWidget {
  const _PlainPicker(this.request);

  final PickRequest request;

  @override
  State<_PlainPicker> createState() => _PlainPickerState();
}

class _PlainPickerState extends State<_PlainPicker> {
  String? _said;

  List<(RemoteAction, String?)> get _offered {
    final request = widget.request;
    return [
      for (final action in ButtonActions.offered(hasIr: request.hasIr)) (action, null),
      for (final app in request.client.loadShortcuts(request.tvId)) (ButtonActions.app(app.id, app.title), app.title),
      for (final input in inputChoices(request.client.cachedInputs(request.tvId)))
        (ButtonActions.input(input.id, input.label), input.label),
      for (final mode in WebOsClient.soundModes) (ButtonActions.soundMode(mode.$1, mode.$2), null),
    ];
  }

  void _pick(RemoteAction action, String? name) {
    final request = widget.request;
    final result = request.onPick(action.id, name);
    if (request.mode is PickSwap) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _said = result == PickResult.landed
        ? '${action.name} is on your remote'
        : 'This row is full. Six is the most.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final on = widget.request.onRemote().toSet();
    final offered = _offered;
    return Scaffold(
      backgroundColor: theme.windowBg,
      body: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(width: 20),
                Expanded(
                  child: Text(
                    widget.request.mode is PickSwap ? 'Swap button' : 'Add a button',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: theme.primaryText),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close, color: theme.secondaryText),
                ),
                const SizedBox(width: 6),
              ],
            ),
            if (_said != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(_said!, style: TextStyle(fontSize: 15, color: theme.secondaryText)),
              ),
            Expanded(
              child: ListView.builder(
                itemCount: offered.length,
                itemBuilder: (context, i) {
                  final (action, name) = offered[i];
                  return ListTile(
                    title: Text(action.name, style: TextStyle(color: theme.primaryText)),
                    trailing: on.contains(action.id) ? Icon(Icons.check, color: theme.primaryText) : null,
                    onTap: () => _pick(action, name),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
