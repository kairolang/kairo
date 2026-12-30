# Ownership

Document identifier: KS-MEM-0002  
Issue: 1.0-w02  
Date: 2026-12-28  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: OWN  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 What the compiler decides and enforces, not the language rules

This page specifies how the compiler decides lifecycle categories, moves and copies, and how it checks a use after a move. It also specifies which pointer and `const` guarantees the compiler enforces.

The language reference gives the language rules: ownership, class lifecycle, parameter modes, pointers and `unsafe`. Tether is all safety that the language itself gives. The proof engine of Tether, which proves each pointer access, is not implemented. The checks on this page are those of semantic analysis, except where the text names the backend.

## 3 Requirements

### 3.1 Copy and move

#### 3.1.1 Lifecycle facts

OWN-1 Each record has the lifecycle facts that table 2 lists in 3.1.1, and each fact is Yes, No or Unknown.

TABLE 2. Lifecycle facts

| Fact | Yes when |
|---|---|
| copyable | see OWN-2 |
| movable | see OWN-3 |
| trivially destructible | see OWN-4 |
| relocatable | see OWN-5 and OWN-6 |
| trivially copyable | see OWN-7 |
| destructible | see OWN-8 |


A constructor or destructor is *user-provided* when it is neither `= default` nor `= delete`.

OWN-2 A record is *copyable* when all of these hold:

a. It has no deleted copy constructor.

b. It has no user move constructor, or it also has a user copy constructor.

c. Every base and by-value field is copyable, or the copy constructor is user-provided.


OWN-3 A record is *movable* when all of these hold:

a. It has no deleted move constructor.

b. It has a user move constructor, or it is copyable.

c. Every base and by-value field is movable, or the move or copy constructor is user-provided.


OWN-4 A record is *trivially destructible* when the type, its bases and its by-value fields have no user-provided, deleted or virtual destructor.

OWN-5 Each of these types is *relocatable*:

a. A number, `bool`, `char`, a pointer, a plain enum, an `unsafe fn` pointer or a slice.

b. A record marked `@relocatable`.

c. A record that meets OWN-6.

d. A fixed array or a tuple of relocatable types.

e. An enum with payloads, when every payload is trivially copyable and trivially destructible.

f. A `T?` that is not a pointer, under the same condition as item e.

g. A C++ type whose copy and move constructors and destructor are trivial for calls.

h. A C++ type marked `[[clang::trivial_abi]]`.


A `fn` value is not relocatable.

OWN-6 A record with no `@relocatable` mark is relocatable when all of these hold:

a. It has no destructor.

b. It has no `@copy` or `@move` constructor of its own, where one that is `= default` counts as none.

c. It has no virtual function and no virtual base.

d. Its bases and fields are all relocatable.


OWN-7 A record is *trivially copyable* when all of these hold:

a. It is trivially destructible.

b. The type, its bases and its by-value fields have no user-provided or deleted transfer constructor.

c. It has no virtual method and no virtual base.

d. It is not a NON_TRANSFER record.


OWN-8 A record is *destructible* when each of these that applies holds:

a. The type, its bases and its by-value fields have no `op finally = delete`.

b. For a C++ type, the destructor is public and not deleted.


OWN-9 A `T?`, an array, a tuple or a library container is destructible when what it holds is.

OWN-10 The facts of an imported record are those of its C++ declaration, with its imported constructors.

OWN-11 An imported record that declares both transfers `= default` takes its category from its members, as one that declares none does.

EXAMPLE: The type `std::pair<Mv, i32>`, with a move-only `Mv`, is MOVE.

OWN-12 An instance of an imported template that holds a value that cannot be copied cannot be copied either. It holds the value as its `value_type`, a field or a base.

An instance that only points at its argument, such as `shared_ptr<Mv>`, stays COPY.

OWN-13 An enum follows the record rule over every payload of every variant, for every fact but relocatable (see OWN-5). A plain enum is an integer.

OWN-14 The facts of a tuple are the folded facts of its elements.

OWN-15 A C++ template instance that cannot be instantiated has open lifecycle facts, and so does a record that holds one. A check that needs these facts reports nothing.

Such an instance has an argument that cannot be named for C++, which is a Kairo record whose file has errors.

OWN-16 A fold of facts is a three-valued AND: one definite No decides, and an Unknown only changes a Yes into Unknown.

OWN-17 A component whose type is dependent is Unknown.

OWN-18 A pointer is trivial whatever it points at.

OWN-19 Every rule that reports an error from a fact skips an Unknown one.

#### 3.1.2 Values of a type that is not destructible

OWN-20 A value of a type that is not destructible is `SC486E` as each of these:

a. A field.

b. A local or a global.

c. A by-value parameter.

d. A return type.

e. A temporary.


OWN-21 A pointer to such a value, a `const` parameter and an `@inout` parameter are allowed.

OWN-22 An instance of a generic is reported at its use, when the argument is not destructible, in each of these cases:

a. The body of the generic holds a `T` by value.

b. A `@create` in the body builds a record with a `T` field.


OWN-23 The compiler does not make this check in a generic of the builtin or standard library.

#### 3.1.3 Categories and transfer constructors

OWN-24 A record that writes a transfer constructor has the category that it declares: `@copy` is COPY, `@move` is MOVE, and a deleted one is NON_TRANSFER.

OWN-25 A record that writes neither takes the weakest category that its bases and fields allow.

EXAMPLE: A class that holds a move-only field is MOVE, and one that holds a `std::mutex` is NON_TRANSFER.

OWN-26 A class shall declare at most one transfer constructor (`SC057E`), so it has exactly one kind of transfer. Both can be written when both are `= delete`.

A MOVE class can offer an explicit `.copy()` method, and a COPY class an explicit method that moves out. Neither has a second implicit kind.

OWN-27 A transfer constructor has one of these shapes:

```text
@copy fn X(self, const other: Self)
@copy fn X(self, other: Self)
@move fn X(self, other: Self)
```


OWN-28 Any other constructor whose first parameter is the class itself, and whose later parameters all have defaults, is `SC110E` at the declaration.

OWN-29 The compiler derives `op =` from the transfer constructor. A written `op =` is an error (`SC055E` and `SC058E`).

OWN-30 A defaulted transfer over a part that cannot transfer in that way is `SC129E`.

OWN-31 A category that differs from that of a base, and is not NON_TRANSFER, is `SC061E`.

OWN-32 A custom destructor with an implicit copy is `SC060W`.

OWN-33 A class whose own destructor does work, and whose polymorphic base has no virtual destructor, is `SC056E`.

A destructor does work when it is an `op finally` with a body, or when a field needs destruction. A base is *polymorphic* when it has a virtual method, a virtual base or a polymorphic base, so a `derives virtual` edge counts.

