# Imports

How a name written in one file comes to refer to a declaration in another: how an import path finds a file, how a library is named, and how import resolution builds the overlay that name lookup reads. Imports of C and C++ headers (`ffi` imports) are resolved in the same step and are specified in [Interop.md](Interop.md). What an import means to a Kairo programmer is in the language reference (imports, modules).

## Model

| Step | What it does for imports |
|---|---|
| preprocessing | resolves the path of each Kairo import to a file |
| parsing | builds the tree of each file and the table of names that each scope declares |
| import resolution | folds the names that each imported file offers into the overlay of the importing file |
| name resolution, type resolution, chain binding | read the overlay as any other scope ([NameResolution.md](NameResolution.md#binding), [TypeResolution.md](TypeResolution.md#chain-binding)) |

Sema runs per file in the order of the import graph, so the overlay of an imported file is complete and its types are canonical before an importer reads them ([Pipeline.md](Pipeline.md#compilation-phases)).

## Import forms

| # | Form | Example | Binds in the overlay |
|---|---|---|---|
| 1 | plain | `import foo` | `foo`, to the module `foo` |
| 2 | aliased plain | `import foo as f` | `f`, to the module `foo` |
| 3 | symbol path | `import foo::MyClass` | `MyClass`, to the type `foo::MyClass` |
| 4 | aliased symbol | `import foo::add as my_add` | `my_add`, to the function set of `foo::add` |
| 5 | selective | `import foo::{A, b as c, x::Y}` | `A`, `c` and `Y`, each to its target |
| 6 | wildcard | `import foo::*` | the declarations of `foo` that are named by an identifier |
| 7 | anchored | `import self::foo`, `import module::foo` | as forms 1 to 6, with the path looked for in one directory ([Path resolution](#path-resolution)) |
| 8 | ffi bare | `ffi "c++" import "h.hh"` | see [Interop.md](Interop.md) |
| 9 | ffi aliased | `ffi "c++" import "h.hh" as my_h` | see [Interop.md](Interop.md) |

The path of a selective or wildcard import may end at a module block of the file: the import takes the declarations of the block, from every opening of it in the file, and does not bind the block's name.

A mixed form, `import foo::{*, A as B}`, is form 5 with a wildcard item. An anchor combines with every native form: `import self::json::{a, b}`, `import module::x as y`, `import self::j::*`. The keyword `self` or `module` is not a segment of the path, so an anchored path binds the same name as a plain one. `pub` or `prot` on any form makes it a [re-export](#re-exports).

`import module foo`, with a space, is S089E, with a fix-it that deletes `module`; the line then parses as the plain `import foo`. `import self` or `import module::` with no path after the `::` is S046E.

After import resolution the form does not matter: all seven native forms are entries of the overlay. A macro import, `import foo::mac!`, is the preprocessor's and makes no entry ([Lexing.md](Lexing.md#definitions)).

## Path resolution

Import paths are resolved during preprocessing. Import resolution never reads the filesystem.

### Search dirs

The current directory and every `-I dir` (and `--macro-search-path dir`) are search dirs with no name. A file under one, and under no [pinned library](#module-pinning), has its path relative to that dir as its module path: `./a.k` is `a`, and `inc/sub/b.k` under `-I inc` is `sub::b`. The name of the folder itself is never part of the path.

`-I` is also a header search path for C and C++ inputs and for `ffi` headers. `--ffi-include` and `--cxx-include` are for headers only. An `-I` argument that contains `=` and is not an existing directory is U007E.

A directory given twice (`-I inc -I inc`, an `-I` that names the current directory, a symlink and its target) is one search dir.

The module path of a file, and so its identity, is a function of the set of search dirs. Every TU of one build must therefore be compiled with the same `-I` list. R018E catches two files that claim one path within one run; it does not catch two runs that disagree about one file.

A file reached under two spellings in one run (through a symlink to it or to a directory on its path, and through its real path) is one file and one module; diagnostics name it by the spelling it was first reached through.

### One place per form

Each form has its place:

| Form | Place |
|---|---|
| `import foo` | the search roots: the libraries, the unnamed search dirs, std and builtin, in the [order below](#resolution-order) |
| `import self::foo` | the directory of the importing file |
| `import module::foo` | the module root of the importing file: the nearest directory at or above it that holds a `module.k`, pinned or not |

The module root is the directory across which `prot` is shared ([Visibility](#visibility)). A file with no `module.k` above it has no module root, and `import module::foo` there is R069E, whose note R069N says what is missing.

The current directory is a search root, so a file in it reaches `./foo.k` as the plain `import foo`. An anchored path is resolved in that one directory and never against the search roots, so no file added to a search root changes what it means.

### Sibling files

A plain import that every root misses, for every prefix of its path, is retried in the directory of the importing file. A hit there resolves, and is R068E at the first path segment, with a fix-it that inserts `self::`. An answer from a root always wins, so a plain import of a library is never affected by a file of the same name beside the importer.

### Files and `module.k`

In its one place, a path segment `foo` is `foo.k` or `foo/module.k`. Both being present is R005E, which names the two; the file answers, so that the import does not fail as well. A `module.k` names its directory, and at the top level of a root that directory is the root itself: the `module.k` of the standard library is `kairo::std`, not `kairo::std::module`. A path that is the whole of what source writes for a library resolves to the `module.k` of that library, which is how `import builtin` and `import std` resolve. `module X { }` inside a file appends `X` to the path of the file.

The word of a primitive type is a path segment like any name: `import self::f8::*` imports `f8.k`. Only where the word would be the bound name, as in `import self::i32` or an item `{u8}` without `as`, is it S046E, with a fix-it that adds an alias: a path that starts with `i32` names the primitive type and never the module.

### Resolution order

For a plain import the places are tried in this order:

1. the root that holds the importing file, with the path as written;
2. the library that holds the importing file, when no search dir registered it, with the path as written;
3. the libraries for which the leading segments of the path are what source writes for the library (its name, or `std` for the standard library), longest first;
4. the remaining roots, with the path as written.

The directory of the importing file is not on the list, except as the retry of [Sibling files](#sibling-files).

Matching the longest first is what lets the name of one library be a prefix of the name of another.

### Collisions

One module path that names two files is an error, never a first-wins choice:

| Case | Diagnostic |
|---|---|
| two libraries with one name | R018E, before anything is parsed |
| two unnamed search dirs that answer one import path with different files (`./a.k` and `inc/a.k` under `-I inc`) | R017E at the import, which names both. Once one unnamed dir answers, every other is asked, so the importer's own dir cannot hide a twin. |
| a pinned directory, found by walking up, that claims the name of a registered library or of another such directory | R018E |
| two inputs from two search dirs with one module path (`kairo a.k inc/a.k -I inc`) | R018E, before either is compiled |

Unnamed search dirs never collide by name.

### The std and builtin roots

The driver registers these roots:

| Root | Name | What source writes | Directory | Flags |
|---|---|---|---|---|
| std | `kairo::std` | `std` | installed with the toolchain | `--std-dir` names another; `--no-stdlib` leaves the root out |
| builtin | `builtin` | `builtin` | installed with the toolchain | `--builtins-dir` names another; `--no-builtins` leaves the root out of the build |
| os | `os` | `os` | installed with the toolchain | `--os-dir` names another; `--no-oslib` leaves the root out |
| sys | `sys` | `sys` | installed with the toolchain | `--sys-dir` names another; `--no-syslib` leaves the root out |
| every other library | the name its `module.k` pins | the same name | its own | none |

With no flag for that library, an input that lies inside a copy of either library makes that copy the root, in place of the installed one ([Driver.md](Driver.md)). The sibling directory that pins the other library is taken as well. Inputs that lie in two different copies of one library are R018E.

The name is the identity of the root: `io.k` of the standard library is `kairo::std::io`. The spelling is only what an import path is matched against.

There is no std prelude. `import std::io` binds `io`, `import std` binds `std`, and a bare `std` in a file that did neither is an ordinary unresolved name. The C++ `std` is reached as `cxx::std` ([Interop.md](Interop.md)).

builtin is the prelude: by default every TU outside the builtin library imports it as a wildcard import ([NameResolution.md](NameResolution.md#the-builtin-library)), and the flags that change this are listed in [Lexing.md](Lexing.md#import-graph). The `pub import`s of the library's `module.k` re-export in the ordinary way.

## Import resolution

For each import, the names that the source file offers are folded into the overlay of the importing TU. Nothing is copied: an entry refers to the declaration in its own file.

After import resolution a TU is self-contained for lookup: unqualified lookup is the enclosing declaration scopes, then the overlay, then a miss. Later steps only read other TUs ([Pipeline.md](Pipeline.md#invariants)).

Import cycles are legal. The files of a cycle are resolved as one group, and the re-exports of the group are folded again until nothing changes ([Pipeline.md](Pipeline.md#compilation-phases)). A cycle is reported by the preprocessor ([Lexing.md](Lexing.md#import-graph)).

### Symbol paths

In forms 3 and 4, and in an item of form 5 with several segments, the segments after the file are walked one by one: the first in the names of the file, each following one in the declaration that the previous one named. The last one is bound under the alias, or under its own name.

A segment that is missing, in the middle or at the end, is R015E, and so is a middle segment that names no scope, such as a function. A type alias as a segment in the middle is R015E "cannot import through a type alias": aliases are expanded during type resolution, which has not run yet.

A module that is named through a symbol path is bound as a module and not as a type, so `import u1::util` beside `import u2::util` is treated as two plain imports of one name are ([Reopened namespaces](#reopened-namespaces)).

### Names of the builtin library

The prelude is consulted last. A name that an import written by the user brings, by wildcard or by name, shadows the builtin library's name, so a new public name in the builtin library never breaks a program that declares its own. This holds for a module, a type, an interface, a value and any private declaration of the library. Function sets merge into one overload set, as those of two imports do. A name of the library that is the only target of its key is kept; a private one is then R047E ("declared private") at its use, and not an unknown name. A declaration in the file itself shadows every import.

### Paths without an import

The dependency scan records each path whose first name is `self` or a registered library root and resolves it by the import rule; the module joins the build with an edge from the file, and the file gets an import that binds no name. Name and type resolution bind a head no lookup finds to that module when the written path starts with the module's path, and resolve the rest as its members. An edge that would close a cycle is not added. R079W reports the fourth use of one module per file.

### Imports in a block

An import inside a block other than a module block, an `eval if` branch or an ffi/eval group is folded into an overlay of its own, consulted for a use between the import and the block's closing brace before the enclosing scopes and the file's overlay; the innermost such import answers first. It re-exports nothing.

### Imports in an untaken `eval if` branch

An import in an `eval if` branch the preprocessor decides false (a literal, or a `defined!` the target answers in a file with no ffi import) that names only a module, its alias or all of it is resolved only: the module must exist, the import binds nothing, and the module joins the build only through a live import. An import that lists names in such a branch is resolved and its names are checked against the module as any import's; it binds nothing, and its module joins the build for that check.

## Overlays and visibility

### Overlay entries

An entry of the overlay holds the targets that were folded under one name:

| Target | What lookup gets |
|---|---|
| a type | its declaration |
| a module, or the module of a header under an `ffi` alias | its declaration: a name that denotes a scope is an answer |
| a function set | the set, united with the other function sets of the name: overloads across imports |

Two distinct entities under one name that are not functions are ambiguous. When both arrive through named imports (a symbol path or an item of a selective import), the import is R016E, with one note R016N per candidate. When every candidate arrives through a wildcard import or from a header, the imports are well-formed and each use of the name is R016E with the same notes. A target a named import folds beats a target of another entity that a wildcard folds, whatever the order of the imports. A target the importing file cannot name (a private declaration of another file, a protected one of another module) is no candidate: it yields to a target of another entity and is kept only when it is the name's sole target, so its use is R047E. Two such targets never collide. A declaration in the file shadows every import, so a collision it shadows is never reported. Modules do not count, and one entity that arrives twice, as with `import foo::MyClass` beside `import foo::*`, counts once. The error is contained: every use of the name is marked where it is looked up, so the signatures of the TU still resolve. A collision among entities of headers only is reported at the use ([Interop.md](Interop.md)).

### Visibility

- A declaration that is folded into an overlay keeps its own visibility. One that writes none has the default of its file: `priv`, or `prot` when a `module.k` is above the file; in the builtin and standard libraries it is `pub`.
- A name reached through the overlay with no visible target is R047E: a private target never is visible, and a protected one only from a file of the same module. The report says why, has a note at the declaration, offers `pub`, and adds SC272W when a `prot` failed for want of a `module.k`.
- Each step of an import path (the `cache` of `import a::cache::f`, and the block of `import a::cache::*` or `import a::cache::{f}`) must be visible from the importing file under the same rule; otherwise the import is R047E at the step and nothing is imported through it. A `pub` member does not make its scope visible.
- The same rule for a declaration reached through a module, as in `geo::area`, or named as a type is specified in [SemanticChecks.md](SemanticChecks.md#access).

The module of a file is the directory tree under the nearest `module.k` at or above it, pinned or not.

### Reopened namespaces

A name whose candidates are all modules is one module with several scopes. A `::` step on it searches all of them and unites what it finds; a true ambiguity among the results is still reported. The same holds in type position, so `cxx::std::vector<i32>` finds `vector` in whichever opening of the C++ `std` declares it.

Within one TU, `module Util { }` written twice is one entity with several scopes ([NameResolution.md](NameResolution.md#declaration-validation)): a type declared in two blocks is judged as one name, and unqualified lookup that misses in one block tries every other block, with no rule of declaration order between them.

Two files that each write `module Util` form two separate modules of that name.

A C++ namespace is one module across headers, however many headers reopen it. Each header keeps its own names, and argument-dependent lookup searches all of them ([MemberLookup.md](MemberLookup.md#argument-dependent-lookup)).

## Re-exports

A `pub` or `prot` import is part of the surface of its file. There are three ways to reach a re-exported name:

| The importer writes | What it gets |
|---|---|
| `import foo::*` | the re-exported targets of `foo` as well, each with its own kind and visibility |
| `import foo::{...}` | no re-exports that it does not name: a selective import names exactly what it takes |
| `import foo`, then `foo::name` in an expression or a type | the step finds a re-exported `name` when `foo` itself does not declare it |

An import re-exports to an importer when it is `pub`, or when it is `prot` and the importer is a file of the module of the source. A wildcard import accepts a target only when the import that brought it into the source file re-exports to the importer. A re-export that is folded into an importer is surface there only if the importer's own import is `pub` or `prot` as well.

A form re-exports what it bound. `pub import bar` re-exports the name `bar`, so an importer of `foo` writes `foo::bar::f()`. `pub import bar::*` re-exports the contents of `bar`, so the importer writes `foo::f()`.

An `ffi` import re-exports the same way. `pub ffi "c++" import "h.hh"` re-exports the names it binds in its own file, every top-level name of the header and of the headers it includes, so an importer of `foo` writes `foo::kos::f()` or reaches them with `import foo::*` and `import foo::kos::f`; `prot` re-exports them to the files of the module of the source. `pub ffi "c++" import "h.hh" as h` re-exports `h`. The `cxx` name that a file's ffi imports bind is never re-exported: `cxx::std` is there only in a file that imports a C++ header ([Interop.md](Interop.md)). A `pub` or `prot` `import cxx::...` re-exports the entity it binds the same way, with the same `prot` limit. A declaration of one header reached through two re-exporting files is one entity; names that two different headers declare follow [Overlay entries](#overlay-entries). A visibility keyword before `ffi` belongs to the import and never to the declaration after it.

An import written inside a `module Name { }` block is part of the surface of its file and of that block. A `::` step on the block finds only re-exports written in the block itself, outside any named block nested in it; a re-export of the file is not a member of its blocks.

A re-export also carries the `extend` blocks of its target onward, whatever its form ([MemberLookup.md](MemberLookup.md#visibility)).

## Module pinning

A library is named by a declaration in its `module.k`, and not by its folder or by the command line; the two libraries that the compiler ships are the exception ([Registration](#registration)). This follows from one requirement: the module path of a file is a property of the file. A separate compilation of `lib/y.k` and a run that reaches `y.k` through an import must agree on what `y` is, or separately compiled objects do not link ([Interop.md](Interop.md)).

### The pin

A `module.k` whose first declaration is the bare `module a::b`, a module path ended by a newline or `;`, makes its directory the root of the library `a::b`. `geometry/module.k` that says `module geo` is imported as `geo`, and `geometry/inner/x.k` is `geo::inner::x`. A name may have several segments, as `kairo::std` has.

### Placement

The bare form is parsed in any file. Where it may stand is checked afterwards, and each violation is R064E:

- only a file named `module.k` may carry a pin; elsewhere the error points at the block form `module foo { ... }`;
- the pin must be the first declaration of the file;
- a file carries one pin.

### Finding a file's library

The library of a file is found by walking up from its directory to the nearest directory that is a named root or whose `module.k` pins a name, past the current directory and past any `-I` dir that holds the file, and never downward. That name prefixes the path. So `cd geometry/inner && kairo x.k`, `-I geometry/inner`, an absolute path to `x.k` and an importer above the library all give `geo::inner::x`. Only a file with no library above it takes its path relative to the deepest search dir that holds it. The path of a file is therefore fixed by its root: `~/foo/b.k` that writes `import a`, under a `~/foo/module.k` that pins `foo`, resolves to `~/foo/a.k`, which is `foo::a` from every importer.

### Registration

Libraries are registered from each search dir itself (an `-I` dir whose own `module.k` pins a name is that library) and from its immediate subdirectories, and no deeper. A pinned library is reachable by its name only: `-I libfoo` over `module foo` does not make `libfoo/x.k` importable as `x` as well as `foo::x`.

A pinned directory that is deeper than that, or above every root, is not registered and cannot be imported by name from outside it. Its own files resolve their imports against it, with the path as written and with its name as a leading segment, so `geometry/inner/x.k` that writes `import geo::shapes` or `import shapes` resolves however `x.k` was reached.

The names `builtin` and `kairo::std` are the only ones given outside a pin. Each must agree with the pin of its directory; a disagreement is R059E. An `-I` that names the directory of std or builtin is the same root, at the search position of the `-I`.

### Inputs are modules

A `.k` file on the command line, or one that a C++ input includes, takes the module path that an import of it would get. `lib/y.k` compiled from the current directory is `lib::y` whether it is compiled, imported or included. A path with `..` is folded as the filesystem resolves it, so a file named with `..` has the module path it has when named directly.

A TU has no module path when it is outside every search dir and every library, when its path under an unnamed dir starts with the name of a named root (`./builtin.k` would claim the path of the builtin library), or when it is a `module.k` at the top of an unnamed dir with no pin. Such a TU is named by its file stem.

`main` declared at file scope in any TU is the entry point of the program. One inside a `module foo { }` block is `foo::main`.
