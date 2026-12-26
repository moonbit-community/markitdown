///|
fn render_odf(book : Archive, format : String) -> Unit raise ConvertError {
  let root = book.xml("content.xml")
  guard root.find("body") is Some(body) else {
    raise Invalid("missing OpenDocument body")
  }
  if book.optional_xml("meta.xml") is Some(meta) {
    for
      key in ["title", "creator", "date", "description", "subject", "language"] {
      if meta.find(key) is Some(item) {
        book.out.metadata[key] = compact(item.text())
      }
    }
  }
  let out = book.out
  let tag = match format {
    "odp" => "presentation"
    "ods" => "spreadsheet"
    _ => "text"
  }
  guard child(body, tag) is Some(content) else {
    raise Invalid("missing OpenDocument " + tag)
  }
  if format == "odp" {
    for i, page in content.elements().filter(e => e.local_name() == "page") {
      if attr(page, "presentation:visibility") == "hidden" {
        continue
      }
      let start = out.length
      let label = "Slide \{i+1}"
      let name = attr(page, "draw:name")
      let title = if name.is_empty() || name == label {
        label
      } else {
        label + " — " + name
      }
      out.block(heading(2, title))
      book.odf_blocks(page, 0)
      out.mark(start, title)
    }
  } else {
    book.odf_blocks(content, 0)
  }
}

///|
fn Archive::odf_blocks(
  self : Archive,
  parent : @xml.Element,
  depth : Int32,
) -> Unit raise ConvertError {
  guard depth < 80 else { raise Limit("OpenDocument nesting") }
  let out = self.out
  for el in parent.elements() {
    let start = out.length
    match el.local_name() {
      "p" => out.block(self.odf_inline(el, 0))
      "h" =>
        out.block(
          heading(
            attr_int(el.get_attr("text:outline-level"), 1),
            self.odf_inline(el, 0),
          ),
        )
      "list" => out.block(self.odf_list(el, 0))
      "table" => {
        if attr(el, "table:display") == "false" {
          continue
        }
        let name = attr(el, "table:name")
        if name != "" {
          out.block(heading(2, name))
        }
        self.odf_table(el, preserve_empty=parent.local_name() != "spreadsheet")
        for frame in el.elements() {
          if frame.local_name() is ("frame" | "shapes") {
            self.odf_blocks(frame, depth + 1)
          }
        }
        if name != "" {
          out.mark(start, name)
        }
      }
      "image" => out.block(self.odf_image(el, attr(parent, "draw:name")))
      "annotation" =>
        out.block(quoted(el.all("p").map(p => p.text()).join("\n")))
      "notes" =>
        if !el.text().trim().is_empty() {
          out.block("### Speaker Notes")
          self.odf_blocks(el, depth + 1)
        }
      "tracked-changes" | "deletion" | "forms" | "scripts" | "sequence-decls" =>
        ()
      _ => self.odf_blocks(el, depth + 1)
    }
  }
}

///|
fn Archive::odf_image(
  self : Archive,
  el : @xml.Element,
  alt : String,
) -> String raise ConvertError {
  let href = attr(el, "xlink:href")
  if href == "" && el.find("binary-data") is Some(binary) {
    if self.out.options.images is AltText {
      return alt
    }
    let data = @base64.decode(binary.text(), ignore_whitespace=true) catch {
      _ => {
        self.out.warn("Malformed OpenDocument image")
        return alt
      }
    }
    return self.out.image(data, alt)
  }
  if href.contains(":") {
    return image_link(alt, href)
  }
  self.image(resolve_part("content.xml", href), alt)
}

///|
fn Archive::odf_inline(
  self : Archive,
  parent : @xml.Element,
  depth : Int32,
) -> String raise ConvertError {
  guard depth < 80 else { raise Limit("OpenDocument inline nesting") }
  let buf = StringBuilder()
  let mut spaces = 0
  for node in parent.children() {
    match node {
      Text(t) => {
        let value = t.value()
        if value.contains_any(chars="\n\r\t") {
          buf.write_string(compact(value))
        } else {
          buf.write_string(value)
        }
      }
      CData(t) => buf.write_string(t.value())
      Element(el) =>
        match el.local_name() {
          "s" => {
            let count = attr_int(el.get_attr("text:c"), 1).max(1)
            if count > 65536 - spaces {
              raise Limit("repeated spaces")
            }
            spaces += count
            buf.write_string(" ".repeat(count))
          }
          "line-break" => buf.write_string("  \n")
          "tab" => buf.write_char('\t')
          "a" =>
            buf.write_string(
              link(self.odf_inline(el, depth + 1), attr(el, "xlink:href")),
            )
          "image" =>
            buf.write_string(self.odf_image(el, attr(parent, "draw:name")))
          "note" =>
            if el.find("note-body") is Some(note) {
              buf.write_string(" (" + compact(note.text()) + ")")
            }
          "annotation" => {
            let author = compact(field(el, "creator"))
            let note = compact(el.all("p").map(p => p.text()).join(" "))
            if !note.is_empty() {
              let prefix = if author.is_empty() { "" } else { author + ": " }
              buf.write_string(" (" + prefix + note + ")")
            }
          }
          _ => buf.write_string(self.odf_inline(el, depth + 1))
        }
      _ => ()
    }
  }
  buf.to_string()
}

