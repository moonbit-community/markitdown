///|
test "Word equations preserve nested structure and distinguish inline and display math" {
  let src =
    #|<document xmlns:m="m"><body>
    #|<p><r><t>Given </t></r><m:oMath><m:sSubSup><m:e><m:r><m:t>𝑥</m:t></m:r></m:e><m:sub><m:r><m:t>i</m:t></m:r></m:sub><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSubSup></m:oMath></p>
    #|<p><m:oMathPara><m:oMath><m:f>
    #|<m:num><m:rad><m:deg><m:r><m:t>3</m:t></m:r></m:deg><m:e><m:r><m:t>a</m:t></m:r></m:e></m:rad></m:num>
    #|<m:den><m:d><m:dPr><m:begChr m:val="["/><m:endChr m:val="]"/></m:dPr><m:e><m:r><m:t>b+c</m:t></m:r></m:e></m:d></m:den>
    #|</m:f><m:r><m:t>=5%</m:t></m:r></m:oMath></m:oMathPara></p>
    #|<m:oMathPara><m:oMath><m:m>
    #|<m:mr><m:e><m:r><m:t>1</m:t></m:r></m:e><m:e><m:r><m:t>2</m:t></m:r></m:e></m:mr>
    #|<m:mr><m:e><m:r><m:t>3</m:t></m:r></m:e><m:e><m:r><m:t>4</m:t></m:r></m:e></m:mr>
    #|</m:m></m:oMath></m:oMathPara><m:oMath/>
    #|</body></document>
  let doc = @lib.convert_bytes(archive([("word/document.xml", src)]))
  inspect(
    doc.content,
    content=(
      #|Given $x_{i}^{2}$
      #|
      #|$$\frac{\sqrt[3]{a}}{\left[b+c\right]}=5\%$$
      #|
      #|$$\begin{matrix}1 & 2 \\ 3 & 4\end{matrix}$$
    ),
  )
}

///|
test "a binomial coefficient is a stack without a division bar" {
  let src =
    #|<document xmlns:q="m"><body><p><q:oMath><q:d><q:e><q:f>
    #|<q:fPr><q:type q:val="noBar"/></q:fPr>
    #|<q:num><q:r><q:t>n</q:t></q:r></q:num><q:den><q:r><q:t>k</q:t></q:r></q:den>
    #|</q:f></q:e></q:d></q:oMath></p></body></document>
  let doc = @lib.convert_bytes(archive([("word/document.xml", src)]))
  inspect(doc.content, content="$\\left(\\genfrac{}{}{0pt}{}{n}{k}\\right)$")
}

///|
test "PowerPoint math uses the equation in the drawing, once" {
  let src =
    #|<sld xmlns:a14="a14" xmlns:m="m"><spTree><sp><txBody><p>
    #|<r><t>Total </t></r><a14:m><m:oMath><m:nary>
    #|<m:naryPr><m:chr m:val="∑"/></m:naryPr>
    #|<m:sub><m:r><m:t>i=1</m:t></m:r></m:sub><m:sup><m:r><m:t>n</m:t></m:r></m:sup>
    #|<m:e><m:r><m:t>i</m:t></m:r></m:e></m:nary></m:oMath></a14:m>
    #|</p></txBody></sp></spTree></sld>
  let doc = @lib.convert_bytes(
    archive([
      (
        "ppt/presentation.xml", "<presentation xmlns:r='r'><sldIdLst><sldId r:id='s'/></sldIdLst></presentation>",
      ),
      (
        "ppt/_rels/presentation.xml.rels", "<Relationships><Relationship Id='s' Type='slide' Target='slide.xml'/></Relationships>",
      ),
      ("ppt/slide.xml", src),
    ]),
  )
  inspect(doc.content, content="## Slide 1\n\nTotal $\\sum_{i=1}^{n} i$")
}

