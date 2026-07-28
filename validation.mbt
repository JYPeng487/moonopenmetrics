///|
/// Aggregated result of semantic validation.
pub(all) struct ValidationReport {
  issues : Array[ValidationIssue]
  error_count : Int
  warning_count : Int
} derive(Eq)

///|
/// Return whether the document passed without semantic errors.
pub fn ValidationReport::is_valid(self : ValidationReport) -> Bool {
  self.error_count == 0
}

///|
fn is_valid_unit(unit : StringView) -> Bool {
  if unit.is_empty() {
    return false
  }
  let mut first = true
  for char in unit.iter() {
    if first {
      if !char.is_ascii_alphabetic() {
        return false
      }
      first = false
    } else if !(char.is_ascii_alphabetic() ||
      char.is_ascii_digit() ||
      char == '_') {
      return false
    }
  }
  true
}

///|
fn labels_have_name(labels : Array[Label], name : String) -> Bool {
  for label in labels {
    if label.name == name {
      return true
    }
  }
  false
}

///|
fn same_label_set(left : Array[Label], right : Array[Label]) -> Bool {
  if left.length() != right.length() {
    return false
  }
  for label in left {
    let mut found = false
    for candidate in right {
      if candidate == label {
        found = true
        break
      }
    }
    if !found {
      return false
    }
  }
  true
}

///|
fn validate_label_array(
  labels : Array[Label],
  family : String,
  sample : String,
  location : String,
  issues : Array[ValidationIssue],
) -> Unit {
  for index in 0..<labels.length() {
    let label = labels[index]
    if !is_valid_label_name(label.name) {
      issues.push(
        ValidationIssue::error(
          "invalid_label_name",
          family,
          "\{location} label '\{label.name}' is not a valid label identifier",
          sample~,
        ),
      )
    }
    for previous in 0..<index {
      if labels[previous].name == label.name {
        issues.push(
          ValidationIssue::error(
            "duplicate_label",
            family,
            "\{location} repeats label '\{label.name}'",
            sample~,
          ),
        )
        break
      }
    }
  }
}

///|
fn validate_exemplar(
  family : MetricFamily,
  sample : Sample,
  exemplar : Exemplar,
  issues : Array[ValidationIssue],
) -> Unit {
  if exemplar.labels.is_empty() {
    issues.push(
      ValidationIssue::error(
        "empty_exemplar_labels",
        family.name,
        "an exemplar must contain at least one identifying label",
        sample=sample.name,
      ),
    )
  }
  validate_label_array(
    exemplar.labels,
    family.name,
    sample.name,
    "exemplar",
    issues,
  )
  match family.metric_type {
    Counter | Histogram | GaugeHistogram => ()
    _ =>
      issues.push(
        ValidationIssue::error(
          "exemplar_metric_type",
          family.name,
          "exemplars are only accepted on counter or histogram families",
          sample=sample.name,
        ),
      )
  }
}

