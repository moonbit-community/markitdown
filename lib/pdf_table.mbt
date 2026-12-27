///|
priv struct PdfRule {
  horizontal : Bool
  pos : Double
  low : Double
  high : Double
}

///|
fn PageText::rule(
  self : PageText,
  m : @geometry.TransformMatrix,
  x : Double,
  y : Double,
  u : Double,
  v : Double,
) -> Unit {
  if self.rules.length() >= 8192 {
    return
  }
  let x0 = m.a * x + m.c * y + m.e
  let x1 = m.a * u + m.c * v + m.e
  let y0 = m.b * x + m.d * y + m.f
  let y1 = m.b * u + m.d * v + m.f
  if (y0 - y1).abs() <= 2 && (x0 - x1).abs() >= 8 {
    self.rules.push({
      horizontal: true,
      pos: (y0 + y1) / 2,
      low: x0.min(x1),
      high: x0.max(x1),
    })
  } else if (x0 - x1).abs() <= 2 && (y0 - y1).abs() >= 8 {
    self.rules.push({
      horizontal: false,
      pos: (x0 + x1) / 2,
      low: y0.min(y1),
      high: y0.max(y1),
    })
  }
}

///|
fn stops(points : Array[Double], tolerance : Double) -> Array[Double] {
  points.sort()
  let result = []
  for value in points {
    if result.last() is Some(prev) && value - prev <= tolerance {
      continue
    }
    result.push(value)
  }
  result
}

///|
/// The interval containing a glyph center. Points outside the outer rules
/// belong to surrounding prose.
fn interval(points : Array[Double], x : Double) -> Int32 {
  if x < points[0] || x >= points[points.length() - 1] {
    return -1
  }
  let mut low = 0
  let mut high = points.length() - 1
  while high - low > 1 {
    let m = (low + high) / 2
    if x < points[m] {
      high = m
    } else {
      low = m
    }
  }
  low
}

///|
/// Join adjacent vertical strokes into bands. Row and column boundaries can
/// be drawn as continuous rules or separate strokes for each individual cell.
fn PageText::tables(self : PageText) -> Array[PdfLine] raise ConvertError {
  let result = []
  let vertical = self.rules.filter(r => !r.horizontal)
  vertical.sort_by_key(r => r.low)
  let mut start = 0
  let mut remaining = PDF_PAGE_BUDGET
  while start < vertical.length() {
    let lo = vertical[start].low
    let mut hi = vertical[start].high
    let mut end = start + 1
    while end < vertical.length() && vertical[end].low <= hi + 6 {
      hi = hi.max(vertical[end].high)
      end += 1
    }
    let band = vertical[start:end]
    start = end
    if band.length() < 2 || hi - lo < 18 {
      continue
    }
    let xs = []
    let ys = []
    for rule in band {
      xs.push(rule.pos)
      ys.push(rule.low)
      ys.push(rule.high)
    }
    let mut left = xs[0]
    let mut right = left
    for x in xs {
      left = left.min(x)
      right = right.max(x)
    }
    if right - left < 20 {
      continue
    }
    remaining -= self.rules.length()
    if remaining < 0 {
      break
    }
    for rule in self.rules {
      if rule.horizontal &&
        rule.pos >= lo - 2 &&
        rule.pos <= hi + 6 &&
        rule.high >= left - 2 &&
        rule.low <= right + 2 {
        if (rule.high - left).abs() < 3 {
          xs.push(rule.low)
        }
        if (rule.low - right).abs() < 3 {
          xs.push(rule.high)
        }
        if rule.low <= left + 3 && rule.high >= right - 3 {
          ys.push(rule.pos)
        }
      }
    }
    let x = stops(xs, 2.5)
    let y = stops(ys, 6)
    let width = x.length() - 1
    let height = y.length() - 1
    if width < 2 || width > 64 || height < 2 || width * height > 32768 {
      continue
    }
    remaining -= self.glyphs.length()
    if remaining < 0 {
      break
    }
    let bins = Array::makei(width * height, _ => [])
    fn cell(g : Glyph) -> Int32 {
      let row = interval(y, g.y + g.em * 0.28)
      if row < 0 {
        return -1
      }
      let col = interval(x, (g.x + g.end) / 2)
      if col < 0 {
        return -1
      }
      (height - 1 - row) * width + col
    }
    let mut occupied = 0
    let mut crossing = 0
    for g in self.glyphs {
      let index = cell(g)
      if index >= 0 {
        let col = index % width
        if g.text != " " && (g.x < x[col] - 1 || g.end > x[col + 1] + 1) {
          crossing += 1
        }
        if bins[index].is_empty() {
          occupied += 1
        }
        bins[index].push(g)
      }
    }
    // Page frames and boxes around a form can look like a grid. Reject
    // arbitrary cuts through text and nearly empty intersections.
    guard crossing < 3 &&
      occupied >= width &&
      occupied >= height &&
      occupied * 4 >= bins.length() else {
      continue
    }
    let rows = []
    for i in 0..<height {
      let row = []
      for j in 0..<width {
        let lines = arrange_lines(bins[i * width + j], lo, hi)
        row.push(lines.map(l => l.cells.join(" ")).join(" "))
      }
      rows.push(row)
    }
    let content = table(rows, 0x1fffffff)
    self.glyphs.retain(g => cell(g) < 0)
    result.push({
      x: x[0],
      y: hi,
      ruled_table: true,
      em: 0,
      margin: false,
      bold: false,
      columns: [x[0]],
      ends: [x[width]],
      cells: [content],
    })
  }
  result
}
