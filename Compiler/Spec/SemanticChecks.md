# Semantic checks

Document identifier: KS-TLC-0013  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: CHECKS  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

This document lists the checks of Sema that have no document of their own, and the solve of panic sets at the typed barrier. KS-TLC-0009 1.0-w01 3.2 places the checks and the solve in the order of phases.

A check reports, and marks what it reported. It does not stop the compiler, and KS-TLC-0009 1.0-w01 3.3.1 specifies the points where the compiler stops.

These documents specify the related checks:

a. The types of expressions: KS-TYP-0001 1.0-w01 3.1.

b. Lifecycle facts and moves: KS-MEM-0002 1.0-w01 3.1.

c. Conformance: KS-GEN-0003 1.0-w01 3.1.

d. Panic effects: KS-ERR-0001 1.0-w01 3.2.

e. `eval` contexts: KS-SYN-0002 1.0-w01 3.3.

## 3 Requirements

### 3.1 Checks

#### 3.1.1 Attributes

##### 3.1.1.1 Unknown, misplaced and unsupported attributes

CHECKS-1 An attribute on a declaration, a statement, an expression or a type is an error when it has no meaning where it stands. CHECKS-4 states the one exception.

CHECKS-2 The errors for an attribute are these:

a. `SC145E` is an unknown attribute.

b. `SC143E` is a misplaced attribute.

c. `SC144E` is an attribute with a bad argument.

d. `SC116E` is an attribute that is not supported.


CHECKS-3 An argument list on an attribute that takes none is `SC144E`, with a fix-it that removes the list.

CHECKS-4 `@layout(declared)` on a record with `ffi` linkage changes nothing and is a warning, `SC495W`.

CHECKS-5 An attribute with codes of its own has them listed with that attribute.

##### 3.1.1.2 Attribute @relocatable

CHECKS-6 `@relocatable` stands on a class, a struct or a union, and takes no arguments.

CHECKS-7 A record with `@relocatable` shall be relocatable.

KS-MEM-0002 1.0-w01 3.1.1 specifies when a record is relocatable.

CHECKS-8 `@relocatable` is `SC356E` on each of these records:

a. A record that is polymorphic.

b. A record whose transfer constructors are deleted.

c. A record that holds a base or a field that is not relocatable.


CHECKS-9 In case c of CHECKS-8, the error has a note at that base or field.

CHECKS-10 For `@relocatable`, a field whose type is a generic parameter is checked for each instance.

##### 3.1.1.3 Attributes @copy and @move

CHECKS-11 `@copy` or `@move` on anything but a constructor of a class, a struct or a union is `SC143E`. A constructor is a method with `self` that has the name of its type.

CHECKS-12 A `@move` constructor with a body that never writes `other` is `SC377W` when both of these hold for its class:

a. The destructor of the class has a body.

b. The class holds an address by value, in its own field or in a field of a base.


KS-MEM-0002 1.0-w01 3.1.3 specifies the transfer constructors.

##### 3.1.1.4 Attribute @deprecated

CHECKS-13 A use of a `@deprecated` declaration is `SC146W`, except inside the deprecated declaration itself. These are uses:

a. A name, a member step and a type segment.

b. An overload and a constructor.

c. A binary, an assignment or a unary operator.

d. A subscript, which is reported at its `[`.

e. A conversion, which is reported at the cast.


CHECKS-14 `SC146W` is reported once per position.

CHECKS-15 A `@deprecated` `@copy` constructor has a second report, `SC354W`, for the copies that name nothing. These are such copies:

a. A transfer of an lvalue, as CHECKS-16 lists.

b. An element of a tuple, list, set or map literal.

c. A loop binder.

d. The left operand of a derived binary operator.

e. A yielded const place.

f. A by-copy capture of a closure.


CHECKS-16 For `SC354W`, the transfers of an lvalue are these:

a. An initialization or a field initializer.

b. A by-value argument.

c. An assignment.

d. A return of anything but a local or a by-value parameter.


CHECKS-17 The copy of CHECKS-15 can be that of the type itself. It can also reach the deprecated constructor through a base, a field or a tuple element. The value of a nullable and the element type of a container are such routes as well.

CHECKS-18 The first note of `SC354W` ends at the copied expression. It has a `.copy()` fix-it when the type has a public `copy(const self)` that returns the type.

CHECKS-19 `SC354W` is not reported for a copy of a value of dependent type.

##### 3.1.1.5 Attribute @export

KS-FFI-0001 1.0-w01 3.3.6 specifies `@export`.

##### 3.1.1.6 Attribute @unavailable

CHECKS-20 `@unavailable("reason")` takes exactly one string literal, and applies to these:

a. A function, which includes a method, an extension member and a generic function.

b. An `eval` constant.

c. An enum variant.

d. A field.


CHECKS-21 Every use of an `@unavailable` declaration is `SC396E` at the use, with a note at the attribute.

CHECKS-22 A use inside any `@unavailable` declaration is not a use for `SC396E`.

CHECKS-23 An `@unavailable` function can omit its body, and the definition of an `@unavailable` function never reaches the backend.

CHECKS-24 An `@unavailable` variant or field stays in the layout of its type.

CHECKS-25 `@unavailable` is ill-formed on a virtual method and on an override.

CHECKS-26 An `@unavailable` member satisfies no interface requirement.

CHECKS-27 Inside an `eval if`, only the declarations of the taken branch exist.

##### 3.1.1.7 Attribute @init_priority

CHECKS-28 `@init_priority(N)` stands on a variable at file or module scope that is not `thread` or `eval`, and takes one integer literal. A misplaced one is `SC143E`, and any other argument is `SC144E`.

CHECKS-29 In a program, `N` is from 401 to 65534. In a library, `N` is from 102 to 399.

CHECKS-30 Any other `N` than CHECKS-29 permits is `SC395E`, with a fix-it that replaces it with the nearest value in range.

KS-TLC-0006 1.0-w01 3.3 specifies the effect of `@init_priority`.

##### 3.1.1.8 Attribute @link_section

CHECKS-31 `@link_section("name")` stands on a free function with a body or on a file-scope variable, and takes one plain string literal. A misplaced one is `SC143E`, and any other argument is `SC144E`.

CHECKS-32 The name of `@link_section` is spelled for the object format of the target. The form is `.name` on the Executable and Linkable Format and the Common Object File Format, and `__DATA,name` on Mach-O.

CHECKS-33 `@link_section` does not move the forwarder of an `@export` function.

CHECKS-34 A section holds functions, read-only data or writable data, and never a mix.

CHECKS-35 For CHECKS-34, a constant counts as writable data when its value is computed at start or its type has a destructor.

CHECKS-36 A mix that the file shows is `SC144E`. A name on Mach-O that is not `segment,section` is `SC144E` as well.

##### 3.1.1.9 Attribute @layout

CHECKS-37 `@layout(declared)` stands on a class, a struct or an enum with payloads. `@layout(c)` stands on a struct only.

CHECKS-38 Either form of `@layout` on a union, a plain enum or anything that is not a record is `SC143E`. Any other argument is `SC144E`.

CHECKS-39 Both forms of `@layout` keep the declared order of the fields.

CHECKS-40 Every field of a record with `@layout(c)` shall be trivial: its type is copied and destroyed as its bytes.

CHECKS-41 Each of these fields of a record with `@layout(c)` is `SC397E` at the field, with a note at the attribute:

a. A field whose type owns memory or has a destructor.

b. A field whose type is an enum, an array or a nullable that holds a type of case a.

c. A field that holds by value a record that the compiler stores in another order than declared.

d. A field whose type is a generic parameter, or an array or a type constructor of one.


RATIONALE: The attribute is judged where it is written, before any instance is known. This is the reason for case d of CHECKS-41.

CHECKS-42 A pointer is trivial for CHECKS-40.

#### 3.1.2 Type cycles

CHECKS-43 A type whose definition requires its own layout is `SC002E`.

CHECKS-44 Only by-value edges count for CHECKS-43. These are by-value edges:

a. Value members.

b. Bases.

c. The elements of a fixed array.

d. The value of a nullable.

e. The payloads of the variants of an ADT.

f. Generic arguments that are held by value.


CHECKS-45 A pointer edge does not count for CHECKS-43, because a forward declaration satisfies it.

CHECKS-46 A vector, a map or a set does not count for CHECKS-43. An enum payload that holds one of its own enum keeps its elements out of line and has a finite size.

CHECKS-47 A nullable holds its value in place, so `T?` inside `T` is a cycle.

CHECKS-48 The error gives the path of the cycle, and each step is an `SC002N` note. A closing field whose type is exactly the record has a `*` fix-it.

CHECKS-49 A by-value edge to a record that is only ever forward-declared is `SC227E`.

CHECKS-50 A generic argument binds a parameter of a generic record. The argument is a by-value edge only when that record holds the parameter by value in its own layout. This is read from the fields of the generic record.

EXAMPLE: The records `class U { var b: Box<U> }` and `struct A { var t: (i32, A) }` are reported.

#### 3.1.3 Operator declarations

CHECKS-51 Each of these operator declarations is `SC055E`:

a. `===` or `=` declared at all, because neither can be overloaded.

b. Both halves of a compound pair, such as `op +=` and `op +`.

c. A default argument on an operator.

