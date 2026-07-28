# moonopenmetrics

[![CI](https://github.com/JYPeng487/moonopenmetrics/actions/workflows/ci.yml/badge.svg)](https://github.com/JYPeng487/moonopenmetrics/actions/workflows/ci.yml)

`moonopenmetrics` is a pure MoonBit implementation of the
[OpenMetrics 1.0](https://github.com/prometheus/OpenMetrics/blob/main/specification/OpenMetrics.md)
text exposition format. It turns scrape text into typed metric families, emits
a stable canonical form, reports cross-line semantic errors, and includes a
deterministic in-memory registry.

The library has no network stack, background thread, global clock, or runtime
service dependency. Its parsing, validation, aggregation, and encoding logic can
therefore be reused from JS, Wasm, Wasm-GC, and native programs.

## What it provides

- HELP, TYPE, UNIT, sample, exemplar, timestamp, comment, and EOF parsing
- Counter, gauge, histogram, gauge-histogram, summary, info, state-set, and
  unknown family models
- OpenMetrics `NaN`, `+Inf`, `-Inf`, decimal, and scientific numbers
- Quoted label escaping and HELP escaping with useful line/column failures
- Canonical output with stable family, sample, and label order
- Semantic checks for family suffixes, duplicate series/labels, counter totals,
  metric/family/point interleaving, cumulative histogram buckets/counts,
  summary quantiles, created/timestamp ordering, info/state-set values,
  exemplar placement/size, unit naming, family-name collisions, and mandatory
  EOF
- An in-memory registry with counter, gauge, histogram, gauge-histogram,
  summary, info, and state-set collectors
- Snapshot merge policies, family selection, label selection, and structural
  summary reports
- A runnable `validate` / `normalize` command demonstration
- Black-box tests for valid inputs, malformed inputs, edge cases, round trips,
  validation diagnostics, and registry aggregation

## Install

```bash
moon add JYPeng487/moonopenmetrics
```

Import the package from `moon.pkg`:

```text
import {
  "JYPeng487/moonopenmetrics",
}
```

## Parse, validate, and normalize

```mbt check
///|
test {
  let input =
    #|# TYPE requests counter
    #|# HELP requests processed requests
    #|requests_total{method="GET"} 3
    #|# EOF
    #|
  let document = match @moonopenmetrics.parse(input) {
    Ok(document) => document
    Err(error) => fail(error.to_string())
  }
  let report = @moonopenmetrics.validate(document)
  inspect(report.error_count, content="0")
  inspect(document.families.length(), content="1")
  inspect(@moonopenmetrics.encode(document).contains("# EOF"), content="true")
}
```

`parse` is intentionally syntax-oriented: it returns a document without
`# EOF` and records `has_eof=false`. Call `validate` before accepting a document
when semantic diagnostics matter. This is a documented validation profile, not
a formal conformance certificate; see the compatibility boundary below.
`normalize` combines parse and canonical encode without discarding a syntax
error.

## Record application metrics

```mbt check
///|
test {
  let registry = @moonopenmetrics.Registry::new()
  match
    registry.register(
      "requests",
      @moonopenmetrics.Counter,
      help="processed requests",
    ) {
    Ok(_) => ()
    Err(error) => fail(error)
  }
  match
    registry.increment_counter("requests", delta=2.0, labels=[
      @moonopenmetrics.Label::new("method", "GET"),
    ]) {
    Ok(_) => ()
    Err(error) => fail(error)
  }
  let text = registry.to_text()
  inspect(text.contains("requests_total{method=\"GET\"} 2"), content="true")
  inspect(
    @moonopenmetrics.validate(registry.snapshot()).error_count,
    content="0",
  )
}
```

For histograms, pass non-negative, finite, and strictly increasing upper
bounds. Reuse the same bucket schema for later observations with the same label
set. The registry creates the required positive-infinity bucket and maintains
cumulative `_bucket`, `_sum`, and `_count` samples:

```mbt check
///|
test {
  let registry = @moonopenmetrics.Registry::new()
  match
    registry.register(
      "latency_seconds",
      @moonopenmetrics.Histogram,
      help="request latency",
      unit="seconds",
    ) {
    Ok(_) => ()
    Err(error) => fail(error)
  }
  match registry.observe_histogram("latency_seconds", 0.2, [0.1, 0.5, 1.0]) {
    Ok(_) => ()
    Err(error) => fail(error)
  }
  inspect(
    registry.to_text().contains("latency_seconds_bucket{le=\"+Inf\"} 1"),
    content="true",
  )
}
```

## Runnable command

Run the bundled valid counter/histogram exposition:

```bash
moon run cmd/main
```

The explicit commands are:

```bash
moon run cmd/main -- validate
moon run cmd/main -- normalize
moon run cmd/main -- help
```

With no text argument they use the bundled demonstration. A short,
shell-safe document can be supplied as the next argument:

```bash
moon run cmd/main -- validate "# EOF"
```

Some `moon run` and shell combinations reconstruct multiline arguments and can
strip quotes inside label sets. For full files, read the file in the host
application and pass its contents directly to `parse`; the library itself never
reads a file or terminates a process. The command aborts on syntax errors or
semantic validation errors, so its bundled and shell-safe cases can be used as
a small CI smoke test.

## Data model

| Type | Purpose |
|---|---|
| `Document` | Ordered families plus presence of the EOF marker |
| `MetricFamily` | HELP, TYPE, UNIT, and the family's samples |
| `Sample` | Name, labels, value, optional fractional Unix-second timestamp and exemplar |
| `Exemplar` | Observation labels, value, and optional fractional Unix-second timestamp |
| `ValidationReport` | Structured issues plus error/warning counts |
| `Registry` | Explicit, deterministic in-memory aggregation |

All concrete data fields are readable. Constructors such as `Label::new`,
`Sample::new`, `MetricFamily::new`, and `Registry::new` support programmatic
documents as well as parsed text.

## Originality, specification source, and related work

This project is an independently written MoonBit implementation based on the
public [OpenMetrics 1.0
specification](https://github.com/prometheus/OpenMetrics/blob/main/specification/OpenMetrics.md).
The specification repository is licensed under
[Apache-2.0](https://github.com/prometheus/OpenMetrics/blob/main/LICENSE).
The reference scope is the text grammar, data model, and semantic requirements;
this project is not a line-by-line port and contains no copied Prometheus
implementation code.

The independently implemented scope includes the parser, typed document model,
semantic validator, normalizer and canonical encoder, merge/select/report
operations, and the validation/normalization CLI.

The Mooncakes package `mohongquan0630/moon-prometheus`
([GitHub: LunarMetrics](https://github.com/mohongquan0630/LunarMetrics)) is
oriented toward registering, collecting, and exporting application metrics.
`moonopenmetrics` is instead centered on a text-processing toolchain for
reading, validating, normalizing, and transforming OpenMetrics documents. Its
in-memory `Registry` is an explicit document-construction helper rather than a
networked collection service. The projects therefore overlap in standard
metric concepts and text output, but serve different primary workflows.

## Compatibility boundary

The implementation targets the widely interoperable ASCII identifier grammar
used by Prometheus and OpenMetrics text:

- metric: `[A-Za-z_:][A-Za-z0-9_:]*`
- label: `[A-Za-z_][A-Za-z0-9_]*`

Label values and HELP text are Unicode. The optional quoted UTF-8 identifier
extension is not implemented in version 0.1.0. The parser is canonicalizing,
not lossless: unknown comments and original whitespace are not retained.
Undefined backslash escapes are rejected instead of being preserved.

The validator checks bucket monotonicity and infinity-bucket/count equality
independently for each non-`le` label group, plus quantile range and value
consistency for each summary label group. Empty families and exemplar label
sets are accepted;
repeated metric points require explicit, strictly increasing timestamps.
Histogram sum/count and summary components follow their optional OpenMetrics
rules. Protobuf exchange, HTTP serving/scraping, file I/O, and concurrent
mutation remain outside this text-format library.

See [docs/compatibility.md](docs/compatibility.md) for the detailed support
matrix and design decisions.

## Reproduce locally

Using the MoonBit toolchain:

```bash
moon fmt --check
moon info --target all
moon check --target all --deny-warn
moon test --target all --deny-warn
moon build --target all
moon run cmd/main
moon package
```

The repository CI runs the same formatting, interface, build, test, runnable
example, packaging, and no-drift checks.

## Project layout

```text
model.mbt                    public domain model
text.mbt / number.mbt        lexical rules and escaping
labels.mbt                   label parser and encoder
sample_parser.mbt            sample, timestamp, and exemplar grammar
parser.mbt / encoder.mbt     complete document conversion
validation.mbt               cross-line semantic checks
registry.mbt                 deterministic aggregation
merge.mbt                    snapshot merge and selection
report.mbt                   structural and diagnostic reports
cmd/main                     runnable validator/normalizer
examples/complete.om         reproducible fixture
```

## License

Apache-2.0. See the originality and specification-source section above for the
reference scope.
