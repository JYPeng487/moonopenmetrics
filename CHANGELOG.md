# Changelog

## 0.1.0

- Parse and encode the OpenMetrics 1.0 text format core.
- Model all OpenMetrics metric-family types, timestamps, and exemplars.
- Validate identifiers, metadata, family suffixes, duplicate series, and
  type-specific cumulative/ordering invariants, including family/metric/point
  interleaving, counter resets, created timestamps, and wire-name collisions.
- Add deterministic collectors for every concrete metric-family type.
- Preserve sample timestamps/exemplars in registry replacements and reject
  collector inputs that would create invalid distribution snapshots.
- Add snapshot merge policies, family/label selection, and stable reports.
- Add runnable validate/normalize demonstration and full black-box tests.
