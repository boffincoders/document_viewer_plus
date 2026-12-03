// The platform-specific parts of loading and caching: local files, HTTP
// downloads and the persistent thumbnail store. dart:io is used on Android
// and iOS; the browser's fetch API on the web.
export 'platform_io.dart' if (dart.library.js_interop) 'platform_web.dart';
