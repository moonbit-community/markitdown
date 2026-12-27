///|
/// Index the central directory once. Most Office documents have large media
/// parts which do not need to be inflated for text-only conversion.
priv struct Archive {
  out : Writer
  data : Bytes
  dir : @zip.Directory
  index : Map[String, Int32]
}

///|
fn slice_range(data : Bytes, range : @zip.ReadRange) -> BytesView {
  let start = range.offset().to_int()
  data[start:start + range.length()]
}

///|
fn read_directory(data : Bytes) -> @zip.Directory raise @zip.ZipError {
  let limits = @zip.DirectoryLimits(
    max_entries=50000UL,
    max_directory_bytes=16777216UL,
  )
  let reader = @zip.DirectoryReader(data.length().to_uint64(), limits~)
  for part = (b"" : BytesView) {
    match reader.advance(part) {
      NeedRead(r) => continue slice_range(data, r)
      Done(dir) => break dir
    }
  }
}

///|
fn Archive::Archive(out : Writer, data : Bytes) -> Archive raise ConvertError {
  let dir = read_directory(data) catch { e => raise Invalid("ZIP: \{e}") }
  let index = Map([])
  for i, entry in dir.entries() {
    if entry.is_directory() {
      continue
    }
    let name = entry.name()
    guard !name.has_prefix("/") &&
      !name.contains_any(chars="\\:") &&
      !name.any(c => c.is_control()) &&
      !name.split("/").any(s => s == ".." || s == "." || s == "") else {
      raise Invalid("unsafe ZIP entry")
    }
    if index.contains(name) {
      raise Invalid("duplicate ZIP entry: " + name)
    }
    index[name] = i
  }
  { out, data, dir, index, }
}

///|
fn Archive::visit(
  self : Archive,
  path : String,
  block_size~ : Int32,
  consume : (Bytes, Bool) -> Unit raise ConvertError,
) -> Unit raise ConvertError {
  guard self.index.get(path) is Some(index) else {
    raise Invalid("missing part: " + path)
  }
  let entry = self.dir.entries()[index]
  if entry.is_encrypted() {
    raise Unsupported("encrypted ZIP entry")
  }
  guard entry.uncompressed_size() <=
    self.out.options.max_expanded_bytes.to_uint64() else {
    raise Limit("ZIP member size")
  }
  let size = entry.uncompressed_size().to_int()
  self.out.charge(size)
  let limits = @zip.EntryReadLimits(max_output_bytes=size.to_uint64())
  let reader = self.dir.open_entry(index, limits~) catch {
    e => raise Invalid("\{path}: \{e}")
  }
  // One spare byte lets the inflater finish the end marker of an empty
  // entry or a stream ending exactly on the requested buffer boundary.
  let storage = FixedArray::make(size.min(block_size) + 1, b'\x00')
  let mut used = 0
  let mut padding = None
  let mut first = true
  for part = (b"" : BytesView) {
    let step = reader.step(part, storage.mut_view(start=used)) catch {
      e => raise Invalid("\{path}: \{e}")
    }
    used += reader.last_produced()
    match step {
      NeedRead(r) => {
        let bytes = slice_range(self.data, r)
        // Some Office producers reserve an unused, all-zero ZIP64 field in
        // a classic local header. Treat only that exact field as padding.
        // The core reader still validates both sizes, the filename and CRC.
        if first {
          first = false
          if bytes.length() == 30 &&
            bytes[18:] is [u32le(packed), u32le(raw), u16le(name), u16le(20)] &&
            packed != 0xffffffffU &&
            raw != 0xffffffffU {
            padding = Some(r.offset() + 30UL + name.to_uint64())
          }
        } else if padding == Some(r.offset()) &&
          bytes is [u16le(1), u16le(16), u64le(0), u64le(0)] {
          continue b"\xff\xff\x10\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
        }
        continue bytes
      }
      NeedMoreOutput => {
        consume(Bytes::from_array(storage[:used]), false)
        used = 0
        continue b""
      }
      Done => {
        consume(Bytes::from_array(storage[:used]), true)
        break
      }
    }
  }
}

///|
fn Archive::read(self : Archive, path : String) -> Bytes raise ConvertError {
  let mut result = b""
  self.visit(path, block_size=256 * 1024 * 1024, (data, last) => {
    guard last else { raise Limit("buffered ZIP member size") }
    result = data
  })
  result
}

