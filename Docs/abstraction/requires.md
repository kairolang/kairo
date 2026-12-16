# Requires Clauses

`requires` attaches compile-time constraints to declarations. A `requires` clause specifies a condition that must hold at compile time if it doesn't, the program does not compile. There is no runtime fallback, no dispatch, no branching. `requires` is a static gate.

For runtime-conditional dispatch, see [Where Clauses](where.md).

| Property | Guarantee |
|---|---|
| Evaluation time | Compile time, always |
| Memory safe | Yes |
| Runtime cost | Zero |
| Valid on functions | Yes |
| Valid on types | Yes |
| Valid on interface methods | Yes |
| Valid on interfaces | Yes (constrains conforming types) |

---

## Basic Syntax

A `requires` clause appears after the parameter list and return type, before the function body:

```kairo
fn divide(a: i32, b: i32) -> i32
  requires b != 0 {
    return a / b
}
```

If the condition cannot be evaluated at compile time, the compiler emits a hard error:

```
error: requires expression is not compile-time evaluable
  --> src/math.k:1:32
  1 | fn divide(a: i32, b: i32) -> i32
  2 |   requires b != 0 {
    |            ^^^^^^ depends on runtime value 'b'
  note: for runtime-conditional dispatch, use 'where'
```

Multiple conditions are combined with boolean operators in a single expression:

Kairo decides the clause for the arguments a declaration is used with: `T impl I` and `T derives B` are truth values and combine with `!`, `&&`, `||` and parentheses. A false clause is an error at the use (SC300E) naming the part that is false. Among overloads, one whose clause is false for the call is not a candidate, so `requires T impl I` and `requires !(T impl I)` never tie; a clause that cannot be decided (an `eval fn`, the `sizeof` of a struct) is not decided during type checking: a false clause is reported later, when the declaration is instantiated.

### Choosing among overloads

Among overloads, one whose clause is false is not a candidate. Of the rest, a more constrained one beats a less constrained one, as in C++: a clause (or an inline bound) beats none, `requires T impl A && T impl B` beats `requires T impl A`, and `requires T impl A` beats `requires T impl A || T impl B`. A `derives` bound counts as an `impl` bound does: `requires T derives B` beats no clause, and `requires T derives B && T impl I` beats `requires T derives B`. Clauses that do not include one another (`T impl A`, `T impl B`, or `T derives A`, `T derives B` even when `A` derives `B`), clauses Kairo cannot decide (the `sizeof` of a class), and a negation written in two places are not ordered: the call is ambiguous. In a generic body the bounds decide: `fn <T impl Loud> relay(x: T) = say(x)` calls the `say` whose clause the bound makes true; candidates the bounds do not tell apart are an error at the definition (SC320E) naming the bound that selects each.

```kairo
fn safe_index(arr: [i32], i: i32) -> i32
  requires i >= 0 && i < arr.size() {
    return arr[i]
}
```

---

## Compile-Time Expressions

Any expression the compiler can evaluate statically is valid in a `requires` clause:

| Expression | Example |
|---|---|
| `sizeof T` | `requires sizeof T <= 64` |
| `alignof T` | `requires alignof T >= 16` |
| Arithmetic and comparisons | `requires N > 0 && N <= 1024` |
| `eval` variables and functions | `requires is_power_of_two(N)` |
| Type trait checks | `requires T impl Ord` |
| `typeof` queries | `requires typeof T == i32` |

If the expression depends on a runtime value, it belongs in a `where` clause, not `requires`.

---

## Type Constraints

`impl` and `derives` bounds can appear in `requires` clauses as an alternative to inline bounds on type parameters. The compiler desugars them identically:

```kairo
// These are equivalent:
fn <T impl Serialize> save(data: T) { ... }
fn <T> save(data: T) requires T impl Serialize { ... }
```

An `X impl I` conjunct of a `requires` clause, on a function, a member, an extension or a class, gives the body `I`'s members on `X`, as a bound in the parameter list does. `X` may be an associated type.

