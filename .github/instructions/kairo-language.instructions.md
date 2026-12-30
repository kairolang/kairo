---
applyTo: "**/*.k"
---

# Kairo language primer for reviewing `.k` files

Kairo is a statically typed systems language. Files end in `.k`. Its syntax and rules are its own: read a `.k` file by the rules below, not by what a similar-looking construct means elsewhere. When you review Kairo code:

- Judge it against the rules below. If a rule here does not settle a question, say what you would check instead of guessing, and do not invent syntax.
- Suggest only forms this primer shows (no `nullptr`, `?:`, `template<...>` or `move` keyword).
- Prefer a short comment that names the rule and the fix. Quote a diagnostic code (for example `SC052E`) when one applies.
- A construct the compiler rejects is a bug in the diff. A construct the compiler accepts but the idioms in section 8 forbid is a review defect.

## 1. Reading Kairo at a glance

```kairo
import std::io

/// Doc comment: Markdown, attaches to the next declaration.
pub fn sum(const xs: [i32;], base: i32 = 0) -> i32 {
    var total = base
    for x in xs { total += x }
    return total
}

pub struct Point {
    pub var x: f64
    pub var y: f64
}

pub class Counter {
    var n: i32                                        // priv by default
    pub fn Counter(self, n: i32) { self.n = n }       // constructor: named like the class
    pub fn get(const self) -> i32 { return self.n }   // const method
    pub fn bump(self) { self.n += 1 }                 // mutating method
    pub static fn zero() -> Counter { return Counter(0) }
}

fn main() {
    var c = Counter::zero()
    c.bump()
    var p = Point { x: 1.0, y: 2.0 }                  // named fields only
    io::println(f"{c.get()} {p.x}")
}
```

| Syntax | Meaning |
|---|---|
| `fn f(a: T) -> R { }` | Function. No `->` means no result. `fn <T> f(...)` is generic. |
| `var x`, `const x`, `eval X` | Mutable binding, immutable binding, compile-time constant. `static n: i32 = 0` is a static, `thread n: i32 = 0` is thread-local. |
| `self`, `const self`, `Self` | Receiver of a mutating method, receiver of a const method, the enclosing type. Members always need `self.` or `Self::`. |
| `static fn` | Function in a type's scope, called `Type::f()`. |
| `pub`, `priv`, `prot` | Visibility. File-scope declarations and class members default to `priv` (`prot` under a `module.k`). Struct members default to `pub`. |
| `a => b else => c` | Value form of `if`: `if cond => 1 else => 2`. There is no `?:`. The final `else` is mandatory. |
| `x as T` | Explicit conversion. Narrowing (`i64` to `i8`) needs `as` (`SC028E` otherwise). |
| `f"...{expr}..."` | Format string. `"..."` is a UTF-8 literal, `r"..."` is raw, `b"..."` is a `[const u8;]` byte string. |
| `name!(...)` | Compiler macro: `unwrap!`, `defined!`, `stringify!`, `compile_error!`, `file!`, `line!`. |
| `@name`, `@name(args)` | Attribute, written before the declaration: `@open enum`, `@move fn ...`, `@inout x: T`, `@hot_path`. |
| `///`, `/** */`, `///<` | Doc comments (the `///<` form documents the item before it). `//` and `/* */` are plain comments. |

Statements need no semicolons (a `;` is allowed between two statements on one line). Braces are mandatory on every `if`, `for`, `while`, `loop`. Integer literals default to `i32`, float literals to `f64`; suffixes pick another type (`42u8`, `3.14f32`). `import` is explicit: `std::io::println` needs `import std::io`, and `std::move` needs `import std`.

## 2. Types

