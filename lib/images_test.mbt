///|
test "notebook attachments stay with their cells and deduplicate across outputs" {
  let input =
    #|{"cells":[{"cell_type":"markdown","source":"![icon](attachment:a.gif)","attachments":{"a.gif":{"image/gif":"R0lGODlhAQABAAAAAA=="}}},{"cell_type":"code","source":"42","outputs":[{"data":{"image/gif":"R0lGODlhAQABAAAAAA==","text/plain":"42"}}]}],"nbformat":4}
  let doc = @lib.convert_text(input, name="n.ipynb", options={
    ..@lib.Options::default(),
    images: External("assets"),
  })
  inspect(doc.assets.length(), content="1")
  assert_true(doc.content.contains("![icon](assets/image01.gif)"))
  assert_true(doc.content.contains("![Output](assets/image01.gif)"))
  let first = doc.spans[0]
  inspect(
    doc.content[first.start:first.end],
    content="![icon](assets/image01.gif)",
  )
}

///|
async test "local image access is explicit and confined to the source directory" {
  let dir = @fs.tmpdir(prefix="markitdown-test")
  defer @fs.remove(dir, recursive=true)
  let input = dir + "/input"
  @fs.mkdir(input)
  let data = b"GIF89a\x01\x00\x01\x00\x00\x00\x00"
  let outside = dir + "/input-private"
  @fs.mkdir(outside)
  @fs.write_binary(outside + "/private.gif", data)
  @fs.symlink(target=outside, input + "/link")
  @fs.write_binary(input + "/a b.gif", data)
  let file = input + "/note.md"
  let markdown =
    #|![a](a%20b.gif) ![b](a%20b.gif)
    #|![outside](../input-private/private.gif) ![link](link/private.gif) ![remote](https://example.org/pic.gif)
    #|`![example](a%20b.gif)`
    #|```
    #|![example](a%20b.gif)
    #|```
  @fs.write_text(file, markdown)
  let options = @lib.Options::{
    ..@lib.Options::default(),
    images: External("assets"),
  }
  inspect(@lib.convert_file(file, options~).assets.length(), content="0")
  let doc = @lib.convert_file(file, options~, read_local_images=true)
  inspect(doc.assets.length(), content="1")
  assert_true(
    doc.content.contains("![a](assets/image01.gif) ![b](assets/image01.gif)"),
  )
  assert_true(
    doc.content.contains(
      "![outside](../input-private/private.gif) ![link](link/private.gif) ![remote](https://example.org/pic.gif)",
    ),
  )
  inspect(doc.content.split("![example](a%20b.gif)").count(), content="3")
}

///|
async test "generated image URLs are not reopened as input files" {
  let dir = @fs.tmpdir(prefix="markitdown")
  defer @fs.remove(dir, recursive=true)
  @fs.mkdir(dir + "/assets")
  @fs.write_binary(dir + "/assets/image01.gif", b"GIF89a-stale")
  @fs.write_text(
    dir + "/input.html",
    "<img src='data:image/gif;base64,R0lGODlhAQABAAAAAA=='>",
  )
  let doc = @lib.convert_file(dir + "/input.html", read_local_images=true, options={
    ..@lib.Options::default(),
    images: External("assets"),
  })
  inspect(doc.assets.length(), content="1")
  assert_false(doc.assets[0].data.has_suffix(b"stale"))
  inspect(doc.content, content="![](assets/image01.gif)")
}