///|
test "Word parts shared between sections are read once in their own scope" {
  let doc = @lib.convert_bytes(
    archive([
      (
        "word/document.xml",
        (
          #|<document xmlns:r="r"><body><p><t>Body</t></p><sectPr><headerReference r:id="h"/></sectPr><sectPr><headerReference r:id="h"/></sectPr></body></document>
        ),
      ),
      (
        "word/_rels/document.xml.rels", "<Relationships><Relationship Id='h' Type='header' Target='header.xml'/></Relationships>",
      ),
      (
        "word/header.xml", "<hdr xmlns:r='r'><p><hyperlink r:id='link'><r><t>Handbook</t></r></hyperlink></p></hdr>",
      ),
      (
        "word/_rels/header.xml.rels", "<Relationships><Relationship Id='link' Type='hyperlink' Target='https://example.org/manual' TargetMode='External'/></Relationships>",
      ),
      ("word/footer.xml", "<ftr><p><t>Orphan</t></p></ftr>"),
    ]),
  )
  inspect(
    doc.content,
    content="Body\n\n## Headers\n\n[Handbook](https://example.org/manual)",
  )
  assert_eq(doc.spans[1].source, "word/header.xml")
}

///|
test "unlabelled Word pictures use the shape name without exposing local filenames" {
  let doc = @lib.convert_bytes(
    archive([
      (
        "word/document.xml",
        (
          #|<document xmlns:r="r"><body>
          #|<p><drawing><docPr name="Picture 1" descr="C:\private\photo.png"/><blip r:embed="a"/></drawing></p>
          #|<p><drawing><docPr name="/home/user/file.png" title="Overview"/><blip r:embed="a"/></drawing></p>
          #|<p><r><drawing><docPr descr="North"/><blip r:embed="a"/></drawing></r><r><drawing><docPr descr="South"/><blip r:embed="a"/></drawing></r></p>
          #|</body></document>
        ),
      ),
      (
        "word/_rels/document.xml.rels", "<Relationships><Relationship Id='a' Type='image' Target='media/pic.png'/></Relationships>",
      ),
      ("word/media/pic.png", "data"),
    ]),
  )
  inspect(doc.content, content="Picture 1\n\nOverview\n\nNorth South")
  assert_eq(doc.assets.length(), 0)
}

///|
test "Word text boxes retain boundaries and are read once inside table cells" {
  let src =
    #|<document xmlns:w="w"><body>
    #|<p><r><AlternateContent><Choice><drawing><txbxContent>
    #|<sdt><sdtContent><p><pPr><pStyle w:val="Heading2"/></pPr><r><t>Author</t></r></p></sdtContent></sdt>
    #|</txbxContent></drawing></Choice><Fallback><pict><txbxContent><p><r><t>Duplicate</t></r></p></txbxContent></pict></Fallback></AlternateContent></r>
    #|<r><drawing><txbxContent><p/></txbxContent></drawing></r>
    #|<r><drawing><group>
    #|<txbxContent><p><r><t>Abstract</t></r></p></txbxContent>
    #|<txbxContent><p><r><t>Details</t></r></p></txbxContent>
    #|</group></drawing></r></p>
    #|<tbl><tr><tc><p><r><t>A</t></r><r><t>B</t></r><r><pict><txbxContent>
    #|<p><r><t>Note</t></r></p><p><r><t>More</t></r></p>
    #|</txbxContent></pict></r><r><t>After</t></r></p></tc></tr></tbl>
    #|</body></document>
  let doc = @lib.convert_bytes(archive([("word/document.xml", src)]))
  inspect(
    doc.content,
    content=(
      #|Author
      #|
      #|Abstract
      #|
      #|Details
      #|
      #|| AB<br>Note<br>More<br>After |
      #|| --- |
    ),
  )
}

///|
test "Word source ranges include list items and notes use their own relationships" {
  let doc = @lib.convert_bytes(
    archive([
      (
        "word/document.xml",
        (
          #|<document xmlns:w="w"><body><p><pPr><pStyle w:val="ListBullet"/></pPr><r><t>One</t></r></p><p><pPr><pStyle w:val="ListBullet"/></pPr><r><t>Two</t></r></p>
          #|<p><r><t>Last</t><footnoteReference w:id="3"/></r></p></body></document>
        ),
      ),
      (
        "word/footnotes.xml",
        (
          #|<footnotes xmlns:w="w" xmlns:r="r"><footnote w:id="3"><p><hyperlink r:id="ref"><r><t>Note</t></r></hyperlink></p></footnote></footnotes>
        ),
      ),
      (
        "word/_rels/footnotes.xml.rels",
        (
          #|<Relationships><Relationship Id="ref" Type="http://example.org/hyperlink" TargetMode="External" Target="https://example.org/footnote"/></Relationships>
        ),
      ),
      (
        "word/_rels/document.xml.rels",
        (
          #|<Relationships><Relationship Id="ref" Type="http://example.org/hyperlink" TargetMode="External" Target="https://example.org/main"/></Relationships>
        ),
      ),
    ]),
  )
  let snippets = doc.spans[:3]
    .to_owned()
    .map(s => doc.content[s.start:s.end].to_owned())
  inspect(snippets.join("|"), content="- One|- Two|Last[^footnote-3]")
  assert_eq(doc.spans[3].source, "footnote-3")
  assert_true(doc.content.contains("[Note](https://example.org/footnote)"))
  assert_false(doc.content.contains("example.org/main"))
}

