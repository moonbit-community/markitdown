///|
fn parse_json(text : StringView) -> Json raise ConvertError {
  @json.parse(text, preserve_number_repr=true, reject_duplicate_keys=true) catch {
    e => raise Invalid("JSON: \{e}")
  }
}

///|
fn scalar(value : Json) -> String {
  match value {
    String(s) => s
    _ => value.stringify()
  }
}

///|
fn records(out : Writer, data : Array[Json]) -> Unit raise ConvertError {
  let keys : Map[String, Unit] = Map([])
  for value in data {
    guard value is Object(fields) else {
      out.block(fence(Json::array(data).stringify(indent=2), "json"))
      return
    }
    for k, _ in fields {
      keys[k] = ()
    }
    check_shape(data.length(), keys.length())
  }
  if keys.is_empty() {
    out.block(fence(Json::array(data).stringify(), "json"))
    return
  }
  let header = keys.keys().to_array()
  let rows = [header]
  for value in data {
    if value is Object(fields) {
      rows.push(header.map(k => fields.get(k).map(scalar).unwrap_or("")))
    }
  }
  out.table(rows)
}

///|
fn render_value(
  out : Writer,
  value : Json,
  level~ : Int32 = 1,
) -> Unit raise ConvertError {
  match value {
    Object(fields) if !fields.is_empty() => {
      let rows = [["Key", "Value"]]
      for key, item in fields {
        if !(item is (Array(_) | Object(_))) {
          rows.push([key, scalar(item)])
        }
      }
      if rows.length() > 1 {
        out.table(rows)
      }
      for key, item in fields {
        if item is (Array(_) | Object(_)) {
          out.block(heading(level, key))
          if level < 6 {
            render_value(out, item, level=level + 1)
          } else {
            out.block(fence(item.stringify(indent=2), "json"))
          }
        }
      }
    }
    Array(values) => records(out, values)
    _ => out.block(scalar(value))
  }
}

///|
fn yaml_value(value : @yaml.Yaml, depth : Int32) -> Json raise ConvertError {
  guard depth < 96 else { raise Limit("YAML nesting") }
  match value {
    Integer(n) => Json::number(n.to_double(), repr=n.to_string())
    Real(_, repr~) => Json::string(repr)
    Map(fields) => Json::object(fields.map((_, v) => yaml_value(v, depth + 1)))
    Array(items) => Json::array(items.map(v => yaml_value(v, depth + 1)))
    BadValue => raise Invalid("unresolved YAML value")
    _ => value.to_json()
  }
}

///|
fn toml_json(value : @toml.TomlValue) -> Json {
  match value {
    TomlString(s) => Json::string(s)
    TomlBoolean(b) => Json::boolean(b)
    TomlArray(items) => Json::array(items.map(toml_json))
    TomlTable(fields) => {
      let obj = Map([])
      for k, v in fields {
        obj[k] = toml_json(v)
      }
      Json::object(obj)
    }
    _ => Json::string(value.to_string())
  }
}

///|
fn render_data(
  out : Writer,
  text : String,
  format : String,
) -> Unit raise ConvertError {
  match format {
    "jsonl" => {
      let values = []
      for i, line in text.split("\n").iter2() {
        let line = line.trim_start(chars=" \t\r\u001e\ufeff")
        if !line.is_empty() {
          values.push(
            parse_json(line) catch {
              e => raise Invalid("line \{i+1}: \{e}")
            },
          )
        }
      }
      if !values.is_empty() {
        records(out, values)
      }
    }
    "ipynb" => notebook(out, parse_json(text))
    "toml" => {
      let value = @toml.parse(text) catch {
        _ => {
          out.warn("Unparsed TOML preserved as source")
          out.block(fence(text, "toml"))
          return
        }
      }
      render_value(out, toml_json(value))
    }
    "yaml" => {
      // Do not recursively materialize an alias graph or discard comments
      // and directives in extended YAML documents.
      if (text.contains("&") && text.contains("*")) ||
        text.contains("!!") ||
        text.has_prefix("%") ||
        text.contains("\n%") {
        out.block(fence(text, "yaml"))
        return
      }
      let docs = @yaml.Yaml::load_from_string(text) catch {
        _ => {
          out.warn("Unparsed YAML preserved as source")
          out.block(fence(text, "yaml"))
          return
        }
      }
      for doc in docs {
        render_value(out, yaml_value(doc, 0))
      }
    }
    _ => render_value(out, parse_json(text))
  }
}

