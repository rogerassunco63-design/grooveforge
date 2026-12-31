/// Stands in where there is no native code, on the web.
class DesktopBand {
  DesktopBand._();

  static final DesktopBand instance = DesktopBand._();

  bool get isSupported => false;
  Future<int> load(String path, double gain) async => -1;
  void unload(int id) {}
  void setProgram(int id, int channel, int bank, int program) {}
  void setControl(int id, int channel, int control, int value) {}
  void playNote(int id, int channel, int key, int velocity) {}
  void setGain(double gain) {}
  int get renderAddress => 0;
}
