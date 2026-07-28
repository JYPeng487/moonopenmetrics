///|
test "type-specific suffix validation rejects a bare counter sample" {
  let document = parse_ok(
    (
      #|# HELP requests processed requests
      #|# TYPE requests counter
      #|requests 1
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(has_issue(report, "sample_family_mismatch"), content="true")
  inspect(has_issue(report, "missing_counter_total"), content="true")
}

///|
test "histogram buckets must be cumulative" {
  let document = parse_ok(
    (
      #|# HELP latency_seconds request latency
      #|# TYPE latency_seconds histogram
      #|latency_seconds_bucket{route="/",le="0.1"} 5
      #|latency_seconds_bucket{route="/",le="0.5"} 4
      #|latency_seconds_bucket{route="/",le="+Inf"} 6
      #|latency_seconds_sum{route="/"} 1
      #|latency_seconds_count{route="/"} 6
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(document), "nonmonotonic_buckets"),
    content="true",
  )
}

///|
test "positive infinity bucket must equal histogram count" {
  let document = parse_ok(
    (
      #|# HELP latency_seconds request latency
      #|# TYPE latency_seconds histogram
      #|latency_seconds_bucket{le="+Inf"} 5
      #|latency_seconds_sum 1
      #|latency_seconds_count 4
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(document), "histogram_count_mismatch"),
    content="true",
  )
}

///|
test "duplicate and decreasing summary quantiles are diagnosed" {
  let document = parse_ok(
    (
      #|# HELP latency latency summary
      #|# TYPE latency summary
      #|latency{quantile="0.5"} 10
      #|latency{quantile="0.5"} 11
      #|latency{quantile="0.9"} 8
      #|latency_sum 20
      #|latency_count 2
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(has_issue(report, "duplicate_quantile"), content="true")
  inspect(has_issue(report, "nonmonotonic_quantiles"), content="true")
}

///|
test "exemplar label budget is enforced" {
  let long_value = "x".repeat(129).to_string()
  let family = @moonopenmetrics.MetricFamily::new(
    "requests",
    metric_type=@moonopenmetrics.Counter,
    help="processed requests",
  ).add_sample(
    @moonopenmetrics.Sample::new(
      "requests_total",
      1.0,
      exemplar=@moonopenmetrics.Exemplar::new(
        [@moonopenmetrics.Label::new("trace_id", long_value)],
        1.0,
      ),
    ),
  )
  let document : @moonopenmetrics.Document = {
    families: [family],
    has_eof: true,
  }
  inspect(
    has_issue(@moonopenmetrics.validate(document), "exemplar_label_limit"),
    content="true",
  )
}

///|
test "reserved underscore-prefixed labels are errors" {
  let document = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs{__internal="yes"} 1
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(report.error_count, content="1")
  inspect(has_issue(report, "reserved_label_name"), content="true")
}

///|
test "timestamped metric points may repeat only in increasing order" {
  let increasing = parse_ok(
    (
      #|# TYPE temperature_celsius gauge
      #|# HELP temperature_celsius observed temperature
      #|temperature_celsius{room="lab"} 20 1.25
      #|temperature_celsius{room="lab"} 21 2.5
      #|# EOF
      #|
    ),
  )
  let increasing_report = @moonopenmetrics.validate(increasing)
  inspect(has_issue(increasing_report, "duplicate_series"), content="false")
  inspect(
    has_issue(increasing_report, "nonmonotonic_timestamps"),
    content="false",
  )
  let decreasing = parse_ok(
    (
      #|# TYPE temperature_celsius gauge
      #|# HELP temperature_celsius observed temperature
      #|temperature_celsius{room="lab"} 20 1
      #|temperature_celsius{room="lab"} 22 3
      #|temperature_celsius{room="lab"} 21 2
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(decreasing), "nonmonotonic_timestamps"),
    content="true",
  )
}

///|
test "empty families and optional distribution components are valid" {
  let empty_gauge = parse_ok(
    (
      #|# TYPE waiting gauge
      #|# HELP waiting an intentionally empty family
      #|# EOF
      #|
    ),
  )
  inspect(@moonopenmetrics.validate(empty_gauge).is_valid(), content="true")
  let empty_histogram = parse_ok(
    (
      #|# TYPE waiting_seconds histogram
      #|# UNIT waiting_seconds seconds
      #|# HELP waiting_seconds an intentionally empty histogram family
      #|# EOF
      #|
    ),
  )
  inspect(@moonopenmetrics.validate(empty_histogram).is_valid(), content="true")
  let quantile_only = parse_ok(
    (
      #|# TYPE latency_seconds summary
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds latency quantiles
      #|latency_seconds{quantile="0.5"} 0.2
      #|latency_seconds{quantile="0.95"} 0.8
      #|# EOF
      #|
    ),
  )
  inspect(@moonopenmetrics.validate(quantile_only).is_valid(), content="true")
  let bucket_only = parse_ok(
    (
      #|# TYPE payload_bytes histogram
      #|# UNIT payload_bytes bytes
      #|# HELP payload_bytes payload sizes
      #|payload_bytes_bucket{le="1024"} 2
      #|payload_bytes_bucket{le="+Inf"} 3
      #|# EOF
      #|
    ),
  )
  inspect(@moonopenmetrics.validate(bucket_only).is_valid(), content="true")
}

///|
test "histogram components are checked per label group" {
  let document = parse_ok(
    (
      #|# TYPE latency_seconds histogram
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds_bucket{route="ok",le="+Inf"} 1
      #|latency_seconds_sum{route="ok"} 0.2
      #|latency_seconds_count{route="ok"} 1
      #|latency_seconds_bucket{route="incomplete",le="0.5"} 1
      #|latency_seconds_sum{route="incomplete"} 0.2
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(has_issue(report, "missing_infinity_bucket"), content="true")
  inspect(has_issue(report, "incomplete_histogram"), content="true")
}

///|
test "histogram exemplars may use an empty label set" {
  let document = parse_ok(
    (
      #|# TYPE latency_seconds histogram
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds_bucket{le="0.5"} 1 # {} 0.4 10.25
      #|latency_seconds_bucket{le="+Inf"} 1
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(report.is_valid(), content="true")
  inspect(has_issue(report, "empty_exemplar_labels"), content="false")
}

///|
test "unitless types and reserved family names are rejected" {
  let unitless = parse_ok(
    (
      #|# TYPE build_seconds info
      #|# UNIT build_seconds seconds
      #|# HELP build_seconds build metadata
      #|build_seconds_info{version="1.0"} 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(unitless), "unit_for_unitless_type"),
    content="true",
  )
  let reserved = parse_ok(
    (
      #|# TYPE _internal gauge
      #|# HELP _internal reserved family
      #|_internal 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(reserved), "reserved_family_name"),
    content="true",
  )
}

///|
test "counter and histogram count values obey numeric constraints" {
  let counter = parse_ok(
    (
      #|# TYPE requests counter
      #|# HELP requests request count
      #|requests_total NaN
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(counter), "negative_counter"),
    content="true",
  )
  let histogram = parse_ok(
    (
      #|# TYPE payload_bytes histogram
      #|# UNIT payload_bytes bytes
      #|# HELP payload_bytes payload sizes
      #|payload_bytes_bucket{le="+Inf"} 1.5
      #|payload_bytes_sum 4
      #|payload_bytes_count 1.5
      #|# EOF
      #|
    ),
  )
  let report = @moonopenmetrics.validate(histogram)
  inspect(has_issue(report, "invalid_bucket_count"), content="true")
  inspect(has_issue(report, "invalid_histogram_count"), content="true")
}

///|
test "histogram exemplar values stay within their bucket" {
  let document = parse_ok(
    (
      #|# TYPE latency_seconds histogram
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds_bucket{le="0.5"} 1 # {trace_id="abc"} 0.75
      #|latency_seconds_bucket{le="+Inf"} 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(document), "exemplar_outside_bucket"),
    content="true",
  )
}

///|
test "counter points reject decreases and incomplete created values" {
  let decreasing = parse_ok(
    (
      #|# TYPE requests counter
      #|# HELP requests request count
      #|requests_total 5 1
      #|requests_total 4 2
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(decreasing), "counter_decrease"),
    content="true",
  )
  let created_only = parse_ok(
    (
      #|# TYPE requests counter
      #|# HELP requests request count
      #|requests_total 5 1
      #|requests_created 2 2
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(created_only), "missing_counter_total"),
    content="true",
  )
  let invalid_created = parse_ok(
    (
      #|# TYPE requests counter
      #|# HELP requests request count
      #|requests_total 5
      #|requests_created NaN
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(invalid_created), "invalid_created"),
    content="true",
  )
}

///|
test "histogram and summary created values must be finite timestamps" {
  let histogram = parse_ok(
    (
      #|# TYPE latency_seconds histogram
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds_bucket{le="+Inf"} 0
      #|latency_seconds_created +Inf
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(histogram), "invalid_created"),
    content="true",
  )
  let summary = parse_ok(
    (
      #|# TYPE payload_bytes summary
      #|# UNIT payload_bytes bytes
      #|# HELP payload_bytes observed payload size
      #|payload_bytes_created -Inf
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(summary), "invalid_created"),
    content="true",
  )
}

///|
test "counter reset accepts a created time inside the sampling interval" {
  let document = parse_ok(
    (
      #|# TYPE requests counter
      #|# HELP requests request count
      #|requests_total 5 10
      #|requests_created 0 10
      #|requests_total 0 20
      #|requests_created 15 20
      #|# EOF
      #|
    ),
  )
  inspect(@moonopenmetrics.validate(document).is_valid(), content="true")
  let stale_created = parse_ok(
    (
      #|# TYPE requests counter
      #|# HELP requests request count
      #|requests_total 5 10
      #|requests_total 0 20
      #|requests_created 5 20
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(stale_created), "counter_decrease"),
    content="true",
  )
}

///|
test "histogram bucket text order is validated" {
  let document = parse_ok(
    (
      #|# TYPE latency_seconds histogram
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds_bucket{le="1"} 2
      #|latency_seconds_bucket{le="0.5"} 1
      #|latency_seconds_bucket{le="+Inf"} 2
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(document), "unsorted_buckets"),
    content="true",
  )
}

///|
test "distribution points enforce timestamps labels and empty quantiles" {
  let timestamped_summary = parse_ok(
    (
      #|# TYPE latency_seconds summary
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds{quantile="0.5"} 0.2 2
      #|latency_seconds{quantile="0.9"} 0.8 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(
      @moonopenmetrics.validate(timestamped_summary),
      "nonmonotonic_metric_points",
    ),
    content="true",
  )
  let empty_summary = parse_ok(
    (
      #|# TYPE latency_seconds summary
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds{quantile="0.5"} 0
      #|latency_seconds_count 0
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(
      @moonopenmetrics.validate(empty_summary),
      "quantile_without_observations",
    ),
    content="true",
  )
  let reserved_labels = parse_ok(
    (
      #|# TYPE payload_bytes histogram
      #|# UNIT payload_bytes bytes
      #|# HELP payload_bytes payload sizes
      #|payload_bytes_bucket{le="+Inf"} 1
      #|payload_bytes_sum{le="1"} 1
      #|payload_bytes_count{le="1"} 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(
      @moonopenmetrics.validate(reserved_labels),
      "reserved_component_label",
    ),
    content="true",
  )
  let reserved_summary = parse_ok(
    (
      #|# TYPE latency_seconds summary
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds_sum{quantile="0.5"} 1
      #|latency_seconds_count{quantile="0.5"} 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(
      @moonopenmetrics.validate(reserved_summary),
      "reserved_component_label",
    ),
    content="true",
  )
}

///|
test "bucket exemplars reject NaN and family-specific Infinity normalizes" {
  let document = parse_ok(
    (
      #|# TYPE latency_seconds histogram
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds_bucket{le="Infinity"} 1 # {} NaN
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(document), "exemplar_outside_bucket"),
    content="true",
  )
  inspect(
    @moonopenmetrics.encode(document).contains("le=\"+Inf\""),
    content="true",
  )
  let gauge = parse_ok(
    (
      #|# TYPE threshold gauge
      #|# HELP threshold opaque label
      #|threshold{le="Infinity"} 1
      #|# EOF
      #|
    ),
  )
  inspect(
    @moonopenmetrics.encode(gauge).contains("le=\"Infinity\""),
    content="true",
  )
}

///|
test "unit suffixes and family wire-name collisions are errors" {
  let bad_unit = parse_ok(
    (
      #|# TYPE jobs gauge
      #|# UNIT jobs seconds
      #|# HELP jobs active jobs
      #|jobs 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(bad_unit), "unit_suffix"),
    content="true",
  )
  let numeric_unit = parse_ok(
    (
      #|# TYPE metric_123 gauge
      #|# UNIT metric_123 123
      #|# HELP metric_123 numeric unit
      #|metric_123 1
      #|# EOF
      #|
    ),
  )
  inspect(@moonopenmetrics.validate(numeric_unit).is_valid(), content="true")
  let collision = parse_ok(
    (
      #|# TYPE foo counter
      #|# HELP foo counter
      #|foo_total 1
      #|# TYPE foo_total gauge
      #|# HELP foo_total gauge
      #|foo_total 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(collision), "family_name_collision"),
    content="true",
  )
}

///|
test "metric and metric-point interleaving is diagnosed" {
  let metrics = parse_ok(
    (
      #|# TYPE temperature gauge
      #|# HELP temperature temperature
      #|temperature{room="a"} 1
      #|temperature{room="b"} 2
      #|temperature{room="a"} 3
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(metrics), "interleaved_metrics"),
    content="true",
  )
  let points = parse_ok(
    (
      #|# TYPE temperature gauge
      #|# HELP temperature temperature
      #|temperature 1 1
      #|temperature 2 2
      #|temperature 3 1
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(@moonopenmetrics.validate(points), "interleaved_metric_points"),
    content="true",
  )
}

///|
test "multi-sample metrics cannot mix missing and explicit timestamps" {
  let summary = parse_ok(
    (
      #|# TYPE latency_seconds summary
      #|# UNIT latency_seconds seconds
      #|# HELP latency_seconds observed latency
      #|latency_seconds_count 1
      #|latency_seconds_sum 2 123
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(
      @moonopenmetrics.validate(summary),
      "mixed_metric_point_timestamps",
    ),
    content="true",
  )
  let states = parse_ok(
    (
      #|# TYPE mode stateset
      #|# HELP mode service mode
      #|mode{mode="ready"} 1
      #|mode{mode="draining"} 0 123
      #|# EOF
      #|
    ),
  )
  inspect(
    has_issue(
      @moonopenmetrics.validate(states),
      "mixed_metric_point_timestamps",
    ),
    content="true",
  )
}

///|
test "registry creates valid info and stateset families" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(
    registry.register("build", @moonopenmetrics.Info, help="build information"),
  )
  unit_ok(
    registry.register(
      "service_mode",
      @moonopenmetrics.StateSet,
      help="service operating mode",
    ),
  )
  unit_ok(
    registry.set_info("build", labels=[
      @moonopenmetrics.Label::new("version", "1.2.0"),
    ]),
  )
  unit_ok(registry.set_state("service_mode", "ready", true))
  unit_ok(registry.set_state("service_mode", "draining", false))
  let text = registry.to_text()
  inspect(text.contains("build_info{version=\"1.2.0\"} 1"), content="true")
  inspect(
    text.contains("service_mode{service_mode=\"ready\"} 1"),
    content="true",
  )
  inspect(
    @moonopenmetrics.validate(registry.snapshot()).error_count,
    content="0",
  )
}

///|
test "state registry protects its family-named label" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(registry.register("mode", @moonopenmetrics.StateSet))
  match
    registry.set_state("mode", "ready", true, labels=[
      @moonopenmetrics.Label::new("mode", "duplicate"),
    ]) {
    Ok(_) => fail("expected reserved label failure")
    Err(error) =>
      inspect(error.contains("reserved state label"), content="true")
  }
}

///|
test "registry replaces a complete summary label group" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(
    registry.register(
      "latency",
      @moonopenmetrics.Summary,
      help="latency summary",
    ),
  )
  unit_ok(
    registry.set_summary(
      "latency",
      [(0.5, 10.0), (0.9, 20.0), (0.99, 30.0)],
      100.0,
      8.0,
      labels=[@moonopenmetrics.Label::new("route", "/")],
    ),
  )
  unit_ok(
    registry.set_summary("latency", [(0.5, 11.0), (0.9, 21.0)], 101.0, 9.0, labels=[
      @moonopenmetrics.Label::new("route", "/"),
    ]),
  )
  let text = registry.to_text()
  inspect(text.contains("quantile=\"0.99\""), content="false")
  inspect(text.contains("latency_count{route=\"/\"} 9"), content="true")
  inspect(
    @moonopenmetrics.validate(registry.snapshot()).error_count,
    content="0",
  )
}

///|
test "summary registry rejects invalid quantile tables" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(registry.register("latency", @moonopenmetrics.Summary))
  match registry.set_summary("latency", [(0.9, 20.0), (0.5, 10.0)], 30.0, 2.0) {
    Ok(_) => fail("expected quantile ordering failure")
    Err(error) => inspect(error.contains("strictly increasing"), content="true")
  }
  match registry.set_summary("latency", [(0.5, 20.0), (0.9, 10.0)], 30.0, 2.0) {
    Ok(_) => fail("expected value ordering failure")
    Err(error) => inspect(error.contains("must not decrease"), content="true")
  }
}

///|
test "gauge-histogram setter emits a complete valid family" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(
    registry.register(
      "queue_depth",
      @moonopenmetrics.GaugeHistogram,
      help="queue depth distribution",
    ),
  )
  unit_ok(
    registry.set_gauge_histogram(
      "queue_depth",
      [(1.0, 2.0), (5.0, 7.0)],
      18.0,
      10.0,
    ),
  )
  let text = registry.to_text()
  inspect(text.contains("queue_depth_bucket{le=\"+Inf\"} 10"), content="true")
  inspect(text.contains("queue_depth_gsum 18"), content="true")
  inspect(text.contains("queue_depth_gcount 10"), content="true")
  inspect(
    @moonopenmetrics.validate(registry.snapshot()).error_count,
    content="0",
  )
}

///|
test "gauge-histogram setter rejects decreasing counts" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(registry.register("depth", @moonopenmetrics.GaugeHistogram))
  match
    registry.set_gauge_histogram("depth", [(1.0, 4.0), (5.0, 3.0)], 7.0, 5.0) {
    Ok(_) => fail("expected cumulative count failure")
    Err(error) => inspect(error.contains("must not decrease"), content="true")
  }
}

///|
test "registry reset keeps metadata and removal drops the family" {
  let registry = @moonopenmetrics.Registry::new()
  unit_ok(registry.register("jobs", @moonopenmetrics.Gauge, help="active jobs"))
  unit_ok(registry.set_gauge("jobs", 3.0))
  unit_ok(registry.reset_family("jobs"))
  match registry.snapshot().family("jobs") {
    None => fail("reset should retain family")
    Some(family) => inspect(family.samples.length(), content="0")
  }
  inspect(registry.remove_family("jobs"), content="true")
  inspect(registry.remove_family("jobs"), content="false")
  inspect(registry.length(), content="0")
}

///|
test "merge combines disjoint series in a shared family" {
  let left = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs{queue="a"} 1
      #|# EOF
      #|
    ),
  )
  let right = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs{queue="b"} 2
      #|# EOF
      #|
    ),
  )
  match @moonopenmetrics.merge(left, right) {
    Err(error) => fail(error.to_string())
    Ok(document) => {
      match document.family("jobs") {
        None => fail("missing merged family")
        Some(family) => inspect(family.samples.length(), content="2")
      }
      inspect(@moonopenmetrics.validate(document).error_count, content="0")
    }
  }
}

///|
test "merge conflict policies reject keep first or keep last" {
  let left = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs{queue="a"} 1
      #|# EOF
      #|
    ),
  )
  let right = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs{queue="a"} 2
      #|# EOF
      #|
    ),
  )
  match @moonopenmetrics.merge(left, right) {
    Ok(_) => fail("expected duplicate series failure")
    Err(error) =>
      inspect(error.message.contains("duplicate series"), content="true")
  }
  match @moonopenmetrics.merge(left, right, policy=@moonopenmetrics.KeepFirst) {
    Err(error) => fail(error.to_string())
    Ok(document) => inspect(document.families[0].samples[0].value, content="1")
  }
  match @moonopenmetrics.merge(left, right, policy=@moonopenmetrics.KeepLast) {
    Err(error) => fail(error.to_string())
    Ok(document) => inspect(document.families[0].samples[0].value, content="2")
  }
}

///|
test "merge rejects incompatible family metadata" {
  let gauge = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs 1
      #|# EOF
      #|
    ),
  )
  let counter = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs counter
      #|jobs_total 1
      #|# EOF
      #|
    ),
  )
  match @moonopenmetrics.merge(gauge, counter) {
    Ok(_) => fail("expected type conflict")
    Err(error) =>
      inspect(error.message.contains("conflicting TYPE"), content="true")
  }
}

