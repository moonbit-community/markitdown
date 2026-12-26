///|
priv struct Relation {
  role : String
  target : String
  external : Bool
}

///|
priv struct Part {
  book : Archive
  path : String
  root : @xml.Element
  rels : Map[String, Relation]
}

///|
fn relationships(
  book : Archive,
  path : String,
) -> Map[String, Relation] raise ConvertError {
  let rels = Map([])
  let relpath = match path.rev_split_once("/") {
    Some((dir, name)) => "\{dir}/_rels/\{name}.rels"
    None => "_rels/\{path}.rels"
  }
  guard book.optional_xml(relpath) is Some(root) else { return rels }
  for item in root.all("Relationship") {
    guard item.get_attr("Id") is Some(id) &&
      item.get_attr("Target") is Some(raw) &&
      item.get_attr("Type") is Some(uri) &&
      !id.is_empty() else {
      raise Invalid("invalid relationship in " + relpath)
    }
    let role = uri.rev_after("/").unwrap_or(uri).to_owned()
    if rels.contains(id) {
      // An unused broken reference should not hide other readable parts.
      // Disable the ambiguous ID so neither target can be selected by ID.
      book.out.warn("Duplicate relationship \{id} in \{relpath}")
      rels[id] = { role: "", target: "", external: true, }
      continue
    }
    let external = item.get_attr("TargetMode") == Some("External")
    let target = if external { raw } else { resolve_part(path, raw) }
    rels[id] = { role, target, external, }
  }
  rels
}

///|
fn Archive::part(self : Archive, path : String) -> Part raise ConvertError {
  { book: self, path, root: self.xml(path), rels: relationships(self, path), }
}

///|
fn target_of(rels : Map[String, Relation], role : String) -> String? {
  for _, rel in rels {
    if !rel.external && rel.role == role {
      return Some(rel.target)
    }
  }
  None
}

///|
fn Part::related(
  self : Part,
  role : String,
) -> @xml.Element? raise ConvertError {
  guard target_of(self.rels, role) is Some(path) else { return None }
  self.book.optional_xml(path)
}

///|
fn attr(el : @xml.Element, name : String) -> String {
  el.get_attr(name).unwrap_or("")
}

///|
fn rid(el : @xml.Element) -> String {
  if el.get_attr("r:id") is Some(id) {
    return id
  }
  for k, v in el.attributes().to_map() {
    if k.has_suffix(":id") {
      return v
    }
  }
  ""
}

///|
fn enabled(value : String) -> Bool {
  value is ("1" | "true" | "on")
}

///|
/// Some producers fill image descriptions and shape names with the local
/// path on the author's computer. Never use that path as a caption.
fn picture_label(props : @xml.Element?, key : String) -> String {
  guard props is Some(el) else { return "" }
  let value = compact(attr(el, key))
  if value.contains("\\") || value.has_prefix("/") || value.has_prefix("file:") {
    return ""
  }
  value
}

///|
fn Part::image(self : Part, el : @xml.Element) -> String raise ConvertError {
  let props = match el.find("docPr") {
    Some(_) as found => found
    None => el.find("cNvPr")
  }
  let description = picture_label(props, "descr")
  let title = picture_label(props, "title")
  let alt = if !description.is_empty() {
    description
  } else if !title.is_empty() {
    title
  } else {
    picture_label(props, "name")
  }
  let id = match el.find("blip") {
    Some(blip) => blip.get_attr("r:embed").unwrap_or(attr(blip, "r:link"))
    None =>
      match el.find("imagedata") {
        Some(image) => rid(image)
        None => ""
      }
  }
  guard self.rels.get(id) is Some(rel) && rel.role == "image" else {
    return compact(alt)
  }
  if rel.external {
    return image_link(alt, rel.target)
  }
  let image = self.book.image(rel.target, alt)
  if title != "" && title != alt {
    return image + "\n*" + title + "*"
  }
  image
}

///|
fn Part::hyperlink(self : Part, label : String, el : @xml.Element) -> String {
  let anchor = el.get_attr("w:anchor")
  if self.rels.get(rid(el)) is Some(rel) && rel.role == "hyperlink" {
    if anchor is Some(value) && !rel.target.contains("#") {
      return link(label, rel.target + "#" + value)
    }
    return link(label, rel.target)
  }
  if anchor is Some(value) {
    return link(label, "#" + value)
  }
  if el.get_attr("location") is Some(location) {
    return link(label, "#" + location)
  }
  label
}

///|
fn render_office(book : Archive, format : String) -> Unit raise ConvertError {
  let rels = relationships(book, "")
  let main = target_of(rels, "officeDocument").unwrap_or(
    match format {
      "xlsx" => "xl/workbook.xml"
      "pptx" => "ppt/presentation.xml"
      _ => "word/document.xml"
    },
  )
  let core = target_of(rels, "core-properties").unwrap_or("docProps/core.xml")
  if book.optional_xml(core) is Some(meta) {
    for el in meta.elements() {
      if !el.text().is_empty() {
        book.out.metadata[el.local_name()] = el.text()
      }
    }
  }
  if target_of(rels, "custom-properties") is Some(path) &&
    book.optional_xml(path) is Some(custom) {
    for prop in custom.all("property") {
      if prop.get_attr("name") is Some(key) {
        book.out.metadata["custom." + key] = prop.text()
      }
    }
  }
  let part = book.part(main)
  match format {
    "xlsx" => render_xlsx(part)
    "pptx" => render_pptx(part)
    _ => render_docx(part)
  }
}
