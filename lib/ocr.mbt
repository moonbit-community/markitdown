///|
/// Use a caller-supplied local recognizer for a standalone image or the
/// textless pages of a PDF. Page numbers are one-based. The library does not
/// spawn a process or contact a service. Pages with text are never re-read.
///
/// ```mbt check
/// async test {
///   let doc = @lib.convert_bytes(b"GIF89a\x01\x00\x01\x00\x00\x00\x00")
///   let result = doc.with_ocr(page => "Page \{page}")
///   assert_true(result.content.contains("Page 1"))
/// }
/// ```
pub async fn Document::with_ocr(
  self : Document,
  recognize : async (Int32) -> String,
  max_output_chars~ : Int32 = Options::default().max_output_chars,
) -> Document {
  let pdf = self.format == "pdf"
  let pages = if pdf {
    guard self.metadata.contains("pages_without_text") else { return self }
    @string.parse_int(self.metadata["pages"])
  } else if is_image(self.format) {
    1
  } else {
    return self
  }
  let missing = Set::from_iter(
    self.metadata
    .get("pages_without_text")
    .unwrap_or("1")
    .split(",")
    .map(s => s.to_owned()),
  )
  let out = Writer({ ..Options::default(), max_output_chars, })
  let mut index = 0
  let remaining = []
  for n in 1..<=pages {
    let start = out.length
    let label = "page \{n}"
    if !pdf {
      out.block(self.content)
    } else if self.spans.get(index) is Some(span) && span.source == label {
      out.block(self.content[span.start:span.end])
      index += 1
    }
    if missing.contains(n.to_string()) {
      let text = recognize(n).trim()
      if text.is_empty() {
        remaining.push(n.to_string())
      }
      out.block(text)
    }
    out.mark(start, label)
  }
  for span in self.spans[index:] {
    let start = out.length
    out.block(self.content[span.start:span.end])
    out.mark(start, span.source)
  }
  let metadata = self.metadata.copy()
  metadata["ocr_pages"] = (missing.length() - remaining.length()).to_string()
  let warnings = self.warnings.filter(s => s != scan_warning(missing.length()))
  if remaining.is_empty() {
    metadata.remove("pages_without_text")
  } else {
    metadata["pages_without_text"] = remaining.join(",")
    warnings.push("OCR returned no text on page(s) \{remaining.join(", ")}")
  }
  {
    ..self,
    content: out.buf.to_string(),
    metadata,
    spans: out.spans,
    warnings,
  }
}

///|
fn scan_warning(n : Int32) -> String {
  "\{n} PDF page(s) without extractable text. OCR may be needed."
}