Either way, the bounds are all a generic body can rely on. The body is checked once, where it is defined, against its bounds, never per instantiation. Calling a method no bound declares is a compile error in the generic itself, even if every type it is ever instantiated with happens to have that method. A call inside the body to a bounded function, constructor or cast is checked the same way: the callee's own `requires` clause is read, imported or not, and the caller's bounds must grant it, or the call is an error in the generic itself (R051E or R025E). See [Type parameter constraints](generics.md#type-parameter-constraints) and [Generic Bodies](interfaces/README.md#generic-bodies).

### Unifying types: `__builtin_is_same`

`requires __builtin_is_same<A, B>()` makes `A` and `B` one type inside the declaration: a function, a generic class and its extensions. Without it, two type parameters or associated types are distinct, and converting one to the other is an error in the generic. A use whose arguments do not meet it is SC300E.

```kairo
fn <T, U> pass(x: T) -> U requires __builtin_is_same<T, U>() {
    return x                       // T and U are one type here
}
```

The `requires` form is preferred when constraints are long or involve relationships between multiple type parameters:

```kairo
fn <T, U> convert(input: T) -> U
  requires T impl Serialize && U impl Deserialize {
    var bytes = input.serialize()
    return U::from_bytes(bytes)
}
```

---

## Requires on Types

`requires` on a [class](../types/classes/README.md), [struct](../types/structures.md), or [enum](../types/enums/README.md) is checked at instantiation time. A violation is a hard compile error at the point of use:

```kairo
class <T> SmallBuffer
  requires sizeof T <= 128 {
    var data: [T; 16]
}

SmallBuffer<i32>()         // ok: sizeof i32 == 4
SmallBuffer<[u8; 256]>()   // compile error: sizeof [u8; 256] == 256, exceeds 128

struct <T> Aligned16
  requires alignof T >= 16 {
    var value: T
}

enum <T> Compact
  requires sizeof T <= 8 {
    Some { value: T },
    None,
}
```

Type-level constraints are always `requires`. There is no runtime dispatch on type instantiation either the type is valid or it isn't.

A member's `requires P impl I` gives its body `I`'s members on `P`; the member exists only on instances that meet it, and calling it on another instance is SC153E, with a note naming the conjunct that fails. A class instantiated for a type that does not meet the clause compiles as long as the bounded member is not called. From a generic body, the caller's bounds must grant the clause (R051E or R025E).

### Partial specializations selected by `requires`

A partial specialization may carry a `requires` clause: it is chosen for an instantiation only when its pattern matches and its clause holds there. Its pattern can be the type's own parameters:

```kairo
struct <T> Store { var value: T }
struct <P> Store<P> requires sizeof P <= 8 { var small: P }   // Store<i32> is this one
struct <P> Store<*P> requires sizeof P >= 8 { var wide: *P }  // Store<*i64> is this one
```

A pattern argument can be qualified: `class <P> V<const P>` is chosen for `V<const i32>` with `P = i32`, and is more specialized than `V<P>`; `V<*const P>` is more specialized than `V<*P>`.

A pattern may end an argument list with the partial's type pack, at the top level or inside an argument: `struct <T, ...Args> Traits<Box<T>, Args...>` is chosen for `Traits<Box<i32>>` (an empty pack) and `Traits<Box<i32>, i8, i16>`, and `struct <...T> Nest<Tup<T...>>` for `Nest<Tup<i8, i16>>`. The pack is the partial's last generic parameter and its expansion ends the list; any other placement is SC116E. A pack named in a pattern without `...` (`X<*A, Rest>`) is SC203E.

A type whose parameters are all a pack has an empty instance. In an expression it is written `Seq<>`, since a bare `Seq` there is the generic type itself (`Counter<>::make()` calls a static of the empty instance); in a type position `Seq` and `Seq<>` are the same type. The pack must be the last generic parameter of the type, or the declaration is SC116E.

```kairo
struct <...T> Seq { var n: i32 = 0 }

class <...T> Counter {
    var count: i32 = 0

    static fn make() -> Counter<T...> {
        return Counter<T...> { count: 7 }
    }
}

fn main() {
    var s = Seq<>{ n: 1 }
    var t: Seq = s
    var u: Seq<> = t
    var c = Counter<>::make()
}
```

The more specialized pattern wins first (`Store<*P>` over `Store<P>`); between two equal patterns, one with a clause wins over one without, and two with clauses that both hold are ambiguous (an error). The clause is decided at compile time from literals, `sizeof` and `alignof` of builtin types, pointers and arrays of them, arithmetic and comparisons. A clause the compiler cannot decide for an instantiation (the `sizeof` of a struct, an `eval` function) is an error where that instantiation is used.

A clause may also hold a conformance of one of the partial's own type parameters, written as a bound or as a conjunct:

```kairo
interface Named { fn name(const self) -> i32 }

struct <A, S> Pick { var prim: i32 }
struct <A, S impl Named> Pick<A, S> { var part: i32 }   // chosen when S conforms
struct <T> Conf { var prim: i32 }
struct <P> Conf<*P> requires P impl Named { var part: i32 }
```

An argument that does not conform takes the next candidate, here the primary. A type that names a member of such an instantiation (`Pick<A, S>::Member` in a declaration) is an error (SC158E) when the argument does not conform; name the member in an expression, or select by the pattern. A `derives` bound, a conformance of anything other than an own type parameter (`P::Item impl I`), and a conformance under `!` or `||` do not select a partial (SC116E).

---

## Requires on Interface Methods

`requires` on an [interface](interfaces/README.md) method constrains what conforming types must satisfy. The conforming type must implement the method with an identical `requires` clause:

```kairo
interface Accumulator {
    fn add(self, value: i32) -> Self
      requires value > 0
}

class Counter impl Accumulator {
    var total: i32

    fn Counter(self) { self.total = 0 }

    fn add(self, value: i32) -> Self
      requires value > 0 {
        self.total += value
        return self
    }
}
```

Because interfaces are zero-cost structural contracts, `requires` is the only valid constraint keyword on interface members. `where` is not permitted runtime dispatch inside an interface method would violate the zero-cost guarantee.

---

## Requires on Interfaces

A `requires` clause on an interface declaration constrains which types can conform. A type that does not satisfy the `requires` cannot implement the interface, even if it has all the required methods:

```kairo
interface <T> SmallStore
  requires sizeof T <= 64 {
    fn store(self) -> [byte]
    fn load(data: [byte]) -> T
}
```

This is distinct from `requires` on an individual method it applies to the entire interface as a precondition on conformance.

---

## Requires and eval

`requires` expressions are evaluated by the same compile-time engine as `eval`. Any `eval` function or variable is usable in a `requires` clause:

```kairo
eval fn is_power_of_two(n: i32) -> bool {
    return n > 0 && (n & (n - 1)) == 0
}

fn <eval N: i32> clear_aligned(@inout buf: [u8; N])
  requires is_power_of_two(N) {
    for i in 0..N { buf[i] = 0 }
}

var a: [u8; 256]
var b: [u8; 300]
clear_aligned<256>(&a)  // ok: 256 is a power of two
clear_aligned<300>(&b)  // compile error: 300 is not a power of two
```

See [Eval](../compile-time/eval.md) for compile-time evaluation rules.

---

## Requires and panic

`requires` and [`panic`](../errors/panic.md) serve different purposes and can coexist. `requires` filters invalid inputs before the function body executes. `panic` handles valid inputs that produce errors during processing:

```kairo
struct PortRange {
    var port: i32
    fn op panic (const self) -> string { return f"port {self.port} out of range" }
}

fn parse_port(input: string) panic -> i32
  requires input.size() > 0 {
    var port = input.try_parse<i32>()
    if port < 0 || port > 65535 {
        panic PortRange { port: port }
    }
    return port
}
```

The `requires` clause rejects empty strings at compile time (when the argument is a constant) or documents the precondition for the caller. The `panic` handles the runtime error case of a non-empty string that isn't a valid port.

---

## Summary

```kairo
// Compile-time size constraint on a generic
fn <T> stack_alloc() -> T
  requires sizeof T <= 4096 {
    // ...
}

// Type constraint in requires clause
fn <T, U> transform(input: T) -> U
  requires T impl Read && U impl Write {
    // ...
}

// Requires on a class
class <T> InlineBuffer
  requires sizeof T <= 64 {
    var data: [T; 8]
}

// Requires on an interface method
interface Validator {
    fn validate(self, input: string) -> bool
      requires input.size() > 0
}

// Requires with eval function
eval fn fits_in_cache_line(n: i32) -> bool = n <= 64

struct <T> CacheAligned
  requires fits_in_cache_line(sizeof T) {
    var value: T
}
```


## See also

- [Where Clauses](where.md)
- [Generics](generics.md#type-parameter-constraints)
- [Interfaces](interfaces/README.md#using-interfaces-as-bounds)
- [Compile-Time Eval](../compile-time/eval.md)
- [Panic](../errors/panic.md)
- [Generic Functions](../expressions/functions/README.md#generic-functions)
