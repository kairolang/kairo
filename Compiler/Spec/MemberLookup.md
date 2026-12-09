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

The merge has two exceptions:

- A field or a nested type that the class declares hides a base's member of the same name, unless an extension of the class adds a function of that name. Only overload sets merge.
- An imported class hides as C++ does: a name that the class itself declares ends the lookup there, unless the header merges the base's name back with a using-declaration. Operators hide in the same way; a using-declaration of any operator in the class keeps all of its operators merged.

### Interfaces

The names of an interface are answered from its composed requirement list ([Interfaces.md](Interfaces.md#interface-algebra)) and never from a walk of its `derives` clause, which would answer `X - Y` with the members of `Y`. The interfaces that the `impl` clause of a record names are not searched: an interface has no default bodies, so each requirement is met by a member that the lookup already finds. A bounded receiver reaches requirements through its bounds ([Interfaces.md](Interfaces.md#associated-types)).

A method that implements a requirement is an ordinary member: `v.push(x)` resolves the member that implements the `push` requirement of `VectorI` as it resolves any other. The qualified form, `VectorI::push(v, x)`, resolves through the interface instance that declares the requirement ([ExprTyping.md](ExprTyping.md#receiver-seeding)).

### Conversion hop

A member name for which the lookup finds nothing is answered through one `@implicit op as` of the receiver. The hop is asked only after the receiver's own members, extensions and bases yield nothing. A conversion is a candidate only if its result has members of that name and every one of them is a function. The hop is one level: the lookup on the result converts nothing.

A `const` receiver uses a `const self` conversion only. A mutable receiver uses a `self` conversion that is a candidate, and a `const self` one otherwise. The choice is by name, before the arguments are seen, and two candidates in the deciding tier are R028E.

An infix binary operator with the converting type as its left operand takes the hop, unless the type has the operator that the form derives from (`op <=>`, `op ==`, a compound `op`); two candidates for an operator are not R028E, and the use is then reported as having no operator. These do not take the hop: unary operators, compound assignment, indexing, `in`, an explicit `x.op==(y)`, `?.` and `?->`, `->` through `op ->`, fields, and the `op as` of a generic extension whose result names the parameters of the extension.

### Fixed array members

A member's `requires` clause is checked at the view's element type, so `[M; N].fill(x)` for an element that is not Copyable is SC153E, as on the slice.

A `[T; N]` declares no members, so a member that it lacks is looked up on its slice view `[T;]`, or `[const T;]` for a const array or one reached through a const path (a `const` parameter, a field through `const self`, a `*const` pointer). `a.m(args)` then calls `m` on a view over the array's own storage, as `a[0..].m(args)` does, so a mutating member changes the array. The operators that the view declares (`==`, `in`) apply in the same way. A requirement that an array lacks is met the same way: a `const self` requirement is met by the member of the const view `[const T;]`, and a parameter of that view type meets the requirement's `Self`. So `[T; N]` conforms to `Eq` exactly where `T` does. The view is not used for an array whose extent is a generic parameter or for an incomplete C array. Through `?.` and `?->` its members are reached as any member is: the result is null when the receiver is. A conversion that the `?` step itself would name is R025E, with a note at the conversion. An array whose extent is a number and whose element is a type parameter has the view in a generic body, for members and operators alike: `==`, `!=` and `in` there come from the slice's `Eq` extension, so an element type with no `Eq` bound is R051E and one bounded by something else is R025E, and an array argument views as a `[const T;]` parameter as it does in a concrete body.

`size` and `is_empty` are the extent: on a receiver that is a path of fields they fold, so they are usable as an array length and in `eval` contexts ([Eval.md](Eval.md#what-sema-folds)). The members are those of the slice, spelled as on a slice and on a vector (`get`, `at`, `first`, `last`, the searches, the mutators that keep the length); the pointer accessors are `data` and `data_mut`, as on a slice. A member that only a vector has (`push`, `insert`, anything that changes the length) is R025E, which says that the array has a fixed size; its note names the vector. A miss of a const array on a mutating member is the R025E of the const slice. A name that nothing declares is the plain miss.

### The `copy` fallback

A lookup of `copy` on a COPY type that declares none finds the requirement of the Copyable lang item ([Interfaces.md](Interfaces.md#rows)). `.` on a pointer reaches it too: `p.copy()` copies the pointer. It is not offered on a dependent type or through `?.`.

### Argument-dependent lookup

The operand of an operator and the argument of an unqualified call associate scopes: the modules that enclose the declaration of the type, up to and not including the file. Pointers, references and nullables are looked through, and generic arguments associate their own scopes. For a C++ namespace every reopening is searched, whichever block the record sits in.

The file is left out on purpose: the top level of a Kairo file is its own module, and including it would make every free function of the declaring file a candidate wherever the type is used. The consequence for C++ is that a type in the global namespace associates no scope, so a global `operator<<` for it is not found this way.

For operator lookup only, the file scope in which the record is declared is added: an operator is the one thing a file declares for its types, and without this a free `op *` beside a file-scope type would be unreachable from every other file. The candidates are the functions of that name in those scopes, less what member lookup already found. How the sets are combined is specified in [ExprTyping.md](ExprTyping.md).

### Imported using-declarations

A using-declaration at namespace scope in a header, such as `namespace std { using ::sqrt; }`, makes the name a member of that namespace as well as of its home, so `cxx::std::sqrt` finds `::sqrt`. A using-declaration at class scope only merges overloads ([Merge, not hide](#merge-not-hide)). A using-declaration at file scope is not imported.

## Extensions

An extension of a record contributes to the record and, when its target is generic, as in `extend <T> Vec<T>`, to every instance by name; which instance's body runs is decided later. An extension of any other type, such as `extend i32` or `extend [u8]`, contributes to exactly that type. A generic extension of a nullable of a record, such as `extend <T> [T]?`, contributes to every `[X]?`, as `extend <T> [T]` does to every `[X]`, and deduction decides the instance.

An `extend` may be written in any file where its target type is visible.

### Targets

Five targets are errors at the target, once per block:

- a pointer (`*T`, `*const T`, `unsafe *T`, generic or not, and a nullable pointer) is SC282E, since the members of a pointer are those of its pointee, reached with `->`;
- a function type (`fn(A) -> R`, `unsafe fn`, with a calling convention or without) is SC283E;
- a bare type parameter (`extend <T> T`, bounded or not, and `extend <T> T?`) is SC284E, since the target matches every type;
- a union, generic or not and through an alias too, is SC361E;
- a generic fixed array, such as `extend <T> [T; 2]`, is SC116E.

A container of pointers, `extend <T> [*T]`, is an ordinary target.

A nullable is an ordinary target: `extend i32?`, `extend string?`, `extend Foo?`, `extend <T> [T]?`, `extend <T> Box<T>?`. Its members are the nullable's own: `self` is the `T?`, so `x.m()` reads no value and is legal whether `x` is null or not. Where both `extend T` and `extend T?` declare `m`, `x.m()` on a `T?` is the nullable's and `x?.m()` is that of `T`. A static is reached through an alias (`type OI = i32?`, then `OI::make()`), since `i32?` cannot head a `::` path.

A binary operator (`+ - * / % & | ^ << >> < <= > >=`) in an extension of the nullable of a record that the program declares, where the extension is not generic, is the nullable's own: `a + b` with `a` of type `Foo?` calls it with the operands as they are and reads no value, so there is no narrowing and no nullness error. When `Foo` has that operator too, the use is SC384E, which names both. Every other operator in an extension of a nullable is refused at its declaration (SC001E): any operator on the nullable of a primitive, any operator in a generic block or on the nullable of a vector, map, set, slice or string, `==` and `!=`, `<=>`, and unary and compound operators.

A static that an extension gives a primitive is reached as `i32::make()` or `void::make()`, when the first `::` step names an extension member that the file sees; otherwise the path is R024E.

Extensions in the file that declares the type see its `priv` members. An `impl` extension in the file of the interface sees the public members of the type, and its `prot` members when that file is in the module of the type.

### Final extensions

An `extend` block marked `final` closes its target. Another `extend` block, plain or `impl`, whose target the final block's target matches is ill-formed (SC393E) in a file that sees the final block, by the visibility rule below. A non-generic final block matches its own type only. A generic final block matches every target its pattern unifies with, a generic block's dependent target included. The diagnostic is at the other block, with a note at the final one.

### Visibility

An extension contributes to the lookup of a TU if and only if the TU sees its file. Member lookup, operator lookup, the statics of an extension, associated types and conformance all follow this one rule. A TU sees the `extend` blocks of:

- its own file;
- every file it imports, and every file those re-export, transitively. The TU's own import edges count in every form, a selective `import m::{x}` and an aliased `import m as n` included. Past them only a re-export carries extensions onward: a `pub import`, or a `prot import` when the TU is in the module of the file that wrote it. A `priv import` further down the chain, or a plain `import`, which is `priv`, carries nothing. An `impl` that arrives only through a private edge cannot meet a bound here either (SC162E, "... is implemented by an extension this file does not import");
- the file that declares the extended record: an extension of a record that is written beside the record travels with it;
- the builtin library. The standard library is not implicit: it is seen through its import, as any other file is.

This set differs from the set of names a TU can see: a `prot` re-export passes names to any importer ([Imports.md](Imports.md#re-exports)), and passes extensions only to a TU of the same module.

A conditional extension ([Generics.md](Generics.md#conditional-extensions)) passes one more test, after the rule above: each path of its condition resolves, in the scope of the asking TU, to the declaration that the extension's own file bound. Operator lookup and conformance apply the same test. The extension's own file sees a block whose paths it does not declare, and a use from outside such a block is SC343E. A member that is missed for want of the path is R025E with the note "an extension of 'string' declares 'cxx_size' only in a file that declares 'cxx::std::string'; this file does not"; a conformance that is missed gets the same note.

For a member of an extension that the file does not see, the R025E notes "an extension of 'Point' in '<file>' declares 'twice'; import it to use it", with a fix-it that inserts the import after the last import when the file is under the importer's directory. For an extension in another module, the fix-it imports the module when the module re-exports the file; otherwise there is no fix-it, and a note says that the file is not exported.

A generic body reaches members of a type parameter only through its bounds, so what an extension contributes there is a conformance. A conformance at an instantiation is judged with the view of the instantiating TU.

## Inheritance

Derived-to-base is decided on canonical types and is what every implicit upcast, `as` and the downcast hint use. The bases of an instance are the declared bases of its body with its arguments substituted ([Generics.md](Generics.md#instantiation-model)).

`derives virtual A` makes `A` a virtual base.

A base that is a type parameter ([Generics.md](Generics.md#a-base-that-is-a-type-parameter)) is searched as the record of the argument in an instance, and as the class of the bound otherwise. A class that derives its own parameter is distinguished by instance, so `M<M<X>>` is searched at both levels. The hiding rule of overload resolution treats such a class as deriving every class that derives its bound, so a member found through the parameter is hidden by a member of the class with the same signature.

The visibility of a member is that of the declaration that decides it: the one that writes a visibility keyword, and otherwise the declaration in the class. An out-of-line definition, `fn C::m`, writes no keyword, so a `pub` in the class makes the method public from every file. A keyword on the definition is R071E, with a fix-it that removes it, and the visibility in the class stands. Notes and fix-its about access point at the declaration in the class.
