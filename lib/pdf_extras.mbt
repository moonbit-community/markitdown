///|
fn pdf_field(
  doc : @pdf.PdfDocument,
  obj : @pdfsyntax.PdfObject,
  key : Bytes,
) -> @pdfsyntax.PdfObject {
  doc.lookup_direct(@pdfcore.pdf_name_of_bytes(key), obj).unwrap_or(PdfNull)
}

///|
/// A damaged cross-reference table can leave a valid page tree in an
/// unindexed object stream. Only fill gaps after ordinary traversal failed.
fn recover_pdf_objects(
  out : Writer,
  doc : @pdf.PdfDocument,
) -> Unit raise ConvertError {
  for (number, _, obj) in doc.parsed_object_entries() {
    guard obj is PdfStreamObject(stream) &&
      pdf_field(doc, stream.dictionary, b"/Type") is PdfNameObject(kind) &&
      kind.view() == b"/ObjStm" &&
      pdf_field(doc, stream.dictionary, b"/N") is PdfInteger(count) &&
      pdf_field(doc, stream.dictionary, b"/First") is PdfInteger(first) &&
      first > 0 &&
      count > 0 &&
      count <= first / 3 else {
      continue
    }
    let decoded = doc.pdf_decode_stream(obj) catch { _ => continue }
    guard decoded is PdfStreamObject({ data: StreamGot(data), .. }) &&
      first <= data.length() else {
      continue
    }
    out.charge(data.length())
    let pairs = @pdfreader.pdf_object_stream_number_offsets(data, first, count) catch {
      _ => continue
    }
    let ends = @pdfreader.pdf_object_stream_end_offsets(
      pairs,
      data.length(),
      first,
    )
    for i, (id, offset) in pairs {
      guard id > 0 &&
        id != number &&
        doc.lookup_object_or_null(id) is PdfNull &&
        offset >= 0 &&
        offset < ends[i] &&
        ends[i] <= data.length() - first else {
        continue
      }
      let value = @pdfsyntax.pdf_parse_object_from_view(
        data[first + offset:first + ends[i]],
      ) catch {
        _ => continue
      }
      doc.add_object_given_number(id, value)
    }
  }
}

///|
fn pdf_string(value : Bytes) -> String {
  let utf8 = @pdf.pdf_utf8_of_pdfdocstring(value) catch { _ => value }
  compact(@utf8.decode_lossy(utf8))
}

///|
fn pdf_label(obj : @pdfsyntax.PdfObject) -> String {
  match obj {
    PdfString(bytes) => pdf_string(bytes)
    PdfNameObject(name) => @utf8.decode_lossy(name.view()[1:])
    PdfInteger(n) => n.to_string()
    _ => ""
  }
}

///|
fn pdf_form(
  doc : @pdf.PdfDocument,
  widget : @pdfsyntax.PdfObject,
  page : Int32,
) -> String? {
  // The field name and value can be inherited from different ancestors.
  let properties = Map([])
  let mut node = widget
  for _ in 0..<16 {
    for key in [b"/FT", b"/T", b"/TU", b"/V", b"/Opt", b"/Ff"] {
      if !properties.contains(key) {
        let value = pdf_field(doc, node, key)
        if !(value is PdfNull) {
          properties[key] = value
        }
      }
    }
    node = pdf_field(doc, node, b"/Parent")
    if node is PdfNull {
      break
    }
  }
  let kind = match pdf_label(properties.get(b"/FT").unwrap_or(PdfNull)) {
    "Btn" => "Button"
    "Ch" => "Choice"
    "Tx" => "Text"
    "Sig" => "Signature"
    _ => return None
  }
  let name = pdf_label(
    properties.get(b"/TU").unwrap_or(properties.get(b"/T").unwrap_or(PdfNull)),
  )
  let flags = match properties.get(b"/Ff") {
    Some(PdfInteger(n)) => n
    _ => 0
  }
  let field = properties.get(b"/V").unwrap_or(PdfNull)
  let mut value = pdf_label(field)
  if kind == "Text" && (flags & 8192) != 0 {
    value = ""
  } else if kind == "Button" && (flags & 65536) != 0 {
    value = pdf_label(pdf_field(doc, pdf_field(doc, widget, b"/MK"), b"/CA"))
  } else if kind == "Button" {
    let state = pdf_label(pdf_field(doc, widget, b"/AS"))
    let state = if state.is_empty() { value } else { state }
    value = if state is ("" | "Off") {
      "unchecked"
    } else if (flags & 32768) == 0 && state is ("Yes" | "On" | "1") {
      "checked"
    } else {
      state
    }
  } else if kind == "Choice" {
    if field is PdfArray(items) {
      value = items.map(pdf_label).join(", ")
    }
    if value.is_empty() && properties.get(b"/Opt") is Some(PdfArray(items)) {
      let options = items.map(item => {
        match item {
          PdfArray([_, label, ..]) => pdf_label(label)
          _ => pdf_label(item)
        }
      })
      value = "options: " + options.join(", ")
    }
  }
  pdf_note(kind, page, name, value)
}

