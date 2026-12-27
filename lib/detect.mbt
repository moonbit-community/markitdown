///|
/// First name in each group is the canonical name. The CLI, library and
/// archive traversal all use the same aliases and MIME hints.
let formats : Array[String] = [
  "txt text log text/plain", "markdown md mdx text/markdown", "csv text/csv", "tsv text/tab-separated-values",
  "json application/json", "jsonl ndjson application/x-ndjson application/jsonl",
  "yaml yml application/yaml text/yaml", "toml application/toml", "ipynb application/x-ipynb+json",
  "srt application/x-subrip", "vtt text/vtt", "html htm xhtml text/html application/xhtml+xml",
  "xml rss rdf atom opml svg application/xml text/xml application/rss+xml application/rdf+xml application/atom+xml image/svg+xml",
  "tex latex application/x-tex", "rst text/x-rst", "asciidoc adoc asc text/asciidoc",
  "eml mime message/rfc822", "msg application/vnd.ms-outlook", "pdf application/pdf application/x-pdf",
  "zip application/zip application/x-zip-compressed", "epub application/epub+zip",
  "docx docm dotx dotm application/vnd.openxmlformats-officedocument.wordprocessingml.document application/vnd.ms-word.document.macroenabled.12",
  "xlsx xlsm xltx xltm application/vnd.openxmlformats-officedocument.spreadsheetml.sheet application/vnd.ms-excel.sheet.macroenabled.12",
  "pptx pptm potx ppsx ppsm application/vnd.openxmlformats-officedocument.presentationml.presentation application/vnd.ms-powerpoint.presentation.macroenabled.12",
  "xls application/vnd.ms-excel", "odt ott application/vnd.oasis.opendocument.text",
  "ods ots application/vnd.oasis.opendocument.spreadsheet", "odp otp application/vnd.oasis.opendocument.presentation",
  "png image/png", "jpeg jpg jpe image/jpeg", "gif image/gif", "webp image/webp",
  "bmp image/bmp", "tiff tif image/tiff", "wav audio/wav audio/x-wav", "mp3 audio/mpeg",
  "m4a audio/mp4 audio/x-m4a audio/m4a",
]

///|
let aliases : Map[String, String] = {
  let entries = Map([])
  for group in formats {
    let canonical = group.before(" ").unwrap_or(group).to_owned()
    for label in group.split(" ") {
      entries[label.to_owned()] = canonical
    }
  }
  entries
}

///|
/// List canonical format names in a stable order.
///
/// ```mbt check
/// test {
///   assert_true(@lib.supported_formats().contains("docx"))
/// }
/// ```
pub fn supported_formats() -> Array[String] {
  formats.map(group => group.before(" ").unwrap_or(group).to_owned())
}

///|
fn extension(name : StringView) -> String {
  // A local name can contain '#' or the Windows extended path prefix.
  let path = if name.contains("://") {
    let base = name.before("#").unwrap_or(name)
    base.before("?").unwrap_or(base)
  } else {
    name
  }
  path.rev_after(".").unwrap_or("").to_lower().to_owned()
}

///|
/// Resolve an extension or MIME type to the canonical input format.
///
/// ```mbt check
/// test {
///   inspect(@lib.format_hint("text/html; charset=UTF-8").unwrap(), content="html")
/// }
/// ```
pub fn format_hint(value : StringView) -> String? {
  let key = value
    .before(";")
    .unwrap_or(value)
    .trim()
    .trim_start(chars=".")
    .to_lower()
  aliases.get(key.to_owned())
}

///|
fn hint(name : String, explicit : String?) -> String? raise ConvertError {
  guard explicit is Some(value) else { return aliases.get(extension(name)) }
  guard format_hint(value) is Some(format) else { raise Unsupported(value) }
  Some(format)
}

///|
fn text_format(s : String, expected : String?) -> String {
  if expected is Some(f) {
    return f
  }
  let head = s[:1024].trim_start().to_lower()
  lexmatch head {
    (re"^<([a-z_][a-z0-9_.\-]*:)?(rss|feed|rdf|svg)[[:space:]/>]", after=_) =>
      return "xml"
    (
      re"^<(!doctype html|html|head|body|article|main|section|div|h[1-6]|p|table|ul|ol|pre)[[:space:]>]",
      after=_,
    ) => return "html"
    (
      re"^([0-9]+\r?\n)?([0-9]{2}:){2}[0-9]{2},[0-9]{3} --> ([0-9]{2}:){2}[0-9]{2},[0-9]{3}\r?\n[^[:space:]]",
      after=_,
    ) => return "srt"
    _ => ()
  }
  if head.has_prefix("<?xml") {
    "xml"
  } else if head.has_prefix("{") || head.has_prefix("[") {
    if head.contains("\"cells\"") && s.contains("\"nbformat\"") {
      "ipynb"
    } else if head.contains("}\n{") || head.contains("}\r\n{") {
      "jsonl"
    } else {
      "json"
    }
  } else if head.has_prefix("webvtt") {
    "vtt"
  } else if head.contains("\ncontent-type:") &&
    (head.contains("mime-version:") || head.contains("subject:")) {
    "eml"
  } else if head.has_prefix("# ") || head.has_prefix("## ") {
    "markdown"
  } else {
    "txt"
  }
}

