# Diagnostics

Document identifier: KS-DIA-0001  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: DIAGS  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Subject and related pages

Every message that the compiler prints to a user goes through one engine and carries a stable code. This page specifies the code scheme, the registry of codes, and how the compiler filters, orders and renders diagnostics. It also specifies fix-its, and how the diagnostics of the backend are reported in the same scheme.

The catalog of messages for users is the diagnostics page of the language reference.

## 3 Requirements

### 3.1 Codes

#### 3.1.1 Categories and numbers

DIAGS-1 A code has the form `<category><number><severity>`.

EXAMPLE: The texts `SC041E`, `S055W`, `CL001F` and `OPT001R` are codes.

DIAGS-2 The category of a code is one of those that table 1 lists in 3.1.1.

TABLE 1. Categories and numbers

| Category | Prefix | Covers |
|---|---|---|
| Syntax | `S` | the lexer, the tokens of the preprocessor, the parser |
| Resolution | `R` | imports, macros, name resolution |
| Semantic | `SC` | typing and the checks of semantic analysis |
| CodeGen | `C` | the warning groups of the backend |
| Lowering | `CL` | backend diagnostics without a warning group, and backend errors at Kairo code |
| Memory | `M` | the memory model and allocation |
| Linker | `L` | linking |
| Portability | `P` | targets and toolchain discovery |
| Optimization | `OPT` | optimization remarks and warnings |
| Internal error | `I` | internal compiler errors and notices of the engine |
| Uncategorized | `U` | driver errors, flag errors, and diagnostics that have no category |


A backend error at Kairo code is `CL002E`, as 3.5 specifies. The code `I012W` is the warning of the check of the Sema agreement, which KS-TLC-0012 specifies.

DIAGS-3 The number has 3 digits in the own categories of Kairo and 4 digits in `C`.

DIAGS-4 A printed code is padded with zeros to at least 3 digits, so `C0195W` prints as `C195W`.

DIAGS-5 The flag `--explain` accepts either spelling.

#### 3.1.2 Severities

DIAGS-6 The severity of a code is one of those that table 2 lists in 3.1.2, from the least to the greatest impact.

TABLE 2. Severities

| Severity | Letter | Meaning |
|---|---|---|
| Ignored | `I` | the lowest severity |
| Remark | `R` | informational, for the most part from optimization passes |
| Verbose | `V` | output of verbose mode |
| Note | `N` | attached to a parent diagnostic |
| Debug | `D` | output of a debug build |
| Warning | `W` | compilation continues |
| Error | `E` | the current unit fails |
| Fatal | `F` | the compiler stops |


DIAGS-7 The flag `-W <code>` raises an Ignored code to a warning.

DIAGS-8 One base code, such as `R058`, can be defined at more than one severity, as `R058E` and `R058W`.

DIAGS-9 Each of these is a code of its own with its own explanation.

#### 3.1.3 Placeholders

DIAGS-10 In each own category of Kairo the number 001 is a placeholder at every severity.

DIAGS-11 A diagnostic that has no code of its own is reported under the placeholder of its category.

The placeholders in use are `R001`, `SC001` and `U001`.

DIAGS-12 The code `CL001` is also a permanent fallback: it carries every backend diagnostic that has no warning group.

### 3.2 What a diagnostic carries

#### 3.2.1 Message, labels, notes and fix-its

DIAGS-13 A diagnostic has a message, and can carry labels, notes and fix-its.

DIAGS-14 A note is a child diagnostic and can carry a label and a fix-it of its own.

#### 3.2.2 Errors in macro expansions

DIAGS-15 A declaration that a macro expansion made has the invocation as its range, so its errors are reported where the macro was used.

DIAGS-16 A redeclaration error (`R029E`, `R041E`) adds the note "in expansion of macro 'm!'" at the text of the macro body that wrote the name.

DIAGS-17 A syntax error on expanded tokens is reported with the chain of invocations (see KS-LEX-0001 1.0-w01 3.6.4).

### 3.3 Registry

#### 3.3.1 Tables and keys of the registry

DIAGS-18 The codes are defined in tables, one for each category, and the registry of the compiler is generated from these tables.

DIAGS-19 Each base code has the keys that table 3 lists in 3.3.1.

TABLE 3. Tables and keys of the registry

| Key | Content |
|---|---|
| `brief` | a one-line summary |
| `group` | a group name |
| a severity letter | one entry for each severity at which the code is defined |
| `explain`, for each severity | the long explanation in Markdown that `--explain` shows |


DIAGS-20 No flag selects diagnostics by the `group` key, because the per-code flags take codes.

DIAGS-21 The generator refuses two codes that differ only in zero padding.

Two such codes would be one code to `--explain` and to the policy flags.

#### 3.3.2 Explanations

DIAGS-22 The command `kairo --explain <CODE>` prints the explanation of a code to the terminal.

