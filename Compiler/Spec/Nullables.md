# Nullable types

Document identifier: KS-TYP-0002  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: NULLABLE  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 The type, its operators and the uses of a value

This page specifies how the compiler types `T?`, its operators and the uses of a nullable value. The page has these three parts:

a. The type (see 3.1).

b. The operators `x?`, `== null`, `===`, `??`, `?.`, `?->` and `unwrap!()` (see 3.2).

c. A flow analysis that runs during typing (see 3.3).

Through the analysis, a place that the compiler has proven non-null is used as its `T`, with nothing written at the use.

The language rules are in the language reference, on its page about nullables. They say what each operator means, which uses need a check, and how `match` treats null. KS-FFI-0001 1.0-w01 specifies what a C++ host sees of a nullable.

## 3 Requirements

### 3.1 The type

#### 3.1.1 The ? suffix

NULLABLE-1 The `?` suffix is the only spelling of a nullable type.

NULLABLE-2 Any type `T` can be wrapped in `T?`. A pointer, a record, an ADT and another nullable are examples.

NULLABLE-3 A `T?` holds its `T` by value. A record that contains a nullable of itself is a cycle by value, and its field is `SC002E`.

KS-TLC-0013 1.0-w01 specifies the check of such cycles.

NULLABLE-4 The value of a `T?` exists only while the nullable holds one. The value is destroyed when the nullable stops holding it.

NULLABLE-5 The copy and the move of a `T?` follow those of `T`.

#### 3.1.2 Conversions

NULLABLE-6 A `T` converts implicitly to `T?`, and `null` converts implicitly to every `T?`.

NULLABLE-7 The literal `&null` typed as a `(*T)?` is the null of that type. Against a plain pointer, `&null` is the null pointer.

NULLABLE-8 An implicit conversion from `T?` to `U?` exists where the inner types convert. It tests the source once, keeps its null and converts only the value.

The conversions of `i32?` to `i64?` and of `*D?` to `*B?` are examples.

NULLABLE-9 The compiler leaves a conversion between inner types that are themselves nullable to the backend.

NULLABLE-10 In a `: type` body, a value whose type only the instance knows converts to a declared `*U?` as a value of a concrete type does.

The clause 3.3.10 specifies the explicit cast `x as U?`.

#### 3.1.3 Layout

NULLABLE-11 A `(*T)?` is one pointer, with the null pointer as null.

NULLABLE-12 A nullable of a closed enum uses a spare value of the integer type of the enum, under two conditions. The enum is declared at namespace scope, and its variants have consecutive values from 0.

With three variants and `derives u8`, such a nullable is 1 byte. A nullable of that nullable is 1 byte too.

NULLABLE-13 A `((*T)?)?` carries a tag.

RATIONALE: The inner nullable takes the one spare pattern of the pointer.

NULLABLE-14 A `bool?` is 1 byte, with null stored as 2. A nullable of a `bool?` is 1 byte too.

NULLABLE-15 A nullable of an `@open` enum carries a tag.

#### 3.1.4 Nested nullables

NULLABLE-16 The type `(T?)?` is distinct from `T?` and is never collapsed, also under generic substitution. A `V?` with `V` bound to `User?` is `(User?)?`.

NULLABLE-17 The text `T??` does not parse as a type and is `S055E`, because `??` is the operator.

NULLABLE-18 A written `(T?)?` is the warning `S055W`, with this message:

```text
nested nullable '(T?)?': legal and distinct from 'T?', but rarely what you want
```


NULLABLE-19 A conversion wraps one level, as table 1 lists in 3.1.4.

TABLE 1. Conversions to `(T?)?`

| Source | Result |
|---|---|
| `T` | `SC028E` |
| `T?` | the outer value is present |
| `null` | the outer null |

NULLABLE-20 The operator `?.` is the one operator that flattens a nested nullable (see 3.2.5).

NULLABLE-21 The compiler prints the type as `(i32?)?`.

#### 3.1.5 The pointer suffix

NULLABLE-22 The type `*T?` is `(*T)?`, a nullable pointer.

NULLABLE-23 A pointer to a nullable is written `*(T?)`, and the compiler prints it with the parentheses.

#### 3.1.6 Declaration shorthands

NULLABLE-24 The declaration `var x? = e` declares `x` with the type of `e` made nullable. When the type of `e` is already nullable, `x` has that type.

NULLABLE-25 The shorthand `x?` applies to `var`, `const` and `static`, inside a function and outside every function.

NULLABLE-26 In a generic body, NULLABLE-24 applies to the dependent type. A `T` bound to `i32?` therefore gives `(i32?)?`.

NULLABLE-27 The declaration `var x? = null` and the declaration `var x? = &null` are `SC076E`, with the message "nothing to infer the nullable's type from".

