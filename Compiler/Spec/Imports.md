# Imports

How a name written in one file comes to refer to a declaration in another: how an import path finds a file, how a library is named, and how import resolution builds the overlay that name lookup reads. Imports of C and C++ headers (`ffi` imports) are resolved in the same step and are specified in [Interop.md](Interop.md). What an import means to a Kairo programmer is in the language reference (imports, modules).

## Model

| Step | What it does for imports |
|---|---|
| preprocessing | resolves the path of each Kairo import to a file |
| parsing | builds the tree of each file and the table of names that each scope declares |
| import resolution | folds the names that each imported file offers into the overlay of the importing file |
| name resolution, type resolution, chain binding | read the overlay as any other scope ([NameResolution.md](NameResolution.md#binding), [TypeResolution.md](TypeResolution.md#chain-binding)) |

## Path resolution

Import paths are resolved during preprocessing. Import resolution never reads the filesystem.

### Search dirs

The current directory and every `-I dir` (and `--macro-search-path dir`) are search dirs with no name. A file under one, and under no [pinned library](#module-pinning), has its path relative to that dir as its module path: `./a.k` is `a`, and `inc/sub/b.k` under `-I inc` is `sub::b`. The name of the folder itself is never part of the path.

A directory given twice (`-I inc -I inc`, an `-I` that names the current directory, a symlink and its target) is one search dir.

### Files and `module.k`

In its one place, a path segment `foo` is `foo.k` or `foo/module.k`. Both being present is R005E, which names the two; the file answers, so that the import does not fail as well. A `module.k` names its directory, and at the top level of a root that directory is the root itself: the `module.k` of the standard library is `kairo::std`, not `kairo::std::module`. A path that is the whole of what source writes for a library resolves to the `module.k` of that library, which is how `import builtin` and `import std` resolve. `module X { }` inside a file appends `X` to the path of the file.

### Resolution order

For a plain import the places are tried in this order:

1. the root that holds the importing file, with the path as written;
2. the library that holds the importing file, when no search dir registered it, with the path as written;
3. the libraries for which the leading segments of the path are what source writes for the library (its name, or `std` for the standard library), longest first;
4. the remaining roots, with the path as written.

### Collisions

One module path that names two files is an error, never a first-wins choice:

| Case | Diagnostic |
|---|---|
| two libraries with one name | R018E, before anything is parsed |
| two unnamed search dirs that answer one import path with different files (`./a.k` and `inc/a.k` under `-I inc`) | R017E at the import, which names both. Once one unnamed dir answers, every other is asked, so the importer's own dir cannot hide a twin. |
| a pinned directory, found by walking up, that claims the name of a registered library or of another such directory | R018E |
| two inputs from two search dirs with one module path (`kairo a.k inc/a.k -I inc`) | R018E, before either is compiled |

Unnamed search dirs never collide by name.

