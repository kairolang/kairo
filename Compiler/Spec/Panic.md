# Panic

Document identifier: KS-ERR-0001  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: PANIC  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Panic, try / catch and the crash family

This page specifies how the compiler checks and compiles `panic`, `try` and `catch`, and the crash family. The language reference defines what these constructs mean to a Kairo program, on its pages about panics and about C and C++ exceptions.

A panic is a returned value. A function that can panic returns a tagged result. Every call site tests the result, and either continues with the value or hands the error on. Nothing unwinds.

KS-FFI-0001 1.0-w01 specifies what a C++ caller sees of a panicking function.

## 3 Requirements

### 3.1 Model

#### 3.1.1 The result type

PANIC-1 The result of a panicking function is an ADT enum of the builtin library. The enum has one `Ok` variant that holds the value, and one `Err` variant per error type.

PANIC-2 A function that is marked `panic` returns the result over its declared return type `T` and its final set, when that set is not empty. `T` can be `void`.

PANIC-3 A function with an inferred set that is empty returns plain `T`.

PANIC-4 User code never names the result type. A written `Panic<...>` is `SC116E`, with a note at the declaration.

PANIC-5 A panic result held in a variable is `SC116E`, with the message "a stored panic result".

PANIC-6 The `Err` variants use the pack-expanded variant form `V { ... }...`. The form gives one variant per element of a pack, and the payload type tells the variants apart.

PANIC-7 The form of PANIC-6 is a general language feature. It is allowed on the last variant only, and it has no niche.

PANIC-8 The compiler removes equal elements of the pack of PANIC-6 where the type is formed.

PANIC-9 When no payload has an alignment of more than 8 bytes, a result is 8 bytes larger than the widest of `T` and the error types. The sum is rounded to its alignment.

PANIC-10 A payload with a larger alignment moves the payloads to that alignment.

PANIC-11 On x86-64 SysV, a result is returned in two registers only while every payload is at most 8 bytes. One wide error type therefore moves every function that returns that set to a return in memory.

PANIC-12 The remark `OPT002R` reports the return in memory of PANIC-11 where the set is first formed in a translation unit. It names the widest payload.

PANIC-13 The compiler gives no remark for these:

a. A set that is first formed in a file of the builtin library.

b. A set with an element that has no identifier.

c. A result whose size the compiler does not compute during checking.


PANIC-14 An error type larger than 8 bytes in a set of PANIC-12 is `SC001W` at the same place. A note stands at the declaration of the type. The exclusions of PANIC-13 apply here too.

#### 3.1.2 Canonical sets

PANIC-15 A panic set is canonical. The compiler removes duplicates and puts the elements in one order.

PANIC-16 The results over `A, B`, over `B, A` and over `A, B, A` are one type, however the set is reached. An inferred set never depends on the order of the statements.

PANIC-17 Each error type has an identifier that every translation unit agrees on.

PANIC-18 These have no identifier:

a. A dependent type.

b. A reference.

c. An interface.

d. The type `!`.

e. A type with a value that only the backend computes.


PANIC-19 A type of PANIC-18 that is not dependent is no error type. It is `SC212E` where it is panicked, caught or declared in a set.

PANIC-20 A set that names a type with no identifier keeps its written order. A set that names a type parameter is ordered per instance.

PANIC-21 Two different types with one identifier cannot share a set. Such a set is `SC223E` where it is formed, with a note at each type.

PANIC-22 One type written twice is one element and never a collision.

#### 3.1.3 Sites

PANIC-23 A panic result records the `panic` statement that raised the error. The record is set at the `panic` and is never rewritten. Propagation, widening and a re-panic keep it.

PANIC-24 The identifiers of sites are unique within a translation unit. The identifiers of different translation units can collide, which affects messages only.

PANIC-25 Sites that print the same location share an identifier.

#### 3.1.4 Error types

PANIC-26 Any type can be an error type, when it is movable and a complete value type.

RATIONALE: An error is returned and propagated by value.

PANIC-27 These are not complete value types:

a. A reference.

b. The type `void`.

c. A Kairo record without a definition.


PANIC-28 The compiler checks PANIC-26 at these places:

a. At every `panic`.

b. At every element of the declared set of a function.

c. At every `catch` filter that does not name an imported record.


PANIC-29 A violation of PANIC-26 at a place of PANIC-28 is `SC212E`, with a note at the type.

PANIC-30 The declared set of a `fn` type is not checked against PANIC-26.

PANIC-31 C++ types are ordinary payloads.

PANIC-32 The operator `fn op panic (const self) -> string` is optional and gives the human-readable message. The program uses it only when an error is displayed. Raising, propagating, widening and dispatching an error never call it.

KS-FFI-0001 1.0-w01 specifies the display of an error to a C++ host.

PANIC-33 The operator of PANIC-32 shall take no parameters. A `self` that is not `const` is an error, with a fix-it that inserts `const`.

PANIC-34 An `extend` can give a type `op panic` under the ordinary rules of extensions.

### 3.2 Effect sets

#### 3.2.1 The panic set of a function or closure

PANIC-35 Every function and closure has a panic set. The *panic set* holds the error types that can leave the function or closure.

#### 3.2.2 Inference

PANIC-36 The set of a body that is marked with a bare `panic` is inferred from what can leave it, as table 1 lists in 3.2.2.

TABLE 1. What a source adds to an inferred set

| Source | Adds |
|---|---|
| `panic X` | the type of `X` |
| a call of a panicking function | the types of PANIC-37 |
| `panic e` of the binding of a typed arm | the type of that arm |
| `panic e` of the binding of a bare arm | what the `try` body left after the typed arms |
| `panic e` of the binding of a C++ exception arm | the C++ type of the arm |

PANIC-37 A call of a panicking function adds the set of the callee, less what the arms of the enclosing `try` statements catch.

PANIC-38 The `panic e` of a C++ exception arm adds its type as a new panic from this site.

PANIC-39 In this clause, a call is anything that typing resolved to a function:

a. A call or a constructor call.

b. A user-defined operator: unary, binary, assignment, subscript or cast.

c. The `op in` of a ranged `for`.

d. A call through a `fn` value, which adds the set of its type.


PANIC-40 The forms `unwrap!`, `assert`, `crash!` and the asserting downcast add nothing (see 3.7).

PANIC-41 The set of a `where` group is the union of the sets of its members. Each member keeps its own contract.

#### 3.2.3 Declared sets

PANIC-42 The specifier `panic(E1, E2)` fixes the set of a function. Its elements resolve in the scope of the declaration, as the parameters of the function do.

PANIC-43 The compiler does not diagnose duplicates in a declared set, because the canonical set removes them.

PANIC-44 A declared set with an empty list is `S055E`.

KS-SYN-0001 1.0-w01 specifies the syntax of a declared set.

PANIC-45 A set shall be declared where the set is a contract, and where there is no body to infer it from. A bare `panic` there is `SC218E`.

PANIC-46 Table 2 of 3.2.3 lists the positions of PANIC-45.

TABLE 2. Positions that require a declared set

| Position | Reason | Fix-it |
|---|---|---|
| a `fn` type | it has no body | none, and a note says so |
| an interface requirement | it has no body and is the contract for conformers | none, and a note says so |
| a `virtual` method | it is the contract for overriders | the fix-it of PANIC-47 |
| a closure | readability | the fix-it of PANIC-47 |

PANIC-47 For a `virtual` method or a closure with a body, the fix-it writes the inferred set, or removes `panic` when the set is empty. A method with no body has no fix-it.

PANIC-48 An `override` can infer its set.

PANIC-49 The set of an override shall be within that of the base method. The base method is matched by name or operator symbol, arity and parameter types, nearest base first.

PANIC-50 An override that panics of a method that does not panic is judged by PANIC-49, with an empty set for the base method.

PANIC-51 The set of a method of a declared conformer shall be within that of the requirement.

PANIC-52 A structural conformance is held to PANIC-51 at the use of the instance, once per conformance in each translation unit.