NULLABLE-28 The declaration `var x?: T` is `S058E`, with a fix-it that moves the `?` onto the type.

NULLABLE-29 The shorthand `x?` on a field is `S058E`, because a field never infers its type.

NULLABLE-30 The declaration `var *y = e` declares `y` with the type of `e` and states that it is a pointer. The number of stars is the depth of the pointer, as in `var **z = &y`.

NULLABLE-31 The pointer shorthand never converts, so `e` shall already be a pointer.

NULLABLE-32 In the pointer shorthand, `unsafe` counts only directly before a star.

NULLABLE-33 The pointer shorthand is `SC266E` when at least one of these holds:

a. The number of stars does not match the depth of the pointer.

b. The initializer `e` is not a pointer.

c. An `unsafe` disagrees with the outermost pointer.


NULLABLE-34 The fix-it of NULLABLE-33 rewrites the stars, or removes them when `e` is not a pointer. The variable `y` keeps the type of `e`.

NULLABLE-35 The declaration `var *y = e` with `e` of type `(*T)?` is `SC266E`, with a fix-it that inserts the `?`. When `e` is a place proven non-null, the declaration reads `e` as its value and is accepted.

NULLABLE-36 The declaration `var *y? = e` declares the nullable pointer, and wraps once when `e` is a `*T`.

NULLABLE-37 In a generic body, the compiler checks the pointer shorthand against the type as written.

NULLABLE-38 The declaration `var *y: T` and a field `var *f` are `S058E`.

NULLABLE-39 In destructuring and in `for`, as in `for var *x in xs`, the star is a different feature. It reshapes the binder to point at the element.

NULLABLE-40 A binder takes one star, and `for **x in xs` is `S058E`.

NULLABLE-41 The initializer of a C-style `for` is a declaration and takes the shorthand of a declaration at any depth.

NULLABLE-42 A `var x = e`, `const x = e` or `static x = e` with no annotation and no shorthand is `SC226W` when `e` is nullable, a pointer, or both.

NULLABLE-43 The fix-it of NULLABLE-42 inserts `?` after the name for a nullable, and the stars for a pointer. For an unsafe pointer it inserts `unsafe *`.

NULLABLE-44 NULLABLE-42 does not report a partial shorthand, as in `var c? = &n`.

NULLABLE-45 NULLABLE-42 covers the initializer of a C-style `for` and the locals inside a closure.

NULLABLE-46 NULLABLE-42 does not cover captures, binders of destructuring and of `for`, dependent types, implicit declarations and `eval` declarations.

NULLABLE-47 The compiler checks library files for NULLABLE-42 as it checks the files of a program.

### 3.2 Null tests

#### 3.2.1 Present and absent tests

NULLABLE-48 The present tests are `x?`, `x != null` and `null != x`. The absent tests are `!x?`, `x == null` and `null == x`.

NULLABLE-49 The compiler recognizes a null test through parentheses, and through `!` and `not` at any depth. Each `!` and each `not` flips the test.

NULLABLE-50 The operand of a null test shall be nullable.

NULLABLE-51 The operator of a null test shall be the builtin one.

NULLABLE-52 A user-defined `op ?` on a record is not a null test. The comparison `p == &null` on an `unsafe *T` is a comparison of pointers.

NULLABLE-53 A null test asks the outer level only. On a `(T?)?` it asks the outer nullable.

NULLABLE-54 On a nullable, a generic `T?` included, `x?` has the type `bool`.

NULLABLE-55 On a non-nullable, `x?` is `SC066E`, with a note at the declaration. A value of a type parameter `T` is never nullable.

#### 3.2.2 Comparison with null

NULLABLE-56 On a nullable, `x == null` and `x != null` have the type `bool`, and the literal takes the type of the nullable.

NULLABLE-57 On a non-nullable, a comparison with `null` is `SC260E` with a note, and the message contains "comparing it with 'null' is meaningless".

NULLABLE-58 On a raw pointer, a comparison with `null` is `SC261E`, with a fix-it from `null` to `&null`. The comparison `raw == &null` is a comparison of pointers.

NULLABLE-59 The comparison `a == b` on two nullables whose payload is a record with a Kairo `op ==` is `SC063E`.

NULLABLE-60 The operators `==` and `!=` between a `T?` and a `U?` of different types whose values compare test for null first. Two nulls are equal, and a null never equals a value.

The pairs `*D?` and `*B?`, `*B?` and `*const B?`, and `i32?` and `i64?` are examples.

NULLABLE-61 Under NULLABLE-60, two values compare as the type that one of them converts to. Where the type of an operand depends on a generic parameter, the two values are compared per instance.

NULLABLE-62 The compiler never consults an `op ==` of a record that takes a `T?` for `rec == null`.