OWN-34 The compiler does not check a base that is not polymorphic at its declaration.

OWN-36 A `@move` constructor whose body only reads `other`, in a class with a user destructor, is `SC377W` when the class holds a pointer.

OWN-37 For OWN-36, a class holds a pointer in each of these ways:

a. In a pointer field.

b. In a by-value part with no destructor of its own.

c. In a base that holds one.


Such a by-value part is a fixed array, a nullable, a tuple or a trivially destroyed record.

OWN-38 A field whose type has a destructor does not count, and neither does a field whose type depends on a generic parameter.

#### 3.1.4 What moves

OWN-39 A value moves on a pass when its type is a record of category MOVE.

One answer serves overload resolution and the move check, so the two agree. Overload resolution binds such a value as one that can be moved from.

OWN-40 A category that depends on a generic parameter is not MOVE for this purpose.

The language has no move operator: the type decides that a transfer moves.

OWN-41 The function `std::move(x)` is an ordinary generic function whose parameter is `@move`. Its argument leaves the place moved-from for every `T`, including a COPY class and a primitive.

OWN-42 For a COPY class, the copy constructor makes the result of `std::move`.

OWN-43 The call `__builtin_construct_at<T>(ptr, std::move(x))` is one transfer: `x` reaches the constructor as the moved object itself, with no temporary between.

OWN-44 The behavior of each case of a transfer is that of the rule that table 3 lists in 3.1.4.

TABLE 3. What moves

| Case | Rule |
|---|---|
| a `@move` parameter | OWN-45 |
| a transfer of a MOVE value | OWN-48 |
| a borrow | OWN-51 |
| a const place | OWN-53 |
| a place reached through a pointer or a reference | OWN-55 |
| a temporary | OWN-61 |
| an imported record with a deleted copy | OWN-62 |
| an imported record whose copy constructor is private or protected | OWN-64 |
| a Kairo record whose copy needs a source that is not const | OWN-65 |
| a C++ `T&` to a Kairo record that cannot be copied | OWN-70 |
| `v[i] = v[j]` of a MOVE element | OWN-71 |
| `yield` of a const place | OWN-72 |
| a `for` or `case` binder | OWN-73 |
| `a + b` through an `op +` derived from `op +=` | OWN-76 |
| an arm of an `if` expression whose type is MOVE | OWN-78 |
| a generic instance with a NON_TRANSFER argument by value | OWN-83 |
| a binder list, `for (k, v) in m` | OWN-85 |
| `var (x, y) = t` | OWN-87 |
| `case var v` | OWN-89 |
| a vector, set or map literal | OWN-95 |
| a tuple or fixed-array literal | OWN-97 |


The rules that follow the named one in this clause complete each case.

OWN-45 The argument of a `@move` parameter moves, whatever its type. A `@move` parameter whose type declares `@copy` and no `@move` constructor is `SC001E` at the parameter.

OWN-46 The type of that argument shall be movable (`SC051E`, with the reason). A `std::move` of a NON_TRANSFER value is that error.

OWN-47 A const place cannot be the argument of a `@move` parameter (`SC301E`), including a COPY value and a primitive.

OWN-48 A transfer of a MOVE value moves it in each of these cases:

a. The value is passed to a by-value parameter or to a C++ `T&&`.

b. The value initializes a variable.

c. The value is assigned.

d. The value is returned.


OWN-49 A returned bare local of exactly the return type can be handed to the caller without a transfer. Whether it is handed over or moved is unspecified, and so is whether the object keeps its address.

OWN-50 The value of an expression body is returned as by `return`. The operands of a user operator are its arguments.

OWN-51 Each of these parameters borrows its argument:

a. A C++ `T&` or `const T&` parameter.

b. A `const` parameter.


OWN-52 A C++ `T&` or `T*` whose body moves out of its argument leaves it moved-from (see 3.1.14).

OWN-53 A const value is never moved from. A place is a *const place* by its type or by its root. Each of these is a const place:

a. A `const` binding or parameter.

b. The receiver `const self`.

c. A const field on the path.

d. An element of a const array.

e. An element reached through an `op []` that yields a `*const T`.

f. An element reached through a C++ `operator[]` that yields `const T&`.


OWN-54 A transfer of a MOVE value out of a const place is `SC182E`, except into a borrowing slot. The value can be neither moved nor copied.

OWN-55 A transfer of a MOVE value out of each of these into a binding or a by-value parameter is `SC373E`. A type with a `copy` method gets a `.copy()` fix-it, and a binding gets a borrow fix-it:

a. The pointee `*e`.

b. A `->` step.

c. A subscript of a pointer.

d. A call that returns a reference.


OWN-56 The explicit hand-off is `std::move`, or an imported one-argument `move` or `forward` that takes `T&&`, such as `cxx::std::move`.

OWN-57 The hand-off `cxx::std::move(x[i])` leaves the container moved-from.

OWN-58 A const place that is handed to `std::move` follows OWN-47.

OWN-59 A const place that is handed to an imported one-argument `move` or `forward` is `SC301E` only when its type cannot be copied. A COPY value is copied.

OWN-60 A local, a by-value parameter and their parts move. Parts of `self` and of an `@inout` parameter also move (see 3.1.7).

OWN-61 A temporary is moved, and the move is not recorded.

OWN-62 An imported record with a deleted copy and a move constructor is a MOVE value, and the rules for one apply.

OWN-63 For an imported record with a deleted copy and no move constructor, these rules apply:

a. A transfer of an lvalue is `SC182E`.

b. A returned local or by-value parameter is `SC051E`.

c. An assignment is `SC071E`.


OWN-64 The rules for a deleted copy apply to an imported record whose copy constructor is private or protected. A derived Kairo class can still call a protected one.

OWN-65 A copy of a Kairo record needs a source that is not const in each of these cases:

a. The record writes `@copy fn X(self, other: Self)`.

b. The record declares no transfer and holds such a record by value.


OWN-66 Each of these for such a record is `SC302E`, with a fix-it that inserts `const` before `other`:

a. A copy from a const place.

b. An assignment from a temporary.

c. A returned local or by-value parameter.


OWN-67 Each of these for such a record is accepted:

a. A temporary that initializes a variable or a by-value parameter, because it is constructed in place.

b. A copy from an lvalue that is not const.

c. A `const` parameter bound to a temporary.


OWN-68 Where a C++ template makes the copy, such as `std::vector<X>::push_back`, the backend reports the error at the Kairo use (see KS-DIA-0001).

OWN-69 When a C++ template body copies a Kairo record that has no copy from a const object, the Kairo argument is `SC182E`. The compiler finds it when it builds the program.

