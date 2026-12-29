# Name resolution

Document identifier: KS-SYN-0004  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: NAMERES  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 The three steps and their place in the order of phases

This document covers three steps of semantic analysis:

a. Expansion is the set of surface rewrites that run before any name is bound.

b. Verification is the set of structural checks.

c. Name resolution binds every name head.

KS-TLC-0009 1.0-w01 3.2 places the three steps in the order of phases.

## 3 Requirements

### 3.1 Expansion

#### 3.1.1 Order of expansion

NAMERES-1 Expansion rewrites the tree so that verification, name resolution and type resolution see one canonical form.

NAMERES-2 Expansion runs after import resolution, and takes the forms of table 1 in 3.1.1 in the order of its rows.

TABLE 1. Order of expansion

| Form | Effect | Specified in |
|---|---|---|
| `@no_warn(CODE, ...)` on a declaration | drops the warnings with these codes inside the declaration | NAMERES-3 |
| an associated constant of a primitive | becomes a literal | 3.1.2 |
| a C macro use `NAME!` | becomes a literal with the value of the macro | 3.1.3 |
| an allocation attribute | becomes a call of a function of the builtin library | 3.1.4 |
| `eval if` | is folded when its condition folds, and deferred otherwise | 3.1.6 |
| `@allocator(A)` on a function, a block, a class or a struct | opens an allocator scope | 3.1.5 |
| `__builtin_is_declared<P>()` | becomes `true` or `false` | 3.1.7 |
| an inline generic bound | joins the `requires` clause | 3.1.8 |

NAMERES-3 `@no_warn(CODE, ...)` on a declaration drops each warning with one of the listed codes that the parser or Sema reports inside the declaration.

KS-DIA-0001 1.0-w01 3.4.1 specifies the order of the warning filters.

#### 3.1.2 Primitive limits

NAMERES-4 Every `<primitive>::NAME` that is an associated constant of a primitive becomes the literal it denotes. The type of the literal is fixed, as a suffix fixes it.

EXAMPLE: The paths `i32::MAX`, `f64::NAN` and `u8::BITS` are associated constants.

NAMERES-5 The replacement of a primitive limit does no name lookup. A primitive keyword is in no scope, and every value follows from the type and the target.

NAMERES-6 A generic argument that is a primitive limit, such as `Buf<u8::BITS>`, is a value argument.

NAMERES-7 A limit that the type lacks, as in `f8e4m3::INFINITY`, is `R024E` with a note. A name that is no limit at all is `R024E` as well.

NAMERES-8 The limits of the 256-bit and 512-bit integers are exact, as the limits of every other type are.

NAMERES-9 Primitive limits are replaced before any `eval if` is folded, so `eval if i32::MAX > N` folds.

#### 3.1.3 C macro uses

NAMERES-10 Every `NAME!` that the preprocessor left as a C macro use becomes an integer literal that holds the value of the macro.

NAMERES-11 Where no context decides the type of the literal of a C macro use, the type is the C type of the macro.

KS-FFI-0001 1.0-w01 3.1.11 specifies macro constants.

NAMERES-12 All C macro uses of a file are decided together, from the headers of the `ffi` imports of that file.

NAMERES-13 C macro uses are decided before `eval if` folds, so `eval if W! > 8` folds.

NAMERES-14 A use whose macro is no integer constant becomes a literal with no value. The error is reported where the literal is first read, by expression typing or by constant evaluation.

NAMERES-15 A C macro use in a discarded branch reports nothing. A use that is read reports one error only.

#### 3.1.4 Allocation attributes

NAMERES-16 Each allocation attribute stands for a call of a function of the allocation module of the builtin library. A file that writes one needs no import for it.

NAMERES-17 A call of `create` that a file writes by hand with no import is `R020E`.

NAMERES-18 With no allocation module, the call that an attribute stands for is left to ordinary lookup. This is the case under `--no-builtins`, and under a `--builtins-dir` whose library has no such module.

NAMERES-19 An allocation attribute is chosen by these three things:

