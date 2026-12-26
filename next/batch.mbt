///|
fn contains_path(dir : String, p : String) -> Bool {
  dir == p || p.has_prefix(dir.trim_end(chars="/").to_owned() + "/")
}

///|
/// Preserve the input extension so a.docx and a.pdf can coexist. Never walk
/// output directories or symlinks, and reject aliased manifest destinations.
async fn convert_directory(
  config : Settings,
  source : String,
  target : String,
  manifest : String?,
) -> Int32 {
  let root = @fs.realpath(source)
  guard @fs.kind(root) is Directory else {
    raise CliError("expected an input directory")
  }
  @fs.mkdir(target, recursive=true, allow_existing=true)
  let dest = @fs.realpath(target)
  guard !contains_path(root, dest) && !contains_path(dest, root) else {
    raise CliError("batch input and output directories must be disjoint")
  }
  let report = safe_target(manifest.unwrap_or(dest + "/manifest.json"))
  guard !contains_path(root, report) else {
    raise CliError("manifest cannot replace an input")
  }
  let suffix = if config.output is Markdown { ".md" } else { ".json" }
  let files : Array[Json] = []
  let mut errors = 0
  let dirs = [""]
  while dirs.pop() is Some(dir) {
    for name in @fs.readdir(root + "/" + dir, sort=true, include_hidden=false) {
      let rel = dir + name
      let input = root + "/" + rel
      let output = dest + "/" + rel
      match @fs.kind(input, follow_symlink=false) {
        Directory => {
          @fs.mkdir(output, allow_existing=true)
          guard @fs.kind(output, follow_symlink=false) is Directory else {
            raise CliError("invalid output directory: " + output)
          }
          dirs.push(rel + "/")
        }
        Regular => {
          guard output + suffix != report else {
            raise CliError("manifest collides with batch output")
          }
          try convert_one(config, input, output + suffix, None) catch {
            e => {
              files.push({ "input": rel, "error": "\{e}" })
              @stdio.stderr.text.write("markitdown: \{rel}: \{e}\n")
              errors += 1
            }
          } noraise {
            kind =>
              files.push({
                "input": rel,
                "format": kind,
                "output": rel + suffix,
              })
          }
        }
        _ => ()
      }
    }
  }
  let summary : Json = {
    "converted": files.length() - errors,
    "failed": errors,
    "files": files,
  }
  save(report, @utf8.encode(summary.stringify(indent=2) + "\n"))
  @stdio.stderr.text.write(
    "Converted \{files.length() - errors} file(s), \{errors} failed. Manifest: \{report}\n",
  )
  if errors > 0 {
    1
  } else {
    0
  }
}
