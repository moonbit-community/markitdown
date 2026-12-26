///|
test "media metadata, no content uploads or unrequested assets" {
  let gif = b"GIF89a\x02\x00\x08\x00\x00\x00\x00"
  let doc = @lib.convert_bytes(gif)
  inspect(doc.metadata["dimensions"], content="2 × 8")
  inspect(doc.assets.length(), content="0")
  let png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x04\x00\x00\x00\x08"
  let options = @lib.Options::{
    ..@lib.Options::default(),
    images: External("My Photos"),
  }
  let doc = @lib.convert_bytes(png, options~)
  assert_true(doc.content.contains("My%20Photos/image01.png"))
  assert_eq(doc.assets[0].data, png)
  let webp = b"RIFF\x16\x00\x00\x00WEBPVP8X\x0a\x00\x00\x00\x00\x00\x00\x00\x03\x00\x00\x04\x00\x00"
  inspect(@lib.convert_bytes(webp).metadata["dimensions"], content="4 × 5")
}

///|
async test "audio metadata and transcript ranges are preserved together" {
  let wav = b"RIFF\x26\x00\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00\x40\x1f\x00\x00\x80\x3e\x00\x00\x02\x00\x10\x00data\x02\x00\x00\x00\x00\x00"
  let doc = @lib.convert_bytes(wav)
  inspect(doc.metadata["sample_rate"], content="8000 Hz")
  inspect(doc.metadata["bit_depth"], content="16 bits")
  let spoken = doc.with_transcript(() => " A sentence. 🌙\n")
  let s = spoken.spans[0]
  assert_true(spoken.content.has_prefix(doc.content))
  assert_eq(spoken.content[s.start:s.end].to_owned(), "A sentence. 🌙")
  let other = @lib.convert_text("hello").with_transcript(() => {
    fail("unexpected audio callback")
  })
  assert_eq(other.content, "hello")
  let id3 = b"ID3\x04\x00\x00\x00\x00\x00\x0fTIT2\x00\x00\x00\x05\x00\x00\x03Test"
  inspect(@lib.convert_bytes(id3).metadata["title"], content="Test")
  let m4a = b"\x00\x00\x00\x0cftypM4A \x00\x00\x00\x24moov\x00\x00\x00\x1cmvhd\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x03\xe8\x00\x00\x05\xdc"
  inspect(@lib.convert_bytes(m4a).metadata["duration"], content="1.5 s")
}

///|
test "truncated media is not treated as a successful empty conversion" {
  for
    data in [
      b"RIFF\x00\x00\x00\x00WAVE", b"\xff\xd8\xff", b"ID3", b"\x89PNG\r\n\x1a\n",
    ] {
    try @lib.convert_bytes(data) catch {
      Invalid(_) => ()
      e => raise e
    } noraise {
      _ => fail("expected missing header")
    }
  }
}
