# Semantic checks

This document lists the checks of Sema that have no document of their own, and the solve of panic sets at the typed barrier. Their place in the order of phases is in [Pipeline.md](Pipeline.md#compilation-phases). A check reports and marks what it reported; it does not stop the compiler ([Pipeline.md](Pipeline.md#hard-stops)).

## Checks

### Attributes

Every attribute that is written on a declaration, a statement, an expression or a type either means something where it stands or is an error: unknown (SC145E), misplaced (SC143E), given a bad argument (SC144E), or not supported (SC116E). Some attributes have codes of their own, given with them.

`@relocatable` stands on a class, a struct or a union and takes no arguments, and the record must be relocatable ([Ownership.md](Ownership.md#lifecycle-facts)): SC356E on a record that is polymorphic, whose transfer constructors are deleted, or that holds a base or a field that is not relocatable, with a note at that base or field. A field whose type is a generic parameter is checked for each instance.

`@copy` or `@move` on a function with no `self` is SC143E. A `@move` constructor that only reads `other` is SC377W ([Ownership.md](Ownership.md#categories)).

`@export` is specified in [Interop.md](Interop.md).

### Type cycles

A type whose definition requires its own layout is SC002E. Only by-value edges count: value members, bases, the elements of a fixed array, the value of a nullable, the payloads of ADT variants, and generic arguments that are held by value. A pointer edge is satisfied by a forward declaration and does not count, and neither does a vector, map or set: an enum payload that holds one of its own enum keeps its elements out of line and has a finite size. A nullable holds its value in place, so `T?` inside `T` is a cycle. The diagnostic gives the path of the cycle: each step is an SC002N note, and a closing field typed exactly the record carries a `*` fix-it. A by-value edge to a record that is only ever forward-declared is SC227E.

A generic argument is a by-value edge only when the parameter it binds is held by value in the record's own layout, which is read from the fields of the generic record. So `class U { var b: Box<U> }` and `struct A { var t: (i32, A) }` are reported.

### Operator declarations

These declarations are errors, SC055E unless another code is given:

An operator that shadows one derived from `op <=>` is SC202W.

An `op []` that returns a safe `*T` or `*const T` is a place operator: a use yields the pointee as an lvalue, const if the pointer was, and `&a[i]` takes the pointer back. Any other result makes it a value operator, whose use is an rvalue.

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
- A `const fn` reads strictly its inputs: no read or write of a global or a static (an `eval` constant is a value, not memory); no dereference (`*p`, `p->x`, `p[i]` on a pointer); no read of a parameter that is passed by reference (`@inout`, `@move`, `self`, a `const` parameter of record type or of type-parameter type, a by-value parameter of a destructive class); no checked downcast; no volatile read. Any other by-value record parameter is allowed.
- A `@pure` function writes no memory: no write to a global or a static, and no assignment through a pointer, to a field of `self`, or to an `@inout` or `@move` parameter. It may read memory, except a volatile.
- Calls, for both: only of a `const fn`, of a `@pure` function (for `@pure`), of an `eval fn`, of a function of a file compiled earlier that inference proved const or pure, of a C or C++ function that carries the corresponding promise in its header, or of a builtin with no side effect. A user operator, an `op as`, a converting constructor, an implicit conversion through an `@implicit op as` and a `match` pattern that tests a record against a constant are calls and follow the same rule. A call through a function value and a call of an interface requirement are never allowed. An argument left to a parameter's default is an error.
- Memory that owns, for both: a type owns when its copy or its destructor is not trivial, as a string, a vector, a map, a record that holds one, or a type that depends on a generic parameter. Not allowed: a local of such a type, a value of one made by a call, a construction, a string literal, an f-string, a list, set, map or tuple literal, a variant construction or a conversion, or a by-value copy of an owning lvalue into a parameter. Reading a field of a by-value owning parameter is allowed.
- Paths that do not return, for both: no `assert`, no `unwrap!` and no asserting downcast; `crash!()` and a call of a `-> !` function are calls of functions that made no promise. A `panic` statement is allowed, since a panic is a return ([Panic.md](Panic.md)).
- Loops, for both: `for x in e` only over an integer range, a fixed array or a pack, and for a `const fn` not over a slice either.
- Also not allowed in either: `@cxx::new`, `@cxx::delete`, `@destroy`, `spawn`, `thread` and `await`.

A run-time check that the compiler inserts itself, such as the test of an integer division for zero, may stop the program inside such a function; it is allowed. The backend is told of a promise only for a function that is also proven to return: a function with a `while`, a `loop` or a call cycle keeps its checks, and its promise is not passed on.

With `-finfer-purity`, which is on by default, the same rules decide silently, for a function that made no promise, whether it keeps one ([Lowering.md](Lowering.md)). Inference leaves out more functions than the check does, among them functions that can panic, generic functions and methods of polymorphic classes.

### Allocator scope escapes

SC225W is reported when a pointer from an open `AllocatorScope` visibly outlives it: it is returned, stored to a static or `thread` variable, or stored to a variable declared outside the block of the scope, or through a pointer, a field or an index whose base is one, or through a parameter. The check is within one function and follows pointers only.

### Jumps in scripts

In a script, a top-level `jump!` whose path crosses the line of a deferred binding, forward or back, is SC238E at the jump, with notes at the binding and at the label ([ScriptMode.md](ScriptMode.md)).

### Closure captures

A closure captures its free automatic bindings; statics and globals are named and not captured. With no capture list, each is captured by copy, and a value of a MOVE type is moved in. Under `|*|` or `|const *|` each is captured by pointer. A named list captures as written. `self` is captured implicitly, as the pointer it is. A binding that an enclosing closure holds by pointer is that pointer inside, so an inner capture copies it or converts it.

One global is captured: a top-level `var` of a script that is used by a closure written in the top-level code is captured by copy, as a local is, when that closure and every closure around it ask for a copy. `|*|`, `|*x|`, `||` and a list that leaves it out keep it named in place. Inside a closure that copied it, the name is the copy.

A free binding that a named list or `||` leaves out is SC152E at its first use, with a note at its declaration and a fix-it that names it. A named function in a body that uses a local of the enclosing function is SC151E.

### Access

`pub`, `priv` and `prot` are enforced on what expression typing chose: every `.`, `->` and `::` step of a chain, the constructor that a construction selected, the fields that a named initializer fills, the nested types that a type path names, and the member operator that an operator expression or a cast selected. Top-level declarations reached from another file, through a module or named as a type, follow the same rule.

`priv` is the declaring file's, every function in it included. `prot` is the module of the declaring file, the tree under the nearest `module.k`, and, for a member, also the classes that derive from its class. An unmarked declaration is `priv`, or `prot` in a module. In the builtin and standard libraries the variables of a class are `priv` and everything else is `pub`. A violation is SC242E, with a fix-it to `pub` (none when the refusal is through a `derives` edge), and SC272W is added when a `prot` was refused only because its file has no `module.k`.

An `extend` is outside code and never a class that derives from anything: an `extend Derived` does not get the `prot` members of the base of `Derived` through `Derived`. It reaches them as any code does, from a file in the module of the file that declares the member. An extension counts as the class of its target only in the target's own file.

From a subclass in a file outside the module, a `prot` instance member is reached only through an object of the subclass's own kind (`self`, another object of that class, or of a class that derives it; never a bare `*Base` or a sibling), and a `prot` constructor only as a base initializer. The access rules of an imported C++ member are those of C++.

A `priv` or `prot` member implements an interface requirement only for an `impl` declared in its own file, on the record or on an `extend` there ([Interfaces.md](Interfaces.md#conformance-diagnostics)).

### Field defaults

The default of a field reads only fields that are declared before it (SC178E, which names both, with a note at the later one). A static field is never refused as a source. The initializer of a static reads no instance field (SC177E), and a static with no initializer needs a type that has a default (SC179E). In a generic record, a default that reads an earlier field is SC116E.

### Base initializers

`Base::Base(self, args)` is legal only as one of the leading statements of a constructor, for a direct or virtual base, with `self` first, and once per base. Any other call of a constructor by name is SC180E. A base with no default constructor (none declared, a deleted one, or only a transfer constructor) must be initialized by every constructor of a class that derives it (SC181E).

