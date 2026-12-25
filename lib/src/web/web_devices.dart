import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../camera_device.dart';
import 'browser.dart';
import 'browser_words.dart';

/// The cameras the browser knows of. Before the permission it names one at
/// most, without an id and a name.
Future<List<CameraDevice>> webCameras() async {
  final JSArray<web.MediaDeviceInfo> devices = await settled(
    mediaDevices!.enumerateDevices(),
  );

  return <CameraDevice>[
    for (final web.MediaDeviceInfo device in devices.toDart)
      if (device.kind == 'videoinput')
        CameraDevice(
          id: device.deviceId,
          name: device.label,
          lens: lensOf(_facingMode(device), device.label),
        ),
  ];
}

/// Firefox does not have it.
String? _facingMode(web.MediaDeviceInfo device) {
  if (!has(device, 'getCapabilities')) return null;

  final JSObject? capabilities = device.callMethod<JSObject?>(
    'getCapabilities'.toJS,
  );
  final Object? modes = capabilities
      ?.getProperty<JSAny?>('facingMode'.toJS)
      ?.dartify();

  return modes is List<Object?> ? modes.firstOrNull as String? : null;
}

/// How the permission stands, `undetermined` where the browser cannot say.
Future<CameraPermission> webPermission(CameraPermissionKind kind) async {
  if (!has(web.window.navigator, 'permissions')) {
    return CameraPermission.undetermined;
  }

  try {
    final web.PermissionStatus status = await settled(
      web.window.navigator.permissions.query(
        <String, String>{'name': kind.name}.jsify()! as JSObject,
      ),
    );

    return switch (status.state) {
      'granted' => CameraPermission.granted,
      'denied' => CameraPermission.denied,
      _ => CameraPermission.undetermined,
    };
  } on BrowserError {
    // A browser that does not know the name of this permission.
    return CameraPermission.undetermined;
  }
}

/// Shows the browser's question, and gives back at once what it hands out.
Future<CameraPermission> askWebPermission(CameraPermissionKind kind) async {
  final bool isCamera = kind == CameraPermissionKind.camera;
  try {
    final web.MediaStream stream = await settled(
      mediaDevices!.getUserMedia(
        web.MediaStreamConstraints(
          video: isCamera.toJS,
          audio: (!isCamera).toJS,
        ),
      ),
    );
    for (final web.MediaStreamTrack track in stream.getTracks().toDart) {
      track.stop();
    }

    return CameraPermission.granted;
  } on BrowserError catch (error) {
    if (error.name == 'NotAllowedError') return CameraPermission.denied;

    throw error.asCameraException;
  }
}
