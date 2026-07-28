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
fn same_label_group_ignoring(
  left : Array[Label],
  right : Array[Label],
  ignored : String,
) -> Bool {
  let mut left_count = 0
  let mut right_count = 0
  for label in left {
    if label.name != ignored {
      left_count += 1
    }
  }
  for label in right {
    if label.name != ignored {
      right_count += 1
    }
  }
  if left_count != right_count {
    return false
  }
  for label in left {
    if label.name == ignored {
      continue
    }
    let mut found = false
    for candidate in right {
      if candidate.name != ignored && candidate == label {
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
fn label_number(sample : Sample, name : StringView) -> Double? {
  match sample.label(name) {
    None => None
    Some(value) =>
      match parse_number(value) {
        Ok(number) => Some(number)
        Err(_) => None
      }
  }
}

///|
fn is_finite_number(value : Double) -> Bool {
  !value.is_nan() && value != @double.infinity && value != -@double.infinity
}

///|
fn is_nonnegative_integer(value : Double) -> Bool {
  is_finite_number(value) && value >= 0.0 && value.trunc() == value
}

///|
fn same_point_timestamp(left : Sample, right : Sample) -> Bool {
  match (left.timestamp, right.timestamp) {
    (None, None) => true
    (Some(left), Some(right)) => left == right
    _ => false
  }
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
    if label.name.has_prefix("_") {
      issues.push(
        ValidationIssue::error(
          "reserved_label_name",
          family,
          "\{location} label '\{label.name}' uses a reserved '_' prefix",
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
  validate_label_array(
    exemplar.labels,
    family.name,
    sample.name,
    "exemplar",
    issues,
  )
  let mut exemplar_size = 0
  for label in exemplar.labels {
    exemplar_size += label.name.char_length() + label.value.char_length()
  }
  if exemplar_size > 128 {
    issues.push(
      ValidationIssue::error(
        "exemplar_label_limit",
        family.name,
        "combined exemplar label names and values exceed 128 characters",
        sample=sample.name,
      ),
    )
  }
  let placement_ok = match family.metric_type {
    Counter => sample.name == "\{family.name}_total"
    Histogram | GaugeHistogram => sample.name == "\{family.name}_bucket"
    _ => false
  }
  if !placement_ok {
    issues.push(
      ValidationIssue::error(
        "exemplar_metric_type",
        family.name,
        "exemplars are only accepted on counter totals or histogram buckets",
        sample=sample.name,
      ),
    )
  }
  if sample.name == "\{family.name}_bucket" {
    match label_number(sample, "le") {
      Some(bound) =>
        if !bound.is_nan() && exemplar.value > bound {
          issues.push(
            ValidationIssue::error(
              "exemplar_outside_bucket",
              family.name,
              "exemplar value exceeds its bucket upper bound",
              sample=sample.name,
            ),
          )
        }
      None => ()
    }
  }
  match exemplar.timestamp {
    Some(timestamp) =>
      if !is_finite_number(timestamp) {
        issues.push(
          ValidationIssue::error(
            "invalid_exemplar_timestamp",
            family.name,
            "exemplar timestamp must be a finite Unix-second value",
            sample=sample.name,
          ),
        )
      }
    None => ()
  }
}

///|
fn validate_histogram_order(
  family : MetricFamily,
  issues : Array[ValidationIssue],
) -> Unit {
  let bucket_name = "\{family.name}_bucket"
  let count_name = if family.metric_type == GaugeHistogram {
    "\{family.name}_gcount"
  } else {
    "\{family.name}_count"
  }
  for index in 0..<family.samples.length() {
    let bucket = family.samples[index]
    if bucket.name != bucket_name {
      continue
    }
    let bound = match label_number(bucket, "le") {
      Some(value) => value
      None => continue
    }
    for other_index in (index + 1)..<family.samples.length() {
      let other = family.samples[other_index]
      if other.name != bucket_name ||
        !same_point_timestamp(bucket, other) ||
        !same_label_group_ignoring(bucket.labels, other.labels, "le") {
        continue
      }
      let other_bound = match label_number(other, "le") {
        Some(value) => value
        None => continue
      }
      if bound == other_bound {
        issues.push(
          ValidationIssue::error(
            "duplicate_bucket_bound",
            family.name,
            "one histogram label group repeats bucket bound \{format_number(bound)}",
            sample=bucket.name,
          ),
        )
      } else if (bound < other_bound && bucket.value > other.value) ||
        (other_bound < bound && other.value > bucket.value) {
        issues.push(
          ValidationIssue::error(
            "nonmonotonic_buckets",
            family.name,
            "cumulative histogram buckets decrease as their bounds increase",
            sample=bucket.name,
          ),
        )
      }
    }
    if bound == @double.infinity {
      let mut matching_count : Sample? = None
      for candidate in family.samples {
        if candidate.name == count_name &&
          same_point_timestamp(bucket, candidate) &&
          same_label_group_ignoring(bucket.labels, candidate.labels, "le") {
          matching_count = Some(candidate)
          break
        }
      }
      match matching_count {
        Some(count) =>
          if !bucket.value.is_nan() &&
            !count.value.is_nan() &&
            bucket.value != count.value {
            issues.push(
              ValidationIssue::error(
                "histogram_count_mismatch",
                family.name,
                "positive-infinity bucket must equal the family count",
                sample=bucket.name,
              ),
            )
          }
        None => ()
      }
    }
  }
}

///|
fn validate_histogram_components(
  family : MetricFamily,
  issues : Array[ValidationIssue],
) -> Unit {
  let bucket_name = "\{family.name}_bucket"
  let sum_name = if family.metric_type == GaugeHistogram {
    "\{family.name}_gsum"
  } else {
    "\{family.name}_sum"
  }
  let count_name = if family.metric_type == GaugeHistogram {
    "\{family.name}_gcount"
  } else {
    "\{family.name}_count"
  }
  for index in 0..<family.samples.length() {
    let anchor = family.samples[index]
    let mut first_in_group = true
    for previous in 0..<index {
      let candidate = family.samples[previous]
      if same_point_timestamp(anchor, candidate) &&
        same_label_group_ignoring(anchor.labels, candidate.labels, "le") {
        first_in_group = false
        break
      }
    }
    if !first_in_group {
      continue
    }
    let mut has_bucket = false
    let mut has_positive_infinity_bucket = false
    let mut has_sum = false
    let mut has_count = false
    let mut has_negative_bucket = false
    for candidate in family.samples {
      if !same_point_timestamp(anchor, candidate) ||
        !same_label_group_ignoring(anchor.labels, candidate.labels, "le") {
        continue
      }
      if candidate.name == bucket_name {
        has_bucket = true
        match label_number(candidate, "le") {
          Some(bound) => {
            if bound == @double.infinity {
              has_positive_infinity_bucket = true
            }
            if bound < 0.0 {
              has_negative_bucket = true
            }
          }
          None => ()
        }
      } else if candidate.name == sum_name {
        has_sum = true
      } else if candidate.name == count_name {
        has_count = true
      }
    }
    if !has_bucket {
      let code = if family.metric_type == GaugeHistogram {
        "incomplete_gaugehistogram"
      } else {
        "missing_histogram_bucket"
      }
      issues.push(
        ValidationIssue::error(
          code,
          family.name,
          "histogram metric point has no bucket samples",
          sample=anchor.name,
        ),
      )
    } else if !has_positive_infinity_bucket {
      issues.push(
        ValidationIssue::error(
          "missing_infinity_bucket",
          family.name,
          "histogram metric point requires an le=\"+Inf\" bucket",
          sample=anchor.name,
        ),
      )
    }
    if has_sum != has_count {
      let code = if family.metric_type == GaugeHistogram {
        "incomplete_gaugehistogram"
      } else {
        "incomplete_histogram"
      }
      let suffixes = if family.metric_type == GaugeHistogram {
        "_gsum and _gcount"
      } else {
        "_sum and _count"
      }
      issues.push(
        ValidationIssue::error(
          code,
          family.name,
          "\{suffixes} must either both be present or both be absent in one metric point",
          sample=anchor.name,
        ),
      )
    }
    if family.metric_type == Histogram && has_negative_bucket && has_sum {
      issues.push(
        ValidationIssue::error(
          "sum_with_negative_bucket",
          family.name,
          "histograms with negative bucket thresholds must not expose _sum",
          sample=anchor.name,
        ),
      )
    }
  }
}

///|
fn validate_summary_order(
  family : MetricFamily,
  issues : Array[ValidationIssue],
) -> Unit {
  for index in 0..<family.samples.length() {
    let quantile = family.samples[index]
    if quantile.name != family.name {
      continue
    }
    let value = match label_number(quantile, "quantile") {
      Some(value) => value
      None => continue
    }
    for other_index in (index + 1)..<family.samples.length() {
      let other = family.samples[other_index]
      if other.name != family.name ||
        !same_point_timestamp(quantile, other) ||
        !same_label_group_ignoring(quantile.labels, other.labels, "quantile") {
        continue
      }
      let other_value = match label_number(other, "quantile") {
        Some(number) => number
        None => continue
      }
      if value == other_value {
        issues.push(
          ValidationIssue::error(
            "duplicate_quantile",
            family.name,
            "one summary label group repeats quantile \{format_number(value)}",
            sample=quantile.name,
          ),
        )
      } else if (value < other_value && quantile.value > other.value) ||
        (other_value < value && other.value > quantile.value) {
        issues.push(
          ValidationIssue::error(
            "nonmonotonic_quantiles",
            family.name,
            "summary values decrease as quantiles increase",
            sample=quantile.name,
          ),
        )
      }
    }
  }
}

///|
fn validate_family_shape(
  family : MetricFamily,
  issues : Array[ValidationIssue],
) -> Unit {
  let mut has_counter_total = false
  for sample in family.samples {
    match family.metric_type {
      Counter =>
        if sample.name == "\{family.name}_total" {
          has_counter_total = true
          if sample.value.is_nan() || sample.value < 0.0 {
            issues.push(
              ValidationIssue::error(
                "negative_counter",
                family.name,
                "counter totals must be non-NaN and non-negative",
                sample=sample.name,
              ),
            )
          }
        }
      Histogram | GaugeHistogram => {
        if sample.name == "\{family.name}_bucket" {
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
                  if value.is_nan() {
                    issues.push(
                      ValidationIssue::error(
                        "invalid_bucket_bound",
                        family.name,
                        "bucket bounds must not be NaN",
                        sample=sample.name,
                      ),
                    )
                  }
              }
          }
          if !is_nonnegative_integer(sample.value) {
            issues.push(
              ValidationIssue::error(
                "invalid_bucket_count",
                family.name,
                "bucket counts must be non-negative integers",
                sample=sample.name,
              ),
            )
          }
        }
        if sample.name == "\{family.name}_sum" {
          if sample.value.is_nan() || sample.value < 0.0 {
            issues.push(
              ValidationIssue::error(
                "invalid_histogram_sum",
                family.name,
                "histogram sum must be non-NaN and non-negative",
                sample=sample.name,
              ),
            )
          }
        }
        if sample.name == "\{family.name}_count" {
          if !is_nonnegative_integer(sample.value) {
            issues.push(
              ValidationIssue::error(
                "invalid_histogram_count",
                family.name,
                "histogram count must be a non-negative integer",
                sample=sample.name,
              ),
            )
          }
        }
        if sample.name == "\{family.name}_gsum" {
          if sample.value.is_nan() {
            issues.push(
              ValidationIssue::error(
                "invalid_gaugehistogram_sum",
                family.name,
                "gauge-histogram sum must not be NaN",
                sample=sample.name,
              ),
            )
          }
        }
        if sample.name == "\{family.name}_gcount" {
          if !is_nonnegative_integer(sample.value) {
            issues.push(
              ValidationIssue::error(
                "invalid_gaugehistogram_count",
                family.name,
                "gauge-histogram count must be a non-negative integer",
                sample=sample.name,
              ),
            )
          }
        }
      }
      Summary =>
        if sample.name == "\{family.name}_sum" {
          if sample.value.is_nan() || sample.value < 0.0 {
            issues.push(
              ValidationIssue::error(
                "invalid_summary_sum",
                family.name,
                "summary sum must be non-NaN and non-negative",
                sample=sample.name,
              ),
            )
          }
        } else if sample.name == "\{family.name}_count" {
          if !is_nonnegative_integer(sample.value) {
            issues.push(
              ValidationIssue::error(
                "invalid_summary_count",
                family.name,
                "summary count must be a non-negative integer",
                sample=sample.name,
              ),
            )
          }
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
          if sample.value < 0.0 {
            issues.push(
              ValidationIssue::error(
                "negative_quantile_value",
                family.name,
                "summary quantile values must not be negative",
                sample=sample.name,
              ),
            )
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
      if !family.samples.is_empty() && !has_counter_total {
        issues.push(
          ValidationIssue::error(
            "missing_counter_total",
            family.name,
            "counter family has no _total sample",
          ),
        )
      }
    Unknown | Gauge | Histogram | GaugeHistogram | Summary | Info | StateSet =>
      ()
  }
  match family.metric_type {
    Histogram | GaugeHistogram => {
      validate_histogram_components(family, issues)
      validate_histogram_order(family, issues)
    }
    Summary => validate_summary_order(family, issues)
    Unknown | Counter | Gauge | Info | StateSet => ()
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
  if family.name.has_prefix("_") {
    issues.push(
      ValidationIssue::error(
        "reserved_family_name",
        family.name,
        "metric family names beginning with '_' are reserved",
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
    Some(unit) => {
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
      match family.metric_type {
        Info | StateSet =>
          issues.push(
            ValidationIssue::error(
              "unit_for_unitless_type",
              family.name,
              "info and stateset families must not declare a unit",
            ),
          )
        _ => ()
      }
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
    match sample.timestamp {
      Some(timestamp) =>
        if !is_finite_number(timestamp) {
          issues.push(
            ValidationIssue::error(
              "invalid_timestamp",
              family.name,
              "sample timestamp must be a finite Unix-second value",
              sample=sample.name,
            ),
          )
        }
      None => ()
    }
    let mut saw_same_series = false
    let mut saw_untimestamped_point = false
    let mut latest_timestamp : Double? = None
    for previous in 0..<index {
      let other = family.samples[previous]
      if other.name == sample.name &&
        same_label_set(other.labels, sample.labels) {
        saw_same_series = true
        match other.timestamp {
          None => saw_untimestamped_point = true
          Some(previous_time) =>
            match latest_timestamp {
              None => latest_timestamp = Some(previous_time)
              Some(latest) =>
                if previous_time > latest {
                  latest_timestamp = Some(previous_time)
                }
            }
        }
      }
    }
    if saw_same_series {
      match sample.timestamp {
        None =>
          issues.push(
            ValidationIssue::error(
              "duplicate_series",
              family.name,
              "sample repeats an existing name and label set without distinct timestamps",
              sample=sample.name,
            ),
          )
        Some(current_time) =>
          if saw_untimestamped_point {
            issues.push(
              ValidationIssue::error(
                "duplicate_series",
                family.name,
                "sample repeats an untimestamped name and label set",
                sample=sample.name,
              ),
            )
          } else {
            match latest_timestamp {
              Some(latest) =>
                if current_time <= latest {
                  issues.push(
                    ValidationIssue::error(
                      "nonmonotonic_timestamps",
                      family.name,
                      "repeated metric points require increasing timestamps",
                      sample=sample.name,
                    ),
                  )
                }
              None => ()
            }
          }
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
