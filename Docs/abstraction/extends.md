# Extends

`extend` blocks add methods, operators, and static functions to types declared elsewhere. They are the primary way to attach behavior to [structs](../types/structures.md) and [enums](../types/enums/README.md), which cannot contain methods in their body. Classes can also be extended.

---

## Basic Syntax

```kairo
struct Point {
    var x: f64
    var y: f64
}

extend Point {
    fn length(const self) -> f64 {
        return std::sqrt(self.x * self.x + self.y * self.y)
    }

    fn op +(self, other: Point) -> Point {
        return Point { x: self.x + other.x, y: self.y + other.y }
    }

    static fn origin() -> Point {
        return Point { x: 0.0, y: 0.0 }
    }
}

var p = Point { x: 3.0, y: 4.0 }
p.length()       // 5.0
Point::origin()  // Point { x: 0.0, y: 0.0 }
```

Methods added via `extend` are called the same way as methods defined in a class body there is no syntactic distinction at the call site.

An `extend` body is the extended type's scope. Members still need an explicit qualifier `self.x` or `Self::x`, exactly as in a class body (see [Members always need a qualifier](../types/classes/README.md#members-always-need-a-qualifier)) and the same one exception applies: the target's nested types and type aliases are visible unqualified. As in a class body, the bare form warns; write `Self::Node`.

```kairo
class Tree {
    struct Node { var value: i32 }
    var count: i32
}

extend Tree {
    fn add(self) {
        var n = Self::Node { value: 0 }   // ok
        var m = Node { value: 1 }         // ok, but warns: write `Self::Node`
        self.count += 1                   // ok
        // count += 1                     // error: needs `self.`
    }
}
```

---

## What Can Be Extended

| Type | Supports `extend` |
|---|---|
| Structs | Yes the only way to add methods |
| Enums | Yes the only way to add methods |
| Classes | Yes |
| Unions | No (SC361E) |
| Interfaces | No |
| Primitive types (`i8`–`u512`, `isize`, `usize`, the floats, `bool`, `char`, `byte`, `void`, `string`) | Yes. A static is called through the type: `i32::make()` |
| `[T]`, `[T;]`, `[T; N]`, `{T}`, `{K: V}`, tuples | Yes (operators and `impl` on a concrete `[T; N]` work; a generic `[T; N]` extension is not supported yet, SC116E) |
| Pointers (`*T`, `*const T`, `unsafe *T`) | No (SC282E): extend the pointee type. A container of pointers (`[*T]`) can be extended |
| Nullables (`T?`: `i32?`, `string?`, `Foo?`, `<T> [T]?`) | Yes. `self` is the `T?`, so a method can be called on a null value. A static is called through an alias (`type OI = i32?`, `OI::make()`). A binary operator (`+ - * / % & \| ^ << >> < <= > >=`) in a non-generic extension of a struct's or class's nullable is the nullable's own: `a + b` with `a: Foo?` calls it whether `a` is null or not. Where `Foo` has that operator too, the use is an error. Other operators on a nullable, and any operator on a primitive's or a library container's nullable, are not supported yet |
| Function types (`fn(A) -> R`, `unsafe fn`) | No (SC283E): write a free function, or wrap the function in a struct |
| A bare type parameter (`extend <T> T`, `<T impl I> T`, `<T> T?`) | No (SC284E): it would add members to every type; extend a named type or a generic type such as `[T]` |

---

## What Extends Can Add

The rules differ by type:

### Structs

| Allowed | Not allowed |
|---|---|
| Methods | Constructors |
| Static functions | Destructors (`fn op finally`) |
| Arithmetic / comparison operators | Copy / move assignment (`fn op =`) |
| `fn op in` (iteration) | Member-only operators (`[]`, `->`) |
| `fn op as` (type conversion) | |

A struct's copy, move and destruction are memberwise and run no struct code, so extending lifecycle operations (`fn op finally`, copy or move assignment) onto a struct is an error (S110E). See [Structures](../types/structures.md#copy-move-and-destruction).