///|
test "XLSX respects worksheet order, visibility, the Excel leap day and sparse addresses" {
  let doc = @lib.convert_bytes(
    archive([
      (
        "xl/workbook.xml",
        (
          #|<workbook xmlns:r="r"><sheets><sheet name="Hidden" state="hidden" r:id="x"/><sheet name="Visible" r:id="a"/></sheets></workbook>
        ),
      ),
      (
        "xl/_rels/workbook.xml.rels",
        (
          #|<Relationships><Relationship Id="b" Type="styles" Target="styles.xml"/><Relationship Id="a" Type="worksheet" Target="s.xml"/></Relationships>
        ),
      ),
      (
        "xl/styles.xml", "<styleSheet><cellXfs><xf numFmtId='0'/><xf numFmtId='14'/></cellXfs></styleSheet>",
      ),
      (
        "xl/s.xml",
        (
          #|<worksheet><cols><col min="2" max="2" hidden="1"/></cols>
          #|<sheetData>
          #|<row r="1" hidden="true"><c r="A1"><v>1000</v></c></row>
          #|<row r="2"><c r="A2" s="1"><v>60</v></c><c r="C2" t="inlineStr"><is><t>Third</t></is></c></row>
          #|<row r="3"><c r="A3" s="1"><v>61</v></c><c r="B3"><v>2000</v></c><c r="C3"><f>A2+1</f></c></row>
          #|</sheetData><hyperlinks><hyperlink ref="C2" location="A3"/></hyperlinks></worksheet>
        ),
      ),
      (
        "xl/_rels/s.xml.rels", "<Relationships><Relationship Id='n' Type='comments' Target='notes.xml'/></Relationships>",
      ),
      (
        "xl/notes.xml", "<comments><comment ref='A1'><text>hidden</text></comment><comment ref='B3'><text>also hidden</text></comment><comment ref='C3'><text>visible</text></comment></comments>",
      ),
    ]),
  )
  inspect(
    doc.content,
    content=(
      #|## Visible
      #|
      #|| 1900-02-29 |  | [Third](#A3) |
      #|| --- | --- | --- |
      #|| 1900-03-01 |  | =A2+1 |
      #|
      #|### Comments
      #|
      #|- C3: visible
    ),
  )
}

///|
test "ZIP metadata belongs to the outer document" {
  let doc = @lib.convert_bytes(
    archive([("index.html", "<title>Inner</title><p>Body</p>")]),
  )
  inspect(doc.metadata["entries"], content="1")
  assert_false(doc.metadata.contains("title"))
  assert_true(doc.content.contains("Body"))
}

///|
test "OpenDocument keeps cell images and summarizes long runs without losing the following row" {
  let xml =
    #|<document><body><spreadsheet><table xmlns:table="table">
    #|<table-row table:number-rows-repeated="1048553"><table-cell><p>Many</p></table-cell></table-row>
    #|<table-row><table-cell><frame><image><binary-data>R0lGODlhAgAIAAAAAA==</binary-data></image></frame><p>Last</p><annotation><p>Review totals</p><p/></annotation></table-cell></table-row>
    #|</table></spreadsheet></body></document>
  let doc = @lib.convert_bytes(
    archive([
      ("mimetype", "application/vnd.oasis.opendocument.spreadsheet"),
      ("content.xml", xml),
    ]),
    name="sample.ods",
    options={ ..@lib.Options::default(), images: External("img"), },
  )
  inspect(doc.assets.length(), content="1")
  assert_true(doc.content.contains("1048553"))
  assert_true(doc.content.contains("Many"))
  assert_true(doc.content.contains("Last<br>Note: Review totals |"))
}

