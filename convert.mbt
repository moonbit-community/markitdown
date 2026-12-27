///|
fn is_url(s : String) -> Bool {
  s.has_prefix("http://") || s.has_prefix("https://")
}

///|
fn redirect(url : String, location : String) -> String raise {
  let next = @url.parse(url).resolve_reference(@url.parse(location))
  guard next.scheme is Some("http" | "https") &&
    next.host is Some(_) &&
    next.userinfo is None else {
    raise CliError("unsupported redirect")
  }
  next.to_string()
}

///|
async fn convert_url(url : String, options : @lib.Options) -> @lib.Document {
  let mut current = url
  for _ in 0..<=5 {
    let (reply, body) = @http.get_stream(
      current,
      headers=Map([
        (CaseInsensitiveString("User-Agent"), "markitdown/\{VERSION}"),
      ]),
    )
    defer body.close()
    if reply.code is (301 | 302 | 303 | 307 | 308) &&
      reply.headers.get(CaseInsensitiveString("Location")) is Some(loc) {
      current = redirect(current, loc)
      continue
    }
    guard reply.code >= 200 && reply.code < 300 else {
      raise CliError("HTTP \{reply.code} \{reply.reason}")
    }
    let mime = reply.headers
      .get(CaseInsensitiveString("Content-Type"))
      .unwrap_or("")
    let (kind, params) = @mime.parse_media_type(mime) catch {
      _ => ("", Map([]))
    }
    let charset = if options.charset is None {
      params.get("charset")
    } else {
      options.charset
    }
    let format = if options.format is None && kind != "text/plain" {
      @lib.format_hint(kind)
    } else {
      options.format
    }
    return @lib.convert_reader(body, name=current, options={
      ..options,
      format,
      charset,
    })
  }
  raise CliError("too many HTTP redirects")
}

///|
async fn read_document(
  source : String,
  options : @lib.Options,
) -> @lib.Document {
  if source == "-" {
    @lib.convert_reader(@stdio.stdin, options~)
  } else if is_url(source) {
    @async.with_timeout(30000, () => convert_url(source, options))
  } else {
    @lib.convert_file(
      source,
      options~,
      read_local_images=options.images is External(_),
    )
  }
}

///|
fn status(doc : @lib.Document) -> String {
  if doc.metadata.contains("incomplete_pages") {
    "partial"
  } else {
    "ok"
  }
}

///|
fn metadata(doc : @lib.Document) -> Map[String, Json] {
  let assets : Array[Json] = doc.assets.map(a => {
    "name": a.name,
    "media_type": a.media_type,
    "bytes": a.data.length(),
  })
  {
    "status": Json(status(doc)),
    "format": Json(doc.format),
    "metadata": Json(doc.metadata),
    "warnings": Json(doc.warnings),
    "assets": Json(assets),
    "spans": Json(doc.spans),
    "offset_unit": "utf-16",
  }
}

///|
fn render(doc : @lib.Document, output : Output) -> String raise {
  match output {
    Markdown => doc.content
    Debug => {
      let obj = metadata(doc)
      obj["markdown"] = Json(doc.content)
      Json::object(obj).stringify(indent=2)
    }
    Rag(size) => {
      let obj = metadata(doc)
      obj["chunks"] = Json(doc.chunks(max_chars=size))
      Json::object(obj).stringify(indent=2)
    }
  }
}

///|
/// Stage in the destination directory. A failed conversion or short write
/// leaves the previous file in place, including on a separate volume.
async fn save(path : String, data : Bytes) -> Unit {
  let parent = @path.Path(path).dirname()
  guard @env.rand(12) is Some(random) else {
    raise CliError("cannot allocate a temporary filename")
  }
  let suffix = @hex.encode(random)
  let tmp = (parent / Path(".markitdown-\{suffix}")).to_string()
  let file = @fs.create(tmp, allow_existing=false, permission=0o600)
  errdefer @fs.remove(tmp, allow_missing=true)
  {
    defer file.close()
    file.write(data)
  }
  @fs.rename(tmp, path)
}

