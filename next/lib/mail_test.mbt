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
