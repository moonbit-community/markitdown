# Contributing

Use the MoonBit Native backend on Windows x86-64, Linux x86-64 or macOS arm64. The
[CI workflow](.github/workflows/ci.yml) pins the release toolchain.
Run the [development checks](README.md#development) from the repository root.
Review the generated `.mbti` diff when changing the public library.

Keep conversion logic in `lib/`. File destinations, network requests and
optional local programs belong to the CLI. Use `.mbtx` for repository tools.
Use `moonbitlang/core/path` for host paths. Keep `/` in archive entries,
Markdown links and relative paths in the batch manifest.

Add a focused test for the observable behavior you change. Small inputs
can live in tests. For a standalone document, follow the
[sample policy](samples/README.md). Keep the external quality corpus
outside the checkout. For performance work, report the input, toolchain,
machine, command and results for both revisions.