PANIC-53 A violation of PANIC-49 or of PANIC-51 is `SC208E`. The fix-it adds the missing types to the set of the base method or of the requirement.

PANIC-54 The compiler offers the fix-it of `SC208E` only when the set to change is declared, is not imported and names no type parameters.

PANIC-55 A structural conformer keeps its own result type. Where that type differs from the result of the requirement, a call through the bound converts it (see KS-GEN-0004 1.0-w01 3.2).

PANIC-56 A method that meets two requirements with different sets is `SC116E`. A method that meets a base method and a requirement with different sets is `SC116E` too.

PANIC-57 The set of a base method or of a requirement is read with the parameters of a generic base or interface substituted.

PANIC-180 A `match` pattern on a record calls its `op ==`. Where that operator can panic, the pattern is `SC116E`. A call of a panicking `op ()` on a value is checked, caught and propagated as any call is. A Kairo panic returned through a C++ `auto` function is an error.

#### 3.2.4 The fn type

PANIC-58 The panic set is part of the identity of a `fn` type.

PANIC-59 A `fn` value converts to a `fn` type under three conditions together:

a. The signature is the same.

b. The calling convention is the same.

c. The set of the target contains the set of the value.


PANIC-60 Under PANIC-59, a function that does not panic converts to any panicking `fn` type.

PANIC-61 A failed conversion is `SC028E`, and the types in the message print their sets.

PANIC-62 The value type of a function carries its declared set.

PANIC-63 A function with a bare `panic` that is used as a value is `SC219E`, with a fix-it that writes its inferred set.

RATIONALE: The value type of a function is fixed during typing, before the set is solved.

#### 3.2.5 Where nothing can leave

PANIC-64 Each kind of body fixes what can leave it, as table 3 lists in 3.2.5. The compiler reports a site whose leftover is not allowed at the site, with a note at the origin of the call chain.

TABLE 3. What can leave a body

| Body | Can leave | Otherwise |
|---|---|---|
| a function or closure without `panic` | nothing | `SC221E` |
| a declared `panic(...)` | the declared set | `SC221E` |
| a bare `panic` | its inferred set | no error |
| `main`, and the top level of a script | nothing | `SC221E` |
| a default value of a field or of a parameter | nothing | `SC221E` |
| a constructor or a destructor | nothing | `SC221E` |
| the initializer of a global or of a static field | nothing | `SC222E` |

PANIC-65 The fix-it that handles a call writes `try <call> catch => crash!()`.

PANIC-66 For a function or closure without `panic`, the fix-its mark it `panic`, or at a call give the text of PANIC-65.

PANIC-67 For a declared set, the fix-it adds the type to the list.

PANIC-68 The inferred set of a bare `panic` holds every leftover by construction.

PANIC-69 For `main`, the message is "a panic cannot reach 'main'". For the top level of a script, it is "a panic cannot reach a script's top level". The fix-it of PANIC-65 is the only one.

PANIC-70 A `try` is allowed in a default value of a field or of a parameter.

PANIC-71 For a constructor or a destructor, the fix-its write the `try` and the `crash!()`. For a constructor, the note says that fallible construction is a static factory.

PANIC-72 The initializer of a global or of a static field holds no panicking site and no `try` at all.

PANIC-73 A local `static` belongs to its function.

PANIC-74 The globals of a script are initialized in `main`, so they follow the row of `main` in table 3 of 3.2.5.

KS-SYN-0005 1.0-w01 specifies the globals of a script.

PANIC-75 Neither a constructor nor a destructor ever adds to the set of a caller.

PANIC-76 Table 4 of 3.2.5 lists the declarations on which `panic` is reported.

TABLE 4. Declarations on which `panic` is reported

| Declaration | Code |
|---|---|
| `fn main() panic` | `SC213E` |
| `panic` together with `-> !` | `SC214E` |
| `panic` on a constructor or on the destructor | `SC215E` |
| `panic` on an `@implicit op as` or on `op panic` | `SC215E` |
| an inferred set on a function of PANIC-79 | `SC217W` |