///|
test "merge propagates missing EOF from any input" {
  let complete = parse_ok(
    (
      #|# HELP a a metric
      #|# TYPE a gauge
      #|a 1
      #|# EOF
      #|
    ),
  )
  let partial = parse_ok(
    (
      #|# HELP b b metric
      #|# TYPE b gauge
      #|b 2
      #|
    ),
  )
  match @moonopenmetrics.merge_all([complete, partial]) {
    Err(error) => fail(error.to_string())
    Ok(document) => {
      inspect(document.has_eof, content="false")
      inspect(
        has_issue(@moonopenmetrics.validate(document), "missing_eof"),
        content="true",
      )
    }
  }
}

///|
test "document selection copies named families and matching labels" {
  let document = parse_ok(
    (
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs{queue="a",region="east"} 1
      #|jobs{queue="b",region="west"} 2
      #|# HELP load system load
      #|# TYPE load gauge
      #|load 0.5
      #|# EOF
      #|
    ),
  )
  let named = document.select_families(["jobs"])
  inspect(named.families.length(), content="1")
  let east = document.select_labels([
    @moonopenmetrics.Label::new("region", "east"),
  ])
  inspect(east.families.length(), content="1")
  inspect(east.families[0].samples.length(), content="1")
  inspect(
    east.families[0].samples[0].label("queue") == Some("a"),
    content="true",
  )
}