| Type | Meaning |
|---|---|
| `i8 i16 i32 i64 i128 i256 i512`, `u8 ... u512` | Fixed-width integers. Arithmetic wraps, never undefined. Division by zero crashes. |
| `usize`, `isize` | Pointer-width integers. |
| `f16 bf16 f32 f64 f128 f256 f512`, `f80` | Floats. `f80` is x87 extended precision and exists only on x86 targets; elsewhere it is error `P003E`. `f256`/`f512` are software. |
| `bool` | Only `true`/`false`. No integer or pointer in a condition (`SC084E`). |
| `char` | One Unicode scalar value, 4 bytes. `c_char` (`import std::c_char`) is C's `char`. |
| `byte` | Raw byte: bitwise ops and shifts only, no arithmetic. |
| `string` | UTF-8, 2 words, move-only. A literal is a borrowed view. `s[i]` is the `char` at byte offset `i`. |
| `[T]` | Vector: owning, growable, move-only. |
| `[T;]`, `[const T;]` | Slice: pointer and length, borrows storage. A vector or array converts to a slice implicitly. |
| `[T; N]` | Fixed array, `N` a constant. Not copyable, assignable or returnable. Pass it as `const xs: [T; N]` or as a slice. |
| `{K: V}`, `{T}` | Hash map, hash set. Move-only. |
| `(A, B)` | Tuple. It has no `==`. |
| `T?` | Nullable `T`. `null` is the empty value. |
| `*T`, `*const T` | Safe pointer, never null. |
| `*T?` | Nullable pointer. Null pointer value: `&null`. |
| `unsafe *T` | Raw pointer: may be null, unchecked. `unsafe *void` is the untyped one. |
| `fn (A, B) -> R` | Function pointer. |

Indexing of `[T]`, `[T;]`, `[T; N]` and `string` is bounds-checked and a bad index crashes with a message. `T::MAX`, `T::MIN` exist for numbers (`f64::MIN` is the most negative finite value). There is no repeat literal: `[0; 256]` is a syntax error; use `[i32]::filled(256, 0)` or `fill`.

## 3. Declarations

```kairo
import std::io

struct Point { pub var x: f64; pub var y: f64 }

// A struct body holds no methods (S048E): they go in extend.
extend Point {
    pub fn length(const self) -> f64 { return self.x * self.x + self.y * self.y }
    pub fn op +(const self, o: Point) -> Point {
        return Point { x: self.x + o.x, y: self.y + o.y }
    }
    pub static fn origin() -> Point { return Point { x: 0.0, y: 0.0 } }
}

interface Hash { fn hash(const self) -> u64 }
extend Point impl Hash { fn hash(const self) -> u64 { return 1 } }

fn <T impl Hash> hash_of(const x: T) -> u64 { return x.hash() }

enum Dir { North, South }                              // plain enum
@open enum Signal derives u8 { Hup = 1, Int = 2 }      // may hold any u8
enum <T> Parsed {                                      // ADT enum
    Ok { value: T },
    Err { message: string },
    Eof,
}

fn show(p: Parsed<i32>) {
    match p {
        case .Ok(var value) { io::println(f"{value}") }
        case .Err(const message) { io::println(message) }
        default { }
    }
}

eval fn sq(x: i32) -> i32 { return x * x }
eval SQ = sq(4)

fn main() {
    var h = hash_of(Point { x: 1.0, y: 2.0 } + Point::origin())
    var e: Parsed<i32> = .Ok { value: 1 }
    show(e)
    eval if SQ == 16 { io::println("sixteen") }
}
```

