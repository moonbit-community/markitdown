///|
fn chart_points(data : @xml.Element, mac : Bool) -> Map[Int32, String] {
  let points = Map([])
  let format = data.find("formatCode").map(el => el.text()).unwrap_or("")
  let style = number_style(0, format)
  for i, point in data.all("pt") {
    points[attr_int(point.get_attr("idx"), i)] = display_number(
      field(point, "v"),
      style,
      mac,
    )
  }
  points
}

///|
/// In a multi-level cache the first level contains the leaves. Each parent
/// label covers consecutive leaves up to the next label at that level.
fn chart_categories(
  data : @xml.Element,
  mac : Bool,
) -> Map[Int32, String] raise ConvertError {
  let levels = data.all("lvl")
  guard levels.get(0) is Some(leaf) else { return chart_points(data, mac) }
  let labels = chart_points(leaf, mac)
  let keys = labels.keys().to_array()
  keys.sort()
  check_shape(keys.length(), levels.length())
  for level in levels[1:] {
    let parents = chart_points(level, mac)
    let mut parent = ""
    for k in keys {
      if parents.get(k) is Some(name) {
        parent = name
      }
      if !parent.is_empty() {
        labels[k] = parent + " / " + labels[k]
      }
    }
  }
  labels
}

///|
/// Office charts carry a display cache even when the workbook is absent.
/// Align series by point index, not by a potentially sparse array position.
fn Part::chart(self : Part, element : @xml.Element) -> Unit raise ConvertError {
  let out = self.book.out
  guard self.rels.get(rid(element)) is Some(rel) &&
    !rel.external &&
    rel.role == "chart" &&
    self.book.optional_xml(rel.target) is Some(chart) else {
    out.warn("Missing chart in " + self.path)
    return
  }
  let mac = child(chart, "date1904") is Some(date) && enabled(attr(date, "val"))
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
    if s.elements().iter().find_first(e => e.local_name() is ("cat" | "xVal"))
      is Some(cats) {
      for k, label in chart_categories(cats, mac) {
        labels[k] = label
        keys[k] = ()
      }
    }
    let values = match
      s.elements().iter().find_first(e => e.local_name() is ("val" | "yVal")) {
      Some(group) => chart_points(group, mac)
      None => Map([])
    }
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
  } else {
    out.warn("Chart has no cached data in " + self.path)
  }
}
