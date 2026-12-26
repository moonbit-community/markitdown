///|
priv struct Glyph {
  origin : Double
  x : Double
  y : Double
  end : Double
  em : Double
  text : String
}

///|
priv struct PageText {
  glyphs : Array[Glyph]
  rotated : Array[Glyph]
  pictures : Array[PdfPicture]?
  mut budget : Int32
  mut unmapped : Bool
}

///|
priv enum FontFallback {
  Default
  GBK
  Japan1
  CidTable(Array[Int32])
  Korea1
}

///|
priv struct PdfFontCache {
  fallback : FontFallback
  characters : Map[Int32, String]
}

///|
/// Return the decoded text, physical advance and next position. Each
/// placement normally represents one character code. A GBK pair takes two.
fn PdfFontCache::read(
  self : PdfFontCache,
  state : @pdf.PdfContentOperatorState,
  glyphs : Array[@pdf.PdfContentTextGlyphPlacement],
  i : Int32,
) -> (String, Double, Int32) raise @pdfcore.PdfError {
  let glyph = glyphs[i]
  let code = glyph.charcode
  let next = i + 1
  if self.fallback is GBK &&
    code >= 0x81 &&
    code <= 0xfe &&
    glyphs.get(next) is Some(second) &&
    second.charcode >= 0x40 &&
    second.charcode <= 0xfe &&
    second.charcode != 0x7f {
    let key = code * 256 + second.charcode
    if !self.characters.contains(key) &&
      @encoding.Gbk.decode(
        Bytes::from_array([code.to_byte(), second.charcode.to_byte()]),
      )
      is Ok(value) {
      self.characters[key] = value
    }
    if self.characters.get(key) is Some(text) {
      // Some generators pad a two-byte character with a trailing space.
      let skip = next + 2 == glyphs.length() && glyphs[next + 1].charcode == 32
      return (
        text,
        glyph.advance_x + second.advance_x,
        if skip {
          next + 2
        } else {
          next + 1
        },
      )
    }
  }
  let text = if self.characters.get(code) is Some(s) {
    s
  } else {
    let text = if self.fallback.lookup(code) is Some(value) {
      pdf_glyph_text(value)
    } else {
      let entry = state.content_text_glyph_entry(
        state.text_state.current_font,
        glyph,
      )
      match entry.object {
        PdfContentGlyphObject(_, _, raw) => pdf_glyph_text(raw)
        _ => ""
      }
    }
    self.characters[code] = text
    text
  }
  (text, glyph.advance_x, next)
}

///|
fn font_fallback(font : @pdf.PdfFont) -> FontFallback {
  match font {
    PdfFontCIDKeyed(cid) if (font.is_identity_h() || font.is_identity_v()) &&
      cid.composite.cid_fontdescriptor.tounicode is None => {
      let info = cid.composite.cid_system_info
      if info.registry != b"Adobe" {
        return Default
      }
      match info.ordering {
        b"Japan1" => Japan1
        b"GB1" => CidTable(@cmapdata.pdf_text_gb1_unicode_table)
        b"CNS1" => CidTable(@cmapdata.pdf_text_cns1_unicode_table)
        b"Korea1" => Korea1
        _ => Default
      }
    }
    PdfFontSimple(f) if f.encoding is PdfWinAnsiEncoding &&
      f.fontdescriptor is Some({ tounicode: None, fontfile: None, .. }) &&
      f.basefont is Some(name) => {
      // Legacy producers sometimes use a GB-encoded font name and send
      // each Chinese character as a pair of WinAnsi codes.
      let raw = name.bytes()
      if raw.has_suffix(b"_GB2312") ||
        (
          raw.get(1) is Some(b) &&
          b >= 128 &&
          @encoding.Gbk.decode(raw) is Ok(text) &&
          (
            text.contains("宋") ||
            text.contains("黑体") ||
            text.contains("楷体")
          )
        ) {
        GBK
      } else {
        Default
      }
    }
    _ => Default
  }
}

