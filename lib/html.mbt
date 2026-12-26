///|
priv struct Html {
  out : Writer
  image : ((String, String) -> String raise ConvertError)?
  base : @url.Url?
}

///|
fn web_base(parent : @url.Url?, value : String?) -> @url.Url? {
  guard value is Some(href) && !href.trim().is_empty() else { return parent }
  let reference = @url.parse(href.trim()) catch { _ => return parent }
  let url = match parent {
    Some(base) => base.resolve_reference(reference)
    None => reference
  }
  if url.scheme is Some("http" | "https") && url.userinfo is None {
    Some(url)
  } else {
    parent
  }
}

///|
fn html_markdown(
  out : Writer,
  source : String,
  image : ((String, String) -> String raise ConvertError)?,
  base~ : @url.Url? = None,
) -> String raise ConvertError {
  let doc = @html.parse(source)
  if (doc.find("title") catch { _ => None }) is Some(title) &&
    !out.metadata.contains("title") {
    out.metadata["title"] = compact(title.text())
  }
  let base = if (doc.find("base[href]") catch { _ => None }) is Some(el) {
    web_base(base, el.get_attr("href"))
  } else {
    base
  }
  let html : Html = { out, image, base, }
  // Prefer the page's declared content over site-wide navigation. Preserve
  // the original body when the landmark is missing, hidden or ambiguous.
  if image is None &&
    (doc.all("main") catch { _ => [] }) is [main] &&
    (doc.find("nav") catch { _ => None }) is Some(_) &&
    visible_main(main) {
    let body = html.children(main.children(), 0)
    if !body.trim().is_empty() {
      return body
    }
  }
  let nodes = match (doc.find("body") catch { _ => None }) {
    Some(body) => body.children()
    None => doc.children()
  }
  html.children(nodes, 0)
}

///|
fn visible_main(elem : @html.Element) -> Bool {
  for current = elem {
    if html_hidden(current) {
      return false
    }
    match current.parent() {
      Element(parent) => continue parent
      Document(_) => return true
    }
  }
}

///|
fn web_reference(base : @url.Url?, raw : String) -> String {
  guard base is Some(base) && !raw.trim().is_empty() else { return raw }
  let url = @url.parse(raw.trim()) catch { _ => return raw }
  base.resolve_reference(url).to_string()
}

///|
/// XHTML fragments in feeds and e-books can use namespace prefixes.
fn html_tag(el : @html.Element) -> String {
  let name = el.name()
  match name.after(":") {
    Some(tag) => tag.to_owned()
    None => name
  }
}

///|
fn html_hidden(el : @html.Element) -> Bool {
  if el.has_attr("hidden") || el.get_attr("aria-hidden") == Some("true") {
    return true
  }
  if el.get_attr("style") is Some(style) {
    let css = style.to_lower().replace_all(old=" ", new="")
    if css.contains("display:none") || css.contains("visibility:hidden") {
      return true
    }
  }
  false
}

///|
/// Keep whitespace between inline nodes, but discard indentation at block edges.
fn Html::children(
  self : Html,
  nodes : Array[@html.Node],
  depth : Int32,
) -> String raise ConvertError {
  guard depth <= 128 else { raise Limit("HTML nesting") }
  let buf = StringBuilder()
  let mut gap = ""
  for node in nodes {
    let mut block = false
    let mut trailing = false
    let value = match node {
      Text(t) => {
        let text = t.value()
        if text.is_empty() {
          continue
        }
        if gap == "" && text[0] is (' ' | '\n' | '\t' | '\r' | '\u000c') {
          gap = " "
        }
        trailing = text[text.length() - 1]
          is (' ' | '\n' | '\t' | '\r' | '\u000c')
        compact(text)
      }
      Element(el) => {
        let tag = html_tag(el)
        if tag
          is ("head"
          | "script"
          | "style"
          | "template"
          | "noscript"
          | "title"
          | "meta"
          | "link"
          | "iframe"
          | "base"
          | "canvas"
          | "input"
          | "button") ||
          html_hidden(el) {
          continue
        }
        if tag == "br" {
          if !buf.is_empty() {
            buf.write_string("  \n")
          }
          gap = ""
          continue
        }
        block = tag
          is ("p"
          | "div"
          | "main"
          | "header"
          | "footer"
          | "section"
          | "article"
          | "aside"
          | "nav"
          | "figure"
          | "figcaption"
          | "address"
          | "h1"
          | "h2"
          | "h3"
          | "h4"
          | "h5"
          | "h6"
          | "hr"
          | "pre"
          | "blockquote"
          | "ul"
          | "ol"
          | "li"
          | "dl"
          | "dt"
          | "dd"
          | "table"
          | "details"
          | "summary"
          | "form")
        let scope = if el.get_attr("xml:base") is Some(href) {
          { ..self, base: web_base(self.base, Some(href)), }
        } else {
          self
        }
        scope.element(el, tag, depth + 1)
      }
      _ => continue
    }
    if value.is_empty() {
      continue
    }
    if !buf.is_empty() {
      buf.write_string(if block { "\n\n" } else { gap })
    }
    buf.write_string(value)
    gap = if block { "\n\n" } else if trailing { " " } else { "" }
  }
  buf.to_string()
}

