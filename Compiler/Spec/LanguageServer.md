# The language server (kals)

Document identifier: KS-TLC-0005  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: KALS  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 The Kairo language server

The program `kals` is the Kairo language server. It speaks the Language Server Protocol over its standard input and output. The page for users is https://kairolang.org/docs/toolchain/kals/.

## 3 Requirements

### 3.1 Processes

KALS-1 The server never runs the compiler in its own process.

RATIONALE: A language server reads half-typed code for most of its life. A crash of a worker process costs one stale answer, and the connection of the editor stays up.

KALS-2 The compiler runs in worker processes. These are two of them:

a. A worker type-checks an entry point, with the unsaved buffers of the editor laid over the files on disk.

b. A worker parses a single buffer for its syntax errors.


KALS-3 A worker that crashes leaves the previous result in place.

KALS-4 By default, the entries of the project file each get a live worker, up to a bound on their number. A live worker stays up and keeps the import graph of its entry checked.

KALS-100 At most two entries hold a live worker. Another entry takes the worker of the least recently used entry that has nothing in flight or due, and that entry answers from its last results until it is run again. A live worker is restarted at a pause only when its memory has grown. One that keeps failing is replaced by a process per analysis until ten minutes pass without a failure.

KALS-5 When a file changes, its live worker checks the edited file again at once. It checks the files that import the edited file in the background.

KALS-6 The option `initializationOptions.liveCheck: false` turns off the live workers of KALS-4. Each analysis is then a process of its own.

KALS-7 The variable `KALS_LIVE_CHECK` in the environment of the server decides for the whole session, whatever the client sends. The value `0` turns the live workers off, and `1` turns them on.

### 3.2 What destroying a compiler instance frees

KALS-8 The destruction of a compiler instance frees the tokens and the identifier table of every file, those of an import cycle included.

### 3.3 Projects: kairo_compile.json

A Kairo compile command names an entry point, and the compiler reaches every other file through imports. The project file is `kairo_compile.json`.

KALS-9 The project file lists the entries of the project. A file belongs to the entry whose import graph holds it.

EXAMPLE: This project file has one entry.

```json
{
  "version": 1,
  "entries": [
    { "entry": "src/main.k", "args": ["-I", "include/", "-fimplicit-conv"], "directory": "." }
  ],
  "default_args": ["-I", "include/"]
}
```

KALS-10 Each key of the project file has the meaning that table 1 in 3.3 gives.

TABLE 1. Projects: `kairo_compile.json`

| Key | Meaning |
|---|---|
| `entry` | the file that `kairo` is given, relative to `directory` |
| `args` | every other argument, as on the command line |
| `directory` | where the command runs, relative to the project file |
| `default_args` | the flags for a file that no entry reaches |

KALS-11 An entry with no `directory` has the value `.`.

KALS-12 The server looks for the project file in the first workspace folder and in the directories that contain it. It looks in 64 directories at most, the folder included.

KALS-13 With no project file, every file is an entry of its own, with no flags.

KALS-14 An entry answers for a file at once in two cases. The entry is the file itself, or the last run of the entry read the file.

KALS-15 When no entry answers at once, the server tries the candidates among the entries one at a time, the nearest in the directory tree first. An entry is a candidate when the file is in one of these places:

a. Under the directory of the entry file.

b. Under one of the `-I` roots of the entry.


KALS-16 When every candidate of KALS-15 has run and none holds the file, the server checks the file as an entry of its own with `default_args`.

KALS-17 The server adds arguments of its own to those of an entry. One of them is `--cmax-errors=0`, after the arguments of the entry, so a limit that the entry sets does not apply.

RATIONALE: An editor shows every error of a file.

### 3.4 Requests

#### 3.4.1 What the server answers

KALS-18 The server answers these requests on what a document contains:

a. The request `codeAction`, with the fix-its of the diagnostics and the actions of KS-TLC-0005 1.0-w01 3.4.2.

b. The requests `semanticTokens/full`, `semanticTokens/full/delta` and `semanticTokens/range`.

c. The requests `documentSymbol`, `inlayHint`, `documentLink` and `codeLens`.


KALS-19 The server sends `publishDiagnostics` for the diagnostics of a file.

KALS-20 The server answers these requests on names:

a. The requests `definition`, `declaration` and `typeDefinition`.