a. Its name.

b. What it is applied to: nothing, a type, a construction or an expression.

c. The keyword arguments that the use writes.


NAMERES-20 The keyword arguments are `count:`, `size:`, `new_size:` and `align:`, as the form requires, and `in:`, which every form accepts.

NAMERES-21 The call for each form is the one that table 2 lists in 3.1.4. In the table, `T` is the type that the attribute is applied to, and `A` is the type that `in:` gives.

TABLE 2. Allocation attributes

| Form | Without `in:` | With `in:` |
|---|---|---|
| `@create T(args)`, `@create T { f: v }` | `__builtin_create_storage<T>` | `__builtin_create_storage_in<T, A>` |
| `@try_create T(args)`, `@try_create T { f: v }` | `__builtin_try_create_storage<T>` | `__builtin_try_create_storage_in<T, A>` |
| `@destroy p` | `destroy` | `destroy_with<A>` |
| `@alloc T` | `alloc_storage<T>` | `alloc_in<T, A>` |
| `@alloc(count: n) T` | `create_slice<T>` | `create_slice_in<T, A>` |
| `@alloc(size: n, align: a)` | `alloc_raw` | `alloc_bytes<A>` |
| `@alloc_zeroed(size: n, align: a)` | `alloc_raw_zeroed` | `alloc_zeroed<A>` |
| `@free p` | `free_storage` | `free_storage_with<A>` |
| `@free(size: n, align: a) p` | `free_raw` | `free_bytes<A>` |
| `@resize(size: o, new_size: n, align: a) p` | `resize_raw` | `resize_bytes<A>` |
| `@resize_in_place(size: o, new_size: n, align: a) p` | `resize_raw_in_place` | `resize_in_place<A>` |

NAMERES-22 The two `@resize_in_place` forms return a `bool`.

NAMERES-23 The call of a construction gives the storage. The object is built in that storage from the constructor arguments or the initializer.

NAMERES-24 The initializer of an enum variant, as in `@create E::V { f: v }`, is a construction of `E`. The storage is that of the enum, and the result is a `*E`.

NAMERES-25 A variant path elsewhere in a type position is a value argument.

NAMERES-26 The type of the operand does not choose the form of an allocation attribute.

EXAMPLE: The form `@free p` is one form for a `*T`, an `Uninitialized<T>` and an `UninitializedSlice<T>`. Its target is an overload set, and call typing chooses from it.

KS-TYP-0001 1.0-w01 3.1.10 specifies the typing of calls.

NAMERES-27 A type operand is read from an expression that is a name, a `::` path or a generic application. Any other type is named through an alias.

NAMERES-28 A use that matches no form is `SC364E` when the operand is at fault, and `SC365E` when the arguments are at fault. A positional argument on `@create` or `@destroy` is `SC364E`.

NAMERES-29 `@allocator` on an expression is `SC143E`.

KS-TLC-0013 1.0-w01 3.1.1.1 and KS-TLC-0013 1.0-w01 3.1.36 specify the other attributes on an expression.

NAMERES-30 The spellings `@create<T>(args)` and `@destroy<T>(p)` are `SC364E`.

KS-MEM-0002 1.0-w01 3.1.16 specifies destruction and freeing.

#### 3.1.5 Scoped allocators

NAMERES-31 `@allocator(A)` is expanded after `eval if` is folded. An `eval if` that drops a declaration therefore drops its attribute too.

NAMERES-32 On a function or a block, an allocator scope over `A` is open from the first statement to every exit.

NAMERES-33 Where one function or block has more than one `@allocator` attribute, each opens a scope. The last one written is the innermost.

NAMERES-34 An expression-bodied function with a written return type is treated as the block it abbreviates. One without a written return type is `SC366E`.

NAMERES-35 In a constructor, the allocator scope opens after the base initializers.

NAMERES-36 On a class or a struct, the record holds an arena over `A`. The arena is constructed before the other fields and destroyed after them.

NAMERES-37 The arena of a record brackets the construction, the destruction and the member-wise assignment of the other fields.

