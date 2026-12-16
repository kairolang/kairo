# Inheritance and Virtual Dispatch

Classes inherit from other classes using `derives`, and opt into dynamic dispatch with `virtual`.

A method with type parameters of its own cannot be `virtual` or `override` (SC375E).

## Inheritance

Classes inherit from other classes using `derives`:

```kairo
class Animal {
    var name: string

    fn Animal(self, name: string) {
        self.name = name
    }

    fn speak(self) {
        std::io::println(f"{self.name} makes a sound")
    }
}

class Dog derives Animal {
    var breed: string

    fn Dog(self, name: string, breed: string) {
        Animal::Animal(self, name)   // call base constructor
        self.breed = breed
    }

    fn speak(self) {
        std::io::println(f"{self.name} barks")
    }
}
```

What follows `derives` on a class is a class that is not `final`: a Kairo class, or a class or struct from an imported C++ header. A primitive, an enum, a union, a struct or an interface there is a compile error (SC353E); a class conforms to an interface with `impl`.

A nested type of a base is a member of the derived class: `Derived::Inner` names `Base::Inner` as a type and in an expression, subject to the edge's visibility. Inside the derived class the bare name `Inner` is not in scope: write `Base::Inner`, `Derived::Inner` or `Self::Inner`. The bare name is R021E (`'Inner' is not a member of 'D'; 'B::Inner' is`), with a fix-it that inserts the qualifier.

```kairo
class B {
    pub class Inner { pub var v: i32 = 0 }
}

class D derives B {
    pub var i: Inner = Inner()                // error R021E
    pub var j: B::Inner = B::Inner()          // ok
    pub var k: Self::Inner = Self::Inner()    // ok
}
```