### Enums

| Allowed | Not allowed |
|---|---|
| Methods | Constructors |
| Static functions | Destructors |
| Comparison / arithmetic operators | Copy / move assignment |
| `fn op as` (type conversion) | Member-only operators (`[]`, `->`) |

### Classes

| Allowed | Not allowed |
|---|---|
| Methods | Constructors |
| Static functions | Destructors |
| Operators other than the member-only ones | Copy / move assignment |
| | Member-only operators (`[]`, `->`, `finally`) |

Classes already support methods and operators in their body. `extend` on a class is useful for separating interface conformance or adding functionality in a different section of the codebase.

> [!NOTE]
> Constructors, destructors, and copy/move assignment cannot be added via `extend` on any type. Neither can the member-only operators `[]`, `->`, and `finally`; declare them in the type's own body. If you need construction logic on a struct, extend a static factory function instead. If you need a destructor, use a [class](../types/classes/README.md).

An extension may declare `op as`, with or without [`@implicit`](operator-overloading.md#implicit-op-as). Kairo applies the conversion itself, so it works in Kairo code wherever the file sees the extension; C++ code that includes the file is given no conversion. If the type's body and an extension, or two extensions, declare a conversion to the same type, using it is an error (SC340E).

---

## Interface Conformance

`extend ... impl` declares that a type satisfies an interface and provides the required methods:

```kairo
interface Draw {
    fn draw(const self) -> string
}

extend Point impl Draw {
    fn draw(const self) -> string {
        return f"({self.x}, {self.y})"
    }
}
```

The compiler verifies at the `extend` declaration that all interface requirements are satisfied. A requirement that is not met is SC162E at the `impl` clause, with a note for each missing requirement and a fix-it that inserts a stub for each missing method. When only associated types are missing, the error is SC161E.

A type can conform to multiple interfaces through separate `extend` blocks:

```kairo
extend Point impl Draw {
    fn draw(const self) -> string { ... }
}

extend Point impl Serialize {
    fn serialize(const self) -> [byte] { ... }
    fn byte_size(const self) -> i32 { ... }
}
```

See [Interfaces](interfaces/README.md) for interface declarations and structural conformance.

---

## Generic Extends

A generic `extend` declares its own [type parameters](generics.md):

```kairo
struct <T> Pair {
    var first: T
    var second: T
}

extend <T> Pair<T> {
    fn swap(self) -> Pair<T> {
        return Pair<T> { first: self.second, second: self.first }
    }
}
```

The parameters belong to the `extend` block, not to the type. Its target can be any instance pattern of the type, so an extension can apply to only some instantiations:

```kairo
struct <T> Box {
    var value: T
}

struct <T> Wrap {
    var inner: T
}

extend <T> Wrap<Box<T>> {
    fn unbox(const self) -> T {   // only on Wrap<Box<X>>
        return self.inner.value
    }
}
```

`Wrap<Box<i32>>` has `unbox`; `Wrap<i32>` does not.

A type alias an `extend` block declares is a member type of each instance its target pattern matches, named in a type path like a body's own: with `extend <T> Wrap<Box<T>> { type U = T }`, `Wrap<Box<i32>>::U` is `i32`. An instance the pattern does not match has no such member (`Wrap<i32>::U` is R025E). The block's bounds are checked at the use, as for a method: with `extend <T impl Named> Bag<T>` declaring `type G`, `Bag<i32>::G` is SC162E at the member when `i32` does not conform.

Constraints on an extension's parameters are written with `impl`, `derives`, or a [`requires` clause](requires.md):

```kairo
extend <T impl Ord> Pair<T> {
    fn max(const self) -> T {
        return if self.first > self.second => self.first else => self.second
    }
}
```

This `max` method is only available on `Pair<T>` when `T` satisfies `Ord`. Calling `pair_of_noncomparable.max()` (or `Pair<SomeNonComparable>::max(p)`) is SC162E at the call, with a note on the bound the argument does not meet. An extension's bounds, in its parameter list or its `requires` clause, are checked at every use of one of its members, an operator included (`s |= o` through the extension's `op |=`).