PANIC-77 An `@implicit op as` and `op panic` run with no call written.

PANIC-78 The fix-it of `SC215E` on a constructor or on the destructor removes the `panic`.

PANIC-79 The code `SC217W` applies to a `pub` function in a file of the program itself, in a library build (`--shared`). The fix-it writes the set.

#### 3.2.6 Arms of a try

PANIC-80 The compiler routes the set of each site outward through the enclosing `try` statements, innermost first.

PANIC-81 A panic inside an arm is outside the `try` of that arm.

PANIC-82 Each typed arm discharges exactly its type, and a bare `catch` discharges the rest. What is left goes to the next `try` or to the body (see 3.2.5).

PANIC-83 Sets have no subtyping, and an element is an exact type. The arm `catch e: Base` does not catch a `Derived` error, and a set that holds both has two elements.

PANIC-84 A typed arm whose type the body cannot raise is dead. It is `SC210W`, with a fix-it that removes it, also when nothing in the body can panic.

RATIONALE: PANIC-84 is a warning, so an error can be removed from the set of a callee without breaking the callers that catch it.

PANIC-85 The statement `panic e` of the binding of an arm is a re-panic. The program forwards the error as it came in, with its original site.

PANIC-86 The binding of a bare `catch e` is the error over what the typed arms left.

PANIC-87 Two typed arms for one type are `SC209E`, with a note at the first.

PANIC-88 An arm after a bare `catch` is `SC240E` in the statement form and `S054E` in the expression form.

PANIC-89 A C++ type outside the set makes a C++ exception arm (see 3.6.2). A C++ type in the set makes a panic arm.

PANIC-90 An expression arm can leave with `=> return [v]`, `=> break [label]` or `=> continue [label]`.

PANIC-91 An arm of the type `!` is executed as a statement and is never stored as the value of the arm. A `crash!()` and a call of a `-> !` function are such arms.

#### 3.2.7 The solve

PANIC-92 The compiler solves the sets of every function and closure with a bare `panic` together, to a fixpoint over the call graph.

PANIC-93 The solve of PANIC-92 terminates, because sets only grow and are bounded by the types that the bodies name.

PANIC-94 The solve runs when every translation unit of an import cycle has finished typing (see KS-TLC-0009 1.0-w01 3.3.2).

PANIC-95 The sets of these callees cannot be known:

a. A callee whose translation unit stopped before it was typed.

b. A callee that is not supported.


PANIC-96 A call of a callee of PANIC-95 adds nothing and is never reported, so one failure does not cascade.

PANIC-97 Messages name sets in the canonical order.

#### 3.2.8 Generic bodies

PANIC-98 The compiler computes the set of a generic body once, at its definition, as any other set. Nothing is inferred per instance.

PANIC-99 The set of a generic body is the union of these:

a. What the body raises.

b. The sets of its concrete callees.

c. The declared sets of the bound requirements that it calls.


PANIC-100 The set of a generic body can name the type parameters of the body. The statement `panic x` with `x` of type `T` adds `T`.

PANIC-101 A call reads the set of its callee at the call, with each type parameter substituted. Table 5 of 3.2.8 lists where the set is read.

TABLE 5. Where the set of a callee is read

| Callee | The set is read at |
|---|---|
| an interface requirement | the interface instance of PANIC-102 |
| a generic function | the arguments of the call |
| a method of a generic record | the receiver of PANIC-104 |
| a callee that is still unbound | the callee itself, as the set is written |

PANIC-102 The set of an interface requirement is its declared set at the interface instance that declares it. A written qualifier names that instance. Without a qualifier, it is the first bound of the receiver that declares the requirement.

PANIC-103 The set of a requirement can name the parameters of its interface.

PANIC-104 The receiver of a method is written as `r.m()`, `r->m()` or `self`, or is a derived class through its bases.

PANIC-105 A set that names a parameter that the call does not bind adds nothing and is `SC116E` at the call.