NULLABLE-63 A safe pointer `*T` never holds `&null`, so `p == &null` and `p != &null` have a fixed answer. Either comparison, with `&null` on either side, is `SC403W`.

NULLABLE-64 The warning of NULLABLE-63 has a note at the declaration of the pointer, and a fix-it that makes the type `*T?`.

NULLABLE-65 NULLABLE-63 does not report these:

a. A `*T?`.

b. An `unsafe *T`.

c. An operand whose type depends on a generic parameter.

d. Code in the standard library and in the builtin library.


NULLABLE-66 The flag `-Wno-nonnull-compare` turns the warning of NULLABLE-63 off, and so does `-A SC403`.

NULLABLE-67 A safe pointer `*T` has no default value, because null is not a value of it. A local of that type holds nothing until it is assigned.

NULLABLE-68 A field of the type `*T` shall have an initializer or a constructor that sets it.

NULLABLE-69 A `*T?` and an `unsafe *T` have the default value null.

KS-TLC-0013 1.0-w01 3.1.28 specifies locals with no default, and KS-TLC-0013 1.0-w01 3.1.27 specifies fields with no default.

#### 3.2.3 Identity

NULLABLE-70 The operator `a === b` requires at least one nullable operand and is `SC034E` without one. It cannot be overloaded.

NULLABLE-71 The comparison `a === b` holds when every nullable operand holds a value and the values are equal by the `==` of the unwrapped types.

It is equivalent to `(a? && b?) && a == b`, where a side that is not nullable contributes no test.

NULLABLE-72 The program evaluates each operand of `===` exactly once, from left to right.

NULLABLE-73 When a nullable operand holds a pointer, `===` compares the pointees one level deep, as `*a == *b` does. Both sides shall then be pointers, so `(*i32)? === i32?` and `p === 3` are `SC033E`.

NULLABLE-74 A `===` between records with no `==` is `SC066E`.

NULLABLE-75 A `===` on a nullable raw pointer shall stand in `unsafe`, because `===` dereferences the pointer. Outside `unsafe` it is `SC263E`.

NULLABLE-76 The comparisons `x === null` and `null === x` are `SC264E`, with the text "never true" in the message. When `x` is a name or a field path, a fix-it writes `!x?`.

NULLABLE-77 The compiler types a literal side of `===` against the `T` of the other side, as in `u8? === 7`.

NULLABLE-78 A true `===` narrows each nullable operand that is a place. The false branch learns nothing.

NULLABLE-79 In a generic body, `===` on a `T?` uses the `op ==` that the bounds of `T` declare. Without one, it is `R051E` or `R025E`.

NULLABLE-80 A bounded `T` is never treated as a pointer, so `===` compares pointees only for a written `(*T)?`.

#### 3.2.4 Coalesce

NULLABLE-81 The expression `x ?? y` is equivalent to `if x? => x else => y`, with `x` evaluated exactly once.

NULLABLE-82 The type of `x ?? y` is the join of `T` and the type of `y`. The compiler first asks for the join of the types as written, so `(i32?)? ?? i32?` is `i32?`.

NULLABLE-83 The compiler types `y` against the `T` of `x`, so a literal on the right side takes that type. The type of `u8? ?? 7` is `u8`.

NULLABLE-84 The compiler types `y` in the state after `x`, and assumes nothing about `x`.

NULLABLE-85 In a generic body, `t ?? d` with `t` of type `T?` has the type `T`, or `T?` when `d` is a `T?`. Other shapes are deferred, and the backend joins the two sides per instance.

NULLABLE-86 A `??` with a non-nullable left side is `SC065W`, and the expression is then its left side.

NULLABLE-87 A `??` whose operand types have no join is `SC033E`.

NULLABLE-88 A `??` whose result is only read in place borrows its operands under two conditions. The payload cannot be copied, and the left operand is one of these:

a. A name.

b. A field path.

c. A `?.` chain of fields off a name, whose last field is the payload or a nullable of the payload.


NULLABLE-89 A result is only read in place in these positions:

a. The receiver of a `const self` method.

b. An argument to a `const` parameter.

c. The base of a field read.

d. A `string` hole of an f-string.


NULLABLE-90 Under NULLABLE-88, neither operand moves. The result is the operand that is chosen, read where it is.

NULLABLE-91 For the `?.` chain of NULLABLE-88, the program makes every test of the chain first. When one test fails, the result is the right operand.

NULLABLE-92 Under NULLABLE-88, a right operand that is a temporary lives to the end of the full-expression.

NULLABLE-93 Any use of a `??` with a payload that cannot be copied takes the value, except where NULLABLE-88 borrows it. A local or a by-value parameter that is read for the last time moves, and any other place is `SC182E`.

NULLABLE-94 A `?.` chain of a move-only field that is bound, passed by value or passed on its own is `SC182E` too.

