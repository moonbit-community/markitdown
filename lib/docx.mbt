///|
priv struct Word {
  part : Part
  styles : Map[String, String]
  numbering : Map[String, String]
  starts : Map[String, Int32]
  overrides : Map[String, Int32]
  counters : Map[String, Array[Int32]]
  references : Map[String, Unit]
}

///|
fn word_value(parent : @xml.Element, tag : String) -> String {
  if parent.find(tag) is Some(el) {
    attr(el, "w:val")
  } else {
    ""
  }
}

///|
/// Text boxes have their own paragraphs. Once a paragraph or box is
/// selected, its renderer owns everything up to its closing tag.
fn outermost_elements(
  parent : @xml.Element,
  tag : String,
) -> Array[@xml.Element] {
  let mut end = 0
  parent
  .all(tag)
  .filter(el => {
    if el.start() < end {
      return false
    }
    end = el.end()
    true
  })
}

///|
fn Part::word_part(
  self : Part,
  role : String,
) -> @xml.Element? raise ConvertError {
  let path = target_of(self.rels, role).unwrap_or("word/" + role + ".xml")
  self.book.optional_xml(path)
}

///|
fn render_docx(part : Part) -> Unit raise ConvertError {
  guard part.root.find("body") is Some(body) else {
    raise Invalid("missing Word body")
  }
  let doc = Word::{
    part,
    styles: Map([]),
    numbering: Map([]),
    starts: Map([]),
    overrides: Map([]),
    counters: Map([]),
    references: Map([]),
  }
  if part.word_part("styles") is Some(styles) {
    for style in styles.all("style") {
      let name = word_value(style, "name")
      if !name.is_empty() {
        doc.styles[attr(style, "w:styleId")] = name
      }
    }
  }
  if part.word_part("numbering") is Some(numbers) {
    for num in numbers.all("num") {
      let id = attr(num, "w:numId")
      doc.numbering[id] = word_value(num, "abstractNumId")
      for level in num.all("lvlOverride") {
        let key = id + "/" + attr(level, "w:ilvl")
        let start = word_value(level, "startOverride")
        doc.overrides[key] = attr_int(
          Some(start),
          attr_int(Some(word_value(level, "start")), 1),
        )
      }
    }
    for form in numbers.all("abstractNum") {
      let id = attr(form, "w:abstractNumId")
      for level in form.all("lvl") {
        let fmt = word_value(level, "numFmt")
        if !(fmt is ("bullet" | "none" | "")) {
          doc.starts[id + "/" + attr(level, "w:ilvl")] = attr_int(
            Some(word_value(level, "start")),
            1,
          )
        }
      }
    }
  }
  doc.blocks(body, 0)
  doc.margins(body, "header", "Headers")
  doc.margins(body, "footer", "Footers")
  if !doc.references.is_empty() {
    let notes = Map([])
    for tag in ["footnote", "endnote", "comment"] {
      let role = tag + "s"
      let path = target_of(part.rels, role).unwrap_or("word/" + role + ".xml")
      if part.book.index.contains(path) {
        let notes_doc = { ..doc, part: part.book.part(path), }
        for item in notes_doc.part.root.all(tag) {
          let key = tag + "-" + attr(item, "w:id")
          if doc.references.contains(key) {
            let body = outermost_elements(item, "p")
              .map(p => notes_doc.inline(p, 0))
              .join("\n    ")
            let author = attr(item, "w:author")
            notes[key] = if author == "" { body } else { author + ": " + body }
          }
        }
      }
    }
    let comments = []
    for key, _ in doc.references {
      if notes.get(key) is Some(text) {
        let definition = "[^\{key}]: \{text}"
        if key.has_prefix("comment-") {
          comments.push(definition)
        } else {
          let start = part.book.out.length
          part.book.out.block(definition)
          part.book.out.mark(start, key)
        }
      } else {
        part.book.out.warn("Missing note " + key)
      }
    }
    if !comments.is_empty() {
      let start = part.book.out.length
      part.book.out.block("## Comments")
      part.book.out.block(comments.join("\n\n"))
      part.book.out.mark(start, "comments")
    }
  }
}

