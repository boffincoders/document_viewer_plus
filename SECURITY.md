# Security Policy

## Supported versions

Security fixes are released for the latest published minor version.

## Reporting a vulnerability

Please do not open a public issue for security problems. Use
[GitHub private vulnerability reporting](https://github.com/boffincoders/document_viewer_plus/security/advisories/new)
to report it privately. Include a description, affected versions and steps to
reproduce. You will receive an acknowledgement as soon as possible.

`document_viewer_plus` renders PDFs with PDFium through the `pdfrx` package.
Network sources are downloaded only from the URL you pass, into memory, up to
a configurable size limit. Rendered thumbnails are cached in the app's private
cache directory under hashed file names and can be removed with
`DocumentRenderer.clearCache()`. The package does not log document contents,
URLs' query strings or request headers.
