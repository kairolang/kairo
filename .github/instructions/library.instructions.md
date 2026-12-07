---
applyTo: "Lib/**"
---

# The libraries

| Path | What it is | Rule |
| --- | --- | --- |
| `Lib/builtin` | types the compiler needs a handle to (string, vectors, slices, maps, sets, ranges, nullables, panics, generators) with their fields and constructors | maintainer-owned: a change needs a maintainer's agreement stated in the pull request |
| `Lib/rt` | the runtime (startup, crash handling, allocators) in C and C++ | maintainer-owned, as above |
| `Lib/std` | the standard library | `Lib/std/IDIOMS.md` and `Lib/std/CONTRACT.txt` |
| `Lib/libc`, `Lib/llvm-runtimes`, `Lib/third_party` | vendored sources and submodules | never edited in this repository |

`Lib/std/IDIOMS.md` and `Lib/std/CONTRACT.txt` are the rules for library code. Read the one that applies; a change that breaks them is a finding even when the code works. A rule in either changes only by editing that file in the same pull request as the code that needs the change.

## Contract (std)

- Builtin declares, std extends: std adds methods to builtin types through `extend`. std never redeclares, wraps or shadows a builtin type.
- std depends on builtin and on itself, and reaches the host only through an FFI module: a C header beside the Kairo file that needs it (`io.k` with `write.h`), imported with `ffi "c" import`. Only that module calls the header's functions. No C++ headers.
- No `inline "c++"` (it is not part of the language), no C++ or mangled names, no runtime symbols, no dependence on the layout of `T?`, on `[T; N]` being a record, or on evaluation order beyond what the language defines.
- One module per file. A directory with a `module.k` is a module, and `module.k` only re-exports (after an optional `module a::b` pin as its first declaration).
- Every exported declaration says `pub`; a pub signature is API, and changing it is a versioned change.
- Sugar is spelled as sugar: `[T]`, `[T;]`, `string`, never `Vector<T>`, `Slice<T>`, `builtin::string`.
- Identifiers never start with `__kairo_`.
- A `[T;]` field is a borrowed view: a type that keeps its data stores `[T]` or `[T; N]`. A container never stores a slice of something it does not own.
- Code that depends only on the size and alignment of `T` (growth, rehash, reallocation) lives in a non-generic core that the generic type wraps.
- Every pub declaration is tested: lit tests under `Tests/std/` (`<module>_<what>.k`) or `Tests/builtins/`, link-and-run, covering the documented behaviour, its edges (empty, one element, capacity boundary, negative, unicode, null) and every documented error. A pub function with no test is a finding.
- A feature the language reference lists as not implemented is not used in the default build.

## Idioms (all of Lib)

The full text is `Lib/std/IDIOMS.md`. A second way to say one of these things in a public API is a finding:

- Absence is `T?`. A pub signature never has a "value or error" type, a success flag (`-> bool` plus an out-parameter, a `(bool, T)` pair) or a sentinel meaning none (`-1`, `usize::MAX`, a null pointer in a non-nullable type).
- Failure is `panic` with a fixed set that every pub function names in its signature; the set is not left to inference in a pub API. Error payloads are 8 bytes or less and own no heap memory.
- A crash (a trap with a message) is allowed only for an operation so common that checking every call would bury the code, that a correct program almost never hits, and that has a checked `try_` form or a `T?` accessor beside it.
- Pairs of names: the plain name is the everyday form; `try_X` is the checked form of a plain form that crashes; a plain form that already returns `T?` or raises has no `try_` form.
- Index and key access: `v[i]` crashes on a bad index; `v.get(i)` returns `*const T?`; the unchecked form is spelled with `unsafe`.
- Plain data is a `struct`; a type that owns a resource is a move-only `class`, and a second owner comes only from an explicit call that can fail. Copies of owning types are written `.copy()`.
- Alternatives that carry data are ADT enums consumed with `match`. A set an outside source can extend is an `@open` enum.
- Shared behaviour is an interface conformed with `extend T impl I`; members added to an existing type go in `extend`, never in free functions that take the type first.
- A parameter that is read and written is `@inout`; one that is consumed is `@move`. No out-pointers.
- Cleanup is `op finally` and `finally` blocks; nothing requires the caller to remember a cleanup call.
- `*T` is never null; `*T?` is nullable; `unsafe *T` only where no safe form can say it. Access to contents is `c_ptr` and `c_ptr_mutable`, never a new `data()`. An accessor never allocates and never changes its object.
- Iteration is `op in` with loop binders; a named walk returns `yield T`. No public type has `next()`, and no pub function returns an iterator object.
- Containment is `fn op in (const self, const x: T) -> bool`, used as `x in s`. A new `contains` method is a finding.
- Allocation is written with `@create`, `@try_create`, `@destroy`, `@alloc`, `@free`, `@resize`.
- Anything known at build time is `eval` or `eval if`, never a runtime flag.
- A public path is at most `root::module::name`. A name sits at the top level of std only when it appears in ordinary application code, reads correctly alone, is a function or a core vocabulary type, and is listed in `std/module.k`.

Older code in `Lib/builtin` still has `data()` and `contains`, which these rules replace once the compiler supports the replacement (IDIOMS section 10). They are not findings in unchanged code; new code does not add more.

## Layers

`Lib/std/IDIOMS.md` defines three layers: `os` is the raw binding layer and returns what the OS returns; `sys` is the portable layer over `os` and imports no header; `std` reaches the host only through `sys`. In a tree that has `Lib/os` and `Lib/sys`, an `ffi` import outside `os` is a finding. In a tree without them, std reaches the host through the FFI modules described under Contract above, and an `ffi` import anywhere else in std is a finding.

## The runtime (`Lib/rt`)

C and C++ that runs inside every Kairo program, on every target. Besides the ownership rule, flag: code that assumes one OS without a preprocessor guard, async-signal-unsafe calls inside a signal or crash handler, allocation inside crash handling, and any change to an exported symbol's name or signature without the matching compiler change.