///|
fn validate_family_shape(
  family : MetricFamily,
  issues : Array[ValidationIssue],
) -> Unit {
  let mut has_counter_total = false
  let mut has_bucket = false
  let mut has_positive_infinity_bucket = false
  let mut has_sum = false
  let mut has_count = false
  let mut has_gsum = false
  let mut has_gcount = false
  for sample in family.samples {
    match family.metric_type {
      Counter =>
        if sample.name == "\{family.name}_total" {
          has_counter_total = true
          if sample.value < 0.0 {
            issues.push(
              ValidationIssue::error(
                "negative_counter",
                family.name,
                "counter totals must not be negative",
                sample=sample.name,
              ),
            )
          }
        }
      Histogram | GaugeHistogram => {
        if sample.name == "\{family.name}_bucket" {
          has_bucket = true
          match sample.label("le") {
            None =>
              issues.push(
                ValidationIssue::error(
                  "missing_bucket_bound",
                  family.name,
                  "histogram buckets require an 'le' label",
                  sample=sample.name,
                ),
              )
            Some(bound) =>
              match parse_number(bound) {
                Err(_) =>
                  issues.push(
                    ValidationIssue::error(
                      "invalid_bucket_bound",
                      family.name,
                      "bucket bound '\{bound}' is not numeric",
                      sample=sample.name,
                    ),
                  )
                Ok(value) =>
                  if value == @double.infinity {
                    has_positive_infinity_bucket = true
                  }
              }
          }
          if sample.value < 0.0 {
            issues.push(
              ValidationIssue::error(
                "negative_bucket_count",
                family.name,
                "bucket counts must not be negative",
                sample=sample.name,
              ),
            )
          }
        }
        if sample.name == "\{family.name}_sum" {
          has_sum = true
        }
        if sample.name == "\{family.name}_count" {
          has_count = true
        }
        if sample.name == "\{family.name}_gsum" {
          has_gsum = true
        }
        if sample.name == "\{family.name}_gcount" {
          has_gcount = true
        }
      }
      Summary =>
        if sample.name == "\{family.name}_sum" {
          has_sum = true
        } else if sample.name == "\{family.name}_count" {
          has_count = true
        } else if sample.name == family.name {
          match sample.label("quantile") {
            None =>
              issues.push(
                ValidationIssue::error(
                  "missing_quantile",
                  family.name,
                  "summary observations require a 'quantile' label",
                  sample=sample.name,
                ),
              )
            Some(quantile) =>
              match parse_number(quantile) {
                Ok(value) =>
                  if value.is_nan() || value < 0.0 || value > 1.0 {
                    issues.push(
                      ValidationIssue::error(
                        "invalid_quantile",
                        family.name,
                        "quantile must be between 0 and 1",
                        sample=sample.name,
                      ),
                    )
                  }
                Err(_) =>
                  issues.push(
                    ValidationIssue::error(
                      "invalid_quantile",
                      family.name,
                      "quantile '\{quantile}' is not numeric",
                      sample=sample.name,
                    ),
                  )
              }
          }
        }
      Info =>
        if sample.name == "\{family.name}_info" && sample.value != 1.0 {
          issues.push(
            ValidationIssue::error(
              "invalid_info_value",
              family.name,
              "info samples must have value 1",
              sample=sample.name,
            ),
          )
        }
      StateSet => {
        if !labels_have_name(sample.labels, family.name) {
          issues.push(
            ValidationIssue::error(
              "missing_state_label",
              family.name,
              "stateset samples require a label named after the metric family",
              sample=sample.name,
            ),
          )
        }
        if sample.value != 0.0 && sample.value != 1.0 {
          issues.push(
            ValidationIssue::error(
              "invalid_state_value",
              family.name,
              "stateset sample values must be 0 or 1",
              sample=sample.name,
            ),
          )
        }
      }
      Unknown | Gauge => ()
    }
  }
  match family.metric_type {
    Counter =>
      if !has_counter_total {
        issues.push(
          ValidationIssue::error(
            "missing_counter_total",
            family.name,
            "counter family has no _total sample",
          ),
        )
      }
    Histogram => {
      if !has_bucket {
        issues.push(
          ValidationIssue::error(
            "missing_histogram_bucket",
            family.name,
            "histogram family has no bucket samples",
          ),
        )
      } else if !has_positive_infinity_bucket {
        issues.push(
          ValidationIssue::error(
            "missing_infinity_bucket",
            family.name,
            "histogram family requires an le=\"+Inf\" bucket",
          ),
        )
      }
      if !has_sum || !has_count {
        issues.push(
          ValidationIssue::error(
            "incomplete_histogram",
            family.name,
            "histogram family requires _sum and _count samples",
          ),
        )
      }
    }
    GaugeHistogram =>
      if !has_bucket || !has_gsum || !has_gcount {
        issues.push(
          ValidationIssue::error(
            "incomplete_gaugehistogram",
            family.name,
            "gaugehistogram requires _bucket, _gsum and _gcount samples",
          ),
        )
      }
    Summary =>
      if !has_sum || !has_count {
        issues.push(
          ValidationIssue::error(
            "incomplete_summary",
            family.name,
            "summary family requires _sum and _count samples",
          ),
        )
      }
    Unknown | Gauge | Info | StateSet => ()
  }
}

