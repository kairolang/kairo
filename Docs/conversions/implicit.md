# Implicit Conversions

Some conversions need no `as`. Explicit conversions are covered in [Casting](README.md).

## Widening

[Integer and float widening](conversion-lattice.md#2-the-rule-set) is implicit; no `as` required:

```kairo
var a: i32 = 42
var b: i64 = a       // implicit
```

`as` is permitted but redundant for widening conversions.

## Upcasting (derived to base)

[Derived-to-base pointer conversion](../types/classes/inheritance.md#inheritance) is implicit; no `as` required:

```kairo
class Animal { ... }
class Dog derives Animal { ... }

var dog = Dog("Rex", "Labrador")
var animal: *Animal = &dog   // implicit upcast
```

Inside a generic body, a pointer to a type parameter bounded `T derives Base` upcasts to `*Base` the same way: the bound proves every argument derives `Base`.

## See also

- [Casting](README.md)
- [Conversion Lattice](conversion-lattice.md)
- [Type System](../types/type-system/README.md#implicit-conversions)
- [Primitives](../basics/primitives/README.md)
- [Pointers](../memory/pointers.md)
- [Classes: Inheritance](../types/classes/inheritance.md)
- [Implicit `op as`](../abstraction/operator-overloading.md#implicit-op-as)
