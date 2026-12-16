# Forward Declarations and Out-of-Line Definitions

A class (and likewise a [struct](../structures.md#forward-declarations) or [union](../unions.md#forward-declarations)) can be forward-declared without a body sufficient for `*Class` uses, not for `sizeof`, member access or holding it by value. The forward declaration must use the same keyword as the definition:

```kairo
class Parser

class Lexer {
    var parser: unsafe *Parser   // ok: pointer to incomplete type
}

class Parser {
    var lexer: Lexer
    // full definition
}
```

Member methods can also be declared inside the class body without a body and defined out-of-line using the `Class::method` qualified-name syntax:

```kairo
struct ParseError {
    var message: string
    var pos: usize
    fn op panic (const self) -> string { return f"{self.message} at token {self.pos}" }
}

class Parser {
    var tokens: [Token]
    var pos: usize

    pub fn Parser(self, tokens: [Token])
    pub fn advance(self) -> Token
    pub fn peek(const self) -> Token
    priv fn error(self, msg: string) panic
}

fn Parser::Parser(self, tokens: [Token]) {
    self.tokens = tokens
    self.pos = 0
}

fn Parser::advance(self) -> Token {
    var t = self.tokens[self.pos]
    self.pos += 1
    return t
}

fn Parser::peek(const self) -> Token = self.tokens[self.pos]

fn Parser::error(self, msg: string) panic {
    panic ParseError { message: msg, pos: self.pos }
}
```

This pattern keeps the class body small and readable as an API surface, with implementation details defined separately.

## Rules

- The qualified definition's signature must exactly match the in-class declaration: parameter types, return type, and all function modifiers (`const`, `unsafe`, `panic`, `eval`, `async`, `inline`, `final`, `virtual`, `override`, `static`).
- **Visibility is omitted** from the out-of-line definition it is taken from the in-class declaration. Writing `pub fn Parser::advance` is a compile error (R071E); the fix-it removes the keyword.
- **Default arguments** must appear on the in-class declaration, not the out-of-line definition.
- Parameter names may differ between declaration and definition; the definition's names are used in the body.

A member of a C++ class, or a function in a C++ namespace, that an imported header declares can be defined in Kairo the same way (`fn Widget::get(self) -> i32 { ... }`, `fn ns::Widget::get(self) -> i32 { ... }`, `static fn Widget::make() -> ...`, `fn ns::f(...)`). The definition is the C++ declaration's: C++ code that calls it runs the Kairo body. Constructors, destructors, function templates and members of class templates can't be defined this way yet ([SC116E](../../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported)); write their definitions in C++.

## Generic classes

For [generic classes](README.md#generic-classes), the type parameters are re-declared on the out-of-line definition and the class name carries its generic arguments:

```kairo
class <T> Vec {
    var data: unsafe *T
    var len: usize
    var cap: usize

    pub fn push(self, value: T)
    pub fn get(const self, i: usize) -> T
}

fn <T> Vec<T>::push(self, value: T) {
    if self.len == self.cap { self.grow() }
    self.data[self.len] = value
    self.len += 1
}

fn <T> Vec<T>::get(const self, i: usize) -> T = self.data[i]
```

The qualifier names every type parameter of the class, in the class's order and with the class's names, and the same names are declared after `fn`. A method with type parameters of its own lists them after the class's: `fn <T, U> Vec<T>::first_as(const self, u: U) -> U`. Leaving out the `<T>` after `fn`, naming a different number of parameters, or naming them differently is a compile error.

## Operators, constructors, destructors

[Operator overloads](../../abstraction/operator-overloading.md), constructors, and destructors follow the same pattern:

```kairo
class Vec2 {
    var x: f64
    var y: f64

    pub fn Vec2(self, x: f64, y: f64)
    pub fn op finally(self)
    pub fn op +(self, other: Vec2) -> Vec2
}

fn Vec2::Vec2(self, x: f64, y: f64) {
    self.x = x
    self.y = y
}

fn Vec2::op finally(self) { /* ... */ }

fn Vec2::op +(self, other: Vec2) -> Vec2 = Vec2(self.x + other.x, self.y + other.y)
```

## Nested types

For methods on a nested type, chain the qualifiers:

```kairo
fn Outer::Inner::method(self) { /* ... */ }
```

---

## See also

- [Classes](README.md)
- [Class Lifecycle](lifecycle.md)
- [Inheritance and Virtual Dispatch](inheritance.md)
- [Generics](../../abstraction/generics.md)
- [Functions](../../expressions/functions/README.md)
- [Operator Overloading](../../abstraction/operator-overloading.md)
