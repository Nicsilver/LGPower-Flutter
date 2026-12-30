import '../net/picture_modes.dart';
import '../net/webos_client.dart';
import 'button_actions.dart';
import 'button_layout.dart';
import 'input_choices.dart';

/// What to draw for a stored id. [missing] is true when the TV no longer has the
/// app or input, or this version does not know the id at all ([unknown]).
typedef ResolvedAction = ({RemoteAction action, bool missing, bool unknown});

/// Finds the action behind a stored id without asking the TV. Once the TV's own
/// list of apps is [installed], that is what says whether an app is still there;
/// until then the saved names do.
class ActionFinder {
  ActionFinder({
    required this.client,
    required this.tvId,
    required this.layout,
    required this.hasIr,
    this.installed,
  });

  final WebOsClient client;
  final String? tvId;
  final ButtonLayout layout;
  final bool hasIr;
  final Map<String, String>? installed;

  late final _shortcuts = {for (final app in client.loadShortcuts(tvId)) app.id: app.title};
  late final _cachedInputs = client.cachedInputs(tvId);
  late final _inputs = {for (final input in inputChoices(_cachedInputs)) input.id: input.label};
  late final _pictures = {for (final mode in PictureModeMemory(client.prefs, tvId).known) mode.$1: mode.$2};

  /// A stored id is never invisible: one that cannot be drawn gets a
  /// placeholder.
  ResolvedAction resolve(String id) {
    final action = ButtonActions.find(
      id,
      hasIr: hasIr,
      appTitle: (app) => installed?[app] ?? layout.names[id] ?? _shortcuts[app],
      inputLabel: (input) => _inputs[input] ?? layout.names[id],
      pictureLabel: (mode) => _pictures[mode] ?? layout.names[id],
    );
    if (action == null) return (action: _unknown(id), missing: true, unknown: true);
    return (action: action, missing: _gone(id), unknown: false);
  }

  bool _gone(String id) {
    if (id.startsWith(ButtonActions.appPrefix)) {
      return installed != null && !installed!.containsKey(id.substring(ButtonActions.appPrefix.length));
    }
    if (id.startsWith(ButtonActions.inputPrefix)) {
      return _cachedInputs.isNotEmpty && !_inputs.containsKey(id.substring(ButtonActions.inputPrefix.length));
    }
    return false;
  }

  static RemoteAction _unknown(String id) => RemoteAction(
    id,
    'Unknown button',
    ActionGroup.tv,
    const WordActionIcon('?'),
    (_) {},
    label: 'Unknown',
  );
}
