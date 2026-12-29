import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../../core/haptics.dart';
import '../../../core/tv_store.dart';
import '../../../net/keyboard.dart';
import '../../../net/keyboard_logic.dart';
import '../../../net/keyboard_session.dart';
import '../../../net/ssap_messages.dart' show isSsapPermissionError;
import '../../../net/typing_support.dart';
import '../../../net/webos_client.dart';
import '../../../theme/theme_config.dart';
import '../../../theme/theme_manager.dart';
import '../../widgets/app_icon.dart';
import '../remote_controller.dart';
import 'keyboard_field.dart';

/// The sheet behind the Keyboard button. Returns what closes it, for when the
/// screen it belongs to goes. `isScrollControlled` plus the sheet's own inset
/// padding keeps the remote behind it from resizing when the keyboard opens.
VoidCallback showKeyboardSheet(BuildContext context, RemoteController controller) {
  final navigator = Navigator.of(context);
  final localizations = MaterialLocalizations.of(context);
  final route = ModalBottomSheetRoute<void>(
    builder: (_) => KeyboardSheet(controller: controller),
    capturedThemes: InheritedTheme.capture(from: context, to: navigator.context),
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    modalBarrierColor: Colors.black.withValues(alpha: 0.88),
    barrierLabel: localizations.scrimLabel,
    barrierOnTapHint: localizations.scrimOnTapHint(localizations.bottomSheetLabel),
  );
  unawaited(navigator.push(route));
  return () {
    if (navigator.mounted && route.isActive) navigator.removeRoute(route);
  };
}

/// What it does is in [KeyboardSession].
class KeyboardSheet extends StatefulWidget {
  const KeyboardSheet({super.key, required this.controller});

  final RemoteController controller;

  @override
  State<KeyboardSheet> createState() => _KeyboardSheetState();
}

/// Which keyboard the phone shows.
enum _Ime { send, direct, search }

class _KeyboardSheetState extends State<KeyboardSheet> implements KeyboardField {
  static const _repeatEvery = Duration(milliseconds: 100);

  late final WebOsClient _client = widget.controller.client;
  late final String? _tv;
  late final KeyboardSession _session;
  final _input = KeyboardFieldController();
  late final _focusNode = FocusNode(onKeyEvent: _onKey);
  GlobalKey _fieldKey = GlobalKey();
  _Ime? _ime;
  ModalRoute<Object?>? _route;
  Future<void Function()>? _watch;
  final _clock = clock.stopwatch()..start();
  final _timers = <Timer>[];
  Timer? _repeat;
  int? _eventOffset;

  bool get _open => mounted && (_route?.isActive ?? true);

