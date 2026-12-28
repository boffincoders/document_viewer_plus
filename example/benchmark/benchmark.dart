/// Measures the viewer on a device. Run it with `./scripts/benchmark.sh`,
/// which builds in profile mode and collects the lines printed here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'files.dart';
import 'probe.dart';

/// Measure only the files whose name contains this.
const String _only = String.fromEnvironment('ONLY');

const int _opens = 5;
const int _swipes = 8;

/// A swipe that moves the page draws at least this many frames.
const int _leastFrames = 10;
const int _leakRounds = 20;
const Duration _timeout = Duration(seconds: 60);
const Duration _rest = Duration(milliseconds: 700);

final GlobalKey<_StageState> _stage = GlobalKey();
final GlobalKey _picture = GlobalKey();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.light),
      home: Scaffold(
        body: RepaintBoundary(
          key: _picture,
          child: _Stage(key: _stage),
        ),
      ),
    ),
  );
  await nextFrame();
  final directory = await (await getTemporaryDirectory()).createTemp('bench');
  try {
    await _run(directory);
  } on Object catch (error) {
    _print({'case': 'run', 'error': '${error.runtimeType}'});
  } finally {
    await directory.delete(recursive: true);
  }
  // The script waits for this line.
  debugPrint('BENCH_DONE');
}

void _print(Map<String, Object?> line) =>
    debugPrint('BENCH ${jsonEncode(line)}');

double _ms(Stopwatch watch) => watch.elapsedMicroseconds / 1000;

String _round(double value) => value.toStringAsFixed(1);

/// The middle and the largest of [values].
Map<String, String> _summary(List<double> values) {
  final sorted = [...values]..sort();
  return {
    'median': _round(sorted[sorted.length ~/ 2]),
    'worst': _round(sorted.last),
  };
}

Future<void> _run(Directory directory) async {
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  // Android can start before it knows the size of the screen.
  while (view.physicalSize.isEmpty) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  final size = view.physicalSize / view.devicePixelRatio;
  final rate = view.display.refreshRate;
  _print({
    'case': 'device',
    'os': Platform.operatingSystem,
    'version': Platform.operatingSystemVersion,
    'mode': kReleaseMode ? 'release' : (kProfileMode ? 'profile' : 'debug'),
    'screen': '${size.width.round()}x${size.height.round()}',
    'refreshRate': rate.round(),
    'memory': _round(MemoryProbe.now),
  });
  for (final file in benchmarkFiles) {
    if (!file.name.contains(_only)) {
      continue;
    }
    final target = File('${directory.path}/${file.name}');
    await target.writeAsBytes(await compute(_build, file.name));
    // Word files are drawn by a web view or by Flutter: measure both.
    final docx = file.name.endsWith('.docx');
    for (final flutterOnly in [if (docx) true, if (docx) false else true]) {
      DocumentRenderer.configure(
        DocumentRendererConfig(docxWithoutWebView: flutterOnly),
      );
      final name = docx && !flutterOnly ? '${file.name} (WebView)' : file.name;
      try {
        await _measure(name, target, webView: !flutterOnly, size, rate);
      } on DocumentException catch (error) {
        _print({'case': name, 'error': error.code.name});
      } on TimeoutException {
        _print({'case': name, 'error': 'timeout'});
      }
      await _stage.currentState!.show(null);
    }
    // Sheets open one at a time unless the app asks for a list.
    if (_isSheet(file.name)) {
      final stage = _stage.currentState!..direction = null;
      try {
        await _measure(
          '${file.name} (one at a time)',
          target,
          webView: false,
          size,
          rate,
        );
      } on DocumentException catch (error) {
        _print({'case': file.name, 'error': error.code.name});
      }
      stage.direction = Axis.vertical;
      await stage.show(null);
    }
    await target.delete();
  }
}

bool _isSheet(String name) => name.endsWith('.xlsx') || name.endsWith('.csv');

Uint8List _build(String name) =>
    benchmarkFiles.firstWhere((file) => file.name == name).build();

