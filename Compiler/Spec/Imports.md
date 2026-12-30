# Imports

Document identifier: KS-SYN-0003  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: IMPORT  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Subject and related pages

This page specifies how a name written in one file refers to a declaration in another file. It covers how an import path finds a file, how a library is named, and how import resolution builds the overlay.

An *overlay* is the table of imported names that name lookup reads for a file.

The compiler resolves the imports of C and C++ headers, the `ffi` imports, in the same step. KS-FFI-0001 specifies them. The language reference describes what an import means to a Kairo program.

## 3 Requirements

### 3.1 What each step does for imports

IMPORT-1 Each step of the compiler does for imports what table 1 lists in 3.1.

TABLE 1. What each step does for imports

| Step | What it does for imports |
|---|---|
| preprocessing | resolves the path of each Kairo import to a file |
| parsing | builds the tree of each file and the names of each scope |
| import resolution | folds the names that each imported file offers into the overlay |
| name resolution, type resolution, chain binding | read the overlay as any other scope |


The overlay is that of the importing file. KS-SYN-0004 1.0-w01 3.3.3 and KS-TYP-0005 1.0-w01 3.4 specify how the later steps read it.

IMPORT-2 Semantic analysis runs for each file in the order of the import graph (see KS-TLC-0009 1.0-w01 3.2).

IMPORT-3 The overlay of an imported file is complete, and its types are canonical, before an importer reads them.

### 3.2 Import forms

IMPORT-4 An import has one of the forms that table 2 lists in 3.2.

TABLE 2. Import forms

| Number | Form | Example | Binds in the overlay |
|---|---|---|---|
| 1 | plain | `import foo` | `foo`, to the module `foo` |
| 2 | aliased plain | `import foo as f` | `f`, to the module `foo` |
| 3 | symbol path | `import foo::MyClass` | `MyClass`, to the type `foo::MyClass` |
| 4 | aliased symbol | `import foo::add as my_add` | `my_add`, to the function set of `foo::add` |
| 5 | selective | `import foo::{A, b as c, x::Y}` | `A`, `c` and `Y`, each to its target |
| 6 | wildcard | `import foo::*` | the declarations of `foo` that an identifier names |
| 7 | anchored | `import self::foo`, `import module::foo` | as forms 1 to 6, from one directory (see 3.3) |
| 8 | ffi bare | `ffi "c++" import "h.hh"` | see KS-FFI-0001 |
| 9 | ffi aliased | `ffi "c++" import "h.hh" as my_h` | see KS-FFI-0001 |


IMPORT-5 The path of a selective or wildcard import can end at a module block of the file. The import takes the declarations of the block, from every opening of it in the file.

IMPORT-6 An import whose path ends at a module block does not bind the name of the block.

A mixed form, `import foo::{*, A as B}`, is form 5 with a wildcard item.

IMPORT-7 An anchor combines with every native form.

EXAMPLE: The forms `import self::json::{a, b}`, `import module::x as y` and `import self::j::*` are anchored.

IMPORT-8 The keyword `self` or `module` is not a segment of the path, so an anchored path binds the same name as a plain one.

IMPORT-9 A `pub` or `prot` on any form makes the import a re-export (see 3.6).

IMPORT-10 The spelling `import module foo`, with a space, is `S089E`, with a fix-it that deletes `module`. The line then parses as the plain `import foo`.

IMPORT-11 An `import self` or an `import module::` with no path after the `::` is `S046E`.

IMPORT-12 After import resolution the form has no effect: all seven native forms are entries of the overlay.

IMPORT-13 A macro import, `import foo::mac!`, belongs to the preprocessor and makes no entry (see KS-LEX-0001 1.0-w01 3.6.2).

### 3.3 Path resolution

#### 3.3.1 The step that resolves import paths

IMPORT-14 The compiler resolves import paths during preprocessing. Import resolution never reads the file system.

#### 3.3.2 Search dirs

IMPORT-15 The current directory and every directory of `-I dir` and `--macro-search-path dir` are search directories with no name.

IMPORT-16 The module path of a file under a search directory, and under no pinned library (see 3.7), is its path relative to that directory.

EXAMPLE: The file `./a.k` is `a`, and `inc/sub/b.k` under `-I inc` is `sub::b`.

