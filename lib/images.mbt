///|
priv struct ImageRef {
  start : Int32
  end : Int32
  alt : String
  url : String
}

///|
/// Recognize inline Markdown image links, leaving code examples, reference
/// definitions and HTML unchanged. Used for sidecars and notebook attachments.
fn image_refs(text : String) -> Array[ImageRef] raise ConvertError {
  let refs = []
  let mut pos = 0
  let mut fence = ""
  for line in text.split("\n") {
    let base = pos
    pos += line.length() + 1
    let s = line.trim_start()
    if fence != "" {
      if s.has_prefix(fence) {
        fence = ""
      }
      continue
    }
    if line.length() - s.length() >= 4 || line.has_prefix("\t") {
      continue
    }
    if s.has_prefix("```") || s.has_prefix("~~~") {
      fence = s[:3].to_owned()
      continue
    }
    if !line.contains("![") {
      continue
    }
    for rest = line {
      lexmatch rest {
        (re"`+[^`]*`+", before=_, after=next) => continue next
        (
          re"!\[" +
          (re"[^\]\r\n]*" as alt) +
          re"\]\(" +
          (re"[^()\r\n]+" as url) +
          re"\)",
          before=prefix,
          after=next,
        ) => {
          if !prefix.has_suffix("\\") {
            guard refs.length() < 8192 else { raise Limit("image references") }
            let start = base + line.length() - rest.length() + prefix.length()
            refs.push({
              start,
              end: base + line.length() - next.length(),
              alt: alt.to_owned(),
              url: url.trim(chars=" <>").to_owned(),
            })
          }
          continue next
        }
        _ => break
      }
    }
  }
  refs
}

///|
async fn read_image(
  root : String,
  url : String,
  out : Writer,
) -> Bytes? raise ConvertError {
  if url.has_prefix("/") || url.contains(":") {
    return None
  }
  let rel = resolve_part("", url) catch { _ => return None }
  guard aliases.get(extension(rel)) is Some(kind) && is_image(kind) else {
    return None
  }
  let file = @fs.realpath((@path.Path(root) / Path(rel)).to_string()) catch {
    _ => return None
  }
  guard file.has_prefix(root) &&
    (@fs.kind(file) catch { _ => return None }) is Regular else {
    return None
  }
  let handle = @fs.open(file, mode=ReadOnly) catch { _ => return None }
  defer handle.close()
  let size = handle.size() catch { _ => return None }
  guard size <= out.options.max_input_bytes.to_int64() else {
    raise Limit("sidecar image")
  }
  out.charge(size.to_int())
  let data = handle.read_exactly(size.to_int()) catch { _ => return None }
  if image_type(data) is Some(_) {
    Some(data)
  } else {
    None
  }
}

///|
async fn local_images(
  path : String,
  doc : Document,
  options : Options,
) -> Document raise ConvertError {
  guard doc.format is ("html" | "markdown" | "asciidoc" | "rst" | "tex") &&
    !(options.images is AltText) &&
    doc.content.contains("![") else {
    return doc
  }
  let input = @fs.realpath(path) catch { e => raise Io("\{e}") }
  // Compare canonical paths with the directory separator included so a
  // sibling with the same prefix cannot supply images through a symlink.
  let sep = @path.sep.to_string()
  let parent = @path.Path(input).dirname().to_string()
  let dir = if parent.has_suffix(sep) { parent } else { parent + sep }
  let out = Writer(options)
  out.assets.append(doc.assets)
  out.warnings.append(doc.warnings)
  let cache : Map[String, Bytes?] = Map([])
  for asset in doc.assets {
    out.charge_asset(asset.data.length())
    if options.images is External(prefix) {
      let url = asset_url(prefix, asset.name)
      out.asset_urls[asset.data] = url
      cache[destination(url).unwrap_or(url)] = None
    }
  }
  let mut pos = 0
  for image in image_refs(doc.content) {
    if !cache.contains(image.url) {
      cache[image.url] = read_image(dir, image.url, out)
    }
    if cache[image.url] is Some(data) {
      out.append(doc.content[pos:image.start])
      out.append(out.image(data, image.alt))
      pos = image.end
    }
  }
  out.append(doc.content[pos:])
  let content = out.buf.to_string()
  {
    ..doc,
    content,
    spans: output_spans(content, doc.format),
    assets: out.assets,
    warnings: out.warnings,
  }
}
