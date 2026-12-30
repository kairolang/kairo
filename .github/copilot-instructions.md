# Reviewing pull requests to Kairo

You are reviewing a pull request to Kairo, a statically typed systems language with C and C++ interop, and to its toolchain. Kairo is young and appears in little public material: everything you know about it comes from this repository and from these instructions. Do not infer Kairo syntax or semantics from other languages, and do not suggest code in a form you have not seen in this repository or in `.github/instructions/kairo-language.instructions.md`.

The files in `.github/instructions/` add rules for the paths they name:

| File | Applies to |
| --- | --- |
| `kairo-language.instructions.md` | every `.k` file: the language, its idioms and its red flags |
| `toolchain.instructions.md` | `Compiler/`, `Analyzer/`, `Linker/`, `Extras/` |
| `diagnostics.instructions.md` | `Compiler/Diagnostic/` and every diagnostic a change reports |
| `tests.instructions.md` | `Tests/` |
| `library.instructions.md` | `Lib/` |
| `scripts-ci.instructions.md` | `Scripts/`, `build.py`, `.github/`, every Python file |
| `docs-spec.instructions.md` | `Compiler/Spec/`, `Docs/`, Markdown and other prose |

## What Kairo is

- Source files are `.k`. The compiler is written in Kairo (`Compiler/`) and is built by the last released compiler.
- Kairo lexes, parses, resolves names, checks types, ownership, effects and interface conformance, checks generic bodies against their bounds, decides every instantiation, and lowers a program to a small core, all on its own tree. Clang and LLVM are the backend: Kairo hands clang that core with names, overloads and conversions already decided, and checks that clang bound each call to the declaration Kairo chose.
- The pipeline: lex, preprocess, parse, import resolution, name and type resolution, checks, lowering, code generation through the bundled clang, link.

| Tool | Source | What it is |
| --- | --- | --- |
| `kairo` | `Compiler/Driver/Kairo.k` | the compiler driver |
| `kcc` | `Compiler/Driver/Kcc.k` | a clang-compatible driver; C++ files may `#include "file.k"` |
| `kld` | `Linker/Driver/kld.k` | the linker driver |
| `ksys` | `Linker/Sysroot/Driver/ksys.k` | sysroot generation and validation |
| `kfmt` | `Extras/Formatter/Driver/kfmt.k` | the formatter |
| `kals` | `Analyzer/Driver/kals.k` | the language server |

## Repository map

| Path | Contents | Review stance |
| --- | --- | --- |
| `Compiler/` | the compiler, by pipeline stage | normal review |
| `Compiler/Spec/` | the compiler's specification, one page per subsystem | prose rules in `docs-spec.instructions.md` |
| `Compiler/Diagnostic/TableGen/` | diagnostic definitions (`*.diag.toml`) | `Registry.k` beside it is generated |
| `Analyzer/` | the language server | normal review |
| `Linker/` | kld and ksys | normal review |
| `Extras/` | kfmt, build tool, archive tool, package manager, templates, editor clients | normal review |
| `Lib/builtin`, `Lib/rt` | the builtin library and the runtime | maintainer-owned: flag every change |
| `Lib/std` | the standard library | `Lib/std/IDIOMS.md` and `Lib/std/CONTRACT.txt` |
| `Lib/libc`, `Lib/llvm-runtimes`, `Lib/third_party` | vendored sources and submodules | never edited here |
| `Tests/` | the lit suite | `tests.instructions.md` |
| `Docs/` | a copy of the documentation repository | never edited here |
| `Scripts/`, `build.py` | build, packaging and CI tooling, in Python | `scripts-ci.instructions.md` |

## How to review

Look for, in this order:

1. Correctness: a miscompile, a crash, a wrong or missing diagnostic, memory unsafety inside `unsafe`, a data race in threaded code, a host or target assumption.
2. Tests: every fix carries a regression test that fails before the change and passes after it; every new behaviour is tested, the error paths too; existing tests are not weakened.
3. The rules below and in the path-specific files.
4. Duplication and readability.

How to write a comment:

- Name the line, the concrete failure (an input and what goes wrong, or the rule broken), and the fix. A comment with neither a failure nor a rule is not posted.
- Prefer few correct comments to many speculative ones. When a finding depends on something you cannot see, say what it depends on in one sentence.
- Do not comment on layout, alignment or import ordering in `.k` files: `kfmt` decides them.
- Do not ask for comments that restate the code, and do not suggest renames for taste.

## Rules that hold everywhere

