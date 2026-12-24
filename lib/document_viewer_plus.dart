/// Flutter viewer for PDF, Word, PowerPoint, Excel, CSV, text and Markdown
/// documents.
///
/// Display a document with [DocumentViewer], show a cached preview with
/// [DocumentThumbnail], or render PNG thumbnails without a widget through
/// [DocumentRenderer]. Search with [DocumentController.search] or
/// [DocumentRenderer.search], and summarise on the device with
/// [DocumentRenderer.summarize]. Every failure is a typed [DocumentException].
///
/// ```dart
/// import 'package:document_viewer_plus/document_viewer_plus.dart';
///
/// DocumentViewer.file(path: '/documents/report.pdf');
/// DocumentViewer.bytes(bytes: docxBytes, name: 'notes.docx');
/// DocumentThumbnail.file(path: '/documents/report.pdf', width: 120, height: 160);
/// ```
library;

export 'package:pdfrx/pdfrx.dart' show PdfrxLocalizations;

export 'src/controllers/document_controller.dart'
    show DocumentController, DocumentLoadState;
export 'src/models/document_exception.dart'
    show DocumentErrorCode, DocumentException;
export 'src/models/document_format.dart' show DocumentFormat;
export 'src/models/document_highlight.dart' show DocumentHighlight;
export 'src/models/document_info.dart' show DocumentCapabilities, DocumentInfo;
export 'src/models/document_ocr.dart'
    show DocumentOcr, DocumentOcrPage, DocumentOcrResult, DocumentOcrWord;
export 'src/models/document_outline.dart' show DocumentOutlineEntry;
export 'src/models/document_overlay.dart'
    show DocumentPageOverlay, DocumentPageOverlayBuilder;
export 'src/models/document_page_size.dart' show DocumentPageSize;
export 'src/models/document_position.dart' show DocumentPosition;
export 'src/models/document_renderer_config.dart' show DocumentRendererConfig;
export 'src/models/document_source.dart'
    show
        BytesDocumentSource,
        DocumentSource,
        FileDocumentSource,
        NetworkDocumentSource;
export 'src/models/document_text.dart' show DocumentSearchMatch, DocumentText;
export 'src/rendering/document_renderer.dart' show DocumentRenderer;
export 'src/summary/document_summarizer.dart'
    show DocumentSummarizer, DocumentSummary, SummarySentence;
export 'src/summary/stop_words.dart' show englishStopWords;
export 'src/widgets/default_states.dart'
    show DefaultDocumentError, DefaultDocumentLoading;
export 'src/widgets/document_links.dart' show DocumentLinkHandler;
export 'src/widgets/document_thumbnail.dart'
    show DocumentThumbnail, DocumentThumbnailBuilder;
export 'src/widgets/document_toolbar.dart'
    show
        DocumentToolbar,
        DocumentToolbarAction,
        DocumentToolbarOptions,
        DocumentToolbarStyle;
export 'src/widgets/document_viewer.dart'
    show
        DocumentErrorBuilder,
        DocumentHighlightsCallback,
        DocumentLoadingBuilder,
        DocumentOverlayBuilder,
        DocumentPositionCallback,
        DocumentViewer;