DIAGS-87 A code without its severity letter is accepted by `--explain`. When more than one code has the number, the command prints an error that lists them and exits with status 1.

DIAGS-89 A code with the letter `E` or `F` and no entry can be a warning that was raised to an error. `--explain` then prints the entry of the warning. The first line of the output names the warning, and the flags `-W` and `-A` for it.

DIAGS-23 Space around the argument of `--explain` is ignored.

DIAGS-24 For an unknown code, `--explain` prints an error and exits with status 1.

### 3.4 Rendering

#### 3.4.1 Filter order, policy flags and limits

DIAGS-25 Each diagnostic passes these filters in this order before the compiler delivers it:

a. The repeat filter drops a located diagnostic whose code, location and message were already delivered.

b. The per-code flags and the blanket flags apply, as DIAGS-27 states.

c. The flag `--quiet` drops warnings, notes and remarks.

d. The limit on warnings applies, as DIAGS-32 states.

e. The limit on errors applies, as DIAGS-33 states.

f. The limits on notes and on fix-its apply, as DIAGS-35 states.


DIAGS-26 The key of a per-code flag is the category and the number, without the severity letter.

EXAMPLE: The flags `-A R020` and `-A R020E` are one entry, while `SC005` and `S005` are distinct.

DIAGS-27 The flags have this precedence, the highest first:

a. The flag `-F <code>` forces an error, and no other flag overrides it.

b. The flag `-E <code>` makes a warning an error.

c. The flag `-A <code>` drops the diagnostic.

d. The blanket flag `-w` drops all warnings, and the blanket flag `--Werror` makes all warnings errors.


DIAGS-28 An explicit code has precedence over a blanket flag.

DIAGS-29 The flag `-W <code>` raises an Ignored code to a warning.

DIAGS-30 The flag `-W <code>` also lifts the silence of an `-A` for the same code, in either order on the command line.

DIAGS-88 A few warnings are errors by default, as if `-E` named them. They are `C170W` and `SC520W`. A flag that names the code replaces this default, and `-w` does not.

DIAGS-31 No flag silences an error or a fatal of the own categories of Kairo.

DIAGS-32 Past `--cmax-warnings`, the compiler drops warnings and prints one `U024W` notice. The default is 0, which means no limit.

DIAGS-33 Past `--cmax-errors`, the compiler drops errors and prints one `I957E` notice. The default is 20, and 0 means no limit.

DIAGS-34 The limit on errors caps what is shown and not what is counted, so a file whose errors are hidden still fails.

DIAGS-35 The notes of a diagnostic are trimmed to `--cmax-notes`, where 0 sets no limit, and its fix-its to `--cmax-suggestion-count` (default 5, and 0 keeps none).

DIAGS-36 The attribute `@no_warn(CODE)` (see KS-SYN-0004 1.0-w01 3.1) on a declaration silences the warnings of that code that the parser and semantic analysis report inside it.

DIAGS-37 The attribute `@no_warn(CODE)` does not cover the warnings of the lexer and the preprocessor.

#### 3.4.2 Order guarantee

DIAGS-38 For a fixed input and fixed flags, every run prints the same diagnostics in the same order, and `--cmax-errors` cuts the same ones.

DIAGS-39 Every parallel phase buffers the diagnostics of each file and delivers them in an order that depends only on the input:

a. The diagnostics of the preprocessor come in the order of the import graph.

b. The diagnostics of the parser come file by file.

c. The diagnostics of semantic analysis come in the order of the import groups (see KS-TLC-0009 1.0-w01 3.2).

d. The diagnostics of code generation come in the order of the translation units.


DIAGS-40 The diagnostics of one file come in source order.

#### 3.4.3 Formats

DIAGS-41 The flag `--error-format` selects one of the formats that table 4 lists in 3.4.3.

TABLE 4. Formats

| Format | Output |
|---|---|
| `pretty` (the default) | a multi-line rendering with source context |
| `basic` | one line for each diagnostic and for each child |
| `json` | one JSON object on each line |


DIAGS-42 Any other value of `--error-format` is `U021E`.

DIAGS-43 The `pretty` format prints these parts:

a. A colored header.

b. The location, after `-->`.

c. Source context with line numbers.

d. Rows of labels.

e. The children.

f. A fix-it, rendered in place on the primary line, with removed text struck and inserted text marked.


DIAGS-44 The `pretty` format draws a primary label as `^^^`, a secondary label as `+++`, a highlighted region as `---` and a struck region as `~~~`.

DIAGS-45 A line of the `basic` format is `file:line:col: severity [CODE]: message`, or `severity [CODE]: message` when there is no location.

DIAGS-46 In the `basic` format each fix-it that has a range follows on a line of its own (see 3.6).

DIAGS-47 An object of the `json` format has the fields `file`, `line`, `col`, `severity`, `code` and `message`.

