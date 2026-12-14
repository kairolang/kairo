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
- Eq's `op ==` and the `hash` requirement of the Hash lang item, on a tuple whose every element meets that requirement, at any arity: the witness compares the elements in order and stops at the first that differs, and feeds every element to the one hasher in order, so the order of the elements is part of the hash;
- the `copy` requirement of the Copyable lang item, on a COPY type with no member `copy`.

## Calls through a bound

- A call on a concrete receiver is bound to the implementing declaration and does not go through a witness. The two exceptions are the natively met `x.copy()` and the qualified form `I::m(x)`, both below.
- A call `a.m(x)` on a value of a bounded parameter is bound to the bound's requirement. A member found in a `derives` base is an ordinary member and not a requirement. The receiver is passed as it is to an extension member ([Lowering.md](Lowering.md#sugar)).
- A static requirement is called as `T::make(x)` and takes no receiver; its `Self` is the qualifier. A type parameter used as an expression denotes its type, which is how `T::` reaches the bound and how `-> Self` reads back as `T`.
- An operator on a value of a bounded `T` binds to the bound's requirement. An operator that no bound declares is an error at the definition (R025E; R051E for an unbounded parameter). `in` and `??` are the exceptions: they defer on a dependent operand. `===` is not overloadable: on a `T?` it uses the `op ==` that the bounds declare ([Nullables.md](Nullables.md#identity)), and on operands that cannot be null it is SC034E. An operator found in a `derives` base is an ordinary member.
- A generic requirement is called with its own arguments.
- A static requirement used as a value, as in `var f: fn(usize) -> usize = A::alloc`, names the witness's function.
- A concrete `x.copy()` on a type that is copied natively (a COPY type with no member `copy`) meets the requirement of the Copyable lang item natively, and the call yields a copy of `x`.
- The qualified form `I::m(x)` takes `Self` from the type of the first argument. The qualified form of a generic interface, `Container<i32>::get(x, 0)`, names the interface arguments. On a bounded parameter the bound that the qualifier names is used, and SC155E is reported when none does. A bare qualified call to a requirement of a generic interface, `Container::get(c, 0)`, is SC248E, which asks for the arguments.
- `T::m(a)` for a method is R027E. A method is called with `.`.

## Associated types

`T::Node` in a bounded body is the type that the conformer's row supplies for `Node`: the conformer's alias, or the default that an explicit conformance took. One body serves every instance, and the type is picked per instance.

`T::Node{}` and `T::Node(args)` are value-initialization and construction of that type, and are accepted only where a bound on `Node` declares that constructor ([Generics.md](Generics.md#body-regimes)). A generic associated type takes the parameters of the alias that supplies it. An associated type reached through another, `T::Item::Inner`, goes through the bound of the base that requires it, and the proofs that the supplied types meet their bounds go with the row.

## Errors

User errors are reported by Sema: an instantiation whose argument does not conform (SC162E at the call, or SC161E when only associated types are missing, with notes at the bound and the requirement), a conformance whose implementing declarations are outside the import set of the instantiating TU, and a bound on a generic interface that gives fewer arguments than the interface requires (R032E).
