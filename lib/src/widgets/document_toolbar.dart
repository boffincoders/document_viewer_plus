import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../controllers/document_controller.dart';
import '../exchange/document_file.dart';
import '../models/document_exception.dart';
import '../models/document_outline.dart';
import '../models/document_page_size.dart';
import '../platform/platform.dart';
import '../rendering/pdf/pdf_adapter.dart' show whilePdfiumIsIdle;
import '../summary/document_summarizer.dart';
import 'default_states.dart';
import 'material_scope.dart';

/// A button the app adds to the built-in toolbar.
///
/// ```dart
/// DocumentToolbarAction(
///   icon: Icons.ios_share,
///   tooltip: 'Share',
///   onPressed: share,
/// )
/// ```
@immutable
class DocumentToolbarAction {
  /// Creates an action. A null [onPressed] draws the button disabled.
  const DocumentToolbarAction({
    required this.icon,
    required this.tooltip,
    this.onPressed,
  });

  /// The button icon.
  final IconData icon;

  /// The button tooltip, also used by tests to find the button.
  final String tooltip;

  /// Called when the button is tapped.
  final VoidCallback? onPressed;

  @override
  bool operator ==(Object other) =>
      other is DocumentToolbarAction &&
      other.icon == icon &&
      other.tooltip == tooltip &&
      other.onPressed == onPressed;

  @override
  int get hashCode => Object.hash(icon, tooltip, onPressed);
}

/// Colors, text styles and size of the built-in toolbar.
///
/// Every value is optional: unset values follow the app's theme.
///
/// ```dart
/// DocumentToolbarOptions(
///   title: 'Annual report',
///   style: DocumentToolbarStyle(
///     backgroundColor: Colors.indigo,
///     foregroundColor: Colors.white,
///     elevation: 2,
///   ),
/// )
/// ```
@immutable
class DocumentToolbarStyle {
  /// Creates a toolbar style.
  const DocumentToolbarStyle({
    this.backgroundColor,
    this.foregroundColor,
    this.iconColor,
    this.titleTextStyle,
    this.pageIndicatorTextStyle,
    this.elevation,
    this.height,
  }) : assert(elevation == null || elevation >= 0, 'elevation is negative'),
       assert(height == null || height > 0, 'height must be positive');

  /// The toolbar's fill. Defaults to the theme's `surfaceContainer`.
  final Color? backgroundColor;

  /// The color of the title, page indicator, search text and icons.
  /// Defaults to the theme's `onSurface`.
  final Color? foregroundColor;

  /// The color of the buttons' icons. Defaults to [foregroundColor], or the
  /// theme's icon button color when that is unset too. Disabled buttons use
  /// it at reduced opacity.
  final Color? iconColor;

  /// The title's text style, merged over the theme's `titleMedium`.
  final TextStyle? titleTextStyle;

  /// The "page / pages" text style, merged over the theme's `bodyMedium`.
  final TextStyle? pageIndicatorTextStyle;

  /// The toolbar's elevation. Defaults to 0.
  final double? elevation;

  /// The height of the row of buttons, without the search row. Defaults to
  /// the Material toolbar height, 56.
  final double? height;

  @override
  bool operator ==(Object other) =>
      other is DocumentToolbarStyle &&
      other.backgroundColor == backgroundColor &&
      other.foregroundColor == foregroundColor &&
      other.iconColor == iconColor &&
      other.titleTextStyle == titleTextStyle &&
      other.pageIndicatorTextStyle == pageIndicatorTextStyle &&
      other.elevation == elevation &&
      other.height == height;

  @override
  int get hashCode => Object.hash(
    backgroundColor,
    foregroundColor,
    iconColor,
    titleTextStyle,
    pageIndicatorTextStyle,
    elevation,
    height,
  );
}

