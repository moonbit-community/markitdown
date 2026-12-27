///|
fn tiff_info(tiff : BytesView, fields : Map[String, String]) -> (Int32, Int32) {
  let little = tiff.has_prefix(b"II*\x00")
  if !little && !tiff.has_prefix(b"MM\x00*") {
    return (0, 0)
  }
  fn word(b : BytesView) -> Int32 {
    match b {
      [u16le(n), ..] if little => n.reinterpret_as_int()
      [u16be(n), ..] => n.reinterpret_as_int()
      _ => -1
    }
  }
  fn offset(b : BytesView) -> Int32 {
    match b {
      [u32le(n), ..] if little => n.reinterpret_as_int()
      [u32be(n), ..] => n.reinterpret_as_int()
      _ => -1
    }
  }
  let start = offset(tiff[4:])
  guard start >= 8 && start < tiff.length() else { return (0, 0) }
  let entries = word(tiff[start:])
  let mut width = 0
  let mut height = 0
  for i in 0..<entries {
    let pos = start + 2 + 12 * i
    if pos + 12 > tiff.length() {
      break
    }
    let field = tiff[pos:pos + 12]
    let typ = word(field[2:])
    if typ is (3 | 4) && offset(field[4:]) == 1 {
      let n = if typ == 3 { word(field[8:]) } else { offset(field[8:]) }
      match word(field) {
        256 => width = n
        257 => height = n
        _ => ()
      }
    }
    if typ != 2 {
      continue
    }
    let key = match word(field) {
      0x010e => "description"
      0x010f => "make"
      0x0110 => "model"
      0x0132 => "date"
      0x013b => "artist"
      0x8298 => "copyright"
      _ => continue
    }
    let n = offset(field[4:])
    let from = if n <= 4 { pos + 8 } else { offset(field[8:]) }
    if n > 0 && from >= 0 && from <= tiff.length() - n {
      fields[key] = @utf8.decode_lossy(tiff[from:from + n])
        .trim(chars="\u{0} ")
        .to_owned()
    }
  }
  (width, height)
}

///|
fn image_size(
  data : BytesView,
  kind : String,
  fields : Map[String, String],
) -> (Int32, Int32) raise ConvertError {
  guard binary_format(data) == Some(kind) else {
    raise Invalid("\{kind} header")
  }
  match kind {
    "tiff" => return tiff_info(data, fields)
    "bmp" =>
      match data[14:] {
        [u32le(12), u16le(w), u16le(h), ..] =>
          return (w.reinterpret_as_int(), h.reinterpret_as_int())
        [u32le(size), u32le(w), u32le(h), ..] if size >= 40 =>
          return (w.reinterpret_as_int(), h.reinterpret_as_int().abs())
        _ => ()
      }
    "png" =>
      if data[8:] is [u32be(13), b'I', b'H', b'D', b'R', u32be(w), u32be(h), ..] {
        return (w.reinterpret_as_int(), h.reinterpret_as_int())
      }
    "gif" =>
      if data[6:] is [u16le(w), u16le(h), ..] {
        return (w.reinterpret_as_int(), h.reinterpret_as_int())
      }
    "webp" => {
      let chunk = data[12:16]
      if chunk == b"VP8X" && data[24:] is [u24le(w), u24le(h), ..] {
        return (1 + w.reinterpret_as_int(), 1 + h.reinterpret_as_int())
      }
      if chunk == b"VP8 " &&
        data[23:] is [0x9d, 0x01, 0x2a, u16le(w), u16le(h), ..] {
        return (
          w.reinterpret_as_int() & 0x3fff,
          h.reinterpret_as_int() & 0x3fff,
        )
      }
      if chunk == b"VP8L" && data[20:] is [0x2f, u32le(bits), ..] {
        return (
          1 + (bits.reinterpret_as_int() & 0x3fff),
          1 + ((bits.reinterpret_as_int() >> 14) & 0x3fff),
        )
      }
    }
    "jpeg" => {
      let mut pos = 2
      while data[pos:] is [0xff, marker, u16be(length), ..] {
        let size = length.reinterpret_as_int()
        if marker == 0xff {
          pos += 1
          continue
        }
        if size < 2 || pos + 2 + size > data.length() || marker == 0xda {
          break
        }
        let segment = data[pos + 4:pos + 2 + size]
        if marker == 0xe1 && segment.has_prefix(b"Exif\x00\x00") {
          ignore(tiff_info(segment[6:], fields))
        }
        if marker >= 0xc0 &&
          marker <= 0xcf &&
          marker != 0xc4 &&
          marker != 0xc8 &&
          marker != 0xcc &&
          segment is [_, u16be(h), u16be(w), ..] {
          return (w.reinterpret_as_int(), h.reinterpret_as_int())
        }
        pos += 2 + size
      }
    }
    _ => ()
  }
  raise Invalid("missing \{kind} dimensions")
}