- **struct**: plain data, copied as bytes, built with named fields (`Point { x: 1.0, y: 2.0 }`), no methods in the body (`S048E`).
- **class**: owns state, has constructors named like the class, `op finally` as destructor, `derives Base` for inheritance, `impl I` for interfaces. A class with a destructor but no `@move` or `@copy` constructor is implicitly copyable and warns `SC060W`: it should be declared move-only with `@move fn T(self, other: Self) = default`.
- **enum**: plain (integer constants, `derives u8` picks the width), `@open` (any value of the underlying type, for values an outside source may extend), or ADT (variants with named payload fields). A closed `match` must cover every variant or have `default` (`SC120E`).
- **interface**: a set of required signatures. Conformance is declared with `impl` on a class, or `extend T impl I` on a struct or enum, and is also structural. A type used as a bound is zero-cost.
- **extend**: adds methods, operators and statics to an existing type, including primitives and `string`. Library code uses it instead of free functions that take the type first.
- **operators**: `fn op +`, `fn op ==`, `fn op in` (iteration and containment), `fn op as` (conversion), `fn op panic` (error message), `op finally` (destructor). `op []` must be declared in the type's body, not in an `extend` (`SC055E`).
- **generics**: `fn <T impl I> f(...)`, `class <T> Box { }`, kind bounds `<T: class>`, value parameters `<eval N: usize>`. A generic body is checked once against its bounds, not per instance. `<T: type>` is rejected (`SC198E`) unless the build passes `-fduck-generics`; only the builtin library and the toolchain sources (`Compiler/`, `Analyzer/`, `Linker/`, `Extras/`) are built with it.
- **eval**: `eval` bindings and `eval fn` run at compile time; `eval if` selects a branch at compile time. Anything known at build time is `eval`, never a runtime flag.
- **modules**: one file is one module namespace. `import a::b`, `import a::{x, y}`, `import a as b`, `import self::sibling` (file beside this one), `import module::x` (from the nearest `module.k` directory). `pub import` re-exports. A plain `import x` never finds a sibling file; it must be `self::x` (`R068E`).
- **C and C++ interop**: `ffi "c" import "stdio.h"` and `ffi "c++" import "vector"` import a header. C++ names live under `cxx::` (`cxx::std::vector<i32>`). C and C++ appear only at these boundaries.

```kairo
ffi "c" import "stdio.h"
ffi "c++" import "vector"

fn main() {
    var v: cxx::std::vector<i32>
    v.push_back(1)
    puts("hi")
}
```

Local declarations: `var *p = &x` declares a safe pointer `*i32` (the star goes on the name), `var n? = f()` declares a nullable, `var *q? = g()` a nullable pointer. A binding whose inferred type is a pointer or nullable but is written plainly warns `SC226W`. Writing both the shorthand and a type (`var *p: *i32`) is `S058E`.

## 4. Ownership: the type decides copy versus move

Kairo has no `move` keyword and no move marker at a call site. A transfer by value (initializing, assigning, passing, returning) copies a copyable type and moves a move-only type. `string`, `[T]`, `{K: V}` and `{T}` are move-only; a class with a move-only field is move-only; structs, primitives and pointers copy.

```kairo
fn consume(s: string) { }
fn peek(const s: string) -> usize { return s.size() }

fn main() {
    var a: string = "hello"
    var n = peek(a)          // borrowed: a is still usable
    var b = a.copy()         // explicit duplicate: a is still usable
    var c = a                // move: a is moved-from
    consume(c)               // move: c is moved-from
}
```

- `.copy()` is the only way to duplicate a move-only value. A `const` binding cannot be moved from, so `var t = s` with `const s: string` is `SC182E`; write `s.copy()`.
- Using a moved-from value is `SC052E`, until the variable is assigned a whole new value.
- A by-value parameter of a move-only type consumes the argument. A function that only reads it takes `const x: T`.
- `std::move(x)` (`import std`) forces a move of any type; it takes a `@move` parameter. It is a library function, not syntax: `var b = move a` is an error.
- `copy`/`move` choice for a class is set by its `@copy`/`@move` constructors; a type cannot declare both.

Parameter modes (the receiver is never marked):

| Declaration | Callee may | Call site |
|---|---|---|
| `x: T` | read; moves a move-only argument | `f(a)` |
| `const x: T` | read, by reference | `f(a)` |
| `@inout x: T` | read and write the caller's object | `f(&a)` (the `&` is required) |
| `@move x: T` | consume | `f(a)` |
| `p: *T` | through a safe pointer | `f(&a)` |
| `p: *const T` | read through a pointer | `f(const &a)` |

Modes are only for parameters: no `@inout` local, field or return type. A function returns its result by value or `T?`, never through an out-parameter pointer.

## 5. Absence and failure

A value that may be missing is `T?`. A nullable must be proven non-null before use; the compiler tracks this per variable and field path.

