///|
test "chunk boundaries preserve exact Markdown and source labels" {
  let doc = @lib.convert_text(
    "1\n00:00:00,000 --> 00:00:01,000\n🌞\n\n2\n00:00:01,000 --> 00:00:02,000\n🌙",
    name="a.srt",
  )
  for max_chars in 2..<=100 {
    let chunks = doc.chunks(max_chars~)
    assert_eq(chunks.map(c => c.text).join(""), doc.content)
    for c in chunks {
      assert_true(c.end > c.start && c.end - c.start <= max_chars)
      assert_eq(c.text, doc.content[c.start:c.end].to_owned())
      if c.text.contains("🌙") {
        assert_true(c.sources.contains(doc.spans[1].source))
      }
      if c.text.contains("🌞") {
        assert_true(c.sources.contains(doc.spans[0].source))
      }
    }
  }
}

///|
test "sniffed data treats ordinary bracketed text consistently" {
  inspect(@lib.convert_text("[INFO] Message").format, content="txt")
  inspect(
    @lib.convert_bytes(b"[INFO] Message").content,
    content="[INFO] Message",
  )
  try @lib.convert_text("[INFO]", name="bad.json") catch {
    Invalid(_) => ()
    e => raise e
  } noraise {
    _ => fail("explicit JSON requires valid input")
  }
}