///|
fn validate_family(
  family : MetricFamily,
  issues : Array[ValidationIssue],
) -> Unit {
  if !is_valid_metric_name(family.name) {
    issues.push(
      ValidationIssue::error(
        "invalid_family_name",
        family.name,
        "family name is not a valid metric identifier",
      ),
    )
  }
  if family.samples.is_empty() {
    issues.push(
      ValidationIssue::error(
        "empty_family",
        family.name,
        "metric family has metadata but no samples",
      ),
    )
  }
  if family.help is None {
    issues.push(
      ValidationIssue::warning(
        "missing_help",
        family.name,
        "metric family has no HELP directive",
      ),
    )
  }
  if family.metric_type == Unknown {
    issues.push(
      ValidationIssue::warning(
        "unknown_type",
        family.name,
        "metric family has no concrete TYPE",
      ),
    )
  }
  match family.unit {
    Some(unit) =>
      if !is_valid_unit(unit) {
        issues.push(
          ValidationIssue::error(
            "invalid_unit",
            family.name,
            "unit '\{unit}' is not a valid unit identifier",
          ),
        )
      } else if !family.name.has_suffix("_\{unit}") {
        issues.push(
          ValidationIssue::warning(
            "unit_suffix",
            family.name,
            "family name should end with '_\{unit}'",
          ),
        )
      }
    None => ()
  }
  for index in 0..<family.samples.length() {
    let sample = family.samples[index]
    if !is_valid_metric_name(sample.name) {
      issues.push(
        ValidationIssue::error(
          "invalid_sample_name",
          family.name,
          "sample name '\{sample.name}' is invalid",
          sample=sample.name,
        ),
      )
    }
    if !sample_matches_family(family, sample.name) {
      issues.push(
        ValidationIssue::error(
          "sample_family_mismatch",
          family.name,
          "sample '\{sample.name}' does not belong to this family type",
          sample=sample.name,
        ),
      )
    }
    validate_label_array(
      sample.labels,
      family.name,
      sample.name,
      "sample",
      issues,
    )
    match sample.exemplar {
      Some(exemplar) => validate_exemplar(family, sample, exemplar, issues)
      None => ()
    }
    for previous in 0..<index {
      let other = family.samples[previous]
      if other.name == sample.name &&
        same_label_set(other.labels, sample.labels) {
        issues.push(
          ValidationIssue::error(
            "duplicate_series",
            family.name,
            "sample repeats an existing name and label set",
            sample=sample.name,
          ),
        )
        break
      }
    }
  }
  validate_family_shape(family, issues)
}

///|
/// Validate document-level and metric-family semantics.
pub fn validate(document : Document) -> ValidationReport {
  let issues : Array[ValidationIssue] = []
  if !document.has_eof {
    issues.push(
      ValidationIssue::error(
        "missing_eof", "", "OpenMetrics 1.0 documents must end with # EOF",
      ),
    )
  }
  for index in 0..<document.families.length() {
    let family = document.families[index]
    for previous in 0..<index {
      if document.families[previous].name == family.name {
        issues.push(
          ValidationIssue::error(
            "duplicate_family",
            family.name,
            "metric family name appears more than once",
          ),
        )
      }
    }
    validate_family(family, issues)
  }
  let mut error_count = 0
  let mut warning_count = 0
  for issue in issues {
    match issue.severity {
      Error => error_count += 1
      Warning => warning_count += 1
    }
  }
  { issues, error_count, warning_count }
}

///|
/// Return true when semantic validation finds no errors.
pub fn is_valid(document : Document) -> Bool {
  validate(document).is_valid()
}
