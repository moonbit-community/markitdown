///|
fn mail_header(
  out : Writer,
  fields : Map[String, String],
) -> Unit raise ConvertError {
  let start = out.length
  let lines = []
  for
    name in [
      "Subject", "From", "To", "Cc", "Date", "Message-ID", "Parts", "Attachments",
    ] {
    let key = name.to_lower()
    if fields.get(key) is Some(value) && !value.is_empty() {
      out.metadata[key] = value
      lines.push("**\{name}:** " + compact(value))
    }
  }
  if !lines.is_empty() {
    let standalone = out.length == 0
    if standalone {
      out.block("# Email Message")
    }
    out.block(lines.join("  \n"))
    if standalone {
      out.block("## Content")
    }
    out.mark(start, "message headers")
  }
}

///|
fn render_msg(out : Writer, data : Bytes) -> Unit raise ConvertError {
  let message = @msg.parse(data) catch {
    e => raise Invalid("MSG: " + e.reason())
  }
  let env = message.envelope
  fn contact(address : String?, name : String?) -> String {
    if address is Some(s) && !s.trim().is_empty() {
      s
    } else {
      name.unwrap_or("")
    }
  }
  fn recipients(kind : String) -> String {
    env.recipients
    .iter()
    .filter(r => r.kind == kind)
    .map(r => contact(r.address, r.name))
    .filter(s => !s.trim().is_empty())
    .join(", ")
  }
  mail_header(out, {
    "subject": env.subject.unwrap_or(""),
    "from": contact(env.sender_address, env.sender_name),
    "to": recipients("to"),
    "cc": recipients("cc"),
  })
  let start = out.length
  if env.html is Some(s) && !s.trim().is_empty() {
    out.block(html_markdown(out, s, None))
  } else {
    out.block(env.text.unwrap_or(env.rtf_text.unwrap_or("")))
  }
  out.mark(start, "message body")
  for file in message.attachments {
    let start = out.length
    out.block(heading(2, file.filename.unwrap_or("Attachment")))
    out.attachment(
      file.data,
      file.filename.unwrap_or("Attachment"),
      file.media_type.unwrap_or("application/octet-stream"),
    )
    out.mark(start, file.filename.unwrap_or("attachment"))
  }
  for embedded in message.embedded {
    let start = out.length
    let nested = embedded.message.envelope
    out.block(heading(2, nested.subject.unwrap_or("Attached message")))
    out.block(nested.text.unwrap_or(nested.rtf_text.unwrap_or("")))
    out.mark(start, "attached message")
  }
}

///|
/// The message's filename is a display label only. Non-image attachments
/// are exported as inert binary files, never with a supplied extension.
fn Writer::attachment(
  self : Writer,
  data : Bytes,
  name : String,
  kind : String,
) -> Unit raise ConvertError {
  if image_type(data) is Some(_) {
    self.block(self.image(data, name))
  } else if self.options.images is External(prefix) {
    let url = self.asset(data, prefix, kind, "bin")
    self.block(link("Attachment (\{kind})", url))
  } else {
    self.block("Attachment (\{kind})")
  }
}

///|
fn unquote(data : BytesView) -> Bytes {
  let buf = @buffer.Buffer(capacity=data.length())
  for i = 0; i < data.length(); {
    if data[i] == b'=' && i + 1 < data.length() {
      if data[i + 1] == b'\n' {
        continue i + 2
      }
      if data[i + 1] == b'\r' && data.get(i + 2) == Some(b'\n') {
        continue i + 3
      }
      if i + 2 < data.length() {
        let high = hex_digit(data[i + 1])
        let low = hex_digit(data[i + 2])
        if high >= 0 && low >= 0 {
          buf.write_byte((high * 16 + low).to_byte())
          continue i + 3
        }
      }
    }
    buf.write_byte(data[i])
    continue i + 1
  }
  buf.to_bytes()
}

///|
fn hex_digit(c : Byte) -> Int32 {
  match c {
    b'0'..<=b'9' => c.to_int() - 48
    b'A'..<=b'F' => c.to_int() - 55
    b'a'..<=b'f' => c.to_int() - 87
    _ => -1
  }
}

