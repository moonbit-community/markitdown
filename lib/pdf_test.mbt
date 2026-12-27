///|
/// Build tiny, valid fixtures in memory so binary samples aren't part of
/// the package. Offsets point to objects, including any binary streams.
fn pdf(objects : Array[Bytes]) -> Bytes {
  let start = b"%PDF-1.5\n"
  let mut data = start
  let mut xref = "xref\n0 \{objects.length()+1}\n0000000000 65535 f \n"
  for i, obj in objects {
    xref += data.length().to_string().pad_start(10, '0') + " 00000 n \n"
    data = data + @utf8.encode("\{i+1} 0 obj\n") + obj + b"\nendobj\n"
  }
  data +
  @utf8.encode(
    xref +
    "trailer\n<< /Size \{objects.length()+1} /Root 1 0 R >>\nstartxref\n\{data.length()}\n%%EOF\n",
  )
}

///|
test "PDF tables preserve empty cells and adjacent text runs stay intact" {
  let commands =
    #|BT /F1 10 Tf
    #|1 0 0 1 35 175 Tm (Identity) Tj 1 0 0 1 180 175 Tm (Sales) Tj
    #|1 0 0 1 10 160 Tm (Name) Tj 1 0 0 1 80 160 Tm (Code) Tj
    #|1 0 0 1 150 160 Tm (Units) Tj 1 0 0 1 220 160 Tm (Amount) Tj
    #|1 0 0 1 10 145 Tm (Atlas) Tj 1 0 0 1 150 145 Tm (4) Tj 1 0 0 1 220 145 Tm (80) Tj
    #|1 0 0 1 10 130 Tm (Total) Tj 1 0 0 1 220 130 Tm (80) Tj
    #|1 0 0 1 150 90 Tm (Rate) Tj 1 0 0 1 220 90 Tm (Cost) Tj
    #|1 0 0 1 10 75 Tm (Parts) Tj 1 0 0 1 220 75 Tm (30) Tj
    #|1 0 0 1 10 60 Tm (Work) Tj 1 0 0 1 150 60 Tm (6) Tj 1 0 0 1 220 60 Tm (12) Tj
    #|1 0 0 1 10 20 Tm (Complete left column) Tj 1 0 0 1 90 20 Tm (Right column) Tj
    #|ET
  let ops = @utf8.encode(commands + "\n")
  let data = pdf([
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
    b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
    @utf8.encode("<< /Length \{ops.length()} >>\nstream\n") + ops + b"endstream",
  ])
  let content = @lib.convert_bytes(data).content
  assert_true(content.contains("| Identity |  | Sales |  |"))
  assert_true(content.contains("| Atlas |  | 4 | 80 |"))
  assert_true(content.contains("| Total |  |  | 80 |"))
  assert_true(content.contains("|  | Rate | Cost |"))
  assert_true(content.contains("| Parts |  | 30 |"))
  assert_true(content.contains("Complete left column"))
  assert_true(content.contains("Right column"))
}

///|
test "PDF font maps with radical glyphs yield searchable Chinese and preserve full-width punctuation" {
  let cmap = @utf8.encode(
    (
      #|/CIDInit /ProcSet findresource begin
      #|12 dict begin
      #|begincmap
      #|1 begincodespacerange
      #|<0000> <FFFF>
      #|endcodespacerange
      #|8 beginbfchar
      #|<0001> <5E38>
      #|<0002> <2EC5>
      #|<0003> <2F42>
      #|<0004> <6863>
      #|<0005> <FF01>
      #|<0006> <7B2C>
      #|<0007> <0031>
      #|<0008> <2EDA>
      #|endbfchar
      #|endcmap
      #|end end
      #|
    ),
  )
  let ops = b"BT /F1 12 Tf 10 100 Td <00010002000300040005> Tj 0 94 Td <000600070008> Tj ET\n"
  let data = pdf([
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Resources << /Font << /F1 4 0 R >> >> /Contents 6 0 R >>",
    b"<< /Type /Font /Subtype /Type0 /BaseFont /Test /Encoding /Identity-H /DescendantFonts [7 0 R] /ToUnicode 5 0 R >>",
    @utf8.encode("<< /Length \{cmap.length()} >>\nstream\n") +
    cmap +
    b"endstream",
    @utf8.encode("<< /Length \{ops.length()} >>\nstream\n") + ops + b"endstream",
    b"<< /Type /Font /Subtype /CIDFontType0 /BaseFont /Test /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor 8 0 R >>",
    b"<< /Type /FontDescriptor /FontName /Test /Flags 4 /FontBBox [0 0 1000 1000] /Ascent 900 /Descent -100 /CapHeight 900 /ItalicAngle 0 /StemV 80 >>",
  ])
  inspect(@lib.convert_bytes(data).content, content="常见文档！")
}

