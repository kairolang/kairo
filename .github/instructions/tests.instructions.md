---
applyTo: "Tests/**"
---

# The test suite

`Tests/` is an LLVM lit suite; `Tests/README` describes it. Any `.k` file with `RUN:` lines is a test. Review every changed test against the rules below.

## Changes to existing tests

An existing test is evidence. It changes only for:

- output wording or flag spelling that encodes no regression;
- removing the XFAIL line of a test that now passes, replaced by a real assertion;
- a change the pull request explains and a maintainer agreed to.

Flag everything else: a deleted test, a deleted or loosened CHECK line, a regex alternation that accepts any target's value where per-host values are known, a new `XFAIL` or `UNSUPPORTED` that hides a failure, a `REQUIRES` that narrows a test to fewer hosts than its subject needs. A test is never deleted to make a run pass. When only part of a test is host-bound, that part moves to its own test, and the rest keeps running everywhere.

## Every new test

- Has its row in `Tests/areas.tsv` in the same commit: `<path under Tests/>`, a primary area, secondary areas, tab-separated. A new source file or diagnostic code needs an area in `Tests/areas.toml` that covers it. `Scripts/check_test_areas.py` enforces both, and CI fails without them.
- Fails before the change it covers and passes after it. The pull request says so.
- Checks something. A test with no CHECK, no exit-code check and no `DIAG-NOT` checks nothing.
- Covers the error path too: a diagnostic gets a case where it fires and one where valid code stays quiet.
- Is named in lowercase snake_case after what it tests, in the directory of the pipeline stage it tests (`lexer/`, `preprocessor/`, `parser/...`, `sema/...`, `codegen/`, `cli/<tool>/`, `driver/`, `analyzer/`, `formatter/`, `builtins/`, `std/`, `alloc/`, `debugger/`). A test that builds and runs a program ends in `_run.k`; a long one ends in `_long.k` and has `// REQUIRES: long-tests`.

## RUN lines

- lit runs with `pipefail`, and the compiler exits nonzero on any error. A compile that is expected to fail is wrapped: `// RUN: { %kairo %s 2>&1 || true; } | %FileCheck %s`. A bare `%kairo ... | %FileCheck` on a failing compile is a finding: the test fails for the exit code.
- `%kairo` includes `--error-format=basic`, so expected diagnostics are the one-line form `file.k:34:16: error [R049E]: message`.
- A test that builds `%t.exe` and runs it starts with `// RUN: rm -f %t.exe`. Without it, a compile that fails behind `|| true` leaves the last run's executable in place and the test passes.
- RUN and CHECK lines go at the bottom of the file under `// --- lit wiring ---`. Many tests pin `line:col`; a line added above such checks shifts them, and the test fails or, worse, matches a different line.
- Prose in a comment that contains a check prefix and a colon becomes a check: "in the AST:" under `--check-prefix=AST`. Flag it.
- Blocks between `BEGIN-GENERATED-CHECKS(PREFIX)` and `END-GENERATED-CHECKS(PREFIX)` come from `Tests/gen_checks.py` and are never edited by hand.
- A file without RUN lines that lit would collect (an imported module, a corpus) is excluded by a `lit.local.cfg` beside it that adds to the inherited set: `config.excludes = set(config.excludes) | {...}`. Assigning `config.excludes = {...}` drops the suite's own exclusions: flag it.

## Hosts and targets

CI runs the suite on Linux x64 and arm64, Windows x64 and arm64, and macOS arm64. A test must hold on all of them or say which it needs:

- `REQUIRES:` and `UNSUPPORTED:` take lit features: `host-linux`, `host-darwin`, `host-windows`, `host-x86_64`, `host-aarch64`, `system-windows`, `sysroot-<triple>`, `default-sysroot`, `clang`, `kcc`, `ksys`, `wine`, `long-tests`, `case-sensitive-fs`.
- A test of output for one target pins it: `--target=x86_64-linux-musl` plus `// REQUIRES: sysroot-x86_64-linux-musl`. The check stays exact on every host.
- Where a value differs by host (the size of C `long`, a mangled name, a register), the test selects check prefixes with `%if host-windows %{...%} %else %{...%}` so each host's value is exact.
- Flag host assumptions in RUN lines and helpers: `/dev/null`, POSIX-only shell, `ln -s`, `.exe`-less executable names, case-sensitive file names (a directory `c` beside `C.k` clashes on macOS and Windows), exit codes above 255 or negative, `\n` where Windows writes `\r\n`.

## XFAIL

An `XFAIL` names the feature or bug it waits on, in a comment beside it, and says what the CHECK lines describe. An XPASS in CI means the feature landed: the XFAIL line is removed and the test asserts the behaviour. `// XFAIL: *` with no reason is a finding.

## Parity tests

`Tests/sema/redecl_merge/parity/` is differential: each `.k` sits beside a `.cpp` oracle, and the assertion is that kairo and clang reach the same verdict (`// RUN: %parity %s`, `// REQUIRES: clang`). On a divergence clang is right, unless the difference is a deliberate Kairo rule; that case belongs in `kairo-only/`, with the reason in the file. `// EXPECT-ERROR: <line>: <rule>` names absolute lines, so lines added above them break the test.

## Not suites

`Tests/clang/` (oracle material), `Tests/manual/`, `Tests/numeric_conformance/` and `Tests/bugs/triage/` are not collected by lit. A test added there does not run.
