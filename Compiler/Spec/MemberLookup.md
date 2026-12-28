# Member lookup

Document identifier: KS-TYP-0008  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: MEMBER  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

Member lookup answers which declarations with a given name are reachable from a type. These are the members of the type, the extensions that target it, and the members of its bases. The result is a set of candidates and nothing more.

Other pages state these related rules:

a. The choice between overloads and the hiding of a base method: KS-TYP-0001 1.0-w01 3.3.

b. The access to a member: KS-TLC-0013.

c. The binding of a chain step to the result of the lookup: KS-TYP-0005 1.0-w01 3.4.

d. What a C++ caller sees of an extension member: KS-FFI-0001.

## 3 Requirements

### 3.1 Member lookup

#### 3.1.1 The order of the lookup

MEMBER-1 The lookup collects the candidates in this order, each declaration once:

a. The members that the record itself declares.

b. The extensions of the declaration of the type, and of the primary that the type is an instance of.

c. The bases, in the order of their declaration, each base with its own bases before the next base.


MEMBER-2 The lookup does not find the members of an anonymous union field of a Kairo record by name.

MEMBER-3 The lookup finds the members of an anonymous struct or union of an imported C++ record by name.

MEMBER-4 An extension of the primary, such as `extend <T> Vec<T>`, contributes to each implicit instance, such as `Vec<i32>`.

MEMBER-5 An extension of the primary does not contribute to an explicit specialization. A name that only such an extension declares is `R025E` on the specialization.

MEMBER-6 An implicit instance has the names of the primary, or of the partial specialization that is selected for it (see KS-GEN-0002 1.0-w01 3.2.5).

MEMBER-7 The lookup visits every base once, virtual or not.

MEMBER-8 A type that is not a record, such as `i32`, `[u8]` or `*T`, has only its extensions.

MEMBER-9 Inside a closure that captures a binding by pointer, the name of the binding is a `*T`.

A closure captures a binding by pointer with `|*x|` or `|const *x|`. The form `|*|` captures every name except `self` by pointer.

MEMBER-10 A `.` step on a name that a closure captures by pointer is `R027E`, and a `->` step on it binds on the pointer.

#### 3.1.2 Merge, not hide

MEMBER-11 A member of a derived class does not hide the overloads of a base that have the same name: the lookup unites every matching set.

MEMBER-12 Overload resolution removes a base method from the merged set when a derived method overrides or hides it. A derived method does so when it has these three things in common with the base method:

a. The same parameters.

b. The same parameter modes.

c. The same constness of `self`.


MEMBER-13 Overload resolution never removes a generic base method as hidden.

MEMBER-14 A call of an overridden method on a derived object binds the method of the derived class, and the call is not an ambiguity (`SC064E`).

MEMBER-15 A field or a nested type that a class declares hides a member of a base with the same name, because only overload sets merge.

MEMBER-16 A field or a nested type does not hide a base member when an extension of the class adds a function of that name.

MEMBER-17 An imported class hides by the rule of C++: a name that the class itself declares ends the lookup at that class.

MEMBER-18 A using-declaration of the name in an imported class merges the name of the base back into the set.

MEMBER-19 An operator that an imported class declares hides the operators of its bases, as MEMBER-17 states for a name.

MEMBER-20 A using-declaration of any operator in an imported class keeps all operators of that class merged.

#### 3.1.3 Interfaces

MEMBER-21 The lookup answers a name of an interface from the composed requirement list of the interface (see KS-GEN-0003 1.0-w01 3.2).

MEMBER-22 The lookup never answers a name of an interface from a walk of its `derives` clause.

RATIONALE: A walk of the clause `X - Y` gives the members of `Y`.

MEMBER-23 The lookup does not search the interfaces that the `impl` clause of a record names.

An interface has no default bodies, so a member that the lookup already finds meets each requirement.

MEMBER-24 A bounded receiver reaches requirements through its bounds (see KS-GEN-0003 1.0-w01 3.3).