///|
fn Archive::xml(
  self : Archive,
  path : String,
) -> @xml.Element raise ConvertError {
  parse_xml(decode(self.read(path), None), path)
}

///|
fn Archive::optional_xml(
  self : Archive,
  path : String,
) -> @xml.Element? raise ConvertError {
  if self.index.contains(path) {
    Some(self.xml(path))
  } else {
    None
  }
}

///|
/// Resolve URI references inside the virtual archive only.
fn resolve_part(base : String, href : String) -> String raise ConvertError {
  let path = href.before("#").unwrap_or(href)
  let decoded = @percent.decode(path.before("?").unwrap_or(path)) catch {
    _ => raise Invalid("bad part URI")
  }
  if decoded.is_empty() {
    return base
  }
  guard !decoded.contains_any(chars="\\:") && !decoded.any(c => c.is_control()) else {
    raise Invalid("unsafe part URI")
  }
  let parts : Array[String] = []
  if !decoded.has_prefix("/") && base.rev_before("/") is Some(dir) {
    for item in dir.split("/") {
      parts.push(item.to_owned())
    }
  }
  for part in decoded.split("/") {
    match part {
      "" | "." => ()
      ".." =>
        if parts.pop() is None {
          raise Invalid("part URI escapes archive")
        }
      _ => parts.push(part.to_owned())
    }
  }
  parts.join("/")
}

///|
fn Archive::image(
  self : Archive,
  path : String,
  alt : String,
) -> String raise ConvertError {
  if self.out.options.images is AltText {
    return compact(alt)
  }
  if !self.index.contains(path) {
    self.out.warn("Missing image: " + path)
    return compact(alt)
  }
  self.out.image(self.read(path), alt)
}

///|
fn Archive::html(self : Archive, name : String) -> String raise ConvertError {
  let source = decode(self.read(name), None)
  html_markdown(
    self.out,
    source,
    Some((src, alt) => {
      if src.contains(":") || src.has_prefix("//") {
        return image_link(alt, src)
      }
      let path = resolve_part(name, src) catch { _ => return compact(alt) }
      self.image(path, alt)
    }),
  )
}

///|
fn render_archive(
  out : Writer,
  data : Bytes,
  hint : String?,
  depth : Int32,
) -> String raise ConvertError {
  let book = Archive(out, data)
  let format = match hint {
    Some("docx" | "xlsx" | "pptx" | "odt" | "ods" | "odp" | "epub" as f) => f
    _ if book.index.contains("word/document.xml") => "docx"
    _ if book.index.contains("xl/workbook.xml") => "xlsx"
    _ if book.index.contains("ppt/presentation.xml") => "pptx"
    _ if book.index.contains("META-INF/container.xml") => "epub"
    _ if book.index.contains("mimetype") =>
      aliases
      .get(decode(book.read("mimetype"), None).trim().to_owned())
      .unwrap_or("zip")
    _ => "zip"
  }
  match format {
    "epub" => render_epub(book)
    "docx" | "xlsx" | "pptx" => render_office(book, format)
    "odt" | "ods" | "odp" => render_odf(book, format)
    _ => {
      render_zip(book, depth)
      return "zip"
    }
  }
  format
}

///|
fn render_zip(book : Archive, depth : Int32) -> Unit raise ConvertError {
  let names = book.index.keys().to_array()
  names.sort_by(String::lexical_compare)
  let out = book.out
  out.metadata["entries"] = names.length().to_string()
  for name in names {
    if name.has_prefix("__MACOSX/") || name.has_suffix(".DS_Store") {
      continue
    }
    let start = out.length
    out.block(heading(1, name))
    let outer = out.metadata
    out.metadata = Map([])
    defer {
      out.metadata = outer
    }
    try {
      if aliases.get(extension(name)) is Some("html") {
        out.block(book.html(name))
      } else {
        ignore(render_bytes(out, book.read(name), name, depth + 1))
      }
    } catch {
      Limit(_) as e => raise e
      e => {
        out.warn("\{name}: \{e}")
        out.block("> Skipped: " + compact("\{e}"))
      }
    }
    out.mark(start, name)
  }
}