d. An operand count other than one, besides the receiver, on an operator that takes one, such as `op []`.

e. A comparison or a containment `op in` that does not return `bool`.

f. An `op <=>` that does not return `Ordering`.

g. A compound assignment with a result.

h. An operator that is member-only declared in an extension.


CHECKS-52 The member-only operators of CHECKS-51 are `op []`, `op []=`, `op ->` and `op finally`. An `op finally` in an `extend` of a struct is `S110E`.

CHECKS-53 An extension can declare `op as`.

CHECKS-54 `op ()` takes any number of operands, zero included. A call whose argument count matches no `op ()` overload is an ordinary error of overload resolution.

CHECKS-55 An `op ->` that does not return a safe `*T` or `*const T` is `SC113E`.

CHECKS-56 An `op []` that returns nothing, or that returns an `unsafe *T`, is `SC114E`.

CHECKS-57 An `unsafe *T` result of `op []` or of `op ->` is refused even when it is dependent.

CHECKS-58 An `op panic` whose signature is not `const self` and `-> string` is `SC201E`.

CHECKS-59 An operator that shadows one derived from `op <=>` is `SC202W`.

CHECKS-60 An `op []` that returns a safe `*T` or `*const T` is a place operator. A use of it yields the pointee as an lvalue, which is const when the pointer was, and `&a[i]` takes the pointer back.

CHECKS-61 Any other result makes `op []` a value operator, whose use is an rvalue.

CHECKS-62 A type that declares `op []=` has a read form and a place form. KS-TYP-0001 1.0-w01 3.1.15.4 specifies the split subscript.

CHECKS-63 The pair of forms is held to these rules, and a breach of a rule is `SC280E` unless the rule gives another code:

a. `op []=` takes `self` and returns a `*T` or a mutable view `[T;]`. An `unsafe *T` is `SC114E`.

b. The `op []` beside it returns a `*const T`, a value or a view, and never a `*T`.

c. For one index type, both forms name one element.

d. A type that declares `op []=` inherits no place-returning `op []` from a base.

e. `op []=` is a member. In an `extend` block, or as a free function, it is `SC055E`.


CHECKS-64 An `op []=` with no result is a setter. KS-TYP-0001 1.0-w01 3.1.15.5 specifies the setter form.

CHECKS-65 A `var t = a[i..j]` binding that took the place form and is only read is `SC281W`.

#### 3.1.4 Class allocators

CHECKS-66 A class cannot declare its own allocator. Every `op new` and every `static fn op delete` is `SC149E` at its name, whatever its signature.

CHECKS-67 A destructor written `fn op delete(self)` is `S090E` in every file, with a fix-it to `finally`.

KS-MEM-0002 1.0-w01 3.1.16 specifies destruction and freeing.

#### 3.1.5 Packs

CHECKS-68 A type pack, a pack parameter or a pack-expanded variant in a position that does not take one is an error. The codes are `SC203E`, `SC204E`, `SC205E`, `SC206E` and `SC207E`.

CHECKS-69 `@inout` or `@move` on a pack parameter is `SC204E`, with no fix-it.

#### 3.1.6 Naming conventions

CHECKS-70 A declaration whose name breaks the convention of its kind is `SC388W`. The conventions are these:

a. `snake_case`, for variables, parameters, fields, pattern bindings, functions and methods.

b. `UPPER_SNAKE_CASE`, for constants.

c. `PascalCase`, for structs, classes, enums, unions, interfaces, type aliases and generic type parameters.


CHECKS-71 For CHECKS-70, a constant is a `const` at file scope, every `eval` binding and a generic value parameter. File scope includes the top level of a script. A `const` local or field is a variable.

CHECKS-72 The test of CHECKS-70 is on ASCII letters only. A leading or trailing `_`, the `#` escape and digits are ignored.

EXAMPLE: The names `T` and `HTTPServer` are `PascalCase`. The name `N` conforms to both `PascalCase` and `UPPER_SNAKE_CASE`.

CHECKS-73 The message of `SC388W` names the kind and the convention. It also names the conforming spelling when the respelling conforms and is not a C++ keyword.

CHECKS-74 These names are not checked for CHECKS-70:

a. A constructor, an operator, `main`, an enum variant, a module and an override.

b. A name that C or C++ spells: an `ffi` declaration, an imported one or an `@export` function.

c. A name that a macro expansion makes.

d. A parameter of an out-of-line definition, which is reported once, at the declaration.

e. A constructor written in an extension, which is `SC376E` alone.

f. A declaration that the compiler makes.

g. Library code.


CHECKS-75 `SC388W` is on by default. `-A SC388` and `@no_warn(SC388W)` silence it.

CHECKS-76 `SC388W` has fix-its that rename the declaration and every name of the file that is bound to the same entity. These are renamed:

a. Uses, calls, member accesses and type names.

b. Explicit generic arguments, named arguments and initializer fields.

c. The other declarations of the entity.

d. The constructors of a renamed type.

e. The same parameter of the other declarations of the function.


CHECKS-77 The rename of CHECKS-76 is all or nothing. No fix-it is attached in any of these cases:

a. A name with the same spelling has nothing bound to it, as a dependent use in a generic body.

b. A macro expansion made a use.

c. An override has the same spelling.

d. The new spelling already names something else in the file.


CHECKS-434 A positional argument after a named one is the warning `SC521W`. It goes to the first parameter that no name gives, and the fix-it writes the positional arguments first.

CHECKS-78 The fix-its of `SC388W` do not edit other files.

#### 3.1.7 Shadowing

CHECKS-79 A local binding that shadows a local of an outer scope of the same type is `R048W`. A binding of another type is not warned.

RATIONALE: An intended assignment that introduced a new binding looks like a shadow of the same type. A binding of another type is the point of a rebinding.

CHECKS-80 A type parameter list that reuses the name of a type parameter of a declaration around it is `R081E`. The enclosing declarations are the ones around the list in the source.

#### 3.1.8 Inferred nullables and pointers

CHECKS-81 A `var x = e` whose inferred type is nullable or a pointer is `SC226W` when no shorthand says so.

KS-TYP-0002 1.0-w01 3.1.6 specifies the declaration shorthands.

#### 3.1.9 Writes to a for binder

CHECKS-82 The first write to the binder of a by-value `for x in v` is `SC275W` when no read of `x` follows it in the body.

RATIONALE: Such a write has a meaning only for the element.

CHECKS-83 These are writes for CHECKS-82:

a. An assignment or a compound assignment to `x`, or to a field path of it.

b. An `&x` that is passed to an `@inout` parameter.


CHECKS-84 The note `SC275N` points at the binder. Where the loop accepts a `*x` binder, the fix-it inserts `*` and gives `for *x in v`.

CHECKS-85 A method call, a subscript, a `->` step and an argument count as reads for CHECKS-82.

CHECKS-86 These uses of `x` silence `SC275W`:

a. An `&x` that is not for an `@inout` parameter.

b. Any use inside a closure.

c. A write in a nested loop that also reads `x`.


CHECKS-87 `SC275W` does not check these:

a. `for *x`, `const` binders, binders with a written type and binders that borrow their element.

b. Elements that are pointers, nullable pointers or C++ references.

c. Dependent types.

d. Integer ranges, packs and `eval for`.

#### 3.1.10 Hooks of a generic base

CHECKS-88 A generic base of the form `B<C>` can declare a hook and call it on the derived type. A method of the derived class with the hook's name and parameter count is `SC278W` when the base declares no match for the method.

CHECKS-89 For CHECKS-88, a match is a base declaration of that name with the parameter types, the modes and the `self` constness of the method.

RATIONALE: The base keeps calling its own hook.

CHECKS-90 For CHECKS-88, `*T` and `unsafe *T` count as the same parameter type, and `*T?` counts as another.

CHECKS-91 `SC278W` has notes at the hook of the base and at the call. It has a fix-it when only pointer safety, nullability or `const` differs.

CHECKS-92 `@no_warn(SC278W)` silences the warning.

CHECKS-93 `SC278W` does not check generic methods, operators, and parameters of the base that depend on a type parameter.

#### 3.1.11 Free functions with no body that differ from a definition

CHECKS-94 A free function with no body and no definition on its chain can stand beside a second function in the same scope. The first is `SC488W` when all of these hold for the second:

a. It has the same name and parameter count.

b. It has a body.

c. It differs only in pointer nullability or `const`.

d. Every parameter mode is equal.


RATIONALE: The two functions are overloads, so a call that picks the one with no body has nothing to link to.

CHECKS-95 In `SC488W`, a label marks each differing parameter, and a note points at the definition. A fix-it rewrites the parameter to the type of the definition.

CHECKS-96 `SC488W` does not check these:

a. A method, an operator, a generic function and a variadic function.

b. An `inline` function, an `ffi` function and an imported function.

c. A pair in sibling `eval if` branches.


CHECKS-97 `@no_warn(SC488W)` silences the warning.

#### 3.1.12 The const-self lint

CHECKS-98 `-Wconst-self`, which is off by default, reports `SC273W` and `SC274W`.

CHECKS-99 `SC273W` is "method 'm' never mutates 'self'; declare it 'const self'", with a fix-it that inserts `const`.

CHECKS-100 `SC274W` is "'@inout' parameter 'p' is never mutated; declare it 'const'", with a fix-it that replaces `@inout` by `const`.

