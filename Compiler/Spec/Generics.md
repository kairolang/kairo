# Generics

How the compiler checks, enumerates and instantiates generic declarations. The language rules are in the language reference (generics, requires, where). Conformance and associated types are in [Interfaces.md](Interfaces.md), and calls through a bound in [Witnesses.md](Witnesses.md).

## Instantiation model

Kairo has no monomorphizer. A generic body is checked once, at its definition, against its bounds. Sema enumerates the instances it sees and computes per-instance facts by substitution; it never clones or re-types a body.

- A body is checked once against its bounds and is not typed again per instance. Per-instance work is the facts computed by substituting the arguments into what the bounds declare, and the checks that depend on them: lifecycle rules, a use after move found at the instance, and the rules for a base that is a type parameter. One call on an imported dependent type is checked early: a call through a const object of a dependent instance of an imported class template, when every candidate the primary template declares is a non-const method, is SC063E. Any other such call is resolved per instance.
- Whatever differs per instance and reaches the backend is selected by the backend itself. Where Sema predicts the choice, the prediction is checked when the instance is compiled; some choices have no prediction ([Codegen.md](Codegen.md#model)).
- Instance discovery runs to a fixpoint in a deterministic order, and its depth is a reported limit ([Instances](#instances)).
- A generic body's panic set is computed at its definition from the declared sets of its bounds.
- A diagnostic about an instance is reported at the use that made it live, with one note per instantiation hop ([Instance diagnostics](#instance-diagnostics)).
- Conformance rows are program-wide facts on the instance, and visibility is a per-TU filter ([Interfaces.md](Interfaces.md#conformance)).

### Body regimes

A generic parameter's regime is its declaration's. Some generic bodies in the builtin and standard libraries are not checked against bounds, and the backend checks each of their instances; this specification calls them unchecked generic bodies. The two regimes below are the ones a program declares.

An opaque parameter is written `<T>`. A member step on `T` is R051E "'T' has no members", and its note suggests a bound. An operator, a conversion, an f-string, a `match` or a null test on it is an error at the definition, R051E; an f-string hole defers to the instance.

A bounded parameter is written `<T impl I>` or `<T derives B>`. A member step on `T` binds the requirement of the bound or the member of the base. An operator, a conversion, an f-string, a `match` or a null test uses the requirements of the bounds, interfaces first and then bases, and is R025E otherwise; an f-string hole that no bound formats defers to the instance.

The rules below apply to a checked `T`: a bare type parameter with no `derives` bound. A pack element is checked too, against the bounds that every element meets. For operators a `derives`-bounded parameter is checked the same way, and so is an associated type where the table says so. A dependent composite (`*T`, `[T]`, `Holder<T>`) keeps its own rules.

| Construct on a checked `T` | Rule | Code |
|---|---|---|
| binary, unary, compound, `^^` | the requirement of the bounds, called through the witness; else an error that names what grants it | R051E unbounded, R025E bounded; `1 + t` with a bounded `T` on the right SC066E; `&&` and `\|\|` SC067E |
| `===` on `T?` | the `op ==` of the bounds; the pointee rule never applies through `T` | R051E or R025E; never-nullable operands SC034E |
| `t?`, `t == null`, `unwrap!(t)` | a checked `T` is never nullable | the ordinary non-nullable errors |
| `as X` | `op as`, looked up in the bounds | R051E or R025E |
| f-string hole | `repr`, then `op as` returning `string`, in the bounds; with neither, the hole is deferred and each instance picks its formatter ([FormatStrings.md](FormatStrings.md#lowering)) | none at the definition; an instance with no formatter fails in the backend |
| `match` | only a binder, `_`, `default` and `where` guards; the domain is opaque, and the match is exhaustive when an unguarded binder, `_` or `default` ends it | other patterns SC257E; not exhaustive SC120E |
| `T{}`, `T(args)` on an associated type | needs a constructor requirement of that arity in the bounds of the associated type; a field list is always an error | SC251E; a field list SC088E |

A generic ADT at dependent arguments is not opaque: a `match` on `Rep<T>` resolves against the variants of `Rep` and is checked for exhaustiveness. `==` on two values of one such instance, whose enum declares no `op ==` and no `op <=>`, compares the variants. A pack-expanded variant at a dependent type is SC116E.

`T{}`, `T()` and `var x: T` on a plain parameter with no constructor bound are accepted with no check.

### Substitution

Every per-instance fact is the result of substituting an instance's arguments, or a call's deduced arguments, for the generic parameters.

- A default argument that names earlier parameters is substituted: with `<K, V = K>`, `Pair<i32>` is `Pair<i32, i32>`.
- Derived-to-base conversion on types follows a generic base through its arguments, hop by hop, so `Const<i32>` of `derives Source<T>` reaches `Source<i32>`.
- A constructor, a static member or a method of a primary that is called on a concrete instance is ranked with the instance's arguments bound, as the members of a selected partial specialization are. An inherited member of a generic base is ranked with the arguments of the base instance.
- A generic alias application such as `Mat<i32>` is the aliased type substituted at the arguments, concrete or dependent. An empty argument list `<>` is an argument list: it is checked against the parameters like any other, so a type with no generic parameters, a type parameter or a non-generic alias refuses it (R032E). For a type whose parameters are all a pack it names the instance with an empty pack, the same type that a bare name denotes in a type position; in an expression the bare name is the generic type itself and `Seq<>` is the instance. Substituting an empty pack into `Seq<T...>` yields that instance. A primary type's type pack must be its last generic parameter (SC116E), as a partial specialization's already must.
- The result of a call bound through an interface bound is an ordinary value: members bind on it, initializers and returns are checked, and arguments are ranked against the types of the bound. With no written qualifier, the interface parameters of the requirement are taken from the first interface bound of the receiver's parameter that reaches the requirement, `derives` chain included. When two bounds declare one requirement at different arguments, the first bound wins.

### Unified types

`requires __builtin_is_same<A, B>()` makes `A` and `B` one type inside the declaration: a function, or a generic class and its extensions. A use whose arguments do not meet the clause is SC300E. Without the clause, two type parameters or associated types are distinct, and a conversion between two bound-only types is SC028E.

A generic extension binds from a dependent receiver, so its members are found on a receiver that names the parameters of the enclosing generic.

### Member types of a generic instance

A record nested in a generic record and named through an instance, such as `L<i32>::P` or `L<i32>::M::P`, has the instance as part of its identity: `L<i32>::P` and `L<f64>::P` are two types. A field read on a value of type `L<i32>::P` sees the arguments of the enclosing instance. Deduction unifies the enclosing instances, as in `fn <T> f(r: L<T>::P)`.

Each `::` step of such a path is read at the instance the path has reached, and that instance alone names the rest of the chain: with `struct <T> Node { type Next = Node<*T> }`, `Node<i32>::Next::Next` is `Node<**i32>`. Each qualifier instance is checked against the bounds of its generic as a use of the type is, so `Holder<i32>::Element` is an error when `i32` misses the bound. A member that neither the instance nor its partial specialization declares is R025E, also through a template that has partial specializations.

A type alias that an `extend` block declares is a member type of the instances its target matches, named through `::` like a body's own (`Seq::A`, `Wrap<Box<i32>>::U` for `extend <T> Wrap<Box<T>> { type U = T }`, which is `i32`). A block whose target does not match the instance contributes nothing, so `Wrap<i32>::U` is R025E. The alias is read with the binding of the target. The block's bounds are checked at the use, as for a method: `Bag<i32>::G` with `extend <T impl Named> Bag<T>` is SC162E at the member.

### Where groups on generic functions

A `where` group whose members are generic becomes one dispatcher. Every guard is an ordinary run-time `if`, including a guard that reads only the types of the parameters, such as `sizeof T > 4`. Every candidate is checked against the shared bounds and is well formed for every argument they admit, so a run-time test of a per-instance constant is correct.

- Two generic functions are one signature when they have the same number of generic parameters of the same kinds and their parameter types and modes agree once one function's parameters are read as the other's. The test is made only when one of the pair is guarded, so an unguarded declaration and its definition keep plain identity.
- The members of a group must have identical generic parameter names, identical bounds and equal return types. They must also agree on `const self`, `inline`, `-> !` and linkage, and a mismatch there is SC228E. A second unguarded member is R029E.
- A pack parameter is SC116E.

