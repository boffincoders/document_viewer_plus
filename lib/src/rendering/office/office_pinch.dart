import 'package:flutter/widgets.dart';

/// Turns a pinch over [child] into zoom levels, leaving one finger to the
/// scroll views in it.
class OfficePinch extends StatefulWidget {
  /// Creates the area.
  const OfficePinch({
    super.key,
    required this.zoom,
    required this.onZoom,
    required this.child,
  });

  /// The zoom level now.
  final double Function() zoom;

  /// Called with the zoom level the fingers ask for.
  final void Function(double zoom) onZoom;

  /// What is zoomed.
  final Widget child;

  @override
  State<OfficePinch> createState() => _OfficePinchState();
}

class _OfficePinchState extends State<OfficePinch> {
  final Map<int, Offset> _pointers = {};
  double _startZoom = 1;
  double? _startDistance;

  void _down(PointerDownEvent event) {
    _pointers[event.pointer] = event.position;
    _begin();
  }

  void _move(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) {
      return;
    }
    _pointers[event.pointer] = event.position;
    final start = _startDistance;
    if (_pointers.length < 2 || start == null || start == 0) {
      return;
    }
    widget.onZoom(_startZoom * _distance() / start);
  }

  void _end(PointerEvent event) {
    _pointers.remove(event.pointer);
    _begin();
  }

  void _begin() {
    if (_pointers.length >= 2) {
      _startZoom = widget.zoom();
      _startDistance = _distance();
    } else {
      _startDistance = null;
    }
  }

  double _distance() {
    final points = _pointers.values.toList();
    if (points.length < 2) {
      return 0;
    }
    return (points[0] - points[1]).distance;
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _end,
    onPointerCancel: _end,
    child: widget.child,
  );
}