/// Which controls the built-in toolbar shows, and its title.
///
/// Pass it to `DocumentViewer.toolbar` to show a toolbar above the document,
/// or build a [DocumentToolbar] yourself to place it elsewhere. Every control
/// can be turned off. [actions] adds the app's own buttons after those
/// controls:
///
/// ```dart
/// DocumentViewer.file(
///   path: path,
///   toolbar: DocumentToolbarOptions(
///     title: 'Annual report',
///     showSummary: false,
///     actions: [
///       DocumentToolbarAction(
///         icon: Icons.ios_share,
///         tooltip: 'Share',
///         onPressed: share,
///       ),
///     ],
///   ),
/// );
/// ```
///
/// Labels and tooltips are in English. Action tooltips are the app's own.
@immutable
class DocumentToolbarOptions {
  /// Creates toolbar options. Every control is shown by default.
  const DocumentToolbarOptions({
    this.title,
    this.showBackButton = true,
    this.showPageIndicator = true,
    this.showZoom = true,
    this.showSearch = true,
    this.showSummary = true,
    this.summarySentences = DocumentSummarizer.defaultMaxSentences,
    this.summarizer = const DocumentSummarizer(),
    this.actions = const [],
    this.style = const DocumentToolbarStyle(),
    this.showLayout = true,
    this.pageSizes = DocumentPageSize.common,
    this.showOutline = true,
    this.showShare = true,
    this.showPrint = true,
    this.showRotate = true,
    this.showReadingMode = true,
  }) : assert(summarySentences > 0, 'summarySentences must be positive');

  /// The name shown at the start of the toolbar, such as the file name.
  final String? title;

  /// Whether to show a back button when the current route can be popped.
  final bool showBackButton;

  /// Whether to show "page / pages".
  final bool showPageIndicator;

  /// Whether to show the zoom out and zoom in buttons.
  final bool showZoom;

  /// Whether to show the search button, which opens a search field with
  /// the match count and previous and next buttons.
  final bool showSearch;

  /// Whether to show the summary button, which opens an on-device summary;
  /// tapping a sentence scrolls to its page.
  final bool showSummary;

  /// The number of sentences in the summary.
  final int summarySentences;

  /// Builds the summary.
  final DocumentSummarizer summarizer;

  /// Buttons added after the built-in controls, in this order.
  final List<DocumentToolbarAction> actions;

  /// The toolbar's colors, text styles and size.
  final DocumentToolbarStyle style;

  /// Whether to show the layout button. Its menu switches between vertical
  /// and horizontal scrolling and, for Excel and CSV documents,
  /// picks a paper size from [pageSizes] or the screen layout.
  final bool showLayout;

  /// The paper sizes the layout menu offers for formats that use one. Empty
  /// to offer none.
  final List<DocumentPageSize> pageSizes;

  /// Whether to show the outline button. It opens the document outline and
  /// jumps to the chosen entry. The button appears only once the document
  /// has an outline: a PDF with bookmarks. Other documents show no button.
  final bool showOutline;

  /// Whether to show the share button. It shares the original file.
  final bool showShare;

  /// Whether to show the print button. Printing is available for PDF; the
  /// button is disabled for other formats. Sharing still works for them.
  final bool showPrint;

  /// Whether to show the rotate button, which turns every page a quarter
  /// turn to the right. It appears only for documents that can turn: PDF.
  final bool showRotate;

  /// Whether to show the reading button, which switches between pages and
  /// one column of text that fits the screen. It appears only for documents
  /// that can do so: Word. The layout button is hidden in reading mode,
  /// where its choices have no effect.
  final bool showReadingMode;

  @override
  bool operator ==(Object other) =>
      other is DocumentToolbarOptions &&
      other.title == title &&
      other.showBackButton == showBackButton &&
      other.showPageIndicator == showPageIndicator &&
      other.showZoom == showZoom &&
      other.showSearch == showSearch &&
      other.showSummary == showSummary &&
      other.summarySentences == summarySentences &&
      other.summarizer == summarizer &&
      other.style == style &&
      other.showLayout == showLayout &&
      other.showOutline == showOutline &&
      other.showShare == showShare &&
      other.showPrint == showPrint &&
      other.showRotate == showRotate &&
      other.showReadingMode == showReadingMode &&
      listEquals(other.pageSizes, pageSizes) &&
      _sameActions(other.actions);

