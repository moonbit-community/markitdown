///|
fn PdfLine::project(
  self : PdfLine,
  columns : Array[Double],
  first~ : Bool,
) -> Array[String]? {
  if self.columns.length() == columns.length() {
    for i, x in self.columns {
      if (columns[i] - x).abs() > self.em {
        return None
      }
    }
    return Some(self.cells)
  }
  guard self.columns.length() < columns.length() else { return None }
  let row = []
  for i, x in self.columns {
    while row.length() + 1 < columns.length() &&
          columns[row.length() + 1] <= x + self.em {
      row.push("")
    }
    let pos = row.length()
    guard pos < columns.length() && x >= columns[pos] - self.em else {
      return None
    }
    // A grouped heading can be centered over more than one column.
    if x > columns[pos] + self.em && !(first && pos + 1 < columns.length()) {
      return None
    }
    row.push(self.cells[i])
  }
  Some(row)
}

///|
/// Use the fullest of the heading and first two data rows as the grid.
/// Rows with missing cells must still line up with its column starts.
fn pdf_rows(
  lines : ArrayView[PdfLine],
) -> Array[Array[String]] raise ConvertError {
  fn nearby(i : Int32) -> Bool {
    let gap = lines[i - 1].y - lines[i].y
    lines[i].cells.length() >= 2 && gap > 0 && gap < 3.5 * lines[0].em
  }
  let mut columns = lines[0].columns
  let mut rows = [lines[0].cells]
  for i in 1..<lines.length().min(3) {
    guard nearby(i) else { break }
    let candidate = lines[i].columns
    guard candidate.length() > columns.length() else { continue }
    let expanded = []
    for n, part in lines[:i] {
      guard part.project(candidate, first=n == 0) is Some(row) else { break }
      expanded.push(row)
    }
    if expanded.length() == i {
      expanded.push(lines[i].cells)
      rows = expanded
      columns = candidate
    }
  }
  for i in rows.length()..<lines.length() {
    guard nearby(i) && lines[i].project(columns, first=false) is Some(row) else {
      break
    }
    check_shape(i + 1, columns.length())
    rows.push(row)
  }
  rows
}

///|
fn page_number(s : String) -> Bool {
  lexmatch s[:] {
    re"^([Pp]age +[0-9]+( +of +[0-9]+)?|[0-9]+ +of +[0-9]+|第 *[0-9]+ *[页頁]|- *[0-9]+ *-|[0-9]+ */ *[0-9]+)$" =>
      true
    _ => false
  }
}

///|
fn pdf_text(
  lines : Array[PdfLine],
  normal : Double,
  repeated : Map[String, Int32],
) -> String raise ConvertError {
  let blocks = []
  let paragraph = StringBuilder()
  fn flush() {
    if !paragraph.is_empty() {
      blocks.push(paragraph.to_string())
      paragraph.reset()
    }
  }
  let mut previous : PdfLine? = None
  let mut i = 0
  while i < lines.length() {
    let line = lines[i]
    let text = line.cells.join("  ")
    i += 1
    if line.margin &&
      (
        repeated.get(text).unwrap_or(0) >= 3 ||
        text.all(c => c.is_ascii_digit()) ||
        line.cells.all(page_number)
      ) &&
      lines.length() > 1 {
      continue
    }
    if line.cells.length() > 1 {
      let rows = pdf_rows(lines[i - 1:])
      if rows.length() >= 2 {
        i += rows.length() - 1
        flush()
        blocks.push(table(rows, 0x1fffffff))
        previous = None
        continue
      }
    }
    if line.em >= normal * 1.23 && text.length() < 180 {
      flush()
      blocks.push(heading(if line.em >= normal * 1.65 { 1 } else { 2 }, text))
      previous = None
      continue
    }
    let mut join = " "
    if previous is Some(prev) {
      let last = prev.cells[prev.cells.length() - 1]
      let dy = prev.y - line.y
      let wrapped = dy > 0.0 &&
        dy <= line.em * 1.65 &&
        (prev.x - line.x).abs() <= line.em * 1.5 &&
        prev.cells.length() == 1 &&
        line.cells.length() == 1
      if !wrapped || text.has_prefix("•") || text.has_prefix("- ") {
        flush()
      } else if last.has_suffix("-") &&
        text[0].to_int() >= 97 &&
        text[0].to_int() <= 122 {
        let part = paragraph.to_string()
        paragraph.reset()
        paragraph.write_view(part[:part.length() - 1])
        join = ""
      } else if last.has_suffix(".") ||
        last.has_suffix("。") ||
        last.has_suffix(":") ||
        last.has_suffix("!") ||
        last.has_suffix("?") ||
        last.length() < 30 {
        flush()
      } else if last[last.length() - 1].to_int() >= 0x2e80 &&
        text[0].to_int() >= 0x2e80 {
        join = ""
      }
    }
    if !paragraph.is_empty() {
      paragraph.write_string(join)
    }
    paragraph.write_string(text)
    previous = Some(line)
  }
  flush()
  blocks.join("\n\n")
}

