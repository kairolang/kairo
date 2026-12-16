# Using Kairo in C++

## Exposing Kairo to C++

Use the **`kcc`** driver, which makes `#include "file.k"` work transparently in C++ translation units.

`#include "file.k"` works only in a C++ source file compiled by `kcc`. A header that Kairo itself imports with `ffi import` (or any header it includes) cannot include a `.k` file: the include is skipped with error R070 and the rest of the header is still imported, so the header must declare what it needs itself.

```kairo
// my_code.k
import std::io

pub fn my_kairo_function(x: i32) {
    io::println(f"Hello from Kairo! x = {x}")
}

pub class MyKairoClass {
    pub var name: string

    pub fn MyKairoClass(self, name: string) {
        self.name = name
    }

    pub fn get_name(self) -> string {
        return self.name
    }
}
```

```cpp
// main.cpp
#include "my_code.k"
#include <iostream>

int main() {
    // A Kairo string is ::builtin::string::string; it is built from
    // `const unsigned char*`, not from a C++ string literal directly.
    ::builtin::string::string name((const unsigned char*)"C++");
    my_code::MyKairoClass obj(name);
    std::cout << "name = " << obj.get_name().c_str() << std::endl;
    my_code::my_kairo_function(42);
    return 0;
}
```

```sh
kcc main.cpp -o main
./main
```

```
name = C++
Hello from Kairo! x = 42
```