///|
test "document summary counts samples labels exemplars and types" {
  let document = parse_ok(
    (
      #|# HELP requests processed requests
      #|# TYPE requests counter
      #|requests_total{method="GET"} 2 # {trace_id="abc"} 1
      #|# HELP jobs active jobs
      #|# TYPE jobs gauge
      #|jobs{queue="main"} 3
      #|# EOF
      #|
    ),
  )
  let summary = @moonopenmetrics.summarize(document)
  inspect(summary.family_count, content="2")
  inspect(summary.sample_count, content="2")
  inspect(summary.label_count, content="3")
  inspect(summary.exemplar_count, content="1")
  inspect(summary.counter_count, content="1")
  inspect(summary.gauge_count, content="1")
  inspect(
    summary.to_text(),
    content="families=2 samples=2 labels=3 exemplars=1 counter=1 gauge=1 histogram=0 gaugehistogram=0 summary=0 info=0 stateset=0 unknown=0",
  )
}

///|
test "validation issues have stable text rendering" {
  let issue = @moonopenmetrics.ValidationIssue::error(
    "bad_value",
    "jobs",
    "value is invalid",
    sample="jobs",
  )
  inspect(
    issue.to_text(),
    content="error [bad_value] family=jobs sample=jobs: value is invalid",
  )
  let document = parse_ok(
    (
      #|# TYPE jobs gauge
      #|jobs 1
      #|
    ),
  )
  let report = @moonopenmetrics.validate(document)
  inspect(report.to_text().contains("error [missing_eof]"), content="true")
  inspect(report.to_text().contains("warning [missing_help]"), content="true")
  inspect(
    report
    .to_text()
    .has_suffix("errors=\{report.error_count} warnings=\{report.warning_count}"),
    content="true",
  )
}