This error has the `.copy()` fix-it when the record copies itself.

OWN-70 A C++ `T&` to a Kairo record that cannot be copied is never moved from: `var x = cv[0]` and `cv[0] = cv[1]` are `SC182E`.

OWN-71 The assignment `v[i] = v[j]` of a MOVE element through a user or library `op []` is `SC182E`. On a fixed array, `arr[0] = arr[1]` moves.

OWN-72 A `yield` of a const place copies the value. It is `SC182E` when the type cannot be copied.

OWN-73 A `for` or `case` binder with a written type converts into a new value and is never a borrow, also when it is `const`.

OWN-74 A `for` or `case` binder with no written type has one of these behaviors:

a. A `const` binder borrows.

b. A plain binder of an element that cannot be copied borrows it, read-only.

c. A plain binder of a COPY element copies it.


OWN-75 Over a generator a MOVE element is moved in. A read of the binder after it is passed on is `SC052E`.

OWN-76 The left operand of `a + b`, through an `op +` derived from `op +=`, has one of these behaviors:

a. An operand that can be copied is copied.

b. An operand that cannot be copied, and that meets OWN-77, is moved into the result.

c. From any other place it is `SC182E`, with the `.copy()` fix-it.

d. A temporary is constructed in place.


OWN-77 A left operand that cannot be copied moves when all of these hold:

a. It is a local that is not const, or a by-value parameter.

b. Nothing reads it again.

c. The right operand does not name it.


OWN-78 In an `if` expression whose type is MOVE, a local or a by-value parameter that an arm names is moved into the value.

OWN-79 An arm of such an expression that names a field, an element or the target of a pointer is `SC182E`. The message is "cannot copy a value of type 'M'". The note says that an `if` expression copies the arm into its value.

OWN-80 An arm of such an expression that names a `const` parameter is `SC182E`, as a const place.

OWN-81 A value of a NON_TRANSFER type has no move, so each of these is `SC051E` at the name:

a. A returned local or by-value parameter.

b. A return into a `T?`.

c. An arm that names a local.


OWN-82 A returned `const` parameter or global of a NON_TRANSFER type is `SC182E`. A temporary is legal, because it is built in place.

OWN-83 An instance of a generic that holds a NON_TRANSFER argument by value is `SC051E` at its use, with a note at the generic. It holds the argument in one of these ways:

a. As a by-value parameter.

b. As the return type.

c. As a local or a field that an existing object initializes.


OWN-84 A value built in place is never moved. An instance whose `@move` parameter takes the argument is left to the error of that argument.

OWN-279 An instance of a generic is `SC001E` at its use when a `@move` parameter takes a copy-only type, with a note at the generic. A copy-only type declares `@copy` and no `@move` constructor.

OWN-85 Each plain binder of a binder list copies its part when the type of the part can be copied, and otherwise borrows it read-only. A `const` binder always borrows.

OWN-86 Over a generator value, the parts are moved into the binders of the list.

OWN-87 The declaration `var (x, y) = t` is a transfer of `t`, as `var w = t` is, when its type moves and no binder is `*x`. A later read of `t` is `SC052E`.

OWN-88 With a `*x` binder the value is read in place, and a plain binder of a part that cannot be copied is `SC182E`.

OWN-89 A `case var v` binder is a copy of what the arm matched.

OWN-90 With no written type, such a binder whose type cannot be copied borrows what it matched, read-only.

OWN-91 With a written type, a copy that cannot be made is `SC182E`, with a fix-it to `case const v`.

OWN-92 A `case .V(var x)` binder of a type that cannot be copied borrows its payload, unless an arm moves it out and the match owns its scrutinee.

A match owns a scrutinee that is a temporary, a local that is not const, or a by-value parameter.

OWN-93 When the match owns its scrutinee, such a binder takes the payload by move, and the scrutinee is moved-from from that point. A later read of it is `SC052E` with a note at the match.

OWN-94 Over any other scrutinee that transfer is `SC182E`.

OWN-281 A read of a `match` binder after the matched value may have changed or moved is `SC001E`. The change can come through a call, another name, another member of the same union, or a guard. A `const` binder of a number, `bool`, `char`, pointer or slice keeps the value that it matched.

OWN-95 Elements of a vector, set or map literal that can be copied are copied in.

OWN-96 An element of such a literal that cannot be copied has one of these behaviors:

a. A temporary is constructed in place or moved in.

b. A named variable is moved from.

c. A `const` binding is `SC182E`.


OWN-97 An element of a tuple or fixed-array literal that cannot be copied is a transfer of the element, as an initializer is.

OWN-98 A generic body can transfer a `T` by value out of storage that it does not own (`*p`, `p->f`, `self.f`). Each instance decides the transfer.

OWN-99 The transfer of OWN-98 moves at an instance whose type cannot be copied, and copies at every other.

OWN-100 A read of that storage before a new assignment is also judged for each instance: it is `SC052E` at an instance that cannot copy.

OWN-101 At an instance that cannot copy, a copy out of a const place is `SC182E`.

#### 3.1.5 Pending moves

OWN-102 Each of these transfers moves only if no path reads the binding again, including the next iteration of a loop:

a. A value whose category its generic instance decides, as in `var y = x` with `x` of type `T`.

b. An expansion `xs...` of a forwarding pack.


OWN-103 Otherwise a transfer of OWN-102 stays a copy. Neither transfer marks the binding moved-from.

OWN-104 A binding whose address is taken anywhere in the body never takes such a move.

The address is taken by `&x`, `&x.f`, a pointer capture, a C++ `T&` argument or an `@inout` argument.

OWN-105 A later read can keep such a transfer a copy. The use of an instance whose type cannot be copied is then `SC052E`, with its instantiation chain.

#### 3.1.6 Use after move

OWN-106 A moved local or parameter, including `self`, or a part of one, is *moved-from* from that point. A later read that touches it in the same body is `SC052E`.

OWN-107 An assignment to the moved place, or to something that encloses it, clears it. A `var` declaration starts a new binding.

OWN-108 A store into a part of moved-from storage is a use of it. Only an assignment of the whole moved part makes it usable again.

OWN-109 Where control flow joins, moved on either path means moved.

OWN-110 When the type of the moved expression has a public `fn copy(const self) -> Self`, the error has a note with a fix-it that inserts `.copy()`. The method belongs to the record or to an `extend` block of it.

The note is at the end of the moved expression. The compiler gives it only for a move that the body itself made.

OWN-111 The compiler tracks a *place*: a root binding and a path under it. Table 4 lists the steps of a path in 3.1.6.

TABLE 4. Use after move