///|
fn pdf_note(
  kind : String,
  page : Int32,
  name : String,
  value : String,
) -> String? {
  if name.is_empty() && value.is_empty() {
    return None
  }
  let text = if name.is_empty() {
    value
  } else if value.is_empty() {
    name
  } else {
    name + " — " + value
  }
  Some("- \{kind} (page \{page}): \{text}")
}

///|
priv struct PdfExtras {
  forms : Array[String]
  annotations : Array[String]
  mut pages : Map[Int32, Int32]?
  mut left : Int32
}

///|
/// Page references in outlines and internal links are object numbers.
/// Build one reverse index only if the document contains a page target.
fn PdfExtras::page(
  self : PdfExtras,
  doc : @pdf.PdfDocument,
  target : @pdfdest.PdfDestination,
) -> Int32? {
  let target = match target {
    DestXYZ(t, _, _, _)
    | DestFit(t)
    | DestFitH(t, _)
    | DestFitV(t, _)
    | DestFitR(t, _, _, _, _)
    | DestFitB(t)
    | DestFitBH(t, _)
    | DestFitBV(t, _) => t
    _ => return None
  }
  guard target is TargetPageObject(id) else { return None }
  if self.pages is Some(pages) {
    return pages.get(id)
  }
  let pages = Map([])
  let numbers = doc.page_reference_numbers() catch { _ => [] }
  for i, number in numbers {
    pages[number] = i + 1
  }
  self.pages = Some(pages)
  pages.get(id)
}

///|
fn PdfExtras::collect(
  self : PdfExtras,
  out : Writer,
  doc : @pdf.PdfDocument,
  rest : @pdfsyntax.PdfObject,
  page : Int32,
  text : String,
) -> Unit raise ConvertError {
  guard pdf_field(doc, rest, b"/Annots") is PdfArray(items) else { return }
  let links = Set([])
  for item in items {
    let obj = doc.direct(item)
    // Invisible, Hidden and NoView annotations should not appear on screen.
    if pdf_field(doc, obj, b"/F") is PdfInteger(flags) && (flags & 0x23) != 0 {
      continue
    }
    let kind = pdf_label(pdf_field(doc, obj, b"/Subtype"))
    let note = match kind {
      "" | "Popup" => continue
      "Widget" => pdf_form(doc, obj, page)
      "Link" => {
        let action = pdf_field(doc, obj, b"/A")
        if pdf_field(doc, action, b"/URI") is PdfString(value) &&
          destination(@utf8.decode_lossy(value)) is Some(url) {
          if !text.contains(url) && !links.contains(url) {
            out.block(link(url, url))
            links.insert(url)
          }
          continue
        }
        let dest = if pdf_label(pdf_field(doc, action, b"/S")) == "GoTo" {
          pdf_field(doc, action, b"/D")
        } else {
          pdf_field(doc, obj, b"/Dest")
        }
        let parsed = doc.read_destination(dest) catch { _ => DestNull }
        let target = match self.page(doc, parsed) {
          Some(n) => "page \{n}"
          None => ""
        }
        let label = pdf_label(pdf_field(doc, obj, b"/Contents"))
        if target.is_empty() && (label.is_empty() || text.contains(label)) {
          continue
        }
        let note = pdf_note(kind, page, label, target)
        if note is Some(line) {
          if links.contains(line) {
            continue
          }
          links.insert(line)
        }
        note
      }
      _ => {
        let contents = pdf_label(pdf_field(doc, obj, b"/Contents"))
        let body = if contents.is_empty() {
          pdf_label(pdf_field(doc, obj, b"/Subj"))
        } else {
          contents
        }
        if body.is_empty() {
          continue
        }
        pdf_note(kind, page, pdf_label(pdf_field(doc, obj, b"/T")), body)
      }
    }
    if note is Some(line) {
      guard line.length() <= self.left else { raise Limit("PDF annotations") }
      self.left -= line.length()
      if kind == "Widget" {
        self.forms.push(line)
      } else {
        self.annotations.push(line)
      }
    }
  }
}

///|
fn PdfExtras::render(
  self : PdfExtras,
  out : Writer,
  doc : @pdf.PdfDocument,
) -> Unit raise ConvertError {
  for
    (title, items) in [("Annotations", self.annotations), ("Forms", self.forms)] {
    if !items.is_empty() {
      let start = out.length
      out.block("## " + title)
      out.block(items.join("\n"))
      out.mark(start, title)
    }
  }
  let books = doc.read_bookmarks() catch {
    _ => {
      out.warn("Unreadable PDF bookmarks")
      return
    }
  }
  let start = out.length
  for bookmark in books {
    let title = pdf_string(bookmark.text)
    if title.is_empty() {
      continue
    }
    if start == out.length {
      out.block("## Bookmarks\n")
      out.append("\n")
    }
    out.append(
      "\n" + "  ".repeat(bookmark.level.clamp(min=0, max=16)) + "- " + title,
    )
    if self.page(doc, bookmark.target) is Some(page) {
      out.append(" -> page \{page}")
    }
  }
  out.mark(start, "Bookmarks")
}
