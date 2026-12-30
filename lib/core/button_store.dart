import 'prefs.dart';

/// The full remote's buttons as saved on the phone.
class ButtonStore {
  ButtonStore._();

  static const _editing = 'edit_buttons';

  static bool editingOn(Prefs prefs) => prefs.getBool(_editing) ?? false;

  static void setEditingOn(Prefs prefs, bool on) {
    prefs.setBool(_editing, on);
  }
}
