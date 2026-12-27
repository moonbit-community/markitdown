///|
const VERSION = "0.10.0"

///|
priv suberror CliError {
  CliError(String)
}

///|
impl Show for CliError with fn output(self, logger) {
  let CliError(message) = self
  logger.write_string(message)
}

///|
priv enum Output {
  Markdown
  Debug
  Rag(Int32)
}

///|
priv struct Settings {
  options : @lib.Options
  output : Output
  assets : Bool
  ocr : String?
  transcribe : String?
}

///|
fn command(batch : Bool) -> @argparse.Command {
  let flags : Array[@argparse.FlagArg] = [
    FlagArg(
      "debug",
      about="Write JSON with Markdown, metadata and source spans",
      conflicts_with=["rag"],
    ),
    FlagArg("rag", about="Write JSON chunks with source offsets"),
    FlagArg(
      "assets",
      about="Export images and mail attachments beside the output file",
      conflicts_with=["keep-data-uris"],
    ),
    FlagArg("keep-data-uris", about="Embed images as data URIs"),
    FlagArg(
      "ocr",
      about="Read local images and textless PDF pages with Tesseract",
    ),
    FlagArg("capabilities", about="List supported input formats as JSON"),
    FlagArg("version", short='v', action=Version, about="Print the version"),
  ]
  let options : Array[@argparse.OptionArg] = [
    OptionArg("format", about="Force the input format, e.g. csv or docx", conflicts_with=[
      "mime-type", "extension",
    ]),
    OptionArg("extension", short='x', about="Input extension, e.g. .html", conflicts_with=[
      "mime-type",
    ]),
    OptionArg("mime-type", short='m', about="Input MIME type"),
    OptionArg("charset", short='c', about="Input character encoding, e.g. gbk"),
    OptionArg(
      "transcribe",
      about="Transcribe local audio with FFmpeg and a whisper.cpp model file",
    ),
    OptionArg(
      "chunk-size",
      about="Maximum UTF-16 units per RAG chunk (default 2000)",
      requires=["rag"],
    ),
    OptionArg("ocr-language", about="Tesseract language, e.g. eng+chi_sim", requires=[
      "ocr",
    ]),
    OptionArg(
      "max-input-bytes",
      about="Input size limit per document (default 128 MiB)",
    ),
  ]
  if !batch {
    options.push(
      OptionArg("output", short='o', about="Write to a file instead of stdout"),
    )
    options.push(
      OptionArg(
        "provenance-out",
        about="Write metadata and source offsets to a separate JSON file",
      ),
    )
  }
  let about = if batch {
    "Convert INPUT_DIR to OUTPUT_DIR recursively and write a JSON manifest."
  } else {
    "Convert a local file, HTTP(S) URL or stdin (-) to Markdown. Omit the input to read stdin.\nUse 'markitdown batch --help' for directory conversion."
  }
  let paths : Array[@argparse.PositionArg] = if batch {
    [
      PositionArg(
        "input-dir",
        about="Source directory",
        num_args=ValueRange(lower=1, upper=1),
      ),
      PositionArg(
        "output-dir",
        about="Destination outside the source tree",
        num_args=ValueRange(lower=1, upper=1),
      ),
      PositionArg(
        "manifest",
        about="Result manifest (default OUTPUT_DIR/manifest.json)",
        num_args=ValueRange(lower=0, upper=1),
      ),
    ]
  } else {
    [
      PositionArg(
        "input",
        about="File, URL or - for stdin",
        num_args=ValueRange(lower=0, upper=1),
      ),
      PositionArg(
        "destination",
        about="Optional output file",
        num_args=ValueRange(lower=0, upper=1),
        conflicts_with=["output"],
      ),
    ]
  }
  Command(
    if batch {
      "markitdown batch"
    } else {
      "markitdown"
    },
    version=VERSION,
    disable_version_flag=true,
    about~,
    flags~,
    options~,
    positionals=paths,
  )
}

///|
fn option(m : @argparse.Matches, key : String) -> String? {
  if m.values.get(key) is Some([value, ..]) {
    Some(value)
  } else {
    None
  }
}

///|
fn flag(m : @argparse.Matches, key : String) -> Bool {
  m.flags.get(key).unwrap_or(false)
}

///|
fn number(m : @argparse.Matches, key : String, fallback : Int32) -> Int32 raise {
  guard option(m, key) is Some(raw) else { return fallback }
  let n = @string.parse_int(raw) catch {
    _ => raise CliError("--\{key} expects a positive integer")
  }
  guard n > 0 else { raise CliError("--\{key} expects a positive integer") }
  n
}

///|
fn settings(m : @argparse.Matches) -> Settings raise {
  let defaults = @lib.Options::default()
  let format = ["format", "extension", "mime-type"]
    .filter_map(k => option(m, k))
    .get(0)
  let options = @lib.Options::{
    ..defaults,
    format,
    charset: option(m, "charset"),
    images: if flag(m, "keep-data-uris") {
      Inline
    } else {
      AltText
    },
    max_input_bytes: number(m, "max-input-bytes", defaults.max_input_bytes),
  }
  let output : Output = if flag(m, "debug") {
    Debug
  } else if flag(m, "rag") {
    Rag(number(m, "chunk-size", 2000))
  } else {
    Markdown
  }
  let ocr = if flag(m, "ocr") {
    let language = option(m, "ocr-language").unwrap_or("eng")
    guard !language.is_empty() &&
      language.all(c => {
        c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '_' || c == '+'
      }) else {
      raise CliError("Invalid OCR language")
    }
    Some(language)
  } else {
    None
  }
  {
    options,
    output,
    assets: flag(m, "assets"),
    ocr,
    transcribe: option(m, "transcribe"),
  }
}

///|
async fn run_cli(argv : ArrayView[String]) -> Int32 {
  let batch = argv is ["batch", ..]
  let args = if batch { argv[1:] } else { argv }
  let m = match command(batch).parse_outcome(argv=args) {
    Help(s) => {
      @stdio.stdout.text.write(s.trim_end().to_owned() + "\n")
      return 0
    }
    Version(s) => {
      @stdio.stdout.text.write("markitdown \{s}\n")
      return 0
    }
    Failed(e) => {
      @stdio.stderr.text.write("markitdown: \{e}\n")
      return 2
    }
    Parsed(m) => m
  }
  if flag(m, "capabilities") {
    let capabilities : Json = {
      "version": VERSION,
      "formats": @lib.supported_formats(),
    }
    @stdio.stdout.text.write(capabilities.stringify() + "\n")
    return 0
  }
  let config = settings(m)
  if batch {
    guard option(m, "input-dir") is Some(input) &&
      option(m, "output-dir") is Some(output) else {
      @stdio.stderr.text.write(
        "Usage: markitdown batch [options] INPUT_DIR OUTPUT_DIR [MANIFEST]\n",
      )
      return 2
    }
    return convert_directory(config, input, output, option(m, "manifest"))
  }
  let source = option(m, "input").unwrap_or("-")
  let target = option(m, "output").unwrap_or(
    option(m, "destination").unwrap_or("-"),
  )
  let result = convert_one(config, source, target, option(m, "provenance-out"))
  if result.status == "partial" {
    1
  } else {
    0
  }
}

///|
fn main {
  let code = run_cli(@env.args()[1:]) catch {
    e => {
      @stdio.stderr.text.write("markitdown: \{e}\n")
      1
    }
  }
  if code != 0 {
    @env.exit(code)
  }
}
