# Panic

How the compiler checks and compiles `panic`, `try` / `catch` and the crash family. What these constructs mean to a Kairo program is defined by the language reference (panic, and C and C++ exceptions).

A panic is a returned value. A function that may panic returns a tagged result, and every call site tests it and either continues with the value or hands the error on. Nothing unwinds. What a C++ caller sees of a panicking function is specified in [Interop.md](Interop.md).

## Model

### The result type

The result of a panicking function is an ADT enum of the builtin library, with one `Ok` variant that holds the value and one `Err` variant per error type. Take a function with declared return type `T` (`void` is allowed) and panic set `E...`. Marked `panic` and with a final set that is not empty, it returns the result over `T` and `E...`. With an inferred set that is empty, it returns plain `T`.

User code never names the result type: a written `Panic<...>` is SC116E, with a note at the declaration. A panic result held in a variable is SC116E ("a stored panic result").

The `Err` variants use the pack-expanded variant form `V { ... }...`: one variant per element of a pack, told apart by payload type. The form is a general language feature. It is allowed on the last variant only, it has no niche, and equal elements are deduplicated where the type is formed.

With no payload aligned above 8 bytes, a result is 8 bytes larger than the widest of `T` and the error types, rounded to its alignment; a payload with a larger alignment moves the payloads to that alignment. On x86-64 SysV a result is returned in two registers only while every payload is at most 8 bytes, so one wide error type moves every function that returns that set to a return in memory. OPT002R reports this where the set is first formed in a TU and names the widest payload. There is no remark for a set first formed in a file of the builtin library, for a set with an element that has no identifier, or for a result whose size Sema does not compute. Each error type in such a set that is larger than 8 bytes is SC001W at the same place, with a note at the type's declaration, under the same exclusions.

### Canonical sets

A panic set is canonical: the compiler removes duplicates and puts the elements in one order. The results over `A, B`, over `B, A` and over `A, B, A` are one type, however the set is reached, and an inferred set never depends on statement order.

Each error type has an identifier that every TU agrees on. A dependent type, a reference, an interface, a tuple and `!` have none. A set that names a type with no identifier keeps its written order, and one that names a type parameter is ordered per instance. Two different types with one identifier cannot share a set: that is SC223E where the set is formed, with a note at each type. One type written twice is one element and never a collision.

### Sites

A panic result records the `panic` statement that raised the error. The record is set at the `panic` and is never rewritten: propagation, widening and a re-panic keep it. Site identifiers are unique within a TU. Those of different TUs may collide, which affects messages only.Those of different TUs may collide, which affects messages only. Sites that print the same location share an identifier.

### Error types

Any type can be an error type. An error is returned and propagated by value, so it must be movable and a complete value type: not a reference, not `void`, and not a Kairo record without a definition. This is checked at every `panic`, at every element of the declared set of a function and at every `catch` filter that does not name an imported record. A violation is SC212E, with a note at the type. The declared set of a `fn` type is not checked. C++ types are ordinary payloads.

`fn op panic (const self) -> string` is an optional operator that gives the human-readable message. It is used only when an error is displayed ([Interop.md](Interop.md)); raising, propagating, widening and dispatching never call it. It takes no parameters, and a `self` that is not `const` is an error with a fix-it that inserts `const`. An `extend` may give a type `op panic` under the ordinary extension rules.

### Crashes are not panics

A crash ends the process at once. It joins no set, and no `try` catches it. The crash family is `crash!()`, a failed `assert`, `unwrap!` on null, a checked `as` into a closed enum that misses, a script global read before its line ran, the asserting downcast `p as *D`, an integer division by zero, an index of a slice or a string that is out of bounds, and a missing map key. Programmer errors are kept out of sets because they would otherwise make every function that holds one `panic`.

`crash!` is expanded by the compiler, and its callee is the library's crash function whatever names are in scope: a function or a local named `crash_with` is not called. A macro named `crash!` that the file declares or imports takes precedence. `crash!` takes an optional message and adds no location. The messages of `unwrap!`, of the closed-enum `as`, of the script global and of the asserting downcast name what failed and the `file:line:col`. The messages of a division by zero and of a bounds check carry no location. A crash writes its message to standard error and aborts, unless the program defines a `@crash_handler`, which runs instead ([SemanticChecks.md](SemanticChecks.md#program-handlers)); a failed `assert` exits with status 134. On UEFI and on x86 with no operating system the os layer ends the crash family, with or without `--freestanding`: the message goes to the firmware console or the serial port and the processor stops, or the program's `@crash_handler` runs. A UEFI application built with `--freestanding` for an architecture other than x86 has no system table, and the processor stops with no message. A target with neither an operating system nor an os layer has no default, and its program defines a `@crash_handler` (SC392E). Some checks of the builtin containers trap with no message.