CHECKS-101 The lint claims a method or a parameter only when every use of it is a known read.

CHECKS-102 A call of a method that is itself a candidate of the lint counts as a read once that method is settled.

CHECKS-103 The lint considers only a function with a body that the translation unit defines. It does not consider these:

a. A generic function or a member of a generic type.

b. A virtual method, an override, or a method of a class with a polymorphic base.

c. A requirement.

d. An `ffi` function or one with a calling convention.

e. A generator, or an `async` or `eval` function.

f. `main`, a `-> !` function or a `@cold_path` function.

g. A `const` function, written or inferred.

h. A transfer constructor.

i. A member of a `where` group or of an ADT.


CHECKS-104 For a method, the lint also leaves out these:

a. A constructor, a destructor and an assignment operator.

b. An out-of-line definition.

c. A method of a record or extension that implements an interface.

d. A method outside a class, a struct or an extension.


CHECKS-105 The lint does not check library files.

CHECKS-106 The fix-it of `SC274W` edits only the declaration. A full correction also removes the `&` of each call.

#### 3.1.13 Patterns

CHECKS-107 A match that is not exhaustive is `SC120E`, in the statement form too. The error has an example of a value that no arm takes.

CHECKS-108 An arm that can never match is `SC121E`, and an alternative that can never match is `SC122E`.

CHECKS-109 A match on a `T?` that answers null first is checked over its other arms as a match on `T`.

KS-TYP-0002 1.0-w01 3.3.6 specifies `match` in the nullness analysis.

CHECKS-110 Integer ranges can complete a type.

CHECKS-111 Flags enums and imported C++ enums are open, and a match on one shall have a `default`.

CHECKS-112 A match on an `@open` enum that lists every variant is exhaustive. A `default` after the variants is not dead: it is the arm for the values that no variant names.

#### 3.1.14 Return paths

CHECKS-113 The body of a function that returns a value and can reach its closing brace is `SC104E`. A `-> !` body that can reach its closing brace is `SC105E`.

CHECKS-114 A call ends a path when its type is `!`.

CHECKS-115 A `match` ends a path only when it is exhaustive and every arm ends the path.

CHECKS-116 What cannot be judged counts as ending the path, so that no second error follows the first.

#### 3.1.15 Const functions and @pure

CHECKS-117 `fn f(...) const` and `@pure` are promises that the backend optimizes on without checking. The backend can delete a call whose result is unused, and can merge repeated calls.

CHECKS-118 A store that intervenes between two calls of a `@pure` function keeps the backend from merging them.

CHECKS-119 Each rule of the two promises is checked, and every violation is `SC200E`.

RATIONALE: A broken promise miscompiles with no other sign.

CHECKS-120 A function that makes either promise shall satisfy all of these:

a. It returns a value, and it returns at all: it is not `-> !`.

b. It is not `@unwind`.

c. It is not `virtual`, an `override` or an interface requirement.

d. It is not a generator or `async`.

e. Its result type owns no memory.


CHECKS-121 A function cannot make either promise when it takes one of these parameters by value:

a. A `@relocatable` parameter with a destructor.

b. A parameter that its body moves on.

c. Under the Microsoft C++ ABI, any parameter with a destructor.


CHECKS-122 Where the removal of the written `const` or `@pure` is the fix, the fix-it removes it.

CHECKS-123 A `const fn` reads only its inputs. These are not permitted in its body:

a. A read or a write of a global or a static. An `eval` constant is a value and not memory.

b. A dereference: `*p`, `p->x`, or `p[i]` on a pointer.

c. A read of a parameter that is passed by reference, as CHECKS-124 lists.

d. A checked downcast.

e. A volatile read.


CHECKS-124 For CHECKS-123, these parameters are passed by reference:

a. `@inout` and `@move` parameters, and `self`.

b. A `const` parameter of record type or of type-parameter type.

c. A by-value parameter of a destructive class.


CHECKS-125 A `const` pack is passed by value and is not one of the parameters of CHECKS-124. Any other by-value record parameter is allowed.

CHECKS-126 A `@pure` function writes no memory. These are not permitted in its body:

a. A write to a global or a static, which includes a static field of a record.

b. An assignment through a pointer, or through a field of C++ reference type.

c. An assignment to `self` or to a field of `self`.

d. An assignment to an `@inout` or `@move` parameter.


CHECKS-127 A `@pure` function can read memory, except a volatile.

CHECKS-128 For CHECKS-126, `__builtin_copy` is permitted when it writes only the storage of the function itself. Its destination is then the address of one of these:

a. A local.

b. An element of a local array.

c. A field of a local that is reached by `.` steps.


CHECKS-129 A step that names a static field or a field of C++ reference type does not qualify for CHECKS-128. The first is static storage, and the second is the object that the reference refers to.

CHECKS-130 A function that makes either promise calls only these:

a. A `const fn` or an `eval fn`.

b. A `@pure` function, when the caller is `@pure`.

c. A function of a file compiled earlier that inference proved const or pure.

d. A C or C++ function that has the corresponding promise in its header.

e. A builtin with no side effect.


CHECKS-131 These are calls for CHECKS-130, and follow the same rule:

a. A user operator and an `op as`.

b. A converting constructor.

c. An implicit conversion through an `@implicit op as`.

d. A `match` pattern that tests a record against a constant.


CHECKS-132 A function that makes either promise never calls through a function value, and never calls an interface requirement.

CHECKS-133 An argument that a call leaves to the default of a parameter is an error in a function that makes either promise.

CHECKS-134 For the two promises, a type owns memory when its copy or its destructor is not trivial. These are such types:

a. A string, a vector and a map.

b. A record that holds one.

c. A type that depends on a generic parameter.


CHECKS-135 These are not permitted in a function that makes either promise:

a. A local of a type of CHECKS-134.

b. A value of such a type that a call, a construction, a variant construction or a conversion makes.

c. A value of such a type from a string literal, an f-string, or a list, set, map or tuple literal.

d. A by-value copy of an owning lvalue into a parameter.


CHECKS-136 A read of a field of a by-value owning parameter is allowed.

CHECKS-137 These are not permitted in a function that makes either promise:

a. `assert`, `unwrap!` and an asserting downcast.

b. `crash!()` and a call of a `-> !` function, which are calls of functions that made no promise.


CHECKS-138 A `panic` statement is allowed in a function that makes either promise, because a panic is a return.

KS-ERR-0001 1.0-w01 3.1 specifies the model of panics.

CHECKS-139 In a function that makes either promise, `for x in e` iterates only over an integer range, a fixed array or a pack. A `@pure` function can iterate over a slice as well.

CHECKS-140 These are not permitted in a function that makes either promise:

a. `@cxx::new`, `@cxx::delete` and `@destroy`.

b. `spawn`, `thread` and `await`.


CHECKS-141 A run-time check that the compiler inserts itself is allowed in a function that makes either promise, and can stop the program there. The test of an integer division for zero is such a check.

CHECKS-142 The backend learns of a promise only for a function that is also proven to return. A function with a `while`, a `loop`, a C-style `for`, a label or a call cycle keeps its checks. So does one with a `for ... in`, unless it is over an integer range, a fixed array, a slice or a pack. Its promise is then not passed on.

CHECKS-143 A `const` array parameter, a static field of a record and a field of C++ reference type are memory. A read of one in a `const fn` is `SC200E`.

CHECKS-144 Inference leaves a function that reads memory of this kind at `@pure` at most.

CHECKS-145 With `-finfer-purity`, which is off by default, and one Kairo input, the same rules decide whether a function that made no promise keeps one. This decision reports nothing.

CHECKS-146 Inference leaves out more functions than the check does. Functions that can panic, generic functions and methods of polymorphic classes are among them.

CHECKS-435 A `const` or `@pure` function is `SC200E` when it has an effect through any of these: a constructor, a specialization, a field initializer, a parameter default, a C++ default argument, the initializer of a `thread` variable, a `volatile` field, or a write through a place that a call gives.

#### 3.1.16 Calling conventions

CHECKS-147 These rules hold for `@preserve_most`, `@preserve_all` and `@preserve_none`, and a breach is one of `SC134E`, `SC135E`, `SC136E` and `SC137E`:

a. A convention does not stand on code that Kairo does not call itself.

b. A convention is the same across an override set.

c. Every route that a call can take knows the convention.


CHECKS-148 Code that Kairo does not call itself is one of these:

a. A constructor, a destructor and an operator.

b. `main`.

c. A generator and an `async` function.

d. A closure.

e. An `eval fn`.


CHECKS-149 The conventions exist on x86-64 and AArch64. On another target, a convention is `SC137E`.

CHECKS-150 A convention on a function that C or C++ can see is `SC136E`. Such a function is an `ffi` declaration, or one that is not `priv` by its effective visibility.

#### 3.1.17 Inlining

CHECKS-151 `@no_inline` and `@always_inline` stand on a function or a method. Anywhere else, either is `SC143E`, and an expression other than a closure is such a place.

CHECKS-152 An attribute whose only target is a function, written before an expression other than a closure, is `SC143E` with a fix-it that removes it.

CHECKS-153 Both attributes on one function are `SC400E`, on one declaration or on two declarations of it.

CHECKS-154 Every declaration of a function has `@always_inline` or none does, as for `inline`. A disagreement is `R039E`.

