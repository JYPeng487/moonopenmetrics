///|
test "metric and label identifiers use interoperable ASCII grammar" {
  inspect(
    @moonopenmetrics.is_valid_metric_name("http_requests_total"),
    content="true",
  )
  inspect(
    @moonopenmetrics.is_valid_metric_name(":runtime_ticks"),
    content="true",
  )
  inspect(@moonopenmetrics.is_valid_metric_name("9invalid"), content="false")
  inspect(@moonopenmetrics.is_valid_label_name("status_code"), content="true")
  inspect(@moonopenmetrics.is_valid_label_name(":bad"), content="false")
}

///|
test "label values and HELP text round trip escapes" {
  let original = "line one\n\"quoted\"\\tail"
  let encoded = @moonopenmetrics.escape_label_value(original)
  inspect(encoded, content="line one\\n\\\"quoted\\\"\\\\tail")
  match @moonopenmetrics.unescape_label_value(encoded) {
    Ok(decoded) => inspect(decoded, content="line one\n\"quoted\"\\tail")
    Err(error) => fail(error)
  }
  let help = "first line\npath\\name"
  match @moonopenmetrics.unescape_help(@moonopenmetrics.escape_help(help)) {
    Ok(decoded) => inspect(decoded, content="first line\npath\\name")
    Err(error) => fail(error)
  }
}

///|
test "HELP quotes round trip and invalid escapes are rejected" {
  match @moonopenmetrics.unescape_label_value("\\t") {
    Ok(_) => fail("expected unsupported escape to fail")
    Err(error) => inspect(error, content="unsupported escape sequence \\t")
  }
  match @moonopenmetrics.unescape_help("\\\"") {
    Ok(value) => inspect(value, content="\"")
    Err(error) => fail(error)
  }
  match @moonopenmetrics.unescape_help("\\t") {
    Ok(_) => fail("expected unsupported HELP escape to fail")
    Err(error) => inspect(error, content="unsupported escape sequence \\t")
  }
}

///|
test "OpenMetrics special numbers parse and format" {
  match @moonopenmetrics.parse_number("+Inf") {
    Ok(value) => inspect(@moonopenmetrics.format_number(value), content="+Inf")
    Err(error) => fail(error)
  }
  match @moonopenmetrics.parse_number("-Inf") {
    Ok(value) => inspect(@moonopenmetrics.format_number(value), content="-Inf")
    Err(error) => fail(error)
  }
  match @moonopenmetrics.parse_number("NaN") {
    Ok(value) => inspect(value.is_nan(), content="true")
    Err(error) => fail(error)
  }
  match @moonopenmetrics.parse_number("-infinity") {
    Ok(value) => inspect(@moonopenmetrics.format_number(value), content="-Inf")
    Err(error) => fail(error)
  }
  match @moonopenmetrics.parse_number("nan") {
    Ok(value) => inspect(value.is_nan(), content="true")
    Err(error) => fail(error)
  }
  match @moonopenmetrics.parse_number("1.25e2") {
    Ok(value) => inspect(value, content="125")
    Err(error) => fail(error)
  }
}

///|
test "malformed numeric tokens fail without raising" {
  match @moonopenmetrics.parse_number("12ms") {
    Ok(_) => fail("expected number failure")
    Err(error) => inspect(error, content="invalid OpenMetrics number '12ms'")
  }
  match @moonopenmetrics.parse_timestamp("1520879607.789") {
    Ok(timestamp) => inspect(timestamp, content="1520879607.789")
    Err(error) => fail(error)
  }
  match @moonopenmetrics.parse_number("1_000") {
    Ok(_) => fail("OpenMetrics numbers must not use underscores")
    Err(error) => inspect(error, content="invalid OpenMetrics number '1_000'")
  }
  match @moonopenmetrics.parse_number("0x10") {
    Ok(_) => fail("OpenMetrics numbers must be decimal")
    Err(error) => inspect(error, content="invalid OpenMetrics number '0x10'")
  }
  match @moonopenmetrics.parse_timestamp("1_000") {
    Ok(_) => fail("timestamps must not use underscores")
    Err(error) => inspect(error, content="invalid timestamp '1_000'")
  }
  match @moonopenmetrics.parse_number("1e9999") {
    Ok(_) => fail("overflowing decimal must not become an infinity token")
    Err(_) => ()
  }
  match @moonopenmetrics.parse_timestamp("1e9999") {
    Ok(_) => fail("overflowing timestamp must not be accepted")
    Err(_) => ()
  }
}

