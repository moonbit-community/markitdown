# Security

Please use a [private advisory](https://github.com/moonbit-community/markitdown/security/advisories/new)
to report a suspected vulnerability. Include the version, platform, input
format, command and a minimal synthetic example. Keep private documents,
credentials and exploit details out of public issues.

## Running the converter

- Treat generated Markdown and exported files as untrusted content. Sanitize
  rendered HTML in the application that displays it. Markdown input can
  contain raw HTML, links and references to remote images.
- A URL supplied to the CLI makes network requests and can follow redirects.
  For untrusted inputs, restrict network access and pass the document bytes
  to the library instead of accepting arbitrary URLs.
- File conversion can read relative images when explicitly enabled. Use a
  dedicated input directory. Write output to a directory under your control.
  The library returns assets in memory. It never extracts archive paths to disk.
- Run optional OCR and speech recognition with trusted executables and
  local models. Keep those programs up to date.
- The [conversion limits](README.md#moonbit-library) apply to input, expanded
  content and output. For a public service, use process isolation, timeouts
  and operating system resource limits as well.
