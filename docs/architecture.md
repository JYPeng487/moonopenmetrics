# Architecture

`moonopenmetrics` keeps parsing, validation, transformation, encoding, and
metric construction as separate stages in one portable public package.

## Data flow

1. The cursor and sample parser read directives, samples, timestamps, labels,
   and exemplars into the public document model.
2. Validation groups samples by family and checks metadata, naming, ordering,
   cumulative values, duplicate series, timestamps, and type-specific rules.
3. Merge and selection operations transform owned documents without network or
   process dependencies.
4. The encoder emits deterministic OpenMetrics 1.0 text and one EOF marker.
5. `Registry` provides explicit in-memory collectors and produces an owned
   document snapshot that goes through the same validation and encoding path.
6. `cmd/main` is a small demonstration adapter for validate and normalize.

All reusable code supports wasm, wasm-gc, JavaScript, and native backends.

## Boundaries

The project handles OpenMetrics text exposition. It does not implement the
protobuf format, an HTTP endpoint, a global registry, background collection,
thread synchronization, or lossless preservation of comments and whitespace.
Applications sharing a registry across threads must provide synchronization.
The precise 0.1.x behavior is listed in
[compatibility.md](compatibility.md).

## Maintenance

Grammar changes require parser and canonical-output tests; semantic changes
require valid and invalid family fixtures. Fixtures must be original or have a
documented compatible license. Large-document benchmarks and a possible
streaming design are tracked separately from 0.1.1.
