# Structures

A struct is its fields. Copying, moving and destroying a struct copies, moves and destroys each field in turn and runs no code of the struct's own, so a struct of numbers copies as its bytes and a struct holding a `string` moves like one. A struct is built with braces, field by field, and has `pub` members. Its body may declare constructors and operator overloads; methods are added with [extends](../abstraction/extends.md). A type that needs a destructor, a copy or move constructor of its own, inheritance or virtual dispatch is a [class](classes/README.md).

---

## Declaration

```kairo
struct Point {
    var x: f64
    var y: f64
}

var p = Point { x: 1.0, y: 2.0 }
p.x   // 1.0
```

The body contains field declarations (`var`, `const`, `eval`, `static`), nested type definitions, constructors and operator overloads. A named function in the body is an error (S048E): use [extends](../abstraction/extends.md) to add methods.

---

## Aggregate Initialization

Structs are constructed with brace-delimited field assignment. A field left out of the brace initializer takes the default value written at its declaration, or else its type's default (an omitted `i32` field is `0`). A field whose type has no default value (`bool`, an [enum with payloads](enums/adt.md), a record without a default constructor, or an array of these) must have an initializer at its declaration; the struct is an error otherwise. A brace initializer may still replace that value:

```kairo
struct Color {
    var r: u8
    var g: u8
    var b: u8
    var a: u8 = 255
}

var red = Color { r: 255, g: 0, b: 0 }         // a defaults to 255
var blue = Color { r: 0, g: 0, b: 255, a: 128 } // explicit alpha
```

A field's default may read fields declared before it, and no others. Defaults run in declaration order, so a later field, or the field itself, is not built yet. A default that gives away a move-only field moves it; a later default that reads it is SC052E.

Field names are required in the initializer positional initialization is not supported. The order of fields in the initializer does not need to match the declaration order. Each field is named at most once: a second `a: ...` is an error. The fields run in the order written.

When a field whose type can be neither copied nor moved is written after a field declared ahead of it, the value is built in place, field by field: for a variable's initializer (array variables and C-style `for` variables included) and for a value only lent to a call (a `const` argument, a method's receiver, a record a field is read from). Temporaries the field values make live to the end of the declaration or statement. A global is built in place the same way a local is: its fields run in the order written. Anywhere else (a value returned, stored in a nullable, or made in a range `for` header) write the fields in declaration order; the compiler reports SC480E. A value passed by value is built in place too, so its fields may be written in any order. A `thread` global, an array global, a global with an attribute such as `@align`, and a record's `static` field still report SC480E.

A struct may declare constructors in its body. A constructor is called by name; braces still build the struct field by field, and no constructor runs:

```kairo
struct Celsius {
    var deg: f64
    fn Celsius(self, fahrenheit: f64) { self.deg = (fahrenheit - 32.0) * 5.0 / 9.0 }
}

var boiling = Celsius(212.0)      // boiling.deg is 100.0
var raw = Celsius { deg: 21.5 }   // the constructor does not run
```

A struct that declares constructors builds its braces the same way: every field is built in place, and a field that can be neither copied nor moved follows the order rule above.

A field the braces leave out takes its default; one of type `bool`, a mask, a safe pointer or a closed enum with no variant of value 0 stays unset until it is set, and one with no default otherwise is SC371E at the braces. Braces on a [class](classes/README.md) that declares a constructor are an error (SC088E).

A factory function extended onto the struct is a way to offer construction logic beside the braces:

```kairo
extend Color {
    static fn from_hex(hex: u32) -> Color {
        return Color {
            r: (hex >> 16 & 0xFF) as u8,
            g: (hex >> 8 & 0xFF) as u8,
            b: (hex & 0xFF) as u8,
        }
    }
}

var teal = Color::from_hex(0x008080)
```

---

## Visibility

Every member of a struct is `pub` unless it says otherwise, wherever the struct is declared. `priv` or `prot` on a member of a struct in a program is a warning (S114W): a type that hides its members is a [class](classes/README.md). Extended functions can be `pub`, `prot`, or `priv` without warning.

```kairo
struct Packet {
    var header: u32        // pub by default
    priv var checksum: u32 // warning S114W: use a class to hide a field
}
```

---

## Const and `mutable` Members

`const` members must be initialized at the declaration site or in the aggregate initializer. Unlike class `const` members, there is no constructor body to provide a one-shot assignment:

```kairo
struct Config {
    const VERSION: i32 = 1
    var name: string
}

var cfg = Config { name: "app" }
// cfg.VERSION = 2   // compile error: VERSION is const
```

`mutable` works the same as in classes the member can be modified even through a `const` reference:

