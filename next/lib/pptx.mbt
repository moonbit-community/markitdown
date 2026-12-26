///|
fn render_pptx(part : Part) -> Unit raise ConvertError {
  let out = part.book.out
  guard child(part.root, "sldIdLst") is Some(list) else {
    raise Invalid("missing slide list")
  }
  let ids = list.all("sldId")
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
        out.block("### Notes")
        out.block(lines.join("\n\n"))
      }
    }
    out.mark(start, title)
  }
}

///|
fn Part::drawing_text(self : Part, el : @xml.Element) -> String {
  let text = StringBuilder()
  for run in el.elements() {
    match run.local_name() {
      "br" => text.write_string("  \n")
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
  text.to_string()
}

///|
fn Part::shape_text(self : Part, shape : @xml.Element) -> String {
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
        } else if shape.find("chart") is Some(chart) &&
          self.rels.get(rid(chart)) is Some(rel) &&
          !rel.external &&
          rel.role == "chart" {
          render_chart(out, self.book.xml(rel.target))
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

///|
fn chart_points(data : @xml.Element, tag : String) -> Map[Int32, String] {
  let points = Map([])
  if child(data, tag) is Some(group) {
    for i, point in group.all("pt") {
      points[attr_int(point.get_attr("idx"), i)] = field(point, "v")
    }
  }
  points
}

///|
/// A PowerPoint chart carries a display cache even when its workbook is absent.
/// Align series by point index, not by a potentially sparse array position.
fn render_chart(out : Writer, chart : @xml.Element) -> Unit raise ConvertError {
  if chart.find("title") is Some(title) {
    out.block(heading(4, title.all("t").map(t => t.text()).join("")))
  }
  let series = chart.all("ser")
  if series.is_empty() {
    return
  }
  let header = ["Category"]
  let keys = Map([])
  let labels = Map([])
  let columns = []
  for i, s in series {
    let title = match child(s, "tx") {
      Some(tx) => tx.find("v").map(v => v.text()).unwrap_or("")
      None => ""
    }
    header.push(if title == "" { "Series \{i+1}" } else { title })
    for
      k, label in chart_points(
        s,
        if child(s, "cat") is Some(_) {
          "cat"
        } else {
          "xVal"
        },
      ) {
      labels[k] = label
      keys[k] = ()
    }
    let values = chart_points(
      s,
      if child(s, "val") is Some(_) {
        "val"
      } else {
        "yVal"
      },
    )
    for k, _ in values {
      keys[k] = ()
    }
    columns.push(values)
  }
  check_shape(keys.length() + 1, header.length())
  let indices = keys.keys().to_array()
  indices.sort()
  let rows = [header]
  for index in indices {
    let row = [labels.get(index).unwrap_or((index + 1).to_string())]
    for values in columns {
      row.push(values.get(index).unwrap_or(""))
    }
    rows.push(row)
  }
  if rows.length() > 1 {
    out.table(rows)
  }
}