A base initializer is a statement of its own among the **first** statements of the constructor, before anything else runs: it builds the base part of `self` before any field. Its first argument is `self`; the other arguments may not use `self` (the object does not exist yet). Each base is initialized at most once, and only a direct base, or a [virtual base](#diamond-and-virtual-inheritance), can be. Calling a constructor by name anywhere else is an error: to build a value, call the type (`Animal("Rex")`).

A base with no default constructor (its constructors all take arguments, or its default constructor is `= delete`) must be initialized by every constructor of a class that derives from it, so such a derived class has to declare a constructor. A base whose only trouble is a field that may stay unset (a `bool`, a mask or a safe pointer `*T`) is not such a base for a class that declares no constructor: the class takes the field as its own and follows it to its first read, as [Fields left unset](../../basics/variables.md#fields-left-unset) describes. A class that declares a constructor must still build such a base. Declaring only a transfer constructor (`@copy` / `@move`), even a deleted one, removes the implicit default constructor; declare `fn X(self) = default` to keep it.

A derived class's own `@copy` or `@move` constructor initializes its base with the base's transfer constructor: `Base::Base(self, other)` transfers the base part of `other`.

### Inheritance visibility

By default, inheritance is public. Append `pub`, `prot`, or `priv` after `derives` to control how base members are exposed in the derived class:

```kairo
class Derived derives pub Base { ... }    // base members keep their visibility
class Derived derives prot Base { ... }   // all base members become protected
class Derived derives priv Base { ... }   // all base members become private
```

The narrowing applies to members reached through `Derived`. This includes members named through the class: `Derived::make()`, `Derived::LIMIT` and a nested `Derived::Inner` are narrowed exactly as `d.x` is. The conversion from `*Derived` to `*Base` stays available everywhere, and through a `*Base` the members have their own visibility again.

### Multiple inheritance

```kairo
class Serialize {
    fn serialize(self) -> [byte] { ... }
}

class Print {
    fn print(self) { ... }
}

class Document derives Serialize, Print {
    // inherits both serialize() and print()
}

class Widget derives pub Draw, prot EventHandler { ... }
```

### Calling base class methods

There is no `super` keyword. Call base methods explicitly using the qualified name:

```kairo
class Derived derives Base {
    fn method(self) {
        Base::method(self)
    }
}
```

The qualified call is not virtual: `Base::method(self)` runs `Base`'s version even when `method` is `virtual` and overridden further down. A derived method with the same parameters (and the same `const self` or plain `self`) overrides or hides the base's. An override keeps the base method's parameter passing: `const x: T` is passed by reference and `x: T` by value, and an `override` that writes one where the base writes the other overrides nothing (SC150E, with a note at the base method). So, so `d.method()` on a derived value calls the derived one; a base overload with different parameters stays callable on the derived value (Kairo merges the overload sets, as C++ does with a `using` declaration). A C++ class keeps C++'s lookup: a name it declares hides the base's unless its definition says `using Base::name;`.unless its definition says `using Base::name;`. `*T` and `unsafe *T` are the same parameter for overriding; `*T?` is not.

A field or nested type the derived class declares hides a base member of the same name, whatever its type. The two fields are separate storage: `d.n` reaches the derived field, and an access through a `*Base` reaches the base's.

```kairo
class Base { pub var n: i32 }
class Wide derives Base { pub var n: f64 }   // hides Base::n

var w = Wide()
w.n = 2.5                // Wide::n
var b: *Base = &w
b->n = 1                 // Base::n, a different field
```

A derived method meant to replace a hook its generic base calls through `self.dyn()` (the [mixin pattern](../../abstraction/generics.md#mixins-a-base-that-calls-its-derived-class)) must take the hook's exact parameters. One with the same name and number of parameters but a different parameter type (`*Node?` for `unsafe *Node`) is a second overload, and the base's `self.dyn()->hook(n)` keeps calling the base's own `hook`. The compiler warns (SC278W), with notes at the base's hook and at the call, and a fix-it when only the pointer's safety, nullability or `const` differs. `*T` and `unsafe *T` count as the same parameter here (both are plain pointers to `T`), so that pair does replace the hook. To keep a deliberate second overload, put `@no_warn(SC278W)` on it.

A method with a base `virtual` method's name and number of parameters, written without `override`, whose parameter types differ from the virtual's only in pointer nullability or `const` (`*Ctx?` or `*const Ctx` for `*Ctx`), is a second overload: a call through a pointer to the base still runs the base's method. The compiler warns (SC278W), with a note at the virtual and a fix-it to its parameter types. Write `override` to have the compiler check the match (SC150E); keep a deliberate overload with `@no_warn(SC278W)`. A virtual of an imported C++ class is not compared.

### Protected members from another file

A subclass declared in a different file than its base reaches a `prot` instance member only through an object of its own type or a type deriving from it, and calls a `prot` constructor only as its base initializer:

```kairo
class Counter derives Base {
    fn Counter(self) { Base::Base(self, 2) }       // ok: base initializer
    fn own(self) -> i32 { return self.hits }        // ok
    fn other(self, c: *Counter) -> i32 { return c->hits }   // ok
    fn via_base(self, b: *Base) -> i32 { return b->hits }   // error: through a Base
    fn standalone(self) { var b = Base(5) }        // error: a separate Base
}
```

Code in the base's own file has no such restriction.

### Destructors and inheritance

A class with a non-trivial destructor (its own `op finally` with a body, or any field or base that has one) may only derive from a **polymorphic** class (one with any `virtual` method, or a `derives virtual` base) if that class's destructor is `virtual`. Otherwise deleting the derived object through a `*Base` runs only the base's destructor and leaks the rest. This is a compile error at the derived class.

```kairo
class Base { virtual fn name(self) -> string { return "base" } fn op finally(self) { } }
class Derived derives Base {          // error: 'Base' has no virtual destructor
    fn op finally(self) { }
}
```

A base with no virtual methods is exempt: it is not used through a base pointer for dispatch, so a mixin or plain data base needs no vtable just for its destructor. Destroying through it is still checked: `@destroy p` with `p: *Counted` is an error (SC056E) when a class with destructor work derives from `Counted`, since only `Counted`'s destructor would run. Destroy through the derived type instead.

```kairo
class Counted { var refs: i32 = 0 }   // not polymorphic
class Node derives Counted {          // ok
    fn op finally(self) { }
}
```

```kairo
class Base { virtual fn op finally(self) { } }
class Derived derives Base {          // ok
    override fn op finally(self) { }
}
```

A destructor is virtual when declared `virtual` or `override`, or when any base's is. As with any other method, virtualness is inherited. A derived class with a trivial destructor is exempt.

### Diamond and virtual inheritance

If `B` and `C` both derive from `A`, and `D` derives from both `B` and `C`, then `D` contains two copies of `A`'s subobject. Disambiguate with qualified names:

```kairo
class A {
    fn method(self) { std::io::println("A") }
}

class B derives A { fn method(self) { std::io::println("B") } }
class C derives A { fn method(self) { std::io::println("C") } }

class D derives B, C {
    fn method(self) {
        B::method(self)
        C::method(self)
    }
}
```

To share a single `A` subobject, use `derives virtual`. The most-derived class is responsible for initializing the virtual base directly; intermediate classes' calls to the virtual base constructor are ignored:

```kairo
class A {
    var value: i32
    fn A(self, v: i32) { self.value = v }
}

class B derives virtual A {
    fn B(self, v: i32) { A::A(self, v) }
}

class C derives virtual A {
    fn C(self, v: i32) { A::A(self, v) }
}

class D derives B, C {
    fn D(self, v: i32) {
        A::A(self, v)    // D initializes the virtual base
        B::B(self, v)
        C::C(self, v)
    }
}
```

### Lifecycle category matching

A derived class's [lifecycle category](lifecycle.md#lifecycle-categories) must be compatible with its base's:

| Base category | Allowed derived categories |
|---|---|
| COPY | COPY, NON_TRANSFER |
| MOVE | MOVE, NON_TRANSFER |
| NON_TRANSFER | NON_TRANSFER |

A copyable base with a move-only derived class is a compile error slicing a derived instance through a base pointer would otherwise silently copy the base subobject of a class that promised never to be copied.

See [Casting](../../conversions/README.md) for upcasting and downcasting.

---

## Virtual Dispatch

By default, methods are statically dispatched. To enable dynamic dispatch via a vtable, mark the method `virtual` in the base class:

```kairo
class Shape {
    virtual fn area(const self) -> f64 {
        return 0.0
    }
}

class Circle derives Shape {
    var radius: f64

    fn Circle(self, radius: f64) {
        self.radius = radius
    }

    override fn area(const self) -> f64 {
        return 3.14159 * self.radius * self.radius
    }
}

var circle = Circle(5.0)
var shape: *Shape = &circle
shape->area()   // 78.539... dynamic dispatch
```

`virtual` creates a vtable slot. `override` in the derived class replaces the entry in that slot. `virtual` and `override` apply only to a method declared in a class body; on any other function they are an error, and the fix-it removes the keyword. A class only has a vtable pointer (8 bytes at offset 0) if it declares or inherits at least one `virtual` method. Non-polymorphic classes have no vtable overhead.

Above `-O0` (and not at `-Os` / `-Oz`), a virtual call whose possible targets in the same module are two to four small methods compiles to a compare of the object's vtable pointer (or of the loaded slot) against each one, with the matching body inlined; any other object, a C++ subclass or a class from another module included, takes the ordinary indirect call. Calls through a class whose overrides live in other modules stay indirect.

A `virtual` method that may [panic](../../errors/panic.md) must declare its panic set (`virtual fn load(self) panic(IOError) -> Data`), since it is the contract for every override. An `override` may leave its own set inferred, but that set must be a subset of the base method's. See [Declared Panic Sets](../../errors/panic.md#declared-panic-sets).

An override returns the virtual method's type, or a pointer to a class derived from the one the virtual returns a pointer to, with no more `const` (a covariant return). A nullable pointer is not covariant; any other mismatch is SC297E.

### Abstract classes (pure virtual)

A `virtual` method declared with no body is pure virtual: it must be overridden by any non-abstract derived class:

```kairo
class Shape {
    virtual fn area(const self) -> f64
    virtual fn perimeter(const self) -> f64
}

class Circle derives Shape {
    var radius: f64

    fn Circle(self, radius: f64) { self.radius = radius }

    override fn area(const self) -> f64 {
        return 3.14159 * self.radius * self.radius
    }

    override fn perimeter(const self) -> f64 {
        return 2.0 * 3.14159 * self.radius
    }
}

// var s = Shape()   // compile error: Shape has pure virtual methods
var c = Circle(5.0)  // ok: all pure virtuals overridden
```

A class with a pure virtual method is abstract, and so is a derived class that leaves any of its bases' pure methods unoverridden. Creating an object of an abstract class (`Shape()`, `Shape{ }`) is a compile error that points at the method keeping it abstract; a pointer to one (`*Shape`) is fine. In C++ a pure virtual method is `virtual R f() = 0`, so a C++ class can derive a Kairo abstract class and a Kairo class can derive a C++ one. Taking or returning one by value, or holding one in a field, is also an error (SC249E); take a pointer, or a `const` or `@inout` parameter.

Kairo methods are `noexcept` in C++ (see [Exceptions](../../interop/exceptions.md#c-exceptions-through-kairo-frames)), so a C++ class overriding a Kairo `virtual fn` must declare its override `noexcept` as well, unless the Kairo method is `@unwind`:

```cpp
struct Rect : shape::Shape {                       // Shape: a Kairo abstract class
    double area() const noexcept override { return w * h; }
};
```

Only a `virtual` method without a body is pure; a method that is not `virtual` and has no body is a declaration. After `=`, a function takes only an expression, `default` or `delete`: the old spelling `fn area(const self) -> f64 = virtual` is an error whose fix-it rewrites it to `virtual fn area(const self) -> f64`.

### Final

`final` prevents further overriding of a method or derivation from a class:

```kairo
final class Singleton { /* ... */ }

// class Derived derives Singleton { }   // compile error

class Base {
    virtual fn process(self) { ... }
}

class Middle derives Base {
    final override fn process(self) { ... }   // overrides, then locks
}

class Bottom derives Middle {
    // override fn process(self) { ... }   // compile error: final in Middle
}
```

---

## Deriving a type parameter

A generic class may derive one of its own type parameters. Each use then picks the base:

```kairo
class <A derives Base> Hooked derives A {
    override fn begin(self) -> bool {
        if !A::begin(self) { return false }     // the argument's begin
        self.count += 1
        return true
    }
    pub var count: i32 = 0
}

var h = Hooked<Concrete>()      // Hooked<Concrete> derives Concrete
```

The body is checked once, against the bound: it may use the members of `Base`, override its `virtual` methods, and call the base's version as `A::m(self)` (the argument's, an override included) or `Base::m(self)` (`Base`'s own). Each instance derives its argument, has the argument's members, and converts to a pointer to the argument and to `Base`. The base may be an imported C++ class.

The parameter must be the class's own type parameter with exactly one `derives` bound naming a class. The base is built by its default constructor: a base initializer cannot be written, and the class cannot write its own `@copy` or `@move` constructor. Not supported yet: a `virtual` edge, more than one parameter base, a parameter pack. These forms are [SC351E](../../errors/diagnostics.md#sc351e-a-class-derives-its-own-type-parameter-in-a-form-that-is-not-supported).

An argument must be a class that can be derived from: not `final`, with a default constructor, and not declaring a field, or a method with the same parameters, in place of a non-virtual member of `Base`. If the argument has a virtual destructor, `Base` must have one. An argument that breaks one of these is [SC352E](../../errors/diagnostics.md#sc352e-this-type-cannot-be-the-base-a-generic-class-derives-through-its-type-parameter).

---

## See also

- [Classes](README.md)
- [Memory Layout and Allocation](README.md#memory-layout-and-allocation)
- [Class Lifecycle](lifecycle.md)
- [Forward Declarations and Out-of-Line Definitions](out-of-line.md)
- [Interfaces](../../abstraction/interfaces/README.md)
- [Casting](../../conversions/README.md)
