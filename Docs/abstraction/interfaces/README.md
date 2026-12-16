# Interfaces

Interfaces define a set of method signatures that a type must satisfy. An interface used as a bound is zero-cost: it is checked at compile time and leaves nothing in the binary. Using an interface for runtime dispatch, via a witness table, is described in [Virtual Interfaces](#virtual-interfaces). A type conforms to an interface if it has all the required methods with matching signatures, whether or not it explicitly declares conformance.

For runtime polymorphism over a class hierarchy, use a base [class](../../types/classes/README.md) with `virtual` methods and dispatch through a base pointer. Interfaces and virtual dispatch solve different problems and can be used together on the same type.

## In this section

- [Interface Requirements](requirements.md): operators, constructors, static methods, and `Self` return types in interfaces.

---

## Declaration

```kairo
interface Serialize {
    fn serialize(const self) -> string
    fn byte_size(const self) -> i32
}
```

An interface body contains method signatures (including generic methods), static function signatures, operator signatures, constructor requirements, and [associated types](#associated-types). It has no method bodies, variables, constants, or nested classes, structs, enums or interfaces. Every member is implicitly `pub` the `priv` and `prot` modifiers are compile errors on interface members. Explicit `pub` is permitted but has no effect.

An interface must have at least one requirement, declared or derived. An empty interface is a compile error: conformance is structural, so every type would satisfy it, and it would constrain nothing.

---

## Conformance

A type declares interface conformance with `impl` on a [class](../../types/classes/README.md) or through `extend ... impl` on a [struct](../../types/structures.md), [enum](../../types/enums/README.md), or class. The compiler verifies at declaration time that all required methods are present with matching signatures:

```kairo
interface Serialize {
    fn serialize(const self) -> string
    fn byte_size(const self) -> i32
}

class Document impl Serialize {
    var content: string
    var size: i32

    fn Document(self, content: string, size: i32) {
        self.content = content
        self.size = size
    }

    fn serialize(const self) -> string {
        return self.content
    }

    fn byte_size(const self) -> i32 {
        return self.size
    }
}
```

> [!NOTE]
> Conformance is structural, not nominal. A type that has all the required methods with matching signatures satisfies the interface implicitly. The check happens at the point of use. See [Structural conformance](#structural-conformance) section below for details. Only `pub` members count: a member with no visibility written is not public and does not satisfy a requirement (SC162E).

For structs and enums, conformance goes through `extend`:

```kairo
interface Serialize {
    fn serialize(const self) -> string
    fn byte_size(const self) -> i32
}

struct Point {
    var x: f64
    var y: f64
}

extend Point impl Serialize {
    fn serialize(const self) -> string {
        return f"{self.x},{self.y}"
    }

    fn byte_size(const self) -> i32 {
        return 16   // two f64s
    }
}
```

See [Extends](../extends.md) for the full `extend` system.

### Declared `impl` is checked at its clause

A class, struct or union that declares `impl I`, and an `extend X impl I`, is checked where it is declared. A requirement of `I`, or of an interface `I` derives, that the type does not meet is SC162E at the `impl` clause, with a note at each missing requirement and a fix-it that inserts a stub for each missing method. A member of the right name with another signature gets a note instead of a stub. When only associated types are missing, the error is SC161E. A supplied type that misses an associated type's bound only because the member is `priv` gets the same note and `pub` fix-it as SC162E.

```kairo
interface Shape {
    fn area(const self) -> i32
    fn name(const self) -> i32
}

class Sq impl Shape {            // error SC162E: 'Sq' declares 'impl Shape' but does not conform to it
    pub fn area(const self) -> i32 { return 1 }
}
```

The check sees what the declaring file sees: its own members, and the extensions of the files it imports. A generic type is checked at its declaration only for what no type argument can change: a method with no member of its name, or an associated type it neither declares nor has a default for. A signature or bound that reads a type parameter is checked at each instance, at the use. Two implementations of one conformance in different files are each complete where declared; the clash is SC163E at a use that sees both.

### Structural conformance

Explicit `impl` is not required. A type that has all the required methods with matching signatures satisfies the interface implicitly. The check happens at the point of use:

```kairo
interface Serialize {
    fn serialize(const self) -> string
    fn byte_size(const self) -> i32
}

class Logger {
    fn serialize(const self) -> string { return "log" }
    fn byte_size(const self) -> i32 { return 3 }
}

// Logger never mentions Serialize, but satisfies it structurally

fn <T impl Serialize> write_to_disk(data: T) -> i32 { return data.byte_size() }

fn main() -> i32 {
    write_to_disk(Logger())   // compiles: Logger has serialize() and byte_size()
    return 0
}
```

The difference between explicit and implicit conformance is when the check happens at declaration time (`class Foo impl Bar`) or at first use (`fn <T impl Bar>`). The runtime behavior is identical.

### Copyable

`Copyable` (`fn copy(const self) -> Self`) is met by any type that declares `copy`, and by every COPY type through its copy constructor. `x.copy()` on a COPY type with no `copy` of its own runs that constructor once; on a pointer it copies the pointer. An array is not copyable. In generic code over a type that depends on a parameter, write `copy(x)`. A `copy` member of another shape that an imported C++ class declares, such as `std::string::copy`, is C++'s own operation and does not stop this; `s.copy(...)` still calls it.

### Signature matching

A generic method requirement is matched by a method with the same number of generic parameters and the same bounds, whose signature is identical once its parameters are renamed: `fn <U> liz(self)` satisfies `fn <T> liz(self)`. A method that takes by value what the requirement passes `const` matches only if the type can be copied: a move-only class with `fn op ==(const self, o: Self)` against a requirement `fn op ==(const self, const o: Self)` is SC162E.

```kairo
interface Serialize {
    fn serialize(const self) -> string
    fn byte_size(const self) -> i32
}

interface Sink {
    fn <T impl Serialize> push(self, item: T)
}

class Buffer impl Sink {
    fn <U impl Serialize> push(self, item: U) { }   // ok: same shape, U renamed from T
}
```

---

## Generic Interfaces

Interfaces can declare type parameters:

```kairo
interface <T> Container {
    fn add(self, item: T)
    fn get(const self, index: i32) -> T
    fn size(const self) -> i32
}

class IntPair impl Container<i32> {
    var items: [i32; 2]
    var count: i32

    fn IntPair(self) { self.count = 0 }

    fn add(self, item: i32) {
        self.items[self.count] = item
        self.count += 1
    }

    fn get(const self, index: i32) -> i32 {
        return self.items[index]
    }

    fn size(const self) -> i32 {
        return self.count
    }
}
```

Type parameters on interfaces can have [constraints](../generics.md#type-parameter-constraints):

```kairo
interface Ord {
    fn op <(const self, other: Self) -> bool
}

class Base { }

interface <T impl Ord, U derives Base> Registry {
    fn lookup(const self, key: T) -> U
    fn store(self, key: T, value: U)
}
```

Generic defaults are not permitted on interface type parameters. (An [associated type](#associated-types) may have a default; that is a different thing, chosen by the conforming type rather than by the user of the interface.)

See [Requires Clauses](../requires.md) for the full constraint system.

---

## Associated Types


An interface can require a type member. A conforming type supplies it with a type alias:

```kairo
interface Graph {
    type Node
    type Edge
    fn edges(const self, n: Self::Node) -> [Self::Edge]
}

class RoadMap impl Graph {
    type Node = CityId
    type Edge = Road

    fn edges(const self, n: CityId) -> [Road] { ... }
}
```

A header (`class <E impl Item> Box`, `extend <E impl Item> X<E> impl Iterator`) is outside the body: its names are looked up from the scope around the declaration, so a body's own `type Item` never answers a bound or an impl list.

Inside the interface (and inside a conforming type's body), name it `Self::Node`; a bare `Node` resolves too, but warns, with a fix-it that inserts `Self::`. A generic body names it through its parameter: `T::Node`. Associated types can carry bounds, and can themselves be generic:

```kairo
interface Store {
    type <K impl Hash> Map
    fn <K impl Hash> index(const self) -> Self::Map<K>
}
```

A generic body names a generic associated type with its arguments: `T::Map<K>`. A conformer supplies it with a generic alias of the same arity (`type <K> Map = HashMap<K, Self>`); an alias with a different number of parameters does not supply it. An argument must meet the bounds of the parameter it fills (`T::Map<K>` needs `K impl Hash`).

A bound on an associated type is written with `impl`, and several are separated by commas. The type a conformer supplies must satisfy each of them:

```kairo
interface Catalog {
    type Item impl Display
    type Key impl Hash, Ord
    fn lookup(const self, k: Self::Key) -> Self::Item
}
```

A generic body uses a value of an associated type through the associated type's own bounds, exactly as it uses a value of a bounded parameter: with `type Item impl Display`, `x.show()` on `x: T::Item` is a call to `Display`'s `show`. The same holds for everything else named through it: a static requirement (`T::Item::make()`), an associated type one of its bounds declares (`T::Item::Inner`, at any depth), an operator (`a == b` needs an `op ==` requirement in one of its bounds) and a conversion or interpolation. A member none of its bounds declares is a compile error, and an associated type with no bound has no members. A bound may name `Self`, another associated type or the interface's own parameter (`type Item impl Has<Self::Key>`); it is read for the type the body named it through (`Has<T::Key>` for `T::Item`).

Associated types are declared only inside an interface. Outside one, a `type` declaration is an alias and needs `=`.

A [generic extension](../extends.md) can supply an associated type through its own parameter, and a requirement may name `Self::Item?`:

```kairo
interface It {
    type Item
    fn next(self) -> Self::Item?
}

extend <I impl It> D<I> impl It {
    type Item = I::Item
    fn next(self) -> I::Item? { return self.inner.next() }
}
```

### Defaults

An associated type may have a default:

```kairo
interface Indexed {
    type Index = usize
    fn at(const self, i: Self::Index) -> i32
}
```

The default applies only when a type conforms explicitly, with `impl` on its declaration or through `extend ... impl`, and doesn't declare the type itself. Structural conformance never uses defaults: a type that satisfies an interface implicitly must declare every associated type.

A default may refer to `Self` and to associated types declared before it in the same interface. Defaults resolve in declaration order; a forward reference, and therefore any cycle, is a compile error:

```kairo
interface WeightedGraph {
    type Node
    type Edge = (Self::Node, Self::Node)   // ok: Node is declared earlier
    // type Cost = Self::Weight             // compile error: Weight is declared later
    type Weight
}
```

A default must satisfy its own bounds. This is checked once, at the interface declaration, with `Self` abstract, not separately for each conforming type.

### Associated types and inheritance

A derived interface may give an inherited associated type a default if it has none. It may not change a default that is already given; otherwise which default applies would depend on the inheritance path. For the same reason, a type that declares two interfaces giving one inherited associated type different defaults takes neither: it must declare the type itself, or its conformance is a compile error.

The derived interface's line is the inherited associated type, not a new one: `Self::Node` inside it names the base's, and a type that conforms to the derived interface explicitly gets the default. Restating the inherited type without a default, giving it bounds of its own, or changing a default the base already gives is a compile error.

An associated type inherited from a generic interface is the one at the arguments the derived interface names: in `interface IntSource derives Source<i32>`, `S::Item` for `S impl IntSource` is `Source<i32>`'s `Item`.

### Name collisions between bounds

Associated types belong to their interface. If `Graph` and `Tree` both declare `Node`, then for the same `T`, `Graph`'s `Node` and `Tree`'s `Node` are different types. In a body bounded by both, `T::Node` is ambiguous and is a compile error; it must be written with a qualified form that names the interface. The qualified syntax is not fixed yet. It is needed only when the names collide.

---

Operator, constructor, static method, and `Self` requirements are covered in [Interface Requirements](requirements.md).

---

## Interface Inheritance

Interfaces can inherit from other interfaces with `derives`. A type that conforms to the derived interface must satisfy all inherited interfaces as well:

```kairo
interface Read {
    fn read(self, buffer: [byte], count: i32) -> i32
}

interface Seek {
    fn seek(self, position: i64)
    fn tell(const self) -> i64
}

interface Stream derives Read, Seek {
    fn close(self)
    fn flush(self)
}
```

A class that `impl Stream` must provide `read`, `seek`, `tell`, `close`, and `flush`:

```kairo
interface Read {
    fn read(self, buffer: [byte], count: i32) -> i32
}

interface Seek {
    fn seek(self, position: i64)
    fn tell(const self) -> i64
}

interface Stream derives Read, Seek {
    fn close(self)
    fn flush(self)
}

class FileStream impl Stream {
    var fd: i32
    var pos: i64

    fn FileStream(self, fd: i32) {
        self.fd = fd
        self.pos = 0
    }

    fn read(self, buffer: [byte], count: i32) -> i32 { return 0 }
    fn seek(self, position: i64) { self.pos = position }
    fn tell(const self) -> i64 { return self.pos }
    fn close(self) { self.fd = -1 }
    fn flush(self) { }
}
```

Interface inheritance is purely additive the derived interface's requirements are the union of its own methods and all inherited methods. There is no diamond problem because interfaces carry no implementation or state. Associated type defaults follow a rule that keeps it that way; see [Associated types and inheritance](#associated-types-and-inheritance).

Multiple inheritance is permitted:

```kairo
interface Serialize {
    fn serialize(const self) -> string
    fn byte_size(const self) -> i32
}

interface Print {
    fn print(const self) -> string
}

interface Log derives Serialize, Print {
    fn log_level(const self) -> i32
}
```

### Composing interfaces

A `derives` clause is an expression over interfaces. It combines their requirements as sets:

| Operator | The derived interface requires |
|---|---|
| `X + Y` | everything `X` or `Y` requires (union) |
| `X - Y` | what `X` requires, minus anything `Y` also requires (difference) |
| `X & Y` | only what both require (intersection) |

`derives A, B` is the same as `derives A + B`. Parentheses group, and `+` and `-` bind tighter than `&`: `A + B & C` is `(A + B) & C`. Writing `&` next to `+` or `-` without parentheses is a warning.

```kairo
interface Read { fn read(self) -> i32 }
interface Seek { fn seek(self, at: i64) }
interface Close { fn close(self) }

interface Cursor derives (Read + Seek + Close) - Close { }   // read and seek
interface Shared derives Read & Stream { }                            // read: in both
```

More requirements make an interface harder to satisfy, so `X + Y` is the stricter interface and `X & Y` the looser one. There is no `|`, no `^`, and no complement: a requirement set has nothing to take a complement against. A single member can't be removed by name; declare an interface with that member and subtract it.

Two requirements are the same requirement when they have the same name, the same receiver (none, `self` or `const self`), the same generic parameters with the same bounds, and the same parameter types. The return type is not part of that identity:

- In a union, the same requirement from two sides is one requirement. Two with the same name and different parameters are both kept, as overloads. The same requirement with two different return types is a compile error.
- `-` and `&` match requirements by that identity too; the same requirement with two different return types is SC167E, as `+` is.
- Generic bounds count: `fn <T> process(self, v: T)` and `fn <T impl Serialize> process(self, v: T)` are different requirements, so subtracting the second from an interface that has the first keeps it.

[Associated types](#associated-types) are matched by name:

- In a union, two `type Item`s are one associated type whose bounds are the bounds of both. If both give a default and the defaults differ, that's a compile error.
- `-` removes the associated type by name. If the result keeps a method whose signature names it (`Self::Item`), that's a compile error: nothing would supply the type.
- `&` keeps it when both sides declare it, with only the bounds both state.

A composed interface is an ordinary interface: a type conforms to it structurally, by having every requirement in the result, and a requirement that was subtracted is not required. If the result has no requirements, the interface is a compile error.

---

## Using Interfaces as Bounds

An interface is not a type: it cannot be the type of a variable, parameter, field or return value, an element or generic argument, or the operand of `sizeof` or `alignof` (SC332E). Use a generic parameter bounded by it. A pointer to a `virtual` interface is the exception ([Virtual Interfaces](#virtual-interfaces)).

The primary use of interfaces is constraining [generic type parameters](../generics.md) with `impl`:

```kairo
interface Serialize {
    fn serialize(const self) -> string
    fn byte_size(const self) -> i32
}

fn write_file(path: string, text: string) { }

fn <T impl Serialize> save(data: T, path: string) {
    var text = data.serialize()
    write_file(path, text)
}
```

`impl` checks structural conformance the type satisfies the interface's required method signatures. This is distinct from `derives`, which checks class inheritance. See [Requires Clauses](../requires.md) for the full constraint system.

```kairo
interface Serialize {
    fn serialize(const self) -> string
    fn byte_size(const self) -> i32
}

class Base { }

fn <T impl Serialize> save(data: T) -> i32 { return data.byte_size() }   // T has serialize() and byte_size()
fn <T derives Base> process(data: T) { }                                    // T is a subclass of Base
```

---

## Generic Bodies

Inside `fn <T impl Foo>`, a value of type `T` supports exactly what `Foo` (and every interface it derives) declares, plus destruction and move, which every type parameter has unless it opts out (see [Implicit capabilities](../generics.md#type-parameter-constraints)).

- `x.method()` resolves against `Foo`'s methods.
- A generic method requirement is called with explicit arguments, `x.liz<i32>()`, or with deduced ones.
- `T(args)` constructs a `T`; it requires a constructor requirement taking those arguments in some bound (see [Constructors in Interfaces](requirements.md#constructors-in-interfaces)).
- `var x: T` with no initializer requires a constructor requirement `fn Foo(self)` in some bound.
- An operator on `x` (`x == y`, `x + y`, `-x`, `x += y`, `x[i]`, and the `!=`, `<` or `+` derived from `op ==`, `op <=>` or `op +=`), `x as string` and `f"{x}"` resolve against the bounds' requirements (`fn op ==(const self, const o: Self) -> bool`, `fn op as(const self) -> string`, `fn repr(const self) -> string`) and call them through the bound. An operator on a `T derives Base` resolves against `Base`'s operators too (its own, its bases' and its extensions'), and calls the base's operator directly. With no requirement that grants it, each is a compile error in the generic (R051E for an unbounded `T`, R025E when no bound declares it), even if every type it is used with has the operator. A base operator whose parameter is the base by value (`fn op ==(self, o: Base)`) does not take a `T`, as it does not take a derived class's value.
- `T` is never nullable: `x?`, `x == null` and `unwrap!(x)` are errors (write the parameter as `T?`). `===` on a `T?` compares the values with the bounds' `op ==`.
- `match x` can bind `x` (`case var v`), guard it (`case var v where ...`) or ignore it (`case _`, `default`). A variant, literal, range, tuple or struct pattern is an error: no bound gives `T` variants or values to compare.
- `T::Name` names an [associated type](#associated-types). A value of it has nothing but what the associated type's own bounds declare. `T::Name()` / `T::Name{}` builds one only through a constructor requirement in one of those bounds (`type Node impl Default`); a field list (`T::Name{x: 1}`) never compiles, since no bound can promise fields.

Nothing else is available, and the body is checked once against its bounds, never per instantiation.

```kairo
interface Shape {
    fn area(const self) -> f64
}

fn <T impl Shape> describe(s: T) -> f64 {
    var a = s.area()     // ok: declared by Shape
    // s.perimeter()     // compile error: Shape declares no perimeter()
    // var t: T          // compile error: no bound requires a default constructor
    return a
}
```

> [!NOTE]
> The current compiler does not report `var x: T` without a constructor bound yet. See [Status](https://www.kairolang.org/docs/status/#not-diagnosed).

See [Generic Classes](../generics.md#type-parameter-constraints) for the implicit destroy and move capabilities and how instantiation reports them.

---

## Virtual Interfaces

An interface declared `virtual interface` can also be used for runtime dispatch. A pointer to it, `*Heap`, can point at a value of any conforming type; calls through the pointer go through a witness table built for each conforming type, so the caller doesn't need to know at compile time which type it holds:

> [!NOTE]
> Virtual interfaces are not compiled yet. See [Status](https://www.kairolang.org/docs/status/#not-compiled-yet).

Only a `virtual interface` has a pointer type: `*Shape` for a plain interface is an error (SC332E). Use a generic parameter bounded by it.

```kairo
virtual interface Heap {
    fn alloc(self, size: usize, align: usize) -> unsafe *u8
    fn free(self, ptr: unsafe *u8, size: usize)
}

class LibcHeap impl Heap {
    fn alloc(self, size: usize, align: usize) -> unsafe *u8 { return &null }
    fn free(self, ptr: unsafe *u8, size: usize) { }
}

fn release(heap: *Heap, ptr: unsafe *u8, size: usize) {
    heap->free(ptr, size)   // dispatched through LibcHeap's (or any conformer's) witness table
}
```

A virtual interface is still an ordinary interface when used as a bound: `fn <T impl Heap>` is checked at compile time and costs nothing. The witness table is paid for only where the interface is used for runtime dispatch.

---

## Declaration Scope

Interfaces must be declared at module scope. They cannot be nested inside classes, structs, enums, or other interfaces:

```kairo
interface Valid {
    fn check(const self) -> bool
}

class Outer {
    // interface Invalid { ... }   // compile error: interfaces cannot be nested
}
```

See [Modules](../../modules/README.md) for module organization.

---

## No Default Implementations

Interface methods have no bodies. Every method is a requirement that the conforming type must fulfill:

```kairo
interface Hash {
    fn hash(const self) -> u64
    // fn hash(const self) -> u64 { return 0 }   // compile error: no default implementations
}
```

This keeps interfaces as zero-cost contracts. There is no method resolution order, no inheritance of behavior, and no hidden dispatch when an interface is used as a bound. If you need shared implementation, use a base [class](../../types/classes/README.md) with `derives`.

---

## No Variables or Constants

Interfaces cannot declare variables, constants, static variables, or eval bindings:

```kairo
interface Invalid {
    // var x: i32             // compile error
    // const Y: i32 = 10      // compile error
    // static z: i32 = 0      // compile error
    fn valid_method(self)     // ok
}
```

---

## Interfaces From a Class (Planned)

Today an interface is always written by hand, even when it only restates the methods a class already has. Once the attribute system is complete, the standard library will provide a way to generate an interface from a given class, so a class's public surface can be turned into a bound without copying every signature.

## Summary

```kairo
// Basic interface
interface Draw {
    fn draw(const self) -> string
    fn width(const self) -> f64
}

interface Ord {
    fn op <(const self, other: Self) -> bool
}

// Generic interface with constraints
interface <T impl Ord> SortedContainer {
    fn insert(self, item: T)
    fn min(const self) -> T
    fn max(const self) -> T
}

// Interface with operators
interface Arithmetic {
    fn op +(self, other: Self) -> Self
    fn op -(self, other: Self) -> Self
    fn op ==(const self, const o: Self) -> bool
}

// Interface inheritance
interface Flush {
    fn flush(self)
}

interface BufferedWriter derives Flush {
    fn write(self, data: [byte])
    fn buffer_size(const self) -> i32
}

// Class conformance
class Renderer impl Draw {
    fn draw(const self) -> string { return "rendering" }
    fn width(const self) -> f64 { return 100.0 }
}

struct Point {
    var x: f64
    var y: f64
}

// Struct conformance via extend
extend Point impl Draw {
    fn draw(const self) -> string { return f"({self.x}, {self.y})" }
    fn width(const self) -> f64 { return 0.0 }
}

// Generic bound
fn <T impl Draw> total_width(items: [T;]) -> f64 {
    var total = 0.0
    for item in items {
        total += item.width()
    }
    return total
}
```

---

## See also

- [Interface Requirements](requirements.md)
- [Generics](../generics.md)
- [Requires Clauses](../requires.md)
- [Requires on Interfaces](../requires.md#requires-on-interfaces)
- [What where Cannot Do](../where.md#what-where-cannot-do)
- [Extends](../extends.md)
- [Classes](../../types/classes/README.md)
- [Classes: Inheritance](../../types/classes/inheritance.md)

A builtin type meets an operator requirement through its own operator when the shapes match (operands `Self`, the requirement's result with `Self` substituted): `i32` meets `fn op +(const self, o: Self) -> Self`, `fn op <(const self, o: Self) -> bool` and `fn op <=>(const self, o: Self) -> Ordering`, and `op +=` when it has `+`. A requirement the type does not have built in, such as `bool + bool`, is SC162E.

## Pages in this folder

- [Interface Requirements](requirements.md): Operator, constructor, static method, and Self return type requirements in Kairo interfaces.