`my_code.k` is not on the command line: `kcc` finds it in `main.cpp`, builds it and links it. Its declarations are in its [module namespace](../modules/README.md#module-paths-are-c-namespaces), `my_code`, as they are for a Kairo importer. That namespace is the file's path under the [search directory](../modules/README.md#search-directories-and-library-names) that holds it, the same as for a file named on the command line: run from the project root, a `src/my_code.k` would be `src::my_code`, unless `-I src` makes `src` a search directory of its own.

### When a module's name is taken in C++

The first part of a module's namespace sits at C++ global scope. When that name is already something else there, Kairo renames the namespace by one fixed rule: it appends `_`, and keeps appending while the name is still taken. Your Kairo code is unaffected (it still says `main::x` or `import malloc`); only the C++ spelling changes.

A name is taken when it is:

- a program entry point: `main`, `wmain`, `WinMain`, `wWinMain`, `DllMain` or `_start`;
- declared at global scope, as anything but a namespace, by a C or C++ header the build includes (`malloc`, `free` and `exit` come from `<stdlib.h>`, which the runtime always includes);
- another module's own top-level name in the same build.

| Kairo module | C++ namespace |
|---|---|
| `main.k` | `main_` |
| `main/x.k` (`main::x`) | `main_::x` |
| `malloc.k` | `malloc_` |
| `exit.k` | `exit_` |
| `abort.k`, when a header also declares `::abort_` | `abort__` |
| `printf.k`, when no included header declares `::printf` | `printf` |

A C++ file calls such a module through the renamed namespace:

```cpp
#include "malloc.k"
#include <cstdlib>

int main() {
    void* p = ::malloc(16);           // the C function
    int r = malloc_::helper();        // Kairo's malloc.k
    ::free(p);
    return r;
}
```

The decision is made once per run of `kcc` or `kairo`, from the headers that run includes, so the objects of one run agree. A module whose name a C or C++ header may also declare must be compiled in one run together with the files that import it, or be given another file name. A module name that only *your* C++ file's headers declare (and no header of the Kairo build) is not renamed; pick another file name for it. Link errors name the C++ symbol (`malloc_::helper()`); Kairo's own diagnostics name the module as you wrote it.

```sh
# sqrt.k is a module `sqrt`; app.k imports it and includes math.h
kcc -c sqrt.k -o sqrt.o
kcc -c app.k -o app.o
kcc app.o sqrt.o -o app    # L002E: undefined symbol sqrt_::root(double)
kcc app.k sqrt.k -o app    # one run: links
```

### What crosses an include

An included `.k` gives C++ the same interface a Kairo importer sees:

- Its `pub` declarations, and its `prot` ones when the C++ file is in the same [module](../modules/README.md#visibility-scopes) (under the same nearest `module.k`). A `priv` or `internal` top-level declaration is left out, and so is a `prot` one for a C++ file outside the module, unless a visible `inline` or generic body names it (that body is compiled by the C++ code, so it must see what it calls). C++ has no way to keep a declaration from the rest of its translation unit, so that is the only one that crosses. An unmarked declaration counts as what its default makes it: `priv`, or `prot` under a `module.k`.
- Every class member at its own visibility: a `priv` member is `private:`, a `prot` one `protected:` (`public:` when the class's file is in a module, since C++ cannot say "this module"; such a member is then reachable from any C++ file that sees the class), a `pub` one `public:`. An unmarked member that is `priv` by default is `private:` too, except an operator, which stays public so C++ templates that test for it (`a == b`, the panic helpers' `op panic`) see what Kairo sees. Kairo's `priv` reaches every function of the class's file, which C++ says by making the class befriend that file's functions and types, so the module's own `inline` and generic functions still work when the C++ code compiles them. The C++ code itself cannot read a `priv` field or call a `priv` method. Some members are public in C++ whatever their Kairo visibility: copy and move constructors and destructors (so C++ containers can hold the type), and the fields of a struct, of a union, and of a class with no constructor (these are plain aggregates, built with designated initializers, and a struct keeps the C layout and calling convention). Every base is a public base; a `derives priv` (or `prot`) base's members are private (protected) through the derived class, through using-declarations.
- The bodies of templates and `inline` functions; every other body stays in the `.k`'s object.
- Its types' dependencies, from other modules and from the builtin library, declared once per translation unit however many `.k` files include them.

How `kcc` processes `#include "file.k"`, separate compilation, and the manual workflow without `kcc` are covered in [kairo, kcc & Cross-compilation](toolchain.md#how-kcc-works).

---

## Using Kairo from C++

### Headers

Every module can emit a C++ header, the files given on the command line included; only a file outside every search directory and every library has none. `--emit-headers <dir>` writes one per module at a path mirroring the [module path](../modules/README.md#module-paths-are-c-namespaces): `geo::vec` becomes `<dir>/geo/vec.hh`. A C++ file includes it the way Kairo would import it:

```cpp
#include "geo/vec.hh"      // Kairo: import geo::vec
```

A header contains the module's [`pub` declarations](../modules/README.md#visibility-on-top-level-declarations) in their canonical namespaces (a header has no including file to check, so it never carries `prot` ones), declarations only: class layouts, function signatures, enum definitions. Function bodies are in the module's object file; you compile the module with Kairo and link the result. A header `#include`s the headers of modules its layouts depend on and forward-declares everything else, so including one module does not drag in the tree.

The members of a record are declared in the order the compiler stores them, which for most records is the order that leaves the least padding, not the written one (a record that is `ffi "c"`, `@packed`, `@align`, `@pack(N)`, `@layout(declared)` or has a `@bitfield` field keeps its written order). Use members by name: a positional brace-init from C++ follows the stored order.

A module that defines nothing (only comments, or only [`pub import` re-exports](../modules/imports.md#re-export-pattern)) produces no object file and no header. C++ code that would include the header of a re-export-only module includes the headers of the modules it re-exports instead.

### What a Kairo declaration looks like in C++

| Kairo | C++ |
|---|---|
| `pub struct Vec2 { ... }` in `geo/vec.k` | `geo::vec::Vec2` |
| `pub fn dot(a: Vec2, b: Vec2) -> f64` | `double geo::vec::dot(Vec2, Vec2)` |
| `pub class <T> Box { ... }` | `template <class T> class geo::vec::Box` |
| `enum Dir derives u8 { N, S }` | `enum class Dir : std::uint8_t { N, S }` |
| `fn m(self)` inside a class | member function |
| `fn m(self)` inside `extend Vec2 { }` | static function `m(Vec2* self)` of the companion struct `geo::vec::__kairo_ext_Vec2` |
| `x: i32`, `x: f64`, `x: usize` | `std::int32_t`, `double`, `std::size_t` |
| `p: *T` | `T*` |
| `x: T?` | `::builtin::Null<T>` (see [Nullables Across the Boundary](#nullables-across-the-boundary)) |
| `[i32; 2]` as a template argument or pointee (`Box<[i32; 2]>`, `*[i32; 2]`) | `::__kairo_arr<std::int32_t, 2>`: a record that holds `std::int32_t v[2]`, has the array's size, alignment and layout, converts implicitly from `std::int32_t[2]`, binds to `const std::int32_t (&)[2]`, decays to `std::int32_t*` and indexes. A top-level local, field or parameter is a raw `std::int32_t[2]`; an imported C++ template's argument stays the raw array |
| `null` | `::builtin::null` |
| `@inout x: T`, `@move x: T` | `T&`, `T&&` |
| `type Name = T` inside a class | `using Name = T;` member, under the same access level |
| `@no_unwind fn f()` | `void f() noexcept` |
| `f: fn(i32) -> i32` | `::__kairo_fn<std::int32_t(std::int32_t)>`, a function or closure value |
| `f: unsafe fn(i32) -> i32` | `std::int32_t (*)(std::int32_t)`, a plain function pointer |
| `ffi "c" fn apply(f: fn(i32) -> i32, x: i32) -> i32` | `extern "C" std::int32_t apply(std::int32_t (*f)(std::int32_t), std::int32_t x)` |

An `ffi "c"` function's `fn` parameters and result are raw function pointers whether or not they are written `unsafe fn`, because C passes and expects a plain function pointer. A Kairo caller can pass a named function or a closure that captures nothing; passing a capturing closure is a compile error.

A default argument is a default argument in C++ as well, except that a `void` parameter and every parameter before it take no default there. `fn g(x: i32 = 1, a: void = (), y: i32 = 2)` is `g(signed int x, ::__kairo_unit a, signed int y = ...)`: a C++ caller passes the `void` parameter and every parameter before it, and a parameter after the last `void` one keeps its default. A Kairo caller gets every default.

A struct or class that declares no constructor and has a field that may stay unset (a `bool`, a mask, a safe pointer `*T`, or a record or an array of these) has no default constructor in C++. Build it with the constructor that takes each such field, a base that may stay unset first and whole. A generic record whose argument alone leaves a field unset, and a C-linkage struct, keep the default constructor.

### C names: `@export`

A Kairo function defined with `ffi "c"` has its own name as its C symbol. To give an ordinary Kairo function a C name as well, write [`@export("name")`](../compile-time/attributes/builtin.md#export) on it: the function keeps its namespace and mangled symbol, and the C function `name` is added beside it, so a C caller declares `int name(int);` and links against the module's object. The function's signature must be a C one (C types, passed by value). On WebAssembly the C name is also the module export.

Extension methods are not C++ member functions. Kairo keeps a class's C++ definition identical everywhere it appears, so a method added by [`extend`](../abstraction/extends.md), even in the same file, is a static function of a companion struct emitted beside the type, taking the receiver as its first parameter: `geo::vec::__kairo_ext_Vec2::len(&v)`. When the `extend` is in the type's own file, the type befriends the companion, so extension members reach `priv` members in C++ as they do in Kairo. An `extend` in another file puts its companion in that file's namespace, and the type does not befriend it. An operator added by `extend` is also a free C++ operator that forwards to the companion, so C++ code writes `a + b`.

Member [type aliases](../types/type-system/type-aliases.md) are visible to C++: a class's `type promise_type = ...` is the C++ member `promise_type`, so C++ code that looks a member type up by name finds it.

Names beginning `__kairo_` are reserved. A rendered class may expose public `__kairo_` members; C++ code must not read or write them.

### Allocation from C++

Every Kairo class, struct and ADT enum in C++-facing output carries class-scope `operator new` / `operator delete` (and the array, aligned, `nothrow` and placement forms) that use Kairo's allocator. `new MyKairoType()` and `delete p` in C++ therefore pair correctly with `@create` and `@destroy` on the Kairo side, and a C++ global `operator new` override never reaches a Kairo object. See [Allocators & Ownership](memory.md#class-specific-operator-new-and-operator-delete).

### Subclassing a Kairo class in C++

A C++ class derives a Kairo class declared in an included `.k` file. A Kairo method declared `virtual fn` with no body is pure virtual, and the header spells it `= 0`; the C++ class completes it. A C++ override is `noexcept`, as every Kairo method is. A Kairo function that takes the base by pointer calls the C++ override through the vtable.

```kairo
// shape.k
pub class Shape {
    pub virtual fn area(const self) -> f64
    pub virtual fn sides(const self) -> i32 { return 0 }
}

pub fn describe(s: *const Shape) -> f64 {
    return s->area() + s->sides()
}
```

```cpp
// main.cpp
#include "shape.k"
#include <iostream>

struct Rect : shape::Shape {
    double w, h;
    Rect(double w, double h) : w(w), h(h) {}
    double area() const noexcept override { return w * h; }
};

int main() {
    Rect r(2.0, 3.0);
    std::cout << shape::describe(&r) << "\n";
}
```

```sh
kcc main.cpp -o app
./app                      # 6
```

The reverse direction, a Kairo class that derives a C++ class, is in [Subclassing a C++ class in Kairo](calling.md#subclassing-a-c-class-in-kairo).

### C++ defines what Kairo declares

A Kairo function declared with no body is defined by C++ code. An `ffi "c"` declaration is defined with C linkage:

```kairo
// main.k
import std::io::println

ffi "c" fn c_twice(x: i32) -> i32

fn main() {
    println(f"{c_twice(21)}")
}
```

```cpp
// impl.cpp
extern "C" int c_twice(int x) { return x * 2; }
```

```sh
kairo main.k impl.cpp -o app
./app                      # 42
```

A `pub ffi "c++"` declaration is the C++ function of its module's namespace, so the definition goes in the namespace that names the file: `calc.k` is `namespace calc`.

```kairo
// calc.k
pub ffi "c++" fn cxx_twice(x: i32) -> i32
```

```kairo
// main.k
import std::io::println
import self::calc

fn main() {
    println(f"{calc::cxx_twice(21)}")
}
```

```cpp
// impl.cpp
namespace calc { int cxx_twice(int x) { return x * 2; } }
```

```sh
kairo main.k calc.k impl.cpp -o app
./app                      # 42
```

A C++ function that a header declares and a Kairo file defines is the other direction: see [Defining a function a header declares](calling.md#defining-a-function-a-header-declares).

### Generics

Kairo [generics](../abstraction/generics.md) are C++ templates in the header, bodies included. Instances Kairo already compiled are listed as `extern template`, so linking against the module's objects reuses them; any other instance is instantiated by your C++ compiler like any template. An `#include "file.k"` lists none: the C++ side instantiates every instance it uses, and the linker keeps one copy. A Kairo `impl` bound on a generic function or method is a C++ constraint: each interface is emitted as a C++ concept (`Shape` is `Shape_c`, in the interface's namespace), and the template carries `requires(Shape_c<T>)`, so a C++ call with a type that does not satisfy the bound is rejected at the call. A bound on a generic class is not part of the class template's head, since C++ would check it where the class names itself while still incomplete. Instead each of its constructors asserts the bound, so making one with a type that does not implement the interface is a compile error naming the bound (`'Holder' requires 'T' to implement 'Named'`). A struct with no constructor of its own is not checked.

### Constructing enum variants from C++

An [ADT enum](../types/enums/adt.md) is a class in C++, and each of its variants has a static factory function named exactly after the variant:

```kairo
// packet.k
pub enum <T> Frame {
    Burst { base: T, count: i32 },
    Code  { status: i32 },
    Idle,
}
```

```cpp
#include "packet.k"

packet::Frame<int> a = packet::Frame<int>::Burst(20, 4);
packet::Frame<int> b = packet::Frame<int>::Code(404);
packet::Frame<int> c = packet::Frame<int>::Idle();
```

- The parameters are the variant's fields, in declaration order and with the fields' names. A variant without a payload has a factory that takes no arguments: write `Frame<int>::Idle()`, with the parentheses.
- The factories exist in the C++ view only (a header from `--emit-headers` or an `#include "file.k"`). They are inline, so an unused one costs nothing, and they work at every instance of a generic enum.
- Each factory is a member template with a defaulted parameter, so a call reads like an ordinary static function. Taking its address needs empty angle brackets: `&Frame<int>::Burst<>`.
- If the variant's name is already taken in the C++ class, the factory gets a `_` appended, repeated until the name is free. A name is taken when it is the enum's own name (that name belongs to the constructors), one of its type parameters, or a member the compiler gives the class. Variants whose own names are free keep them, so in `enum Node { Node { v: i32 }, Node_ { v: i32 } }` the factories are `Node::Node__` and `Node::Node_`.
- No factory is generated for a pack-expanded variant of a [variadic enum](../types/enums/adt.md#variadic-enums), for a variant with a fixed-size array field, or for the panic result type.

[Plain enums](../types/enums/plain.md) need no factories: a variant is already the C++ enumerator `Dir::N`.

---

## Tuples Across the Boundary

Kairo [tuples](../basics/collections.md#tuples-t1-t2-) such as `(i32, f32)` appear to C++ as the struct template `::builtin::TupleN<T0, T1, ...>` (`::builtin::Tuple2<int, float>`), one instance per distinct element-type list. Field order is source order: the fields are `_0`, `_1`, ..., and `.0` lowers to a plain member access.

This makes tuples first-class across the boundary: a C++ TU can name the type, take a reference to it, return it, and specialize on it.

The type is a **structural** function of its element types, not an ordinal. Two translation units that use `(i32, f32)` produce the same type and the same symbol, regardless of declaration order or which other tuple shapes appear in each TU. This is required for linking and is a departure from C++'s anonymous-type mangling, which is deliberately TU-local.

> [!NOTE]
> The exact structural encoding is part of the ABI and is specified separately. It is injective across all type constructors that can appear in a tuple, and unambiguous under nesting.

---

## Nullables Across the Boundary

A Kairo [nullable](../basics/nullables.md) `T?` is the C++ class template `::builtin::Null<T>`, and Kairo's `null` is the constant `::builtin::null`, the one value of the empty type `::builtin::null_t`. `Null<T>` has two constructors, one from `null_t` and one from `T`, so C++ code builds one the same way Kairo's implicit conversions do:

```cpp
::builtin::Null<int> a = ::builtin::null;   // Kairo: var a: i32? = null
::builtin::Null<int> b = 5;                 // Kairo: var b: i32? = 5
```

The layout depends on `T`:

| Kairo | Storage |
|---|---|
| `*T?` (any safe pointer, `const` included) | the pointer alone, `sizeof(T*)`; null is `0x0` |
| a closed [enum](../types/enums/plain.md#closed-and-open-enums) `E?` | the enum alone, `sizeof(E)`; null is a value `E` does not declare |
| `bool?` | two bytes, the `bool` and a presence flag; one byte, with `0x02` as null, is planned ([Status](https://www.kairolang.org/docs/status/#not-compiled-yet)) |
| any other `T?` | the `T` and a presence flag |

`(T?)?` is `Null<Null<T>>`.

---

## See also

- [C & C++ Interoperability](README.md)
- [kairo, kcc & Cross-compilation](toolchain.md)
- [Calling C and C++ from Kairo](calling.md)
- [Allocators & Ownership](memory.md)
- [Exceptions & Panics](exceptions.md)
- [ABI Contract & Verification](abi.md)
- [Modules](../modules/README.md)
- [Generics](../abstraction/generics.md)
