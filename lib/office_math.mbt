///|
/// The DrawingML math wrapper and Word paragraphs use the same OMML tree.
fn office_math(el : @xml.Element) -> String raise ConvertError {
  if el.local_name() == "m" {
    return el
      .elements()
      .filter(e => e.local_name() is ("oMath" | "oMathPara"))
      .map(office_math)
      .join(" ")
  }
  let delimiter = if el.local_name() == "oMathPara" { "$$" } else { "$" }
  let body = math_tex(el, 0).trim()
  if body.is_empty() {
    ""
  } else {
    "\{delimiter}\{body}\{delimiter}"
  }
}

///|
/// Math runs contain Unicode text, not TeX commands. Fold mathematical
/// font variants only, leaving operators and superscript characters intact.
fn math_literal(s : String) -> String {
  let buf = StringBuilder()
  for c in s {
    match c {
      '\\' => buf.write_string("\\backslash{}")
      '$' | '%' | '#' | '{' | '}' | '&' | '_' => {
        buf.write_char('\\')
        buf.write_char(c)
      }
      '^' => buf.write_string("\\hat{}")
      '~' => buf.write_string("\\sim{}")
      _ =>
        if c.to_int() >= 0x1d400 &&
          c.to_int() <= 0x1d7ff &&
          @decomposition.get_compat_decomposition(c) is Some(chars) {
          buf.write_string(String::from_array(chars))
        } else {
          buf.write_char(c)
        }
    }
  }
  buf.to_string()
}

///|
fn math_tex(el : @xml.Element, depth : Int32) -> String raise ConvertError {
  guard depth <= 64 else { raise Limit("Office math nesting") }
  let tag = el.local_name()
  if tag == "t" {
    return math_literal(el.text())
  }
  if tag.has_suffix("Pr") {
    return ""
  }
  fn arg(name : String) -> String raise ConvertError {
    match child(el, name) {
      Some(e) => math_tex(e, depth + 1)
      None => ""
    }
  }
  fn prop(name : String) -> String? {
    if child(el, tag + "Pr") is Some(props) && child(props, name) is Some(p) {
      let prefix = p.prefix()
      return p.get_attr(if prefix == "" { "val" } else { prefix + ":val" })
    }
    None
  }
  fn symbol(name : String, fallback : String) -> String {
    match prop(name) {
      Some(value) if !value.char_length_ge(2) => value
      _ => fallback
    }
  }
  fn group(name : String, prefix : String) -> String raise ConvertError {
    let body = arg(name)
    if body.is_empty() {
      ""
    } else {
      prefix + "{" + body + "}"
    }
  }
  fn join_children(name : String, sep : String) -> String raise ConvertError {
    el
    .elements()
    .filter(e => name == "" || e.local_name() == name)
    .map(e => math_tex(e, depth + 1))
    .join(sep)
  }
  match tag {
    "f" => {
      let fraction = if prop("type") == Some("noBar") {
        "\\genfrac{}{}{0pt}{}"
      } else {
        "\\frac"
      }
      fraction + "{" + arg("num") + "}{" + arg("den") + "}"
    }
    "rad" => {
      let deg = arg("deg")
      let index = if deg == "" { "" } else { "[" + deg + "]" }
      "\\sqrt" + index + "{" + arg("e") + "}"
    }
    "sSub" | "sSup" | "sSubSup" =>
      arg("e") + group("sub", "_") + group("sup", "^")
    "limLow" => arg("e") + group("lim", "_")
    "limUpp" => arg("e") + group("lim", "^")
    "d" => {
      fn delimiter(name : String, fallback : String) -> String {
        match symbol(name, fallback) {
          "" => "."
          "⟨" => "\\langle "
          "⟩" => "\\rangle "
          value => math_literal(value)
        }
      }
      "\\left" +
      delimiter("begChr", "(") +
      join_children("e", math_literal(symbol("sepChr", "|"))) +
      "\\right" +
      delimiter("endChr", ")")
    }
    "nary" => {
      let op = match symbol("chr", "∫") {
        "∑" => "\\sum"
        "∏" => "\\prod"
        "∫" => "\\int"
        "∬" => "\\iint"
        "∮" => "\\oint"
        value => math_literal(value)
      }
      op + group("sub", "_") + group("sup", "^") + " " + arg("e")
    }
    "m" => "\\begin{matrix}" + join_children("mr", " \\\\ ") + "\\end{matrix}"
    "mr" => join_children("e", " & ")
    "eqArr" =>
      "\\begin{aligned}" + join_children("e", " \\\\ ") + "\\end{aligned}"
    _ => join_children("", "")
  }
}
