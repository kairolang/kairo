# Member lookup

Member lookup answers which declarations named `n` are reachable from a type: the type's own members, the extensions that target it, and its bases. It gives a candidate set and nothing more. Overload selection and hiding are specified in [ExprTyping.md](ExprTyping.md#overload-resolution), access in [SemanticChecks.md](SemanticChecks.md), and the binding of a chain step to the result in [TypeResolution.md](TypeResolution.md#chain-binding). What a C++ caller sees of an extension member is specified in [Interop.md](Interop.md).

## Member lookup

### The order of the lookup

The candidates are collected in this order, each declaration once:

1. The members that the record itself declares. The members of an anonymous union field of a Kairo record are not found by name; those of an anonymous struct or union in an imported C++ record are.
2. The extensions of this declaration and of the primary it is an instance of, so `extend <T> Vec<T>` contributes to `Vec<i32>` whether that instance is implicit or a specialization the user wrote. An implicit instance has the names of the primary, or of the partial specialization selected for it ([Generics.md](Generics.md#partial-selection)).
3. The bases, in the order they are declared, each with its own bases before the next. Every base is visited once, virtual or not.

A type that is not a record, such as `i32`, `[u8]` or `*T`, has only its extensions.

Inside a closure that captures a binding by pointer (`|*x|`, `|const *x|`, or `|*|` for every name but `self`), the name is a `*T`: a `.` step on it is R027E, and `->` binds on the pointer.

### Merge, not hide

A derived member named `foo` does not hide the `foo` overloads of a base: the lookup unites every matching set. Overload resolution then removes from the merged set a base method that a derived method with the same parameters, the same parameter modes and the same `self` constness overrides or hides (a generic method is never hidden), so a call of an overridden method on a derived object binds the derived class's method and is not an ambiguity (SC064E).

- A field or a nested type that the class declares hides a base's member of the same name, unless an extension of the class adds a function of that name. Only overload sets merge.
- An imported class hides as C++ does: a name that the class itself declares ends the lookup there, unless the header merges the base's name back with a using-declaration. Operators hide in the same way; a using-declaration of any operator in the class keeps all of its operators merged.

### Interfaces

The names of an interface are answered from its composed requirement list ([Interfaces.md](Interfaces.md#interface-algebra)) and never from a walk of its `derives` clause, which would answer `X - Y` with the members of `Y`. The interfaces that the `impl` clause of a record names are not searched: an interface has no default bodies, so each requirement is met by a member that the lookup already finds. A bounded receiver reaches requirements through its bounds ([Interfaces.md](Interfaces.md#associated-types)).

## Inheritance

Derived-to-base is decided on canonical types and is what every implicit upcast, `as` and the downcast hint use. The bases of an instance are the declared bases of its body with its arguments substituted ([Generics.md](Generics.md#instantiation-model)).

`derives virtual A` makes `A` a virtual base.

