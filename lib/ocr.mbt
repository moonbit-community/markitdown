///|
/// Use a caller-supplied local recognizer for a standalone image or the
/// textless or graphics-heavy pages with very little text. Page numbers are
/// one-based. Native text remains available when recognition adds no detail.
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
    guard self.metadata.contains("pages_without_text") ||
      self.metadata.contains("sparse_text_pages") else {
      return self
    }
    @string.parse_int(self.metadata["pages"])
  } else if is_image(self.format) {
    1
  } else {
    return self
  }
  let missing = Set::from_iter(
    self.metadata
    .get("pages_without_text")
    .unwrap_or(if pdf { "" } else { "1" })
    .split(",")
    .filter(s => !s.is_empty())
    .map(s => s.to_owned()),
  )
  let sparse = Set::from_iter(
    self.metadata
    .get("sparse_text_pages")
    .unwrap_or("")
    .split(",")
    .filter(s => !s.is_empty())
    .map(s => s.to_owned()),
  )
  let unresolved = []
  let out = Writer({ ..Options::default(), max_output_chars, })
  let mut index = 0
  let remaining = []
  for n in 1..<=pages {
    let start = out.length
    let label = "page \{n}"
    let mut original = ""
    if !pdf {
      out.block(self.content)
    } else if self.spans.get(index) is Some(span) && span.source == label {
      original = self.content[span.start:span.end].to_owned()
      out.block(original)
      index += 1
    }
    if missing.contains(n.to_string()) {
      let text = recognize(n).trim()
      if text.is_empty() {
        remaining.push(n.to_string())
      }
      out.block(text)
    } else if sparse.contains(n.to_string()) {
      let text = recognize(n).trim()
      if text.length() >= 32 && !original.contains(text) {
        out.block(text)
      } else {
        unresolved.push(n.to_string())
      }
    }
    out.mark(start, label)
  }
  for span in self.spans[if pdf { index } else { self.spans.length() }:] {
    let start = out.length
    out.block(self.content[span.start:span.end])
    out.mark(start, span.source)
  }
  let metadata = self.metadata.copy()
  metadata["ocr_pages"] = (missing.length() -
  remaining.length() +
  sparse.length() -
  unresolved.length()).to_string()
  let warnings = self.warnings.filter(s => {
    s != scan_warning(missing.length()) && s != sparse_warning(sparse.length())
  })
  if unresolved.is_empty() {
    metadata.remove("sparse_text_pages")
  } else {
    metadata["sparse_text_pages"] = unresolved.join(",")
    warnings.push(sparse_warning(unresolved.length()))
  }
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

///|
fn sparse_warning(n : Int32) -> String {
  "\{n} graphics-heavy PDF page(s) have very little selectable text. OCR may be needed."
}
