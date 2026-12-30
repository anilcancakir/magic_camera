import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import '../tracking/object_rules.dart';
import '../window/camera_window.dart';
import 'camera_result.dart';

/// Something a session looks for in the picture while it runs.
///
/// It holds settings only, so one may be given to several sessions. A session
/// tells them apart by identity: keep the object to `mute` it or to read its
/// status. A detector is a hint, and no photo ever waits for one.
sealed class CameraDetector {
  const CameraDetector({required this.every});

  /// The shortest time between two analysed frames. A slower device takes
  /// longer; frames are dropped then and never queued.
  final Duration every;

  /// What the platform is asked for, null where it has no such detector.
  @internal
  DetectorRequest? request(String key);
}

/// Reads bar codes and QR codes.
class CodeDetector extends CameraDetector {
  const CodeDetector({
    this.formats = const <CodeFormat>{...CodeFormat.values},
    this.leaveAfter = const Duration(milliseconds: 900),
    this.readWindow,
    super.every = const Duration(milliseconds: 100),
  });

  /// A UPC-A code is an EAN-13 that starts with 0. It is reported as
  /// [CodeFormat.upcA] with 12 digits when that is in here, and as
  /// [CodeFormat.ean13] with 13 otherwise, on every platform.
  final Set<CodeFormat> formats;

  /// How long a code has to be missing before it left. A single frame without
  /// it is never enough.
  final Duration leaveAfter;

  /// Only a code whose centre is in here counts. One that cannot be placed,
  /// because its widget is not laid out, holds nothing.
  final CameraWindow? readWindow;

  @internal
  @override
  DetectorRequest request(String key) => DetectorRequest(
    key: key,
    kind: DetectorKind.codes,
    every: every,
    formats: formats,
  );

  /// The codes of [reading] in their normal form, each once, in [formats] only.
  @internal
  Set<CameraCode> codesIn(NativeReading reading) => <CameraCode>{
    for (final CameraCode code in reading.codes.map(_normalised))
      if (formats.contains(code.format)) code,
  };

  CameraCode _normalised(CameraCode code) {
    final bool isUpcA = switch (code.format) {
      CodeFormat.upcA => true,
      CodeFormat.ean13 => code.value.length == 13 && code.value.startsWith('0'),
      _ => false,
    };
    if (!isUpcA) return code;

    final String digits = code.value.length == 13
        ? code.value.substring(1)
        : code.value;
    final bool wantsUpcA = formats.contains(CodeFormat.upcA);

    return CameraCode(
      value: wantsUpcA ? digits : '0$digits',
      format: wantsUpcA ? CodeFormat.upcA : CodeFormat.ean13,
      bounds: code.bounds,
      corners: code.corners,
    );
  }
}

/// Classifies the whole picture: [LabelDetector] with what the platform knows,
/// [ModelDetector] with a model of the app.
sealed class ClassifierDetector extends CameraDetector {
  const ClassifierDetector({
    required this.appearAfter,
    required this.leaveAfter,
    required super.every,
  });

  /// How long a label has to be seen before it is present.
  final Duration appearAfter;

  /// How long it has to be missing before it is gone.
  final Duration leaveAfter;

  /// The label that counts in [reading], null when none reaches the threshold.
  @internal
  CameraLabel? labelIn(NativeReading reading);
}

/// Which of a platform's own labels count, and from which confidence.
class LabelRule {
  const LabelRule(this.labels, {required this.threshold, this.sum = false});

  /// Compared without regard to case.
  final Set<String> labels;

  /// From 0 to 1, on the scale of the one platform the rule is for.
  final double threshold;

  /// Whether the confidences are added up, for a model that spreads one idea
  /// over many narrow classes. The strongest otherwise.
  final bool sum;

  CameraLabel? _pick(List<CameraLabel> seen) {
    final Set<String> wanted = <String>{
      for (final String label in labels) label.toLowerCase(),
    };
    final List<CameraLabel> matches = <CameraLabel>[
      for (final CameraLabel label in seen)
        if (wanted.contains(label.name.toLowerCase())) label,
    ];
    final CameraLabel? strongest = _strongest(matches);
    if (strongest == null) return null;

    final double confidence = sum
        ? matches.fold(0, (double all, CameraLabel one) => all + one.confidence)
        : strongest.confidence;

    return confidence < threshold
        ? null
        : CameraLabel(strongest.name, confidence, index: strongest.index);
  }
}

/// Recognises things with the classifier the platform brings: Vision on Apple,
/// ML Kit on Android, EfficientNet-Lite0 on the web.
///
/// The three name things differently and their confidences do not compare, so
/// each has a rule of its own. Without one the detector does not run there and
/// says [DetectorIssue.unsupportedPlatform].
class LabelDetector extends ClassifierDetector {
  const LabelDetector({
    this.apple,
    this.android,
    this.web,
    super.appearAfter = const Duration(milliseconds: 300),
    super.leaveAfter = const Duration(milliseconds: 600),
    super.every = const Duration(milliseconds: 200),
  });