IMPORT-17 The name of the search directory itself is never part of the path.

IMPORT-18 The flag `-I` is also a header search path for C and C++ inputs and for `ffi` headers.

IMPORT-19 The flags `--ffi-include` and `--cxx-include` are for headers only.

IMPORT-20 An `-I` argument that contains `=` and is not an existing directory is `U007E`.

IMPORT-21 A directory given twice is one search directory.

EXAMPLE: Each of these names one directory twice: `-I inc -I inc`, an `-I` that names the current directory, and a symlink beside its target.

The module path of a file, and so its identity, is a function of the set of search directories.

IMPORT-22 Every translation unit of one build shall be compiled with the same `-I` list.

`R018E` reports two files that claim one path within one run. It does not report two runs that disagree about one file.

IMPORT-23 A file reached in one run through a symlink and through its real path is one file and one module. The symlink can be to the file or to a directory on its path.

IMPORT-24 Diagnostics name such a file by the spelling through which it was first reached.

#### 3.3.3 One place per form

IMPORT-25 Each form looks in the one place that table 3 lists in 3.3.3.

TABLE 3. One place per form

| Form | Place |
|---|---|
| `import foo` | the search roots, in the order of 3.3.6 |
| `import self::foo` | the directory of the importing file |
| `import module::foo` | the module root of the importing file |


The search roots are the libraries, the unnamed search directories, std, builtin, os and sys.

The *module root* of a file is the nearest directory that contains the file, at any depth, and holds a `module.k`, pinned or not. It is the directory across which `prot` is shared (see 3.5.2).

IMPORT-26 A file with no such `module.k` has no module root. An `import module::foo` there is `R069E`, whose note `R069N` says what is missing.

The current directory is a search root, so a file in it reaches `./foo.k` as the plain `import foo`.

IMPORT-27 An anchored path is resolved in its one directory and never against the search roots.

For this reason no file added to a search root changes the meaning of an anchored path.

#### 3.3.4 Sibling files

IMPORT-28 A plain import that every root misses, for every prefix of its path, is tried again in the directory of the importing file.

IMPORT-29 A hit there resolves, and is `R068E` at the first path segment, with a fix-it that inserts `self::`.

IMPORT-30 An answer from a root always has precedence.

A plain import of a library is therefore never affected by a file of the same name beside the importer.

#### 3.3.5 Files and module.k

IMPORT-31 In its one place, a path segment `foo` is `foo.k` or `foo/module.k`.

IMPORT-32 The presence of both files is `R005E`, which names the two. The file `foo.k` answers, so that the import does not fail as well.

IMPORT-33 A `module.k` names its directory. At the top level of a root that directory is the root itself.

EXAMPLE: The `module.k` of the standard library is `kairo::std`, and not `kairo::std::module`.

IMPORT-34 A path that is the whole of what source writes for a library resolves to the `module.k` of that library.

The imports `import builtin` and `import std` resolve in this way.

IMPORT-35 A `module X { }` inside a file appends `X` to the path of the file.

IMPORT-36 The word of a primitive type is a path segment like any name.

EXAMPLE: The import `import self::f8::*` imports `f8.k`.

IMPORT-37 Such a word is `S046E` only where it is the bound name, with a fix-it that adds an alias.

EXAMPLE: The import `import self::i32` and an item `{u8}` without `as` are errors.

A path that starts with `i32` names the primitive type and never the module.

#### 3.3.6 Resolution order

IMPORT-38 For a plain import the compiler tries these places, in this order:

a. The root that holds the importing file, with the path as written.

b. The library that holds the importing file, when no search directory registered it, with the path as written.

c. The libraries whose written name is the start of the path, longest name first.

d. The remaining roots, with the path as written.


The written name of a library is what source writes for it, as table 5 lists in 3.3.8.1.

The directory of the importing file is not on the list. It is tried only as 3.3.4 specifies.

RATIONALE: Because the longest name is tried first, the name of one library can be a prefix of the name of another.

#### 3.3.7 Collisions

IMPORT-39 One module path that names two files is an error, and the compiler never takes the first.

IMPORT-40 The cases of such a collision are those that table 4 lists in 3.3.7.