```kairo
class Node { pub var v: i32 = 0 }

fn find(xs: [i32;], k: i32) -> usize? {
    for i in 0..xs.size() {
        if xs[i] == k { return i }
    }
    return null
}

fn depth(n: *Node?) -> i32 {
    if !n? { return 0 }       // early exit: n is non-null below
    return n->v
}

fn main() {
    var v: [i32] = [3, 4, 5]
    var idx? = find(v, 4)
    if idx? { var i: usize = idx }     // narrowed: no unwrap
    var n = find(v, 9) ?? 0            // default for null
    var s: string? = null
    var len = s?.size() ?? 0           // ?. short-circuits to null
    var d = unwrap!(find(v, 3))        // crashes if null
}
```

- `if x?`, `x != null` and `!x?` narrow. Narrowing is lost after a write the compiler cannot see (an `@inout` pass, a write through a pointer, a call that may change a global or field). `&&`/`||` precedence matters: `a? && a > 0 || a < 0` is an error.
- Using an unchecked nullable is `SC265E`.
- `unwrap!(x)` is a crash on null. Flag it unless the surrounding code proves the value present (a prior check, an invariant stated in a comment, a test-only path). Prefer narrowing or `??`.
- `null` cannot have its type inferred (`SC076E`): `var x: i32? = null`.

Failure is `panic` with a declared set of error types. Any movable type can be an error type; give it `op panic` for a message.

```kairo
struct NotFound { var id: i32 }
struct IoError { var code: i32 }

pub fn open(const path: string) panic(NotFound, IoError) -> i32 {
    if path.size() == 0 { panic NotFound { id: 1 } }
    return 3
}

fn use_it(const path: string) -> i32 {
    var a = try open(path) catch e: NotFound => -1 catch => -2     // value form
    var b: i32? = try open(path) catch => null                      // null form
    try {
        var c = open(path)
    } catch e: IoError {
        return e.code
    } catch {
    }
    finally { }                                                      // runs when the scope is left
    return a
}
```

- A call to a panicking function must sit in `try`/`catch` that covers every error type, or the caller declares `panic` (`SC221E`). A `catch e: T` arm matches the exact type `T`, with no subtyping. A bare `catch` takes the rest.
- Library idiom: every `pub` function names its exact panic set, `panic(A, B)`; the compiler would infer one, but the written set is the contract. An error type is 8 bytes or less and owns no heap memory.
- Crash versus `T?` versus `try_`: the plain form of a widely used operation may crash where a correct program almost never hits the failure (out of memory, a bad index). The checked form is `try_X`, which raises. An operation that can plausibly miss returns `T?`. `x.parse<i32>()` returns `i32?`; `x.try_parse<i32>()` raises `ParseError`.
- `assert cond, "message"` crashes on failure. Code must not depend on whether the condition is evaluated: no side effects in it.
- Index forms: `v[i]` crashes when out of range, `v.get(i)` returns `*const T?`, `m.get(k)` the same for maps.
- `finally { ... }` runs at scope exit; it is a block, not a clause of `try`.

## 6. Control flow

```kairo
import std::io

fn gen(n: i32) -> yield i32 {
    for i in 0..n { yield i }
}

fn main() {
    var v: [i32] = [1, 2, 3]
    var m: {string: i32} = {"a": 1}
    for x in v { io::println(f"{x}") }         // copy of a copyable element, borrow otherwise
    for const x in v { io::println(f"{x}") }   // always a borrow
    for *x in v { *x = 7 }                     // pointer to each element, writes through it
    for (const *k, *val) in m { *val += 1 }    // map entries, no copy
    for i in 0..=10 { }                        // 0..10 excludes 10, 0..=10 includes it
    for var i = 0; i < 3; i++ { }              // C-style
    while v.size() > 0 { break }
    loop { break }
    for n in gen(3) { io::println(f"{n}") }
    var r = if v.size() > 1 => 10 else => 20
    match r {
        case 1 { io::println("one") }
        case 2..=5 { io::println("few") }
        default { io::println("many") }
    }
}
```

