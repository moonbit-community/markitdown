///|
test "unrecognized mail headers survive together with the message body" {
  let doc = @lib.convert_bytes(
    b"Broken header\n\nKeep this text",
    name="raw.eml",
  )
  assert_true(doc.content.contains("Broken header\n\nKeep this text"))
  assert_false(doc.warnings.is_empty())
}

///|
test "a whitespace-only MIME separator preserves the first paragraph and folded headers" {
  let raw = b"Subject: A\r\n folded subject\r\n \t\r\nFirst line: text.\r\n\r\nSecond line."
  let doc = @lib.convert_bytes(raw, name="folded.eml")
  inspect(doc.metadata["subject"], content="A folded subject")
  assert_true(doc.content.contains("**Subject:** A folded subject"))
  assert_true(doc.content.contains("First line: text.\n\nSecond line."))
}

///|
test "MIME decoding, alternatives and forwarded messages with the same subject field" {
  let raw =
    #|Subject: =?UTF-8?Q?Monthly_=E2=9C=93?=
    #|MIME-Version: 1.0
    #|Content-Type: multipart/mixed; boundary="outer"
    #|
    #|--outer
    #|Content-Type: multipart/alternative; boundary=inner
    #|
    #|--inner
    #|Content-Type: text/plain
    #|
    #|Fallback
    #|--inner
    #|Content-Type: text/html
    #|Content-Transfer-Encoding: quoted-printable
    #|
    #|<b>Body=21</b>
    #|--inner--
    #|--outer
    #|Content-Type: message/rfc822
    #|
    #|Subject: Original
    #|
    #|Forwarded text
    #|--outer--
  let doc = @lib.convert_bytes(@utf8.encode(raw), name="mime.msg")
  inspect(doc.format, content="eml")
  inspect(doc.metadata["subject"], content="Monthly ✓")
  assert_true(doc.content.contains("**Body!**"))
  assert_true(doc.content.contains("Original"))
  assert_true(doc.content.contains("Forwarded text"))
  assert_false(doc.content.contains("Fallback"))
}

///|
test "MIME attachments use generated binary filenames, including path-like input names" {
  let message = b"Subject: Test\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename=\"../report.exe\"\r\nContent-Transfer-Encoding: base64\r\n\r\nAQID"
  let plain = @lib.convert_bytes(message, name="message.eml")
  assert_true(plain.assets.is_empty())
  let doc = @lib.convert_bytes(message, name="message.eml", options={
    ..@lib.Options::default(),
    images: External("files"),
  })
  inspect(doc.assets.length(), content="1")
  inspect(doc.assets[0].name, content="attachment01.bin")
  assert_eq(doc.assets[0].data, b"\x01\x02\x03")
  assert_true(doc.content.contains("](files/attachment01.bin)"))
}