TABLE 4. Collisions

| Case | Diagnostic |
|---|---|
| two libraries with one name | `R018E`, before anything is parsed |
| two unnamed search directories with different files for one import path | `R017E` at the import, which names both |
| a pinned directory, found upwards, that claims a name already taken | `R018E` |
| two inputs from two search directories with one module path | `R018E`, before either is compiled |


EXAMPLE: The files `./a.k` and `inc/a.k` under `-I inc` both answer `import a`. The command `kairo a.k inc/a.k -I inc` gives two inputs with one module path.

IMPORT-41 Once one unnamed directory answers, the compiler asks every other one, so the directory of the importer cannot hide a second file.

In the third case the name is that of a registered library or of another such directory.

IMPORT-42 Unnamed search directories never collide by name.

IMPORT-43 The error `R018E` names how each of the two roots was found, which is one of these:

a. The current directory.

b. A `-I` directory.

c. A library flag.

d. The toolchain tree.

#### 3.3.8 The std and builtin roots

##### 3.3.8.1 The roots, and a copy of std or builtin as the root

IMPORT-44 The compiler registers the roots that table 5 lists in 3.3.8.1.

TABLE 5. The roots, and a copy of std or builtin as the root

| Root | Name | What source writes | Flags |
|---|---|---|---|
| std | `kairo::std` | `std` | `--std-dir`, `--no-stdlib` |
| builtin | `builtin` | `builtin` | `--builtins-dir`, `--no-builtins` |
| os | `kairo::os` | `os` | `--os-dir`, `--no-oslib` |
| sys | `kairo::sys` | `sys` | `--sys-dir`, `--no-syslib` |
| every other library | the name that its `module.k` pins | the same name | none |


The directories of std, builtin, os and sys are installed with the toolchain. Every other library has its own directory.

IMPORT-45 The flags `--std-dir`, `--builtins-dir`, `--os-dir` and `--sys-dir` name another directory for their root.

IMPORT-46 The flags `--no-stdlib`, `--no-oslib` and `--no-syslib` leave their root out. The flag `--no-builtins` leaves the builtin root out of the build.

IMPORT-47 With no flag for the library, an input inside a copy of std or builtin makes that copy the root. It replaces the installed one.

KS-TLC-0002 specifies the flags of the library roots.

IMPORT-48 The sibling directory that pins the other of the two libraries becomes a root as well.

IMPORT-49 Inputs that lie in two different copies of one library are `R018E`.

The name is the identity of the root: `io.k` of the standard library is `kairo::std::io`. The spelling serves only for the match with an import path.

##### 3.3.8.2 No std prelude

IMPORT-50 The standard library has no prelude.

EXAMPLE: The import `import std::io` binds `io`, and `import std` binds `std`.

IMPORT-51 A bare `std` in a file with neither import is an ordinary unresolved name.

The C++ `std` is reached as `cxx::std` (see KS-FFI-0001).

##### 3.3.8.3 The builtin prelude

IMPORT-52 The builtin library is the prelude: by default every translation unit outside it imports it as a wildcard import (see KS-SYN-0004 1.0-w01 3.4.5).

KS-LEX-0001 1.0-w01 3.5.2 lists the flags that change this.

IMPORT-53 Each `pub import` of the `module.k` of the builtin library re-exports in the ordinary way.

### 3.4 Import resolution

#### 3.4.1 The overlay of the importing TU

IMPORT-54 For each import, the names that the source file offers are folded into the overlay of the importing translation unit.

Nothing is copied: an entry refers to the declaration in its own file.

IMPORT-55 After import resolution, unqualified lookup is these steps, in this order:

a. The enclosing declaration scopes.

b. The overlay.

c. A miss.


Later steps only read other translation units (see KS-TLC-0009 1.0-w01 3.4).

#### 3.4.2 Import cycles

IMPORT-56 An import cycle is legal.

IMPORT-57 The files of a cycle are resolved as one group, and the re-exports of the group are folded again until nothing changes.

KS-TLC-0009 1.0-w01 3.2 specifies the group. The preprocessor reports a cycle (see KS-LEX-0001 1.0-w01 3.5.2).

#### 3.4.3 Symbol paths

