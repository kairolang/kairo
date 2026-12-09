# Name resolution

This document covers three steps of Sema: expansion, the surface rewrites that run before any name is bound; verification, the structural checks; and name resolution, the binding of every name head. Their place in the order of phases is in [Pipeline.md](Pipeline.md#compilation-phases).

## Expansion

Expansion rewrites the tree so that verification, name resolution and type resolution see one canonical form. It runs after import resolution. In order:

| Form | Effect |
|---|---|
| `@no_warn(CODE, ...)` on a declaration | a warning with one of those codes that the parser or Sema reports inside the declaration is dropped ([Diagnostics.md](Diagnostics.md#policy)) |
| a primitive's associated constant | becomes a literal ([Primitive limits](#primitive-limits)) |
| a C macro use `NAME!` | becomes a literal with the macro's value ([C macro uses](#c-macro-uses)) |
| an allocation attribute | becomes a call of a function of the builtin library ([Allocation attributes](#allocation-attributes)) |
| `eval if` | is folded when its condition folds, and deferred otherwise ([`eval if`](#eval-if)) |
| `@set_scoped_allocator(A)` on a function, a block, a class or a struct | opens an allocator scope ([Scoped allocators](#scoped-allocators)) |
| `__builtin_is_declared<P>()` | becomes `true` or `false` ([Declared-query folding](#declared-query-folding)) |
| an inline generic bound | joins the `requires` clause ([Bounds](#bounds)) |

### Primitive limits

Every `<primitive>::NAME` that is one of the associated constants of a primitive, such as `i32::MAX`, `f64::NAN` or `u8::BITS`, becomes the literal it denotes, with its type fixed as a suffix would fix it. No name lookup is involved: a primitive keyword is in no scope, and every value follows from the type and the target. A generic argument such as `Buf<u8::BITS>` is a value argument. A limit that the type lacks, as in `f8e4m3::INFINITY`, is R024E with a note, and so is a name that is no limit at all. A constant wider than 128 bits is SC232E. The limits are replaced first, so `eval if i32::MAX > N` folds.

### C macro uses

Every `NAME!` that the preprocessor left as a C macro use becomes an integer literal holding the macro's value, with the macro's C type as its type where no context decides one ([Interop.md](Interop.md#macro-constants)). All uses of a file are decided together, from the headers of the file's own `ffi` imports, before `eval if` folds, so `eval if W! > 8` folds. A use whose macro is no integer constant becomes a literal with no value. Its error is reported where the literal is first read, by expression typing or by constant evaluation, so a use in a discarded branch reports nothing and the error is the only one for the use.

### Allocation attributes

Each allocation attribute stands for a call of a function of the builtin library's allocation module. A file that writes one needs no import for it. A hand-written call of `create` with no import is still R020E. With no builtin library (`--no-builtins`, or a custom `--builtins-dir` without the module), the call is left to ordinary lookup.

The attribute is chosen by its name, by what it is applied to (nothing, a type, a construction or an expression) and by the keyword arguments written: `count:`, `size:`, `new_size:` and `align:` as the form requires, and `in:`, which every form accepts.

| Form | Without `in:` | With `in:` |
|---|---|---|
| `@create T(args)`, `T { f: v }` | `create<T>` | `create_in<T, A>` |
| `@try_create T(args)` | `try_create<T>` | `try_create_in<T, A>` |
| `@destroy p` | `destroy` | `destroy_with<A>` |
| `@alloc T` | `alloc_storage<T>` | `alloc_in<T, A>` |
| `@alloc(count: n) T` | `create_slice<T>` | `create_slice_in<T, A>` |
| `@alloc(size: n, align: a)` | `alloc_raw` | `alloc_bytes<A>` |
| `@alloc_zeroed(size: n, align: a)` | `alloc_raw_zeroed` | `alloc_zeroed<A>` |
| `@free p` | `free_storage` | `free_storage_with<A>` |
| `@free(size: n, align: a) p` | `free_raw` | `free_bytes<A>` |
| `@resize(size: o, new_size: n, align: a) p` | `resize_raw` | `resize_bytes<A>` |
| `@resize_in_place(size: o, new_size: n, align: a) p` | `resize_raw_in_place` | `resize_in_place<A>` |
| `@try_resize_in_place(size: o, new_size: n, align: a) p` | `try_resize_raw_in_place` | `try_resize_in_place<A>` |

`T` is the type the attribute is applied to and `A` the type given by `in:`. The `resize_in_place` forms return a `bool`, and the `try_` forms raise `AllocError`. A construction passes its constructor arguments, or its initializer. The initializer of an enum variant (`@create E::V { f: v }`) is a construction of `E`: the storage is that of the enum, and the result is a `*E`. A variant path elsewhere in a type position is a value argument. The type of the operand does not choose the form: `@free p` for a `*T`, an `Uninitialized<T>` or an `UninitializedSlice<T>` is one form, whose target is an overload set that call typing chooses from ([ExprTyping.md](ExprTyping.md#calls)). A type operand is read from an expression (a name, a `::` path or a generic application); any other type is named through an alias.

A use that matches no form is SC364E for the operand, a positional argument on `@create` or `@destroy` included, and SC365E for the arguments. Any other attribute on an expression is SC116E, and `@set_scoped_allocator` on one is SC143E. `@create<T>(args)` and `@destroy<T>(p)` are SC364E ([Ownership.md](Ownership.md#destruction-and-freeing)).

### Scoped allocators

`@set_scoped_allocator(A)` is expanded after `eval if` is folded, so an `eval if` that drops a declaration drops its attribute too.

On a function or a block, an allocator scope over `A` is open from the first statement to every exit. Several attributes on one function or block open one scope each, the last written innermost. An expression-bodied function with a written return type is treated as the block it abbreviates; one without is SC366E. In a constructor the scope opens after the base initializers.

On a class or a struct, the record holds an arena over `A`. The arena is constructed before the other fields and destroyed after them, so it brackets their construction, their destruction and their member-wise assignment. Each method with a body that is not static, in the record or in an `extend` of it, in any file and generic or not, runs with the arena as its allocator scope. A `@move` constructor first takes the arena of its source; a `@copy` constructor only opens the scope. A derived class does not inherit the attribute.

A method that cannot open the scope is an error, so that none allocates outside the arena: an expression body with no written return type is SC366E, a `yield` in the body is SC367E, and a method of an `extend` of a record whose `A` is one of the record's generic parameters is SC116E.

### `eval if`

An `eval if` whose condition folds is replaced by its taken branch, and the declarations of the other branches are discarded ([Eval.md](Eval.md#eval-if)). This happens before verification and name resolution, which never see an untaken branch, and after import resolution, so a condition can read an imported `eval` constant and the macros of imported headers.

`<` disambiguation in an importer reads the names of every branch, before any fold: a generic declared in any branch makes the name generic, as an overload would.

A condition that needs a type fact (`sizeof`, `alignof`, a triviality fact, or an `eval` constant whose initializer reads one) is deferred ([Eval.md](Eval.md#deferred-conditions)). Verification, name resolution and type resolution see every branch of a deferred `eval if` until it is decided ([TypeResolution.md](TypeResolution.md#late-eval-if-folding)). A declaration-scope condition that folds at neither point is SC230E; in a function body it is left for the backend to decide.

### Declared-query folding

`__builtin_is_declared<P>()` is the one query whose operand may fail to resolve, so it is recognized by its spelling and answered before name resolution or type resolution meet the path. A function declared with that name is SC341E. The query is answered after `eval if` is folded, so a name that only an untaken branch declares is gone. In the condition of an `eval if` the fold answers it itself, without the declarations it dropped, and waits on branches that are still undecided. Every other call becomes the literal `true` or `false`; in the `requires` clause of an extension it becomes the condition of the extension ([Generics.md](Generics.md#conditional-extensions)).

`P` is a path of plain names, and a template is named bare, as in `cxx::std::vector`. Template arguments, a pointer or array type, or call arguments are SC341E. `P` is looked up from the declaration scopes that enclose the call (the body of a type, module blocks, the file) and then among the file's imports, where the names of a C++ header and `cxx` are. In the `requires` clause of an extension it is also looked up in every C++ header of the build. The locals of a function are not asked. A miss is `false` and never an error.

A type, an alias, a class template, a module or namespace, a function, a variable, an enum variant and a method count, and a primitive keyword is always `true`. A record that is only forward-declared does not count. A name that only a branch of a deferred `eval if` declares counts. The answer is that of the file where the call is written, so a generic or `inline` body carries the answer of its defining file into every file that instantiates or inlines it. The query may stand in a file-scope `eval if`, in an `eval` constant and in a function body. In an `eval if` in the body of a type it is SC342E.

### Bounds

An inline bound, `<T impl I>` or `<T derives B>`, is a conjunct of the `requires` clause of its declaration: after expansion the clause is the one statement of the bounds. This holds for every generic declaration of the file, those inside `module` blocks, visibility groups and `eval` blocks included.

## Verification

Verification runs structural checks over the expanded tree. They need no names and no types, they rewrite nothing, and they are independent, so all of them run and report. Their errors stop the compiler before name resolution.

| Check | Codes |
|---|---|
| `break` or `continue` outside a loop, or naming no enclosing label; a nested label that reuses an enclosing one; `break`, `continue`, `return`, `yield` or `panic` that leaves a `finally` body; `finally` outside a function body. `match` is transparent: a `break` in an arm targets the enclosing loop. | SC012E, SC013E, SC014E, SC015W, SC239E |
| a `catch` arm after a bare `catch` in the statement form; two bare `catch` arms | SC008E, SC240E |
| every `jump!` names a `label!` in the same function; no label is declared twice | SC006E, SC007E |
| every alternative of a pattern binds the same names; no name is bound twice in one alternative or in one destructuring | SC010E, SC011E |
| a declared name that is a C++ keyword (SC004E; a top-level type alias in a library file named `short`, `int`, `long`, `float` or `double` is not), that uses a prefix the compiler reserves (SC017E), or that is the name of a primitive type (SC331E); a name in a pattern that C++ reserves is a warning (SC005W) | SC004E, SC005W, SC017E, SC331E |
| a bare `module a::b` pin stands where it has a meaning | R064E |

The patterns of SC005W are `__x` and `_Upper` on every name, and a plain `_lower` on a declaration that C++ code can name. The name of a primitive type always denotes the type. The reason for the naming rules is interop: every Kairo declaration can be named from C++, so its name has to be one that C++ can spell ([Interop.md](Interop.md)).

Unreachable code is not found here: it needs the types of expressions ([SemanticChecks.md](SemanticChecks.md)).

## Name resolution

Name resolution has two halves: it validates declarations, and then it binds names. Its errors do not stop the compiler at once: type resolution still runs ([Pipeline.md](Pipeline.md#hard-stops)).

### Declaration validation

The declarations of one name in one scope are examined together:

- The redeclarations of a type and the blocks of a module are linked into one entity, whose definition stands for it.
- A redefinition is R029E, and declarations of conflicting kinds are an error.
- An out-of-line definition is attached to the member it defines. A qualifier segment with generic arguments names the type's own parameters, all of them, in order, each declared again after `fn`; the definition then sees those parameters as a member written in the type does.

A record that is named with two of `class`, `struct` and `union` across a forward declaration and its definition is R063E at each forward declaration that disagrees, with a fix-it to the keyword of the definition, or of the first forward declaration when there is no definition. There is no fix-it on a declaration that starts with `final` or `abstract`. The declarations that agree are still linked. A `struct S` or `union U` with no body is a forward declaration, as `class C` is, outside `ffi` too. Two bodies are R029E. A record that is only ever forward-declared is complete nowhere: holding it by value is SC227E.

Generic parameters of a declaration and its definition align by position. A type pack aligns only with a type pack, and the two declarations are one function up to the names of their parameters.

Specializations take no part: they are linked during type resolution, on their arguments. Redeclarations of functions are merged there as well ([TypeResolution.md](TypeResolution.md#redeclaration-merging)).

Modules reopen. Every `module Foo { }` block is a definition, so a module may have several, where a type may have one. Unqualified lookup treats a module scope as all of its blocks. A type name that two blocks of one module share is judged as one name: a forward declaration in one block is linked to its definition in another. This covers the blocks of one TU.

A name that is followed by `::` and that is both a module and a function in scope (`import util` beside `import other::util`, or a module beside a C function of the same name) names the module. The same name followed by a call is the function.

Declarations in sibling branches of one deferred `eval if` are never a redefinition of each other.

### Binding

Every name head is bound to a declaration or to an overload set. The lookup order is:

1. the locals, innermost first;
2. the imports written in enclosing blocks, innermost first, for a use after the import ([Imports.md](Imports.md#imports-in-a-block));
3. the enclosing declaration scopes, outward, and the file's imports;
4. the target of an enclosing `extend`;
5. the compiler builtins ([Compiler builtins](#compiler-builtins));
6. otherwise the name is R020E.

A type's header (its generic parameters and their bounds, its `requires` clause, an extension's target, its inherit and impl lists, an enum's underlying type) is looked up from the scope that encloses the declaration, with the header's own generic parameters in scope. The members of its body are not in scope there, and `Self` in a header is the type. In `extend <E impl Item> X<E> impl Iterator { type Item = E }` the header's `Item` is the enclosing scope's, and the body's `Item` is the alias.

The redeclarations of one entity count as one declaration. Specializations never compete for a name. A true overload set is bound as a whole, and call typing chooses from it.

The locals are: parameters; the generic parameters of the enclosing function or type; statement binders (`for`, `catch`, destructuring, `case var n`, context bindings); `var`s of the body, which are declared after their initializer; and named declarations at statement scope (`fn inner`, `class Local`, `type X`), which are declared before their body, so recursion binds. A C-style `for var i = ...` scopes `i` to the loop.

A second `const` of one name in one block rebinds the name; both must be `const`, or it is R029E. A body `var _ = e` or `const _ = e` is a discard: it binds no name, so any number of them share a scope without R029E, and a use of `_` never finds one (R020E when nothing else named `_` is visible). Its value is a local all the same and lives to the end of its scope. A parameter named `_` is a discard by the same rule: it binds no name, so a parameter list may hold any number of them without R029E, and a use of `_` in the body is R020E unless something else named `_` is visible. The parameter is still part of the signature: calls pass an argument for it, and C++ callers see a parameter in its position. A name introduced in a body may hide a visible local of the same name, in its own block or in an outer one. Parameters and the binders of the function share the outermost block of the body: a `var` or `const` there with the name of a parameter is R029E. Every binder is declared after the expression it is bound from, so `const (a, b) = (b, a)` reads the old `a` and `b`, and `for xs in xs` iterates the outer `xs`.

`Self` in expression position is bound to the declaration of the enclosing type body: the record, or the extension.

An unqualified miss is a miss in every TU, including one that imports C or C++ headers: an `ffi` import brings real declarations ([Interop.md](Interop.md)).

Pattern heads are uses of names. A bare identifier in a pattern is never a binder, since binders are written `var x` or `const x`. The heads of `case MAX`, `case Color::Red` and `case Point(...)` are bound like any other expression, and a bare head that misses is R020E; its note suggests `var n`. The alternatives of an arm, or of an `A | B` pattern, share their binders: the first alternative declares, and a later binder of the same name denotes that declaration.

A use of a name that more than one branch of a deferred `eval if` declares is bound to all of those declarations until the `eval if` is decided, and then to the survivor.

Name resolution does not bind the steps of a member chain ([MemberLookup.md](MemberLookup.md)), the head of a `.Variant` pattern, which is bound against the enum of the scrutinee, the field names of a named initializer, or the arguments of an attribute.

When name resolution ends, every name head that can be reached is bound to a declaration or to an overload set, or is marked as already reported.

### Suggestions

A lookup that fails with R020E (a name), R021E (a type), R025E (a member), R015E (a name a selective import does not find) or R011E (an import path that resolves to no file) is followed by R078N when a candidate is close enough. The candidates are the names visible at the failed lookup, the members of the receiver for a member access, and the files beside the import path for an import.

A candidate is close enough when it differs from the written name only in case or underscores, or is at most a third of the name's length in edits away (at least one edit; a name of one letter matches only by case). An edit is an insertion, a deletion, a substitution or a swap of two adjacent characters. Candidates are ranked by, in order: whether a function's parameters fit the call's argument count, the number of edits, and the distance of the scope that declares it.

One clear winner is named in the note with a fix-it that replaces the written name, and a note at its declaration. When several candidates tie, the note lists up to three and carries no fix-it. A better-ranked candidate that the file cannot see (a `priv` member, a file-private function) is named with the reason it is not accessible, and is not offered as a replacement. A private name of a library (builtin, std, os) is never suggested. An exact match in a file of the program that this file reaches only through another file's import is named with a fix-it that adds the `import`.

### Out-of-line bodies of imported members

An out-of-line body whose owner comes from a C++ header, such as `fn S::g` in a Kairo file with `S` declared in the header, is looked up as C++ looks up a member body: the locals; then the owner and its enclosing namespaces, stopping before the file scope of the header and never reading the header's imports; then the scope in which the definition is written. Type heads in such a body follow the same order.

## Lookup rules

### The explicit-qualifier rule

Kairo has no implicit `this->`. A name that a type scope answers, used inside a function or closure body, is a member access with its qualifier left off, and is R049E: the qualifier is `self.` for an instance member and `Self::`, or the name of the type, for a static one. The exception is a name that denotes a scope (a nested type, a type alias, a nested module), because naming a type is not an access through an object: `Nested { .. }` inside a method means `Self::Nested` and is legal.

A member hit does not end the lookup. Since a bare name never denotes a member, lookup continues outward past the type scope, to the enclosing namespaces and the file's imports, so a method named `open` can call the imported C function `open`. R049E is reported only when nothing outside answers. Field defaults and the values of enum variants are looked up in the scope of the type body.

### Rooted type paths

The type path of a bound may be rooted, `::m::I`, as an expression path may (`::m::f()`). The head is then looked up from the file only: no generic parameter, local type or member of an `extend` target can be it. Inside `module m`, `impl I` is `m::I` and `impl ::I` is the file's `I`. Only a bound takes a rooted path: the `impl` or `derives` bound of a generic parameter (`fn <T impl ::m::I>`), an inherit list (`class D derives ::m::Base`) and a `requires` constraint (`requires T impl ::m::I`). Elsewhere, as in `var v: ::m::P`, it is S053E.

### Unqualified member types

A bare nested type, type alias or associated type of the record that `Self` denotes at the use is legal and is warned, SC243W, with a fix-it that inserts `Self::`: nothing at the use says the name is a member. The warning is given once per use, in expression position (`Node { .. }`, `Node::make()`) and in type position, and it does not change what the name is bound to. It applies in any body, so a field type or a method signature in the class body is warned too.

Only the innermost `Self` counts. A sibling of an enclosing type seen from a nested one, the type's own name, an inherited nested type and a nested module are not warned. An inherited nested type written bare in a derived class is not in scope at all: in type position it is R021E ("'Inner' is not a member of 'D'; 'B::Inner' is"), with a fix-it that inserts the qualifier of the base, and in expression position it is R020E. `B::Inner`, `D::Inner` and `Self::Inner` all name it.

### Compiler builtins

A name that the backend knows as a builtin, such as `__builtin_expect` or `__builtin_popcount`, is a foreign function that a file does not have to import.

- A builtin is bound only when every other lookup misses, so a declaration of the same name always wins. It is never reachable through a qualified name or an import.
- Library builtins (`printf`, `memcpy`) and builtins that depend on a header are not taken: they miss, and resolve through their header. Their `__builtin_` forms, such as `__builtin_memcpy`, are taken.
- A builtin that Kairo cannot type (one that the backend checks per call, one with no prototype, one whose type only a header declares, one with more than 32 parameters, or one with a parameter or a return type that Kairo cannot express) is R057E at the use.
- A builtin can be called and nothing else: using one as a value is SC109E. An argument in a position that must be an integer constant is checked at the Kairo argument (SC108E); what counts is an integer, `bool` or `char` literal, `sizeof`, `alignof`, a type-trait test, any of those under unary `-`, `+`, `~` or `!`, and a cast of one to an integer or `bool` type.

### The builtin library

The compiler ships a library root named `builtin`, installed with the toolchain; `--builtins-dir` names another. Every TU outside that root imports it as if by `import builtin::*`. `--no-builtins` leaves the import out and keeps the library out of the build; `--freestanding` implies `--no-builtins`. `--prelude <file>` replaces the import with that file, and then nothing below is loaded on demand. The declarations that the compiler itself relies on, the lang items (the library's string, slice and vector types, the allocation functions and others), are found in the library's own files, never by a lookup from the TU that uses them ([Pipeline.md](Pipeline.md#invariants), invariant 22).

Some parts of the library are not part of that import and are loaded for the files that use them:

- the allocation module, for a file that writes an allocation attribute;
- the `f256` and `f512` types, for a file that spells the type keyword, a literal with its suffix, or the class name (`F256`, `F512`);
- the methods of `f128`, for a file that spells `f128` or a literal with its suffix;
- the `f8e4m3` and `f8e5m2` types, which come from the standard library, for a file that spells either keyword or their class names.

The test is the spelling in the file; a class name counts when it does not follow `::` or `.`. A macro that expands to the keyword is not seen: such a file needs the type spelled. A file that only receives an `f128` value and never spells the type has no methods on it.

### Operators on builtin records

Operators on the builtin records (`[T]`, `{T}`, `{K: V}`, `[T;]`, `string`) resolve as those of any record do ([ExprTyping.md](ExprTyping.md)).
