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
  Digits(Int32)
  Elapsed(Int32)
  Date
  Time
  DateTime
}

///|
fn number_style(id : Int32, code : String) -> NumberStyle {
  match id {
    9 | 10 => return Percent
    14..<=17 | 27..<=36 | 50..<=58 => return Date
    18..<=21 | 45 | 47 => return Time
    46 => return Elapsed(3600)
    22 => return DateTime
    _ => ()
  }
  let lower = code.to_lower()
  if lower.length() > 1 &&
    lower.length() <= 255 &&
    lower.trim(chars="0").is_empty() {
    return Digits(lower.length())
  }
  for (unit, divisor) in [("h", 3600), ("m", 60), ("s", 1)] {
    if lower.contains("[" + unit + "]") ||
      lower.contains("[" + unit + unit + "]") {
      return Elapsed(divisor)
    }
  }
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
    // Move the decimal point before binary conversion (0.29 * 100 rounds down).
    let scaled = match value.to_lower().find("e") {
      Some(i) => {
        let power = @string.parse_int(value[i + 1:]) catch { _ => return value }
        "\{value[:i]}e\{power+2}"
      }
      None => value + "e2"
    }
    let percent = @string.parse_double(scaled) catch { _ => return value }
    return if percent.is_finite() { percent.to_string() + "%" } else { value }
  }
  if style is Digits(width) {
    let raw = value.trim_start(chars="-")
    if raw.iter().all(c => c is ('0'..<='9')) {
      return value[:value.length() - raw.length()].to_owned() +
        "0".repeat((width - raw.length()).max(0)) +
        raw.to_owned()
    }
    return value
  }
  guard n >= 0.0 && n <= 2958465.0 else { return value }
  let seconds = (n * 86400.0).round().to_int64()
  if style is Elapsed(divisor) {
    let total = (seconds / divisor.to_int64()).to_string()
    let count = if total.length() == 1 { "0" + total } else { total }
    let rest = (seconds % 3600L).to_int()
    return match divisor {
      3600 => count + ":" + two(rest / 60) + ":" + two(rest % 60)
      60 => count + ":" + two(rest % 60)
      _ => count
    }
  }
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
  numbers : Map[String, String]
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
      let style = self.styles.get(id).unwrap_or(General)
      // Large statistical sheets repeat millions of short numeric strings.
      // Reuse their exact spelling, including trailing zeroes.
      if style is General && value.length() <= 8 {
        if self.numbers.length() < 16384 {
          self.numbers.get_or_init(value, () => value)
        } else {
          self.numbers.get(value).unwrap_or(value)
        }
      } else {
        display_number(value, style, self.mac)
      }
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
  hidden_rows : Set[Int32]
  mut width : Int32
  mut number : Int32
}

///|
fn SheetRows::collect(
  self : SheetRows,
  data : @xml.Element,
) -> Unit raise ConvertError {
  for row in data.elements() {
    guard row.local_name() == "row" else { continue }
    self.number = attr_int(row.get_attr("r"), self.number + 1)
    guard self.number > 0 && self.number <= XLSX_MAX_ROWS else {
      raise Limit("worksheet row")
    }
    if enabled(attr(row, "hidden")) {
      self.hidden_rows.insert(self.number)
      continue
    }
    let cells = row.elements()
    let values = Array(capacity=cells.length())
    let mut next = 0
    for cell in cells {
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
      self.positions[self.number] = self.rows.length()
      self.rows.push(values)
    }
  }
}

///|
/// The final XML envelope contains the column definitions and hyperlinks.
/// Leave blank cells in hidden columns so links, comments and merges
/// still refer to their original coordinates.
fn SheetRows::render(self : SheetRows, part : Part) -> Unit raise ConvertError {
  let out = part.book.out
  let hidden = Set([])
  let mut left = MAX_CELLS
  for col in part.root.all("col") {
    guard enabled(attr(col, "hidden")) else { continue }
    let first = attr_int(col.get_attr("min"), 0)
    let last = attr_int(col.get_attr("max"), 0)
    guard first >= 1 && first <= last && last <= MAX_COLS else {
      raise Invalid("hidden column range")
    }
    left -= last - first + 1
    guard left >= 0 else { raise Limit("worksheet column ranges") }
    for i in (first - 1)..<last {
      hidden.insert(i)
    }
  }
  if !hidden.is_empty() {
    for row in self.rows {
      for i in 0..<row.length() {
        if hidden.contains(i) {
          row[i] = ""
        }
      }
      while row.last() == Some("") {
        ignore(row.pop())
      }
    }
  }
  for info in part.root.all("hyperlink") {
    guard cell_range(attr(info, "ref")) is Some(area) else { continue }
    for r in area.top..<=area.bottom {
      left -= 1
      guard left >= 0 else { raise Limit("worksheet hyperlinks") }
      guard self.positions.get(r) is Some(i) else { continue }
      let row = self.rows[i]
      for c in area.left..<(area.right + 1).min(row.length()) {
        left -= 1
        guard left >= 0 else { raise Limit("worksheet hyperlinks") }
        if !row[c].is_empty() {
          row[c] = part.hyperlink(row[c], info)
        }
      }
    }
  }
  let merges = part.root
    .all("mergeCell")
    .filter_map(el => cell_range(attr(el, "ref")))
  out.spreadsheet(self.rows, self.positions, merges)
  for item in part.root.all("tablePart") {
    if part.rels.get(rid(item)) is Some(rel) &&
      !rel.external &&
      rel.role == "table" &&
      part.book.optional_xml(rel.target) is Some(tbl) {
      let name = tbl.get_attr("displayName").unwrap_or(attr(tbl, "name"))
      if !name.is_empty() {
        out.block("**" + name + "** (" + attr(tbl, "ref") + ")")
      }
    }
  }
  if part.related("comments") is Some(comments) {
    let authors = comments.all("author").map(item => item.text())
    let lines = []
    for comment in comments.all("comment") {
      let address = attr(comment, "ref")
      if cell_address(address) is Some((r, c)) &&
        (self.hidden_rows.contains(r) || hidden.contains(c)) {
        continue
      }
      let author = authors
        .get(attr_int(comment.get_attr("authorId"), -1))
        .unwrap_or("")
      let value = compact(field(comment, "text"))
      if value.is_empty() {
        continue
      }
      let label = if author.is_empty() { "" } else { " (" + author + ")" }
      let body = if author.is_empty() {
        value[:]
      } else {
        value.strip_prefix(author + ":").unwrap_or(value).trim_start()
      }
      lines.push("- " + address + label + ": " + body.to_owned())
    }
    if !lines.is_empty() {
      out.block("### Comments")
      out.block(lines.join("\n"))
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
      for chart in shape.root.all("chart") {
        shape.chart(chart)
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
  let rows : SheetRows = {
    wb: self,
    rows: [],
    positions: Map([]),
    hidden_rows: Set([]),
    width: 0,
    number: 0,
  }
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
  let wb = Workbook::{
    shared,
    numbers: Map([]),
    styles: number_styles(part),
    mac,
  }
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
