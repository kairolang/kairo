# Compile-Time Eval

The `eval` keyword forces compile-time evaluation. An `eval` variable, function, or control flow construct must be fully resolvable at compile time if it depends on runtime values, the compiler emits an error. There is no "maybe compile-time, maybe runtime" mode. `eval` means compile-time, always.

---

## Eval Variables

`eval` declares a [binding](../basics/variables.md#compile-time-constants-eval) whose value is computed at compile time. The result is baked into the binary as a constant:

```kairo
eval PI = 3.14159265358979
eval MAX_BUFFER = 1024 * 1024
eval HEADER_SIZE = sizeof u32 + sizeof u16 + sizeof u8
```

`eval` bindings are implicitly `const` they cannot be reassigned (writing `eval const` or `const eval` is accepted and means the same). The initializer must be a compile-time evaluable expression. Taking `&` of an `eval` binding gives a `*const T` pointer; see [Pointers](../memory/pointers.md#the-address-of-a-const-binding).

An `eval` binding or `eval fn` can be declared anywhere a declaration can: at file scope, inside a `module`, as a class member, or in a function body. An imported `eval` binding is a compile-time constant in the importing module too (`eval NEXT = lib::N + 1`), and so is it to C++ code that includes the module.

### Type annotation

Type annotations are optional. The compiler infers the type from the initializer:

```kairo
eval N = 10           // i32
eval NAME = "Kairo"   // string
eval N: u64 = 10      // explicitly u64
```

### Usage as generic arguments

`eval` variables can be used wherever a compile-time constant is required, including array sizes and [generic arguments](../abstraction/generics.md):

```kairo
eval BUFFER_SIZE = 256

var buffer: [u8; BUFFER_SIZE]

eval TABLE_WIDTH = 16
eval TABLE_HEIGHT = 16
var grid: [[f64; TABLE_WIDTH]; TABLE_HEIGHT]
```

---

## Eval Functions

An `eval` function must be fully evaluable at compile time. The compiler executes it during compilation and replaces the call site with the result:

```kairo
eval fn factorial(n: i32) -> i32 {
    if n <= 1 { return 1 }
    return n * factorial(n - 1)
}

eval FACT_10 = factorial(10)   // computed at compile time: 3628800
```

Called from run-time code, an `eval fn` still runs at compile time: an argument that reads a parameter or a `var` is an error (SC192E).

### Calling other eval functions

Eval functions can call other eval functions:

```kairo
eval fn square(x: i32) -> i32 = x * x

eval fn sum_of_squares(n: i32) -> i32 {
    var total = 0
    for i in 1..=n {
        total += square(i)
    }
    return total
}

eval RESULT = sum_of_squares(10)   // 385
```

### Recursion

Eval functions can be recursive. The compiler evaluates the recursion at compile time:

```kairo
eval fn fib(n: i32) -> i32 {
    if n <= 1 { return n }
    return fib(n - 1) + fib(n - 2)
}

eval FIB_20 = fib(20)   // 6765
```

> [!WARNING]
> Deeply recursive eval functions can significantly increase compile times. The compiler may impose a recursion depth limit to prevent unbounded compilation.

---

## Restrictions

Eval bodies must be deterministic and free of side effects. The following are not permitted inside `eval` functions or `eval` variable initializers:

| Not allowed | Reason |
|---|---|
| Heap allocation (`@create`, `[T]` growth) | No runtime allocator at compile time |
| IO operations (file, network, console) | Side effects |
| Pointer operations (`*T`, `unsafe *T`) | No addressable memory at compile time |
| `async` / `await` / `spawn` | No runtime scheduler at compile time |
| `panic` | No runtime error handler at compile time |
| Global, static, or thread variables that are not `eval` (a `const` global is initialized at run time) | Side effects across evaluations; no value at compile time |
| Calls to non-`eval` functions | Cannot guarantee compile-time evaluation |
| Locals whose type has a non-trivial destructor | No runtime to run it at compile time |
| A `where` clause on an `eval` function | Use `requires` |

### What is allowed

| Allowed | Examples |
|---|---|
| Arithmetic and logic | `+`, `-`, `*`, `/`, `%`, `&&`, `\|\|`, `!` |
| Comparisons | `==`, `!=`, `<`, `>`, `<=`, `>=` |
| Control flow | `if`/`else`, `for`, `while`, `loop`, `match` |
| Local variables | `var`, `const` within the eval body |
| Calling other `eval` functions | `eval fn` calls; a C++ `constexpr` or `consteval` function from an `ffi` header |
| C++ `constexpr` variables | `eval MASK: u32 = K_EPOLLIN \| K_EPOLLRDHUP` with `constexpr unsigned K_EPOLLIN = EPOLLIN;` in the header, static members included ([C/C++ interop](../interop/README.md)) |
| `sizeof`, `alignof`, `offsetof S.f` | Type size and field offset queries |
| Bit casts | `__builtin_bitcast<u32, f32>(F)`, between any two types of one size, scalars and lane vectors |
| `typeof` (type position) | Compile-time type resolution |
| Struct/enum construction (trivial) | Literal aggregate initialization |
| String literals | `eval NAME = "Kairo"`, a `string` parameter or result of an `eval fn` (not f-strings, which format into a heap buffer) |
| Fixed-size arrays (`[T; N]`) | Stack-like allocation in the evaluator |

---

## Eval If

`eval if` selects a branch at compile time. The condition must be a compile-time constant. Only the selected branch is compiled: the others are not type-checked and produce no code. Imports are resolved before the branch is chosen, so an `import` in an untaken branch must still resolve on the target: its module must exist, and the names a named import lists must be in it. A glob import (`import m::*`) lists no names. Such an import binds nothing, a named one included (its names are checked against the module, then not bound): outside its branch, its module name, alias and glob names are not in scope, and the module is compiled only if another import reaches it.

An interface body and an extension body take `eval if` too: a function in the selected branch of an interface is one of its requirements, a function in the selected branch of an extension is one of its methods, and the other branches add nothing.

```kairo
eval if defined!(__linux__) {
    fn init_platform() { /* linux-specific */ }
} else if defined!(_WIN32) {
    fn init_platform() { /* windows-specific */ }
} else {
    fn init_platform() { /* fallback */ }
}
```

`eval if` can appear at the top level, in a `module` or in a class body (selecting between declarations) or inside function bodies (selecting between code paths). The declarations of the selected branch belong to the enclosing scope, exactly as if the `eval if` were not there: at file scope and in a module they are the scope's declarations, in a class body a `var` is a field and a `fn` a method, and in a function body the branch's locals are the function's.

A chain may also continue with `else eval if`: `eval if a { } else eval if b { } else { }` is the nested `else { eval if b { } else { } }`, and each condition is decided as in that form. In a function body it may follow a run-time `if`: in `if n > 5 { } else eval if MODE == 2 { } else { }` the `eval if` part is decided inside the `else` branch.

Outside a function body the condition decides which declarations exist. It may use literals, `eval` constants (including ones an earlier `eval if` declared), `!`, `&&`, `||`, comparisons, integer arithmetic, [`defined!`](macros/builtin.md#conditional), and type facts: `sizeof` and `alignof` of builtins (lane vectors and masks included), pointers, arrays, and plain enums and structs of them, the five [lane vector queries](../basics/primitives/lane-vectors.md#generic-code) of a concrete type, and `is_trivially_copyable!(T)` / `is_trivially_destructible!(T)` of any concrete type, and a `typeof A == B` comparison of primitives, type names and aliases. A condition that reads a type fact is decided once types are known, and the branch kept matches the size and alignment the program has at run time. Its branches may declare functions, constants and fields, not types. Calling an `eval fn` there is an error, and so is a type fact that depends on a generic parameter: a generic's members are the same for every instantiation, so select a type instead, with a partial specialization chosen by a `requires` clause. Inside a function body a condition that depends on a generic parameter (`sizeof T`) is decided per instance, and only the taken branch is instantiated. A `compile_error!` in such a branch is reported for each instance that takes it, when the program is built, and for no other instance. A function-body condition on a type fact of a concrete type (`sizeof`, `alignof`, `is_trivially_copyable!`, `is_trivially_destructible!`) discards its untaken branch. In the taken branch of `eval if T impl I` (one for each `&&` conjunct), `T` has the bound `I`: it can be passed where an `I` is required, not only used for method calls.

```kairo
eval if sizeof usize == 8 {
    eval WORD_BITS = 64
} else {
    eval WORD_BITS = 32
}
```

A branch of an `eval if` whose condition asks `defined!` is not expanded when the condition is false: macros in it need not exist. The same holds for any condition Sema decides: an unknown macro in a branch Sema discards is not an error. When the name is not a Kairo macro or `-D` name, the compiler decides the branch after reading C headers, and an unknown macro in it is an error only if the branch is kept. A branch the preprocessor decides is false defines no macro, so a fallback `eval if !defined!(SIZE) { macro SIZE! { 64 } }` yields to `-D SIZE=128`, and a branch and its `else` may each define the same macro. The preprocessor decides a condition made only of `true`, `false`, `!`, `&&`, `||`, parentheses and `defined!`; in a file with no `ffi` import, `defined!` of a name that is no Kairo macro and no `-D` name is answered from the target's predefined macros. A macro defined in a branch it cannot decide (a condition that reads an `eval` constant, a comparison, a type fact, or a macro an `ffi` header defines) is S109E, because macros expand before the branch is chosen and the macro would exist whether or not the branch is kept. Define the macro outside the branch and select its value with an `eval` constant. A macro inside a block the branch declares, such as a function body, goes with the branch. The text of a decided-false branch other than its macros is still read by the parser, so it must parse, and is dropped at type check.

```kairo
eval if defined!(HAVE_FAST_PATH) {
    fn init() { fast_path_init!() }   // fast_path_init! need not exist when HAVE_FAST_PATH is undefined
} else {
    fn init() { }
}
```

```kairo
struct Plain { var x: i32 }

class Holder {
    eval if is_trivially_copyable!(Plain) {
        var fast: Plain        // the member set is chosen once types are known
    } else {
        var slow: *Plain
    }
}
```

```kairo
fn <T> process(x: T) -> T {
    eval if sizeof T <= 8 {
        return fast_path(x)
    } else {
        return slow_path(x)
    }
}
```

### Type-based branching

`eval if` combined with [`typeof`](../types/type-system/README.md#compile-time-typeof) enables type-specialized code paths in generic functions:

```kairo
fn <T> serialize(value: T) -> [byte] {
    eval if typeof T == i32 {
        return int_to_bytes(value)
    } else if typeof T == string {
        return value.to_bytes()
    } else {
        return generic_serialize(value)
    }
}
```

The unselected branches are not type-checked, so they can contain code that would be invalid for the current `T`. This is the mechanism for writing type-specialized generic code without separate [overloads](../expressions/functions/overloading.md).

`eval if T impl I` asks whether `T` implements the interface `I` for each instance. In the taken branch `T` has the bound `I`, so `==` compiles there when `T` implements `Eq`. Each `&&` conjunct gives one more bound:

```kairo
fn <T> same(a: T, b: T) -> bool {
    eval if T impl Eq && T impl Hash {
        return a == b
    } else {
        return false
    }
}
```

> [!NOTE]
> Not yet: today a generic body is checked once against its bounds, so both branches are type-checked and the example above does not compile. See [Status](https://www.kairolang.org/docs/status/).

See [Control Flow](../expressions/control-flow.md#compile-time-branching) for `eval if` in the context of control flow.

---

## Eval For

`eval for` unrolls a loop at compile time: the body is compiled once per value, and in each copy the loop variable is a compile-time constant, so it can be tested with `eval if`:

```kairo
fn fill_squares(@inout table: [i32; 16]) {
    eval for i in 0..16 {
        table[i] = i * i        // sixteen assignments, no loop at run time
    }
}

var squares: [i32; 16]
fill_squares(&squares)
```

What an `eval for` can iterate:

| Iterable | Example |
|---|---|
| A range whose bounds are compile-time values | `eval for i in 0..N`, `eval for i in -3..=3` |
| An `eval` array, or an array literal of compile-time values | `eval for p in PRIMES` |
| A call of an `eval` generator | `eval for k in evens(10)` |

Anything else (a run-time bound, a `var` array, a generator that is not `eval`) is a compile error. `continue` and `break` work as in any loop, and so does `return` out of the enclosing function.

An `eval` generator is an `eval fn` that yields. It runs at compile time, so it can do whatever an `eval fn` can, loops and conditions included, and the `eval for` iterates the values it yielded:

```kairo
eval fn evens(n: i32) -> yield i32 {
    for var k: i32 = 0; k < n; ++k {
        if k % 2 == 0 { yield k }
    }
}

fn sum_evens() -> i32 {
    var total = 0
    eval for e in evens(10) { total += e }   // 0 + 2 + 4 + 6 + 8
    return total
}
```

An eval generator can only be iterated by an `eval for`.

In each copy the loop variable is a constant, so it can also size an array or be a generic value argument:

```kairo
eval for i in 0..3 {
    var row: [i32; i + 1]       // 1, 2, then 3 elements
    row[i] = 1
}
```

Inside an `eval fn` the whole function already runs at compile time, so an `eval for` there is an ordinary loop, and its bounds may be the function's parameters (see `sum_range` in the [Summary](#summary)).

---

## Eval Assert

`eval assert cond, "message"` checks a condition at compile time. A false condition is a compile error that shows the message, which is optional. `eval assert` is the only spelling: the older `assert static` is an error (S117E) whose fix-it rewrites it to `eval assert`.

```kairo
eval assert sizeof usize >= 4, "usize holds a pointer"

struct Header {
    var tag: u16
    var len: u16
    eval assert sizeof Header == 4, "Header is four bytes"
}
```

The condition must be a compile-time expression. It stands in a function body, at the top level of a file (beside `fn main` in the root file), at module scope and in a struct, class or union body. In a type body it is checked once the type is complete, so `sizeof` and `offsetof` of the type itself work; in a generic type it is checked for each instance. It is an error in an interface or extension body (S048E).

## Eval and Types

`eval` works with any type that can be constructed and manipulated at compile time:

### Primitives

All integer, float, bool, char, and string types are eval-compatible:

```kairo
eval X = 42
eval PI = 3.14159
eval FLAG = true
eval INITIAL = 'K'
eval NAME = "Kairo"
```

A string literal is a compile-time value wherever it is used at compile time: an `eval` binding, the body of an `eval fn`, an argument of an `eval fn` called from ordinary code, a field of an eval class. An `eval fn` can take and return a `string`, and an eval class can hold one:

```kairo
eval fn greet() -> string { return "hi!" }
eval GREETING = greet()

class Config {
    pub var label: string
    eval fn Config(self, label: string) { self.label = label }
}
eval DEFAULT = Config("default")
```

An f-string is not a compile-time value: it formats into a buffer allocated at run time.

Float arithmetic in an `eval` context is IEEE 754 and is never refused for its value: `0.0 / 0.0` is a NaN, `1.0 / 0.0` an infinity, and `inf - inf` and `0.0 * inf` are NaNs, as at run time. This holds for every float an `eval` context takes (`f16`, `bf16`, `f32`, `f64`, `f80`, `f128`).

```kairo
import std::io

eval ZERO: f64 = 0.0
eval NOT_A_NUMBER: f64 = ZERO / ZERO
eval INFINITE: f64 = 1.0 / ZERO

fn main() -> i32 {
    io::println(f"{NOT_A_NUMBER != NOT_A_NUMBER} {INFINITE}")     // true inf
    return 0
}
```

Results are correctly rounded, subnormals included, and compile-time evaluation never fuses a multiply and an add: `a * b + c` rounds twice in `eval` where run-time code may round once ([Compliance](https://www.kairolang.org/docs/compilence/#floating-point-ieee-754-2019)). `--fp-model=fast` and `@float_mode(fast)` change run-time code only. Which NaN an operation produces (sign, quiet bit, payload) is not promised, in `eval` or at run time.

The primitives' [limits](../basics/primitives/README.md#limits) are compile-time values too: `eval BIG = u32::MAX`, `eval TINY = f64::MIN_POSITIVE`, and `eval if usize::BITS == 64 { ... }`.

### Fixed-size arrays

```kairo
eval PRIMES = [2, 3, 5, 7, 11, 13, 17, 19]
eval IDENTITY: [f64; 4] = [1.0, 0.0, 0.0, 1.0]
```

### Lane vectors

[Lane vectors and masks](../basics/primitives/lane-vectors.md) are compile-time values: an `eval` binding or field, an `eval fn`'s parameters, locals and result, the operand of `eval e` and a `requires` predicate take them. A constant list literal of eval elements is a lane vector, and every lane operator, `as` and `__builtin_simd_` form works, as does a lane read, and a lane write or compound assignment on a local of an `eval fn`. A condition that is a lane comparison must still end in a `bool`: `__builtin_simd_all(A == B)`.

```kairo
import std::io

type f32x4 = __builtin_f32x4

eval fn dot4(a: f32x4, b: f32x4) -> f32 {
    return __builtin_simd_reduce_add(a * b)
}

eval A: f32x4 = [1.0, 2.0, 3.0, 4.0]
eval HALF: f32x4 = __builtin_simd_splat<f32x4>(0.5)
eval D: f32 = dot4(A, HALF)
eval CLAMPED: f32x4 = __builtin_simd_min(A, __builtin_simd_splat<f32x4>(2.5))

fn main() -> i32 {
    io::println(f"{D} {CLAMPED}")     // 5 [1, 2, 2.5, 2.5]
    return 0
}
```

An operation gives, lane for lane, the bits it gives at run time, on every target and CPU level: integer lanes wrap and shift as at run time, float lanes round once per operation, `__builtin_simd_fma` is fused and `__builtin_simd_sqrt` correctly rounded, and reductions use the fixed tree of the run-time form. No operation is refused for its value. The exceptions are the NaN's bits (above) and the multiply-and-add fusion above, so `a * b + c` on lanes can differ from the run-time result by one rounding at a CPU level that has a fused multiply-add; `__builtin_simd_fma` is one rounding in both.

A constant lane index outside the vector is SC291E. A variable index that is out of range while an `eval fn` runs is an error at the call that started the evaluation, as for a fixed array. A pointer, `&v` and a run-time operand are errors as in any `eval` context, and so is an f-string, a lane hole included (SC116E).

### Structs (trivially constructible)

```kairo
struct Point {
    var x: f64
    var y: f64
}

eval ORIGIN = Point { x: 0.0, y: 0.0 }
eval UNIT_X = Point { x: 1.0, y: 0.0 }
```

### Enums (plain and ADT)

```kairo
enum Mode { Debug, Release, Test }
eval BUILD_MODE = Mode::Release
```

### Types that are NOT eval-compatible

Classes with constructors that are not marked `eval`, classes and function who leak allocations across the function boundary, can not be used in `eval` context.

---

## Eval vs Const

| | `eval` | `const` |
|---|---|---|
| Evaluation time | Compile time only | Runtime (at initialization) |
| Initializer | Must be compile-time evaluable | Any expression |
| Reassignment | No | No |
| Can use in array sizes | Yes | No |
| Can use as generic argument | Yes | No |
| Heap allocation in initializer | No | Yes |
| IO in initializer | No | Yes |

[`const`](../basics/variables.md#constants) is an immutable binding. `eval` is a compile-time computed value. Use `const` for values that are fixed after initialization but may depend on runtime computation. Use `eval` for values that must be known at compile time.

```kairo
const config = load_config("config.toml") // runtime: reads a file
eval MAX_CONNECTIONS = 1024               // compile time: baked into binary
```

---

## Eval and Requires Clauses

`eval` expressions are valid in `requires` clauses. When a `requires` clause contains only `eval`-compatible expressions, it is checked at compile time:

```kairo
fn <T> stack_alloc() -> T
  requires sizeof T <= 4096 {
    // guaranteed at compile time: T fits on the stack
}
```

> [!WARNING]
> Using `eval` and [`where`](../abstraction/where.md#what-where-cannot-do) will cause a compile error. Only `requires` based bounding is allowed in a `eval` context.

See [Requires Clauses](../abstraction/requires.md) for the full constraint system.

---

## Eval in Classes

Inside a class, `eval` marks three different things:

- **An `eval` field** is a compile-time constant of the class, one value shared by every object (like a `static` field, but computed at compile time). It is read as `ClassName::NAME` and cannot be assigned.
- **An `eval` method** runs at compile time. It can be called wherever its object and arguments are compile-time values; it takes `const self` to be called on an `eval` object (an `eval` binding is const).
- **An `eval` constructor** makes the class an *eval class*: its objects can be built at compile time, so an `eval` binding can hold one. The same constructor builds an object at run time too, as long as its arguments are compile-time values.

An `eval` field can be an array length (`[i32; Grid::W]`), also for a field of its own class when its initializer is plain arithmetic over literals and constants. One whose value has to be computed by calling an `eval fn` cannot size a field of its own class: inside its own body the class is still incomplete, so the value does not exist there yet. The compiler reports it (SC116E) and offers to move the constant to module scope, where it can size the field. For the same reason, a field's length may call an `eval fn` (`var a: [i32; size()]`) only when that function does not itself need the class: one that takes `sizeof` of it, builds a local of it or is a method of it is an error.

A class can mix `eval` and regular members; regular methods cannot be called from compile-time code. A class with a non-trivial [destructor](../types/classes/lifecycle.md#destructors---op-finally) cannot be an `eval` value: a compile-time object is never destroyed. A destructor cannot be `eval` (SC290E). An `eval` constant cannot have a slice type yet (SC116E); use a fixed array.

```kairo
eval FNV_OFFSET: u64 = 2166136261
eval FNV_PRIME: u64  = 16777619

class Hasher {
    pub eval SEED: u64 = FNV_OFFSET       // a class constant
    pub var state: u64                    // per-object state, set by the constructor

    eval fn Hasher(self, start: u64) { self.state = start }

    eval fn mix(const self, b: u64) -> u64 {
        return (self.state ^ b) * FNV_PRIME
    }
}

eval H     = Hasher(Hasher::SEED)   // a compile-time object
eval MIXED = H.mix(7)               // computed at compile time
```

## Summary

```kairo
// Eval variable
eval MAX_SIZE = 1024 * 1024
eval TABLE_SIZE = 256

// Eval function
eval fn power(base: i32, exp: i32) -> i32 {
    if exp == 0 { return 1 }
    return base * power(base, exp - 1)
}

eval TWO_TO_16 = power(2, 16)   // 65536

// Eval as array size
var buffer: [u8; MAX_SIZE]

// Eval if (platform selection)
eval if defined!(__linux__) {
    eval CACHE_LINE = 64
} else {
    eval CACHE_LINE = 128
}

// Eval if (type specialization)
fn <T> zero() -> T {
    eval if typeof T == i32 { return 0 }
    else if typeof T == f64 { return 0.0 }
    else if typeof T == string { return "" }
    else if typeof T == bool { return false }
}

// Eval for (compile-time loop)
eval fn sum_range(n: i32) -> i32 {
    var total = 0
    eval for i in 1..=n {
        total += i
    }
    return total
}

eval SUM_100 = sum_range(100)   // 5050
```
## See also

- [Compile-time constants](../basics/variables.md#compile-time-constants-eval)
- [Compile-time `typeof`](../types/type-system/README.md#compile-time-typeof)
- [Conditional macros](macros/builtin.md#conditional)
- [Requires Clauses](../abstraction/requires.md)
- [Generics](../abstraction/generics.md)
- [Macros](macros/README.md)
- [Attributes](attributes/README.md)
