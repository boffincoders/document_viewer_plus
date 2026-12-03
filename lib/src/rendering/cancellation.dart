import 'dart:async';

import '../models/document_exception.dart';

/// Signals that a running load or render is no longer wanted.
///
/// Internal: widgets cancel their own work when they are disposed or their
/// source changes.
class CancellationToken {
  final Completer<void> _cancelled = Completer<void>();

  /// Whether [cancel] was called.
  bool get isCancelled => _cancelled.isCompleted;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _cancelled.future;

  /// Requests cancellation. Calling it again has no effect.
  void cancel() {
    if (!_cancelled.isCompleted) {
      _cancelled.complete();
    }
  }

  /// Throws a [DocumentErrorCode.cancelled] exception when cancelled.
  void throwIfCancelled() {
    if (isCancelled) {
      throw cancelledException;
    }
  }
}

/// The exception reported for cancelled work.
const DocumentException cancelledException = DocumentException(
  DocumentErrorCode.cancelled,
  'The request was cancelled.',
);