///|
fn wav_info(
  data : BytesView,
  fields : Map[String, String],
) -> Unit raise ConvertError {
  guard binary_format(data) == Some("wav") else { raise Invalid("WAV header") }
  let mut pos = 12
  let mut per_second = 0
  let mut bytes = 0
  while data[pos + 4:] is [u32le(n), ..] {
    let size = n.reinterpret_as_int()
    guard size >= 0 && size <= data.length() - pos - 8 else {
      raise Invalid("WAV chunk")
    }
    let id = data[pos:pos + 4]
    let chunk = data[pos + 8:pos + 8 + size]
    if id == b"fmt " &&
      chunk
      is [
        u16le(_),
        u16le(channels),
        u32le(hz),
        u32le(rate),
        u16le(_),
        u16le(bits),
        ..,
      ] {
      fields["channels"] = channels.to_string()
      fields["sample_rate"] = "\{hz} Hz"
      fields["bit_depth"] = "\{bits} bits"
      per_second = rate.reinterpret_as_int()
    } else if id == b"data" {
      bytes += size
    }
    pos += 8 + size + (size & 1)
  }
  guard per_second > 0 else { raise Invalid("WAV format chunk") }
  fields["duration"] = "\{bytes.to_double() / per_second.to_double()} s"
}

///|
fn synchsafe(data : BytesView) -> Int32 {
  let mut size = 0
  for b in data {
    if b >= 128 {
      return -1
    }
    size = (size << 7) | b.to_int()
  }
  size
}

///|
fn mp3_info(
  data : BytesView,
  fields : Map[String, String],
) -> Unit raise ConvertError {
  guard data.has_prefix(b"ID3") && data.length() >= 10 else {
    if data is [0xff, bits, ..] && (bits.to_int() & 0xe0) == 0xe0 {
      return
    }
    raise Invalid("MP3 header")
  }
  let length = synchsafe(data[6:10])
  guard length >= 0 && length <= data.length() - 10 else {
    raise Invalid("ID3 size")
  }
  let version = data[3]
  fields["id3"] = "2.\{version.to_int()}"
  if version != 3 && version != 4 {
    return
  }
  let mut tag = data[10:10 + length]
  while tag.length() >= 10 && tag[0] != 0 {
    let size = if version == 4 {
      synchsafe(tag[4:8])
    } else if tag[4:] is [u32be(n), ..] {
      n.reinterpret_as_int()
    } else {
      break
    }
    if size < 1 || size > tag.length() - 10 {
      break
    }
    let id = tag[:4]
    let value = tag[11:10 + size]
    let charset = match tag[10] {
      0 => "iso-8859-1"
      1 => "utf-16"
      2 => "utf-16be"
      _ => "utf-8"
    }
    tag = tag[10 + size:]
    let key = match id {
      b"TIT2" => "title"
      b"TPE1" => "artist"
      b"TALB" => "album"
      b"TDRC" | b"TYER" => "date"
      b"TCON" => "genre"
      b"TRCK" => "track"
      _ => continue
    }
    let s = decode(value, Some(charset)) catch { _ => continue }
    fields[key] = s.trim(chars="\u{0} ").to_owned()
  }
}

