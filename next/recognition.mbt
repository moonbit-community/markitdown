///|
/// Restrict FFmpeg to its pipe protocol so playlists cannot load other files.
async fn transcribe(source : String, model : String) -> String {
  guard source != "-" && !is_url(source) && @fs.kind(source) is Regular else {
    raise CliError("--transcribe requires a local file")
  }
  let model = @fs.realpath(model)
  guard @fs.kind(model) is Regular else {
    raise CliError("expected a local whisper.cpp model")
  }
  let decode = @process.Cmd("ffmpeg", [
    "-v", "error", "-nostdin", "-protocol_whitelist", "pipe", "-i", "pipe:0", "-map",
    "0:a:0", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", "-f", "wav", "pipe:1",
  ])
  // Older whisper-cli builds treat "-" as a literal output basename.
  // A private text file also keeps tool progress out of the document.
  let dir = @fs.tmpdir(prefix="markitdown")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/speech"
  let speech = @process.Cmd("whisper-cli", [
    "--model", model, "--language", "auto", "--no-prints", "--output-txt", "--output-file",
    path, "-",
  ])
  ignore(
    @async.with_timeout(900000, () => {
      decode
      .pipe(speech)
      .run(stdin=FromFile(source), stdout=Discard, stderr=Collect)
    }) catch {
      e =>
        raise CliError(
          "Audio transcription failed. Check FFmpeg, whisper-cli and the model file. \{e}",
        )
    },
  )
  @fs.read_text(path + ".txt")
}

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
