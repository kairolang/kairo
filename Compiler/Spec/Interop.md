# Interop

Document identifier: KS-FFI-0001  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: ABI  
Page code: INTEROP  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Imports, exposed declarations and mixed programs

This page specifies three things:

a. How Kairo imports C and C++ declarations and maps their types.

b. What a C++ author sees of a Kairo declaration.

c. How mixed programs are built with `kcc`.

Clang is the C and C++ compiler of the toolchain. The rules for a Kairo programmer are in the language reference (C and C++ interoperability).

## 3 Requirements

### 3.1 FFI imports

#### 3.1.1 Import forms and imported headers

INTEROP-1 An `ffi` import imports real declarations. Clang parses the header, and each of its declarations becomes an ordinary Kairo declaration.

INTEROP-2 The import resolver folds these declarations as it folds the declarations of a Kairo file (see KS-SYN-0003 1.0-w01 3.4).

INTEROP-3 The forms of an `ffi` import bind the names that table 1 lists in 3.1.1.

TABLE 1. Forms of an `ffi` import

| Form | Binds |
|---|---|
| `ffi "c++" import "h.hh"` | the names of INTEROP-4 |
| `ffi "c++" import "h.hh" as my_h` | `my_h`, through which those names are reached as `my_h::name` |
| `ffi "c" import ...` | the same, with the header included inside `extern "C"` |
| `pub ffi "c++" import "h.hh"` | the same, and as INTEROP-5 states |

INTEROP-4 The import binds the names of `h.hh` and of every header that it includes, directly or not, except `std`.

INTEROP-5 With `pub`, an importer of the file reaches those names through it (see KS-SYN-0003 1.0-w01 3.6).

INTEROP-6 An ffi import names exactly one header string on one line, with an optional `as name` after it.

INTEROP-7 Anything else after `import` is `S064E` at the first stray token, and the line then imports nothing. Examples are a brace list, two header strings, `as` with no name, and no header.

INTEROP-8 The language string follows `ffi` on the same line.

INTEROP-9 The language word is matched without case:

a. `"c"` is C.

b. `"c++"`, `"cpp"` and `"cxx"` are C++.

c. The C++ source and header extensions, such as `"hpp"`, `"hh"` and `"cc"`, are C++.


INTEROP-10 Two Kairo files can import one header under different macros, when only one list defines, before it, a macro that the header tests. The header then defines its entities two ways when each header list is parsed on its own (`-fno-shared-header-set`).

INTEROP-11 In the case of INTEROP-10, a record, enum, function or typedef whose definition differs is `R077E` at type check. It has notes at the other definition and at the macro that differs.

INTEROP-12 A function differs when its signature or the symbol that it is bound to differs.

INTEROP-13 A conditional of a header can be false because a macro of another header is already defined. An example is an `#ifndef` guard that two headers share. The header then binds the names of that other header too, as if it included it.

RATIONALE: The text that the header skipped is what that other header declared.

INTEROP-14 In the case of INTEROP-13, the non-inline definitions of the other header stay with the files that import that header.

#### 3.1.2 Unwinding of C functions

INTEROP-15 A function that an imported header declares with C language linkage and no exception specification does not unwind. A call to it has no landing pad.

INTEROP-16 A Kairo function with C linkage keeps its own unwind rule (`@unwind`).

#### 3.1.3 Definitions in imported headers

INTEROP-17 The headers that the Kairo files of a build import are parsed together. All those of one file are in one C++ translation unit at the least.

INTEROP-18 Two imports of one file whose headers both define one `struct Base` are therefore a redefinition error from clang. Its note names both files.

INTEROP-19 One program sees one definition of each C or C++ entity, whichever Kairo files import the headers. The import of the two headers from different Kairo files is therefore still an error.

The ways out are these:

a. Import only one of the headers.

b. Put one definition in a namespace.

c. Give one definition a different name.

INTEROP-20 When different Kairo files import the two headers, a definition that differs is `R073E` at type check, and an identical one is `R094E`.

INTEROP-21 INTEROP-20 covers a struct, an enum, a class template, a function and a variable, those with internal linkage included. The build reports any other clash between the declarations of two headers.

INTEROP-22 A function or variable that an imported header defines without `inline` is defined by each Kairo file that imports the header. Each C++ file that includes the header does the same.

INTEROP-23 A file that reaches such a definition only through another module references it.

INTEROP-24 Two files that import such a header define it twice, which is a duplicate symbol at the link.

#### 3.1.4 Headers that fail

INTEROP-25 The diagnostics of a header are reported through the engine of Kairo (see KS-DIA-0001 1.0-w01 3.5). A header that is not found is the error of the backend at the import.

INTEROP-26 Headers that clang rejects import nothing. `R020E` and `R021E` for a name of that file then have a note. It says that the C++ headers of the file did not compile.

INTEROP-27 The macros that such a set defines are still known to `defined!`.

INTEROP-28 When header lists that are parsed together fail, only a list that holds a header that clang blames is parsed alone and reports its errors. Clang blames a header for an error inside a header that it includes, or when it is not found.

INTEROP-29 The remaining lists are parsed together again, a bounded number of times, and then alone if that fails too.

INTEROP-30 The offsets of clang into a header map to Kairo locations only on one condition. The compiler holds exactly as many bytes for that header as the offsets cover.

INTEROP-31 A header whose size differs, because it was rewritten during the compile, is `I102F` at the import that names it. The set then imports nothing, as for a set that clang rejected.

INTEROP-32 A clang diagnostic located in such a file is reported without a location.

INTEROP-33 Whichever way the lists are parsed, every object of the program is compiled against one parse of all of them, in import graph order.

INTEROP-34 When each list parses alone and the parse of all of them fails, the errors of that parse are reported at type check, once. Two headers that cannot be included together are such a case.

#### 3.1.5 Namespace cxx::std

INTEROP-35 The `std` of C++ is spelled `cxx::std`, because a bare `std` is the standard library of Kairo (see KS-SYN-0003 1.0-w01 3.3.8).

INTEROP-36 In a translation unit whose imported headers declare the namespace `std`, `cxx` is a module whose one member, `std`, is that namespace.

INTEROP-37 In a translation unit with no ffi import, `cxx::std` is an ordinary miss.

