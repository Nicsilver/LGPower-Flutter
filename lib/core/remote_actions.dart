/// What a button on the remote may ask the screen to do. Each call gives its own
/// haptic tick, so a button never adds one.
abstract interface class RemoteActions {
  /// A key on the pointer socket.
  void press(String key);

  /// PLAY or PAUSE by itself, which the Play/Pause button then goes on from.
  void playKey(String key);

  void power();
  void powerIr();
  void playPause();
  void toggleMute();
  void stepVolume(bool up);
  void stepBrightness(bool up);
  void channel(bool up);
  void liveTv();
  void launchApp(String appId, String title);
  void switchInput(String inputId);
  void screenOff();
  void setSoundMode(String mode);
  void setPictureMode(String mode);
  void openInputs();
  void openKeyboard();
  void openPictureModes();
  void openSoundModes();
  void openColorKeys();
  void openMediaKeys();
  void openNumpad();
  void openServiceMenu();
}