This clause applies to forms 3 and 4 of table 2, and to an item of form 5 with more than one segment.

IMPORT-58 The compiler looks up the segments after the file one by one. It finds the first in the names of the file, and each later one in the declaration that the previous one named.

IMPORT-59 The last segment is bound under the alias, or under its own name.

IMPORT-60 A missing segment, in the middle or at the end, is `R015E`.

IMPORT-61 A middle segment that names no scope, such as a function, is `R015E`.

IMPORT-62 A type alias as a middle segment is `R015E`, "cannot import through a type alias".

RATIONALE: Type resolution expands aliases, and it runs after import resolution.

IMPORT-63 A module that a symbol path names is bound as a module and not as a type.

EXAMPLE: The import `import u1::util` beside `import u2::util` has the effect of two plain imports of one name (see 3.5.3).

#### 3.4.4 Names of the builtin library

IMPORT-64 Lookup consults the prelude last. A name that an import of the program brings, by wildcard or by name, shadows the name of the builtin library.

For this reason a new public name in the builtin library never breaks a program that declares its own.

IMPORT-65 This precedence holds for a module, a type, an interface, a value and any private declaration of the builtin library.

IMPORT-66 Function sets merge into one overload set, as those of two imports do.

IMPORT-67 A name of the builtin library that is the only target of its key is kept. A private one is then `R047E`, "declared private", at its use, and not an unknown name.

IMPORT-68 A declaration in the file itself shadows every import.

#### 3.4.5 Paths without an import

IMPORT-69 The dependency scan records each path whose first name is `self` or a registered library root, and resolves it by the import rule.

IMPORT-70 The module of such a path joins the build with an edge from the file, and the file gets an import that binds no name.

IMPORT-71 A first name that no lookup finds is bound to that module, if the written path starts with the path of the module.

IMPORT-72 The rest of the path is then resolved as members of that module.

IMPORT-73 The compiler does not add an edge that closes a cycle.

IMPORT-74 `R079W` reports the fourth use of one module in each file.

#### 3.4.6 Imports in a block

This clause applies to an import inside a block, other than these blocks:

a. A module block.

b. An `eval if` branch.

c. An `ffi` or `eval` group.

IMPORT-75 Such an import is folded into an overlay of its own, for the uses between the import and the closing brace of the block.

IMPORT-76 Lookup consults that overlay before the enclosing scopes and before the overlay of the file.

IMPORT-77 The innermost such import answers first.

IMPORT-78 Such an import re-exports nothing. A `pub` or `prot` before it is `R080E`, with a fix-it that removes it, and the import still binds in its block.

#### 3.4.7 Imports in an untaken eval if branch

This clause applies to an `eval if` branch that the preprocessor decides false. The condition is then a literal, or a `defined!` that the target answers in a file with no `ffi` import.

IMPORT-79 An import in such a branch that names only a module, its alias or all of it is resolved only, so the module shall exist.

IMPORT-80 Such an import binds nothing, and its module joins the build only through a live import.

IMPORT-81 An import that lists names in such a branch is resolved, and its names are checked against the module as those of any import.

IMPORT-82 An import that lists names in such a branch binds nothing, and its module joins the build for that check.

IMPORT-83 In an `eval if` written `@unchecked`, an import in such a branch has these rules:

a. It is not resolved and not checked.

b. It binds nothing and adds no edge.

c. Its module joins the build only through a live import, or through a Kairo macro that makes the branch live.

### 3.5 Overlays and visibility

#### 3.5.1 Overlay entries

IMPORT-84 An entry of the overlay holds the targets that were folded under one name. Table 6 lists in 3.5.1 what lookup gets for each target.

TABLE 6. Overlay entries

| Target | What lookup gets |
|---|---|
| a type | its declaration |
| a module, or the module of a header under an `ffi` alias | its declaration |
| a function set | the set, united with the other function sets of the name |


The name of a module denotes a scope, and it is an answer. The union of function sets gives overloads across imports.

IMPORT-85 Two distinct entities under one name that are not functions are ambiguous.

A *named import* is a symbol path or an item of a selective import.

IMPORT-86 When both entities arrive through named imports, the import is `R016E`, with one note `R016N` for each candidate.

