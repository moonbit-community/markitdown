///|
fn archive(entries : Array[(String, String)]) -> Bytes raise {
  let archive = @zip.Archive()
  for entry in entries {
    archive.insert(entry.0, @utf8.encode(entry.1), compression=Deflate)
  }
  @zip.write(archive)
}

///|
test "ZIP handles deflate, empty entries and nested media without host paths" {
  let data = archive([
    ("z.txt", "Last"),
    ("alpha/page.html", "<p>First</p><img alt='demo' src='pic.png'>"),
    ("blank.txt", ""),
  ])
  let doc = @lib.convert_bytes(data)
  inspect(doc.format, content="zip")
  assert_true(doc.content.contains("First"))
  assert_true(doc.content.contains("demo"))
  assert_true(doc.content.has_suffix("Last"))
  inspect(doc.spans.length(), content="3")
  let options = @lib.Options::{
    ..@lib.Options::default(),
    max_expanded_bytes: 4,
  }
  try @lib.convert_bytes(data, options~) catch {
    Limit(_) => ()
    e => raise e
  } noraise {
    _ => fail("ZIP expansion exceeded limit")
  }
}

///|
test "ZIP rejects ambiguous or unsafe paths" {
  for
    entries in [
      [("a.txt", "A"), ("a.txt", "B")],
      [("../x", "C")],
      [("C:\\temp\\note", "D")],
    ] {
    let data = archive(entries)
    try @lib.convert_bytes(data) catch {
      Invalid(_) => ()
      e => raise e
    } noraise {
      _ => fail("invalid ZIP path")
    }
  }
}

///|
test "EPUB follows package-relative spine order, missing items are reported" {
  let doc = @lib.convert_bytes(
    archive([
      (
        "META-INF/container.xml", "<container><rootfile full-path='OPS/Book.opf'/></container>",
      ),
      (
        "OPS/Book.opf", "<package><metadata><title>My Book</title><creator>Li</creator><creator>Xu</creator><description>&lt;p&gt;Summary&lt;/p&gt;</description></metadata><manifest><item id='b' href='b.xhtml'/><item id='a' href='a%20file.xhtml'/></manifest><spine><itemref idref='b'/><itemref idref='lost'/><itemref idref='a'/></spine></package>",
      ),
      ("OPS/a file.xhtml", "<html><p>Last</p></html>"),
      ("OPS/b.xhtml", "<html><p>First</p></html>"),
    ]),
  )
  inspect(
    doc.content,
    content="# My Book\n\n**Authors:** Li, Xu\n\nSummary\n\nFirst\n\nLast",
  )
  inspect(doc.metadata["title"], content="My Book")
  inspect(doc.metadata["creator"], content="Li, Xu")
  inspect(doc.warnings.length(), content="1")
  assert_eq(doc.spans.map(s => s.source), [
    "OPS/Book.opf", "OPS/b.xhtml", "OPS/a file.xhtml",
  ])
}

///|
test "XML and Atom preserve titles, links, dates and HTML content" {
  let xml =
    #|<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom">
    #|<title>News</title><entry><title>Today</title><link href="https://example.org"/><updated>2026</updated>
    #|<content type="html">&lt;b&gt;Details&lt;/b&gt;</content></entry></feed>
  let doc = @lib.convert_text(xml)
  inspect(
    doc.content,
    content="# News\n\n## [Today](https://example.org)\n\n2026\n\n**Details**",
  )
}