- `match` works on integers, strings, bools, enums, ADT payloads (`case .Ok(var value)`), structs and ranges; `where` adds a guard. Matching a nullable starts with `case null`. Arms are blocks (`case x { }`) or, in value form, `case x => expr`.
- A braced arm in a value-form `if` or `match` is `S073E`.
- A function whose return type is `-> yield T` is a generator. `yield e` produces a value; a bare `return` ends it. No closure can yield.
- `break` and `continue` take a label (`outer: for ...`, `break outer`).
- `if` conditions must be `bool` (`SC084E`).

## 7. unsafe

| Form | Meaning |
|---|---|
| `unsafe { ... }` | Block that suspends the compiler's pointer tracking. |
| `unsafe e` | One expression as an unsafe context; a cast or binary operator needs `unsafe (a as T)`. |
| `unsafe *T` | Raw pointer type. Using one needs no block, the type is the opt-out. |
| `unsafe &x` | Raw address of `x`; allowed anywhere. |
| `fn f() unsafe -> T` | Function whose body is an unsafe context; calls to it are written `unsafe f()`. |

```kairo
fn main() {
    var x = 1
    var *p = &x
    var q = unsafe (p as unsafe *i32)   // a cast to or from a raw pointer needs an unsafe context
    var u: unsafe *i32 = unsafe &x
    *u = 3
}
```

- A cast to a raw pointer without an unsafe context is `SC023E`. Casting a raw pointer to a non-null `*T` is not checked for null: write the cast through `*T?` and check it.
- Calling a C or C++ function needs no `unsafe` block, whatever its parameters. An `unsafe` function is an overload axis of its own: `unsafe f(x)` selects it, a plain `f(x)` outside an unsafe context never does (`SC001E`).
- `forget!(p)` inside an unsafe block removes a pointer from tracking; the memory is then the caller's. It is only for handing ownership to foreign code.
- `unsafe v[i]` and `unsafe v.get(i)` are the idioms' spelling of an unchecked index, but `unsafe v[i]` calls the same bounds-checked `op []` as `v[i]`. Do not accept it as a way to skip a check, and do not accept a performance claim based on it.
- Every `unsafe` block or `unsafe *T` in a diff needs a stated reason (a foreign API, a layout requirement). Flag one that has no reason, or whose scope is wider than the one operation that needs it.

## 8. Idioms to enforce

The library idioms page (`Lib/std/IDIOMS.md`) governs `Lib/builtin`, `Lib/std`, `Lib/sys` and `Lib/os`; application code should follow it too. Each idiom is the one way to say its thing, and a second way is a reject.

1. **Absence is `T?`.** A lookup that can miss, a pop from an empty container, an unset variable returns `T?`.
2. **No sentinels.** No `-1`, no `usize::MAX`, no named "not found" constant, no null in a non-nullable type. `fn find(const self, const p: string) -> usize?`, not a `usize` with `usize::MAX`.
3. **No success flags.** No `-> bool` plus an out-parameter, no `(bool, T)`, no "value or error" wrapper type in a `pub` signature. A function that can miss returns `T?`; one with several outcomes returns an enum; one that can fail raises.
4. **No out-pointers.** A parameter that is read and written is `@inout`; one that is consumed is `@move`.
5. **Containment is `x in s`**, declared as `fn op in (const self, const x: T) -> bool`. Never `.contains(...)`. Some builtin containers still carry a `contains` method; new code and new APIs use `in`.
6. **Iteration goes through `op in`.** `for x in v`; the binder picks copy, `const` borrow or `*x` pointer. A named walk returns `yield T` (`fn lines(const self) -> yield string`). A public type has no `next()` method and no public function returns an iterator object. Adapters (`filter`, `map`, `zip`, `take`, `enumerate`) chain on any iterable.
7. **Contents pointers are `c_ptr()` / `c_ptr_mutable()`, not `data()`.** `c_ptr` returns `*const T`, `c_ptr_mutable` returns `*T`, each with an `unsafe -> unsafe *T` twin. The builtin containers expose `data()` and have no `c_ptr()`: existing calls to `data()` are not findings, a new `data()` method is. `c_str()` is a conversion that returns a `CString`, which converts to the pointer a C parameter takes.
8. **Allocation is attributes only**: `@create T(args)` (crashes when out of memory), `@try_create T(args)` (raises `AllocError`), `@destroy p`, plus `@alloc`, `@free`, `@resize` for implementers. No public allocator functions.

   ```kairo
   class Config {
       pub var port: i32 = 0
       pub fn Config(self, p: i32) { self.port = p }
   }

   fn main() {
       var *cfg = @create Config(8080)
       var *b = try @try_create Config(2) catch e: AllocError => cfg
       @destroy cfg
   }
   ```