### Explicit specializations

An explicit full specialization (`class <> Box<bool>`) is a declaration of its own and takes no generic extension of its primary: neither the extension's methods nor its `impl`. Calling one on it is R025E, and a bound that only the extension's `impl` meets is SC162E, each with a note at the extension. Declare the method, or `impl`, on the specialization itself. A partial specialization (`class <T> Box<*T>`) still takes the primary's extensions.

### Const elements

A generic extension applies to every instance its target pattern matches, including a const element: on `View<const X>`, `T` is `const X`. A const type satisfies an `impl` bound when its unqualified type does. To withhold mutators from a const element, declare them in the primary and leave them out of a `View<const T>` specialization; calling one is R025E with notes naming both declarations. Extension members can be called on a receiver that names the enclosing generic's parameters.

```kairo
struct <T> View {
    var items: [T;]
}

extend <T> View<T> {
    fn first(const self) -> T { return self.items[0] }   // also on View<const X>, where T is const X
}
```

### Generic interface conformance

```kairo
interface <T> Container {
    fn size(const self) -> i32
    fn get(const self, index: i32) -> T
}

extend <T> Pair<T> impl Container<T> {
    fn size(const self) -> i32 { return 2 }

    fn get(const self, index: i32) -> T {
        return if index == 0 => self.first else => self.second
    }
}
```

See [Requires Clauses](requires.md) for the full constraint system.

---

## Visibility

Extended methods can have `pub`, `prot`, or `priv` visibility:

```kairo
extend Point {
    pub fn distance(const self, other: Point) -> f64 {
        return (self - other).length()
    }

    priv fn validate(const self) -> bool {
        return self.x >= 0.0 && self.y >= 0.0
    }
}
```

An extension member with no modifier is `priv`, or `prot` when the `extend` block's file is under a `module.k`, like any other declaration; the members of an `extend X impl I` block are the exception, `pub` unless marked, since they implement the interface wherever the conformance is used. A `priv` extension member is visible in the file that contains the `extend` block and in the type's own body (the methods declared inside the type, in the type's file), and nowhere else the type is visible. `prot` reaches every file of the module.

An `extend` in another file of the type's module reads the type's `prot` members (written, or unmarked under the `module.k`), so a large class can be split across the files of one module; its `priv` members stay with the file that declares the type.

An `extend` is outside code, not a subclass: an `extend Derived` does not get the `prot` members of Derived's base. It can use them only where any code can, in a file of the module that declares them (the base's module); the error says so and names that module's root.

### Which files see an extension

The members an `extend` block adds (methods, statics, operators, and the conformance of an `extend X impl I`) are visible in a file only when the block is:

1. in that file itself;
2. in a file it imports (any import form: `import m`, `import m::*`, `import m::{x}`, `import m as n`), or in a file one of those re-exports: through a `pub import` (a library's `module.k` exports are its `pub import`s), or a `prot import` when your file is in that module. A `priv import` further down the chain carries nothing: what a file imports privately is its own business;
3. in the file that declares the extended type: an extension written beside its type goes wherever the type goes;
4. in the builtin library, which every file sees.

The conformance an `extend X impl I` declares follows the same rule: an impl your file cannot see cannot satisfy a bound in it.

```kairo
// shapes.k
pub struct Point { pub var x: i32 }
extend Point { pub fn half(self) -> i32 = self.x / 2 }      // rule 3: travels with Point

// ext.k
import shapes::*
extend Point { pub fn twice(self) -> i32 = self.x * 2 }

// user.k
import shapes::*
fn f(p: Point) -> i32 {
    return p.half() + p.twice()   // error R025E: no member named 'twice'; ext.k is not imported
}
```

The error names the file whose extension declares the member and offers the import. Which other files the program happens to compile has no effect: `user.k` reads the same in every build.

---

## Extensions that exist only where a name is declared

An extension whose `requires` clause asks [`__builtin_is_declared<P>()`](https://www.kairolang.org/docs/library/core/intrinsics/#__builtin_is_declared) exists only in the files that declare `P`. A library can then bridge to a C++ type without importing its header: the members are there in a file that imports the header, and absent, with nothing that refers to the C++ type, in a file that does not.

```kairo
// bridge.k: imports no C++ header
extend string requires __builtin_is_declared<cxx::std::string>() {
    pub fn to_cxx(const self) -> cxx::std::string { ... }
}

// with_header.k
ffi "c++" import "string"
import bridge::*

fn f(t: string) -> cxx::std::string { return t.to_cxx() }   // ok: this file declares cxx::std::string

// without_header.k
import bridge::*

fn g(t: string) { t.to_cxx() }   // error R025E: the extension declares 'to_cxx' only in a file
                                 // that declares 'cxx::std::string'; this file does not
```

The rules:

- The clause is asked in each file that imports the extension. Its members, its operators (an `op as` included) and the interfaces they satisfy exist in a file only when every path the clause asks about names a declaration in that file.
- A class that is only forward-declared does not count: a file whose headers only name `std::string` (`<iosfwd>`) does not declare it, unless a header elsewhere in the same build defines it.
- The query must be a whole operand of the clause's `&&` chain: `requires __builtin_is_declared<P>() && T impl I` is the form. Under `!` or `||` it is SC342E. The other operands are treated as in any extension's clause.
- The call is written in the clause itself. A clause that calls an `eval fn` which asks the query does not make the extension conditional.
- The block may name the paths the clause asks about, even when its own file declares none of them, and nothing else that file lacks: asking about `cxx::std::string` does not make `cxx::std::move` available.
- The extension cannot declare `impl` (SC342E). A public member of the block still satisfies an interface requirement, in the files where the block exists.
- Code of the same file outside the block cannot use the block's members (SC343E), because that code exists in every build. Put the use in an extension with the same clause.
- The query cannot decide an `eval if` in a type's body (SC342E): a type has the same members in every file. Put such members in a conditional extension.

---

## `Self` in Extend Blocks

`Self` is available in `extend` blocks and resolves to the extended type:

```kairo
extend <T> Pair<T> {
    fn duplicate(const self) -> Self {
        // Self resolves to Pair<T>
        return Pair<T> { first: self.first, second: self.second }
    }
}
```

---

## Where an Extend Can Appear

An `extend` block can be written in any file where the type is visible, a file of another module included. Where it is decides what its members can read (see [Visibility](#visibility)): the type's own file reaches `priv` members, another file of the type's module reaches `prot` members, and any other file only `pub` ones. Which files see the members it adds is covered in [Which files see an extension](#which-files-see-an-extension).

```kairo
// point.k
pub struct Point { pub var x: f64 = 1.0  pub var y: f64 = 2.0 }
```

```kairo
// other.k
import self::point::Point

extend Point {
    pub fn sum(const self) -> f64 { return self.x + self.y }
}
```

---

## Final extends

A `final extend` closes the type it extends. Any other `extend` of that type, plain or `impl`, before or after the final block, is an error ([SC393E](../errors/diagnostics.md#sc393e-an-extend-of-a-type-a-final-extend-closes)) in every file that sees the final block (see [Which files see an extension](#which-files-see-an-extension)). A final block written beside its type closes the type wherever the type is visible. One written in a library closes it for the files that import the library. A generic `final extend <T> Box<T>` closes every block whose target its pattern matches; `final extend Box<i32>` closes `Box<i32>` alone. `final` on a class still means only that the class cannot be derived from.

```kairo
struct Point { var x: i32 = 0 }
final extend Point { pub fn len(const self) -> i32 { return self.x } }
extend Point { pub fn twice(const self) -> i32 { return self.x * 2 } }   // error SC393E
```

## Multiple Extend Blocks

A type can have multiple `extend` blocks in the same file. Each block can target different interfaces or group related functionality:

```kairo
struct Color {
    var r: u8
    var g: u8
    var b: u8
}

// Arithmetic operations
extend Color {
    fn op +(self, other: Color) -> Color {
        return Color {
            r: (self.r as i32 + other.r as i32).min(255) as u8,
            g: (self.g as i32 + other.g as i32).min(255) as u8,
            b: (self.b as i32 + other.b as i32).min(255) as u8,
        }
    }
}

// Serialization
extend Color impl Serialize {
    fn serialize(const self) -> [byte] { ... }
    fn byte_size(const self) -> i32 { return 3 }
}

// Display
extend Color impl Draw {
    fn draw(const self) -> string {
        return f"rgb({self.r}, {self.g}, {self.b})"
    }
}
```

The blocks of one type in one file share one member list: declaring the same member in two of them is an error (R041E), as it is inside one block.

Extensions of `V<*T>` and `V<unsafe *T>` extend one class in C++: a member both declare with one signature is an error (R052E). Members with different names coexist, and each applies only to its own pointer kind.

---

## Extend vs Class Methods

An extension of one instance (`extend G<u8>`) that declares a method with a class method's name and signature replaces that method for that instance; it is not a second overload. See [Specializing a method of a generic class](generics.md#specializing-a-method-of-a-generic-class).

A method in the class body and a method in an `extend` block are called the same way, but they are different entities:

- An extension member is not virtual, cannot override, and cannot be a constructor, destructor, or assignment operator.
- A same-file `extend` can read the type's private members. An `extend ... impl` placed in the interface's file cannot: its members see only what other code in that file sees.
- A `priv` or `prot` member satisfies an interface requirement only if the type's own file declares the conformance (`class X impl I`, or an `extend X impl I` in that file). A generic bound met only structurally, from another file, needs the member to be `pub`.
- C++ code calling a Kairo type sees body methods as member functions, and extension members as static functions of a companion struct emitted beside the type. A same-file `extend`'s companion is a friend of the type, so its members reach `priv` members in C++ too. See [Using Kairo in C++](../interop/exposing.md#what-a-kairo-declaration-looks-like-in-c).

Put anything that needs [dynamic dispatch](../types/classes/inheritance.md#virtual-dispatch), overriding, or [lifecycle behavior](../types/classes/lifecycle.md) in the body. Use `extend` for the rest, such as interface conformance kept apart from the core type:

```kairo
class Server {
    var port: i32

    fn Server(self, port: i32) { self.port = port }

    // Core functionality in the class body
    fn start(self) { ... }
    fn stop(self) { ... }
}

// Interface conformance separated
extend Server impl Log {
    fn to_log_string(const self) -> string {
        return f"Server(:{self.port})"
    }
}
```

---

## Summary

```kairo
// Extend a struct with methods
struct Vec2 { var x: f64; var y: f64 }

extend Vec2 {
    fn length(const self) -> f64 = std::sqrt(self.x * self.x + self.y * self.y)
    fn op +(self, other: Vec2) -> Vec2 = Vec2 { x: self.x + other.x, y: self.y + other.y }
    static fn zero() -> Vec2 = Vec2 { x: 0.0, y: 0.0 }
}

// Extend an enum with methods
extend Direction {
    fn opposite(self) -> Direction {
        match self {
            case .North { return .South }
            case .South { return .North }
            case .East  { return .West }
            case .West  { return .East }
        }
    }
}

// Interface conformance
extend Vec2 impl Draw {
    fn draw(const self) -> string = f"({self.x}, {self.y})"
}

// Generic extend with constraints
extend <T impl Ord> Pair<T> {
    fn max(const self) -> T = if self.first > self.second => self.first else => self.second
}
```

## See also

- [Structures](../types/structures.md#extends)
- [Enums](../types/enums/README.md#extends)
- [Classes](../types/classes/README.md)
- [Interfaces](interfaces/README.md#conformance)
- [Generics](generics.md)
- [Requires Clauses](requires.md)