  bool _sameActions(List<DocumentToolbarAction> other) {
    if (actions.length != other.length) {
      return false;
    }
    for (var i = 0; i < actions.length; i++) {
      if (actions[i] != other[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    title,
    showBackButton,
    showPageIndicator,
    showZoom,
    showSearch,
    showSummary,
    summarySentences,
    summarizer,
    Object.hashAll(actions),
    style,
    showLayout,
    showOutline,
    showShare,
    showPrint,
    showRotate,
    showReadingMode,
    Object.hashAll(pageSizes),
  );
}

/// A Material toolbar for a `DocumentViewer`: title, page indicator, zoom,
/// search and summary, each optional through [options].
///
/// `DocumentViewer` builds one when its `toolbar` is set. Build it directly
/// to put it somewhere else, for example in your own layout:
///
/// ```dart
/// Column(
///   children: [
///     DocumentToolbar(controller: controller),
///     Expanded(child: DocumentViewer.file(path: path, controller: controller)),
///   ],
/// );
/// ```
class DocumentToolbar extends StatefulWidget {
  /// Creates a toolbar that drives [controller].
  const DocumentToolbar({
    super.key,
    required this.controller,
    this.options = const DocumentToolbarOptions(),
  });

  /// The controller of the viewer.
  final DocumentController controller;

  /// Which controls to show.
  final DocumentToolbarOptions options;

  /// The key of the search button.
  static const Key searchButtonKey = ValueKey('document_viewer_plus.search');

  /// The key of the summary button.
  static const Key summaryButtonKey = ValueKey('document_viewer_plus.summary');

  /// The key of the zoom in button.
  static const Key zoomInKey = ValueKey('document_viewer_plus.zoomIn');

  /// The key of the zoom out button.
  static const Key zoomOutKey = ValueKey('document_viewer_plus.zoomOut');

  /// The key of the layout button, whose menu sets the scroll direction and
  /// page size.
  static const Key layoutKey = ValueKey('document_viewer_plus.layout');

  /// The key of the "More" button, which holds the controls that do not
  /// fit in the toolbar on narrow screens.
  static const Key moreKey = ValueKey('document_viewer_plus.more');

  /// The key of the search text field.
  static const Key searchFieldKey = ValueKey('document_viewer_plus.query');

  /// The key of the search status text ("2 of 5", "No matches").
  static const Key searchStatusKey = ValueKey('document_viewer_plus.status');

  /// The key of the previous match button.
  static const Key previousMatchKey = ValueKey(
    'document_viewer_plus.previousMatch',
  );

  /// The key of the next match button.
  static const Key nextMatchKey = ValueKey('document_viewer_plus.nextMatch');

  /// The key of the page indicator text.
  static const Key pageIndicatorKey = ValueKey('document_viewer_plus.page');

  /// The key of the reading button.
  static const Key readingModeButtonKey = ValueKey(
    'document_viewer_plus.readingMode',
  );

  /// The key of the outline button.
  static const Key outlineButtonKey = ValueKey('document_viewer_plus.outline');

  /// The key of the share button.
  static const Key shareButtonKey = ValueKey('document_viewer_plus.share');

  /// The key of the print button.
  static const Key printButtonKey = ValueKey('document_viewer_plus.print');

  /// The key of the rotate button.
  static const Key rotateButtonKey = ValueKey('document_viewer_plus.rotate');

  /// The key of the outline entry at [path], such as `0` or `1.0` for a
  /// nested entry.
  static Key outlineEntryKey(String path) =>
      ValueKey('document_viewer_plus.outline.$path');

  /// The key of the summary sentence at [index].
  static Key summarySentenceKey(int index) =>
      ValueKey('document_viewer_plus.sentence.$index');

  @override
  State<DocumentToolbar> createState() => _DocumentToolbarState();
}

/// The share of the screen height the summary sheet may take.
const double _summaryHeightFactor = 0.7;

/// The widest the summary sheet gets on large screens.
const double _summaryMaxWidth = 640;

/// The corner radius of the summary sheet.
const double _sheetRadius = 28;

/// How long the summary sheet takes to slide in.
const Duration _sheetTransition = Duration(milliseconds: 250);

/// The opacity of a disabled button's icon, as in Material 3.
const double _disabledIconOpacity = 0.38;

/// The width of a toolbar button.
const double _buttonWidth = 48;

/// The space before the title when there is no back button, and after the
/// last button.
const double _titleInset = 16;
const double _endInset = 4;

/// The narrowest the title gets before buttons move into the "More" menu.
const double _minTitleWidth = 96;

/// The padding on each side of the page indicator.
const double _indicatorPadding = 8;

/// The space between an icon and its label in the "More" menu.
const double _menuIconGap = 12;

/// The opacity of the search hint relative to the toolbar's text.
const double _hintOpacity = 0.6;

/// The scrim behind the summary sheet.
const Color _barrierColor = Color(0x8A000000);

/// Shown when sharing fails. The failure itself is not logged.
const String _shareFailed = 'The document could not be shared.';

/// Shown when saving a copy fails, where there is no share sheet.
const String _saveFailed = 'The copy could not be saved.';

/// Shown when a document cannot be shown in reading mode.
const String _readingFailed = 'Reading view is not available for this file.';

/// Shown when printing fails. The failure itself is not logged.
const String _printFailed = 'The document could not be printed.';

class _DocumentToolbarState extends State<DocumentToolbar> {
  final TextEditingController _query = TextEditingController();
  bool _searchOpen = false;
  bool _sending = false;

  DocumentController get _controller => widget.controller;

  @override
  void didUpdateWidget(DocumentToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller && _searchOpen) {
      _searchOpen = false;
      _query.clear();
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  bool get _hasText =>
      _controller.isReady && (_controller.info?.capabilities.text ?? false);

  bool get _hasOutline => _controller.isReady && _controller.outline.isNotEmpty;

  bool get _canRotate =>
      _controller.isReady && (_controller.info?.capabilities.rotation ?? false);

  bool get _canReflow =>
      _controller.isReady &&
      (_controller.info?.capabilities.readingMode ?? false);

  bool get _reading => _canReflow && _controller.readingMode;

  bool get _canPrint => _canShare && documentCanPrint(_controller.info?.format);

  String get _shareLabel => sharingSavesCopy ? 'Save a copy' : 'Share';

  IconData get _readingIcon =>
      _reading ? Icons.description_outlined : Icons.chrome_reader_mode_outlined;

  IconData get _shareIcon =>
      sharingSavesCopy ? Icons.download_outlined : Icons.ios_share;

  bool get _canShare => _controller.isReady && !_sending;

  void _toggleSearch() {
    setState(() => _searchOpen = !_searchOpen);
    if (!_searchOpen) {
      _query.clear();
      if (_controller.isReady) {
        _controller.clearSearch();
      }
    }
  }

  Future<void> _search(String query) async {
    try {
      await _controller.search(query);
    } on DocumentException catch (error) {
      _showMessage(DefaultDocumentError.describe(error.code));
    } on StateError {
      // The document closed while searching.
    }
  }

  void _showMessage(String message) {
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _toggleReading() async {
    try {
      await _controller.setReadingMode(!_controller.readingMode);
    } on DocumentException {
      _showMessage(_readingFailed);
    }
  }

  Future<void> _showSummary() async {
    final options = widget.options;
    final summary = _controller.summarize(
      maxSentences: options.summarySentences,
      summarizer: options.summarizer,
    )..ignore(); // The sheet shows errors; never report them as unhandled.
    // A widgets-level route, so the sheet works in apps built with
    // package:flutter/material.dart as well as package:material_ui.
    final pageIndex = await showGeneralDialog<int>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close summary',
      barrierColor: _barrierColor,
      transitionDuration: _sheetTransition,
      pageBuilder: (dialogContext, _, _) => materialScope(
        dialogContext,
        Align(
          alignment: Alignment.bottomCenter,
          child: _SummarySheet(summary: summary),
        ),
      ),
      transitionBuilder: (context, animation, _, child) => SlideTransition(
        position: Tween(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
        child: child,
      ),
    );
    if (pageIndex != null && mounted && _controller.isReady) {
      await _controller.goToPage(pageIndex);
    }
  }

  Future<void> _showOutline() async {
    final outline = _controller.outline;
    if (outline.isEmpty || !mounted) {
      return;
    }
    final entry = await showGeneralDialog<DocumentOutlineEntry>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close outline',
      barrierColor: _barrierColor,
      transitionDuration: _sheetTransition,
      pageBuilder: (dialogContext, _, _) => materialScope(
        dialogContext,
        Align(
          alignment: Alignment.bottomCenter,
          child: _OutlineSheet(entries: outline),
        ),
      ),
      transitionBuilder: (context, animation, _, child) => SlideTransition(
        position: Tween(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
        child: child,
      ),
    );
    if (entry != null && mounted && _controller.isReady) {
      await _controller.goToOutline(entry);
    }
  }

  Future<void> _shareDocument() => _sendDocument(printDocument: false);

  Future<void> _printDocument() => _sendDocument(printDocument: true);

  /// Shares the original bytes, or prints them when [printDocument] is
  /// true. Plugin failures become a short message; contents are not logged.
  Future<void> _sendDocument({required bool printDocument}) async {
    if (_sending || !_controller.isReady) {
      return;
    }
    setState(() => _sending = true);
    try {
      final bytes = await controllerDocumentBytes(_controller);
      if (!mounted || bytes == null) {
        return;
      }
      final format = _controller.info?.format;
      final name = documentShareName(controllerSource(_controller), format);
      if (printDocument) {
        await whilePdfiumIsIdle(
          () => Printing.layoutPdf(name: name, onLayout: (_) async => bytes),
        );
      } else {
        final copy = await shareDocumentBytes(
          bytes: bytes,
          name: name,
          mimeType: documentMimeType(format),
          origin: _shareOrigin(),
        );
        if (copy != null) {
          _showMessage('Saved to $copy');
        }
      }
    } on Object {
      _showMessage(
        printDocument
            ? _printFailed
            : sharingSavesCopy
            ? _saveFailed
            : _shareFailed,
      );
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  Rect? _shareOrigin() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      return null;
    }
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    final theme = Theme.of(context);
    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    return materialScope(context, _buildBar(context, options, theme, canPop));
  }

  /// The controls in display order, each with the entries it shows in the
  /// "More" menu.
  List<_Control> _controls(DocumentToolbarOptions options, bool ready) => [
    if (options.showZoom) ...[
      _Control(
        rank: 4,
        button: IconButton(
          key: DocumentToolbar.zoomOutKey,
          tooltip: 'Zoom out',
          icon: const Icon(Icons.zoom_out),
          onPressed: ready ? _controller.zoomOut : null,
        ),
        entries: [
          _moreItem(
            Icons.zoom_out,
            'Zoom out',
            ready ? () => unawaited(_controller.zoomOut()) : null,
          ),
        ],
      ),
      _Control(
        rank: 3,
        button: IconButton(
          key: DocumentToolbar.zoomInKey,
          tooltip: 'Zoom in',
          icon: const Icon(Icons.zoom_in),
          onPressed: ready ? _controller.zoomIn : null,
        ),
        entries: [
          _moreItem(
            Icons.zoom_in,
            'Zoom in',
            ready ? () => unawaited(_controller.zoomIn()) : null,
          ),
        ],
      ),
    ],
    if (options.showReadingMode && _canReflow)
      _Control(
        rank: 2,
        button: IconButton(
          key: DocumentToolbar.readingModeButtonKey,
          tooltip: _reading ? 'Page view' : 'Reading view',
          icon: Icon(_readingIcon),
          onPressed: () => unawaited(_toggleReading()),
        ),
        entries: [
          _moreItem(
            _readingIcon,
            _reading ? 'Page view' : 'Reading view',
            () => unawaited(_toggleReading()),
          ),
        ],
      ),
    if (options.showLayout && !_reading)
      _Control(
        rank: 5,
        button: PopupMenuButton<VoidCallback>(
          key: DocumentToolbar.layoutKey,
          tooltip: 'Layout',
          icon: Icon(_layoutIcon(_controller)),
          enabled: ready,
          onSelected: (choose) => choose(),
          itemBuilder: (context) =>
              _layoutEntries(_controller, options.pageSizes),
        ),
        entries: ready
            ? [
                const PopupMenuDivider(),
                ..._layoutEntries(_controller, options.pageSizes),
                const PopupMenuDivider(),
              ]
            : const [],
      ),
    if (options.showSearch)
      _Control(
        rank: 1,
        button: IconButton(
          key: DocumentToolbar.searchButtonKey,
          tooltip: _searchOpen ? 'Close search' : 'Search',
          icon: Icon(_searchOpen ? Icons.search_off : Icons.search),
          onPressed: _hasText || _searchOpen ? _toggleSearch : null,
        ),
        entries: [
          _moreItem(
            _searchOpen ? Icons.search_off : Icons.search,
            _searchOpen ? 'Close search' : 'Search',
            _hasText || _searchOpen ? _toggleSearch : null,
          ),
        ],
      ),
    if (options.showSummary)
      _Control(
        rank: 6,
        button: IconButton(
          key: DocumentToolbar.summaryButtonKey,
          tooltip: 'Summary',
          icon: const Icon(Icons.summarize_outlined),
          onPressed: _hasText ? _showSummary : null,
        ),
        entries: [
          _moreItem(
            Icons.summarize_outlined,
            'Summary',
            _hasText ? () => unawaited(_showSummary()) : null,
          ),
        ],
      ),
    if (options.showOutline && _hasOutline)
      _Control(
        rank: 8,
        button: IconButton(
          key: DocumentToolbar.outlineButtonKey,
          tooltip: 'Outline',
          icon: const Icon(Icons.account_tree_outlined),
          onPressed: () => unawaited(_showOutline()),
        ),
        entries: [
          _moreItem(
            Icons.account_tree_outlined,
            'Outline',
            () => unawaited(_showOutline()),
          ),
        ],
      ),
    if (options.showShare)
      _Control(
        rank: 9,
        button: IconButton(
          key: DocumentToolbar.shareButtonKey,
          tooltip: _shareLabel,
          icon: Icon(_shareIcon),
          onPressed: _canShare ? () => unawaited(_shareDocument()) : null,
        ),
        entries: [
          _moreItem(
            _shareIcon,
            _shareLabel,
            _canShare ? () => unawaited(_shareDocument()) : null,
          ),
        ],
      ),
    if (options.showPrint)
      _Control(
        rank: 10,
        button: IconButton(
          key: DocumentToolbar.printButtonKey,
          tooltip: 'Print',
          icon: const Icon(Icons.print_outlined),
          onPressed: _canPrint ? () => unawaited(_printDocument()) : null,
        ),
        entries: [
          _moreItem(
            Icons.print_outlined,
            'Print',
            _canPrint ? () => unawaited(_printDocument()) : null,
          ),
        ],
      ),
    if (options.showRotate && _canRotate)
      _Control(
        rank: 11,
        button: IconButton(
          key: DocumentToolbar.rotateButtonKey,
          tooltip: 'Rotate',
          icon: const Icon(Icons.rotate_90_degrees_cw_outlined),
          onPressed: () => unawaited(_controller.rotateClockwise()),
        ),
        entries: [
          _moreItem(
            Icons.rotate_90_degrees_cw_outlined,
            'Rotate',
            () => unawaited(_controller.rotateClockwise()),
          ),
        ],
      ),
    for (final action in options.actions)
      _Control(
        rank: 7,
        button: IconButton(
          tooltip: action.tooltip,
          icon: Icon(action.icon),
          onPressed: action.onPressed,
        ),
        entries: [_moreItem(action.icon, action.tooltip, action.onPressed)],
      ),
  ];

  Widget _buildRow(
    BuildContext context,
    DocumentToolbarOptions options,
    ThemeData theme, {
    required bool canPop,
    required int? count,
    required bool ready,
    required double width,
  }) {
    final style = options.style;
    final foreground = style.foregroundColor;
    final back = options.showBackButton && canPop;
    final indicatorStyle = theme.textTheme.bodyMedium
        ?.copyWith(color: foreground)
        .merge(style.pageIndicatorTextStyle);
    final indicator = options.showPageIndicator && count != null
        ? '${_controller.pageIndex + 1} / $count'
        : null;
    var room =
        width -
        (back ? _buttonWidth : _titleInset) -
        _endInset -
        ((options.title ?? '').isEmpty ? 0 : _minTitleWidth);
    if (indicator != null) {
      final painter = TextPainter(
        text: TextSpan(text: indicator, style: indicatorStyle),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      room -= painter.width + 2 * _indicatorPadding;
      painter.dispose();
    }
    final controls = _controls(options, ready);
    var shown = controls;
    var overflow = const <_Control>[];
    if (controls.length * _buttonWidth > room) {
      // Keep the best-ranked controls that fit beside the "More" button.
      final slots = math.max(0, (room / _buttonWidth).floor() - 1);
      final kept = ([
        ...controls,
      ]..sort((a, b) => a.rank - b.rank)).take(slots).toSet();
      shown = [
        for (final c in controls)
          if (kept.contains(c)) c,
      ];
      overflow = [
        for (final c in controls)
          if (!kept.contains(c)) c,
      ];
    }
    final entries = [for (final c in overflow) ...c.entries];
    // Drop dividers at the ends and doubled dividers.
    final tidy = <PopupMenuEntry<VoidCallback>>[];
    for (final entry in entries) {
      final divider = entry is PopupMenuDivider;
      if (divider && (tidy.isEmpty || tidy.last is PopupMenuDivider)) {
        continue;
      }
      tidy.add(entry);
    }
    if (tidy.isNotEmpty && tidy.last is PopupMenuDivider) {
      tidy.removeLast();
    }
    return Row(
      children: [
        if (back)
          IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.maybePop(context),
          )
        else
          const SizedBox(width: _titleInset),
        Expanded(
          child: Text(
            options.title ?? '',
            style: theme.textTheme.titleMedium
                ?.copyWith(color: foreground)
                .merge(style.titleTextStyle),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (indicator != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: _indicatorPadding),
            child: Text(
              indicator,
              key: DocumentToolbar.pageIndicatorKey,
              style: indicatorStyle,
            ),
          ),
        for (final control in shown) control.button,
        if (overflow.isNotEmpty)
          PopupMenuButton<VoidCallback>(
            key: DocumentToolbar.moreKey,
            tooltip: 'More',
            icon: const Icon(Icons.more_vert),
            onSelected: (run) => run(),
            itemBuilder: (context) => tidy,
          ),
        const SizedBox(width: _endInset),
      ],
    );
  }

  Widget _buildBar(
    BuildContext context,
    DocumentToolbarOptions options,
    ThemeData theme,
    bool canPop,
  ) {
    final style = options.style;
    final foreground = style.foregroundColor;
    final iconColor = style.iconColor ?? foreground;
    Widget bar = SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final count = _controller.pageCount;
          final ready = _controller.isReady;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: style.height ?? kToolbarHeight,
                child: LayoutBuilder(
                  builder: (context, constraints) => _buildRow(
                    context,
                    options,
                    theme,
                    canPop: canPop,
                    count: count,
                    ready: ready,
                    width: constraints.maxWidth,
                  ),
                ),
              ),
              if (options.showSearch && _searchOpen)
                _SearchRow(
                  controller: _controller,
                  query: _query,
                  onSubmitted: _search,
                  textColor: foreground,
                ),
            ],
          );
        },
      ),
    );
    if (foreground != null) {
      bar = DefaultTextStyle.merge(
        style: TextStyle(color: foreground),
        child: bar,
      );
    }
    if (iconColor != null) {
      bar = IconButtonTheme(
        data: IconButtonThemeData(
          style: IconButton.styleFrom(
            foregroundColor: iconColor,
            disabledForegroundColor: iconColor.withValues(
              alpha: _disabledIconOpacity,
            ),
          ),
        ),
        child: bar,
      );
    }
    return Material(
      color: style.backgroundColor ?? theme.colorScheme.surfaceContainer,
      elevation: style.elevation ?? 0,
      child: bar,
    );
  }
}