CHECKS-155 In the intermediate representation of LLVM, the two attributes are `noinline` and `alwaysinline`, on every declaration of the function.

CHECKS-156 Every call of an `@always_inline` function is inlined. A function whose calls cannot all be inlined is `SC401E`, with a note at the attribute, in each of these cases:

a. The function has no body. It is an `ffi` declaration, a declaration that nothing defines, or an interface requirement.

b. The function is virtual, or it overrides a virtual method.

c. The function is a generator or an `async` function.

d. A file other than its own can call the function, and its body is not compiled into its callers.

e. A call path from its body comes back to it, directly or through other functions.

f. The function is used as a value anywhere: passed, stored, or its address taken.


RATIONALE: A call of a generator or an `async` function makes the frame, and the body runs when the frame is resumed.

CHECKS-157 For case d of CHECKS-156, another file can call an `ffi` function, or a function that is not `priv` by its effective visibility. The body of such a function is compiled into its callers when it is `inline` or generic.

CHECKS-158 `@always_inline` does not imply `inline`, because `inline` changes what the module exports. The fix-it for case d of CHECKS-156 writes `inline`.

CHECKS-159 The path of case e of CHECKS-156 follows the calls, operators and `for` loops whose function is known. It does not follow a call through a function value, an interface requirement or a virtual slot.

CHECKS-160 For case f of CHECKS-156, every use other than a call is reported, because a call through the value is indirect wherever the value goes.

#### 3.1.18 Overrides of a virtual method

CHECKS-161 When the base has a virtual of the same name and parameter count, an `override` is `SC150E` in each of these cases:

a. Its parameter types differ from those of the base method.

b. Its parameter passing differs from that of the base method.

c. The constness of its `self` differs.


CHECKS-162 An override keeps the parameter passing of the base method, and a note at the base method states this for case b of CHECKS-161.

CHECKS-163 A `const self` method over a virtual with a plain `self` is another method, and no `override` is written for it.

CHECKS-164 The return type of an override is compared with that of the method that it overrides. A mismatch is `SC297E` for a Kairo virtual and `SC294E` for a C++ one.

CHECKS-433 A method that is written both `virtual` and `override` is `SC375E`, in either order. The fix-it removes `virtual`.

CHECKS-436 An override of a `final` method is an error. `virtual` or `override` on a constructor, a method with no `self`, an interface method or beside `static` is `SC375E`, with a fix-it that removes the keyword.

CHECKS-165 For a C++ virtual, the check of the return type does this:

a. It leaves a pointer to a record to the backend.

b. It takes only an exact match for a reference.

c. It accepts `-> *T` over a `T&`.


CHECKS-166 For a Kairo virtual, the check accepts these return types:

a. The same type.

b. A pointer to the same record, or to one that derives from it, as CHECKS-167 limits.

c. A pointer to the same type that is not a record, with the same qualifiers.


CHECKS-167 In case b of CHECKS-166, the pointee is no more const or volatile than that of the base. The pointer can be safe or unsafe on either side.

CHECKS-168 For a Kairo virtual, the check rejects these return types:

a. Any value type other than the same one.

b. A value over `void`, and `void` over a value.

c. A pointer to an unrelated record.

d. A nullable pointer to a derived record, as `*D?` over `*B?`.

e. A pointee that is more qualified.


CHECKS-169 The fix-it for the return type of an override writes the return type of the base.

CHECKS-170 The return type of a method that overrides without the word `override` is compared too.

CHECKS-171 The backend checks a return type that depends on a type parameter, per instance.

#### 3.1.19 Allocator scope escapes

CHECKS-172 A pointer from an open `AllocatorScope` that visibly outlives it is `SC225W`.

CHECKS-173 For CHECKS-172, a pointer outlives the scope when it is one of these:

a. Returned.

b. Stored to a static or `thread` variable.

c. Stored to a variable declared outside the block of the scope.

d. Stored through a pointer, a field or an index whose base is a variable of case b or c.

e. Stored through a parameter.


CHECKS-174 The check of CHECKS-172 is within one function and follows pointers only.

#### 3.1.20 Unreachable code

CHECKS-175 `SC003W` is reported once for each run of statements after one that ends the path, up to the end of the block or a `label!`.

CHECKS-176 What ends a path is as 3.1.14 states, except that what cannot be judged falls through. Code that can run is therefore never called dead.

CHECKS-177 An infinite loop falls through only when a `break` leaves it.

CHECKS-178 A dead match arm is `SC121E` and not `SC003W`.

CHECKS-179 The top level of a script is checked as one block. A declaration between two runs of code is never part of a dead region.

#### 3.1.21 Jumps in scripts

CHECKS-180 In a script, a top-level `jump!` whose path crosses the line of a deferred binding, forward or back, is `SC238E` at the jump. Notes are at the binding and at the label.

KS-SYN-0005 1.0-w01 3 specifies script mode.

#### 3.1.22 Dispatch groups with where

KS-TYP-0005 1.0-w01 3.2.7 specifies how a `where` dispatch group is formed.

CHECKS-181 Each `where` dispatch group is judged as a whole.

CHECKS-182 These are `SC228E`:

a. A guard on an interface method, on an `unsafe` overload or on a declaration with no body.

b. A group with no fallback.

c. Members that disagree on the return type, `const self`, `inline`, `-> !` or linkage.


CHECKS-183 A member of a `where` group that is one of these is `SC116E`:

a. A member that is virtual or an override.

b. A member that is in an extension.

c. An operator or a constructor.

d. An out-of-line definition, or a member that is forward-declared.

e. A generator or an `async` function.

f. A member that has a default argument or is variadic.


CHECKS-184 The panic set of a `where` group is the union of the sets of its members. KS-ERR-0001 1.0-w01 3.2.2 specifies the inference of panic sets.

CHECKS-185 A `where` on an `eval fn` is `SC187E`. KS-SYN-0002 1.0-w01 3.3 specifies the rules of an `eval fn`.

CHECKS-186 The members of a generic `where` group are equal up to the names of their parameters. A disagreement on those names or on their bounds is `SC228E`, and two unguarded ones are `R029E`.

CHECKS-187 A generic `where` group with a pack parameter is `SC116E`.

CHECKS-188 Every guard is a run-time test, and so is a guard on a type alone, such as `sizeof T > 8`.

CHECKS-189 Guards are compared when they are conjunctions of comparisons of an integer parameter with a constant, and of `bool` parameters. Each of these is `SC229W`:

a. A guard that is inside an earlier one is unreachable.

b. A guard that meets an earlier one, with neither inside the other, overlaps.

c. A guard that never holds is empty.


CHECKS-190 Guards of the form of CHECKS-189 that together cover every value are a fallback.

#### 3.1.23 Closure captures

CHECKS-191 A closure captures its free automatic bindings. Statics and globals are named and not captured.

CHECKS-192 With no capture list, each binding is captured by copy, and a value of a `MOVE` type is moved in.

CHECKS-193 Under `|*|` or `|const *|`, each binding is captured by pointer. A named list captures as written.

CHECKS-194 `self` is captured implicitly, as the pointer that it is.

CHECKS-195 A binding that an enclosing closure holds by pointer is that pointer inside. An inner capture copies it or converts it.

CHECKS-196 One global is captured: a top-level `var` of a script that a closure in the top-level code uses. It is captured by copy, as a local is, when that closure and every closure around it ask for a copy.

CHECKS-197 In the case of CHECKS-196, `|*|`, `|*x|`, `||` and a list that leaves the variable out keep it named in place. Inside a closure that copied it, the name is the copy.

CHECKS-198 A free binding that a named list or `||` leaves out is `SC152E` at its first use. The error has a note at the declaration and a fix-it that names the binding.

CHECKS-199 A named function in a body that uses a local of the enclosing function is `SC151E`.

#### 3.1.24 Access

CHECKS-200 `pub`, `priv` and `prot` are enforced on what expression typing chose:

a. Every `.`, `->` and `::` step of a chain.

b. The constructor that a construction selected.

c. The fields that a named initializer fills.

d. The nested types that a type path names.

e. The member operator that an operator expression or a cast selected.


CHECKS-201 Top-level declarations that another file reaches, through a module or named as a type, follow the rule of CHECKS-200 as well.

CHECKS-202 `priv` is the access of the declaring file, every function in it included, and of the class itself. A method of the class reaches a `priv` member wherever the method is defined.

CHECKS-203 `prot` is the access of the module of the declaring file, which is the tree under the nearest `module.k`. For a member, it is also the access of the classes that derive from its class.

CHECKS-204 An unmarked declaration is `priv`, or `prot` in a module.

CHECKS-205 In the libraries shipped with the compiler, the unmarked variables of a class are `priv` and every other unmarked declaration is `pub`.

CHECKS-206 A member of a struct with no visibility keyword is `pub`, wherever the struct is declared.

CHECKS-207 An access violation is `SC242E`, with a fix-it to `pub`. There is no fix-it when the refusal is through a `derives` edge.

CHECKS-208 `SC272W` is added when a `prot` was refused only because its file has no `module.k`.

CHECKS-209 An `extend` is outside code, and never a class that derives from anything. An `extend Derived` does not get the `prot` members of the base of `Derived` through `Derived`.

CHECKS-210 An `extend` reaches the members of CHECKS-209 as any code does, from a file in the module of the file that declares the member.

