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
fn render_xml(out : Writer, text : String) -> Unit raise ConvertError {
  if text.trim().is_empty() {
    return
  }
  let root = parse_xml(text, "document")
  match root.local_name().to_lower() {
    "rss" | "feed" | "rdf" => render_feed(out, root)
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
fn render_feed(out : Writer, root : @xml.Element) -> Unit raise ConvertError {
  let channel = child(root, "channel").unwrap_or(root)
  let title = field(channel, "title")
  if title != "" {
    out.metadata["title"] = title
    out.block(heading(1, title))
  }
  let desc = field(channel, "description")
  if desc != "" {
    out.block(html_markdown(out, desc, None))
  }
  for
    item in root.all(if root.local_name() == "feed" { "entry" } else { "item" }) {
    let start = out.length
    let title = field(item, "title")
    let url = match child(item, "link") {
      Some(el) => el.get_attr("href").unwrap_or(el.text())
      None => ""
    }
    out.block(heading(2, link(title, url)))
    for tag in ["pubDate", "published", "updated"] {
      let date = field(item, tag)
      if date != "" {
        out.block(date)
        break
      }
    }
    for tag in ["encoded", "content", "description", "summary"] {
      let value = field(item, tag)
      if value != "" {
        out.block(html_markdown(out, value, None))
        break
      }
    }
    out.mark(start, if url.is_empty() { title } else { url })
  }
}