/// The layout choices: scroll direction and, where the format uses one,
/// the page size. Each entry's value runs the choice.
List<PopupMenuEntry<VoidCallback>> _layoutEntries(
  DocumentController controller,
  List<DocumentPageSize> pageSizes,
) {
  final direction = controller.scrollDirection;
  final current = controller.pageSize;
  final paper =
      pageSizes.isNotEmpty && (controller.info?.capabilities.pageSize ?? false);
  void scroll(Axis axis) {
    if (controller.isReady) {
      controller.setScrollDirection(axis);
    }
  }

  void size(DocumentPageSize? size) {
    if (controller.isReady) {
      unawaited(controller.setPageSize(size));
    }
  }

  return [
    CheckedPopupMenuItem(
      value: () => scroll(Axis.vertical),
      checked: direction == Axis.vertical,
      child: const Text('Scroll vertically'),
    ),
    CheckedPopupMenuItem(
      value: () => scroll(Axis.horizontal),
      checked: direction == Axis.horizontal,
      child: const Text('Scroll horizontally'),
    ),
    if (paper) ...[
      const PopupMenuDivider(),
      CheckedPopupMenuItem(
        value: () => size(null),
        checked: current == null,
        child: const Text('Fit to screen'),
      ),
      for (final pageSize in pageSizes)
        CheckedPopupMenuItem(
          value: () => size(pageSize),
          checked: current == pageSize,
          child: Text(
            pageSize.name ??
                '${pageSize.width.round()} × ${pageSize.height.round()} pt',
          ),
        ),
    ],
  ];
}

