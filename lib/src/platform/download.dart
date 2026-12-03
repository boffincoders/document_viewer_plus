import 'dart:typed_data';

import '../models/document_exception.dart';

/// The size cap and stop signal shared by the platform downloaders.
class DownloadLimits {
  /// Creates limits.
  const DownloadLimits({
    required this.maxBytes,
    required this.connectTimeout,
    required this.stop,
    required this.tooLarge,
  });

  /// Larger bodies fail with [tooLarge].
  final int maxBytes;

  /// The time allowed to connect, where the platform supports it.
  final Duration connectTimeout;

  /// Completes when the download must stop (cancelled, timed out or done).
  final Future<void> stop;

  /// Builds the error for a body of the given size.
  final DocumentException Function(int size) tooLarge;
}

/// Collects chunks, failing once [limits] is exceeded.
class LimitedBytesBuilder {
  /// Creates a builder.
  LimitedBytesBuilder(this.limits);

  /// The limits.
  final DownloadLimits limits;
  final BytesBuilder _builder = BytesBuilder(copy: false);

  /// Adds [chunk]; throws when the total exceeds the limit.
  void add(List<int> chunk) {
    _builder.add(chunk);
    if (_builder.length > limits.maxBytes) {
      throw limits.tooLarge(_builder.length);
    }
  }

  /// The collected bytes.
  Uint8List takeBytes() => _builder.takeBytes();
}

/// Throws for a non-2xx [status].
void checkHttpStatus(int status) {
  if (status < httpOk || status >= httpMultipleChoices) {
    throw DocumentException(
      DocumentErrorCode.network,
      'The server responded with HTTP $status.',
    );
  }
}

/// The first successful HTTP status.
const int httpOk = 200;

/// The first redirect status; 2xx ends before it.
const int httpMultipleChoices = 300;
