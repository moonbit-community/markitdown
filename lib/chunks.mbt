///|
/// A contiguous Markdown slice, with UTF-16 offsets and intersecting source labels.
#derive(ToJson)
pub struct Chunk {
  text : String
  start : Int32
  end : Int32
  sources : Array[String]
}

///|
fn split_at(text : String, start : Int32, size : Int32) -> Int32 {
  if text.length() - start <= size {
    return text.length()
  }
  let mut end = start + size
  if text[end].is_trailing_surrogate() {
    end -= 1
  }
  let slice = text[start:end]
  for sep in ["\n\n", "\n", " "] {
    if slice.rev_find(sep) is Some(pos) && pos >= size / 2 {
      return start + pos + sep.length()
    }
  }
  end
}

///|
/// Prefer paragraph and line breaks. Chunks concatenate to the original
/// Markdown, and a non-BMP character is never split across two chunks.
///
/// ```mbt check
/// test {
///   let d = @lib.convert_text("123🌙456")
///   inspect(
///     d.chunks(max_chars=4).map(c => c.text).join("|"),
///     content="123|🌙45|6",
///   )
/// }
/// ```
pub fn Document::chunks(
  self : Document,
  max_chars~ : Int32 = 2000,
) -> Array[Chunk] raise ConvertError {
  guard max_chars >= 2 else {
    raise Invalid("chunk size must be at least 2 UTF-16 code units")
  }
  let spans = self.spans.copy()
  spans.sort_by_key(span => span.start)
  let active : Array[Span] = []
  let chunks = []
  let mut index = 0
  let mut start = 0
  while start < self.content.length() {
    let end = split_at(self.content, start, max_chars)
    while index < spans.length() && spans[index].start < end {
      active.push(spans[index])
      index += 1
    }
    let sources = []
    active.retain(span => span.end > start)
    for span in active {
      sources.push(span.source)
    }
    chunks.push({
      text: self.content[start:end].to_owned(),
      start,
      end,
      sources,
    })
    start = end
  }
  chunks
}