///|
/// Identity-H/V encodes CIDs, not Unicode. If a font omits ToUnicode,
/// use its registered Adobe character collection from pdflite.
fn FontFallback::lookup(self : FontFallback, code : Int32) -> String? {
  match self {
    Japan1 => {
      let ranges = @cmapdata.pdf_text_japan1_codepoint_ranges
      if ranges.binary_search_by(r => code.clamp(min=r.0, max=r.1) - code)
        is Ok(i) {
        let (first, _, cp) = ranges[i]
        return Some((cp + code - first).unsafe_to_char().to_string())
      }
      let sequences = @cmapdata.pdf_text_japan1_codepoint_sequence_table
      if sequences.binary_search_by(entry => entry.0.compare(code)) is Ok(i) {
        return Some(
          String::from_array(sequences[i].1.map(c => c.unsafe_to_char())),
        )
      }
      Some("\ufffd")
    }
    CidTable(table) => {
      let cp = table.get(code).unwrap_or(0)
      Some(if cp == 0 { "\ufffd" } else { cp.unsafe_to_char().to_string() })
    }
    Korea1 if code >= 1 && code <= 95 =>
      Some((code + 31).unsafe_to_char().to_string())
    _ => None
  }
}

///|
/// Some Chinese fonts share glyphs between radicals and ordinary characters.
/// The supplement entries in Unicode CJKRadicals.txt have no general
/// compatibility decomposition. See NOTICE for the data source.
let pdf_radicals : Map[String, String] = {
  "⺦": "丬",
  "⺰": "纟",
  "⻅": "见",
  "⻈": "讠",
  "⻉": "贝",
  "⻋": "车",
  "⻐": "钅",
  "⻓": "长",
  "⻔": "门",
  "⻙": "韦",
  "⻚": "页",
  "⻛": "风",
  "⻜": "飞",
  "⻠": "饣",
  "⻢": "马",
  "⻥": "鱼",
  "⻦": "鸟",
  "⻧": "卤",
  "⻨": "麦",
  "⻩": "黄",
  "⻪": "黾",
  "⻬": "齐",
  "⻫": "斉",
  "⻮": "齿",
  "⻭": "歯",
  "⻰": "龙",
  "⻯": "竜",
  "⻳": "龟",
  "⻲": "亀",
}

///|
/// Fold presentation ligatures and radicals without changing
/// superscripts, circled numbers or full-width punctuation in the source.
fn pdf_glyph_text(text : String) -> String {
  guard text.length() == 1 else { return text }
  let c = text[0].to_int()
  if c >= 0x2e80 && c <= 0x2eff {
    return pdf_radicals.get(text).unwrap_or(text)
  }
  if (c >= 0x2f00 && c <= 0x2fd5) || (c >= 0xfb00 && c <= 0xfb06) {
    if @decomposition.get_compat_decomposition(c.unsafe_to_char())
      is Some(chars) {
      return String::from_array(chars)
    }
  }
  if c == 0xad || c == 0x200b || c == 0xfeff {
    return ""
  }
  if c < 32 || c == 0xa0 {
    return " "
  }
  text
}

///|
/// Some generators omit the CID descriptor while providing a usable CMap
/// and explicit widths. Give pdflite an empty metrics dictionary for that
/// one font and let it decode the original character codes.
fn recover_cid_font(
  doc : @pdf.PdfDocument,
  resources : @pdfsyntax.PdfObject,
  name : @pdfcore.PdfName,
) -> @pdfsyntax.PdfObject raise @pdfcore.PdfError {
  let fonts = pdf_field(doc, resources, b"/Font")
  guard doc.lookup_direct(name, fonts) is Some(font) &&
    pdf_field(doc, font, b"/DescendantFonts") is PdfArray([cid]) else {
    raise CIDFontDescriptorExpected
  }
  let desc = doc
    .direct(cid)
    .add_dict_entry(
      @pdfcore.pdf_name_of_bytes(b"/FontDescriptor"),
      PdfDictionary([]),
    )
  let font = font.add_dict_entry(
    @pdfcore.pdf_name_of_bytes(b"/DescendantFonts"),
    PdfArray([desc]),
  )
  resources.add_dict_entry(
    @pdfcore.pdf_name_of_bytes(b"/Font"),
    fonts.add_dict_entry(name, font),
  )
}

