///|
/// Stable input kinds accepted by the 0.8 API.
#derive(Eq, @debug.Debug)
pub(all) enum InputKind {
  Path
  Text
  Bytes
  Reader
}

///|
pub extend InputKind with Eq::{equal, not_equal}

///|
pub extend InputKind with @debug.Debug::{to_repr}

///|
/// An input whose storage details remain private to the API adapter.
///
/// Use the `Input::from_*` constructors instead of depending on the legacy
/// `input` package. This keeps the parser and source implementation replaceable.
struct Input {
  source : @input.InputSource
  kind : InputKind
}

///|
/// Product conversion strategies supported by the stable API.
#derive(Eq, @debug.Debug)
pub(all) enum ConvertMode {
  Balanced
  Accurate
  Stream
}

///|
pub extend ConvertMode with Eq::{equal, not_equal}

///|
pub extend ConvertMode with @debug.Debug::{to_repr}

///|
/// Stable output representations.
#derive(Eq, @debug.Debug)
pub(all) enum OutputMode {
  Markdown
  Debug
  Rag
}

///|
pub extend OutputMode with Eq::{equal, not_equal}

///|
pub extend OutputMode with @debug.Debug::{to_repr}

///|
/// Stable resource ceilings for one conversion.
#derive(Eq, @debug.Debug)
pub struct ResourceLimits {
  max_rows : Int32
  max_cols : Int32
  max_cells : Int32
  max_line_chars : Int32
  max_input_bytes : Int64
  max_asset_bytes : Int64
  max_total_asset_bytes : Int64
  max_temporary_bytes : Int64?
}

///|
pub extend ResourceLimits with Eq::{equal, not_equal}

///|
pub extend ResourceLimits with @debug.Debug::{to_repr}

///|
/// Stable RAG chunking policy.
#derive(Eq, @debug.Debug)
pub struct RagOptions {
  chunk_size : Int32
  chunk_overlap : Int32
  preserve_heading_path : Bool
  preserve_source_ref : Bool
  split_tables : Bool
  split_code_blocks : Bool
}

///|
pub extend RagOptions with Eq::{equal, not_equal}

///|
pub extend RagOptions with @debug.Debug::{to_repr}

///|
/// Stable 0.8 conversion options.
#derive(Eq, @debug.Debug)
pub struct ConvertOptions {
  mode : ConvertMode
  output_mode : OutputMode
  format_hint : String?
  limits : ResourceLimits
  rag : RagOptions
}

///|
pub extend ConvertOptions with Eq::{equal, not_equal}

///|
pub extend ConvertOptions with @debug.Debug::{to_repr}

///|
/// Diagnostic severity exposed independently from internal parser models.
#derive(Eq, @debug.Debug)
pub(all) enum DiagnosticSeverity {
  Warning
  Error
}

///|
pub extend DiagnosticSeverity with Eq::{equal, not_equal}

///|
pub extend DiagnosticSeverity with @debug.Debug::{to_repr}

///|
/// One stable, machine-classifiable conversion diagnostic.
#derive(Eq, @debug.Debug)
pub struct Diagnostic {
  code : String
  severity : DiagnosticSeverity
  message : String
}

///|
pub extend Diagnostic with Eq::{equal, not_equal}

///|
pub extend Diagnostic with @debug.Debug::{to_repr}

///|
/// Stable execution provenance. Every field is implementation-neutral text.
#derive(Eq, @debug.Debug)
pub struct Provenance {
  detected_format : String
  selected_route : String
  route_reason : String
  parser_mode : String
  fidelity_mode : String
  output_mode : String
  execution_profile : String
  lowering_profile : String
  render_profile : String
  route_fidelity_status : String
  applied_accurate_features : Array[String]
  strategy_switches : Array[String]
}

///|
pub extend Provenance with Eq::{equal, not_equal}

///|
pub extend Provenance with @debug.Debug::{to_repr}

///|
/// Stable source-local geometry.
#derive(Eq, @debug.Debug)
pub struct BoundingBox {
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
}

///|
pub extend BoundingBox with Eq::{equal, not_equal}

///|
pub extend BoundingBox with @debug.Debug::{to_repr}

///|
/// Stable source location independent of parser and IR implementation types.
#derive(Eq, @debug.Debug)
pub struct SourceRef {
  file_id : String?
  format : String?
  page : Int32?
  bbox : BoundingBox?
  line_start : Int32?
  line_end : Int32?
  byte_start : Int32?
  byte_end : Int32?
  time_start : String?
  time_end : String?
  xpath : String?
  json_pointer : String?
  yaml_path : String?
  html_path : String?
  markdown_path : String?
  container_path : String?
  entry_path : String?
  entry_index : Int32?
  entry_format : String?
  inner_path : String?
  sheet : String?
  cell_range : String?
  slide : Int32?
  shape_id : String?
  relationship_id : String?
  chapter_href : String?
  extra : Map[String, String]
}

///|
pub extend SourceRef with Eq::{equal, not_equal}

///|
pub extend SourceRef with @debug.Debug::{to_repr}

///|
/// Stable provenance entry for one block or asset.
#derive(Eq, @debug.Debug)
pub struct SourceMapEntry {
  primary_ref : SourceRef?
  refs : Array[SourceRef]
  merged_from : Array[SourceRef]
  confidence : Int32?
  relation : String?
}

///|
pub extend SourceMapEntry with Eq::{equal, not_equal}

///|
pub extend SourceMapEntry with @debug.Debug::{to_repr}

