///|
test "link titles preserve quotes without closing the destination" {
  let source =
    #|<p><a href="book" title='Part "A"'>Read</a></p>
  let doc = @lib.convert_text(source)
  inspect(doc.content, content="[Read](book \"Part \\\"A\\\"\")")
}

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
test "HTML collapses whitespace across inline elements outside Markdown delimiters" {
  let source =
    #|<p><span>Hello </span><span>world</span></p>
    #|<p>One<span><em>  two </em></span><a href="next"> three </a>four.</p>
    #|<p>   <b> Start </b><span> </span> <i>end </i>  </p>
    #|<p>left<span> <span hidden>skip</span></span>right<br/>  next</p>
    #|<p><span>月</span><span>兔</span><span>!</span></p>
  inspect(
    @lib.convert_text(source).content,
    content=(
      #|Hello world
      #|
      #|One *two* [three](next) four.
      #|
      #|**Start** *end*
      #|
      $|left right\{"  "}
      #|next
      #|
      #|月兔!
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
test "HTML lazy images prefer an external URL unless retaining embedded bytes" {
  let source =
    #|<p><img src=" " data-src="a.jpg" alt="A"></p>
    #|<p><img src="b.jpg" data-src="other" alt="B"></p>
    #|<p><img src="data:image/gif;base64,R0lGODlhAQABAAAAAA==" data-src="c.jpg" alt="C"></p>
  let doc = @lib.convert_text(source, name="page.html")
  inspect(doc.content, content="![A](a.jpg)\n\n![B](b.jpg)\n\n![C](c.jpg)")
  let embedded = @lib.convert_text(source, name="page.html", options={
    ..@lib.Options::default(),
    images: Inline,
  })
  assert_true(
    embedded.content.contains(
      "![C](data:image/gif;base64,R0lGODlhAQABAAAAAA==)",
    ),
  )
}

///|
test "HTML article links resolve against the response URL and base element" {
  let doc = @lib.convert_text(
    "<html><head><base href='../docs/'></head><body><nav>Skip</nav><main><h1>Doc</h1><a href='intro#new'>Start</a><img src='/img.png' alt='Demo'></main><footer>Skip</footer></body></html>",
    name="https://example.org/book/index.html?draft",
  )
  inspect(
    doc.content,
    content="# Doc\n\n[Start](https://example.org/docs/intro#new)![Demo](https://example.org/img.png)",
  )
  let hidden = @lib.convert_text(
    "<body><nav>Index</nav><section hidden><main>Private</main></section><p>Keep</p></body>",
  )
  assert_true(hidden.content.contains("Keep"))
  assert_false(hidden.content.contains("Private"))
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

///|
test "ignore simple hidden classes, keep conditional content" {
  let input =
    #|<style>.quiet, .aside { display: none !important } @media print { .interactive {display:none} }</style>
    #|<p class="a quiet">private</p><p class="aside">more</p><p class="interactive">visible</p>
  inspect(@lib.convert_text(input, name="page.html").content, content="visible")
}

///|
test "simple visibility rules honor importance and source order per property" {
  let input =
    #|<style>.off,.reset {display:none} .on, .reset {display:block}
    #|.force {visibility:hidden !important} .force {visibility:visible}</style>
    #|<p class="off" style="display:block">Inline</p>
    #|<p class="on off">Classes</p><p class="reset">Reset</p>
    #|<p class="force on" style="visibility:visible">hidden</p>
    #|<p class="off" style="visibility:visible">hidden</p>
    #|<p class="force" style="visibility:visible!important">Override</p>
    #|<p style="display:none;display:block">Last</p>
  inspect(
    @lib.convert_text(input, name="page.html").content,
    content="Inline\n\nClasses\n\nReset\n\nOverride\n\nLast",
  )
}

///|
test "multi-level headers retain the group of each column" {
  let input =
    #|<table><tr><th rowspan="2">Site</th><th colspan="2">Speed</th></tr>
    #|<tr><th>AM</th><th>PM</th></tr><tr><td>Bay</td><td>4</td><td>9</td></tr></table>
  let doc = @lib.convert_text(input, name="page.html")
  assert_true(doc.content.contains("| Site | Speed / AM | Speed / PM |"))
  assert_true(doc.content.contains("| Bay | 4 | 9 |"))
}