INTEROP-38 `cxx` alone, as a value or as a type, is `R053E`.

INTEROP-39 Every other top-level C++ name is bound under its own name: `cxx` is an alias for one name and not a general prefix.

INTEROP-40 A conditional extension (see KS-GEN-0002 1.0-w01 3.7) may name a path such as `cxx::std::string` in a file that imports no header. This holds when another file of the build imports the header.

INTEROP-41 An import whose path starts with `cxx` names a declaration reached through the overlay. Each `::` step searches every opening of the namespace before it, and only a namespace can be stepped through.

INTEROP-42 The declaration of INTEROP-41 is bound under the last segment of the path or its `as` name, and never under `std`. The rules are those of a named import (see KS-SYN-0003).

INTEROP-43 A wildcard over a C++ namespace is an error, and so is a `pub` or `prot` on an import of INTEROP-41.

INTEROP-44 In a translation unit with no ffi import, the path of INTEROP-41 does not resolve.

#### 3.1.6 Tags and ordinary names

C and C++ keep tags apart from ordinary names. Tags are the names of structs, classes, unions and enums. A C library can therefore declare both `struct timezone` and a variable `timezone`, and `struct stat` beside the function `stat`.

INTEROP-45 Kairo has one namespace for each scope, so the hiding rule of C++ is applied where the two meet, as table 2 lists in 3.1.6.

INTEROP-46 The hiding rule applies between imported declarations only. A Kairo declaration never hides and is never hidden in this way.

TABLE 2. Tags and ordinary names

| Shape in the header | The plain name is | The tag |
|---|---|---|
| `struct T` and an ordinary `T` | the ordinary declaration | is reached by naming it (see 3.1.7) |
| `typedef struct T T` | the tag: the two are one entity | the same |
| `struct T` alone | the tag | the same |
| two ordinary `T` that are not functions | nothing: `R016E` at the use | none |

An ordinary `T` is a variable, a function, a typedef of something else or an enumerator.

INTEROP-47 The type stays reachable through everything that names it. In `gettimeofday(*timeval, *timezone)` the parameter is the struct.

INTEROP-48 A collision between the entities of headers only is reported at the use, as `R016E` with one note `R016N` for each candidate.

RATIONALE: Headers declare many names that nobody uses.

INTEROP-49 A collision that a Kairo import takes part in is reported at the import (see KS-SYN-0003 1.0-w01 3.5.1).

#### 3.1.7 Naming a tag

INTEROP-50 A `struct`, `class` or `union` with no body can be a foreign forward declaration, as in `ffi "c" struct T`. It is one at the top level of a file, under an `ffi` prefix or in an `ffi { }` block. Inside a `module` block it declares a new Kairo type of that module, not the tag of the header.

INTEROP-51 A declaration of INTEROP-50 names the tag `T` of the headers that the translation unit imports, a hidden tag included. A type built from it is therefore the type of the header.

INTEROP-52 With no such tag, it is a forward declaration of a Kairo type.

INTEROP-53 In a value position the name is still the ordinary declaration. `timezone` in an expression is the variable, and `*timezone` in a type is the struct.

INTEROP-54 INTEROP-50 does not cover enums.

#### 3.1.8 Instances of imported templates

INTEROP-55 Clang completes an instance of an imported class template, such as `cont<i32>` (see KS-TLC-0001 1.0-w01 3.1). Its members are those of the C++ specialization, so `size()` returns the `size_type` of that instance.

INTEROP-56 An explicit specialization that a header declares belongs to its primary template and is not bound as a record of its own name. One with a non-type argument is the exception.

#### 3.1.9 Clang builtins

INTEROP-57 A name that clang knows as a builtin is a foreign function that the translation unit did not import. It is found only after every Kairo source missed.

INTEROP-58 A library builtin, such as `memcpy` or `printf`, is a miss, because its header declares it.

INTEROP-59 These builtins are errors at the use:

a. A builtin with custom type checking.

b. A builtin whose type needs a header (`FILE`, `jmp_buf`).

c. A builtin whose type Kairo cannot express.

#### 3.1.10 Macros

INTEROP-60 Kairo never expands a C or C++ macro into Kairo source. A header is imported as declarations.

INTEROP-61 Two forms read the macros of a header:

a. `defined!(X)` tests that a macro exists (see KS-SYN-0002 1.0-w01 3.2.2).

b. `NAME!` reads an object-like macro as an integer constant (see 3.1.11).


Any other macro that a program needs is wrapped in a header, as a function or as a `constexpr` value.

#### 3.1.11 Macro constants

INTEROP-62 In a file with an `ffi` import, `NAME!` with no arguments is a use of the C macro `NAME`. This holds unless `NAME` is a builtin macro or a Kairo macro that the file can see.

EXAMPLE: These uses read C macros:

```kairo
ffi "c" import "fcntl.h"

var flags = O_CREAT! | O_WRONLY!
eval MODE: u32 = S_IRUSR! | S_IWUSR!
```

INTEROP-63 In a file with no `ffi` import, `NAME!` is `R013E`, as any unknown macro is.

INTEROP-64 Kairo macros are looked up first, so a Kairo macro of the same name hides the C one.

INTEROP-65 A use reads the macros that the headers of the file's own `ffi` imports define, with every header that they include.

INTEROP-66 Among those headers the last directive for `NAME` decides. A `#define` gives the macro, and an `#undef` makes the name undefined.

INTEROP-67 A directive in a header that the file does not import is not read, even when another file of the program imports that header.

INTEROP-68 When such a directive comes later in a header set that the files share, the use is `R097W`. It has notes at that directive and at the definition used.

INTEROP-69 Predefined macros and those of `-D` or `--cxx-define` are never read. Such a name is `R095E`, and its note says what it is.

INTEROP-70 A use that names a macro that only a header outside INTEROP-65 defines is `R095E`, with a note at that definition.

INTEROP-71 The body is evaluated as an integer constant expression of C, on the target.

INTEROP-72 The literals of the body are read as follows:

a. A literal has the type that C gives its value, radix and suffix, `long` included (32 bits on LLP64).

b. With Microsoft extensions the `i8`, `i16`, `i32`, `i64` suffixes and their `ui` forms are read.

c. A character constant is an `int`.


INTEROP-73 The operations of the body follow C:

a. Integer promotion and the usual arithmetic conversions apply.

