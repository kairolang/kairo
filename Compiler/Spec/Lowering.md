# Lowering

Document identifier: KS-TLC-0007  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: LOWER  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 What lowering does and when it runs

Lowering reduces the checked tree of a translation unit to the core. The core is the small set of forms that the backend takes (see KS-TLC-0001 1.0-w01 3.1).

Lowering runs once per translation unit. It takes the translation unit from the checked state to the lowered state (see KS-TLC-0009 1.0-w01 2.1).

## 3 Requirements

### 3.1 The core

LOWER-1 After lowering, a translation unit consists of these forms, which are the core:

a. Names and member chains.

b. Calls.

c. Literals, primitive operators and casts.

d. The statements `if`, `while`, `loop` and the C-style `for`.

e. The statement `return`, and `break` and `continue` without a label.

f. Labels, jumps to a label, and a switch whose cases are jumps.

g. Local declarations and blocks.

h. Named and anonymous initializers of aggregates.

i. Array initializer lists, and the construction of a variant of an ADT enum.

j. The operators `sizeof` and `alignof`, type traits, and `impl` and `derives` tests.

k. `unsafe` blocks.

l. `assert` and `static_assert`.

m. `yield`.

n. `eval` expressions and pack expansions.

o. `@cxx::new` and `@cxx::delete`.

p. Statement expressions, `({ ... })`, whose value is the last statement.

q. Closures.

r. The operations on a panic result that the lowering of `panic` and `try` leaves.

s. A `try` with a C++ exception arm.

t. A ranged `for` in one of the forms of LOWER-3.


KS-ERR-0001 1.0-w01 specifies the panic result.

LOWER-2 An aggregate initializer of the core has its fields in declaration order, whatever order the fields are stored in.

LOWER-3 Lowering leaves these ranged `for` loops to the backend:

a. A loop over a type pack.

b. A loop over an imported C++ range in a generic body.

c. A loop over a range whose type depends on the instance.

d. An `eval for`.


LOWER-4 A label can be written as `label!(name)` and a jump as `jump!(name)`. A check rejects both in user code with `SC116E`.

LOWER-5 The switch and the operations on a panic result have no surface syntax. Only lowering produces them.

### 3.2 The owning lowering of a node kind, and what is not lowered

LOWER-6 Every node kind that lowering removes has one owning lowering, except a range.

LOWER-7 A range has two owning lowerings. A range that a loop iterates is lowered with the loop, and every other range is lowered on its own.

LOWER-8 A node of a kind of LOWER-6 that reaches the backend is an internal compiler error. A null test that its lowering missed is reported under the name of another lowering.


LOWER-9 The body of a closure is lowered as the body of a function is.

LOWER-10 Lowering leaves these to the backend (see KS-TLC-0001 1.0-w01 3.1):

a. A generator.

b. The destruction at scope exit of a local that nothing ends early.


LOWER-11 A check that runs before lowering produces the decision tree of a `match`. Lowering renders the tree and decides nothing about the patterns.

### 3.3 Families

#### 3.3.1 The three families

LOWER-12 A lowering belongs to one of three families: sugar, control flow or lifecycle.

#### 3.3.2 Sugar

A sugar lowering replaces a form with the Kairo that it abbreviates. The forms are these:

a. An implicit conversion through the `op as` of an extension.

b. The construction of an enum variant.

c. An expression-bodied function.

d. A `where` group.

e. A field initializer.

f. A tuple.

g. A user-defined operator.

h. Named arguments and default arguments.

i. A range.

j. A call of an extension member.

k. A list literal.

l. A string literal or a byte-string literal.

Other pages specify three more sugar forms:

a. Format strings: KS-TLC-0017 1.0-w01 3.2.

b. The nullable operators: KS-TYP-0002 1.0-w01.

c. The top-level statements of a script: KS-SYN-0005 1.0-w01 3.2.

LOWER-13 An implicit conversion through the `@implicit op as` of an extension becomes the explicit conversion that it stands for.