CHECKS-211 An extension counts as the class of its target only in the file of the target.

CHECKS-212 An edge `derives priv Base` or `derives prot Base` narrows a member of the base that is reached through the derived class. The member is then for the file of that class. Under `prot`, it is also for the subclasses of the class and for the module of that file.

CHECKS-213 The narrowing of CHECKS-212 is judged for a member reached through a value, and for one named through the class by a `::` path. A path through an alias of the class, or through a class that derives it, is judged as well.

CHECKS-214 A subclass in a file outside the module reaches a `prot` instance member only through an object of its own kind. This object is one of these:

a. `self`.

b. Another object of that class, or of a class that derives it.


CHECKS-215 For CHECKS-214, a bare `*Base` and a sibling are never objects of the subclass's own kind.

CHECKS-216 A subclass in a file outside the module reaches a `prot` constructor only as a base initializer.

CHECKS-217 The access rules of an imported C++ member are those of C++.

CHECKS-218 To C++, a `prot` member of a class is `protected:`. It is `public:` when the file of the class is under a `module.k`. C++ has no module access, so Kairo alone keeps the member to the module.

CHECKS-219 A `priv` or `prot` member implements an interface requirement only for an `impl` that is declared in the file of the member. The `impl` stands on the record or on an `extend` there.

KS-GEN-0003 1.0-w01 3.1.4 specifies the diagnostics of conformance.

#### 3.1.25 Conditional extensions

CHECKS-220 A conditional extension exists only in the files that declare its paths.

KS-GEN-0002 1.0-w01 3.7 specifies conditional extensions.

CHECKS-221 The file of a conditional extension can itself not declare the paths of the extension. A use of a member of the block from the rest of that file is then `SC343E`, with a note at the extension.

RATIONALE: The rest of that file is unconditional code.

CHECKS-222 The members of a conditional extension can use each other.

CHECKS-429 A call of a member of a conditional extension for a type that the `derives` test of its clause rules out is `SC153E`, as for the other tests of the clause. So is a cast through an `op as` of the extension. A type that is or derives a class from C++ is not judged by this test.

#### 3.1.26 Field defaults

CHECKS-223 The default of a field reads only fields that are declared before it. Any other read is `SC178E`, which names both fields and has a note at the later one.

CHECKS-224 For `SC178E`, a static field is never refused as a source.

CHECKS-225 The initializer of a static reads no instance field, and such a read is `SC177E`.

CHECKS-226 A static with no initializer whose type has no default is `SC179E`.

CHECKS-430 A variable of a module, of a `pub { }` or `priv { }` group, or of an `ffi` or `eval` block is a global, as one at file level is. With no initializer and a type that has no default, it is `SC179E` at the declaration. A global of a class whose base leaves a field unset has no default.

#### 3.1.27 Fields with no default

CHECKS-227 A class or struct that declares no constructor is built by its implicit default constructor or by braces. A field with no initializer then starts from the default of its type.

CHECKS-228 In a record that declares no constructor, a field whose type has no default is `SC371E`, unless the field can stay unset as CHECKS-229 states.

CHECKS-229 A field can stay unset when its type is one of these:

a. `bool`, or a mask.

b. A safe pointer `*T`.

c. A closed enum with no variant of value 0.

d. An array of these.

e. A class or struct that declares no constructor and whose own fields are of these kinds.


CHECKS-230 The error of CHECKS-228 is reported once for each field, with a note at the field and a fix-it that inserts ` = ...`.

CHECKS-231 After the error of CHECKS-228, the record is well-formed for the checks that follow. A local of the type, a construction, a base or a field of the type is not a second error.

CHECKS-232 The implicit default constructor, and braces that leave out a field that can stay unset, build the record with that field unset. The rules of 3.1.29 then follow the field.

CHECKS-233 A `const` field with no initializer is an error at the use.

CHECKS-234 A base that cannot be built from nothing is `SC181E` at a class that declares no constructor. A local, a construction or a class that derives that class is not a second error.

CHECKS-235 A class that declares no constructor can derive a base whose fields can stay unset. It takes those fields as its own, they are left unset as 3.1.29 describes, and the base is not `SC181E`.

CHECKS-236 A class that declares a constructor and does not build a base of the kind in CHECKS-235 is `SC181E`.

CHECKS-237 An instance of a generic record is judged by its own fields. When an argument leaves a field with no default that cannot stay unset, a use of `Box<Pay>()` is `SC250E` and `Box<Pay>{}` is `SC371E`. Each error names the field.

CHECKS-238 In the case of CHECKS-237, an argument such as `bool` leaves the field unset.

CHECKS-431 Braces in a generic body that leave out a field whose type is a parameter are judged at each instance. A `const` field, or a field of a record with a constructor, needs a default there, and the error is `SC371E`. A `var` field of a struct with no constructor can stay unset until it is read.

CHECKS-432 Braces build a class with no virtual method in place, and a `const` number that they leave out inside it is 0. A class with a virtual method, its own or a base's, is built only by its constructor, so leaving out a field of that class is `SC371E`.

CHECKS-239 For the checks of 3.1.27, a record that is only forward-declared is `SC227E` at that edge.

CHECKS-240 For the checks of 3.1.27, a generic record is checked at its pattern, and dependent fields are not judged there.

CHECKS-241 A record that declares a constructor is checked per constructor, with `SC173E`, `SC179E` and `SC181E`.

#### 3.1.28 Locals with no default

CHECKS-242 A local that is declared without an initializer starts from the default of its type.

CHECKS-243 A local whose type has no default holds no object until a whole assignment, `x = e`, in its scope builds it.

CHECKS-244 On a path that has not assigned a local of CHECKS-243, each of these is `SC179E` at that use, with `SC179N` at the declaration:

a. Reading it.

b. Passing it.

c. Capturing it.

d. Writing a part of it.

e. Calling `finally()` on it.


CHECKS-245 After a join of paths, a local of CHECKS-243 holds an object only when every incoming path assigned it. Paths join as they do for use after move, which KS-MEM-0002 1.0-w01 3.1.6 specifies.

CHECKS-246 A whole assignment that is reached where a local of CHECKS-243 can hold an object destroys that object first. An exit on a path that never assigned the local destroys nothing.

CHECKS-247 A local of CHECKS-243 that nothing in its scope assigns is accepted and never holds an object. Any use of it is `SC179E` at the use.

CHECKS-248 A type parameter has no default when its bounds declare no constructor that takes no arguments. An associated type of a type parameter follows the same rule.

CHECKS-249 With CHECKS-248, a `var t: T` is judged once, in the generic body, and never at an instance. A branch of an `eval if` is left to its instance.

CHECKS-250 A local of CHECKS-248 that nothing in its scope assigns or names is `SC001W` at its declaration.

CHECKS-251 A declaration that a later assignment cannot build is `SC179E` at the declaration. These are such declarations:

a. A static, a global, a `const` and the variable of a C-style `for`.

b. A local of a constructor, or of an `eval`, `async` or `finally` body.

c. A local of the top-level statements of a script.

d. A local that is assigned inside a `finally` body.

e. When something assigns it, a fixed-size array or a record that is only forward-declared.


CHECKS-252 The rules of 3.1.28 do not affect a local with an initializer, or of a type with a default.

CHECKS-411 `var x: T = default` is the declaration `var x: T`. It has the same value, storage, lifetime and constant evaluation. The same holds for a field.

CHECKS-412 The parser leaves `init` null. It stores the range of the word in `default_init` of the `VariableDecl` or the `FieldDecl`. A reader of `init` treats both forms alike.

CHECKS-413 With `= default`, a type with no default is `SC519E` at the word `default`. A later assignment, or one in a constructor, does not change this.

CHECKS-414 The message of `SC519E` gives the reason that `SC179E` gives. The error has no fix-it.

CHECKS-415 `SC519E` also holds for a declaration in a module, a `pub { }` group, an `ffi` block or an `eval` block.

CHECKS-416 A record type can have a value with a field unset, as CHECKS-253 describes. For a local or a non-static field of such a type, `= default` is no error. The field stays unset, and a read of it before it is set is `SC179E`.

CHECKS-417 `= default` on a global or a static of a type of CHECKS-416 is `SC519E`.

CHECKS-418 A tuple or an array with an element of a type of CHECKS-416 has no default. Delayed init does not follow the fields of an element.

CHECKS-419 A tuple local of CHECKS-418 without an initializer is built by the assignment that sets it whole. A read before that is `SC179E`.

CHECKS-420 With `= default`, a type parameter needs a bound that gives a constructor without arguments. Without one it is `SC519E`, also as an element of an array or a tuple, at any depth. An associated type follows the same rule. `Substitution::why_param_default_refused` decides it.

CHECKS-421 `[T]`, `{K: T}`, `T?` and `*T?` have a default for every `T`. A branch of an `eval if` is left to its instance.

CHECKS-422 A declaration with `= default` and no type is `SC046E`.

CHECKS-423 `= default` gives no value where one is required. An `eval` constant is `SC185E`. A `const` field that a constructor does not assign is `SC173E`.

#### 3.1.29 Fields left unset

CHECKS-253 A construction can leave a field of a local unset, as 3.1.27 describes. Braces that leave the field out do so, and so do `R()` and `var r: R` of a record that declares no constructor.

