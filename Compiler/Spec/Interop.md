# Interop

How Kairo imports C and C++ declarations and maps their types, what a C++ author sees of a Kairo declaration, and how mixed programs are built with `kcc`. Clang is the C and C++ compiler of the toolchain. The rules for a Kairo programmer are in the language reference (C and C++ interoperability).

## FFI imports

An `ffi` import imports real declarations. Clang parses the header, each of its declarations becomes an ordinary Kairo declaration, and import resolution folds them as it folds the declarations of a Kairo file ([Imports.md](Imports.md#import-resolution)).

| Form | Binds |
|---|---|
| `ffi "c++" import "h.hh"` | the names of `h.hh` and of every header that it includes, directly or not, except `std` |
| `ffi "c++" import "h.hh" as my_h` | `my_h`, through which those names are reached as `my_h::name` |
| `ffi "c" import ...` | as above, with the header included inside `extern "C"` |

The headers that the Kairo files of a build import are parsed together, all those of one file in one C++ translation unit at the least. Two imports whose headers both define one `struct Base` are therefore a redefinition error from clang, and its note names both files. One program sees one definition of each C or C++ entity whichever Kairo files import the headers, so importing the two from different Kairo files is still an error; the ways out are to import only one of the headers, to put one definition in a namespace, or to give it a different name.

### Headers that fail

The diagnostics of a header are reported through Kairo's engine ([Diagnostics.md](Diagnostics.md#backend-diagnostics)); a header that is not found is the backend's error at the import. Headers that clang rejects import nothing, and R020E and R021E for a name of that file then carry a note saying that its C++ headers did not compile.

### `cxx::std`

A bare `std` is Kairo's standard library ([Imports.md](Imports.md#the-std-and-builtin-roots)), so the `std` of C++ is spelled `cxx::std`. In a TU whose imported headers declare the namespace `std`, `cxx` is a module whose one member, `std`, is that namespace. In a TU with no ffi import, `cxx::std` is an ordinary miss. `cxx` alone, as a value or as a type, is R053E.

Every other top-level C++ name is bound under its own name: `cxx` is an alias for one name and not a general prefix. A conditional extension ([Generics.md](Generics.md#conditional-extensions)) may name a path such as `cxx::std::string` in a file that imports no header, when another file of the build imports it.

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

Kairo never expands a C or C++ macro, and no macro crosses the boundary. A header is imported as declarations. A macro that a program needs is wrapped in a header, as a function or as a `constexpr` value. Testing that a macro exists is supported: `eval if defined!(X)` ([Eval.md](Eval.md#defined)).

## Type mapping

A C or C++ type is mapped through its canonical type, so two spellings of one C++ type are one Kairo type; the pointer-sized typedefs below are the exception.

| C or C++ | Kairo |
|---|---|
| `T*` | `unsafe *T`: a C pointer carries none of the guarantees of a Kairo pointer |
| a `const T&` parameter | a const parameter of type `T` |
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

Integers map by width and signedness, and never by the keyword of C. In the other direction `i64` and `u64` are the `int64_t` and `uint64_t` of the target. A C integer type of the same width that is not that type (`long` beside `int` on a 64-bit Windows target, `unsigned long` beside `uint64_t` on Darwin) is an alias: overload resolution prefers the natural parameter on a tie, and an argument that is passed by pointer or by non-const reference to an alias parameter is converted to the type of the parameter at the call.

### Template arguments

| Argument | Rule |
|---|---|
| a value, as in `array<i32, 4>` | the exact integer on both sides, so the instance that a header names and the one that source spells are one |
| a pointer | `*Node` and `unsafe *Node` are both `Node*` to C++ |
| `T?` | the nullable type of the builtin library over `T` |
| a Kairo record | the record itself, under its C++ name ([Names](#names)) |
| `fn(A) -> R` | the C function pointer `R(*)(A)` |

