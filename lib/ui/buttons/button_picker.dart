import 'package:flutter/material.dart';

import '../../net/webos_client.dart';
import 'picker/picker_route.dart';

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
    this.onUndo,
    this.dimmed = false,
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

  /// Takes the last pick back again; without it the message offers no Undo.
  final VoidCallback? onUndo;

  /// The caller already dims what is under the page.
  final bool dimmed;
}

typedef ButtonPickerPage = Future<void> Function(BuildContext context, PickRequest request);

/// The "Add a button" page. Swap closes after one pick; Add stays open until it
/// is closed.
abstract final class ButtonPicker {
  static ButtonPickerPage open = showPickerPage;

  /// Builds the page out of sight and asks the TV for its apps, so that the next
  /// opening does not stutter. Call once things are still.
  static const prewarm = prewarmPickerPage;

  /// Lets go of what [prewarm] built.
  static const cool = coolPickerPage;
}