NAMERES-38 Each method that has a body and is not static runs with the arena of the object as its allocator scope. This holds for a method of the record and for a method of an `extend` of it. The file of the method and generic parameters make no difference.

NAMERES-39 A `@move` constructor first takes the arena of its source. A `@copy` constructor only opens the scope.

NAMERES-40 A derived class does not inherit `@allocator`.

NAMERES-41 A method of an `@allocator` record that cannot open the scope is an error. The errors are these:

a. `SC366E` is an expression body with no written return type.

b. `SC367E` is a `yield` in the body.

c. `SC116E` is a method of an `extend` of a record whose `A` is a generic parameter of the record.


RATIONALE: No method allocates outside the arena.

#### 3.1.6 Conditional code with eval if

NAMERES-42 An `eval if` whose condition folds is replaced by its taken branch, and the declarations of the other branches are discarded.

KS-SYN-0002 1.0-w01 3.2 specifies `eval if`.

NAMERES-43 The fold of an `eval if` happens before verification and name resolution, which never see an untaken branch.

NAMERES-44 The fold of an `eval if` happens after import resolution. A condition can read an imported `eval` constant and the macros of imported headers.

NAMERES-45 The disambiguation of `<` in an importer reads the names of every branch, before any fold. A generic that any branch declares makes the name generic, as an overload does.

NAMERES-46 A condition is deferred when it needs one of these type facts:

a. `sizeof` or `alignof`.

b. A triviality fact.

c. An `eval` constant whose initializer reads one.


NAMERES-47 Verification, name resolution and type resolution see every branch of a deferred `eval if` until it is decided.

KS-SYN-0002 1.0-w01 3.2.3 specifies deferred conditions, and KS-TYP-0005 1.0-w01 3.3 specifies the late fold.

NAMERES-48 A condition at declaration scope that folds neither in expansion nor in the late fold is `SC230E`.

NAMERES-49 In a function body, a condition that does not fold is left for the backend to decide.

#### 3.1.7 Declared-query folding

NAMERES-50 `__builtin_is_declared<P>()` is the one query whose operand can fail to resolve. It is recognized by its spelling, and answered before name resolution or type resolution meets the path.

NAMERES-51 A function that is declared with the name `__builtin_is_declared` is `SC341E`.

NAMERES-52 The query is answered after `eval if` is folded, so a name that only an untaken branch declares is gone.

NAMERES-53 In the condition of an `eval if`, the fold answers the query itself. It answers without the declarations that it dropped, and waits on branches that are still undecided.

NAMERES-54 Every other call of the query becomes the literal `true` or `false`. In the `requires` clause of an extension it becomes the condition of the extension.

KS-GEN-0002 1.0-w01 3.7 specifies conditional extensions.

NAMERES-55 `P` is a path of plain names, in which a template is named bare, as in `cxx::std::vector`. Template arguments, a pointer or array type, and call arguments are `SC341E`.

NAMERES-56 `P` is looked up from the declaration scopes that enclose the call: the body of a type, module blocks and the file. It is then looked up among the imports of the file, where the names of a C++ header and `cxx` are.

NAMERES-57 In the `requires` clause of an extension, `P` is also looked up in every C++ header of the build.

NAMERES-58 The query does not ask the locals of a function.

NAMERES-59 A miss of the query is `false` and never an error.

NAMERES-60 These count as declared:

a. A type, an alias and a class template.

b. A module or a namespace.

c. A function, a variable and a method.

d. An enum variant.


NAMERES-61 For the query, a primitive keyword is always `true`.

NAMERES-62 A record that is only forward-declared does not count as declared.

NAMERES-63 A name that only a branch of a deferred `eval if` declares counts as declared.

NAMERES-64 The answer of the query is that of the file where the call is written. A generic or `inline` body carries the answer of its defining file into every file that instantiates or inlines it.

NAMERES-65 The query can stand in a file-scope `eval if`, in an `eval` constant and in a function body. In an `eval if` in the body of a type it is `SC342E`.

