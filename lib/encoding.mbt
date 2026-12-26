///|
fn declared_charset(data : BytesView) -> String? {
  let lead = @utf8.decode_lossy(data[:2048]).trim_start().to_lower()
  guard lead.has_prefix("<") else { return None }
  // A font's charset or an XML element named "encoding" describes content.
  // Only the declaration or an HTML meta tag can set the byte encoding.
  for tag in lead.split("<") {
    let tag = tag[:tag.find(">").unwrap_or(tag.length())]
    let key = if tag.has_prefix("?xml ") {
      "encoding"
    } else if tag.has_prefix("meta ") || tag.has_prefix("meta\n") {
      "charset"
    } else {
      continue
    }
    if tag.after(key) is Some(tail) &&
      tail.trim_start().strip_prefix("=") is Some(value) {
      let label = value.trim_start(chars=" \t\"'")
      let end = label
        .find_by(c => {
          !(c.is_ascii_alphabetic() ||
          c.is_ascii_digit() ||
          c == '-' ||
          c == '_' ||
          c == '.')
        })
        .unwrap_or(label.length())
      if end > 0 && end <= 50 {
        return Some(label[:end].to_owned())
      }
    }
  }
  None
}

///|
fn decode(data : BytesView, charset : String?) -> String raise ConvertError {
  let label = if charset is Some(c) {
    c.trim().to_lower().to_owned()
  } else if data.has_prefix(b"\xff\xfe") {
    "utf-16le"
  } else if data.has_prefix(b"\xfe\xff") {
    "utf-16be"
  } else if data.has_prefix(b"\xef\xbb\xbf") {
    "utf-8"
  } else {
    declared_charset(data).unwrap_or("")
  }
  if label == "utf-16" || label == "utf-16le" || label == "utf-16be" {
    let be = label == "utf-16be" ||
      (label == "utf-16" && data.has_prefix(b"\xfe\xff"))
    return @utf16.decode(
      data,
      ignore_bom=true,
      endianness=if be { Big } else { Little },
    ) catch {
      _ => raise Invalid("malformed UTF-16")
    }
  }
  if data[:8192].find(b"\x00") is Some(_) {
    raise Unsupported("binary data (use -x or -c to specify the input)")
  }
  if label == "" || label == "utf-8" || label == "utf8" {
    return @utf8.decode(data, ignore_bom=true) catch {
      _ => {
        if label != "" {
          raise Invalid("malformed UTF-8")
        }
        match @encoding.decode(data.to_owned(), "windows-1252") {
          Ok(s) => s
          Err(_) => raise Invalid("unknown encoding")
        }
      }
    }
  }
  match @encoding.decode(data.to_owned(), label) {
    Ok(s) => s
    Err(_) => raise Unsupported("charset \{label}")
  }
}
