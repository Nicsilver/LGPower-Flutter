import 'package:flutter/widgets.dart';

/// Lets a raw-pointer-driven control (a level pill, a slider) suspend the page's
/// scrolling for the life of its drag, mirroring Android's
/// `requestDisallowInterceptTouchEvent`: otherwise the page's vertical drag
/// competes with the control's, which then only sees the final pointer-up.
class ScrollLock extends StatefulWidget {
  const ScrollLock({super.key, required this.builder});

  /// Given the physics that stop the page, or null while nothing holds it.
  final Widget Function(BuildContext context, ScrollPhysics? locked) builder;

  static ValueNotifier<bool>? of(BuildContext context) =>
      context.findAncestorStateOfType<_ScrollLockState>()?._locked;

  @override
  State<ScrollLock> createState() => _ScrollLockState();
}

class _ScrollLockState extends State<ScrollLock> {
  final _locked = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _locked.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _locked,
      builder: (context, locked, _) =>
          widget.builder(context, locked ? const NeverScrollableScrollPhysics() : null),
    );
  }
}
