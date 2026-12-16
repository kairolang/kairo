# Parameter passing modes

A parameter can be declared in one of three modes. Together they cover every parameter form C++ can declare, so any C++ signature has an exact Kairo spelling.

| Kairo         | C++               | Callee may           | Caller afterwards            |
| ------------- | ----------------- | -------------------- | ---------------------------- |
| `x: T`        | `T` or `const T&` | read                 | unchanged                    |
| `@inout x: T` | `T&`              | read, write          | sees the callee's writes     |
| `@move x: T`  | `T&&`             | read, write, consume | cannot use the argument      |

```kairo
fn read(x: i32) -> i32 { return x + 1 }          // T / const T&
fn bump(@inout x: i32) { x += 1 }                // int&
fn consume(@move b: Buffer) -> usize { /* ... */ }  // Buffer&&

fn use() {
    var n: i32 = 5
    read(n)          // 6, n unchanged
    bump(&n)         // n is now 6
    read(n)          // 7

    var b = Buffer{}
    consume(b)       // no marker; ownership moves
    b.size()         // compile error: use after move
}
```

A parameter cannot be written with a C++ alias of a reference (`using IntRef = int&;`): it is SC293E. Spell the mode instead: `@inout r: i32` for `int&`, `r: i32` for `const int&`, `@move r: i32` for `int&&`. The error's fix-it writes the matching mode.

## Modes are not types

`@inout` and `@move` are only allowed on parameters of a `fn` declaration. They cannot appear on locals, fields, return types, generic arguments, tuple elements, or in any other type position. No type `@inout T` exists, and a mode cannot be stored or returned.

A `@move` parameter must be movable. A class that declares `@copy` and no `@move` constructor cannot be one: SC001E. In a generic function the check runs for each instance, and the error is at the call that picks the class.

```kairo
var y: @inout i32  // compile error: '@inout' is a parameter mode, not a type
var @inout y: i32  // compile error
```

## How `x: T` is passed

For a plain `x: T` parameter of a Kairo function, the compiler picks between passing by value and passing by `const T&`. Only a function that stays in its own translation unit is eligible: a `priv` function (written, or through an enclosing `priv` scope, or by default outside a module) or a function local to another function. A function other files can call (`pub`, `prot`, `internal`, `ffi`) keeps the written by-value signature, because another file declares it from that signature alone and the body must not change how it is called. Scalars, pointers, `fn` values and trivially copyable records go by value. A copyable record that is not trivially copyable (a class with a copy constructor, a Kairo class or an imported C++ one) goes by `const T&` when the function never mutates the parameter (reading it, or iterating it with a loop that has no `*x` binder, is not a mutation): no assignment to it or a field of it, no non-`const` method call on it, no `&x`, no `@inout` or `@move` argument, no `return x`, no use in a closure. A parameter the body does mutate gets its own copy, as before, and a `@move` class always goes by value, since taking ownership is the point. A move-only type (a `string`, a vector, a map, a set, a `@move` class) is passed by value and moved in: the compiler infers no reference for it and does not warn. This is why Kairo has no separate mode for `const T&`.

When the compiler passes a parameter by reference this way, it warns that the parameter is never mutated and offers a fix-it that adds `const`:

```kairo
// Name is a class with a copy constructor
fn size_of(n: Name) -> usize { return n.size() }
//         ^ warning: parameter 'n' is never mutated; declare it 'const'
fn size_of(const n: Name) -> usize { return n.size() }   // same code, no warning
```

The warning is reported for every function, including one that keeps the by-value signature: there, writing `const` is how the parameter is passed by reference.

A `const` parameter is a reference to the caller's object for the whole call. If the function changes that object some other way while the call runs, through `self` or a pointer, the parameter sees the change. A by-value copy would not.

Some functions keep the by-value signature because something else fixes it, and the compiler neither infers the reference nor warns for them: `virtual` and `override` methods (and every method of a class with a polymorphic base), interface members, `ffi "c"` / `ffi "c++"` functions and functions with a calling convention, generic functions and members of generic types, generators and `async` functions, `-> !` and `@cold_path` functions, and `main`. The warning is not reported for the builtin and standard libraries.

