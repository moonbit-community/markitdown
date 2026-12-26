///|
/// Bound rectangular expansion even for sparse spreadsheets and jagged CSV.
const MAX_CELLS = 16000000

///|
const MAX_COLS = 16384

///|
fn check_shape(rows : Int32, cols : Int32) -> Unit raise ConvertError {
  if cols > MAX_COLS || rows > MAX_CELLS / cols.max(1) {
    raise Limit("table dimensions (\{rows} × \{cols})")
  }
}

///|
fn table_cell(text : String) -> String {
  if !text.contains_any(chars="|\r\n") {
    return text
  }
  text
  .replace_all(old="|", new="\\|")
  .replace_all(old="\r\n", new="\n")
  .replace_all(old="\r", new="\n")
  .replace_all(old="\n", new="<br>")
}

///|
fn table(
  rows : Array[Array[String]],
  limit : Int32,
) -> String raise ConvertError {
  let buf = StringBuilder()
  ignore(write_table(buf, rows, limit))
  buf.to_string()
}

///|
fn write_table(
  out : StringBuilder,
  rows : Array[Array[String]],
  limit : Int32,
) -> Int32 raise ConvertError {
  let mut width = 0
  for row in rows {
    width = width.max(row.length())
  }
  if width == 0 {
    return 0
  }
  check_shape(rows.length(), width)
  let mut left = limit - (width * 3 + 2) * rows.length() - (width * 6 + 1)
  guard left >= 0 else { raise Limit("table output") }
  for i, row in rows {
    if i > 0 {
      out.write_char('\n')
    }
    out.write_char('|')
    for col in 0..<width {
      out.write_char(' ')
      if col < row.length() {
        let cell = table_cell(row[col])
        guard cell.length() <= left else { raise Limit("table output") }
        left -= cell.length()
        out.write_string(cell)
      }
      out.write_string(" |")
    }
    if i == 0 {
      out.write_string("\n|")
      out.write_string(" --- |".repeat(width))
    }
  }
  limit - left
}

///|
fn Writer::table(
  self : Writer,
  rows : Array[Array[String]],
) -> Unit raise ConvertError {
  if rows.all(row => row.is_empty()) {
    return
  }
  if self.length > 0 {
    self.append("\n\n")
  }
  self.length += write_table(
    self.buf,
    rows,
    self.options.max_output_chars - self.length,
  )
}

///|
/// Only infer a table when the whole input has consistent columns. Prefer
/// plain text for prose with commas followed by spaces in the first line.
fn detect_table(text : String) -> (String, Array[Array[String]])? {
  guard text[:8192].split_once("\n") is Some((first, rest)) else { return None }
  let (kind, delimiter) = if first.contains_char('\t') {
    ("tsv", '\t')
  } else if first.contains_char(',') && !first.contains(", ") {
    ("csv", ',')
  } else {
    return None
  }
  guard rest.contains_char(delimiter) else { return None }
  let rows = @csv.decode(text, delimiter~) catch { _ => return None }
  guard rows.length() > 1 && rows[0].length() > 1 else { return None }
  Some((kind, rows))
}

///|
fn render_delimited(
  out : Writer,
  text : String,
  format : String,
) -> Unit raise ConvertError {
  let delimiter = if format == "tsv" { '\t' } else { ',' }
  let rows = @csv.decode(text, delimiter~, fields_per_record=Variable) catch {
    e => raise Invalid("\{format}: \{e}")
  }
  out.table(rows)
}
