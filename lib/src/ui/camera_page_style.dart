import 'package:flutter/widgets.dart';

import 'camera_frame_style.dart';

/// The look of the default parts of a `CameraPage`.
///
/// An icon replaces the drawn one of a button. It inherits an [IconTheme] with
/// [foregroundColor] ([recordColor] for the two of a recording) and [iconSize].
@immutable
class CameraPageStyle {
  const CameraPageStyle({
    this.backgroundColor = const Color(0xFF000000),
    this.foregroundColor = const Color(0xFFFFFFFF),
    this.buttonColor = const Color(0x66000000),
    this.recordColor = const Color(0xFFEF4444),
    this.buttonSize = 48,
    this.iconSize = 24,
    this.shutterSize = 72,
    this.spacing = 16,
    this.padding = const EdgeInsets.all(16),
    this.textStyle,
    this.titleStyle,
    this.frame = const CameraFrameStyle(),
    this.closeIcon,
    this.torchOnIcon,
    this.torchOffIcon,
    this.flashOffIcon,
    this.flashOnIcon,
    this.flashAutoIcon,
    this.switchIcon,
    this.recordIcon,
    this.stopIcon,
  });

  /// Behind the picture, seen where there is none or [BoxFit] leaves room.
  final Color backgroundColor;

  /// The icons, the texts and the shutter.
  final Color foregroundColor;

  /// The round ground of a button.
  final Color buttonColor;

  final Color recordColor;
  final double buttonSize;
  final double iconSize;
  final double shutterSize;

  /// Between the parts of the layout.
  final double spacing;

  /// Around the layout, inside the safe area.
  final EdgeInsetsGeometry padding;

  /// Merged over the page's own style of every text.
  final TextStyle? textStyle;

  /// Merged over the page's own style of the title.
  final TextStyle? titleStyle;

  /// Of the default frame.
  final CameraFrameStyle frame;

  final Widget? closeIcon;
  final Widget? torchOnIcon;
  final Widget? torchOffIcon;
  final Widget? flashOffIcon;
  final Widget? flashOnIcon;
  final Widget? flashAutoIcon;
  final Widget? switchIcon;
  final Widget? recordIcon;
  final Widget? stopIcon;
}
