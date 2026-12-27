///|
fn parse_xml(source : String, name : String) -> @xml.Element raise ConvertError {
  let doc = @xml.parse(source)
  guard doc.is_well_formed() && doc.root() is Some(root) else {
    raise Invalid("malformed XML in " + name)
  }
  root
}

///|
fn child(parent : @xml.Element, tag : String) -> @xml.Element? {
  for el in parent.elements() {
    if el.local_name() == tag {
      return Some(el)
    }
  }
  None
}

///|
fn field(parent : @xml.Element, tag : String) -> String {
  child(parent, tag).map(e => e.text()).unwrap_or("")
}

///|
fn render_xml(
  out : Writer,
  text : String,
  name : String,
) -> Unit raise ConvertError {
  if text.trim().is_empty() {
    return
  }
  let root = parse_xml(text, "document")
  match root.local_name().to_lower() {
    "rss" | "feed" => render_feed(out, root, web_base(None, Some(name)))
    "rdf" if child(root, "channel") is Some(_) =>
      render_feed(out, root, web_base(None, Some(name)))
    "svg" => {
      let title = field(root, "title")
      if !title.is_empty() {
        out.block(heading(1, title))
      }
      out.block(field(root, "desc"))
      for part in root.all("text") {
        out.block(compact(part.text()))
      }
    }
    _ =>
      if xml_records(root) is Some(rows) {
        out.block(heading(1, root.name()))
        out.table(rows)
      } else {
        out.block(fence(text, "xml"))
      }
  }
}

///|
/// Only flatten uniform records. Mixed content, namespaces, attributes and
/// irregular documents retain the original XML, including comments.
fn xml_records(root : @xml.Element) -> Array[Array[String]]? {
  let items = root.elements()
  guard items.length() >= 2 && root.attributes().is_empty() else { return None }
  let header = items[0].elements().map(el => el.name())
  if header.is_empty() {
    return None
  }
  let rows = [header]
  for parent in [root, ..items] {
    if !parent.attributes().is_empty() ||
      parent
      .children()
      .any(node => {
        match node {
          Text(t) => !t.value().trim().is_empty()
          Element(_) => false
          _ => true
        }
      }) {
      return None
    }
  }
  for item in items {
    let fields = item.elements()
    if item.name() != items[0].name() || fields.length() != header.length() {
      return None
    }
    let row = []
    for i, el in fields {
      guard el.name() == header[i] &&
        el.attributes().is_empty() &&
        el.children().all(c => c is Text(_)) else {
        return None
      }
      row.push(el.text())
    }
    rows.push(row)
  }
  Some(rows)
}

///|
/// Atom defaults to plain text. RSS and Atom HTML can interleave escaped
/// markup, CDATA and real elements. Decode only the outer layer.
fn feed_text(
  out : Writer,
  field : @xml.Element?,
  base : @url.Url?,
  atom : Bool,
) -> String raise ConvertError {
  guard field is Some(el) else { return "" }
  let base = web_base(base, el.get_attr("xml:base"))
  if atom {
    let kind = attr(el, "type")
      .split(";")
      .next()
      .unwrap_or("")
      .trim()
      .to_lower()
    match kind {
      "xhtml" | "application/xhtml+xml" =>
        return html_markdown(out, el.inner(), None, base~)
      "html" | "text/html" => ()
      _ => {
        // Don't turn indentation from the XML document into a code block.
        let text = el.text()
        if text.has_prefix("\n") || text.has_prefix("\r\n") {
          return text
            .trim()
            .split("\n")
            .map(line => line.trim().to_owned())
            .join("\n")
        }
        return text.trim().to_owned()
      }
    }
  } else if el.local_name() == "title" {
    return compact(el.text())
  }
  let markup = StringBuilder()
  for node in el.children() {
    match node {
      Text(t) => markup.write_string(t.value())
      CData(c) => markup.write_string(c.value())
      Element(e) => markup.write_string(e.stringify())
      _ => ()
    }
  }
  html_markdown(out, markup.to_string(), None, base~)
}

///|
fn render_feed(
  out : Writer,
  root : @xml.Element,
  base : @url.Url?,
) -> Unit raise ConvertError {
  let atom = root.local_name() == "feed"
  let channel = if atom { root } else { child(root, "channel").unwrap_or(root) }
  let ns = channel.namespace_uri()
  let root_base = web_base(base, root.get_attr("xml:base"))
  let base = if root == channel {
    root_base
  } else {
    web_base(root_base, channel.get_attr("xml:base"))
  }
  fn get(parent : @xml.Element, tag : String) -> @xml.Element? {
    for el in parent.elements() {
      guard el.local_name() == tag else { continue }
      if el.namespace_uri() == ns ||
        (
          !atom &&
          tag == "encoded" &&
          el.namespace_uri() == Some("http://purl.org/rss/1.0/modules/content/")
        ) {
        return Some(el)
      }
    }
    None
  }
  let title = feed_text(out, get(channel, "title"), base, atom)
  if title != "" {
    out.metadata["title"] = compact(title)
    out.block(heading(1, title))
  }
  let subtitle = if atom { "subtitle" } else { "description" }
  out.block(feed_text(out, get(channel, subtitle), base, atom))
  // RDF items are siblings of the channel and do not inherit its base URL.
  let (entries, base) = if root.local_name().to_lower() == "rdf" {
    (root, root_base)
  } else {
    (channel, base)
  }
  let entry_tag = if atom { "entry" } else { "item" }
  for item in entries.elements() {
    guard item.local_name() == entry_tag && item.namespace_uri() == ns else {
      continue
    }
    let base = web_base(base, item.get_attr("xml:base"))
    let start = out.length
    let title = feed_text(out, get(item, "title"), base, atom)
    let mut url = ""
    for el in item.elements() {
      guard el.local_name() == "link" &&
        el.namespace_uri() == ns &&
        attr(el, "rel") is ("" | "alternate") else {
        continue
      }
      let href = el.get_attr("href").unwrap_or(el.text()).trim().to_owned()
      if href != "" {
        url = web_reference(web_base(base, el.get_attr("xml:base")), href)
        break
      }
    }
    out.block(heading(2, link(title, url)))
    for tag in ["pubDate", "published", "updated"] {
      if get(item, tag) is Some(date) && !date.text().trim().is_empty() {
        out.block(compact(date.text()))
        break
      }
    }
    let summary = feed_text(
      out,
      get(item, if atom { "summary" } else { "description" }),
      base,
      atom,
    )
    let article = if !atom && get(item, "encoded") is Some(encoded) {
      Some(encoded)
    } else {
      get(item, "content")
    }
    let body = feed_text(out, article, base, atom)
    if summary != body {
      out.block(summary)
    }
    out.block(body)
    out.mark(
      start,
      if url != "" {
        url
      } else if title != "" {
        title
      } else {
        entry_tag
      },
    )
  }
}