///|
test "label set parser accepts whitespace and Unicode values" {
  match
    @moonopenmetrics.parse_label_set(
      "{method=\"GET\", status = \"成功\",path=\"a\\\\b\"}",
    ) {
    Err(error) => fail(error)
    Ok(labels) => {
      inspect(labels.length(), content="3")
      inspect(labels[1].name, content="status")
      inspect(labels[1].value, content="成功")
      inspect(
        @moonopenmetrics.encode_label_set(labels),
        content="{method=\"GET\",status=\"成功\",path=\"a\\\\b\"}",
      )
    }
  }
}

///|
test "label set parser rejects missing quotes and trailing comma" {
  match @moonopenmetrics.parse_label_set("{method=GET}") {
    Ok(_) => fail("expected unquoted label to fail")
    Err(error) => inspect(error, content="expected quoted label value")
  }
  match @moonopenmetrics.parse_label_set("{method=\"GET\",}") {
    Ok(_) => fail("expected trailing comma to fail")
    Err(error) => inspect(error, content="trailing comma in label set")
  }
}

///|
test "sample parser handles labels, timestamps, and exemplars" {
  let input = "http_requests_total{method=\"GET\"} 7 1520879607.789 # {trace_id=\"abc\"} 1 1520879608.125"
  match @moonopenmetrics.parse_sample_line(input) {
    Err(error) => fail(error.to_string())
    Ok(sample) => {
      inspect(sample.name, content="http_requests_total")
      inspect(sample.value, content="7")
      match sample.timestamp {
        Some(timestamp) => inspect(timestamp, content="1520879607.789")
        None => fail("expected sample timestamp")
      }
      match sample.label("method") {
        Some(value) => inspect(value, content="GET")
        None => fail("expected method label")
      }
      match sample.exemplar {
        None => fail("expected exemplar")
        Some(exemplar) => {
          inspect(exemplar.labels[0].value, content="abc")
          match exemplar.timestamp {
            Some(timestamp) => inspect(timestamp, content="1520879608.125")
            None => fail("expected exemplar timestamp")
          }
        }
      }
      inspect(@moonopenmetrics.encode_sample(sample), content=input)
    }
  }
}

///|
test "sample parser reports a useful line and column" {
  match
    @moonopenmetrics.parse_sample_line(
      "broken_metric{label=\"x\"} nope",
      line=17,
    ) {
    Ok(_) => fail("expected invalid value")
    Err(error) => {
      inspect(error.line, content="17")
      inspect(
        error.to_string().contains("invalid OpenMetrics number"),
        content="true",
      )
    }
  }
}

///|
test "document parser groups typed suffix samples into families" {
  let input =
    #|# HELP requests processed requests
    #|# TYPE requests counter
    #|requests_total{method="GET"} 3
    #|# HELP latency_seconds request latency
    #|# TYPE latency_seconds histogram
    #|# UNIT latency_seconds seconds
    #|latency_seconds_bucket{le="0.1"} 1
    #|latency_seconds_bucket{le="+Inf"} 3
    #|latency_seconds_sum 0.5
    #|latency_seconds_count 3
    #|# EOF
    #|
  match @moonopenmetrics.parse(input) {
    Err(error) => fail(error.to_string())
    Ok(document) => {
      inspect(document.families.length(), content="2")
      inspect(document.has_eof, content="true")
      match document.family("requests") {
        None => fail("missing requests family")
        Some(family) => {
          inspect(family.metric_type.to_keyword(), content="counter")
          inspect(family.samples.length(), content="1")
        }
      }
      match document.family("latency_seconds") {
        None => fail("missing histogram family")
        Some(family) => inspect(family.samples.length(), content="4")
      }
    }
  }
}