b. Unsigned arithmetic wraps, and a signed result that overflows its type is an error.

c. A cast to an integer type converts, through a typedef too.

d. A comparison or a logical operator is an `int`.

e. `?:` evaluates only the operand that it chooses.


INTEROP-74 An enumerator of an imported header has its value in the body.

INTEROP-75 A name in the body is expanded as the C preprocessor expands it, with the definitions that the use sees. The body may therefore name a macro that its header defines after it.

INTEROP-76 The value has the C type of the macro, as the Kairo integer of the same width and signedness.

INTEROP-77 Where a context decides a type, the value converts as an unsuffixed literal does, and it shall fit the type.

INTEROP-78 With no context the value keeps its C type, so `var x = W!` is an `i32` for an `int` macro.

INTEROP-79 In an overload set, a use whose C type is `long` ranks a `long` parameter before a `long long` one of the same width.

INTEROP-80 A macro that is no integer constant is `R096E` at the use, with a note at its `#define`. These have no integer constant:

a. A function-like macro.

b. A floating or string literal, or a wide or multi-character constant.

c. An empty body, a body that is a type, `true` or `false`.

d. A body that expands to itself.

e. A name that is neither a macro nor an enumerator of the file's headers.

f. A cast to a type that is not an integer.

g. A literal that no C integer type holds.

h. `sizeof` or another token that no constant expression contains.

i. A division by zero, or a signed operation that overflows.

j. A shift by a negative count, or by the width of its type or more.


INTEROP-81 A body that names a function-like macro has a further note at that macro.

INTEROP-82 A use is reported once, where its value is first read. A use in an `eval if` branch that is discarded reports nothing.

INTEROP-83 The macros of a file are decided in Sema, so `--syntax-only` reports nothing for a use.

INTEROP-84 A `NAME!` written in the body of a Kairo macro is read where the Kairo macro is used, with the headers of the using file.

EXAMPLE: A module that exports the value of a C macro declares it as an `eval` constant:

```kairo
ffi "c" import "fcntl.h"

pub eval O_CREAT_FLAG: i32 = O_CREAT!
```

INTEROP-85 A bare `NAME` that names no declaration but is a macro of the file's headers is the error for an unknown name. It has a fix-it that inserts the `!`.

INTEROP-86 A file that reads the macros of a header depends on that header. When the header changes, the file is compiled again.

### 3.2 Type mapping

#### 3.2.1 Mapped types

INTEROP-87 A C or C++ type is mapped through its canonical type, as table 3 lists in 3.2.1. Two spellings of one C++ type are therefore one Kairo type, except for the pointer-sized typedefs.

TABLE 3. Mapped types

| C or C++ | Kairo |
|---|---|
| `T*` | `unsafe *T` |
| a `const T&` parameter | a const parameter of type `T` |
| a by-value parameter of an imported class | as INTEROP-88 states |
| a `T&` parameter | an `@inout` parameter, as INTEROP-90 states |
| a `T&&` parameter that is not a forwarding reference | an `@move` parameter |
| an array parameter of a C function | a pointer, as INTEROP-91 states |
| a reference to an array | as INTEROP-92 states |
| `T[N]`, with `N` a non-type template parameter | as INTEROP-93 states |
| integer and floating types | by size, signedness and format on the target |
| `size_t`, `ptrdiff_t` and other pointer-sized typedefs | `usize`, `isize` |
| plain `char` | `std::c_char`, so a C string is `unsafe *const c_char` |
| `wchar_t`, `char16_t`, `char8_t` | `c_wchar`, `c_char16`, `c_char8`, as INTEROP-94 states |
| `long double` | by format, as INTEROP-95 states |
| `std::nullptr_t` | one opaque type, to which an untyped `&null` converts |
| `Foo<int>` | the instance of the imported template `Foo` over `i32` |
| the nullable type of the builtin library | `T?` |
| anything else | an opaque type: usable as a value, never looked into |

A C pointer has none of the guarantees of a Kairo pointer.

INTEROP-88 A by-value parameter of an imported class that Kairo reads and never mutates is passed as `const T&` when the function is `priv` or local. This is the rule for a Kairo class too, and `SC224W` warns.

INTEROP-89 The rule of INTEROP-88 applies to a class that is copyable and not trivially copyable, which clang answers for a C++ class.

INTEROP-90 A Kairo lvalue binds an `@inout` parameter of a C++ function as a borrow (see KS-MEM-0002 1.0-w01 3.1).

INTEROP-91 An array parameter of a C function is a pointer, as C adjusts it. An `ffi "c"` declaration written in Kairo can give it a run-time length (see KS-TYP-0003 1.0-w01 3.4).

INTEROP-92 `const T (&)[N]` is a const parameter that takes the array, and `T (&)[N]` is an `@inout` one.

INTEROP-93 `T[N]` is an array whose extent is that template parameter, so a `[u8; 16]` argument deduces `N` as 16. Any other dependent extent deduces nothing.

INTEROP-94 `wchar_t`, `char16_t` and `char8_t` are never the integer of their width, so `f(wchar_t)` and `f(int)` are two overloads.

INTEROP-95 `long double` is `f64` when it is binary64, `f80` when it is the x87 format, and `f128` when it is IEEE quad. It is opaque otherwise (see KS-TLC-0010 1.0-w01 3.1.3).

INTEROP-96 A vector type of C or C++ is a GNU `vector_size` type, a NEON vector or `__m128`, for example. One that has the shape and the natural alignment of a lane vector is that lane vector type.

INTEROP-97 Any other vector type of C or C++ is an opaque type in Kairo. It can be passed and returned, and has no operators, element access or conversion to a lane vector.

INTEROP-98 Integers map by width and signedness, and never by the keyword of C. In the other direction `i64` and `u64` are the `int64_t` and `uint64_t` of the target.

INTEROP-99 A C integer type of the same width that is not that type is an alias. Examples are `long` beside `int` on a 64-bit Windows target and `unsigned long` beside `uint64_t` on Darwin.

INTEROP-100 For INTEROP-99, overload resolution prefers the natural parameter on a tie. An argument passed by pointer or by non-const reference to an alias parameter is converted to the type of the parameter at the call.

INTEROP-101 An argument whose type is written with a `std::ctypes` name is that C type. It prefers the parameter of that C type, and is passed as that type.

