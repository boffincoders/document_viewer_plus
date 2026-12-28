import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'files.dart';

/// How much smaller than the screen the pictures are that [drawn] looks at.
const double _pictureScale = 0.25;

/// How far a channel may be from the marker color.
const int _tolerance = 40;

/// Text counts as drawn when a pixel is darker than this. Thin text is light
/// gray in the small picture; the page and what is behind it are lighter.
const int _inkBrightness = 200;

/// Waits for the end of the next frame.
Future<void> nextFrame() {
  WidgetsBinding.instance.scheduleFrame();
  return WidgetsBinding.instance.endOfFrame;
}

/// Waits until the first page is visible inside the boundary [key]: its
/// marker color, or dark text when the file has no colors ([ink]).
///
/// The picture is taken after a frame and read back, so the answer comes a
/// little later than the page. A platform view is never in the picture.
Future<bool> drawn(
  GlobalKey key, {
  required bool ink,
  required Duration timeout,
}) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < timeout) {
    await nextFrame();
    final boundary = key.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      continue;
    }
    final image = await boundary.toImage(pixelRatio: _pictureScale);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (data != null && _shows(data.buffer.asUint8List(), ink: ink)) {
      return true;
    }
  }
  return false;
}

bool _shows(List<int> pixels, {required bool ink}) {
  const red = markerColor >> 16;
  const green = (markerColor >> 8) & 0xFF;
  const blue = markerColor & 0xFF;
  for (var i = 0; i < pixels.length; i += 4) {
    final (r, g, b) = (pixels[i], pixels[i + 1], pixels[i + 2]);
    final found = ink
        ? r < _inkBrightness && g < _inkBrightness && b < _inkBrightness
        : (r - red).abs() < _tolerance &&
              (g - green).abs() < _tolerance &&
              (b - blue).abs() < _tolerance;
    // A transparent pixel is black without being ink.
    if (found && pixels[i + 3] > 0) {
      return true;
    }
  }
  return false;
}

/// Swipes up [count] times through the middle of the screen, as a finger
/// does, and waits for each fling.
Future<void> swipe(Size size, {required int count}) async {
  const steps = 12;
  const stepTime = Duration(milliseconds: 12);
  const flingTime = Duration(milliseconds: 800);
  final x = size.width / 2;
  final travel = size.height * 0.5;
  for (var swipe = 0; swipe < count; swipe++) {
    final pointer = _pointer++;
    final clock = Stopwatch()..start();
    var at = Offset(x, size.height * 0.75);
    void send(PointerEvent event) =>
        GestureBinding.instance.handlePointerEvent(event);
    send(PointerDownEvent(pointer: pointer, position: at));
    for (var step = 0; step < steps; step++) {
      await Future<void>.delayed(stepTime);
      final delta = Offset(0, -travel / steps);
      at += delta;
      send(
        PointerMoveEvent(
          pointer: pointer,
          position: at,
          delta: delta,
          timeStamp: clock.elapsed,
        ),
      );
    }
    send(
      PointerUpEvent(pointer: pointer, position: at, timeStamp: clock.elapsed),
    );
    await Future<void>.delayed(flingTime);
  }
}

int _pointer = 1000;

/// Collects how long frames take between [start] and [stop].
class FrameProbe {
  final List<ui.FrameTiming> _timings = [];

  /// Starts to collect.
  void start() => WidgetsBinding.instance.addTimingsCallback(_timings.addAll);

  /// Stops, and returns the number of frames, how many missed their time on
  /// a screen with [refreshRate], and the longest one.
  Future<({int frames, int slow, double worst})> stop(
    double refreshRate,
  ) async {
    // Flutter reports frames in groups, up to a second later.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    WidgetsBinding.instance.removeTimingsCallback(_timings.addAll);
    final budget = 1000 / refreshRate;
    var slow = 0;
    var worst = 0.0;
    for (final timing in _timings) {
      final build = timing.buildDuration.inMicroseconds / 1000;
      final raster = timing.rasterDuration.inMicroseconds / 1000;
      final longest = build > raster ? build : raster;
      slow += longest > budget ? 1 : 0;
      worst = longest > worst ? longest : worst;
    }
    return (frames: _timings.length, slow: slow, worst: worst);
  }
}

/// Follows the memory of the app's own process.
class MemoryProbe {
  Timer? _timer;
  int _peak = 0;

  /// The memory in use now, in megabytes.
  static double get now => _bytes() / 1e6;

  /// Starts to look for the highest use.
  void start() {
    _peak = _bytes();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      final bytes = _bytes();
      _peak = bytes > _peak ? bytes : _peak;
    });
  }

  /// Stops, and returns the highest use in megabytes.
  double stop() {
    _timer?.cancel();
    return _peak / 1e6;
  }
}

/// The memory of this process in bytes.
///
/// Apple's systems compress memory that is not in use, which makes the
/// resident size too small there, so this asks for the footprint: the number
/// that Xcode shows and that iOS limits.
int _bytes() => Platform.isIOS || Platform.isMacOS
    ? _footprint() ?? ProcessInfo.currentRss
    : ProcessInfo.currentRss;

typedef _TaskInfo = int Function(int, int, Pointer<Uint64>, Pointer<Uint32>);

final DynamicLibrary _process = DynamicLibrary.process();
final _TaskInfo _taskInfo = _process
    .lookupFunction<
      Int32 Function(Uint32, Uint32, Pointer<Uint64>, Pointer<Uint32>),
      _TaskInfo
    >('task_info');
final int _task = _process.lookup<Uint32>('mach_task_self_').value;
final Pointer<Uint8> _buffer = _process
    .lookupFunction<
      Pointer<Uint8> Function(UintPtr),
      Pointer<Uint8> Function(int)
    >('malloc')(_infoBytes + 8);

/// `TASK_VM_INFO`, and where `phys_footprint` is in its answer.
const int _vmInfo = 22;
const int _infoBytes = 152;
const int _footprintAt = 144;

int? _footprint() {
  final info = _buffer.cast<Uint64>();
  // The size of the answer, in units of four bytes.
  final count = (_buffer + _infoBytes).cast<Uint32>()..value = _infoBytes ~/ 4;
  final failed = _taskInfo(_task, _vmInfo, info, count) != 0;
  return failed ? null : info[_footprintAt ~/ 8];
}
