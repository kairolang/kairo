# Function Overloading

Functions can be overloaded by parameter types, matching C++ overload resolution rules:

```kairo
fn add(a: i32, b: i32) -> i32 = a + b
fn add(a: f64, b: f64) -> f64 = a + b
fn add(a: string, b: string) -> string = a + b
```

Parameter modes also participate in overloading. See [Overloading on mode](#overloading-on-mode).

A candidate matches each argument either exactly or through a conversion, and it ranks as its worst argument does. There is no ordering among conversions: two candidates that both need one rank the same, whichever conversions they need. When more than one candidate is left at the best rank, six tie-breaks run, in C++'s order, and a tie that none of them decides is ambiguous (`call to 'f' is ambiguous: more than one candidate matches at the same rank`):

1. **Reference binding.** An rvalue argument prefers a `T&&` parameter to `const T&`; a non-const lvalue prefers `T&` to `const T&`; a non-const receiver prefers the non-const method. A C++ forwarding reference (`U&&` on the function's own template parameter) binds an lvalue as `T&` and an rvalue as `T&&`, so it is preferred to `const T&` for every argument except a const lvalue. A variable whose type has no copy, passed to a forwarding reference that the function returns (a stream to `operator<<`), binds as `T&` and is not moved.
2. **Float literal.** An untyped float literal is a double, as in C++: against candidates that differ by float type it prefers `f64`, so `cxx::std::sqrt(16.0)` calls the `double` overload and `f(1.5)` picks `fn f(x: f64)` over `fn f(x: f32)`. A lone `f32` parameter still takes the literal. Integer literals are not ordered this way (C++ converts an integer to every float type alike), and neither are typed arguments.
3. **Non-generic over generic.** A non-generic candidate beats a generic one.
4. **Most specialized generic.** Among generic candidates still tied, the most specialized wins: `fn <T> f(a: Box<T>, b: Box<T>)` beats `fn <A, B> f(a: Box<A>, b: Box<B>)` for `f(x, y)` with two `Box<i32>`.
5. **More constrained generic.** Among generic candidates still tied, with the same parameter lists, the one whose `requires` clause includes the other's wins (see [Requires Clauses](../../abstraction/requires.md#choosing-among-overloads)).
6. **Pointer conversion.** A pointer to a class converted to a pointer to its base beats the same pointer converted to `const void*`, and `*T` beats `*const T`.

Apart from the pointer conversions of tie-break 6, these tie-breaks never order conversions. For a list literal argument, a `[T; N]` parameter with the same element count is an exact match, while `[T;]` and `[T]` parameters both need a conversion:

```kairo
fn f(const xs: [i32; 3]) { }
fn f(xs: [i32;]) { }
fn f(xs: [i32]) { }
f([1, 2, 3])                // [i32; 3]

fn g(xs: [i32;]) { }
fn g(xs: [i32]) { }
g([1, 2, 3])                // compile error: call to 'g' is ambiguous
g([1, 2, 3] as [i32])       // ok
```

See [Primitives](../../conversions/conversion-lattice.md#list-literal-arguments) for the ranking rules.

## Unsafe overloads

`unsafe` on a function is an overload axis separate from the parameter types: a safe and an unsafe function with the same parameter types are two overloads. A call written `unsafe add(10, 20)` selects the unsafe overload that takes its arguments (the safe ones when there is none); a call without the prefix selects only safe ones, and is an error outside an unsafe context when only an unsafe overload matches. See [Unsafe functions](../../memory/unsafe.md#unsafe-functions) for the full rule.

Parameters that differ only in pointer kind, at any level of the type, are one parameter list to the backend: `f(V<*P>)` beside `f(V<unsafe *P>)` is an error (R052E).

```kairo
fn add(a: i32, b: i32) -> i32 { return a + b }
fn add(a: i32, b: i32) unsafe -> i32 { return a + b + 1 }

fn main() {
    var x = add(10, 20)             // 30
    var y = unsafe add(10, 20)      // 31
}
```

A generic overload whose `requires` clause (or bound) is false for the deduced arguments is not viable.

## Const overloading restriction

`const` and non-`const` methods with the same name and parameter types cannot coexist, use distinct names like `get()` and `get_mut()`. This restriction applies to named methods declared in Kairo source. An imported C++ class may have such a pair, and both members can be defined out of line (see [Overloading on mode](#overloading-on-mode)). **Place operators are exempt**, because they cannot be renamed: a place-returning operator (`[]`, `->`) may declare both a `self` overload (returning `*T`) and a `const self` overload (returning `*const T`), dispatched by receiver const-ness. See [Operators](../../abstraction/operator-overloading.md#const-overloading-operators).

```kairo
class Foo {
    fn bar(const self) -> i32 { return 42 }
    fn bar(self) -> i32 { return 24 }               // compile error: cannot overload const
    fn bar(const self, a: i32) -> i32 { return a }  // ok: different parameter list ok

    fn op [](const self, index: i32) -> *const i32 { /* ... */ }   // ok: place operator
    fn op [](self, index: i32) -> *i32 { /* ... */ }               // ok: const-ness dispatch

    fn op +(self, o: Foo) -> Foo { /* ... */ }
    fn op +(const self, o: Foo) -> Foo { /* ... */ }  // compile error: not a place operator
}
```

## Overload resolution

Mode resolution follows C++ ([over.ics.rank]), so an imported overload set picks the same function in Kairo as it does in C++:

| Argument                   | `x: T` | `@inout x: T`       | `@move x: T`        |
| -------------------------- | ------ | ------------------- | ------------------- |
| non-`const` lvalue         | viable | **viable, preferred** | not viable        |
| `const` lvalue             | viable | not viable          | not viable          |
| rvalue (prvalue or xvalue) | viable | not viable          | **viable, preferred** |

```kairo
// std::vector<i32>::push_back(const int&) and push_back(int&&)
var v: std::vector<i32>
var n: i32 = 7

v.push_back(n)     // lvalue  -> push_back(const int&)
v.push_back(1)     // prvalue -> push_back(int&&)
v.push_back(if c => n else => m)   // both arms are lvalues -> push_back(const int&), a copy
```

## Overloading on mode

[Modes](parameter-modes.md) are part of a function's signature. `x: T`, `@inout x: T`, and `@move x: T` are three distinct overloads. A C++ class that declares `set(const int&)`, `set(int&)`, and `set(int&&)` gets three separate out-of-line definitions:

```kairo
// cxx.hh:
//   class Widget {
//     void set(const int&);
//     void set(int&);
//     void set(int&&);
//     int  at(size_t) const;
//     int& at(size_t);
//   };

ffi "c++" import "cxx.hh"

fn Widget::set(x: i32)        { }   // const int&
fn Widget::set(@inout x: i32) { }   // int&
fn Widget::set(@move x: i32)  { }   // int&&

fn Widget::at(const self, i: usize) -> i32 { /* ... */ }   // int  at(size_t) const
fn Widget::at(self, i: usize) -> *i32      { /* ... */ }   // int& at(size_t)
```

The `at` pair shows the one exception to the [const overloading restriction](#const-overloading-restriction): when an imported declaration has a `const`/non-`const` pair, as standard containers do for `at`, `front`, `back`, `begin`, `end`, and `data`, receiver const-ness is part of the signature and both members can be defined out of line.

C++ can't overload `f(T)` against `f(const T&)`, and in Kairo both are spelled `x: T`, so that ambiguity never arises in Kairo code. If an imported header declares both, the compiler reports an error at the import, naming the header, not at each call.

Overriding an imported [virtual](../../types/classes/inheritance.md#virtual-dispatch) uses the same spelling:

```kairo
// cxx.hh:  class Base { virtual void foo(int& x); };

class Derived derives Base {
    override fn foo(@inout x: i32) { x = 42 }
}

var d = Derived{}
var n: i32 = 0
d.foo(&n)        // n is 42
```


## See also

- [Functions](README.md)
- [Default, Named, and Variadic Parameters](parameters.md)
- [Parameter Passing Modes](parameter-modes.md)
- [Generators](generators.md)
- [Function Declarations](declarations.md)
- [Operator Overloading](../../abstraction/operator-overloading.md)
- [Where Clauses](../../abstraction/where.md)
- [Unsafe](../../memory/unsafe.md)
- [Generics](../../abstraction/generics.md)