9. **Cleanup is `op finally` and `finally` blocks.** Nothing may rely on a caller remembering a cleanup call. A type that owns a resource is a move-only class; a second owner comes from an explicit call that can fail.
10. **Structs are plain data; classes own.** A struct has no methods in its body. A value that carries different data per case is an ADT enum matched with `match`, not a tag plus a union. A `union` never appears in a `pub` signature outside `std::intrinsics` and `std::experimental`.
11. **Closed enums are closed; `@open` enums take outside values.** A value an OS or file format may extend must be `@open`.
12. **Members added to an existing type go in `extend`**, not in free functions taking the type first.
13. **Compile-time is `eval`.** No runtime flag for something known at build time.
14. **Public paths are at most `root::module::name`** (`std::fs::open`). A top-level name in `std` appears only if listed in `std/module.k`.
15. **Layering:** `os` is the raw binding layer (returns what the OS returns); `sys` is portable and imports no header; `std` reaches the host only through `sys`. Only `os` imports a foreign header. In a tree without `Lib/os` and `Lib/sys`, std reaches the host through the FFI modules `Lib/std/CONTRACT.txt` describes.
16. **Names of pairs:** plain name is the everyday form; `try_X` is the checked form of a crashing plain form and raises its fixed set. A plain form that already returns `T?` or raises has no `try_` twin.
17. **Public types prefer 8 bytes or fewer and `@relocatable`**; a larger one says why in its doc comment. Error types are 8 bytes or fewer, own no heap memory and carry no path or message.
18. **`@assume(cond)` is an optimizer hint, never failure detection.**

## 9. Red flags

Each row is a pattern that is wrong or suspicious in Kairo, with the form to ask for.