PANIC-106 A set element that is nested deeper than 48 levels through record arguments and pointees is `SC216E` at the function. The note says that a declared set bounds it.

A recursion at ever larger arguments gives such an element.

PANIC-107 An arm that is dead at the definition is dead at every instance.

PANIC-108 Two typed arms can name one type only at an instance. They are `SC209E` at the use of the instance, with the chain of instantiations as notes. An example is `catch e: T` beside `catch e: A` with `T` bound to `A`.

PANIC-109 The compiler reports a collision of identifiers in the set of an instance at the use of the instance, as `SC223E`.

PANIC-110 The compiler checks a generic member of a generic class per instance, with the parameters of the class left unbound.

#### 3.2.9 What is not supported

PANIC-111 The code `SC116E` marks what panics do not cover:

a. A generic closure.

b. A `fn` type whose set names a generic parameter.

c. An `async` function or closure.

d. A generator that can panic, in one of the forms that 3.3 lists.

e. A stored panic result.

f. A `for` over a panicking `op in` that is not a generator.

g. A match pattern or an `===` through a panicking `op ==`.

h. A panicking place `op []`, and a panicking `op as`.

i. The panic set of an interface requirement that names `Self`.

j. A pack-expanded variant that is constructed or matched at a dependent type.


RATIONALE: Item b stands because deduction never reads the effect of a `fn` type.

PANIC-112 In a generic closure and in an `async` body, the compiler reports every panicking site, caught or not.

PANIC-113 A panicking requirement whose result names `Self` is accepted, static or not. The result of a conformer is that of the requirement with `Self` replaced by the conformer.

The match of PANIC-113 is the one for a requirement that does not panic.

PANIC-114 In an unchecked generic body (see KS-GEN-0002 1.0-w01 3.1.2), the compiler does not see that a member call panics. The backend rejects a panic result that such a call would discard.

### 3.3 Generators

PANIC-115 A generator has a panic set as any function has. The set is declared, or it is inferred from the body.

PANIC-116 A call of a generator returns the generator and never an error. The error surfaces where the generator is resumed.

PANIC-117 A generator whose set is declared returns a handle that carries the set. A call of `fn f() panic(A, B) -> yield T` has the type `PanicYield<T, A, B>`, with the set in the canonical order of a panic result.

PANIC-118 A `PanicYield` that is written out names a set. Its errors in another order, or one of them twice, give the same type.

PANIC-119 The handle of PANIC-117 is held in a variable or a field, passed as an argument and returned as any value is. It is move-only, and dropping it destroys the generator.

PANIC-120 A call of a generator makes the handle and cannot panic. A `try` around the call catches nothing.

PANIC-121 An override of a generator that can panic returns the handle of the base method. A method of a declared conformer that meets such a requirement returns the handle of the requirement. Their steps therefore carry that set.

PANIC-122 A generator whose set is inferred, by a bare `panic`, has no handle that carries it. Its call is made in the header of a `for` loop and nowhere else.

PANIC-123 A step of a generator is a call that can panic with the set of the generator. The steps are these:

a. The turns of a ranged `for` that drives the generator.

b. A call of `next()` on a handle, which returns the next value as `T?`.


PANIC-124 A `for` loop drives a generator that it makes, or a handle that it is given. It makes one from a record whose `op in` can panic, or from a call of a generator function. It is given one by a variable, a field, or a call of a function that returns one.

PANIC-125 What leaves a step leaves the loop, or the call of `next()`, as a panic of the body that it is in. The rules of 3.2.5 and 3.2.6 apply to it.

PANIC-126 A `panic` in a generator ends the generator, and so does an error that leaves a call in its body.

PANIC-127 The step in which the generator panics yields no value. A loop binds nothing and its body does not run again, and `next()` returns no value.

PANIC-128 A generator that panicked is never resumed. A later `next()` returns null and no error.

PANIC-129 The program destroys a generator when its handle is destroyed, or when control leaves the loop that made it. Its locals are then destroyed, and its `finally` bodies run exactly once.