b. The requests `hover`, `documentHighlight` and `references`.

c. The requests `rename` and `prepareRename`.

d. The request `implementation`, and those of the type hierarchy and the call hierarchy.

e. The request `workspace/symbol`.


KALS-21 On the module path of an import and on the header string of an ffi import, `definition` opens the file.

KALS-22 The server answers `completion` and `completionItem/resolve` (see KS-TLC-0005 1.0-w01 3.8).

KALS-23 The server answers `signatureHelp` with the functions that have the name at the cursor.

KALS-24 The server answers `foldingRange`, `selectionRange` and `onTypeFormatting` from the text of the buffer alone. They therefore work on a buffer that does not parse.

KALS-25 On-type formatting acts on a typed `}` that is first on its line. It moves the `}` to the column of the line that opened its block.

KALS-26 The server answers `formatting` and `rangeFormatting` through `kfmt`. It looks for `kfmt` beside `kals` first, and then on `PATH`.

KALS-27 A request that still waits when `$/cancelRequest` names it is answered `RequestCancelled`, and the server never computes it.

KALS-28 The server has no run lens, no debug lens and no test explorer.

#### 3.4.2 Code actions

KALS-29 On a macro invocation, the server offers two actions. One shows the expansion, and one replaces the invocation with its expansion.

KALS-30 A hover on a macro invocation shows the expansion as well.

KALS-103 The server offers the quick fixes of syntax errors also before the first analysis of the file finishes.

KALS-104 With the option `inlayHintDefaultValue`, a variable or a field with a written type and no initializer that starts with the default of its type has the inlay hint `= default`.

KALS-31 The server offers the action "Generate interface for 'Name'" when both of these hold:

a. The cursor is on the name of a class or a struct where it is declared.

b. The type has at least one method that the action lists.


KALS-32 The action KALS-31 makes one edit. The edit inserts `pub interface IName { ... }` before the type and adds `impl IName` to the header of the type.

KALS-33 The interface of KALS-31 lists every `pub` instance method that the body of the type declares. Each method has its signature as written and its documentation lines.

KALS-34 The interface of KALS-31 leaves out these members:

a. Constructors and the destructor.

b. The `static` methods.

c. Methods that are not `pub`.

d. Extension methods.


KALS-35 The interface of KALS-31 leaves out a method that is declared with a bare `panic`, and has a comment line in its place.

RATIONALE: A requirement of an interface names its panic set.

### 3.5 Semantic tokens

KALS-36 The token types are standard ones and `selfKeyword`, `builtinType`, `typeAlias` and `union`.

KALS-37 The server adds token modifiers of its own to the standard ones. The modifiers of table 2 in 3.5 are among them, each on the tokens that the table gives.

TABLE 2. Semantic tokens

| Modifier | On |
|---|---|
| `overloaded` | a call that KALS-38 describes, and a user-defined operator |
| `dispatched` | a call to a function that dispatches through `where` guards |
| `extension` | a call to an extension method or an extension operator |
| `unsafe` | the keyword, an unsafe call, and the `&` for a raw pointer |
| `mutable` | a `var` binding and its uses |
| `panics` | a call to a `panic` function, under the option `highlightPanics` |
| `ffi` | a name declared in C or C++ |
| `constant` | an `eval` binding |
| `global` | a variable or a constant that KALS-42 describes |
| `threadLocal` | a `thread` variable or field |
| `constructor` | the name of a constructor |
| `mutates` | the `&` of a call argument through which the call can write |
| `inout` | the `&` of an argument that KALS-39 describes |
| `pointer` | the `&` of a call argument bound to a pointer parameter |

KALS-38 The modifier `overloaded` marks a call in each of these cases:

a. The callee shares its name with another declaration of its scope.

b. A `requires` clause constrains the callee.


KALS-39 The modifier `inout` marks the `&` of a call argument that is bound to an `@inout` parameter or to a C++ `T&`.

KALS-40 A call that has the modifier `dispatched` dispatches at run time.

KALS-41 An extension method or an extension operator is one that an `extend` block supplies.

KALS-42 The modifier `global` marks a variable or a constant at the top level of a file or a module. The modifier does not mark one that is `static`, `thread` or `eval`.

KALS-43 A token with the modifier `threadLocal` does not have the modifier `static`.

