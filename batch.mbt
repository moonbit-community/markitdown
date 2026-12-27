///|
/// Manifest entries use '/' on every platform. Resolve them as host paths
/// only at the filesystem boundary.
fn disk_path(root : String, rel : String) -> String {
  (@path.Path(root) / Path(rel)).to_string()
}

///|
fn contains_path(dir : String, p : String) -> Bool raise {
  let rel = @path.Path(p).relative(base=Path(dir))
  // A path on a different Windows volume stays absolute.
  !rel.is_absolute() && rel.0 != ".." && !rel.0.has_prefix("..\{@path.sep}")
}

///|
/// Only move an output if it is still byte-for-byte the previous result.
/// Neither manifest paths nor arbitrary files in the output tree are trusted.
async fn prior_outputs(report : String) -> Map[String, String] {
  let outputs = Map([])
  guard @fs.exists(report) && @fs.file_size(report) <= 32L * 1024L * 1024L else {
    return outputs
  }
  let json = @json.parse(@fs.read_text(report)) catch { _ => return outputs }
  if json is { "files": Array(items), .. } {
    for item in items {
      if item is { "output": String(path), "sha256": String(hash), .. } {
        outputs[path] = hash
      }
    }
  }
  outputs
}

///|
async fn retire_output(dest : String, rel : String, hash : String?) -> String? {
  let path = disk_path(dest, rel)
  guard hash is Some(expected) &&
    @fs.exists(path) &&
    @fs.kind(path, follow_symlink=false) is Regular &&
    @env.rand(12) is Some(random) else {
    return None
  }
  let digest = @sha256.Sha256()
  let file = @fs.open(path, mode=ReadOnly)
  {
    defer file.close()
    while file.read() is Some(bytes) {
      digest.update(bytes)
    }
  }
  guard @hex.encode(digest.finish()) == expected else { return None }
  let backup = rel + "." + @hex.encode(random) + ".stale"
  @fs.rename(path, disk_path(dest, backup))
  Some(backup)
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
  let report = safe_target(manifest.unwrap_or(disk_path(dest, "manifest.json")))
  guard !contains_path(root, report) else {
    raise CliError("manifest cannot replace an input")
  }
  let suffix = if config.output is Markdown { ".md" } else { ".json" }
  let files : Array[Json] = []
  let previous = prior_outputs(report)
  let mut partial = 0
  let mut errors = 0
  let dirs = [""]
  while dirs.pop() is Some(dir) {
    for
      name in @fs.readdir(disk_path(root, dir), sort=true, include_hidden=false) {
      let rel = dir + name
      let input = disk_path(root, rel)
      let output = disk_path(dest, rel)
      match @fs.kind(input, follow_symlink=false) {
        Directory => {
          @fs.mkdir(output, allow_existing=true)
          guard @fs.kind(output, follow_symlink=false) is Directory else {
            raise CliError("invalid output directory: " + output)
          }
          dirs.push(rel + "/")
        }
        Regular => {
          check_sidecar(output + suffix, report, assets=config.assets)
          try
            convert_one(config, input, output + suffix, None, batch=true)
          catch {
            e => {
              let backup = retire_output(
                dest,
                rel + suffix,
                previous.get(rel + suffix),
              ) catch {
                issue => {
                  @stdio.stderr.text.write(
                    "markitdown: could not move prior output for \{rel}: \{issue}\n",
                  )
                  None
                }
              }
              files.push({
                "input": rel,
                "status": "failed",
                "error": "\{e}",
                "backup": match backup {
                  Some(p) => Json(p)
                  None => Json::null()
                },
              })
              @stdio.stderr.text.write("markitdown: \{rel}: \{e}\n")
              errors += 1
            }
          } noraise {
            result => {
              if result.status == "partial" {
                partial += 1
              }
              files.push({
                "input": rel,
                "status": result.status,
                "format": result.format,
                "warnings": Json(result.warnings),
                "sha256": result.digest,
                "output": rel + suffix,
              })
            }
          }
        }
        _ => ()
      }
    }
  }
  let summary : Json = {
    "converted": files.length() - errors - partial,
    "partial": partial,
    "failed": errors,
    "files": files,
  }
  save(report, @utf8.encode(summary.stringify(indent=2) + "\n"))
  @stdio.stderr.text.write(
    "Converted \{files.length() - errors - partial} file(s), \{partial} partial, \{errors} failed. Manifest: \{report}\n",
  )
  if errors + partial > 0 {
    1
  } else {
    0
  }
}
