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

A declaration that a macro expansion made has the invocation as its range, so its errors are reported where the macro was used. A redeclaration error (R029E, R041E) adds the note "in expansion of macro 'm!'" at the text of the macro body that wrote the name. A syntax error on expanded tokens is reported with the chain of invocations ([Lexing.md](Lexing.md#origin-tracking)).

## Registry

Codes are defined in tables, one per category, from which the compiler's registry is generated. Each base code has:

| Key | Content |
|---|---|
| `brief` | a one-line summary |
| `group` | a group name; diagnostics are not selected by it, since the per-code flags take codes |
| a severity letter | one entry per severity that the code is defined at |
| `explain`, per severity | the long explanation in Markdown that `--explain` shows |

Two codes that differ only in zero padding are refused: they would be one code to `--explain` and to the policy flags.

### Explanations

`kairo --explain <CODE>` prints the explanation of a code to the terminal. Space around the argument is ignored. An unknown code prints an error and exits with status 1.

## Rendering

### Policy

Each diagnostic is filtered in this order before it is delivered:

1. A located diagnostic whose code, location and message were already delivered is dropped.
2. The per-code flags are applied. They are keyed on category and number: the severity letter is not part of the key, so `-A R020` and `-A R020E` are one entry, while `SC005` and `S005` are distinct. Precedence, highest first: `-F <code>` forces an error and cannot be overridden; `-E <code>` makes a warning an error; `-A <code>` drops it; then the blanket flags `-w`, which drops all warnings, and `--Werror`, which makes all warnings errors. An explicit code beats a blanket flag. `-W <code>` raises an Ignored code to a warning, and lifts the silence of an `-A` for the same code wherever the two stand on the command line. An error or a fatal of Kairo's own categories is never silenced.
3. `--quiet` drops warnings, notes and remarks.
4. Past `--cmax-warnings` (default 0, for no limit), warnings are dropped and one U024W notice is printed.
5. Past `--cmax-errors` (default 20; 0 for no limit), errors are dropped and one I957E notice is printed. The limit caps what is shown and not what is counted: a file whose errors are hidden still fails.
6. The notes of a diagnostic are trimmed to `--cmax-notes`, and its fix-its to `--cmax-suggestion-count` (default 5; 0 keeps none).

`@no_warn(CODE)` on a declaration silences the warnings of that code that the parser and Sema report inside it ([NameResolution.md](NameResolution.md#expansion)). The warnings of the lexer and the preprocessor are not covered.

### Order guarantee

For a fixed input and fixed flags, the compiler prints the same diagnostics in the same order on every run, and `--cmax-errors` cuts the same ones. Every parallel phase buffers the diagnostics of each file and delivers them in an order that depends only on the input, with the diagnostics of one file in source order:

- the preprocessor's, in the order of the import graph;
- the parser's, file by file;
- Sema's, in the order of the import groups ([Pipeline.md](Pipeline.md#compilation-phases));
- code generation's, in the order of the translation units.

### Formats

`--error-format` selects the output:

| Format | Output |
|---|---|
| `pretty` (the default) | a colored header, the location after `-->`, source context with line numbers, rows of labels, the children, and a fix-it rendered in place on the primary line, with removed text struck and inserted text marked |
| `basic` | one line per diagnostic and per child: `file:line:col: severity [CODE]: message`, or `severity [CODE]: message` with no location; each fix-it that has a range follows on a line of its own ([Fix-its](#fix-its)) |
| `json` | one JSON object per line, with `file`, `line`, `col`, `severity`, `code` and `message`; strings are escaped as RFC 8259 requires; no fix-it lines |

Any other value is U021E. In the pretty format a primary label is drawn as `^^^`, a secondary label as `+++`, a highlighted region as `---` and a struck region as `~~~`.

Color is off under `--no-color`, when `NO_COLOR` is set, and when the stream is not a terminal. `--diag-absolute-paths` prints absolute paths. `--diag-show-context` and `--cmax-diag-context-lines` control the source context of the pretty format. Codes are always printed; `--diag-show-ids` is accepted and changes nothing.

### Source location directives

A `@line(N)` directive gives the next source line the number N, and `@file("path")` names the file, for every location the compiler reports or embeds (diagnostics, `line!`, `file!`, panic sites, debug information), until the next directive or the end of the file. Module paths, imports and edits use the file itself.

## Backend diagnostics

A diagnostic of the backend ([Codegen.md](Codegen.md#model)) is reported through the same engine, with a Kairo code and, where there is one, a Kairo location.

- Its code is the `C` code of its warning group, or `CL001` when it has none. A `C` number is given to a warning group once and never changes; the number of a group that the backend has dropped is not reused.
- Its severity is the backend's, except that a fatal of the backend is an error.
- Its notes become its children, in the backend's order.
- A location in a file that Kairo does not know stays in the message, as `file:line:col:`, and the diagnostic has no location.
- An access error that the backend raises in a Kairo file, on code that Kairo's own access check admitted, is I003E, a compiler bug.

When the backend's message is that no function matches and its only candidate was removed because a constructor is not accessible, the reason given is that access refusal, and a note is placed at the constructor.

An error inside the body of a C++ template that was instantiated for a use in Kairo code is reported at that use. It is CL002E at the outermost instantiation step that lies in a Kairo file outside the builtin and standard libraries. Its message names what is instantiated and gives the backend's message as the reason. A note is placed at the backend's location in the header, and several instantiation steps are folded into a single note with their count; `--diag-cxx-chain` prints the steps. A further error at the same use, reported right after the first, is folded into it as a note. A second use of the same failing template instance gets no error of its own until the first is fixed. An error whose instantiation steps never reach such a Kairo file is reported at the backend's location.

When such an error is about building or copying a value of a Kairo record that copies only from a source that is not const ([Ownership.md](Ownership.md#copy-and-move)), it is SC302E, stated in Kairo's terms, with the backend's message as a note. A note points at the copy constructor, and where the source parameter is found the error carries a fix-it that inserts `const` before it.

## Fix-its

A fix-it is a range, a replacement text and a message. It replaces the range, removes it, or inserts text at a position; a fix-it with a message and no edit is a suggestion. All fix-its of one diagnostic are one edit: a tool applies them together or not at all. A fix-it on a note is an alternative and not the fix.

In the `basic` format each fix-it that has a range is printed after its diagnostic. Lines and columns are counted from 1, the end is exclusive, and columns are bytes:

```text
d.k:3:15: warning [S022W]: '\{' and '\}' escapes are only valid inside format strings (f"..."); remove the backslash or use an f-string prefix
fix-it:"d.k":{3:15-3:16}:""
```

A fix-it of a backend diagnostic is kept only when it removes or replaces exactly one token whose text is the Kairo text at that position, and never when it inserts. If one fix-it of a diagnostic fails that test, none is kept; the message is still reported.