///|
/// pdflite owns the graphics stack, font encodings and text advances. Cache
/// Unicode per resource dictionary so a reused /F1 in a form stays independent.
fn PageText::collect(
  self : PageText,
  doc : @pdf.PdfDocument,
  initial : @pdf.PdfContentOperatorState,
  resources : @pdfsyntax.PdfObject,
  ops : Array[@pdfops.PdfContentOp],
  depth : Int32,
) -> Unit raise @pdfcore.PdfError {
  self.budget -= ops.length()
  guard depth <= 12 && self.budget >= 0 else {
    raise SoftError("PDF page complexity")
  }
  let mut state = initial
  let cache : Map[String, PdfFontCache] = Map([])
  for op in ops {
    match op {
      Op_q | Op_Q | Op_cm(_) =>
        state = state.content_apply_graphics_state_op(op)
      Op_Tf(name, size) =>
        state = doc.content_apply_font_resource_op(state, resources, name, size) catch {
          CIDFontDescriptorExpected =>
            doc.content_apply_font_resource_op(
              state,
              recover_cid_font(doc, resources, name),
              name,
              size,
            )
          e => raise e
        }
      Op_gs(name) =>
        state = doc.content_apply_extgstate_resource_op(state, resources, name)
      Op_Do(name) =>
        if doc.content_form_xobject_enter_state(state, resources, name)
          is Some(form) &&
          doc.content_form_xobject_resources(resources, name) is Some(scope) &&
          doc.content_form_xobject_ops(resources, name) is Some(inner) {
          let nested = {
            ..form,
            text_state: { ..form.text_state, font_cache: [], },
          }
          self.collect(doc, nested, scope, inner, depth + 1)
        } else if self.pictures is Some(pictures) &&
          doc.lookup_direct(name, pdf_field(doc, resources, b"/XObject"))
          is Some(image) &&
          pdf_field(doc, image, b"/Subtype") is PdfNameObject(kind) &&
          kind.view() == b"/Image" {
          pictures.push({ resources, image, })
        }
      Op_InlineImage(dict, params, data) =>
        if self.pictures is Some(pictures) {
          let dict = match params {
            Some(p) =>
              dict.add_dict_entry(
                @pdfcore.pdf_name_of_bytes(b"/DecodeParms"),
                p,
              )
            None => dict
          }
          let dict = dict.add_dict_entry(
            @pdfcore.pdf_name_of_bytes(b"/Length"),
            PdfInteger(data.length()),
          )
          pictures.push({
            resources,
            image: @pdfsyntax.pdf_stream(dict, StreamGot(data)),
          })
        }
      Op_Tj(_) | Op_TJ(_) | Op_quote(_) | Op_double_quote(_, _, _) => {
        let ts = state.text_state
        let font = ts.current_font
        let vertical_font = font.content_is_vertical()
        let placed = ts.content_apply_text_op(font, state.ctm, op)
        self.budget -= placed.glyphs.length()
        guard self.budget >= 0 else { raise SoftError("PDF page complexity") }
        let decoder = cache.get_or_init(ts.font, () => {
          fallback: font_fallback(font),
          characters: Map([]),
        })
        let mut index = 0
        let mut origin = None
        while index < placed.glyphs.length() {
          let glyph = placed.glyphs[index]
          let (text, advance, next) = decoder.read(state, placed.glyphs, index)
          index = next
          if text is ("\uffff" | "\ufffe" | "\ufffd") {
            self.unmapped = true
            continue
          }
          if text.is_empty() {
            continue
          }
          let m = @geometry.transform_matrix_compose(
            state.ctm,
            glyph.text_matrix,
          )
          let em = (ts.font_size * m.d.abs().max(m.c.abs())).abs().max(1.0)
          if vertical_font {
            // Place a column in reading order along the x axis. The
            // rightmost column comes first. The direction of the advance
            // depends on whether the font supplied vertical metrics.
            let x = if glyph.advance_y > 0.0 { m.f } else { -m.f }
            let end = x + (m.d * glyph.advance_y).abs()
            self.rotated.push({ origin: x, x, y: m.e, end, em, text, })
            continue
          }
          let vertical = m.b.abs() > m.a.abs()
          let scale = if vertical { m.b } else { m.a }
          let sign = if scale < 0.0 { -1.0 } else { 1.0 }
          let x = sign * (if vertical { m.f } else { m.e })
          let y = sign * (if vertical { -m.e } else { m.f })
          let end = x + scale.abs() * advance
          let target = if vertical { self.rotated } else { self.glyphs }
          if origin is None {
            origin = Some(x)
          }
          target.push({ origin: origin.unwrap(), x, y, end, em, text, })
        }
        state = { ..state, text_state: placed.text_state, }
      }
      Op_BT
      | Op_ET
      | Op_Tc(_)
      | Op_Tw(_)
      | Op_Tz(_)
      | Op_TL(_)
      | Op_Tr(_)
      | Op_Ts(_)
      | Op_Td(_, _)
      | Op_TD(_, _)
      | Op_Tm(_)
      | Op_Tstar =>
        state = {
          ..state,
          text_state: state.text_state.content_apply_text_state_op(op),
        }
      _ => ()
    }
  }
}

