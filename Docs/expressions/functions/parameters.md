# Default, Named, and Variadic Parameters

Parameters can have default values, arguments can be passed by name at the call site, and the `...` prefix on a parameter name accepts any number of arguments of the same type.

## Default parameters

Parameters can have default values. When a caller omits a defaulted argument, the default is used:

```kairo
fn greet(name: string = "world") {
    std::io::println(f"Hello, {name}!")
}

greet()          // "Hello, world!"
greet("Alice")   // "Hello, Alice!"
```

A default is evaluated once per call that omits that argument. Any parameter may have a default, not only trailing ones; a defaulted parameter that comes before a required one is skipped by naming the later argument (see [Named arguments](#named-arguments)).

### A default stands alone

A default argument may not mention another parameter or `self`. It is evaluated with no access to the call's other arguments:

```kairo
fn a(x: i32, y: i32 = x) { }          // compile error (SC106E)
fn m(self, y: i32 = self.v) { }       // compile error (SC106E)
```

When a default depends on another argument, use an [overload](overloading.md) instead:

```kairo
fn a(x: i32, y: i32) { }
fn a(x: i32) { a(x, x) }
```

A default also may not be a [slice literal](../../basics/collections.md#how-long-a-slice-literals-storage-lives) (`[T;]`), since the slice would view a temporary. Use an owning `[T]`:

```kairo
fn f(xs: [i32;] = [1, 2]) { }         // compile error
fn f(xs: [i32]  = [1, 2]) { }         // ok
```

### Defaults apply to the whole function

Defaults belong to the function, not to a point in the file. A default added by a later declaration applies to every call, including calls written above that declaration. This differs from C++, where a default is only visible after the declaration that introduces it.

Each parameter may be given a default on any one declaration of the function. Defaults from different declarations accumulate:

```kairo
fn f0(i: i32, j: i32, k: i32 = 3) -> i32
fn f0(i: i32, j: i32 = 2, k: i32) -> i32
fn f0(i: i32 = 1, j: i32, k: i32) -> i32

f0()        // same as f0(1, 2, 3)
f0(7)       // same as f0(7, 2, 3)
```

Out-of-line class methods have one more restriction: their defaults go on the in-class declaration. See [Classes](../../types/classes/out-of-line.md#rules).

### Evaluation order

Explicit arguments are evaluated left to right in the order they are written at the call site, whichever parameter each one names. Defaults for omitted arguments are evaluated after every explicit argument, in parameter order:

```kairo
fn g(a: i32 = stamp(1), b: i32) -> i32

g(b: stamp(4))               // stamp(4) runs first, then the default stamp(1)

fn h(a: i32, b: i32) -> i32
h(b: stamp(1), a: stamp(2))  // stamp(1) runs first: written order, not parameter order
```

A temporary passed as an argument lives until the end of the statement that creates it.

### Defaults on imported C++ functions

An imported C++ function keeps its C++ defaults. Trailing defaults left out of the call are applied by C++. Naming a later parameter while an earlier defaulted one is omitted passes the earlier parameter its default's value when the header's default is a constant (an integer, an enumerator, a `bool`, a `float` or `double`, a null pointer, a `constexpr` read). A default that is not a constant, such as a call, a string or a value that depends on a template parameter, is an error ([SC107E](../../errors/diagnostics.md#sc107e-a-named-argument-skips-a-defaulted-parameter-of-an-imported-c-function)):

```cpp
// lib.hh
int next_scale();
void blit(int x, int y = 0, int scale = 1);
void blit2(int x, int y = next_scale(), int scale = 1);
```

```kairo
blit(4, scale: 2)            // ok: y is passed 0
blit(4, y: 0, scale: 2)      // ok
blit(4)                      // ok: trailing defaults left to C++
blit2(4, scale: 2)           // compile error (SC107E): y's default is a call
```

Pass the earlier argument explicitly when its default is not a constant.

## Void parameters

A parameter of type `void` takes no register or stack slot: a call passes nothing for it, but the argument expression is still evaluated, in order. A value of any zero-sized type, such as an empty struct, can be passed for a `void` parameter; it is evaluated and discarded. A runtime-sized array is never zero-sized, so it is not accepted there. A constructor or a virtual method takes a `void` parameter the same way, in a direct call too; a call through the vtable still passes it.

```kairo
import std::io

struct Marker { }

fn log(a: void, x: i32) -> i32 { return x }

fn main() {
    std::io::println(f"{log((), 3)} {log(Marker {}, 3)}")
}
```

A `void` parameter can have a default, `()`. The default runs once for each call that leaves the argument out. As for any parameter, a `void` parameter with a default that comes before a required one is skipped by naming the later argument: `fn h(a: void = (), x: i32)` is called as `h(x: 4)`, and `h(4)` is SC021E because positional arguments bind in the written signature. A zero-sized value other than `()` is not a default for a `void` parameter (SC028E).

## Named arguments

Arguments can be passed by name at the call site. Positional arguments must come before named arguments, matching C++ conventions:

```kairo
fn create_user(name: string, age: i32 = 18, country: string = "USA") -> User {
    return User { name, age, country }
}

create_user("Alice")                              // age=18, country="USA"
create_user("Bob", 25)                            // country="USA"
create_user(name: "Eve", country: "UK")           // age=18
create_user("Grace", 22)                          // country="USA"
create_user(name: "Frank", age: 30, country: "CA") // all explicit
```

Naming does not need defaults. Any parameter can be named, so a call can list its arguments in any order; they are still evaluated left to right as written (see [Evaluation order](#evaluation-order)). A name that matches no parameter is an error:

```kairo
fn sub(a: i32, b: i32) -> i32 { return a - b }

sub(b: 1, a: 3)   // 2: matched by name, not position
sub(x: 1, a: 3)   // error [SC019E]: no parameter named 'x'
```

---

## Variadic Functions

The `...` prefix on a parameter name accepts any number of arguments of the same type. Inside the body, `...xs: T` is a [slice](../../basics/collections.md#slices-t) `[T;]` over the run of arguments. The slice is passed by value and is valid for the duration of the call; it views the arguments, so do not store it or return it.

```kairo
fn sum(...xs: i32) -> i32 {
    var total = 0
    for i in 0..xs.size() {
        total += xs[i]
    }
    return total
}

sum(1, 2, 3)        // 6
sum(10, 20, 30, 40) // 100
sum()               // 0: an empty pack is a zero-length slice
```

With a generic `T` that is not a pack (`fn <T> count(...xs: T)`), `T` is deduced from the arguments: `count(1, 2)` is `T = i32`, and an untyped literal takes the type a typed argument gave (`count(1, u)` with a `u8` is `T = u8`).

```kairo
fn <T> count(...xs: T) -> usize { return xs.size() }

fn main() -> i32 {
    var u: u8 = 7
    var a = count(1, 2)       // T is i32
    var b = count(1, u)       // T is u8
    return 0
}
```

Parameters after a pack are keyword-only, since every positional argument goes into the pack:

```kairo
fn join(...parts: string, sep: string = " ") -> string { /* ... */ }

join("a", "b", "c")             // "a b c"
join("a", "b", sep: ", ")       // "a, b"
```

### Generic variadic functions

Combine `...` with [generic](../../abstraction/generics.md) type packs to accept arguments of different types:

```kairo
interface Named {
    fn op as(const self) -> string
}

fn <...T impl Named> print_all(...args: T) {
    for arg in args {
        std::io::println(arg as string)
    }
}

print_all(Tag(1), Mark(), Tag(2))   // prints each on a new line (Tag, Mark impl Named)
```

The parameter is a pack: one value per argument, each with its own type, and `T` stands for that list of types. A pack is not a value on its own: the body iterates it with `for` (the loop body runs once per element, at that element's type) or forwards it with `...` (below). An element is checked like any other [generic](../../abstraction/generics.md#type-parameter-constraints) parameter: the body may use only what the pack's bounds grant, and every element must satisfy them. In the example above, `arg as string` is `Named`'s `op as`; without the `impl Named` bound it is an error in the body. The element types are deduced from the arguments; writing them as generic arguments (`print_all<i32, bool>(...)`) is not supported yet.

A type pack is only ever written expanded (`Box<T...>`) or as the type of a `...` parameter: a field, variable, return value or ordinary parameter cannot have a pack as its type.

The type pack must be the function's last generic parameter, or the declaration is SC116E.

### Pack expansion and forwarding

A pack expands with a **postfix** `...` in expression position. Declaration is prefix (`...args`), use is postfix (`args...`). The most common case is forwarding a pack to another call:

```kairo
fn <...T impl Named> log_all(...args: T) {
    print_all(args...)         // forwards every element as a separate argument
}
```

A forwarded pack must meet the bounds of the pack it is forwarded to, through its own: `log_all` needs `impl Named` because `print_all` does. Without it, `print_all(args...)` is an error in `log_all` (R051E), as passing an unbounded `T` to a bounded generic is (see [Generics](../../abstraction/generics.md#type-parameter-constraints)). A pack forwarded into an overload set is an error at the definition only when no candidate's pack bounds are met; a candidate that may take the expansion (no bound on its pack, a bound met, a C++ or non-generic function) leaves the call to each instance.

Each element is passed by its own type's transfer rules, as any argument is (see [Ownership](../../memory/ownership.md#function-parameters)): a COPY element is copied and stays live, a MOVE element is moved. So a body may expand the same pack more than once when its elements are COPY; the last expansion may move instead of copying, since nothing reads the elements after it.

A pack parameter takes no passing mode yet: `@inout ...args: T` and `@move ...args: T` are compile errors ("'@inout' on pack parameter 'args' is not supported yet").

An expansion is written only as a call argument, and only of a pack parameter. The same postfix form appears in type position for pack-typed signatures (`-> Outcome<i32, T...>`, `derives Base<T...>`). The split mirrors the [token-macro splat](../../compile-time/macros/README.md#variadic-macros-and-pack-expansion): `...` before a name declares a pack, `...` after an expression expands one.


## See also

- [Functions](README.md)
- [Parameter Passing Modes](parameter-modes.md)
- [Function Overloading](overloading.md)
- [Generators](generators.md)
- [Function Declarations](declarations.md)
- [Generics](../../abstraction/generics.md)
- [Macros](../../compile-time/macros/README.md)
- [C/C++ Interop](../../interop/README.md)