  /// Whether there is food in the picture. Small or badly lit food is missed
  /// often: use it to help, not to lock a shutter.
  const LabelDetector.food({
    this.apple = const LabelRule(<String>{'food'}, threshold: 0.2),
    this.android = const LabelRule(<String>{'Food'}, threshold: 0.7),
    this.web = const LabelRule(_webFood, threshold: 0.1, sum: true),
    super.appearAfter = const Duration(milliseconds: 300),
    super.leaveAfter = const Duration(milliseconds: 600),
    super.every = const Duration(milliseconds: 200),
  });

  final LabelRule? apple;
  final LabelRule? android;
  final LabelRule? web;

  /// The food among the ImageNet classes.
  static const Set<String> _webFood = <String>{
    'guacamole',
    'consomme',
    'hot pot',
    'trifle',
    'ice cream',
    'ice lolly',
    'french loaf',
    'bagel',
    'pretzel',
    'cheeseburger',
    'hotdog',
    'mashed potato',
    'head cabbage',
    'broccoli',
    'cauliflower',
    'zucchini',
    'spaghetti squash',
    'acorn squash',
    'butternut squash',
    'cucumber',
    'artichoke',
    'bell pepper',
    'cardoon',
    'mushroom',
    'granny smith',
    'strawberry',
    'orange',
    'lemon',
    'fig',
    'pineapple',
    'banana',
    'jackfruit',
    'custard apple',
    'pomegranate',
    'carbonara',
    'chocolate sauce',
    'dough',
    'meat loaf',
    'pizza',
    'potpie',
    'burrito',
    'corn',
    'espresso',
    'eggnog',
    'red wine',
  };

  LabelRule? get _rule => _here(apple: apple, android: android, web: web);

  @internal
  @override
  DetectorRequest? request(String key) => _rule == null
      ? null
      : DetectorRequest(key: key, kind: DetectorKind.labels, every: every);

  @internal
  @override
  CameraLabel? labelIn(NativeReading reading) => _rule?._pick(reading.labels);
}

/// Classifies with a model of the app, one file per platform.
class ModelDetector extends ClassifierDetector {
  const ModelDetector({
    this.apple,
    this.android,
    this.web,
    this.labels = const <String>[],
    this.match,
    this.threshold = 0.5,
    super.appearAfter = const Duration(milliseconds: 300),
    super.leaveAfter = const Duration(milliseconds: 600),
    super.every = const Duration(milliseconds: 200),
  });

  /// The asset key of an `.mlmodel` file.
  final String? apple;

  /// The asset key of a `.tflite` file.
  final String? android;

  /// The URL of a `.tflite` file.
  final String? web;

  /// The names of the model's outputs in their order, for a file that does not
  /// carry them. Without either, a class has an empty name and its index.
  final List<String> labels;

  /// The classes that count, null for all of them. A model with a class for
  /// "nothing of it" needs this.
  final Set<String>? match;

  /// From 0 to 1.
  final double threshold;

  String? get _asset => _here(apple: apple, android: android, web: web);

  @internal
  @override
  DetectorRequest? request(String key) => _asset == null
      ? null
      : DetectorRequest(
          key: key,
          kind: DetectorKind.model,
          every: every,
          asset: _asset,
        );

  @internal
  @override
  CameraLabel? labelIn(NativeReading reading) => _strongest(<CameraLabel>[
    for (final CameraLabel label in reading.labels.map(_named))
      if (label.confidence >= threshold &&
          (match?.contains(label.name) ?? true))
        label,
  ]);

  CameraLabel _named(CameraLabel label) {
    final int? index = label.index;
    if (label.name.isNotEmpty || index == null || index >= labels.length) {
      return label;
    }

    return CameraLabel(labels[index], label.confidence, index: index);
  }
}

/// Finds things and their places with a detection model of the app, one file
/// per platform. `doc/basics/detectors.md` says what a model has to look like.
///
/// Every analysed frame arrives as `ObjectsSeen`, empty ones too, and
/// `state.value.of(detector).objects` holds the last. Neither is a presence:
/// nothing enters or leaves. The state does not notify its listeners for a
/// frame.
///
/// With [follow] each thing also gets an id that stays while the camera moves:
/// `state.value.of(detector).tracks`, with `TrackConfirmed`, `TrackLeft` and
/// `TracksJoined`.
class ObjectDetector extends CameraDetector {
  const ObjectDetector({
    required this.labels,
    this.apple,
    this.android,
    this.threshold = 0.35,
    this.most = 100,
    this.readWindow,
    this.follow = false,
    this.rules,
    this.confirmSightings = 3,
    this.confirmAfter = const Duration(seconds: 1),
    this.confirmScore = 0.35,
    super.every = const Duration(milliseconds: 200),
  });

  /// Whether things are tracked over time. It costs time on every frame.
  final bool follow;