///|
priv struct PdfLine {
  x : Double
  y : Double
  em : Double
  margin : Bool
  cells : Array[String]
  columns : Array[Double]
}

///|
/// Geometric sorting gives visual order. Restore logical order for plain
/// Arabic and Hebrew runs, expanding presentation forms after reversal so
/// ligatures retain their internal letter order. Leave mixed runs alone.
fn pdf_cell(text : String) -> String {
  guard !text.is_empty() &&
    text[0].to_int() >= 0x590 &&
    text.all(c => {
      c
      is (' '
      | '\u05d0'..<='\u05ea'
      | '\u0621'..<='\u064a'
      | '\u0671'..<='\u06d3'
      | '\ufb50'..<='\ufdff'
      | '\ufe70'..<='\ufefc')
    }) else {
    return text
  }
  let buf = StringBuilder()
  for c in text.rev_iter() {
    if c >= '\ufb50' &&
      @decomposition.get_compat_decomposition(c) is Some(parts) {
      buf.write_string(String::from_array(parts))
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
fn cjk_unit(unit : UInt16) -> Bool {
  let c = unit.to_int()
  (c >= 0x2e80 && c <= 0x9fff) ||
  (c >= 0xac00 && c <= 0xd7a3) ||
  (c >= 0xf900 && c <= 0xfaff) ||
  (c >= 0xff01 && c <= 0xff60)
}

///|
fn arrange_lines(
  glyphs : Array[Glyph],
  low : Double,
  high : Double,
) -> Array[PdfLine] {
  glyphs.sort_by_key(g => -g.y)
  let lines = []
  let mut pos = 0
  while pos < glyphs.length() {
    let top = glyphs[pos]
    let mut end = pos + 1
    while end < glyphs.length() && top.y - glyphs[end].y <= top.em * 0.35 {
      end += 1
    }
    let row = glyphs[pos:end].to_owned()
    pos = end
    // The last glyphs of a long label can overlap the next column. Order
    // complete text runs first so that two words do not interleave.
    row.sort_by((a, b) => {
      if a.origin == b.origin {
        a.x.compare(b.x)
      } else {
        a.origin.compare(b.origin)
      }
    })
    let columns = []
    let cells = []
    let buf = StringBuilder()
    let mut prev : Glyph? = None
    let mut space = false
    let mut em = 0.0
    for g in row {
      if g.text == " " {
        space = true
        continue
      }
      if prev is Some(p) {
        let gap = g.x - p.end
        if g.text == p.text &&
          (g.x - p.x).abs() < 0.04 * g.em &&
          (g.y - p.y).abs() < g.em * 0.05 {
          continue
        }
        if gap > 1.3 * g.em || (g.x < p.x && g.origin - p.origin > g.em) {
          cells.push(pdf_cell(buf.to_string()))
          buf.reset()
          columns.push(g.x)
        } else if space ||
          (
            gap > 0.14 * g.em &&
            !(gap < 0.8 * g.em &&
            cjk_unit(p.text[p.text.length() - 1]) &&
            cjk_unit(g.text[0]))
          ) {
          buf.write_char(' ')
        }
      } else {
        columns.push(g.x)
      }
      buf.write_string(g.text)
      prev = Some(g)
      em = em.max(g.em)
      space = false
    }
    if !buf.is_empty() {
      cells.push(pdf_cell(buf.to_string()))
      let edge = (high - low) * 0.085
      let margin = top.y.abs() < low + edge || top.y.abs() > high - edge
      lines.push({ x: columns[0], y: top.y, em, cells, columns, margin, })
    }
  }
  lines
}
