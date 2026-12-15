import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/cancellation.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Matcher _throwsCode(DocumentErrorCode code) =>
    throwsA(isA<DocumentException>().having((e) => e.code, 'code', code));

/// Holds messages back until [sending] completes.
class _SlowSurface extends FakeDocxSurface {
  Completer<void>? sending;

  @override
  Future<void> send(String message) async {
    await sending?.future;
    return super.send(message);
  }
}

void main() {
  test('sends the document in chunks and reads the page sizes', () async {
    final surface = FakeDocxSurface();
    final session = DocxSession(surface);
    final bytes = Uint8List(docxChunkBytes * 2 + 10);
    final sizes = await session.open(bytes);
    expect(sizes, const [Size(816, 1056), Size(816, 1056)]);
    expect(surface.calls, ['append', 'append', 'append', 'render']);
    expect(surface.appendedBytes, bytes.length);
    await session.dispose();
    expect(surface.disposed, isTrue);
  });

  test('reads text and thumbnails', () async {
    final session = DocxSession(FakeDocxSurface());
    await session.open(Uint8List(4));
    expect(await session.text(), ['First page text.', 'Second page text.']);
    expect(await session.thumbnail(0, 100, 100), fakePng);
    await session.dispose();
  });

  test('sends viewer commands with their arguments', () async {
    final surface = FakeDocxSurface();
    final session = DocxSession(surface);
    await session.open(Uint8List(4));
    const match = DocumentSearchMatch(
      pageIndex: 1,
      start: 2,
      end: 6,
      text: 'cond',
      context: 'Second',
    );
    await session.highlight(
      [match],
      0,
      color: const Color(0x80FFEB3B),
      activeColor: const Color(0xFFFF9800),
    );
    await session.goToMatch(0);
    await session.goToPage(1);
    await session.setZoom(1.5);
    await session.trackLayout(enabled: true);
    final byCall = {for (final r in surface.requests) r['call']: r['args']};
    expect(byCall['highlight'], {
      'matches': [
        {'page': 1, 'start': 2, 'end': 6},
      ],
      'current': 0,
      'color': 'rgba(255, 235, 59, 0.502)',
      'activeColor': 'rgba(255, 152, 0, 1.000)',
    });
    expect(byCall['goToPage'], {'index': 1});
    expect(byCall['setZoom'], {'zoom': 1.5});
    expect(byCall['trackLayout'], {'enabled': true});
    await session.dispose();
  });

  test('restores a place, switches selection and reads headings', () async {
    final surface = FakeDocxSurface(
      headings: [
        {'level': 1, 'title': 'Start', 'page': 0},
        {'level': 2, 'title': 'Detail', 'page': 1},
      ],
    );
    final offsets = <double>[];
    final selections = <String>[];
    final session = DocxSession(
      surface,
      onScroll: offsets.add,
      onSelection: selections.add,
    );
    await session.open(Uint8List(4));
    await session.restore(1, 0.25, 1.5);
    await session.restore(0, 0, null);
    await session.setSelectable(enabled: false);
    expect(await session.headings(), [
      (level: 1, title: 'Start', pageIndex: 0),
      (level: 2, title: 'Detail', pageIndex: 1),
    ]);
    expect(
      [
        for (final request in surface.requests)
          if (request['call'] == 'restore') request['args'],
      ],
      [
        {'index': 1, 'offset': 0.25, 'zoom': 1.5},
        {'index': 0, 'offset': 0},
      ],
    );
    surface
      ..post({'event': 'scroll', 'offset': 0.5})
      ..post({'event': 'selection', 'text': 'Detail'});
    await pumpEventQueue();
    expect(offsets, [0.5]);
    expect(selections, ['Detail']);
    await session.dispose();
  });

  test('reports page, zoom, layout and link events', () async {
    final surface = FakeDocxSurface();
    final pages = <int>[];
    final zooms = <double>[];
    final layouts = <List<({int pageIndex, Rect rect})>>[];
    final links = <Uri>[];
    final session = DocxSession(
      surface,
      onPage: pages.add,
      onZoom: zooms.add,
      onLayout: layouts.add,
      onLink: links.add,
    );
    await session.open(Uint8List(4));
    surface
      ..post({'event': 'page', 'index': 1})
      ..post({'event': 'zoom', 'zoom': 0.5})
      ..post({
        'event': 'layout',
        'pages': [
          {'index': 0, 'left': 10, 'top': 20, 'width': 300, 'height': 400},
        ],
      })
      ..post({'event': 'link', 'url': 'https://example.com/a'})
      ..post({'event': 'unknown'});
    await pumpEventQueue();
    expect(pages, [1]);
    expect(zooms, [0.5]);
    expect(layouts.single.single.pageIndex, 0);
    expect(layouts.single.single.rect, const Rect.fromLTWH(10, 20, 300, 400));
    expect(links, [Uri.parse('https://example.com/a')]);
    await session.dispose();
  });

  test('ignores messages that are not JSON objects', () async {
    final surface = FakeDocxSurface();
    final session = DocxSession(surface);
    await session.open(Uint8List(4));
    surface.post({'id': 99, 'ok': true});
    await pumpEventQueue();
    await session.dispose();
  });

  test('a render failure means the file is invalid', () async {
    final session = DocxSession(FakeDocxSurface(failCalls: {'render'}));
    await expectLater(
      session.open(Uint8List(4)),
      _throwsCode(DocumentErrorCode.invalidFile),
    );
    await session.dispose();
  });

  test('a document without pages is invalid', () async {
    final session = DocxSession(FakeDocxSurface(pageTexts: const []));
    await expectLater(
      session.open(Uint8List(4)),
      _throwsCode(DocumentErrorCode.invalidFile),
    );
    await session.dispose();
  });

  test('other failures are render errors', () async {
    final session = DocxSession(FakeDocxSurface(failCalls: {'thumbnail'}));
    await session.open(Uint8List(4));
    await expectLater(
      session.thumbnail(0, 10, 10),
      _throwsCode(DocumentErrorCode.renderFailed),
    );
    await session.dispose();
  });

  test('cancellation stops a pending request', () async {
    final session = DocxSession(FakeDocxSurface(silentCalls: {'render'}));
    final token = CancellationToken();
    final opening = session.open(Uint8List(4), cancellation: token);
    await pumpEventQueue();
    token.cancel();
    await expectLater(opening, _throwsCode(DocumentErrorCode.cancelled));
    await session.dispose();
  });

  test('closing fails pending requests and later calls', () async {
    final session = DocxSession(FakeDocxSurface(silentCalls: {'text'}));
    await session.open(Uint8List(4));
    final text = expectLater(
      session.text(),
      _throwsCode(DocumentErrorCode.cancelled),
    );
    await pumpEventQueue();
    await session.dispose();
    await text;
    await expectLater(
      session.goToPage(0),
      _throwsCode(DocumentErrorCode.cancelled),
    );
    await session.dispose();
  });

  test('closing while a request is being sent leaks no error', () async {
    final surface = _SlowSurface();
    final session = DocxSession(surface);
    await session.open(Uint8List(4));
    surface.sending = Completer<void>();
    final pending = expectLater(
      session.goToPage(1),
      _throwsCode(DocumentErrorCode.cancelled),
    );
    await session.dispose();
    // The request hears about it only once the message is out.
    await pumpEventQueue();
    surface.sending!.complete();
    await pending;
  });

  test('closing before the page loads fails the load', () async {
    final session = DocxSession(FakeDocxSurface(postLoaded: false));
    final opening = expectLater(
      session.open(Uint8List(4)),
      _throwsCode(DocumentErrorCode.cancelled),
    );
    await pumpEventQueue();
    await session.dispose();
    await opening;
  });
}