CHECKS-254 A field that CHECKS-253 leaves unset holds no value until a store to it, `r.f = e`, or a whole assignment that sets it.

CHECKS-255 A read of such a field, or of anything that holds it, on a path that has not set it is `SC179E` at the read. `SC179N` notes are at the construction and at the field. These are reads:

a. A read of the field or of a part of it.

b. A store through the field when it is a pointer.

c. A copy, a move or a pass of the record or of an enclosing field.

d. The address of the record or of an enclosing field.

e. A method call on the record or on an enclosing field.

f. A capture, or a return.


CHECKS-256 Paths join as CHECKS-245 states. After a join, the field is set only when every incoming path set it.

CHECKS-257 The other fields of the record are read freely.

CHECKS-258 Only a local is followed as CHECKS-255 states. Anywhere else, a value that leaves such a field unset is used whole where it is built, and is `SC179E` at the value.

CHECKS-259 The places of CHECKS-258 include these:

a. An argument or a return value.

b. The operand of `@create`.

c. The initializer of a global or of a field.

d. The right side of a store through a pointer or into an element.


CHECKS-260 A global or a static of such a record type with no initializer is `SC179E` at its declaration.

CHECKS-261 A record that declares a constructor follows 3.1.31 instead of 3.1.29.

#### 3.1.30 Base initializers

CHECKS-262 `Base::Base(self, args)` is legal only in these conditions:

a. It is one of the leading statements of a constructor.

b. It is for a direct or virtual base.

c. `self` is its first argument.

d. It stands once for each base.


CHECKS-263 Any other call of a constructor by name than CHECKS-262 is `SC180E`.

CHECKS-264 A constructor that does not initialize a base with no default constructor is `SC181E`. This holds for every constructor of a class that derives such a base.

CHECKS-265 A base has no default constructor when it declares none, when the one it has is deleted, or when it has only a transfer constructor.

#### 3.1.31 Constructor initialization

CHECKS-266 A const field with no declared initializer is assigned on every path through each constructor, exactly once and never in a loop. A breach is `SC172E` or `SC173E`.

CHECKS-267 A const field with a declared initializer is never assigned, and an assignment is `SC172E`.

CHECKS-268 Outside a constructor of its own record, no const field is assigned. An assignment there is `SC171E`.

CHECKS-269 A field with no initializer whose type has no default is assigned on every path through each constructor. A constructor that leaves it out is `SC173E`.

CHECKS-270 The first whole write of a field of CHECKS-269 initializes it, and later writes are assignments. A write of a part of the field before the first whole write is `SC175E`.

CHECKS-271 A C++ record has a usable default constructor when C++ can build it with no arguments. These leave it without one:

a. No default constructor that C++ finds.

b. An ambiguous, a deleted or a non-public default constructor.

c. An aggregate with a `const` or reference member, or a member with no default, which deletes its implicit default constructor.


CHECKS-272 A field whose type is a C++ record with no constructor of the kind in CHECKS-271 is `SC173E` when a constructor leaves it out. A local of such a type with no initializer follows 3.1.28.

CHECKS-273 An array field can be initialized element by element, `self.f[k] = e`, when all of these hold:

a. It has one dimension and a known length.

b. It is not const, and its type has no default.

c. Each `k` is a constant, and every `k` up to the last index is written exactly once on every path.

d. No element is written in a loop.


CHECKS-274 These are the errors for CHECKS-273:

a. `SC173E` is an element that some path leaves out.

b. `SC175E` is a read of the array, or a use of `self`, before the last element of the array.

c. `SC176E` is an element that is written twice, in a loop or with an index that is not a constant.


CHECKS-275 An array field is assigned once. Its one whole write in a constructor initializes it, on every path or on none. A write on some paths only is `SC173E`, and a second whole write is `SC071E`.

CHECKS-276 The bases are constructed before the code of the constructor itself runs. From the first statement, a field of a base can be read, written whole or in part, and updated in place.

CHECKS-277 A const field or an array field of a base is no more assignable in a constructor than anywhere else.

CHECKS-278 The body of a constructor is read in two parts. The first part runs before the object exists. It ends at the later of these:

a. The last top-level statement that assigns a const field or a whole array field.

b. The statement of CHECKS-279, for each other required field and for each array that is built element by element.


CHECKS-279 For case b of CHECKS-278, the statement is a top-level one. It is the first after which the field or the array is assigned on every path.

CHECKS-280 In the first part of a constructor, `self` appears only in these forms:

a. `self.f = e`.

b. A read of a field that is already assigned on every path.

c. A use of a field of a base.


CHECKS-281 In the first part, any use of `self` other than CHECKS-280 permits is `SC175E`, and a method call on `self` is such a use. A `return` in the first part is `SC174E`.

CHECKS-282 These constructors are `SC116E`:

a. A generic constructor that initializes a const field or a field in place.

b. A constructor with an expression body on a record with a field that requires initialization.

c. A constructor with `try`, `finally`, an `inline` block, `label!` or `jump!` in the first part.

d. A constructor that carries a static or array local across the two parts.

e. A constructor that initializes in place an array field of arrays, or of generic length.


CHECKS-283 A record with a const field cannot be assigned member by member. A transfer constructor with a body still rebuilds it.

#### 3.1.32 Array indices

CHECKS-284 The index of a builtin subscript on a fixed array of known extent can fold to a value outside the array. A value is outside when it is negative or not less than the extent. The error is `SC291E`, at the index.

CHECKS-285 In a write that builds an element of an array field, as CHECKS-273 states, the error of CHECKS-284 is `SC176E` instead.

CHECKS-286 The check of CHECKS-284 leaves out an extent that is a generic parameter, an index that is not constant, and a slice.

CHECKS-287 A subscript that is proven in range has no run-time check. A subscript is proven in range in either of these cases:

a. The index is a constant that is less than the extent.

b. The index is the binder of a loop of CHECKS-288.


CHECKS-288 Such a loop is an enclosing `for i in lo..hi` whose bounds are constants within the extent, and whose body never writes the binder.

CHECKS-289 The expressions `p + k` and `p - k` with a constant `k` are `SC363E` when they land before `a[0]`, or past one past the end. In both, `p` is `&a[c]` for a constant `c`.

CHECKS-290 For CHECKS-289, `&a[c]` is written in place, or held in a local that satisfies both of these:

a. Nothing assigns or steps the local.

b. The mutable address of the local is not taken.

#### 3.1.33 Array sizes

CHECKS-291 A fixed array whose size in bytes is larger than the largest object that the target allows is `SC498E`, at its extent. A record element counts at least one byte.

CHECKS-292 A repeat count is checked in the same way as an extent.

CHECKS-293 In a generic body, an array whose element or extent depends on a parameter is checked at each instance.

#### 3.1.34 Kind bounds and bases

KS-GEN-0003 1.0-w01 3.1 specifies the `impl` and `derives` bounds.

CHECKS-294 The kind bounds of each live instance are checked. For `T: class`, `struct`, `enum` or `union`, the argument shall be a record that is declared with that keyword.

CHECKS-295 An argument that breaks CHECKS-294 is `SC292E` at the use, with a note at the bound and the instantiation chain.

CHECKS-296 A dependent argument of a kind bound is left to the instance of the enclosing generic.

CHECKS-297 What a class `derives` shall be a class that is not `final`. The class is a Kairo class, or a class or struct of an imported C++ header.

CHECKS-298 Each of these after `derives` is `SC353E` at the edge, with a note at the declaration of the named type:

a. A primitive, an enum or a union.

b. A Kairo struct.

c. A pointer type.

d. An interface, for which the message names `impl`.

e. A `final` class.


An interface after `derives` in a bound, a `requires` clause or a condition is `SC353E`. The error stands at the name of the interface and has a note at its declaration. The bound then gives the body nothing and adds no second diagnostic.

CHECKS-299 An alias of a class, an instance, a dependent base, a base that is a type parameter and a `priv` edge are accepted after `derives`.

CHECKS-300 A forward-declared base is `SC227E`.

#### 3.1.35 Scoped allocators

CHECKS-301 `@allocator` in any position but a function, a block, a class or a struct is `SC143E`.

KS-SYN-0004 1.0-w01 3.1.5 specifies the effect of `@allocator`.

CHECKS-302 These are `SC366E`:

a. Arguments of `@allocator` that are not one type.

b. `@allocator` on a function with no body, or with an expression body and no return type.

c. `@allocator` on an `extend`, for which the fix-it removes the attribute.

d. A second `@allocator` on one record.


CHECKS-303 A `yield` inside a function or block that has the attribute is `SC367E`, with a note at the attribute.

RATIONALE: A scope that stays open across a suspension is in effect for the caller.

CHECKS-304 The check of CHECKS-303 is lexical. A closure or function that is declared inside does not count, and a generator that is called inside a scope is accepted.

CHECKS-305 The `A` of a class or struct shall be an `ArenaAllocator`. Any other `A` is `SC162E`.

#### 3.1.36 Unsupported constructs

CHECKS-306 A well-typed construct that the compiler cannot compile is `SC116E`. These are such constructs:

a. A ranged `for` over a builtin container that uses the builtin fallback and not the `op in` of the type.

b. `label!` and `jump!` in user code.

c. A non-generic ADT enum whose payload has a lifecycle that is not known until instantiation.