| Step | Path | Example |
|---|---|---|
| `.field`, `.0` | the name or ordinal of the field | `p.a.b`, `self.r` |
| `->field` on a pointer, `*p` | the pointee, then the field | `p->r`, `*h.link` |
| `x[i]` on anything but a pointer | ends the path: the place is the container | `v[0]`, `h.items[1].s` |
| `p[i]` on a pointer | not a place | the buffer of a container |
| a call or an operator step | ends the path: the place is what that step reads | `p.a.len()` reads `p.a` |


The last row holds for a method, a static, an operator step, and a user `op ->` or `op *`.

OWN-112 A read touches a moved part when it is the part, is inside the part, or holds the part by value.

EXAMPLE: With `self.r` moved, `self.r.n` and `self.touch()` are errors, and `self.s` is not.

OWN-113 A read does not touch the part through storage that only points at it. With `p->r` moved, `p` can still be copied or passed, and `p = q` forgets the pointee.

OWN-114 A store through a pointer, `p->r = R()`, reads the pointer and clears the part.

OWN-115 A move out of an element leaves the container moved-from, because the compiler does not track the index.

EXAMPLE: After `var c = v[0]`, any use of `v` is an error until `v` is assigned. A loop that moves `v[i]` is therefore an error on its second pass.

OWN-116 When the container is a field, as in `h.items[0]`, its siblings stay readable.

OWN-117 A subscript on a pointer is not tracked.

RATIONALE: It is pointer arithmetic over storage that the program manages element by element.

OWN-118 The analysis is within one function and does not track the values of conditions, except the outcome of a call.

The outcome of a call is tested where the call is made (see 3.1.8), or later through a local that holds it (see 3.1.9).

OWN-119 A loop body is checked with its back edge joined in.

OWN-120 A loop with a condition starts its body from the true state of the condition, and is left from its false state.

OWN-121 A `finally` body is checked at every exit of its block, over the state at that exit.

OWN-122 The right operand of `&&` moves on one path only.

EXAMPLE: After `if a && f(x) { return }`, `x` can be moved-from.

#### 3.1.7 What a body leaves behind in storage that it does not own

OWN-123 Each of these is storage that a body does not own:

a. The receiver `self`, except in a destructor.

b. An `@inout` or C++ `T&` parameter.

c. What any parameter points at.

d. A `|*x|` capture of a closure.


OWN-124 The *summary* of a function holds each part of such storage that is still moved-from at an exit of the body. It also holds the outcome of each exit that leaves the part so.

OWN-125 A part that is assigned again before the exit is not recorded.

OWN-126 An *exit* is a `return`, the end of the body, or a panic that leaves the body. Table 5 lists the outcome of each exit in 3.1.7.

TABLE 5. What a body leaves behind in storage that it does not own

| Exit | Outcome |
|---|---|
| `return true` or `return false` in a `bool` function | true or false |
| any other return of a `bool` function | true and false |
| `return null` in a `T?` function | null |
| a return of a non-nullable value in a `T?` function | non-null |
| any other return of a `T?` function | null and non-null |
| the end of a body, or any other return | every return outcome |
| a panic outside a `try` that catches it | panic |


A `bool` or `T?` function is one that returns that type. The row for any other return holds for a function of another type and for a closure. A panic is a `panic` statement, or a call that can panic.

OWN-127 A returned value that is the outcome of a call is a condition, and the body then leaves once for each outcome. The summary of the function therefore carries that of its callee.

OWN-128 For OWN-127, each of these returns the outcome of a call:

a. The return `return q.push(&v)`.

b. The return `return !q.push(&v)`.

c. The return `return c && q.push(&v)`.

d. The return `return find(&v) != null`.

e. A return of a local that holds the result of a call (see 3.1.9).


EXAMPLE: The function `fn try_push(@inout v: Task) -> bool { return q.push(&v) }` moves `v` only when it returns `true`.

OWN-129 An expression body is such a `return`.

OWN-130 A part moved on the way to a panic is also recorded with the type of the panic, when that type is statically known. The type comes from one of these:

a. The payload of a `panic X`.

b. Each type of the declared set of a call.

c. The types in the summary of a callee.


The compiler solves an inferred set after the move check. A call of a function with a bare `panic` therefore brings no types of its own.

OWN-131 A type that names a type parameter, and a second panic with the binding of a bare arm, are not known statically.

OWN-132 A part moved by a panic whose type is not known counts for every type.

OWN-133 A panic inside a `try` is not an exit: it goes to the catch arms (see 3.1.10). It leaves the body only past every enclosing `try`.

OWN-134 A `try` with a bare `catch`, or with a typed arm of exactly the type of the panic, stops it.

OWN-135 A call applies the summary of its callee, and marks each part moved-from in one of these:

a. The argument through which the callee reached the part.

b. The bound receiver, for `self` (`h.take()`, `p->take()`).

c. The operand of `&x`, for an `@inout` or pointer parameter.

d. A pointer binding.


OWN-136 A part behind a pointer that an element holds marks nothing, because the container only points at it.

OWN-137 The mark is an ordinary moved part: a later read by the caller is `SC052E`, and an assignment clears it.

OWN-138 When the argument is itself storage that the caller does not own, the caller records the part in turn.

OWN-139 An argument that names no place marks nothing.

#### 3.1.8 Conditional moves

OWN-140 A `where` guard is a condition, and the body of its case runs on the true state of the guard.

OWN-141 A later case, including `default`, is also reached on the false state of the guard, because a failed guard falls through. A value that the guard moved is moved-from there.

OWN-142 A call marks a part only on a path that an outcome in the record of the part reaches. The context of the call decides these paths. Table 6 lists the contexts in 3.1.8.

TABLE 6. Conditional moves

| The call is | Marks on the true path | Marks on the false path |
|---|---|---|
| a condition, `f(x)` | every return outcome but false | every return outcome but true |
| `f(x)?`, `f(x) != null`, `null != f(x)` | every return outcome but null | every return outcome but non-null |
| `f(x) == null`, `null == f(x)` | every return outcome but non-null | every return outcome but null |
| a local that holds the outcome, in such a test | as for the call | as for the call |


OWN-143 A call returned from a `bool` or `T?` function marks by the outcome of that function.

OWN-144 A call anywhere else marks on every return outcome. Such a call is passed on, compared with anything but `null`, or a statement.

OWN-145 A *condition* is that of each of these:

a. An `if` or an `else if`.

b. The value form `if c => a else => b`.

c. A `while` and a C-style `for`.

d. The `where` guard of a `case`.


OWN-146 A `!` swaps the two paths. The condition `a && b` checks `b` on the true path of `a`, and `a || b` checks `b` on the false path of `a`.

OWN-147 A user-defined `!`, `&&`, `||` or `==` is an ordinary call and splits nothing.