///|
fn encoded_words(value : String) -> String {
  if !value.contains("=?") {
    return value
  }
  let buf = StringBuilder()
  for rest = value[:] {
    lexmatch rest {
      (
        re"=\?" +
        (re"[^? ]+" as charset) +
        re"\?" +
        (re"[QqBb]" as enc) +
        re"\?" +
        (re"[^?]+" as s) +
        re"\?=",
        before=prefix,
        after=tail,
      ) => {
        if buf.is_empty() || !prefix.trim().is_empty() {
          buf.write_view(prefix)
        }
        let data = if enc is ('B' | 'b') {
          @base64.decode(s) catch {
            _ => return value
          }
        } else {
          unquote(@utf8.encode(s.replace_all(old="_", new=" ")))
        }
        buf.write_string(
          decode(data, Some(charset.to_owned())) catch {
            _ => return value
          },
        )
        continue tail
      }
      _ => {
        buf.write_view(rest)
        break
      }
    }
  }
  buf.to_string()
}

///|
priv struct MimePart {
  fields : Map[String, String]
  kind : String
  params : Map[String, String]
  body : BytesView
}

///|
/// Tolerate stray spaces on the separator line. Searching for the next
/// double newline instead would silently consume the first paragraph.
fn mail_boundary(head : BytesView) -> (Int32, Int32) raise ConvertError {
  let mut start = 0
  let mut blank = true
  for i, byte in head {
    match byte {
      b'\n' => {
        if blank {
          return (start, i + 1)
        }
        start = i + 1
        blank = true
      }
      b'\r' | b' ' | b'\t' => ()
      _ => blank = false
    }
  }
  if head.find(b":") is None {
    return (0, 0)
  }
  raise Invalid("missing MIME header boundary")
}

///|
fn parse_part(bytes : BytesView) -> MimePart raise ConvertError {
  let head = bytes[:65536]
  let (length, offset) = mail_boundary(head)
  let fields = Map([])
  let mut key = ""
  for line in @utf8.decode_lossy(head[:length]).split("\n") {
    if (line.has_prefix(" ") || line.has_prefix("\t")) && !key.is_empty() {
      fields[key] = fields[key] + " " + line.trim().to_owned()
    } else if line.split_once(":") is Some((name, value)) {
      key = name.trim().to_lower().to_owned()
      fields[key] = value.trim().to_owned()
    }
  }
  let (kind, params) = @mime.parse_media_type(
    fields.get("content-type").unwrap_or("text/plain"),
  ) catch {
    _ => raise Invalid("malformed MIME type")
  }
  { fields, kind, params, body: bytes[offset:], }
}

///|
fn MimePart::decoded(self : MimePart) -> Bytes raise ConvertError {
  match self.fields.get("content-transfer-encoding").unwrap_or("").to_lower() {
    "base64" =>
      @base64.decode(@utf8.decode_lossy(self.body), ignore_whitespace=true) catch {
        _ => raise Invalid("invalid MIME base64")
      }
    "quoted-printable" => unquote(self.body)
    _ => self.body.to_owned()
  }
}

///|
fn MimePart::parts(
  self : MimePart,
  leaves : Array[MimePart],
  depth : Int32,
) -> Unit raise ConvertError {
  guard depth < 16 && leaves.length() < 1024 else {
    raise Limit("MIME structure")
  }
  if !self.kind.has_prefix("multipart/") {
    leaves.push(self)
    return
  }
  guard self.params.get("boundary") is Some(boundary) &&
    boundary.length() <= 200 &&
    !boundary.is_empty() else {
    raise Invalid("missing MIME boundary")
  }
  let marker = @utf8.encode("--" + boundary)
  let start = leaves.length()
  let mut pos = 0
  let mut begin = None
  while pos < self.body.length() {
    let line = self.body[pos:]
    let len = line.find(b"\n").unwrap_or(line.length())
    let next = pos + len + 1
    if line[:len].strip_prefix(marker) is Some(rest) &&
      (
        rest.is_empty() ||
        rest.has_prefix(b"\r") ||
        rest.has_prefix(b"--") ||
        rest.has_prefix(b" ") ||
        rest.has_prefix(b"\t")
      ) {
      if begin is Some(offset) {
        let raw = self.body[offset:pos]
        let body = raw
          .strip_suffix(b"\r\n")
          .unwrap_or(raw.strip_suffix(b"\n").unwrap_or(raw))
        parse_part(body).parts(leaves, depth + 1)
      }
      if rest.has_prefix(b"--") {
        begin = None
        break
      }
      begin = Some(next)
    }
    pos = next
  }
  if begin is Some(offset) {
    parse_part(self.body[offset:]).parts(leaves, depth + 1)
  }
  if leaves.length() == start {
    raise Invalid("empty MIME multipart")
  }
  if self.kind == "multipart/alternative" {
    let mut chosen = leaves[start]
    for item in leaves[start:] {
      if item.kind == "text/html" ||
        (item.kind == "text/plain" && chosen.kind != "text/html") {
        chosen = item
      }
    }
    let related = leaves[start:].filter(item => {
      item.kind.has_prefix("image/") && item.fields.contains("content-id")
    })
    while leaves.length() > start {
      ignore(leaves.pop())
    }
    leaves.push(chosen)
    leaves.append(related)
  }
}

