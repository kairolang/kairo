# Generics

How type parameters of [generic classes](../types/classes/README.md#generic-classes) and functions are constrained.

## Type parameter constraints

A generic body may use only what its bounds grant. The body is checked once, where it is defined, against its bounds, never per instantiation. Calling a method no bound declares, copying a `T` without a copy bound, or declaring `var x: T` without a constructor bound is a compile error in the generic itself. So is an operator or a conversion on a `T` (`a == b`, `a + b`, `a as string`) that no bound declares, a null test on a `T` (only a `T?` can be null), and a `match` pattern other than a binding or `_` on a `T`. So is passing a `T` (or forwarding a pack) to a generic whose bound it does not carry: in `fn <T> fwd(x: T) = one(x)` with `fn <T impl Named> one(x: T)`, `fwd`'s `T` must be bounded by `Named` or by an interface that derives it (R051E when `T` has no bound, with a fix-it adding it; R025E when its bounds do not include one). The callee's own `requires` clause is what is checked, so the rule holds for a function or constructor from an imported module too (a library's `string` constructor that takes an `impl ByteRange`, `std::copy`), and for `a as R` or `R(a)` with `a: T`, which names a generic constructor of `R` only when `T`'s bounds grant that constructor's bound; otherwise the error is the unmet bound (R051E or R025E). A bound that declares the operator (`fn op ==(const self, other: Self) -> bool`) makes it a call through the bound, and a `derives` bound whose base declares it makes it a call of the base's operator. See [Generic Bodies](interfaces/README.md#generic-bodies). Naming a bounded generic record at a `T` in a type (a local, a parameter, a result or a field type, `*Box<T>` included) is held to the same rule.

A generic slice parameter deduces its element from an array, slice or vector argument.

Deduction matches a parameter's type as written: `fn <T> f(p: *T?)` deduces nothing from a `*B` argument, though a `*B` converts to `*B?`; write `f<B>(pb)` or pass a nullable.

`T` keeps the `const` of what it is deduced from: `[T;]` from a `[const u64;]` and `*T` from a `*const i64` make `T` `const u64` / `const i64`. A function that only reads its `T` takes such an argument. One that writes a `T` place (assigns it, `++`/`--`, `&s[i]` on a slice, passes it `@inout`) is an error at that argument (SC071E), with a note at the write. Pass a mutable view or pointer, or declare the parameter `[const T;]` / `*const T` and only read it.

An f-string is the exception: a hole on a value whose type only the instantiation knows (a `T`, or a member reached through one) is formatted per instance, with the same rules as a concrete value (builtin types, strings, pointers, plain enums, a struct's fields, `repr()`, an `op as` to `string`, declared in the type's body or in an `extend` block). An instance whose type has no way to format is an error at that instance. So is a `const` value whose `repr()` or `op as` takes a mutable `self`, as in a concrete hole. A value printed as its address names the instance's type (`Plain @ 0x...`). A format spec on such a hole (`f"{x:>4}"`) is not supported yet.

```kairo
fn <T> show(x: T) -> string { return f"value: {x}" }   // formatted per instance
show(42)        // "value: 42"
show("hi")      // "value: hi"
```

A generic type at a dependent argument is not opaque: a `match` on a `Rep<T>` names `Rep`'s variants, and `==` on two `Rep<T>` compares their variants, as for any [ADT](../types/enums/adt.md).

**Implicit capabilities.** Every type parameter may be destroyed and moved without saying so. An instance whose argument cannot be destroyed is an error at its use when the body holds a `T` by value (a local, a by-value parameter, a return or a temporary), or when `@create` builds a record whose `T` field is one. An instance whose argument is of NON_TRANSFER category is an error at its use when the generic takes or returns a `T` by value, or initializes a local or field of type `T` from an existing value; a `T` built in place is never moved, and a record holding one by value cannot itself be moved. The error names the generic's implicit requirement, not a line inside its body. (Opt-out syntax: TBD.)

Two kinds of bounds exist:

**Kind bounds** restrict `T` to a specific category of type declaration:

```kairo
fn <T: class>  process(item: T)   { ... }
fn <T: struct> serialize(item: T) { ... }
fn <T: enum>   stringify(item: T) { ... }
fn <T: union>  inspect(item: T)   { ... }
```

An argument of another kind is an error (SC292E) where the generic is used.

A bound may be a rooted path, `fn <T impl ::m::I>`, naming the interface from the file's root.

**Interface bounds** restrict `T` to types that satisfy a given [interface](interfaces/README.md). The standard library will provide interfaces describing [lifecycle capabilities](../types/classes/lifecycle.md#lifecycle-categories), allowing constraints like "T must be copyable" or "T must be movable" to be written as interface bounds. The exact names and shapes of these interfaces are still being finalized in `std` write your own if you need them now:

```kairo
interface Copy {
    @copy
    fn Copy(self, const other: Self)
}

interface Default {
    fn Default(self)
}

fn <T impl Copy> store(item: T) -> T { ... }
```


Two type parameters or associated types are distinct types in the body, and converting one to the other is an error there (SC028E). `requires __builtin_is_same<A, B>()` makes them one type; see [Unifying types](requires.md#unifying-types-__builtin_is_same).

A concrete value does not convert into a type parameter either: no bound converts a value to the parameter, so `return b` with `b: i32` in `fn <A> f(b: i32) -> A`, a literal passed where another argument already bound a checked `U` (`add(u, 2)` with `u: U`), and `self.put(5)` where `put` takes the receiver's `T` are each SC028E at the definition, with a note at the parameter. Construct the value through a bound's constructor requirement, `A(b)`.

In a generic body, a `T?` takes a `T`, `null` or a `T?`, and nothing else. With `x: T`, `f<T>(x)` and `f<T>(null)` both convert to the parameter; the type argument is written, because `T` is not deduced through a `T?`.

See [Requires Clauses](requires.md) for the full constraint system.

### Mixins: a base that calls its derived class

A generic base can call methods of the class that derives it (the C++ CRTP pattern) when its parameter is bounded by both `derives` on the base itself and an interface that declares those methods. The `derives` bound lets the base cast `&self` down to `*X` statically, with no vtable; the `impl` bound is what lets the body call `weight()` on it:

```kairo
interface Weighted { fn weight(const self) -> i32 }

class <X derives Counter<X> impl Weighted> Counter {
    fn dyn(self) -> *X { return &self as *X }        // static downcast, no vtable
    fn bump(self) -> i32 { return self.dyn()->weight() }
}

class Node derives Counter<Node> impl Weighted {
    fn weight(const self) -> i32 { return 5 }
}
```

Without the `impl Weighted` bound, `self.dyn()->weight()` is an error in the base: the body may use only what its bounds grant. See [Casting: the CRTP downcast](../conversions/README.md#downcasting-base-to-derived) for the cast's rules.

A generic class can also derive its own type parameter (`class <A derives Base> Hooked derives A`); see [Deriving a type parameter](../types/classes/inheritance.md#deriving-a-type-parameter).

A failed bound on one overload of several removes that overload, like a false `requires`. A call whose overloads differ only in `requires` clauses is resolved by the bounds too; if the bounds do not decide every candidate's clause, it is SC320E.

A construction infers the generic arguments it does not write, by the rule a generic function call has, however it is spelled: `Box(4)`, through an alias (`type <T> B3 = Box<T>`; `B3(4)` is a `Box<i32>`), by braces (`Bx { v: 4 }`), through an instance of the enclosing class (`Outer<i32>::Gin(4)`), and with some arguments written (`P<i64>(1, 2.5)` is `P<i64, f64>`). An argument that is itself an instance is deduced as any value is: `Box(a)` with `a: Box<i32>` is a `Box<Box<i32>>`. A parameter nothing deduces takes its default. A copy of a `Box<i32>` is `Box<i32>(a)` when the class declares a copy constructor.

```kairo
class <T> Box {
    var v: T
    fn Box(self, v: T) { self.v = v }
}

fn main() -> i32 {
    var a = Box(4)            // Box<i32>
    var b = Box(a)            // Box<Box<i32>>
    return b.v.v
}
```

## Value parameters

A generic parameter can be a compile-time **value** instead of a type: `eval N: T`. Its argument must be [evaluable at compile time](../compile-time/eval.md), a literal, an `eval` constant, or arithmetic over them, and inside the generic `N` is a constant of type `T`, usable as an array length:

```kairo
eval CAPACITY = 16

class <eval N: usize, T> Ring {
    var items: [T; N]
    fn capacity(const self) -> usize { return N }
}

fn <eval N: usize> scaled() -> usize { return N * 2 }

var r = Ring<CAPACITY, i32>()     // the same type as Ring<16, i32>
var s = scaled<4>()               // 8
```

A class's `eval` constant is a value argument through its path, `Ring<Grid::W, i32>`, and so is a C or C++ `constexpr` member or enumerator, `Buf<S::K>`.

A function's value parameter is given explicitly (`scaled<4>()`) or deduced from an array argument's length (`fn <eval N: usize> sum(const a: [i32; N])` called with a `[i32; 3]`). A `const` binding is not evaluable at compile time, so it cannot be a value argument; `const N: T` is not a parameter spelling either (write `eval N: T`).

The type of a value parameter is an integer, `bool`, `char`, `byte`, a float from `f16` to `f128`, an enum, an `eval` class, a lane vector or mask, or an array or tuple of those. A lane vector or mask parameter compiles once the function is instantiated; a declaration that is never instantiated, in a program with no other lane operation, fails code generation with CL001E (see [Status](https://www.kairolang.org/docs/status/)). A pointer, a function type, a nullable and a `string` are not accepted yet: SC116E, and SC183E for a `string`.

A literal takes the parameter's type, so `Gain<3>` and `Gain<1.5 * 2.0>` are the same type for `eval F: f32`. A float is compared by its bits: `Gain<0.0>` and `Gain<-0.0>` are two types. A value the type cannot hold is an error.

```kairo
class <eval F: f32> Gain { }

fn check() {
    var g: Gain<3> = Gain<1.5 * 2.0>()
}

fn <eval B: bool> flag() -> bool { return B }
fn <eval M: i32> val() -> i32 { return M }
fn <eval N: i32> over() -> bool { return flag<N > 8>() }
fn <eval N: i32> half() -> i32 { return val<N >> 1>() }
fn <eval N: i32, eval M: i32> paren() -> bool { return flag<(N > (M + 1))>() }
```

A `>` or `>>` in an argument compares or shifts when an operand follows it and a later `>` closes the list. Before a `(`, `*` or `&` it closes the list, so write `flag<(N > (M + 1))>()`.

### Computed lengths and arguments

An array length or value argument can be computed from value parameters, `eval` constants and calls of `eval` functions:

```kairo
eval fn twice(x: usize) -> usize { return x * 2 }

class <eval N: usize> Buf {
    var data: [i32; N + 1]          // one spare slot
}

fn <eval M: usize> make() -> Buf<M * 2> { return Buf<M * 2>() }

fn table() {
    var t: [i32; twice(3)]          // six elements
}
```

Once the parameters have values the length is a number again: `Buf<3>`'s `data` is a `[i32; 4]`, the same type as any other `[i32; 4]`. A length or argument that calls an `eval` fn, or an `eval` binding computed by one, is its value: `[i32; twice(3)]` is `[i32; 6]`. One the compiler cannot compute keeps its form, which is its identity. A computed length is not deduced: `fn <eval N: usize> f(a: [i32; N + 1])` needs `N` from somewhere else, such as `f<3>(a)`.

A computed length or argument works in any type: a local's, a field's, a parameter's or return type, a file-scope variable's (`var a: [i32; twice(2)]` as a field). The functions and constants it reads are compiled ahead of the declaration that uses them. What cannot work is a cycle: a field of `R` whose length calls an `eval fn` that itself needs `R` complete (`sizeof R`, a local `R`, a method of `R`) is an error, since `R` does not exist yet where its own field is laid out.

### Eval classes as value parameters

A value parameter can also have the type of an [eval class](../compile-time/eval.md#eval-in-classes), when every field is `pub`, no field points to mutable memory, and every constructor is `eval`:

```kairo
struct Config {
    pub var size: i32
    pub var label: string
    eval fn Config(self, size: i32, label: string) {
        self.size = size
        self.label = label
    }
}

eval SMALL = Config(4, "small")

class <eval C: Config> Widget {
    fn size(const self) -> i32 { return C.size }
}

var w = Widget<SMALL>()
```

The argument is an `eval` binding of the class or a call of its `eval` constructor (`Grid<Pt(2, 3)>`, `Widget<Config(4, "small")>`, string literals included). Two arguments with the same value are the same type: `Widget<Config(4, "small")>` is `Widget<SMALL>`, because `SMALL` is that same constructor call over the same literals. A binding computed by an `eval fn` is compared by its value, as a computed length is. A class that breaks a rule is an error naming the first field or constructor at fault.

## Function specializations

`fn <> name<Args>(...)` replaces the body of a generic function for exactly those arguments.

```kairo
fn <T> width() -> i32 { return 1 }
fn <> width<i32>() -> i32 { return 4 }

width<u8>()    // 1
width<i32>()   // 4
```

The primary can be declared without a body, `fn <T> width() -> i32`. Then only the specialized arguments can be used, and any other is an error at the call (SC496E).

Two specializations whose arguments differ only in pointer kind (`pick<*P>`, `pick<unsafe *P>`) are one specialization to the backend and an error (R052E); so is a class specialization pair `class <> V<*P>` / `class <> V<unsafe *P>`.

Its signature is the primary's with the arguments substituted: the same parameter types and modes, the same return type and the same qualifiers (SC330E otherwise). It may be written in another module than its primary: `import lib::*`, then `fn <> pick<u8>() -> i32 { ... }`. Every part of the program that calls `pick<u8>()` runs it, including modules that do not import the one that defines it. Code compiled separately from that module, such as a prebuilt library or a C++ file that includes only the primary's header, does not see it. A class specialization stays in its primary's module (R042E otherwise); extend the class instead. A call always names the primary; for those arguments the specialization's body runs, in Kairo and in C++ callers. A specialization that more than one primary matches is SC330E.

### Specializing a method of a generic class

A method of a generic class is specialized from an extension, not in the class body:

```kairo
class <T> G { fn <U> m(self) -> i32 = 1 }

extend <T> G<T> { fn <> m<i32>(self) -> i32 = 2 }   // m<i32> on every instance
extend G<u8>    { fn <U> m(self) -> i32 = 3 }       // every m on G<u8>
extend G<u8>    { fn <> m<i32>(self) -> i32 = 4 }   // m<i32> on G<u8> only
```

The second form declares the method with its own name and signature and replaces it on that instance; it is not a second overload. A method of a class that is not generic is specialized the same way, from `extend C { fn <> m<i32>(self) -> i32 = 2 }`, and the method itself may have no body. A call always names the class's method, and the specialization's body runs, from Kairo and from C++. Where a specialization for every instance and one for an instance both apply, write the combination too (SC333E otherwise). Constructors, virtual methods and methods under `requires` cannot be specialized yet.

---

## See also

- [Generic Classes](../types/classes/README.md#generic-classes)
- [Interfaces](interfaces/README.md)
- [Interface Requirements](interfaces/requirements.md)
- [Requires Clauses](requires.md)
- [Where Clauses](where.md)
- [Generic Functions](../expressions/functions/README.md#generic-functions)
- [Generic Structs](../types/structures.md#generic-structs)
- [Class Lifecycle](../types/classes/lifecycle.md#lifecycle-categories)

A vector, set or map type can head a static path: `[i32]::with_capacity(8)` is `Vector<i32>::with_capacity(8)`, and likewise `{T}::f()` and `{K: V}::f()`.
