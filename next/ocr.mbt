///|
async fn recognize(
  source : String,
  doc : @lib.Document,
  language : String,
  options : @lib.Options,
) -> @lib.Document {
  doc.with_ocr(
    page => {
      guard source != "-" && !is_url(source) && @fs.kind(source) is Regular else {
        raise CliError("--ocr requires a local file")
      }
      let tesseract = @process.Cmd("tesseract", [
        "stdin", "stdout", "-l", language,
      ])
      let cmd = if doc.format == "pdf" {
        let n = page.to_string()
        @process.Cmd("pdftoppm", [
          "-f", n, "-l", n, "-scale-to", "2400", "-singlefile", "-png", "-",
        ]).pipe(tesseract)
      } else {
        tesseract
      }
      let result = @async.with_timeout(60000, () => {
        cmd.run(stdin=FromFile(source), stdout=Collect, stderr=Inherit)
      }) catch {
        e =>
          raise CliError(
            "OCR page \{page} failed. Check Tesseract, its language data and pdftoppm for PDFs. \{e}",
          )
      }
      result.stdout_text()
    },
    max_output_chars=options.max_output_chars,
  )
}