///|
fn render_pdf(out : Writer, data : Bytes) -> Unit raise ConvertError {
  let doc = @pdf.pdf_read_document_from_bytes(data) catch {
    e => raise Invalid("PDF: \{@pdfcore.pdf_error_summary(e)}")
  }
  if doc.is_encrypted() {
    raise Unsupported("encrypted PDF")
  }
  let pages = doc.pages_of_pagetree() catch {
    e => {
      recover_pdf_objects(out, doc)
      let pages = doc.pages_of_pagetree() catch {
        _ => raise Invalid("PDF pages: \{@pdfcore.pdf_error_summary(e)}")
      }
      out.warn("Recovered PDF page tree from object streams")
      pages
    }
  }
  guard !pages.is_empty() else { raise Invalid("empty PDF page tree") }
  out.metadata["pages"] = pages.length().to_string()
  for tag in ["Title", "Author", "Subject", "Keywords", "CreationDate"] {
    let value = doc.info_utf8_string("/" + tag).trim()
    if !value.is_empty() {
      out.metadata[tag.to_lower()] = value.to_owned()
    }
  }
  let content = []
  let sizes : Map[Int32, Int32] = Map([])
  let repeated : Map[String, Int32] = Map([])
  let mut chars = 0
  for i, page in pages {
    let pictures = if out.options.images is AltText { None } else { Some([]) }
    let text = PageText::{
      glyphs: [],
      rotated: [],
      budget: 2000000,
      pictures,
      unmapped: false,
    }
    let box = doc.parse_rectangle(page.mediabox) catch {
      _ => raise Invalid("PDF page \{i+1} has no valid media box")
    }
    try {
      let state = @pdf.pdf_content_initial_operator_state(
        box.min_x,
        box.min_y,
        box.max_x,
        box.max_y,
      )
      let ops = doc.parse_content_ops_with_resources(
        page.resources,
        page.content,
      )
      text.collect(doc, state, page.resources, ops, 0)
    } catch {
      e => out.warn("PDF page \{i+1}: \{@pdfcore.pdf_error_summary(e)}")
    }
    if text.budget < 0 {
      raise Limit("PDF page complexity")
    }
    if text.unmapped {
      out.warn("PDF page \{i+1}: omitted unmapped characters")
    }
    let lines = arrange_lines(text.glyphs, box.min_y, box.max_y)
    lines.append(arrange_lines(text.rotated, box.min_x, box.max_x))
    let seen = Set([])
    for line in lines {
      let size = line.em.round().to_int()
      for cell in line.cells {
        chars += cell.length()
        if chars > out.options.max_output_chars {
          raise Limit("PDF text")
        }
        sizes[size] = sizes.get(size).unwrap_or(0) + cell.length()
      }
      if line.margin &&
        line.cells.length() == 1 &&
        !seen.contains(line.cells[0]) {
        let s = line.cells[0]
        repeated[s] = repeated.get(s).unwrap_or(0) + 1
        seen.insert(s)
      }
    }
    content.push((lines, pictures))
  }
  let mut normal = 12
  for size, count in sizes {
    if count > sizes.get(normal).unwrap_or(0) {
      normal = size.max(1)
    }
  }
  let scans = []
  let extras : PdfExtras = {
    forms: [],
    annotations: [],
    pages: None,
    left: out.options.max_output_chars,
  }
  for i, (lines, pictures) in content {
    let start = out.length
    let text = pdf_text(lines, normal.to_double(), repeated)
    if text.is_empty() {
      scans.push((i + 1).to_string())
    }
    out.block(text)
    extras.collect(out, doc, pages[i].rest, i + 1, text)
    if pictures is Some(images) {
      for picture in images {
        let bytes = picture.decode(out, doc) catch {
          Limit(_) as e => raise e
          e => {
            out.warn("PDF page \{i+1}: \{e}")
            continue
          }
        }
        out.block(out.image(bytes, "Page \{i+1}"))
      }
    }
    out.mark(start, "page \{i+1}")
  }
  extras.render(out, doc)
  if !scans.is_empty() {
    out.metadata["pages_without_text"] = scans.join(",")
    out.warn(scan_warning(scans.length()))
  }
}