MEMBER-25 A method that implements a requirement is an ordinary member.

EXAMPLE: The call `v.push(x)` resolves the member that implements the `push` requirement of `VectorI`, as it resolves any other member.

MEMBER-26 The qualified form, such as `VectorI::push(v, x)`, resolves through the interface instance that declares the requirement (see KS-TYP-0001 1.0-w01 3.3.4).

#### 3.1.4 Conversion hop

MEMBER-27 When the lookup finds no member of a name, it answers the name through one `@implicit op as` of the receiver.

MEMBER-28 The lookup tries the conversion only after the members, the extensions and the bases of the receiver yield nothing.

MEMBER-29 A conversion is a candidate only if its result has members of the name and every one of these members is a function.

MEMBER-30 The conversion hop has one level: the lookup on the result converts nothing.

MEMBER-31 A `const` receiver uses only a `const self` conversion.

MEMBER-32 A mutable receiver uses a `self` conversion that is a candidate, and a `const self` conversion when no `self` conversion is one.

MEMBER-33 The lookup chooses the conversion by name, before it reads the arguments.

MEMBER-34 Two candidate conversions of the same constness, where that constness decides, are `R028E`.

MEMBER-35 An infix binary operator takes the conversion hop when the converting type is its left operand.

MEMBER-36 An infix binary operator does not take the hop when the type has the operator that the form derives from.

The operators that a form derives from are `op <=>`, `op ==` and a compound `op`.

MEMBER-37 Two candidate conversions for an infix operator are not `R028E`: the compiler reports that the use has no operator.

MEMBER-38 These uses do not take the conversion hop:

a. A unary operator.

b. A compound assignment.

c. Indexing.

d. The operator `in`.

e. An explicit call of an operator, such as `x.op==(y)`.

f. A `?.` step or a `?->` step.

g. A `->` step through `op ->`.

h. A field.

i. The `op as` of a generic extension whose result names the parameters of the extension.

#### 3.1.5 Fixed array members

MEMBER-39 A `[T; N]` declares no members, so the lookup of a member that the array lacks continues on its slice view `[T;]`.

MEMBER-40 The slice view is `[const T;]` for a const array and for an array that a const path reaches.

A const path is a `const` parameter, a field through `const self`, or a `*const` pointer.

MEMBER-41 A call `a.m(args)` calls `m` on a view of the storage of the array itself, as `a[0..].m(args)` does. A mutating member therefore changes the array.

MEMBER-42 The operators that the view declares, `==` and `in`, apply to the array in the same way.

MEMBER-43 The member of the const view `[const T;]` meets a `const self` requirement that the array lacks.

MEMBER-44 A parameter of the type of the const view meets the `Self` of such a requirement.

MEMBER-45 The type `[T; N]` conforms to `Eq` exactly where `T` conforms to `Eq`.

MEMBER-46 The lookup uses no view for an incomplete C array.

MEMBER-47 Through `?.` and `?->`, the lookup reaches the members of the view as it reaches any member. The result is null when the receiver is null.

MEMBER-48 A conversion that the `?` step itself names is `R025E`, with a note at the conversion.

MEMBER-49 In a generic body, an array has the view when its element is a type parameter and when its extent depends on a generic parameter. The view serves members and operators alike.

MEMBER-50 In a generic body, `==`, `!=` and `in` on an array of a type parameter come from the `Eq` extension of the slice.

MEMBER-51 In a generic body, these operators are `R051E` for an element type with no bound, and `R025E` for one with a bound other than `Eq`.

MEMBER-52 In a generic body, an array argument converts to a `[const T;]` parameter as it does in a concrete body.

MEMBER-53 The compiler checks the `requires` clause of a member at the element type of the view.

EXAMPLE: The call `[M; N].fill(x)` is `SC153E` for an element that is not Copyable, as the same call on the slice is.

MEMBER-54 The members `size` and `is_empty` give the extent of the array.

