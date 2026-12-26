///|
priv struct Glyph {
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
}

///|
/// Fold presentation ligatures and Kangxi radicals without changing
/// superscripts, circled numbers or full-width punctuation in the source.
fn pdf_glyph_text(text : String) -> String {
  guard text.length() == 1 else { return text }
  let c = text[0].to_int()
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
  let cache : Map[String, Map[Int32, String]] = Map([])
  for op in ops {
    match op {
      Op_q | Op_Q | Op_cm(_) =>
        state = state.content_apply_graphics_state_op(op)
      Op_Tf(name, size) =>
        state = doc.content_apply_font_resource_op(state, resources, name, size)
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
      Op_InlineImage(dict, _, data) =>
        if self.pictures is Some(pictures) {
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
        let placed = ts.content_apply_text_op(font, state.ctm, op)
        self.budget -= placed.glyphs.length()
        guard self.budget >= 0 else { raise SoftError("PDF page complexity") }
        let characters = cache.get_or_init(ts.font, () => Map([]))
        for glyph in placed.glyphs {
          let text = if characters.get(glyph.charcode) is Some(s) {
            s
          } else {
            let entry = state.content_text_glyph_entry(font, glyph)
            guard entry.object is PdfContentGlyphObject(_, _, raw) else {
              continue
            }
            let s = pdf_glyph_text(raw)
            characters[glyph.charcode] = s
            s
          }
          if text.is_empty() {
            continue
          }
          let m = @geometry.transform_matrix_compose(
            state.ctm,
            glyph.text_matrix,
          )
          let em = (ts.font_size * m.d.abs().max(m.c.abs())).abs().max(1.0)
          let vertical = m.b.abs() > m.a.abs()
          let scale = if vertical { m.b } else { m.a }
          let sign = if scale < 0.0 { -1.0 } else { 1.0 }
          let x = sign * (if vertical { m.f } else { m.e })
          let y = sign * (if vertical { -m.e } else { m.f })
          let end = x + scale.abs() * glyph.advance_x
          let target = if vertical { self.rotated } else { self.glyphs }
          target.push({ x, y, end, em, text, })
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
    row.sort_by_key(g => g.x)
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
        if gap > 1.3 * g.em {
          cells.push(buf.to_string())
          buf.reset()
          columns.push(g.x)
        } else if space || gap > 0.14 * g.em {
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
      cells.push(buf.to_string())
      let edge = (high - low) * 0.085
      let margin = top.y.abs() < low + edge || top.y.abs() > high - edge
      lines.push({ x: columns[0], y: top.y, em, cells, columns, margin, })
    }
  }
  lines
}
