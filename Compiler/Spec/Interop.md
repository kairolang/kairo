# Interop

How Kairo imports C and C++ declarations and maps their types, what a C++ author sees of a Kairo declaration, and how mixed programs are built with `kcc`. Clang is the C and C++ compiler of the toolchain. The rules for a Kairo programmer are in the language reference (C and C++ interoperability).

## FFI imports

An `ffi` import imports real declarations. Clang parses the header, each of its declarations becomes an ordinary Kairo declaration, and import resolution folds them as it folds the declarations of a Kairo file ([Imports.md](Imports.md#import-resolution)).

| Form | Binds |
|---|---|
| `ffi "c++" import "h.hh"` | the names of `h.hh` and of every header that it includes, directly or not, except `std` |
| `ffi "c++" import "h.hh" as my_h` | `my_h`, through which those names are reached as `my_h::name` |
| `ffi "c" import ...` | as above, with the header included inside `extern "C"` |
| `pub ffi "c++" import "h.hh"` | as above, and an importer of the file reaches those names through it ([Imports.md](Imports.md#re-exports)) |

An ffi import names exactly one header string, optionally followed by `as name`, on one line. Anything else after `import` is S064E at the first stray token, and the line then imports nothing: a brace list, two header strings, `as` with no name, no header. The language string follows `ffi` on the same line.

The language word is matched without case. `"c"` is C. `"c++"`, `"cpp"`, `"cxx"` and the C++ source and header extensions, such as `"hpp"`, `"hh"` and `"cc"`, are C++.

One header that two Kairo files import under different macros (a macro the header tests is defined before it in one file's list and not in the other's) defines its entities two ways when each header list is parsed on its own (`-fno-shared-header-set`); a record, enum, function or typedef whose definition differs between the two (for a function: its signature or the symbol it is bound to) is R077E at type check, with notes at the other definition and at the macro that differs.

A header whose conditional is false because a macro that another header defines is already defined (an `#ifndef` guard two headers share) binds the names of that other header too, as if it included it: the text it skipped is what that header declared. Its non-inline definitions stay with the files that import that header.

A function that an imported header declares with C language linkage and no exception specification does not unwind: a call to it has no landing pad. A Kairo function with C linkage keeps its own unwind rule (`@unwind`).

The headers that the Kairo files of a build import are parsed together, all those of one file in one C++ translation unit at the least. Two imports whose headers both define one `struct Base` are therefore a redefinition error from clang, and its note names both files. One program sees one definition of each C or C++ entity whichever Kairo files import the headers, so importing the two from different Kairo files is still an error; the ways out are to import only one of the headers, to put one definition in a namespace, or to give it a different name. When the two headers are imported by different Kairo files, a definition that differs is R073E and an identical one is R001E at type check, for a struct, an enum, a class template, a function or a variable, internal-linkage ones included. Any other clash between two headers' declarations is reported by the build.

A function or variable that an imported header defines without `inline` is defined by each Kairo file that imports the header, as by each C++ file that includes it. A file that reaches it only through another module references it. Two files that import such a header define it twice, a duplicate symbol at the link.

### Headers that fail

The diagnostics of a header are reported through Kairo's engine ([Diagnostics.md](Diagnostics.md#backend-diagnostics)); a header that is not found is the backend's error at the import. Headers that clang rejects import nothing, and R020E and R021E for a name of that file then carry a note saying that its C++ headers did not compile. The macros such a set defines are still known to `defined!`.

When the headers of several import lists are parsed together and the parse fails, only the lists that hold a header clang blames (an error inside a header it includes, or a header that is not found) are parsed alone and report their errors. The remaining lists are parsed together again, a bounded number of times, and then alone if that fails too.

Clang's offsets into a header map to Kairo locations only while the compiler holds exactly as many bytes for that header as clang's offsets cover. A header whose size differs (it was rewritten during the compile) is I102F at the import that names it, and the set imports nothing, as for a set clang rejected. A clang diagnostic located in such a file is reported without a location. A rewrite that keeps the size is not detected.

Whichever way the lists are parsed, every object of the program is compiled against one parse of all of them, in import graph order. When each list parses alone and that parse fails (two headers that cannot be included together), its errors are reported at type check, once.

### `cxx::std`

A bare `std` is Kairo's standard library ([Imports.md](Imports.md#the-std-and-builtin-roots)), so the `std` of C++ is spelled `cxx::std`. In a TU whose imported headers declare the namespace `std`, `cxx` is a module whose one member, `std`, is that namespace. In a TU with no ffi import, `cxx::std` is an ordinary miss. `cxx` alone, as a value or as a type, is R053E.

Every other top-level C++ name is bound under its own name: `cxx` is an alias for one name and not a general prefix. A conditional extension ([Generics.md](Generics.md#conditional-extensions)) may name a path such as `cxx::std::string` in a file that imports no header, when another file of the build imports it.

An import whose path starts with `cxx` names a declaration reached through the overlay. Each `::` step searches every opening of the namespace before it, and only a namespace can be stepped through. The declaration is bound under the path's last segment or its `as` name, with the rules of a named import ([Imports.md](Imports.md)), and never under `std`. A wildcard over a C++ namespace and a `pub` or `prot` on such an import are errors. In a TU with no ffi import, the path does not resolve.

### Tags and ordinary names

C and C++ keep tags (the names of structs, classes, unions and enums) apart from ordinary names, so a C library can declare both `struct timezone` and a variable `timezone`, and `struct stat` beside the function `stat`. Kairo has one namespace per scope, so the hiding rule of C++ is applied where the two meet. It applies between imported declarations only: a Kairo declaration never hides and is never hidden in this way.

| Shape in the header | The plain name is | The tag |
|---|---|---|
| `struct T` and an ordinary `T` (a variable, a function, a typedef of something else, an enumerator) | the ordinary declaration | is reached by [naming it](#naming-a-tag) |
| `typedef struct T T` | the tag: the two are one entity | |
| `struct T` alone | the tag | |
| two ordinary `T` that are not functions | nothing: R016E at the use | |

The type stays reachable through everything that names it: in `gettimeofday(*timeval, *timezone)` the parameter is the struct.

A collision between the entities of headers only is reported at the use, as R016E with one note R016N per candidate, since headers declare many names that nobody uses. A collision that a Kairo import takes part in is reported at the import ([Imports.md](Imports.md#overlay-entries)).

### Naming a tag

A `struct`, `class` or `union` with no body, at file scope under an `ffi` prefix or in an `ffi { }` block, is a foreign forward declaration: `ffi "c" struct T`. It names the tag `T` of the headers that the TU imports, a hidden tag included, so a type built from it is the type of the header. With no such tag it is a forward declaration of a Kairo type.

In a value position the name is still the ordinary declaration: `timezone` in an expression is the variable, and `*timezone` in a type is the struct. Enums are not covered.

### Instances of imported templates

An instance of an imported class template, such as `cont<i32>`, is completed by clang ([Codegen.md](Codegen.md#model)): its members are those of the C++ specialization, so `size()` returns the `size_type` of that instance. An explicit specialization that a header declares belongs to its primary template and is not bound as a record of its own name, one with a non-type argument excepted.

### Clang builtins

A name that clang knows as a builtin is a foreign function that the TU did not import. It is found only after every Kairo source missed. A library builtin, such as `memcpy` or `printf`, is a miss: its header declares it. A builtin with custom type checking, one whose type needs a header (`FILE`, `jmp_buf`), and one whose type Kairo cannot express are errors at the use.

### Macros

Kairo never expands a C or C++ macro into Kairo source. A header is imported as declarations, and two forms read its macros: `defined!(X)` tests that a macro exists ([Eval.md](Eval.md#defined)), and `NAME!` reads an object-like macro as an integer constant ([Macro constants](#macro-constants)). Any other macro that a program needs is wrapped in a header, as a function or as a `constexpr` value.

### Macro constants

```kairo
ffi "c" import "fcntl.h"

var flags = O_CREAT! | O_WRONLY!
eval MODE: u32 = S_IRUSR! | S_IWUSR!
```

In a file with an `ffi` import, `NAME!` with no arguments, where `NAME` is neither a Kairo macro the file can see nor a builtin macro, is a use of the C macro `NAME`. In a file with no `ffi` import it is R013E, as any unknown macro is. Kairo macros are looked up first, so a Kairo macro of the same name hides the C one.

The macros a use reads are those the headers of the file's own `ffi` imports define, with every header they include. Among those headers the last directive for `NAME` decides: a `#define` gives the macro, an `#undef` makes the name undefined. A directive in a header the file does not import is not read, even when another file of the program imports that header. When such a directive comes later in a header set the files share, the use is R001W, with notes at that directive and at the definition used. Predefined macros and those of `-D` or `--cxx-define` are never read: such a name is R001E, with a note saying what it is.

The body is evaluated as an integer constant expression of C, on the target:

- a literal has the type C gives its value, radix and suffix, `long` included, which is 32 bits on an LLP64 target; with Microsoft extensions the `i8`, `i16`, `i32`, `i64` suffixes and their `ui` forms are read;
- integer promotion and the usual arithmetic conversions apply, unsigned arithmetic wraps, and a signed result that overflows its type is an error;
- a cast to an integer type converts, through a typedef too; a character constant is an `int`;
- an enumerator of an imported header has its value; a comparison or a logical operator is an `int`; `?:` evaluates only the operand it chooses;
- a name in the body is expanded as the C preprocessor expands it, with the definitions the use sees, so the body may name a macro its header defines after it.

The value has the macro's C type, as the Kairo integer of the same width and signedness. Where a context decides a type, the value converts as an unsuffixed literal does: it must fit the type. With no context it keeps its C type, so `var x = W!` is an `i32` for an `int` macro. In an overload set, a use whose C type is `long` ranks a `long` parameter above a `long long` one of the same width.

A macro that is no integer constant is R001E at the use, with a note at its `#define`: a function-like macro, a floating or string literal, a wide or multi-character constant, an empty body, a body that is a type, `true` or `false`, a body that expands to itself, a name that is neither a macro nor an enumerator of the file's headers, a cast to a type that is not an integer, a literal no C integer type holds, `sizeof` or another token no constant expression contains, division by zero, a shift by a negative count or by the width of its type or more, or a signed operation that overflows. A body that names a function-like macro has a further note at that macro. A use is reported once, where its value is first read; a use in an `eval if` branch that is discarded reports nothing. A use that names a macro only a header the file does not import defines is R001E, with a note at that definition. The macros of a file are decided in Sema, so `--syntax-only` reports nothing for a use.

A `NAME!` written in a Kairo macro's body is read where the Kairo macro is used, with the headers of the using file. A module that exports a C macro's value declares it as an `eval` constant:

```kairo
ffi "c" import "fcntl.h"

pub eval O_CREAT_FLAG: i32 = O_CREAT!
```

A bare `NAME` that names no declaration but is a macro of the file's headers is the error for an unknown name, with a fix-it that inserts the `!`.

A file that reads a header's macros depends on that header: when the header changes, the file is compiled again.

## Type mapping

A C or C++ type is mapped through its canonical type, so two spellings of one C++ type are one Kairo type; the pointer-sized typedefs below are the exception.

| C or C++ | Kairo |
|---|---|
| `T*` | `unsafe *T`: a C pointer carries none of the guarantees of a Kairo pointer |
| a `const T&` parameter | a const parameter of type `T` |
| a by-value parameter of an imported class that Kairo reads and never mutates | passed as `const T&` when the function is `priv` or local, as for a Kairo class; the rule needs the class to be copyable and not trivially copyable, which clang answers for a C++ class; SC224W warns |
| a `T&` parameter | an `@inout` parameter; a Kairo lvalue binds it as a borrow ([Ownership.md](Ownership.md#copy-and-move)) |
| a `T&&` parameter that is not a forwarding reference | an `@move` parameter |
| a reference to an array | `const T (&)[N]` is a const parameter that takes the array; `T (&)[N]` is an `@inout` one |
| `T[N]`, with `N` a non-type template parameter | an array whose extent is that parameter, so a `[u8; 16]` argument deduces `N` as 16; any other dependent extent deduces nothing |
| integer and floating types | by size, signedness and format on the target |
| `size_t`, `ptrdiff_t` and other pointer-sized typedefs | `usize`, `isize` |
| plain `char` | `std::c_char`, so a C string is `unsafe *const c_char` |
| `wchar_t`, `char16_t`, `char8_t` | `c_wchar`, `c_char16`, `c_char8`, and never the integer of their width, so `f(wchar_t)` and `f(int)` are two overloads |
| `long double` | by format: `f64` when it is binary64, `f80` when it is the x87 format, `f128` when it is IEEE quad; opaque otherwise ([Portability.md](Portability.md#f80-and-long-double)) |
| `std::nullptr_t` | one opaque type, to which an untyped `&null` converts |
| `Foo<int>` | the instance of the imported template `Foo` over `i32` |
| the nullable type of the builtin library | `T?` |
| anything else | an opaque type: usable as a value, never looked into |

A vector type of C or C++ (a GNU `vector_size` type, a NEON vector, `__m128`) is an opaque type in Kairo and not a lane vector: it can be passed and returned, and has no operators, element access or conversion to a lane vector.

Integers map by width and signedness, and never by the keyword of C. In the other direction `i64` and `u64` are the `int64_t` and `uint64_t` of the target. A C integer type of the same width that is not that type (`long` beside `int` on a 64-bit Windows target, `unsigned long` beside `uint64_t` on Darwin) is an alias: overload resolution prefers the natural parameter on a tie, and an argument that is passed by pointer or by non-const reference to an alias parameter is converted to the type of the parameter at the call. An argument whose type is written with a std::ctypes name is that C type: it prefers the parameter of that C type, and is passed as that type.

`std::ctypes` names each C scalar type by its C name. A name is the Kairo type the mapping above gives that C type on the target (`ctypes::long` is `i64` on LP64 and `i32` on LLP64, `ctypes::longdouble` is `f80`, `f64` or `f128` by the target's format), so a value of it and of the imported C type convert without `as`. A body-less `ffi "c"` function declared with these names has its parameters and return declared as those C types.

`usize` and `isize` reach C++ as the target's `size_t` and `ptrdiff_t` on every target, as C++ template arguments too. Where `size_t` is not the fixed-width integer (Darwin, wasm32), `C<usize>` and `C<u64>` are two specializations.

One C++ entity that is reached through several imports is one Kairo declaration. Not imported, among others: friend classes, using-directives, `static_assert`, deduction guides, variable templates, the widths of bit-fields, and the expressions of default arguments.

### Template arguments

| Argument | Rule |
|---|---|
| a value, as in `array<i32, 4>` | the exact integer on both sides, so the instance that a header names and the one that source spells are one |
| a pointer | `*Node` and `unsafe *Node` are both `Node*` to C++ |
| `T?` | the nullable type of the builtin library over `T` |
| a Kairo record | the record itself, under its C++ name ([Names](#names)) |
| `fn(A) -> R` | the C function pointer `R(*)(A)` |

A Kairo record can be the argument of an imported template, as in `cxx::std::vector<S>`. The copy and move traits that C++ computes for the instance follow the record: an `optional`, a `tuple`, a `variant` or a `pair` over a move-only record is itself move-only. Not supported as arguments, among others, so that the instance cannot be completed: a class with a virtual base, a generic with a pack parameter, and an ADT with a pack-expanded variant.

### Reference returns: `ffi::ref` and `ffi::mref`

A C++ reference return is written in Kairo only where Kairo defines a function that C++ declares:

| C++ return | Kairo return |
|---|---|
| `T&` | `ffi::ref<T>` |
| `const T&` | `ffi::ref<const T>` |
| `T&&` | `ffi::mref<T>` |

- It is legal only as the whole return type of an out-of-line definition of an imported declaration (`fn Widget::at`, `fn ns::f`), or of a method of a Kairo class that overrides an imported virtual. Anywhere else it is SC293E: on a parameter, a variable, a field, an alias, a generic argument, inside another type, on a closure, in an interface or an extension, and on a function that Kairo declares. Any other name after `ffi::`, a missing argument list and more than one argument are S092E.
- A name that a C++ header declares as a reference (`using IntRef = int&;`, a typedef, an alias template) may stand only where `ffi::ref` may; elsewhere it is SC293E, and a parameter written with one is told the mode that binds the same argument (`@inout` for `T&`, none for `const T&`, `@move` for `T&&`). A generic Kairo alias whose definition depends on its parameters is judged at each use.
- A definition whose return disagrees with that of the C++ declaration, when either is a reference, is SC294E, with the right spelling as a fix-it; the older form `-> *T` with `return &x` for a `T&` declaration is still accepted. The return of an override is compared as well, reference or not.
- In the body, `return a` is written with no `&`. `a` must be an lvalue (an xvalue as well for `ffi::mref`) whose storage outlives the call: a temporary, a local that is not `static` or `thread`, a by-value parameter, and a part of one that is reached with no pointer or reference step, are SC295E.
- A call of such a function has the type of the reference: an lvalue of `T`, or an xvalue for `T&&`. So `f() = x` and `&f()` work, and `var y = f()` copies.

### Kairo definitions of functions that C++ declares

A plain free `fn` in a file whose module path is a C++ namespace is a Kairo function there, not that namespace's C++ function. When a header declares a function in that namespace with the same C++ parameter types, the plain `fn` would be a second declaration of it, and it is R001E with the qualified name as the fix-it. The C++ parameter types decide the match: a `const` parameter of a class type is `const T&`, and a plain one of a `pub` function is `T`, so `pub fn twice(it: lib::Item)` is an overload beside a header's `twice(const lib::Item&)`.

An out-of-line definition that is attached to an imported declaration (`fn Widget::get(self)`, `fn ns::Widget::get(self)`, `static fn Widget::make()`, `fn ns::f(...)`) defines that C++ function. Its parameter types are those of the C++ declaration, and it is `noexcept` only when the declaration is. Constructors, destructors, function templates and the members of class templates cannot be defined in this way; such a definition is SC116E.

`fn ::gf(...)` is S093E ([Parsing.md](Parsing.md#top-level)): a C++ global cannot be defined from Kairo by a rooted name.

## Exposing Kairo to C++

A C++ file sees a Kairo module in two ways: through a header that `--emit-headers` writes, and through `#include "foo.k"` in a file that `kcc` compiles ([kcc](#kcc)). Both give the same declarations.

### Headers

`--emit-headers=<dir>` writes one header per module, `<dir>/<module path>.hh`, after Sema and only when there are no errors. A header holds the `pub` declarations of the module in their namespaces, with what their `inline` and generic bodies need, and includes the headers of the modules that those declarations and bodies need and the C and C++ headers that the module itself imports. A file with no module path ([Imports.md](Imports.md#inputs-are-modules)) has no header, and neither has a module that defines nothing.

A C++ file includes `X.hh` also when the headers of two modules include each other.

A header that defines a `@relocatable` record refuses a C++ compiler other than clang.

### Names

- The namespace of a declaration is the module path of its file, and is the same for whoever compiles, imports or includes the file ([Imports.md](Imports.md#module-pinning)). The standard library is `::kairo::std`, which cannot collide with the `std` of C++.
- The first segment of a module path stands at the global scope of C++. When that name is taken there, the namespace is renamed by appending `_`, repeated while the name is still taken: `main` is `main_`. A name is taken, among other cases, when it is a program entry point (`main`, `wmain`, `WinMain`, `wWinMain`, `DllMain`, `_start`), and when a C or C++ header that the Kairo files of the build import declares it at global scope as anything but a namespace. The choice is made once per run of the compiler, so every object and every header of that run agrees on it. Kairo code is unaffected.
- Names that begin with `__kairo_` are reserved. C++ code must not declare such a name, and must not read or write a `__kairo_` member of a Kairo class.
- Since every Kairo declaration can be named from C++, its name has to be one that C++ can spell ([NameResolution.md](NameResolution.md#verification)).
- C++ code sees `operator[]` for the safe forms of a subscript only.

### Declarations

| Kairo | What C++ sees |
|---|---|
| a function | a function in the namespace of the module; under default flags it is `noexcept`, unless it is `@unwind` or is written with `ffi "c"` |
| a class or a struct | a class of the same name, its members declared in the order the compiler stores them, which for a record that is not `ffi`, `@packed`, `@align`, `@layout(declared)` or `@layout(c)` is the order that leaves the least padding; a generic one is a class template, with its bodies in the header. A struct stored in another order than declared is SC394E in the signature of an `ffi "c"` function, by value or through a pointer, and so is a struct that holds one by value at any depth |
| a struct that declares a constructor | also a public nested type `__kairo_mw` and a constructor taking a `__kairo_mw` and then one value for each stored field (for each element of an array field), in storage order; braces in Kairo build the struct through it, and it runs no user code |
| any struct | a reserved public member template `__kairo_fmt_fields`, which the formatter of an f-string calls |
| a union with no field default of its own | a union whose default construction sets every byte to zero and runs no field's constructor, so it is not trivial; copy and move stay trivial, it stays an aggregate, and its size and alignment are its fields'. When the first field is a scalar, pointer, nullable or plain enum, that field carries the default and is the active member in a constant expression; otherwise the union has a reserved last member `__kairo_zero` that carries it |
| a struct or class that declares no constructor and has a field that may stay unset (a `bool`, a mask, a safe pointer `*T`, a record or an array of these) | no default constructor. It declares `explicit R(R::__kairo_unset)`, a reserved constructor, and a constructor taking each base that may stay unset (whole) and then each field that may stay unset, in storage order. The tag's default constructor is explicit. A generic record whose argument alone leaves a field unset, and a C-linkage struct, keep the default constructor |
| a fixed array that is a template argument of a Kairo generic, or the pointee of a pointer | `::__kairo_arr<E, N>`, a record with one member `E v[N]` that has the array's size, alignment and layout, converts implicitly from `E[N]`, binds to `const E (&)[N]`, decays to `E*` and indexes. A top-level local, field or parameter is a raw `E[N]`, and an imported C++ template's argument stays the raw array |
| a method | a member function |
| a method of an `extend` block | a static function of the companion struct `__kairo_ext_<Type>`, with the receiver as its first parameter: `geo::vec::__kairo_ext_Vec2::len(&v)` |
| a plain enum | an `enum class` over its underlying type |
| an ADT enum | a class, with a static factory for each variant ([Constructing variants](#constructing-variants)) |
| `i32`, `i64`, `u8`, `f64`, `usize` | `std::int32_t`, `std::int64_t`, `std::uint8_t`, `double`, `std::size_t` |
| `*T` | `T*` |
| `T?` | `::builtin::Null<T>` ([Nullables](#nullables)) |
| a tuple `(A, B)` | `::builtin::Tuple2<A, B>`, with the fields `_0` and `_1`, in source order |
| a lane vector (`__builtin_f32x4`) | the target's vector type of that lane type and size, with the layout and passing rules of the target's C ABI for it; its alignment is the ABI's, 16, 32 or 64 bytes on most targets |
| a lane mask (`__builtin_m32x4`) | a struct that holds the signed integer vector of its lane width and count |
| a function with `@target("...")`, or in a file with `@set_file_target("...")` | the function, with a target attribute naming its features, so the C++ side's compiler applies its own check on a call |
| `@inout x: T`, `@move x: T` | `T&`, `T&&` |
| a parameter or a field of type `fn(A) -> R` | `::__kairo_fn<R(A)>` |
| a `type` alias in a class | a member alias of the same name |
| a global built in place | a reference to its type, `T &name;` (`T const &name;` for a `const` global), bound by constant initialization to storage the defining translation unit owns; the object is built before `main` in the global's position among the file's globals and destroyed after `main`; `decltype(name)` is `T &`; the storage and the function that builds the object are not part of the header |

A Kairo function's `*T` parameter is a `T*` that must not be null. Under `-fnonnull-safe-pointers` a C++ caller that passes `nullptr` has undefined behavior; `ffi "c"` and `@export` entry points are exempt.

### Visibility

- A `pub` declaration is visible to C++. A `prot` one is visible to a C++ file of the same module that includes the `.k`. Any other top-level declaration is left out, unless a visible `inline` or generic body names it: that body is compiled by the C++ code, so it must see what it calls.
- A `priv` member is as a rule `private:`, and a `pub` one `public:`. A `prot` member is `protected:`, or `public:` when the file of the class is in a module, since C++ has no word for a module. A member with no modifier that is `priv` by default is `private:`, except an operator, which stays public.

### C names: `@export`

`@export("name")` on a function also defines the C function `name`, with no mangling, beside it, so a C caller declares it and links against the object of the module. On WebAssembly the name is the export of the module as well.

- It stands on a free function with a body: at file scope, with no `self`, not a member of an extension, and not `main` (SC143E).
- The name is one string literal that is a C identifier and does not begin with `__kairo_` (SC144E). A second `@export` on one function is SC144E.
- The function is not generic, `eval` or `async`, and has no panic set. Every parameter is passed by value. Every parameter and the result is a C type: `bool`, an integer of at most 64 bits, `f32`, `f64`, a pointer, a raw function pointer, or a plain enum that is not generic; the result may also be absent, `void` or `!`. Each failure is SC369E at the part that fails.
- Two exports of one name in a TU, and an export with the name of an `ffi "c"` function that the TU defines, are SC370E. Across TUs the linker reports the duplicate symbol.

### Allocation from C++

In a header and in an included `.k`, every class, struct and ADT enum carries class-scope `operator new` and `operator delete`, with the array, aligned, `nothrow` and placement forms, bound to the global allocator of the program. `new MyKairoType()` and `delete p`, with `p` a pointer to the type of the object itself, therefore pair with `@create` and `@destroy` in C++, and a global `operator new` that C++ code overrides never reaches a Kairo object. A class with a virtual destructor frees through its own `operator delete` when C++ deletes it, through a base pointer or not. Memory that must follow the allocator of C++ uses `@cxx::new` and `@cxx::delete` ([Ownership.md](Ownership.md)). `@cxx::new` and `@cxx::delete` of a Kairo record use the same allocator, so each pairs with the C++ expression: `@cxx::new` with a C++ `delete`, a C++ `new` with `@cxx::delete`, arrays included. A record declared in a function, nested in a generic type, or nested as `priv` or `prot` stays on the heap of C++ and is freed only by `@cxx::delete`.

### The global allocator

The global allocator is five C symbols. Their names, the order of their arguments and their types are fixed:

```c
unsigned char *kairo_global_alloc(size_t size, size_t align);
void           kairo_global_free(unsigned char *ptr, size_t size, size_t align);
bool           kairo_global_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
unsigned char *kairo_global_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
unsigned char *kairo_global_alloc_zeroed(size_t size, size_t align);
```

The runtime defines each of them weakly, and the file that writes `@set_global_allocator(A)` defines each strongly ([Linking.md](Linking.md#link-jobs)). A C or C++ object may define them itself to supply the allocator; the Kairo files of the program are then compiled with `--global-allocator-set` ([Driver.md](Driver.md#batch-execution)). `align` is a power of two and `size` is never 0. `kairo_global_free` gets the size and the alignment that the block was made with. A failed allocation is a null return. `kairo_global_resize` never moves the block, and returns `false` when it fails.

### Program handlers

A program's handlers ([SemanticChecks.md](SemanticChecks.md#program-handlers)) are three C symbols: `kairo_oom_handler(size, align) -> bool`, `kairo_crash_handler(msg, len, code)` and `kairo_signal_handler(msg, len, signal)`. A program compiled in parts states that a handler exists with `-D__KAIRO_OOM_HANDLER_SET`, `-D__KAIRO_CRASH_HANDLER_SET` or `-D__KAIRO_SIGNAL_HANDLER_SET` on every part. With an `@oom_handler`, the class-scope `operator new` of a Kairo type asks the handler and allocates again.

### Generics and interfaces

A Kairo generic is a C++ template, with its body. A header declares the instances that Kairo compiled as `extern template`, so a link against the objects of the module reuses them, and C++ instantiates any other instance itself. An included `.k` declares none: the C++ side instantiates every instance that it uses, and the linker keeps one copy.

An `impl` bound on a generic function is a C++ constraint. Each interface `I` has a C++ concept `I_c` in the namespace of the interface, and the template requires it, so a call with a type that does not satisfy the bound is rejected at the call. A C++ class satisfies an interface by defining ordinary members with the signatures that the interface requires: it conforms with no Kairo declaration.

### Constructing variants

An ADT enum is a class in C++, and each variant has a public static factory, so C++ writes `packet::Frame<int>::Burst(20, 4)` or `Res::Nothing()`.

- The parameters are the fields of the variant, in declaration order and with their names. The factory of a variant with no payload takes nothing, and is still called with parentheses.
- The factories exist in a header and in an included `.k` only. They are inline, and they work at every instance of a generic enum. Each is a member template with a defaulted parameter, so taking its address needs empty angle brackets: `&E::V<>`.
- A factory has the name of its variant unless that name is taken in the class: by the name of the enum itself, by a type parameter, or by a member that the class is written with. It then gets `_` appended, repeated while the name is taken. Variants whose names are free claim them first: in `enum Node { Node {..}, Node_ {..} }` the factories are `Node__` and `Node_`.
- No factory is written for a pack-expanded variant, for a variant with an array field, or for the result type of a panicking function.

A plain enum needs no factory: a variant is the enumerator `E::V`.

### Nullables

`T?` is the class template `::builtin::Null<T>`, and `null` is the constant `::builtin::null`, the one value of the type `::builtin::null_t`. `Null<T>` has a constructor from `null_t` and one from `T`, and a member `is_null()`:

```cpp
::builtin::Null<int> a = ::builtin::null;   // Kairo: var a: i32? = null
::builtin::Null<int> b = 5;                 // Kairo: var b: i32? = 5
```

### Panics

Kairo code never throws ([Panic.md](Panic.md)). A function with a panic set returns its result by value, and is `[[nodiscard]]`. C++ inspects the result with free function templates of the namespace `::builtin`:

| Helper | Meaning |
|---|---|
| `::builtin::ok(p)` | true when `p` holds a value |
| `::builtin::value(p)` | the value; valid only when `ok(p)` |
| `::builtin::is<E>(p)` | true when `p` holds an error of the type `E` itself |
| `::builtin::error<E>(p)` | the error, as `E&`; valid only when `is<E>(p)` |
| `::builtin::site(p)` | where the error was raised: a file, a line and a column |

`::builtin::value_or_throw(p)` converts a result into an exception on the C++ side: it returns the value, or throws `::builtin::panic_error<E>` for the error type that the result holds. `panic_error<E>` derives from `::builtin::panic_error_base`, which derives from `std::exception`, and its `error` member holds the Kairo error value. `what()` is the message of the error's `op panic`, where it has one, followed by its type and location, as in `-1 is out of range [RangeError at app.k:59:9]`. These three exist only where the C++ is compiled with exceptions.

A Kairo record with an iteration `op in` has `begin()`, `end()`, `iterator` and `const_iterator` in C++, so a C++ range `for` walks its `op in`; `*it` is the element when `op in` yields `*T`, `end()` returns a sentinel, and the iterator is an input iterator that owns the generator. A record with `c_ptr()` and `size()` has `data()`. A record's own public `begin` and `end` methods are `_begin` and `_end` in C++, with a warning.

### ABI

Kairo uses the target's C++ ABI ([Portability.md](Portability.md#standards-compliance)). An `ffi "c"` declaration has C linkage. The checks that a link makes on Kairo objects are specified in [Linking.md](Linking.md#compatibility-of-objects).

## kcc

`kcc` is the driver of the toolchain for clang command lines, and under it a C++ file may `#include "foo.k"`:

1. `main.cc` is compiled by clang. At `#include "foo.k"` it receives the C++ view of `foo.k`, from the tree that the same build analysed.
2. `foo.k` is compiled by the Kairo pipeline.
3. The objects are linked with those of the builtin library, the standard library and the runtime.

### Including a `.k`

- The include takes the ordinary include path of clang, so it may stand inside `#if`.
- The same `.k` twice in one C++ translation unit is included once.
- The included text is not subject to macro expansion: a `#define add` of the C++ file cannot rewrite a Kairo name.
- It carries no explicit instantiation: the C++ file instantiates implicitly, and the linker folds the copies. This holds across objects that are compiled separately.
- Under `-E` the output is valid C++ that rebuilds the same program.

An include is refused, with one error at the include, among other cases when the file is not part of the build, when the including file is not C++ or Objective-C++, and when its dialect is below C++20.

`#include "foo.k"` belongs to a C++ file that `kcc` compiles. A header that Kairo imports with `ffi import`, directly or through its own includes, and that includes a `.k`, and an `ffi import` that names a `.k` itself, are R070E. The rest of the header is still imported.

### Discovery and outputs

Before the Kairo files run, every C++ and Objective-C++ input is scanned for `.k` includes. Quoted includes are followed recursively, and resolved through the directory of the including file, then `-iquote`, then `-I`. Each `.k` that is found and that the command line does not name joins the build: it is analysed, compiled and linked when the run links, and never written to `-o`. The scan ignores conditions, so a `.k` behind `#if 0` is still built, and it misses an include that is spelled through a macro, which is then refused as not part of the build.

When an included `.k` is found, every Kairo input runs through Sema even if the action stops earlier for C++ ([Driver.md](Driver.md#per-file-stages)). The C and C++ inputs are compiled after every Kairo file.

### The kcc driver

`kcc` translates a clang command line into the flags of `kairo`:

| Input | Becomes |
|---|---|
| a clang option that `kairo` has a flag for | that flag |
| any other clang option | `--cxx-flags=<word>`: it reaches C and C++ compiles only, and never the link |
| `-Xkairo <word>` | one `kairo` word, untranslated |
| no `-std=` | `--cxx-std=c++23` |
| `-c`, `-S`, `--emit` | `--emit-scope=inputs` |
| always | `--kairo-lib` |
| `-###` | each compile line, then the link line |
| `-emit-llvm` with `-S` or `-c` | `--emit=llvm-ir` or `--emit=llvm-bc` |

- The target and the sysroot are those of `kairo` and not those of the host: `kcc` is not the `clang++` of the host.
- The default dialect is C++23. A user may go lower, down to C++20, which an included `.k` requires.
- `--version` prints the banner of clang with `kcc-` joined to its first word and the version of `kcc` after it, so that build systems that look for `clang version` recognize it.
- Under `--driver-mode=cl`, or a program name that ends in `-cl`, `kcc` reads the line with the options of clang-cl.
- `-Wl,` and `-Xlinker` words are linker inputs: a line with no other input runs the target's link with only those words.
- A C++ file that includes Kairo sees `i256` and `u512` as `_BitInt(256)` and `unsigned _BitInt(512)`.
- Separate compilation works as with clang: `kcc -c x.cc; kcc -c y.k; kcc x.o y.o -o main`. `--emit-scope=inputs` and `--kairo-lib` are specified in [Driver.md](Driver.md#outputs-and-the-object-directory).
