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

///|
test "long tables report contiguous logical records even across embedded newlines" {
  let doc = @lib.convert_text(
    "id,name\n1,\"a\nb\"\n2," + "🌙".repeat(600) + "\n3,y",
    name="a.csv",
  )
  assert_eq(doc.spans.map(s => s.source), ["csv records 1-3", "csv records 4-4"])
  assert_eq(doc.spans[0].end, doc.spans[1].start)
  assert_eq(doc.spans[1].end, doc.content.length())
  for chunk in doc.chunks(max_chars=100) {
    assert_false(chunk.sources.is_empty())
  }
}

///|
test "source ranges identify JSON rows and long rendered sections" {
  let data = @lib.convert_text("[{\"id\":1},{\"id\":2}]", name="array.json")
  assert_eq(data.spans[0].source, "json table rows 1-2")
  let doc = @lib.convert_text(
    "<h1>Intro</h1><p>" + "Long ".repeat(90) + "</p><h2>End</h2><p>Next</p>",
    name="page.html",
  )
  assert_eq(doc.spans.length(), 2)
  assert_true(doc.spans[0].source.contains("[Intro]"))
  assert_true(doc.spans[1].source.contains("[End]"))
  assert_eq(doc.spans[0].end, doc.spans[1].start)
}
