# Functions

Functions in Kairo follow a consistent declaration syntax for both free functions and class methods. The full grammar covers visibility, ABI linkage, generics, modifiers, bounds, and return types all optional except the `fn` keyword, the name, and the parameter list.

## In this section

- [Default, Named, and Variadic Parameters](parameters.md)
- [Parameter Passing Modes](parameter-modes.md)
- [Function Overloading](overloading.md)
- [Generators](generators.md)
- [Function Declarations](declarations.md): modifiers, visibility, ABI and linkage, forward declarations

---

## Declaration Syntax

```kairo
fn name(param1: Type1, param2: Type2) -> ReturnType {
    // body
}
```

The full grammar:

```bnf
function_declaration ::= visibility? abi_mod? leading_mods? "fn" generics? identifier
                         "(" parameter_list? ")" function_mods? ("->" return_type)? constraint? body

visibility    ::= "pub" | "priv" | "prot"
abi_mod       ::= ("ffi" string_literal) | "static" | "virtual" | "override"
leading_mods  ::= ("inline" | "eval")*       ; same meaning as in function_mods
generics      ::= "<" generic_param_list ">"
function_mods ::= ("const" | "volatile" | "unsafe" | "eval" | "async" | "final" | "panic" | "inline")*
constraint    ::= "requires" expression
return_type   ::= type | "!"
body          ::= block | "=" expression | ε        ; ε = forward declaration
```

All parts except `fn`, the name, and the parenthesized parameter list are optional. When the return type is omitted, it defaults to `void`.

---

## Parameters

Parameters are declared as `name: Type`. Each parameter requires an explicit type annotation there is no parameter type inference.

```kairo
fn greet(name: string, loud: bool) {
    if loud {
        std::io::println(f"HELLO, {name}!")
    } else {
        std::io::println(f"Hello, {name}.")
    }
}
```

Default parameters, named arguments, and variadic functions are covered in [Default, Named, and Variadic Parameters](parameters.md).