LOWER-14 An implicit conversion through the `op as` of a member is written out at a conversion hop (see KS-TYP-0008 1.0-w01 3.1.4). Elsewhere, the backend applies it.

LOWER-15 Every construction of a variant of an ADT enum becomes one form, with the payload fields in declaration order. The order in which a variant stores its fields has no effect on that order.

LOWER-16 The form `.V` of a plain enum is the enumerator itself.

LOWER-17 The payload fields can be written in another order, and one of them can have a side effect. The program then evaluates the fields in the order written.

LOWER-18 An expression-bodied function becomes the block that it abbreviates. The block is `return e` when the written signature has a return type other than `!`, and `e;` otherwise.

LOWER-19 For a closure, the resolved return type decides the block. A closure that returns `void` or `!` takes `e;`.

LOWER-20 A `where` group becomes one function. The function tests the guards in dispatch order and calls the candidate of the first guard that holds. It calls the last candidate without a test.

LOWER-21 A field initializer becomes the default value of the field. An initializer that names another member of the object reads that member, which is initialized first.

LOWER-22 A tuple is the generic record of its arity, with one field per element.

LOWER-23 A tuple written as a type, the type of a tuple literal and a tuple that substitution produces are one type.

LOWER-24 An index such as `t.1` names a field of the tuple and is an lvalue.

LOWER-25 The declaration `var (a, _, c) = e` evaluates `e` once and binds each name from its field.

LOWER-26 A destructuring declaration is a transfer when the type of `e` moves and no binder is a pointer binder `*x`. A later read of `e` is then `SC052E`.

LOWER-27 With a `*x` binder, a destructuring declaration reads the value in place. A plain binder of a part that cannot be copied is then `SC182E`.

LOWER-28 The declaration `var {r, g} = c` binds the fields of a struct by name in the same way. It can leave fields out, and a name that is not a field is `SC040E`.

LOWER-29 The statement `(a, b) = e` is rewritten into a block before names are bound. Hidden locals take the parts of `e`. Each place is then assigned from its local with a plain assignment, in order.

LOWER-30 Under LOWER-29, a tuple literal with one element per place is split element by element. An element made of literals alone is assigned as written, so it takes the type of the place.

LOWER-31 Under LOWER-29, the place `_` writes nothing.

LOWER-32 Where `e` of LOWER-29 is not split, the hidden locals are the binders of a destructuring declaration. A value that is no tuple of that arity is `SC028E`.

LOWER-33 A user-defined operator that is declared in Kairo becomes the call that expression typing selected, when the types of its operands are known.

LOWER-34 An operator on a dependent operand stays an operator until the instance.

LOWER-35 An imported C++ free binary operator stays an operator expression, which the backend resolves.

LOWER-36 The operator `==` on two values of an ADT enum that declares no comparison compares the variants and calls nothing.

LOWER-37 A member operator is called on its left operand. A free operator is called with both operands as its arguments.

LOWER-38 The expression `x in xs` calls `op in` on its right operand.

LOWER-39 A comparison that the type does not declare is derived from `op ==` or `op <=>`.

LOWER-40 A compound assignment calls the compound operator where the type declares it. Otherwise it assigns the result of the binary operator, with the left operand evaluated once.

LOWER-41 Table 1 of 3.3.2 lists the calls that the forms of a user-defined operator are equivalent to.

TABLE 1. Forms of a user-defined operator

| Source | Equivalent to |
|---|---|
| `a + b`, with `op +` a member | `a.op+(b)` |
| `-v`, with `op -` a member | `v.op-()` |
| `a[i]` | `a.op[](i)` |
| `x in xs` | `xs.op in(x)` |
| `a != b`, from `op ==` | `!(a.op==(b))` |
| `a += b`, with `op +=` | `a.op+=(b)` |
| `a += b`, with only `op +` | `a = a.op+(b)`, `a` evaluated once |

LOWER-42 After lowering, a call has one positional argument list in parameter order, with two exceptions:

a. The backend supplies the trailing defaults of an imported C++ function.

b. A type pack stays one argument per element.


LOWER-43 The program evaluates explicit arguments from left to right as written, whatever parameter each one names. It evaluates defaults after them, in parameter order.