///|
fn binary_format(data : BytesView) -> String? {
  if data.has_prefix(b"%PDF-") {
    return Some("pdf")
  }
  if data.has_prefix(b"PK\x03\x04") || data.has_prefix(b"PK\x05\x06") {
    return Some("zip")
  }
  if data.has_prefix(b"\x89PNG\r\n\x1a\n") {
    return Some("png")
  }
  if data.has_prefix(b"\xff\xd8\xff") {
    return Some("jpeg")
  }
  if data.has_prefix(b"GIF87a") || data.has_prefix(b"GIF89a") {
    return Some("gif")
  }
  if data.has_prefix(b"BM") && data[6:10] == b"\x00\x00\x00\x00" {
    return Some("bmp")
  }
  if data.has_prefix(b"II*\x00") || data.has_prefix(b"MM\x00*") {
    return Some("tiff")
  }
  if data[4:12] == b"ftypM4A " {
    return Some("m4a")
  }
  if data.has_prefix(b"RIFF") {
    if data[8:12] == b"WEBP" {
      return Some("webp")
    }
    if data[8:12] == b"WAVE" {
      return Some("wav")
    }
  }
  if data.has_prefix(b"ID3") || data is [0xff, 0xfb | 0xfa | 0xf3 | 0xf2, ..] {
    return Some("mp3")
  }
  if data.has_prefix(b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1") {
    if data.find(
        b"_\x00_\x00p\x00r\x00o\x00p\x00e\x00r\x00t\x00i\x00e\x00s\x00",
      )
      is Some(_) {
      return Some("msg")
    }
    return Some("xls")
  }
  None
}

///|
fn render_bytes(
  out : Writer,
  data : Bytes,
  name : String,
  depth : Int32,
) -> String raise ConvertError {
  guard depth <= 4 else { raise Limit("nested archives") }
  let explicit = if depth == 0 { out.options.format } else { None }
  let expected = hint(name, explicit)
  let detected = binary_format(data)
  // Mail archives often use .msg for both RFC 822 messages and Outlook CFB.
  if expected == Some("msg") && explicit is None && detected is None {
    render_eml(out, data)
    return "eml"
  }
  let chosen = if explicit is Some(_) || detected is None {
    expected
  } else {
    detected
  }
  match chosen {
    Some("docx" | "xlsx" | "pptx" | "odt" | "ods" | "odp" | "epub" | "zip") =>
      render_archive(out, data, expected, depth)
    Some("pdf") => {
      render_pdf(out, data)
      "pdf"
    }
    Some("xls") => {
      render_xls(out, data)
      "xls"
    }
    Some("msg") => {
      render_msg(out, data)
      "msg"
    }
    Some("eml") => {
      render_eml(out, data)
      "eml"
    }
    Some(media) if is_image(media) || is_audio(media) => {
      render_media(out, data, media)
      media
    }
    _ => {
      let charset = if depth == 0 { out.options.charset } else { None }
      if chosen is None &&
        text_format(@utf8.decode_lossy(data[:1024]), None) == "eml" {
        render_eml(out, data)
        return "eml"
      }
      render_source(out, decode(data, charset), chosen, name)
    }
  }
}

///|
fn render_source(
  out : Writer,
  text : String,
  chosen : String?,
  name : String,
) -> String raise ConvertError {
  let format = text_format(text, chosen)
  match format {
    "txt" if chosen is None && detect_table(text) is Some((kind, rows)) => {
      out.table(rows)
      return kind
    }
    "markdown" | "txt" => out.block(text)
    "html" =>
      out.block(html_markdown(out, text, None, base=web_base(None, Some(name))))
    "xml" => render_xml(out, text, name)
    "csv" | "tsv" => render_delimited(out, text, format)
    "json" | "jsonl" | "yaml" | "toml" | "ipynb" => {
      let start = out.length
      render_data(out, text, format) catch {
        Invalid(_) if chosen is None && start == out.length => {
          out.block(text)
          return "txt"
        }
        e => raise e
      }
    }
    "srt" | "vtt" => render_subtitles(out, text)
    "tex" | "rst" | "asciidoc" => render_markup(out, text, format)
    "eml" => render_eml(out, @utf8.encode(text))
    _ => raise Invalid("\{format} requires binary input")
  }
  format
}
