import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('com.meusic.app/window_flags');

Future<void> setWindowKeepAwake(bool enabled) async {
  try {
    await _channel.invokeMethod<void>('setKeepScreenOn', enabled);
  } on MissingPluginException {
    // The Android channel is absent in widget tests and on other platforms.
  } on PlatformException catch (error) {
    debugPrint('Could not set the keep-screen-on flag: ${error.code}');
  }
}