/// The icon of the layout button for the current scroll direction.
IconData _layoutIcon(DocumentController controller) =>
    controller.scrollDirection == Axis.vertical
    ? Icons.view_agenda_outlined
    : Icons.view_week_outlined;

/// One toolbar control: its button, and its entries when it moves into the
/// "More" menu. Controls with a lower [rank] stay in the bar longest.
class _Control {
  const _Control({
    required this.rank,
    required this.button,
    required this.entries,
  });

  final int rank;
  final Widget button;
  final List<PopupMenuEntry<VoidCallback>> entries;
}

/// A "More" menu entry with an icon and a label.
PopupMenuItem<VoidCallback> _moreItem(
  IconData icon,
  String label,
  VoidCallback? onSelected,
) => PopupMenuItem(
  value: onSelected,
  enabled: onSelected != null,
  child: Row(
    children: [
      Icon(icon),
      const SizedBox(width: _menuIconGap),
      Flexible(child: Text(label)),
    ],
  ),
);

class _SearchRow extends StatelessWidget {
  const _SearchRow({
    required this.controller,
    required this.query,
    required this.onSubmitted,
    this.textColor,
  });

  final DocumentController controller;
  final TextEditingController query;
  final ValueChanged<String> onSubmitted;
  final Color? textColor;