| You see | Why it is a defect | Write |
|---|---|---|
| `var b = move a` | `move` is not a keyword (`SC094E`). A by-value transfer of a move-only type already moves. | `var b = a`, or `std::move(a)` only where a `@move` parameter must be forced. |
| `inline "c++" { ... }` | Not part of the language (`S095E`). | Put the code in a header and `ffi "c++" import "x.hh"`. |
| `v.contains(x)`, `s.contains(x)` | Containment is an operator. | `x in v`. |
| `-> usize` returning `usize::MAX` or `-1` for "none" | Sentinel. | `-> usize?` and `return null`. |
| `fn f(..., out: *T) -> bool` or `(bool, T)` | Success flag and out-pointer. | `-> T?`, or `-> T` with `panic(E)`. |
| Use of `a` after `var b = a` or `f(a)` when `a` is `string`, `[T]`, `{K: V}` or a class that owns one | Moved-from use, `SC052E`. | `a.copy()` if both are needed, or take `const` / `@inout` in the callee. |
| `var t = s` where `s` is a `const` move-only parameter | Cannot move or implicitly copy (`SC182E`). | `s.copy()`. |
| `fn take(s: string)` that only reads `s` | Caller's string is consumed. | `const s: string`. |
| `p->v` or `*p` where `p: *T?` and no check | May be null (`SC265E`). | `if p? { ... }`, `if !p? { return }`, or `p?->v ?? 0`. |
| `unwrap!(x)` with no proof of presence | Crash on null. | Narrow with `if x?`, or `x ?? default`. |
| `var n = f()` where `f` returns `T?` | Warns `SC226W`; hides nullability. | `var n? = f()`. |
| `var x = null` | No type to infer (`SC076E`). | `var x: T? = null`. |
| `class T` with `op finally` and no `@move`/`@copy` constructor | Implicitly copyable, double release (`SC060W`). | Add `@move fn T(self, other: Self) = default`. |
| Methods inside a `struct { }` body | `S048E`. | `class`, or an `extend` block. |
| `cond ? a : b` | Not Kairo. | `if cond => a else => b`. |
| `if n { }` with an integer or pointer `n` | Condition must be `bool` (`SC084E`). | `n != 0`, `p?`. |
| `var d: i8 = wide` | Narrowing (`SC028E`). | `wide as i8`, after checking range. |
| `f(a)` where the parameter is `@inout` | Missing marker. | `f(&a)`. |
| `var arr2 = arr` or returning `[T; N]` | Arrays are not copyable (`SC083E`, `SC044E`). | Copy elements, use `[T]`, or a slice. |
| Call to a `panic` function with no `try` and no `panic` on the caller | `SC221E`. | `try`/`catch`, or declare `panic(E)`. |
| `catch e: Base` expecting derived errors | Arms match exact types. | One arm per type, or a bare `catch`. |
| `pub fn f() panic -> T` with no set | The compiler infers a set when none is written, but library idiom is an exact set on every `pub` function. | `panic(A, B)`. |
| `p as unsafe *T` outside `unsafe` | `SC023E`. | `unsafe (p as unsafe *T)`, with a reason. |
| `unsafe` block around more than one operation | Scope too wide. | Narrow to the single operation, or `unsafe e`. |
| A new `data()` method in a library API | Use the idiom names. | `c_ptr()` / `c_ptr_mutable()`. |
| `import util` for a file in the same directory | Plain imports do not search beside the file (`R068E`). | `import self::util`. |
| `<T: type>` outside the builtin library and the toolchain sources | `SC198E` without `-fduck-generics`. | `<T impl Interface>`. |

Confirmed examples (each reports the code shown):

```kairo
fn consume(s: string) { }

fn main() {
    var a: string = "x"
    var b = a
    consume(a)                  // SC052E: 'a' is used after being moved
}
```

```kairo
class Node { pub var v: i32 = 0 }

fn depth(p: *Node?) -> i32 {
    return p->v                 // SC265E: 'p' may be null here
}
```

```kairo
fn main() {
    var x = 1
    inline "c++" { x = 2; }     // S095E: 'inline "c++"' is not part of Kairo
}
```

## 10. What the compiler does not check

A reviewer is the only check for these:

- Pointer lifetime and aliasing (dangling pointers, a pointer kept past its storage in most positions). Moved-from use is checked, but a move made through a second pointer to the same object, by a user-defined operator, or of a field whose type is a generic parameter is not.
- Virtual interfaces (`*Iface`), `await`, `spawn`, `thread` expressions, `label!`/`jump!`, `include!`, `embed!`, `test` blocks, attribute macros, `@strict` and `@relaxed`. Code that uses them does not compile.
- A `where` guard, closure capture by pointer and generator values can outlive what they borrow without a diagnostic. Check their lifetimes.
- A `@move` constructor must leave its source safe to destroy.

## 11. Review checklist

1. Does every nullable use have a proof (check, `??`, `?.`) and every `unwrap!` a reason?
2. Does every by-value `string`, `[T]`, `{K: V}` or owning-class parameter mean to consume its argument? Otherwise it should be `const`.
3. Is any value used after a move, or copied without `.copy()`?
4. Are failures `T?`, `panic(...)` with a named set, or a `try_` form, never a sentinel, a flag or an out-pointer?
5. Is each `pub` function's panic set exact and each error type small and plain?
6. Does iteration use `for ... in`, containment `in`, allocation `@create` / `@try_create` / `@destroy`, compile-time `eval`?
7. Is each `unsafe` minimal, justified and, for a cast, written through a nullable check?
8. Is a struct only data, and a class that owns a resource move-only with an `op finally`?
9. Is every new public name inside the `root::module::name` shape and listed where it must be?
