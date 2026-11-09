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

### The const-self lint

`-Wconst-self`, which is off by default, reports SC273W "method 'm' never mutates 'self'; declare it 'const self'", with a fix-it that inserts `const`, and SC274W "'@inout' parameter 'p' is never mutated; declare it 'const'", with a fix-it that replaces `@inout` by `const`. The lint claims a method or a parameter only when every use of it is a known read; a call of a method that is itself a candidate counts as one once that method is settled. It considers a function with a body that the TU defines, and not: a generic function, a virtual method or an override, a requirement, an `ffi` function or one with a calling convention, a generator, an `async` or `eval` function, `main`, a `-> !` function, a `const` function, a transfer constructor, or a member of a `where` group or of an ADT. For a method it also leaves out a constructor, a destructor, an assignment operator, an out-of-line definition, a method of a record or extension that implements an interface, and a method outside a class, a struct or an extension. Library files are not checked. The SC274W fix-it edits only the declaration: the `&` of each call has to go as well.

### Patterns

A match that is not exhaustive is SC120E, in the statement form too, with an example of a value that no arm takes. An arm that can never match is SC121E, and such an alternative is SC122E. A match on a `T?` that answers null first is checked over its other arms as a match on `T` ([Nullables.md](Nullables.md#match)). Integer ranges can complete a type. Flags enums and imported C++ enums are open and need a `default`. A match on an `@open` enum that lists every variant is exhaustive, and a `default` after the variants is not dead: it is the arm that the values no variant names take.

### Allocator scope escapes

SC225W is reported when a pointer from an open `AllocatorScope` visibly outlives it: it is returned, stored to a static or `thread` variable, or stored to a variable declared outside the block of the scope, or through a pointer, a field or an index whose base is one, or through a parameter. The check is within one function and follows pointers only.

### Jumps in scripts

In a script, a top-level `jump!` whose path crosses the line of a deferred binding, forward or back, is SC238E at the jump, with notes at the binding and at the label ([ScriptMode.md](ScriptMode.md)).

### Closure captures

A closure captures its free automatic bindings; statics and globals are named and not captured. With no capture list, each is captured by copy, and a value of a MOVE type is moved in. Under `|*|` or `|const *|` each is captured by pointer. A named list captures as written. `self` is captured implicitly, as the pointer it is. A binding that an enclosing closure holds by pointer is that pointer inside, so an inner capture copies it or converts it.

A free binding that a named list or `||` leaves out is SC152E at its first use, with a note at its declaration and a fix-it that names it. A named function in a body that uses a local of the enclosing function is SC151E.

### Access

`pub`, `priv` and `prot` are enforced on what expression typing chose: every `.`, `->` and `::` step of a chain, the constructor that a construction selected, the fields that a named initializer fills, the nested types that a type path names, and the member operator that an operator expression or a cast selected. Top-level declarations reached from another file, through a module or named as a type, follow the same rule.

From a subclass in a file outside the module, a `prot` instance member is reached only through an object of the subclass's own kind (`self`, another object of that class, or of a class that derives it; never a bare `*Base` or a sibling), and a `prot` constructor only as a base initializer. The access rules of an imported C++ member are those of C++.

A `priv` or `prot` member implements an interface requirement only for an `impl` declared in its own file, on the record or on an `extend` there ([Interfaces.md](Interfaces.md#conformance-diagnostics)).

### Field defaults

The default of a field reads only fields that are declared before it (SC178E, which names both, with a note at the later one). A static field is never refused as a source. The initializer of a static reads no instance field (SC177E), and a static with no initializer needs a type that has a default (SC179E). In a generic record, a default that reads an earlier field is SC116E.

### Base initializers

`Base::Base(self, args)` is legal only as one of the leading statements of a constructor, for a direct or virtual base, with `self` first, and once per base. Any other call of a constructor by name is SC180E. A base with no default constructor (none declared, a deleted one, or only a transfer constructor) must be initialized by every constructor of a class that derives it (SC181E).