NULLABLE-95 A move-only `T?` that is passed to a `const` parameter is borrowed and not copied.

#### 3.2.5 Safe access

NULLABLE-96 The expression `x?.m` has the type `M?` for a member of type `M`. When `M` is already nullable, the type is `M`, and this is the one flattening of a nested nullable.

NULLABLE-97 A call `x?.f()` with the result type `R` has the type `R?`, or `R` when `R` is nullable. Its type is `void` for a method that returns `void` or is `-> !`.

NULLABLE-98 The operator `?->` is the same as `?.` over a nullable pointer.

NULLABLE-99 A `?.` or `?->` on a non-nullable is `SC260E`, with a note at the declaration and a fix-it that removes the `?`.

NULLABLE-100 The result of a `?.` chain is an rvalue, so `f?.v = 3` is `SC071E`.

NULLABLE-101 The value of `x?.m` is the field taken out of `x`, as an `if` arm takes a field. A field whose type cannot be copied is `SC182E`, except where a `??` borrows it (see 3.2.4).

NULLABLE-102 The expression `x?.m.copy()` copies the field of NULLABLE-101.

NULLABLE-103 The steps after a `?.`, up to the next `?.`, act on the value. The type of `f?.inner.w` is therefore the type of `w` made nullable.

NULLABLE-104 A call ends the chain. In `f?.me().v`, the step `.v` reads from a `Foo?` and is `R025E`.

NULLABLE-105 The chain `a?.b?.c` tests each nullable prefix from left to right and is null at the first prefix that is null.

The chain is equivalent to `if a? && a.b? => a.b.c else => null`.

NULLABLE-106 The program evaluates a base of a chain exactly once.

NULLABLE-107 The program evaluates the arguments of a call only when every prefix before a `?.` holds a value.

NULLABLE-108 The compiler types the arguments of a call with each such prefix that is a place known to be non-null. In `x?.f(x.v)`, the argument reads `x.v` as a value.

NULLABLE-109 Under NULLABLE-108, a prefix that is not a place, such as the result of a call, proves nothing. After the call, the prefixes are as they were before it.

#### 3.2.6 Unwrap

NULLABLE-110 The expression `unwrap!(x)` has the type `T` for an `x` of type `T?`, with constness kept. A dependent `T?` gives `T`.

NULLABLE-111 The name `unwrap` is reserved before `!`, as `label` and `jump` are. A malformed `unwrap!` is `S060E`.

NULLABLE-112 An `unwrap!` of a non-nullable operand is `SC260E`, with fix-its that remove `unwrap!(` and `)`.

NULLABLE-113 The expression `unwrap!(x)` is an lvalue in two cases:

a. Its operand is a place that is itself an lvalue.

b. Its operand is any other lvalue that is storage and holds a payload that cannot be copied.


NULLABLE-114 In case b of NULLABLE-113, the operand is bound once as itself.

NULLABLE-115 The program evaluates an operand of `unwrap!` that is not a place exactly once.

NULLABLE-116 The expression `unwrap!(x)` needs no proof of `x`. After it, a place `x` is NonNull.

NULLABLE-219 After `a ?? unwrap!(b)`, or `a ?? ({ return 0; 1 })`, `b` is not proven, because the right side may not have run. `a` is proven when the right side never returns.

NULLABLE-117 On null, `unwrap!(x)` terminates the program. It writes "unwrap!(x) on null at `<file>`:`<line>`:`<col>`" to standard error and aborts.

NULLABLE-118 The termination of NULLABLE-117 is not a panic. No `try` catches it, and it is in no panic set.

KS-ERR-0001 1.0-w01 specifies panics.

### 3.3 Nullness analysis

#### 3.3.1 Time and limits of the analysis

NULLABLE-119 The nullness analysis runs during typing, because the type of a use depends on it.

For example, `if a != null { r += a }` types `a` as `i32` only through narrowing.

NULLABLE-120 The analysis is sound and incomplete. When it cannot decide the state of a place, the state is Maybe.

NULLABLE-121 No mode inserts a guard at run time. A value read of a place that is Maybe or Null is a compile error in every mode.

NULLABLE-122 A nullable of a type parameter or of an associated type, `T?` or `J::Item?`, narrows as a concrete nullable does.

NULLABLE-123 Two types are one type in every instance in these two cases:

a. The types are spelled alike.

b. The types are known only by their bounds, and a `requires __builtin_is_same` of the declaration equates them.


NULLABLE-124 A `T?` that is handed to a `T` of NULLABLE-123 is a read of its value, which is decidable before instantiation. An unproven `T?` is therefore `SC265E` in the generic body. One that is not a place, such as the result of a call, is `SC028E` there. The body of an `eval if` branch that an instance decides is excepted.

