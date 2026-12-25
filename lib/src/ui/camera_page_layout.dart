import 'dart:async';

import 'package:flutter/widgets.dart';

import '../camera_device.dart';
import '../detectors/camera_detector.dart';
import '../session/camera_phase.dart';
import '../session/camera_session.dart';
import '../window/camera_window.dart';
import 'camera_button.dart';
import 'camera_frame.dart';
import 'camera_gestures.dart';
import 'camera_page.dart';
import 'camera_page_scope.dart';
import 'camera_page_style.dart';
import 'camera_texts.dart';
import 'camera_view.dart';

/// The default layout of a [CameraPage]: the controls of the shutter at the
/// bottom of a tall page, at the side of a wide one.
class CameraPageLayout extends StatelessWidget {
  const CameraPageLayout({
    super.key,
    required this.page,
    required this.scope,
    required this.run,
  });

  final CameraPage page;
  final CameraPageScope scope;

  /// Carries out a call on the camera and takes care of its failure.
  final Future<void> Function(Future<void> Function() action) run;

  CameraPageStyle get _style => page.style;

  CameraTexts get _texts => page.texts;

  @override
  Widget build(BuildContext context) => CameraView(
    session: scope.session,
    fit: page.fit,
    mirrored: page.mirrored,
    builder: (BuildContext context, _) => Stack(
      fit: StackFit.expand,
      children: <Widget>[
        CameraGestures(
          session: scope.session,
          focusOnTap: page.focusOnTap,
          zoomOnPinch: page.zoomOnPinch,
          run: run,
        ),
        _frame(context),
        SafeArea(
          child: Padding(
            padding: _style.padding,
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) =>
                  constraints.maxWidth > constraints.maxHeight
                  ? _wide(context)
                  : _tall(context),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _tall(BuildContext context) => Column(
    spacing: _style.spacing,
    children: <Widget>[
      _topBar(context),
      Expanded(child: _message()),
      _hint(context),
      ConstrainedBox(
        // Keeps the buttons within reach of one another on a large screen.
        constraints: const BoxConstraints(maxWidth: 480),
        child: Row(
          children: <Widget>[
            Expanded(child: Center(heightFactor: 1, child: _switch(context))),
            _shutter(context),
            Expanded(child: Center(heightFactor: 1, child: _record(context))),
          ],
        ),
      ),
    ],
  );

  Widget _wide(BuildContext context) => Row(
    spacing: _style.spacing,
    children: <Widget>[
      Expanded(
        child: Column(
          spacing: _style.spacing,
          children: <Widget>[
            _topBar(context),
            Expanded(child: _message()),
            _hint(context),
          ],
        ),
      ),
      // A low window gets smaller buttons instead of an overflow.
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: _style.spacing,
          children: <Widget>[
            _record(context),
            _shutter(context),
            _switch(context),
          ],
        ),
      ),
    ],
  );

  Widget _topBar(BuildContext context) => Row(
    spacing: _style.spacing / 2,
    children: <Widget>[
      _close(context),
      Expanded(child: _title(context)),
      _torch(context),
      _flash(context),
    ],
  );

  Widget _frame(BuildContext context) {
    final CameraSlotBuilder? builder = page.frameBuilder;
    if (builder != null) return builder(context, scope);

    // Without a window or a detector there is nothing to aim.
    final CameraSession session = scope.session;
    final List<CameraDetector> detectors = session.detectors;
    final CameraWindow? window =
        session.cropWindow ??
        detectors
            .whereType<CodeDetector>()
            .map((CodeDetector detector) => detector.readWindow)
            .nonNulls
            .firstOrNull;
    if (window == null &&
        detectors.every(
          (CameraDetector detector) => detector is FrameSampler,
        )) {
      return const SizedBox.shrink();
    }

    return CameraFrame(
      session: session,
      window: window ?? const CameraWindow.fraction(width: 0.75, height: 0.4),
      isActive: detectors.any(
        (CameraDetector detector) => scope.state.of(detector).isPresent,
      ),
      style: _style.frame,
    );
  }

  Widget _message() {
    final CameraPhase phase = scope.state.phase;
    final List<String> lines = switch (phase) {
      CameraDenied() => <String>[_texts.denied, _texts.settingsHint],
      CameraUnavailable() => <String>[_texts.unavailable],
      CameraInterrupted() => <String>[_texts.interrupted],
      CameraIdle() || CameraOpening() || CameraLive() => const <String>[],
    };
    if (lines.isEmpty) return const SizedBox.shrink();

    final bool canRetry =
        phase is! CameraUnavailable ||
        phase.reason != CameraUnavailability.unsupportedPlatform;

    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: _style.spacing / 2,
          children: <Widget>[
            for (final String line in lines)
              Text(line, textAlign: TextAlign.center),
            if (canRetry)
              CameraPressable(
                label: _texts.retry,
                onPressed: () => unawaited(run(scope.session.start)),
                shape: const StadiumBorder(),
                color: _style.buttonColor,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  child: Text(_texts.retry),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _title(BuildContext context) {
    final String? title = _texts.title;

    return page.titleBuilder?.call(context, scope) ??
        (title == null
            ? const SizedBox.shrink()
            : Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ).merge(_style.titleStyle),
              ));
  }

  Widget _hint(BuildContext context) {
    final String? hint = _texts.hint;

    return page.hintBuilder?.call(context, scope) ??
        (hint == null
            ? const SizedBox.shrink()
            : Text(hint, textAlign: TextAlign.center));
  }

  Widget _close(BuildContext context) =>
      page.closeBuilder?.call(context, scope) ??
      _button(
        label: _texts.close,
        onPressed: scope.close,
        icon: _style.closeIcon,
        glyph: CameraGlyph.close,
      );

  Widget _torch(BuildContext context) {
    if (!scope.state.abilities.torch) return const SizedBox.shrink();

    final bool isOn = scope.state.controls.torch;

    return page.torchBuilder?.call(context, scope) ??
        _button(
          label: isOn ? _texts.torchOff : _texts.torchOn,
          onPressed: scope.toggleTorch,
          icon: isOn ? _style.torchOnIcon : _style.torchOffIcon,
          glyph: isOn ? CameraGlyph.torchOn : CameraGlyph.torchOff,
        );
  }

  Widget _flash(BuildContext context) {
    if (!scope.state.abilities.flash) return const SizedBox.shrink();

    final (
      String label,
      Widget? icon,
      CameraGlyph glyph,
    ) = switch (scope.flash) {
      CameraFlash.off => (
        _texts.flashOff,
        _style.flashOffIcon,
        CameraGlyph.flashOff,
      ),
      CameraFlash.on => (
        _texts.flashOn,
        _style.flashOnIcon,
        CameraGlyph.flashOn,
      ),
      CameraFlash.auto => (
        _texts.flashAuto,
        _style.flashAutoIcon,
        CameraGlyph.flashAuto,
      ),
    };

    return page.flashBuilder?.call(context, scope) ??
        _button(
          label: label,
          onPressed: scope.cycleFlash,
          icon: icon,
          glyph: glyph,
        );
  }

  Widget _switch(BuildContext context) {
    if (!scope.state.abilities.cameraSwitch) return const SizedBox.shrink();

    return page.switchBuilder?.call(context, scope) ??
        _button(
          label: _texts.switchCamera,
          onPressed: scope.switchCamera,
          icon: _style.switchIcon,
          glyph: CameraGlyph.cameraSwitch,
        );
  }

  Widget _shutter(BuildContext context) =>
      page.shutterBuilder?.call(context, scope) ??
      CameraButton(
        label: _texts.shutter,
        onPressed: scope.capture,
        size: _style.shutterSize,
        shape: CircleBorder(
          side: BorderSide(color: _style.foregroundColor, width: 4),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _style.foregroundColor,
          ),
          child: SizedBox.square(dimension: _style.shutterSize - 16),
        ),
      );

  Widget _record(BuildContext context) {
    if (!scope.session.video || !scope.state.abilities.video) {
      return const SizedBox.shrink();
    }

    final bool isRecording = scope.state.recording != null;

    return page.recordBuilder?.call(context, scope) ??
        _button(
          label: isRecording ? _texts.stopRecording : _texts.startRecording,
          onPressed: scope.toggleRecording,
          icon: isRecording ? _style.stopIcon : _style.recordIcon,
          glyph: isRecording ? CameraGlyph.stop : CameraGlyph.record,
          color: _style.recordColor,
        );
  }

  Widget _button({
    required String label,
    required VoidCallback? onPressed,
    required Widget? icon,
    required CameraGlyph glyph,
    Color? color,
  }) => CameraButton(
    label: label,
    onPressed: onPressed,
    size: _style.buttonSize,
    color: _style.buttonColor,
    child: IconTheme(
      data: IconThemeData(
        color: color ?? _style.foregroundColor,
        size: _style.iconSize,
      ),
      child: icon ?? CameraGlyphIcon(glyph),
    ),
  );
}