///|
test "normalize emits metadata in canonical order and is idempotent" {
  let input =
    #|# TYPE temperature_celsius gauge
    #|# HELP temperature_celsius room temperature
    #|# UNIT temperature_celsius celsius
    #|temperature_celsius{room="lab"} 21.5
    #|# EOF
    #|
  let normalized = match @moonopenmetrics.normalize(input) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  inspect(
    normalized,
    content=(
      #|# TYPE temperature_celsius gauge
      #|# UNIT temperature_celsius celsius
      #|# HELP temperature_celsius room temperature
      #|temperature_celsius{room="lab"} 21.5
      #|# EOF
      #|
    ),
  )
  match @moonopenmetrics.normalize(normalized) {
    Ok(second) => inspect(second == normalized, content="true")
    Err(error) => fail(error.to_string())
  }
}

///|
test "duplicate metadata and content after EOF are syntax failures" {
  let duplicate =
    #|# TYPE jobs gauge
    #|# TYPE jobs gauge
    #|jobs 1
    #|# EOF
    #|
  match @moonopenmetrics.parse(duplicate) {
    Ok(_) => fail("expected duplicate TYPE failure")
    Err(error) =>
      inspect(error.message.contains("duplicate TYPE"), content="true")
  }
  let after_eof =
    #|# EOF
    #|jobs 1
    #|
  match @moonopenmetrics.parse(after_eof) {
    Ok(_) => fail("expected text after EOF failure")
    Err(error) => inspect(error.line, content="2")
  }
}

///|
test "duplicate unknown TYPE and interleaved families are rejected" {
  let duplicate_unknown =
    #|# TYPE mystery unknown
    #|# TYPE mystery unknown
    #|# EOF
    #|
  match @moonopenmetrics.parse(duplicate_unknown) {
    Ok(_) => fail("duplicate TYPE unknown must fail")
    Err(error) =>
      inspect(error.message, content="duplicate TYPE directive for 'mystery'")
  }
  let interleaved =
    #|# TYPE first gauge
    #|# HELP first first family
    #|first 1
    #|# TYPE second gauge
    #|# HELP second second family
    #|second 2
    #|first 3
    #|# EOF
    #|
  match @moonopenmetrics.parse(interleaved) {
    Ok(_) => fail("interleaved metric families must fail")
    Err(error) =>
      inspect(
        error.message,
        content="metric family 'first' is interleaved with another family",
      )
  }
}

///|
test "suffix-shaped family names resolve to the active family" {
  let input =
    #|# TYPE foo_total counter
    #|# HELP foo_total outer counter
    #|foo_total_total 2
    #|# TYPE foo counter
    #|# HELP foo inner counter
    #|foo_total 1
    #|# EOF
    #|
  match @moonopenmetrics.parse(input) {
    Err(error) => fail(error.to_string())
    Ok(document) => {
      inspect(document.families.length(), content="2")
      inspect(@moonopenmetrics.validate(document).is_valid(), content="true")
    }
  }
}

///|
test "HELP preserves leading and trailing spaces and rejects raw quotes" {
  let valid = "# TYPE note gauge\n# HELP note  padded text \nnote 1\n# EOF\n"
  match @moonopenmetrics.parse(valid) {
    Err(error) => fail(error.to_string())
    Ok(document) =>
      match document.family("note") {
        None => fail("missing note family")
        Some(family) =>
          match family.help {
            None => fail("missing HELP")
            Some(help) => inspect(help, content=" padded text ")
          }
      }
  }
  let invalid =
    #|# TYPE note gauge
    #|# HELP note raw " quote
    #|note 1
    #|# EOF
    #|
  match @moonopenmetrics.parse(invalid) {
    Ok(_) => fail("raw HELP quote must be escaped")
    Err(error) =>
      inspect(error.message, content="unescaped quote in escaped text")
  }
}

///|
test "empty HELP and UNIT metadata are treated as absent" {
  let input = "# HELP note \n# UNIT note \n# TYPE note gauge\nnote 1\n# EOF\n"
  match @moonopenmetrics.parse(input) {
    Err(error) => fail(error.to_string())
    Ok(document) =>
      match document.family("note") {
        None => fail("missing note family")
        Some(family) => {
          match family.help {
            Some(_) => fail("empty HELP must be absent")
            None => ()
          }
          match family.unit {
            Some(_) => fail("empty UNIT must be absent")
            None => ()
          }
        }
      }
  }
}
