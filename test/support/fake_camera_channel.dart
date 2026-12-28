import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The native half on the `magic_camera` channel: answers the calls and reports
/// about an opening the way the Kotlin and Swift code does.
class FakeCameraChannel {
  FakeCameraChannel(this._messenger) {
    _messenger.setMockMethodCallHandler(_channel, _answer);
  }

  static const MethodChannel _channel = MethodChannel('magic_camera');

  final TestDefaultBinaryMessenger _messenger;

  /// Every call that reached the platform, in order.
  final List<MethodCall> calls = <MethodCall>[];

  /// Holds the answer to a method until its completer completes.
  final Map<String, Completer<void>> gates = <String, Completer<void>>{};

  /// What a method answers instead of the usual.
  final Map<String, Object?> answers = <String, Object?>{};

  /// The error code a method fails with.
  final Map<String, String> errors = <String, String>{};

  /// Whether a camera was ever asked for before the last one was released.
  bool overlapped = false;

  int? _open;

  List<String> get methods => <String>[
    for (final MethodCall call in calls) call.method,
  ];

  Map<Object?, Object?> lastOf(String method) =>
      calls.lastWhere((MethodCall call) => call.method == method).arguments
          as Map<Object?, Object?>;

  int get lastId => lastOf('open')['id']! as int;

  /// The key of the last opening's detector of [kind].
  String keyOf(String kind) {
    final List<Object?> detectors =
        lastOf('open')['detectors']! as List<Object?>;

    return detectors.cast<Map<Object?, Object?>>().firstWhere(
          (Map<Object?, Object?> detector) => detector['kind'] == kind,
        )['key']!
        as String;
  }

  Future<Object?> _answer(MethodCall call) async {
    calls.add(call);
    if (call.method == 'open') {
      if (_open != null) overlapped = true;
      _open = lastId;
    }

    await gates[call.method]?.future;
    final String? error = errors[call.method];
    if (error != null) {
      if (call.method == 'open') _open = null;
      throw PlatformException(code: error);
    }
    if (call.method == 'close') _open = null;

    if (answers.containsKey(call.method)) return answers[call.method];

    return switch (call.method) {
      'open' => <String, Object?>{
        'textureId': 7,
        'width': 1080,
        'height': 1920,
        'quarterTurns': 1,
        'mirrored': false,
        'cameraId': '0',
        'lens': 'back',
        'abilities': <String, Object?>{
          'torch': true,
          'flash': true,
          'focusPoint': true,
          'focusLock': true,
          'video': true,
          'minZoom': 1,
          'maxZoom': 8.0,
          'minExposure': -2.0,
          'maxExposure': 2.0,
        },
      },
      'cameras' => <Object?>[
        <String, Object?>{'id': '0', 'name': 'Back', 'lens': 'back'},
        <String, Object?>{'id': '1', 'name': 'Front', 'lens': 'front'},
      ],
      'permission' => 'undetermined',
      'capture' => <String, Object?>{
        'path': '/cache/photo.jpg',
        'width': 1080,
        'height': 1920,
      },
      'stopRecording' => <String, Object?>{
        'path': '/cache/video.mp4',
        'width': 1080,
        'height': 1920,
        'duration': 1000,
      },
      _ => null,
    };
  }

  Future<void> code(String value, {String format = 'qr', int? id}) =>
      report('result', <String, Object?>{
        'id': id ?? lastId,
        'detector': keyOf('codes'),
        'codes': <Object?>[
          <String, Object?>{
            'value': value,
            'format': format,
            'bounds': <String, Object?>{
              'left': 0.4,
              'top': 0.4,
              'width': 0.2,
              'height': 0.2,
            },
            'corners': <Object?>[0.4, 0.4, 0.6, 0.4],
          },
        ],
      });

  Future<void> report(String method, Map<String, Object?> arguments) =>
      _messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        null,
      );
}