Future<void> _measure(
  String name,
  File file,
  Size size,
  double rate, {
  required bool webView,
}) async {
  final stage = _stage.currentState!;
  final source = FileDocumentSource(file.path);
  final before = MemoryProbe.now;
  final ready = <double>[];
  final visible = <double>[];
  late DocumentController controller;
  final memory = MemoryProbe();
  for (var open = 0; open < _opens; open++) {
    await stage.show(null);
    await DocumentRenderer.clearCache();
    await Future<void>.delayed(_rest);
    if (open == _opens - 1) {
      memory.start();
    }
    final watch = Stopwatch()..start();
    controller = await stage.show(source) as DocumentController;
    final seen = webView
        ? Future.value(false)
        : drawn(_picture, ink: _hasNoColor(name), timeout: _timeout).then((
            found,
          ) {
            if (found) {
              visible.add(_ms(watch));
            }
            return found;
          });
    await _ready(controller);
    ready.add(_ms(watch));
    if (!await seen && !webView) {
      _print({'case': name, 'note': 'first page not seen'});
    }
  }
  final pages = controller.pageCount;

  // Flutter reports frames late: leave out those of the opening.
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  // A web view takes no made-up touches on iOS, and draws its own frames.
  final frames = FrameProbe()..start();
  if (!webView) {
    await swipe(size, count: _swipes);
  }
  final scroll = await frames.stop(rate);
  final moved = controller.pageIndex;
  final peak = memory.stop();
  if (!webView && scroll.frames < _swipes * _leastFrames) {
    _print({'case': name, 'note': 'drew few frames while scrolling'});
  }

  final searchWatch = Stopwatch()..start();
  final matches = await controller.search(lastWord).timeout(_timeout);
  final search = _ms(searchWatch);
  await Future<void>.delayed(_rest);
  await stage.show(null);
  await Future<void>.delayed(_rest);
  final after = MemoryProbe.now;

  await DocumentRenderer.clearCache();
  final thumbnailWatch = Stopwatch()..start();
  await DocumentRenderer.thumbnail(source: source).timeout(_timeout);
  final thumbnail = _ms(thumbnailWatch);
  thumbnailWatch.reset();
  await DocumentRenderer.thumbnail(source: source).timeout(_timeout);
  final cached = _ms(thumbnailWatch);

  _print({
    'case': name,
    'bytes': file.lengthSync(),
    'pages': pages,
    'readyMs': _summary(ready),
    if (visible.isNotEmpty) 'visibleMs': _summary(visible),
    if (!webView) ...{
      'frames': scroll.frames,
      'slowFrames': scroll.slow,
      'worstFrameMs': _round(scroll.worst),
      'pageAfterScroll': moved,
    },
    'searchMs': _round(search),
    'matches': matches,
    'thumbnailMs': _round(thumbnail),
    'cachedThumbnailMs': _round(cached),
    'memoryBeforeMb': _round(before),
    'memoryPeakMb': _round(peak),
    'memoryAfterMb': _round(after),
  });

  if (_leakFiles.contains(name)) {
    final use = <String>[];
    for (var round = 1; round <= _leakRounds; round++) {
      await _ready(await stage.show(source) as DocumentController);
      await stage.show(null);
      if (round % 5 == 0) {
        await Future<void>.delayed(_rest);
        use.add(_round(MemoryProbe.now));
      }
    }
    _print({'case': '$name, opened $_leakRounds times', 'memoryMb': use});
  }
}

/// One file of each kind is opened and closed many times, to find memory
/// that is not given back.
const Set<String> _leakFiles = {
  'pages-100.pdf',
  'pages-100.docx',
  'slides-100.pptx',
  'rows-10k.xlsx',
  'rows-10k.csv',
};

bool _hasNoColor(String name) =>
    name.contains('.csv') || name.endsWith('.txt') || name.endsWith('.md');

/// Waits until the document of [controller] is open.
Future<void> _ready(DocumentController controller) async {
  final done = Completer<void>();
  void look() {
    if (done.isCompleted) {
      return;
    }
    if (controller.error case final error?) {
      done.completeError(error);
    } else if (controller.isReady) {
      done.complete();
    }
  }

  controller.addListener(look);
  look();
  try {
    await done.future.timeout(_timeout);
  } finally {
    controller.removeListener(look);
  }
}

/// Shows one document at a time, or nothing.
class _Stage extends StatefulWidget {
  const _Stage({super.key});

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> {
  /// How pages follow each other, or null for the default of the format.
  Axis? direction = Axis.vertical;

  DocumentSource? _source;
  DocumentController? _controller;

  /// Replaces what is shown, and returns the controller of the new document.
  Future<DocumentController?> show(DocumentSource? source) async {
    final old = _controller;
    final controller = source == null ? null : DocumentController();
    setState(() {
      _source = source;
      _controller = controller;
    });
    if (source == null) {
      await nextFrame();
    }
    // The old viewer is gone after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
    return controller;
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    if (source == null) {
      return const SizedBox.expand();
    }
    return DocumentViewer(
      key: ObjectKey(_controller),
      source: source,
      controller: _controller,
      scrollDirection: direction,
      loadingBuilder: (context) => const SizedBox.expand(),
    );
  }
}
