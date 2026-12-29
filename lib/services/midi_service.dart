import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_midi_command/flutter_midi_command.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Outcome of asking [MidiService] to look for Bluetooth LE MIDI devices.
///
/// The device picker uses it to tell the musician why a wireless controller
/// does not show up, since the cause is almost always outside the app.
enum BleScanStatus {
  /// The scan is running; discovered devices join [MidiService.devices].
  scanning,

  /// This platform cannot discover BLE MIDI from inside the app. On Linux
  /// and Windows the device is paired in the system settings instead and
  /// then appears like any other MIDI port.
  unsupported,

  /// The user refused the Bluetooth permission.
  permissionDenied,

  /// The permission was refused for good; only the system settings can
  /// grant it now.
  permissionPermanentlyDenied,

  /// The Bluetooth radio is switched off.
  bluetoothOff,
}

/// A wrapper service around [FlutterMidiCommand] to manage hardware connections.
class MidiService {
  final MidiCommand _midiCommand = MidiCommand();
  StreamSubscription<MidiPacket>? _rxSubscription;
  StreamSubscription<String>? _setupSubscription;

  Function(MidiPacket)? onMidiDataReceived;

  final Set<String> _knownDeviceIds = {};
  final Set<String> _blacklistedDeviceNames = {}; // Session-local blacklist
  final StreamController<MidiDevice> _newDeviceController =
      StreamController<MidiDevice>.broadcast();

  Stream<MidiDevice> get onNewDeviceDetected => _newDeviceController.stream;

  /// Fires whenever the list of MIDI devices may have changed: a device was
  /// plugged, unplugged, or found by a Bluetooth scan.
  final StreamController<void> _devicesChangedController =
      StreamController<void>.broadcast();

  /// Lets a device list refresh itself without polling.
  Stream<void> get onDevicesChanged => _devicesChangedController.stream;

  Timer? _pollingTimer;

  /// Number of callers that currently want a Bluetooth scan running: the
  /// device picker and the background reconnect each hold one. The scan
  /// stops only when the last one lets go, because stopping it also makes
  /// the plugin forget every device it discovered.
  int _bleScanHolders = 0;

  /// Whether the background reconnect scan currently holds the scan.
  bool _reconnectScanActive = false;

  /// When the background reconnect scan last (re)started the platform scan.
  DateTime? _reconnectScanStartedAt;

  /// Periodically checks whether the last used Bluetooth controller is
  /// connected, and keeps a scan running while it is not. A controller is
  /// often switched on long after the app, so a single search window at
  /// startup is not enough.
  Timer? _bleWatchTimer;

  /// Prevents overlapping runs of [_checkBluetoothReconnect].
  bool _checkingBluetooth = false;

  /// Whether the app is in the foreground. The reconnect search pauses in
  /// the background so a forgotten app does not keep the radio busy.
  bool _appInForeground = true;

  /// Follows the app going to the background and coming back.
  AppLifecycleListener? _lifecycleListener;

  /// The controllers the player connected, by name, with the type each had.
  /// They are all connected again whenever they are present.
  ///
  /// Names, because a USB device gets another id each time it is plugged in.
  final Map<String, String> _remembered = {};

  /// Names of the [_remembered] controllers, for choosing which one plays a
  /// sound.
  final ValueNotifier<List<String>> controllers = ValueNotifier(const []);

  /// Names of the controllers whose sustain pedal works the wrong way round:
  /// held when released. Makers wire pedals one way or the other.
  final ValueNotifier<Set<String>> invertedPedals = ValueNotifier(const {});

  /// Preference key of [invertedPedals].
  static const String _invertedPedalsKey = 'midi_inverted_pedals';

  /// Name of each device opened in this session, by id.
  final Map<String, String> _namesById = {};

  /// Pending look at the device list, see [_scheduleRescan].
  Timer? _rescanTimer;

  /// Device type the plugin reports for a device found by a BLE scan.
  static const String bleDeviceType = 'BLE';

  /// Device type Android reports for a Bluetooth device the system has
  /// bonded with and that is already connected over GATT.
  static const String bondedDeviceType = 'bonded';

  /// Preference key of [_remembered], as a JSON object.
  static const String _rememberedKey = 'midi_controllers';