MEMBER-55 On a receiver that is a path of fields, `size` and `is_empty` fold (see KS-SYN-0002 1.0-w01 3.1.2). They can therefore stand as an array length and in `eval` contexts.

MEMBER-56 The members of an array are those of the slice, with the names that a slice and a vector use.

Among them are `get`, `at`, `first`, `last`, the searches, and the mutators that keep the length. The pointer accessors are `data` and `data_mut`, as on a slice.

MEMBER-57 A member that only a vector has is `R025E`, which says that the array has a fixed size. A note of the diagnostic names the vector.

Such a member is one that changes the length, for example `push` or `insert`.

MEMBER-58 On a const array, a mutating member is the `R025E` of the const slice.

MEMBER-59 A name that nothing declares is `R025E` with no such note.

#### 3.1.6 The copy fallback

MEMBER-60 A lookup of `copy` on a COPY type that declares no `copy` finds the requirement of the Copyable lang item (see KS-GEN-0003 1.0-w01 3.1.2).

MEMBER-61 A `.` step on a pointer reaches this `copy` too: `p.copy()` copies the pointer.

MEMBER-62 The lookup does not offer this `copy` on a dependent type or through `?.`.

#### 3.1.7 Argument-dependent lookup

MEMBER-63 The operand of an operator and the argument of an unqualified call associate scopes.

MEMBER-64 The scopes that a type associates are the modules that enclose its declaration, up to and not including the file.

RATIONALE: The top level of a Kairo file is its own module. With the file included, every free function of the declaring file is a candidate wherever a use of the type stands.

MEMBER-65 The lookup of associated scopes passes through pointers, references and nullables.

MEMBER-66 A generic argument associates its own scopes.

MEMBER-67 For a C++ namespace, the lookup searches every reopening, whichever block holds the record.

MEMBER-68 A C++ type in the global namespace associates no scope, so the lookup does not find a global `operator<<` for the type this way.

MEMBER-69 For operator lookup only, the associated scopes include the scope at file level in which the record is declared.

RATIONALE: An operator is the one thing that a file declares for its types. Without this rule, no other file reaches a free `op *` beside a type at the top level of a file.

MEMBER-70 The candidates are the functions of the name in the associated scopes, without those that member lookup already found.

KS-TYP-0001 states how the sets are combined.

#### 3.1.8 Imported using-declarations

MEMBER-71 A using-declaration at namespace scope in a header makes the name a member of that namespace and of its home.

EXAMPLE: With `namespace std { using ::sqrt; }`, the path `cxx::std::sqrt` finds `::sqrt`.

MEMBER-72 A using-declaration at class scope only merges overloads (see 3.1.2).

MEMBER-73 The compiler does not import a using-declaration at the top level of a header, outside every namespace and class.

### 3.2 Extensions

#### 3.2.1 The types an extension contributes to

MEMBER-74 An extension of a record contributes to the record.

MEMBER-75 An extension with a generic target, such as `extend <T> Vec<T>`, contributes to every implicit instance by name. A later step decides which body runs for an instance.

MEMBER-76 An extension of any other type, such as `extend i32` or `extend [u8]`, contributes to exactly that type.

MEMBER-77 A generic extension of a nullable of a record contributes to every nullable of an instance, and deduction decides the instance.

EXAMPLE: The block `extend <T> [T]?` contributes to every `[X]?`, as `extend <T> [T]` does to every `[X]`.

MEMBER-78 An `extend` block can stand in any file where its target type is visible.

#### 3.2.2 Targets

The five targets of MEMBER-79 to MEMBER-83 are errors at the target. The compiler reports each error once for each block.

MEMBER-79 An extension of a pointer is `SC282E`, generic or not. The rule covers `*T`, `*const T`, `unsafe *T` and a nullable pointer.

RATIONALE: The members of a pointer are those of its pointee, and `->` reaches them.

MEMBER-80 An extension of a function type is `SC283E`. The rule covers `fn(A) -> R` and `unsafe fn`, with a calling convention or without.

