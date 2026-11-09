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

### Where groups on generic functions

A `where` group whose members are generic becomes one dispatcher. Every guard is an ordinary run-time `if`, including a guard that reads only the types of the parameters, such as `sizeof T > 4`. Every candidate is checked against the shared bounds and is well formed for every argument they admit, so a run-time test of a per-instance constant is correct.