///|
test "worksheet crosses ZIP blocks and resolves trailing links on sparse row numbers" {
  let row = "<x:row><x:c t='inlineStr'><x:is><x:t>" +
    "文".repeat(72) +
    "</x:t></x:is></x:c></x:row>"
  let xml = "<x:worksheet xmlns:x='x' xmlns:r='r'><x:sheetData>" +
    "<x:row r='3'><x:c r='A3' t='inlineStr'><x:is><x:t>First</x:t></x:is></x:c></x:row>" +
    row.repeat(4096) +
    "<x:row r='5000'><x:c r='B5000'><x:v>42</x:v></x:c></x:row>" +
    "<x:row><x:c r='B5001'><x:v>43</x:v></x:c></x:row>" +
    "</x:sheetData><x:hyperlinks><x:hyperlink ref='B5000:B5001' r:id='a'/></x:hyperlinks></x:worksheet>"
  let doc = @lib.convert_bytes(
    archive([
      (
        "xl/workbook.xml", "<workbook xmlns:r='r'><sheets><sheet name='Data' r:id='a'/></sheets></workbook>",
      ),
      (
        "xl/_rels/workbook.xml.rels", "<Relationships><Relationship Id='a' Type='worksheet' Target='rows.xml'/></Relationships>",
      ),
      ("xl/rows.xml", xml),
      (
        "xl/_rels/rows.xml.rels", "<Relationships><Relationship Id='a' Type='hyperlink' TargetMode='External' Target='https://example.org/'/></Relationships>",
      ),
    ]),
  )
  assert_true(doc.content.has_prefix("## Data\n\n| First |  |\n| --- | --- |"))
  assert_true(
    doc.content.has_suffix(
      "|  | [42](https://example.org/) |\n|  | [43](https://example.org/) |",
    ),
  )
  inspect(doc.content.split("\n").count(), content="4102")
  assert_eq(doc.spans[0].end, doc.content.length())
}

///|
test "spreadsheet spans preserve empty rows and escape literal HTML" {
  let sheet =
    #|<worksheet><sheetData>
    #|<row r="4"><c r="A4" t="inlineStr"><is><t>&lt;A&amp;B&gt;</t></is></c></row>
    #|<row r="7"><c r="B7"><v>7</v></c></row>
    #|</sheetData><mergeCells><mergeCell ref="A4:B5"/></mergeCells></worksheet>
  let xlsx = @lib.convert_bytes(
    archive([
      (
        "xl/workbook.xml", "<workbook xmlns:r='r'><sheets><sheet name='Data' r:id='a'/></sheets></workbook>",
      ),
      (
        "xl/_rels/workbook.xml.rels", "<Relationships><Relationship Id='a' Type='worksheet' Target='rows.xml'/></Relationships>",
      ),
      ("xl/rows.xml", sheet),
    ]),
  )
  let odf =
    #|<document><body><spreadsheet><table xmlns:table="table" table:name="Data">
    #|<table-row><table-cell table:number-rows-spanned="2" table:number-columns-spanned="2"><p>&lt;A&amp;B&gt;</p></table-cell><covered-table-cell/></table-row>
    #|<table-row><covered-table-cell table:number-columns-repeated="2"/></table-row>
    #|<table-row><table-cell/><table-cell><p>7</p></table-cell></table-row>
    #|</table></spreadsheet></body></document>
  let ods = @lib.convert_bytes(
    archive([
      ("mimetype", "application/vnd.oasis.opendocument.spreadsheet"),
      ("content.xml", odf),
    ]),
  )
  assert_eq(ods.content, xlsx.content)
  assert_true(
    xlsx.content.contains(
      "<th rowspan=\"2\" colspan=\"2\">&lt;A&amp;B&gt;</th>",
    ),
  )
  assert_true(xlsx.content.contains("<tr></tr>\n<tr><td></td><td>7</td></tr>"))
}

