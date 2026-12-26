# Working on markitdown

This is a MoonBit Native module. The root package owns the CLI. The public
library and format readers live in `lib/`. Both packages use `moon.pkg`, and
the module manifest is `moon.mod`.

Keep `///|` separators between MoonBit blocks. Use `_test.mbt` files for
black-box tests and `_wbtest.mbt` only when testing internal behavior is
necessary. Place deprecated API blocks in `deprecated.mbt` when needed.
Use `.mbtx` for repository automation.

Follow the [development checks](README.md#development). Run `moon info` and
`moon fmt` after edits. Review changes to generated `.mbti` files. Format the
standalone acceptance script with `moon fmt tools/acceptance.mbtx` if edited.
Update a snapshot only after reviewing the intended change in behavior.
For CLI and format changes, run the installed CLI acceptance suite described
in the README. Follow the [sample policy](samples/README.md) for new fixtures.
