# Changelog

## 0.1.1 - 2026-08-09

- Refreshed generated interfaces with MoonBit 0.1.20260803 without changing the
  public API.
- Removed redundant enum-constructor qualifications required by warning 73.
- Added architecture, verification, contribution, and security documentation.
- Updated CI to checkout v5, enable warning 73, use read-only permissions, and
  verify the frozen package artifact.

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