IMPORT-171 Two named imports that bring different macros under one name are `R016E` at the second import, with a note at the first.

IMPORT-87 When every candidate arrives through a wildcard import or from a header, the imports are well-formed. Each use of the name is `R016E` with the same notes.

IMPORT-88 A target that a named import folds has precedence over a target of another entity that a wildcard folds, whatever the order of the imports.

IMPORT-89 A target that the importing file cannot name is no candidate. Such a target is a private declaration of another file, or a protected one of another module.


IMPORT-90 A target of IMPORT-89 yields to a target of another entity. It is kept only when it is the only target of the name, so its use is `R047E`.

IMPORT-91 Two targets of IMPORT-89 never collide.

IMPORT-92 A declaration in the file shadows every import, so the compiler never reports a collision that it shadows.

IMPORT-93 Modules are not entities for this check, and one entity that arrives twice counts once.

EXAMPLE: The import `import foo::MyClass` beside `import foo::*` brings one entity twice.

IMPORT-94 The error is contained: every use of the name is marked where it is looked up, so the signatures of the translation unit still resolve.

IMPORT-172 The form `::*` requires a module. After any other name, such as a type, it is an error. The form `Type::{a, b}` imports members of the type.

IMPORT-95 A collision among entities of headers only is reported at the use (see KS-FFI-0001).

#### 3.5.2 Visibility

IMPORT-96 A declaration that is folded into an overlay keeps its own visibility.

IMPORT-97 A declaration with no written visibility has the default of its file: `priv`, or `prot` when the file has a module root. In the builtin, os, sys and standard libraries the default is `pub`.

IMPORT-98 A name reached through the overlay with no visible target is `R047E`.

IMPORT-99 A private target is never visible, and a protected one is visible only from a file of the same module.

IMPORT-100 The report of `R047E` has these parts:

a. The reason.

b. A note at the declaration.

c. An offer of `pub`.

d. `SC272W`, when a `prot` failed because there is no `module.k`.


IMPORT-101 Each step of an import path shall be visible from the importing file under the same rule.

EXAMPLE: Such a step is the `cache` of `import a::cache::f`, and the block of `import a::cache::*` or `import a::cache::{f}`.

IMPORT-102 Otherwise the import is `R047E` at the step, and nothing is imported through it.

IMPORT-103 A `pub` member does not make its scope visible.

KS-TLC-0013 1.0-w01 3.1.24 specifies the same rule for a declaration reached through a module, as in `geo::area`, or named as a type.

The module of a file is the directory tree under its module root (see 3.3.3).

#### 3.5.3 Reopened namespaces

IMPORT-104 A name whose candidates are all modules is one module with more than one scope.

IMPORT-105 A `::` step on such a name searches all the scopes and unites what it finds. A true ambiguity among the results is still reported.

IMPORT-106 The same holds in a type position.

EXAMPLE: The type `cxx::std::vector<i32>` finds `vector` in whichever opening of the C++ `std` declares it.

IMPORT-107 Within one translation unit, a `module Util { }` written twice is one entity with two scopes (see KS-SYN-0004 1.0-w01 3.3.2).

IMPORT-108 A type declared in two such blocks is judged as one name.

IMPORT-109 Unqualified lookup that misses in one such block tries every other block, with no rule of declaration order between them.

IMPORT-110 Two files that each write `module Util` form two separate modules of that name.

IMPORT-111 A C++ namespace is one module across headers, however many headers reopen it.

Each header keeps its own names. Argument-dependent lookup searches all of them (see KS-TYP-0008 1.0-w01 3.1.7).

### 3.6 Re-exports

A `pub` or `prot` import is part of the surface of its file.

IMPORT-112 An importer reaches a re-exported name in one of the ways that table 7 lists in 3.6.

TABLE 7. Re-exports

| The importer writes | What it gets |
|---|---|
| `import foo::*` | also the re-exported targets of `foo` |
| `import foo::{...}` | no re-export that it does not name |
| `import foo`, then `foo::name` | a re-exported `name`, when `foo` itself does not declare it |


Each target that `import foo::*` brings keeps its own kind and visibility. The form `foo::name` stands in an expression or in a type.

IMPORT-113 An import *re-exports to* an importer in each of these cases:

a. The import is `pub`.