OWN-148 The path after a call is always one of its returns. A part that the callee moves only when it panics is not marked there.

EXAMPLE: A `push` moves its argument only when it returns `true`.

```text
fn push(self, @inout v: Task) -> bool {
    if self.full { return false }   // v untouched
    self.slot = v
    return true                     // v moved
}

if q.push(&t) { /* t is moved-from */ } else { /* t is whole */ }
while !q.push(&t) { pause() }       // t whole in the body, moved-from after the loop
var ok = q.push(&t)                 // t moved-from on every outcome until ok is tested
if !ok { t.run() }                  // whole: ok is false, so push did not move it
```

#### 3.1.9 Stored results

OWN-149 A local of type `bool` or `T?` that is initialized from a call holds the outcome of the call. The local is declared with that type or with none, in a function or closure body.

EXAMPLE: The declarations `var ok = q.push(&t)`, `const ok = ...` and `var r? = q.put(&t)` hold an outcome.

OWN-150 The call marks its parts on every outcome, so a read before a test is `SC052E`.

OWN-151 A test of the local as a condition, or a return of it, removes the marks that the call made. It then marks each branch by the outcomes that reach it, as a test of the call does.

The tests are `if ok`, `!ok`, `&&`, `||`, `while ok`, `r == null`, `r != null`, `null == r` and `r?`.

OWN-152 Only a part that was whole before the call takes part, and a part counts only while it still has the mark of that call.

OWN-153 The local can be tested again.

OWN-154 The local stops holding the outcome, and the parts stay moved-from on every outcome, in the cases that table 7 lists in 3.1.9.

TABLE 7. Stored results

| When | Example |
|---|---|
| the local has a use other than a test or a return | `show(ok)`, `ok = q.full`, `&ok`, `flip(&ok)` |
| a part is moved again from anywhere else | `t = Task(); sink(t)` before the test |
| the two sides of a join do not share one call outcome | `if c { ok = false }` |
| the back edge of a loop reaches the head without the outcome | `while c { ok = q.full }` |


A capture, a method call on the local and a compound assignment are also uses of the first case. A loop that touches neither the local nor the parts keeps the outcome.

#### 3.1.10 The panic path of a call

OWN-155 A call that can panic also leaves along its panic path.

OWN-156 A call can panic when its callee or its `fn` type is marked `panic`. The compiler takes a call through anything else as one that can panic.

OWN-157 The state on the panic path is that after the arguments of the call, with the parts that the callee leaves moved-from when it panics. It goes to these, in this order:

a. The catch arms of the enclosing `try` statements, innermost first.

b. The panic exit of the caller, when the caller is marked `panic`.


OWN-158 The state goes no further than a `try` with a bare `catch`, or with a typed arm of exactly the type of the panic.

OWN-159 A call with a declared set takes the path once for each type of the set, marked with the parts that this type moves.

OWN-160 A call with no declared set takes the path once for each type that its parts name. It takes the path once more as a panic of any type, marked only with the parts moved on any type.

OWN-161 A `panic X` takes the path once, with the type of `X` when that is known statically.

OWN-162 A user-defined operator marked `panic` takes the path once as well, and so does each iteration of a ranged `for`.

OWN-163 A constructor call never takes the panic path on its own.

OWN-164 Each block that the panic leaves has its `finally` bodies checked once, before the first `try` outside it takes the state.

OWN-165 A catch arm starts from the join of the state before the `try` and every state that a panic it can catch brought to it.

OWN-166 A bare arm takes every state. A typed arm takes the states of the type of its filter and those of a type that is not known statically.

Arms match exact types, as panic sets do (see KS-ERR-0001 1.0-w01 3.2.6).

OWN-167 A filter that is unresolved, names a type parameter or is a C++ type takes every state.

OWN-168 With a C++ exception arm, or with no panic point met, the state at the end of the `try` body is joined in as well.

EXAMPLE: The function `give` moves its argument when it panics, and `take` moves it when it returns.

```kairo
fn give(@inout v: Task) panic { if bad() { sink(v); panic Full {} } }   // moved when it panics
fn take(@inout v: Task) panic { if bad() { panic Full {} }; sink(v) }   // moved when it returns

try { give(&t) } catch { /* t is moved-from */ }   // and moved-from after the `try`
try { take(&t) } catch { /* t is whole */ }        // and moved-from after the `try`
try { give(&t) } catch e: Other { /* t is whole: give moves it only on Full */ }
```

#### 3.1.11 Which body is read

OWN-169 The compiler reads the summary from the definition, whichever declaration the call names.

EXAMPLE: A method declared in its class and defined out of line, and a function defined after its caller, are read from their bodies.

OWN-170 A function declared in Kairo with no definition that Kairo can read, such as one implemented in C or C++, is taken at its worst. After the call each of these is moved-from:

a. A receiver that is not const.

b. An `@inout` argument.

c. What a pointer to a type that is not const points at.


OWN-171 Only a value of a MOVE type can be left moved-from. A copyable argument, a `const` receiver or parameter, and a pointer to const are untouched.

OWN-172 OWN-170 does not cover these:

a. A function imported from a C or C++ header (see 3.1.14).

b. A member that the compiler generates.

#### 3.1.12 Recursive calls and closures

OWN-173 A function that calls itself reads nothing from the recursive call, and its own exits still count.

OWN-176 A closure whose body leaves a `|*x|` capture moved-from can run at any time. The captured binding is therefore moved-from after the closure expression is evaluated.

#### 3.1.13 Conditional moves treated as moves on every outcome, and inferred panic sets

OWN-178 In each of these cases the outcome is not known where the result is read. A conditional move (see 3.1.8) is then treated as a move on every outcome:

a. The result of the call is passed on to another call, as in `return pass_on(q.push(&t))`.

b. The result is compared with anything but `null`, as in `q.push(&t) == true`.

c. The result is held by a local that no more holds the outcome (see 3.1.9).

d. The result is held by a local initialized from an expression around the call, as in `var ok = !q.push(&t)`.

e. A `bool` function returns a value that is neither a call nor a condition on a call.

f. A `T?` function returns a nullable value other than a call of a function with the same return type.

g. The result is the scrutinee of a `match`.


OWN-179 A call of a function whose panic set is inferred has no declared types.

OWN-180 A part that the callee moves before its own `panic X` keeps the type `X`, and reaches only the arms that take it.

OWN-181 A part moved on a panic whose type is not known reaches every catch arm (see 3.1.10).

#### 3.1.14 C++ bodies

##### 3.1.14.1 How a C++ body moves an argument

A C++ `T&` or `T*` parameter borrows, but C++ can move out of one with nothing in the signature to show it, as in `T sink = std::move(b)`.