KALS-44 A primitive type and a type of the builtin library have the standard type `keyword` with the modifier `defaultLibrary`. A client therefore needs no rule for them.

KALS-45 The token type `builtinType` marks `Self` alone.

KALS-46 On the changed lines of a buffer that does not parse, the answer holds lexical tokens. They are the keywords, comments, strings and numbers at their current positions, and the grammar of the editor marks the identifiers.

KALS-47 When the text parses again and its analysis is complete, the full tokens replace those of KALS-46.

KALS-48 An identifier that Sema did not resolve gets no token.

KALS-49 The server splits an f-string. Its text is a string, and each `{...}` is code.

### 3.6 Hover

KALS-50 A hover shows these parts in this order:

a. A code block.

b. The type or the module that owns the declaration, where it has one.

c. The documentation of the declaration.


KALS-51 The code block of a function is its signature.

KALS-52 The code block of a variable, a field or a parameter is the declaration with its type, inferred or written.

KALS-53 A hover on a literal shows the type that the checker gave the literal, and its value.

KALS-54 The hover of a literal shows this content for its kind:

a. An integer has its value in decimal, hexadecimal and binary.

b. A float has its value at `f32` and `f64`.

c. A character has its code point and its length in UTF-8.

d. A string has its byte count, its character count and the meaning of its prefix.

e. A byte string has its bytes.

f. A format string has the size that its buffer reserves.

g. The literal `null` has its target type.

h. A list, a tuple, a set or a map has its type and its length.


KALS-55 The hover of a string shows the decoded text when it differs from the source. The decoded text has the escapes resolved and the adjacent literals joined.

KALS-56 The size that the hover of a format string shows is the literal bytes of the string plus the widest print of each hole.

KALS-57 When a hole holds a string, the hover adds that the length of the string joins the size of KALS-56 when the program runs.

KALS-58 The prefix of a literal hovers as the literal. The prefixes are `b`, `r`, `f` and their two-letter forms.

KALS-59 The hover of an `eval` or a `const` binding adds the value when the constant evaluator folds its initializer. It folds integer arithmetic over literals and over other such bindings.

KALS-60 For any initializer that KALS-59 does not cover, the hover adds nothing.

KALS-61 Any name inside a hole of a format string keeps its own hover.

KALS-62 An operator that only touches a literal keeps its own hover.

EXAMPLE: The `..` after `1` in `v[1..n]` is such an operator.

KALS-63 A literal that spans lines or comes from a macro expansion has no hover.

### 3.7 Inlay hints

KALS-64 The server sends the inlay hints of table 3 in 3.7, each at the place and with the kind that the table gives.

TABLE 3. Inlay hints

| Hint | Where | Kind |
|---|---|---|
| `: T` | after a variable whose type was inferred | type |
| `name:` | before a call argument that KALS-65 does not exclude | parameter |
| the inherited requirements, on one line | inside the braces of an interface that derives others | none |

KALS-65 A call argument has no `name:` hint when the call already names the argument, or when the argument is a variable of that name.

### 3.8 Completion

KALS-66 The server reads the site of a completion from the text of the buffer at the cursor.

RATIONALE: As a rule, a buffer does not parse while a person types in it.

KALS-67 The cursor can be anywhere in or after a name. A request after a deletion is therefore the same request as one after a keystroke.

KALS-68 At each site, the server gives the answer of table 4 in 3.8.

TABLE 4. Completion

| Site | When | Answer |
|---|---|---|
| none | KALS-69 gives the places | an empty list |
| header | inside the string of an ffi import | the files and directories of the include directories |
| attribute | directly after `@` | the attributes of the compiler |
| import | in a Kairo `import` statement | module paths, and the names of a module |
| member | after `.`, `->` or `::` | the members of the receiver |
| name | anywhere else | the names that KALS-70 lists |

KALS-69 The site is none in each of these places:

a. In a comment that is not a `///` comment.

b. In a string, except in a `{...}` of an f-string.

c. In a number.

d. Where the source declares a name.


KALS-70 At a name site, the server offers these names:

a. Locals and the members of the enclosing type.

b. The names of the file and of its imports.

c. The names of the builtin library.

d. Macros and keywords.


KALS-101 A bare name is completed also in a buffer that does not parse.

KALS-102 Before the first check of a file, completion of a name before a written `!` offers the macros of the file and of its imports.