Control leaves the loop when the loop ends or breaks.

PANIC-130 A generator that cannot panic is unchanged by the rules of this clause.

PANIC-131 Two forms of a panicking generator are `SC116E`, as table 6 lists in 3.3.

TABLE 6. Forms of a panicking generator that are not supported

| Form | Reason |
|---|---|
| a call with an inferred set, outside the header of a `for` | no handle type carries an inferred set |
| a `panic` `eval` generator | it runs at compile time, where nothing can panic |

PANIC-132 A generator that can panic with a declared set can be used as a `fn` value. The type of the value returns the handle of PANIC-117. One with an inferred set is `SC219E` there.

PANIC-133 The declared set of a generator can name a generic parameter. A call then reads the set at its arguments.

### 3.4 Propagation

PANIC-134 A call of a panicking function tests its result. On an error, the error goes to the innermost target. The target is the dispatch of the innermost enclosing `try`, or the return of the function, widened to the set of the function.

PANIC-135 A re-panic forwards the result that the error came in, so its original site is kept.

PANIC-136 The order of evaluation and the short circuits are those of the source. A call under `&&`, under `||` or in an arm of an `if` expression runs only on its branch.

PANIC-137 The statements `return x` and `panic x` move `x` when its type is a class and `x` is one of these:

a. A whole by-value parameter.

b. A whole local that the body itself declares, and that is not `static`, `thread`, `const` or `eval`.


A returned local of a function that cannot panic follows OWN-49 (see KS-MEM-0002 1.0-w01 3.1.4).

PANIC-138 A by-value `self` is read and not moved by the statements of PANIC-137. Inside the body of a closure, a variable that the closure captures is read too.

PANIC-139 A `panic x` that a `try` in the same function catches copies `x`.

RATIONALE: The local lives on after the `try`.

PANIC-140 The statement `panic Big(n)` constructs the payload in place. A widening can move it.

PANIC-141 In a `try`, `catch e: E` tests for exactly `E`, with `e` a reference to the payload. A bare `catch e` takes what is left. With no bare arm, the leftover goes to the next target.

PANIC-142 Every exit from an arm destroys the error, so no path leaks the payload. The exits are these:

a. Falling through.

b. The statements `return`, `break` and `continue`.

c. A `jump!`.

d. A re-panic.


PANIC-143 A panic leaves a function as a return does. The `finally` bodies and the destructors run in the reverse order of their declaration.

### 3.5 Cleanup with finally

PANIC-144 A `finally` that is written directly after a `try` statement belongs to the `try`. It can stand on the closing line of the `try` or on a later line.

PANIC-145 The parser builds `try X catch Y finally Z` as `{ finally Z; try X catch Y }`. The body `Z` therefore runs on every way out of the `try` statement, and before the statement after it.

PANIC-146 A `finally` anywhere other than in PANIC-144 is the scope-exit statement. It is registered where it stands and runs when its block exits.

PANIC-147 A `finally` outside a function body is `SC239E`.

PANIC-148 The body of a `finally` shall hold none of these:

a. A `return`, a `yield` or a `panic`.

b. A `break` or a `continue` of a loop outside the body.


PANIC-149 A violation of PANIC-148 is `SC014E`. A closure inside the body is not restricted.

### 3.6 C++ exceptions

#### 3.6.1 Where panics and C++ exceptions meet

PANIC-150 Kairo code never throws a C++ exception.

PANIC-151 Panics and C++ exceptions meet in two places:

a. A Kairo `try` can catch a C++ exception.

b. A C++ caller can turn a panic result into an exception.


KS-FFI-0001 1.0-w01 specifies item b.

#### 3.6.2 C++ exception arms

PANIC-152 An arm `catch e: cxx::...` whose type is a C++ type outside the set of the body is a C++ exception arm.

PANIC-153 A C++ exception arm is never part of a set and never dead. It is matched by the C++ rules for a handler.

PANIC-154 The statement `panic e` of the binding of a C++ exception arm panics a copy of the caught object, as a new panic from that site.

