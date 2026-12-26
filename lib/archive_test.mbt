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
test "Atom keeps scoped text, summary, XHTML links and the alternate entry destination" {
  let xml =
    #|<a:feed xmlns:a="http://www.w3.org/2005/Atom" xmlns:x="http://www.w3.org/1999/xhtml" xml:base="../news/">
    #|<title>Other</title><a:title>News</a:title><a:subtitle>Latest</a:subtitle>
    #|<a:entry xml:base="posts/"><a:title>Build</a:title>
    #|<a:link rel="self" href="entry.xml"/><a:link rel="alternate" href="run"/>
    #|<a:summary>
    #|      Run &lt;job_id&gt;.
    #|
    #|      Check status.
    #|</a:summary>
    #|<a:content type="xhtml"><x:div><x:p>Read <x:a href="ref">this</x:a>.</x:p>
    #|<x:p xml:base="../"><x:strong>See</x:strong> <x:a href="docs">docs</x:a>.</x:p></x:div></a:content>
    #|</a:entry><a:entry><a:title>More</a:title><a:content type="text/html; charset=utf-8">&lt;i&gt;next&lt;/i&gt;</a:content></a:entry></a:feed>
  let doc = @lib.convert_text(xml, name="https://example.org/feeds/index.atom")
  assert_eq(@lib.convert_text(xml).format, "xml")
  assert_eq(@lib.convert_text("<feedback>choice").format, "txt")
  inspect(
    doc.content,
    content=(
      #|# News
      #|
      #|Latest
      #|
      #|## [Build](https://example.org/news/posts/run)
      #|
      #|Run <job_id>.
      #|
      #|Check status.
      #|
      #|Read [this](https://example.org/news/posts/ref).
      #|
      #|**See** [docs](https://example.org/news/docs).
      #|
      #|## More
      #|
      #|*next*
    ),
  )
}

///|
test "RSS keeps the description and full article without borrowing nested fields" {
  let xml =
    #|<rss xmlns:post="http://purl.org/rss/1.0/modules/content/"><channel>
    #|<title>Journal</title><item><title>Story</title><description>Short <![CDATA[<b>summary</b>]]></description>
    #|<post:encoded><p>Full &amp; <em>long</em>.</p><item>See more</item></post:encoded></item></channel></rss>
  inspect(
    @lib.convert_text(xml).content,
    content="# Journal\n\n## Story\n\nShort **summary**\n\nFull & *long*.\n\nSee more",
  )
}

///|
test "RSS 1.0 items belong to the RDF root" {
  let xml =
    #|<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/">
    #|<channel xml:base="about/"><title>News</title></channel>
    #|<item><title>Updates</title><link>today</link><description>Published</description></item>
    #|</rdf:RDF>
  let doc = @lib.convert_text(xml, name="https://example.org/feeds/news.rdf")
  inspect(
    doc.content,
    content="# News\n\n## [Updates](https://example.org/feeds/today)\n\nPublished",
  )
}

///|
test "RDF without a feed channel keeps its source" {
  let xml =
    #|<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
    #|<rdf:Description rdf:about="urn:record:7"><title>Entry</title></rdf:Description>
    #|</rdf:RDF>
  assert_true(@lib.convert_text(xml, name="data.rdf").content.contains(xml))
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
