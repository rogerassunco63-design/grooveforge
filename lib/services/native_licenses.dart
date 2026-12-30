import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

/// Licences of the native code compiled into the app, added to the list
/// the Credits dialog opens (Flutter's licence page). Dart packages are
/// listed there on their own; C and C++ code built into the native
/// libraries is not, so each one whose licence asks for its notice to ship
/// with the binaries is registered here.
///
/// The texts are read from the vendored sources themselves (declared as
/// assets in pubspec.yaml), so the notice shown is the one in the tree.
void registerNativeLicenses() {
  LicenseRegistry.addLicense(_ymfm);
  LicenseRegistry.addLicense(_sfizz);
  LicenseRegistry.addLicense(_signalsmith);
}

/// ymfm by Aaron Giles (BSD-3-Clause): the YM2612 and YM3812 cores of the
/// Chip module.
Stream<LicenseEntry> _ymfm() async* {
  final text =
      await rootBundle.loadString('native_audio/third_party/ymfm/LICENSE');
  yield LicenseEntryWithLineBreaks(const ['ymfm'], text);
}

/// sfizz (BSD-2-Clause): the engine behind SFZ instruments, on Android.
Stream<LicenseEntry> _sfizz() async* {
  final text =
      await rootBundle.loadString('native_audio/third_party/sfizz/LICENSE');
  yield LicenseEntryWithLineBreaks(const ['sfizz'], text);
}

/// Signalsmith Stretch and Linear (MIT): the player's tempo and key.
Stream<LicenseEntry> _signalsmith() async* {
  final text = await rootBundle
      .loadString('native_audio/third_party/signalsmith/LICENSE.txt');
  yield LicenseEntryWithLineBreaks(const ['Signalsmith Stretch'], text);
}
