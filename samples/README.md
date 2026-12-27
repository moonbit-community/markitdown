# Test documents

Run the installed CLI against these documents with the
[acceptance script](../tools/acceptance.mbtx). It writes to a temporary
directory. Generated conversions and exported files stay out of the repository.

## Synthetic cases

`fixtures/` contains project-owned test documents. Put regular inputs under
`contracts/<format>/`. A sibling `.expected.md` file specifies the Markdown
when its exact layout matters. Use `rejections/` for documents that cannot be
safely or meaningfully converted. The PDFs in `ocr/` need optional local OCR.

Two synthetic PDFs also have originals in `markitdown-quality-lab` at
`eb80a4a3ccc8ca2fa6b39816789a854ba2c20d2c`, under `external_main_process/pdf/`.
They are `rag/pdf_metadata_uri_link.pdf` and `markdown/pdf_simple_table_like.pdf`.

## Real documents

`showcase/` contains 27 documents and datasets. The
[manifest](showcase/MANIFEST.tsv) identifies each input, source URL,
derivation, size, digest and license. The license and provenance files beside
the inputs apply to those samples. They are excluded from the published module.

Keep external compatibility suites, performance baselines and private documents
outside this repository. Do not commit user data or unreviewed third-party
samples.
