///|
fn epub_path(base : String, href : String) -> String raise ConvertError {
  guard !href.is_empty() && !href.has_prefix("/") else {
    raise Invalid("invalid EPUB href")
  }
  let path = resolve_part(base, href)
  if base.rev_before("/") is Some(dir) && !path.has_prefix(dir.to_owned() + "/") {
    raise Invalid("EPUB manifest target escapes package directory")
  }
  path
}

///|
fn render_epub(book : Archive) -> Unit raise ConvertError {
  if book.index.contains("META-INF/encryption.xml") {
    raise Unsupported("encrypted EPUB")
  }
  let out = book.out
  let container = book.xml("META-INF/container.xml")
  guard container.find("rootfile") is Some(file) &&
    file.get_attr("full-path") is Some(raw) else {
    raise Invalid("EPUB has no rootfile")
  }
  let path = epub_path("", raw)
  let opf = book.xml(path)
  guard opf.find("manifest") is Some(manifest) &&
    opf.find("spine") is Some(spine) else {
    raise Invalid("missing EPUB manifest or spine")
  }
  let items : Map[String, (String, String)] = Map([])
  let mut cover = None
  let mut cover_id = ""
  if opf.find("metadata") is Some(meta) {
    for el in meta.elements() {
      let key = el.local_name()
      if key == "meta" && el.get_attr("name") == Some("cover") {
        cover_id = el.get_attr("content").unwrap_or("")
      } else if key
        is ("title"
        | "creator"
        | "language"
        | "publisher"
        | "date"
        | "identifier"
        | "description") {
        out.metadata[key] = compact(el.text())
      }
    }
  }
  for item in manifest.all("item") {
    guard item.get_attr("id") is Some(id) &&
      item.get_attr("href") is Some(href) &&
      !id.is_empty() &&
      !items.contains(id) else {
      raise Invalid("duplicate or incomplete EPUB item")
    }
    if href.has_prefix("https://") || href.has_prefix("http://") {
      out.warn("External EPUB item skipped: " + id)
      continue
    }
    let target = epub_path(path, href)
    let media = item.get_attr("media-type").unwrap_or("")
    items[id] = (target, media)
    let properties = item.get_attr("properties").unwrap_or("")
    if properties.split(" ").any(p => p == "cover-image") || id == cover_id {
      cover = Some(target)
    }
    if properties.split(" ").any(p => p == "nav") {
      out.metadata["navigation"] = target
    }
  }
  for reference in opf.all("reference") {
    if reference.get_attr("type") == Some("cover") &&
      reference.get_attr("href") is Some(href) {
      let target = epub_path(path, href)
      if cover is None {
        cover = Some(target)
      }
    }
  }
  if cover is Some(target) {
    out.metadata["cover"] = target
    if !(out.options.images is AltText) &&
      aliases.get(extension(target)) is Some(kind) &&
      is_image(kind) {
      out.block(book.image(target, "Cover"))
    }
  }
  let mut count = 0
  for itemref in spine.all("itemref") {
    let id = itemref.get_attr("idref").unwrap_or("")
    guard items.get(id) is Some((name, media)) && book.index.contains(name) else {
      out.warn("Missing EPUB spine item: " + id)
      continue
    }
    guard media
      is ("application/xhtml+xml" | "text/html" | "application/xml" | "") else {
      out.warn("Skipped unsupported EPUB spine item: " + media)
      continue
    }
    let start = out.length
    book.html(name)
    out.mark(start, name)
    if out.length > start {
      count += 1
    }
  }
  if count == 0 {
    raise Invalid("EPUB has no readable chapters")
  }
}