KALS-71 At a name site, the position decides which keywords the server offers. The position is a statement, an expression, a type, a declaration or a parameter.

KALS-72 In a type position, the names that the server offers are types, modules and type parameters.

KALS-73 As a rule, the answer is the whole set for the position, with `isIncomplete: false`. The client filters the set as the word grows or shrinks, and does not ask again.

KALS-74 The server cuts a list that is too long and sends it with `isIncomplete: true`.

KALS-75 The marked buffer is the text with a marker in place of the word under the cursor.

KALS-76 The server reuses the last answer of the compiler when the marked buffer (KALS-75) and the other buffers are those of that answer. It cuts and orders the answer for the new word.

KALS-77 For an answer of KALS-76, the notice `$/kals/completed` says `memo`.

KALS-78 A completion request that arrives while the server computes another one waits for it.

KALS-79 The server states the range that an item replaces.

KALS-80 The request `completionItem/resolve` reads the documentation of an item.

KALS-81 These are the trigger characters:

a. The characters `.`, `:` and `>` for a member.

b. The character `@` for an attribute.

c. The characters `"` and `/` for the path of a header.

d. The characters `#`, `*` and `-` in a `///` comment.


KALS-82 The server answers a request that a trigger character sent only where the character has its meaning of KALS-81.

EXAMPLE: A `/` is also a division, and a `>` is also a comparison.

### 3.9 Freshness

KALS-83 The server keeps the index of the last analysis of each entry. It answers from this index when the index is at least as new as the buffer.

KALS-84 When an entry has no index and an analysis is due or running, a request waits for the analysis, up to a limit. The server does not send an empty answer in that case.

KALS-85 When an analysis of the current text is due and the analyses of the entry are fast, a request waits for it as well.

The positions in an index that is older than the buffer are off by the edits made since.

KALS-86 The server answers these requests from an older index when the edits did not touch the line of the position. It maps the answer onto the current text:

a. Hover.

b. Definition, declaration, type definition and implementation.

c. References and highlights.


KALS-87 At any position that KALS-86 does not cover, the server answers hover and definition with `null`.

KALS-88 While the index is older than the buffer, the server refuses `rename` with an error that says why.

KALS-89 At any position that KALS-86 does not cover, the server answers references and highlights with `ContentModified`.

KALS-90 From an older index, the server sends inlay hints, code lenses and semantic tokens only for lines that the edits did not touch. A code lens stays also on a touched line when the edits left as many lines as there were.

KALS-91 While an analysis of the current text is on its way, a request for inlay hints or code lenses waits for it, also when the analysis is slow. After 10 s the server answers from the older index (see KALS-90). It does not answer such a request with `ContentModified` or with an empty list in place of rows that the older index has. Semantic tokens get `ContentModified` in that case.

### 3.10 Options

KALS-92 The object `initializationOptions` takes these options, among others:

a. The option `liveCheck` turns the live workers on or off (see KS-TLC-0005 1.0-w01 3.1).

b. The option `debounceMs` is the delay after the last change before an analysis starts, in milliseconds.

c. The option `maxWorkers` is the bound on index workers.

d. The option `highlightPanics` turns on the token modifier `panics` on calls that can panic.

### 3.11 Logging

KALS-93 The notification `window/logMessage` carries what a person who uses the editor wants to see in the log of the server:

a. The start-up, and the project file that the server found.

b. The first analysis of an entry, and any analysis that is slow enough to be felt.

c. A worker that failed, and why.

d. A refusal of `kfmt`.


KALS-94 The standard error carries the same lines as KALS-93.

KALS-95 When the client supports it, the server shows work-done progress under the title "Indexing Kairo" in these cases:

a. The first analysis of an entry.

b. An analysis of an entry that is known to be slow.

### 3.12 C and C++ files

KALS-96 For the C and C++ files of the project that include a `.k` file, the server writes the interop headers (see KS-FFI-0001). It writes them under `.kairo/clangd/` in the project, so that clangd can serve those files.

KALS-97 A jump from C++ to a Kairo declaration opens the `.k` file at the line of the declaration.

### 3.13 Editors

KALS-98 The program `kals` ships with the toolchain.

KALS-99 The clients for Visual Studio Code, Zed, Neovim and Helix are in the `kairo-lsp` repository. The tree-sitter grammar that they share is there too.