  /// Rules that take wrong finds out before they are tracked, null for none.
  /// They need [follow], which gives the size of the picture: `tracks` show
  /// what they leave, while the `objects` of each frame hold everything found.
  final ObjectRules? rules;

  /// A track is confirmed once it was found this often, over at least
  /// [confirmAfter], and once with [confirmScore] or more.
  final int confirmSightings;
  final Duration confirmAfter;
  final double confirmScore;

  /// The asset key of an `.mlmodel` file, or of a `.mlpackage.tar`.
  final String? apple;

  /// The asset key of a `.tflite` file.
  final String? android;

  /// The names of the model's classes in their order, at least one.
  final List<String> labels;

  /// From 0 to 1.
  final double threshold;

  /// The most objects of one frame, the surest ones.
  final int most;

  /// Only an object whose centre is in here counts, as a code.
  final CameraWindow? readWindow;

  String? get _asset => _here(apple: apple, android: android);

  @internal
  @override
  DetectorRequest? request(String key) {
    if (labels.isEmpty) {
      throw ArgumentError.value(labels, 'labels', 'Name the classes');
    }

    return _asset == null
        ? null
        : DetectorRequest(
            key: key,
            kind: DetectorKind.objects,
            every: every,
            asset: _asset,
          );
  }

  /// The objects of [reading] that reach [threshold], named, the surest first.
  /// Only those whose bounds [isInside] takes count towards [most].
  @internal
  List<CameraObject> objectsIn(
    NativeReading reading, {
    bool Function(Rect bounds)? isInside,
  }) {
    final List<CameraObject> sure = <CameraObject>[
      for (final CameraObject object in reading.objects)
        if (object.confidence >= threshold &&
            (isInside?.call(object.bounds) ?? true))
          _named(object),
    ]..sort((a, b) => b.confidence.compareTo(a.confidence));

    return sure.take(most).toList();
  }

  /// Every object of [reading] that [isInside] takes, named, whatever it
  /// reaches: tracking has thresholds of its own, and looks at weaker ones.
  /// [rules] are the follower's to apply.
  @internal
  List<CameraObject> followedIn(
    NativeReading reading, {
    required bool Function(Rect bounds) isInside,
  }) => <CameraObject>[
    for (final CameraObject object in reading.objects)
      if (isInside(object.bounds)) _named(object),
  ];

  CameraObject _named(CameraObject object) =>
      object.label.isNotEmpty ||
          object.index < 0 ||
          object.index >= labels.length
      ? object
      : CameraObject(
          label: labels[object.index],
          index: object.index,
          confidence: object.confidence,
          bounds: object.bounds,
        );
}

/// Reads how sharp, how bright and how much moved the picture is, and where
/// down is. Every analysed frame arrives as `SignalsRead`, and
/// `state.value.of(detector).signals` holds the last; the state does not notify
/// its listeners for a frame.
class SignalDetector extends CameraDetector {
  const SignalDetector({
    this.side = 160,
    super.every = const Duration(milliseconds: 100),
  });

  /// The long side in pixels of the grey copy the signals are read from.
  final int side;

  @internal
  @override
  DetectorRequest? request(String key) =>
      _here(apple: true, android: true) == null
      ? null
      : DetectorRequest(
          key: key,
          kind: DetectorKind.signals,
          every: every,
          maxSide: side,
        );
}

/// Follows hundreds of points of the picture from frame to frame, and how the
/// phone turns, so that `CameraTracks` keeps what it draws on the things while
/// the camera moves and between two frames of the `ObjectDetector`.
///
/// Its reports are for that only: the session tells no event of them, and the
/// state does not notify its listeners. A session needs one at most.
class FlowDetector extends CameraDetector {
  const FlowDetector({super.every = const Duration(milliseconds: 33)});

  @internal
  @override
  DetectorRequest? request(String key) =>
      _here(apple: true, android: true) == null
      ? null
      : DetectorRequest(key: key, kind: DetectorKind.flow, every: every);
}

/// Hands frames to the app as JPEG, on the event stream of the session. Without
/// one no picture data reaches Dart while the camera runs.
class FrameSampler extends CameraDetector {
  const FrameSampler({
    super.every = const Duration(seconds: 1),
    this.maxSide = 720,
    this.quality = 70,
  });

  /// The longest side in pixels.
  final int maxSide;

  /// The JPEG quality from 1 to 100.
  final int quality;

  @internal
  @override
  DetectorRequest request(String key) => DetectorRequest(
    key: key,
    kind: DetectorKind.frames,
    every: every,
    maxSide: maxSide,
    quality: quality,
  );
}

T? _here<T>({T? apple, T? android, T? web}) {
  if (kIsWeb) return web;

  return switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => apple,
    TargetPlatform.android => android,
    _ => null,
  };
}

CameraLabel? _strongest(List<CameraLabel> labels) {
  CameraLabel? strongest;
  for (final CameraLabel label in labels) {
    if (label.confidence > (strongest?.confidence ?? 0)) strongest = label;
  }

  return strongest;
}
