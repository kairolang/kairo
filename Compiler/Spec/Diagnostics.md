# Diagnostics

Every message that the compiler prints to a user goes through one engine and carries a stable code. This document specifies the code scheme, the registry of codes, how diagnostics are filtered, ordered and rendered, how the diagnostics of the backend are reported in the same scheme, and fix-its. The catalogue of messages for users is the diagnostics page of the language reference.

## Codes

A code is `<category><number><severity>`, for example `SC041E`, `S003W`, `CL001F` or `OPT001R`.

| Category | Prefix | Covers |
|---|---|---|
| Syntax | `S` | the lexer, the preprocessor's tokens, the parser |
| Resolution | `R` | imports, macros, name resolution |
| Semantic | `SC` | typing and the checks of Sema |
| CodeGen | `C` | the warning groups of the backend ([Backend diagnostics](#backend-diagnostics)) |
| Lowering | `CL` | backend diagnostics that have no warning group, and backend errors reported at Kairo code (CL002E) |
| Memory | `M` | the memory model and allocation |
| Linker | `L` | linking |
| Portability | `P` | targets and toolchain discovery |
| Optimization | `OPT` | optimization remarks and warnings |
| Internal | `I` | internal compiler errors and notices of the engine; I012W is the warning of the Sema agreement check ([SemaAgreement.md](SemaAgreement.md)) |
| Uncategorized | `U` | driver and flag errors, and diagnostics that have no category |

The number has three digits in Kairo's own categories and four in `C`. A printed code is padded with zeros to at least three digits, so `C0195W` prints as `C195W`; `--explain` accepts either spelling.

| Severity | Letter | Meaning |
|---|---|---|
| Ignored | `I` | the lowest severity; `-W <code>` raises an Ignored code to a warning |
| Remark | `R` | informational, mostly from optimization passes |
| Verbose | `V` | output of verbose mode |
| Note | `N` | attached to a parent diagnostic |
| Debug | `D` | output of a debug build |
| Warning | `W` | compilation continues |
| Error | `E` | the current unit fails |
| Fatal | `F` | the compiler stops |

The severities are listed from the least to the greatest impact. One base code, such as `SC041`, can be defined at several severities (`SC041E`, `SC041W`); each is a code of its own with its own explanation.

### Placeholders

In each of Kairo's own categories the number 001 is a placeholder at every severity. A diagnostic that has no code of its own is reported under the placeholder of its category, in practice `R001`, `SC001` and `U001`. `CL001` is also a permanent fallback: it carries every backend diagnostic that has no warning group.

### What a diagnostic carries

A diagnostic has a message, and can carry labels, notes and fix-its. A note is a child diagnostic and can carry a label and a fix-it of its own.

## Registry

Codes are defined in tables, one per category, from which the compiler's registry is generated. Each base code has:

Two codes that differ only in zero padding are refused: they would be one code to `--explain` and to the policy flags.

### Explanations

`kairo --explain <CODE>` prints the explanation of a code to the terminal. Space around the argument is ignored. An unknown code prints an error and exits with status 1.

