/// The page as a route that comes up from the bottom, and the copy of it that is
/// built ahead so the first opening is like any other.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../../net/webos_client.dart';
import '../../../theme/theme_manager.dart';
import '../board_motion.dart';
import '../button_picker.dart';
import 'picker_colors.dart';
import 'picker_message.dart';
import 'picker_model.dart';
import 'picker_page.dart';

/// Tiles added per frame while the page is built ahead.
const _perFrame = 16;

class _Host {
  _Host(this.navigator);

  final NavigatorState navigator;
  PickerModel? model;
  var pageKey = GlobalKey<PickerPageState>();
  OverlayEntry? holder;
  final ahead = ValueNotifier<(GlobalKey<PickerPageState>, PickerModel)?>(null);
  PickerRoute? route;
  Timer? again;

  void dispose() {
    again?.cancel();
    holder?.remove();
    holder?.dispose();
    holder = null;
    model?.dispose();
    model = null;
  }
}

_Host? _current;

_Host _hostFor(NavigatorState navigator) {
  if (!identical(_current?.navigator, navigator)) {
    coolPickerPage();
    _current = _Host(navigator);
  }
  return _current!;
}

PickerModel _modelFor(_Host host, PickRequest request) {
  final old = host.model;
  if (old != null && identical(old.client, request.client) && old.tvId == request.tvId && old.hasIr == request.hasIr) {
    return old;
  }
  old?.dispose();
  host.pageKey = GlobalKey<PickerPageState>();
  return host.model = PickerModel(client: request.client, tvId: request.tvId, hasIr: request.hasIr);
}

/// Lets go of the page built ahead.
void coolPickerPage() {
  _current?.dispose();
  _current = null;
}

/// Builds the page out of sight, a piece each frame, and asks the TV for its
/// apps.
void prewarmPickerPage(
  BuildContext context, {
  required WebOsClient client,
  required String? tvId,
  required bool hasIr,
  required List<String> Function() onRemote,
  required void Function(Iterable<TvApp> apps) onApps,
}) {
  final navigator = Navigator.of(context);
  final host = _hostFor(navigator);
  // Also while it leaves: it still shows the page this would take
  if (host.route != null) return;
  _warm(
    host,
    PickRequest(
      mode: const PickAdd(),
      onRemote: onRemote,
      onPick: (_, [_]) => PickResult.landed,
      onClosing: () {},
      onClosed: () {},
      client: client,
      tvId: tvId,
      hasIr: hasIr,
      onApps: onApps,
    ),
  );
  unawaited(host.model!.refresh());
}

void _warm(_Host host, PickRequest request) {
  host.again?.cancel();
  final model = _modelFor(host, request)..begin(request);
  if (host.holder == null) {
    host.holder = OverlayEntry(
      maintainState: true,
      builder: (context) => ValueListenableBuilder(
        valueListenable: host.ahead,
        builder: (context, ahead, _) => ahead == null
            ? const SizedBox.shrink()
            : Offstage(
                child: TickerMode(
                  enabled: false,
                  child: PickerPage(key: ahead.$1, model: ahead.$2),
                ),
              ),
      ),
    );
    host.navigator.overlay!.insert(host.holder!);
  }
  // A page built afresh starts empty
  if (host.ahead.value?.$1 != host.pageKey) model.budget.value = 0;
  host.ahead.value = (host.pageKey, model);

  void grow() {
    if (host.ahead.value?.$2 != model || model.budget.value >= allTiles) return;
    final tiles = model.entriesOf(model.data.value).length;
    final next = model.budget.value + _perFrame;
    model.budget.value = next > tiles + _perFrame ? allTiles : next;
    WidgetsBinding.instance.addPostFrameCallback((_) => grow());
  }

  WidgetsBinding.instance.addPostFrameCallback((_) => grow());
}

Future<void> showPickerPage(BuildContext context, PickRequest request) async {
  final navigator = Navigator.of(context);
  final host = _hostFor(navigator);
  final old = host.route;
  if (old != null && !old.leaving) return;
  host.again?.cancel();

  // Opened again while leaving: the page turns round where it is
  var from = (at: 0.0, speed: 0.0);
  if (old != null) {
    from = old.motion;
    old.handOver();
  }
  final model = _modelFor(host, request);
  host.ahead.value = null;
  model
    ..begin(request)
    ..budget.value = allTiles;
  final route = PickerRoute(
    model: model,
    pageKey: host.pageKey,
    request: request,
    from: from,
    reduceMotion: pickerReduceMotion(context),
  );
  host.route = route;
  model.close = route.leave;
  unawaited(model.refresh());

  unawaited(navigator.push(route));
  await route.completed;
  if (route.handedOver.value) return;
  request.onClosed();
  if (!identical(_current, host) || !identical(host.route, route)) return;
  host.route = null;
  host.pageKey = GlobalKey<PickerPageState>();
  // Ready for the next one, once what was picked has landed on the remote
  host.again = Timer(const Duration(milliseconds: 700), () {
    if (navigator.mounted) _warm(host, request);
  });
}