  String get _status {
    final matches = controller.searchMatches;
    if (controller.isSearching) {
      return '…';
    }
    if (controller.searchQuery == null) {
      return '';
    }
    if (matches.isEmpty) {
      return 'No matches';
    }
    return '${(controller.currentMatchIndex ?? 0) + 1} of ${matches.length}';
  }

  @override
  Widget build(BuildContext context) {
    final hasMatches = controller.searchMatches.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: DocumentToolbar.searchFieldKey,
              controller: query,
              autofocus: true,
              textInputAction: TextInputAction.search,
              style: textColor == null ? null : TextStyle(color: textColor),
              cursorColor: textColor,
              decoration: InputDecoration(
                hintText: 'Search the document',
                hintStyle: textColor == null
                    ? null
                    : TextStyle(
                        color: textColor!.withValues(alpha: _hintOpacity),
                      ),
                isDense: true,
              ),
              onSubmitted: onSubmitted,
            ),
          ),
          const SizedBox(width: 8),
          Text(_status, key: DocumentToolbar.searchStatusKey),
          IconButton(
            key: DocumentToolbar.previousMatchKey,
            tooltip: 'Previous match',
            icon: const Icon(Icons.keyboard_arrow_up),
            onPressed: hasMatches ? controller.previousMatch : null,
          ),
          IconButton(
            key: DocumentToolbar.nextMatchKey,
            tooltip: 'Next match',
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: hasMatches ? controller.nextMatch : null,
          ),
        ],
      ),
    );
  }
}

