import 'package:flutter/widgets.dart';

/// Every word a `CameraPage` shows or says. A null one is left out.
@immutable
class CameraTexts {
  const CameraTexts({
    this.title,
    this.hint,
    this.denied = 'Camera access is off.',
    this.settingsHint = 'Allow the camera in the settings to continue.',
    this.unavailable = 'The camera is not available.',
    this.interrupted = 'The camera was interrupted.',
    this.retry = 'Try again',
    this.close = 'Close',
    this.torchOn = 'Turn the torch on',
    this.torchOff = 'Turn the torch off',
    this.flashOff = 'Flash off',
    this.flashOn = 'Flash on',
    this.flashAuto = 'Flash automatic',
    this.switchCamera = 'Switch camera',
    this.shutter = 'Take photo',
    this.startRecording = 'Start recording',
    this.stopRecording = 'Stop recording',
    this.present,
    this.recordingStarted,
    this.recordingStopped,
  });

  final String? title;

  /// What to do, shown near the shutter.
  final String? hint;

  /// Shown with [settingsHint] when the person refused the camera.
  final String denied;

  final String settingsHint;
  final String unavailable;
  final String interrupted;

  /// On the button under each of these, which starts the camera again.
  final String retry;

  /// From here to [stopRecording], the names of the buttons for a screen reader.
  final String close;

  final String torchOn;
  final String torchOff;

  /// The flash buttons say how the flash stands.
  final String flashOff;

  final String flashOn;
  final String flashAuto;
  final String switchCamera;
  final String shutter;
  final String startRecording;
  final String stopRecording;

  /// Announced to a screen reader when a detector finds something.
  final String? present;

  /// Announced when a recording starts.
  final String? recordingStarted;

  /// Announced when a recording ends, however it ends.
  final String? recordingStopped;
}
