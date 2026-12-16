# Calling C and C++ from Kairo

## Calling C/C++ from Kairo

Import a C or C++ header with the [`ffi` directive](../modules/imports.md#ffi-header-imports). The compiler parses the header, extracts declarations, and makes them available as native Kairo symbols. No wrapper code is required.

```kairo
// main.k
ffi "c++" import "my_code.hh";

fn main() {
    var obj = MyClass("Kairo")
    obj.greet()
    my_function(42)
}
```

A library can hand a header's names to its users: `pub ffi "c++" import "my_code.hh"` re-exports them through the module ([Visibility on Imports](../modules/imports.md#visibility-on-imports)).

Given this C++ header:

```cpp
// my_code.hh
#include <string>
#include <iostream>

class MyClass {
public:
    MyClass(const char *name) : name(name) {}
    void greet() const { std::cout << "name = " << name << std::endl; }
private:
    std::string name;
};

inline void my_function(int x) {
    std::cout << "Hello from C++! x = " << x << std::endl;
}
```

Build and run:

```sh
kairo main.k -o main
./main
```

```
name = Kairo
Hello from C++! x = 42
```

> [!NOTE]
> `ffi "c++"` invokes the pinned Clang's frontend internally to parse the header. All exported declarations (functions, classes, enums, templates) become available in Kairo's scope with their original names and signatures. No code generation or binding step is visible to the user.

Kairo, not clang, decides which declaration a call means. Overload ranking, argument-dependent lookup, template specialization selection and `requires` / SFINAE constraints on imported declarations are all resolved by Kairo's own semantic analysis, with C++'s rules (so a Kairo and a C++ caller of the same overload set get the same answer). Clang is asked for exactly two things: to complete the instance of an imported class template (`cxx::std::vector<i32>` gets its members from clang's instantiation), and to deduce the template arguments of an imported function-template candidate. Everything it is asked is an answer about one declaration, never a choice between several.

An imported function's trailing defaults are left out of the call and applied by C++. A named argument after an omitted defaulted parameter passes that parameter its default's value, when the header's default is a constant: an integer, an enumerator, a `bool`, a `float` or `double`, a null pointer, or a `constexpr` read. A default that is not a constant (a call, a string, one that depends on a template parameter) has no value to pass, and naming a later parameter is an error (SC107E) with a note showing the default; pass the earlier ones explicitly. See [Functions](../expressions/functions/parameters.md#defaults-on-imported-c-functions).

### Operators on C++ types

Using an operator on C++ types follows C++ lookup:

- **Member operators:** `a.operator+(b)`.
- **Free operators:** found by argument-dependent lookup in the operands' namespaces, across every header that reopens that namespace.
- **Hidden friends** (`friend bool operator==(...)` defined inside a class): found through either operand's class.
- **Operator templates:** chosen by C++'s partial ordering.
- **Member and free operators together:** ranked as C++ ranks them: `ss << f.rdbuf()` calls `operator<<(basic_streambuf*)`, and `oss << n` with `n: usize` calls the member `operator<<(unsigned long)`.
- **C++20 rewrites:** when an operand is a C++ type and no `!=` takes the operands, `a != b` is `!(a == b)`; `<` and the other relational operators fall back to `<=>` the same way. Kairo types keep Kairo's own rule: `!=` is derived from `op ==` only when the type declares no `op !=`. See [Derived comparisons](../abstraction/operator-overloading.md#derived-comparisons).

An imported C++ comparison operator keeps the result type it declares. `a == b` on a class whose `operator==` returns `int` has type `i32`, and one that returns a proxy class has that class as its type; neither is converted to `bool`, and a result that is not `bool` does not convert to `bool` implicitly. The rule that a comparison returns `bool` applies to operators declared in Kairo.

Unary `*` on an imported C++ class calls its `operator*`, which is how C++ iterators and smart pointers are read.

### Argument conversions

Declare a C function with the types its header uses: `ffi "c" { fn labs(x: ctypes::long) -> ctypes::long }`, with `import std::ctypes`. The declaration is then the C library's own on every target. A value declared as `ctypes::longlong` calls `f(long long)` over `f(long)`, also on targets where both are `i64`.

C and C++ signatures are judged by Kairo's conversion rules, with one addition: a fixed-width integer argument widens into a `size_t`, `ptrdiff_t`, `uintptr_t` or `intptr_t` parameter, and a `usize`/`isize` argument widens into a fixed-width one, whenever that is lossless on every 32- and 64-bit target. `n: u32` passes to a `size_t` directly on 32- and 64-bit targets; `n: u64` needs `as usize`. See the [Conversion Lattice section 4.1](../conversions/conversion-lattice.md#41-the-cc-boundary).

C++'s own implicit conversions do not apply by default: an argument C++ would convert through a converting constructor or conversion operator (a string literal to a `std::string` or a class with a `const char*` constructor, an `A` to a `B(const A&)`) is an error whose fix-it writes ` as T`. `-fcxx-implicit-conv` lets C++ apply that one conversion at calls, initialisations and returns that cross into C++. `-fimplicit-conv` governs only Kairo's own conversions and does not turn this on.

### Tags and ordinary names

C and C++ keep struct, class, union and enum names (tags) apart from variables, functions and typedefs, so a header can declare both under one name. glibc does: `struct timezone` in `<sys/time.h>` and `extern long timezone` in `<time.h>`. As in C++, the plain name means the ordinary declaration:

```kairo
ffi "c++" import "time.h"
ffi "c++" import "sys/time.h"

fn example() {
    var west: i64 = timezone      // the variable
}
```

The struct is still the type of everything that uses it, such as `gettimeofday`'s second parameter. To name it yourself, declare it with a bodiless `ffi` struct, which refers to the header's `struct timezone` instead of declaring a new type:

```kairo
ffi "c++" import "time.h"
ffi "c++" import "sys/time.h"
ffi "c" struct timezone

fn now(tv: unsafe *timeval, tz: unsafe *timezone) -> i32 {   // the struct
    var west: i64 = timezone                                  // still the variable
    return gettimeofday(tv, tz)
}
```

In a type, `timezone` is then the struct; in an expression, it is still the variable. `class` and `union` work the same way. Without a matching struct in the imported headers, `ffi "c" struct T` is an ordinary forward declaration.

A function or variable that a header defines without `inline` belongs to the files that import the header: each one defines it, as each C++ file that includes it does, and a file that uses it through another module does not. If two files import such a header, the link reports a duplicate symbol. Mark the definition `inline`, or import the header from one file.

`typedef struct X X` is one type, not two names. Two different variables or typedefs under one name, which C++ only allows through inline namespaces, are an error where the name is used, not at the import: `ambiguous import: '{name}' names more than one non-function symbol` (R016E), with a note at each candidate.

A typedef of a C++ type Kairo cannot represent (`typedef int S::*MP`) is one type with that type however it is reached: a value of `MP` passes where a header or a template instance expects `int S::*`, and the reverse. Diagnostics name the typedef the header wrote.

---

## The `ffi` Keyword

`ffi` controls linkage and name mangling. It is written on a declaration.

> [!NOTE]

```kairo
// C++ linkage: name mangling, overloading, classes, templates all permitted
ffi "c++" fn compute(x: i32) -> i32 {
    return x + 1;
}

// C linkage: no name mangling, same restrictions as extern "C" in C++
ffi "c" fn add(x: i32, y: i32) -> i32 {
    return x + y;
}
```

`ffi "c"` follows the same rules as `extern "C"` in C++: no classes, no overloading, no templates. `ffi "c++"` follows the same rules as `extern "C++"`: full C++ feature set, Itanium or MSVC mangling depending on the target.

The language string is matched without case: `ffi "C"` is `ffi "c"`, and `ffi "c++"` may also be written `"cpp"` or `"cxx"`.

Name mangling is covered in [ABI Contract & Verification](abi.md#name-mangling).

---

An `ffi "c"` function cannot be generic (SC369E): a C function is one symbol, and a generic function is one per instance.

## Macro constants

```c
// limits.h
#pragma once
#define BUF_SIZE 4096
#define FLAGS (FLAG_A | FLAG_B)
#define FLAG_A 0x1
#define FLAG_B 0x4
#define TIMEOUT_MS (30 * 1000L)
```

```kairo
ffi "c" import "limits.h"

var buf: [u8; BUF_SIZE!]
var flags = FLAGS!              // 5, an i32: the type C gives the macro
var timeout: i64 = TIMEOUT_MS!  // converts as an unsuffixed literal does

eval if BUF_SIZE! >= 1024 {
    fn big_buffers() -> bool { return true }
}
```

`NAME!` reads an object-like C macro as an integer constant, in a file that imports a header with `ffi`. The value is the one C computes for the macro on the target: literal suffixes and radixes, integer promotions, unsigned wraparound, casts to integer types, enumerators and `?:` all follow C, and a `long` is 32 bits on Windows. A name the macro's body uses may be defined later in the header.

A macro constant has the C macro's type (`int` is `i32`, `unsigned long` on Linux is `u64`). Where the context names a type, it converts as an unsuffixed literal does and must fit. It works anywhere a constant does: an `eval` constant, an array length, a generic value argument, a `match` pattern and an `eval if` condition.

A file reads only the macros its own `ffi` imports define, with the headers they include. The last `#define` or `#undef` of the name in those headers decides, as it does for C code that includes them. The target's predefined macros and `-D` macros are not read; test them with [`defined!`](../compile-time/macros/builtin.md#conditional).

A macro that is not an integer constant is an error at the use, with a note at its `#define` and the reason: a function-like macro, a floating or string value, an empty body, or arithmetic C rejects in a constant, such as a division by zero or a signed overflow. A use in an `eval if` branch that is not taken reports nothing.

A Kairo macro whose body writes `NAME!` reads the C macro where it is used, from the using file's headers. To give other modules a C macro's value, declare it as an `eval` constant:

```kairo
ffi "c" import "limits.h"

pub eval BUFFER_SIZE: usize = BUF_SIZE!
```

---

## Namespace Mapping

`std` means different things on the two sides of the boundary. The mapping is fixed:

| Spelling | On the Kairo side | On the C++ side |
|---|---|---|
| `std::` | Kairo's standard library | C++'s standard library |
| `cxx::std::` | C++'s standard library | - |
| `kairo::` | - | Kairo's own namespace, including its standard library |

From Kairo, the C++ standard library is always reached through `cxx::std::`:

```kairo
ffi "c++" import "vector"

fn example() {
    var v: cxx::std::vector<i32>
    v.push_back(42)
}
```

Kairo's standard library lands inside `namespace kairo`, which is why a C++ translation unit sees Kairo's library under `kairo::` and its own under the unqualified `std::` it already uses. Nothing is renamed on the C++ side. Your own code lands in its module's namespace, the files you compile included, or, for a file outside every search directory, in a namespace named after the file's stem. See [Modules](../modules/README.md#module-paths-are-c-namespaces).


### Subclassing a C++ class in Kairo

A Kairo class derives a C++ class with `derives` and overrides its virtual methods with `override`. C++ code that receives the object by base reference or pointer calls the Kairo override through the class's vtable. An abstract C++ class works as a base: the Kairo class overrides each pure virtual method.

```cpp
// shape.hh
#pragma once
class Shape {
public:
    virtual ~Shape() = default;
    virtual double area() const = 0;
    virtual int sides() const { return 0; }
};
double report(const Shape& s);
```

```cpp
// report.cpp
#include "shape.hh"
double report(const Shape& s) { return s.area() + s.sides(); }
```

```kairo
// main.k
import std::io::println
ffi "c++" import "shape.hh"

class Square derives Shape {
    var side: f64

    fn Square(self, side: f64) {
        self.side = side
    }

    override fn area(const self) -> f64 = self.side * self.side
    override fn sides(const self) -> i32 = 4
}

fn main() {
    var s = Square(3.0)
    println(f"{report(s)}")
}
```

```sh
kairo main.k report.cpp -o app
./app                      # 13
```

`report` is defined in C++ and calls `area` and `sides` on a Kairo object; the output is 9 plus 4. The reverse direction, a C++ class that derives a Kairo class, is in [Subclassing a Kairo class in C++](exposing.md#subclassing-a-kairo-class-in-c).

### A class a header only declares

A header can declare a class and leave its definition to a C++ file. Kairo sees an incomplete class: it holds it through a pointer and passes it to the functions the header declares for it, and the linked C++ file defines the class.

```cpp
// counter.hh
#pragma once
class Counter;
Counter* make_counter();
int bump(Counter* c);
void free_counter(Counter* c);
```

```cpp
// counter.cpp
#include "counter.hh"
class Counter { public: int n = 0; };
Counter* make_counter() { return new Counter(); }
int bump(Counter* c) { return ++c->n; }
void free_counter(Counter* c) { delete c; }
```

```kairo
// main.k
import std::io::println
ffi "c++" import "counter.hh"

fn main() {
    var unsafe *c = make_counter()
    unsafe bump(c)
    println(f"{unsafe bump(c)}")
    unsafe free_counter(c)
}
```

```sh
kairo main.k counter.cpp -o app
./app                      # 2
```

### Defining a function a header declares

A C++ header can declare a function in a namespace and leave its body to the Kairo file. Write the definition at file scope with the qualified name, the same form as an [out-of-line method](../types/classes/out-of-line.md):

```cpp
// x.h
#pragma once
namespace lib {
struct Item { int v; };
namespace detail { int twice(const Item& it); }
}
```

```kairo
ffi "c++" import "x.h"

fn lib::detail::twice(const it: lib::Item) -> i32 {
    return it.v * 2
}
```

The object file exports `lib::detail::twice(lib::Item const&)`, and a C++ file that includes `x.h` links against it. The parameter and return types must match the declaration: a different return type is R037E, and a qualified name that matches no declaration is R031E. Types from the header are named with their namespace (`lib::Item`). A `module lib { module detail { ... } }` block does not reopen the C++ namespace: inside it `lib::Item` is R025E. A file inside a search directory at `lib/detail.k` has the module path `lib::detail`, so its functions land in that namespace. The qualified form defines the header's function there too. A plain `fn twice(const it: lib::Item) -> i32` in that file has the C++ signature of the header's declaration without being its definition, which is R091E, with the qualified name as the fix-it. The C++ parameter types decide the match: a `const` parameter of a class type is `const T&`, and a plain one of a `pub` function is `T` (see [How `x: T` is passed](../expressions/functions/parameter-modes.md#how-x-t-is-passed)). So `pub fn twice(it: lib::Item)` is `twice(lib::Item)`, a Kairo overload beside the header's `twice(const lib::Item&)`, and R091E against a header that declares `twice(lib::Item)`. See [Modules](../modules/README.md#module-paths-are-c-namespaces). A C++ global function (no namespace) cannot be defined from Kairo.

The definition has the exception specification of the C++ function the header declares: a C++ exception passes through it unless the header says `noexcept`, with no `@unwind` needed, and one that reaches a `noexcept` definition terminates the program.

```cpp
// lib.h
#pragma once
namespace lib {
int parse(int x);            // may throw
int size(int x) noexcept;
}
int checked(int x);          // throws for a negative x
int call_parse();
```

```kairo
ffi "c++" import "lib.h"

fn lib::parse(x: i32) -> i32 {
    return checked(x)        // the exception passes through: lib.h has no noexcept
}

fn lib::size(x: i32) -> i32 {
    return x * 2             // noexcept, as lib.h declares it
}

fn main() -> i32 {
    return call_parse()
}
```

```cpp
// lib.cpp
#include "lib.h"
#include <cstdio>

int checked(int x) {
    if (x < 0) throw x;
    return x;
}

int call_parse() {
    try {
        return lib::parse(-1);
    } catch (int e) {
        std::printf("caught %d\n", e);
        return 0;
    }
}
```

Built with `kairo main.k lib.cpp -o app`, the program prints `caught -1` and exits 0.

### Moves out of a `T&` or `T*`

A C++ `T&` or `T*` parameter borrows its argument. C++ can still move out of one with nothing in the signature showing it, so the compiler reads the callee's body when the header you import by name contains it: if the body binds the argument to a `T&&`, directly or through a function it passes the argument on to, the argument is moved-from after the call.

```kairo
ffi "c++" import "steal.h"   // template <class T> void steal(T &b) { T sink = std::move(b); }

var h = Res(7)
steal(&h)                    // h is moved-from: the body moves it out
h.id                         // compile error: h is used after being moved
```

A body the compiler cannot read (defined in a `.cpp` file, a virtual call, a call through a pointer) is taken at its worst: the argument is moved-from after the call, and the error's note names the call and why it could not be read. This is `-fstrict-cxx-moves`, on by default. `-fno-strict-cxx-moves` assumes such a call does not move, and `--print-unchecked-assumptions` lists each assumption. A call into the C++ standard library that ships with the toolchain (libc++, and the C library), whose out-of-line functions have no visible body, is assumed not to move under either setting and is listed, so `std::getline(&f, &line)` in a loop compiles under strict too. A standard library function whose body is visible and moves the argument, such as `std::swap`, still moves it.

A C++ copy constructor, move constructor or destructor that is private or protected cannot be called from Kairo: copying such a value is SC182E, and a value of a type whose destructor is not public is an error as for a deleted one. A Kairo class deriving from it may call a protected one.


> [!NOTE]
> `inline "c++"` and `inline "c"` blocks are not supported: writing one is a compile error (S095E), and `inline "asm"` inside `unsafe` is the only inline foreign block. Use `ffi "c++"` to import declarations and call them as ordinary Kairo symbols. The older `__inline_cpp("...")` form is likewise removed.

---

## Inline ASM

For cases where you need to embed hardware-specific instructions, use `inline "asm"` blocks. Kairo uses the extended assembly syntax (outputs, inputs, and clobbers) to allow safe interaction between assembly and Kairo variables.

> [!NOTE]
> Not yet: an `inline "asm"` block parses and type-checks, but code generation does not emit it. A program containing one stops with an internal compiler error (`EmitIR: inline foreign block; not emitted yet`). The examples below show the intended syntax.

```kairo
fn get_timestamp() -> u64 {
    var low: u32
    var high: u32

    // The syntax follows: "instruction" : outputs : inputs : clobbers
    unsafe {
        inline "asm" {
            "rdtsc"
            : "=a"(low), "=d"(high)
            :
            :
        }
    }

    return (high as u64 << 32) | (low as u64)
}

fn syscall_example(fd: i32, buf: *u8, len: usize) -> isize {
    var ret: isize
    unsafe {
        inline "asm" {
            "syscall"
            : "=a"(ret)
            : "a"(1), "D"(fd), "S"(buf), "d"(len)
            : "rcx", "r11", "memory"
        }
    }
    return ret
}
```

### Constraints and Safety

- **Volatile**: the `volatile` modifier (`inline "asm" volatile { ... }`), meant for assembly with side effects the optimizer might otherwise remove, is not accepted yet: the parser rejects it (S056E).
- **Clobbers**: Always list registers modified by the assembly (like `memory` or specific registers) to prevent the [Tether analysis](../memory/tether/internals.md#cc-interop) and LLVM from making incorrect assumptions about the state of the machine.
- **Unsafe**: Assembly code is inherently unsafe and must be inside an `unsafe` block or an unsafe function (SC296E otherwise); it is wrapped in an [`unsafe` block](../memory/unsafe.md#unsafe-blocks) to indicate that the programmer is responsible for ensuring the correctness of the assembly.

---

## Pointers and References

Kairo's [pointer model](../memory/pointers.md) distinguishes safe pointers (`*T`, non-nullable, tracked) from raw pointers (`unsafe *T`, no tracking). A C/C++ pointer parameter (`T*`) imports as `unsafe *T`, and a safe `*T` does not convert to it. The argument is made with `unsafe &x`, which is allowed anywhere, or with a cast such as `p as unsafe *T`, which needs an [unsafe context](../memory/unsafe.md#when-unsafe-blocks-are-required). The compiler does not check what the C/C++ side does with the pointer.

C++ reference *parameters* (`T&`, `const T&`, `T&&`) are not pointers. They map to Kairo's parameter modes (`@inout x: T`, `x: T`, `@move x: T`). See [Parameter passing modes](../expressions/functions/parameter-modes.md).

So an argument to a non-const `T&` parameter is marked `&x`, as for any `@inout` parameter, and is passed by reference: nothing is copied or moved, and an object of a class derived from `T` binds too. A bare `x` is an error (SC097E) with a fix-it that adds the `&`. A safe `&x` is the marker, so `pick(&x)` calls `pick(int&)` over `pick(int*)`; `pick(unsafe &x)` passes the raw pointer and calls `pick(int*)`.

An array reference follows the same rule: `T (&)[N]` takes `&arr` (an `@inout` parameter), and `const T (&)[N]` takes `arr` bare, like any `const T&`. When `N` (and `T`) are template parameters they are deduced from the Kairo `[T; N]`, so one shim serves every buffer size:

```cpp
template <size_t N>
long k_recv(int fd, uint8_t (&buf)[N], size_t off);          // fills buf
template <size_t N>
long k_send(int fd, const uint8_t (&buf)[N], size_t len);    // reads buf
```

```kairo
var rbuf: [u8; 8192]
var n = k_recv(fd, &rbuf, 0)     // N = 8192
k_send(fd, rbuf, n as usize)     // const reference: no &
```

```kairo
ffi "c++" import "sstream"

var f = cxx::std::istringstream(cxx::std::string("a\nb\n"))
var line = cxx::std::string()
while cxx::std::getline(&f, &line) as bool {   // istream&: f is borrowed, not moved
    // ...
}
```

### Function objects

An object of a C++ class with `operator()` (a lambda's closure type, `std::function`, `llvm::function_ref`) is called as `f(args)`. The call is resolved over the class's `operator()` overloads as C++ resolves it: a const object picks the const overload, and the arguments pick among the rest. The object itself is not moved by the call. Through a pointer, call `(*p)(args)`; a pointer to a function object is not itself callable.

### Calls that return a reference

A call that returns a C++ reference, such as `v.at(i)`, `*p`, or `cout << x`, is usable directly as an operand and as the target of an assignment:

```kairo
ffi "c++" import "vector"

fn main() {
    var v: cxx::std::vector<i32>
    v.push_back(1)

    v.at(0) = 3             // assign through int&
    v.at(0) += 2            // compound assignment
    var x = v.at(0) + 1     // operand
}
```

An override of a C++ virtual must return what the virtual returns; a mismatch is SC294E with the C++ type as a fix-it.

A C++ `operator[]` that returns by value gives a temporary: `c[0] = x` on it is an error. One that returns a reference is a place. `std::pair` of a move-only Kairo class is move-only: it moves, and copying it is SC182E. `std::optional`, `std::tuple`, `std::variant` and `std::expected` of a move-only Kairo class are move-only too: they move, and copying one is SC182E. A `std::span` of one is a view and copies. A field of a temporary (`f().x`, `v[0].x` through a by-value `operator[]`) is not assignable, and its address cannot be taken.

Such a call is an lvalue of the referenced type (an xvalue for `T&&`): `&v.at(0)` is a `*i32`, and `var x = v.at(0)` copies. Editor hovers show these functions with the return spelling a Kairo definition uses, `-> ffi::ref<i32>`. To define or override a C++ function that returns a reference, see [Reference returns from C++](../expressions/functions/parameter-modes.md#reference-returns-from-c).

See [Reference returns from C++](../expressions/functions/parameter-modes.md#reference-returns-from-c) for how these calls are typed.

### Safe variable, unsafe pass

```kairo
import std::io
ffi "c++" import "my_code.hh";

fn main() {
    var x = 41

    // add_one(&x)         // error: a safe '*i32' does not convert to 'unsafe *i32' (SC063E)
    add_one(unsafe &x)     // a raw pointer to x; the caller owns the memory contract

    io::println(f"x = {x}")  // x = 42
}
```

`unsafe &` creates a [raw pointer](../memory/pointers.md#creating-raw-pointers) from a safe binding. The compiler relinquishes tracking for that pointer, and the caller is responsible for lifetime and aliasing correctness. It needs no unsafe context, so the call above needs no `unsafe` block. Writing one is allowed and changes nothing: `unsafe { add_one(unsafe &x) }` and the expression form `unsafe add_one(unsafe &x)` are the same call. The `unsafe` prefix makes its operand an unsafe context and does not select an overload; see [`unsafe` as an expression](../memory/unsafe.md#unsafe-as-an-expression).

### Heap value, raw pass

`@create` returns a safe `*T`, never a raw one, so `var x: unsafe *i32 = @create i32(41)` is an error (SC028E). A heap value passed to C/C++ is converted at the call, inside `unsafe`:

```kairo
import std::io
ffi "c++" import "my_code.hh";

fn main() {
    var *x = @create i32(41)
    unsafe { add_one(x as unsafe *i32) }
    io::println(f"x = {*x}")  // x = 42
}
```

Passing the safe `*i32` straight to an `int*` parameter is a no-matching-overload error (SC063E).

> [!WARNING]
> `unsafe *T` pointers can be null. Dereferencing a null `unsafe *T` is undefined behavior. The compiler will not insert a null check.

### Pointers to const arrays

A C pointer to a const array, `const int (*)[2]`, imports as `unsafe *const [i32; 2]`. The const belongs to the pointee, so it holds for every value of that type: a result, a parameter and a field alike.

```kairo
ffi "c" import "grid.h"   // const int (*ca_rows(void))[2];

fn main() -> i32 {
    unsafe {
        var unsafe *p = ca_rows()
        // (*p)[0] = 3                          // error SC071E: a write through a pointer to const
        // var m: unsafe *[i32; 2] = ca_rows()  // error SC028E: the conversion drops const
        return (*p)[0] + (*p)[1]
    }
}
```

Since 0.3.4, a write through such a pointer is SC071E. Converting it to `unsafe *[i32; 2]` is SC028E too: only a cast drops the const, `as unsafe *[i32; 2]`, as it does for any const object. The cast takes the write out of the compiler's view, so the C side must allow it.

### Strings and `const char*`

C's `char` is [`std::c_char`](../basics/primitives/README.md#cs-char-stdc_char), so a C++ `const char*` is `*const c_char` in Kairo, and back: a function returning one can be stored, compared with `&null`, indexed and passed on to any C or C++ parameter of that type. `char`, `signed char` and `unsigned char` are three types, as in C++, so a header that overloads on them gives three Kairo overloads (`c_char`, `i8`, `u8`). Likewise `wchar_t`, `char16_t` and `char8_t` are `c_wchar`, `c_char16` and `c_char8`, so `f(wchar_t)` beside `f(int)` is two overloads, and a `const wchar_t*` is `*const c_wchar`.

A string **literal** passed to an imported C or C++ function's `const char*` parameter (`*const c_char`, safe or `unsafe`) is the C string itself: the compiler passes the literal's static, NUL-terminated bytes, and no `string` is made. The same holds for a `const unsigned char*` (`*const u8`) parameter and for the `...` of a variadic C function such as `printf`. The parameter must be `const`: a literal's bytes are read-only, so a `char*` parameter does not take one.

Any other [`string`](../basics/primitives/README.md#strings) passes its bytes with `s.c_str()`, which returns `unsafe *const c_char`. It costs nothing: a Kairo string keeps a NUL after its last byte, a literal's and an owned string's alike. The pointer is valid until the string is next changed or destroyed. Passing the `string` itself is an error whose fix-it inserts `.c_str()`:

```kairo
ffi "c" import "string.h"
ffi "c" import "stdlib.h"
ffi "c" import "stdio.h"

fn main() {
    var n = strlen("hello")                 // 5: the literal is the C string
    var unsafe *home = getenv("HOME")
    printf("%s %zu\n", "count", n)          // literals through C's `...` too

    var s = "hello"
    s += ", world"
    var m = strlen(s.c_str())               // 12
    // strlen(s)          // error SC063E: a string other than a literal passes its bytes with '.c_str()'; fix-it: `.c_str()`
    // printf("%s\n", s)  // error: a 'string' cannot pass through C's '...'; fix-it: `.c_str()`
}
```

The `string`'s bytes are also `data` (`*const u8`). Bytes and C chars are unrelated types, so passing `data` to a `const char*` parameter needs an `as unsafe *const c_char` cast inside an `unsafe` block ([pointer cast rules](../conversions/README.md#pointer-cast-rules)); passing the `*u8` itself is an error whose fix-it inserts the cast.

A `*const c_char` in an f-string prints as a pointer (`const c_char @ 0x...`), like any pointer: there is no C-string formatter yet.

### Function pointers and callbacks

A C or C++ function pointer type (`int (*)(int)`) imports as the raw Kairo type `unsafe fn(i32) -> i32`. A named Kairo function or a closure that captures nothing can be passed there. A closure that captures, or a `fn(...)` value (which may hold one), is a compile error, because C has nowhere to keep the captured variables:

```kairo
ffi "c" import "callbacks.h"     // int c_apply(int (*f)(int), int x);

fn twice(x: i32) -> i32 { return x * 2 }

fn main() -> i32 {
    var k = 3
    var a = c_apply(twice, 4)                                   // 8
    var b = c_apply(fn (v: i32) -> i32 { return v + 1 }, 4)     // 5
    // c_apply(fn (v: i32) -> i32 { return v * k }, 4)   // error: the closure captures 'k'
    return a + b
}
```

A C++ function template or overloaded C++ function passed to a function pointer parameter is the one the parameter's type picks, as in C++: `cout << endl`, or `apply(twice, 4)` with `template <class T> T twice(T)`.

---

## Templates and Concepts

Kairo [generics](../abstraction/generics.md) and C++ templates meet in both directions. Calling a constrained C++ template from Kairo works; bounding a Kairo generic by a C++ concept does not compile yet.

A C++20 concept imports as a constraint-only interface, and a function template constrained by it imports as a generic:

```cpp
// concept.h
#pragma once
template <typename T>
concept Add = requires(T a, T b) { a + b; };

template <Add T>
T add_twice(T a) { return a + a; }
```

```kairo
import std::io
ffi "c++" import "concept.h"

fn main() -> i32 {
    var x: i32 = 21
    io::println(f"{add_twice(x)}")      // 42
    return 0
}
```

> [!NOTE]
> Not yet: a Kairo generic bounded by an imported concept (`fn <T impl Add> add(a: T, b: T) -> T { return a + b }`) is rejected with R025E, because the concept's `requires` expression grants no operations on `T`. A bound whose body does not use `T`'s operations works: the imported concept is named by its own C++ name. A bound on a Kairo interface works: `fn <T impl Shape> twice(a: T)` becomes a `requires` clause over the concept the compiler emits for `Shape`, and a C++ call with a type that does not satisfy it fails with `'Bad' does not satisfy 'Shape_c'`. A bound on a generic class or struct is not translated (see [Generics](exposing.md#generics)).

### Template arguments, pointers and forwarding

Non-type template arguments are written as Kairo values: `cxx::std::array<i32, 4>`, `llvm::SmallVector<*Node, 8>`, `Flag<true>`. An `eval` constant or arithmetic over constants works (`array<i32, N * 2>`). The argument's identity is its integer, so `array<i32, N>` with `eval N: usize = 4` and `array<i32, 4>` are the same type.

A container of Kairo pointers keeps the pointer kind you wrote: `cxx::std::vector<*Node>` hands out `*Node`, `vector<unsafe *Node>` hands out `unsafe *Node`. Both are `std::vector<Node*>` in C++.

A variable passed to a single forwarding reference (`template <class S> S&& f(S&& s)`) makes `S` a reference to it, as in C++: the call is that variable (`f(x).v = 1`, `&f(x)`), and `var y = f(x)` copies.

Any Kairo type with a C++ spelling may be an argument of an imported class template: builtins, pointers, records and generic records, tuples, plain enums, ADT enums (generic or not), and nullables (`vector<i32?>`, `vector<*Node?>`). The instance's members read back as the Kairo types, so `push_back(null)`, `if x? { ... }`, `v[0] ?? d`, `v[0] = null` and `match` on an element work as for any value. A written `fn(i32) -> i32` as a template argument is the C++ function type `i32(i32)`, so `function_ref<fn(i32) -> bool>(closure)` names the same instance as a C++ `function_ref<bool(int)>` parameter; a raw `unsafe fn(i32) -> i32` is the function pointer `R(*)(A)`, a different instance. Not yet: calling a function-type element (`v[0](3)` is rejected).

A C++ function template with a forwarding pack (`template <class... Args> void emplace_back(Args&&... args)`) takes any number of arguments; each is passed as written and C++ deduces its reference kind. A `const Ts&...` pack takes any argument, a `Ts&...` pack only variables (lvalues).

Overloaded C++ function templates are chosen as C++ chooses them, SFINAE included: an overload whose `enable_if` condition, `requires` clause, `decltype(...)` return type or `void_t` test fails for the arguments is not a candidate. So `cxx::std::make_unique<i32>(9)`, `make_unique<T[]>(n)` (through a header alias such as `using IntArr = int[];`, since `[T;]` in Kairo is a slice) and `make_shared` work, and `v.assign(n, x)` on a `cxx::std::vector` takes the count overload while `v.assign(a.begin(), a.end())` takes the iterator one. When every overload is removed, the error lists each with C++'s reason (`requirement 'std::is_integral_v<Pair>' was not satisfied`). Only the generic arguments you write are passed (`make_unique<i32>`); C++ deduces the rest from the arguments, so a variable passed through `Args&&` stays a reference to that variable. Inside a generic function, a call whose choice depends on `T` is decided for each instantiation.

A C++ method with a ref-qualifier is called only on the object it accepts: `int q() &` on a variable, `int q() &&` on a temporary (`make().q()`), and with both declared a temporary calls the `&&` one. A method without a ref-qualifier can be called on either.

A template body is compiled for the arguments a Kairo call gives it only when that call is compiled, after type checking. If it does not compile (a member the type lacks, a copy it cannot make), the error is reported at the Kairo call (CL002E), with clang's message as the reason and its place in the header as a note. When a call such as `make_shared` or `emplace_back` cannot reach a `priv` constructor, the reason is that the constructor is private, with a note at it. When the body copies a Kairo value whose type cannot be copied, such as a `const` string passed to `push_back`, the error is SC182E at the argument, with a `.copy()` fix-it where the type has a `copy` method. `--type-check-only` does not see into the C++ body and reports neither. `--diag-cxx-chain` prints every instantiation step. C++ reports a failing instantiation once, at its first use.

## See also

- [C & C++ Interoperability](README.md)
- [kairo, kcc & Cross-compilation](toolchain.md)
- [Using Kairo in C++](exposing.md)
- [ABI Contract & Verification](abi.md)
- [Pointers](../memory/pointers.md)
- [Unsafe](../memory/unsafe.md)
- [Parameter Passing Modes](../expressions/functions/parameter-modes.md)
- [Generics](../abstraction/generics.md)
