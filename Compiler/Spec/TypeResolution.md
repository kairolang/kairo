# Type resolution

This document covers the part of Sema that resolves types: type resolution itself, the merging of function redeclarations, the late fold of `eval if`, and the binding of member chains. Interface composition runs with them and is specified in [Interfaces.md](Interfaces.md#interface-algebra). Their place in the order of phases is in [Pipeline.md](Pipeline.md#compilation-phases).

## Type resolution

Every written type gets a canonical type, or is marked as already reported.

### Rules

- Aliases expand on demand. A cycle such as `type A = B; type B = A` is one error (R035E), with every link as a note.
- A type resolves from what other TUs record for their own declarations; type resolution never resolves a node of another TU ([Pipeline.md](Pipeline.md#invariants), invariant 13).
- Unqualified lookup of a type head uses the imports of the TU in which the lookup starts (invariant 2).
- The depth of an alias chain is limited by `--cmax-type-alias-depth` (default 64), and the nesting of alias expansion by `--cmax-scope-depth`. Exceeding either is R036E.
- An alias may not be more visible than what it names: R050E, at the declaration of the alias.

### Declaration scope

The types of a declaration resolve in the declaration's own lexical scope, and never in the scope of whoever asked for them. The order of demand may change when a type is resolved, and never what it resolves to. So `class <T> Box { type Elem = T }` sees the `T` of `Box` however `Elem` is first reached.

### What is resolved

| Written | Resolution |
|---|---|
| a builtin type | by its keyword, before any lookup |
| `self` or `Self` in type position | the self type of the innermost type scope ([Self](#self)); `Self::Inner` is a head, and `Self<T>` is an error |
| a head | the generic parameters in scope, then local types, then the enclosing scopes and the file's imports; an out-of-line body of an imported member follows [NameResolution.md](NameResolution.md#out-of-line-bodies-of-imported-members) |
| a `::` segment | a step into the scope of the declaration before it, with an alias expanded first. A miss in a class searches its bases, Kairo and imported alike, so `Der::Inner` names `Base::Inner` at any depth, and `GDer<i32>::Elem` reads `GBase<T>::Elem` at `i32`. A use written above the class works. When two bases declare the name as different types, it is R028E, with a note at each base. Access through the base is checked separately (SC242E). |
| a generic parameter | the parameter of its declaration |
| an alias | its target; a generic alias checks arity and substitutes its arguments into the target, so `Mat<i32>` of `type <T> Mat = [[T]]` is `[[i32]]` |
| a nominal type | arity, then arguments by position and by name, then defaults, resolved in the scope of the primary; a default that names earlier parameters gets their arguments, so with `<K, V = K>`, `Pair<i32>` is `Pair<i32, i32>`; then the lookup of a specialization |
| a qualifier | a written `const` or `volatile` qualifies the type; on a reference it qualifies the referee |
| the receiver | `self` has the type of the enclosing record, and is const for `const self` |
| the underlying type of an enum | it must be a builtin integer (R046E); for an ADT enum, a tag type that cannot count the variants is R067E |
| the target of an `extend` | it is resolved first; a record target becomes `Self` |

### Dependent chains

`Foo<T>::Inner`, and `T::Item` on a `T` bounded by `derives`, are marked dependent and are resolved no further ([Pipeline.md](Pipeline.md#invariants), invariant 5). `T::Item` on a `T` bounded by an interface resolves through the bound, at the definition and never per instance ([Interfaces.md](Interfaces.md#associated-types)). `Foo<Args>::Inner` with concrete arguments is not dependent: it steps into the instance, unless a specialization of the generic hides the name or an imported instance cannot be filled. An imported class template that is named as the head of a path with no arguments is R032E when one of its parameters has no default.

### Self

The self type of a record body is the record over its own parameters. The self type of an extension is its target: inside `extend <T> Wrap<Box<T>>`, `self` is a `Wrap<Box<T>>` over the `T` of the extension, and `Self::make()` there sees the same type. `Self` inside `extend i32` is `i32`, and `Self::X` there is R026E.

### Function types

The declared panic set of a function is made of written types, resolved in the scope of the declaration together with its parameters, so a generic parameter of the function is in scope. On a `fn` type an element that failed to resolve fails the type. The set is part of the identity of a `fn` type: `fn() panic(A, B)` and `fn() panic(B, A)` are one type, and `fn() panic(A)` and the same type with no set are two ([Panic.md](Panic.md#the-fn-type)).

`unsafe fn(A) -> R` is the raw function pointer, a different type from the `fn` value. The raw pointer converts to the value and never back. The value type of a named function, and of a closure that captures nothing, is raw. Imported C and C++ function pointers are raw, and the `fn` parameters and result of an `ffi "c"` function are raw. `var g = f` and `var g = fn (...) {...}` infer the `fn` value and not the raw type, except that `var g = f` keeps the raw type when `f` has a calling convention.

`fn(A) @preserve_most -> R` carries a calling convention, which is part of the type. A type with a convention is always raw, since a closure cannot carry one. The value type of a named function carries the convention of the function. Conversion and deduction take a convention only to itself (SC028E, which names both), and structural conformance compares it.

### Effect qualifiers

`yield T` is the builtin library's `Yield<T>` and `async T` its `Future<T>`, so the value of a generator has the members that its library class declares (`g.next()`, `g.current()`). The qualifier itself is what makes a function a generator or `async`: a return type spelled out as `Yield<T>` is an ordinary return. An `async T` function types its `return`s against the inner `T`.

### Containers

`[T;]`, `[T]`, `{T}`, `{K: V}` and `string` are the builtin library's records `Slice<T>`, `Vector<T>`, `HashSet<T>`, `HashMap<K, V>` and `string`. Where the library does not declare the record, the use is R055E. `extend <T> [T]` is `extend <T> Vector<T>`.

`*T`, tuples, `fn` types and `[T; N]` are structural types. `[T; N]` is also the type of a C array. A `[...]` literal is a `Slice<E>`, or takes an expected `[E; N]` or `[E]` outright. The conversions between containers are specified in [ExprTyping.md](ExprTyping.md#user-conversions).

### Pointers

`unsafe *T` and `*T` are distinct types ([Ownership.md](Ownership.md#safe-pointers)).

### Array lengths and value arguments

An array length is folded during type resolution, before expressions are typed ([Eval.md](Eval.md#what-sema-folds)). A length or a value argument that does not fold is a computed value, which the backend evaluates; its identity, and when it folds after substitution, are specified in [Eval.md](Eval.md#value-arguments-and-extents). A computed value is accepted in any position, the type of a declaration included.