d. An initializer on an `eval` field of array type.

e. An initializer that is not a list literal on another field of array type.

f. A ranged `for` over an array whose length is a generic parameter.

g. `spawn` and `thread` expressions.

h. A call through a pointer to an interface.

i. An `eval { }` block in a function body.

j. An attribute on an expression, other than the allocation attributes.

k. An `eval for` directly in a module or class body.

l. A generic closure, `fn <T>(x: T)`, except as CHECKS-310 states.

m. A function or a type declared in a body that names a generic parameter of a declaration around it.

n. An `extend` in a body.

o. An `ffi` block in a function body.

p. A context binding, `x as var r { }`.

q. A `test "name" { }` block.

r. A pack expansion over a pattern, `Box<T>...`, in the type of a pack parameter or in a type argument.

s. A match test that cannot be compiled.


CHECKS-307 For case a of CHECKS-306, the builtin containers are a vector, a set, a map and a string.

CHECKS-308 For case e of CHECKS-306, an initializer that copies an array is `SC083E` first.

CHECKS-309 For case j of CHECKS-306, an attribute that applies only to a function is `SC143E`, unless the expression is a closure.

CHECKS-310 A generic closure is compiled when it is the initializer of a local `var` or `const` with no written type. The body that declares the local calls it by name.

CHECKS-311 A generic closure is `SC116E` in each of these places and forms:

a. At file scope.

b. As an argument or a value.

c. With bounded or value parameters.

d. Inside a generic function or another generic closure.


CHECKS-312 A file-scope `eval { }` block is accepted.

CHECKS-313 A plain enum that is declared generic is `SC197E`.

CHECKS-314 An interface that is written where the type of a value goes is `SC332E`. These are such places:

a. The type of a variable, a parameter, a field or a return.

b. An element or a generic argument of such a type.

c. A generic argument in an expression.

d. The operand of `sizeof` or `alignof`.


RATIONALE: An interface is a set of requirements and has no values of its own.

CHECKS-315 A pointer to a `virtual interface` is `SC116E`, and a pointer to a plain interface is `SC332E`.

#### 3.1.37 Flag gates

CHECKS-316 A use of a language feature that a flag turns off is `SC198E`. The flags are `--no-unsafe`, `--no-fp`, `--no-ffi`, `--no-cxx`, `--no-yield` and `--no-modules`.

CHECKS-317 A declaration that exceeds a `--cmax-*` limit is `SC199E`.

KS-TLC-0002 1.0-w01 3 specifies the flags of the driver.

CHECKS-318 `--no-cxx` refuses an `ffi` block or import whose language is C++, in any spelling. `ffi "C"` stays legal.

CHECKS-319 Only the files of the program itself are checked against these flags.

#### 3.1.38 Field order

CHECKS-320 `OPT003W` is reported on a struct, a class or the payload of an enum variant that satisfies both of these:

a. It keeps its declared order.

b. Its order leaves padding that the same fields, ordered by alignment and then by size, widest first, remove.


CHECKS-321 `-Wfield-order` also reports a record that the compiler stores in a better order.

CHECKS-322 `OPT003W` gives the size as written and as reordered, and the note `OPT003N` lists the order. Fields that tie keep their order.

CHECKS-323 Behind an enum tag, the order of CHECKS-320 fills the gap first. Each next field is chosen by these tests, in order:

a. The least padding.

b. The widest alignment.

c. The largest size.


CHECKS-324 An enum payload is reported only when reordering lowers the widest payload of the enum.

CHECKS-325 `OPT003W` is not reported for these:

a. Unions.

b. `@packed` and `@pack` records, and records with a `@fieldwidth` field.

c. `ffi` and imported records.

d. Generic records.

e. Classes with a base or a virtual method.

f. Records with a field of unknown size.

g. Library code.

#### 3.1.39 Fields of a union

CHECKS-326 Each field of a union shall be trivial: its type is copied and destroyed as its bytes.

CHECKS-327 A field that breaks CHECKS-326 is `SC481E` at the field, with a note at the declaration of the type. Its type owns memory or has a destructor, or is an enum, an array or a nullable that holds one that does.

CHECKS-328 A field of a union whose type is a generic parameter is not judged at the declaration.

#### 3.1.40 Structs

##### 3.1.40.1 Members, bases and modifiers of a struct

CHECKS-329 A struct is its fields. Copy, move and destruction of a struct are memberwise and run no code of the struct itself.

CHECKS-330 A struct or union body that declares `@copy`, `@move` or `op finally` is `S110E`, in a visibility group too. An `op finally` in an `extend` of a struct is `S110E` as well.

CHECKS-331 These modifiers are errors:

a. `derives` on a struct is `S111E`.

b. `virtual` or `override` on a struct, a union or a member of one is `S112E`.

c. `final` is `S113E`.


CHECKS-332 The members of a struct are `pub` wherever it is declared.

CHECKS-333 `priv` or `prot` on a member of a struct is obeyed and is `S114W`, except in the libraries shipped with the compiler.

##### 3.1.40.2 Field order at an ffi "c" function

CHECKS-334 A struct whose fields are stored in another order than declared is `SC394E` at a parameter or the return type of an `ffi "c"` function. This holds by value and through a pointer, and also for a struct that holds such a struct by value at any depth.

CHECKS-335 The error of CHECKS-334 has a note at the struct and a fix-it that adds `@layout(declared)`.

CHECKS-336 The check of CHECKS-334 runs in library code too.

CHECKS-337 A struct keeps its declared order in each of these cases:

a. It is `ffi`, `@packed`, `@pack`, `@align`, `@layout(declared)` or `@layout(c)`.

b. It has an `@align` or `@fieldwidth` field.

c. It holds a field with a constructor or a destructor.

##### 3.1.40.3 Construction with braces

CHECKS-338 Braces build a struct field by field whatever constructors it declares, and no constructor runs.

CHECKS-339 A field that braces leave out takes its default. A field whose type has no default follows these rules:

a. In a struct with no constructor, a field that can stay unset stays unset.

b. In a struct with no constructor, a field that cannot stay unset is `SC371E` at the declaration.

c. In a struct that declares a constructor, the field is `SC371E` at the braces, whatever its type.


CHECKS-340 A const field that stays unset under case a of CHECKS-339 is `SC371E` at the braces.

CHECKS-341 Braces on a class that declares a constructor are `SC088E`.

CHECKS-342 Braces on a struct that declares a constructor and has an array field whose length is a value parameter are `SC116E`.

##### 3.1.40.4 Members given for Eq, Hash and Ord

CHECKS-343 A struct whose head lists `impl Eq`, `impl Hash` or `impl Ord` and declares no member for it is given one over its stored fields. The fields are taken in declared order, and static fields are skipped.

CHECKS-344 The members that CHECKS-343 gives are these:

a. `op ==` for `Eq` or `Hash`, unless `Ord` is listed too or the body writes `op ==` or `op <=>`.

b. A lexicographic `op <=>` for `Ord`.

c. `hash` for `Hash`, which feeds each field to the one hasher.


CHECKS-345 A member of the same kind that is written in the body, or in an `extend` of the struct, replaces the given one.

CHECKS-346 The given members are public, and are checked as members that the program wrote.

CHECKS-347 A field whose type does not implement the interface is `SC398E` at the field, with a note at the `impl`. The given members are then left without bodies, so that nothing else is reported.

CHECKS-348 A pointer field under `Hash` is `SC398E`.

CHECKS-349 For CHECKS-347, a field whose type depends on a generic parameter is judged for each instance.

CHECKS-350 The program can write `op ==` or `op <=>` where CHECKS-343 still gives a `hash` or `<=>` from every field. The given member is then `SC399E` at the `impl`, with a note at the written member.

RATIONALE: The given member of CHECKS-350 disagrees with the written one.

CHECKS-351 A class is given none of these members.

#### 3.1.41 Program handlers

##### 3.1.41.1 Kind and signature of a handler

CHECKS-352 A program can define one handler of each kind. The kinds are these:

a. `@handler(oom)` marks the function that is called when an allocation that does not report failure gets no memory.

b. `@handler(crash)` marks the function that a crash calls with the message bytes and the exit status.

c. `@handler(signal)` marks the function that CHECKS-353 describes.


CHECKS-353 The function of `@handler(signal)` is called in place of raising a signal that the program raises itself. It is also called for a fatal signal or processor fault that the target delivers to the program.

CHECKS-354 On a hosted target, the signals that the target delivers are `SIGSEGV`, `SIGBUS`, `SIGFPE` and `SIGILL`. On a target with no operating system, they are the exception vectors of the processor.

CHECKS-355 A handler is a free function that is defined in the program, with a body at file scope. A handler shall satisfy all of these:

a. It is not generic, and it is not `eval` or `async`.

b. It cannot panic or unwind.

c. It has no `@export`.

d. It is not the entry point.


CHECKS-356 The signature of a handler is fixed:

a. For `@handler(oom)`, `(size: usize, align: usize) -> !` or `(size: usize, align: usize) -> bool`.

b. For `@handler(crash)`, `(msg: *const u8, len: usize, code: i32) -> !`.

c. For `@handler(signal)`, `(msg: *const u8, len: usize, signal: i32) -> !`.


CHECKS-357 Any other signature than CHECKS-356 gives is `SC389E`.