OWN-182 At a call from Kairo to an imported C or C++ function, each of these is therefore checked against the body of the callee:

a. A MOVE argument bound to a `T&`, `T*` or `T*&` to a type that is not const.

b. A MOVE receiver of a method that is not const.

c. An argument in a C `...` position that is a pointer to a type that is not const.


OWN-184 The check asks whether an expression that refers to the object of the argument reaches a `T&&` parameter of a call or constructor call. It looks in the body, and in what the body passes the object to.

OWN-185 The check ignores the flow of control: any path counts, and a move followed by an assignment still counts.

The check judges the whole object.

OWN-186 An expression refers to the object in each of the ways that table 8 lists in 3.1.14.1.

TABLE 8. How a C++ body moves an argument

| Refers to the object | Example |
|---|---|
| the `T&` parameter | `std::move(b)` |
| `*p`, `p->m` or `p[i]` of the `T*` | `std::move(*p)` |
| `*this` or `this->m` | `std::move(*this)` |
| a member of any of those | `std::move(b.name)` moves `b` |
| a local reference or pointer initialized from one | `T& r = b; T s = std::move(r);` |
| a cast of one to a reference | `static_cast<T&&>(b)` |
| a call that takes one by reference and returns a reference | `std::forward<T>(b)`, `b.front()` |


OWN-187 Such an expression moves the object in each of these cases:

a. It is bound to a parameter that, in the instantiated callee, is an rvalue reference to a non-const type.

b. A method qualified `&&` is called on it.


OWN-188 The compiler reads instances and never templates, so `std::forward<T>(x)` moves only when `T` is not a reference.

OWN-189 The compiler follows an expression into a callee, up to 8 calls deep, in each of these cases:

a. The expression is bound to a `U&` or `U*` to a type that is not const.

b. The expression is the object of a method that is not const.


OWN-190 The check skips unevaluated operands (`noexcept(...)`, `sizeof`, `requires`).

OWN-191 A builtin (`std::move`, `memcpy`) moves nothing of its own. A defaulted or deleted member moves nothing out of the parameter in question.

OWN-192 The body of a lambda is read where the lambda is written. A capture by reference is the object, and a capture by copy belongs to the closure. A copied pointer still points at the object.

A virtual call and a call through a pointer run code that the compiler cannot select. Every override, and every function that the pointer can hold, has the parameter types that the call names.

OWN-193 An object that such a call binds by value, or by reference or pointer to const, is not moved. One that it binds to a `T&&` is moved, with no body read.

OWN-194 Such a call is Unknown only in these cases:

a. It binds the object to a `U&` or `U*` to a type that is not const.

b. It calls a virtual method that is not final on the object.


OWN-195 A call through a pointer to member function on the object is Unknown.

OWN-196 A pointer to a type that is not const, that reaches the object and is passed as a C `...` argument, makes the answer Unknown. The callee can read it back as any pointer type.

OWN-197 For a function of the own library of the toolchain with no visible body, the answer of OWN-196 is Assumed (see 3.1.14.3).

OWN-198 A pointer to const is not followed.

##### 3.1.14.2 The answer and why it is Unknown

OWN-199 The answer of the check is one of these, from the strongest to the weakest:

a. Moves.

b. Unknown.

c. Assumed.

d. None.


OWN-200 The answer is Unknown for each reason that table 9 lists in 3.1.14.2, and the message ends as the table shows. In the table, `g` is the callee that takes the object.

TABLE 9. The answer and why it is Unknown

| Unknown because | The message ends |
|---|---|
| the function has no visible body | `its body is not visible` |
| a callee `g` has no visible body | `it passes it to 'g', whose body is not visible` |
| a virtual method that is not final is called on the object | `it is virtual, so an override may run instead` |
| such a virtual method takes the object by `U&` or `U*` | `it passes it to 'g', a virtual call` |
| a call through a pointer takes the object | `'f' passes it to a call through a pointer` |
| the function passes a pointer in a C `...` argument | ``it passes it to 'g' through a C `...` argument`` |
| the function reads such a pointer | ``it reads a pointer to it from a C `...` argument`` |
| the depth limit | `the inspection stops 8 calls deep, in 'f'` |
| a template body that does not instantiate for these arguments | `its body does not compile for this argument` |
| the same for the body of a callee `g` | `it passes it to 'g', whose body does not compile for this argument` |
| a template call whose instance was not deduced | `the template instance it calls is not known` |


In the table, each `U&`, each `U*` and the pointer in a `...` argument refer to a type that is not const. A call through a pointer to member function on the object has the message of a call through a pointer.

The instance of a template call is not deduced for a dependent argument or a list literal.

OWN-201 The answer Moves marks the argument moved-from, so a later read is `SC052E`, with the note "'h' was moved here, by the call to 'steal'".

OWN-202 A second note, "'steal' moves it here", is at the expression in the header that moves the object. It ends with ", called from 'f'" when the move is in a callee.

##### 3.1.14.3 Assumed calls into the toolchain's library

OWN-203 An Unknown answer is Assumed when every callee that was not read belongs to the library of the toolchain and has no visible body.

EXAMPLE: Out-of-line members of the C++ standard library are such functions: `std::getline` and `basic_istream::seekg`.

OWN-204 A function belongs to that library when its first declaration is in a file under one of these directories:

a. For any function, the directories of the C++ standard library.

b. For a function with C language linkage, the directories of the C library in the sysroot.

c. For a function with C language linkage, the builtin headers of the compiler.


OWN-205 A directory given by `-I` never counts. With no `--sysroot`, the C library directory of the host does not count.

OWN-206 An instance of a standard template with a Kairo type counts, and so does a standard function that calls back into user code.

OWN-207 Only a missing body is Assumed, including that of such a function that takes a pointer in a `...` argument.

OWN-208 Each of these stays Unknown inside the library too:

a. A virtual call.

b. A call through a pointer.

c. The depth limit.

d. A body that does not instantiate.


OWN-209 A standard function whose visible body moves the object, such as `std::swap`, has the answer Moves.

OWN-210 An Assumed call borrows, on an assumption that names the library function.

##### 3.1.14.4 Unknown calls with the default -fstrict-cxx-moves and with -fno-strict-cxx-moves

OWN-211 The flag `-fstrict-cxx-moves` is on by default. It takes an Unknown call at its worst, as OWN-170 does: the argument is moved-from, and a later read is `SC052E`.

OWN-212 A note at the call says that the call is taken to move under `-fstrict-cxx-moves`.

OWN-213 A second note says why the call was not inspected, and that `-fno-strict-cxx-moves` borrows instead.

The second note is at the C++ call that the compiler did not read, or at the declaration of the callee.

