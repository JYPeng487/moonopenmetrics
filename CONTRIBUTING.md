# Contributing to moonopenmetrics

Install a current stable MoonBit toolchain, clone the repository, and run the
commands in [docs/verification.md](docs/verification.md).

## Change guidelines

1. Keep public document, family, sample, validation, and registry types in the
   root package.
2. Preserve deterministic canonical output and explicit registry ownership.
3. Add malformed-input tests for grammar changes and invalid-family tests for
   semantic changes.
4. Keep the library free of network services, background tasks, and global
   mutable registries.
5. Use only original fixtures or record their source and compatible license.
6. Update the compatibility matrix and changelog when behavior changes.

Before opening a pull request, review generated `pkg.generated.mbti` changes and
make sure `git diff --exit-code` succeeds after all verification commands.

Prefer small, meaningful commits. Do not use empty commits or artificial splits
to increase the commit count.