The asserting downcast `p as *D` needs a polymorphic source (SC025E). It always warns, SC253W, with a fix-it that inserts `?`: the checked form `p as *D?` is the recoverable one. A null `p` stays null. With a dependent pointee the asserting form is SC091E; the checked form `p as *T?` is accepted there and checked per instance by the backend.

## Effect sets

Every function and closure has a panic set: the error types that may leave it.

### Inference

The set of a body marked with a bare `panic` is inferred from what can leave it:

| Source | Adds |
|---|---|
| `panic X` | the type of `X` |
| a call of a panicking function outside a `try` that discharges it | the set of the callee, less what the arms of enclosing `try`s catch |
| `panic e` of the binding of a typed arm | the type of that arm |
| `panic e` of the binding of a bare arm | what the `try` body left after the typed arms |
| `panic e` of the binding of a C++ exception arm | the C++ type of the arm, as a new panic from this site |

A call here is anything that typing resolved to a function: a call, a constructor call, a user operator (unary, binary, assignment, subscript or cast), the `op in` of a ranged `for`, and a call through a `fn` value, which adds the set of its type. `unwrap!`, `assert`, `crash!` and the asserting downcast add nothing ([Crashes are not panics](#crashes-are-not-panics)).

The set of a `where` group is the union of the sets of its members. Each member keeps its own contract.

### Declared sets

`panic(E1, E2)` fixes the set of a function. Its elements resolve in the scope of the declaration, as its parameters do. Duplicates are not diagnosed, since the canonical set removes them. A declared set with an empty list is S055E ([Parsing.md](Parsing.md)).

A declared set must be written where the set is a contract, or where there is no body to infer it from. A bare `panic` there is SC218E:

| Position | Why | Fix-it |
|---|---|---|
| a `fn` type | no body | none; a note says so |
| an interface requirement | no body; it is the contract for conformers | none; a note says so |
| a `virtual` method | it is the contract for overriders | writes the inferred set, or removes `panic` when the set is empty; none for a method with no body |
| a closure | readability | as for a `virtual` method with a body |

An `override` may infer. The subset rules are each SC208E. The fix-it adds the missing types to the set of the base method or of the requirement, and is offered only when that set is declared, is not imported and names no type parameters:

- The set of an override is within that of the base method, which is matched by name or operator symbol, arity and parameter types, nearest base first. Overriding a method that does not panic with one that does is the same rule against the empty set.
- The set of a declared conformer's method is within that of the requirement. A structural conformance is held to it at the use of the instance, once per conformance in each TU. A structural conformer keeps its own result type, and where that differs from the result of the requirement, a call through the bound converts it ([Witnesses.md](Witnesses.md#rules)).
- A method that meets two requirements, or a base method and a requirement, with different sets is SC116E.

The set of a base method or of a requirement is read with the parameters of a generic base or interface substituted.

### The `fn` type

The set is part of the identity of a `fn` type. A `fn` value converts to a `fn` type with the same signature, the same calling convention and a set that contains its own, and a function that does not panic converts to any panicking `fn` type. A failed conversion is the ordinary SC028E, whose types print their sets.

The value type of a function carries its declared set. A function with a bare `panic` that is used as a value is SC219E, with a fix-it that writes its inferred set: its value type is fixed during typing, before the set is solved.

### Where nothing may leave

Each kind of body fixes what may leave it. A site whose leftover is not allowed is reported at the site, with a note at the origin of the call chain.

| Body | May leave | Otherwise |
|---|---|---|
| a function or closure without `panic` | nothing | SC221E; the fix-its mark it `panic`, or write `try <call> catch => crash!()` at a call |
| a declared `panic(...)` | the declared set | SC221E; the fix-it adds the type to the list |
| a bare `panic` | its inferred set, which holds every leftover by construction | no error |
| `main`, and the top level of a script | nothing | SC221E "a panic cannot reach 'main'", or "a panic cannot reach a script's top level"; the `try` fix-it only |
| a field default, a parameter default | nothing | SC221E; a `try` there is allowed |
| a constructor, a destructor | nothing | SC221E with the `try` and `crash!()` fix-its; for a constructor, its note says fallible construction is a static factory |
| the initializer of a global or of a static field | no panicking site and no `try` at all | SC222E |

A local `static` belongs to its function. Script globals are initialized in `main` ([ScriptMode.md](ScriptMode.md)), so they follow the row of `main`. Neither a constructor nor a destructor ever adds to the set of a caller.

| Declaration | Code |
|---|---|
| `fn main() panic` | SC213E |
| `panic` together with `-> !` | SC214E |
| `panic` on a constructor or on the destructor | SC215E; the fix-it removes it |
| `panic` on what runs with no call written: an `@implicit op as`, `op panic` | SC215E |
| an inferred set on a `pub` function of the program's own files in a library build (`--shared`) | SC217W; the fix-it writes the set |

### `try` and arms

The set of each site is routed outward through the enclosing `try`s, innermost first. A panic inside an arm is outside its `try`. Each typed arm discharges exactly its type, a bare `catch` discharges the rest, and what is left goes to the next `try` or to the body ([Where nothing may leave](#where-nothing-may-leave)).

Sets have no subtyping: an element is an exact type. `catch e: Base` does not catch a `Derived` error, and a set that holds both has two elements.

- A typed arm whose type the body cannot raise is dead. It is SC210W, with a fix-it that removes it, also when nothing in the body can panic. It is a warning so that removing an error from the set of a callee does not break the callers that catch it.
- `panic e` of the binding of an arm is a re-panic: the error is forwarded as it came in, with its original site.
- The binding of a bare `catch e` is the error over what the typed arms left.
- Two typed arms for one type are SC209E, with a note at the first. An arm after a bare `catch` is SC240E in the statement form and S054E in the expression form.
- A C++ type outside the set makes a [C++ exception arm](#c-exception-arms). A C++ type in the set makes a panic arm.

An expression arm may leave: `=> return [v]`, `=> break [label]` and `=> continue [label]`. An arm of type `!`, a `crash!()` or a call of a `-> !` function included, is executed as a statement and is never stored as the value of the arm.

A `finally` written directly after a `try` statement, on its closing line or a later one, belongs to the try: the parser builds `try X catch Y finally Z` as `{ finally Z; try X catch Y }`, so Z runs on every way out of the try statement and before the statement after it. A `finally` anywhere else is the scope-exit statement: it is registered where it stands and runs when its block exits. A `finally` outside a function body is SC239E. The body of a `finally` holds no `return`, `yield` or `panic`, and no `break` or `continue` of a loop outside it (SC014E); a closure inside the body is not restricted.

### The solve

The sets of every function and closure with a bare `panic` are solved together, to a fixpoint over the call graph. Sets only grow and are bounded by the types that the bodies name, so the solve terminates. It runs once every TU of an import cycle has finished typing ([Pipeline.md](Pipeline.md#the-typed-barrier)).

A set that cannot be known says nothing: a callee whose TU stopped before it was typed, an undefined prototype with a bare `panic`, a callee that is not supported. A call of it adds nothing and is never reported, so one failure does not cascade. Messages name sets in the canonical order.

### Generic bodies

The set of a generic body is computed once, at its definition, as any other is. It is the union of what the body raises, the sets of its concrete callees, and the declared sets of the bound requirements it calls. Nothing is inferred per instance. The set may name the body's own type parameters: `panic x` with `x` of type `T` adds `T`. A call reads the set of its callee at the call, with each type parameter substituted:

| Callee | The set is read at |
|---|---|
| an interface requirement | its declared set at the declaring interface instance: a written qualifier, or else the first bound of the receiver that declares it. The set of a requirement may name the parameters of its interface. |
| a generic function | the arguments of the call |
| a method of a generic record | the receiver: `r.m()`, `r->m()`, `self`, or a derived class through its bases |
| a callee that is still unbound | itself: a call at the body's own parameters reads the set as written |

A set that names a parameter the call does not bind adds nothing and is SC116E at the call. A set element nested deeper than 48 levels through record arguments and pointees, as in a recursion at ever larger arguments, is SC216E at the function; its note says a declared set bounds it.

A dead arm is dead at the definition, and so at every instance. Two typed arms that name one type only at an instance, `catch e: T` beside `catch e: A` with `T` bound to `A`, are SC209E at the use of the instance, with the instantiation chain as notes. A collision of identifiers in the set of an instance is reported at the use of the instance (SC223E). A member generic of a generic class is checked per instance with the parameters of the class left unbound.

### What is not supported

SC116E marks what panics do not cover:

- a generic closure;
- a `fn` type whose set names a generic parameter, since deduction never reads the effect of a `fn` type;
- `async` functions and closures;
- a generator that may panic in one of the forms listed under [Generators](#generators);
- a stored panic result;
- a panicking place `op []`, a panicking `op as`, and `===` through a panicking `op ==`;
- the panic set of an interface requirement that names `Self`, and a panicking method requirement (not static) whose result names `Self` or an interface type;
- a pack-expanded variant constructed or matched at a dependent type.

In a generic closure and an `async` body, every panicking site is reported, caught or not.

A panicking static requirement whose result names `Self` is accepted: the result of a conformer is that of the requirement with `Self` replaced by the conformer, the same match as for a requirement that does not panic.

In an unchecked generic body ([Generics.md](Generics.md#body-regimes)) Sema does not see that a member call panics. A panic result that such a call would discard is rejected by the backend.

## Generators

A generator has a panic set like any function: declared, or inferred from its body. A call of a generator returns the generator and never an error. The error surfaces where the generator is resumed.

A generator whose set is declared returns a handle that carries it: a call of `fn f() panic(A, B) -> yield T` has the type `PanicYield<T, A, B>`, with the set in the canonical order of a panic result's. The handle is held in a variable or a field, passed as an argument and returned like any value. It is move-only, and dropping it destroys the generator. A call makes the handle and cannot panic; `try` around it catches nothing. A generator whose set is inferred (a bare `panic`) has no handle that carries it: its call is made in the header of a `for` loop and nowhere else.

A step of a generator is a call that may panic with the set of the generator. The steps are the turns of a ranged `for` that drives it, and a call of `next()` on a handle, which returns the next value as `T?` and may panic with the set of the handle. The loop drives a generator it makes (a record whose `op in` may panic, or a call of a generator function), or a handle it is given (a variable, a field, a call of a function that returns one). What leaves a step leaves the loop, or the call of `next()`, as a panic of the body it is in, under the rules of [Where nothing may leave](#where-nothing-may-leave) and [`try` and arms](#try-and-arms).

A `panic` in a generator, or an error that leaves a call in its body, ends the generator. The step that was running yields no value: the loop binds nothing and its body does not run again, and `next()` returns no value. A generator that panicked is never resumed: a later `next()` returns null and no error. The generator is destroyed when its handle is, or when control leaves the loop that made it, as it is when the loop ends or breaks, so its locals are destroyed and its `finally` bodies run exactly once.

A generator that cannot panic is unchanged by these rules.

SC116E marks the forms that are not supported:

| Form | Reason |
|---|---|
| a call of a generator whose set is inferred, anywhere but the header of a `for` | an inferred set has no handle type that carries it |
| a generator that may panic, used as a `fn` value | a `fn` type has no such generator |
| a `panic` generator that is an interface requirement or a `virtual` method | every implementation would have to give its error the same way |
| a generator whose panic set names a generic parameter | the error type differs per instance |
| a `panic` `eval` generator | it runs at compile time, where nothing may panic |

## Propagation

A call of a panicking function tests its result. On an error, the error goes to the innermost target: the dispatch of the innermost enclosing `try`, or the return of the function, widened to the function's set. A re-panic forwards the result that the error came in, so its original site is kept.

Evaluation order and short circuits are those of the source: a call under `&&`, `||` or in an arm of an `if` expression runs only on its branch.

`return x` and `panic x` of a whole local or of a by-value parameter move it when its type is a class. The local must be one that the body itself declares, and not `static`, `thread`, `const` or `eval`. A by-value `self` is read. Inside the body of a closure, a variable that the closure captures is read. `panic x` that is caught by a `try` in the same function copies, because the local lives on after the `try`. `panic Big(n)` constructs the payload in place, and each widening moves it once.

In a `try`, `catch e: E` tests for exactly `E`, with `e` a reference to the payload. A bare `catch e` takes what is left. With no bare arm, the leftover goes to the next target. Every exit from an arm (falling through, `return`, `break`, `continue`, `jump!`, a re-panic) destroys the error, so no path leaks the payload.

A panic leaves a function as a return does: `finally` bodies and destructors run in the reverse order of their declaration.

## C++ exceptions

Kairo code never throws. Panics and C++ exceptions meet in two places: a Kairo `try` can catch a C++ exception, and a C++ caller can turn a panic result into an exception ([Interop.md](Interop.md)).

### C++ exception arms

`catch e: cxx::...` whose type is a C++ type outside the set of the body is a C++ exception arm. It is never part of a set and never dead, and it is matched by the C++ rules for a handler. `panic e` of the binding of such an arm panics a copy of the caught object, as a new panic from that site. A bare `catch` catches panics only.

Coverage is lexical: a C++ call written anywhere inside the `try` is caught there. A call inside a Kairo callee is caught only if every frame between is `@unwind`, or the program is compiled with `-funwind`; a function marked `@no_unwind` lets no exception pass under either. An exception that no arm matches goes on to the caller. An exception that reaches a frame that does not let it pass terminates the program.

Without C++ exceptions (`-fno-exceptions`, or `--freestanding`, `--kernel-mode` or a target with no operating system, where they are off by default), a C++ exception arm is SC220E, with a fix-it that removes it and a note at the type.
