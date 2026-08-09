# Verification record

Version 0.1.1 is verified with:

```text
moon 0.1.20260803
moonc 0.10.6
```

Run from the repository root:

```text
moon fmt --check
moon info --target all
git diff --exit-code
moon check --target all --deny-warn --warn-list +73
moon test --target all --deny-warn --warn-list +73
moon build --target all
moon run cmd/main
moon run cmd/main -- validate
moon run cmd/main -- normalize
moon run cmd/main -- help
moon package --frozen
git diff --exit-code
```

The suite contains 73 tests. CI executes them on wasm, wasm-gc, JavaScript, and
native, for 292 backend test executions. The command package exercises parsing,
semantic validation, canonical encoding, and registry snapshots.

The authoritative automated record is the
[GitHub Actions workflow](https://github.com/JYPeng487/moonopenmetrics/actions/workflows/ci.yml).
Published packages are listed under
[`JYPeng487/moonopenmetrics`](https://mooncakes.io/docs/#/JYPeng487/moonopenmetrics).