INTEROP-102 `std::ctypes` names each C scalar type by its C name. Such a name is the Kairo type that the mapping gives that C type on the target.

EXAMPLE: `ctypes::long` is `i64` on LP64 and `i32` on LLP64. `ctypes::longdouble` is `f80`, `f64` or `f128` by the format of the target.

INTEROP-103 A value of a `std::ctypes` name and of the imported C type therefore convert without `as`.

INTEROP-104 An `ffi "c"` function with no body that is declared with these names has its parameters and return declared as those C types.

INTEROP-105 `usize` and `isize` reach C++ as the `size_t` and `ptrdiff_t` of the target on every target, as C++ template arguments too.

INTEROP-106 Where `size_t` is not the fixed-width integer (Darwin, wasm32), `C<usize>` and `C<u64>` are two specializations.

INTEROP-107 One C++ entity that is reached through more than one import is one Kairo declaration.

INTEROP-108 Among the things that are not imported are these:

a. Friend classes and using-directives.

b. `static_assert` and deduction guides.

c. Variable templates.

d. The widths of bit-fields.

e. The expressions of default arguments.

#### 3.2.2 Template arguments

INTEROP-109 Template arguments follow the rules that table 4 lists in 3.2.2.

TABLE 4. Template arguments

| Argument | Rule |
|---|---|
| a value, as in `array<i32, 4>` | the exact integer on both sides, as INTEROP-110 states |
| a pointer | `*Node` and `unsafe *Node` are both `Node*` to C++ |
| `T?` | the nullable type of the builtin library over `T` |
| a Kairo record | the record itself, under its C++ name (see 3.3.3) |
| `fn(A) -> R` | the C function pointer `R(*)(A)` |

INTEROP-110 The instance that a header names and the one that source spells are one, because the value is the exact integer on both sides.

INTEROP-111 A Kairo record can be the argument of an imported template, as in `cxx::std::vector<S>`.

INTEROP-112 The copy and move traits that C++ computes for the instance follow the record. An `optional`, a `tuple`, a `variant` or a `pair` over a move-only record is itself move-only.

INTEROP-113 Among the types that are not supported as arguments, so that the instance cannot be completed, are these:

a. A class with a virtual base.

b. A generic with a pack parameter.

c. An ADT with a pack-expanded variant.

#### 3.2.3 Reference returns: ffi::ref and ffi::mref

INTEROP-114 A C++ reference return is written in Kairo only where Kairo defines a function that C++ declares. Table 5 in 3.2.3 lists the spellings.

TABLE 5. Reference returns: `ffi::ref` and `ffi::mref`

| C++ return | Kairo return |
|---|---|
| `T&` | `ffi::ref<T>` |
| `const T&` | `ffi::ref<const T>` |
| `T&&` | `ffi::mref<T>` |

INTEROP-115 `ffi::ref` and `ffi::mref` are legal only as the whole return type of one of these:

a. An out-of-line definition of an imported declaration (`fn Widget::at`, `fn ns::f`).

b. A method of a Kairo class that overrides an imported virtual.


INTEROP-116 Anywhere else than in INTEROP-115 such a type is `SC293E`:

a. On a parameter, a variable, a field, an alias or a generic argument.

b. Inside another type.

c. On a closure, and in an interface or an extension.

d. On a function that Kairo declares.


INTEROP-117 Any other name after `ffi::`, a missing argument list and more than one argument are `S092E`.

INTEROP-118 A name that a C++ header declares as a reference may stand only where `ffi::ref` is legal, and elsewhere it is `SC293E`. Such a name comes from `using IntRef = int&;`, a typedef or an alias template.

INTEROP-119 For a parameter written with a name of INTEROP-118, the report gives the mode that binds the same argument. The mode is `@inout` for `T&`, none for `const T&`, and `@move` for `T&&`.

INTEROP-120 A generic Kairo alias whose definition depends on its parameters is judged at each use.

INTEROP-121 A definition whose return disagrees with that of the C++ declaration, when either is a reference, is `SC294E`, with the right spelling as a fix-it.

INTEROP-123 The return of an override is compared as well, reference or not.

INTEROP-124 In the body, `return a` is written with no `&`. The operand `a` shall be an lvalue whose storage outlives the call, and for `ffi::mref` it can also be an xvalue.

INTEROP-125 Under INTEROP-124, each of these is `SC295E`:

a. A temporary.

b. A local that is not `static` or `thread`.

c. A by-value parameter.

d. A part of one of these that is reached with no pointer or reference step.


INTEROP-126 A call of such a function has the type of the reference: an lvalue of `T`, or an xvalue for `T&&`. `f() = x` and `&f()` therefore work, and `var y = f()` copies.

#### 3.2.4 Kairo definitions of functions that C++ declares

INTEROP-127 The module path of a file can be a C++ namespace. A plain free `fn` in such a file is a Kairo function there, and not the C++ function of that namespace.

INTEROP-128 The plain `fn` is `R091E` when a header declares a function in that namespace with the same C++ parameter types. The fix-it is the qualified name.

RATIONALE: The plain `fn` would be a second declaration of the C++ function.

INTEROP-129 The C++ parameter types decide the match of INTEROP-128. A `const` parameter of a class type is `const T&`, and a plain one of a `pub` function is `T`.

EXAMPLE: `pub fn twice(it: lib::Item)` is an overload beside a header's `twice(const lib::Item&)`.

INTEROP-130 An out-of-line definition that is attached to an imported declaration defines that C++ function.

EXAMPLE: `fn Widget::get(self)`, `fn ns::Widget::get(self)`, `static fn Widget::make()` and `fn ns::f(...)` are such definitions.

INTEROP-131 The parameter types of a definition of INTEROP-130 are those of the C++ declaration, and it is `noexcept` only when the declaration is.

INTEROP-132 Constructors, destructors, function templates and the members of class templates cannot be defined in this way. Such a definition is `SC116E`.

INTEROP-133 `fn ::gf(...)` is `S093E` (see KS-SYN-0001 1.0-w01 3.1.4), because a C++ global cannot be defined from Kairo by a rooted name.

### 3.3 Exposing Kairo to C++

#### 3.3.1 The two views of a module

INTEROP-134 A C++ file sees a Kairo module in two ways, which give the same declarations:

a. Through a header that `--emit-headers` writes.

b. Through `#include "foo.k"` in a file that `kcc` compiles (see 3.4).

#### 3.3.2 Headers

INTEROP-135 `--emit-headers=<dir>` writes one header for each module, `<dir>/<module path>.hh`, after Sema and only when there are no errors.

INTEROP-136 A header holds the `pub` declarations of the module in their namespaces, with what their `inline` and generic bodies need.

INTEROP-137 A header includes these headers:

a. Those of the modules that its declarations and bodies need.

b. The C and C++ headers that the module itself imports.


INTEROP-138 A file with no module path has no header (see KS-SYN-0003 1.0-w01 3.7.7), and neither has a module that defines nothing.

INTEROP-139 A C++ file can include `X.hh` also when the headers of two modules include each other.

INTEROP-140 A header that defines a `@relocatable` record refuses a C++ compiler other than clang.

#### 3.3.3 Names

INTEROP-141 The namespace of a declaration is the module path of its file. It is the same for whoever compiles, imports or includes the file (see KS-SYN-0003 1.0-w01 3.7).

INTEROP-142 The standard library is `::kairo::std`, which cannot collide with the `std` of C++.

INTEROP-143 The first segment of a module path stands at the global scope of C++. When that name is taken there, the namespace is renamed by appending `_`, repeated while the name is still taken. `main` is then `main_`.

INTEROP-144 Among the cases in which a name is taken are these:

a. It is a program entry point (`main`, `wmain`, `WinMain`, `wWinMain`, `DllMain`, `_start`).

b. A header that the Kairo files of the build import declares it at global scope as anything but a namespace.


INTEROP-145 The choice of INTEROP-143 is made once for each run of the compiler, so every object and every header of that run agrees on it. Kairo code is unaffected.

INTEROP-146 Names that begin with `__kairo_` are reserved. C++ code shall not declare such a name, or read or write a `__kairo_` member of a Kairo class.

INTEROP-147 Every Kairo declaration can be named from C++, so its name is one that C++ can spell (see KS-SYN-0004 1.0-w01 3.2).

INTEROP-148 C++ code sees `operator[]` for the safe forms of a subscript only.

#### 3.3.4 Declarations

INTEROP-149 C++ sees each kind of Kairo declaration as table 6 lists in 3.3.4.

TABLE 6. Declarations

| Kairo | What C++ sees |
|---|---|
| a function | a function in the namespace of the module, as INTEROP-150 states |
| a class or a struct | a class of the same name, as INTEROP-151 states |
| a struct that declares a constructor | also a reserved type and constructor, as INTEROP-155 states |
| any struct | a reserved public member template, as INTEROP-157 states |
| a union with no field default of its own | a union that is zeroed, as INTEROP-158 states |
| a record that declares no constructor, with an unset field | no default constructor, as INTEROP-162 states |
| a fixed array under a generic or a pointer | `::__kairo_arr<E, N>`, as INTEROP-166 states |
| `void` as a value, or a zero-sized type, field or array | as KS-TYP-0007 1.0-w01 5.1 states |
| a method | a member function |
| a method of an `extend` block | a static function of a companion struct, as INTEROP-169 states |
| a plain enum | an `enum class` over its underlying type |
| an ADT enum | a class, with a static factory for each variant (see 3.3.11) |
| `i32`, `i64`, `u8`, `f64`, `usize` | `std::int32_t`, `std::int64_t`, `std::uint8_t`, `double`, `std::size_t` |
| `*T` | `T*` |
| `T?` | `::builtin::Null<T>` (see 3.3.12) |
| a tuple `(A, B)` | `::builtin::Tuple2<A, B>`, as INTEROP-170 states |
| a lane vector (`__builtin_f32x4`) | the vector type of the target, as INTEROP-171 states |
| a lane mask (`__builtin_m32x4`) | a struct, as INTEROP-173 states |
| a function with a target attribute | the function, as INTEROP-174 states |
| `@inout x: T`, `@move x: T` | `T&`, `T&&` |
| a parameter or a field of type `fn(A) -> R` | `::__kairo_fn<R(A)>` |
| a `type` alias in a class | a member alias of the same name |
| a global built in place | a reference to its type, as INTEROP-175 states |

INTEROP-150 Under default flags a function is `noexcept`, unless it is `@unwind` or is written with `ffi "c"`.

INTEROP-151 A class or a struct declares its members in the order in which the compiler stores them.

INTEROP-152 The stored order is the order that leaves the least padding, for a record that is not `ffi`, `@packed`, `@align`, `@layout(declared)` or `@layout(c)`.

INTEROP-153 A generic class or struct is a class template, with its bodies in the header.

INTEROP-154 A struct stored in another order than declared is `SC394E` in the signature of an `ffi "c"` function, by value or through a pointer. The same holds for a struct that holds one by value at any depth.

INTEROP-263 A record that crosses an `ffi "c"` signature by value is passed and returned as C passes the struct of the same fields, on every target.

INTEROP-264 These records have no by-value form in the C ABI:

a. A record with a destructor that is not defaulted.

b. A record with a copy or move constructor of its own, a deleted one included and a defaulted one not.

c. A record with a virtual function.

d. A record with a base, a field or a payload that has no by-value form.


INTEROP-265 A record of INTEROP-264 is `SC516E` as a parameter or the result of an `ffi "c"` function. The same holds in the signature of a function pointer that such a function takes.

INTEROP-266 INTEROP-264 does not apply to a `@relocatable` record.

INTEROP-267 On a `*-windows-msvc` target, a `@relocatable` record with a destructor or with a copy or move constructor of its own is `SC516E` as a result. On a 64-bit one, a `@relocatable` record with a copy or move constructor of its own is `SC516E` as a parameter. So is one that only moves.

INTEROP-155 A struct that declares a constructor also has a public nested type `__kairo_mw`. A constructor takes a `__kairo_mw` and then one value for each stored field, in storage order.

INTEROP-156 For an array field, the constructor of INTEROP-155 takes one value for each element. Braces in Kairo build the struct through this constructor, and it runs no user code.

INTEROP-157 Any struct has a reserved public member template `__kairo_fmt_fields`, which the formatter of an f-string calls.