DIAGS-48 The `json` format escapes strings as RFC 8259 requires, and prints no fix-it lines.

DIAGS-49 Color is off under `--no-color`, when `NO_COLOR` is set, and when the stream is not a terminal.

DIAGS-50 The flag `--diag-absolute-paths` prints absolute paths.

DIAGS-51 The flags `--diag-show-context` and `--cmax-diag-context-lines` control the source context of the `pretty` format.

DIAGS-52 Codes are always printed. The flag `--diag-show-ids` is accepted and changes nothing.

#### 3.4.4 Source location directives

DIAGS-53 A `@line(N)` directive gives the next source line the number N, and `@file("path")` names the file.

DIAGS-54 A directive holds until the next directive or the end of the file.

DIAGS-55 The directives apply to every location that the compiler reports or embeds: diagnostics, `line!`, `file!`, panic sites and debug information.

DIAGS-56 Module paths, imports and edits use the file itself.

### 3.5 Backend diagnostics

DIAGS-57 A diagnostic of the backend (see KS-TLC-0001 1.0-w01 3.1) goes through the same engine with a Kairo code. It has a Kairo location where there is one.

DIAGS-58 The code of a backend diagnostic is the `C` code of its warning group, or `CL001` when it has none.

DIAGS-59 A `C` number is given to a warning group once and never changes. The number of a group that the backend has dropped is not reused.

DIAGS-60 The severity of a backend diagnostic is that of the backend, except that a fatal of the backend is an error.

DIAGS-61 The notes of a backend diagnostic become its children, in the order of the backend.

DIAGS-62 A location in a file that Kairo does not know stays in the message, as `file:line:col:`, and the diagnostic has no location.

DIAGS-63 An access error that the backend raises in a Kairo file, on code that the access check of Kairo admitted, is `I003E`, a compiler bug.

DIAGS-64 These rules hold when the backend reports that no function matches and its only candidate was removed because a constructor is not accessible:

a. The reason given is that access refusal.

b. A note is placed at the constructor.


DIAGS-65 The error is `SC001E` when the backend refuses a compile-time value that reads an `eval` constant or field not compiled yet at that point.

This error stands at the read, with a note at the declaration, and the constant or field is one that Kairo code declares.

DIAGS-66 An error inside the body of a C++ template that was instantiated for a use in Kairo code is reported at that use, as `CL002E`. A copy there of a value whose type has a move constructor and no copy constructor is `SC182E`.

DIAGS-67 The location of `CL002E` is the outermost instantiation step in a Kairo file outside the builtin and standard libraries.

DIAGS-68 The message of `CL002E` names what is instantiated and gives the message of the backend as the reason.

DIAGS-69 A note of `CL002E` is placed at the location of the backend in the header.

DIAGS-70 When there is more than one instantiation step, one note gives their count, and `--diag-cxx-chain` prints the steps.

DIAGS-71 A further error at the same use, reported directly after the first, is folded into the first as a note.

DIAGS-72 A second use of the same failing template instance gets no error of its own until the first is fixed.

DIAGS-73 An error whose instantiation steps never reach such a Kairo file is reported at the location of the backend.

DIAGS-74 The error of DIAGS-66 is `SC302E` when it concerns building or copying a value of a Kairo record that copies only from a non-const source.

KS-MEM-0002 1.0-w01 3.1 specifies such records.

DIAGS-75 The message of `SC302E` is stated in the terms of Kairo, with the message of the backend as a note.

DIAGS-76 A note of `SC302E` points at the copy constructor.

DIAGS-77 Where the source parameter is found, `SC302E` carries a fix-it that inserts `const` before the parameter.

### 3.6 Fix-its

DIAGS-78 A fix-it is a range, a replacement text and a message. It replaces the range, removes the range, or inserts text at a position.

DIAGS-79 A fix-it with a message and no edit is a suggestion.

DIAGS-80 All fix-its of one diagnostic are one edit: a tool applies them together or not at all.

DIAGS-81 A fix-it on a note is an alternative and not the fix.

DIAGS-82 In the `basic` format each fix-it that has a range is printed after its diagnostic.

DIAGS-83 Lines and columns of a fix-it count from 1, the end is exclusive, and columns are bytes.

EXAMPLE: A warning and its fix-it in the `basic` format.

```text
d.k:3:15: warning [S022W]: '\{' and '\}' escapes are only valid inside format strings (f"..."); remove the backslash or use an f-string prefix
fix-it:"d.k":{3:15-3:16}:""
```

DIAGS-84 A backend fix-it is kept only when it removes or replaces exactly one token whose text is the Kairo text at that position.

DIAGS-85 A fix-it of a backend diagnostic that inserts text is never kept.

DIAGS-86 If one fix-it of a backend diagnostic fails these tests, none of its fix-its is kept, and the message is still reported.