LOWER-45 A pack over one type is passed as one slice over an array that lives for the full-expression of the call.

LOWER-46 A call whose callee is chosen per instance is left as written.

LOWER-47 A call bound to one function whose generic arguments are still dependent gets its defaults as any other call does, at those arguments.

LOWER-48 A range becomes the range record of its shape, formed from its bounds in the order written. The range `f()..g()` therefore evaluates its left bound first.

LOWER-49 Table 2 of 3.3.2 lists the record of each range.

TABLE 2. Range records

| Range | Record | Contents |
|---|---|---|
| `a..b`, `a..=b` | `Range<T>` | its begin, its end and whether it is inclusive |
| `a..` | `RangeFrom<T>` | its begin |
| `..b`, `..=b` | `RangeTo<T>` | its end and whether it is inclusive |
| `..` | `RangeFrom<T>` | a begin of 0 |

LOWER-50 The `T` of the range `..` is the expected element type, or `usize` when there is none.

LOWER-51 An open range is valid only as a slice index, or where a `RangeFrom` or a `RangeTo` is expected.

LOWER-52 A call of an extension member becomes a call of the function that the extension declares. The receiver is its first argument (see KS-TYP-0008 1.0-w01 3.2).

LOWER-53 A receiver that is a temporary lives to the end of the full-expression. When the call is in the header of a ranged `for`, the receiver lives to the end of the loop.

LOWER-54 An extension member that is found on a base class receives the base.

LOWER-55 A call through an interface bound goes through the witness of the bound (see KS-GEN-0004 1.0-w01 3.5).

LOWER-56 A list, set or map literal becomes the construction that expression typing decided for it (see KS-TYP-0001 1.0-w01 3.1.4). The construction is one of these:

a. An array.

b. A slice over a backing array.

c. A vector constructed from such a slice.

d. A set.

e. A map.


LOWER-57 The backing array of a slice literal lives for the full-expression. Where expression typing extends the literal to the lifetime of the variable that it initializes, the backing array lives as long as that variable.

LOWER-58 A repeat literal with a run-time count builds its elements in a loop, in index order.

LOWER-59 A vector, set or map literal whose elements cannot be copied takes each element by move.

LOWER-60 A string literal becomes a `string` that borrows the bytes of the literal. Escapes are decoded once, into UTF-8, and adjacent parts are concatenated.

LOWER-61 A byte string becomes a slice of constant bytes, and no `string` is constructed.

LOWER-62 A literal that is passed as a C string argument stays its bytes.

#### 3.3.3 Control flow

A control-flow lowering rewrites a statement into the conditions, loops, labels and jumps of the core, and fixes the order of evaluation. The forms are the ranged `for`, `match`, and `break` and `continue` with a label. KS-ERR-0001 1.0-w01 specifies `panic`, `try` and `catch`.

LOWER-63 A ranged `for` iterates each of these:

a. A range.

b. An array `[T; N]`.

c. A slice `[T;]`.

d. A type that declares `op in`.

e. A generator.

f. An imported C++ range.


LOWER-64 Only an imported record is iterated through its member or free `begin` and `end`. The operator `op in` is the one way in which a Kairo type is iterable. The members `begin` and `end` of a Kairo class never drive a `for`.

LOWER-65 The range `a..=b` never computes a value past its upper bound, so `lo..=T::MAX` does not overflow.

LOWER-66 Every temporary that the header of a ranged `for` creates lives until the loop ends. These temporaries are the receiver of the iterated call, its arguments, and what those are made from. The temporaries of a `while` condition and of the header of a C-style `for` are destroyed at the end of each evaluation.

LOWER-118 A `for` over an array evaluates the array expression once, before the first iteration. A body that changes the pointer or the index that reached the array does not change which array is iterated.

LOWER-67 The program destroys each temporary of LOWER-66 once, after the last iteration, however the loop is left.

LOWER-68 The header can create a record temporary under an `if`, `else if`, `&&` or `||` arm. The program destroys it at the end of the loop only if the arm ran.

