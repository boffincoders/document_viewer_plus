# Changelog

All notable changes to this package are documented here. This project follows
[Semantic Versioning](https://semver.org/).

## 0.1.0

- First release: PDF viewer and PDF thumbnails for Android and iOS.
- `DocumentViewer` (`.file`, `.bytes`, `.network`) with scrolling, pinch zoom,
  page navigation, custom loading and error builders, and screen reader
  page announcements.
- `DocumentController` for loading state, zero-based page navigation, zoom
  and reloading with a password.
- `DocumentThumbnail` (`.file`, `.bytes`, `.network`): page previews rendered
  at the device pixel ratio, cached, and cancelled when removed.
- `DocumentRenderer.thumbnail` (PNG bytes, aspect ratio preserved),
  `DocumentRenderer.inspect`, `isSupported`, `capabilitiesOf`, `configure`
  and `clearCache`.
- Memory LRU and bounded disk thumbnail caches with hashed file names,
  de-duplication of identical requests and a limit on concurrent renders.
- Typed `DocumentException` errors for unsupported formats, missing, damaged,
  encrypted and oversized files, network failures and cancellation.
- DOCX is detected and reported as unsupported; DOCX preview is planned for
  0.2.0.