MEMBER-81 An extension of a bare type parameter is `SC284E`, because the target matches every type. The rule covers `extend <T> T`, bounded or not, and `extend <T> T?`.

MEMBER-82 An extension of a union is `SC361E`, generic or not. The rule covers a union that an alias names.

MEMBER-83 An extension of a generic fixed array, such as `extend <T> [T; 2]`, is `SC116E`.

MEMBER-84 A container of pointers, as in `extend <T> [*T]`, is a legal target.

MEMBER-85 A nullable is a legal target, as in `extend i32?`, `extend string?`, `extend Foo?`, `extend <T> [T]?` and `extend <T> Box<T>?`.

MEMBER-86 The members of an extension of a nullable are those of the nullable itself: `self` is the `T?`. A call `x.m()` therefore reads no value and is legal whether `x` is null or not.

MEMBER-87 Where both `extend T` and `extend T?` declare `m`, `x.m()` on a `T?` is that of the nullable and `x?.m()` is that of `T`.

MEMBER-88 A program reaches a static of an extension of a nullable through an alias, because `i32?` cannot head a `::` path.

EXAMPLE: With `type OI = i32?`, the call `OI::make()` reaches the static `make` of `extend i32?`.

MEMBER-89 A binary operator in an extension of a nullable is an operator of the nullable itself when all of these hold:

a. The operator is one of `+ - * / % & | ^ << >> < <= > >=`.

b. The program declares the record whose nullable is the target.

c. The extension is not generic.


MEMBER-90 For such an operator, `a + b` with `a` of type `Foo?` calls it with the operands as they are and reads no value. The use has no narrowing and no nullness error.

MEMBER-91 When `Foo` has such an operator too, the use on a `Foo?` is `SC384E`, which names both operators.

MEMBER-92 Every other operator in an extension of a nullable is `SC380E` at its declaration. These are the refused operators:

a. Any operator on the nullable of a primitive.

b. Any operator in a generic block.

c. Any operator on the nullable of a vector, a map, a set, a slice or a string.

d. The operators `==`, `!=` and `<=>`.

e. A unary operator or a compound operator.

#### 3.2.3 Statics of a primitive

MEMBER-93 A program reaches a static that an extension gives a primitive as `i32::make()` or `void::make()`.

MEMBER-94 The path is legal when its first `::` step names an extension member that the file sees. Otherwise the path is `R024E`.

#### 3.2.4 Access to the members of the type

MEMBER-95 An extension in the file that declares the type sees the `priv` members of the type.

MEMBER-96 An `impl` extension in the file of the interface sees the public members of the type.

MEMBER-97 An `impl` extension in the file of the interface sees the `prot` members of the type when the module of the type holds that file.

#### 3.2.5 Final extensions

MEMBER-98 An `extend` block with the mark `final` closes its target.

MEMBER-99 In a file that sees a final block, another `extend` block whose target matches the target of the final block is `SC393E`. The rule covers a plain block and an `impl` block.

A file sees a block by the rule of 3.2.6.

MEMBER-100 A final block that is not generic matches only its own type.

MEMBER-101 A generic final block matches every target that unifies with its pattern, the dependent target of a generic block included.

MEMBER-102 The diagnostic `SC393E` stands at the other block, with a note at the final block.

MEMBER-136 A `final class` closes itself: an `extend` block of it is `SC393E`, with a note at the class.

#### 3.2.6 Visibility

MEMBER-103 An extension contributes to the lookup of a translation unit if and only if the translation unit sees the file of the extension.

MEMBER-104 Member lookup, operator lookup, the statics of an extension, associated types and conformance all follow MEMBER-103.

MEMBER-105 A translation unit sees the `extend` blocks of these files:

a. Its own file.

b. Every file that it imports.

c. Every file that an imported file re-exports, transitively, within the limits of MEMBER-107.

d. The file that declares the extended record.

e. The files of the builtin library.


An extension that stands beside the declaration of its record thus travels with the record.

