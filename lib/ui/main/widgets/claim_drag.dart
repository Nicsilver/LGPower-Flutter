import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Takes a finger away from the scrolling page the moment it lands, for a control
/// that follows it with raw pointer events. Without this a drag on it also
/// scrolls the remote on a short screen.
class ClaimDrag extends StatelessWidget {
  const ClaimDrag({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
          EagerGestureRecognizer.new,
          (_) {},
        ),
      },
      child: child,
    );
  }
}