b. The import is `prot`, and the importer is a file of the module of the source.


IMPORT-114 A wildcard import accepts a target only when the import that brought it into the source file re-exports to the importer.

IMPORT-115 A re-export that an importer folds is part of its surface only if its own import is `pub` or `prot`.

IMPORT-116 A form re-exports what it bound. The import `pub import bar` re-exports the name `bar`, and `pub import bar::*` re-exports the contents of `bar`.


EXAMPLE: After `pub import bar` in `foo`, an importer of `foo` writes `foo::bar::f()`. After `pub import bar::*`, the importer writes `foo::f()`.

IMPORT-117 An `ffi` import re-exports in the same way.

IMPORT-118 The import `pub ffi "c++" import "h.hh"` re-exports the names that it binds in its own file.

These names are every top-level name of the header and of the headers that it includes.

EXAMPLE: An importer of `foo` writes `foo::kos::f()`, or reaches the names with `import foo::*` and `import foo::kos::f`.

IMPORT-119 With `prot`, an `ffi` import re-exports the names to the files of the module of the source.

IMPORT-120 The import `pub ffi "c++" import "h.hh" as h` re-exports `h`.

IMPORT-121 The `cxx` name that the `ffi` imports of a file bind is never re-exported. The name `cxx::std` is there only in a file that imports a C++ header (see KS-FFI-0001).

IMPORT-122 A `pub` or `prot` `import cxx::...` re-exports the entity that it binds in the same way, with the same limit for `prot`.

IMPORT-123 A declaration of one header that is reached through two re-exporting files is one entity.

IMPORT-124 The rules of 3.5.1 apply to names that two different headers declare.

IMPORT-125 A visibility keyword before `ffi` belongs to the import and never to the declaration after it.

IMPORT-126 An import inside a `module Name { }` block is part of the surface of its file and of that block.

IMPORT-127 A `::` step on a block finds only the re-exports written in the block itself, outside any named block nested in it.

IMPORT-128 A re-export of the file is not a member of the blocks of the file.

IMPORT-129 A re-export also carries the `extend` blocks of its target onward, whatever its form (see KS-TYP-0008 1.0-w01 3.2.6).

### 3.7 Module pinning

#### 3.7.1 The name of a library

IMPORT-130 A declaration in the `module.k` of a library names the library. Its folder and the command line do not.

The libraries that the compiler ships are the exception (see 3.7.6).

RATIONALE: The module path of a file is a property of the file. Separately compiled objects link only when a compilation of `lib/y.k` and a run that imports it agree on what `y` is (see KS-FFI-0001).

#### 3.7.2 The pin

IMPORT-131 A `module.k` whose first declaration is the bare `module a::b` makes its directory the root of the library `a::b`.

This declaration is the *pin* of the library. The bare form is a module path that a newline or `;` ends.

EXAMPLE: A `geometry/module.k` that says `module geo` is imported as `geo`, and `geometry/inner/x.k` is `geo::inner::x`.

IMPORT-132 The name of a library can have more than one segment, as `kairo::std` has.

#### 3.7.3 Placement

IMPORT-133 The bare form is parsed in any file. The compiler checks its place afterwards, and each violation of the rules in this clause is `R064E`.

IMPORT-134 A pin shall be the first declaration of the file.

IMPORT-135 A file shall carry one pin.

IMPORT-136 In a library, the pin of a file that is not `module.k` shall start with the name of the library.

#### 3.7.4 Files that pin their own path

IMPORT-137 In a file that is not `module.k`, a pin gives the module path of that file alone, with no segment for the file name.

EXAMPLE: A `vec/dot.k` that says `module math::vec` is `math::vec`.

IMPORT-138 More than one file can pin one path. Such files are one module, and `import math::vec` loads all of them.

IMPORT-139 The compiler looks for these files at every depth of each of these places:

a. A search directory.

b. A library.


IMPORT-167 The search of such a place passes over each of these inside it:

a. A link to a directory.

b. A directory that holds a `.git`.


IMPORT-168 The search passes over each name that starts with a dot.

IMPORT-140 A file has one module path, so a pinned file is imported by the path that it pins and not by its place.

IMPORT-169 A path that leads to a pinned file only by its place is `R001E`.

