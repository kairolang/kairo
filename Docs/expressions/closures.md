# Closures

A closure is an anonymous function that captures variables from its enclosing scope. In Kairo, lambdas and closures use the same syntax, the only distinction is whether the function captures anything. If it does, it's a closure. If it doesn't, it's a plain lambda.

---

## Basic Syntax

Anonymous functions are declared with `fn` followed by a parameter list, an optional return type, and a body. The body can be a block `{ ... }` or a single expression after `=`. The return type is inferred when omitted.

```kairo
var add = fn (a: i32, b: i32) -> i32 {
    return a + b
}

var twice = fn (x: i32) -> i32 = x * 2

add(3, 4)     // 7
twice(10)    // 20
```

Closures have the same type as [function pointers](functions/README.md#function-pointers) `fn(ParamTypes) -> ReturnType`. There is no separate closure type. The one exception is the raw function pointer `unsafe fn(ParamTypes) -> ReturnType` (a plain C function pointer): a closure that captures nothing converts to it, and a closure that captures does not, since it has no function pointer to give. See [Function Types](../types/type-system/README.md#function-types).

```kairo
var opr: fn(i32, i32) -> i32 = fn (a: i32, b: i32) -> i32 { return a + b }
```

`const` on a closure parameter makes the parameter read-only in the body. It is not part of the closure's type: `fn (const s: string) -> i32 { ... }` is a `fn(string) -> i32`, and the argument is passed as that type passes it.

---

## Capture Modes

By default, closures [capture variables](../memory/ownership.md#closure-captures) **by copy**. The closure receives its own copy of each captured variable, mutations inside the closure do not affect the original. In a script, a closure written in the top-level code captures the script's top-level variables by copy too; a function of the script reads the variable itself. A closure nested in such a closure sees the outer closure's copy: an inner `|*|` points at the copy, not the script's variable.

```kairo
var x = 10
var add_x = fn (y: i32) -> i32 {
    return y + x   // x is captured by copy
}

x = 999
add_x(5)   // 15, uses the copied value of x (10), not 999
```

### Capture by Pointer `|*|`

To capture all variables by pointer, append `|*|` after the parameter list. The closure can read and modify the original variables through explicit dereference:

```kairo
var count = 0
var increment = fn ()|*| {
    *count += 1   // modifies the original count
}

increment()
increment()
count   // 2
```

Inside the closure each captured name is a `*T`, whether or not its declaration spells a type, so members are reached with `->`: `items->push(x)`. Writing `items.push(x)` is R027E.

### Const Pointer Capture

To capture variables by const pointer, use `|const *name, ...|` in the capture list. The closure can read but not modify the originals:

```kairo
var x = 10
var y = 20
var z = 30

var closure = fn (a: i32)|const *x, const *y, const *z| -> i32 {
    return a + *x + *y + *z   // can read but not modify
}
```

### Mixed Capture `|a, *b|`

Specify capture mode per variable. Unqualified names are captured by copy, `*`-prefixed names by pointer:

```kairo
var a = 10
var b = 20

var closure = fn (x: i32)|a, *b| -> i32 {
    *b += 1       // modifies the original b
    return x + a + *b   // a is a copy, b is a pointer
}

closure(5)   // 5 + 10 + 21 = 36
a            // still 10
b            // 21
```

### Empty Capture List `||`

An explicit empty capture list prevents the default capture-by-copy behavior. The closure captures nothing, any reference to an outer variable is a compile error:

```kairo
var x = 10
var no_capture = fn ()|| -> i32 {
    return 42      // ok, no outer variables referenced
}

// var bad = fn ()|| -> i32 {
//     return x    // compile error: x is not captured
// }
```

### Capture Summary

| Syntax | Behavior |
|---|---|
| *(none)* | All captures by copy (default) |
| `\|\|` | No captures allowed |
| `\|*\|` | All captures by pointer |
| `\|a, b\|` | Named variables captured by copy |
| `\|*a, *b\|` | Named variables captured by pointer |
| `\|const *a, const *b\|` | Named variables captured by const pointer |
| `\|a, *b\|` | Mixed, `a` by copy, `b` by pointer |

---

### Move-only Captures

A closure that captures a move-only value holds it by move, so its `fn` value cannot be copied. Store it where it is written, or hand a local off with `std::move(f)` (`s.f = std::move(f)`, `v.push(std::move(f))`). A copy the compiler sees is [SC182E](../errors/diagnostics.md); a copy it cannot see (out of a field, or inside a function given the value through `std::move`) stops the program.

## Default Parameters

Closures support [default parameter values](functions/parameters.md#default-parameters), matching the behavior of regular functions:

```kairo
var greet = fn (name: string = "world") {
    std::io::println(f"Hello, {name}!")
}

greet()          // "Hello, world!"
greet("Alice")   // "Hello, Alice!"
```

The defaults belong to the variable the closure is written into, while that variable can hold no other function. A call through a copy, a `fn` parameter, or a variable that is reassigned, passed as `&f` or captured by pointer must pass every argument (SC099E).

---

## Generic Closures

Closures can be [generic](../abstraction/generics.md), declaring type parameters before the parameter list:

> [!NOTE]
> A generic closure compiles as the initializer of a local `var` or `const` with no written type, and it is called by its name in the body that declares it. Passing it as an argument, using it other than by calling it, or declaring it at file scope is [SC116E](../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported). Use a named generic function there. See [Status](https://www.kairolang.org/docs/status/).

```kairo
fn main() -> i32 {
    var identity = fn <T>(x: T) -> T {
        return x
    }

    var a = identity(42)        // i32
    var b = identity("hello")   // string
    return a
}
```

---

## Modifiers

Closures support the `panic`, `volatile`, and `async` [modifiers](functions/declarations.md#function-modifiers). Modifiers appear after the capture list (if present) and before the return type. Order between modifiers does not matter. A closure can also use `-> !` to indicate it [never returns](functions/README.md#no-return-).

A panicking closure must **declare its panic set**, `panic(E1, E2)`: a bare `panic` on a closure is an error whose fix-it writes the set inferred from the body. The set is then visible where the closure is written, and it matches the [function type](functions/README.md#function-pointers) the closure is stored in, which needs a declared set too.

```kairo
struct Failed {
    fn op panic (const self) -> string { return "failed" }
}

var risky = fn () panic(Failed) -> i32 {
    if bad_condition {
        panic Failed {}
    }
    return 42
}

var side_effect = fn () volatile {}

var background = fn () async {}

var all_three = fn () volatile async panic(Failed) -> i32 {
    return 100
}

var divergent = fn () -> ! {
    crash!()   // never returns; `panic` and `-> !` cannot be combined
}
```

> [!NOTE]
> Closures cannot be `eval`, `const`, `unsafe`, `virtual`, `override`, `inline`, or `final`.

> [!NOTE]
> An `async` closure that is also `panic`, like `all_three`, is not supported yet ([SC116E](../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported)). See [Status](https://www.kairolang.org/docs/status/#not-compiled-yet).

See [Panic](../errors/panic.md) for the full panic model.

---

## Nested Closures

Closures can return or contain other closures, in both expression body and block body forms:

```kairo
// Expression body: outer closure returns inner closure
var nested = fn () = fn (x: i32) -> i32 = x * 2

// Block body: outer closure builds and returns inner closure
var nested_block = fn () -> fn(i32) -> i32 {
    return fn (x: i32) -> i32 { return x + 1 }
}

// Mixed: block outer, expression inner
var nested_mixed = fn () -> fn(i32) -> i32 {
    var offset = 10
    return fn (x: i32) -> i32 = x + offset
}
```

---

## Tether and Lifetime Safety

The compiler reports this escape (SC484E) when a closure that captures a local or parameter by pointer is returned or stored past the variable.

[Tether](../memory/tether/README.md) tracks closure captures the same way it tracks any other borrow. If a closure captures a variable by pointer and the closure outlives the variable, Tether reports a hard error that names the fix: [promoting](../memory/tether/promotion.md) the capture to a smart pointer (shared, weak, or unique). Tether applies that change only when [`-ftether-writes`](../memory/tether/proof-model.md#-ftether-writes) is given, and reports a warning in place of the error.

```kairo
fn make_closure() -> fn() -> i32 {
    var x = 42
    return fn ()|*x| -> i32 { return *x }
    // Tether error: x is a stack local and the closure would outlive it;
    //   the error shows the fix (lift x to the heap, or capture by copy)
}
```

Capture by copy avoids this entirely, the closure owns its own copy and has no lifetime dependency on the original:

```kairo
fn make_closure() -> fn() -> i32 {
    var x = 42
    return fn () -> i32 { return x }   // ok, x is copied into the closure
}
```

> [!WARNING]
> Capturing stack-local variables by pointer in a closure that escapes the current scope is always a Tether error. There is no way to promote a pointer to a stack variable into a safe smart pointer. Use capture by copy for closures that outlive their enclosing scope.

---

## Closures vs Inner Functions

Inner functions (named functions declared inside another function) do **not** capture from the enclosing scope, they are self-contained. Referencing an outer variable from an inner function is a compile error:

```kairo
fn outer() -> i32 {
    var x = 10

    fn inner(y: i32) -> i32 = y + 1     // ok, does not reference x
    // fn inner(y: i32) -> i32 = y + x  // compile error: x is not in scope

    return inner(x)   // pass x explicitly
}
```

If you need to reference enclosing variables by pointer, use a closure. If you don't, prefer an inner function, it has no capture overhead and makes the data flow explicit.

---

## Passing Closures to Functions

Since closures share the `fn` pointer type, they can be passed to any function expecting a function pointer. A parameter of the raw type `unsafe fn(...)`, such as a C callback, takes only a closure that captures nothing:

```kairo
fn apply(f: fn(i32) -> i32, x: i32) -> i32 {
    return f(x)
}

apply(fn (x: i32) -> i32 { return x * 2 }, 21)   // 42

var triple = fn (x: i32) -> i32 { return x * 3 }
apply(triple, 10)   // 30
```

Higher-order patterns work naturally:

```kairo
fn map(data: [i32], transform: fn(i32) -> i32) -> [i32] {
    var result: [i32]
    for item in data {
        result.push(transform(item))
    }
    return result
}

var doubled = map([1, 2, 3], fn (x: i32) -> i32 { return x * 2 })
// doubled == [2, 4, 6]
```

---

## Summary

```kairo
// Lambda, no capture
var add = fn (a: i32, b: i32) -> i32 { return a + b }

// Expression body
var twice = fn (x: i32) -> i32 = x * 2

// Closure, capture by copy (default)
var x = 10
var add_x = fn (y: i32) -> i32 { return y + x }

// Closure, capture all by pointer
var count = 0
var inc = fn ()|*| { *count += 1 }

// Closure, empty capture list (no captures)
var none = fn ()|| { return 42 }

// Closure, mixed capture
var a = 1
var b = 2
var mix = fn ()|a, *b| { *b += a }

// Generic closure
var id = fn <T>(x: T) -> T { return x }

// Nested closures
var nested = fn () = fn (x: i32) -> i32 = x * 2

// Modifiers
var risky = fn () panic(Failed) -> i32 { return 42 }
var divergent = fn () -> ! { crash!() }

// Passing closures
fn apply(f: fn(i32) -> i32, x: i32) -> i32 = f(x)
apply(fn (x: i32) -> i32 { return x * 2 }, 5)   // 10
```

---

## See also

- [Functions](functions/README.md#function-pointers)
- [Ownership](../memory/ownership.md#closure-captures)
- [Tether](../memory/tether/README.md)
- [Ownership and Promotion](../memory/tether/promotion.md)
- [Threading](../memory/tether/threading.md)
- [Generators](functions/generators.md)
- [Function Declarations](functions/declarations.md#function-modifiers)
- [Panic](../errors/panic.md)