#### 3.1.8 Bounds

NAMERES-66 An inline bound, `<T impl I>` or `<T derives B>`, is a conjunct of the `requires` clause of its declaration. After expansion, the clause is the one statement of the bounds.

NAMERES-67 Every generic declaration of the file has its inline bounds joined to its clause. Declarations inside `module` blocks, visibility groups and `eval` blocks are included.

### 3.2 Verification

NAMERES-68 Verification runs structural checks over the expanded tree. The checks need no names and no types, and they rewrite nothing.

NAMERES-69 The checks of verification are independent, so all of them run and report.

NAMERES-70 The errors of verification stop the compiler before name resolution.

NAMERES-71 Verification makes the checks that table 3 lists in 3.2.

TABLE 3. Verification

| Subject | What is reported | Codes |
|---|---|---|
| `break`, `continue` | names no enclosing label, or stands outside a loop | `SC012E`, `SC013E` |
| a nested label | reuses the name of an enclosing label | `SC015W` |
| a `finally` body | `break`, `continue`, `return`, `yield` or `panic` leaves it | `SC014E` |
| `finally` | stands outside a function body | `SC239E` |
| `catch` arms, statement form | two bare `catch` arms, or an arm after a bare `catch` | `SC008E`, `SC240E` |
| `jump!` | names no `label!` of the same function | `SC006E` |
| `label!` | is declared twice | `SC007E` |
| one alternative or one destructuring | binds a name twice | `SC010E` |
| the alternatives of a pattern | do not bind the same names | `SC011E` |
| a declared name | is a C++ keyword | `SC004E` |
| a declared name | uses a prefix that the compiler reserves | `SC017E` |
| a declared name | is the name of a primitive type | `SC331E`, or `S047E` for a function |
| a declared name | has a pattern that C++ reserves | `SC005W` |
| a bare `module a::b` pin | stands where it has no meaning | `R064E` |

NAMERES-72 For the check of `break`, `match` is transparent: a `break` in an arm targets the enclosing loop.

NAMERES-73 In a library file, a top-level type alias named `short`, `int`, `long`, `float` or `double` is not `SC004E`.

NAMERES-74 The errors `SC004E`, `SC017E` and `SC331E` for a declared name are also given when a macro makes the name.

NAMERES-75 The patterns of `SC005W` are `__x` and `_Upper` on every name, and a plain `_lower` on a declaration that C++ code can name.

NAMERES-76 The name of a primitive type always denotes the type.

RATIONALE: Every Kairo declaration can be named from C++, so its name is one that C++ can spell. KS-FFI-0001 1.0-w01 3.3.3 specifies the names that C++ sees.

NAMERES-77 Verification does not find unreachable code, because that check needs the types of expressions.

KS-TLC-0013 1.0-w01 3.1 specifies the check for unreachable code.

### 3.3 Name resolution

#### 3.3.1 The two halves of name resolution

NAMERES-78 Name resolution has two halves: it validates declarations, and then it binds names.

NAMERES-79 The errors of name resolution do not stop the compiler at once, and type resolution still runs.

KS-TLC-0009 1.0-w01 3.3.1 specifies the points where the compiler stops.

#### 3.3.2 Declaration validation

NAMERES-80 Declaration validation examines the declarations of one name in one scope together.

NAMERES-81 The redeclarations of a type, and the blocks of a module, are linked into one entity. The definition of the entity stands for it.

NAMERES-82 A redefinition is `R029E`. Declarations of conflicting kinds are an error.

NAMERES-83 An out-of-line definition is attached to the member that it defines.

NAMERES-84 A segment of the qualifier of an out-of-line definition can have generic arguments. Those arguments name the parameters of the type: all of them, in order, each declared again after `fn`.

NAMERES-85 A definition with the arguments of NAMERES-84 sees the parameters of the type as a member written in the type does.

NAMERES-86 A forward declaration and a definition that name one record with two of `class`, `struct` and `union` are `R063E`. The error is at each forward declaration that disagrees.

