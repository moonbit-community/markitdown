///|
fn render_xls(out : Writer, data : Bytes) -> Unit raise ConvertError {
  let wb = @xls.parse(data) catch { e => raise Invalid("XLS: \{e.message()}") }
  for sheet in wb.sheets {
    let start = out.length
    out.block(heading(2, sheet.name()))
    check_shape(sheet.rows(), sheet.cols())
    let rows : Array[Array[String]] = []
    for i in 0..<sheet.rows() {
      let row = []
      for j in 0..<sheet.cols() {
        let value = match sheet.cell(i, j) {
          Empty => ""
          Number(n) => n.to_string()
          Date(d) => d.to_text()
          Text(s) => s
          Bool(b) => if b { "TRUE" } else { "FALSE" }
          Error(code) => @xls.Cell::error_text(code)
        }
        if value != "" {
          while row.length() < j {
            row.push("")
          }
          row.push(value)
        }
      }
      if !row.is_empty() {
        rows.push(row)
      }
    }
    out.table(rows)
    out.mark(start, sheet.name())
  }
}

///|
priv enum NumberStyle {
  General
  Percent
  Date
  Time
  DateTime
}

///|
fn number_style(id : Int32, code : String) -> NumberStyle {
  match id {
    9 | 10 => return Percent
    14..<=17 | 27..<=36 | 50..<=58 => return Date
    18..<=21 | 45..<=47 => return Time
    22 => return DateTime
    _ => ()
  }
  let lower = code.to_lower()
  let date = lower.contains("yy") || lower.contains("dd")
  let time = lower.contains("h:") || lower.contains("ss")
  if date && time {
    DateTime
  } else if date {
    Date
  } else if time {
    Time
  } else if lower.contains("%") {
    Percent
  } else {
    General
  }
}

///|
fn number_styles(part : Part) -> Array[NumberStyle] raise ConvertError {
  let custom = Map([])
  guard part.related("styles") is Some(styles) else { return [] }
  for fmt in styles.all("numFmt") {
    custom[attr_int(fmt.get_attr("numFmtId"), -1)] = attr(fmt, "formatCode")
  }
  guard styles.find("cellXfs") is Some(xfs) else { return [] }
  xfs
  .all("xf")
  .map(xf => {
    let id = attr_int(xf.get_attr("numFmtId"), 0)
    number_style(id, custom.get(id).unwrap_or(""))
  })
}

///|
fn two(n : Int32) -> String {
  if n < 10 {
    "0\{n}"
  } else {
    n.to_string()
  }
}

///|
fn display_number(value : String, style : NumberStyle, mac : Bool) -> String {
  if style is General {
    return value
  }
  let n = @string.parse_double(value) catch { _ => return value }
  if !n.is_finite() {
    return value
  }
  if style is Percent {
    return (n * 100.0).to_string() + "%"
  }
  guard n >= 0.0 && n <= 2958465.0 else { return value }
  let seconds = (n * 86400.0).round().to_int64()
  let clock = (seconds % 86400L).to_int()
  let time = two(clock / 3600) +
    ":" +
    two(clock / 60 % 60) +
    ":" +
    two(clock % 60)
  if style is Time {
    return time
  }
  let serial = seconds / 86400L
  // Excel deliberately includes 1900-02-29 for Lotus compatibility.
  let date = if !mac && serial == 60L {
    "1900-02-29"
  } else {
    let epoch = if mac {
      24107L
    } else if serial < 60L {
      25568L
    } else {
      25569L
    }
    (@time.PlainDate::from_unix_day(serial - epoch) catch { _ => return value }).to_string()
  }
  if style is DateTime {
    date + " " + time
  } else {
    date
  }
}

///|
priv struct Workbook {
  shared : Array[String]
  styles : Array[NumberStyle]
  mac : Bool
}

///|
fn Workbook::cell(
  self : Workbook,
  el : @xml.Element,
) -> String raise ConvertError {
  let kind = attr(el, "t")
  if kind == "inlineStr" {
    return field(el, "is")
  }
  let value = field(el, "v")
  if value.is_empty() {
    let formula = field(el, "f")
    return if formula == "" { "" } else { "=" + formula }
  }
  match kind {
    "s" => {
      let index = @string.parse_int(value) catch {
        _ => raise Invalid("bad shared string index")
      }
      guard self.shared.get(index) is Some(s) else {
        raise Invalid("missing shared string: " + value)
      }
      s
    }
    "b" => if enabled(value) { "TRUE" } else { "FALSE" }
    "n" | "" => {
      let id = attr_int(el.get_attr("s"), 0)
      display_number(value, self.styles.get(id).unwrap_or(General), self.mac)
    }
    _ => value
  }
}

///|
fn column_index(
  reference : String,
  fallback : Int32,
) -> Int32 raise ConvertError {
  let mut n = 0
  for char in reference {
    if !char.is_ascii_alphabetic() {
      break
    }
    n = n * 26 + char.to_ascii_uppercase().to_int() - 64
    if n > MAX_COLS {
      raise Limit("spreadsheet column")
    }
  }
  if n == 0 {
    fallback
  } else {
    n - 1
  }
}

///|
priv struct SheetRows {
  wb : Workbook
  rows : Array[Array[String]]
  positions : Map[Int32, Int32]
  mut width : Int32
}