INTEROP-158 The default construction of a union with no field default of its own sets every byte to zero and runs no constructor of a field. The union is therefore not trivial.

INTEROP-159 Copy and move of the union of INTEROP-158 stay trivial, and it stays an aggregate. Its size and alignment are those of its fields.

INTEROP-160 When the first field of the union of INTEROP-158 is a scalar, pointer, nullable or plain enum, that field has the default. It is the active member in a constant expression.

INTEROP-161 Otherwise the union of INTEROP-158 has a reserved last member `__kairo_zero` that has the default.

INTEROP-162 A struct or class has no default constructor when it declares no constructor and has a field that can stay unset. Such a field is a `bool`, a mask, a safe pointer `*T`, a record or an array of these.

INTEROP-163 A record of INTEROP-162 declares `explicit R(R::__kairo_unset)`, a reserved constructor. The default constructor of the tag is explicit.

INTEROP-164 A record of INTEROP-162 also declares a constructor for its unset parts. It takes each base that can stay unset (whole), and then each field that can stay unset, in storage order.

INTEROP-165 A generic record whose argument alone leaves a field unset, and a C-linkage struct, keep the default constructor.

INTEROP-166 A fixed array that is a template argument of a Kairo generic, or the pointee of a pointer, is `::__kairo_arr<E, N>`. It is a record with one member `E v[N]` that has the size, alignment and layout of the array.

INTEROP-167 The record of INTEROP-166 converts implicitly from `E[N]`, binds to `const E (&)[N]`, decays to `E*` and indexes.

INTEROP-168 A top-level local, field or parameter is a raw `E[N]`, and the argument of an imported C++ template stays the raw array.

INTEROP-169 A method of an `extend` block is a static function of the companion struct `__kairo_ext_<Type>`, with the receiver as its first parameter.

EXAMPLE: `geo::vec::__kairo_ext_Vec2::len(&v)` calls such a method.

INTEROP-170 The fields of a tuple are `_0` and `_1`, in source order.

INTEROP-171 A lane vector is the vector type of the target for that lane type and size. It has the layout and passing rules of the C ABI of the target for it.

INTEROP-172 The alignment of a lane vector is that of the ABI, which is 16, 32 or 64 bytes on most targets.

INTEROP-173 A lane mask is a struct that holds the signed integer vector of its lane width and count.

INTEROP-174 A function with `@target("...")`, or in a file with `@set_file_target("...")`, has a target attribute that names its features. The compiler of the C++ side therefore applies its own check on a call.

INTEROP-175 A global built in place is a reference, `T &name;`, or `T const &name;` for a `const` global. Constant initialization binds it to storage that the defining translation unit owns.

INTEROP-176 The object of INTEROP-175 is built before `main` in the position of the global among the globals of the file, and destroyed after `main`.

INTEROP-177 `decltype(name)` of the global of INTEROP-175 is `T &`. The storage and the function that builds the object are not part of the header.

INTEROP-178 A `*T` parameter of a Kairo function is a `T*` that shall not be null.

INTEROP-179 Under `-fnonnull-safe-pointers` a C++ caller that passes `nullptr` has undefined behavior. `ffi "c"` and `@export` entry points are exempt.

#### 3.3.5 Visibility

INTEROP-180 A `pub` declaration is visible to C++. A `prot` one is visible to a C++ file of the same module that includes the `.k`.

INTEROP-181 Any other top-level declaration is left out, unless a visible `inline` or generic body names it.

RATIONALE: The C++ code compiles that body, so it sees what the body calls.

INTEROP-182 The members of a class are seen as follows:

a. A `priv` member is as a rule `private:`.

b. A `pub` member is `public:`.

c. A `prot` member is `protected:`, or `public:` when the file of the class is in a module.

d. A member with no modifier that is `priv` by default is `private:`, except an operator, which stays public.


RATIONALE: C++ has no word for a module.

#### 3.3.6 C names: @export

INTEROP-183 `@export("name")` on a function also defines the C function `name`, with no mangling, beside it. A C caller declares it and links against the object of the module.

INTEROP-184 On WebAssembly the name of INTEROP-183 is the export of the module as well.

INTEROP-185 `@export` stands on a free function with a body. A place that breaks one of these rules is `SC143E`:

a. It is at the top level of a file and has no `self`.

b. It is not a member of an extension.

c. It is not `main`.


INTEROP-186 The name is one string literal that is a C identifier and does not begin with `__kairo_` (`SC144E`). A second `@export` on one function is `SC144E`.

INTEROP-187 The function is not generic, `eval` or `async`, and has no panic set. Every parameter is passed by value.

INTEROP-188 For INTEROP-187, every parameter and the result is a C type:

a. `bool`, `f32`, `f64`, or an integer of at most 64 bits.

b. A pointer or a raw function pointer.

c. A plain enum that is neither generic nor zero-sized (see KS-TYP-0007 1.0-w01 5.1).


INTEROP-189 The result of an exported function may also be absent, `void` or `!`.

INTEROP-190 A function that breaks INTEROP-187 or the list of C types is `SC369E` at the part that fails.

INTEROP-191 Two exports of one name in a translation unit are `SC370E`. An export with the name of an `ffi "c"` function that the translation unit defines is `SC370E` too.

INTEROP-192 Across translation units the linker reports the duplicate symbol.

#### 3.3.7 Allocation from C++

INTEROP-193 In a header and in an included `.k`, every class, struct and ADT enum has class-scope `operator new` and `operator delete`. They have the array, aligned, `nothrow` and placement forms, and are bound to the global allocator of the program.

INTEROP-194 `new MyKairoType()` and `delete p`, with `p` a pointer to the type of the object itself, therefore pair with `@create` and `@destroy` in C++.

INTEROP-195 A global `operator new` that C++ code overrides never reaches a Kairo object.

INTEROP-196 A class with a virtual destructor frees through its own `operator delete` when C++ deletes it, through a base pointer or not.

INTEROP-197 Memory that follows the allocator of C++ uses `@cxx::new` and `@cxx::delete` (see KS-MEM-0002).

INTEROP-198 `@cxx::new` and `@cxx::delete` of a Kairo record use the allocator of INTEROP-193. Each therefore pairs with the C++ expression, arrays included: `@cxx::new` with a C++ `delete`, and a C++ `new` with `@cxx::delete`.