NAMERES-87 The fix-it of NAMERES-86 gives the keyword of the definition. With no definition, it gives the keyword of the first forward declaration.

NAMERES-88 The error of NAMERES-86 has no fix-it on a declaration that starts with `final` or `abstract`.

NAMERES-89 In a case of NAMERES-86, the declarations that agree are still linked.

NAMERES-90 A `struct S` or a `union U` with no body is a forward declaration, as `class C` is. This holds outside `ffi` as well. Two bodies are `R029E`.

NAMERES-91 A record that is only ever forward-declared is complete nowhere. Holding it by value is `SC227E`.

NAMERES-92 The generic parameters of a declaration and of its definition align by position, and a type pack aligns only with a type pack. The two declarations are one function up to the names of their parameters.

NAMERES-93 Declaration validation leaves out specializations. Type resolution links them, on their arguments.

NAMERES-94 Type resolution merges the redeclarations of functions.

KS-TYP-0005 1.0-w01 3.2 specifies redeclaration merging.

NAMERES-95 Modules reopen. Every `module Foo { }` block is a definition, so a module can have more than one definition, where a type can have one.

NAMERES-96 Unqualified lookup treats a module scope as all of its blocks.

NAMERES-97 A type name that two blocks of one module share is judged as one name. A forward declaration in one block is linked to its definition in another block of the same translation unit.

NAMERES-183 Every block of a module that writes a visibility writes the same one, and another is `R001E` with a note at the first. A block with no modifier stands beside a `pub` one.

NAMERES-184 A block with no modifier beside a `priv` or `prot` block of the same module is `R001E`, in either order. This form is not supported: write the same modifier on every block.

NAMERES-98 Declarations in sibling branches of one deferred `eval if` are never a redefinition of each other.

#### 3.3.3 Binding

##### 3.3.3.1 Lookup order

NAMERES-99 Name resolution binds every name head to a declaration or to an overload set.

NAMERES-100 The lookup of an unqualified name goes through these in order:

a. The locals, innermost first.

b. The imports written in enclosing blocks, innermost first, for a use after the import.

c. The enclosing declaration scopes, outward, and the imports of the file.

d. The target of an enclosing `extend`.

e. The compiler builtins of 3.4.4.


KS-SYN-0003 1.0-w01 3.4.6 specifies the imports in a block.

NAMERES-101 A name that no step of NAMERES-100 finds is `R020E`.

NAMERES-102 An unqualified miss is a miss in every translation unit, including one that imports C or C++ headers.

RATIONALE: An `ffi` import brings real declarations. KS-FFI-0001 1.0-w01 3.1 specifies such imports.

##### 3.3.3.2 A name that is both a module and a function

NAMERES-103 A name in scope that is both a module and a function names the module when `::` follows it. The same name followed by a call is the function.

EXAMPLE: The imports `import util` and `import other::util` can give one name both meanings. So can a module beside a C function of the same name.

##### 3.3.3.3 The header of a type, and Self

NAMERES-104 These are the header of a type:

a. The generic parameters and their bounds.

b. The `requires` clause.

c. The target of an extension.

d. The inherit and impl lists.

e. The underlying type of an enum.


NAMERES-105 The header of a type is looked up from the scope that encloses the declaration, with the generic parameters of the header in scope. The members of the body are not in scope there.

NAMERES-106 In the header of a type, `Self` is the type.

EXAMPLE: In `extend <E impl Item> X<E> impl Iterator { type Item = E }`, the `Item` of the header is that of the enclosing scope. The `Item` of the body is the alias.

NAMERES-107 In an expression, `Self` is bound to the declaration of the enclosing type body: the record, or the extension.

##### 3.3.3.4 Redeclarations and an overload set

NAMERES-108 The redeclarations of one entity count as one declaration.

NAMERES-109 Specializations never compete for a name.

NAMERES-110 An overload set of distinct functions is bound as a whole, and call typing chooses from it.

##### 3.3.3.5 Locals