LOWER-69 A plain binder `x` copies the element, or refers to it when its type cannot be copied.

LOWER-70 Over a generator value, a value whose type moves is moved into `x`. The parts that a list of binders takes are moved too.

LOWER-71 A pointer binder `*x` points at the element. When the loop is over a range, it points at a copy that is made for each iteration.

LOWER-72 A tuple binder `(k, v)` binds the tuple element once and each name from its field. A plain binder in a list is a copy of its part, and one whose part cannot be copied is `SC182E`.

LOWER-73 Lowering does not lower a `for` over a type pack. The backend unrolls it, once per element.

LOWER-74 A `match` evaluates its scrutinee once. A scrutinee that is a tuple literal is never constructed, and each of its elements is evaluated once, in order.

LOWER-75 A `var` binder of a `match` copies the part that it matches, or refers to it when its type cannot be copied. A `const` binder refers to the part.

LOWER-76 A `var` binder that is the whole value of its arm is moved out.

LOWER-77 The statements `break` and `continue` in an arm reach the enclosing loop.

LOWER-78 An exhaustive `match` over an ADT enum or a closed plain enum treats an undeclared value as unreachable.

LOWER-79 Under `--hardening=enum-tags`, an undeclared value of LOWER-78 traps. An ADT enum that is laid out without a tag is the exception, and its last variant is taken untested.

LOWER-80 The statement `break L` leaves the loop labeled `L`. The statement `continue L` starts its next iteration.

LOWER-81 Kairo evaluates from left to right, in these orders:

a. The receiver of a call, and then its arguments as written.

b. The left operand of a binary operator, and then its right operand.

c. The base of a subscript, and then its index.

d. The place of an assignment, then its value, and then the store.

e. The fields of an initializer as written.


LOWER-82 The order of LOWER-81 holds where the expression is written. A short circuit still skips its right operand, and an expression in the header of a loop still runs once per iteration.

LOWER-83 An earlier operand that is a value is read before a later operand runs, so a later effect does not change it.

LOWER-84 An operand that is a place, or an lvalue whose type cannot be copied, is taken by reference. When a later operand writes it, that is the aliasing of the program itself.

LOWER-85 The holes of an f-string are the exception from LOWER-83. A `string` hole is taken by reference, but its bytes are formatted at its turn. A later hole that writes the string does not change the output of the hole.

KS-TLC-0017 1.0-w01 specifies the holes of an f-string.

LOWER-86 A field that reads a local is evaluated before the field that moves it, in the order written. This holds too for a local that a later operand assigns, increments, moves or changes through a method.

LOWER-87 An initializer of a type that depends on a type parameter runs its fields as written in every instance, whichever declaration serves the instance.

LOWER-88 A field whose type cannot be moved is built in place. Where a declaration that can serve the instance orders such fields otherwise than written, the initializer is `SC480E`.

LOWER-89 An initializer is built field by field, in the order written and in storage of its own, under two conditions. Its fields cannot all run in declaration order, and it holds a value that is built in place.

LOWER-90 The storage of LOWER-89 is one of these:

a. A local, array locals and variables of a C-style `for` included.

b. A temporary that is only borrowed by the full-expression in which it is made.


LOWER-91 Every temporary that the field values of LOWER-89 make lives to the end of that declaration or full-expression.

LOWER-92 If a field value leaves the build of LOWER-89, the program destroys the fields built so far and the temporaries made so far. It destroys them in reverse order of construction.

LOWER-93 A global whose initializer cannot run as written in a value built whole is built in place in the same way. It is built where its declaration stands among the globals of the file.

LOWER-94 The name of a global of LOWER-93 refers to that object for the whole program. Before the build has run, the object reads as zero-initialized storage.

LOWER-95 A global whose fields run in declaration order, or can be reordered as values, is unchanged.

LOWER-96 The build of LOWER-93 does not apply to these, which are `SC480E`:

a. A `thread` global.

b. An array global.

c. A global with an attribute.

d. A `static` field of a record.


LOWER-97 A field value whose type is known only per instance of a generic body stays where it is written. The other fields are ordered around it.