class PickerRoute extends PageRoute<void> {
  PickerRoute({
    required this.model,
    required this.pageKey,
    required this.request,
    required this.from,
    required this.reduceMotion,
  });

  final PickerModel model;
  final GlobalKey<PickerPageState> pageKey;
  final PickRequest request;

  /// How far up the page already is when it starts, and how fast it moves.
  final ({double at, double speed}) from;
  final bool reduceMotion;

  /// A new opening took the page over while this one was leaving.
  final handedOver = ValueNotifier(false);
  bool leaving = false;

  ({double at, double speed}) get motion => (at: controller?.value ?? 0, speed: controller?.velocity ?? 0);

  @override
  bool get opaque => true;

  @override
  bool get maintainState => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 120);

  @override
  AnimationController createAnimationController() => AnimationController(
    vsync: navigator!,
    duration: transitionDuration,
    reverseDuration: reverseTransitionDuration,
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  Simulation? createSimulation({required bool forward}) {
    if (reduceMotion) return null;
    final controller = this.controller!;
    return SpringSimulation(
      BoardMotion.page,
      forward ? from.at : controller.value,
      forward ? 1 : 0,
      forward ? from.speed : controller.velocity,
      // Half a pixel of a tall phone
      tolerance: const Tolerance(distance: 0.0006, velocity: 0.01),
      snapToEnd: true,
    );
  }

  /// Lets what is under the page be seen again, for a Back gesture's preview.
  void reveal() {
    if (controller!.value == 1) controller!.value = 0.999999;
  }

  void cover() {
    if (!leaving && !controller!.isAnimating) controller!.value = 1;
  }

  void leave() {
    if (leaving || !isActive) return;
    if (isCurrent) {
      navigator!.pop();
    } else {
      _left();
      navigator!.removeRoute(this);
    }
  }

  void _left() {
    if (leaving) return;
    leaving = true;
    pageKey.currentState?.hideKeyboard();
    model.note.value = null;
    request.onClosing();
  }

  @override
  bool didPop(void result) {
    final popped = super.didPop(result);
    _left();
    return popped;
  }

  void handOver() {
    handedOver.value = true;
    request.onClosed();
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      _Sheet(route: this);
}

class _Sheet extends StatefulWidget {
  const _Sheet({required this.route});

  final PickerRoute route;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> with TickerProviderStateMixin, WidgetsBindingObserver {
  late final _veil = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
    reverseDuration: const Duration(milliseconds: 240),
    animationBehavior: AnimationBehavior.preserve,
  );

  /// How far a Back gesture or an edge swipe has pulled the page.
  late final _pull = AnimationController.unbounded(vsync: this);
  double _swiped = 0;

  PickerRoute get _route => widget.route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _route.animation!.addStatusListener(_status);
    _status(_route.animation!.status);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _route.animation!.removeStatusListener(_status);
    if (!_route.handedOver.value) _route.model.removed();
    _veil.dispose();
    _pull.dispose();
    super.dispose();
  }

  void _status(AnimationStatus status) {
    // A page that was taken over says nothing about the one now moving
    if (!_route.handedOver.value) _route.model.moving = status.isAnimating;
    if (status == AnimationStatus.reverse) {
      _veil.animateBack(0, curve: Curves.decelerate);
    } else if (_veil.value < 1) {
      _veil.animateTo(1, curve: Curves.decelerate);
    }
  }

  bool get _canPull => _route.isCurrent && !_route.reduceMotion && !_route.model.typed.value;

  void _pullTo(double p) {
    _route.reveal();
    _pull.value = p;
  }

  void _letGo() {
    _pull
        .animateWith(SpringSimulation(BoardMotion.settle, _pull.value, 0, 0, snapToEnd: true))
        .whenComplete(() {
          if (mounted) _route.cover();
        });
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) => !backEvent.isButtonEvent && _canPull;

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      _pullTo(const Cubic(0, 0, 0, 1).transform(backEvent.progress.clamp(0, 1)));

  @override
  void handleCommitBackGesture() => _route.leave();

  @override
  void handleCancelBackGesture() => _letGo();

  @override
  Widget build(BuildContext context) {
    final colors = PickerColors(AppTheme.of(context));
    final animation = _route.animation!;
    final page = ValueListenableBuilder(
      valueListenable: _route.handedOver,
      builder: (context, gone, _) => gone
          ? const SizedBox.shrink()
          : RepaintBoundary(child: PickerPage(key: _route.pageKey, model: _route.model)),
    );
    return ValueListenableBuilder(
      valueListenable: _route.model.typed,
      builder: (context, typed, child) => PopScope(
        canPop: !typed,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _route.pageKey.currentState?.clearSearch();
        },
        child: child!,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            // A caller that dims the remote itself would get it twice
            if (!_route.request.dimmed)
              IgnorePointer(
                child: FadeTransition(
                  opacity: _veil,
                  child: ColoredBox(color: colors.page.withValues(alpha: BoardMotion.listVeil)),
                ),
              ),
            AnimatedBuilder(
              animation: Listenable.merge([animation, _pull, _route.handedOver]),
              child: page,
              builder: (context, child) {
                final up = animation.value;
                final pull = _pull.value;
                final slide = _route.reduceMotion ? 0.0 : (1 - up) * constraints.maxHeight;
                // Round until it is about to arrive, and again while it is pulled
                final away = up > 0.9999 || _route.reduceMotion ? 0.0 : ((1 - up) * 12).clamp(0.0, 1.0);
                final radius = math.max(28 * pull, 24 * away);
                // Gone by the time it arrives, not all at once
                final edge = _route.handedOver.value || _route.reduceMotion
                    ? 0.0
                    : math.max(away, pull * 6).clamp(0.0, 1.0);
                final corners = BorderRadius.vertical(top: Radius.circular(radius.clamp(0, 28)));
                return Transform.translate(
                  offset: Offset(0, slide + 24 * pull),
                  child: Transform.scale(
                    scale: 1 - 0.1 * pull,
                    child: DecoratedBox(
                      // The page is the window's colour, so on a light theme
                      // only its shadow shows where it ends
                      decoration: BoxDecoration(
                        borderRadius: corners,
                        border: edge == 0
                            ? null
                            : Border.all(
                                color: colors.edge.withValues(alpha: edge),
                                strokeAlign: BorderSide.strokeAlignOutside,
                              ),
                        boxShadow: [
                          if (radius > 0 && !_route.handedOver.value)
                            const BoxShadow(color: Color(0x40000000), blurRadius: 24),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: corners,
                        clipBehavior: radius > 0 ? Clip.antiAlias : Clip.none,
                        child: FadeTransition(
                          opacity: _route.reduceMotion ? animation : kAlwaysCompleteAnimation,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            Builder(
              builder: (context) {
                final bar = MediaQuery.viewPaddingOf(context).bottom;
                final keyboard = MediaQuery.viewInsetsOf(context).bottom;
                return Positioned(
                  left: 16,
                  right: 16,
                  // It rides up and down with the keyboard
                  bottom: (keyboard > bar ? keyboard : bar) + 10,
                  // It leaves with the page
                  child: AnimatedBuilder(
                    animation: animation,
                    builder: (context, child) => Transform.translate(
                      offset: Offset(0, _route.reduceMotion ? 0 : (1 - animation.value) * constraints.maxHeight),
                      child: child,
                    ),
                    child: PickerMessageBar(
                      model: _route.model,
                      colors: colors,
                      reduceMotion: () => _route.reduceMotion,
                    ),
                  ),
                );
              },
            ),
            // iPhone has no system Back; a swipe from the edge is how one leaves
            if (defaultTargetPlatform == TargetPlatform.iOS)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 20,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  excludeFromSemantics: true,
                  onHorizontalDragStart: (_) => _swiped = 0,
                  onHorizontalDragUpdate: (details) {
                    _swiped += details.delta.dx;
                    if (_canPull) _pullTo((_swiped / (constraints.maxWidth / 2)).clamp(0.0, 1.0));
                  },
                  onHorizontalDragEnd: (details) {
                    final velocity = details.primaryVelocity ?? 0;
                    if (velocity > 300 || (_swiped > constraints.maxWidth / 5 && velocity > -100)) {
                      // Without a preview (reduced motion, or text to keep) it
                      // still closes
                      if (_route.model.typed.value) {
                        _route.pageKey.currentState?.clearSearch();
                      } else {
                        _route.leave();
                      }
                    } else {
                      _letGo();
                    }
                  },
                  onHorizontalDragCancel: _letGo,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