EXAMPLE: When `vec/dot.k` pins `math::vec`, `import vec::dot` is `R001E`, and the message names `math::vec`.

IMPORT-141 Each of these is `R018E`:

a. One file has a path by its place, and another file pins that path.

b. Two files that pin one path have the same file name.


RATIONALE: Two such files of one name write one C++ header.

IMPORT-142 One path that is pinned in two search directories, neither of which holds the other, is `R017E`.

IMPORT-170 Search directories of which one holds the other have one answer for a pinned path, that of the outermost.

IMPORT-143 Functions of one name in two files of a module are overloads when their parameters differ.

IMPORT-144 Any other name that two of the files define is `R029E` at the import.

#### 3.7.5 Finding a file's library

IMPORT-145 The library of a file is the nearest directory, upwards from the directory of the file, that is one of these:

a. A named root.

b. A directory whose `module.k` pins a name.


IMPORT-146 The search goes past the current directory and past any `-I` directory that holds the file, and never downwards.

IMPORT-147 The name of that library prefixes the path of the file.

EXAMPLE: The commands `cd geometry/inner && kairo x.k` and `-I geometry/inner`, an absolute path to `x.k` and an importer in a directory that contains the library all give `geo::inner::x`.

IMPORT-148 Only a file that is in no library takes its path relative to the deepest search directory that holds it.

The path of a file is therefore fixed by its root.

EXAMPLE: A `~/foo/module.k` pins `foo`, and `~/foo/b.k` writes `import a`. The import resolves to `~/foo/a.k`, which is `foo::a` from every importer.

#### 3.7.6 Registration

IMPORT-149 The compiler registers libraries from these places, and from no deeper one:

a. Each search directory itself, when its own `module.k` pins a name.

b. The immediate subdirectories of each search directory.


IMPORT-150 A pinned library is reachable by its name only.

EXAMPLE: With `-I libfoo` over `module foo`, the file `libfoo/x.k` is `foo::x` and is not importable as `x`.

IMPORT-151 A pinned directory that is deeper, or that lies upwards of every root, is not registered. Its name cannot be imported from outside it.

IMPORT-152 The files of such a directory resolve their imports against it, with the path as written and with its name as a leading segment.

EXAMPLE: The file `geometry/inner/x.k` that writes `import geo::shapes` or `import shapes` resolves however `x.k` was reached.

IMPORT-153 The names of the shipped roots that table 5 lists in 3.3.8.1 are the only ones given outside a pin.

IMPORT-154 Each of these names shall agree with the pin of its directory. A disagreement is `R059E`.

IMPORT-155 An `-I` that names the directory of std or builtin is the same root, at the search position of the `-I`.

#### 3.7.7 Inputs are modules

IMPORT-156 A `.k` file on the command line, or one that a C++ input includes, takes the module path that an import of it gets.

EXAMPLE: The file `lib/y.k`, compiled from the current directory, is `lib::y` whether it is compiled, imported or included.

IMPORT-157 A path with `..` is folded as the file system resolves it, so such a file has the module path of its direct name.

IMPORT-158 A translation unit has no module path in each of these cases:

a. It is outside every search directory and every library.

b. Its path under an unnamed directory starts with the name of a named root.

c. It is a `module.k` with no pin at the top of an unnamed directory.


EXAMPLE: The file `./builtin.k` would otherwise claim the path of the builtin library.

IMPORT-159 Such a translation unit is named by its file stem.

#### 3.7.8 Function main

IMPORT-160 A `main` declared at the top level of a file is an ordinary function of its module: `foo::main` for a file in module `foo`.

IMPORT-161 An importer calls `main` like any other function when it is `pub`.

IMPORT-162 The entry of the program is the global `main` of C++, which only a file that the command line names defines.

Such a file can be a script, or a file that a C++ input includes.

IMPORT-163 The global `main` calls the `main` of that file with the arguments that this function takes. It returns the status of the function, or 0 for a `main` with no result.

IMPORT-164 A `main` in a file that only an import reaches defines no entry.

IMPORT-165 Two files that each define the entry, linked into one program, are two definitions of the global `main`.

IMPORT-166 A `main` inside a `module foo { }` block is `foo::main`.