#### 3.3.2 Places and states

NULLABLE-125 A *place* is a local, a parameter or a global, with a path of fields read with `.`, as in `o.cache.v`.

NULLABLE-126 The state of a place is NonNull, Null or Maybe. A place with no recorded state is Maybe.

NULLABLE-127 Where control flow joins, the weaker state wins. NonNull joined with Null is Maybe.

NULLABLE-128 Unreachable code takes no part in a join, and a read there is allowed.

NULLABLE-129 An assignment to a place drops what is known of every path under that place.

NULLABLE-130 A `->` step and a subscript are not places. A value read through one is `SC265E`, with the advice to copy it to a local. So is a subscript whose base is a nullable that is no place, such as the result of a call, a field reached through `->` or the value of `?.`.

NULLABLE-217 The iterable of a `for` and the right side of `in` read the value of a nullable. A proven place is used as its value, and an unproven one, or one that is no place, is `SC265E`.

NULLABLE-218 A `for` over a proven nullable reads it on every round. A body that may leave it, or a nullable on the way to it, null for a later round is `SC265E` at the iterable. So is a loop over a global, or over a place that a pointer may write.

#### 3.3.3 Definitions and conditions

NULLABLE-131 A definition or an assignment sets the state of the place from its right side, as table 2 lists in 3.3.3.

TABLE 2. State that a right side gives

| Right side | State |
|---|---|
| a value of non-nullable type, converted to `T?` | NonNull |
| `&e` | NonNull |
| `null` | Null |
| another place | the state of that place |
| anything else | Maybe |

Among the right sides that give Maybe are a call that returns `T?`, an untracked field, and a `??` with a nullable right side.

NULLABLE-132 A nullable parameter starts Maybe. A `var x: T?` with no initializer starts Null.

NULLABLE-133 A condition has a true set and a false set of states, as table 3 lists in 3.3.3.

TABLE 3. True set and false set of a condition

| Condition | True set | False set |
|---|---|---|
| `x?` | `x` is NonNull | `x` is Null |
| `!c` | the false set of `c` | the true set of `c` |
| `a && b` | the true sets of `a` and of `b` | the join of NULLABLE-134 |

NULLABLE-134 The compiler types the `b` of `a && b` under the true set of `a`. The false set of `a && b` joins the false set of `a` with the case where `a` is true and `b` is false.

NULLABLE-135 The condition `a || b` is the dual of `a && b`.

NULLABLE-136 The arms of an `if` statement and of an `if` expression start from the true set and the false set of the condition.

NULLABLE-137 The code after a `return`, `break`, `continue`, `panic` or a call of a `-> !` function is unreachable. After `if !x? { return }`, the join therefore leaves `x` NonNull.

#### 3.3.4 Weakening

NULLABLE-138 A write whose value the analysis cannot see makes a place Maybe. The compiler keeps the cause for the note of a later diagnostic.

A place is *weakened* when it becomes Maybe in this way.

NULLABLE-139 An `@inout` argument weakens the place and every path under it. The argument can be marked, unmarked or passed through a `fn` pointer.

NULLABLE-140 A call of a non-const method weakens every path strictly under its receiver. A call of a user-defined operator that is a method with a mutable `self` does the same.

NULLABLE-141 The receiver of such a call stays NonNull.

NULLABLE-142 A call of a free user-defined operator weakens what a call of a free function with the same parameters weakens.

NULLABLE-143 Taking `&x` weakens nothing. The pointer escapes unless a consumer accounts for it, and the `@inout` marker and a `*const` parameter account for it.

NULLABLE-144 When `&x` has escaped, every later call weakens `x`, and so does every write that the analysis cannot place.

The writes `*p = v`, `p->f = v`, `++*p` and a mutable `(*p).m()` are writes that the analysis cannot place.

NULLABLE-145 A `const` pointer, a call with `const self` and a pass by value weaken nothing, except that every call makes a global Maybe (see 3.3.8).

NULLABLE-220 A call that the program writes as an operator, a conversion, a `for`, `in`, a format hole, a method called through its type or a C++ reference parameter weakens as the written call does, also after a `where` guard. A `yield` weakens `self`, `@inout` parameters and globals.

NULLABLE-221 `p->f.m()`, with `m` changing `self` and `p` able to point at the object, ends the check of the field, as `x.f.m()` does.

NULLABLE-146 A move does not change the state. The compiler reports a later use as a use after a move (`SC052E`).

#### 3.3.5 Loops

NULLABLE-147 The compiler types the body of a loop once, so what holds at the head shall hold on every back edge.

The back edges are the end of the body and each `continue`, and then the update of a `for`.

NULLABLE-148 A place that is NonNull at the head stays NonNull in the body under one condition. Every path to a back edge leaves the place alone or gives it a value known to be non-null.

