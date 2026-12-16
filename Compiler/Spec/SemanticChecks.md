# Semantic checks

This document lists the checks of Sema that have no document of their own, and the solve of panic sets at the typed barrier. Their place in the order of phases is in [Pipeline.md](Pipeline.md#compilation-phases). A check reports and marks what it reported; it does not stop the compiler ([Pipeline.md](Pipeline.md#hard-stops)).

## Checks

### Attributes

Every attribute that is written on a declaration, a statement, an expression or a type either means something where it stands or is an error: unknown (SC145E), misplaced (SC143E), given a bad argument (SC144E), or not supported (SC116E). Some attributes have codes of their own, given with them.

`@relocatable` stands on a class, a struct or a union and takes no arguments, and the record must be relocatable ([Ownership.md](Ownership.md#lifecycle-facts)): SC356E on a record that is polymorphic, whose transfer constructors are deleted, or that holds a base or a field that is not relocatable, with a note at that base or field. A field whose type is a generic parameter is checked for each instance.

`@copy` or `@move` on a function with no `self` is SC143E. A `@move` constructor that only reads `other` is SC377W ([Ownership.md](Ownership.md#categories)).

A use of a `@deprecated` declaration is SC146W, except inside the deprecated declaration itself: a name, a member step, a type segment, an overload, a constructor, and an operator, binary, assignment or unary, with a subscript reported at its `[` and a conversion at the cast. There is one warning per position. A `@deprecated` `@copy` constructor has a second report, SC354W, for the copies that name nothing: a transfer of an lvalue (an initialization, a by-value argument, a field initializer, an assignment, a return of anything but a local or a by-value parameter), a tuple, list, set or map literal, a loop binder, the left operand of a derived binary operator, a yielded const place, and a by-copy capture of a closure. The copy may be that of the type itself, or reach the deprecated constructor through a base, a field, a tuple element, the value of a nullable or the element type of a container. The first note ends at the copied expression and carries a `.copy()` fix-it when the type has a public `copy(const self)` that returns the type. A copy of a value of dependent type is not reported.

`@export` is specified in [Interop.md](Interop.md).

`@unavailable("reason")` applies to a function (including a method, an extension member and a generic function), an `eval` constant, an enum variant or a field, and takes exactly one string literal. Every use of the declaration is SC396E at the use, with a note at the attribute. Uses inside any `@unavailable` declaration are not uses. A function may have no body, and no `@unavailable` function definition reaches the backend; a marked variant or field stays in its type's layout. It is ill-formed on a virtual method or an override. An `@unavailable` member satisfies no interface requirement. Inside an `eval if`, only the taken branch's declarations exist.

`@init_priority(N)` stands on a variable at file or module scope that is not `thread` or `eval`, and takes one integer literal (SC143E where it is misplaced, SC144E for any other argument). N is from 401 to 65534 in a program and from 102 to 399 in a library; any other N is SC395E, with a fix-it that replaces it with the nearest value in range. The effect is specified in [Linking.md](Linking.md#initialization-order).

`@layout(declared)` stands on a class, a struct or an enum with payloads, and `@layout(c)` on a struct only; either on a union, a plain enum or anything that is not a record is SC143E, and any other argument is SC144E. Both keep the declared order of the fields. `@layout(declared)` on a record with `ffi` linkage changes nothing and is SC001W. `@layout(c)` additionally requires every field to be trivial: its type is copied and destroyed as its bytes. A field whose type owns memory or has a destructor, or is an enum, array or nullable that holds one, is SC397E at the field with a note at the attribute. So is a field that holds by value a record the compiler stores in another order than declared, and a field whose type is a generic parameter, or an array or a type constructor of one: the attribute is judged where it is written, before any instance is known. A pointer is trivial.

Each field of a union must be trivial: its type is copied and destroyed as its bytes. A field whose type owns memory or has a destructor, or is an enum, array or nullable that holds one, is SC001E at the field, with a note at the type's declaration. A field whose type is a generic parameter is not judged at the declaration.

### Type cycles

A type whose definition requires its own layout is SC002E. Only by-value edges count: value members, bases, the elements of a fixed array, the value of a nullable, the payloads of ADT variants, and generic arguments that are held by value. A pointer edge is satisfied by a forward declaration and does not count, and neither does a vector, map or set: an enum payload that holds one of its own enum keeps its elements out of line and has a finite size. A nullable holds its value in place, so `T?` inside `T` is a cycle. The diagnostic gives the path of the cycle: each step is an SC002N note, and a closing field typed exactly the record carries a `*` fix-it. A by-value edge to a record that is only ever forward-declared is SC227E.

A generic argument is a by-value edge only when the parameter it binds is held by value in the record's own layout, which is read from the fields of the generic record. So `class U { var b: Box<U> }` and `struct A { var t: (i32, A) }` are reported.

### Operator declarations

These declarations are errors, SC055E unless another code is given:

- `===` or `=` declared at all, since neither is overloadable;
- both halves of a compound pair, `op +=` and `op +`;
- a default argument on an operator;
- an operand count other than one besides the receiver on an operator that takes one (`op []` included); `op ()` takes any number, zero included, and a call whose argument count matches no `op ()` overload is an ordinary overload-resolution error;
- a comparison or a containment `op in` that does not return `bool`, and an `op <=>` that does not return `Ordering`;
- a compound assignment with a result;
- `op ->` that does not return a safe `*T` or `*const T` (SC113E);
- `op []` that returns nothing, or that returns an `unsafe *T` (SC114E). An `unsafe *T` result of `op []` or of `op ->` is refused even when it is dependent;
- an operator that must be a member (`op []`, `op []=`, `op ->`, `op finally`) in an extension; `op as` may be declared in one;
- an `op panic` whose signature is not `const self` and `-> string` (SC201E).

An operator that shadows one derived from `op <=>` is SC202W.

An `op []` that returns a safe `*T` or `*const T` is a place operator: a use yields the pointee as an lvalue, const if the pointer was, and `&a[i]` takes the pointer back. Any other result makes it a value operator, whose use is an rvalue.

A type that declares `op []=` has a read form and a place form ([ExprTyping.md](ExprTyping.md#the-split-subscript)). The pair is held to these rules, each SC280E unless noted: `op []=` takes `self` and returns a `*T` or a mutable view `[T;]` (an `unsafe *T` is SC114E); the `op []` beside it returns a `*const T`, a value or a view, and never a `*T`; for one index type both forms name one element; a type that declares `op []=` inherits no place-returning `op []` from a base; and `op []=` is a member, never in an `extend` block and never free (SC055E). An `op []=` with no result is a setter ([ExprTyping.md](ExprTyping.md#the-setter-form-of-op-)). SC281W: a `var t = a[i..j]` binding that took the place form and is only read.

### Class allocators

A class cannot declare its own allocator: every `op new` and every `static fn op delete` is SC149E at its name, whatever its signature. A destructor written `fn op delete(self)` is S090E outside library files, with a fix-it to `finally` ([Ownership.md](Ownership.md#destruction-and-freeing)).

### Packs

Where a type pack, a pack parameter and a pack-expanded variant may appear is SC203E to SC207E. `@inout` or `@move` on a pack parameter is SC204E, with no fix-it.

### Shadowing

A local binding that shadows a local of an outer scope of the same type is R048W: that is what an intended assignment that introduced a new binding looks like. A binding of another type is the point of a rebinding and is not warned.

### Inferred nullables and pointers

SC226W reports a `var x = e` whose inferred type is nullable or a pointer when no shorthand says so ([Nullables.md](Nullables.md#declaration-shorthands)).

### Writes to a `for` binder

SC275W is reported on the first write to the binder of a by-value `for x in v` (an assignment or a compound assignment to `x` or to a field path of it, or `&x` passed to an `@inout` parameter) when no read of `x` follows it in the body: the write can only have been meant for the element. The note SC275N points at the binder, and where the loop accepts a `*x` binder the fix-it inserts `*`, giving `for *x in v`. A method call, a subscript, a `->` step or an argument counts as a read. A `&x` that is not for an `@inout` parameter, any use inside a closure, and a write in a nested loop that also reads `x` silence the warning. Not checked: `for *x`, `const` binders, binders with a written type, elements that are pointers, nullable pointers or C++ references, dependent types, integer ranges, packs and `eval for`.

### Hooks of a generic base

SC278W is reported on a method of a class that has the name and the parameter count of a hook that its generic base, of the form `B<C>`, declares and calls on the derived type, when no declaration of that name in the base matches the parameter types, the modes and the `self` constness of the method: the base keeps calling its own hook. `*T` and `unsafe *T` count as the same parameter type, and `*T?` as another. There are notes at the hook of the base and at the call, and a fix-it when only pointer safety, nullability or `const` differs. `@no_warn(SC278W)` silences it. Generic methods, operators and parameters of the base that depend on a type parameter are not checked.

SC001W is reported on a free function that has no body and no definition on its chain, when a function of the same name and parameter count with a body is declared in the same scope and differs from it only in pointer nullability or `const`, with every parameter mode equal. The two are overloads, so a call that picks the bodiless one has nothing to link to. A label marks each differing parameter, a note points at the definition, and a fix-it rewrites the parameter to the definition's type. A method, an operator, a generic, a variadic, an `inline` or `ffi` function, an imported function and a pair in sibling `eval if` branches are not checked. `@no_warn(SC001W)` silences it.

### The const-self lint

`-Wconst-self`, which is off by default, reports SC273W "method 'm' never mutates 'self'; declare it 'const self'", with a fix-it that inserts `const`, and SC274W "'@inout' parameter 'p' is never mutated; declare it 'const'", with a fix-it that replaces `@inout` by `const`. The lint claims a method or a parameter only when every use of it is a known read; a call of a method that is itself a candidate counts as one once that method is settled. It considers a function with a body that the TU defines, and not: a generic function, a virtual method or an override, a requirement, an `ffi` function or one with a calling convention, a generator, an `async` or `eval` function, `main`, a `-> !` function, a `const` function, a transfer constructor, or a member of a `where` group or of an ADT. For a method it also leaves out a constructor, a destructor, an assignment operator, an out-of-line definition, a method of a record or extension that implements an interface, and a method outside a class, a struct or an extension. Library files are not checked. The SC274W fix-it edits only the declaration: the `&` of each call has to go as well.

### Naming conventions

SC388W is reported on a declaration whose name breaks the convention of its kind: snake_case for variables, parameters, fields, pattern bindings, functions and methods; UPPER_SNAKE_CASE for constants, which are a `const` at file scope (a script's top level included), every `eval` binding and a generic value parameter; PascalCase for structs, classes, enums, unions, interfaces, type aliases and generic type parameters. A `const` local or field is a variable. The test is on ASCII letters only: a leading or trailing `_`, the `#` escape and digits are ignored, `T` and `HTTPServer` are PascalCase, and `N` conforms to both PascalCase and UPPER_SNAKE_CASE. The message names the kind, the convention and, when the respelling conforms and is not a C++ keyword, the conforming spelling.

Not checked: a constructor, an operator, `main`, an enum variant, a module, an override, a name C or C++ spells (an `ffi` declaration, an imported one, an `@export` function), a name a macro expansion makes, a parameter of an out-of-line definition (reported once, at the declaration), a constructor written in an extension (SC376E alone), a compiler-made declaration, and library code. `-A SC388` and `@no_warn(SC388W)` silence it; the warning is on by default.

The warning carries fix-its that rename the declaration and every name of the file bound to the same entity: uses, calls, member accesses, type names, explicit generic arguments, named arguments, initializer fields, the other declarations of it, the constructors of a renamed type, and the same parameter of the function's other declarations. The rename is all or nothing: no fix-it is attached when a same-spelled name has nothing bound to it (a dependent use in a generic body), a macro expansion made a use, an override has the same spelling, or the new spelling already names something else in the file. Other files are not edited.

### Patterns

A match that is not exhaustive is SC120E, in the statement form too, with an example of a value that no arm takes. An arm that can never match is SC121E, and such an alternative is SC122E. A match on a `T?` that answers null first is checked over its other arms as a match on `T` ([Nullables.md](Nullables.md#match)). Integer ranges can complete a type. Flags enums and imported C++ enums are open and need a `default`. A match on an `@open` enum that lists every variant is exhaustive, and a `default` after the variants is not dead: it is the arm that the values no variant names take.

### Return paths

SC104E is reported when the body of a function that returns a value can reach its closing brace, and SC105E for a `-> !` body. A call ends a path when its type is `!`, and a `match` ends one only when it is exhaustive and every arm does. What cannot be judged counts as ending the path, so that no second error follows the first.

### `const fn` and `@pure`

`fn f(...) const` and `@pure` are promises that the backend optimizes on without checking: a call whose result is unused may be deleted, and repeated calls may be merged, for a `@pure` function unless a store intervenes. A broken promise would miscompile silently, so each clause is checked, and every violation is SC200E.

- The function: it returns a value; it returns at all (it is not `-> !`); it is not `@unwind`; it is not `virtual`, an `override` or an interface requirement; it is not a generator or `async`; and its result type owns no memory. A function that takes by value a `@relocatable` parameter with a destructor, or a parameter that its body moves on, cannot make either promise. Where removing the written `const` or `@pure` is the fix, the fix-it does so.
- A `const fn` reads strictly its inputs: no read or write of a global or a static (an `eval` constant is a value, not memory); no dereference (`*p`, `p->x`, `p[i]` on a pointer); no read of a parameter that is passed by reference (`@inout`, `@move`, `self`, a `const` parameter of record type or of type-parameter type (a `const` pack is passed by value and is not one), a by-value parameter of a destructive class); no checked downcast; no volatile read. Any other by-value record parameter is allowed.
- A `@pure` function writes no memory: no write to a global or a static (a record's static field included), and no assignment through a pointer, through a field of C++ reference type, to `self` or a field of `self`, or to an `@inout` or `@move` parameter. It may read memory, except a volatile. `__builtin_copy` writes only the function's own storage: its destination is the address of a local, of an element of a local array, or of a field of a local reached by `.` steps; a step that names a static field or a field of C++ reference type does not qualify, since the first is static storage and the second is the object the reference refers to.
- Calls, for both: only of a `const fn`, of a `@pure` function (for `@pure`), of an `eval fn`, of a function of a file compiled earlier that inference proved const or pure, of a C or C++ function that carries the corresponding promise in its header, or of a builtin with no side effect. A user operator, an `op as`, a converting constructor, an implicit conversion through an `@implicit op as` and a `match` pattern that tests a record against a constant are calls and follow the same rule. A call through a function value and a call of an interface requirement are never allowed. An argument left to a parameter's default is an error.
- Memory that owns, for both: a type owns when its copy or its destructor is not trivial, as a string, a vector, a map, a record that holds one, or a type that depends on a generic parameter. Not allowed: a local of such a type, a value of one made by a call, a construction, a string literal, an f-string, a list, set, map or tuple literal, a variant construction or a conversion, or a by-value copy of an owning lvalue into a parameter. Reading a field of a by-value owning parameter is allowed.
- Paths that do not return, for both: no `assert`, no `unwrap!` and no asserting downcast; `crash!()` and a call of a `-> !` function are calls of functions that made no promise. A `panic` statement is allowed, since a panic is a return ([Panic.md](Panic.md)).
- Loops, for both: `for x in e` only over an integer range, a fixed array or a pack, and for a `const fn` not over a slice either.
- Also not allowed in either: `@cxx::new`, `@cxx::delete`, `@destroy`, `spawn`, `thread` and `await`.

A run-time check that the compiler inserts itself, such as the test of an integer division for zero, may stop the program inside such a function; it is allowed. The backend is told of a promise only for a function that is also proven to return: a function with a `while`, a `loop` or a call cycle keeps its checks, and its promise is not passed on.

A `const` array parameter, a record's static field and a field of C++ reference type are memory: reading one is not an input of a `const fn` (SC200E when written, and inference leaves the function at `@pure` at most).

With `-finfer-purity`, which is on by default, the same rules decide silently, for a function that made no promise, whether it keeps one ([Lowering.md](Lowering.md)). Inference leaves out more functions than the check does, among them functions that can panic, generic functions and methods of polymorphic classes.

### Calling conventions

Where `@preserve_most`, `@preserve_all` and `@preserve_none` may stand is SC134E to SC137E. A convention may not be on code that Kairo does not call itself (a constructor, a destructor, an operator, `main`, a generator, an `async` function, a closure, an `eval fn`); it must be the same across an override set; and every route that a call can take must know it. The conventions exist on x86-64 and AArch64; on another target one is SC137E. A function that C or C++ can see (an `ffi` declaration, or one that is not `priv` by its effective visibility) may carry none (SC136E).

An `override` whose parameter types differ from those of the base method, whose parameter passing differs (an override keeps that of the base method; a note at the base method says so), or whose `self` constness differs is SC150E, when the base has a virtual of that name and parameter count. A `const self` method over a virtual with a plain `self` is another method, and no `override` is written for it.

### Inlining

`@no_inline` and `@always_inline` stand on a function or a method; anywhere else either is SC143E, an expression other than a closure included (an attribute whose only target is a function, written before such an expression, is SC143E with a fix-it that removes it), and both on one function, on one declaration or on two declarations of it, is SC400E. Every declaration of a function carries `@always_inline` or none does, as for `inline` (R039E). In LLVM IR they are `noinline` and `alwaysinline`, on every declaration of the function.

Every call of an `@always_inline` function is inlined, so every call must be one that can be. Each of the following is SC401E, with a note at the attribute:

- the function has no body: an `ffi` declaration, a declaration that nothing defines, or an interface requirement;
- it is virtual, or it overrides a virtual method;
- it is a generator or an `async` function: a call makes the frame, and the body runs when the frame is resumed;
- a file other than its own can call it (it is an `ffi` function, or it is not `priv` by its effective visibility) and its body is not compiled into its callers: it must be `inline`, unless it is generic. `@always_inline` does not imply `inline`, because `inline` changes what the module exports; the fix-it writes it;
- a call path from its body comes back to it, directly or through other functions. The path follows the calls, operators and `for` loops whose function is known; a call through a function value, an interface requirement or a virtual slot is not followed;
- it is used as a value anywhere: passed, stored, or its address taken. Every use other than a call is reported, since a call through the value is indirect wherever the value goes.

### Overrides of a virtual method

The return type of an override is compared with that of the method it overrides: SC297E for a Kairo virtual, and SC294E for a C++ one. For a C++ virtual, a pointer to a record is left to the backend, a reference must match exactly, and `-> *T` is accepted over a `T&`. For a Kairo virtual the check accepts: the same type; a pointer, safe or unsafe on either side, to the same record or to one that derives from it, whose pointee is no more const or volatile than that of the base; and a pointer to the same type that is not a record, with the same qualifiers. It rejects any other value type, a value over `void` or the reverse, a pointer to an unrelated record, a nullable pointer to a derived record (`*D?` over `*B?`), and a pointee that is more qualified. The fix-it writes the return type of the base. A method that overrides without the word `override` is compared too. A return type that depends on a type parameter is checked per instance by the backend.

### Allocator scope escapes

SC225W is reported when a pointer from an open `AllocatorScope` visibly outlives it: it is returned, stored to a static or `thread` variable, or stored to a variable declared outside the block of the scope, or through a pointer, a field or an index whose base is one, or through a parameter. The check is within one function and follows pointers only.

### Unreachable code

SC003W is reported once per run of statements after one that ends the path, up to the end of the block or a `label!`. What ends a path is as in [Return paths](#return-paths), except that what cannot be judged falls through, so code that may run is never called dead. An infinite loop falls through only when a `break` leaves it. Dead match arms are SC121E. The top level of a script is checked as one block: a declaration between two runs of code is never part of a dead region.

### Jumps in scripts

In a script, a top-level `jump!` whose path crosses the line of a deferred binding, forward or back, is SC238E at the jump, with notes at the binding and at the label ([ScriptMode.md](ScriptMode.md)).

### `where` groups

Each `where` dispatch group ([TypeResolution.md](TypeResolution.md#deferred-eval-if-and-where-groups)) is judged as a whole. SC228E: a guard on an interface method, on an `unsafe` overload or on a declaration with no body; a group with no fallback; members that disagree on the return type, `const self`, `inline`, `-> !` or linkage. SC116E: a member that is virtual or an override, is in an extension, or is an operator, a constructor, an out-of-line definition, forward-declared, a generator or `async`, or that has a default argument or is variadic. The panic set of a group is the union of the sets of its members ([Panic.md](Panic.md#inference)). A `where` on an `eval fn` is SC187E ([Eval.md](Eval.md#eval-contexts)).

The members of a generic group are equal up to the names of their parameters. They must also agree on those names and on their bounds (SC228E), and two unguarded ones are R029E. A generic group with a pack parameter is SC116E.

Every guard is a run-time test, a guard on a type alone, such as `sizeof T > 8`, included. Guards that are conjunctions of comparisons of an integer parameter with a constant, and of `bool` parameters, are compared: one that is inside an earlier one is unreachable, one that meets an earlier one with neither inside the other overlaps, and one that never holds is empty, each SC229W. Guards that together cover every value are a fallback.

### Closure captures

A closure captures its free automatic bindings; statics and globals are named and not captured. With no capture list, each is captured by copy, and a value of a MOVE type is moved in. Under `|*|` or `|const *|` each is captured by pointer. A named list captures as written. `self` is captured implicitly, as the pointer it is. A binding that an enclosing closure holds by pointer is that pointer inside, so an inner capture copies it or converts it.

One global is captured: a top-level `var` of a script that is used by a closure written in the top-level code is captured by copy, as a local is, when that closure and every closure around it ask for a copy. `|*|`, `|*x|`, `||` and a list that leaves it out keep it named in place. Inside a closure that copied it, the name is the copy.

A free binding that a named list or `||` leaves out is SC152E at its first use, with a note at its declaration and a fix-it that names it. A named function in a body that uses a local of the enclosing function is SC151E.

### Access

`pub`, `priv` and `prot` are enforced on what expression typing chose: every `.`, `->` and `::` step of a chain, the constructor that a construction selected, the fields that a named initializer fills, the nested types that a type path names, and the member operator that an operator expression or a cast selected. Top-level declarations reached from another file, through a module or named as a type, follow the same rule.

`priv` is the declaring file's, every function in it included. `prot` is the module of the declaring file, the tree under the nearest `module.k`, and, for a member, also the classes that derive from its class. An unmarked declaration is `priv`, or `prot` in a module. In the builtin and standard libraries the variables of a class are `priv` and everything else is `pub`. A violation is SC242E, with a fix-it to `pub` (none when the refusal is through a `derives` edge), and SC272W is added when a `prot` was refused only because its file has no `module.k`.

An `extend` is outside code and never a class that derives from anything: an `extend Derived` does not get the `prot` members of the base of `Derived` through `Derived`. It reaches them as any code does, from a file in the module of the file that declares the member. An extension counts as the class of its target only in the target's own file.

An edge `derives priv Base` or `derives prot Base` narrows a member of the base reached through the derived class to the file of that class and, for `prot`, its subclasses and the module of that file. This is judged for a member reached through a value and for one named through the class by a `::` path, through an alias of the class or a class that derives it as well.

From a subclass in a file outside the module, a `prot` instance member is reached only through an object of the subclass's own kind (`self`, another object of that class, or of a class that derives it; never a bare `*Base` or a sibling), and a `prot` constructor only as a base initializer. The access rules of an imported C++ member are those of C++.

A `priv` or `prot` member implements an interface requirement only for an `impl` declared in its own file, on the record or on an `extend` there ([Interfaces.md](Interfaces.md#conformance-diagnostics)).

### Conditional extensions

A conditional extension ([Generics.md](Generics.md#conditional-extensions)) exists only in the files that declare its paths. When its own file does not declare them, the rest of that file is unconditional code, so a use of a member of the block from it is SC343E, with a note at the extension. The members of the block may use each other.

### Field defaults

The default of a field reads only fields that are declared before it (SC178E, which names both, with a note at the later one). A static field is never refused as a source. The initializer of a static reads no instance field (SC177E), and a static with no initializer needs a type that has a default (SC179E). In a generic record, a default that reads an earlier field is SC116E.

### Fields with no default

A class or struct that declares no constructor is built by its implicit default constructor or by braces, and a field with no initializer starts from its type's default. A field whose type has no default and no value to assume (an enum with payloads, a record with no default constructor, a tuple with such an element, an array of these) is SC371E at the record, once per field, with a note at the field and a fix-it that inserts ` = ...`. The record is then well-formed for the checks that follow: a local of the type, a construction, a base or a field of the type are not a second error. A field whose type has no value to assume (`bool`, a mask, a safe pointer `*T`, an array of those, or a record that declares no constructor and whose own fields are of these kinds) is not an error at the record: the implicit default constructor and braces that leave it out build the record with that field unset, and [Fields left unset](#fields-left-unset) follows it. A `const` field with no initializer stays an error at the use. A base that cannot be built from nothing is SC181E at a class that declares no constructor, and a local, a construction or a class deriving that class is not a second error. A class that declares no constructor and derives a base whose fields may stay unset takes those fields as its own: they are left unset and followed as [Fields left unset](#fields-left-unset) describes, and the base is not SC181E. A class that declares a constructor must still build such a base (SC181E). An instance of a generic record is judged by its own fields: when an argument leaves a field with no default and no value to assume, a use of `Box<Pay>()` is SC250E and `Box<Pay>{}` SC371E, each naming the field; an argument such as `bool` leaves the field unset. A record that is only forward-declared is SC227E at that edge, and a generic record is checked at its pattern with dependent fields not judged. A record that declares a constructor is checked per constructor (SC173E, SC179E, SC181E).

### Locals with no default

A local declared without an initializer starts from its type's default. A local whose type has none holds no object until a whole assignment (`x = e`) in its scope builds it. Reading it, passing it, capturing it, writing a part of it or calling `finally()` on it on a path that has not assigned it is SC179E at that use, with SC179N at the declaration. Paths join as they do for use after move ([Ownership](Ownership.md)): after a join the local holds an object only when every incoming path assigned it. A whole assignment reached where the local may hold an object destroys that object first; an exit on a path that never assigned it destroys nothing.

A local that nothing in its scope assigns is accepted and never holds an object; any use of it is SC179E at the use. A declaration that a later assignment cannot build is SC179E at the declaration: a static, a global, a `const`, the variable of a C-style `for`, a local of a constructor, of an `eval`, `async` or `finally` body or of a script's top-level statements, and a local assigned inside a `finally` body; and, when something assigns it, a fixed-size array or a record that is only forward-declared. A local with an initializer, or of a type with a default, is not affected.

### Fields left unset

A field of a local that its construction left unset (braces that leave it out, `R()` or `var r: R` of a record that declares no constructor, as [Fields with no default](#fields-with-no-default) describes) holds no value until a store to it (`r.f = e`) or a whole assignment that sets it. Reading the field, or anything that holds it, on a path that has not set it is SC179E at the read, with SC179N at the construction and at the field: a read of the field or of a part of it, a store through it when it is a pointer, a copy, a move or a pass of the record or of an enclosing field, its address, a method call on it, a capture, a return. Paths join as they do for [Locals with no default](#locals-with-no-default): after a join the field is set only when every incoming path set it. Other fields of the record are read freely. Only a local is followed this way: a value that leaves such a field unset anywhere else (an argument, a return value, the operand of `@create`, a global's or a field's initializer, the right side of a store through a pointer or into an element) is used whole where it is built, and is SC179E at the value. A global or a static of such a record type with no initializer is SC179E at its declaration. A record that declares a constructor follows [Constructor initialization](#constructor-initialization) instead.

### Base initializers

`Base::Base(self, args)` is legal only as one of the leading statements of a constructor, for a direct or virtual base, with `self` first, and once per base. Any other call of a constructor by name is SC180E. A base with no default constructor (none declared, a deleted one, or only a transfer constructor) must be initialized by every constructor of a class that derives it (SC181E).

### Constructor initialization

- A const field with no declared initializer is assigned on every path through each constructor, exactly once and never in a loop (SC172E, SC173E). One with an initializer is never assigned (SC172E), and outside a constructor of its own record no const field is assigned at all (SC171E).
- A field with no initializer whose type has no default (`bool`, an enum with payloads, a record with no usable default constructor, an array of those) is required in the same way. A C++ record has a usable default constructor when C++ can build it with no arguments: none found, an ambiguous or deleted one, a non-public one, and an aggregate whose implicit default constructor is deleted (a `const` or reference member, a member with no default) leave it without. Such a field is SC173E when a constructor leaves it out, and a local of the type with no initializer follows [Locals with no default](#locals-with-no-default).
- A one-dimensional array field of known length that is not const may be initialized element by element: `self.f[k] = e` with a constant `k`, every `k` from 0 to N-1 exactly once on every path, outside any loop, and before `f` or `self` is read (SC176E otherwise; an element that is left out is SC173E).
- An array field is assigned once: its one whole write in a constructor initializes it, on every path or on none (SC173E for some paths only), and a second whole write is SC071E.
- The bases are constructed before the constructor's own code runs, so a field of a base may be read, written whole or in part, and updated in place from the first statement. A const field or an array field of a base is no more assignable there than anywhere else.

The body of a constructor is read in two parts. The first part ends at the last top-level statement that initializes a required field. It runs before the object exists, so in it `self` appears only as `self.f = e`, as a read of a field that is already assigned on every path, or as a use of a field of a base; any other use, a method call on `self` included, is SC175E, and the part holds no `return` (SC174E). SC116E: a generic constructor; an expression-bodied constructor; `try`, `finally`, `label!` and `jump!` in the first part; a static or array local carried across the two parts; and an array field of arrays, or of generic length, initialized in place.

A record with a const field cannot be assigned member by member; a transfer constructor with a body still rebuilds it.

### Array indices

A builtin subscript on a fixed array of known extent whose index folds to a value that is negative or not below the extent is SC291E, at the index. An extent that is a generic parameter, an index that is not constant and a slice are not checked. A subscript that is proven in range (a constant index below the extent, or the binder of an enclosing `for i in lo..hi` whose bounds are constants within the extent and whose body never writes the binder) has no run-time check.

SC363E: `p + k` or `p - k` with a constant `k`, where `p` is `&a[c]` for a constant `c`, written in place or held in a local that nothing assigns or steps, that lands before `a[0]` or past one past the end.

### Kind bounds and bases

Beside `impl` and `derives` bounds ([Interfaces.md](Interfaces.md#conformance)), the kind bounds of each live instance are checked: for `T: class`, `struct`, `enum` or `union`, the argument must be a record declared with that keyword, else SC292E at the use, with a note at the bound and the instantiation chain. A dependent argument is left to the instance of the enclosing generic.

What a class `derives` must be a Kairo class, or a class or struct of an imported C++ header, that is not `final`. A primitive, an enum, a union, a Kairo struct, a pointer type, an interface (the message names `impl`) or a `final` class is SC353E at the edge, with a note at the declaration of the named type. An alias of a class, an instance, a dependent base, a base that is a type parameter and a `priv` edge are accepted. A forward-declared base is SC227E.

### Scoped allocators

`@set_scoped_allocator` ([NameResolution.md](NameResolution.md#scoped-allocators)) in any position but a function, a block, a class or a struct is SC143E. SC366E: arguments that are not one type, a function with no body or with an expression body and no return type, an `extend` (the fix-it removes the attribute), and a second attribute on one record. A `yield` inside a function or block that carries the attribute is SC367E, with a note at the attribute: a scope that stayed open across a suspension would be in effect for the caller. The check is lexical: a closure or function declared inside does not count, and a generator called inside a scope is accepted. The `A` of a class or struct must be an `ArenaAllocator` (SC162E).

### Unsupported constructs

A well-typed construct that the compiler cannot compile is SC116E:

- a ranged `for` over a vector, a set, a map or a string through the builtin fallback, without the `op in` of the type;
- `label!` and `jump!` in user code;
- a non-generic ADT enum whose payload's lifecycle is not known until instantiation;
- an initializer on a field of array type that is not a list literal;
- a ranged `for` over an array whose length is a generic parameter;
- `spawn` and `thread` expressions;
- a call through a pointer to an interface;
- an `eval { }` block in a function body;
- destructuring a struct by field name, `var {a, b} = s`;
- an attribute on an expression other than the allocation attributes;
- an `eval for` directly in a module or class body;
- a generic closure, `fn <T>(x: T)`, other than the initializer of a local `var` or `const` with no written type that the declaring body calls by name; at file scope, as an argument or a value, with bounded or value parameters, or inside a generic function or another generic closure it is SC116E;
- a function or a type declared in a body that names a generic parameter of a declaration around it;
- an `extend` in a body;
- an `ffi` block in a function body, a context binding (`x as var r { }`), a `test "name" { }` block, and a pack expansion over a pattern (`Box<T>...`) in the type of a pack parameter or in a type argument;
- a match test that cannot be compiled.

A file-scope `eval { }` block is accepted. A plain enum declared generic is SC197E. An interface written where the type of a value goes (the type of a variable, a parameter, a field or a return, an element or a generic argument of one, a generic argument in an expression, the operand of `sizeof` or `alignof`) is SC332E: an interface is a set of requirements and has no values of its own. A pointer to a `virtual interface` is SC116E, and a pointer to a plain interface is SC332E.

### Flag gates

The flags that turn a language feature off (`--no-unsafe`, `--no-fp`, `--no-ffi`, `--no-cxx`, `--no-yield`, `--no-modules`) make a use of the feature SC198E, and a declaration that exceeds a `--cmax-*` limit is SC199E ([Driver.md](Driver.md)). `--no-cxx` refuses an `ffi` block or import whose language is C++, in any spelling; `ffi "C"` stays legal. Only the program's own files are checked.

### Field order

OPT003W is reported on a struct, a class or the payload of an enum variant whose declared field order leaves padding that the same fields ordered by alignment, then size, widest first, would remove. The warning gives the size as written and as reordered, and the note OPT003N lists the order; fields that tie keep their order, and behind an enum tag the narrowest-first order is suggested when it is smaller. An enum payload is reported only when reordering lowers the widest payload of the enum. Not reported: unions, `@packed` or `@align` records or fields, `ffi` and imported records, generic records, classes with a base or a virtual method, records with a field of unknown size, and library code.

### Structs

A struct is its fields. Copy, move and destruction of a struct are memberwise and run no code of the struct's own, so a struct or union body that declares `@copy`, `@move` or `op finally`, in a visibility group too, is S110E, and so is an `op finally` in an `extend` of a struct. `derives` on a struct is S111E, `virtual` or `override` on a struct, a union or a member of one is S112E, and `final` is S113E. The members of a struct are `pub` wherever it is declared; `priv` or `prot` on one is S114W outside a library.

A struct whose fields are stored in another order than declared, or that holds such a struct by value at any depth, is SC394E at a parameter or the return type of an `ffi "c"` function, by value or through a pointer, with a note at the struct and a fix-it that adds `@layout(declared)`. The check runs in library code too. A struct keeps its declared order when it is `ffi`, `@packed`, `@align`, `@layout(declared)` or `@layout(c)`, or holds a field with a constructor or a destructor.

Braces build a struct field by field whatever constructors it declares, and no constructor runs: a field the braces leave out takes its default, or is SC371E when its type has none. Braces on a class that declares a constructor are SC088E. A struct that declares a constructor and has an array field whose length is a value parameter is SC116E at the braces.

A struct whose head lists `impl Eq`, `impl Hash` or `impl Ord` and declares no member for it is given one over its stored fields, in declared order and skipping static fields: `op ==` for `Eq`, and for `Hash` unless `Ord` or a written `op <=>` supplies equality; a lexicographic `op <=>` for `Ord`; and `hash`, which feeds each field to the one hasher, for `Hash`. A member of the same kind written in the body, or in an `extend` (for `hash`), replaces the given one. The given members are public, and are checked as members the program wrote. A field whose type does not implement the interface is SC398E at the field with a note at the `impl`, and the given members are then left without bodies so that nothing else is reported; a pointer field under `Hash` is SC398E. A field whose type depends on a generic parameter is judged for each instance. When the program writes `op ==` or `op <=>` and the compiler would still give a `hash` or `<=>` from every field, the given member would disagree with the written one, and it is SC399E at the `impl` with a note at the written member. A class is given none of these members.

### Program handlers

A program may define one handler of each kind. `@oom_handler` marks the function called when an allocation that does not report failure gets no memory. `@crash_handler` marks the function a crash calls with the message bytes and the exit status. `@signal_handler` marks the function called in place of raising a signal the program raises itself.

A handler is a free function defined in the program, with a body at file scope. It is not generic, not `eval` or `async`, cannot panic or unwind, carries no `@export`, and is not the entry point. Its signature is fixed: `(size: usize, align: usize) -> !` or `-> bool` for `@oom_handler`; `(msg: *const u8, len: usize, code: i32) -> !` for `@crash_handler`; `(msg: *const u8, len: usize, signal: i32) -> !` for `@signal_handler`. Another signature is SC389E. A second handler of one kind is SC390E.

An `@oom_handler` that returns true has the allocation tried again; false continues to the default out-of-memory path. The handler runs before the function `set_oom_handler` installed. Without an `@oom_handler` a failed allocation crashes, and the optimizer may still remove an unused allocation; with one, a failed allocation retries.

A handler's body, and every Kairo function body it reaches through calls, operators and `for` iteration, must not call a function already on the call path and must not allocate. A crash reached from a `@crash_handler`, and a raised signal reached from a `@signal_handler`, count as recursion. Each is SC391E. A call whose body cannot be read (a C or C++ function, a function value, a virtual function, an interface requirement) is SC391W when the calling function is the program's own.

On a target with no operating system, the same reachability is computed from the entry point. If the program can run out of memory, crash or raise a signal and defines no handler of that kind, the result depends on the link: with no runtime linked it is SC392E; with a runtime that supplies the default it is SC392W. A hosted target reports neither. On UEFI and on x86 with no operating system the target's runtime supplies the default under `--freestanding` too: the crash output of the os layer is linked when the program uses it, and a handler the program defines replaces it. `--no-oslib` removes that runtime, and the program then needs a `@crash_handler` (SC392E), as does any other target with no operating system and no such layer. A UEFI program enters at `efi_main`, which this check does not read. An `@oom_handler` that may return, in the entry file, makes each allocation a crash for this check. The check runs only when the compilation sees the entry point and is not compile-only.

### Checks specified elsewhere

Expression typing is in [ExprTyping.md](ExprTyping.md); lifecycle facts and moves in [Ownership.md](Ownership.md#copy-and-move); conformance in [Interfaces.md](Interfaces.md#conformance); panic effects in [Panic.md](Panic.md#effect-sets); and `eval` contexts in [Eval.md](Eval.md#eval-contexts).

## Effect propagation

The panic set of every function and closure declared with a bare `panic` is inferred; what a set contains, and how a call reads the set of its callee, is in [Panic.md](Panic.md#effect-sets). The sets of one import group are solved together at the typed barrier ([Pipeline.md](Pipeline.md#the-typed-barrier)), round after round until no set grows. With no import cycle the group is one TU, and the sets of its callees are already final.

A recursion at ever larger type arguments, `f<Box<T>>` inside `f<T>`, would add a deeper type each round. Past a nesting limit the set of the function is treated as unknown, and the function is reported ([Panic.md](Panic.md#generic-bodies), SC216E).

A set that cannot be known adds nothing to its caller: a callee in a TU that stopped before it was typed, an undefined prototype with a bare `panic`, or a callee that is not supported.