PANIC-155 A bare `catch` catches panics only.

PANIC-156 Coverage is lexical. A C++ call that is written anywhere inside the `try` is caught there.

PANIC-157 An exception from a call inside a Kairo callee is caught only when every frame between is `@unwind`, or under `-funwind`.

PANIC-158 A function marked `@no_unwind` lets no exception pass, also under `-funwind`.

PANIC-159 An exception that no arm matches goes on to the caller. An exception that reaches a frame that does not let it pass terminates the program.

PANIC-160 Without C++ exceptions, a C++ exception arm is `SC220E`, with a fix-it that removes it and a note at the type.

PANIC-161 C++ exceptions are off with `-fno-exceptions`. They are off by default with `--freestanding`, with `--kernel-mode` and for a target with no operating system.

### 3.7 Crashes are not panics

PANIC-162 A crash ends the process at once. It joins no set, and no `try` catches it.

PANIC-163 The crash family is these:

a. `crash!()`.

b. A failed `assert`.

c. `unwrap!` on null.

d. A checked `as` into a closed enum that misses.

e. A script global that is read before its line ran.

f. The asserting downcast `p as *D`.

g. An integer division by zero.

h. An index of a slice or a string that is out of bounds.

i. A missing map key.

j. A call of `todo!()`.

k. `unreachable!()`.


RATIONALE: Errors of the programmer stay out of sets, because they would otherwise make every function that holds one `panic`.

PANIC-164 The compiler expands `crash!`, and its callee is the crash function of the library whatever names are in scope. A function or a local named `crash_with` is not called.

PANIC-165 A macro named `crash!` that the file declares or imports takes precedence.

PANIC-166 The macro `crash!` takes an optional message and adds no location.

PANIC-167 The messages of items c to f of PANIC-163 name what failed and the `file:line:col`.

PANIC-168 The messages of a division by zero and of a bounds check carry no location.

PANIC-169 A crash writes its message to standard error and raises `SIGABRT`. On Windows it exits with status 134 instead, and on WebAssembly it traps. A program that defines a `@handler(crash)` runs the handler instead. PANIC-170 to PANIC-173 state the exceptions.

KS-TLC-0013 1.0-w01 3.1.41 specifies program handlers.

PANIC-170 A failed `assert` writes its message to standard error and exits with status 134.

PANIC-179 The message of an `assert` is evaluated in the function that holds the `assert`. A `return`, `break`, `continue` or `yield` in it, or a call that panics, acts on that function, and the assertion then reports nothing. Nothing that the message assigns, tests or moves counts after the assertion.

PANIC-171 The os layer ends the crash family on the Unified Extensible Firmware Interface, and on x86, aarch64 and riscv64 with no operating system. This holds with `--freestanding` too, but not with `--no-oslib`, where there is no os layer and PANIC-173 applies. The message goes to the firmware console or the serial port. With a `@handler(crash)` in the program, the handler runs instead.

PANIC-172 After the message, the crash ends in one of these ways:

a. While boot services run, an application of the Unified Extensible Firmware Interface returns control to the firmware.

b. After boot services have ended, and on x86 with no operating system, the processor stops.

c. On aarch64 and riscv64 with no operating system, the program turns the machine off.


PANIC-173 A program with neither an operating system nor an os layer has no default. The flag `--no-oslib` leaves the os layer out. Such a program shall define a `@handler(crash)`, and without one it is `SC392E`.

PANIC-175 The asserting downcast `p as *D` requires a polymorphic source. Any other source is `SC025E`.

PANIC-176 The downcast of PANIC-175 is always `SC253W`, with a fix-it that inserts `?`. The checked form `p as *D?` is the recoverable one.

PANIC-177 Under PANIC-175, a null `p` stays null.

PANIC-178 The asserting form is `SC091E` in 2 cases. In both, the checked form, with `?` after the target, is accepted, and the backend checks it per instance. The cases are these:

a. The target pointee is a type parameter that no bound derives from the source pointee.

b. The source pointee is a type parameter that no bound derives from the target pointee.