///|
/// A section may share its first, default and even page parts with other
/// sections. Read only referenced parts, once, with their own relationships.
fn Word::margins(
  self : Word,
  body : @xml.Element,
  role : String,
  heading : String,
) -> Unit raise ConvertError {
  let out = self.part.book.out
  let seen = Set([])
  let mut first = true
  for item in body.all(role + "Reference") {
    guard self.part.rels.get(rid(item)) is Some(rel) &&
      rel.role == role &&
      !rel.external &&
      !seen.contains(rel.target) &&
      self.part.book.index.contains(rel.target) else {
      continue
    }
    seen.insert(rel.target)
    let doc = { ..self, part: self.part.book.part(rel.target), }
    let text = outermost_elements(doc.part.root, "p")
      .map(p => doc.inline(p, 0))
      .filter(s => !s.trim().is_empty())
      .join("  \n")
    if text.is_empty() {
      continue
    }
    if first {
      out.block("## " + heading)
      first = false
    }
    let start = out.length
    out.block(text)
    out.mark(start, rel.target)
  }
}

///|
fn Word::blocks(
  self : Word,
  parent : @xml.Element,
  depth : Int32,
) -> Unit raise ConvertError {
  guard depth < 72 else { raise Limit("Word block nesting") }
  let out = self.part.book.out
  let mut in_list = false
  for el in parent.elements() {
    let start = out.length
    let mut list_item = false
    match el.local_name() {
      "p" => {
        let text = self.inline(el, 0)
        if text.trim().is_empty() {
          continue
        }
        let props = child(el, "pPr")
        let style_id = props.map(p => word_value(p, "pStyle")).unwrap_or("")
        let style = self.styles
          .get(style_id)
          .unwrap_or(style_id)
          .to_lower()
          .replace_all(old=" ", new="")
        let level = if style == "title" {
          1
        } else if style.has_prefix("heading") {
          attr_int(Some(style[7:].to_owned()), 1)
        } else {
          attr_int(props.map(p => word_value(p, "outlineLvl")), -1) + 1
        }
        if level >= 1 && level <= 9 {
          out.block(heading(level, text))
        } else if props is Some(p) && self.list_marker(p, style) is Some(marker) {
          if in_list {
            out.append("\n")
            out.append(marker + text)
          } else {
            out.block(marker + text)
          }
          list_item = true
        } else if style.contains("quote") {
          out.block(quoted(text))
        } else if style.contains("code") || style.contains("preformatted") {
          out.block(fence(text, ""))
        } else if style == "caption" {
          out.block("*" + text + "*")
        } else {
          out.block(text)
        }
      }
      "oMath" | "oMathPara" => out.block(office_math(el))
      "tbl" => {
        let rows = []
        for row in el.elements() {
          if row.local_name() != "tr" {
            continue
          }
          let cells = []
          for cell in row.elements() {
            if cell.local_name() != "tc" {
              continue
            }
            let span = attr_int(Some(word_value(cell, "gridSpan")), 1).max(1)
            guard span <= MAX_COLS - cells.length() else {
              raise Limit("Word table columns")
            }
            check_shape(rows.length() + 1, cells.length() + span)
            let text = outermost_elements(cell, "p")
              .map(p => self.inline(p, 0))
              .join("\n")
            cells.push(text)
            for _ in 1..<span {
              cells.push("")
            }
          }
          rows.push(cells)
        }
        out.table(rows)
      }
      "sdt" | "sdtContent" | "customXml" | "ins" | "moveTo" => {
        self.blocks(el, depth + 1)
        in_list = false
        continue
      }
      _ => continue
    }
    out.mark(
      start,
      "\{self.part.path}@\{el.start()}",
      gap=if in_list && list_item { 1 } else { 2 },
    )
    in_list = list_item
  }
}

///|
fn Word::next_marker(
  self : Word,
  id : String,
  level : Int32,
  start : Int32?,
) -> String {
  let counts = self.counters.get_or_init(id, () => [])
  // A new parent starts a new sequence at every deeper level.
  while counts.length() > level + 1 {
    ignore(counts.pop())
  }
  while counts.length() <= level {
    counts.push(0)
  }
  guard start is Some(first) else { return "- " }
  let n = first.to_int64() + counts[level].to_int64()
  counts[level] += 1
  "\{n}. "
}