///|
fn Archive::odf_list(
  self : Archive,
  parent : @xml.Element,
  depth : Int32,
) -> String raise ConvertError {
  guard depth <= 40 else { raise Limit("OpenDocument list nesting") }
  let lines = []
  for item in parent.elements() {
    for el in item.elements() {
      if el.local_name() == "list" {
        lines.push(self.odf_list(el, depth + 1))
      } else {
        lines.push("  ".repeat(depth) + "- " + self.odf_inline(el, 0))
      }
    }
  }
  lines.join("\n")
}

///|
fn Archive::odf_table(
  self : Archive,
  el : @xml.Element,
  preserve_empty~ : Bool,
) -> Unit raise ConvertError {
  let rows = []
  let positions = Map([])
  let merges = []
  let mut width = 0
  let mut physical = 0
  for row in el.all("table-row") {
    let row_count = attr_int(row.get_attr("table:number-rows-repeated"), 1).max(
      1,
    )
    let number = physical + 1
    guard row_count <= 0x3fffffff - physical else {
      raise Limit("OpenDocument row index")
    }
    physical += row_count
    if attr(row, "table:visibility") is ("collapse" | "filter") {
      continue
    }
    let values = []
    let mut offset = 0
    for cell in row.elements() {
      if !(cell.local_name() is ("table-cell" | "covered-table-cell")) {
        continue
      }
      let repeat = attr_int(cell.get_attr("table:number-columns-repeated"), 1).max(
        1,
      )
      let parts = []
      let notes = []
      for item in cell.elements() {
        match item.local_name() {
          "p" | "h" | "frame" | "list" => parts.push(self.odf_inline(item, 0))
          "annotation" => {
            let note = item.all("p").map(p => p.text()).join("\n").trim()
            if !note.is_empty() {
              notes.push(note.to_owned())
            }
          }
          _ => ()
        }
      }
      let mut value = parts.join("\n")
      if value.trim().is_empty() {
        for
          key in [
            "office:string-value", "office:date-value", "office:time-value", "office:boolean-value",
            "office:value", "table:formula",
          ] {
          if cell.get_attr(key) is Some(v) {
            value = v
            break
          }
        }
      }
      if !notes.is_empty() {
        if !value.is_empty() {
          value += "\n"
        }
        value += "Note: " + notes.join("\n")
      }
      // Spreadsheets often end in thousands of empty, styled cells. Delay
      // materializing them until a non-empty value actually needs the gap.
      if preserve_empty || !value.trim().is_empty() {
        guard repeat <= MAX_COLS - offset else {
          raise Limit("OpenDocument columns")
        }
        width = width.max(offset + repeat)
        check_shape(rows.length() + 1, width)
        let cols = attr_int(cell.get_attr("table:number-columns-spanned"), 1)
        let height = attr_int(cell.get_attr("table:number-rows-spanned"), 1)
        if (cols > 1 || height > 1) &&
          cols > 0 &&
          height > 0 &&
          cols <= MAX_COLS - offset &&
          height <= MAX_ROWSPAN {
          merges.push(CellRange::{
            top: number,
            left: offset,
            bottom: number + height - 1,
            right: offset + cols - 1,
          })
        }
        while values.length() < offset {
          values.push("")
        }
        for _ in 0..<repeat {
          values.push(value)
        }
      }
      offset = (offset + repeat.min(MAX_COLS)).min(MAX_COLS)
    }
    if values.is_empty() {
      continue
    }
    // A single populated ODS row can fill the entire worksheet. Express
    // large runs explicitly without expanding a million identical rows.
    if row_count > 1024 {
      values[0] += " *(row repeated \{row_count} times)*"
      positions[number] = rows.length()
      rows.push(values)
      continue
    }
    check_shape(rows.length() + row_count, width)
    for index in 0..<row_count {
      positions[number + index] = rows.length()
      rows.push(values)
    }
  }
  self.out.spreadsheet(rows, positions, merges)
}
