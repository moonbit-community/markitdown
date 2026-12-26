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
  let mut ncx = None
  let mut cover = None
  let mut cover_id = ""
  if opf.find("metadata") is Some(meta) {
    let authors = []
    for el in meta.elements() {
      let key = el.local_name()
      if key == "meta" && el.get_attr("name") == Some("cover") {
        cover_id = el.get_attr("content").unwrap_or("")
      } else if key == "creator" {
        let author = compact(el.text())
        if !author.is_empty() {
          authors.push(author)
        }
      } else if key
        is ("title"
        | "language"
        | "publisher"
        | "date"
        | "identifier"
        | "description") {
        out.metadata[key] = compact(el.text())
      }
    }
    let start = out.length
    if out.metadata.get("title") is Some(title) {
      out.block(heading(1, title))
    }
    if !authors.is_empty() {
      out.metadata["creator"] = authors.join(", ")
      out.block("**Authors:** " + out.metadata["creator"])
    }
    if out.metadata.get("description") is Some(text) {
      out.block(
        if text.contains("<") {
          html_markdown(out, text, None)
        } else {
          text
        },
      )
    }
    out.mark(start, path)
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
    if media == "application/x-dtbncx+xml" &&
      (ncx is None || spine.get_attr("toc") == Some(id)) {
      ncx = Some(target)
    }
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
  let nav = out.metadata.get("navigation")
  let mut has_contents = false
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
    let text = book.html(name)
    out.block(text)
    out.mark(start, name)
    if out.length > start {
      count += 1
      if !has_contents && (nav is Some(_) || ncx is Some(_)) {
        has_contents = Some(name) == nav ||
          text
          .split("\n")
          .any(line => {
            line.has_prefix("#") &&
            line.trim_start(chars="# ").trim_end().to_lower()
            is ("contents" | "table of contents" | "目录" | "目次")
          })
      }
    }
  }
  if count == 0 {
    raise Invalid("EPUB has no readable chapters")
  }
  if has_contents {
    return
  }
  for candidate in [nav, ncx] {
    guard candidate is Some(file) && book.index.contains(file) else { continue }
    let xml = book.xml(file) catch {
      Invalid(_) => {
        out.warn("Unreadable EPUB navigation: " + file)
        continue
      }
      e => raise e
    }
    let contents = xml
      .all("nav")
      .iter()
      .find_first(el => {
        attr(el, "epub:type").split(" ").any(t => t == "toc") ||
        attr(el, "role") == "doc-toc"
      })
    let toc = match contents {
      Some(nav) => child(nav, "ol")
      None => xml.find("navMap")
    }
    if toc is Some(root) {
      let start = out.length
      epub_outline(out, root, 0)
      out.mark(start, file)
      if start != out.length {
        break
      }
    }
  }
}

///|
/// EPUB 3 ordered lists and EPUB 2 NCX navPoints can describe nested
/// sections absent from the spine text. Retain labels without creating
/// links to archive paths that will not exist beside the Markdown.
fn epub_outline(
  out : Writer,
  root : @xml.Element,
  depth : Int32,
) -> Unit raise ConvertError {
  guard depth < 32 else { raise Limit("EPUB navigation depth") }
  let mut started = false
  for item in root.elements() {
    guard item.local_name() is ("li" | "navPoint") &&
      item
      .elements()
      .iter()
      .find_first(e => e.local_name() is ("a" | "span" | "navLabel"))
      is Some(label) else {
      continue
    }
    let text = compact(label.text())
    if text.is_empty() {
      continue
    }
    if !started && depth == 0 {
      out.block("## Contents")
      out.append("\n")
    }
    started = true
    out.append("\n" + "  ".repeat(depth) + "- " + text)
    if item.local_name() == "navPoint" {
      epub_outline(out, item, depth + 1)
    } else if child(item, "ol") is Some(sub) {
      epub_outline(out, sub, depth + 1)
    }
  }
}
