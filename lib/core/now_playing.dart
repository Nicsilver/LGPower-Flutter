import '../net/webos_client.dart';
import 'input_choices.dart';

/// One hand's top line: [title] in large, [detail] under it.
typedef NowLine = ({String title, String detail});

const noNowLine = (title: '', detail: '');

const homeApp = 'com.webos.app.home';

final _hdmiApp = RegExp(r'^com\.webos\.app\.hdmi(\d)$');

/// A name for [appId] that is fit to show: what the TV calls it in [known], else
/// what it calls the input, else nothing. An id is never shown.
String? appName(String appId, Map<String, String> known, List<InputSource> inputs) {
  if (appId == homeApp) return 'Home screen';
  final name = known[appId];
  if (name != null) return name;
  if (appId == liveTvApp) return 'Live TV';
  final port = _hdmiApp.firstMatch(appId)?.group(1);
  if (port == null) return null;
  return inputs.where((i) => i.id == 'HDMI_$port').firstOrNull?.label ?? 'HDMI $port';
}

List<Map<dynamic, dynamic>> _mediaEntries(Map<String, dynamic>? media) {
  final list = media?['foregroundAppInfo'];
  return list is List ? list.whereType<Map<dynamic, dynamic>>().toList() : const [];
}

String? _appId(Map<dynamic, dynamic>? entry) {
  final id = entry?['appId'];
  return id is String && id.isNotEmpty ? id : null;
}

/// "Playing", "Paused" or nothing.
String _playState(Iterable<Map<dynamic, dynamic>> entries) {
  final states = [for (final e in entries) e['playState']];
  if (states.contains('playing')) return 'Playing';
  return states.contains('paused') ? 'Paused' : '';
}

/// The app in front: what the TV names as such, else the one it says is playing
/// something.
String? frontApp(Map<String, dynamic>? foreground, Map<String, dynamic>? media) =>
    _appId(foreground) ??
    _appId(_mediaEntries(media).where((e) => _playState([e]).isNotEmpty).firstOrNull);

/// [on] is null until the TV has said whether it is. [name] is null when nothing
/// fit to show is known about the app in front.
NowLine nowLine(bool? on, String? appId, String? name, Map<String, dynamic>? media) {
  if (on == null) return noNowLine;
  if (!on) return (title: 'TV is off', detail: '');
  if (appId == null) return noNowLine;
  if (appId == homeApp) return (title: 'Home screen', detail: '');
  final state = _playState(_mediaEntries(media).where((e) => _appId(e) == appId));
  return name != null ? (title: name, detail: state) : (title: state, detail: '');
}