///|
async fn safe_target(path : String) -> String {
  let p = @path.Path(path)
  let name = p.basename()
  guard !path.has_suffix("/") &&
    !path.has_suffix(@path.sep.to_string()) &&
    !name.is_empty() &&
    name != "." &&
    name != ".." else {
    raise CliError("expected an output filename")
  }
  if @fs.exists(path) {
    guard @fs.kind(path, follow_symlink=false) is Regular else {
      raise CliError("refusing to replace non-regular file \{path}")
    }
    @fs.realpath(path)
  } else {
    let parent = @fs.realpath(p.dirname().to_string())
    disk_path(parent, name.to_owned())
  }
}

///|
async fn save_assets(dir : String, assets : Array[@lib.Asset]) -> Unit {
  @fs.mkdir(dir, allow_existing=true)
  guard @fs.kind(dir, follow_symlink=false) is Directory else {
    raise CliError("invalid asset directory \{dir}")
  }
  for a in assets {
    let path = disk_path(dir, a.name)
    if @fs.exists(path) {
      guard @fs.kind(path, follow_symlink=false) is Regular &&
        @fs.file_size(path) == a.data.length().to_int64() &&
        @fs.read_binary(path) == a.data else {
        raise CliError("asset already exists with different content: \{path}")
      }
    } else {
      @fs.write_binary(path, a.data, create_mode=CreateNew)
    }
  }
}

///|
/// Use the host's path comparisons even when neither output exists yet.
fn same_path(a : String, b : String) -> Bool raise {
  @path.Path(a).relative(base=Path(b)).0.is_empty()
}

///|
fn check_sidecar(output : String, path : String, assets~ : Bool) -> Unit raise {
  guard !same_path(output, path) &&
    !(assets && contains_path(output + ".assets", path)) else {
    raise CliError("report collides with conversion output: " + path)
  }
}

///|
priv struct Conversion {
  format : String
  status : String
  warnings : Array[String]
  digest : String
}

///|
async fn convert_one(
  config : Settings,
  source : String,
  target : String,
  provenance : String?,
  batch~ : Bool = false,
) -> Conversion {
  let input = if source == "-" || is_url(source) {
    None
  } else {
    Some(@fs.realpath(source))
  }
  let output = if target == "-" { None } else { Some(safe_target(target)) }
  if input is Some(src) && output is Some(dst) && same_path(src, dst) {
    raise CliError("input and output must be different files")
  }
  let report = if provenance is Some(path) {
    guard path != "-" else { raise CliError("provenance needs a filename") }
    let p = safe_target(path)
    if input is Some(file) && same_path(file, p) {
      raise CliError("provenance cannot replace the input")
    }
    if output is Some(dst) {
      check_sidecar(dst, p, assets=config.assets)
    }
    Some(p)
  } else {
    None
  }
  let options = if config.assets {
    guard output is Some(dst) else {
      raise CliError("--assets needs an output file")
    }
    let name = @percent.encode(@path.Path(dst).basename())
    { ..config.options, images: External(name + ".assets"), }
  } else {
    config.options
  }
  let mut doc = read_document(source, options)
  if config.ocr is Some(lang) {
    doc = recognize(source, doc, lang, options)
  }
  if config.transcribe is Some(model) {
    doc = doc.with_transcript(
      () => transcribe(source, model),
      max_output_chars=options.max_output_chars,
    )
  }
  for warning in doc.warnings {
    @stdio.stderr.text.write("markitdown: \{source}: \{warning}\n")
  }
  if doc.format == "pdf" && doc.content.is_empty() {
    raise CliError(
      "PDF contains no extractable text. Try --ocr on a local file.",
    )
  }
  let text = render(doc, config.output)
  if output is Some(dst) && !doc.assets.is_empty() {
    save_assets(dst + ".assets", doc.assets)
  }
  if report is Some(path) {
    save(
      path,
      @utf8.encode(Json::object(metadata(doc)).stringify(indent=2) + "\n"),
    )
  }
  let mut digest = ""
  if output is Some(dst) {
    let bytes = @utf8.encode(text)
    if batch {
      digest = @hex.encode(@sha256.sum256(bytes))
    }
    save(dst, bytes)
  } else {
    @stdio.stdout.text.write(text)
    if !text.is_empty() && !text.has_suffix("\n") {
      @stdio.stdout.text.write("\n")
    }
  }
  { format: doc.format, status: status(doc), warnings: doc.warnings, digest, }
}