///|
fn SheetRows::collect(
  self : SheetRows,
  data : @xml.Element,
) -> Unit raise ConvertError {
  for row in data.elements() {
    guard row.local_name() == "row" else { continue }
    let values = []
    let mut next = 0
    for cell in row.elements() {
      if cell.local_name() != "c" {
        continue
      }
      let reference = attr(cell, "r")
      let col = column_index(reference, next)
      next = col + 1
      let value = self.wb.cell(cell)
      if value.is_empty() {
        continue
      }
      self.width = self.width.max(next)
      check_shape(self.rows.length() + 1, self.width)
      while values.length() <= col {
        values.push("")
      }
      values[col] = value
    }
    if !values.is_empty() {
      let number = attr_int(row.get_attr("r"), self.rows.length() + 1)
      self.positions[number] = self.rows.length()
      self.rows.push(values)
    }
  }
}

///|
/// SpreadsheetML stores hyperlinks after the cell data. Use the original
/// row numbers to apply them after dropping empty rows.
fn SheetRows::render(self : SheetRows, part : Part) -> Unit raise ConvertError {
  let out = part.book.out
  for info in part.root.all("hyperlink") {
    let key = attr(info, "ref")
    let address = key.before(":").unwrap_or(key)
    let col = column_index(address.to_owned(), 0)
    let row = @string.parse_int(
      address.trim_start(
        chars="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz",
      ),
    ) catch {
      _ => continue
    }
    if self.positions.get(row) is Some(i) &&
      self.rows[i].get(col) is Some(value) {
      self.rows[i][col] = part.hyperlink(value, info)
    }
  }
  out.table(self.rows)
  if part.related("comments") is Some(comments) {
    for comment in comments.all("comment") {
      out.block(quoted(attr(comment, "ref") + ": " + field(comment, "text")))
    }
  }
  for drawing in part.root.all("drawing") {
    if part.rels.get(rid(drawing)) is Some(rel) &&
      !rel.external &&
      rel.role == "drawing" {
      let shape = part.book.part(rel.target)
      for image in shape.root.all("pic") {
        out.block(shape.image(image))
      }
    }
  }
}

///|
/// Locate the end of the sheetData start tag and the matching row QName.
/// The XML parser still validates the envelope and every group of rows.
fn sheet_body(data : BytesView) -> (Int32, Bytes)? {
  let start = if data.find(b"<sheetData") is Some(n) {
    n + 1
  } else if data.find(b":sheetData") is Some(n) {
    n + 1
  } else {
    return None
  }
  guard data[:start].rev_find(b"<") is Some(tag) &&
    data[start:].find(b">") is Some(end) else {
    return None
  }
  let prefix = data[tag + 1:start].to_owned()
  Some((start + end + 1, b"</" + prefix + b"row>"))
}

///|
/// Inflate wide worksheets in blocks, carrying only an incomplete row.
/// Parse fragments with the same XML library used for small worksheets.
/// The final pass sees the original envelope, links and drawing references.
fn Workbook::sheet(
  self : Workbook,
  book : Archive,
  path : String,
) -> Unit raise ConvertError {
  let rows : SheetRows = { wb: self, rows: [], positions: Map([]), width: 0, }
  let mut header = b""
  let mut pending = b""
  let mut end_row = b""
  book.visit(path, block_size=512 * 1024, (chunk, last) => {
    let data = if pending.is_empty() { chunk } else { pending + chunk }
    if last {
      let body = if header.is_empty() { data } else { header + data }
      let root = parse_xml(decode(body, None), path)
      guard child(root, "sheetData") is Some(table) else {
        raise Invalid("missing sheet data")
      }
      rows.collect(table)
      rows.render({ book, path, root, rels: relationships(book, path), })
      return
    }
    guard data.length() <= 16 * 1024 * 1024 else {
      raise Limit("worksheet row or metadata")
    }
    if header.is_empty() {
      guard sheet_body(data) is Some((start, end_tag)) else {
        pending = data
        return
      }
      header = data[:start].to_owned()
      end_row = end_tag
      pending = data[start:].to_owned()
    } else {
      pending = data
    }
    if pending[:].rev_find(end_row) is Some(offset) {
      let end = offset + end_row.length()
      let batch = @utf8.decode(pending[:end]) catch {
        _ => raise Invalid("worksheet encoding")
      }
      let xml = @xml.parse("<rows>" + batch + "</rows>")
      // A closing-tag literal in a comment or CDATA can straddle blocks.
      // Keep the bytes until a complete fragment validates.
      if xml.is_well_formed() && xml.root() is Some(root) {
        rows.collect(root)
        pending = pending[end:].to_owned()
      }
    }
  })
}

///|
fn render_xlsx(part : Part) -> Unit raise ConvertError {
  let out = part.book.out
  let shared = match part.related("sharedStrings") {
    Some(strings) => strings.all("si").map(item => item.text())
    None => []
  }
  let mac = part.root.find("workbookPr") is Some(props) &&
    enabled(attr(props, "date1904"))
  let wb = Workbook::{ shared, styles: number_styles(part), mac, }
  let sheets = part.root.all("sheet")
  guard !sheets.is_empty() else { raise Invalid("workbook has no sheets") }
  for i, sheet in sheets {
    if attr(sheet, "state") is ("hidden" | "veryHidden") {
      continue
    }
    let start = out.length
    let name = sheet.get_attr("name").unwrap_or("Sheet\{i+1}")
    guard part.rels.get(rid(sheet)) is Some(rel) && !rel.external else {
      raise Invalid("missing worksheet relationship: " + name)
    }
    if rel.role != "worksheet" {
      out.warn("Skipped non-worksheet: " + name)
      continue
    }
    out.block(heading(2, name))
    wb.sheet(part.book, rel.target)
    out.mark(start, name)
  }
}
