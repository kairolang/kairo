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

## Associated types

`T::Node` in a bounded body is the type that the conformer's row supplies for `Node`: the conformer's alias, or the default that an explicit conformance took. One body serves every instance, and the type is picked per instance.

`T::Node{}` and `T::Node(args)` are value-initialization and construction of that type, and are accepted only where a bound on `Node` declares that constructor ([Generics.md](Generics.md#body-regimes)). A generic associated type takes the parameters of the alias that supplies it. An associated type reached through another, `T::Item::Inner`, goes through the bound of the base that requires it, and the proofs that the supplied types meet their bounds go with the row.