CHECKS-358 A second handler of one kind in a file is `SC390E`. One in another file of the program is a duplicate symbol at the link, `L002E`.

##### 3.1.41.2 Attribute @handler(oom) and a failed allocation

CHECKS-359 After a `@handler(oom)` returns true, the allocation is tried again. When it returns false, the default out-of-memory path continues.

CHECKS-360 The `@handler(oom)` runs before the function that `set_oom_handler` installed.

CHECKS-361 Without a `@handler(oom)`, a failed allocation crashes, and the optimizer can still remove an unused allocation. With one, a failed allocation retries.

##### 3.1.41.3 Recursion and allocation in a handler, and the handlers that a target with no operating system needs

CHECKS-362 The body of a handler, and every Kairo function body that it reaches through calls, operators and `for` iteration, shall satisfy both of these:

a. It does not call a function that is already on the call path.

b. It does not allocate.


CHECKS-363 For CHECKS-362, a crash reached from a `@handler(crash)` and a raised signal reached from a `@handler(signal)` count as recursion.

CHECKS-364 A breach of CHECKS-362 is `SC391E`.

CHECKS-365 A call whose body cannot be read is `SC391W` when the calling function is one of the program itself. Such a call is one of a C or C++ function, a function value, a virtual function or an interface requirement.

CHECKS-366 On a target with no operating system, the reachability of CHECKS-362 is computed from the entry point. It finds whether the program can run out of memory, crash or raise a signal and defines no handler of that kind.

CHECKS-367 The result of CHECKS-366 depends on the link. With no runtime linked, it is `SC392E`. With a runtime that supplies the default, it is `SC392W`.

CHECKS-368 A hosted target reports neither `SC392E` nor `SC392W`.

CHECKS-369 The os layer supplies the default handler on the Unified Extensible Firmware Interface, and on x86, aarch64 and riscv64 with no operating system. It does so under `--freestanding` too.

CHECKS-370 The crash output of the os layer is linked when the program uses it. A handler that the program defines replaces it.

CHECKS-371 32-bit Arm with no operating system has no os layer of the kind in CHECKS-369.

CHECKS-372 `--no-oslib` with `--no-builtins` removes the runtime of CHECKS-369. The program is then `SC392E` when it defines no `@handler(crash)`.

CHECKS-373 On any other target with no operating system and no os layer, a program that defines no `@handler(crash)` is `SC392E` as well.

CHECKS-374 The check of CHECKS-366 reads `efi_main` and the `--entry` of an image as it reads `main`.

CHECKS-375 An image that enters at its own `--entry` gets no start code. On the Unified Extensible Firmware Interface of aarch64 and loongarch64, the crash default is a silent trap. There, such an image is `SC392E` when it defines no `@handler(crash)`.

CHECKS-376 A `@handler(signal)` in an image that enters at its own `--entry` never runs, and is `SC001W`.

CHECKS-377 A `@handler(oom)` that can return, in the entry file, makes each allocation a crash for the check of CHECKS-366.

CHECKS-378 The check of CHECKS-366 runs only when the compilation sees the entry point and is not compile-only.

#### 3.1.42 Capped records and bit-fields

CHECKS-384 The type of a field with `@fieldwidth(N)` is an integer, `bool` or a plain enum. Any other type is `SC474E`.

CHECKS-385 A field with `@fieldwidth(N)` has no address. Each of these uses of it is `SC475E`:

a. Taking its address with `&` or `unsafe &`.

b. `offsetof` of it.

c. Giving it to an `@inout` parameter.


CHECKS-386 These pairs of layout attributes are `SC476E`:

a. `@packed` and `@pack(N)` on one record.

b. `@fieldwidth(N)` and `@align(N)` on one field.


CHECKS-387 A class with `@pack(N)` whose base is aligned above `N` is `SC477E`, because a base keeps its own alignment.

CHECKS-388 A reference to a field of a capped record that is aligned less than its type needs is `SC497E`. The reference is made by `&`, by an `@inout` argument, or by a method that is called on the field.

CHECKS-389 `unsafe &` of the field of CHECKS-388, and a read, a write and an `offsetof` of it, are accepted.

CHECKS-438 A method, an operator or an `op as` that takes `self` without `const` cannot be called on a lane of a vector variable (`SC420E`) or on a bit-field that a C or C++ header declares (`SC475E`). `&(v[1] = 9)` is `SC420E`.

#### 3.1.43 Values that outlive what they borrow

CHECKS-390 A slice, a pointer or a record literal that holds a borrow of a local or a parameter is `SC484E` in each of these cases:

a. The function returns it.

b. It is stored to a static variable.

c. It is stored to a variable that is declared outside the block of the local.


CHECKS-437 These are `SC484E` too:

a. A slice or a string view of a temporary that is kept past its statement, as in `var v = mk().trim()`. `s = s[2..]` and `s = s.trim()` are this case when `s` owns its bytes.

b. A view of a local that a call keeps in a by-value parameter with a destructor.

c. A view that a callee stores behind a slice field of a by-value parameter.

d. A view of an element of a `const` type pack that a call returns.

e. A view of a temporary that a function of another module keeps, also in an import cycle.

f. A default argument that is a view of a temporary that it makes, where a call leaves it out and keeps it, also where no call is written.

g. An address of a local that is kept past its block, also when the local is only read or written as a number afterwards, and an address of a local in a `match` or `try` arm, or in a returned container.

h. An object kept in a static whose destructor cannot take it back.

#### 3.1.44 Atomic types

CHECKS-391 The type `T` of an `atomic T` is an integer, a float, `bool`, `char`, a pointer, a nullable pointer or an enum without payloads. Its size is 1, 2, 4 or 8 bytes. Any other `T` is `SC508E`.

CHECKS-392 An `atomic T` whose `T` depends on a type parameter is `SC508E`.

CHECKS-393 An `atomic T` that is larger than the lock-free operations of the target is `SC509E`.

CHECKS-394 An `atomic T` has the size of `T` and is aligned to that size.

CHECKS-439 A field or a base that `@packed` or `@pack(1)` does not pack on the target is `SC518W`, with both sizes. A field whose type is a record is packed on macOS and Windows (msvc) only, and a base class on Windows (msvc) only. A field written `[Inner; 1]` is packed on every target.

CHECKS-440 A runtime-sized array that is allocated on each pass of a loop gets the remark `OPT005R`, once for each declaration.

CHECKS-395 A field that holds an atomic at any depth is `SC510E` when its record aligns the field to less than the atomic needs. An atomic `@fieldwidth` field is `SC510E` too.

CHECKS-396 An `atomic T` is the type of a variable, a field, an element of an array with a constant length, or the target of a pointer. An alias outside a record can name one. In any other position it is `SC510E`.

CHECKS-397 Each use of an atomic as a value is one atomic read. An assignment with `=` is one atomic store.

CHECKS-398 A compound assignment to an atomic, `++` and `--` are each one atomic update. The right side is evaluated before the update.

CHECKS-399 An atomic has the methods `load`, `store`, `swap`, `compare_exchange`, `compare_exchange_weak`, `fetch_add`, `fetch_sub`, `fetch_and`, `fetch_or`, `fetch_xor`, `fetch_max` and `fetch_min`.

CHECKS-400 A method of an atomic whose `requires` clause does not hold for `T` is `SC153E`.

CHECKS-401 A method of an atomic takes a `MemoryOrder`. An order that is left out is `SeqCst`, and the order of every operator is `SeqCst`.

CHECKS-402 An order that is not a constant, or that the operation cannot take, is `SC515E`.

CHECKS-403 An assignment whose right side reads the atomic that it writes is `SC511E`.

RATIONALE: The read and the write are two operations, and an update between them is lost.

CHECKS-404 A capture of an atomic by value is `SC512E`.

CHECKS-405 An update of an atomic by an operator that can panic is `SC513E`.

CHECKS-406 A `*atomic T` and a `*T` do not convert to each other, by no implicit conversion and by no safe cast.

CHECKS-407 A null check of an atomic nullable pointer proves nothing about its next use. An access through that next use is `SC265E`.

CHECKS-408 A copy of a record with an atomic field is `SC182E`.

CHECKS-409 A `const` or `@pure` function that reads an atomic or calls a method of one is `SC200E`.

CHECKS-410 An `eval` function can have an atomic local, and each operation on it is the plain one.

### 3.2 Effect propagation

CHECKS-379 The panic set of every function and closure that is declared with a bare `panic` is inferred.

KS-ERR-0001 1.0-w01 3.2 specifies what a set contains, and how a call reads the set of its callee.

CHECKS-380 The sets of one import group are solved together at the typed barrier, round after round until no set grows.

KS-TLC-0009 1.0-w01 3.3.2 specifies the typed barrier.

CHECKS-381 With no import cycle, a group is one translation unit, and the sets of its callees are already final.

CHECKS-382 A recursion at ever larger type arguments, `f<Box<T>>` inside `f<T>`, adds a deeper type in each round. Past a nesting limit, the set of the function is treated as unknown and the function is reported, `SC216E`.

KS-ERR-0001 1.0-w01 3.2.8 specifies the panic sets of generic bodies.

CHECKS-383 A set that cannot be known adds nothing to its caller. The callee is then one of these:

a. A callee in a translation unit that stopped before it was typed.

b. A callee that is not supported.