///|
fn render_eml(
  out : Writer,
  data : Bytes,
  depth~ : Int32 = 0,
) -> Unit raise ConvertError {
  guard depth < 8 else { raise Limit("embedded messages") }
  let root = parse_part(data)
  if root.fields.is_empty() {
    out.warn("Message has no valid headers")
    out.block(fence(normalized_lines(decode(data, None)), "eml"))
    return
  }
  let parts = []
  root.parts(parts, 0)
  let fields = root.fields.map((_, v) => encoded_words(v))
  fields["parts"] = parts.length().to_string()
  let files = parts.filter(p => {
    p.fields
    .get("content-disposition")
    .unwrap_or("")
    .to_lower()
    .has_prefix("attachment")
  })
  if !files.is_empty() {
    fields["attachments"] = files.length().to_string()
  }
  mail_header(out, fields)
  let embedded : Map[String, MimePart] = Map([])
  let referenced : Set[String] = Set([])
  for part in parts {
    if part.fields.get("content-id") is Some(id) &&
      part.kind.has_prefix("image/") {
      embedded[id.trim(chars="<>").to_owned()] = part
    }
  }
  for i, part in parts {
    let start = out.length
    let (role, params) = @mime.parse_media_type(
      part.fields.get("content-disposition").unwrap_or("inline"),
    ) catch {
      _ => ("inline", Map([]))
    }
    let name = encoded_words(
      params.get("filename").unwrap_or(part.params.get("name").unwrap_or("")),
    )
    let attachment = role == "attachment" || !name.is_empty()
    if part.kind.has_prefix("image/") && part.fields.contains("content-id") {
      continue
    }
    if attachment {
      out.block(heading(2, if name == "" { "Attachment \{i+1}" } else { name }))
    }
    if part.kind.has_prefix("text/") {
      let body = normalized_lines(
        decode(part.decoded(), part.params.get("charset")),
      )
      if part.kind == "text/html" {
        out.block(
          html_markdown(
            out,
            body,
            Some((src, alt) => {
              if src.strip_prefix("cid:") is Some(id) &&
                embedded.get(id.to_owned()) is Some(image) {
                referenced.insert(id.to_owned())
                return out.image(image.decoded(), alt)
              }
              image_link(alt, src)
            }),
          ),
        )
      } else {
        out.block(body)
      }
    } else if part.kind == "message/rfc822" {
      let nested = part.decoded()
      out.charge(nested.length())
      let outer = out.metadata
      out.metadata = Map([])
      defer {
        out.metadata = outer
      }
      if !attachment {
        out.block("## Forwarded message")
      }
      render_eml(out, nested, depth=depth + 1)
    } else if out.options.images is External(_) ||
      (part.kind.has_prefix("image/") && out.options.images is Inline) {
      out.attachment(part.decoded(), name, part.kind)
    } else {
      out.block("Attachment (\{part.kind})")
    }
    out.mark(
      start,
      if name == "" {
        "part \{i+1} (\{part.kind})"
      } else {
        name
      },
    )
  }
  // Related images can precede the HTML part, or accompany a plain text
  // message without any cid: references.
  for id, image in embedded {
    if !referenced.contains(id) {
      out.block(
        out.image(image.decoded(), image.params.get("name").unwrap_or(id)),
      )
    }
  }
}
