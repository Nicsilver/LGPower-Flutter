import '../main/remote_controller.dart';
import '../main/widgets/touchpad_overlay.dart';

/// What a layout is built from. A layout is another view over the remote's own
/// actions: everything goes to [controller], except what only the screen can do.
class LayoutHost {
  const LayoutHost({
    required this.controller,
    required this.openInputs,
    required this.openKeyboard,
    required this.openShortcutSettings,
    this.onPowerIr,
    this.touchpad,
    this.leftHanded = false,
  });

  /// For a picture of a layout, where nothing can be pressed.
  LayoutHost.picture(RemoteController controller, {bool leftHanded = false})
    : this(
        controller: controller,
        openInputs: _nothing,
        openKeyboard: _nothing,
        openShortcutSettings: _nothing,
        leftHanded: leftHanded,
      );

  static void _nothing() {}

  final RemoteController controller;
  final void Function() openInputs;
  final void Function() openKeyboard;
  final void Function() openShortcutSettings;

  /// Null without an IR blaster.
  final void Function()? onPowerIr;

  /// The gesture code behind every touchpad; null in a picture.
  final TouchpadController? touchpad;

  final bool leftHanded;
}