  @override
  void initState() {
    super.initState();
    _tv = TvStore.activeId(_client.prefs);
    _session = KeyboardSession(
      mode: KeyboardMode.load(_client.prefs),
      searchOnly: TypingSupport.isRefused(_client.prefs),
      field: this,
      run: (op, done) => unawaited(_run(op).then(done)),
      saveMode: (mode) => unawaited(KeyboardMode.save(_client.prefs, mode)),
      now: _now,
      later: (delay, action) => _timers.add(Timer(delay, action)),
      backspaceGapMs: defaultTargetPlatform == TargetPlatform.iOS
          ? EmptyBackspace.iosGapMs
          : EmptyBackspace.repeatGapMs,
    );
    _input
      ..onTyped = _session.textChanged
      ..onEmptyBackspace = (() => _session.emptyBackspace(BackspaceSource.ime))
      ..onEnter = _session.action
      ..pinCaret = () => _session.direct;
    _watch = _client.watchKeyboard((focus, moved) {
      if (_open) _session.focusChanged(focus, moved: moved);
    });
    // A firmware update lifts the refusal; the version is read now, so the sheet
    // leaves search mode on its own when the TV reports a new one.
    unawaited(_client.refreshSoftwareVersion().then((_) {
      if (_open && !TypingSupport.isRefused(_client.prefs)) _session.refusalLifted();
    }));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    // The subscription may still be waiting for the session when the sheet
    // goes; it is cancelled as soon as it exists.
    unawaited(_watch?.then((cancel) => cancel()));
    _repeat?.cancel();
    for (final timer in _timers) {
      timer.cancel();
    }
    _input.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  int _now() => _clock.elapsedMilliseconds;

  // A key event's own time: a stutter would otherwise look like a held key let go. Its clock
  // is another one than ours, so the least delayed event so far maps the two.
  int _timeOf(KeyEvent event) {
    // Android's engine hands the event's milliseconds over labelled as microseconds
    final stamp = defaultTargetPlatform == TargetPlatform.android
        ? event.timeStamp.inMicroseconds
        : event.timeStamp.inMilliseconds;
    final now = _now();
    if (stamp == 0) return now;
    _eventOffset = min(_eventOffset ?? now - stamp, now - stamp);
    return stamp + _eventOffset!;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) _session.action();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace &&
        event is! KeyUpEvent &&
        _input.typed.isEmpty &&
        _session.emptyBackspace(BackspaceSource.key, _timeOf(event))) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<TypeResult> _run(TypeOp op) async {
    // Work left from a closed sheet must not reach a TV picked since
    if (TvStore.activeId(_client.prefs) != _tv) {
      return const TypeFailed('Typing stopped, you switched TV');
    }
    // In standby a TV can keep the socket open and answer every call with success
    if (await _client.confirmedOff()) return const TypeFailed('The TV is off');
    TypeResult result;
    try {
      result = switch (op) {
        InsertOp(:final text) => await _client.typeText(text),
        SendDraftOp(:final text) => await _client.typeText(text),
        DeleteOp(:final count) => await _client.deleteCharacters(count, closed: () => !_open),
        EnterOp() => await _client.sendEnterKey(),
        SearchOp(:final text) => await _search(text),
      };
    } catch (e) {
      result = TypeFailed('$e');
    }
    // Marked even when the sheet is gone, so the next open goes straight to search
    if (result is TypeRefused) await TypingSupport.markRefused(_client.prefs);
    return result;
  }

  Future<TypeResult> _search(String text) async => switch (await _client.openInBrowser(text)) {
        Success() => const Typed(),
        NeedsPairing() => const TypeNeedsPairing(),
        CmdError(:final message, :final shown) =>
          TypeFailed(isSsapPermissionError(message) ? keyboardLinkLine : shown),
      };

  // KeyboardField

  @override
  String get text => _input.typed;

  @override
  int get composingStart => _input.composingStart;

  @override
  int get composingEnd => _input.composingEnd;

  @override
  void replace(String text) {
    if (mounted) _input.replace(text);
  }

  @override
  void render() {
    if (mounted) setState(() {});
  }

  @override
  void close() {
    final route = _route;
    if (!_open || route == null) return;
    route.isCurrent ? Navigator.of(context).pop() : Navigator.of(context).removeRoute(route);
  }

  @override
  void failed(String message) {
    if (!_open) widget.controller.toast(message);
  }

  void _holdBackspace() {
    Haptics.medium();
    if (_session.clearField(_client.keyboardTextLength)) return;
    _session.backspaceButton();
    _repeat = Timer.periodic(_repeatEvery, (_) => _session.backspaceButton());
  }

  void _releaseBackspace() {
    _repeat?.cancel();
    _repeat = null;
  }

