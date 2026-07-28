///|
/// Parse an OpenMetrics floating-point token.
///
/// The grammar admits regular decimal/scientific notation plus `NaN`, `+Inf`
/// and `-Inf`.
pub fn parse_number(value : StringView) -> Result[Double, String] {
  match value {
    "NaN" => Ok(@double.not_a_number)
    "+Inf" | "Inf" => Ok(@double.infinity)
    "-Inf" => Ok(-@double.infinity)
    _ =>
      Ok(@string.parse_double(value)) catch {
        _ => Err("invalid OpenMetrics number '\{value}'")
      }
  }
}

///|
/// Emit an OpenMetrics floating-point token.
pub fn format_number(value : Double) -> String {
  if value.is_nan() {
    "NaN"
  } else if value == @double.infinity {
    "+Inf"
  } else if value == -@double.infinity {
    "-Inf"
  } else {
    value.to_string()
  }
}

///|
/// Parse the optional millisecond Unix timestamp used on sample and exemplar
/// lines.
pub fn parse_timestamp(value : StringView) -> Result[Int64, String] {
  Ok(@string.parse_int64(value, base=10)) catch {
    _ => Err("invalid timestamp '\{value}'")
  }
}
