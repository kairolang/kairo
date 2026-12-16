# Unsafe

The `unsafe` keyword appears in these contexts in Kairo:

| Context | Meaning |
|---|---|
| `unsafe { ... }` | Block that suspends Tether tracking |
| `unsafe e` | The same unsafe context for one expression |
| `unsafe &x` | The address of `x` as a raw pointer |
| `unsafe *T` | Raw pointer type with no compiler tracking |
| `fn foo() unsafe -> T` | A function whose body is an unsafe context |

An unsafe context is an `unsafe` block, the expression prefix `unsafe e`, or the body of an unsafe function. An `unsafe` block does not make all pointers raw, and a raw pointer does not require an `unsafe` block to use.

---

## Unsafe Blocks

An `unsafe { ... }` block suspends [Tether](tether/README.md) for all operations within its scope. Inside an unsafe block:

- Tether does not track pointer lifetimes or provenance
- Tether does not insert automatic destructors or smart pointer promotions
- `forget!()` is available to permanently drop pointers from Tether tracking

`unsafe &x`, the address of a safe binding as a raw pointer, needs no unsafe context: it is allowed anywhere.

```kairo
var *x = @create i32(42)   // Tether-tracked safe pointer

unsafe {
    forget!(x)                  // drop x from Tether tracking
    c_function(x as unsafe *i32)  // pass to C++ which will free it
}

// x is no longer tracked Tether will not auto-free it
```

### `unsafe` as an expression

