///|
fn parse_ok(input : StringView) -> @moonopenmetrics.Document raise {
  match @moonopenmetrics.parse(input) {
    Ok(document) => document
    Err(error) => fail(error.to_string())
  }
}

///|
fn unit_ok(result : Result[Unit, String]) -> Unit raise {
  match result {
    Ok(_) => ()
    Err(error) => fail(error)
  }
}

///|
fn has_issue(report : @moonopenmetrics.ValidationReport, code : String) -> Bool {
  for issue in report.issues {
    if issue.code == code {
      return true
    }
  }
  false
}

///|
test "well-formed counter gauge and histogram families validate" {
  let document = parse_ok(
    (
      #|# HELP requests processed requests
      #|# TYPE requests counter
      #|requests_total{method="GET"} 3
      #|# HELP temperature_celsius room temperature
      #|# TYPE temperature_celsius gauge
      #|# UNIT temperature_celsius celsius
      #|temperature_celsius 21.5
      #|# HELP latency_seconds request latency
      #|# TYPE latency_seconds histogram
      #|# UNIT latency_seconds seconds
      #|latency_seconds_bucket{le="0.1"} 1
      #|latency_seconds_bucket{le="+Inf"} 3
      #|latency_seconds_sum 0.5
      #|latency_seconds_count 3
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(report.error_count, content="0")
  inspect(report.warning_count, content="0")
  inspect(report.is_valid(), content="true")
}

///|
test "missing EOF is a semantic error rather than a parse failure" {
  let document = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs 2
      #|
    ),
  )
  inspect(document.has_eof, content="false")
  let report = @moonopenmetrics.validate(document)
  inspect(has_issue(report, "missing_eof"), content="true")
  inspect(report.is_valid(), content="false")
}

///|
test "duplicate labels and duplicate series are reported" {
  let document = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs{queue="a",queue="b"} 1
      #|jobs{queue="a",queue="b"} 2
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(has_issue(report, "duplicate_label"), content="true")
  inspect(has_issue(report, "duplicate_series"), content="true")
}

///|
test "counter validation enforces totals and non-negative values" {
  let missing = parse_ok(
    (
      #|# HELP requests processed requests
      #|# TYPE requests counter
      #|requests_created 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(missing), "missing_counter_total"),
    content="true",
  )
  let negative = parse_ok(
    (
      #|# HELP requests processed requests
      #|# TYPE requests counter
      #|requests_total -1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(negative), "negative_counter"),
    content="true",
  )
}

///|
test "histogram validation checks le and positive infinity bucket" {
  let document = parse_ok(
    (
      #|# HELP latency_seconds request latency
      #|# TYPE latency_seconds histogram
      #|latency_seconds_bucket 1
      #|latency_seconds_sum 0.1
      #|latency_seconds_count 1
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(has_issue(report, "missing_bucket_bound"), content="true")
  inspect(has_issue(report, "missing_infinity_bucket"), content="true")
}

///|
test "summary info and stateset type rules are checked" {
  let summary = parse_ok(
    (
      #|# HELP latency latency summary
      #|# TYPE latency summary
      #|latency{quantile="1.5"} 10
      #|latency_sum 10
      #|latency_count 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(summary), "invalid_quantile"),
    content="true",
  )
  let info = parse_ok(
    (
      #|# HELP build build information
      #|# TYPE build info
      #|build_info{version="1"} 2
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(info), "invalid_info_value"),
    content="true",
  )
  let states = parse_ok(
    (
      #|# HELP mode current mode
      #|# TYPE mode stateset
      #|mode{state="ready"} 3
      #|# EOF
      #|
    ),
  )
  let state_report = @moonopenmetrics.validate(states)
  inspect(has_issue(state_report, "missing_state_label"), content="true")
  inspect(has_issue(state_report, "invalid_state_value"), content="true")
}

///|
test "empty exemplar labels are valid but metric placement is checked" {
  let document = parse_ok(
    (
      #|# HELP temperature current temperature
      #|# TYPE temperature gauge
      #|temperature 20 # {} 20
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(has_issue(report, "empty_exemplar_labels"), content="false")
  inspect(has_issue(report, "exemplar_metric_type"), content="true")
}

///|
test "registry updates counters and gauges deterministically" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(
    registry.register(
      "requests",
      @moonopenmetrics.Counter,
      help="processed requests",
    ),
  )
  unit_ok(
    registry.register(
      "temperature_celsius",
      @moonopenmetrics.Gauge,
      help="room temperature",
      unit="celsius",
    ),
  )
  unit_ok(
    registry.increment_counter("requests", labels=[
      @moonopenmetrics.Label::new("method", "GET"),
    ]),
  )
  unit_ok(
    registry.increment_counter("requests", delta=2.0, labels=[
      @moonopenmetrics.Label::new("method", "GET"),
    ]),
  )
  unit_ok(registry.set_gauge("temperature_celsius", 21.5))
  inspect(registry.length(), content="2")
  let snapshot = registry.snapshot()
  inspect(@moonopenmetrics.validate(snapshot).error_count, content="0")
  inspect(
    registry.to_text().contains("requests_total{method=\"GET\"} 3"),
    content="true",
  )
  inspect(
    registry.to_text().contains("temperature_celsius 21.5"),
    content="true",
  )
}

///|
test "registry rejects duplicate families type mismatches and negative deltas" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(registry.register("jobs", @moonopenmetrics.Gauge))
  match registry.register("jobs", @moonopenmetrics.Gauge) {
    Ok(_) => fail("expected duplicate registration failure")
    Err(error) => inspect(error.contains("already registered"), content="true")
  }
  match registry.increment_counter("jobs") {
    Ok(_) => fail("expected type mismatch")
    Err(error) => inspect(error.contains("expected counter"), content="true")
  }
  unit_ok(registry.register("requests", @moonopenmetrics.Counter))
  match registry.increment_counter("requests", delta=-1.0) {
    Ok(_) => fail("expected negative delta failure")
    Err(error) => inspect(error.contains("non-negative"), content="true")
  }
}

///|
test "histogram observation maintains cumulative buckets sum and count" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(
    registry.register(
      "latency_seconds",
      @moonopenmetrics.Histogram,
      help="request latency",
      unit="seconds",
    ),
  )
  unit_ok(registry.observe_histogram("latency_seconds", 0.2, [0.1, 0.5]))
  unit_ok(registry.observe_histogram("latency_seconds", 0.8, [0.1, 0.5]))
  let text = registry.to_text()
  inspect(text.contains("latency_seconds_bucket{le=\"0.1\"} 0"), content="true")
  inspect(text.contains("latency_seconds_bucket{le=\"0.5\"} 1"), content="true")
  inspect(
    text.contains("latency_seconds_bucket{le=\"+Inf\"} 2"),
    content="true",
  )
  inspect(text.contains("latency_seconds_sum 1"), content="true")
  inspect(text.contains("latency_seconds_count 2"), content="true")
  inspect(
    @moonopenmetrics.validate(registry.snapshot()).error_count,
    content="0",
  )
}

///|
test "histogram registry rejects unordered or infinite finite buckets" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(registry.register("size_bytes", @moonopenmetrics.Histogram))
  match registry.observe_histogram("size_bytes", 2.0, [5.0, 1.0]) {
    Ok(_) => fail("expected unordered bounds failure")
    Err(error) => inspect(error.contains("strictly increasing"), content="true")
  }
  match registry.observe_histogram("size_bytes", 2.0, [@double.infinity]) {
    Ok(_) => fail("expected infinity bound failure")
    Err(error) => inspect(error.contains("finite"), content="true")
  }
}