OWN-214 With `-fno-strict-cxx-moves` an Unknown call borrows on an unchecked assumption. The flag `--print-unchecked-assumptions` prints one assumption for each call and text.

OWN-215 As every language flag does, this flag applies to the own files of the program (see KS-TLC-0002). The builtin and standard libraries always borrow on an assumption.

OWN-216 A Kairo function can leave storage that it does not own moved-from because of such a call. It then records the storage in its summary, with the C++ call.

OWN-217 The error at a caller then says that the callee "calls a C++ function that could not be inspected". A note at the C++ call names `-fno-strict-cxx-moves`.

##### 3.1.14.5 Functions whose bodies are read

OWN-218 The compiler reads the bodies of the functions declared in a header that an `ffi import` names, including a system header.

A function declared in another header can have no visible body. A call into it is then Unknown or Assumed.

#### 3.1.15 Parameter passing by reference and by value

OWN-219 A by-value parameter of a COPY record that its function never mutates is passed by reference. A call then borrows the value of the caller and does not copy it.

OWN-220 A trivially copyable record is still passed by value.

OWN-221 The rule of OWN-219 does not apply to a MOVE record, because the parameter exists to take ownership.

OWN-222 The rule of OWN-219 holds only for a function that stays in its translation unit. Such a function is `priv`, by itself or through an enclosing scope, or local to another function.

OWN-223 The functions that the rule of OWN-219 excludes include generic functions, virtual methods and overrides, interface members, generators and `async` functions.

OWN-224 An exported function (`pub`, `prot`, `ffi`) uses the written by-value form, because other translation units declare it from its signature alone.

OWN-225 `SC224W` asks for `const` on such a parameter of an exported function, which is how it is passed by reference.

OWN-226 A function runs its body in an allocator scope of its own in each of these cases:

a. The function has the attribute `@allocator`.

b. The function is a method of a class whose objects have an arena.


OWN-227 In such a function, a by-value parameter that owns memory ends with the body, before the scope closes. A `const` parameter and a pack do not.

What the parameter allocated in the scope is therefore freed while the scope is open.

OWN-228 The parameter of a transfer constructor belongs to its owner and does not end there.

#### 3.1.16 Destruction and freeing

OWN-229 The destructor is `fn op finally(self)`. The spelling `fn op delete(self)` is `S090E`, with a fix-it that renames it.

The destructor is the same member that a standalone `finally { }` block uses (see KS-TLC-0007 1.0-w01 3.3.4).

OWN-230 Kairo has no `delete` expression, so destruction and freeing are separate. Table 10 lists their spellings in 3.1.16.

TABLE 10. Destruction and freeing

| Spelling | Meaning |
|---|---|
| the end of a scope | runs `op finally` of every local |
| `x.finally()` | runs `op finally` of the local `x` at once |
| `@create T(args)` | allocates through the allocator in effect and constructs |
| `@destroy p` | runs the destructor of `*p`, then returns the memory |
| `@cxx::new T(args)`, `@cxx::new [T; n]` | C++ allocation, for memory that crosses into C++ |
| `@cxx::delete p`, `@cxx::delete [] p` | frees memory that C++ allocated |


OWN-231 The end of a scope destroys the locals in the reverse order of declaration. It destroys the elements of an array from the last to the first.

OWN-232 An array with a run-time length then releases its storage (see KS-TYP-0003 1.0-w01 3.2).

OWN-233 After `x.finally()`, the end of the scope does not run the destructor again. The name `x` cannot be used until a whole assignment constructs it again (`SC303E`).

OWN-234 A second `x.finally()` is `SC304E`.

OWN-235 A whole assignment inside a `finally { }` block that constructs `x` again is `SC116E`.

OWN-236 A `@destroy` returns the memory to the allocator that gave it.

OWN-237 The result of `@cxx::new` is an `unsafe *T`.

OWN-238 An attribute takes no generic arguments. The forms `@create<T>(args)` and `@destroy<T>(p)` are `SC364E`, with fix-its to `@create T(args)` and `@destroy(p)`.

OWN-239 The `@cxx::` forms do not follow the allocator scope.

Pairing `@create` with `@cxx::delete`, or `@cxx::new` with `@destroy`, is an error of the caller.

KS-FFI-0001 specifies how C++ code allocates a Kairo type.

OWN-240 The construction takes at most one `unsafe` prefix, written directly on it: `@create unsafe T(args)`, `@try_create unsafe T(args)` or `@cxx::new unsafe T(args)`.

OWN-241 The prefix selects the constructor as a direct `unsafe T(args)` does. The object is still built in the allocated block.

### 3.2 Move-only types

#### 3.2.1 MOVE values in a parameter, the library and a closure

OWN-242 A MOVE value is transferred as 3.1.4 specifies, and a NON_TRANSFER value is never transferred.

OWN-243 A `const` parameter of a MOVE type borrows: the argument is not moved and stays usable.

OWN-244 The types `string`, `Vector<T>`, `HashMap<K, V>` and `HashSet<T>` of the builtin library are MOVE.

OWN-245 A closure that captures a MOVE value holds it by move, so the `fn` value that holds the closure cannot be copied.

OWN-246 A copy of the `fn` value of OWN-245 that the checker can detect is `SC182E`, with a `std::move(...)` fix-it. It is one of these:

a. A field store.

b. A call of `push`.

c. A by-value argument.

d. The forms `var g = f` and `g = f`.

e. A by-copy capture of it in another closure.

f. A closure written in place and passed to a parameter that the callee copies.


The compiler checks item f. within one translation unit.

OWN-247 A copy that the checker cannot detect, such as one made out of a field, stops the program at run time.

#### 3.2.2 Instances of generic records

OWN-248 The Unknown facts of a generic record are the answer for the generic only. A concrete instance has facts of its own.

OWN-249 The compiler computes the facts of an instance over the members of the primary or of the selected partial specialization. It substitutes every field, payload and base type.

EXAMPLE: The instance `Opt<i32>` is COPY, and `Opt<Mv>` is MOVE.

OWN-250 A component that does not substitute stays Unknown.

OWN-251 An instance of an imported template keeps the facts of its C++ declaration, except as OWN-12 specifies.

OWN-252 A lifecycle requirement also asks whether the instance kept its declared `@copy`. A `@copy` constructor whose `requires` clause is false at the instance is not part of the instance.

OWN-253 Such an instance meets neither `@copy` nor `@move` (`SC162E`, with a note at the constrained constructor), because that constructor was its one transfer constructor.

OWN-254 The compiler asks each of these declaration rules again of each live instance, when the generic class skipped it on an Unknown fact:

a. The rules of `SC129E`, `SC061E` and `SC056E` (see 3.1.3).

b. The rule for a `@relocatable` record (`SC356E`).