NULLABLE-149 A place that is Null at the head stays Null only if every path leaves it alone.

NULLABLE-150 A value is known to be non-null when it is one of these:

a. A literal.

b. An `&e`.

c. A constructor.

d. A call where every candidate is declared `-> T`.

e. A place declared `T`.

f. A builtin operator on scalars.

g. A cast to `T`.

h. An `unwrap!`.

i. A null test.

j. A `??` with a non-null right side.

k. An `if` expression of values of this list.

l. A local of the loop body that meets NULLABLE-151.


NULLABLE-151 A local that is declared in the loop body is known to be non-null under two conditions. It is read in that same loop, and it holds such a value on every path to the read.

NULLABLE-152 Globals and escaped places are Maybe at the head of every loop.

NULLABLE-153 The compiler types the condition at the head. A `while x?` therefore proves `x` at the top of the body, whatever the body does.

NULLABLE-154 The state after a loop is the join that table 4 lists in 3.3.5.

TABLE 4. State after a loop

| Loop | State |
|---|---|
| `while` | its false set, joined with each `break` |
| ranged `for` | the head, joined with each `break` |
| C-style `for` with a condition | the false set of the condition, joined with each `break` |
| `loop` | the join of the breaks |

NULLABLE-155 A labeled `break` joins into the loop that it names.

NULLABLE-156 A `catch` arm starts from the state before the `try`, less what the body can change. Every global is dropped there, and every escaped place is weakened.

#### 3.3.6 Match

NULLABLE-157 A match on a `T?` answers null first: its first arm is a lone, unguarded `case null`.

NULLABLE-158 Under NULLABLE-157, the first arm starts Null, and every later arm starts NonNull, `default` included. A binding pattern of a later arm binds the unwrapped `T`.

Such a match is equivalent to a null test, with the body of the first arm on null and a match on the value otherwise.

NULLABLE-159 Any other match on a `T?` is `SC254E` at the scrutinee, with the message "a match on 'T?' must answer null first". NULLABLE-160 and NULLABLE-166 give the exceptions.

NULLABLE-160 An empty match on a `T?` is exempt from NULLABLE-159.

NULLABLE-161 The error of NULLABLE-159 carries these:

a. A fix-it that inserts `case null { }`, when no arm mentions `null` and the match is a statement.

b. A note for the expression form, where a fix-it cannot invent the value.

c. A note at a `case null` that is late, guarded or part of an alternation.


NULLABLE-162 The compiler types the arms of a match that is `SC254E` as if the scrutinee held a value, so the arms report nothing more. This proves nothing: after the match, the place of the scrutinee has the state that it had before.

NULLABLE-163 A `case null` after a valid first arm is an error of its own, unless `T` is itself nullable.

NULLABLE-164 The true set of a guard refines its arm.

NULLABLE-165 After a match, the state is the join of the end states of the arms, without the arms that diverge.

NULLABLE-166 A match whose scrutinee is a `T?` place that is proven non-null where it is written matches the value. The scrutinee is a narrowed read, and no `case null` is needed.

NULLABLE-167 Under NULLABLE-166, a lone, unguarded first `case null` is still accepted. Its body is unreachable and adds nothing to the join after the match.

NULLABLE-168 NULLABLE-166 does not apply when at least one of these holds:

a. The scrutinee is not a proven place.

b. `T` is itself nullable, because a `case null` can then be the null of `T`.

c. An arm other than the first names `null`.

#### 3.3.7 Aliases and closures

NULLABLE-169 A *carrier* is a local that holds a pointer, or a closure that captures by non-const pointer. It carries the places that a write through it, or a call of it, can change.

NULLABLE-170 The local of `var p = &x` carries `x`.

NULLABLE-171 A closure carries each of these:

a. What it captures by a named non-const pointer (`|*x|`).

b. Every outer local that its body names under `|*|`.

c. What each carrier that it captures by copy carries.


NULLABLE-172 A copy of a carrier, as in `var q = p`, carries the same places.

NULLABLE-173 A use of a carrier makes it escape, unless a consumer accounts for the use. This is the rule for a fresh `&x` too.

NULLABLE-174 These uses of a carrier are accounted for:

a. A `*p` and a `p->`.

b. A call of the carrier, which weakens what it carries.

c. A copy into a local.

d. A `*const` parameter.

e. The `@inout` marker.

f. A null test of the carrier, `p?` or `p == null`.


NULLABLE-175 Any other use leaves the carrier escaped. From then on, every call weakens what it carries.

NULLABLE-176 A write through something that is no place weakens what its pointer carries, when that pointer is a carrier. Otherwise it weakens every escaped place.

NULLABLE-177 A closure body starts with each by-copy capture in the state that it had where the closure was made. An assignment to the capture anywhere in the body removes that state from the start, unless the assigned value is known to be non-null.

