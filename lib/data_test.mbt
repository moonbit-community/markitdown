///|
test "preserve nested tables and wide integers in structured data" {
  let doc = @lib.convert_text(
    "a:\n  b: 9007199254740993\n  c: R&D\n",
    name="input.yaml",
  )
  assert_true(doc.content.has_prefix("# a\n"))
  assert_true(doc.content.contains("| b | 9007199254740993 |"))
  assert_true(doc.content.contains("| c | R&D |"))
  let doc = @lib.convert_text("[a.b]\nname = 'MoonBit'\n", name="input.toml")
  assert_true(doc.content.contains("## b\n"))
  assert_true(doc.content.contains("| name | MoonBit |"))
}

///|
test "uniform XML rows become tables, mixed content stays in source order" {
  let doc = @lib.convert_text(
    "<r><item><a>1</a></item><item><a>2</a></item></r>",
    name="items.xml",
  )
  assert_true(doc.content.contains("| a |\n| --- |\n| 1 |\n| 2 |"))
  let source = "<r><!-- test --><b>bold</b> then text</r>"
  assert_true(@lib.convert_text(source, name="a.xml").content.contains(source))
}

///|
test "typed data and precision" {
  let doc = @lib.convert_text(
    (
      #|{"a":9007199254740993,"b":-1.00e+3}
    ),
  )
  inspect(doc.format, content="json")
  inspect(
    doc.content,
    content=(
      #|| Key | Value |
      #|| --- | --- |
      #|| a | 9007199254740993 |
      #|| b | -1.00e+3 |
    ),
  )
}

///|
test "unlabelled input uses consistent table rows and respects explicit hints" {
  let csv = "name,city\r\n\"Doe, Jane\",上海\r\n"
  let doc = @lib.convert_bytes(@utf8.encode(csv))
  inspect(doc.format, content="csv")
  inspect(
    doc.content,
    content="| name | city |\n| --- | --- |\n| Doe, Jane | 上海 |",
  )
  inspect(@lib.convert_text("a\tb\n1\t2").format, content="tsv")
  inspect(@lib.convert_text(csv, name="a.txt").format, content="txt")
  for
    text in [
      "Hello, world!\nGoodbye, world!", "a,b\n1,2\nnote", "a,b\n", "\"a,b\"\n\"c,d\"",
    ] {
    assert_eq(@lib.convert_text(text).format, "txt")
  }
}

///|
test "an HTML fragment or a subtitle cue can be read without a filename" {
  inspect(
    @lib.convert_text("<H2 class='title'>Hello</H2><p>Text</p>").content,
    content="## Hello\n\nText",
  )
  inspect(@lib.convert_text("<h10>Plain text").format, content="txt")
  let sample = "1\r\n00:00:00,000 --> 00:00:02,500\r\nWelcome\r\n"
  inspect(
    @lib.convert_text(sample).content,
    content="**00:00:00,000 --> 00:00:02,500**  \nWelcome",
  )
}

///|
test "ragged arrays, escaped delimiters and multiline fields" {
  let data = "a,b\r\n\"one,\ntwo\",hi|there\r\nlast\r\n"
  let doc = @lib.convert_text(data, name="data.CSV")
  inspect(
    doc.content,
    content=(
      #|| a | b |
      #|| --- | --- |
      #|| one,<br>two | hi\|there |
      #|| last |  |
    ),
  )
  let obj = @lib.convert_text("{\"a\":1}\n{\"b\":true}", name="rows.ndjson")
  inspect(
    obj.content,
    content=(
      #|| a | b |
      #|| --- | --- |
      #|| 1 |  |
      #||  | true |
    ),
  )
}

///|
test "typed conversion errors and limits" {
  try @lib.convert_text("{}", name="missing.ipynb") catch {
    Invalid(_) => ()
    e => raise e
  } noraise {
    _ => fail("not a notebook")
  }
  try @lib.convert_bytes(b"\x00\xfe\x01") catch {
    Unsupported(_) => ()
    e => raise e
  } noraise {
    _ => fail("binary input")
  }
  let limit = @lib.Options::{ ..@lib.Options::default(), max_input_bytes: 3, }
  try @lib.convert_text("你好", options=limit) catch {
    Limit(_) => ()
    e => raise e
  } noraise {
    _ => fail("input too large")
  }
  let small = @lib.Options::{ ..@lib.Options::default(), max_output_chars: 4, }
  try @lib.convert_text("x,y", name="a.csv", options=small) catch {
    Limit(_) => ()
    e => raise e
  } noraise {
    _ => fail("output too large")
  }
}

///|
test "BOM, charset override and filename hints" {
  let xml = b"<?xml version='1.0'?><font font-charset='x-symbol'>ok</font>"
  assert_true(@lib.convert_bytes(xml).content.contains("ok"))
  let html = b"<meta charset='gbk'><p>\xd6\xd0\xce\xc4</p>"
  inspect(@lib.convert_bytes(html, name="a.htm").content, content="中文")
  inspect(@lib.convert_bytes(b"\xff\xfeh\x00i\x00").content, content="hi")
  let options = @lib.Options::{
    ..@lib.Options::default(),
    charset: Some("gbk"),
  }
  inspect(
    @lib.convert_bytes(b"\xd6\xd0\xce\xc4", options~).content,
    content="中文",
  )
  let options = @lib.Options::{
    ..@lib.Options::default(),
    format: Some("text/tab-separated-values"),
  }
  inspect(
    @lib.convert_text("x\ty", name="rows.csv", options~).format,
    content="tsv",
  )
}

///|
test "record delimiters, future notebook cells and their neighbors" {
  let records = @lib.convert_text(
    "\u001e{\"name\":\"A\"}\n\ufeff{\"name\":\"B\"}",
    name="a.ndjson",
  )
  inspect(records.content, content="| name |\n| --- |\n| A |\n| B |")
  let doc = @lib.convert_text(
    (
      #|{"cells":[{"cell_type":"future","key":"keep me"},{"cell_type":"code","source":"next"}]}
    ),
    name="a.ipynb",
  )
  inspect(doc.warnings.length(), content="1")
  assert_true(doc.content.contains("keep me"))
  assert_true(doc.content.contains("next"))
  inspect(doc.spans.length(), content="2")
}

///|
test "notebook retains Markdown, source, output and cell offsets" {
  let doc = @lib.convert_text(
    (
      #|{"cells":[{"cell_type":"markdown","source":["# Title\n","🙂"]},{"cell_type":"code","source":"print('```')","outputs":[{"text":["ok\n"]}]}],"nbformat":4}
    ),
  )
  inspect(
    doc.content,
    content=(
      #|# Title
      #|🙂
      #|
      #|````
      #|print('```')
      #|````
      #|
      #|```text
      #|ok
      #|```
    ),
  )
  let first = doc.spans[0]
  inspect(doc.content[first.start:first.end], content="# Title\n🙂")
}