For a function declared in an [imported C++ header](../../interop/calling.md), the compiler doesn't choose. The parameter is passed exactly as the header declares it.

A [fixed array](../../basics/collections.md#arrays-t-n) `[T; N]` is the exception: it is not a value type, so a plain `xs: [T; N]` parameter is an error. Take it as `const` or `@inout`, both of which pass by reference, or take a slice:

```kairo
fn f(xs: [i32; 3]) { }          // compile error: parameter 'xs' takes an array by value;
                                //   write 'const', '@inout', or take a slice
fn f(const xs: [i32; 3]) { }    // ok: read-only, by reference
fn f(@inout xs: [i32; 3]) { }   // ok: read-write, by reference
fn f(xs: [i32;]) { }            // ok: a view of any length
```

In a function type an array parameter is passed by reference too, so a function taking `const xs: [T; N]` is a `fn([T; N]) -> R` value.

## Call-site syntax

| Parameter     | Call     |
| ------------- | -------- |
| `x: T`        | `f(a)`   |
| `@inout x: T` | `f(&a)`  |
| `@move x: T`  | `f(a)`   |
| receiver      | `a.f()`  |

In argument position, `&x` says the call may mutate `x`. Which of two things it is depends on the parameter it is passed to:

| Parameter | Argument | Meaning |
| --------- | -------- | ------- |
| `@inout x: T` | `f(&a)` | the `@inout` marker: `a` is passed by reference, no pointer is made |
| `p: *T` | `f(&a)` | address-of: a safe, non-null pointer to `a` |
| `p: *const T` | `f(const &a)` | address-of as a pointer to const (a plain `&a` warns, SC310W) |
| `p: unsafe *T` | `f(unsafe &a)` | an unsafe pointer to `a`, outside the borrow rules |

The marker is required, so every mutation of a caller's variable is visible where the call is made. A `const` `@inout`-free parameter and a `@move` parameter take no marker. `&` is rejected anywhere it means neither:

```kairo
read(&n)           // compile error: parameter 'x' of 'read' is not @inout
bump(n)            // compile error: '@inout' argument requires '&'

const k: i32 = 5
bump(&k)           // compile error: '@inout' requires a non-const lvalue
bump(&10)          // compile error: '@inout' requires an lvalue
```

When one overload takes `@inout x: T` and another takes `p: *T`, the argument `&a` picks the `@inout` overload, and a variable of type `*T` picks the pointer overload. `unsafe &a` never picks the `@inout` overload: it matches an overload that takes `unsafe *T`, and is an error (SC063E) when only `*T` and `@inout` overloads exist.

An `@inout` slice parameter `@inout s: [T;]` also takes a mutable array `[T; N]` or vector `[T]` of the same element type, marked as usual. The call passes a view of the caller's storage. Writes to elements through `s` change the caller's array or vector. Binding `s` to another view inside the function does not change what the caller holds, and a vector's length cannot change through the view. A `const` array or vector is rejected, as is a temporary. When one overload takes the array itself (`@inout a: [T; N]`), `&arr` picks it over the slice. A generic `@inout s: [T;]` does not take an array or vector: `T` is deduced from the argument, which is not a slice.

```kairo
fn zero(@inout s: [u8;]) { s[0] = 0 }

var arr: [u8; 4] = [1, 2, 3, 4]
var v: [u8] = [5, 6]
zero(&arr)         // arr[0] is now 0
zero(&v)           // v[0] is now 0, v.size() is still 2

const ca: [u8; 2] = [1, 2]
zero(&ca)          // compile error: '@inout' requires a non-const lvalue
```

`@move` takes no marker. The compiler already rejects any later use of the argument, so a marker would add nothing.

The receiver is never marked. `fn f(self)` is a non-`const` method and `fn f(const self)` is a `const` method (`void f() const`). Both are called as `a.f()`:

```kairo
class Counter {
    priv var n: i32

    fn get(const self) -> i32 { return self.n }   // int get() const
    fn tick(self) { self.n += 1 }                 // void tick()
}

var c = Counter{ n: 0 }
c.tick()
var v = c.get()
```

Overload resolution by mode and overloading on mode are covered in [Function Overloading](overloading.md#overload-resolution).

## Reference returns from C++

Modes don't exist in return position. A C++ function that returns a reference is written, on the Kairo side, with one of three return spellings:

| C++ return | Kairo return | Value category of a call |
| ---------- | ------------ | ------------------------ |
| `T&`       | `ffi::ref<T>`        | lvalue |
| `const T&` | `ffi::ref<const T>`  | lvalue |
| `T&&`      | `ffi::mref<T>`       | xvalue |

These are not types: nothing in Kairo can hold a reference, so a variable, parameter, field, alias or generic argument can't be one, and `typeof(f())` is `T`. They appear only as the whole return type of a Kairo definition of a function C++ declares (an out-of-line `fn Widget::at`, or a `fn ns::f` for a function in a C++ namespace) and of an override of a C++ virtual method. The return type must match the C++ declaration exactly; the compiler's fix-it gives the right spelling. The body returns the place itself, with no `&` (`return self.items[i]`); returning a temporary or a local is an error, because the caller would hold a reference to nothing.

```kairo
ffi "c++" import "widget.h"   // int& at(size_t); int at(size_t) const;

fn Widget::at(self, i: usize) -> ffi::ref<i32> { return self.items[i] }
fn Widget::at(const self, i: usize) -> i32     { return self.items[i] }

class D derives Base {         // virtual const std::string& name() const;
    pub var label: cxx::std::string
    override fn name(const self) -> ffi::ref<const cxx::std::string> { return self.label }
}
```

[Calling an imported function that returns a reference](../../interop/calling.md#calls-that-return-a-reference) needs no spelling at all: the call is a place.

Because a `T&&` return is an xvalue, `f(g())` where `g` returns `T&&` selects `f`'s `@move` overload, as it does in C++.

The call itself is usable as the referenced value, the same way `v[0]` is: as an operand, and as the target of an assignment or compound assignment.

```kairo
ffi "c++" import "vector"

var v: cxx::std::vector<i32>
v.push_back(1)

v.at(0) = 3                 // assigns through the returned int&
v.at(0) += 2                // 5
var x = v.at(0) + 1         // 6
```

The same holds for `*p` and for operators that return a reference, such as `cout << x`.

## `@move` is checked

`@move` is checked against the parameter's type, not just recorded:

- **[Move-only class](../../types/classes/lifecycle.md#the-four-categories):** `@move` is redundant, since passing already consumes the argument (see [Ownership](../../memory/ownership.md#function-parameters)), but it's allowed and checked.
- **Copy-only class:** `@move` is a compile error.
- **Generic `T`:** `@move` is the only way to declare that the function consumes its argument. The body can then consume `x` whatever `T` turns out to be.

In every case the call counts as the consuming use, and any later use of the argument in the caller is a [use-after-move error](../../memory/moves.md#use-after-move-sc052e).

## Imported-only forms

Some C++ forms can be imported and called from Kairo but can't be declared in Kairo source, including as out-of-line definitions:

- `const T&&` parameters. They bind rvalues without consuming them, and C++ uses them almost only as deletion targets.
- Functions returning a reference. Kairo has no `std::move`, because whether a transfer moves is decided by the type, not by the expression, so it never needs to return one.

Kairo also deliberately has no call-site marker for `@move` and no separate mode for `const T&`.


## See also

- [Functions](README.md)
- [Default, Named, and Variadic Parameters](parameters.md)
- [Function Overloading](overloading.md)
- [Generators](generators.md)
- [Function Declarations](declarations.md)
- [Ownership](../../memory/ownership.md)
- [Moves](../../memory/moves.md)
- [Built-in Attributes](../../compile-time/attributes/builtin.md#inout)
- [Pointers](../../memory/pointers.md)
- [C/C++ Interop](../../interop/README.md)