INTEROP-199 A record nested in a generic record or in a specialization of one, or nested as `priv` or `prot`, stays on the heap of C++. It is freed only by `@cxx::delete`.

#### 3.3.8 The global allocator

INTEROP-200 The global allocator is five C symbols. Their names, the order of their arguments and their types are fixed:

```c
unsigned char *kairo_global_alloc(size_t size, size_t align);
void           kairo_global_free(unsigned char *ptr, size_t size, size_t align);
bool           kairo_global_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
unsigned char *kairo_global_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
unsigned char *kairo_global_alloc_zeroed(size_t size, size_t align);
```


INTEROP-201 The runtime defines each of them weakly, and the file that writes `@global_allocator(A)` defines each strongly (see KS-TLC-0006 1.0-w01 3.2).

INTEROP-202 A C or C++ object may define them itself to supply the allocator. The Kairo files of the program are then compiled with `--global-allocator-set` (see KS-TLC-0002 1.0-w01 3.1.3).

INTEROP-203 The arguments and results of these functions have these properties:

a. `align` is a power of two, and `size` is never 0.

b. `kairo_global_free` gets the size and the alignment that the block was made with.

c. A failed allocation is a null return.

d. `kairo_global_resize` never moves the block, and returns `false` when it fails.

#### 3.3.9 Program handlers

INTEROP-204 The handlers of a program (see KS-TLC-0013 1.0-w01 3.1.41) are these C symbols:

a. `kairo_oom_handler(size, align) -> bool`.

b. `kairo_crash_handler(msg, len, code)`.

c. `kairo_signal_handler(msg, len, signal)`.


INTEROP-205 The link finds the crash and signal handlers of its objects, bitcode files and archives (see KS-TLC-0006 1.0-w01 3.2.9).

INTEROP-206 A handler that the link does not find, and every `@handler(oom)`, is stated with a flag:

a. `-D__KAIRO_OOM_HANDLER_SET__`, on every part and on the link.

b. `-D__KAIRO_CRASH_HANDLER_SET__`, on the link.

c. `-D__KAIRO_SIGNAL_HANDLER_SET__`, on the link.


INTEROP-207 A part compiled on its own that does not see a crash or signal handler needs the flag of INTEROP-206 too. Its own code then calls the handler.

INTEROP-208 With a `@handler(oom)`, a class-scope `operator new` of a Kairo type that takes no `std::nothrow_t` asks the handler and allocates again while the answer is true. A form that takes `std::nothrow_t` returns null and does not ask the handler.

#### 3.3.10 Generics and interfaces

INTEROP-209 A Kairo generic is a C++ template, with its body.

INTEROP-210 A header declares the instances that Kairo compiled as `extern template`, so a link against the objects of the module reuses them. C++ instantiates any other instance itself.

INTEROP-211 An included `.k` declares no such instance. The C++ side instantiates every instance that it uses, and the linker keeps one copy.

INTEROP-268 A C++ program that has a Kairo shared library and its written header, and no Kairo file, can use the values that the library returns. What the inline code of the header reads or calls is in the program or is exported by the library.

INTEROP-212 An `impl` bound on a generic function is a C++ constraint. Each interface `I` has a C++ concept `I_c` in the namespace of the interface, and the template requires it.

INTEROP-213 A call with a type that does not satisfy the bound is therefore rejected at the call.

INTEROP-214 A C++ class satisfies an interface by defining ordinary members with the signatures that the interface requires. It conforms with no Kairo declaration.

#### 3.3.11 Constructing variants

INTEROP-215 An ADT enum is a class in C++, and each variant has a public static factory. C++ writes `packet::Frame<int>::Burst(20, 4)` or `Res::Nothing()`.

INTEROP-216 The parameters of a factory are the fields of the variant, in declaration order and with their names.

INTEROP-217 The factory of a variant with no payload takes nothing, and is still called with parentheses.

INTEROP-218 The factories exist in a header and in an included `.k` only. They are inline, and they work at every instance of a generic enum.

INTEROP-219 Each factory is a member template with a defaulted parameter, so an expression that takes its address needs empty angle brackets: `&E::V<>`.

INTEROP-220 A factory has the name of its variant unless that name is taken in the class by one of these:

a. The name of the enum itself.

b. A type parameter.

c. A member that the class is written with.


INTEROP-221 A factory whose name is taken gets `_` appended, repeated while the name is taken. Variants whose names are free claim them first.

EXAMPLE: In `enum Node { Node {..}, Node_ {..} }` the factories are `Node__` and `Node_`.

INTEROP-222 No factory is written for these:

a. A pack-expanded variant.

b. A variant with an array field.

c. The result type of a panicking function.


INTEROP-223 A plain enum needs no factory: a variant is the enumerator `E::V`.

#### 3.3.12 Nullables

INTEROP-224 `T?` is the class template `::builtin::Null<T>`. `null` is the constant `::builtin::null`, the one value of the type `::builtin::null_t`.

INTEROP-225 `Null<T>` has a constructor from `null_t` and one from `T`, and a member `is_null()`.

EXAMPLE: C++ code writes nullables as follows:

```cpp
::builtin::Null<int> a = ::builtin::null;   // Kairo: var a: i32? = null
::builtin::Null<int> b = 5;                 // Kairo: var b: i32? = 5
```

#### 3.3.13 Panics

INTEROP-226 Kairo code never throws (see KS-ERR-0001). A function with a panic set returns its result by value, and is `[[nodiscard]]`.

INTEROP-227 C++ inspects the result with free function templates of the namespace `::builtin`, which table 7 lists in 3.3.13.

TABLE 7. Panics

| Helper | Result |
|---|---|
| `::builtin::ok(p)` | true when `p` holds a value |
| `::builtin::value(p)` | the value, valid only when `ok(p)` |
| `::builtin::is<E>(p)` | true when `p` holds an error of the type `E` itself |
| `::builtin::error<E>(p)` | the error, as `E&`, valid only when `is<E>(p)` |
| `::builtin::site(p)` | where the error was raised: a file, a line and a column |

INTEROP-228 `::builtin::value_or_throw(p)` converts a result into an exception on the C++ side. It returns the value, or throws `::builtin::panic_error<E>` for the error type that the result holds.

