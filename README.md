# markitdown

Convert documents to Markdown with one native executable or a MoonBit library.
The CLI accepts files, standard input, HTTP(S) URLs and directories. Local
conversion runs on your machine without Python, Office or a web service.

Since 0.10, the CLI returns exit code 1 for partially parsed PDFs and keeps the
available content. For batch imports, select entries with status `ok` in the
[current manifest](#output-and-images).

If upgrading from a version before 0.9, remove `--mode`, `--accurate` and
`--stream` from CLI calls. Update library imports and calls using the
[library example](#moonbit-library).

## Install

The supported platforms are Windows x86-64, Linux x86-64 and macOS arm64.
Install the [MoonBit toolchain](https://www.moonbitlang.com/download/) and
a native C compiler. On Windows you can use Visual Studio Build Tools with
the **Desktop development with C++** workload.

```sh
moon update
moon install ZSeanYves/markitdown
markitdown --version
markitdown report.docx -o report.md
markitdown slides.pptx slides.md --assets
markitdown https://example.org/
cat records.csv | markitdown
```

In PowerShell, quote paths with spaces. Use `-o` to write UTF-8 Markdown
directly, independent of the shell's redirection encoding.

```powershell
markitdown '.\季度 报告.docx' -o '.\报告.md' --assets
markitdown batch '.\待转换' '.\转换结果'
```

Omit the destination to print Markdown. Diagnostics go to stderr. A single
dash selects stdin or stdout. Without a filename, the CLI detects common
binary formats, HTML, subtitle cues and consistently delimited tables. For
ambiguous inputs such as ragged rows, `-x csv`, `-x .xlsx`,
`--format xlsx` or `-m text/csv` supplies an explicit format. For text without
an encoding declaration, the converter first tries UTF-8 and then estimates
the encoding from a sample. Short inputs can be ambiguous. Specify `-c gbk`
or `-c cp932` to select the encoding. Use `markitdown --help` or
`markitdown --capabilities` for installed options and the JSON format list.

| Documents | What is extracted |
| --- | --- |
| PDF | Text layer, layout-based lines, headings, aligned tables, links, annotations, form fields, bookmarks and page ranges |
| DOCX, PPTX, XLSX, XLS | Paragraphs, lists, tables, sheets, slide notes, comments, equations, cached chart or formula values and embedded pictures where available |
| ODT, ODS, ODP | Text, lists, worksheets, presentations and notes |
| HTML, XML, RSS, Atom | Headings, lists, links, tables, feed summaries and articles, record sets and preserved XML |
| ZIP, EPUB | Nested entries in filename order, book title, authors, description, navigation and chapters in spine order |
| EML, Outlook MSG | Headers, message bodies, inline pictures, attachments and embedded messages |
| CSV, TSV, JSON, JSONL, NDJSON, YAML, TOML | Tables, structured sections and code blocks |
| IPYNB | Markdown, fenced source, cell outputs and image attachments |
| Text, Markdown, SRT, VTT, TeX, RST, AsciiDoc | Text, timed captions and common markup constructs |
| JPEG, PNG, GIF, WebP, BMP, TIFF, WAV, MP3, M4A | Dimensions, selected image tags, audio properties and metadata |

## Output and images

```sh
markitdown --debug report.pdf -o report.json
markitdown --rag --chunk-size 1600 handbook.epub -o chunks.json
markitdown --provenance-out sources.json meeting.pptx -o meeting.md
markitdown batch --assets ./incoming ./converted
```

- `--debug` adds Markdown to the document metadata, warnings, asset inventory
  and source spans. `--provenance-out` writes just the supporting information.
  `--rag` returns chunks in reading order. Ranges are half-open UTF-16 offsets
  into the Markdown string. Concatenating chunk text restores that string.
  Labels identify pages, sheets and other document parts where available.
  Fallback labels reference rendered sections and Markdown lines, CSV/TSV
  records or rows in a JSON table.
- Common Word and PowerPoint equations become inline or display math.
  Fractions, roots, scripts and matrices retain their structure. Complex
  layout, accents and font styling may be simplified. Spreadsheet formulas
  use stored results when available and are never evaluated.
- By default embedded images contribute alternative text. Office pictures
  without a description can use their title or shape name. `--assets` with a
  file destination writes referenced images into `<destination>.assets/` and
  reuses identical bytes. For standalone markup this also copies relative
  raster images inside the input directory. Binary email attachments use
  generated filenames. Treat them as untrusted files. Existing assets with
  different content cause an error. `--keep-data-uris` embeds image data
  directly. Links in documents never trigger network requests.
- Batch conversion uses separate input and output directories, skips hidden
  files and symbolic links, and preserves subdirectories. `report.pdf` becomes
  `report.pdf.md`. Relative paths in the manifest and Markdown links use
  `/` on all platforms. The manifest records per-file status, warnings and output
  digests. On failure an unchanged prior result matching the last manifest
  moves to a recoverable `.stale` file. Files without a matching digest stay
  in place. Consume `ok` entries in the current manifest.
- PDF page parsing errors mark the result `partial` and expose
  `metadata.incomplete_pages`. A partial or failed conversion exits with
  code 1, including in batch mode. Resource limits stop the conversion.
  Check warnings separately for uncertain text coverage or missing glyphs.

## Optional local recognition

Install [Tesseract](https://tesseract-ocr.github.io/) and its language data.
For PDF pages also install `pdftoppm` from [Poppler](https://poppler.freedesktop.org/).
Only `--ocr` uses these programs. OCR processes a local image or the pages of
a local PDF that lack text. Pages with little text and substantial graphics
also get an OCR pass. Existing text is retained. Tesseract 5 supports adaptive
thresholding for these pages.

```sh
markitdown --ocr --ocr-language eng+chi_sim scan.pdf -o scan.md
```

For speech in local WAV, MP3 and M4A files, install [FFmpeg](https://ffmpeg.org/)
and [whisper-cli](https://github.com/ggml-org/whisper.cpp), and supply a
[local model file](https://github.com/ggml-org/whisper.cpp/tree/master/models).
Transcription is opt-in. The CLI pipes decoded audio to the recognizer and
removes its temporary text file after reading it. Accuracy depends on the
recording, model and language.

```sh
markitdown --transcribe /path/to/ggml-base.bin talk.m4a -o talk.md
```

XLSX and ODS use inline HTML for merged cells when feasible. Sheets with links
or excessive spans fall back to Markdown tables. The XLSX reader skips hidden
sheets, explicitly hidden rows and columns, and their cell comments. Hidden
PowerPoint slides are skipped. Visibility is not a redaction mechanism.
Chart caches and formulas can still refer to hidden data.
Reading order in complex layouts and mathematical notation is approximate.
This library does not evaluate macros or formulas, unlock
encrypted files or generate image descriptions.

## MoonBit library

```sh
moon add ZSeanYves/markitdown@0.11.0
```

Use `preferred_target = "native"` in `moon.mod` and add the following to `moon.pkg`.

```mbt
import {
  "ZSeanYves/markitdown/lib" @md,
}
supported_targets = "native"
```

```mbt
fn main {
  let doc = @md.convert_text("<h1>Guide</h1>", name="index.html")
  println(doc.content)
  let file = @md.convert_file("book.epub")
  for chunk in file.chunks(max_chars=1600) {
    println(chunk.text)
  }
}
```

`convert_text` and `convert_bytes` are synchronous. `convert_reader` and
`convert_file` perform asynchronous I/O. All return a `Document` or raise a
typed `ConvertError`. `name` is a detection hint for memory and reader inputs.
The library never writes output files. For external assets set
`images: External("images")` in `Options` and write `doc.assets` yourself.
Local image reads additionally require `read_local_images=true` on
`convert_file`. Applications can plug their own page recognizer into
`doc.with_ocr` or pass their own speech recognizer to `doc.with_transcript`.

The defaults allow 128 MiB of input, 512 MiB of expanded data and
96 Mi UTF-16 units of Markdown. Readers are buffered within the input limit.
XLSX worksheets are inflated in blocks. The converter retains cell values
until it knows the final table width and the links at the end of the sheet.
Tables are limited to 16 million cells after padding and 16,384 columns.
These are conversion budgets. Parsers, intermediate structures and OCR can
use additional memory. When processing untrusted files, also isolate the
process and bound memory, time and network access in the host.

## Development

```sh
moon check --target native --warn-list +73 --deny-warn
moon test --target native
moon test --target native --release
moon info
moon fmt --check
moon fmt --check tools/acceptance.mbtx
moon install ./ --bin _build/bin
moon run --target native tools/acceptance.mbtx -- _build/bin/markitdown samples
```

On Windows, pass `_build/bin/markitdown.exe` to the acceptance script.
Pushes and pull requests run the same checks on all three platforms using
the checked-in fixtures and showcase documents.
See their
[provenance and licenses](https://github.com/moonbit-community/markitdown/blob/main/samples/README.md).

After publishing, run [Native CI](https://github.com/moonbit-community/markitdown/actions/workflows/ci.yml)
with **Verify the latest Mooncakes install** enabled to test the default
`moon install` command and the published library on all three platforms.

For additional checks, open [External validation](https://github.com/moonbit-community/markitdown/actions/workflows/external.yml)
and select **Run workflow**. Only this manual workflow fetches the pinned
[quality lab](https://github.com/ZSeanYves/markitdown-quality-lab), which
maintains the fixtures, their licenses and the MoonBit test runner.

| Suite | What it runs |
| --- | --- |
| `smoke` | A sample covering every supported format |
| `quality` | Full content checks, source spans, chunks, asset exports and local OCR |
| `pdf` | Default CLI on 200 [OpenDataLoader Bench](https://github.com/opendataloader-project/opendataloader-bench) PDFs, scored by the upstream evaluator in an isolated Python environment |
| `benchmark` | End-to-end timings of the installed CLI with repeatability checks |
| `compare` | Content and timing checks on shared inputs with Microsoft MarkItDown |
| `stress` | Large files and deep nesting with elapsed time and peak memory |
| `all` | All of the above, reusing shared measurements |

Download the run artifact for per-file results and toolchain versions.
Durations include process startup and output collection. Compare runs on
similar machines. Only `compare` and `all` install the Python reference CLI.

## Dependencies and license

The implementation uses [MoonBit core](https://github.com/moonbitlang/core)
for archive access, I/O and CLI parsing. [mbchardet](https://github.com/Fyx-9998/mbchardet)
handles encoding detection and legacy text. [pdflite](https://github.com/moonbitlang/pdflite)
supplies PDF graphics state, font decoding and glyph geometry.
[MoonCCITT](https://github.com/bzdhxj/MoonCCITT) decodes fax and JBIG2
images for PNG export. Like
[Microsoft MarkItDown](https://github.com/microsoft/markitdown), this tool
targets readable content for downstream processing.

Apache-2.0. See [LICENSE](LICENSE) and the Unicode data [notice](NOTICE).