///|
fn Html::element(
  self : Html,
  el : @html.Element,
  tag : String,
  depth : Int32,
) -> String raise ConvertError {
  match tag {
    "hr" => return "---"
    "img" => {
      let alt = el.get_attr("alt").unwrap_or(el.get_attr("title").unwrap_or(""))
      let src = el.get_attr("src").unwrap_or("").trim().to_owned()
      let src = if src.is_empty() ||
        (
          self.out.options.images is AltText &&
          src[:11].to_lower() == "data:image/"
        ) {
        el.get_attr("data-src").unwrap_or(src)
      } else {
        src
      }
      if src[:11].to_lower().has_prefix("data:image/") {
        if self.out.options.images is AltText {
          return compact(alt)
        }
        if src.split_once(",") is Some((meta, encoded)) &&
          meta.to_lower().has_suffix(";base64") {
          let data = @base64.decode(encoded, ignore_whitespace=true) catch {
            _ => {
              self.out.warn("Malformed inline image")
              return compact(alt)
            }
          }
          return self.out.image(data, alt)
        }
        return compact(alt)
      }
      if self.image is Some(resolve) {
        return resolve(src, alt)
      }
      return image_link(alt, web_reference(self.base, src))
    }
    "pre" => {
      let mut lang = ""
      for child in el.children() {
        if child is Element(code) &&
          html_tag(code) == "code" &&
          code.get_attr("class") is Some(classes) {
          for name in classes.split(" ") {
            if name.strip_prefix("language-") is Some(value) {
              lang = value.to_owned()
            }
          }
        }
      }
      return fence(el.text().trim_start(chars="\n"), lang)
    }
    "code" | "kbd" | "samp" => return inline_code(el.text())
    "ul" | "ol" => return self.list(el, depth)
    "table" => return self.table(el, depth)
    "svg" => return el.get_attr("aria-label").unwrap_or(compact(el.text()))
    "math" =>
      if (el.find("annotation") catch { _ => None }) is Some(formula) {
        return "$" + formula.text() + "$"
      }
    _ => ()
  }
  let body = self.children(el.children(), depth)
  if tag == "a" {
    return link(
      body,
      web_reference(self.base, el.get_attr("href").unwrap_or("")),
      title=el.get_attr("title").unwrap_or(""),
    )
  }
  if body.is_empty() {
    return ""
  }
  match tag {
    "h1" | "h2" | "h3" | "h4" | "h5" | "h6" =>
      heading(tag[1].to_int() - 48, body)
    "strong" | "b" | "summary" | "dt" => "**" + body + "**"
    "em" | "i" | "figcaption" => "*" + body + "*"
    "del" | "s" | "strike" => "~~" + body + "~~"
    "sup" => "<sup>" + body + "</sup>"
    "sub" => "<sub>" + body + "</sub>"
    "blockquote" => quoted(body)
    "q" => "“" + body + "”"
    "dd" => ": " + body
    _ => body
  }
}

///|
fn attr_int(value : String?, fallback : Int32) -> Int32 {
  guard value is Some(s) else { return fallback }
  @string.parse_int(s) catch {
    _ => fallback
  }
}

///|
fn Html::list(
  self : Html,
  el : @html.Element,
  depth : Int32,
) -> String raise ConvertError {
  let lines = []
  let ordered = html_tag(el) == "ol"
  let mut number = attr_int(el.get_attr("start"), 1)
  for child in el.children() {
    guard child is Element(li) && html_tag(li) == "li" && !html_hidden(li) else {
      continue
    }
    let body = self.children(li.children(), depth)
    if body.is_empty() {
      continue
    }
    number = attr_int(li.get_attr("value"), number)
    let prefix = if ordered { "\{number}. " } else { "- " }
    let indent = " ".repeat(prefix.length())
    lines.push(
      prefix +
      body
      .replace_all(old="\n\n", new="\n")
      .replace_all(old="\n", new="\n" + indent),
    )
    number += 1
  }
  lines.join("\n")
}

///|
fn Html::table(
  self : Html,
  el : @html.Element,
  depth : Int32,
) -> String raise ConvertError {
  let rows = []
  let mut caption = ""
  let tr : Array[@html.Element] = []
  for child in el.children() {
    guard child is Element(part) && !html_hidden(part) else { continue }
    match html_tag(part) {
      "caption" => caption = compact(part.text())
      "tr" => tr.push(part)
      "thead" | "tbody" | "tfoot" =>
        for item in part.children() {
          if item is Element(row) && html_tag(row) == "tr" {
            tr.push(row)
          }
        }
      _ => ()
    }
  }
  let spans : Map[Int32, Int32] = Map([])
  for i, row in tr {
    if html_hidden(row) {
      continue
    }
    let values = []
    for part in row.children() {
      guard part is Element(cell) &&
        html_tag(cell) is ("td" | "th") &&
        !html_hidden(cell) else {
        continue
      }
      while spans.get(values.length()).unwrap_or(0) > i {
        values.push("")
      }
      let cols = attr_int(cell.get_attr("colspan"), 1).max(1)
      let height = attr_int(cell.get_attr("rowspan"), 1).clamp(
        min=1,
        max=tr.length(),
      )
      guard cols <= MAX_COLS - values.length() else {
        raise Limit("HTML table columns")
      }
      check_shape(tr.length(), values.length() + cols)
      let text = self.children(cell.children(), depth)
      for j in 0..<cols {
        if height > 1 {
          spans[values.length()] = i + height
        }
        values.push(if j == 0 { text } else { "" })
      }
    }
    if !values.is_empty() {
      rows.push(values)
    }
  }
  let md = table(rows, self.out.options.max_output_chars)
  if caption == "" {
    md
  } else {
    caption + "\n\n" + md
  }
}