///|
fn Word::list_marker(self : Word, el : @xml.Element, style : String) -> String? {
  if el.find("numPr") is Some(num) && word_value(num, "numId") != "0" {
    let id = word_value(num, "numId")
    let indent = attr_int(Some(word_value(num, "ilvl")), 0).clamp(min=0, max=16)
    let abstract_id = self.numbering.get(id).unwrap_or(id)
    let start = self.starts
      .get("\{abstract_id}/\{indent}")
      .map(first => self.overrides.get("\{id}/\{indent}").unwrap_or(first))
    Some("  ".repeat(indent) + self.next_marker(id, indent, start))
  } else if style.has_prefix("listbullet") {
    Some("- ")
  } else if style.has_prefix("listnumber") {
    Some(self.next_marker(style, 0, Some(1)))
  } else {
    None
  }
}

///|
fn word_flag(props : @xml.Element, tag : String) -> Bool {
  child(props, tag) is Some(flag) &&
  !(attr(flag, "w:val") is ("false" | "0" | "off"))
}

///|
/// Keep whitespace around a styled run outside its Markdown delimiter.
fn emphasis(
  s : String,
  bold~ : Bool,
  italic~ : Bool,
  strike~ : Bool,
  underline~ : Bool = false,
) -> String {
  let marker = (if strike { "~~" } else { "" }) +
    (if bold { "**" } else { "" }) +
    (if italic { "*" } else { "" })
  if (marker == "" && !underline) || s.trim().is_empty() {
    return s
  }
  let leading = s.length() - s.trim_start().length()
  let end = s.trim_end().length()
  let body = "\{marker}\{s[leading:end]}\{marker.rev()}"
  let body = if underline { "<u>" + body + "</u>" } else { body }
  "\{s[:leading]}\{body}\{s[end:]}"
}

///|
fn Word::inline(
  self : Word,
  parent : @xml.Element,
  depth : Int32,
) -> String raise ConvertError {
  guard depth <= 72 else { raise Limit("Word inline nesting") }
  let buf = StringBuilder()
  for el in parent.elements() {
    let tag = el.local_name()
    match tag {
      "t" => buf.write_string(el.text())
      "br" | "cr" => buf.write_string("  \n")
      "tab" => buf.write_char('\t')
      "noBreakHyphen" => buf.write_char('‑')
      "r" => {
        let props = child(el, "rPr")
        if props is Some(p) && word_flag(p, "vanish") {
          continue
        }
        let text = self.inline(el, depth + 1)
        if props is Some(p) {
          buf.write_string(
            emphasis(
              text,
              bold=word_flag(p, "b"),
              italic=word_flag(p, "i"),
              strike=word_flag(p, "strike"),
              underline=word_flag(p, "u") && word_value(p, "u") != "none",
            ),
          )
        } else {
          buf.write_string(text)
        }
      }
      "hyperlink" =>
        buf.write_string(self.part.hyperlink(self.inline(el, depth + 1), el))
      "drawing" | "pict" => {
        let boxes = outermost_elements(el, "txbxContent")
        if !boxes.is_empty() {
          for box in boxes {
            let text = outermost_elements(box, "p")
              .map(p => self.inline(p, depth + 1))
              .join("\n")
              .trim()
            if !text.is_empty() {
              buf.write_string("\n\{text}\n")
            }
          }
        } else {
          let image = self.part.image(el)
          buf.write_string(image)
          // Adjacent drawings often live in separate runs with no text
          // between them. Plain descriptions have no Markdown delimiters.
          if !image.is_empty() && self.part.book.out.options.images is AltText {
            buf.write_char(' ')
          }
        }
      }
      "footnoteReference" | "endnoteReference" | "commentReference" => {
        let key = tag[:tag.length() - 9].to_owned() + "-" + attr(el, "w:id")
        self.references[key] = ()
        buf.write_string("[^\{key}]")
      }
      "oMath" | "oMathPara" => buf.write_string(office_math(el))
      "AlternateContent" =>
        if child(el, "Choice") is Some(choice) {
          buf.write_string(self.inline(choice, depth + 1))
        } else if child(el, "Fallback") is Some(alt) {
          buf.write_string(self.inline(alt, depth + 1))
        }
      "del" | "moveFrom" | "instrText" | "rPr" | "pPr" | "sdtPr" => ()
      _ =>
        if !el.is_empty_element() {
          buf.write_string(self.inline(el, depth + 1))
        }
    }
  }
  let text = buf.to_string()
  if depth == 0 {
    text.trim_start(chars="\n").trim_end(chars=" \n").to_owned()
  } else {
    text
  }
}
