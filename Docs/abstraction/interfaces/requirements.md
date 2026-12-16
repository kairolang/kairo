# Interface Requirements

An interface body contains method signatures (including generic methods), static function signatures, operator signatures, constructor requirements, and [associated types](README.md#associated-types). This page covers the operator, constructor, static, `Self` and panicking requirements.

---

## Operators in Interfaces

Interfaces can require operator overloads:

```kairo
interface Eq {
    fn op ==(const self, const o: Self) -> bool
}

interface Convert {
    fn op as(self) -> string
}
```

`Self` in an interface signature refers to the conforming type. A class that `impl Eq` must provide `fn op ==(const self, const o: Self) -> bool` where `Self` resolves to that class.

See [Operators](../operator-overloading.md) for the full list of overloadable operators.

---

## Constructors in Interfaces

Interfaces can require constructor signatures:

```kairo
interface Default {
    fn Default(self)
}

interface <T> Clone {
    fn Clone(self, source: T)
}
```

A conforming type must have a constructor that matches the parameter list. The constructor name in the implementation uses the type's own name, not the interface name:

```kairo
interface Default {
    fn Default(self)
}

class Config impl Default {
    var timeout: i32

    fn Config(self) {           // satisfies Default's constructor requirement
        self.timeout = 30
    }
}
```

Only the conforming type's own constructors count; a base class's constructors do not. A type that declares no constructor at all has the implicit one (when every field can be built from nothing; see [Default Initialization](../../basics/variables.md#default-initialization)), so it satisfies a requirement with no parameters (`fn Default(self)`) and nothing else. Built-in types such as `i32` and `bool` satisfy no constructor requirement, because `i32()` is not a call in Kairo; use `x as i32` to convert.

A generic constructor's `impl` bound is checked at the construction call, as a generic function's is at its call: an argument that does not conform is SC162E at the call.

```kairo
interface Bytes {
    fn size(const self) -> usize
}

class Holder {
    pub var n: i32 = 0
    pub fn <S impl Bytes> Holder(self, const s: S) {
        self.n = s.size() as i32
    }
}

var h = Holder(3)    // error SC162E: 'i32' does not conform to 'Bytes'
```

Inside a generic body, `T(args)` constructs a `T` when one of `T`'s bounds has a constructor requirement taking that many arguments:

```kairo
fn <T impl Default> fresh() -> T {
    return T()
}
```

The arguments are checked against the requirement's parameters as at any call, with `Self` as `T`: one that no requirement takes is SC063E.

```kairo
interface Sized {
    fn Sized(self, n: i32)
}

class Hold impl Sized {
    var n: i32
    fn Hold(self, n: i32) { self.n = n }
}

fn <T impl Sized> make() -> T {
    return T(5)                  // the requirement takes one i32
}

fn main() -> i32 {
    var h = make<Hold>()
    return h.n
}
```

With that bound, `T(1, 2)` in the same body is SC063E: no requirement takes two arguments.

`T{}` with empty braces is the same construction as `T()`. A field list never compiles, since no bound promises fields: `T { n: 1 }` is SC088E.

```kairo
interface Blank {
    fn Blank(self)
}

class Plain impl Blank {
    var n: i32 = 3
    fn Plain(self) { }
}

fn <T impl Blank> fresh() -> T {
    return T{}                   // the same as T()
}

fn main() -> i32 {
    var p = fresh<Plain>()
    return p.n
}
```

### Lifecycle attributes on constructor requirements

Constructor requirements can carry `@copy` or `@move` attributes to require a specific lifecycle category. This is how you express "T must be copyable" or "T must be movable" as an interface bound:

```kairo
interface Copy {
    @copy
    fn Copy(self, const other: Self)
}

interface Move {
    @move
    fn Move(self, other: Self)
}

fn <T impl Copy> store(item: T) -> T { return item }
fn <T impl Move> consume(item: T)     { }
```

A `@copy` requirement is satisfied only by COPY types. A `@move` requirement is satisfied by COPY and MOVE types; a copy is a valid move. NON_TRANSFER types satisfy neither.

Keep lifecycle requirements separate from a default constructor requirement. Putting `fn Copy(self)` in `Copy` would make "copyable" also mean "default-constructible", and the bound would reject every copyable type without a default constructor. Require default construction separately, with `Default` above, where a body needs it.

The standard library will provide canonical lifecycle interfaces; these are just examples. See [Lifecycle Categories](../../types/classes/lifecycle.md#lifecycle-categories) for the underlying model.

---

## Static Methods in Interfaces

Interfaces can require static methods:

```kairo
interface Parse {
    static fn from_string(input: string) -> Self
    static fn from_bytes(data: [byte]) -> Self
}

class Timestamp impl Parse {
    var epoch: i64

    fn Timestamp(self, epoch: i64) {
        self.epoch = epoch
    }

    static fn from_string(input: string) -> Timestamp {
        // parsing logic
        return Timestamp(0)
    }

    static fn from_bytes(data: [byte]) -> Timestamp {
        // parsing logic
        return Timestamp(0)
    }
}
```

---

## Return Types with `Self`

Interface methods can use `Self` as a return type. `Self` resolves to the conforming type a class that `impl Chain` and returns `Self` returns its own type:

```kairo
interface Chain {
    fn then(self, next: Self) -> Self
}

class Pipeline impl Chain {
    fn then(self, next: Self) -> Self {
        // Self resolves to Pipeline
        return self
    }
}
```

Kairo has no user-visible reference types [Tether](../../memory/tether/README.md) infers reference semantics where needed. In practice this means `Self` returns enable fluent chaining without `->` or explicit dereferencing:

```kairo
interface Chain {
    fn then(self, next: Self) -> Self
}

class Pipeline impl Chain {
    var steps: i32

    fn Pipeline(self) { self.steps = 0 }

    fn then(self, next: Self) -> Self {
        self.steps += 1
        return self
    }

    fn run(self) -> i32 { return self.steps }
}

fn main() -> i32 {
    var other = Pipeline()
    var another = Pipeline()
    return Pipeline().then(other).then(another).run()
}
```

To return a [pointer](../../memory/pointers.md) to the conforming type, use `*Self`:

```kairo
interface Duplicate {
    fn clone(self) -> *Self
}
```

---

## Panicking Requirements

A requirement that may [panic](../../errors/panic.md) must declare its panic set, `panic(E1, E2)`. A bare `panic` on a requirement is an error: a requirement has no body to infer a set from, and the set is the contract every conformer is held to.

```kairo
struct ReadError {
    var path: string
    fn op panic (const self) -> string { return f"cannot read {self.path}" }
}

interface Source {
    fn read(self, path: string) panic(ReadError) -> string
}

class Disk impl Source {
    fn read(self, path: string) panic -> string {     // set inferred: ReadError
        if !exists(path) { panic ReadError { path: path } }
        return load(path)
    }
}

class Memory impl Source {
    fn read(self, path: string) -> string { return "" }   // ok: no panic at all
}
```

A conforming method may infer its set, but the set must be a subset of the requirement's. Panicking with a type outside it is an error at the conformer.

A generic interface's requirement may name the interface's own type parameters in its set. A conformer is held to it at the arguments it conforms to, and a [generic body](../../errors/panic.md#generic-functions) calling it through a bound panics with it at the bound's arguments:

```kairo
interface <E> Source {
    fn read(self) panic(E) -> i32
}

class File impl Source<IOError> {
    fn read(self) panic(IOError) -> i32 { ... }        // ok: E = IOError
}

fn <T impl Source<IOError>> twice(src: T) panic -> i32 {   // panics with IOError
    return src.read() + src.read()
}
```

A requirement may panic and return `Self`, static or not. A conformer's result is the requirement's with `Self` replaced by the conformer. A panic set that names `Self`, and a result that names `Self` in a generic interface, are [SC116E](../../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported).

```kairo
struct BadInput {
    var at: i32
}

interface Parse {
    static fn parse(const text: string) panic(BadInput) -> Self
}

class Digit impl Parse {
    var v: i32
    fn Digit(self, v: i32) { self.v = v }

    static fn parse(const text: string) panic(BadInput) -> Digit {
        if text.size() != 1 || text[0] < '0' || text[0] > '9' {
            panic BadInput { at: 0 }
        }
        var c = text[0] as i32
        return Digit(c - 48)
    }
}

fn <T impl Parse> read(const text: string) panic(BadInput) -> T {
    return T::parse(text)
}

fn main() -> i32 {
    var d = try read<Digit>("7") catch e: BadInput => Digit(-1)   // 7
    return d.v
}
```

---

## See also

- [Interfaces](README.md)
- [Operator Overloading](../operator-overloading.md)
- [Classes: Lifecycle](../../types/classes/lifecycle.md)
- [Generics](../generics.md)
- [Tether](../../memory/tether/README.md)