```kairo
struct Metrics {
    var total: i32
    mutable var cache_hits: i32
}

fn report(const self: Metrics) {
    self.cache_hits += 1   // ok: mutable
    // self.total += 1     // compile error: total is not mutable, self is const
}
```

See [Classes](classes/README.md#mutable-members) for the `mutable` rationale and usage guidance.

---

## Copy, Move and Destruction

A struct has no copy constructor, move constructor or destructor of its own. Copying one copies each field, moving one moves each field, and destroying one destroys each field in declared order, so what a struct does follows what its fields do. `=` is not an overloadable operator on any type (SC055E):

```kairo
struct Point { var x: f64; var y: f64 }
struct Name { var s: string }

var a = Point { x: 1.0, y: 2.0 }
var b = a      // a copy: a and b are independent
b.x = 9.0
a.x            // still 1.0

var n = Name { s: "ada" }
var m = n      // a move: a string moves, so 'n' is used up
// n.s         // error SC052E: 'n' is used after being moved
```

`@copy`, `@move` and `fn op finally` in the body of a struct or a union are an error (S110E), inside a visibility group too, and so is `fn op finally` in an `extend` of a struct, whose note names the class as the place to declare it. Use a [class](classes/lifecycle.md#the-rule-of-three) for a type that needs lifecycle code.

---

## Extends

A struct body holds fields, nested types, constructors and operator overloads. A named function in the body is an error (S048E, with a note to move it into an `extend` block or to declare a `class`), so behavior is added via `extend` blocks. An `extend` block can add methods, operators, and static functions:

```kairo
struct Vec2 {
    var x: f64
    var y: f64
}

extend Vec2 {
    fn length(const self) -> f64 {
        return std::sqrt(self.x * self.x + self.y * self.y)
    }

    fn op +(self, other: Vec2) -> Vec2 {
        return Vec2 { x: self.x + other.x, y: self.y + other.y }
    }

    fn op ==(const  self, other: Vec2) -> bool {
        return self.x == other.x && self.y == other.y
    }
}

var v = Vec2 { x: 3.0, y: 4.0 }
v.length()   // 5.0
```

### What extends can add

| Allowed | Not allowed |
|---|---|
| Methods | Constructors |
| Static functions | Destructors (`fn op finally`, S110E) |
| Arithmetic / comparison operators | Copy / move assignment (`fn op =`) |
| `fn op as` (type conversion) | |
| `fn op in` (iteration) | |

### Interface conformance

Structs implement interfaces through `extend ... impl`:

```kairo
interface Draw {
    fn draw(self) -> string
}

extend Vec2 impl Draw {
    fn draw(self) -> string {
        return f"({self.x}, {self.y})"
    }
}
```

See [Extends](../abstraction/extends.md) for where an `extend` block may be written and for the full `extend` system and [Interfaces](../abstraction/interfaces/README.md) for interface declarations.

---

## Comparing and Hashing

A struct that lists `impl Eq`, `impl Hash` or `impl Ord` in its head and writes no member for it gets one written from its fields, in declared order. `==` is true when every field is equal, `hash` feeds every field to the hasher, and `<=>` compares field by field until one differs, which also gives `<`, `<=`, `>`, `>=` and `!=`:

```kairo
struct Name impl Eq, Hash { var first: string; var last: string }

var ages: {Name: i32} = {}
ages.insert(Name { first: "Ada", last: "Lovelace" }, 36)

struct Version impl Ord { var major: i32; var minor: i32 }

var vs: [Version] = [Version { major: 2, minor: 0 }, Version { major: 1, minor: 9 }]
vs.sort()   // 1.9, then 2.0
```

Every field's type must implement the same interface: a field that does not is SC398E at the field, with a note at the `impl`. A pointer field is not hashed this way, so it is SC398E under `impl Hash` too. `impl Hash` alone also gives `==`, since `Hash` includes `Eq`.

A member you write replaces the one the compiler would write: `op ==` or `op <=>` in the body, `hash` in an `extend`. When you write `op ==` or `op <=>` and the compiler would still write a `hash` or `<=>` from every field, that member disagrees with yours, since two values that are `==` must hash alike. That is SC399E at the `impl`, with a note at your member: write the other members from the same fields. A class gets none of these members.

---

## Printing

An f-string hole holding a struct with no `repr()` and no `op as` to `string` prints its fields as the struct is written, each as its own `{field:?}` hole would print it:

```kairo
struct P { var x: i32; var y: i32 }

println(f"{P { x: 1, y: -2 }}")   // P { x: 1, y: -2 }
```

A string or `char` field is quoted and escaped, a nested struct prints its own fields, a `T?` field prints its value or `null`, and a fixed array prints its elements in brackets. `{p}` and `{p:?}` print the same text. Width, fill and alignment pad the whole text; a precision, sign, zero-pad or type letter is SC036E. A struct with its own `repr()` or `op as` prints through it. A class, a union, a tuple, an `ffi` struct and a struct with a field that has no formatter print their address.

---

## Generic Structs

[Type parameters](../abstraction/generics.md) are declared in angle brackets before the struct name:

```kairo
struct <T> Pair {
    var first: T
    var second: T
}

var p = Pair<i32> { first: 10, second: 20 }
```

Generic extends must redeclare the type parameters:

```kairo
extend <T> Pair<T> {
    fn swap(self) -> Pair<T> {
        return Pair<T> { first: self.second, second: self.first }
    }
}
```

Constrain type parameters with `impl` or `derives` bounds:

```kairo
struct <T impl Ord> Range {
    var start: T
    var end: T
}
```

See [Requires Clauses](../abstraction/requires.md) for the full constraint system.

---

## Nested Types

Structs can contain nested type definitions classes, enums, unions, other structs:

```kairo
struct Packet {
    var header: Header
    var payload: [byte]

    struct Header {
        var version: u8
        var length: u16
    }
}

var pkt = Packet {
    header: Packet::Header { version: 1, length: 64 },
    payload: [],
}
```

Nested types are accessed via `StructName::NestedType`. Interfaces cannot be nested they must be declared at the top level.

---

## No Inheritance

A struct has no base and no derived type: `derives` is S111E, `final` is S113E, and `virtual` or `override` on the struct or on a member is S112E (the fix-it removes the keyword). A struct with a virtual member would hold a hidden table pointer, and a struct is its fields. To reuse another struct's fields, embed it:

```kairo
struct Base {
    var x: i32
}

struct Composed {
    var base: Base
    var y: i32
}

var c = Composed { base: Base { x: 10 }, y: 20 }
c.base.x   // 10
```

If you need polymorphism or a type hierarchy, use [classes](classes/inheritance.md#inheritance).

---

## Destructuring

Destructuring a struct by field name is not yet supported ([SC116E](../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported)). Read the fields one at a time:

```kairo
struct Color {
    var r: u8
    var g: u8
    var b: u8
}

var color = Color { r: 255, g: 128, b: 0 }
var r = color.r
var g = color.g
var b = color.b
// r = 255, g = 128, b = 0
```

Tuples can be destructured; see [Variables](../basics/variables.md#destructuring).

---

## Memory Layout

Struct layout follows the platform's C++ ABI padding and alignment rules. The compiler stores the fields in the order that leaves the least padding (by alignment, then size, widest first; fields that tie keep their declared order), so `sizeof`, `alignof` and field addresses report the stored layout, not the written one. Initializers, defaults, patterns and destruction keep declared order. A struct keeps its declared order when it is `ffi`, `@packed`, `@align`, `@pack(N)`, has a `@bitfield` field, holds a field with a constructor or a destructor, or is `@layout(declared)` or `@layout(c)`. Control layout with [attributes](../compile-time/attributes/builtin.md#layout):

```kairo
@packed
struct Tight {
    var a: u8    // offset 0
    var b: u32   // offset 1 (no padding)
}

@align(16)
struct Aligned {
    var data: [u8; 12]
}
```

A struct passed to an `ffi "c"` function, by value or through a pointer, must keep its declared order: C reads the fields in the order a header lists them. A struct stored in another order is SC394E, with a fix-it that adds `@layout(declared)`; a struct that holds one by value, at any depth, is refused the same way, with the note at the inner struct. `@layout(c)` keeps the declared order and also asserts that every field is plain data:

```kairo
@layout(c) struct Timespec { var sec: i64; var nsec: i64 }   // ok

ffi "c" fn nanosleep(req: *Timespec, rem: *Timespec) -> i32
```

A field of a `@layout(c)` struct that owns memory or has a destructor (a `string`, a `[T]`, a map, a class with `op finally`, or a struct, enum, array or nullable holding one) is SC397E, and so is a field whose type is a generic parameter. See [`@layout(c)`](../compile-time/attributes/builtin.md#layoutc).

Structs are always value types. A plain `var` declaration allocates on the stack. Heap allocation uses `@create T()`:

```kairo
var local = Point { x: 1.0, y: 2.0 }           // stack
var *heap = @create Point{ x: 1.0, y: 2.0 }    // heap
```

See [Pointers](../memory/pointers.md) and [Tether](../memory/tether/README.md) for allocation and pointer semantics.

---

### Zero-sized structs

A struct or class with no fields, and one whose fields are all zero-sized, takes no storage: `sizeof` is 0, a field of such a type adds nothing to its record, and an array of them is 0 bytes too. The same holds for a union with no fields and for `void`. Two zero-sized variables may share an address, so comparing their addresses is unspecified ([SC405W](../errors/diagnostics.md#sc405w-an-address-comparison-of-two-zero-sized-objects)), and the address of a zero-sized field is its record's address plus its `offsetof`. `p + n` and `p[i]` over zero-sized elements stay where they are, and `p - q` is an error ([SC404E](../errors/diagnostics.md#sc404e-a-pointer-difference-over-a-zero-sized-type)). A zero-sized type does not cross into C: a parameter, result or field of that type in an `@export` or `ffi "c"` function is SC369E.

`offsetof` of a zero-sized field in a class with a base or a virtual method is [SC441E](../errors/diagnostics.md#sc441e-offset-of-a-zero-sized-field-in-a-record-the-compiler-cannot-lay-out). A field after a field that is zero-sized and aligned above 1 in only some instances of a generic record is [SC442E](../errors/diagnostics.md#sc442e-field-after-a-parameter-typed-field-zero-sized-and-over-aligned-in-this-instance).

```kairo
struct Marker { }
struct Tagged { @overlap var m: Marker; var x: u8 }   // sizeof 1: 'm' takes no byte
```

## Forward Declarations

Structs can be forward-declared for use in [pointer types](../memory/pointers.md) before the full definition is available:

```kairo
struct Node    // forward declaration

struct Tree {
    var root: unsafe *Node
}

struct Node {
    var value: i32
    var left: unsafe *Node
    var right: unsafe *Node
}
```

A forward declaration and its definition are one type, wherever each sits in the scope (the definition may even come first), and they must use the same keyword: `struct Node` followed by `class Node { ... }` is an error, with a fix-it to the definition's keyword. A type that is only forward-declared and never defined can be used through a pointer only: a field, base or variable holding it by value is an error, since its size is unknown.

A generic type may be declared without a body and given bodies only by partial specializations (`struct <T, V> F`, then `struct <T, V> F<*T, V> { ... }`). An instance a partial serves is complete. Every generic parameter of a partial specialization must appear in its pattern: `struct <P, U> Store<*P>` is an error (SC466E), because no use of `Store` can say what `U` is. A pattern may hold any type form, tuples and `[T]` included, at any depth. One no partial serves has no body and, like any forward-declared type, is usable through a pointer only.

Forward declarations also work inside a class body, with or without a trailing `;`:

```kairo
class Queue {
    struct Cell;
    var head: unsafe *Self::Cell
    struct Cell { var seq: u64 }
}
```

---

## Structs vs Classes

| | Struct | Class |
|---|---|---|
| Member default visibility | `pub` | `priv` for variables |
| Methods in body | No (use [extends](../abstraction/extends.md)) | Yes |
| Constructors | Yes; braces build the fields and run none | Yes; braces are an error when one is declared |
| Destructors, `@copy`, `@move` | No (S110E) | Yes |
| Copy, move, destruction | Memberwise, from the fields | Rule of Three |
| `==`, `hash`, `<=>` from `impl Eq`, `Hash`, `Ord` | Memberwise | Written by hand |
| Inheritance, `virtual`, `final` | No | Yes |
| Brace initialization | Yes, always | Only with no declared constructor |
| Printed in an f-string | Its fields | Its address |

Use structs for data that is its fields: configuration records, protocol headers, math vectors, tuple-like types. Use classes when you need lifecycle control, inheritance, or encapsulation.

---

## Summary

```kairo
// Basic struct
struct Point {
    var x: f64
    var y: f64
}

var p = Point { x: 1.0, y: 2.0 }

// Generic struct
struct <T> Pair {
    var first: T
    var second: T
}

// Extend with methods and operators
extend Point {
    fn length(const self) -> f64 {
        return std::sqrt(self.x * self.x + self.y * self.y)
    }

    fn op +(self, other: Point) -> Point {
        return Point { x: self.x + other.x, y: self.y + other.y }
    }
}

// Extend with interface conformance
extend Point impl Draw {
    fn draw(self) -> string {
        return f"({self.x}, {self.y})"
    }
}

// Layout control
@packed
struct Header {
    var magic: u16
    var version: u8
    var flags: u8
}

// Composition over inheritance
struct Rect {
    var origin: Point
    var size: Point
}

var r = Rect {
    origin: Point { x: 0.0, y: 0.0 },
    size: Point { x: 100.0, y: 50.0 },
}
```

---

## See also

- [Classes](classes/README.md)
- [Extends](../abstraction/extends.md#structs)
- [Pattern Matching](../expressions/pattern-matching.md#struct-matching)
- [Class Lifecycle](classes/lifecycle.md)
- [Variables](../basics/variables.md#default-initialization)
- [Unions](unions.md)
- [Enums](enums/README.md)
- [Generics](../abstraction/generics.md)
