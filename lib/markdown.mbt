///|
/// Collapse only HTML whitespace, preserving non-breaking and CJK spaces.
fn compact(s : StringView) -> String {
  let out = StringBuilder(capacity=s.length())
  let mut space = false
  for c in s {
    if c.is_ascii_whitespace() {
      space = !out.is_empty()
    } else {
      if space {
        out.write_char(' ')
      }
      out.write_char(c)
      space = false
    }
  }
  out.to_string()
}

///|
fn heading(level : Int32, text : StringView) -> String {
  if text.trim().is_empty() {
    return ""
  }
  "#".repeat(level.clamp(min=1, max=6)) + " " + compact(text)
}

///|
fn code_ticks(text : StringView, minimum : Int32) -> String {
  let mut length = minimum
  let mut run = 0
  for c in text {
    if c == '`' {
      run += 1
      length = length.max(run + 1)
    } else {
      run = 0
    }
  }
  "`".repeat(length)
}

///|
fn fence(text : StringView, language : StringView) -> String {
  let ticks = code_ticks(text, 3)
  let lang = if language.any(c => c.is_control() || c == '`') {
    ""
  } else {
    language.to_owned()
  }
  "\{ticks}\{lang}\n\{text.trim_end(chars="\r\n")}\n\{ticks}"
}

///|
fn inline_code(s : StringView) -> String {
  if s.is_empty() {
    return ""
  }
  let ticks = code_ticks(s, 1)
  let pad = if s.has_prefix("`") || s.has_suffix("`") { " " } else { "" }
  "\{ticks}\{pad}\{s}\{pad}\{ticks}"
}

///|
fn quoted(s : StringView) -> String {
  s
  .trim()
  .split("\n")
  .map(line => if line.is_empty() { ">" } else { "> \{line}" })
  .join("\n")
}

///|
fn label_text(s : StringView) -> String {
  compact(s)
  .replace_all(old="\\", new="\\\\")
  .replace_all(old="[", new="\\[")
  .replace_all(old="]", new="\\]")
}

///|
/// Keep reader-facing URLs. Never fetch a link or pass it to the host OS.
fn destination(raw : StringView) -> String? {
  let url = raw.trim()
  if url.is_empty() || url.any(c => c.is_control() || c == '\\') {
    return None
  }
  if url.split_once(":") is Some((scheme, _)) &&
    !scheme.contains_any(chars="/?#") {
    match scheme.to_lower() {
      "http" | "https" | "mailto" | "tel" | "ftp" => ()
      _ => return None
    }
  }
  Some(
    url
    .replace_all(old=" ", new="%20")
    .replace_all(old="(", new="%28")
    .replace_all(old=")", new="%29")
    .replace_all(old="<", new="%3C")
    .replace_all(old=">", new="%3E")
    .to_owned(),
  )
}

///|
fn link(label : StringView, raw : StringView, title~ : String = "") -> String {
  let label = label.trim()
  guard destination(raw) is Some(url) else { return label.to_owned() }
  let name = if label.is_empty() {
    url
  } else if label.has_prefix("![") && label.has_suffix(")") {
    label.to_owned()
  } else {
    label_text(label)
  }
  if title.trim().is_empty() {
    return "[\{name}](\{url})"
  }
  let tooltip = compact(title)
    .replace_all(old="\\", new="\\\\")
    .replace_all(old="\"", new="\\\"")
  "[\{name}](\{url} \"\{tooltip}\")"
}

///|
fn image_link(alt : StringView, raw : StringView) -> String {
  guard destination(raw) is Some(url) else { return compact(alt) }
  "![\{label_text(alt)}](\{url})"
}

///|
fn is_image(format : String) -> Bool {
  format is ("jpeg" | "png" | "webp" | "gif" | "bmp" | "tiff")
}

///|
fn image_type(data : BytesView) -> String? {
  // Preserve Office metafiles as opaque assets. They need a vector
  // viewer, and are never passed to the raster metadata or OCR readers.
  if data.length() >= 88 &&
    data.has_prefix(b"\x01\x00\x00\x00") &&
    data[40:44] == b" EMF" {
    return Some("emf")
  }
  let wmf = if data.has_prefix(b"\xd7\xcd\xc6\x9a") { data[22:] } else { data }
  if wmf.length() >= 18 && wmf is [1 | 2, 0, 9, 0, 0, 1 | 3, ..] {
    return Some("wmf")
  }
  if data.has_prefix(b"\x00\x00\x00\x0cjP  \r\n\x87\n") {
    return Some("jp2")
  }
  if data.has_prefix(b"\xff\x4f\xff\x51") {
    return Some("j2c")
  }
  binary_format(data).filter(is_image)
}

///|
fn asset_url(prefix : String, name : String) -> String {
  if prefix.is_empty() {
    name
  } else {
    prefix.trim_end(chars="/").to_owned() + "/" + name
  }
}

///|
fn Writer::charge_asset(self : Writer, size : Int32) -> Unit raise ConvertError {
  guard size <= self.options.max_expanded_bytes - self.asset_bytes else {
    raise Limit("embedded asset bytes")
  }
  self.asset_bytes += size
}

///|
fn Writer::asset(
  self : Writer,
  data : Bytes,
  prefix : String,
  media_type : String,
  ext : String,
) -> String raise ConvertError {
  if self.asset_urls.get(data) is Some(url) {
    return url
  }
  self.charge_asset(data.length())
  let number = self.assets.length() + 1
  let stem = if ext == "bin" { "attachment" } else { "image" }
  let name = stem + number.to_string().pad_start(2, '0') + "." + ext
  let url = asset_url(prefix, name)
  self.assets.push({ name, media_type, data, })
  self.asset_urls[data] = url
  url
}

///|
fn Writer::image(
  self : Writer,
  data : Bytes,
  alt : StringView,
) -> String raise ConvertError {
  if self.options.images is AltText {
    return compact(alt)
  }
  guard image_type(data) is Some(kind) else {
    self.warn("Skipped unsupported embedded image")
    return compact(alt)
  }
  let media_type = "image/" + kind
  match self.options.images {
    AltText => compact(alt)
    Inline => {
      self.charge_asset(data.length())
      guard data.length() <=
        (self.options.max_output_chars - self.length) / 4 * 3 else {
        raise Limit("inline image length")
      }
      "![\{label_text(alt)}](data:\{media_type};base64,\{@base64.encode(data)})"
    }
    External(prefix) => {
      let ext = if kind == "jpeg" { "jpg" } else { kind }
      let url = self.asset(data, prefix, media_type, ext)
      if kind is ("emf" | "wmf") {
        link(
          if alt.is_empty() {
            kind.to_upper() + " image"
          } else {
            alt.to_owned()
          },
          url,
        )
      } else {
        image_link(alt, url)
      }
    }
  }
}
