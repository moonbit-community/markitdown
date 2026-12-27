///|
priv struct PdfPicture {
  resources : @pdfsyntax.PdfObject
  image : @pdfsyntax.PdfObject
}

///|
fn png_chunk(out : @buffer.Buffer, tag : Bytes, data : Bytes) -> Unit {
  let crc = @crc32.Crc32()
  crc.update(tag)
  crc.update(data)
  out.write_int_be(data.length())
  out.write_bytesview(tag)
  out.write_bytesview(data)
  out.write_uint_be(crc.finish())
}

///|
/// Frame 24-bit RGB or packed 1-bit rows as PNG.
fn pdf_png(
  out : Writer,
  w : Int32,
  h : Int32,
  pixels : Bytes,
  bilevel~ : Bool = false,
  invert~ : Bool = false,
) -> Bytes raise ConvertError {
  let stride = if bilevel { (w + 7) / 8 } else { 3 * w }
  guard w > 0 &&
    h > 0 &&
    stride > 0 &&
    stride <= pixels.length() / h &&
    stride * h == pixels.length() else {
    raise Invalid("PDF image dimensions")
  }
  out.charge(pixels.length())
  let ihdr = @buffer.Buffer()
  ihdr.write_int_be(w)
  ihdr.write_int_be(h)
  ihdr.write_bytesview(
    if bilevel {
      b"\x01\x00\x00\x00\x00"
    } else {
      b"\x08\x02\x00\x00\x00"
    },
  )
  let raw = @buffer.Buffer(capacity=pixels.length() + h)
  for i in 0..<h {
    raw.write_byte(0)
    let row = pixels[i * stride:(i + 1) * stride]
    if invert {
      for b in row {
        raw.write_byte((b.to_int() ^ 255).to_byte())
      }
    } else {
      raw.write_bytesview(row)
    }
  }
  let png = @buffer.Buffer()
  png.write_bytesview(b"\x89PNG\r\n\x1a\n")
  png_chunk(png, b"IHDR", ihdr.to_bytes())
  png_chunk(png, b"IDAT", @zlib.compress(raw.to_bytes()))
  png_chunk(png, b"IEND", b"")
  png.to_bytes()
}

///|
fn fax_png(
  out : Writer,
  result : Result[@fax.BitImage, @fax.CodecError],
  invert~ : Bool,
) -> Bytes raise ConvertError {
  match result {
    Ok(bitmap) =>
      pdf_png(
        out,
        bitmap.width,
        bitmap.height,
        bitmap.data,
        bilevel=true,
        invert~,
      )
    Err(e) => raise Invalid("bilevel image: \{Repr(e)}")
  }
}

///|
fn PdfPicture::decode(
  self : PdfPicture,
  out : Writer,
  doc : @pdf.PdfDocument,
) -> Bytes raise ConvertError {
  let image = self.image
  fn field(key : Bytes, short : Bytes) -> @pdfsyntax.PdfObject {
    doc
    .lookup_direct_or_else(
      @pdfcore.pdf_name_of_bytes(key),
      @pdfcore.pdf_name_of_bytes(short),
      image,
    )
    .unwrap_or(PdfNull)
  }
  guard field(b"/Width", b"/W") is PdfInteger(w) &&
    field(b"/Height", b"/H") is PdfInteger(h) &&
    w > 0 &&
    h > 0 else {
    raise Invalid("missing PDF image dimensions")
  }
  let left = out.options.max_expanded_bytes - out.expanded
  guard w <= left / 3 / h else { raise Limit("PDF pixels") }
  let limits = @fax.Limits::{
    ..@fax.Limits::default(),
    max_output_bytes: left,
  }
  // The CCITT adapter applies BlackIs1 and returns PDF samples. JBIG2
  // always returns packed black bits. A reversed Decode swaps both.
  let invert = field(b"/Decode", b"/D")
    is PdfArray([PdfInteger(1), PdfInteger(0)])
  if field(b"/Filter", b"/F")
    is (PdfNameObject(name) | PdfArray([PdfNameObject(name)])) &&
    (name.view() == b"/CCITTFaxDecode" || name.view() == b"/CCF") {
    let params = match field(b"/DecodeParms", b"/DP") {
      PdfArray([dict]) => dict
      other => other
    }
    fn integer(key : Bytes, fallback : Int32) -> Int32 {
      match pdf_field(doc, params, key) {
        PdfInteger(n) => n
        _ => fallback
      }
    }
    let params = @fax.PdfCcittParams::new(
      k=integer(b"/K", 0),
      columns=integer(b"/Columns", w),
      rows=integer(b"/Rows", h),
      end_of_line=pdf_field(doc, params, b"/EndOfLine") is PdfBoolean(true),
      encoded_byte_align=pdf_field(doc, params, b"/EncodedByteAlign")
        is PdfBoolean(true),
      black_is_1=pdf_field(doc, params, b"/BlackIs1") is PdfBoolean(true),
      end_of_block=!(pdf_field(doc, params, b"/EndOfBlock") is PdfBoolean(false)),
    )
    let data = image.stream_bytes() catch { _ => raise Invalid("CCITT data") }
    return fax_png(out, @fax.decode_pdf_ccitt(data, params~, limits~), invert~)
  }
  let decoded = doc.get_image_24bpp(self.resources, image) catch {
    e => raise Invalid(@pdfcore.pdf_error_summary(e))
  }
  match decoded {
    PdfJPEG(bytes, _) | PdfJPEG2000(bytes, _) => bytes
    PdfRawImage(width, height, _, pixels) => pdf_png(out, width, height, pixels)
    PdfJBIG2(bytes, _, shared) => {
      let globals = if shared is Some(id) {
        doc.pdf_decode_stream(doc.lookup_object_or_null(id)).stream_bytes() catch {
          _ => raise Invalid("JBIG2 globals")
        }
      } else {
        b""
      }
      fax_png(out, @fax.decode_jbig2(bytes, globals~, limits~), invert=!invert)
    }
  }
}