///|
test "vertical Japanese columns read top down and right to left without ToUnicode" {
  let ops = b"BT /F1 14 Tf 200 160 Td <034B034D034F> Tj -30 0 Td <0CD40E8A07A0> Tj ET\n"
  let data = pdf([
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 220] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
    b"<< /Type /Font /Subtype /Type0 /BaseFont /Test /Encoding /Identity-V /DescendantFonts [6 0 R] >>",
    @utf8.encode("<< /Length \{ops.length()} >>\nstream\n") + ops + b"endstream",
    b"<< /Type /Font /Subtype /CIDFontType0 /BaseFont /Test /CIDSystemInfo << /Registry (Adobe) /Ordering (Japan1) /Supplement 0 >> /FontDescriptor 7 0 R >>",
    b"<< /Type /FontDescriptor /FontName /Test /Flags 4 /FontBBox [0 0 1000 1000] /Ascent 900 /Descent -100 /CapHeight 900 /ItalicAngle 0 /StemV 80 >>",
  ])
  inspect(@lib.convert_bytes(data).content, content="あいう\n\n日本語")
}

///|
async test "a page with only annotations retains forms, links and outlines after OCR" {
  let data = pdf([
    b"<< /Type /Catalog /Pages 2 0 R /Outlines 5 0 R >>", b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << >> /Annots [4 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R 12 0 R 13 0 R 11 0 R] >>",
    b"<< /Subtype /Text /T (A) /Contents (Visible) >>", b"<< /Type /Outlines /Count 1 /First 6 0 R /Last 6 0 R >>",
    b"<< /Title (Chapter) /Parent 5 0 R /Dest [3 0 R /Fit] >>", b"<< /Subtype /Widget /FT /Tx /T (Company) /V (Acme) >>",
    b"<< /Subtype /Widget /FT /Tx /Ff 8192 /T (Password) /V (private) >>", b"<< /Subtype /Text /F 2 /Contents (Invisible) >>",
    b"<< /Subtype /Link /A << /S /URI /URI (https://example.org) >> >>", b"<< /Subtype /Link /A << /S /GoTo /D [3 0 R /Fit] >> >>",
    b"<< /Subtype /Widget /FT /Btn /T (Approve) /AS /1 >>", b"<< /Subtype /Widget /FT /Btn /Ff 65536 /MK << /CA (Print) >> >>",
  ])
  let doc = @lib.convert_bytes(data)
  let result = doc.with_ocr(page => "OCR \{page}")
  assert_true(result.content.contains("OCR 1"))
  assert_true(result.content.contains("Chapter -> page 1"))
  assert_true(result.content.contains("A — Visible"))
  assert_true(result.content.contains("Company — Acme"))
  assert_true(result.content.contains("https://example.org"))
  assert_eq(result.content.split("Link (page 1): page 1").count(), 2)
  assert_true(result.content.contains("Approve — checked"))
  assert_true(result.content.contains("Print"))
  assert_false(result.content.contains("private"))
  assert_false(result.content.contains("Invisible"))
  assert_false(result.metadata.contains("pages_without_text"))
  for span in result.spans {
    assert_true(span.start < span.end && span.end <= result.content.length())
  }
}

///|
test "PDF keeps repeated image placements, stores one PNG and ignores unused resources" {
  let ops = b"/A Do /A Do\nBI /W 8 /H 1 /CS /G /BPC 1 /F /CCF /DP << /Columns 8 /Rows 1 /K 0 /EndOfBlock false >> ID \x98 EI\n"
  let data = pdf([
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /XObject << /A 4 0 R /B 5 0 R >> >> /Contents 6 0 R >>",
    b"<< /Subtype /Image /Width 8 /Height 1 /BitsPerComponent 1 /ColorSpace /DeviceGray /Filter /CCITTFaxDecode /DecodeParms << /Columns 8 /Rows 1 /K 0 /EndOfBlock false >> /Length 1 >>\nstream\n\x98\nendstream",
    b"<< /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB /Length 3 >>\nstream\nabc\nendstream",
    @utf8.encode("<< /Length \{ops.length()} >>\nstream\n") + ops + b"endstream",
  ])
  let doc = @lib.convert_bytes(data, options={
    ..@lib.Options::default(),
    images: External("images"),
  })
  inspect(doc.assets.length(), content="1")
  inspect(doc.content.split("image01.png").count(), content="4")
  let png = doc.assets[0].data
  assert_true(png.has_prefix(b"\x89PNG\r\n\x1a\n"))
  // One white CCITT run of eight pixels. No PNG filter, white is 1.
  assert_eq(@zlib.decompress(png[41:png.length() - 16]), b"\x00\xff")
}