c. The rule for a move-only class with a destructor (`SC358E`).


OWN-255 The error is at the use of the instance, with the label `'X<A>' is instantiated here`. It has the notes of the rule and the instantiation chain (see KS-GEN-0002 1.0-w01 3.3.3).

OWN-256 A failure that the generic already reported is not repeated, and the compiler does not ask the rule of `SC060W` for each instance.

#### 3.2.3 Destructive moves

A moved-from binding cannot be named, so the destructor of a moved-from object of a suitable type can be skipped. A *destructive* type is such a type.

OWN-257 The rule is for locals and by-value parameters (see KS-TLC-0007 1.0-w01 3.3.4).

OWN-258 A by-value parameter of a destructive class that is not `@relocatable` is the object of the caller.

OWN-259 A type is destructive only if all of these hold:

a. It is a Kairo `class` that is MOVE.

b. It has a destructor that is not trivial.

c. It is not polymorphic.

d. It can be destroyed.

e. Each base and by-value field is trivially destroyed or destructive itself.


OWN-260 A class with a field that is neither trivially destroyed nor destructive is therefore not destructive. Such a field has one of these types:

a. A C++ type.

b. A COPY type.

c. A nullable, a tuple or an array of such a type.

d. An enum.

e. A `fn` value.


An imported record, a struct, a union, an enum, a tuple, a `T?`, an array and a `fn` value are not destructive.

OWN-261 A generic class is Unknown, and each instance has its own answer.

The clauses OWN-262 to OWN-265 describe which destructor calls the compiler skips. They are not a guarantee to a program. Whether the destructor of a moved-from Kairo object runs is unspecified. A program that depends on it, in either direction, can change its behavior with the version of the compiler.

OWN-262 The compiler skips the destructor when it proves that the move is a transfer of a destructive type. The transfer is one of these:

a. A whole local, moved by a Kairo move into the same type.

b. A field moved out of a local, under the conditions of OWN-263.

c. A by-value argument at the caller.

d. A constructor slot.

e. A by-value capture.


The target of item a. is a variable, a field of a struct literal, an anonymous initializer, a variant payload or an assignment.

OWN-263 A field moved out of a local skips its destructor when all of these hold:

a. The same fields are moved on every path.

b. The move is in a function that is not a method, a closure or generic.

c. The class of the local is declared in the file and namespace of that function.

d. That class has no `op finally` body, no base and no virtual method.


OWN-264 The compiler does not skip the destructor of each of these:

a. A local of a constructor body, or of an `eval` function.

b. A local of an `async` function or an `async` closure.

c. A local of a type that depends on a generic parameter.

d. The variable of a C-style `for`.

e. A static.

f. Any object, when the move is inside a `finally` body.


OWN-265 In every other case the compiler destroys the moved-from object.

### 3.3 Safe pointers

A `*T` is non-null by construction. An `unsafe *T` is the only pointer that holds `&null`, and `*T?` is `(*T)?`.

OWN-266 The compiler enforces the rules for safe pointers that table 11 lists in 3.3.

TABLE 11. Safe pointers

| Rule | Code |
|---|---|
| `&null` into a `*T`, with a fix-it to `*T?` | `SC259E` |
| `unsafe *T` to `*T` only by `as *T` in an unsafe context | `SC023E` |
| `*T` to `unsafe *T` only by a written form in an unsafe context | `SC023E` |
| an implicit conversion between `*T` and `unsafe *T` | an ordinary conversion error |
| base to derived, `*B as *D`, needs a polymorphic `B` | `SC025E` |


The written forms of the third row are `unsafe &x` and `as unsafe *T`. The conversion of the fourth row is rejected in either direction. The checked form of the last row is `as *D?`.

OWN-267 A derived-to-base conversion is implicit for both kinds of pointer.

KS-TYP-0002 1.0-w01 3.3 specifies the narrowing of a `*T?`. It also specifies that a nullable reached through `->` or a subscript is not narrowed.

OWN-268 Pointer arithmetic (`p + n`, `p - n`, `++`, `--`) is allowed on a safe pointer as on a raw one (see KS-TYP-0001).

### 3.4 Guarantees that the compiler enforces about const, receivers and unsafe

This clause specifies what the compiler enforces about `const`, receivers and `unsafe`.

The language reference gives the rules themselves: binding and pointee `const`, `*const T`, `const self`, and the rejection of `var x: const T`. A safe and an unsafe function with the same parameters are two overloads.

OWN-280 Two functions that differ only in the safety of a pointer parameter, as `f(p: *B)` and `f(p: unsafe *B)` do, are `R052E` at the second one. The rule covers functions that are not generic.

OWN-270 The compiler enforces the guarantees that table 12 lists in 3.4.

TABLE 12. Guarantees that the compiler enforces about `const`, receivers and `unsafe`

| Guarantee | Code |
|---|---|
| no method that is not `const` is called on a const object | `SC063E` |
| only a constructor of its own record assigns a `const` field, once | `SC171E`, `SC172E`, `SC173E` |
| a `const` value is never moved from | `SC182E`, `SC301E` |
| a `const fn` reads only its inputs | `SC200E` |
| a `@pure` function writes no memory and allocates and frees nothing | `SC200E` |
| an unsafe cast happens in an unsafe context | `SC023E` |


The first guarantee also holds for a call through a `*const T`: the candidate is not viable. KS-TLC-0013 1.0-w01 3.1.15 specifies a `const fn` and a `@pure` function.

OWN-271 An assignment to a `const` field that has an initializer at its declaration is `SC172E`. A defaulted constructor that leaves a `const` field without a value is `SC173E`.

The compiler decides const-correctness while it types expressions.

OWN-272 An assignment to a `const` binding and a write through a `*const T` are `SC071E`.

OWN-273 A call of a method that is not `const` on a `const` object is `SC063E`. Its note is "candidate not viable: 'm' is not const; it cannot be called on a const object".

OWN-274 A field, a tuple element or an array element that is read through a `const` object or through a `*const T` is const at any depth.

OWN-275 For a part of OWN-274, these rules apply (see KS-TYP-0001):

a. A write to it is `SC071E`.

b. A call on it of a method that is not `const` is `SC063E`.

c. The expression `&c.v` is a `*const`.


OWN-276 Each of these stays writable:

a. A `mutable var` field.

b. A static.

c. What a pointer that the object holds points to.


In a generic body, the type of a const object can be a dependent instance of an imported class template. Examples are `const v: cxx::std::vector<T>`, and `self.v` under `const self`.

OWN-277 A method call through such an object is `SC063E` when every candidate that the primary template declares has a `self` that is not const.

OWN-278 With any const, static or non-function candidate, such a call is resolved for each instance.