INTEROP-229 `panic_error<E>` derives from `::builtin::panic_error_base`, which derives from `std::exception`. Its `error` member holds the Kairo error value.

INTEROP-230 `what()` is the message of the `op panic` of the error, where it has one, followed by its type and location.

EXAMPLE: `-1 is out of range [RangeError at app.k:59:9]` is such a text.

INTEROP-231 `value_or_throw`, `panic_error` and `panic_error_base` exist only where the C++ is compiled with exceptions.

#### 3.3.14 Iteration and data()

INTEROP-232 A Kairo record with an iteration `op in` has `begin()`, `end()`, `iterator` and `const_iterator` in C++. A C++ range `for` therefore walks its `op in`.

INTEROP-233 `*it` is the element when `op in` yields `*T`, and `end()` returns a sentinel. The iterator is an input iterator that owns the generator.

INTEROP-234 A record with `c_ptr()` and `size()` has `data()`.

INTEROP-235 Public `begin` and `end` methods of the record itself are `_begin` and `_end` in C++, with a warning.

#### 3.3.15 ABI

INTEROP-236 Kairo uses the C++ ABI of the target (see KS-TLC-0010 1.0-w01 3.2). An `ffi "c"` declaration has C linkage.

KS-TLC-0006 1.0-w01 3.2.8 specifies the checks that a link makes on Kairo objects.

### 3.4 Driver kcc

#### 3.4.1 Compiling a mixed program

INTEROP-237 `kcc` is the driver of the toolchain for clang command lines, and under it a C++ file may `#include "foo.k"`.

INTEROP-238 A mixed program of `main.cc` and `foo.k` is built in these steps:

a. Clang compiles `main.cc`. At `#include "foo.k"` it receives the C++ view of `foo.k`, from the tree that the same build analyzed.

b. The Kairo pipeline compiles `foo.k`.

c. The objects are linked with those of the builtin library, the standard library and the runtime.

#### 3.4.2 Including a .k file

INTEROP-239 The include takes the ordinary include path of clang, so it may stand inside `#if`.

INTEROP-240 The same `.k` twice in one C++ translation unit is included once.

INTEROP-241 The included text is not subject to macro expansion: a `#define add` of the C++ file cannot rewrite a Kairo name.

INTEROP-242 The included text has no explicit instantiation: the C++ file instantiates implicitly, and the linker folds the copies. This holds across objects that are compiled separately.

INTEROP-243 Under `-E` the output is valid C++ that rebuilds the same program.

INTEROP-244 Among the cases in which an include is refused, with one error at the include, are these:

a. The file is not part of the build.

b. The including file is not C++ or Objective-C++.

c. The dialect of the including file is lower than C++20.


INTEROP-245 `#include "foo.k"` belongs to a C++ file that `kcc` compiles. Each of these is `R070E`:

a. A header that Kairo imports with `ffi import` and that includes a `.k`, directly or through its own includes.

b. An `ffi import` that names a `.k` itself.


INTEROP-246 The rest of a header of INTEROP-245 is still imported.

#### 3.4.3 Discovery and outputs

INTEROP-247 Before the Kairo files run, every C++ and Objective-C++ input is scanned for `.k` includes.

INTEROP-248 Quoted includes are followed recursively. They are resolved through the directory of the including file, then `-iquote`, then `-I`.

INTEROP-249 Each `.k` that is found and that the command line does not name joins the build. It is analyzed, compiled and linked when the run links, and never written to `-o`.

INTEROP-250 The scan ignores conditions, so a `.k` behind `#if 0` is still built.

INTEROP-251 The scan misses an include that is spelled through a macro, which is then refused as not part of the build.

INTEROP-252 When an included `.k` is found, every Kairo input runs through Sema even if the action stops earlier for C++ (see KS-TLC-0002 1.0-w01 3.1.4).

INTEROP-253 The C and C++ inputs are compiled after every Kairo file.

#### 3.4.4 The kcc driver

INTEROP-254 `kcc` translates a clang command line into the flags of `kairo`, as table 8 lists in 3.4.4.

TABLE 8. The kcc driver

| Input | Becomes |
|---|---|
| a clang option that `kairo` has a flag for | that flag |
| any other clang option | `--cxx-flags=<word>`, as INTEROP-255 states |
| `-Xkairo <word>` | one `kairo` word, untranslated |
| no `-std=` | `--cxx-std=c++23` |
| `-c`, `-S`, `--emit` | `--emit-scope=inputs` |
| always | `--kairo-lib` |
| the option `-###` | each compile line, then the link line |
| `-emit-llvm` with `-S` or `-c` | `--emit=llvm-ir` or `--emit=llvm-bc` |

INTEROP-255 A clang option that `kairo` has no flag for reaches the C and C++ compiles. When the option also asks something of the link, the link follows it.

EXAMPLE: `-pthread` adds the thread library to the link, and `-funroll-loops` reaches the compiles only.

INTEROP-256 The target and the sysroot are those of `kairo` and not those of the host: `kcc` is not the `clang++` of the host.

INTEROP-257 The default dialect is C++23. A user may go lower, down to C++20, which an included `.k` requires.

INTEROP-258 `--version` prints the banner of clang with `kcc-` joined to its first word and the version of `kcc` after it.

RATIONALE: Build systems that look for `clang version` then recognize it.

INTEROP-259 Under `--driver-mode=cl`, or a program name that ends in `-cl`, `kcc` reads the line with the options of clang-cl.

INTEROP-260 `-Wl,` and `-Xlinker` words are linker inputs. A line with no other input runs the link of the target with only those words.

INTEROP-261 A C++ file that includes Kairo sees `i256` and `u512` as `_BitInt(256)` and `unsigned _BitInt(512)`.

INTEROP-262 Separate compilation works as with clang.

INTEROP-269 A call of imported C++ functions is `SC517E` when C++ prefers a template that Kairo cannot call, such as one with a parameter of type `typename X<T>::type`.

INTEROP-270 C++ code can call `c_str()` on a Kairo `string`.

EXAMPLE: `kcc -c x.cc; kcc -c y.k; kcc x.o y.o -o main` builds a program in three runs.

KS-TLC-0002 1.0-w01 3.1.5 specifies `--emit-scope=inputs`, and KS-TLC-0002 1.0-w01 3.1.6 specifies `--kairo-lib`.
