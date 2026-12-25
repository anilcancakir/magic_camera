import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// What the default buttons of the page share: a name for a screen reader, and
/// a press by touch, pointer or keyboard.
class CameraPressable extends StatefulWidget {
  const CameraPressable({
    super.key,
    required this.label,
    required this.onPressed,
    required this.shape,
    this.color,
    required this.child,
  });

  final String label;

  /// Null shows it as disabled.
  final VoidCallback? onPressed;

  final OutlinedBorder shape;
  final Color? color;
  final Widget child;

  @override
  State<CameraPressable> createState() => _CameraPressableState();
}

class _CameraPressableState extends State<CameraPressable> {
  bool _isHighlighted = false;

  @override
  Widget build(BuildContext context) {
    final VoidCallback? onPressed = widget.onPressed;

    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: widget.label,
      onTap: onPressed,
      child: FocusableActionDetector(
        enabled: onPressed != null,
        mouseCursor: onPressed == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        onShowFocusHighlight: (bool isShown) =>
            setState(() => _isHighlighted = isShown),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => onPressed?.call(),
          ),
          // What Enter means in a browser.
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) => onPressed?.call(),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onPressed,
          child: ExcludeSemantics(
            child: Opacity(
              opacity: onPressed == null ? 0.4 : 1,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: widget.shape,
                  color: widget.color,
                ),
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: _isHighlighted
                      ? ShapeDecoration(
                          shape: widget.shape.copyWith(
                            side: BorderSide(
                              color: DefaultTextStyle.of(context).style.color!,
                              width: 3,
                              strokeAlign: BorderSide.strokeAlignOutside,
                            ),
                          ),
                        )
                      : const BoxDecoration(),
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A round default button of the page.
class CameraButton extends StatelessWidget {
  const CameraButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.size,
    this.shape = const CircleBorder(),
    this.color,
    this.child,
  });

  final String label;

  /// Null shows it as disabled.
  final VoidCallback? onPressed;

  final double size;
  final CircleBorder shape;
  final Color? color;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CameraPressable(
    label: label,
    onPressed: onPressed,
    shape: shape,
    color: color,
    child: SizedBox.square(
      dimension: size,
      child: Center(child: child),
    ),
  );
}

enum CameraGlyph {
  close,
  torchOff,
  torchOn,
  flashOff,
  flashOn,
  flashAuto,
  cameraSwitch,
  record,
  stop,
}

/// The icons of the page, drawn so that no icon font is needed. Colour and size
/// come from the [IconTheme].
class CameraGlyphIcon extends StatelessWidget {
  const CameraGlyphIcon(this.glyph, {super.key});

  final CameraGlyph glyph;

  @override
  Widget build(BuildContext context) {
    final IconThemeData theme = IconTheme.of(context);

    return CustomPaint(
      size: Size.square(theme.size!),
      painter: _GlyphPainter(glyph, theme.color!),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color);

  final CameraGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Every glyph is drawn on a grid of 24 by 24.
    canvas.scale(size.width / 24, size.height / 24);

    final Paint line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final Paint fill = Paint()..color = color;

    switch (glyph) {
      case CameraGlyph.close:
        canvas
          ..drawLine(const Offset(6, 6), const Offset(18, 18), line)
          ..drawLine(const Offset(18, 6), const Offset(6, 18), line);
      case CameraGlyph.torchOff:
      case CameraGlyph.torchOn:
        final Path torch = Path()
          ..addPolygon(const <Offset>[
            Offset(7, 3),
            Offset(17, 3),
            Offset(17, 6),
            Offset(15, 9),
            Offset(15, 21),
            Offset(9, 21),
            Offset(9, 9),
            Offset(7, 6),
          ], true);
        if (glyph == CameraGlyph.torchOn) canvas.drawPath(torch, fill);
        canvas.drawPath(torch, line);
      case CameraGlyph.flashOn:
        canvas.drawPath(_bolt, fill);
      case CameraGlyph.flashOff:
        canvas
          ..drawPath(_bolt, line)
          ..drawLine(const Offset(4, 4), const Offset(20, 20), line);
      case CameraGlyph.flashAuto:
        canvas
          ..drawPath(_bolt.shift(const Offset(-4, 0)), line)
          ..drawPath(
            Path()..addPolygon(const <Offset>[
              Offset(15, 22),
              Offset(18, 14),
              Offset(21, 22),
            ], false),
            line,
          )
          ..drawLine(const Offset(16, 19), const Offset(20, 19), line);
      case CameraGlyph.cameraSwitch:
        // One arrow, and the same again half a turn on.
        for (int half = 0; half < 2; half++) {
          canvas
            ..drawArc(
              Rect.fromCircle(center: const Offset(12, 12), radius: 8),
              math.pi * 1.1,
              math.pi * 0.75,
              false,
              line,
            )
            ..drawPath(
              Path()..addPolygon(const <Offset>[
                Offset(19.5, 3.5),
                Offset(19, 8.5),
                Offset(14, 8),
              ], false),
              line,
            )
            ..translate(12, 12)
            ..rotate(math.pi)
            ..translate(-12, -12);
        }
      case CameraGlyph.record:
        canvas.drawCircle(const Offset(12, 12), 9, fill);
      case CameraGlyph.stop:
        canvas.drawRRect(
          RRect.fromLTRBR(6, 6, 18, 18, const Radius.circular(2)),
          fill,
        );
    }
  }

  static final Path _bolt = Path()
    ..addPolygon(const <Offset>[
      Offset(13, 2),
      Offset(5, 14),
      Offset(11, 14),
      Offset(10, 22),
      Offset(19, 10),
      Offset(13, 10),
    ], true);

  @override
  bool shouldRepaint(_GlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph || oldDelegate.color != color;
}
