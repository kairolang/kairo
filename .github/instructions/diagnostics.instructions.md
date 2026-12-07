---
applyTo: "Compiler/Diagnostic/**,Compiler/Spec/Diagnostics.md"
---

# Diagnostics

`Compiler/Spec/Diagnostics.md` specifies the scheme; `Compiler/Diagnostic/TableGen/README` the table format. The rules a review checks:

## Codes

A code is `[Category][Number][Severity]`, such as `R049E`.

| Category | Prefix | Category | Prefix |
| --- | --- | --- | --- |
| Syntax | `S` | Linker | `L` |
| Resolution | `R` | Portability | `P` |
| Semantic | `SC` | Optimization | `OPT` |
| CodeGen | `C` | Internal | `I` |
| Lowering | `CL` | Uncategorized | `U` |
| Memory | `M` | | |

Severities: `F` fatal, `E` error, `W` warning, `N` note, `R` remark, `I` ignored, `V` verbose, `D` debug. `C` codes with four digits are clang's warning groups, allocated by a generated table.

## Where codes are defined

- Each category has a hand-written `Compiler/Diagnostic/TableGen/<Category>.diag.toml`:

  ```toml
  [R049]
  brief = "one line"
  group = "lookup"
      [R049.E]
      explain = """
      The long explanation `kairo --explain R049E` prints, in Markdown.
      """
  ```

- `Compiler/Diagnostic/Registry.k`, `ClangDiagLookup.k` and `Clang.diag.toml` are generated. A hand edit is a finding; so is a pull request that edits a table and the generated file by hand in different ways. After a merge conflict the registry is regenerated, never merged by hand.
- `ClangDiagCodes.toml` is an allocation manifest: entries are never renumbered or deleted.

## Choosing a code

- An existing code is reused only when its `explain` text fits the new diagnostic. A message that merely sounds similar is not a reason: read the explanation in the toml. A reused code whose explanation does not describe the new case is a finding.
- With no fitting code, the diagnostic uses its category's placeholder, number 001 (`R001`, `SC001`, `U001`, ...), which exists at every severity. A pull request does not invent a numbered code without an explanation.
- A new numbered code comes with an `explain` block for each severity it is reported at, and the explanation says what triggers it and how to fix the code.
- A code keeps its meaning. Changing what an existing code reports breaks `--explain`, the policy flags that name codes (`-A <CODE>` and the others), and every test that matches it.
- Two codes that differ only in zero padding are refused by the generator.

## The message

- Messages start in lower case, quote source names in single quotes, and end without a period, as the existing ones do: `call to 'which' is ambiguous`, `literal '1e-10' rounds to 0.0 at 'f16'`.
- A message is public text: it describes Kairo in Kairo's terms, never as C++ output, and names no internal pass, file or type of the compiler.
- A message says what is wrong at the user's code. What to do goes in a note or a fix-it.
- An error carries a label at the offending code, a note at the relevant declaration when there is one, and a fix-it where the edit is obvious. A fix-it's range and replacement must produce valid code; a fix-it that inserts text at a column is checked against the column the test shows.

## Tests

A new or changed diagnostic is matched in a test in its one-line form, which `%kairo` (with `--error-format=basic`) prints:

```text
file.k:34:16: error [R049E]: message
```

The same pull request adds the test's row to `Tests/areas.tsv`, and the new code needs an area in `Tests/areas.toml` that lists it, or the area check fails.