RATIONALE: The copy persists between calls of the closure.

NULLABLE-178 Inside a `|*x|` closure, `x` has the type `*T` and is no place. The expression `*x` is the place of the variable.

NULLABLE-179 The place `*x` of a `|*x|` closure starts Maybe and is treated as a global.

RATIONALE: Anything that holds a pointer to the variable can write it during a call.

NULLABLE-180 Under `|*|`, `self` is excluded from what the closure carries.

NULLABLE-181 A pointer that can outlive one iteration of a loop is lost at the head.

#### 3.3.8 Globals

NULLABLE-182 A global or a static is Maybe at the entry of a function, and Maybe again after any call.

NULLABLE-183 A check narrows a global or a static until the next call.

#### 3.3.9 Narrowed reads

NULLABLE-184 A read is narrowed by its consumer. The name itself records only the state that its place had at that point.

A consumer that is typed after a later assignment, as in `f(x, x = null)`, therefore still reads the state where the name was written.

NULLABLE-185 A consumer that needs the value asks for it, and on NonNull the use has the type `T`. The consumers are these:

a. Every binary operator but `==`, `!=`, `??`, `===` and `in`.

b. The operators `==` and `!=` in the two cases of NULLABLE-186.

c. Every unary operator but `&` and postfix `?`.

d. Both sides of a compound assignment.

e. A `.` and a `->`, on the base or on the path so far, and the base of a subscript.

f. A conversion where a `T` is wanted and a `T?` is given, also in a generic body.

g. The initializer of a pointer shorthand `var *y = e`.

h. The arguments of a call, under the condition of NULLABLE-188.

i. Each bound of a range.

j. The index of a builtin index on a fixed array or a pointer.

k. An array length, a repeat count, and the length in a `sizeof` or `alignof` of an array type.

l. A condition, as in `if b` on a `bool?`, and a call through a nullable `fn` pointer.

m. A hole of an f-string and an arm of an `if` expression.

n. A cast toward a non-nullable target (see 3.3.10).

o. The scrutinee of a match (see 3.3.6).


An initializer, a `return` and an argument through a `fn` pointer are conversions of item f. The ranges of item i are `a..b`, `a..=b`, an open range, a `for` header and a slice.

NULLABLE-186 The operators `==` and `!=` consume a nullable operand in two cases:

a. The other side is not nullable.

b. The other side has no type until instantiation.


NULLABLE-187 In both cases of NULLABLE-186, a proven place is read as its value. In case a, an unproven place is compared as a nullable, with no error.

NULLABLE-188 The arguments of a call are read as values under two conditions together. No candidate takes the arguments as written, and one candidate takes them with the nullable places read.

A `T?` overload therefore wins, and a `T?` parameter never asks for the value.

NULLABLE-189 The rule of NULLABLE-188 holds too for the `op []` and the `op []=` of a type. It holds for an infix user-defined operator other than `==`, `!=`, `===` and `??`.

NULLABLE-190 An unproven bound of a range is `SC085E`. An unproven index of a builtin index is `SC103E`.

NULLABLE-191 In a hole of an f-string and in an arm of an `if` expression, a proven place narrows. An unproven place keeps its `T?` and its ordinary error.

NULLABLE-192 Uses that need no value never ask for it. These are the assignment of the whole nullable, its pass to a `T?` parameter, `x?`, `== null`, `??`, `?.`, `===` and `unwrap!()`.

NULLABLE-193 The variable of `var y = x` therefore stays a `T?`.

NULLABLE-194 A member access on a nullable that is not a place, as in `mk().v`, is `R025E`. For a nullable reached through `->` or a subscript, 3.3.2 gives the code.

NULLABLE-195 A narrowed read is the value in place. A write through a narrowed record therefore writes the value that the nullable holds.

#### 3.3.10 Casts

NULLABLE-196 The cast `x as T?` from a `T` is the implicit wrap.

KS-TYP-0001 1.0-w01 3.1.17 specifies casts.

NULLABLE-197 The cast `x as U?` with `x` of type `T?` keeps null. It is equivalent to `if x? => x as U? else => null`.

NULLABLE-198 The rule of NULLABLE-197 applies when the nullable has no conversion of its own to `U?`. Such a conversion is an implicit one, or an `op as` that an `extend T?` declares.

NULLABLE-199 When a side of the cast depends on a type parameter, the rule of NULLABLE-197 applies only where the definition decides the conversion. The bounds of the parameter or the members of a record decide it. The cast `x as T?` from an `i32?` is `SC027E`.

NULLABLE-200 The compiler judges the cast of NULLABLE-197 as `T as U?`, so every conversion of the value applies:

a. A numeric conversion.

b. The `op as` of the value.

