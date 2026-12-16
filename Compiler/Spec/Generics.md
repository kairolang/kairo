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

A bounded parameter is written `<T impl I>` or `<T derives B>`. A member step on `T` binds the requirement of the bound or the member of the base. An operator, a conversion, an f-string, a `match` or a null test uses the requirements of the bounds, interfaces first and then bases, and is R025E otherwise; an f-string hole that no bound formats defers to the instance. A pointer to a `derives`-bounded parameter converts to a pointer to the base the bound names or reaches, implicitly and by `as`.

The rules below apply to a checked `T`: a bare type parameter with no `derives` bound. A pack element is checked too, against the bounds that every element meets. For operators a `derives`-bounded parameter is checked the same way, and so is an associated type where the table says so. A dependent composite (`*T`, `[T]`, `Holder<T>`) keeps its own rules.

| Construct on a checked `T` | Rule | Code |
|---|---|---|
| binary, unary, compound, `^^` | the requirement of the bounds, called through the witness; else an error that names what grants it | R051E unbounded, R025E bounded; `1 + t` with a bounded `T` on the right SC066E; `&&` and `\|\|` SC067E |
| `===` on `T?` | the `op ==` of the bounds; the pointee rule never applies through `T` | R051E or R025E; never-nullable operands SC034E |
| `t?`, `t == null`, `unwrap!(t)` | a checked `T` is never nullable | the ordinary non-nullable errors |
| `as X` | `op as`, looked up in the bounds | R051E or R025E |
| f-string hole | `repr`, then `op as` returning `string`, in the bounds; with neither, the hole is deferred and each instance picks its formatter ([FormatStrings.md](FormatStrings.md#lowering)) | none at the definition; an instance with no formatter is SC081E (SC063E for a const value whose `repr` or `op as` takes a mutable `self`) at the use that makes it ([Instance diagnostics](#instance-diagnostics)) |
| `match` | only a binder, `_`, `default` and `where` guards; the domain is opaque, and the match is exhaustive when an unguarded binder, `_` or `default` ends it | other patterns SC257E; not exhaustive SC120E |
| `T{}`, `T(args)` on an associated type | needs a constructor requirement of that arity in the bounds of the associated type; a field list is always an error | SC251E; a field list SC088E |

A generic ADT at dependent arguments is not opaque: a `match` on `Rep<T>` resolves against the variants of `Rep` and is checked for exhaustiveness. `==` on two values of one such instance, whose enum declares no `op ==` and no `op <=>`, compares the variants. A pack-expanded variant at a dependent type is SC116E.

`T()` and `var x: T` on a plain parameter with no constructor bound are accepted with no check. `T{}` on a checked parameter is typed `T` through a constructor requirement with no parameters; without one it is R051E (R025E for the builtin `Default`), and a field list is SC088E. `T(args)` on a parameter is checked against the constructor requirements of its bounds, with `Self` as `T`: arguments that no requirement takes are SC063E at the construction. A `: type` parameter's `T{}` is typed `T` and left to the instance.

A generic class constructed with no argument list infers its arguments as a generic function call does: each constructor's parameters deduce the class's, a default fills an argument none gives, and `Stack()` with nothing to deduce `T` from is an error naming `T`. Inside the class's own body the bare name is the current instance. A nested generic record and a generic alias are not inferred.

A literal never takes a checked type parameter's type: written into one, or passed where the callee's parameter is bound to one (deduced from another argument, given as an explicit argument, or by a recursive call), it is an error at the literal (SC028E).

In an unchecked generic body (a `: type` parameter) a member call reaches the extension methods of the instance's type as well as its own members; its own member is preferred.

### Substitution

Every per-instance fact is the result of substituting an instance's arguments, or a call's deduced arguments, for the generic parameters.

- A default argument that names earlier parameters is substituted: with `<K, V = K>`, `Pair<i32>` is `Pair<i32, i32>`.
- Derived-to-base conversion on types follows a generic base through its arguments, hop by hop, so `Const<i32>` of `derives Source<T>` reaches `Source<i32>`.
- A constructor, a static member or a method of a primary that is called on a concrete instance is ranked with the instance's arguments bound, as the members of a selected partial specialization are. An inherited member of a generic base is ranked with the arguments of the base instance.
- A generic alias application such as `Mat<i32>` is the aliased type substituted at the arguments, concrete or dependent. An empty argument list `<>` is an argument list: it is checked against the parameters like any other, so a type with no generic parameters, a type parameter or a non-generic alias refuses it (R032E). For a type whose parameters are all a pack it names the instance with an empty pack, the same type that a bare name denotes in a type position; in an expression the bare name is the generic type itself and `Seq<>` is the instance. Substituting an empty pack into `Seq<T...>` yields that instance. A primary type's or a generic function's type pack must be its last generic parameter (SC116E), as a partial specialization's already must.
- The result of a call bound through an interface bound is an ordinary value: members bind on it, initializers and returns are checked, and arguments are ranked against the types of the bound. With no written qualifier, the interface parameters of the requirement are taken from the first interface bound of the receiver's parameter that reaches the requirement, `derives` chain included. When two bounds declare one requirement at different arguments, the first bound wins.

#### A base that is a type parameter

A class may derive one of its own type parameters: `class <A derives B> M derives A`. What the base names depends on who asks: the argument, for an instance with a class argument; the class that the parameter's `derives` bound names, inside the class's own body and where the argument is itself a parameter. The forms that a body cannot be checked against are refused at the declaration (SC351E), and so is a base initializer `A::A(self, ..)`. An argument that cannot be a base is refused at the instance (SC352E): a type that is not a class, a class that is only forward-declared, a `final` class, a Kairo class with no default constructor, a class with a member that hides a non-virtual member of the bound, and a class with a virtual destructor that the bound lacks. A partial specialization with a conformance bound is SC116E.

### Unified types

`requires __builtin_is_same<A, B>()` makes `A` and `B` one type inside the declaration: a function, or a generic class and its extensions. A use whose arguments do not meet the clause is SC300E. Without the clause, two type parameters or associated types are distinct, and a conversion between two bound-only types is SC028E.

A generic extension binds from a dependent receiver, so its members are found on a receiver that names the parameters of the enclosing generic.

### Member types of a generic instance

A record nested in a generic record and named through an instance, such as `L<i32>::P` or `L<i32>::M::P`, has the instance as part of its identity: `L<i32>::P` and `L<f64>::P` are two types. A field read on a value of type `L<i32>::P` sees the arguments of the enclosing instance. Deduction unifies the enclosing instances, as in `fn <T> f(r: L<T>::P)`.

Each `::` step of such a path is read at the instance the path has reached, and that instance alone names the rest of the chain: with `struct <T> Node { type Next = Node<*T> }`, `Node<i32>::Next::Next` is `Node<**i32>`. Each qualifier instance is checked against the bounds of its generic as a use of the type is, so `Holder<i32>::Element` is an error when `i32` misses the bound. A member that neither the instance nor its partial specialization declares is R025E, also through a template that has partial specializations.

A type alias that an `extend` block declares is a member type of the instances its target matches, named through `::` like a body's own (`Seq::A`, `Wrap<Box<i32>>::U` for `extend <T> Wrap<Box<T>> { type U = T }`, which is `i32`). A block whose target does not match the instance contributes nothing, so `Wrap<i32>::U` is R025E. The alias is read with the binding of the target. The block's bounds are checked at the use, as for a method: `Bag<i32>::G` with `extend <T impl Named> Bag<T>` is SC162E at the member.

Inside its generic owner's body a nested record names the owner's current instantiation. A generic type or call whose argument holds such a record is dependent, and its instances are formed per instance of the owner.

### Where groups on generic functions

A `where` group whose members are generic becomes one dispatcher. Every guard is an ordinary run-time `if`, including a guard that reads only the types of the parameters, such as `sizeof T > 4`. Every candidate is checked against the shared bounds and is well formed for every argument they admit, so a run-time test of a per-instance constant is correct.

- Two generic functions are one signature when they have the same number of generic parameters of the same kinds and their parameter types and modes agree once one function's parameters are read as the other's. The test is made only when one of the pair is guarded, so an unguarded declaration and its definition keep plain identity.
- The members of a group must have identical generic parameter names, identical bounds and equal return types. They must also agree on `const self`, `inline`, `-> !` and linkage, and a mismatch there is SC228E. A second unguarded member is R029E.
- A pack parameter is SC116E.

## Specializations

An explicit full specialization of a record, `class <> Foo<i32> { ... }`, is its own declaration, checked as such, and never an instance. A record specialization is written in the module of its primary. Anywhere else no primary is visible to it (R042E), and the record is extended there.

A generic extension of the primary, including its `impl` clause, does not apply to an explicit full specialization. The specialization has the members and conformances it declares itself, or that an `extend` written for it declares. A call to a member that only such a generic extension declares is an error on the specialization, with a note at the extension. Partial specializations take the primary's extensions.

Every type parameter may be moved. An instance whose argument cannot be moved (a NON_TRANSFER type) is ill-formed where the generic takes or returns a value of that parameter's type by value, or initializes a local or field of that type from an existing object. A value of the parameter's type built in place (no initializer, a construction, a call or a literal) is never moved. The error is reported at the instance's use with the type's reason, and a note at the generic names the parameter, result, local or field. A pointer to the parameter, a `const` parameter and a temporary are not holders.

The primary may have no body. A use at arguments a specialization covers runs it; a use at any other arguments is SC001E at the use, for a free generic function or a member template of a class that is not generic. A specialization in a module the using file does not import counts by name at that use.

A full function specialization, `fn <> p<u8>() -> i32`, is paired with its primary. With no primary in its own scope, one written at the top level of a file is paired against the generic functions of that name that the file's imports bring in, so a module may specialize another module's function. Such a specialization holds for the whole compilation: a TU that calls `p<u8>()` without importing the specializing module still runs the specialization's body.

Code compiled in another compilation than the specializing module does not see it. A library compiled without the specializing module, and a C++ translation unit that includes the header of the primary and not that of the specializing module, use the body of the primary for those arguments. Two modules that specialize one primary at the same arguments are not diagnosed by Kairo.

### Member specializations

The class need not be generic: in an extension of a class that is not generic, `fn <> m<i32>(self)` is a C form. The method may have no body of its own; then each instance a specialization covers runs that specialization, and any other is an error.

A method of a generic class is specialized from an extension of the class, never in the class body, where it is SC116E. Three forms are paired with a class-body method `m` of the same name:

| Form | Example | Applies to |
|---|---|---|
| A | `extend <T> G<T> { fn <> m<i32>(self) }` | `m<i32>` on every instance |
| B | `extend G<u8> { fn <U> m(self) }`, or a non-generic `m` | every `m` on `G<u8>` |
| C | `extend G<u8> { fn <> m<i32>(self) }` | `m<i32>` on `G<u8>` |

The signature must be the method's, with the class's parameters read as the extension's (A) or as the instance's arguments (B, C), and the method's own as the specialization's arguments (A, C) or as its own parameters (B): parameter types and modes, return type, receiver constness, `static`, and the `unsafe`, `eval`, `panic` and `-> !` qualifiers. The return type is not compared when either side's is inferred from an expression body. An A or a C that matches no method, or more than one, is SC330E. A B member that does not match stays an ordinary extension member.

Refused with SC116E: an extension whose target is neither the identity pattern `extend <T> G<T>` nor one instance; a constructor, a virtual or an overriding method; a `requires` clause on the method or on the extension; a pack or value parameter on the method or on the class; and a class nested in a generic one. On an instance whose body is a partial or an explicit record specialization, form A or C is R042E, and a B member stays an ordinary extension member.

A member specialization is never a call candidate, so a B member is no overload beside `m`: every call names the class's method. A member specialization holds for the whole compilation, as a function specialization does, and is not seen by code compiled in another compilation.

Where an A, which fixes `U`, and a B, which fixes `T`, both apply to one instance and argument list, neither is more specialized. Unless a C fixes that combination, the overlap is SC333E, reported at the specialization, as are two specializations that fix the same arguments. It is reported at code generation, so `--type-check-only` does not report it.

### Function specializations

The primary of a full function specialization is a generic function of the same name in the same scope whose generic parameters the specialization's arguments fill one for one, and whose parameters, read with those arguments substituted, are the specialization's, mode for mode. The specialization must also agree on its return type, unless either side's is inferred from an expression body, and on `const`, `unsafe`, `async`, `eval`, `panic` and `-> !`.

| Case | Diagnostic |
|---|---|
| no generic function of that name in the scope or, for a specialization at the top level of a file, among the file's imports | R042E |
| no primary matches, or more than one does | SC330E, with a note at each candidate |
| a match that disagrees on its return type or on a qualifier | SC330E, with a note at the primary |
| a second specialization at the same arguments | a redeclaration: R029E for two definitions, R041E in a type body |
| a specialization inside a generic type or extension, or of an operator | SC116E |

A call never takes a specialization as a candidate. It resolves to the primary, at the arguments, and that is what the call is typed against. Which body runs is chosen by the backend ([Codegen.md](Codegen.md#model)).

### Partial selection

The partial specialization that serves an instance is selected when the instance is first formed. A partial that is registered afterwards is matched against the instances that already exist. Each partial's pattern is matched structurally and exactly against the arguments: there are no conversions, and qualifiers must match exactly. Candidates are ordered by the partial ordering of [temp.class.order], simplified. A dependent use, such as `Store<*P>` as an extension's receiver, selects the same way, with its parameters opaque.

A qualified argument is a pattern: `<P> V<const P>` is a partial specialization, and matching strips the qualifier it matched, so `V<const i32>` against it binds `P = i32`, and `V<i32>` never matches it. A pattern list that ends with an expansion of the partial's own type pack matches its leading patterns one to one and binds the pack to every argument left, none included. The pack must be the partial's last generic parameter. A pack bound twice must be bound to the same arguments, and a parameter that is not a pack never binds an expansion. Any other expansion in a pattern is SC116E at that expansion, and a pack named without `...` is SC203E.

Every generic parameter of a partial specialization must appear in its pattern, directly or inside another argument; a parameter that does not is never bound, so the partial could never be selected. Such a parameter is an error at its declaration (SC001E), with a note at the pattern. A pattern may hold any type form, tuples and `[T]` included, at any depth.

A partial with a `requires` clause is a candidate only where the clause holds at the bindings. The clause is decided for integer and bool literals, `sizeof` and `alignof` of builtins, of pointers and of fixed arrays of them (through a bound parameter too), `+ - * / %`, comparisons, `!`, and short-circuit `&&` and `||`, where a decided side can settle an undecided one.

| Outcome | Diagnostic |
|---|---|
| two partials match, and neither is more specialized | SC157E at a naming site, once |
| the clause of a matching partial is undecided (a record's size, an `eval` call, a value parameter) | the partial is not selected, and SC158E is reported at the use, once |
| `derives`, a conformance of anything but an own type parameter, or a conformance under `!`, `||` or parentheses, in a selecting clause | SC116E at the partial |
| a type names a member of an instantiation whose partial is selected by a conformance the argument does not meet | SC158E at the type |

A conjunct `P impl I` on one of the partial's own type parameters, as a bound or in the clause, is decided by the conformance check. Where an instantiation's member is named in a type, before conformance can be tested, the conjunct is taken to hold and tested afterwards; one that does not hold is SC158E at that type. Inside a partial, its own `Self` is that partial.

An instance takes its body from the partial selected for it, else from the primary. When that declaration has no body, the instance is only forward-declared: it can be named and pointed to, and holding it by value, building it or naming one of its members is an error at the use, with a note at the declaration that has no body (the partial that serves the instance, when a partial does). A partial written without a body is a forward declaration.

Two partial specializations of one primary whose patterns are the same over renamed parameters are a redefinition (R029E). Two whose patterns differ only in what the backend does not tell apart (pointer safety; `usize` against its fixed-width integer where the target fixes it) are R052E. Partials with bounds or a `requires` clause are ordered by constraint and are not compared.

Of two equivalent patterns, the one with a `requires` clause is more specialized. Two with clauses are unordered and tie: Kairo reports an ambiguity, and never selects by comparing the clauses.

## Instances

An instance becomes live when the tree names it at a use; its bounds are then checked. Each other TU that uses the instance checks them once more against its own imports, and an instance that failed is not checked again. An instance formed only by substitution, for example into a losing overload candidate, is never live: its bounds are never checked and its body is never walked. The body of each live instance is walked for the instances it reaches in turn, which become live one hop below, until a walk makes nothing new live. An `eval if` left in a generic body contributes only its conditions: its branches are not walked. The conformances its conditions test, and those tested by the generics a decided branch names, are established for the instance, so a condition holds exactly where a bound would.

The depth of that chain is limited by `--cmax-generic-depth` (default 128, minimum 1). Past it, SC160E "instantiation depth exceeds N" names the first three and the last three instances of the chain at the use of the root, with a note at the use in the deepest body and a note naming the flag. It is reported once per root. Polymorphic recursion through a pointer, such as `*L<Wrap<T>>` inside `L<T>`, hits this error.

A generic body's panic set is computed once, at its definition, naming its parameters. A call substitutes the declared set of the requirement, of the generic function or of the method at the call's arguments ([Panic.md](Panic.md)).

### Instance diagnostics

An error about an instance (an unmet bound, a failed lifecycle rule, an undecided partial, a use after move found at the instance) is reported at the use that made the root of its chain live. One note is appended per hop, innermost first: "in instantiation of 'inner<Wrap<Metric>>' required here". The root gets no hop note. Hops through a record type, such as a field's `Box<T>`, get notes too.

`--cmax-generic-backtrace` (default 5, 0 for all) caps the notes: past N hops the report shows the first ceil(N/2), one note saying how many more instantiations are in the chain and naming the flag, then the last floor(N/2).

A list literal whose array type has a value parameter as its extent is counted at each instance that takes the body: a wrong element count is SC079E at the use. An instance with several such literals gets one report, the first literal's message with a note at it, and one note for each further bad literal.

A deferred f-string hole ([FormatStrings.md](FormatStrings.md)) is checked at each live instance, under `--type-check-only` as well: an instance whose hole has no formatter is SC081E, and one whose const value has a `repr` or `op as` with a mutable `self` is SC063E, at the use that makes the instance.

A failing instance is reported once: a second use of it, or a second chain that reaches it, reports nothing. The depth error names its chain in the message and has no hop notes.

## Generics across modules

Each enumerated instance has a home TU, where it is compiled once. Which TU is the home is the same on every run. Two kinds of instance have no home, and every TU that uses one compiles it for itself: an instance over a value argument that the backend computes, and an instance of a generic constructor.

### Checks at the instantiation site

Value predicates, kind bounds and conformance are checked by Kairo at the instantiation site. A bound on a type pack is checked for each element of the pack there. A top-level `P impl I` that fails is SC162E, or SC161E when only an associated type is missing; `P derives B` is SC156E, and a kind bound is SC292E. Every other conjunct of the clause of a function or of a record is evaluated at the instance's arguments, and one that is known false is SC300E at the use, with a note on the conjunct that says why.

The evaluation decides literals, `sizeof` and `alignof` of builtins and pointers, arithmetic, comparisons, `!`, `&&`, `||`, parentheses, the triviality facts, and `P impl I` and `P derives B` as truth values. Three cases are not decided as false:

- A conformance that fails only because its witness is hidden from the file (a member that is not `pub`, an extension that is not imported) is undecided ([Hidden witnesses](#hidden-witnesses)).
- A conformance of an argument whose type is a parameter of the enclosing generic holds when the declared bounds of that parameter grant it: a bound that is the interface, or an interface that derives a non-generic one; for `derives`, a base that is or derives the base. A dependent record argument conforms when its class or a matching extension lists the interface. Neither is ever known false.
- Anything else that is undecided is left to the backend.

The `impl` bounds of a generic constructor, as in `pub fn <S impl Bytes> Holder(self, const s: S)`, are checked at the construction call, as those of a generic function are at its call: an argument that does not conform is SC162E there, with a note at the bound.

The `impl` bounds of an extension, in its parameter list or in its `requires` clause, are checked at every instance of one of its members as the member's own bounds are: a receiver whose argument does not meet one is SC162E at the use, with a note on the bound. An instance of a generic operator is an instantiation site, as a call's instance is.

### Selection by `requires`

A generic candidate whose clause is known false for its deduced arguments is not viable. `requires T impl I` beside `requires !(T impl I)` never tie, nor do `sizeof T <= 4` and `sizeof T > 4`. An inline bound counts as a conjunct of the clause, so a failed `<T impl I>` counts the same. An undecided clause leaves the candidate viable. When the clause is the only thing against the one viable candidate, the candidate stays selected and the instance check reports it (SC162E or SC300E). When every candidate is rejected, each rejection is a note of SC063E.

#### Ordering by constraints

Two generic candidates that are still tied after partial ordering are ordered by their constraints ([temp.func.order]/6, [temp.constr.order]). The rule applies only when all of these hold:

- every tied candidate is generic, all are free functions or all are members, and none has a pack or a C variadic slot;
- each candidate is at least as specialized as the other, and their generic parameter lists are equivalent: as many parameters, of the same kinds, with the second's deducible from the first's parameter types position for position;
- both clauses are known to hold for the call's arguments;
- the function parameter lists have the same length, defaulted parameters included;
- both clauses consist only of conformances to a concrete interface, `derives` bounds on the function's own type parameters, and value predicates over literals, value parameters, `sizeof` and `alignof` under builtin operators. Overloads that differ only by a call or a trait test are not ordered by this rule.

A candidate's constraints are its own clause together with the clause of its extension. A candidate is at least as constrained as another when the other has no clause, or when both have one and its clause subsumes the other's: every clause of its disjunctive normal form shares an atom with every clause of the other's conjunctive normal form. A `derives` bound is one atom per (parameter, base): `requires T derives B` beats no clause, and `requires T derives B && X` beats `requires T derives B`. Bounds on two different bases, and negations, are not ordered. More constrained means at least as constrained one way only.

`P impl I` with a concrete `I` is one atom wherever it is written, identified by the position of `P` in the candidate's parameter list, or by the parameter itself when it belongs to an enclosing record; a parameter of an extension is identified by its position in the extension. Every other atom (a negation, a value predicate, a dependent bound, a conformance of a pack parameter) is identified by where it is written, so `!(T impl I)` in one overload is never the same atom as in another. A normal form of more than 256 clauses orders nothing.

So `requires T impl I` beats no clause, `<T impl I>` beats no clause, `requires T impl I && T impl J` beats `requires T impl I`, and `requires T impl I` beats `requires T impl I || T impl J`. `requires T impl I` beside `requires T impl J` stays SC064E, and so does `requires !(T impl I)` beside `requires !(T impl I) && T impl J`. `T impl Derived` does not subsume `T impl Base`.

#### Calls in a generic body

A generic body is checked against its bounds, so a call in it is resolved by them and not per instance. A bound decides a candidate's conformance: in `fn <T impl Loud> relay(x: T) = say(x)`, `requires T impl Loud` holds and `requires !(T impl Loud)` is false, so the first `say` is selected where the call is written.

A tie that remains among candidates whose clauses test a parameter of the enclosing generic is SC320E. A note per candidate names the bound that would select it, says that the interface is not public when the calling file cannot name it, or says that no bound can select it (a negated conformance, a value predicate, or no clause beside a constrained one). Notes are given for at most six candidates. A tie among imported templates that wait on substitution is left to the instance.

#### Hidden witnesses

A conformance whose witness the calling file cannot use is undecided, and not false: the witness exists for the backend whether or not the file can use it. This covers a member that is not `pub`, in a type whose file declares no `impl`, and an extension that is not imported. When such a conformance is what keeps candidates tied, the call is SC162E. It names the member and the interface it would implement, with a note on the test that tells the overloads apart and a fix-it that makes the member `pub`; for an extension the note names the file to import. An extension member that member lookup does not return at all leaves no hidden witness: the conformance is false.

A member's `requires P impl I`, with `P` a parameter of its record, is the member's own. The member's body has the members of `I` on `P`. An instance that does not conform has no such member, and a call of the member on such an instance, or a subscript through a constrained `op []` or `op []=`, is SC153E. SC153E also covers a false value predicate of the member's clause and a cast through a constrained `op as`. A call from a generic body is checked against the body's bounds: the receiver's arguments bind the record's parameters, and a conjunct on one the bounds do not grant is R051E (an unbounded parameter) or R025E, as for a generic callee.

The same grant holds for the `X impl I` conjuncts of the clause of an extension member, of an extension and of a free function, with `X` a parameter of an enclosing record or an associated type. At a call the clause is checked against the receiver's arguments and the call's own, associated-type conjuncts included, and the failing conjunct is named in a note on the SC153E. A record instance whose arguments do not meet a member's clause does not reach the instances that the member's body uses, so a class instantiated for a non-conforming type compiles as long as the bounded member is not called.

Instances from different TUs share their rows, so a TU that uses an instance another TU made live checks its bounds again against its own imports ([Interfaces.md](Interfaces.md#conformance)).

### Conditional extensions

An extension whose `requires` clause has `__builtin_is_declared<P>()` among the operands of its `&&` chain is conditional. Only a direct operand of the chain counts: the query under `!` or `||` is SC342E, and a query reached through an `eval fn` that the clause calls does not make the extension conditional. `impl` on a conditional extension is SC342E. The query in an `eval if` of a type's body is SC342E: a type has one member list in every file that sees it.

The extension's own file decides the block, once ([NameResolution.md](NameResolution.md#declared-query-folding)). Each path is looked up in the file's own scope, then in every C++ header of the build.

- All found: the block is live. A path that only the headers declare is bound in the block's own scope to that declaration, so `cxx::std::string` resolves there, and `cxx::std::move` does not unless the clause asks about it. The block is then resolved and type-checked as any other, and its errors are reported in the extension's file.
- One found nowhere: the block is dropped as an untaken `eval if` is, and nothing in it is resolved.

A class, struct or union that is only forward-declared, and an alias of one, does not count as declared. Completeness is the build's, and the name is the file's: a file whose own headers only name a type still sees the block when another file of the same build includes a header that defines the type.

Each file that sees the extension then asks whether every path resolves in its own scope to the same declaration ([MemberLookup.md](MemberLookup.md#visibility)). The members of the block use each other freely. Where some path of the clause was found only in the headers, unconditional code of the extension's file that uses a member of the block is SC343E ([SemanticChecks.md](SemanticChecks.md#conditional-extensions)).
