# The language server (kals)

`kals` is the Kairo language server. It speaks the Language Server Protocol over its standard input and output. The page for users is <https://kairolang.org/docs/toolchain/kals/>.

## Processes

The server never runs the compiler in its own process. A language server spends its life on half-typed code, which is where the remaining crashes of a compiler are, and a crash must cost one stale answer and not the connection of the editor. The compiler runs in worker processes, among them one that type-checks an entry point, with the unsaved buffers of the editor laid over the files on disk, and one that parses a single buffer for its syntax errors. A worker that crashes leaves the previous result in place.

By default the entries of the project file, up to a bound on their number, each get a worker that stays up and keeps the import graph of the entry checked: a change re-checks the edited file at once, and the files that import it in the background. `initializationOptions.liveCheck: false` turns this off, and each analysis is then a process of its own. `KALS_LIVE_CHECK` in the environment of the server decides for the whole session, whatever the client sends: `0` is off and `1` is on.

## Projects: kairo_compile.json

A Kairo compile command names an entry point, and every other file is reached through imports. The project file lists the entries, and a file belongs to the entry whose import graph holds it.

```json
{
  "version": 1,
  "entries": [
    { "entry": "src/main.k", "args": ["-I", "include/", "-fimplicit-conv"], "directory": "." }
  ],
  "default_args": ["-I", "include/"]
}
```

| Key | Meaning |
|---|---|
| `entry` | the file that `kairo` is given, relative to `directory` |
| `args` | every other argument, as on the command line |
| `directory` | where the command runs, relative to the project file; `.` when it is omitted |
| `default_args` | the flags for a file that no entry reaches: it is checked as an entry of its own with these |

The file is looked for in the first workspace folder and in every directory above it. With no project file, every file is an entry of its own, with no flags.

An entry that is the file itself, or whose last run read the file, answers for it at once. Otherwise the entries of the project are tried one at a time, the nearest in the directory tree first, and only those that could reach the file: the file must lie under the directory of the entry file or under one of its `-I` roots. When every candidate has run and none holds the file, it is checked as an entry of its own with `default_args`.

The server adds arguments of its own to those of an entry, among them `--cmax-errors=0` after them, so a limit that the entry sets does not apply: an editor shows every error of a file.

## Requests

The server answers:

- `publishDiagnostics`;
- `codeAction`: the fix-its of the diagnostics, and the actions below;
- `semanticTokens/full`, `semanticTokens/full/delta` and `semanticTokens/range`, `documentSymbol`, `inlayHint`, `documentLink`, `codeLens`;
- `definition`, `declaration`, `typeDefinition`, `hover`, `documentHighlight`, `references`, `rename`, `prepareRename`. On the module path of an import and on the header string of an ffi import, `definition` opens the file;
- `implementation`, the type hierarchy and the call hierarchy;
- `workspace/symbol`;
- `completion` and `completionItem/resolve` ([Completion](#completion));
- `signatureHelp`, which lists the functions of the name at the cursor;
- `foldingRange`, `selectionRange` and `onTypeFormatting`, from the text of the buffer alone, so they work on a buffer that does not parse. On-type formatting moves a typed `}` that is first on its line to the column of the line that opened its block;
- `formatting` and `rangeFormatting`, through `kfmt`, which is looked for beside `kals` and then on `PATH`;
- `$/cancelRequest`: a request that is still waiting is answered `RequestCancelled` and never computed.

There are no run or debug lenses and no test explorer.

### Code actions

On a macro invocation, two actions are offered: one shows the expansion, and one replaces the invocation with its expansion. Hover on a macro invocation shows the expansion as well.

"Generate interface for 'Name'" is offered with the cursor on the name of a class or a struct, where it is declared. One edit inserts `pub interface IName { ... }` above the type and adds `impl IName` to its header. The interface lists every `pub` instance method that is declared in the body, with its signature as written and its documentation lines. Constructors, the destructor, `static` methods, methods that are not `pub` and extension methods are left out. A method declared with a bare `panic` is left out, with a comment line, since a requirement must name its panic set. The action is offered only when the type has at least one method to list.

## Semantic tokens

The token types are standard ones and `selfKeyword`, `builtinType`, `typeAlias` and `union`. The server adds token modifiers of its own to the standard ones, among them:

| Modifier | On |
|---|---|
| `overloaded` | a call whose callee shares its name with another declaration of its scope or is constrained by a `requires` clause, and a user-defined operator |
| `dispatched` | a call to a function that dispatches at run time through `where` guards |
| `extension` | a call to a method or an operator that an `extend` block supplies |
| `ffi` | a name declared in C or C++ |
| `constant` | an `eval` binding |
| `global` | a variable or constant at file or module scope that is not `static`, `thread` or `eval` |
| `threadLocal` | a `thread` variable or field; it is not also `static` |
| `constructor` | the name of a constructor |
| `mutates` | the `&` of a call argument through which the call may write |
| `inout` | the `&` of a call argument bound to an `@inout` parameter or to a C++ `T&` |
| `pointer` | the `&` of a call argument bound to a pointer parameter |

A primitive type and a type of the builtin library are the standard `keyword` type with the `defaultLibrary` modifier, so a client needs no rule for them; `builtinType` is `Self` alone.

On the lines of a buffer that changed while it does not parse, the answer is lexical tokens: keywords, comments, strings and numbers at their current positions, with identifiers left to the grammar of the editor. Once the text parses and its analysis lands, the full tokens return. An identifier that was not resolved gets no token. An f-string is split, so that its text is a string and each `{...}` is code.

## Hover

Hover shows a code block, then the type or module that owns the declaration, where it has one, then its documentation. For a function the code block is its signature. For a variable, a field or a parameter it is the declaration with its type, inferred or written.

Hover on a literal answers with the type the checker gave it and its value. For an integer: decimal, hexadecimal and binary. For a float: the value at `f32` and `f64`. For a character: its code point and its length in UTF-8. For a string: the byte and character counts, the decoded text when it differs from the source (escapes resolved, adjacent literals joined) and the meaning of its prefix. A byte string shows its bytes. A format string shows the size its buffer reserves: its literal bytes plus each hole's widest print. When a hole holds a string, the hover adds that each such string's length joins that size when the program runs. `null` shows its target type. A list, tuple, set or map shows its type and length. A literal's prefix (`b`, `r`, `f` and their two-letter forms) hovers as the literal. The hover of an `eval` or `const` binding adds the value when the constant evaluator folds its initializer (integer arithmetic over literals and other such bindings); it adds nothing for any other initializer. A name inside a format string's hole keeps its own hover, and so does an operator a literal only touches, such as the `..` after `1` in `v[1..n]`. A literal that spans lines or comes from a macro expansion has no hover.

## Inlay hints

| Hint | Where | Kind |
|---|---|---|
| `: T` | after a variable whose type was inferred | type |
| `name:` | before a call argument; not when the argument is named already, or is a variable of that name | parameter |
| the inherited requirements, on one line | inside the braces of an interface that derives others | none |

## Completion

The site of a completion is read from the text of the buffer at the cursor, since a buffer as a rule does not parse while it is typed. The cursor may be anywhere in or after a name, so a request after a deletion is the same request as one after a keystroke.

| Site | When | Answer |
|---|---|---|
| none | in a comment; in a string, except in a `{...}` of an f-string; in a number; where a name is being declared | an empty list |
| header | inside the string of an ffi import | the files and directories of the include directories |
| attribute | right after `@` | the attributes of the compiler |
| import | in a Kairo `import` statement | module paths, and the names of a module |
| member | after `.`, `->` or `::` | the members of the receiver |
| name | anywhere else | locals, the enclosing type, the file, its imports, the builtin library, macros and keywords |

At a name site the position (a statement, an expression, a type, a declaration, a parameter) decides which keywords are offered. In a type position the names offered are types, modules and type parameters.

The answer is as a rule the whole set for the position, with `isIncomplete: false`: the client filters it as the word grows or shrinks and does not ask again. A request whose marked buffer (the text with the word under the cursor replaced by the marker) and other buffers are those of the last compiler answer is answered from that answer, cut and ordered for the new word; the `$/kals/completed` notice says `memo`. A request arriving while one is being computed waits for it. A member list that is too long is cut and sent with `isIncomplete: true`. The range that an item replaces is stated by the server, and the documentation of an item is read by `completionItem/resolve`.

The trigger characters are `.`, `:` and `>` for a member, `@` for an attribute, and `"` and `/` for the path of a header. A request that a trigger character sent is answered only where the character means its trigger: `/` is also a division, and `>` a comparison.

Destroying a compiler instance frees every file's tokens and identifier table, including files of an import cycle.

## Freshness

The server keeps, for each entry, the index of its last analysis, and answers from it when it is at least as new as the buffer. When an entry has no index and an analysis is due or running, a request waits for it, up to a limit, in place of an empty answer. When an analysis of the current text is due and the analyses of the entry are fast, a request waits for it as well.

An index that is older than the buffer has positions that are off by the edits made since. Hover, definition, declaration, type definition, implementation, references and highlights at a position on a line that the edits did not touch are answered from it, mapped onto the current text. Elsewhere hover, definition and rename are answered `null`, and references and highlights `ContentModified`. What an editor draws (inlay hints, code lenses, semantic tokens) is sent from an older index only for lines that the edits did not touch, and is otherwise answered `ContentModified`, so the editor keeps what it has and asks again.

## Options

`initializationOptions` takes, among others, `liveCheck` ([Processes](#processes)), `debounceMs`, the delay after the last change before an analysis starts, `maxWorkers`, the bound on index workers, and `highlightPanics`, which turns on the `panics` token modifier on calls that can panic.

## Logging

`window/logMessage` carries what a person using the editor wants to see in the log of the server: the start-up and the project file that was found, the first analysis of an entry and any analysis slow enough to be felt, a worker that failed and why, and a refusal of `kfmt`. The standard error carries the same lines. The first analysis of an entry, and an analysis of an entry that is known to be slow, show work-done progress under the title "Indexing Kairo" when the client supports it.

## C and C++ files

For C and C++ files of the project that include a `.k` file, the server writes the interop headers ([Interop.md](Interop.md)) under `.kairo/clangd/` in the project, so that clangd can serve those files; a jump from C++ to a Kairo declaration opens the `.k` file at the line of the declaration.

## Editors

`kals` ships with the toolchain. The clients for VS Code, Zed and Neovim, and the tree-sitter grammar that they share, are in the `kairo-lsp` repository.
