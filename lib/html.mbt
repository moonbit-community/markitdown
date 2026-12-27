///|
priv struct Html {
  out : Writer
  image : ((String, String) -> String raise ConvertError)?
  classes : Map[String, Visibility]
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
  let classes : Map[String, Visibility] = Map([])
  let mut order = 0
  for sheet in (doc.all("style") catch { _ => [] }) {
    if sheet.has_attr("media") {
      continue
    }
    // Only static, top-level class rules. Do not apply conditional CSS.
    let css = sheet.text()
    let mut depth = 0
    let mut start = 0
    for i in 0..<css.length() {
      if css[i] == '{' {
        depth += 1
      } else if css[i] == '}' {
        depth = (depth - 1).max(0)
        guard depth == 0 else { continue }
        let block = css[start:i]
        start = i + 1
        guard block.split_once("{") is Some((selectors, body)) &&
          !body.contains("{") else {
          continue
        }
        order += 1
        let rule = parse_visibility(body.to_owned(), order)
        if rule.display is None && rule.visibility is None {
          continue
        }
        for selector in selectors.split(",") {
          let name = selector.trim()
          lexmatch name {
            re"^\.[a-zA-Z0-9_\-]+$" => {
              let key = name[1:].to_owned()
              classes[key] = match classes.get(key) {
                Some(prev) => prev.merge(rule)
                None => rule
              }
            }
            _ => ()
          }
        }
      }
    }
  }
  let html : Html = { out, image, base, classes, }
  // Prefer the page's declared content over site-wide navigation. Preserve
  // the original body when the landmark is missing, hidden or ambiguous.
  if image is None &&
    (doc.all("main") catch { _ => [] }) is [main] &&
    (doc.find("nav") catch { _ => None }) is Some(_) &&
    html.visible_main(main) {
    let body = html.children(main.children(), 0).text
    if !body.trim().is_empty() {
      return body
    }
  }
  let nodes = match (doc.find("body") catch { _ => None }) {
    Some(body) => body.children()
    None => doc.children()
  }
  html.children(nodes, 0).text
}