///|
fn text_page(operators : String) -> Bytes {
  let ops = @utf8.encode(operators + "\n")
  pdf([
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Resources << /Font << /F 4 0 R >> /XObject << /Pic 6 0 R >> >> /Contents 5 0 R >>",
    b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    @utf8.encode("<< /Length \{ops.length()} >>\nstream\n") + ops + b"endstream",
    b"<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 1 >>\nstream\nX\nendstream",
  ])
}

///|
test "ruled cells own wrapped lines, sparse values and replacement text" {
  let doc = @lib.convert_bytes(
    text_page(
      (
        #|10 60 m 10 160 l 130 60 m 130 160 l 260 60 m 260 160 l S
        #|10 130 m 260 130 l 10 90 m 260 90 l S
        #|BT /F 10 Tf
        #|1 0 0 1 15 140 Tm (Place) Tj 1 0 0 1 140 140 Tm (Cost) Tj
        #|1 0 0 1 15 115 Tm /Span << /ActualText <FEFF53174EAC> >> BDC (X) Tj (X) Tj EMC
        #|1 0 0 1 15 100 Tm (Station) Tj 1 0 0 1 205 106 Tm (36) Tj
        #|1 0 0 1 15 70 Tm (Park) Tj 1 0 0 1 350 75 Tm (Off-page) Tj ET
      ),
    ),
  )
  assert_true(doc.content.contains("| 北京 Station | 36 |"))
  assert_true(doc.content.contains("| Park |  |"))
  assert_false(doc.content.contains("Off-page"))
}

///|
test "wrapped headings and two columns of prose have a sequential reading order" {
  let ops = StringBuilder()
  ops.write_string(
    "BT /F 18 Tf 1 0 0 1 12 172 Tm (Field) Tj 1 0 0 1 12 151 Tm (Journal) Tj /F 9 Tf\n",
  )
  for i in 1..<=6 {
    let y = 140 - i * 14
    ops.write_string(
      "1 0 0 1 12 \{y} Tm (Left column paragraph \{i}.) Tj 1 0 0 1 159 \{y} Tm (Right column paragraph \{i}.) Tj\n",
    )
  }
  ops.write_string("ET")
  let doc = @lib.convert_bytes(text_page(ops.to_string()))
  assert_true(doc.content.has_prefix("# Field Journal"))
  assert_true(
    doc.content.find("Left column paragraph 6").unwrap() <
    doc.content.find("Right column paragraph 1").unwrap(),
  )
  assert_false(doc.content.contains("| ---"))
}

///|
async test "OCR supplements sparse illustrated pages but leaves ordinary short text alone" {
  let text = "BT /F 10 Tf 30 100 Td (Short label) Tj ET"
  let plain = @lib.convert_bytes(text_page(text))
  let result = plain.with_ocr(_ => fail("unnecessary OCR"))
  assert_eq(result.content, plain.content)
  let page = @lib.convert_bytes(
    text_page("q 280 0 0 185 0 0 cm /Pic Do Q\n" + text),
  )
  assert_eq(page.metadata["sparse_text_pages"], "1")
  let result = page.with_ocr(_ => "Additional text recognized from the image")
  assert_true(result.content.contains("Short label"))
  assert_true(result.content.contains("recognized from the image"))
  assert_eq(result.metadata["ocr_pages"], "1")
  assert_false(result.metadata.contains("sparse_text_pages"))
}

///|
test "ordinary numbered steps do not become section headings" {
  let ops =
    #|BT /F 10 Tf
    #|1 0 0 1 12 170 Tm (Instructions for the next experiment:) Tj
    #|1 0 0 1 12 130 Tm (1. Label the sample) Tj
    #|1 0 0 1 12 114 Tm (2. Measure the sample) Tj ET
  let doc = @lib.convert_bytes(text_page(ops))
  assert_false(doc.content.contains("# 1. Label"))
  assert_true(doc.content.contains("2. Measure"))
}

///|
test "marked object placeholders do not break page-number filtering" {
  let ops =
    #|BT /F 10 Tf
    #|1 0 0 1 20 190 Tm /Span << /ActualText <FEFFFFFC> >> BDC (x) Tj EMC (1/4) Tj
    #|1 0 0 1 20 165 Tm /Span << /ActualText <FEFF7B2C4E007AE0002069828FF0> >> BDC (Title) Tj EMC
    #|1 0 0 1 20 125 Tm /Span << /ActualText <FEFF6B6365873002> >> BDC (Body) Tj EMC ET
  inspect(
    @lib.convert_bytes(text_page(ops)).content,
    content="## 第一章 概述\n\n正文。",
  )
}