///|
test "Office charts retain nested categories and number formats" {
  let chart =
    #|<chartSpace><chart><ser><tx><v>Rate</v></tx>
    #|<cat><multiLvlStrCache>
    #|<lvl><pt idx="0"><v>A</v></pt><pt idx="2"><v>B</v></pt></lvl>
    #|<lvl><pt idx="0"><v>Region</v></pt></lvl>
    #|</multiLvlStrCache></cat>
    #|<val><numCache><formatCode>0%</formatCode><pt idx="2"><v>0.3</v></pt></numCache></val>
    #|</ser></chart></chartSpace>
  let doc = @lib.convert_bytes(
    archive([
      (
        "ppt/presentation.xml", "<presentation xmlns:r='r'><sldIdLst><sldId r:id='one'/></sldIdLst></presentation>",
      ),
      (
        "ppt/_rels/presentation.xml.rels", "<Relationships><Relationship Id='one' Type='slide' Target='slide.xml'/></Relationships>",
      ),
      (
        "ppt/slide.xml", "<sld xmlns:r='r'><spTree><graphicFrame><chart r:id='data'/></graphicFrame></spTree></sld>",
      ),
      (
        "ppt/_rels/slide.xml.rels", "<Relationships><Relationship Id='data' Type='chart' Target='chart.xml'/></Relationships>",
      ),
      ("ppt/chart.xml", chart),
    ]),
  )
  assert_true(doc.content.contains("| Region / A |  |\n| Region / B | 30% |"))
}

///|
test "duration, clock, numeric identifier and percent are distinct Excel formats" {
  let doc = @lib.convert_bytes(
    archive([
      (
        "xl/workbook.xml", "<workbook xmlns:r='r'><sheets><sheet name='Data' r:id='a'/></sheets></workbook>",
      ),
      (
        "xl/_rels/workbook.xml.rels", "<Relationships><Relationship Id='s' Type='styles' Target='styles.xml'/><Relationship Id='a' Type='worksheet' Target='s.xml'/></Relationships>",
      ),
      (
        "xl/styles.xml",
        (
          #|<styleSheet><numFmts><numFmt numFmtId="164" formatCode="000000"/><numFmt numFmtId="165" formatCode="[mm]:ss"/></numFmts>
          #|<cellXfs><xf numFmtId="46"/><xf numFmtId="20"/><xf numFmtId="164"/><xf numFmtId="9"/><xf numFmtId="165"/></cellXfs></styleSheet>
        ),
      ),
      (
        "xl/s.xml",
        (
          #|<worksheet><sheetData><row><c s="0"><v>2.5</v></c><c s="1"><v>2.5</v></c><c s="2"><v>0012</v></c><c s="3"><v>0.29</v></c><c s="4"><v>1.5</v></c></row>
          #|<row><c s="2"><v>1234567890123456789</v></c><c s="3"><v>5.25E-3</v></c></row></sheetData></worksheet>
        ),
      ),
    ]),
  )
  assert_true(
    doc.content.contains("| 60:00:00 | 12:00:00 | 000012 | 29% | 2160:00 |"),
  )
  assert_true(doc.content.contains("| 1234567890123456789 | 0.525% |"))
}

///|
test "Word lists count independently and restart nested numbering" {
  let items = [("1", 0), ("1", 1), ("1", 1), ("2", 0), ("1", 0), ("1", 1)].map(pair => {
    let (id, level) = pair
    "<w:p><w:pPr><w:numPr><w:numId w:val='\{id}'/><w:ilvl w:val='\{level}'/></w:numPr></w:pPr><w:r><w:rPr><w:u w:val='single'/></w:rPr><w:t>item</w:t></w:r></w:p>"
  })
  let doc = @lib.convert_bytes(
    archive([
      (
        "word/document.xml",
        "<w:document xmlns:w='w'><w:body>" +
        items.join("") +
        "</w:body></w:document>",
      ),
      (
        "word/numbering.xml",
        (
          #|<w:numbering xmlns:w="w"><w:abstractNum w:abstractNumId="a">
          #|<w:lvl w:ilvl="0"><w:start w:val="7"/><w:numFmt w:val="decimal"/></w:lvl>
          #|<w:lvl w:ilvl="1"><w:numFmt w:val="decimal"/></w:lvl></w:abstractNum>
          #|<w:num w:numId="1"><w:abstractNumId w:val="a"/></w:num>
          #|<w:num w:numId="2"><w:abstractNumId w:val="a"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="42"/></w:lvlOverride></w:num></w:numbering>
        ),
      ),
    ]),
  )
  inspect(
    doc.content,
    content="7. <u>item</u>\n  1. <u>item</u>\n  2. <u>item</u>\n42. <u>item</u>\n8. <u>item</u>\n  1. <u>item</u>",
  )
}
