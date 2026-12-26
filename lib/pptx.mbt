///|
fn render_pptx(part : Part) -> Unit raise ConvertError {
  let out = part.book.out
  guard child(part.root, "sldIdLst") is Some(list) else {
    raise Invalid("missing slide list")
  }
  let ids = list.all("sldId")
  let authors = Map([])
  if part.related("commentAuthors") is Some(people) {
    for person in people.all("cmAuthor") {
      authors[attr(person, "id")] = attr(person, "name")
    }
  }
  if ids.is_empty() {
    raise Invalid("presentation has no slides")
  }
  for i, item in ids {
    guard part.rels.get(rid(item)) is Some(rel) &&
      !rel.external &&
      rel.role == "slide" else {
      raise Invalid("missing slide relationship \{i+1}")
    }
    let slide = part.book.part(rel.target)
    if attr(slide.root, "show") is ("0" | "false") ||
      attr(item, "show") is ("0" | "false") {
      continue
    }
    let start = out.length
    let title = "Slide \{i+1}"
    out.block(heading(2, title))
    if slide.root.find("spTree") is Some(shapes) {
      slide.shapes(shapes, 0)
    }
    if target_of(slide.rels, "notesSlide") is Some(path) &&
      part.book.index.contains(path) {
      let notes = part.book.part(path)
      let lines = []
      for shape in notes.root.all("sp") {
        if shape.find("ph") is Some(ph) &&
          attr(ph, "type") is ("sldImg" | "sldNum" | "hdr" | "ftr" | "dt") {
          continue
        }
        let text = notes.shape_text(shape)
        if !text.trim().is_empty() {
          lines.push(text)
        }
      }
      if !lines.is_empty() {
        out.block("### Speaker Notes")
        out.block(lines.join("\n\n"))
      }
    }
    if slide.related("comments") is Some(comments) {
      let lines = []
      for comment in comments.all("cm") {
        let body = compact(field(comment, "text"))
        if body.is_empty() {
          continue
        }
        let author = authors.get(attr(comment, "authorId")).unwrap_or("")
        let label = if author == "" { "" } else { author + ": " }
        lines.push("- " + label + body)
      }
      if !lines.is_empty() {
        out.block("### Comments")
        out.block(lines.join("\n"))
      }
    }
    out.mark(start, title)
  }
}

///|
fn Part::drawing_text(
  self : Part,
  el : @xml.Element,
) -> String raise ConvertError {
  let text = StringBuilder()
  for run in el.elements() {
    match run.local_name() {
      "br" => text.write_string("  \n")
      "m" | "oMath" | "oMathPara" => text.write_string(office_math(run))
      "r" | "fld" => {
        let s = field(run, "t")
        let value = if run.find("hlinkClick") is Some(h) {
          self.hyperlink(s, h)
        } else {
          s
        }
        if child(run, "rPr") is Some(style) {
          text.write_string(
            emphasis(
              value,
              bold=enabled(attr(style, "b")),
              italic=enabled(attr(style, "i")),
              strike=attr(style, "strike") == "sngStrike",
            ),
          )
        } else {
          text.write_string(value)
        }
      }
      "t" => text.write_string(run.text())
      _ => ()
    }
  }
  let value = text.to_string()
  if value.contains_char('\t') {
    value.split("\n").map(line => compact(line)).join("  \n")
  } else {
    value
  }
}

///|
fn Part::shape_text(
  self : Part,
  shape : @xml.Element,
) -> String raise ConvertError {
  let lines = []
  for p in shape.all("p") {
    let text = self.drawing_text(p)
    if text.trim().is_empty() {
      continue
    }
    if child(p, "pPr") is Some(props) &&
      props.find("buNone") is None &&
      (
        props.find("buChar") is Some(_) ||
        props.find("buAutoNum") is Some(_) ||
        props.has_attr("lvl")
      ) {
      let indent = attr_int(props.get_attr("lvl"), 0).clamp(min=0, max=16)
      let bullet = if props.find("buAutoNum") is Some(_) { "1. " } else { "- " }
      lines.push("  ".repeat(indent) + bullet + text)
    } else {
      lines.push(text)
    }
  }
  lines.join("\n")
}

///|
fn Part::shapes(
  self : Part,
  parent : @xml.Element,
  depth : Int32,
) -> Unit raise ConvertError {
  guard depth <= 64 else { raise Limit("grouped slide shapes") }
  let out = self.book.out
  let shapes = []
  for index, shape in parent.elements() {
    if !(shape.local_name()
      is ("sp" | "graphicFrame" | "pic" | "grpSp" | "cxnSp")) {
      continue
    }
    if shape.find("cNvPr") is Some(prop) && enabled(attr(prop, "hidden")) {
      continue
    }
    let title = shape.find("ph") is Some(ph) &&
      attr(ph, "type") is ("title" | "ctrTitle")
    let (x, y) = match shape.find("off") {
      Some(off) =>
        (attr_int(off.get_attr("x"), 0), attr_int(off.get_attr("y"), 0))
      None => (0, 0)
    }
    shapes.push(((if title { 0 } else { 1 }, y, x, index), shape))
  }
  shapes.sort_by_key(item => item.0)
  for (key, shape) in shapes {
    match shape.local_name() {
      "pic" => out.block(self.image(shape))
      "grpSp" => self.shapes(shape, depth + 1)
      "graphicFrame" =>
        if shape.find("tbl") is Some(tbl) {
          let rows = []
          for row in tbl.all("tr") {
            rows.push(row.all("tc").map(cell => self.shape_text(cell)))
          }
          out.table(rows)
        } else if shape.find("chart") is Some(chart) {
          self.chart(chart)
        } else {
          out.block(self.shape_text(shape))
        }
      _ => {
        let text = self.shape_text(shape)
        if key.0 == 0 {
          let title = text.before("\n").unwrap_or(text)
          out.block(heading(3, title))
          if text.after("\n") is Some(body) {
            out.block(body)
          }
        } else {
          out.block(text)
        }
      }
    }
  }
}
