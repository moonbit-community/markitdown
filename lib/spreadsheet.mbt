///|
/// Excel's last worksheet row (XFD is the last column).
const XLSX_MAX_ROWS = 1048576

///|
/// Upper bounds on HTML table cell spans in the HTML standard.
const MAX_ROWSPAN = 65534

///|
const MAX_COLSPAN = 1000

///|
/// Inclusive row and column coordinates. Rows use the source's numbering
/// (starting at one), columns are zero-based offsets into the rendered row.
priv struct CellRange {
  top : Int32
  left : Int32
  bottom : Int32
  right : Int32
}

///|
fn cell_address(s : StringView) -> (Int32, Int32)? raise ConvertError {
  let col = column_index(s.to_owned(), -1)
  let digits = s.trim_start(
    chars="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz",
  )
  let row = @string.parse_int(digits) catch { _ => return None }
  guard col >= 0 && row > 0 && row <= XLSX_MAX_ROWS else { return None }
  Some((row, col))
}

///|
fn cell_range(s : StringView) -> CellRange? raise ConvertError {
  let (start, end) = s.split_once(":").unwrap_or((s, s))
  guard cell_address(start) is Some((top, left)) &&
    cell_address(end) is Some((bottom, right)) &&
    top <= bottom &&
    left <= right else {
    return None
  }
  Some({ top, left, bottom, right, })
}

///|
/// Markdown tables cannot express spans. Keep ordinary tables on the fast
/// Markdown path, and use an HTML table for non-empty merged cells. Skip
/// blank physical rows except when they carry a rowspan.
fn Writer::spreadsheet(
  self : Writer,
  rows : Array[Array[String]],
  positions : Map[Int32, Int32],
  merges : Array[CellRange],
) -> Unit raise ConvertError {
  if merges.is_empty() || rows.length() != positions.length() {
    return self.table(rows)
  }
  let active = Map([])
  let mut width = 0
  let mut height = rows.length()
  for row in rows {
    width = width.max(row.length())
    // Keep generated Markdown links and images functional.
    if row.any(value => value.contains("](")) {
      return self.table(rows)
    }
  }
  for range in merges {
    let { top, left, bottom, right, } = range
    guard positions.get(top) is Some(i) &&
      rows[i].get(left) is Some(value) &&
      !value.is_empty() else {
      continue
    }
    width = width.max(right + 1)
    // Formatting alone may cover a full sheet. Never inflate an unbounded
    // range, or hide actual data underneath a malformed merge.
    if right - left >= MAX_COLSPAN ||
      bottom - top >= MAX_ROWSPAN ||
      height > MAX_CELLS / width - (bottom - top) {
      return self.table(rows)
    }
    height += bottom - top
    for r in top..<=bottom {
      guard positions.get(r) is Some(j) else { continue }
      for c in left..<=right {
        if (r != top || c != left) &&
          rows[j].get(c) is Some(other) &&
          !other.is_empty() {
          return self.table(rows)
        }
      }
    }
    active[(top, left)] = range
  }
  if active.is_empty() {
    return self.table(rows)
  }
  let numbers = positions.keys().to_array()
  for j in 1..<numbers.length() {
    if numbers[j] <= numbers[j - 1] {
      return self.table(rows)
    }
  }
  let covered = FixedArray::make(width, 0)
  let mut i = 0
  let mut r = numbers[0]
  let mut bottom = r
  self.block("<table>")
  while i < numbers.length() || r <= bottom {
    if r > bottom {
      r = numbers[i]
    }
    let tag = if i == 0 { "th" } else { "td" }
    let values = if numbers.get(i) == Some(r) {
      i += 1
      rows[i - 1]
    } else {
      []
    }
    self.append("\n<tr>")
    for c in 0..<width {
      if covered[c] >= r {
        continue
      }
      self.append("<" + tag)
      if active.get((r, c)) is Some(m) {
        if m.bottom > r {
          self.append(" rowspan=\"\{m.bottom-r+1}\"")
        }
        if m.right > c {
          self.append(" colspan=\"\{m.right-c+1}\"")
        }
        bottom = bottom.max(m.bottom)
        for col in c..<=m.right {
          covered[col] = m.bottom
        }
      }
      self.append(">")
      if values.get(c) is Some(value) {
        self.append(@entities.encode(value).replace_all(old="\n", new="<br>"))
      }
      self.append("</" + tag + ">")
    }
    self.append("</tr>")
    r += 1
  }
  self.append("\n</table>")
}