///|
/// Stable source map aligned with converted block and asset order.
#derive(Eq, @debug.Debug)
pub struct SourceMap {
  document_ref : SourceRef?
  block_entries : Array[SourceMapEntry]
  asset_entries : Array[SourceMapEntry]
}

///|
pub extend SourceMap with Eq::{equal, not_equal}

///|
pub extend SourceMap with @debug.Debug::{to_repr}

///|
/// Asset categories emitted by conversion.
#derive(Eq, @debug.Debug)
pub(all) enum AssetKind {
  Image
  Attachment
  Link
  Embedded
  Unknown
}

///|
pub extend AssetKind with Eq::{equal, not_equal}

///|
pub extend AssetKind with @debug.Debug::{to_repr}

///|
/// Materializable stable asset content.
#derive(Eq, @debug.Debug)
pub(all) enum AssetPayload {
  Bytes(Bytes)
  Utf8(String)
  SourcePath(String)
}

///|
pub extend AssetPayload with Eq::{equal, not_equal}

///|
pub extend AssetPayload with @debug.Debug::{to_repr}

///|
/// One materializable or logical asset discovered during conversion.
#derive(Eq, @debug.Debug)
pub struct Asset {
  kind : AssetKind
  id : String
  path : String?
  mime_type : String?
  source_ref : SourceRef?
  payload : AssetPayload?
  attrs : Map[String, String]
}

///|
pub extend Asset with Eq::{equal, not_equal}

///|
pub extend Asset with @debug.Debug::{to_repr}

///|
/// One retrieval-oriented output chunk.
#derive(Eq, @debug.Debug)
pub struct Chunk {
  id : String
  kind : String
  text : String
  heading_path : Array[String]
  source_refs : Array[SourceRef]
  asset_refs : Array[String]
  metadata_json : String
}

///|
pub extend Chunk with Eq::{equal, not_equal}

///|
pub extend Chunk with @debug.Debug::{to_repr}

///|
/// Stable conversion output shared by Markdown, debug, and RAG modes.
#derive(Eq, @debug.Debug)
pub struct Output {
  content : String
  detected_format : String
  convert_mode : ConvertMode
  output_mode : OutputMode
  metadata_json : String
  diagnostics : Array[Diagnostic]
  provenance : Provenance
  assets : Array[Asset]
  source_map : SourceMap?
  chunks : Array[Chunk]
}

///|
pub extend Output with Eq::{equal, not_equal}

///|
pub extend Output with @debug.Debug::{to_repr}

///|
/// Caller-owned asynchronous output callbacks. Conversion waits for each
/// write before advancing and calls finish only after all output succeeds.
pub struct OutputSink {
  write : async (String) -> Result[Unit, String]
  finish : async () -> Result[Unit, String]
}

///|
/// Conversion side channels returned after sink delivery, without retaining
/// the rendered body or retrieval chunk text.
#derive(Eq, @debug.Debug)
pub struct ConversionSummary {
  detected_format : String
  convert_mode : ConvertMode
  output_mode : OutputMode
  metadata_json : String
  diagnostics : Array[Diagnostic]
  assets : Array[Asset]
  source_map : SourceMap?
  chunk_count : Int32
}

///|
pub extend ConversionSummary with Eq::{equal, not_equal}

///|
pub extend ConversionSummary with @debug.Debug::{to_repr}

///|
/// Stability level of a format capability.
#derive(Eq, @debug.Debug)
#warnings("-unused_constructor")
pub(all) enum CapabilityStatus {
  Stable
  Experimental
  ExternalRuntime
  Unsupported
}

///|
pub extend CapabilityStatus with Eq::{equal, not_equal}

///|
pub extend CapabilityStatus with @debug.Debug::{to_repr}

///|
/// Public capability declaration for one accepted format label.
#derive(Eq, @debug.Debug)
pub struct Capability {
  format : String
  canonical_format : String
  status : CapabilityStatus
  input_kinds : Array[InputKind]
  convert_modes : Array[ConvertMode]
  output_modes : Array[OutputMode]
  external_requirements : Array[String]
}

///|
pub extend Capability with Eq::{equal, not_equal}

///|
pub extend Capability with @debug.Debug::{to_repr}

///|
/// Stable machine-readable conversion error identifiers.
#derive(Eq, @debug.Debug)
pub(all) enum ErrorCode {
  UnsupportedCapability
  DetectionFailed
  ParseFailed
  RenderFailed
  ResourceLimitExceeded
  InvalidOption
}

///|
pub extend ErrorCode with Eq::{equal, not_equal}

///|
pub extend ErrorCode with @debug.Debug::{to_repr}

///|
/// Typed conversion failures returned by the 0.8 API.
#derive(Eq, @debug.Debug)
pub(all) suberror ConvertError {
  UnsupportedCapability(String)
  DetectionFailed(String)
  ParseFailed(String)
  RenderFailed(String)
  ResourceLimitExceeded(kind~ : String, observed~ : Int64, limit~ : Int64)
  InvalidOption(String)
}

///|
pub extend ConvertError with Eq::{equal, not_equal}

///|
pub extend ConvertError with @debug.Debug::{to_repr}

///|
/// Marker for the compatibility surface frozen for the 0.8 release line.
struct ApiV0_8 {
  marker : Unit
}

///|
/// Version bridge data that callers can inspect before a future 1.0 migration.
#derive(Eq, @debug.Debug)
pub struct ApiV1Migration {
  source_version : String
  target_version : String
  stable_package : String
  breaking_changes_allowed_before_target : Bool
}

///|
pub extend ApiV1Migration with Eq::{equal, not_equal}

///|
pub extend ApiV1Migration with @debug.Debug::{to_repr}
