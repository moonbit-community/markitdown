///|
/// The rendered document. No files are written by the library.
pub struct Document {
  format : String
  content : String
  metadata : Map[String, String]
  spans : Array[Span]
  assets : Array[Asset]
  warnings : Array[String]
}

///|
/// A half-open UTF-16 range in Document.content, with its input location.
#derive(ToJson)
pub struct Span {
  start : Int32
  end : Int32
  source : String
}

///|
/// A generated basename and its payload. Untrusted filenames never become paths.
pub struct Asset {
  name : String
  media_type : String
  data : Bytes
}

///|
/// How to render embedded images. External uses a caller-supplied URL prefix
/// and returns the referenced files in Document.assets.
pub(all) enum Images {
  AltText
  External(String)
  Inline
}

///|
/// Explicit format and charset override detection. Limits apply to the whole
/// conversion, including nested documents.
pub(all) struct Options {
  format : String?
  charset : String?
  images : Images
  max_input_bytes : Int32
  max_expanded_bytes : Int32
  max_output_chars : Int32
}

///|
pub fn Options::default() -> Options {
  {
    format: None,
    charset: None,
    images: AltText,
    max_input_bytes: 128 * 1024 * 1024,
    max_expanded_bytes: 512 * 1024 * 1024,
    max_output_chars: 96 * 1024 * 1024,
  }
}

///|
#derive(Debug)
pub(all) suberror ConvertError {
  Unsupported(String)
  Invalid(String)
  Limit(String)
  Io(String)
}

///|
pub impl Show for ConvertError with fn output(self, logger) {
  logger.write_string(
    match self {
      Unsupported(s) => "Unsupported format: " + s
      Invalid(s) => "Invalid input: " + s
      Limit(s) => "Resource limit exceeded: " + s
      Io(s) => "I/O error: " + s
    },
  )
}

///|
/// One append-only Markdown buffer across all pages, sheets and archive entries.
priv struct Writer {
  options : Options
  buf : StringBuilder
  mut length : Int32
  mut expanded : Int32
  mut asset_bytes : Int32
  mut metadata : Map[String, String]
  spans : Array[Span]
  assets : Array[Asset]
  warnings : Array[String]
  asset_urls : Map[Bytes, String]
}

///|
fn Writer::Writer(options : Options) -> Writer raise ConvertError {
  guard options.max_input_bytes >= 0 &&
    options.max_expanded_bytes >= 0 &&
    options.max_output_chars >= 0 &&
    options.max_output_chars <= 0x1fffffff else {
    raise Invalid("invalid conversion limits")
  }
  {
    options,
    buf: StringBuilder(),
    length: 0,
    expanded: 0,
    asset_bytes: 0,
    metadata: {},
    spans: [],
    assets: [],
    warnings: [],
    asset_urls: Map([]),
  }
}

///|
fn Writer::charge(self : Writer, bytes : Int32) -> Unit raise ConvertError {
  guard bytes >= 0 && bytes <= self.options.max_expanded_bytes - self.expanded else {
    raise Limit("expanded bytes")
  }
  self.expanded += bytes
}

///|
fn Writer::warn(self : Writer, message : String) -> Unit {
  if self.warnings.length() < 100 {
    self.warnings.push(message)
  }
}

///|
fn Writer::mark(
  self : Writer,
  start : Int32,
  source : String,
  gap~ : Int32 = 2,
) -> Unit {
  if self.length > start {
    let start = if start == 0 { 0 } else { start + gap }
    self.spans.push({ start, end: self.length, source, })
  }
}

///|
fn Writer::append(self : Writer, s : StringView) -> Unit raise ConvertError {
  guard s.length() <= self.options.max_output_chars - self.length else {
    raise Limit("Markdown length")
  }
  self.length += s.length()
  self.buf.write_view(s)
}

///|
fn Writer::block(self : Writer, s : StringView) -> Unit raise ConvertError {
  let s = s.trim(chars="\r\n")
  if s.is_empty() {
    return
  }
  if self.length > 0 {
    self.append("\n\n")
  }
  self.append(s)
}

///|
/// Give unstructured output stable line references. A CSV record occupies
/// one rendered row, with an extra separator after its first record. Bound
/// span count by grouping short lines instead of allocating per cell or line.
fn output_spans(content : String, format : String) -> Array[Span] {
  let spans = []
  let delimiter = format is ("csv" | "tsv")
  let table = format is ("json" | "jsonl") &&
    content.has_prefix("| ") &&
    !content.contains("\n\n")
  let skip = if delimiter { 1 } else if table { 2 } else { 0 }
  let unit = if delimiter {
    "records"
  } else if table {
    "table rows"
  } else {
    "Markdown lines"
  }
  let mut section = ""
  let mut start = 0
  let mut first = 1
  let mut line = 0
  let mut end = 0
  fn flush() {
    let last = line - skip
    spans.push({
      start,
      end,
      source: "\{format}\{section} \{unit} \{first}-\{last}",
    })
    start = end
    first = last + 1
  }
  for part in content.split("\n") {
    if skip == 0 &&
      part.has_prefix("#") &&
      part.length() <= 100 &&
      part.split_once(" ") is Some((marks, title)) &&
      marks.length() <= 6 &&
      marks.trim(chars="#").is_empty() &&
      !title.is_empty() {
      if end - start >= 256 {
        flush()
      }
      // Keep short adjacent sections together without assigning one
      // section's title to another section's text.
      section = if start == end { " [" + title.to_owned() + "]" } else { "" }
    }
    line += 1
    end = (end + part.length() + 1).min(content.length())
    if end > start &&
      (end == content.length() || end - start >= 1024) &&
      line > skip {
      flush()
    }
  }
  spans
}

///|
fn Writer::finish(self : Writer, format : String) -> Document {
  let content = self.buf.to_string()
  {
    format,
    content,
    metadata: self.metadata,
    spans: if self.spans.is_empty() {
      output_spans(content, format)
    } else {
      self.spans
    },
    assets: self.assets,
    warnings: self.warnings,
  }
}