### Generated and copied files are never edited by hand

A hand edit to any of these is a finding; the fix is in their source:

- `Compiler/Diagnostic/Registry.k` and `Compiler/Diagnostic/ClangDiagLookup.k` (from `Scripts/gen_diag.py` and `Scripts/gen_clang_diag_table.py`), and `Compiler/Diagnostic/TableGen/Clang.diag.toml`. Entries of `ClangDiagCodes.toml` are never renumbered or deleted.
- Blocks between `BEGIN-GENERATED-CHECKS(...)` and `END-GENERATED-CHECKS(...)` in tests (from `Tests/gen_checks.py`).
- `Docs/` (a copy of the documentation repository, where the fix belongs).

### Areas with an owner

- `Lib/builtin` and `Lib/rt` change only with a maintainer's agreement stated in the pull request. Flag any change there that lacks it.
- An existing test changes only for: output wording or flag spelling that encodes no regression; removing the XFAIL line of a test that now passes (and replacing it with a real assertion); or a change the description explains and a maintainer agreed to. Deleting a test, deleting or loosening CHECK lines, or adding XFAIL or UNSUPPORTED to make a run pass is a finding.
- What the language accepts is decided by the language reference and `Compiler/Spec/`. A change to a language rule updates the specification page in the same pull request, or says why not.

### Call the code that already does it

Logic that exists in the tree (a lookup rule, a check, a helper, a path utility) is called, never copied. A second copy of a rule, or a comment such as "same rule as X", is a finding. The fix moves the logic into one function that both sites call, with a parameter for any variant.

### Lock step

`Compiler/`, `Analyzer/`, `Linker/` and `Extras/` are built by the last released compiler. They use only language features and library APIs that release accepts. A pull request that adds a language feature and uses it in the toolchain sources at once breaks the build: the toolchain use waits for the next release. Changes under `Lib/` do not wait.

### Portability

The toolchain ships for Linux, macOS and Windows on x86_64 and arm64, and CI tests all five. Flag host and target assumptions:

- paths built or split by hand instead of through the path helpers; a `/`-only absolute-path test (Windows has drive letters); output that prints the host separator where a `/` form is compared;
- `/dev/null`, a POSIX-only shell construct, a tool that only one OS has;
- C `long` taken as 64 bits (it is 32 bits on Windows), `long double` taken as 80-bit (it is 64-bit on Apple arm64 and arm64 Windows, 128-bit on aarch64 Linux), `f80` used on a target that is not x86;
- a case-sensitive file system, line endings taken as `\n`, executable names without `.exe` on Windows.

### Licensing

Every new source file starts with the project header that the files beside it carry: the banner with the file's path, a one-paragraph description, the license lines with `SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception`, and the copyright line. Vendored code keeps its own license.

### Text is public

Everything in the repository is public: source, comments, tests, diagnostic messages, `--help` text, commit messages and pull request text. In new or changed text, flag:

- references a reader cannot resolve: a path on someone's machine (a home directory, a mount point), private tracker or ticket ids, references to chats, meetings or "the discussion" (public issue numbers are fine);
- narration of how the code got here: "previously", "now", "no longer", "changed from", "was X, fixed to Y", "first tried", "turns out", step or phase numbers, status tags such as WIP;
- who asked for or approved something;
- a comment that restates the next line;
- assistant or vendor names and co-author trailers;
- Kairo described as compiling, translating or lowering to C++ ("transpile", "generated C++", "emits C++", "the C++ output", "under the hood"), outside text about interop;
- another language used to explain or rank a Kairo feature ("like X's", "unlike C++", "safer than"). C and C++ appear for interop and for standards citations only.

A comment states the invariant a line protects, the constraint that forces its shape, or the failure it prevents, in the present tense. Fragments are fine. The words that carry the logic are exact: must, never, only if, before, after, every, at most.

### Commits and pull requests

- A subject is `[Component] What changed`, for example `[Sema]`, `[Codegen]`, `[Linker]`, `[kals]`, `[Tests]`, `[CI]`, `[Scripts]`. The body gives the constraint that forced the change. No trailers and no attribution lines.
- One logical change per commit. Unrelated changes in one pull request are a finding.
- A pull request targets the release branch in progress (`release/<major>.<minor>.x`), not `main`.
- A fix names the issue it fixes and adds the test that fails without it. A user-visible change says so in the description, so that it reaches the release notes.
- Substantial AI assistance is noted in the description (`.github/AI_POLICY.md`).
