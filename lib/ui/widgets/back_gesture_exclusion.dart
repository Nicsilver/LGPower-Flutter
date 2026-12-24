import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

const _channel = OptionalMethodChannel('com.nic.lgpower/gestures');

/// Keeps Android from taking a drag that starts at a screen edge over [child] as
/// Back. Flutter has no API of its own for this, so MainActivity sets the rect.
class BackGestureExclusion extends StatefulWidget {
  const BackGestureExclusion({super.key, required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  State<BackGestureExclusion> createState() => _BackGestureExclusionState();
}

class _BackGestureExclusionState extends State<BackGestureExclusion> {
  bool _current = true;
  Rect? _sent;

  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform == TargetPlatform.android) _watch();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A sheet or a screen over this one must keep its own Back swipe
    _current = ModalRoute.isCurrentOf(context) ?? true;
  }

  // Looks again after every frame that happens to be drawn, without asking for
  // one: a page sliding back or a scroll moves the child without rebuilding it
  void _watch() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _send(widget.enabled && _current ? _strip() : null);
      _watch();
    });
  }

  // Android honours at most 200 dp of exclusion height per edge, so it goes low
  // on the child, where a thumb drags most
  Rect? _strip() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final at = box.localToGlobal(Offset.zero) & box.size;
    final tall = math.min(200.0, at.height);
    final top = at.top + (at.height * 3 / 4 - tall / 2).clamp(0.0, at.height - tall);
    final scale = View.of(context).devicePixelRatio;
    return Rect.fromLTWH(at.left * scale, top * scale, at.width * scale, tall * scale);
  }

  void _send(Rect? strip) {
    if (strip == _sent) return;
    _sent = strip;
    unawaited(
      _channel.invokeMethod<void>(
        'exclude',
        strip == null ? <int>[] : [strip.left.round(), strip.top.round(), strip.right.round(), strip.bottom.round()],
      ),
    );
  }

  @override
  void dispose() {
    _send(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
