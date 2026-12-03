/// Flutter PDF viewer and PDF thumbnail generator.
///
/// Display a document with [DocumentViewer], show a cached preview with
/// [DocumentThumbnail], or render PNG thumbnails without a widget through
/// [DocumentRenderer]. Every failure is a typed [DocumentException].
///
/// ```dart
/// import 'package:document_viewer_plus/document_viewer_plus.dart';
///
/// DocumentViewer.file(path: '/documents/report.pdf');
/// DocumentThumbnail.file(path: '/documents/report.pdf', width: 120, height: 160);
/// ```
library;

export 'src/controllers/document_controller.dart'
    show DocumentController, DocumentLoadState;
export 'src/models/document_exception.dart'
    show DocumentErrorCode, DocumentException;
export 'src/models/document_format.dart' show DocumentFormat;
export 'src/models/document_info.dart' show DocumentCapabilities, DocumentInfo;
export 'src/models/document_renderer_config.dart' show DocumentRendererConfig;
export 'src/models/document_source.dart'
    show
        BytesDocumentSource,
        DocumentSource,
        FileDocumentSource,
        NetworkDocumentSource;
export 'src/rendering/document_renderer.dart' show DocumentRenderer;
export 'src/widgets/default_states.dart'
    show DefaultDocumentError, DefaultDocumentLoading;
export 'src/widgets/document_thumbnail.dart' show DocumentThumbnail;
export 'src/widgets/document_viewer.dart'
    show DocumentErrorBuilder, DocumentLoadingBuilder, DocumentViewer;