c. A converting constructor of `U`.

d. A closed enum.

e. The checked downcast `p as *D?` from a `(*B)?`.


NULLABLE-201 The checked downcast of a `*B` to a `*D?` with a generic pointee is accepted, and the backend checks it per instance.

NULLABLE-202 A conversion that `T as U?` lacks is `SC027E`, and the diagnostic names the `T?` as written.

NULLABLE-203 The operand of NULLABLE-197 needs no proof.

NULLABLE-204 In a generic body, NULLABLE-197 applies to a `T?` whose bounds declare the `op as`, and to a `Wrap<T>?` whose record declares it. A bounded `T` that lacks the `op as` is the error of its bounds, `R051E` or `R025E`, and a record that lacks it is `SC027E`.

NULLABLE-205 Toward a non-nullable target, a cast reads the value of a proven place. The casts `x as i64`, `p as usize` and `x as T` are examples.

NULLABLE-206 For an unproven place, the cast of a `T?` to `T` is `SC029E`. The cast to any other non-nullable type is `SC027E`.

NULLABLE-207 When the `op as` of the value yields the target, the `SC027E` of an unproven place reads "'T' converts, but this 'T?' may be null". Its note names the null test, `??` and `as U?`.

NULLABLE-208 Into a slot of exactly the target type, the cast of a narrowed read is redundant and is `SC031W`. Elsewhere the cast makes the value a `T`, because `var a = x` keeps the `T?`.

#### 3.3.11 Access diagnostics

NULLABLE-209 A value read of a Maybe place is `SC265E`, with the message "'x' may be null here; check it with 'if x?' first".

NULLABLE-210 A value read of a Null place is `SC265E`, with the message "'x' is always null here".

NULLABLE-211 One note of `SC265E` names the cause, which is one of these:

a. The definition or the assignment that made the place Maybe or Null.

b. The failed test on this path.

c. A call that can change a global or a place that a closure reaches.

d. A loop that can change the place.

e. An `@inout` argument.

f. A call with a mutable `self`.

g. A `try` body.

h. A write through a pointer.

i. A call that runs a closure that holds a pointer.

j. An escaping pointer.

k. A nullable parameter.

l. A global.

m. A captured variable.

n. Otherwise, the text "declared nullable here".


NULLABLE-212 In `if a? && a > 0 || a < 0`, the compiler types `a < 0` under the false set of `a? && a > 0`, where `a` is Maybe.

NULLABLE-213 The compiler examines the access errors in the `z` of `t && y || z` together. The rule holds where `t` is a present test of a place and `y` is not a test of that place.

NULLABLE-214 Under NULLABLE-213, when every one of the errors reads that place, the first carries two fix-its, and its note names `unwrap!`. The fix-its insert `(` before `y` and `)` after `z`.

For the condition of this clause, the fix-its give `a? && (a > 0 || a < 0)`.

NULLABLE-215 Under NULLABLE-213, when an error does not read that place, the compiler reports the errors with neither the fix-its nor that note.

### 3.4 Diagnostics

NULLABLE-216 The rules on nullables report the codes that table 5 lists in 3.4.

TABLE 5. Diagnostics

| Code | Meaning |
|---|---|
| `S055W` | a written nested nullable, `(T?)?` |
| `S055E` | `T??` written as a type |
| `S058E` | `var x?: T`, `var *y: T`, or a shorthand on a field |
| `S060E` | a malformed `unwrap!` |
| `SC027E` | a conversion that `T as U?` lacks; a cast of unproven `T?` |
| `SC028E` | `T` converted to `(T?)?` |
| `SC029E` | an unproven `T?` cast to `T` |
| `SC031W` | a redundant cast of a narrowed read |
| `SC033E` | `??` operands with no join |
| `SC033E` | `===` sides that do not unify |
| `SC034E` | `===` with no nullable operand |
| `SC063E` | `==` of two nullables whose payload has a Kairo `op ==` |
| `SC065W` | `??` on a non-nullable left side |
| `SC066E` | postfix `?` on a non-nullable |
| `SC071E` | a write to the result of a `?.` chain |
| `SC076E` | `var x? = null` |
| `SC182E` | a `??` or `?.` that copies an uncopyable payload |
| `SC226W` | an inferred type that hides a nullable or a pointer |
| `SC254E` | a match on a nullable that does not answer null first |
| `SC260E` | `== null`, `?.`, `?->` or `unwrap!` on a non-nullable |
| `SC261E` | a raw pointer used as a nullable |
| `SC263E` | `===` on nullable raw pointers outside `unsafe` |
| `SC264E` | `=== null` |
| `SC265E` | a value read of a Maybe place or a Null place |
| `SC266E` | a pointer shorthand that does not match its initializer |
| `SC403W` | a safe pointer compared with `&null` |