  /// Preference keys of the single controller older versions remembered.
  static const String _lastDeviceNameKey = 'last_midi_device_name';
  static const String _lastDeviceTypeKey = 'last_midi_device_type';

  /// How often the reconnect watch checks the last Bluetooth controller.
  static const Duration _bleWatchInterval = Duration(seconds: 10);

  /// How long a background scan runs before it is restarted. Android
  /// silently downgrades a scan running for 30 minutes to a mode that
  /// reports almost nothing, so it is renewed well before that.
  static const Duration _scanRefreshInterval = Duration(minutes: 5);

  /// Whether a device is being opened. The plugin takes seconds to open one,
  /// so [connect] calls wait for each other in [_connectQueue].
  bool _isConnecting = false;

  /// Ends when every [connect] asked for so far is over.
  Future<void> _connectQueue = Future.value();

  /// When each device was last tried, by name: a device that refuses is left
  /// alone for a while.
  final Map<String, DateTime> _lastAttempts = {};

  MidiService() {
    debugPrint('MidiService: Initializing...');

    // On Linux, the native stream listener can sometimes cause conflicts with the ALSA driver during connection.
    // We prefer the polling strategy for stability on Linux/Windows/macOS.
    final setupStream = _midiCommand.onMidiSetupChanged;
    if (!kIsWeb && setupStream != null && !Platform.isLinux) {
      debugPrint('MidiService: Subscribing to onMidiSetupChanged');
      _setupSubscription = setupStream.listen((event) {
        debugPrint('MidiService: onMidiSetupChanged event: $event');
        _notifyDevicesChanged();
        _handleSetupChanged(fromSetupEvent: true);
      });
    }

    if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      debugPrint('MidiService: Starting 5s polling timer for ${Platform.operatingSystem}');
      _pollingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        _notifyDevicesChanged();
        _handleSetupChanged();
      });
    }

    _midiCommand.onMidiDataReceived?.listen((packet) {
      onMidiDataReceived?.call(_withPedalFixed(packet));
    });
    
    _tryAutoConnect();
    _startBluetoothWatch();
  }

  /// Starts the periodic reconnect watch for Bluetooth controllers and
  /// pauses it while the app is in the background.
  void _startBluetoothWatch() {
    if (!supportsBluetooth) return;
    _lifecycleListener = AppLifecycleListener(
      onStateChange: _onAppLifecycleChanged,
    );
    _bleWatchTimer = Timer.periodic(
      _bleWatchInterval,
      (_) => _checkBluetoothReconnect(),
    );
  }

  /// Pauses the reconnect search in the background and runs a check as
  /// soon as the app is back, so the controller reconnects right away.
  void _onAppLifecycleChanged(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _appInForeground) return;
    _appInForeground = foreground;
    if (!foreground) {
      _endReconnectScan();
      return;
    }
    unawaited(_checkBluetoothReconnect());
  }

  /// Marks on disk that [deviceName] is being opened, or, with null, that the
  /// attempt is over. A mark found at startup means it froze the app.
  void _setHangFlagSync(String? deviceName) {
    if (kIsWeb) return;  // No filesystem on web; hang-detection is native-only.
    try {
      final path = '${Directory.systemTemp.path}/grooveforge_midi_hang.flag';
      final file = File(path);
      if (deviceName != null) {
        file.writeAsStringSync(deviceName, flush: true);
      } else {
        if (file.existsSync()) file.deleteSync();
      }
    } catch (e) {
      debugPrint('MidiService: Failed to set hang flag: $e');
    }
  }

  /// The device whose opening froze the last session, or null.
  String? _readHangFlagSync() {
    if (kIsWeb) return null; // No filesystem on web.
    try {
      final file =
          File('${Directory.systemTemp.path}/grooveforge_midi_hang.flag');
      return file.existsSync() ? file.readAsStringSync() : null;
    } catch (_) {
      return null;
    }
  }

  /// Reads the remembered controllers, or the single one an older version
  /// left.
  Future<void> _loadRemembered() async {
    final prefs = await SharedPreferences.getInstance();
    invertedPedals.value =
        (prefs.getStringList(_invertedPedalsKey) ?? const []).toSet();
    final saved = prefs.getString(_rememberedKey);
    final last = prefs.getString(_lastDeviceNameKey);
    if (saved != null) {
      _remembered.addAll((jsonDecode(saved) as Map).cast<String, String>());
    } else if (last != null) {
      _remembered[last] = prefs.getString(_lastDeviceTypeKey) ?? '';
    }
    controllers.value = _remembered.keys.toList();
  }

  /// Sets whether the pedal of [controller] is turned the other way round.
  Future<void> setPedalInverted(String controller, bool inverted) async {
    invertedPedals.value = {
      ...invertedPedals.value.where((name) => name != controller),
      if (inverted) controller,
    };
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _invertedPedalsKey,
      invertedPedals.value.toList(),
    );
  }

  /// [packet], with its pedal turned round if its controller needs it.
  MidiPacket _withPedalFixed(MidiPacket packet) {
    if (invertedPedals.value.isEmpty || !isPedal(packet.data)) return packet;
    if (!invertedPedals.value.contains(controllerOf(packet))) return packet;
    return MidiPacket(
      invertPedal(packet.data),
      packet.timestamp,
      packet.device,
    );
  }

  /// Whether [data] is a move of the sustain pedal, controller 64.
  static bool isPedal(List<int> data) =>
      data.length >= 3 && data[0] & 0xF0 == 0xB0 && data[1] == 64;

  /// The pedal move [data] the other way round: down for up. Works for a
  /// pedal with positions in between too.
  static Uint8List invertPedal(List<int> data) =>
      Uint8List.fromList(data)..[2] = 127 - data[2];

  /// Announces and saves a change to [_remembered].
  Future<void> _saveRemembered() async {
    controllers.value = _remembered.keys.toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_rememberedKey, jsonEncode(_remembered));
  }

  /// Whether [name] is to be connected as soon as it is present.
  bool _isWanted(String name) =>
      _remembered.containsKey(name) && !_blacklistedDeviceNames.contains(name);

  /// The name of the controller that sent [packet].
  String controllerOf(MidiPacket packet) =>
      _namesById[packet.device.id] ?? packet.device.name;

  /// Looks at the device list again a little later. For a change that came
  /// while another device was being opened, which nothing would announce
  /// a second time.
  void _scheduleRescan([Duration delay = const Duration(seconds: 3)]) {
    if (_rescanTimer?.isActive ?? false) return;
    _rescanTimer = Timer(delay, _handleSetupChanged);
  }

  /// Tells listeners of [onDevicesChanged] to reload the device list.
  void _notifyDevicesChanged() {
    if (_devicesChangedController.isClosed) return;
    _devicesChangedController.add(null);
  }

  /// Whether [device] talks to the app over Bluetooth rather than USB.
  ///
  /// Once Android has opened a BLE device it lists it as an ordinary MIDI
  /// device whose id is the Bluetooth MAC address, hence the id check.
  static bool isBluetoothDevice(MidiDevice device) {
    if (device.type == bleDeviceType) return true;
    if (device.type == bondedDeviceType) return true;
    return _macAddressPattern.hasMatch(device.id);
  }

  static final RegExp _macAddressPattern =
      RegExp(r'^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$');

  /// Re-scans the device list and auto-connects or prompts for new devices.
  ///
  /// [fromSetupEvent] is true when the platform reported a change (rather
  /// than the desktop polling timer); only then may a lost Bluetooth
  /// controller trigger a background search, so polling never keeps the
  /// radio busy.
  Future<void> _handleSetupChanged({bool fromSetupEvent = false}) async {
    if (kIsWeb) return;  // No MIDI device scanning on web.
    if (_isConnecting) {
      debugPrint('MidiService: Scan postponed, connection in progress.');
      _scheduleRescan();
      return;
    }

    final devs = await _midiCommand.devices;
    if (devs == null) return;

    final currentDeviceIds = devs.map((e) => e.id).toSet();
    
    // Remove disconnected devices from known list
    _knownDeviceIds.removeWhere((id) {
      bool removed = !currentDeviceIds.contains(id);
      if (removed) debugPrint('MidiService: Removed $id from known devices');
      return removed;
    });

    if (fromSetupEvent) {
      // React at once when a Bluetooth controller drops out, rather than
      // at the next tick of the reconnect watch.
      unawaited(_checkBluetoothReconnect());
    }

    for (var device in devs) {
      if (!_knownDeviceIds.contains(device.id)) {
        debugPrint('MidiService: New device found: ${device.id} (${device.name})');
        _knownDeviceIds.add(device.id);

        if (_isWanted(device.name)) {
          // Additional safety: don't auto-reconnect if we just tried recently
          if (device.connected) {
            debugPrint('MidiService: Device ${device.name} already connected, skipping auto-reconnect.');
            continue;
          }

          if (_isRecentAttempt(device.name)) {
            debugPrint('MidiService: Skipping rapid auto-reconnect for ${device.name} (backoff)');
            // Not "known" yet: a later look tries again after the backoff.
            _knownDeviceIds.remove(device.id);
            _scheduleRescan(_attemptBackoff);
            continue;
          }

          try {
            debugPrint('MidiService: Attempting auto-reconnect to ${device.name}...');
            await connect(device);
          } catch (e) {
            debugPrint('MidiService: Failed to auto-reconnect to ${device.name}: $e');
            // A device just plugged in may still be busy or not readable;
            // forget it so a later look retries once the backoff is over.
            _knownDeviceIds.remove(device.id);
            _scheduleRescan(_attemptBackoff);
          }
        } else if (!device.connected && device.type != bleDeviceType) {
          // A device found by a Bluetooth scan is only advertising nearby:
          // it may be a bandmate's controller. The picker lists it; a popup
          // over the rack would be noise.
          debugPrint('MidiService: Prompting for new device: ${device.name}');
          _newDeviceController.add(device);
        }
      }
    }
  }

  /// Connects the remembered controllers present at startup, one after the
  /// other.
  Future<void> _tryAutoConnect() async {
    if (kIsWeb) return; // No MIDI hardware on web.
    await _loadRemembered();

    // Check if the last session likely hung during a MIDI connection attempt
    final hung = _readHangFlagSync();
    if (hung != null) {
      debugPrint('MidiService: WARNING: Last session hung on $hung, leaving it out.');
      _blacklistedDeviceNames.add(hung);
      _setHangFlagSync(null);
    }

    final devs = await _midiCommand.devices ?? [];
    // Devices present at boot are not "new": never prompt for them later.
    _knownDeviceIds.addAll(devs.map((d) => d.id));

    for (final device in devs) {
      if (device.connected || !_isWanted(device.name)) continue;
      try {
        await connect(device);
      } catch (e) {
        debugPrint('MidiService: Initial auto-connect failed: $e');
        _knownDeviceIds.remove(device.id);
        _scheduleRescan(_attemptBackoff);
      }
    }

    // A Bluetooth controller is invisible until a scan finds it, so start
    // one; the setup listener connects it as soon as it is discovered.
    await _checkBluetoothReconnect();
  }

  /// Whether a stored device type denotes a Bluetooth device.
  static bool _isBluetoothType(String? type) =>
      type == bleDeviceType || type == bondedDeviceType;

  /// Keeps the remembered Bluetooth controllers connected.
  ///
  /// While one is not connected, a background scan runs (renewed every
  /// [_scanRefreshInterval]); when the scan has found it but connecting
  /// did not happen or failed, connecting is retried here. Once they all are
  /// connected, or there is none, the scan stops.
  Future<void> _checkBluetoothReconnect() async {
    if (!supportsBluetooth || _checkingBluetooth || _isConnecting) return;
    _checkingBluetooth = true;
    try {
      await _checkBluetoothReconnectOnce();
    } catch (e) {
      debugPrint('MidiService: Bluetooth reconnect check failed: $e');
    } finally {
      _checkingBluetooth = false;
    }
  }

  /// One pass of [_checkBluetoothReconnect].
  Future<void> _checkBluetoothReconnectOnce() async {
    final wanted = {
      for (final MapEntry(key: name, value: type) in _remembered.entries)
        if (_isBluetoothType(type) && _isWanted(name)) name,
    };
    if (wanted.isEmpty || !_appInForeground) {
      _endReconnectScan();
      return;
    }

    final devs = await _midiCommand.devices ?? [];
    wanted.removeAll(devs.where((d) => d.connected).map((d) => d.name));

    // Found by the scan but not connected yet: the setup listener only
    // tries once per discovery, so retry here ([_isRecentAttempt] adds a
    // backoff).
    for (final device in devs) {
      if (!wanted.contains(device.name) || _isRecentAttempt(device.name)) {
        continue;
      }
      debugPrint('MidiService: Reconnecting Bluetooth device ${device.name}');
      try {
        await connect(device);
        wanted.remove(device.name);
      } catch (e) {
        debugPrint('MidiService: Bluetooth reconnect failed: $e');
      }
    }

    if (wanted.isEmpty) {
      _endReconnectScan();
      return;
    }
    await _startReconnectScan();
  }

  /// How long a device is left alone after an attempt to open it.
  static const Duration _attemptBackoff = Duration(seconds: 15);

  /// Whether a connection to [deviceName] was attempted within
  /// [_attemptBackoff], so a device that refuses is not hammered.
  bool _isRecentAttempt(String deviceName) {
    final last = _lastAttempts[deviceName];
    return last != null && DateTime.now().difference(last) < _attemptBackoff;
  }

  /// Whether this platform can discover Bluetooth LE MIDI devices from
  /// inside the app. Linux and Windows pair them in the system settings,
  /// after which they show up as regular MIDI ports.
  bool get supportsBluetooth =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  /// Starts looking for Bluetooth LE MIDI devices, asking for the Bluetooth
  /// permission first when needed.
  ///
  /// Every [BleScanStatus.scanning] result must be balanced by one
  /// [stopBluetoothScan] call. Devices found are added to [devices] and
  /// announced through [onDevicesChanged].
  Future<BleScanStatus> startBluetoothScan() async {
    if (!supportsBluetooth) return BleScanStatus.unsupported;

    final permission = await _ensureBluetoothPermission();
    if (permission != BleScanStatus.scanning) return permission;

    _bleScanHolders++;
    if (_bleScanHolders > 1) return BleScanStatus.scanning;

    final started = await _startPlatformScan();
    if (started != BleScanStatus.scanning) _bleScanHolders--;
    return started;
  }

  /// Releases one hold on the Bluetooth scan taken by [startBluetoothScan].
  /// The radio stops scanning when nobody holds it any more.
  void stopBluetoothScan() {
    if (_bleScanHolders == 0) return;
    _bleScanHolders--;
    if (_bleScanHolders > 0) return;
    debugPrint('MidiService: Stopping Bluetooth scan');
    _midiCommand.stopScanningForBluetoothDevices();
  }

  /// Makes sure the app may scan for and connect to Bluetooth devices.
  ///
  /// Only Android needs this: Android 12+ asks for "Nearby devices", and
  /// on older versions the plugin requests location itself. On iOS and
  /// macOS, CoreBluetooth shows its own prompt when the scan starts.
  Future<BleScanStatus> _ensureBluetoothPermission() async {
    if (!Platform.isAndroid) return BleScanStatus.scanning;
    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
    ].request();
    if (statuses.values.every((s) => s.isGranted)) {
      return BleScanStatus.scanning;
    }
    if (statuses.values.any((s) => s.isPermanentlyDenied)) {
      return BleScanStatus.permissionPermanentlyDenied;
    }
    return BleScanStatus.permissionDenied;
  }

  /// Brings up the Bluetooth central and starts the platform scan, which
  /// only reports devices advertising the BLE MIDI service.
  Future<BleScanStatus> _startPlatformScan() async {
    debugPrint('MidiService: Starting Bluetooth scan');
    try {
      // On Android this also starts scanning when the radio is on; it
      // throws when the radio is off.
      await _midiCommand.startBluetoothCentral();
    } catch (e) {
      debugPrint('MidiService: startBluetoothCentral failed: $e');
    }
    try {
      // CoreBluetooth reports its state asynchronously; scanning before it
      // is powered on silently does nothing.
      await _midiCommand
          .waitUntilBluetoothIsInitialized()
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // Timeout: try anyway, the scan call reports a radio that is off.
    }
    if (_midiCommand.bluetoothState == BluetoothState.poweredOff) {
      return BleScanStatus.bluetoothOff;
    }
    try {
      await _midiCommand.startScanningForBluetoothDevices();
    } catch (e) {
      debugPrint('MidiService: Bluetooth scan failed: $e');
      return BleScanStatus.bluetoothOff;
    }
    return BleScanStatus.scanning;
  }

  /// Makes sure a background scan is looking for the last used Bluetooth
  /// controller, renewing it when it has run for [_scanRefreshInterval].
  /// Never prompts for a permission: if it is missing, the user has to
  /// open the device picker anyway.
  Future<void> _startReconnectScan() async {
    if (_reconnectScanActive) {
      _refreshReconnectScanIfOld();
      return;
    }
    if (Platform.isAndroid && !await Permission.bluetoothConnect.isGranted) {
      return;
    }
    _reconnectScanActive = true;
    final status = await startBluetoothScan();
    if (status != BleScanStatus.scanning) {
      // Bluetooth off, typically: the next watch tick tries again.
      _reconnectScanActive = false;
      return;
    }
    _reconnectScanStartedAt = DateTime.now();
    debugPrint('MidiService: Background scan for the last Bluetooth device');
  }

  /// Restarts the platform scan once it has run for [_scanRefreshInterval].
  /// Skipped while the device picker also scans, since restarting would
  /// briefly empty the list it shows.
  void _refreshReconnectScanIfOld() {
    final started = _reconnectScanStartedAt;
    if (started == null || _bleScanHolders != 1) return;
    if (DateTime.now().difference(started) < _scanRefreshInterval) return;
    debugPrint('MidiService: Renewing the background Bluetooth scan');
    _reconnectScanStartedAt = DateTime.now();
    unawaited(_midiCommand.startScanningForBluetoothDevices().catchError((_) {}));
  }

  /// Ends the background reconnect scan: the device is connected, the app
  /// went to the background, or the last device is no longer a Bluetooth
  /// one.
  void _endReconnectScan() {
    if (!_reconnectScanActive) return;
    _reconnectScanActive = false;
    stopBluetoothScan();
  }

  Stream<List<MidiDevice>>? get devicesStream =>
      _midiCommand.onMidiSetupChanged?.map((_) => []);

  Future<List<MidiDevice>> get devices async {
    if (kIsWeb) return [];  // flutter_midi_command has no web implementation.
    final devs = await _midiCommand.devices;
    return devs ?? [];
  }

  /// Opens [device] beside those already open, and remembers it. Waits for
  /// its turn when another one is being opened.
  Future<void> connect(MidiDevice device) {
    final turn = _connectQueue.then((_) => _open(device));
    // A device that fails must not hold up the next one.
    _connectQueue = turn.catchError((_) {});
    return turn;
  }

  /// Whether [device] is open already. Opening it twice would play each of
  /// its notes twice.
  Future<bool> _isOpen(MidiDevice device) async =>
      (await devices).any((d) => d.id == device.id && d.connected);

  /// Opens [device]; see [connect].
  Future<void> _open(MidiDevice device) async {
    if (await _isOpen(device)) return;
    _isConnecting = true;
    _lastAttempts[device.name] = DateTime.now();

    try {
      _setHangFlagSync(device.name);
      debugPrint('MidiService: connect START for ${device.name}');
      // Before opening: its first notes may come before the call returns.
      _namesById[device.id] = device.name;
      await _midiCommand
          .connectToDevice(device)
          .timeout(const Duration(seconds: 8));
      debugPrint('MidiService: connect SUCCESS for ${device.name}');

      // Once open, Android lists a BLE device as a plain one keyed by its
      // MAC address; remember it as Bluetooth so it is searched for again.
      _remembered[device.name] =
          isBluetoothDevice(device) ? bleDeviceType : device.type;
      _blacklistedDeviceNames.remove(device.name);
      await _saveRemembered();
    } catch (e) {
      debugPrint('MidiService: connect ERROR for ${device.name}: $e');
      rethrow;
    } finally {
      _setHangFlagSync(null);
      _isConnecting = false;
    }
  }

  /// Closes [device] and stops connecting it by itself. The others stay.
  Future<void> disconnect(MidiDevice device) async {
    _remembered.remove(device.name);
    _midiCommand.disconnectDevice(device);
    await _saveRemembered();
    _notifyDevicesChanged();
  }

  void dispose() {
    _pollingTimer?.cancel();
    _rescanTimer?.cancel();
    controllers.dispose();
    invertedPedals.dispose();
    _bleWatchTimer?.cancel();
    _lifecycleListener?.dispose();
    _devicesChangedController.close();
    _rxSubscription?.cancel();
    _setupSubscription?.cancel();
    _newDeviceController.close();
    _midiCommand.teardown();
  }
}