///|
fn notebook_text(value : Json) -> String {
  match value {
    String(s) => s
    Array(lines) => lines.map(scalar).join("")
    _ => ""
  }
}

///|
fn notebook_image(
  out : Writer,
  data : Json,
  alt : String,
) -> String? raise ConvertError {
  guard data is Object(parts) else { return None }
  for kind in ["image/png", "image/jpeg", "image/webp", "image/gif"] {
    guard parts.get(kind) is Some(value) else { continue }
    if out.options.images is AltText {
      return Some(alt)
    }
    let bytes = @base64.decode(notebook_text(value), ignore_whitespace=true) catch {
      _ => {
        out.warn("Invalid notebook image")
        return None
      }
    }
    return Some(out.image(bytes, alt))
  }
  None
}

///|
fn notebook_markdown(
  out : Writer,
  cell : Json,
  body : String,
) -> Unit raise ConvertError {
  guard cell is { "attachments": Object(items), .. } else {
    out.block(body)
    return
  }
  let buf = StringBuilder()
  let mut start = 0
  for image in image_refs(body) {
    if image.url.strip_prefix("attachment:") is Some(name) &&
      items.get(@percent.decode_lossy(name)) is Some(data) &&
      notebook_image(out, data, image.alt) is Some(rendered) {
      buf.write_view(body[start:image.start])
      buf.write_string(rendered)
      start = image.end
    }
  }
  buf.write_view(body[start:])
  out.block(buf.to_string())
}

///|
fn notebook(out : Writer, doc : Json) -> Unit raise ConvertError {
  guard doc is { "cells": Array(cells), .. } else {
    if doc is { "nbformat": _, .. } {
      out.warn("Unsupported notebook structure preserved as JSON")
      out.block(fence(doc.stringify(indent=2), "json"))
      return
    }
    raise Invalid("missing notebook cells")
  }
  let language = match doc {
    { "metadata": { "language_info": { "name": String(name), .. }, .. }, .. } =>
      name
    { "metadata": { "kernelspec": { "language": String(name), .. }, .. }, .. } =>
      name
    _ => ""
  }
  out.metadata["language"] = language
  out.metadata["cells"] = cells.length().to_string()
  if doc is { "nbformat": version, .. } {
    out.metadata["nbformat"] = scalar(version)
  }
  for i, cell in cells {
    let start = out.length
    guard cell is { "cell_type": String(kind), "source": source, .. } else {
      out.warn("Unrecognized notebook cell \{i+1} preserved as JSON")
      out.block(fence(cell.stringify(indent=2), "json"))
      out.mark(start, "cell \{i+1}")
      continue
    }
    let body = notebook_text(source)
    match kind {
      "code" => out.block(fence(body, language))
      "raw" => out.block(fence(body, ""))
      _ => notebook_markdown(out, cell, body)
    }
    if cell is { "outputs": Array(outputs), .. } {
      for result in outputs {
        match result {
          { "text": value, .. } =>
            out.block(fence(notebook_text(value), "text"))
          { "data": { "text/markdown": value, .. }, .. } =>
            out.block(notebook_text(value))
          { "data": { "text/html": value, .. }, .. } =>
            out.block(html_markdown(out, notebook_text(value), None))
          { "data": data, .. } =>
            if !(out.options.images is AltText) &&
              notebook_image(out, data, "Output") is Some(image) {
              out.block(image)
            } else if data is { "text/plain": value, .. } {
              out.block(fence(notebook_text(value), "text"))
            }
          { "ename": String(error), "evalue": String(reason), .. } =>
            out.block(fence("\{error}: \{reason}", "text"))
          _ => ()
        }
      }
    }
    out.mark(start, "cell \{i+1}")
  }
}