NAMERES-111 The locals are these:

a. Parameters.

b. The generic parameters of the enclosing function or type.

c. Statement binders: `for`, `catch`, destructuring, `case var n` and context bindings.

d. Each `var` of the body, which is declared after its initializer.

e. Named declarations at statement scope, such as `fn inner`, `class Local` and `type X`.


NAMERES-112 A named declaration at statement scope is declared before its body, so recursion binds.

NAMERES-113 A C-style `for var i = ...` scopes `i` to the loop.

NAMERES-114 A second `const` of one name in one block rebinds the name. When one of the two is not `const`, the second is `R029E`.

NAMERES-115 A body `var _ = e` or `const _ = e` is a discard. It binds no name, so any number of discards share a scope without `R029E`.

NAMERES-116 A use of `_` never finds a discard. With nothing else named `_` visible, it is `R020E`.

NAMERES-117 The value of a discard is a local and lives to the end of its scope.

NAMERES-118 A parameter named `_` is a discard and binds no name. A parameter list can have any number of them without `R029E`.

NAMERES-119 A use of `_` in the body of a function with a discard parameter is `R020E`, unless something else named `_` is visible.

NAMERES-120 A discard parameter is part of the signature. Calls pass an argument for it, and C++ callers see a parameter in its position.

NAMERES-121 A name that a body introduces can hide a visible local of the same name, in its own block or in an outer one.

NAMERES-122 Parameters and the binders of the function share the outermost block of the body. A `var` or `const` there with the name of a parameter is `R029E`.

NAMERES-123 Every binder is declared after the expression that it is bound from.

EXAMPLE: The binding `const (a, b) = (b, a)` reads the old `a` and `b`. The loop `for xs in xs` iterates over the outer `xs`.

##### 3.3.3.6 Names in a pattern

NAMERES-124 The heads of patterns are uses of names. A bare identifier in a pattern is never a binder, because a binder is written `var x` or `const x`.

NAMERES-125 The heads of `case MAX`, `case Color::Red` and `case Point(...)` are bound as any other expression is.

NAMERES-126 A bare head that misses is `R020E`. Its note suggests `var n`.

NAMERES-127 The alternatives of an arm, or of an `A | B` pattern, share their binders. The first alternative declares a binder, and a later binder of the same name denotes that declaration.

##### 3.3.3.7 Names that the branches of a deferred eval if declare

NAMERES-128 More than one branch of a deferred `eval if` can declare one name. A use of that name is bound to all of those declarations until the `eval if` is decided, and then to the survivor.

##### 3.3.3.8 What is bound when name resolution ends

NAMERES-129 Name resolution does not bind these:

a. The steps of a member chain.

b. The head of a `.Variant` pattern, which is bound against the enum of the scrutinee.

c. The field names of a named initializer.

d. The arguments of an attribute.


KS-TYP-0008 1.0-w01 3.1 specifies the lookup of a member step.

NAMERES-130 When name resolution ends, every reachable name head is bound to a declaration or to an overload set, or is marked as already reported.

#### 3.3.4 Suggestions

NAMERES-131 A failed lookup is followed by `R078N` when a candidate is close enough. The failures are these:

a. `R020E`, a name.

b. `R021E`, a type.

c. `R025E`, a member.

d. `R015E`, a name that a selective import does not find.

e. `R011E`, an import path that resolves to no file.

f. `R024E`, a static member that a primitive type does not have.


NAMERES-132 The candidates of NAMERES-131 are these:

a. The names that are visible at the failed lookup.

b. For a member access, the members of the receiver.

c. For an import, the files beside the import path.


NAMERES-133 A candidate is close enough in any of these cases:

a. It differs from the written name only in case or underscores.

b. The number of edits between the two names is within the limit of NAMERES-134.

c. It is the only visible name that the written name begins, and is at most 1.5 times as long.


NAMERES-134 The limit on edits is a third of the length of the written name, and at least one edit.

NAMERES-135 A name of one letter matches only by case.