///|
fn Html::visible_main(self : Html, elem : @html.Element) -> Bool {
  for current = elem {
    if self.hidden(current) {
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
priv struct CssProperty {
  hidden : Bool
  important : Bool
  order : Int32
}

///|
priv struct Visibility {
  display : CssProperty?
  visibility : CssProperty?
}

///|
/// Class selectors have equal specificity. Resolve each property independently
/// in stylesheet order, regardless of the order of names in the class attribute.
fn cascade(a : CssProperty?, b : CssProperty?) -> CssProperty? {
  match (a, b) {
    (None, _) => b
    (_, None) => a
    (Some(x), Some(y)) =>
      if x.important != y.important {
        if x.important {
          a
        } else {
          b
        }
      } else if x.order > y.order {
        a
      } else {
        b
      }
  }
}

///|
fn Visibility::merge(self : Visibility, other : Visibility) -> Visibility {
  {
    display: cascade(self.display, other.display),
    visibility: cascade(self.visibility, other.visibility),
  }
}

///|
fn parse_visibility(style : String, order : Int32) -> Visibility {
  let mut display = None
  let mut visibility = None
  for declaration in style.to_lower().split(";") {
    guard declaration.split_once(":") is Some((key, value)) else { continue }
    let prop = key.trim()
    guard prop == "display" || prop == "visibility" else { continue }
    let raw = value.trim()
    let (v, important) = match raw.split_once("!") {
      Some((v, suffix)) => (v.trim(), suffix.trim() == "important")
      None => (raw, false)
    }
    if prop == "display" {
      display = cascade(
        display,
        Some({ hidden: v == "none", important, order, }),
      )
    } else {
      visibility = cascade(
        visibility,
        Some({ hidden: v == "hidden", important, order, }),
      )
    }
  }
  { display, visibility, }
}

///|
fn Html::hidden(self : Html, el : @html.Element) -> Bool {
  if el.has_attr("hidden") || el.get_attr("aria-hidden") == Some("true") {
    return true
  }
  let mut style : Visibility = { display: None, visibility: None, }
  if !self.classes.is_empty() && el.get_attr("class") is Some(names) {
    for name in compact(names).split(" ") {
      if self.classes.get(name.to_owned()) is Some(rule) {
        style = style.merge(rule)
      }
    }
  }
  if el.get_attr("style") is Some(inline) {
    style = style.merge(parse_visibility(inline, @int.MAX_VALUE))
  }
  style.display is Some({ hidden: true, .. }) ||
  style.visibility is Some({ hidden: true, .. })
}

///|
/// Spaces on either side of inline content belong outside Markdown markers.
/// A whitespace-only span can still separate two words in its parent.
priv struct HtmlFragment {
  text : String
  leading : Bool
  trailing : Bool
}

///|
fn Html::children(
  self : Html,
  nodes : Array[@html.Node],
  depth : Int32,
) -> HtmlFragment raise ConvertError {
  guard depth <= 128 else { raise Limit("HTML nesting") }
  let buf = StringBuilder()
  let mut leading = false
  let mut after_break = false
  let mut gap = ""
  for node in nodes {
    let mut block = false
    let value = match node {
      Text(t) => {
        let text = t.value()
        if text.is_empty() {
          continue
        }
        HtmlFragment::{
          text: compact(text),
          leading: text[0] is (' ' | '\n' | '\t' | '\r' | '\u000c'),
          trailing: text[text.length() - 1]
          is (' ' | '\n' | '\t' | '\r' | '\u000c'),
        }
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
          self.hidden(el) {
          continue
        }
        if tag == "br" {
          if !buf.is_empty() {
            buf.write_string("  \n")
            after_break = true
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
    if !block && value.leading {
      if buf.is_empty() {
        leading = true
      } else if !after_break && gap == "" {
        gap = " "
      }
    }
    if value.text.is_empty() {
      continue
    }
    if !buf.is_empty() {
      buf.write_string(if block { "\n\n" } else { gap })
    }
    buf.write_string(value.text)
    after_break = value.text.has_suffix("\n")
    gap = if block { "\n\n" } else if value.trailing { " " } else { "" }
  }
  { text: buf.to_string(), leading, trailing: gap == " ", }
}

///|
fn Html::picture(self : Html, el : @html.Element) -> String raise ConvertError {
  let alt = el.get_attr("alt").unwrap_or(el.get_attr("title").unwrap_or(""))
  let src = el.get_attr("src").unwrap_or("").trim().to_owned()
  let src = if src.is_empty() ||
    (self.out.options.images is AltText && src[:11].to_lower() == "data:image/") {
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

///|
fn Html::element(
  self : Html,
  el : @html.Element,
  tag : String,
  depth : Int32,
) -> HtmlFragment raise ConvertError {
  let text = match tag {
    "hr" => "---"
    "img" => self.picture(el)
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
      fence(el.text().trim_start(chars="\n"), lang)
    }
    "code" | "kbd" | "samp" => inline_code(el.text())
    "ul" | "ol" => self.list(el, depth)
    "table" => self.table(el, depth)
    "svg" => el.get_attr("aria-label").unwrap_or(compact(el.text()))
    "math" if (el.find("annotation") catch { _ => None }) is Some(formula) =>
      "$" + formula.text() + "$"
    _ => {
      let content = self.children(el.children(), depth)
      let body = content.text
      let text = match tag {
        "a" =>
          link(
            body,
            web_reference(self.base, el.get_attr("href").unwrap_or("")),
            title=el.get_attr("title").unwrap_or(""),
          )
        _ if body.is_empty() => return content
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
        _ => return content
      }
      return { ..content, text, }
    }
  }
  { text, leading: false, trailing: false, }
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
    guard child is Element(li) && html_tag(li) == "li" && !self.hidden(li) else {
      continue
    }
    let body = self.children(li.children(), depth).text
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
    guard child is Element(part) && !self.hidden(part) else { continue }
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
  let mut headers = true
  let mut parents : Array[String] = []
  let mut header_budget = self.out.options.max_output_chars
  for i, row in tr {
    if self.hidden(row) {
      continue
    }
    let values = []
    let groups = []
    let mut grouped = false
    for part in row.children() {
      guard part is Element(cell) &&
        html_tag(cell) is ("td" | "th") &&
        !self.hidden(cell) else {
        continue
      }
      if html_tag(cell) != "th" {
        headers = false
      }
      while spans.get(values.length()).unwrap_or(0) > i {
        if headers {
          groups.push("")
        }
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
      let text = self.children(cell.children(), depth).text
      if cols > 1 {
        grouped = true
      }
      for j in 0..<cols {
        if height > 1 {
          spans[values.length()] = i + height
        }
        if headers {
          groups.push(text)
        }
        values.push(if j == 0 { text } else { "" })
      }
    }
    if values.is_empty() {
      continue
    }
    // Markdown has one header row. Carry a spanning parent into each
    // subheading and retain the original label under vertical spans.
    if headers && !parents.is_empty() {
      for j, parent in parents {
        if parent.is_empty() {
          continue
        }
        let child = groups.get(j).unwrap_or("")
        header_budget -= parent.length() + child.length()
        if header_budget < 0 {
          raise Limit("HTML table headers")
        }
        let title = if child.is_empty() {
          parent
        } else {
          parent + " / " + child
        }
        if j < values.length() {
          values[j] = title
          groups[j] = title
        } else {
          values.push(title)
          groups.push(title)
        }
      }
      rows[0] = values
    } else {
      rows.push(values)
    }
    headers = headers && grouped
    parents = groups
  }
  let md = table(rows, self.out.options.max_output_chars)
  if caption == "" {
    md
  } else {
    caption + "\n\n" + md
  }
}