///|
fn atom(data : BytesView, tag : Bytes) -> BytesView? raise ConvertError {
  for rest = data; rest.length() >= 8; {
    guard rest is [u32be(size), ..] else { break }
    let (header, length) = match size {
      0 => (8, rest.length())
      1 => {
        guard rest[8:] is [u64be(n), ..] && n <= rest.length().to_uint64() else {
          raise Invalid("M4A extended atom length")
        }
        (16, n.to_int())
      }
      _ => (8, size.reinterpret_as_int())
    }
    guard length >= header && length <= rest.length() else {
      raise Invalid("M4A atom length")
    }
    if rest[4:8] == tag {
      return Some(rest[header:length])
    }
    continue rest[length:]
  }
  None
}

///|
fn m4a_info(
  data : BytesView,
  fields : Map[String, String],
) -> Unit raise ConvertError {
  guard data[4:8] == b"ftyp" &&
    atom(data, b"moov") is Some(movie) &&
    atom(movie, b"mvhd") is Some(header) else {
    raise Invalid("M4A movie header")
  }
  // mvhd version 1 widens the two timestamps and duration to 64 bits.
  if header.get(0) == Some(0) &&
    header[12:] is [u32be(scale), u32be(duration), ..] &&
    scale != 0 &&
    duration != 0xffffffff {
    fields["duration"] = "\{duration.to_double() / scale.to_double()} s"
  } else if header.get(0) == Some(1) &&
    header[20:] is [u32be(scale), u64be(duration), ..] &&
    scale != 0 &&
    duration != 0xffffffffffffffff {
    fields["duration"] = "\{duration.to_double() / scale.to_double()} s"
  }
  if atom(movie, b"udta") is Some(user) &&
    atom(user, b"meta") is Some(meta) &&
    atom(meta[4:], b"ilst") is Some(tags) {
    for
      (tag, key) in [
        (b"\xa9nam", "title"),
        (b"\xa9ART", "artist"),
        (b"\xa9alb", "album"),
        (b"\xa9day", "date"),
        (b"\xa9gen", "genre"),
      ] {
      if atom(tags, tag) is Some(item) &&
        atom(item, b"data") is Some(value) &&
        value is [u32be(1), u32be(_), ..] {
        fields[key] = @utf8.decode_lossy(value[8:])
      }
    }
  }
}

///|
fn is_audio(format : String) -> Bool {
  format is ("wav" | "mp3" | "m4a")
}

///|
/// Append a locally supplied transcript to an audio document. Other formats
/// pass through without invoking the recognizer, including in mixed batches.
pub async fn Document::with_transcript(
  self : Document,
  transcribe : async () -> String,
  max_output_chars~ : Int32 = Options::default().max_output_chars,
) -> Document {
  if !is_audio(self.format) {
    return self
  }
  let text = transcribe().trim()
  if text.is_empty() {
    return { ..self, warnings: self.warnings + ["No speech detected"], }
  }
  let out = Writer({ ..Options::default(), max_output_chars, })
  out.append(self.content)
  out.block("## Transcript")
  let start = out.length
  out.block(text)
  out.mark(start, "transcript")
  { ..self, content: out.buf.to_string(), spans: self.spans + out.spans, }
}

///|
fn render_media(
  out : Writer,
  data : Bytes,
  kind : String,
) -> Unit raise ConvertError {
  let fields : Map[String, String] = {
    "format": kind.to_upper(),
    "size": "\{data.length()} bytes",
  }
  match kind {
    "wav" => wav_info(data, fields)
    "mp3" => mp3_info(data, fields)
    "m4a" => m4a_info(data, fields)
    _ => {
      let (w, h) = image_size(data, kind, fields)
      guard w > 0 && h > 0 else { raise Invalid("image dimensions") }
      fields["dimensions"] = "\{w} × \{h}"
      out.block(out.image(data, ""))
    }
  }
  for key, value in fields {
    out.metadata[key] = value
    out.block("**\{key}** \{compact(value)}")
  }
}
