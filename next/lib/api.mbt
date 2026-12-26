///|
/// Convert an in-memory document. Name is a detection hint, never opened.
///
/// ```mbt check
/// test {
///   let doc = @lib.convert_bytes(b"<h1>News</h1>", name="index.html")
///   inspect(doc.content, content="# News")
/// }
/// ```
pub fn convert_bytes(
  data : Bytes,
  name~ : String = "",
  options~ : Options = Options::default(),
) -> Document raise ConvertError {
  let out = Writer(options)
  guard data.length() <= options.max_input_bytes else {
    raise Limit("input bytes")
  }
  let format = render_bytes(out, data, name, 0)
  out.finish(format)
}

///|
/// Convert decoded Unicode directly, without re-encoding as UTF-8.
///
/// ```mbt check
/// test {
///   inspect(@lib.convert_text("Hello", name="notes.txt").content, content="Hello")
/// }
/// ```
pub fn convert_text(
  text : String,
  name~ : String = "",
  options~ : Options = Options::default(),
) -> Document raise ConvertError {
  let out = Writer(options)
  if text.length() > options.max_input_bytes ||
    (
      text.length() > options.max_input_bytes / 3 &&
      @utf8.encode(text).length() > options.max_input_bytes
    ) {
    raise Limit("input bytes")
  }
  let format = render_source(out, text, hint(name, options.format), name)
  out.finish(format)
}

///|
/// Read from the current position to EOF. The reader stays open.
///
/// ```mbt check
/// async test {
///   let input = @io.MemoryReader(w => w.write(b"hello"))
///   inspect(@lib.convert_reader(input).content, content="hello")
/// }
/// ```
pub async fn convert_reader(
  reader : &@io.BinaryReader,
  name~ : String = "",
  options~ : Options = Options::default(),
) -> Document raise ConvertError {
  let buf = @buffer.Buffer()
  while (reader.read() catch { e => raise Io("\{Repr(e)}") }) is Some(part) {
    guard part.length() <= options.max_input_bytes - buf.length() else {
      raise Limit("input bytes")
    }
    buf.write_bytesview(part)
  }
  convert_bytes(buf.to_bytes(), name~, options~)
}

///|
/// Open one local file for reading. The CLI owns all output paths.
/// To collect relative images in standalone markup, opt into local image
/// reads as well as choosing an image output mode. Network links are never read.
///
/// ```mbt check
/// async test {
///   let dir = @fs.tmpdir(prefix="markitdown")
///   defer @fs.remove(dir, recursive=true)
///   @fs.write_text(dir + "/test.txt", "hello")
///   inspect(@lib.convert_file(dir + "/test.txt").content, content="hello")
/// }
/// ```
pub async fn convert_file(
  path : String,
  options~ : Options = Options::default(),
  read_local_images~ : Bool = false,
) -> Document raise ConvertError {
  let file = @fs.open(path, mode=ReadOnly) catch {
    e => raise Io(e.to_string())
  }
  defer file.close()
  if file.kind() is Regular {
    let size = file.size() catch { e => raise Io(e.to_string()) }
    guard size <= options.max_input_bytes.to_int64() else {
      raise Limit("input bytes")
    }
    let data = file.read_exactly(size.to_int()) catch {
      e => raise Io("\{Repr(e)}")
    }
    let doc = convert_bytes(data, name=path, options~)
    if read_local_images {
      local_images(path, doc, options)
    } else {
      doc
    }
  } else {
    convert_reader(file, name=path, options~)
  }
}
