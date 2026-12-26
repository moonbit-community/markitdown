///|
fn normalized_lines(text : String) -> String {
  if text.contains_char('\r') {
    text.replace_all(old="\r\n", new="\n").replace_all(old="\r", new="\n")
  } else {
    text
  }
}

///|
fn render_subtitles(out : Writer, text : String) -> Unit raise ConvertError {
  let mut cues = 0
  for block in normalized_lines(text).split("\n\n") {
    let block = block.trim()
    if block.has_prefix("NOTE") ||
      block.has_prefix("STYLE") ||
      block.has_prefix("REGION") {
      continue
    }
    guard block.split_once("-->") is Some((left, right)) &&
      right.trim_start().split_once("\n") is Some((end, content)) else {
      continue
    }
    let from = left.rev_after("\n").unwrap_or(left).trim()
    let to = end.before(" ").unwrap_or(end).trim()
    if !from.contains(":") || !to.contains(":") || content.trim().is_empty() {
      continue
    }
    let time = "\{from} --> \{to}"
    let body = if content.contains("<") {
      @html.parse(content.to_owned()).text()
    } else {
      content.to_owned()
    }
    let start = out.length
    out.block("**\{time}**  \n\{body.trim()}")
    out.mark(start, time)
    cues += 1
  }
  if cues == 0 && !text.trim().is_empty() {
    raise Invalid("no subtitle cues")
  }
}

///|
fn tex_inline(line : StringView) -> String {
  let buf = StringBuilder()
  for rest = line {
    lexmatch rest {
      (
        re"\\" +
        (re"textbf|textit|emph|texttt|url|href" as cmd) +
        re"[{]" +
        (re"[^{}]*" as value) +
        re"[}]",
        before=prefix,
        after=tail,
      ) => {
        buf.write_view(prefix)
        match cmd {
          "textbf" => buf.write_string("**\{value}**")
          "texttt" => buf.write_string(inline_code(value))
          "url" => buf.write_string(link(value, value))
          "href" => {
            if tail.strip_prefix("{") is Some(s) &&
              s.split_once("}") is Some((label, next)) {
              buf.write_string(link(label, value))
              continue next
            }
            buf.write_view(value)
          }
          _ => buf.write_string("*\{value}*")
        }
        continue tail
      }
      _ => {
        buf.write_view(rest)
        break
      }
    }
  }
  buf
  .to_string()
  .replace_all(old="\\%", new="%")
  .replace_all(old="\\&", new="&")
  .replace_all(old="\\_", new="_")
}

///|
fn tex_line(line : StringView) -> String {
  if line.has_prefix("%") ||
    line.has_prefix("\\documentclass") ||
    line.has_prefix("\\usepackage") ||
    line.has_prefix("\\maketitle") ||
    line.has_prefix("\\begin{document}") ||
    line.has_prefix("\\end{document}") ||
    line.has_prefix("\\begin{itemize}") ||
    line.has_prefix("\\end{itemize}") ||
    line.has_prefix("\\begin{enumerate}") ||
    line.has_prefix("\\end{enumerate}") {
    return ""
  }
  if line.strip_prefix("\\item") is Some(body) {
    return "- " + tex_inline(body.trim_start())
  }
  lexmatch line {
    (
      re"^\\includegraphics(\[[^\]]*\])?[{]" +
      (re"[^}]*" as src) +
      re"[}]",
      after=tail,
    ) => image_link("", src) + tex_inline(tail)
    (
      re"^\\" +
      (
        re"chapter|title|author|date|section|subsection|subsubsection|paragraph" as cmd
      ) +
      re"\*?[{]" +
      (re"[^}]*" as value) +
      re"[}]",
      after=_,
    ) => {
      let level = match cmd {
        "chapter" | "title" | "section" => 1
        "subsection" => 2
        "subsubsection" => 3
        "paragraph" => 4
        _ => return value.to_owned()
      }
      heading(level, value)
    }
    _ => tex_inline(line)
  }
}

///|
fn rst_level(underline : StringView) -> Int32? {
  guard underline.length() >= 3 &&
    underline.all(c => c.to_int() == underline[0].to_int()) else {
    return None
  }
  match underline[0] {
    '=' => Some(1)
    '-' => Some(2)
    '~' => Some(3)
    '^' => Some(4)
    '"' => Some(5)
    _ => None
  }
}

///|
fn render_markup(
  out : Writer,
  text : String,
  format : String,
) -> Unit raise ConvertError {
  let lines = normalized_lines(text).split("\n").to_array()
  let body = []
  let mut i = 0
  while i < lines.length() {
    let raw = lines[i]
    let s = raw.trim()
    i += 1
    if s == "" {
      if !body.is_empty() && body.last() != Some("") {
        body.push("")
      }
      continue
    }
    if (format == "tex" && s.has_prefix("\\begin{verbatim}")) ||
      (format == "asciidoc" && s is ("----" | "...." | "____")) {
      let stop = if format == "tex" { "\\end{verbatim}" } else { s.to_owned() }
      let start = i
      while i < lines.length() && lines[i].trim() != stop {
        i += 1
      }
      let literal = lines[start:i].to_owned().join("\n")
      if i < lines.length() {
        i += 1
      }
      body.push(
        if stop == "____" {
          quoted(literal)
        } else {
          fence(literal, "")
        },
      )
      continue
    }
    match format {
      "tex" => {
        let item = tex_line(s)
        if item != "" {
          body.push(item)
        }
      }
      "rst" =>
        if i < lines.length() && rst_level(lines[i].trim()) is Some(level) {
          body.push(heading(level, s))
          i += 1
        } else if s.has_suffix("::") ||
          s.has_prefix(".. code-block::") ||
          s.has_prefix(".. code::") {
          let directive = s.has_prefix(".. ")
          let lang = if directive {
            s.after("::").unwrap_or("").trim().to_owned()
          } else {
            ""
          }
          if !directive && s != "::" {
            body.push(s[:s.length() - 1].to_owned())
          }
          while i < lines.length() && lines[i].trim().is_empty() {
            i += 1
          }
          let code = []
          let indent = if i < lines.length() {
            lines[i].length() - lines[i].trim_start().length()
          } else {
            0
          }
          while indent > 0 &&
                i < lines.length() &&
                (
                  lines[i].trim().is_empty() ||
                  lines[i].length() - lines[i].trim_start().length() >= indent
                ) {
            code.push(lines[i][indent:].to_owned())
            i += 1
          }
          if !code.is_empty() {
            body.push(fence(code.join("\n"), lang))
            body.push("")
          }
        } else if s.has_prefix(".. image::") || s.has_prefix(".. figure::") {
          body.push(image_link("", s.after("::").unwrap_or("").trim()))
        } else if s.has_prefix(".. ") && s.contains("::") {
          body.push(quoted(s[3:].replace(old="::", new=":")))
        } else {
          body.push(raw.to_owned())
        }
      _ => {
        if s.has_prefix("//") {
          continue
        }
        if s.split_once(" ") is Some((prefix, title)) &&
          prefix.all(c => c == '=') {
          body.push(heading(prefix.length(), title))
        } else if s.has_prefix("image::") &&
          s[7:].split_once("[") is Some((src, label)) {
          body.push(image_link(label.trim_end(chars="]"), src))
        } else if s.has_prefix("include::") {
          body.push(inline_code(s))
        } else {
          body.push(raw.to_owned())
        }
      }
    }
  }
  out.block(body.join("\n"))
}