/// How far each nested outline level is indented.
const double _outlineIndent = 16;

class _OutlineSheet extends StatelessWidget {
  const _OutlineSheet({required this.entries});

  final List<DocumentOutlineEntry> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(_sheetRadius)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: _summaryMaxWidth,
            maxHeight: MediaQuery.sizeOf(context).height * _summaryHeightFactor,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
            children: [
              Text('Outline', style: theme.textTheme.titleLarge),
              ..._outlineTiles(context, entries, '', 0),
            ],
          ),
        ),
      ),
    );
  }
}

List<Widget> _outlineTiles(
  BuildContext context,
  List<DocumentOutlineEntry> entries,
  String prefix,
  int depth,
) {
  final tiles = <Widget>[];
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    final path = prefix.isEmpty ? '$i' : '$prefix.$i';
    final page = entry.pageIndex;
    tiles.add(
      ListTile(
        key: DocumentToolbar.outlineEntryKey(path),
        contentPadding: EdgeInsets.only(left: depth * _outlineIndent),
        title: Text(entry.title),
        subtitle: page == null ? null : Text('Page ${page + 1}'),
        enabled: page != null,
        onTap: page == null ? null : () => Navigator.pop(context, entry),
      ),
    );
    tiles.addAll(_outlineTiles(context, entry.children, path, depth + 1));
  }
  return tiles;
}

