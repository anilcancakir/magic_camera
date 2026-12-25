import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui';

import 'package:web/web.dart' as web;

import '../camera_failure.dart';
import '../camera_picture.dart';
import 'browser.dart';
import 'web_recording.dart';

/// Torch, zoom, exposure and focus of a camera track, as far as this browser
/// has them for this camera. Many have none.
class WebControls {
  WebControls(this._track)
    : _capabilities = has(_track, 'getCapabilities')
          ? _track.getCapabilities()
          : JSObject();

  final web.MediaStreamTrack _track;
  final JSObject _capabilities;

  /// Everything that was set, since the browser forgets what it is not told
  /// again.
  final Map<String, Object> _set = <String, Object>{};

  late final (double, double)? _zoom = _range('zoom');
  late final (double, double)? _exposure = _range('exposureCompensation');
  late final Set<String> _focusModes = <String>{
    if (_capabilities.getProperty<JSAny?>('focusMode'.toJS)?.dartify()
        case final List<Object?> modes)
      ...modes.cast(),
  };

  /// What the browser calls the plain picture: 1 on a phone, 100 for many a
  /// webcam, which counts in percent.
  double get _plainZoom {
    final double least = _zoom!.$1;

    return least < 10 ? 1 : least;
  }

  bool get _hasTorch =>
      _capabilities.getProperty<JSAny?>('torch'.toJS)?.dartify() == true;

  bool get _hasFocusPoint =>
      _focusModes.contains('single-shot') &&
      has(mediaDevices!.getSupportedConstraints(), 'pointsOfInterest');

  bool get _hasFocusLock => _focusModes.contains('manual');

  CameraAbilities get abilities {
    final (double, double)? zoom = _zoom;
    final (double, double) exposure = _exposure ?? (0, 0);

    return CameraAbilities(
      torch: _hasTorch,
      focusPoint: _hasFocusPoint,
      focusLock: _hasFocusLock,
      video: WebRecording.typeFor(withSound: false) != null,
      minZoom: zoom == null ? 1 : zoom.$1 / _plainZoom,
      maxZoom: zoom == null ? 1 : zoom.$2 / _plainZoom,
      minExposure: exposure.$1,
      maxExposure: exposure.$2,
    );
  }

  (double, double)? _range(String name) {
    final Object? range = _capabilities
        .getProperty<JSAny?>(name.toJS)
        ?.dartify();
    if (range case {'min': final num min, 'max': final num max}
        when min < max) {
      return (min.toDouble(), max.toDouble());
    }

    return null;
  }

  Future<void> set({
    bool? torch,
    double? zoom,
    double? exposure,
    Offset? focus,
    bool? focusLocked,
  }) async {
    // All of it is possible, or nothing of it is done.
    final Map<String, Object> wanted = <String, Object>{
      ..._set,
      if (torch != null) 'torch': _if(_hasTorch, torch, 'torch'),
      if (zoom != null) 'zoom': _browserZoom(zoom),
      if (exposure != null)
        'exposureCompensation': _if(_exposure != null, exposure, 'exposure'),
      if (focus != null || focusLocked != null)
        ..._focus(focus, isLocked: focusLocked ?? false),
    };

    try {
      // One set with these alone: Chrome refuses them beside a size.
      await settled(
        _track.applyConstraints(
          <String, Object>{
                'advanced': <Object>[wanted],
              }.jsify()!
              as web.MediaTrackConstraints,
        ),
      );
    } on BrowserError catch (error) {
      throw CameraException(CameraFailure.failed, '$error');
    }
    _set
      ..clear()
      ..addAll(wanted);
  }

  double _browserZoom(double zoom) {
    final (double least, double most) = _if(_zoom != null, _zoom, 'zoom')!;

    return (zoom * _plainZoom).clamp(least, most);
  }

  static T _if<T>(bool isPossible, T value, String what) {
    if (isPossible) return value;

    throw CameraException(
      CameraFailure.unsupported,
      'This camera has no $what in this browser.',
    );
  }

  /// Without a lock the camera goes on focusing at the point. With one and a
  /// point it focuses there once and stays, with one alone it stays as it is.
  Map<String, Object> _focus(Offset? point, {required bool isLocked}) {
    final List<String> modes = switch ((isLocked, point)) {
      (true, null) => const <String>['manual'],
      (true, _) => const <String>['single-shot'],
      (false, _) => const <String>['continuous', 'single-shot'],
    };
    final String? mode = modes.where(_focusModes.contains).firstOrNull;
    final bool isPossible =
        mode != null &&
        (point == null || _hasFocusPoint) &&
        (!isLocked || _hasFocusLock);

    return <String, Object>{
      'focusMode': _if(isPossible, mode ?? '', 'such focus'),
      if (point != null)
        'pointsOfInterest': <Object>[
          <String, Object>{'x': point.dx, 'y': point.dy},
        ],
    };
  }
}