NAMERES-136 For a suggestion, an edit is an insertion, a deletion, a substitution or a swap of two adjacent characters.

NAMERES-137 Candidates are ranked by these, in order:

a. Whether the parameters of a function fit the argument count of the call.

b. The number of edits.

c. The distance of the scope that declares the candidate.


NAMERES-138 One clear winner is named in the note, with a fix-it that replaces the written name and a note at its declaration.

NAMERES-139 When candidates tie, the note lists up to three of them and has no fix-it.

NAMERES-140 A better-ranked candidate that the file cannot see is named with the reason why it is not accessible, and is not offered as a replacement. A `priv` member and a file-private function are such candidates.

NAMERES-141 A private name of a library, which is builtin, std or os, is never suggested.

NAMERES-142 An exact match can stand in a file of the program that the current file reaches only through the import of another file. Such a match is named with a fix-it that adds the `import`.

#### 3.3.5 Out-of-line bodies of imported members

NAMERES-143 An out-of-line body whose owner comes from a C++ header is looked up in these places, in order:

a. The locals.

b. The owner and its enclosing namespaces, up to but not including the file scope of the header.

c. The scope in which the definition is written.


EXAMPLE: The body of `fn S::g` in a Kairo file is such a body when a header declares `S`.

NAMERES-144 The lookup of NAMERES-143 never reads the imports of the header.

NAMERES-145 The type heads in a body of NAMERES-143 follow the same order.

### 3.4 Lookup rules

#### 3.4.1 The explicit-qualifier rule

NAMERES-146 Kairo has no implicit receiver. A name in the body of a function or closure can be one that a type scope answers. It is then a member access with its qualifier left off, and is `R049E`.

NAMERES-147 The qualifier that NAMERES-146 asks for is `self.` for an instance member. For a static member it is `Self::`, or the name of the type.

NAMERES-148 A name that denotes a scope is an exception to NAMERES-146. A nested type, a type alias and a nested module are such names.

EXAMPLE: The expression `Nested { .. }` inside a method means `Self::Nested` and is legal.

RATIONALE: Naming a type is not an access through an object.

NAMERES-149 A member hit does not end the lookup. The lookup continues outward past the type scope, to the enclosing namespaces and the imports of the file.

EXAMPLE: A method named `open` can call the imported C function `open`.

NAMERES-150 `R049E` is reported only when nothing outside the type answers.

NAMERES-151 Field defaults and the values of enum variants are looked up in the scope of the type body.

#### 3.4.2 Rooted type paths

NAMERES-152 The type path of a bound can be rooted, as in `::m::I`. The head is then looked up from the file only. No generic parameter, local type or member of an `extend` target can be the head.

EXAMPLE: Inside `module m`, `impl I` is `m::I` and `impl ::I` is the `I` of the file.

NAMERES-153 An expression path can be rooted in the same way, as in `::m::f()`.

NAMERES-154 A rooted type path is accepted only in a bound, which is one of these:

a. The `impl` or `derives` bound of a generic parameter, as in `fn <T impl ::m::I>`.

b. An inherit list, as in `class D derives ::m::Base`.

c. A `requires` constraint, as in `requires T impl ::m::I`.


NAMERES-155 A rooted type path elsewhere, as in `var v: ::m::P`, is `S053E`.

#### 3.4.3 Unqualified member types

NAMERES-156 A bare nested type, type alias or associated type of the record that `Self` denotes at the use is legal. It is warned, `SC243W`, with a fix-it that inserts `Self::`.

RATIONALE: Nothing at the use says that the name is a member.

NAMERES-157 The warning of NAMERES-156 is given once for each use, in expression position and in type position. It does not change what the name is bound to.

EXAMPLE: The uses `Node { .. }` and `Node::make()` are in expression position.

NAMERES-158 The warning of NAMERES-156 applies in any body, so a field type or a method signature in the class body is warned too.

NAMERES-159 Only the innermost `Self` counts for NAMERES-156. These are not warned:

a. A sibling of an enclosing type that a nested type uses.

