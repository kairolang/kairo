# Imports

The `import` statement brings names from other modules and external libraries into the current scope. Imports are how you access code defined in other files and C/C++ headers.

See [Modules](README.md) for how files organize into module namespaces and how the module system resolves import paths.

## Import Forms

```kairo
import math                              // import a module
import math::Vector3                     // import a specific symbol
import math::{Vector3, Matrix4}          // import multiple symbols
import math::*                           // wildcard import (discouraged)
import math as m                         // aliased import
import math::Vector3 as Vec3             // aliased symbol
import math::{Vector3 as Vec3}           // per-item alias
import self::util                        // the file beside this one
import module::config                    // from this module's root
```

The first word after `import` says where the path is looked for: nothing (a library or search directory), `self::` (the importing file's directory) or `module::` (the importing file's [module root](#module-imports)). Every other part of an import combines with either anchor: `import self::json::{parse, Value}`, `import module::util as u`, `import self::shapes::*`.

## Resolution Semantics

Each import form looks in **exactly one place**:

| Form | Looks in |
|------|----------|
| `import Foo` | the libraries and search directories: every [named library](README.md#naming-a-library), the working directory, every `-I` directory, `std` and `builtin` |
| `import self::Foo` | the importing file's own directory |
| `import module::Foo` | the importing file's [module root](#module-imports): the nearest directory, at or above it, that holds a `module.k` |

In that one place, `Foo` is the file `Foo.k` or the [library entry](README.md#library-entry-files) `Foo/module.k`. If both exist there, the import is an error (R005E) naming the two; rename or remove one.

A plain import never looks beside the importing file. Because the working directory is a search directory, a project compiled from its top directory (`kairo main.k`) reaches its top-level files with plain imports (`import router`), but a file in a subdirectory reaches the file next to it only as `import self::helpers`. A path that starts with a [library's name](README.md#naming-a-library) (`import geo::shapes`) resolves inside that library, and a file inside a library also reaches the library's files by their path in it (`import shapes`, from anywhere in the library).

Since an anchored import never consults the search directories, adding a file to a library or an `-I` directory can never change what `import self::x` or `import module::x` means, and a file beside the importer can never change what a plain `import x` means. Two different files answering one plain import from two search directories are an error at the import (R017E); the compiler never picks one.

Where each form looks, and every way it can fail (R068E and R069E are covered below):

```mermaid
flowchart TD
    I["import Foo"] --> F{"How does the path start?"}
    F -- "plain" --> S["the libraries and<br>search directories"]
    F -- "self::" --> D["the importing file's own directory"]
    F -- "module::" --> R{"a module.k at or above the file?"}
    R -- "yes" --> MR["the nearest such directory,<br>the module root"]
    R -- "no" --> E69["error R069E"]
    S --> C{"Foo.k or Foo/module.k there?"}
    D --> C
    MR --> C
    C -- "exactly one" --> OK["resolved"]
    C -- "both" --> E05["error R005E"]
    S -.->|"two search directories answer"| E17["error R017E"]
    S -.->|"none answers, but Foo is<br>beside the importing file"| E68["resolves to that file,<br>error R068E with a<br>fix-it inserting self::"]
```

### Resolution with `::`

`import Foo::bar` resolves the longest leading part of the path that names a module, then looks up the rest inside it:

1. Resolve `Foo::bar` as a module (`Foo/bar.k` or `Foo/bar/module.k`); if there is none,
2. resolve `Foo` (`Foo.k` or `Foo/module.k`) and look for the symbol `bar` inside it.

The anchor applies to the whole path: `import self::Foo::bar` looks for `Foo/bar.k` beside the importing file, then for the symbol `bar` in the `Foo.k` beside it.

```kairo
// Given, beside this file:
//   math.k                 contains `fn add(...)`
//   vector/module.k        library entry

import self::math::add        // resolves math.k, finds symbol `add`
import self::vector           // resolves vector/module.k
```

### Sibling imports

```kairo
// app/main.k, with app/util.k and app/net/socket.k beside it
import self::util                 // app/util.k
import self::net::socket          // app/net/socket.k
import self::util::{trim, split}  // symbols from app/util.k
```

`self::` names the importing file's directory: the file `x.k` or the library `x/module.k` next to it, and anything below it. It is the form for files that belong together but are not a library of their own.

### Module imports

```kairo
// project/module.k is empty: project/ is a module
// project/net/http/client.k
import module::config             // project/config.k
import module::net::socket        // project/net/socket.k
```

`module::` starts at the importing file's **module root**: the nearest directory, at or above the file, that holds a `module.k`. It is the same directory that decides who shares `prot` declarations ([Visibility Scopes](README.md#visibility-scopes)), so a file reaches any file of its own module the same way from any depth. The `module.k` may be empty. A file with no `module.k` above it belongs to no module, and `import module::x` there is an error (R069E) that says so; add a `module.k`, or use `self::` for a file beside it.

### Migrating from sibling-first imports

Older compilers looked for a plain `import Foo` beside the importing file first. A plain import that no library or search directory answers, but that finds `Foo` beside the importing file, still resolves to that file, but reports an error (R068E) with a fix-it that inserts `self::`:

```
app/main.k:1:8: error [R068E]: 'util' is not in any library or search directory; it is the file beside this one, which a plain import does not reach: write 'self::util'
```

The fallback exists only so one stale line does not cascade into unresolved-name errors. When a library or search directory does hold `Foo`, the plain import resolves there and the file beside the importer is ignored.

### Not a form: `import module Foo`

`import module Foo` (with a space) is not a form of import: `Foo.k` and `Foo/module.k` in one place are an error, so nothing needs forcing. Writing it is an error (S089E) with a fix-it that deletes `module`; then choose the form for where `Foo` is (`import Foo`, `import self::Foo` or `import module::Foo`). Do not confuse it with `import module::Foo`, written with `::`, which anchors at the module root.

## Visibility on Imports

Imports default to **`priv`** (private). A private import brings names into the current file but does not re-export them to consumers of this module:

```kairo
priv import std::collections    // default, only visible in this file
pub import std::collections     // re-exported to consumers
prot import std::platform       // visible to sibling files in same library
```

An import makes a name reachable, not visible: a name the imported file declares `priv` (or leaves unmarked outside a module), or `prot` in another [module](README.md#visibility-scopes), is an error where it is used (R047E for a bare name from `import m::*`, SC242E for `m::name`), with a fix-it that makes the declaration `pub`.

The same holds for every step of the path: `import util::cache::f` is R047E at `cache` when `cache` is a `priv` module of util.k, even if `f` is `pub`.

An `ffi` import takes `pub` and `prot` like any other import. `pub ffi "c++" import "plat.hh"` in `a.k` re-exports the names the header declares through `a`: a file that writes `import a` calls `a::plat::f()`, and `import a::*` and `import a::plat::f` reach them too. `prot` re-exports them to the files of the module only; with neither, they are the file's own. With `as`, the alias is re-exported: `a::k::kos::f()`. One header re-exported by several modules is one set of declarations, so importing two of them is not ambiguous. A visibility keyword before `ffi` belongs to the import, never to the declaration after it.

```kairo
// os.k
pub ffi "c" import "unistd.h"
// main.k
import os
fn main() -> i32 { return os::getpid() as i32 }
```

### Re-export Pattern

Use `pub import` explicitly in library entry files to curate the public API: A re-export also carries the `extend` blocks of the file it names; a private import does not.A re-export also carries the `extend` blocks of the file it names; a private import does not. A `pub import` re-exports through the file and, when written inside a `module` block, through that block; a block does not re-export its file's imports.

A macro is imported by its `!` name: `import Foo::mac!`, or in a list `import Foo::{mac!, f}`. Without the `!` the name is a declaration, not the macro.

A file may be named like a primitive type (`f8.k`, `i32.k`): import it like any other. Since `i32::` names the type, a plain `import self::i32` must give the module another name with `as`, or import its contents with `::*`.

```kairo
// network/module.k
pub import self::tcp       // consumers of "network" can access tcp
pub import self::udp       // consumers of "network" can access udp
priv import self::dns      // implementation detail, not re-exported
```

Consumers see only the public surface:

```kairo
import network

network::tcp::connect("example.com", 80)   // ok
network::udp::send_packet(data)            // ok
// network::dns::lookup(...)               // compile error: not exported
```

### Why Private by Default

Default-private prevents transitive dependency leakage. If `network.k` imports an internal utility module, consumers of `network` don't accidentally see that utility in their namespace. Public re-export is an explicit, intentional choice by the module author.

## Selective Imports

Selective imports bring specific items from a module:

```kairo
import math::{Vector3, Matrix4, cross_product}
```

Each item can have its own alias:

```kairo
import math::{Vector3 as Vec3, Matrix4 as Mat4}
```

Items can reference nested paths relative to the base:

```kairo
import std::collections::{HashMap, list::LinkedList}
```

Here `HashMap` resolves as `std::collections::HashMap` and `LinkedList` resolves as `std::collections::list::LinkedList`.

A wildcard inside a selective list is valid but unusual:

```kairo
import math::{*, Vector3 as Vec3}  // bring everything, but alias Vector3
```

## Wildcard Imports

```kairo
import math::*
```

Brings all public symbols from `math` into the current scope. Use sparingly, it obscures where names come from. Two wildcard imports may bring the same name: that alone is no error, but a use of the name is ambiguous (R016E, with a note at each declaration). A named import beats a wildcard, so `import a::Vector3` beside `import b::*` means a's `Vector3`, and a declaration in your own file beats both. **Prefer selective imports.**

### Names the builtin library also defines

Every file sees the builtin library's public names (`string`, `Copyable`, `ParseError`, ...) as if it imported `builtin::*`. That import is consulted last: a name your own import brings, wildcard or named, shadows the builtin one, so declaring a type with a builtin name and importing it is never ambiguous. A written import beats a builtin name that is not a function set (a type, an interface or a value); functions with the same name still merge into one overload set.

```kairo
// errors.k
pub struct ParseError { pub var pos: i32 }

// main.k
import errors::*
fn f(e: ParseError) -> i32 { return e.pos }   // errors::ParseError
```

Two of your own imports that bring different declarations under one name are ambiguous (R016E): at the import when both are named imports, and only where the name is used when either comes from a wildcard. Functions with the same name from several imports form one overload set; a call is ambiguous only when two of them match equally well.

A declaration your file cannot see (another file's `priv`, another module's `prot`) is not a candidate: two of them do not collide, and beside a visible one the name means the visible one.

## Aliased Imports

```kairo
import math as m

m::Vector3(1.0, 2.0, 3.0)
```

The alias replaces the module name in the current scope. The original name (`math`) is **not** available, only `m`.

## FFI Header Imports

Each `ffi` import names one header; write one line per header. The language string and the import, declaration or block it applies to must be on the same line. A list (`import {"a.h", "b.h"}`) is an error. The language string is a plain string literal (`"c"`, `"c++"`) with no prefix. The header path is a plain or a raw string (`r"C:\sdk\gl.h"`); a format or byte string is an error (S064E).

C and C++ headers are imported via the [`ffi` keyword](../interop/calling.md#the-ffi-keyword):

```kairo
ffi "c++" import "graphics.hh"
ffi "c" import "legacy_api.h"
```

All declarations from the header are imported into the current namespace. Use `as` to namespace the import:

```kairo
ffi "c++" import "graphics.hh" as gfx

gfx::create_window(800, 600)
gfx::RenderContext()
```

Write `pub` or `prot` before `ffi` to re-export the header's names; see [Visibility on Imports](#visibility-on-imports).

### C++ `std` Namespace

If a C++ header defines names in the `std` namespace, those collide with Kairo's `std` module. The C++ standard library is accessible through `cxx::std`:

```kairo
import std                         // Kairo standard library
import cxx::std::vector            // C++ std::vector
import cxx::std::{cout, endl}      // C++ std output stream
import cxx::std::{pair as Pair, sqrt}  // several names, one renamed
import cxx::std::chrono            // a namespace: chrono::seconds(2)

std::io::println("Kairo")
cout << "C++" << endl
```

An `import cxx::...` names a declaration in a header this file imports and binds it under its last name or its `as` name, as a named import of a Kairo declaration does. Each `::` step looks in every header that opens the namespace. A path may name a namespace, a type, a function or a variable, but steps only through namespaces. `import cxx::std` without `as` is an error (bare `std` is Kairo's standard library), and so is `import cxx::std::*`. A `pub` or `prot` before `import cxx::...` re-exports the entity as a `pub ffi import` re-exports a header's names: `pub import cxx::std::vector` in `a.k` lets a file that writes `import a` name `a::vector`; `prot` limits it to the files of the module.

FFI imports of headers that define names in `std` are automatically redirected to `cxx::std`:

```kairo
ffi "c++" import "iostream"  // imported into cxx::std, not std
```

A name a header brings into a namespace with a using-declaration is a member of that namespace, as in C++. `<cmath>` puts the C library's `sqrt` in `std` with `using ::sqrt;`, so `cxx::std::sqrt(x)` finds it.

See [C/C++ Interop](../interop/README.md) for the full FFI model.

## FFI Linkage Declarations

The `ffi` keyword also applies foreign linkage to individual declarations or blocks:

```kairo
// Single declaration
ffi "c++" fn create_window(i32, i32) -> *Window

// Block of declarations
ffi "c++" {
    fn gl_init()
    fn gl_clear(u32)
    class Renderer {
        fn draw(self, *Mesh)
    }
}
```

Declarations inside an `ffi` block are parsed normally but stamped with C/C++ linkage. See [C/C++ Interop](../interop/calling.md#constraints-and-safety) for details on FFI constraints and capabilities.

## Full paths without an import

A path that starts with a library's name or `self::` reaches its module without an `import`: `std::io::println("hi")`, `self::util::trim(s)`. The longest leading part that names a module is the module, as for an import. Up to three uses of one module in a file are fine; the fourth is warning R079W, with a fix-it that adds the import and shortens the uses.

```kairo
fn main() -> i32 {
    std::io::println("no import needed")
    return 0
}
```

## Imports in a block

An `import` inside a function body or another block brings its names into that block, from the import to the block's closing `}`, nested blocks included; the rest of the file does not see them. Inside the block they shadow the file's declarations and imports of the same names. `eval if` branches and `module` blocks are not blocks in this sense. Since nothing outside can see it, `pub` or `prot` on an import inside a function or block is error R080E, with a fix-it that removes the visibility: such an import is seen only in its block, so nothing can re-export it.

```kairo
fn first() {
    import std::io::println
    println("in the block")
}

fn main() -> i32 {
    first()
    println("outside")    // error R020E: use of undeclared identifier 'println'
    return 0
}
```

## Import Cycles

Imports may form a cycle: `a` imports `b` while `b` imports `a`, a longer chain, or a file that imports itself. An import never needs to come "first", so the order of `import` lines and of files does not matter. Every module on a cycle sees the others' public declarations, so functions can call each other across it, a type can name a type from the other side, and a `pub import` re-exports through it:

```kairo
// node.k
import tree::*
pub struct Node { pub var owner: unsafe *Tree; pub var v: i32 }

// tree.k
pub import node::*
pub struct Tree { pub var root: unsafe *Node; pub var n: i32 }

// main.k
import tree::*          // Node arrives too, through tree's pub import
```

A cycle compiles with a warning, [R058W](../errors/diagnostics.md#r058w-import-cycle), on the import that closes it. The warning names the cycle and suggests moving the shared declarations into a third module. A file that imports itself gets the same warning, with a fix-it removing the import, since a file always sees its own declarations. `-fno-import-cycles` turns every cycle into the error R058E. See [Circular Dependencies](README.md#circular-dependencies).

Every import that lies on a cycle is on at least one reported cycle: an import no earlier report passes through gets a report of its own, at that import, along the shortest cycle through it.

Macros cross a cycle the same way declarations do: a macro that a file of the cycle defines, or re-exports with `pub import`, is known to every file of the cycle and to its importers, at any thread count.

## Import Reference

| Form | Resolves to | Notes |
|------|-------------|-------|
| `import Foo` | `Foo.k` or `Foo/module.k` in a library or search directory | Never beside the importer (R068E) |
| `import self::Foo` | `Foo.k` or `Foo/module.k` beside the importing file | |
| `import module::Foo` | `Foo.k` or `Foo/module.k` at the module root | R069E outside any module |
| `import Foo::bar` | Symbol `bar` in `Foo` | Same place as `import Foo` |
| `import Foo::{a, b}` | Symbols `a`, `b` in `Foo` | Per-item aliases supported |
| `import Foo::*` | All public symbols from `Foo` | Avoid; prefer selective imports |
| `import Foo::codec::*` | The public symbols of module block `codec` in `Foo` | Also with `{ }` |
| `import Foo as m` | `Foo`, aliased to `m` | Original name unavailable |
| `import module Foo` | not a form of import | S089E; fix-it deletes `module` |
| `ffi "c++" import "h.hh"` | C++ header | Optional `as` namespace |
| `ffi "c++" fn foo(...)` | Single decl with C++ linkage | |
| `ffi "c++" { ... }` | Block of decls with C++ linkage | |

Imports may form cycles; see [Import Cycles](#import-cycles).

## See also

- [Modules](README.md)
- [Circular Dependencies](README.md#circular-dependencies)
- [Library Entry Files](README.md#library-entry-files)
- [Module Visibility](README.md#module-visibility)
- [C & C++ Interoperability](../interop/README.md)
- [The `ffi` keyword](../interop/calling.md#the-ffi-keyword)
- [Namespace mapping](../interop/calling.md#namespace-mapping)