/// Shows a summary; tapping a sentence closes the sheet with its page.
class _SummarySheet extends StatelessWidget {
  const _SummarySheet({required this.summary});

  final Future<DocumentSummary> summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(_sheetRadius)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: _summaryMaxWidth,
            maxHeight: MediaQuery.sizeOf(context).height * _summaryHeightFactor,
          ),
          child: FutureBuilder<DocumentSummary>(
            future: summary,
            builder: (context, snapshot) {
              final error = snapshot.error;
              if (error != null) {
                return Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    error is DocumentException
                        ? DefaultDocumentError.describe(error.code)
                        : 'The summary could not be created.',
                  ),
                );
              }
              final data = snapshot.data;
              if (data == null) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              return ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
                children: [
                  Text('Summary', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                    '${data.sentences.length} of ${data.sentenceCount} '
                    'sentences, made on this device',
                    style: theme.textTheme.bodySmall,
                  ),
                  for (final (index, sentence) in data.sentences.indexed)
                    ListTile(
                      key: DocumentToolbar.summarySentenceKey(index),
                      contentPadding: EdgeInsets.zero,
                      title: Text(sentence.text),
                      subtitle: sentence.pageIndex == null
                          ? null
                          : Text('Page ${sentence.pageIndex! + 1}'),
                      onTap: () => Navigator.pop(context, sentence.pageIndex),
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final keyword in data.keywords)
                        Chip(label: Text(keyword)),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
