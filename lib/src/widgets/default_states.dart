import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../models/document_exception.dart';

/// The default loading state: a small indeterminate spinner.
///
/// Built from `package:flutter/widgets.dart` only, so it works in Material,
/// Cupertino and custom apps.
class DefaultDocumentLoading extends StatefulWidget {
  /// Creates the default loading indicator.
  const DefaultDocumentLoading({super.key, this.size = defaultSize});

  /// The default diameter in logical pixels.
  static const double defaultSize = 28;

  /// The spinner diameter in logical pixels.
  final double size;

  @override
  State<DefaultDocumentLoading> createState() => _DefaultDocumentLoadingState();
}

class _DefaultDocumentLoadingState extends State<DefaultDocumentLoading>
    with SingleTickerProviderStateMixin {
  static const Duration _period = Duration(milliseconds: 900);

  late final AnimationController _rotation = AnimationController(
    vsync: this,
    duration: _period,
  )..repeat();

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color =
        DefaultTextStyle.of(context).style.color ?? const Color(0xFF808080);
    return Semantics(
      label: 'Loading document',
      child: Center(
        child: SizedBox.square(
          dimension: widget.size,
          child: RotationTransition(
            turns: _rotation,
            child: CustomPaint(painter: _ArcPainter(color)),
          ),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  const _ArcPainter(this.color);

  static const double _strokeFraction = 0.1;
  static const double _sweep = math.pi * 1.5;

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * _strokeFraction;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      (Offset.zero & size).deflate(stroke / 2),
      0,
      _sweep,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter oldDelegate) => oldDelegate.color != color;
}

/// The default error state: a short, centered message for [error].
class DefaultDocumentError extends StatelessWidget {
  /// Creates the default error message.
  const DefaultDocumentError({super.key, required this.error});

  static const double _padding = 16;

  /// The error to describe.
  final DocumentException error;

  /// A short English description of [code], suitable for end users.
  static String describe(DocumentErrorCode code) => switch (code) {
    DocumentErrorCode.unsupportedFormat => 'This file type is not supported.',
    DocumentErrorCode.fileNotFound => 'The file could not be found.',
    DocumentErrorCode.invalidFile => 'The file is damaged or invalid.',
    DocumentErrorCode.passwordRequired =>
      'This document is password protected.',
    DocumentErrorCode.network => 'The document could not be downloaded.',
    DocumentErrorCode.tooLarge => 'The document is too large to open.',
    DocumentErrorCode.pageOutOfRange => 'That page does not exist.',
    DocumentErrorCode.renderFailed => 'The document could not be displayed.',
    DocumentErrorCode.noText => 'This document has no selectable text.',
    DocumentErrorCode.cancelled => 'Loading was cancelled.',
  };

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(_padding),
        child: Text(describe(error.code), textAlign: TextAlign.center),
      ),
    );
  }
}
