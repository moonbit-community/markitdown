///|
test "HTML preserves inline boundaries, entities and block structure" {
  let source =
    #|<!doctype html><head><title>About</title></head>
    #|<body><h1>Title &amp; co</h1><script>x()</script>
    #|<p>Hello <b>friend</b>, <em>welcome</em>!</p>
    #|<p hidden>internal</p><ul><li>one<ol start="3"><li>sub</li></ol></li><li>two</li></ul>
    #|<pre><code class="language-lua">x = 2
    #|  print(x)</code></pre></body>
  let doc = @lib.convert_text(source)
  inspect(doc.metadata["title"], content="About")
  inspect(
    doc.content,
    content=(
      #|# Title & co
      #|
      #|Hello **friend**, *welcome*!
      #|
      #|- one
      #|  3. sub
      #|- two
      #|
      #|```lua
      #|x = 2
      #|  print(x)
      #|```
    ),
  )
}

///|
test "HTML links, unsafe schemes and untrusted image input" {
  let source =
    #|<p><a href="HTTPS://example.org/a b(1)">link</a> and <a href="java&#x73;cript:go()">text</a></p>
    #|<img alt="chart" src="data:image/png;base64,AQID"><a href="file:///private">local</a>
  let doc = @lib.convert_text(source)
  inspect(
    doc.content,
    content="[link](HTTPS://example.org/a%20b%281%29) and text\n\nchartlocal",
  )
  assert_true(doc.assets.is_empty())
}

///|
test "table spans keep subsequent columns aligned" {
  let source =
    #|<table><thead><tr><th rowspan="2">Item</th><th colspan="2">Stats</th></tr></thead>
    #|<tbody><tr><td>A|B</td><td>x<br>y</td></tr></tbody></table>
  inspect(
    @lib.convert_text(source, name="t.html").content,
    content=(
      #|| Item | Stats |  |
      #|| --- | --- | --- |
      #||  | A\|B | x  <br>y |
    ),
  )
}
