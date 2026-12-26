///|
fn declared_encoding(
  data : BytesView,
  charset : String?,
) -> @encoding.Encoding? raise ConvertError {
  if charset is Some(raw) && !raw.trim().is_empty() {
    let label = raw.trim().to_lower()
    return match label {
      "utf-16" if data.has_prefix(b"\xfe\xff") => Some(Utf16Be)
      "cp932" => Some(ShiftJis)
      "cp936" => Some(Gbk)
      "cp949" => Some(EucKr)
      "cp950" => Some(Big5)
      _ =>
        match @encoding.Encoding::from_label(label) {
          Some(enc) => Some(enc)
          None => raise Unsupported("charset \{raw}")
        }
    }
  }
  if @encoding.sniff_bom(data) is Some((enc, _)) {
    return Some(enc)
  }
  // Only prescan markup. A literal meta tag inside JSON is just text.
  for b in data[:1024] {
    match b {
      b' ' | b'\t' | b'\r' | b'\n' => continue
      b'<' | 0 => return @encoding.prescan_html(data[:2048], limit=2048)
      _ => break
    }
  }
  None
}

///|
fn decode(data : BytesView, charset : String?) -> String raise ConvertError {
  let declared = declared_encoding(data, charset)
  if !(declared is Some(Utf16Le | Utf16Be)) &&
    data[:8192].find(b"\x00") is Some(_) {
    raise Unsupported("binary data (use -x or -c to specify the input)")
  }
  let encoding = match declared {
    Some(enc) if enc != Utf8 => enc
    _ =>
      // Keep valid UTF-8 on the native fast path. Statistical detection is
      // only useful when no encoding was supplied and UTF-8 failed.
      try @utf8.decode(data, ignore_bom=true) catch {
        _ => {
          if declared is Some(_) {
            raise Invalid("malformed UTF-8")
          }
          let sample = data[:64 * 1024]
          let detector = @encoding.Detector::new()
          ignore(detector.feed(sample, last=sample.length() == data.length()))
          detector.guess(allow_utf8=false)
        }
      } noraise {
        text => return text
      }
  }
  match encoding.decode(data) {
    Ok(text) => text
    Err(e) => raise Invalid(e.to_string())
  }
}