  void _tap(VoidCallback action) {
    Haptics.light();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final media = MediaQuery.of(context);
    final status = _session.status;
    return Padding(
      padding: EdgeInsets.only(bottom: max(media.viewInsets.bottom, media.viewPadding.bottom)),
      child: SingleChildScrollView(
        reverse: true,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (status != null) _statusCard(theme, status),
            Material(
              key: const Key('keyboard_card'),
              color: theme.circleBtnBg,
              borderRadius: BorderRadius.circular(23),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!_session.searchOnly) _modes(theme),
                  _fieldRow(theme),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusCard(ThemeConfig theme, KeyboardStatus status) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: theme.circleBtnBg,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              status.text,
              key: const Key('keyboard_note'),
              style: TextStyle(
                fontSize: 14,
                height: 1.3,
                letterSpacing: 0,
                color: status.isError ? const Color(0xFFE05555) : theme.secondaryText,
              ),
            ),
          ),
        ),
      );

  Widget _modes(ThemeConfig theme) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
        child: Material(
          color: theme.windowBg,
          borderRadius: BorderRadius.circular(17),
          // Larger than this the two names no longer fit beside each other
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.5,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _mode(theme, KeyboardMode.send, 'ic_kb_pen', 'Type and send'),
                  _mode(theme, KeyboardMode.direct, 'ic_kb_tv', 'Direct'),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _mode(ThemeConfig theme, KeyboardMode mode, String icon, String label) {
    final selected = _session.mode == mode;
    final color = selected ? theme.btnAccentText : theme.secondaryText;
    void pick() => _tap(() => _session.switchMode(mode));
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        onTap: pick,
        excludeSemantics: true,
        child: Material(
          key: Key('keyboard_mode_${mode.pref}'),
          color: selected ? theme.btnAccentBg : Colors.transparent,
          borderRadius: BorderRadius.circular(17),
          child: InkWell(
            borderRadius: BorderRadius.circular(17),
            enableFeedback: false,
            onTap: pick,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppIcon(icon, size: 22, color: color),
                    const SizedBox(width: 9),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0,
                            color: color),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fieldRow(ThemeConfig theme) {
    final buttons = _session.buttons;
    final height = max(56.0, MediaQuery.textScalerOf(context).scale(16) * 1.6);
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(
          children: [
            if (_session.direct)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: AppIcon('ic_kb_tv',
                    key: const Key('keyboard_tv'),
                    size: 22,
                    color: text.isEmpty ? theme.secondaryText : theme.primaryText),
              ),
            Expanded(child: _field(theme)),
            if (buttons == FieldButtons.keys) ...[
              _backspaceButton(theme),
              _iconButton(
                key: const Key('keyboard_enter'),
                label: 'Enter on the TV',
                onTap: () => _tap(_session.enter),
                child: AppIcon('ic_kb_enter', color: theme.primaryText),
              ),
            ] else
              _iconButton(
                key: const Key('keyboard_send'),
                label: buttons == FieldButtons.search ? 'Search on the TV' : 'Send',
                onTap: _session.sending ? null : () => _tap(_session.action),
                child: Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration:
                      const BoxDecoration(color: Color(0xFF555555), shape: BoxShape.circle),
                  child: AppIcon(buttons == FieldButtons.search ? 'ic_search' : 'ic_send',
                      // Without a new key the old icon stays up until the other has loaded
                      key: ValueKey(buttons),
                      color: Colors.white),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // Changing the keyboard's settings on an open connection does nothing on either platform, so
  // each kind gets a new text field, which connects afresh.
  void _configureIme() {
    final ime = _session.searchOnly
        ? _Ime.search
        : _session.direct
            ? _Ime.direct
            : _Ime.send;
    if (ime == _ime) return;
    final first = _ime == null;
    _ime = ime;
    if (first) return;
    _fieldKey = GlobalKey();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final Object? field = _fieldKey.currentState;
      if (field is TextSelectionGestureDetectorBuilderDelegate) {
        field.editableTextKey.currentState?.requestKeyboard();
        _input.refresh();
      }
    });
  }

  Widget _field(ThemeConfig theme) {
    _configureIme();
    final direct = _ime == _Ime.direct;
    final style = TextStyle(fontSize: 16, letterSpacing: 0, color: theme.primaryText);
    final placeholder = _session.placeholder;
    _input.emptyLabel = placeholder;
    return Stack(
      children: [
        if (text.isEmpty)
          Positioned.fill(
            child: ExcludeSemantics(
              child: Align(
                alignment: Alignment.centerLeft,
                // Shrinks on a narrow phone with large text instead of being cut off
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(placeholder,
                      maxLines: 1, style: style.copyWith(color: theme.secondaryText)),
                ),
              ),
            ),
          ),
        // More than one line to Flutter, so that a line break reaches the controller, but
        // never wrapping: it scrolls sideways like a one-line field.
        LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: box.maxWidth),
              child: IntrinsicWidth(
                child: TextField(
                  key: _fieldKey,
                  controller: _input,
                  focusNode: _focusNode,
                  autofocus: true,
                  expands: true,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.center,
                  style: style,
                  decoration: const InputDecoration(
                    isCollapsed: true,
                    filled: false,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                  keyboardType: direct ? TextInputType.multiline : TextInputType.text,
                  textInputAction: switch (_ime!) {
                    _Ime.send => TextInputAction.send,
                    // The keyboard then shows a return key
                    _Ime.direct => TextInputAction.newline,
                    _Ime.search => TextInputAction.search,
                  },
                  autocorrect: !direct,
                  // Off makes Flutter ask Android for a password keyboard, which has no swipe
                  // typing, voice input or CJK
                  enableSuggestions: !direct || defaultTargetPlatform == TargetPlatform.android,
                  smartQuotesType: direct ? SmartQuotesType.disabled : SmartQuotesType.enabled,
                  smartDashesType: direct ? SmartDashesType.disabled : SmartDashesType.enabled,
                  onEditingComplete: () => _tap(_session.action),
                  contextMenuBuilder: _contextMenu,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _contextMenu(BuildContext context, EditableTextState state) {
    if (SystemContextMenu.isSupportedByField(state)) {
      return SystemContextMenu.editableText(editableTextState: state);
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: [
        for (final item in state.contextMenuButtonItems)
          if (text.isNotEmpty || item.type != ContextMenuButtonType.selectAll) item,
      ],
    );
  }

  Widget _iconButton({
    required String label,
    required VoidCallback? onTap,
    required Widget child,
    Key? key,
    VoidCallback? onLongPress,
    VoidCallback? onSemanticsLongPress,
    Map<CustomSemanticsAction, VoidCallback>? actions,
    String? longPressHint,
  }) =>
      Semantics(
        key: key,
        container: true,
        button: true,
        label: label,
        onTap: onTap,
        onLongPress: onSemanticsLongPress,
        onLongPressHint: longPressHint,
        customSemanticsActions: actions,
        excludeSemantics: true,
        child: InkResponse(
          radius: 24,
          enableFeedback: false,
          onTap: onTap,
          onLongPress: onLongPress,
          child: SizedBox(width: 48, height: 48, child: Center(child: child)),
        ),
      );

  Widget _backspaceButton(ThemeConfig theme) {
    const clear = "Clear the TV's field";
    // TalkBack names the long press; VoiceOver only offers it as an action of its own
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    void hold() {
      _holdBackspace();
      _releaseBackspace();
    }

    return Listener(
      onPointerUp: (_) => _releaseBackspace(),
      onPointerCancel: (_) => _releaseBackspace(),
      child: _iconButton(
        key: const Key('keyboard_backspace'),
        label: 'Backspace on the TV',
        onTap: () => _tap(_session.backspaceButton),
        onLongPress: _holdBackspace,
        onSemanticsLongPress: ios ? null : hold,
        longPressHint: ios ? null : clear,
        actions: ios ? {const CustomSemanticsAction(label: clear): hold} : null,
        child: AppIcon('ic_kb_backspace', color: theme.primaryText),
      ),
    );
  }
}