LOWER-99 A receiver that is a record temporary lives to the end of the full-expression. In the header of a ranged `for`, LOWER-66 applies instead.

LOWER-100 A call on the receiver of LOWER-99 can return a pointer on which a further call is made. The temporary then lives to the end of the statement, so the pointer stays valid.

LOWER-101 A record temporary that is passed to a `const` parameter lives to the end of the full-expression. This holds too where the effect of a later argument makes the temporary be evaluated ahead of the call.

LOWER-119 These temporaries live to the end of the statement: one converted to `T?`, borrowed by an enum payload or an assert message, written in a braced list or built field by field, and one passed by value to a `fn` value or a closure where the result can point into it. In a `for` header the last lives to the end of the loop.

In the header of a ranged `for`, LOWER-66 applies instead of LOWER-101.

LOWER-102 A pointer that the call returns into the temporary of LOWER-101 can be read in the same statement. It can be dereferenced, read through a field, or passed to another call.

#### 3.3.4 Lifecycle

A lifecycle lowering makes construction, transfer and destruction explicit. The forms are these:

a. A constructor that initializes fields before the object exists.

b. A `finally` block.

c. The call `x.finally()` on a local.

d. A move out of a local, after which the moved-from object is not destroyed.

KS-MEM-0002 1.0-w01 3.1 specifies copies and moves.

LOWER-103 The block `finally { body }` runs `body` at the end of its enclosing block, on every exit. It runs in reverse order of declaration with the destruction of the other locals of the block.

LOWER-104 The body of a `finally` block reads the locals and the parameters of the enclosing function in place. Statics and globals are not captured.

LOWER-105 The call `x.finally()` runs the destructor of the local `x` where it is written. The end of the scope does not run it again.

LOWER-106 A whole assignment `x = e` to a local that `x.finally()` ended constructs the new value in place. Neither the destructor of the old value nor an assignment operator runs.

LOWER-107 After LOWER-106, the local is usable again. The end of the scope destroys it unless another `x.finally()` ends it, and a second `x.finally()` after the assignment is legal.

LOWER-108 The call `x.finally()` on a local whose type is a generic parameter, or depends on one, is decided per instance. An instance with a destructor runs it, and a trivially destroyed type runs nothing.

The clauses LOWER-109 to LOWER-116 describe how this version lowers a move. Whether the destructor of a moved-from Kairo object runs is unspecified (see KS-MEM-0002 1.0-w01 3.2.3).

LOWER-109 After a real transfer out of a local of a destructive type, the end of its scope does not destroy it (see KS-MEM-0002 1.0-w01 3.2.3).

LOWER-110 A *real transfer* is a Kairo move construction, move assignment or return of the value into the same type. It goes through a slot whose declaration is known, which is one of these:

a. A variable.

b. An assignment.

c. A by-value parameter.

d. The return of a function.

e. A by-value capture.


LOWER-111 After any move other than one of LOWER-110, the lowering keeps the destructor of the moved-from object.

LOWER-112 A whole assignment to a moved-from local is a construction, and no assignment operator runs. A loop that moves and rebuilds a local runs one destructor per value constructed.

LOWER-113 A field moved out of a local, as in `var x = p.a`, leaves the other fields to be destroyed one by one, last declared first.

LOWER-114 The rule of LOWER-113 applies only when all of these hold:

a. The function is neither a method nor generic.

b. Every exit of the scope sees the same fields moved out.

c. Each of those fields has a destructive type that cannot be copied.

d. Each record on the path is a Kairo class that meets LOWER-115.


LOWER-115 The class of item d has no `op finally` of its own and no base, and is not polymorphic. It is declared in the file and the namespace of the function.

LOWER-116 Each of these moves of a field keeps the whole local and destroys it whole:

a. A move in a method, a closure or a generic body.

b. A move on some paths only.

c. A move out of a class with a destructor.

### 3.4 Monomorphization

LOWER-117 Instance enumeration and instance facts follow lowering in the analysis of each translation unit.

KS-GEN-0002 1.0-w01 specifies both.