MEMBER-106 Every form of an import of the translation unit itself counts, a selective `import m::{x}` and an aliased `import m as n` included.

MEMBER-107 Past the imports of the translation unit itself, only a re-export carries extensions further. These forms re-export:

a. A `pub import`.

b. A `prot import`, when the translation unit is in the module of the file that wrote the import.


MEMBER-108 A `priv import` further along the chain carries no extension. A plain `import` is `priv`, so it carries none.

MEMBER-109 An `impl` that arrives only through a private import cannot meet a bound in the translation unit (`SC162E`). The message ends with `is implemented by an extension this file does not import`.

MEMBER-110 The standard library is not implicit: a translation unit sees it through its import, as it sees any other file.

MEMBER-111 The files that pass extensions differ from the files that pass names. A `prot` re-export passes names to any importer, and passes extensions only to a translation unit of the same module.

KS-SYN-0003 1.0-w01 3.6 states the rule for names.

MEMBER-112 A conditional extension passes one more test after MEMBER-103 (see KS-GEN-0002 1.0-w01 3.7). Each path of its condition resolves, in the scope of the asking translation unit, to the declaration that the file of the extension bound.

MEMBER-113 Operator lookup and conformance apply the same test to a conditional extension.

MEMBER-114 The file of a conditional extension sees the block also when the file does not declare the paths of the condition.

MEMBER-115 In that file, a use of the block from outside such a block is `SC343E`.

MEMBER-116 A member that the lookup misses because the file does not declare the path is `R025E` with a note.

EXAMPLE: The note is `an extension of 'string' declares 'cxx_size' only in a file that declares 'cxx::std::string'; this file does not`.

MEMBER-117 A conformance that the compiler misses for the same reason gets the same note.

MEMBER-118 For a member of an extension that the file does not see, the `R025E` carries a note, which names the extension and its file.

EXAMPLE: The note is `an extension of 'Point' in '<file>' declares 'twice'; import it to use it`.

MEMBER-119 When the file of the extension is under the directory of the importer, a fix-it inserts the import after the last import.

MEMBER-120 For an extension in another module, the fix-it imports the module when the module re-exports the file.

MEMBER-121 When the other module does not re-export the file, there is no fix-it, and a note says that the module does not export the file.

MEMBER-122 A generic body reaches members of a type parameter only through its bounds. What an extension contributes there is a conformance.

MEMBER-123 The compiler judges a conformance at an instantiation with the view of the translation unit that instantiates.

### 3.3 Inheritance

MEMBER-124 The compiler decides whether a type is derived from a base on canonical types.

MEMBER-125 Every implicit upcast, the cast `as` and the hint for a downcast use this decision.

MEMBER-126 The bases of an instance are the declared bases of its body with its arguments substituted (see KS-GEN-0002 1.0-w01 3.1).

MEMBER-127 The clause `derives virtual A` makes `A` a virtual base.

MEMBER-128 In an instance, the lookup searches a base that is a type parameter as the record of the argument (see KS-GEN-0002 1.0-w01 3.1.4.2).

MEMBER-129 Outside an instance, the lookup searches a base that is a type parameter as the class of the bound.

MEMBER-130 The lookup distinguishes a class that derives its own parameter by instance, so it searches `M<M<X>>` at both levels.

MEMBER-131 The hiding rule of overload resolution treats a class that derives its own parameter as deriving every class that derives its bound.

A member of the class therefore hides a member with the same signature that the lookup finds through the parameter.

### 3.4 Visibility of a member

MEMBER-132 The visibility of a member is that of the declaration that decides it. This is the declaration that writes a visibility keyword, and otherwise the declaration in the class.

MEMBER-133 An out-of-line definition, `fn C::m`, writes no keyword, so a `pub` in the class makes the method public from every file.

MEMBER-134 A visibility keyword on an out-of-line definition is `R071E`, with a fix-it that removes the keyword. The visibility in the class stands.

MEMBER-135 Notes and fix-its about access point at the declaration in the class.