b. The name of the type itself.

c. An inherited nested type.

d. A nested module.


NAMERES-160 An inherited nested type that is written bare in a derived class is not in scope.

NAMERES-161 In type position, the use of NAMERES-160 is `R021E`, `'Inner' is not a member of 'D'; 'B::Inner' is`. Its fix-it inserts the qualifier of the base.

NAMERES-162 In expression position, the use of NAMERES-160 is `R020E`.

NAMERES-163 For a type `Inner` of a base `B` of `D`, the paths `B::Inner`, `D::Inner` and `Self::Inner` all name it.

#### 3.4.4 Compiler builtins

NAMERES-164 A name that the backend knows as a builtin, such as `__builtin_expect` or `__builtin_popcount`, is a foreign function. A file does not import it.

NAMERES-165 A builtin is bound only when every other lookup misses, so a declaration of the same name always wins.

NAMERES-166 A builtin is never reachable through a qualified name or an import.

NAMERES-167 Library builtins, such as `printf` and `memcpy`, are not bound this way, and neither are builtins that depend on a header. They miss, and resolve through their header.

NAMERES-168 The `__builtin_` form of a library builtin, such as `__builtin_memcpy`, is bound.

NAMERES-169 A builtin that Kairo cannot type is `R057E` at the use. Kairo cannot type these:

a. A builtin that the backend checks per call.

b. A builtin with no prototype.

c. A builtin whose type only a header declares.

d. A builtin with more than 32 parameters.

e. A builtin with a parameter or a return type that Kairo cannot express.


NAMERES-170 A builtin can be called and nothing else. A use of one as a value is `SC109E`.

NAMERES-171 An argument in a position that takes an integer constant is checked at the Kairo argument, and any other argument there is `SC108E`. These count as constants:

a. An integer, `bool` or `char` literal.

b. `sizeof`, `alignof` and a type-trait test.

c. Any of these under unary `-`, `+`, `~` or `!`.

d. A cast of any of these to an integer or `bool` type.

e. Integer arithmetic on any of these, such as `8 * alignof T`.

#### 3.4.5 The builtin library

NAMERES-172 The compiler ships a library root named `builtin`, which is installed with the toolchain. `--builtins-dir` names another root.

NAMERES-173 Every translation unit outside the `builtin` root imports it as if by `import builtin::*`.

NAMERES-174 `--no-builtins` leaves the import of NAMERES-173 out and keeps the library out of the build. `--freestanding` keeps both.

NAMERES-175 `--prelude <file>` replaces the import of NAMERES-173 with that file. The parts of NAMERES-178 are then not loaded.

NAMERES-176 The lang items are the declarations that the compiler itself relies on. The string, slice and vector types of the library and its allocation functions are among them.

NAMERES-177 The lang items are found in the files of the library, never by a lookup from the translation unit that uses them. PIPELINE-76 states how they arrive (see KS-TLC-0009 1.0-w01 3.4).

NAMERES-178 Some parts of the library are not part of the import of NAMERES-173 and are loaded for the files that use them. The parts are these:

a. The allocation module, for a file that writes an allocation attribute.

b. The `f256` and `f512` types, for a file that spells the keyword, a literal with its suffix, `F256` or `F512`.

c. The methods of `f128`, for a file that spells `f128` or a literal with its suffix.

d. The `f8e4m3` and `f8e5m2` types, for a file that spells either keyword or the class name of either.


NAMERES-179 The test of NAMERES-178 is the spelling in the file. A class name counts when it does not follow `::` or `.`.

NAMERES-180 The test of NAMERES-178 does not see a macro that expands to the keyword. The type is then available only when the file also spells it.

NAMERES-181 A file that only receives an `f128` value and never spells the type has no methods on it.

#### 3.4.6 Operators on builtin records

NAMERES-182 Operators on the builtin records `[T]`, `{T}`, `{K: V}`, `[T;]` and `string` resolve as those of any record do.

KS-TYP-0001 1.0-w01 3.1.15 specifies the operators on builtin records.
