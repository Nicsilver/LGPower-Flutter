import '../net/webos_client.dart' show InputSource;

const liveTvApp = 'com.webos.app.livetv';

final _tunerId = RegExp(r'^((live|a|d)?tv(_?\d+)?|tuner.*|antenna.*)$', caseSensitive: false);

/// The Input picker's rows. The antenna is an app to webOS and not in its input
/// list, so it is put on top here, unless a TV does list its tuner. Its label is
/// no sign of that: an HDMI input can be named TV.
List<InputSource> inputChoices(List<InputSource> inputs) =>
    inputs.any((i) => i.appId == liveTvApp || _tunerId.hasMatch(i.id))
    ? inputs
    : [const InputSource(liveTvApp, 'TV', liveTvApp), ...inputs];
