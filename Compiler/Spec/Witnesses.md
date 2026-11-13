# Witnesses

A generic body that calls through an interface bound reaches the conformer's implementation through a witness. A witness holds, for one interface and one conforming type, the declarations that meet the interface's requirements. This document specifies which calls go through a witness and the rules a witness follows. What a C++ host sees of a witness is specified in [Interop.md](Interop.md).

Sema's side is specified elsewhere: the conformance table and its rows in [Interfaces.md](Interfaces.md#conformance), interface composition in [Interfaces.md](Interfaces.md#interface-algebra), associated types in [Interfaces.md](Interfaces.md#associated-types), and generic instances in [Generics.md](Generics.md).

A witness is needed because conformance is structural and may be supplied by an extension member, which is not a member of the conforming type ([MemberLookup.md](MemberLookup.md#extensions)). A generic body exists once for all its instances, so a call in it cannot name one type's implementation. The witness is selected by the conforming type, so each instance calls its own type's implementation.

```
pub interface Scalable { fn scale(const self, factor: i32) -> i32 }
pub struct Metric { pub var base: i32 }
extend Metric { pub fn scale(const self, factor: i32) -> i32 = self.base * factor }
pub fn <T impl Scalable> twice(a: T) -> i32 = a.scale(2)
```

In `twice`, the call `a.scale(2)` goes through the witness of `Scalable` for `T`. For `Metric` that witness names the extension member.

## Rules

- A witness belongs to the bound. A call bound to the `read` requirement of `Read` through `T impl Stream` goes through the witness of `Stream`, and the one row of `Stream` for a conformer covers the whole requirement list of `Stream`.
- Each call is bound to one requirement and goes through the bound whose list contains it. When several bounds contain it, the first is used. In the taken branch of an `eval if T impl I`, the witness is that of `I`.
- A generic interface has one witness per conformer and list of interface arguments, so `impl Container<i32>` and `impl Container<string>` on one type are two witnesses. This is why an interface bound names every interface argument ([Pipeline.md](Pipeline.md#invariants), invariant 19).
- Interfaces have no default methods, so a witness holds no default body.
- A const-qualified conformer meets the row of the unqualified type.
- A conformer that meets a requirement structurally keeps its own result type. Where that differs from the result of a panicking requirement (a smaller panic set, or no panic), the witness converts it ([Panic.md](Panic.md)).
- Constructors never go through the witness. An extension cannot add a constructor, so an ordinary constructor requirement is met by a constructor of the type itself, and a record with no declared constructor meets a zero-parameter one. A `@copy` or `@move` lifecycle requirement is met by the type's lifecycle category. A primitive meets every lifecycle requirement and no ordinary constructor requirement: the name of a primitive type is not callable (SC037E).

A requirement is its own witness in these cases:

- an operator requirement that a builtin type or a pointer provides natively, with the requirement's shape ([Interfaces.md](Interfaces.md#builtin-operators-as-witnesses));
- `op ==(const self, other: Self) -> bool` on an imported C++ record with no matching member;
- the `hash` requirement of the Hash lang item, on a pointer, which hashes the address, and on an imported C++ type with no `hash` member, which uses the C++ standard library's hash for that type;
- the `copy` requirement of the Copyable lang item, on a COPY type with no member `copy`.

## Associated types

`T::Node` in a bounded body is the type that the conformer's row supplies for `Node`: the conformer's alias, or the default that an explicit conformance took. One body serves every instance, and the type is picked per instance.

`T::Node{}` and `T::Node(args)` are value-initialization and construction of that type, and are accepted only where a bound on `Node` declares that constructor ([Generics.md](Generics.md#body-regimes)). A generic associated type takes the parameters of the alias that supplies it. An associated type reached through another, `T::Item::Inner`, goes through the bound of the base that requires it, and the proofs that the supplied types meet their bounds go with the row.

