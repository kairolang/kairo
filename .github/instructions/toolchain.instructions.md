---
applyTo: "Compiler/**,Analyzer/**,Linker/**,Extras/**"
---

# Toolchain sources

These directories are Kairo code built by the last released compiler. Read `kairo-language.instructions.md` for the language; this file adds what is particular to the toolchain.

## Lock step

The toolchain uses only what the last release accepts. Flag a construct, attribute, library function or flag that appears nowhere else in these directories and that the same pull request adds to the compiler or to `Lib/`: it compiles with the new compiler and breaks the build with the released one.

## Diagnostics

Every message a user sees goes through the diagnostic engine with a stable code; see `diagnostics.instructions.md` for codes. At the reporting site:

- `DiagBuilder` is move-only. The shape is:

  ```kairo
  var b = self.sc->diag->report(...)
  b.first(range)                         // the primary label
  b.note(...)->child_first(note_range)   // a note with its own label
  b.emit()
  ```

  A `DiagBuilder` copied, passed by value, or never emitted is a finding. After `b.note(...)`, `->first(range)` labels the PARENT diagnostic, not the note; a note's own label is `->child_first(range)`. Getting these mixed up puts the label on the wrong line, and it is easy to miss.
- An error has a message, a `first()` label at the offending code, a `note()` at the relevant declaration when there is one, and a fix-it (insert, fix, remove) where the edit is obvious. `Compiler/Diagnostic/ClangDiagAdapter.k` is the reference for the shape of a fix-it.
- A new diagnostic, or one whose trigger changed, comes with a test that matches its one-line form (`file.k:L:C: error [CODE]: message`) and a negative case that shows it does not fire on valid code.

## Code shape

- Strings: a byte is read with `s.data()[i]`; a string is built with `push(c)` and `push_string(s)`. A move-only value is passed by borrow (`const`) or copied with `.copy()` on purpose.
- Containment is `x in s`, never `.contains(...)`.
- `Analyzer/` uses no C++ standard containers (`cxx::std::vector`, `cxx::std::map` and the like): Kairo `[T]` and `{K: V}`, or `llvm::SmallVector` where an LLVM API takes an `ArrayRef`. A new C++ standard container in `Analyzer/` is a finding.
- Names carry no invented prefixes (`k`, `kairo_`, `K`); an affix appears only for a real clash. Identifiers never start with `__kairo_`.
- No commented-out code, no debug prints left in, no dead functions.
- `inline "c++"` is not part of the language; C and C++ come in through `ffi "c"` or `ffi "c++"` imports of a header.
- C++ reached through `ffi "c++"` (LLVM and clang APIs) follows that API's ownership rules: a raw pointer that the API owns is not freed, and a `Twine` or `StringRef` built from a temporary does not outlive the statement.

## Generic bodies

Inside a `<T: type>` body and in CRTP code (`self.dyn()->...`), a call whose receiver or argument is reached through the `: type` parameter is checked per instantiation, not when the template is type-checked: an error there shows only in a real build. Review those calls by hand: argument types, nullability (`*T?` passed where `*T` is expected), constness. Inside such a body, `unwrap!` on a value whose type comes from `self.dyn()` breaks the released compiler's code generation; give the local its type (`var fr: *Frame? = self.dyn()->cur_frame()`) or ask through a method that returns the plain value.

## Concurrency

`Compiler/Threading/` runs Sema and code generation on a pool. Shared mutable state touched from pool tasks needs the synchronization the surrounding code uses (atomics, the pool's group waits, per-thread state); a new global or static mutable variable is a finding unless it is thread-local or synchronized. A result that depends on task completion order breaks the guarantee that diagnostics print in the same order on every run.

## Command-line flags

- Flags are declared in `Compiler/Command/FlagRegistry.k`. A flag that is accepted but not wired yet is listed as unimplemented there, which reports a warning when it is used; the pull request that wires the flag removes it from that list.
- `--help` text is public text (see the repository-wide rules): present tense, no backend framing.
- A new flag gets a test under `Tests/cli/` that pins what it does.

## Performance

The compiler builds itself, so a slowdown is paid on every build. Flag, in code on hot paths (lexing, lookup, type checking, lowering): a string or vector copied inside a loop where a borrow works, a map rebuilt per call, a linear search inside a loop over the same container, an allocation per token or per node where the surrounding code reuses buffers.

## Comments

Code comments follow the public-text rules: they state the invariant, the constraint or the failure prevented, in the present tense, and name no private tracker ids. Doc comments (`///`) appear in editor hovers, so they are written as reference text: no slang, no narration.