Parameter passing modes are covered in [Parameter Passing Modes](parameter-modes.md#parameter-passing-modes).

---

## Return Types

### Explicit return

```kairo
fn add(a: i32, b: i32) -> i32 {
    return a + b
}
```

### Implicit `void`

When no return type is specified, the function returns `void`:

```kairo
fn log(msg: string) {
    std::io::println(msg)
}

fn log_explicit(msg: string) -> void {   // equivalent
    std::io::println(msg)
}
```

### Arrays are not returned

A function cannot return a fixed array `[T; N]` by value. Return a vector `[T]`, or fill an [`@inout` parameter](parameter-modes.md):

```kairo
fn make() -> [i32; 3] { ... }           // compile error: 'make' returns an array
fn make() -> [i32] { return [1, 2, 3] } // ok: the caller owns a vector
fn make(@inout out: [i32; 3]) {         // ok: the caller owns the array
    out[0] = 1; out[1] = 2; out[2] = 3
}
```

Returning a slice literal is also an error, because the literal's storage ends with the function. See [Primitives](../../basics/collections.md#how-long-a-slice-literals-storage-lives).

### No-return `!`

Functions that never return (they crash, loop forever, or call a no-return function) use `!` as their return type:

```kairo
fn fatal(msg: string) -> ! {
    std::io::println(f"Fatal: {msg}")
    crash!()
}

fn event_loop() -> ! {
    loop {
        process_events()
    }
}
```

`!` is the **[no-return type](../../types/type-system/README.md#the-never-type-)**. It is a subtype of every type, meaning it can appear anywhere a value is expected:

```kairo
var x: i32 = if valid => compute() else => fatal("bad state")
// fatal() returns ! which coerces to i32
```

> [!WARNING]
> No-return functions cannot have a [`panic` specifier](../../errors/panic.md#the-panic-specifier). Since `panic` acts as an alternative return path, it contradicts the guarantee that the function never returns. The compiler rejects `fn f() panic -> !`.

Special return types and generators are covered in [Generators](generators.md).

---

## Expression-Bodied Functions

Single-expression functions can use the `=` shorthand, omitting braces and `return`:

```kairo
fn add(a: i32, b: i32) -> i32 = a + b
fn square(x: f64) -> f64 = x * x
fn greeting(name: string) -> string = f"Hello, {name}!"
```

The return type annotation is optional for expression-bodied functions it is inferred from the expression when omitted. This is the only form of [return type inference](../../types/type-system/README.md#return-type-inference) in Kairo; block-bodied functions always require an explicit return type (or default to `void`).

```kairo
fn add(a: i32, b: i32) = a + b              // inferred as i32
fn greeting(name: string) = f"Hi, {name}!"  // inferred as string
```

Explicit annotations are still useful when you want to constrain or widen the inferred type:

```kairo
fn promote(x: i32) -> i64 = x as i64        // would otherwise infer i32
```

---

## Function Return

`return` exits the current function with a value. For `void` functions, `return` takes no operand.

```kairo
fn max(a: i32, b: i32) -> i32 {
    if a > b {
        return a
    }
    return b
}

fn log(msg: string) {
    std::io::println(msg)
    return   // explicit return from void function valid but optional
}
```

Early returns are permitted anywhere in a function body. The compiler verifies that all code paths return a value of the declared return type.

---

Function overloading is covered in [Function Overloading](overloading.md).

---

## Generic Functions

Generic functions declare [type parameters](../../abstraction/generics.md) in angle brackets before the function name:

```kairo
fn <T> identity(x: T) -> T {
    return x
}
```

Constrain type parameters with `impl` (interface conformance) or `derives` (class inheritance):

```kairo
fn <T impl Ord> max(a: T, b: T) -> T {
    return if a > b => a else => b
}

fn <T derives Serialize> serialize(value: T) -> [byte] {
    return value.to_bytes()
}
```

> [!NOTE]
> `impl` checks structural conformance the type satisfies the interface's required method signatures without needing an explicit `impl` declaration. `derives` checks polymorphic inheritance the type is a subclass of the specified class. See [Interfaces](../../abstraction/interfaces/README.md) and [Requires Clauses](../../abstraction/requires.md) for details.

### Requires Clauses

For constraints beyond type parameter bounds, attach a `requires` clause after the return type:

```kairo
fn <T impl ToString> print_value(value: T) requires sizeof T <= 64 {
    std::io::println(value as string)
}
```

Every primitive and `string` meet `ToString`. On a `string`, `value as string` is a copy.

`requires` is a compile-time gate: the condition must hold at compile time or the program does not compile. There is no runtime fallback and no dispatch. See [Requires Clauses](../../abstraction/requires.md) for the full constraint system and [Where Clauses](../../abstraction/where.md) for runtime-conditional overload dispatch.

---

Function modifiers, visibility, ABI and linkage, and forward declarations are covered in [Function Declarations](declarations.md).

---

## Function Pointers

Functions are first-class values. The type of a [function pointer](../../memory/pointers.md#function-pointers) is `fn(ParamTypes) -> ReturnType`:

```kairo
fn add(a: i32, b: i32) -> i32 = a + b
fn sub(a: i32, b: i32) -> i32 = a - b

var f: fn(i32, i32) -> i32 = add
f(3, 4)   // 7

f = sub
f(10, 3)  // 7
```

A generic function becomes the instance the `fn` type deduces; write `second<i32>` where no `fn` type is given:

```kairo
fn <T> second(a: T, b: T) -> T = b

var h: fn(i32, i32) -> i32 = second
```

An overloaded function becomes the overload whose type matches the `fn` type. If no overload matches, or more than one does, write the call or name a single function instead:

```kairo
fn ov(a: i32, b: i32) -> i32 = a + b
fn ov(a: f64, b: f64) -> f64 = a * b

var p: fn(i32, i32) -> i32 = ov   // the (i32, i32) overload
```

A non-generic overload is preferred to a generic one.

A `fn(...)` value holds a function or a [closure](../closures.md), including one that captures variables. Where only a plain function pointer will do (a C callback, a table of functions called often), write the raw type `unsafe fn(ParamTypes) -> ReturnType`. It is one machine word and is called directly, and a named function or a closure that captures nothing converts to it. A raw pointer converts to a `fn(...)` value, but a `fn(...)` value does not convert back. See [Function Types](../../types/type-system/README.md#function-types).

```kairo
struct Handlers {
    var on_alloc: unsafe fn(usize, usize) -> unsafe *u8
}
```

A method is not a value: wrap it in a closure, `fn (p: *Sq) -> f64 { return p->area() }`.

A function type for a function that may [panic](../../errors/panic.md) must declare its panic set: `fn(string) panic(IOError) -> i32`, not a bare `panic`, since a type has no body to infer the set from. A function converts to such a type when its own set is a subset of the declared one; a function that doesn't panic converts to any panicking function type. See [Declared Panic Sets](../../errors/panic.md#declared-panic-sets).

Functions can be nested [inner functions](../closures.md#closures-vs-inner-functions) are scoped to the enclosing function:

```kairo
fn outer(x: i32) -> i32 {
    fn inner(y: i32) -> i32 = y * 2
    return inner(x) + 1
}
```

---

## Closures

Anonymous functions (lambdas) capture variables from the enclosing scope. Default capture is by copy; use `|*|` to capture by pointer or specify per-variable:

```kairo
var multiplier = 3
var scale = fn (x: i32) -> i32 { return x * multiplier }   // captures multiplier by copy

scale(10)   // 30
```

See [Closures](../closures.md) for capture modes (`|*|`, `|a, *b|`), lifetime rules, and how closures interact with [Tether](../../memory/tether/README.md).

---

## Operator Functions

Operators are overloaded with the `fn op` syntax:

```kairo
class Vec2 {
    var x: f64
    var y: f64

    fn op +(self, other: Vec2) -> Vec2 {
        return Vec2 { x: self.x + other.x, y: self.y + other.y }
    }
}
```

See [Operators](../../abstraction/operator-overloading.md) for the full list of overloadable operators, special operator syntax (`l++`/`r++`, `op as`, `op in`, `op finally`), and restrictions.

---

---

## Summary

```kairo
// Basic function
fn add(a: i32, b: i32) -> i32 = a + b

// Default parameters + named arguments
fn connect(host: string = "localhost", port: i32 = 8080) { /* ... */ }
connect(port: 9090)

// Parameter modes
fn append(@inout s: string, t: string) { s += t }
append(&name, "!")
fn sink(@move s: string) { /* ... */ }

// Generic with bounds
fn <T impl Print> show(value: T) { std::io::println(value as string) }

// Variadic
fn <...T> log(...args: T) { /* ... */ }

// Overloaded
fn process(x: i32) -> i32 { /* ... */ }
fn process(x: string) -> string { /* ... */ }

// Unsafe function: its body is an unsafe context
fn raw_process(x: i32) unsafe -> i32 { /* ... */ }

// Method with modifiers
class Server {
    pub fn start(self) async panic { /* ... */ }   // `async` with `panic`: not supported yet (SC116E)
    pub fn status(const self) -> string { /* ... */ }
    pub static fn default_port() -> i32 = 8080
}

// Function pointer
var handler: fn(Request) -> Response = handle_request

// No-return
fn abort() -> ! { crash!() }
```

## See also

- [Default, Named, and Variadic Parameters](parameters.md)
- [Parameter Passing Modes](parameter-modes.md)
- [Function Overloading](overloading.md)
- [Generators](generators.md)
- [Function Declarations](declarations.md)
- [Closures](../closures.md)
- [Generics](../../abstraction/generics.md)
- [Operator Overloading](../../abstraction/operator-overloading.md)

## Pages in this folder

- [Default, Named, and Variadic Parameters](parameters.md): Default parameters, named arguments, and variadic functions in Kairo.
- [Parameter Passing Modes](parameter-modes.md): The `x: T`, `@inout`, and `@move` parameter modes, call-site syntax, and reference returns from C++.
- [Function Overloading](overloading.md): Overloading by parameter types and modes, tie-breaks, unsafe overloads, and the const overloading restriction.
- [Generators](generators.md): Generator functions declared with `-> yield T`, generator lifetimes, and special return types.
- [Function Declarations](declarations.md): Function modifiers, visibility, ABI and linkage, and forward declarations in Kairo.