In expression position, `unsafe` followed by an expression makes that expression an unsafe context, as an `unsafe` block does for its statements. Written directly before a call or a subscript, `unsafe f(x)` or `unsafe v[i]` also selects the unsafe overload ([Unsafe functions](#unsafe-functions)). It does not change the type of any argument.

The prefix binds like a unary operator. It covers one operand together with its calls, member accesses and indexing, so `unsafe f(x)` covers the call and its arguments. A cast or a binary operator needs parentheses, `unsafe (e)`:

```kairo
ffi "c++" import "my_code.hh"   // void add_one(int* p);

fn main() {
    var x = 41
    var *p = &x

    unsafe add_one(p as unsafe *i32)          // the prefix covers the call and its arguments
    var unsafe *q = unsafe (p as unsafe *i32) // a cast or a binary operator needs the parentheses
    // var unsafe *r = unsafe p as unsafe *i32  // error: the prefix covers only 'p' (SC023E)
}
```

`unsafe { e }` in expression position reads as a one-element set literal and is an error ([S073E](../errors/diagnostics.md#s073e-unsafe--e--in-an-expression)) with a fix-it to `unsafe (e)`. The statement block `unsafe { ... }` is unchanged:

```kairo
var a = unsafe (1 + 2)   // expression form
unsafe { a = 5 }         // statement block
```

### When unsafe blocks are required

An unsafe context is required for operations the compiler cannot check, such as a cast to or from a raw pointer (`p as unsafe *T`; SC023E otherwise). Passing a raw pointer to a [C/C++ function](../interop/calling.md#pointers-and-references) does not need one by itself; making the pointer with a cast does:

```kairo
ffi "c++" import "native.hh";

fn main() {
    var *data = @create i32(100)

    unsafe {
        forget!(data)
        native_take_ownership(data as unsafe *i32)
    }
}
```

An [`inline "asm"`](../interop/README.md) block is also only allowed inside an `unsafe` block or an unsafe function; anywhere else it is an error (SC296E) with a fix-it that wraps it. Code generation does not emit `inline "asm"` yet: a program containing one stops with an internal compiler error (see [Calling C/C++](../interop/calling.md)).

### When unsafe blocks are NOT required

Calling a C/C++ function does not by itself require an `unsafe` block, whatever its parameter types:

| C++ parameter type | Requires `unsafe` block |
|---|---|
| Value types (`int`, `float`, structs by value) | No |
| References (`T&`, `const T&`) | No |
| Move references (`T&&`) | No |
| `std::unique_ptr<T>` | No |
| `std::shared_ptr<T>` | No |
| `std::weak_ptr<T>` | No |
| Raw pointers (`T*`, `void*`) | No: `unsafe &x` makes the argument anywhere; a cast such as `p as unsafe *T` needs an unsafe context |

C++ smart pointers are imported class templates (`cxx::std::unique_ptr<i32>` is the C++ type itself), and `.get()` returns an `unsafe *T`. They are not mapped to Kairo pointer types: that mapping is part of [Tether](tether/internals.md#cc-interop), which is implemented after the compiler stabilizes, targeted for 0.5.0 (see the [coverage matrix](../interop/README.md#coverage-matrix)).

See [C/C++ Interop](../interop/README.md) for the full FFI model.

---

## Forget

`forget!()` is a [compiler intrinsic](../compile-time/macros/builtin.md#compiler-intrinsic-macros) that permanently removes a pointer from Tether tracking. It is only valid inside an `unsafe` block:

```kairo
var *ptr = @create Config(8080)

unsafe {
    forget!(ptr)   // Tether stops tracking ptr
    // ptr is now the caller's responsibility
}

// Tether will not auto-free ptr if nothing else frees it, this is a memory leak
```

The primary use case is [transferring ownership to C++ code](../interop/memory.md) that will manage the pointer's lifetime:

```kairo
ffi "c++" import "engine.hh";

fn init_engine() {
    var *cfg = @create EngineConfig(defaults())

    unsafe {
        forget!(cfg)
        engine_init(cfg as unsafe *EngineConfig)
        // C++ engine now owns the allocation and will free it on shutdown
    }
}
```

> [!CAUTION]
> `forget!()` does not free memory it tells Tether to stop tracking the pointer. If the pointer is not freed by other means (C++ code, manual `std::free()`, etc.), the memory leaks. On Linux, do not pass a Kairo block of 128 KiB or more to C's `free` or `realloc` ([Sharing the heap with C and C++](allocators.md#sharing-the-heap-with-c-and-c)); hand it back to Kairo to free. Use `forget!()` only when transferring ownership across the FFI boundary.

---

## Raw Pointers (`unsafe *T`)

`unsafe *T` declares a pointer with no Tether tracking, no null checks, and no bounds checks. It is the Kairo equivalent of a raw C/C++ pointer:

```kairo
var raw: unsafe *i32 = unsafe &some_value
*raw = 42   // no null check UB if null
```

Raw pointers do not require an `unsafe` block to dereference or use. The `unsafe` is part of the type itself by declaring the pointer as `unsafe *T`, the programmer has already opted out of safety for that pointer.

```kairo
var buf: unsafe *u8 = unsafe std::alloc<u8>(1024)
buf[0] = 0xFF      // no bounds check
buf[100] = 0x00    // no bounds check UB if out of allocation
unsafe std::free(buf)
```

See [Pointers](pointers.md#raw-pointers-unsafe-t) for the full pointer model.

---

### Type punning

Reading or writing through an `unsafe *T` whose `T` is an integer wider than a byte or a floating-point type is defined even when the memory holds another type: such a pointer may alias any object. A safe `*T` keeps the usual rule (it points to a `T`).

## Unsafe Functions

The `unsafe` modifier after a function's parameters makes its whole body an unsafe context, as if it were wrapped in an `unsafe` block. It is also an overload axis of its own, separate from the parameter types: a call reaches an unsafe function only when the call asks for it.

A call asks for it with the `unsafe` prefix written directly before the call: `unsafe f(x)`, `unsafe obj.m(x)`, `unsafe T(x)`. The prefix selects among the unsafe overloads that take the arguments; when `f` has none, it selects among the safe ones as a plain call does. Parentheses end the selection: `unsafe (f(x))` makes the expression an unsafe context and selects nothing. In `unsafe a.f().g()` only `g` is the prefixed call.

```kairo
import std::io

fn as_raw(p: *i32) unsafe -> unsafe *i32 {
    return p as unsafe *i32       // allowed: the body is an unsafe context
}

fn main() {
    var x = 41
    var unsafe *r = unsafe as_raw(&x)
    *r = 42
    io::println(f"x = {x}")       // x = 42
}
```

A call without the prefix never selects an unsafe overload. Outside an unsafe context, a call whose only matching overloads are unsafe is an error (SC467E), with a fix-it that adds the prefix:

```kairo
var unsafe *r = as_raw(&x)        // error [SC467E]: 'as_raw' is declared 'unsafe': the call must be prefixed with 'unsafe'
```

Inside an unsafe context (an `unsafe { }` block, `unsafe (e)`, the body of an unsafe function), a call without the prefix reaches a function whose only matching overloads are unsafe. When a safe and an unsafe overload both match, the call without the prefix selects the safe one and warns (SC469W), with a fix-it to `unsafe f(x)`: with two candidates the choice is written at the call.

| Call | Only an unsafe overload matches | A safe and an unsafe overload match |
|---|---|---|
| `f(x)` outside an unsafe context | Error | The safe one |
| `f(x)` inside an unsafe context | The unsafe one | The safe one, with a warning |
| `unsafe f(x)` | The unsafe one | The unsafe one |

A safe and an unsafe function may take the same parameter types. They are two overloads, and the unsafe one may give up a guarantee of the safe one (stability, ordering, precision):

```kairo
fn sort(data: [i32]) -> [i32] { /* stable */ return data }
fn sort(data: [i32]) unsafe -> [i32] { /* unstable */ return data }

fn main() {
    var a = sort([3, 1, 2])           // the stable one
    var b = unsafe sort([3, 1, 2])    // the unstable one
}
```

This holds for free functions, for methods and for virtual methods; an override is unsafe exactly when the method it overrides is. An unsafe function exported with `ffi` may not share its name with a safe function: a C++ caller could not tell the two apart.

Functions imported from C or C++ are never unsafe overloads: calling one needs no prefix ([When unsafe blocks are NOT required](#when-unsafe-blocks-are-not-required)).

A subscript follows the same rule. `unsafe v[i]` selects the unsafe `op []`, and `unsafe v[i] = x` or `unsafe v[i] += x` the unsafe `op []=`. A type that declares both `op []` and `op []=` may declare an unsafe one of each. The prefix is written on the subscript itself: `(unsafe v[i]).f = x`, `(unsafe v[i]).m()`, `(unsafe v[i])++`. `unsafe (v[i])` selects nothing, and is not assignable.

| Subscript | Only an unsafe form matches | A safe and an unsafe form match |
|---|---|---|
| `v[i]` outside an unsafe context | Error | The safe one |
| `v[i]` inside an unsafe context | The unsafe one | The safe one, with a warning |
| `unsafe v[i]` | The unsafe one | The unsafe one |

When the place form of a split subscript exists only as an unsafe overload and the use is soft (`&v[i]`, a receiver, a store through a setter that has a safe read form), the error is SC467E with a note at the declaration and no fix-it, since the call may be a mistake. On a builtin array or through an unsafe pointer, `unsafe p[i] = x`, `unsafe p[i] += x` and `&unsafe p[i]` compile.

### Unsafe operators

Apart from a subscript ([Unsafe functions](#unsafe-functions)), operator syntax never calls an unsafe operator, in any scope: `a + b`, `unsafe { a + b }` and `unsafe (a + b)` select a safe `op +` or are an error (SC468E). An unsafe operator is called through its explicit form, `unsafe a.op+(b)`, or `a.op+(b)` inside an unsafe context. Declaring an unsafe operator warns (SC487W) that operator syntax does not reach it.

```kairo
struct V { var x: i32 }

extend V {
    fn op +(self, o: V) unsafe -> V { return V{x: self.x + o.x} }   // warning [SC487W]
}

fn main() {
    var a = V{x: 1}
    var b = unsafe a.op+(a)           // the unsafe operator
    unsafe { var c = a.op+(a) }       // also fine
    var d = a + a                     // error [SC468E]: operator syntax never calls it
}
```

> [!NOTE]
> **Not yet:** a safe and an unsafe constructor with the same parameter types are one signature (R052E). A safe and an unsafe method of a generic type in two `extend` blocks is rejected too (R041E).

### Modifier restrictions

`unsafe` combines with every other function modifier:

| Combination | Valid |
|---|---|
| `unsafe` + `const` | Yes: `fn f(...) const unsafe` (either order) on a free function, `fn m(const self) unsafe` on a method |
| `unsafe` + `eval` | Yes |
| `unsafe` + `async` | Yes |
| `unsafe` + `panic` | Yes |
| `unsafe` + `inline` | Yes |
| `unsafe` + `volatile` | Yes |

See [Functions](../expressions/functions/declarations.md#modifier-compatibility) for the full modifier compatibility table.

A call to a function built with CPU features the caller lacks (`@target`, `@set_file_target`) is allowed only inside `unsafe`: the programmer states that the CPU was checked. See [Target features](../compile-time/attributes/builtin.md#target-and-set_file_target).

---

## Undefined Behavior the Compiler Does Not Check

These operations compile without a diagnostic and have no defined result. Neither Tether nor a runtime check guards them, and an optimized build is free to assume they do not happen.

```kairo
union Pun {
    var b: bool
    var n: u8
}

fn invalid_bool(n: u8) -> bool {
    var u: Pun
    u.n = n
    return u.b           // n = 2: neither true nor false
}

fn remove_const(p: *const i32) {
    unsafe {
        var raw: unsafe *i32 = p as unsafe *i32
        *raw = 99        // the object was declared const
    }
}

fn cross_array() -> isize {
    var a: [i32; 3] = [1, 2, 3]
    var b: [i32; 3] = [4, 5, 6]
    unsafe {
        var ra: unsafe *i32 = &a[0] as unsafe *i32
        var rb: unsafe *i32 = &b[0] as unsafe *i32
        return ra - rb   // two different arrays
    }
}

fn read32(p: unsafe *u32) -> u32 { return *p }

fn misaligned(const buf: [u8; 16]) -> u32 {
    unsafe {
        var base: unsafe *u8 = &buf[0] as unsafe *u8
        return read32((base + 1) as unsafe *u32)   // not 4-aligned
    }
}

fn rec(n: i32) -> i32 {
    return rec(n + 1) + n    // no stack check
}
```

- Only the bytes 0 and 1 are valid for a `bool`. A `bool` that holds another byte, made by a cast through `unsafe *bool` or by reading a union field, can take the `true` branch of one test and the `false` branch of the next. The union read needs no `unsafe` block, because [union reads are not tracked](../types/unions.md#usage).
- Writing a `const` through `*const T` is the error SC071E. Casting the pointer to `unsafe *T` first is accepted, and the write is undefined: a `const` global or a string literal's bytes can sit in read-only memory, where the write faults or is ignored depending on the optimization level, and a `const` local can be read back with its old value.
- The difference and the order of two `unsafe *T` pointers are defined only when both point into one allocation. `ra - rb` above, with pointers into two arrays, is undefined.
- Dereferencing an `unsafe *u32` that is not 4-aligned is undefined (`read32` above). Some targets tolerate it and others fault.
- The compiler inserts no stack-overflow check. `rec` above, which recurses without a base case, ends the process with the platform's stack-overflow fault, not a [panic](../errors/panic.md).
- A Kairo `ffi "c"` function that can [panic](../interop/exceptions.md) returns a result value, not its declared type. A C++ file that declares it as returning `int` reads the wrong bytes: the value is garbage, and clang reports only the warning C890W.
- A C or C++ header keeps C++'s rules for the code it defines. Signed overflow inside a header function is undefined as in C++, though [Kairo's own `+`](../basics/primitives/README.md#overflow-behavior) wraps.

---

## The Safety Boundary

Kairo's safety model has a clear boundary:

**Inside normal code:** Tether tracks all pointer lifetimes and proves every safe dereference sound. `*T` is non-null by construction, so its dereference needs no check; a [`*T?`](../basics/nullables.md#pointers-and-nullability) must be unwrapped or proven non-null. Where a proof is missing, the response depends on the clause (see the [Residual Table](tether/proof-model.md#the-residual-table)): bounds and epoch residuals get a runtime check in both modes, while nullability and ownership residuals are hard errors in every mode (ownership residuals carry the fix, [smart pointer promotion](tether/promotion.md), which `-ftether-writes` applies in the compiled program). Everything else is a compile error. Memory safety is the compiler's responsibility.

**Inside `unsafe { }` blocks:** Tether is suspended. The programmer is responsible for pointer lifetimes, null safety, and deallocation. The compiler trusts the programmer.

**With `unsafe *T` pointers:** No tracking regardless of whether the code is inside an `unsafe` block. The pointer is permanently untracked by its type.

**Inside an `unsafe` function:** the body is an unsafe context, as inside `unsafe { }`.

```
                    Memory safe?    Tether tracked?    Who manages lifetime?
Normal code         Yes             Yes             Compiler (Tether)
unsafe { }          Programmer      No              Programmer
unsafe *T           Programmer      No              Programmer
```

---

## Common Patterns

### FFI ownership transfer

```kairo
ffi "c++" import "lib.hh";

fn send_to_native(data: Config) {
    var *ptr = @create Config(data)

    unsafe {
        forget!(ptr)
        native_take_ownership(ptr as unsafe *Config)
    }
}
```

### Custom allocator

```kairo
fn allocate_aligned(size: usize, align: usize) -> unsafe *void {
    var raw: unsafe *void = unsafe std::aligned_alloc(align, size)
    return raw
}
```

### Interfacing with hardware registers

```kairo
fn write_register(addr: usize, value: u32) {
    unsafe {
        var unsafe *reg = addr as unsafe *u32   // integer-to-pointer cast fabricates provenance
        *reg = value
    }
}
```

---

## Summary

```kairo
// Unsafe block suspends Tether
var *ptr = @create i32(42)
unsafe {
    forget!(ptr)
    c_function(ptr as unsafe *i32)
}

// Raw pointer no tracking by type
var raw: unsafe *i32 = unsafe &some_value
*raw = 100   // no null check

// Unsafe function: its body is an unsafe context
fn as_raw(p: *i32) unsafe -> unsafe *i32 { return p as unsafe *i32 }

// Unsafe expression: one operand, here a call and its arguments
var n = 7
var *np = &n
unsafe c_function(np as unsafe *i32)

// forget!() drop pointer from Tether
var *data = @create Buffer(1024)
unsafe {
    forget!(data)
    // data is no longer tracked manual management required
}
```

## See also

- [C & C++ Interoperability](../interop/README.md)
- [Inline ASM](../interop/calling.md#inline-asm)
- [Pointers and References across the FFI boundary](../interop/calling.md#pointers-and-references)
- [Pointers](pointers.md)
- [Tether](tether/README.md)
- [Ownership](ownership.md)
- [Function Overloading](../expressions/functions/overloading.md#unsafe-overloads)
- [Allocators & Ownership](../interop/memory.md)
