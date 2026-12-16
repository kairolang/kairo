# Ownership

How the compiler decides lifecycle categories, moves and copies, and how it checks a use after a move; and which pointer and `const` guarantees it enforces. The language rules are in the language reference (ownership, class lifecycle, parameter modes, pointers, unsafe). Tether, the language's static memory-safety analysis, is not implemented: the checks below are those of Sema, except where the text names the backend.

## Copy and move

### Lifecycle facts

Each record has these facts, each of them Yes, No or Unknown:

| Fact | Yes when |
|---|---|
| copyable | no deleted copy constructor, and no user move constructor without a user copy constructor; every base and by-value field is copyable, unless the copy constructor is user-provided |
| movable | no deleted move constructor, and a user move constructor or copyable; every base and by-value field is movable, unless the move or copy constructor is user-provided |
| trivially destructible | no user-provided, deleted or virtual destructor on the type, its bases or its by-value fields |
| relocatable | a number, `bool`, `char`, a pointer, a plain enum, an `unsafe fn` pointer or a slice; a record marked `@relocatable`; a record with no destructor and no `@copy` or `@move` constructor of its own (a `= default` one counts as none), no virtual function or virtual base, and only relocatable bases and fields; a fixed array or tuple of relocatable types; an enum with payloads, or a `T?` that is not a pointer, when every payload is trivially copyable and trivially destructible; a C++ type whose copy and move constructors and destructor are trivial for calls, or one marked `[[clang::trivial_abi]]`. A `fn` value is not relocatable. |
| trivially copyable | trivially destructible, no user-provided or deleted transfer constructor on the type, its bases or its by-value fields, and no virtual method or base; never for a NON_TRANSFER record |
| destructible | no `op finally = delete` on the type, its bases or its by-value fields; for a C++ type, a public destructor that is not deleted; a `T?`, an array, a tuple or a container is destructible when what it holds is |

User-provided means neither `= default` nor `= delete`. The facts of an imported record are those of its C++ declaration, with its imported constructors. An imported record that declares both transfers `= default` takes its category from its members, as one that declares none does, so `std::pair<Mv, i32>` is MOVE. An instance of an imported template that holds a value that cannot be copied (as its `value_type`, a field or a base) cannot be copied either, while one that only points at its argument, such as `shared_ptr<Mv>`, stays COPY.

An enum follows the record rule over every payload of every variant, and a plain enum is an integer. The facts of a tuple are those of its elements, folded. A C++ template instance that cannot be instantiated, because an argument cannot be named for C++ (a Kairo record whose file has errors), has open lifecycle facts, and so does a record holding one; a check that needs them reports nothing for it.

A value of a type that is not destructible is ill-formed as a field, a local, a global, a by-value parameter, a return type or a temporary (SC001E). A pointer to it, a `const` parameter and an `@inout` parameter are allowed. An instance of a generic whose body holds a `T` by value, or whose `@create` builds a record with a `T` field, is reported at the instance's use when the argument is not destructible.

Folding is a three-valued AND: one definite No decides, and an Unknown only spoils a Yes. A component whose type is dependent is Unknown. A pointer is trivial whatever it points at. Every rule that diagnoses from a fact skips an Unknown one.

### Categories

A record that writes a transfer constructor has the category it declares: `@copy` is COPY, `@move` is MOVE, and a deleted one is NON_TRANSFER. A record that writes neither takes the weakest category its bases and fields allow: a class that holds a move-only field is MOVE, and one that holds a `std::mutex` is NON_TRANSFER. A class declares at most one transfer constructor (SC057E; both may be written when both are `= delete`), so it has exactly one transfer kind. A MOVE class may offer an explicit `.copy()` method, and a COPY class an explicit move-out method, never a second implicit kind.

The accepted shapes of a transfer constructor are:

```text
@copy fn X(self, const other: Self)
@copy fn X(self, other: Self)
@move fn X(self, other: Self)
```

Any other constructor whose first parameter is the class itself, and whose later parameters all have defaults, is SC110E at the declaration. `op =` is derived from the transfer constructor, and writing it is an error (SC055E and SC058E).

Other declaration rules:

- a defaulted transfer over a part that cannot transfer that way is SC129E;
- a category that differs from that of a base, and is not NON_TRANSFER, is SC061E;
- a custom destructor with an implicit copy is SC060W;
- a class whose own destructor does work, and whose polymorphic base has no virtual destructor, is SC056E. A base is polymorphic when it has a virtual method, a virtual base or a polymorphic base, so a `derives virtual` edge counts. A base that is not polymorphic is not checked at its declaration; `@destroy` of a pointer to such a base is SC056E when a class with destructor work in the same TU derives from it.

A `@move` constructor whose body only reads `other`, in a class with a user destructor, is SC377W. It is reported only when the class holds a pointer, since only a copied address is released twice: in a pointer field, directly or inside a by-value part with no destructor of its own (a fixed array, a nullable, a tuple, a trivially destroyed record), or in a base that holds one. A field whose type has a destructor is not counted, and neither is a field whose type depends on a generic parameter.

### What moves

A value moves on a pass when its type is a record of category MOVE. One answer serves overload resolution, which binds such a value as one that may be moved from, and the move check, so the two agree. A category that depends on a generic parameter is not MOVE for this purpose.

The language has no move operator: the type decides that a transfer moves. `std::move(x)` is an ordinary generic function whose parameter is `@move`. Its argument leaves the place moved-from for every `T`, a COPY class and a primitive included; for a COPY class the result is made by its copy constructor.

`__builtin_construct_at<T>(ptr, std::move(x))` is one transfer: `x` reaches the constructor as the moved object itself, with no intermediate temporary.

| Case | Behaviour |
|---|---|
| a `@move` parameter | the argument moves, whatever its type. The type must be movable (SC051E, with the reason; `std::move` of a NON_TRANSFER value is that error). A const place cannot be the argument (SC301E), a COPY value and a primitive included. |
| a transfer of a MOVE value | it moves when it is passed to a by-value parameter or to a C++ `T&&`, when it initializes a variable, when it is assigned, and when it is returned, unless it is a bare local of exactly the return type. The operands of a user operator are its arguments. |
| a borrow | a C++ `T&` or `const T&` parameter, and a `const` parameter. A C++ `T&` or `T*` whose body moves out of its argument leaves it moved-from ([C++ bodies](#c-bodies)). |
| a const place | a const value is never moved from. A place is const by its type or by its root: a `const` binding or parameter, `const self`, a const field on the path, an element of a const array, an element reached through an `op []` that yields a `*const T`. A transfer of a MOVE value out of a const place, other than into a borrowing slot, is SC182E: the value can be neither moved nor copied. An element reached through a C++ `operator[]` that yields `const T&` is a const place too. |
| a place reached through a pointer or a reference | a transfer of a MOVE value out of `*e`, a `->` step, a subscript of a pointer or a call that returns a reference is SC182E, with `.copy()` and borrow fix-its. `std::move`, or an imported one-argument `move` or `forward` that takes `T&&`, such as `cxx::std::move`, is the explicit hand-off, and `cxx::std::move(x[i])` leaves the container moved-from. A const place handed off this way is SC301E when its type cannot be copied; a COPY value is copied. A local, a by-value parameter and their parts move, and so do parts of `self` and of an `@inout` parameter ([What a body leaves behind](#what-a-body-leaves-behind)). |
| a temporary | it is moved without being recorded |
| an imported record with a deleted copy | a transfer of an lvalue of it is SC182E |
| an imported record whose copy constructor is private or protected | a transfer of an lvalue of it is SC182E; a derived Kairo class may still call a protected one |
| a Kairo record whose copy needs a non-const source | `@copy fn X(self, other: Self)`, or a record that declares no transfer and holds such a record by value. A copy of it from a const place, an assignment from a temporary, and a returned local or by-value parameter are SC302E, with a fix-it that inserts `const` before `other`. A temporary that initializes a variable or a by-value parameter is constructed in place and is accepted, as are a copy from a non-const lvalue and a `const` parameter bound to a temporary. Where the copy is made inside a C++ template, such as `std::vector<X>::push_back`, the backend reports the error at the Kairo use ([Diagnostics.md](Diagnostics.md)). A copy a C++ template body makes of a Kairo record that has no copy from a const object is SC182E at the Kairo argument, with the `.copy()` fix-it when the record copies itself. It is found when the program is built. |
| a C++ `T&` to a Kairo record that cannot be copied | `var x = cv[0]` and `cv[0] = cv[1]` are SC182E: the place is never moved from |
| `v[i] = v[j]` of a MOVE element through a user or library `op []` | SC182E. On a fixed array, `arr[0] = arr[1]` moves. |
| `yield` of a const place | the value is copied; SC182E when the type cannot be copied |
| a `for` or `case` binder | with a written type it converts into a new value and is never a borrow, `const` included. Without one, `const` borrows, a plain binder of an element that cannot be copied borrows it read-only, and a plain binder of a COPY element copies. Over a generator a MOVE element is moved in, and a read of the binder after it was passed on is SC052E. |
| `a + b` through an `op +` derived from `op +=` | a left operand that can be copied is copied. One that cannot is moved into the result when it is a non-const local or a by-value parameter that nothing reads again and that the right operand does not name. From any other place it is SC182E, with the `.copy()` fix-it. A temporary `a` is constructed in place. |
| an arm of an `if` expression whose type is MOVE | a local or a by-value parameter that the arm names is moved into the value. An arm that names a field, an element or the target of a pointer is SC182E ("cannot copy a value of type 'M'"); its note says an `if` expression copies the arm into its value. An arm that names a `const` parameter is SC182E as a const place. A value of a NON_TRANSFER type has no move, so a returned local or by-value parameter of it, a return into a `T?`, and an arm naming a local of it are SC051E at the name; a returned `const` parameter or global is SC182E, and temporaries stay legal, since they are built in place. |
| a generic's instance that holds a NON_TRANSFER argument by value: a by-value parameter, the return type, or a local or field initialized from an existing object | SC051E at the instance's use, with a note at the generic; a value built in place is never moved; an instance whose `@move` parameter takes it is left to that argument's error |
| a binder list, `for (k, v) in m` | each plain binder copies its part when the part's type can be copied, and otherwise borrows it read-only; a `const` binder always borrows. Over a generator value the parts are moved into the binders. |
| `var (x, y) = t` | a transfer of `t` when its type moves and no binder is `*x`, as `var w = t` is: a later read is SC052E. With a `*x` binder the value is read in place, and a plain binder of a part that cannot be copied is SC182E. |
| `case var v` | a copy of what the arm matched. With no written type, a binder whose type cannot be copied borrows what it matched, read-only; with a written type, a copy that cannot be made is SC182E, with a fix-it to `case const v`. A `case .V(var x)` binder of a type that cannot be copied borrows its payload, unless an arm moves it out and the match owns its scrutinee (a temporary, or a non-const local or by-value parameter). The binder then takes the payload by move, the scrutinee is moved-from from that point, and a later read of it is SC052E with a note at the match. Over any other scrutinee that transfer is SC182E. |
| a vector, set or map literal | elements that can be copied are copied in. Elements that cannot are moved in: a temporary is constructed in place, a named variable is moved from, and a `const` binding is SC182E. |
| a tuple or fixed-array literal | an element that cannot be copied is a transfer of the element, as an initializer is |

A generic body's by-value transfer of a `T` out of storage that the body does not own (`*p`, `p->f`, `self.f`) is decided per instance: it moves at an instance whose type cannot be copied and copies at every other. A read of that storage before it is assigned again is judged per instance as well: SC052E at an instance that cannot copy, and a copy out of a const place is SC182E there.

### Pending moves

Two transfers move only if the binding is not read again on any path, the next iteration of a loop included: a value whose category its generic instance decides (`var y = x` with `x` of type `T`), and an expansion `xs...` of a forwarding pack. Otherwise they stay copies. Neither marks the binding moved-from, and a binding whose address is taken anywhere in the body (`&x`, `&x.f`, a pointer capture, a C++ `T&` or `@inout` argument) never takes one. Where a later read keeps such a transfer a copy and the type at an instance cannot be copied, SC052E is reported at the use of the instance, with its instantiation chain.

### Use after move

A moved local or parameter, `self` included, or a part of one, is moved-from from that point. A later read that touches it in the same body is SC052E. An assignment to it, or to something that encloses it, clears it, and a `var` declaration starts a new binding. A store into a part of moved-from storage is a use of it; only an assignment of the whole moved part makes it usable again. Where control flow joins, moved on either path means moved. When the type of the moved expression is a record with a public `fn copy(const self) -> Self`, the error carries a note at the end of the moved expression with a fix-it that inserts `.copy()`. The note is given only for a move that the body itself made.

What is tracked is a place: a root binding and a path under it.

| Step | Path | Example |
|---|---|---|
| `.field`, `.0` | the name or ordinal of the field | `p.a.b`, `self.r` |
| `->field` on a pointer, `*p` | the pointee, then the field | `p->r`, `*h.link` |
| `x[i]` on anything but a pointer | ends the path: the place is the container | `v[0]`, `h.items[1].s` |
| `p[i]` on a pointer | not a place | the buffer of a container |
| a method, a static, an operator step, a user `op ->` or `op *` | ends the path: the place is what that step reads | `p.a.len()` reads `p.a` |

A read touches a moved part when it is the part or inside it, or when it holds the part by value: with `self.r` moved, `self.r.n` and `self.touch()` are errors and `self.s` is not. Storage that only points at the part is not touched: with `p->r` moved, `p` can still be copied or passed, and `p = q` forgets the pointee. A store through a pointer, `p->r = R()`, reads the pointer and clears the part.

A move out of an element leaves the container moved-from, because the index is not tracked: after `var c = v[0]`, any use of `v` is an error until `v` is assigned, so a loop that moves `v[i]` is an error on its second pass. When the container is a field, as in `h.items[0]`, its siblings stay readable. A subscript on a pointer is pointer arithmetic over storage that the program manages element by element, so it is not tracked.

The analysis is within one function and does not track the values of conditions, with one exception: the outcome of a call that is itself a condition ([Conditional moves](#conditional-moves)). A loop body is checked with its back edge joined in. A loop with a condition starts its body from the true state of the condition and is left from its false state. A `finally` body is checked at every exit of its block, over the state at that exit. The right operand of `&&` moves on one path only, so after `if a && f(x) { return }`, `x` may be moved.

### What a body leaves behind

Storage that a body does not own is `self` (except in a destructor), an `@inout` or C++ `T&` parameter, what any parameter points at, and a `|*x|` capture of a closure. A part of it that is still moved-from at an exit of the body is part of the function's summary, with the outcome of each exit that leaves it so. An exit is a `return`, the end of the body, and a panic that leaves the body. A part that is assigned again before the exit is not recorded.

| Exit | Outcome |
|---|---|
| `return true` or `return false` in a function that returns `bool` | true or false |
| any other return of a `bool` function | true and false |
| `return null` in a function that returns `T?` | null |
| a return of a value whose type is not nullable, in a function that returns `T?` | non-null |
| any other return of a `T?` function | null and non-null |
| a return of a function of another type, the end of a body, a return in a closure | every return outcome |
| a `panic` statement, or a call that may panic, outside a `try` that catches it | panic |

A returned value that is the outcome of a call is treated as a condition: `return q.push(&v)`, `return !q.push(&v)`, `return c && q.push(&v)`, `return find(&v) != null`, or a local that holds the result of a call ([Stored results](#stored-results)). The body then leaves once per outcome, so the summary of the function carries that of its callee: `fn try_push(@inout v: Task) -> bool { return q.push(&v) }` moves `v` only when it returns `true`. An expression body is that `return`.

A part moved on the way to a panic is also recorded with the type of the panic, when that type is known statically: the payload of a `panic X`, each type of the declared set of a call, and the types in the summary of a callee. An inferred set is solved after the move check, so a call of a function with a bare `panic` brings no types of its own; a type that names a type parameter, and a re-panic of the binding of a bare arm, are not known either. A part moved by a panic whose type is not known counts for every type.

A panic inside a `try` is not an exit: it goes to the catch arms ([The panic path of a call](#the-panic-path-of-a-call)). It leaves the body only past every enclosing `try`, and a `try` with a bare `catch`, or with a typed arm of exactly its type, stops it.

A call applies the summary of its callee. Each part is marked moved-from in the argument it was reached through, in the bound receiver for `self` (`h.take()`, `p->take()`), in the operand of `&x` for an `@inout` or pointer parameter, or in a pointer binding. The mark is an ordinary moved part: a later read by the caller is SC052E, an assignment clears it, and when the argument is itself storage that the caller does not own, the caller records it in turn. An argument that names no place marks nothing.

### Conditional moves

A `where` guard is a condition. Its case's body runs on the guard's true state. Because a failed guard falls through, each later case, `default` included, is also reached on its false state, so a value the guard moved is moved-from there.

The context of a call decides on which paths a part is marked: only on a path that an outcome in the part's record reaches.

| The call is | Marks on the true path | Marks on the false path |
|---|---|---|
| a condition, `f(x)` | every return outcome but false | every return outcome but true |
| `f(x)?`, `f(x) != null`, `null != f(x)` | every return outcome but null | every return outcome but non-null |
| `f(x) == null`, `null == f(x)` | every return outcome but non-null | every return outcome but null |
| a local initialized from the call and tested as one of the above | as for the call | as for the call |

A call returned from a `bool` or `T?` function marks by the function's own outcome. A call anywhere else (passed on, compared other than with `null`, a statement) marks on every return outcome.

A condition is that of an `if`, an `else if`, the value form `if c => a else => b`, a `while` and a C-style `for`. `!` swaps the two paths. `a && b` checks `b` on the true path of `a`, and `a || b` checks `b` on the false path of `a`. A user-defined `!`, `&&`, `||` or `==` is an ordinary call and splits nothing. The path after a call is always one of its returns, so a part that the callee moves only when it panics is not marked there.

```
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

### Stored results

A local of type `bool` or `T?` that is initialized from a call holds the outcome of the call: `var ok = q.push(&t)`, `const ok = ...`, `var r? = q.put(&t)`, declared with that type or with none, in a function or closure body. The call marks its parts on every outcome as usual, so a read before a test is SC052E. A test of the local as a condition (`if ok`, `!ok`, `&&`, `||`, `while ok`, `r == null`, `r != null`, `null == r`, `r?`) or a return of it takes back the marks that the call made and marks each branch by the outcomes that reach it, as a test of the call would. Only parts that were whole before the call take part, and a part counts only while it still carries the mark of that call. The local can be tested again. The local stops holding the outcome, and the parts stay moved-from on every outcome, in these cases:

| When | Example |
|---|---|
| the local is used other than as a test or a return | `show(ok)`, `ok = q.full`, `&ok`, `flip(&ok)`, a capture, a method call on it, a compound assignment |
| a part is moved again from anywhere else | `t = Task(); sink(t)` between the call and the test |
| control flow joins and the local does not hold the outcome of the same call on both sides | `if c { ok = false }` |
| a loop whose back edge reaches the head without it | `while c { ok = q.full }`; a loop that touches neither the local nor the parts keeps it |

### The panic path of a call

A call that may panic also leaves along its panic path. A call may panic when its callee or its `fn` type is marked `panic`; a call through anything else is taken to. The state after its arguments, with the parts that the callee leaves moved-from when it panics, goes to the catch arms of the enclosing `try`s, innermost first, up to one with a bare `catch` or a typed arm of exactly the type of the panic, and past them to the panic exit of the caller when the caller is marked `panic`.

The path carries the type of the panic. A call with a declared set takes it once per type of the set, marked with the parts that type moves. A call with no declared set takes it once per type that its parts name, and once more as a panic of any type, marked only with the parts moved on any type. A `panic X` takes it once, with the type of `X` when that is known statically. The same holds for a user-defined operator marked `panic` and for each iteration of a ranged `for`. A constructor call never takes the panic path on its own. Each block that the panic leaves has its `finally` bodies checked once, before the first `try` outside it takes the state.

A catch arm starts from the join of the state before the `try` and every state that a panic it can catch brought to it. A bare arm takes every state. A typed arm takes those of the type of its filter and those of a type not known statically. Arms match exact types, as panic sets do ([Panic.md](Panic.md#try-and-arms)). A filter that is unresolved, names a type parameter or is a C++ type takes every state. With a C++ exception arm, or when no panic point was met, the state at the end of the `try` body is joined in as well.

```kairo
fn give(@inout v: Task) panic { if bad() { sink(v); panic Full {} } }   // moved when it panics
fn take(@inout v: Task) panic { if bad() { panic Full {} }; sink(v) }   // moved when it returns

try { give(&t) } catch { /* t is moved-from */ }
try { take(&t) } catch { /* t is whole */ }        // and moved-from after the `try`
try { give(&t) } catch e: Other { /* t is whole: give moves it only on Full */ }
```

### Which body is read

The summary is read from the definition, whichever declaration the call names: a method declared in its class and defined out of line, or a function declared before its caller and defined after it, is read from its body. A function declared in Kairo with no definition that Kairo can read (one implemented in C or C++) is taken at its worst: after the call a non-const receiver, an `@inout` argument and what a pointer to non-const points at are moved-from. Only a value of a MOVE type can be left moved-from, so a copyable argument, a `const` receiver or parameter and a pointer to const are untouched. This rule does not cover a function imported from a C or C++ header ([C++ bodies](#c-bodies)), a compiler-generated member, a constructor, and an interface method.

A function that calls itself sees nothing from the recursive call; its own exits still count. Nested reads stop 64 calls deep. Of TUs that import each other, the one checked first does not see the summaries of the others.

A closure whose body leaves a `|*x|` capture moved-from may run at any time, so the captured binding is moved-from once the closure expression is evaluated.

### What is not tracked

Each of these leaves a moved-from value behind with no diagnostic:

- a call that the compiler cannot see into: an interface method, an override that runs in place of the virtual method the call names, a function pointer or a stored closure;
- a field whose type is a generic parameter, moved out of `self` in a generic body;
- a user-defined operator, such as `a + b` bound to an `op +`, that leaves an operand moved-from;
- a constructor that leaves part of its own `self` moved-from;
- of files that import each other, the file checked first;
- a by-copy capture moved inside its closure: the closure's own copy is moved-from after the first call;
- an explicit hand-off of `p[i]` on a pointer, or of a place reached through the result of a call.

In these cases a conditional move ([Conditional moves](#conditional-moves)) is treated as a move on every outcome, because the outcome is not known where the result is read:

- the result of the call is passed on to another call, as in `return pass_on(q.push(&t))`;
- the result is compared with anything but `null`, as in `q.push(&t) == true`;
- the result is held by a local that has stopped holding the outcome ([Stored results](#stored-results)), or by a local initialized from an expression around the call, as in `var ok = !q.push(&t)`;
- a `bool` function returns a value that is neither a call nor a condition on a call;
- a `T?` function returns a nullable value that is not a call of a function with the same `T?` return type;
- the result is the scrutinee of a `match`.

A call of a function whose panic set is inferred names no panic types, so the state it leaves when it panics reaches every catch arm ([The panic path of a call](#the-panic-path-of-a-call)).

### C++ bodies

A C++ `T&` or `T*` parameter borrows, but C++ can move out of one with nothing in the signature to show it, as in `T sink = std::move(b)`. At a call from Kairo to an imported C or C++ function, each MOVE argument bound to a `T&`, `T*` or `T*&` to non-const, and a MOVE receiver of a non-const method, is therefore checked against the body of the callee. A constructor call, an operator, a functor call, a pack parameter and an argument in a C `...` position of the imported function itself are not checked.

The question is whether an expression that refers to the object of the argument reaches a `T&&` parameter of a call or of a constructor call, in the body or in what the body passes it to. The check is not flow sensitive: any path counts, and a move followed by an assignment still counts. The granularity is the whole object.

| Refers to the object | Example |
|---|---|
| the `T&` parameter; `*p`, `p->m` or `p[i]` of the `T*`; `*this` or `this->m` | `std::move(b)`, `std::move(*p)`, `std::move(*this)` |
| a member of any of those | `std::move(b.name)` moves `b` |
| a local reference or pointer initialized from one | `T& r = b; T s = std::move(r);` |
| a cast of one to a reference, or a call that takes one by reference and returns a reference | `static_cast<T&&>(b)`, `std::forward<T>(b)`, `b.front()` |

Such an expression bound to a parameter whose type, in the instantiated callee, is an rvalue reference to non-const moves the object, and so does a call of a method qualified `&&` on it. Instances are read and never templates, so `std::forward<T>(x)` moves only when `T` is not a reference. Bound to a `U&` or `U*` to non-const, or as the object of a non-const method, the expression is followed into that callee, up to 8 calls deep. Unevaluated operands (`noexcept(...)`, `sizeof`, `requires`) are skipped. A builtin (`std::move`, `memcpy`) moves nothing of its own, and a defaulted or deleted member moves nothing out of the parameter in question. The body of a lambda is read where the lambda is written: a capture by reference is the object, a capture by copy is the closure's own, and a copied pointer still points at the object.

A virtual call and a call through a pointer run code that cannot be picked, but every override, and every function the pointer can hold, has the parameter types that the call names. So an object bound there by value, or by reference or pointer to const, is not moved, and one bound to a `T&&` is moved, with no body read. Only a `U&` or `U*` to non-const, or the object of a virtual method that is not final, makes the call Unknown. A call through a pointer to member function on the object is Unknown.

A pointer to non-const that reaches the object and is passed as a C `...` argument makes the answer Unknown, since the callee may read it back as any pointer type. A pointer to const is not followed.

The answer is Moves, None, Unknown or Assumed. Moves wins over Unknown, which wins over Assumed, which wins over None.

| Unknown because | The message ends |
|---|---|
| the function, or a callee it passes the object to, has no visible body | "its body is not visible", "it passes it to 'g', whose body is not visible" |
| a virtual method that is not final is called on the object, or is given it by `U&` or `U*` to non-const | "it is virtual, so an override may run instead", "it passes it to 'g', a virtual call" |
| a call through a pointer is given it by `U&` or `U*` to non-const, or a call through a pointer to member function is made on it | "'f' passes it to a call through a pointer" |
| a pointer to non-const that reaches the object is passed in a C `...` argument | "it passes it to 'g' through a C \`...\` argument", "it reads a pointer to it from a C \`...\` argument" |
| the depth limit | "the inspection stops 8 calls deep, in 'f'" |
| a template body that does not instantiate for these arguments | "its body does not compile for this argument", "it passes it to 'g', whose body does not compile for this argument" |
| a template call whose instance was not deduced (a dependent argument, a list literal) | "the template instance it calls is not known" |

Moves marks the argument moved-from, so a later read is SC052E, with the note "'h' was moved here, by the call to 'steal'" and a note at the expression in the header that moves it ("'steal' moves it here", with ", called from 'f'" when the move is in a callee).

Assumed is Unknown where every callee that was not read is a function of the toolchain's own library with no visible body, such as an out-of-line member of the C++ standard library (`std::getline`, `basic_istream::seekg`). A function belongs to that library when its first declaration lies in a file under one of the toolchain's library directories: the C++ standard library's directories count for any function, and the C library's directories of the sysroot and the compiler's builtin headers count for a function with C language linkage. A directory given by `-I` never counts, and with no `--sysroot` the C library directory of the host does not count. An instance of a standard template with a Kairo type counts, and so does a standard function that calls back into user code. Only a missing body is Assumed, a pointer passed in a `...` argument to such a function included: a virtual call, a call through a pointer, the depth limit and a body that does not instantiate stay Unknown inside the library too, and a standard function whose visible body moves the object, such as `std::swap`, is Moves. An Assumed call borrows, on an assumption that names the library function.

`-fstrict-cxx-moves`, which is on by default, takes an Unknown call at its worst, as a Kairo function with no body is taken: the argument is moved-from, and a later read is SC052E. The note at the call says that the call is taken to move under `-fstrict-cxx-moves`. A second note, at the C++ call that could not be read or at the declaration of the callee, says why it was not inspected and that `-fno-strict-cxx-moves` borrows instead. With `-fno-strict-cxx-moves` an Unknown call borrows on an unchecked assumption, which `--print-unchecked-assumptions` prints, one per call and text. As every language flag does, it applies to the user's own files ([Driver.md](Driver.md)): the builtin and standard libraries always borrow on an assumption.

A Kairo function that leaves storage it does not own moved-from because of such a call records it in its summary, with the C++ call. The error at a caller then says the callee "calls a C++ function that could not be inspected", and a note at the C++ call names `-fno-strict-cxx-moves`.

Bodies are read for the functions declared in a header that an `ffi import` names, system headers included. A function declared in another header may have no visible body, and a call into it is then Unknown or Assumed.

### Parameter passing

A by-value parameter of a COPY record that its function never mutates is passed by reference, so a call borrows the value of the caller and does not copy it. A trivially copyable record is still passed by value, and the rule does not apply to a MOVE record, since taking ownership is the point of the parameter. It holds only for a function that stays in its TU: one that is `priv`, by itself or through an enclosing scope, or local to another function. Generic functions, virtual methods and overrides, interface members, generators and `async` functions are among those excluded. An exported function (`pub`, `prot`, `internal`, `ffi`) uses the written by-value form, because other TUs declare it from its signature alone. SC224W still asks for `const` there, which is how such a parameter is passed by reference.

### Destruction and freeing

The destructor is `fn op finally(self)`; `fn op delete(self)` is S090E, with a fix-it that renames it. It is the same member that a standalone `finally { }` block uses ([Lowering.md](Lowering.md#lifecycle)). Kairo has no `delete` expression, so destruction and freeing are separate:

| Spelling | Meaning |
|---|---|
| the end of a scope | runs `op finally` of every local, in the reverse order of declaration |
| `x.finally()` | runs `op finally` of the local `x` at once. The end of the scope does not run it again, and `x` cannot be used until a whole assignment constructs it again (SC303E). A second `x.finally()` is SC304E. |and `x` cannot be used until a whole assignment constructs it again (SC303E). A second `x.finally()` is SC304E. A whole assignment inside a `finally { }` block that would construct it is SC116E. |
| `@create T(args)` | allocates through the allocator in effect and constructs |
| `@destroy p` | runs the destructor of `*p`, then returns the memory to the allocator that gave it |
| `@cxx::new T(args)`, `@cxx::new [T; n]` | C++ allocation, for memory that crosses into C++; the result is an `unsafe *T` |
| `@cxx::delete p`, `@cxx::delete [] p` | frees memory that C++ allocated |

An attribute takes no generic arguments: `@create<T>(args)` and `@destroy<T>(p)` are SC364E, with fix-its to `@create T(args)` and `@destroy(p)`. The `@cxx::` forms do not follow the allocator scope. Pairing `@create` with `@cxx::delete`, or `@cxx::new` with `@destroy`, is the caller's error. How C++ code allocates a Kairo type is specified in [Interop.md](Interop.md).

## Move-only types

A MOVE value is transferred as above, and a NON_TRANSFER value is never transferred. A `const` parameter of a MOVE type borrows: the argument is not moved and stays usable. `string`, `Vector<T>`, `HashMap<K, V>` and `HashSet<T>` of the builtin library are MOVE.

A closure that captures a MOVE value holds it by move, so the `fn` value that holds the closure cannot be copied. A copy of such a value that the checker can see is SC182E, with a `std::move(...)` fix-it: a field store, a call of `push`, a by-value argument, `var g = f`, `g = f`, a by-copy capture of it in another closure, and a closure written in place and passed to a parameter that the callee copies (this last check is made within one translation unit). A copy it cannot see, such as one made out of a field, stops the program at run time.

### Instances of generic records

The Unknown facts of a generic record are the answer for the generic only. A concrete instance has facts of its own, computed over the members of the primary or of the selected partial specialization, with every field, payload and base type substituted: `Opt<i32>` is COPY and `Opt<Mv>` is MOVE. A component that does not substitute stays Unknown. An instance of an imported template keeps the facts of its C++ declaration, with the exception stated under [Lifecycle facts](#lifecycle-facts).

A lifecycle requirement also asks whether the instance kept its declared `@copy`. A `@copy` constructor whose `requires` clause is false at the instance is not part of the instance, and since it was the one transfer constructor, the instance meets neither `@copy` nor `@move` (SC162E, with a note at the constrained constructor).

The declaration rules that a generic class skipped on an Unknown fact (SC129E, SC061E, SC056E, and the rules for a `@relocatable` record and for a move-only class with a destructor, SC356E and SC358E) are asked again of each live instance and reported at the use of the instance, with the label "'X<A>' is instantiated here", the notes of the rule and the instantiation chain ([Generics.md](Generics.md#instance-diagnostics)). A failure that the generic already reported is not repeated, and SC060W is not asked per instance.

### Destructive moves

A moved-from binding cannot be named, so the destructor of a moved-from object of a suitable type need not run. The rule is for locals and by-value parameters ([Lowering.md](Lowering.md#lifecycle)).

A type is destructive only if it is a Kairo `class` that is MOVE, has a non-trivial destructor, is not polymorphic, can be destroyed, and has only bases and by-value fields that are trivially destroyed or destructive themselves. A class with a field that is neither trivially destroyed nor destructive (a C++ type, a COPY field, a nullable, a tuple or an array of such, an enum, a `fn` value) is therefore not destructive: its moved-from object is destroyed. An imported record, a struct, a union, an enum, a tuple, a `T?`, an array and a `fn` value are not destructive. A generic class is Unknown, and each instance has its own answer.

A move skips the destructor only when it is proven to be a real transfer of a destructive type: a whole local moved by a Kairo move into the same type (a variable, a field of a struct literal, an anonymous initializer or a variant payload, an assignment), a field moved out of a local when the same fields are moved on every path, a by-value argument at the caller, a constructor slot, a by-value capture. A local of a constructor body, of an `eval` function or of `async` code, the variable of a C-style `for` and a static never skip it, and neither does a move inside a `finally` body. In every other case the moved-from object is destroyed, which is always safe: a moved-from source stays safe to destroy.

## Safe pointers

`*T` is non-null by construction, `unsafe *T` is the only pointer that holds `&null`, and `*T?` is `(*T)?`.

| Rule | Code |
|---|---|
| `&null` into a `*T`, with a fix-it to `*T?` | SC259E |
| `unsafe *T` to `*T` only by `as *T` in an unsafe context | SC023E |
| `*T` to `unsafe *T` only by `unsafe &x` or `as unsafe *T` in an unsafe context | SC023E |
| an implicit conversion between `*T` and `unsafe *T`, either way | rejected as an ordinary conversion error |
| base to derived, `*B as *D`: needs a polymorphic `B`; the checked form is `as *D?` | SC025E |

A derived-to-base conversion is implicit for both kinds of pointer. Narrowing of a `*T?`, and the rule that a nullable reached through `->` or a subscript is not narrowed, are in [Nullables.md](Nullables.md#nullness-analysis).

Pointer arithmetic (`p + n`, `p - n`, `++`, `--`) is allowed on a safe pointer as on a raw one ([ExprTyping.md](ExprTyping.md)). Sema accepts every `*T` without proof of the allocation it points into.

## Mechanical guarantees

What the compiler enforces about `const`, receivers and `unsafe`. The rules themselves (binding and pointee `const`, `*const T`, `const self`, the rejection of `var x: const T`; a safe and an unsafe function with the same parameters are one function, R039E, and R041E for methods) are in the language reference (variables, pointers, unsafe).

| Guarantee | Code |
|---|---|
| a method that is not `const` is not called on a `const` object or through a `*const T`: the candidate is not viable | SC063E |
| a `const` field is assigned only by a constructor of its own record, once | SC171E; SC172E when the field has an initializer at its declaration; SC173E when a defaulted constructor would have to initialize it |
| a `const` value is never moved from | SC182E, SC301E |
| a `const fn` reads only its inputs; a `@pure` function writes no memory and allocates and frees nothing ([SemanticChecks.md](SemanticChecks.md#const-fn-and-pure)) | SC200E |
| an unsafe cast happens in an unsafe context | SC023E |

Const-correctness is decided while expressions are typed. Reassigning a `const` binding and writing through a `*const T` are SC071E. Calling a method that is not `const` on a `const` object is SC063E, with the note "candidate not viable: 'm' is not const; it cannot be called on a const object". A field, a tuple element or an array element that is read through a `const` object or through a `*const T` is const at any depth: a write to it is SC071E, a method that is not `const` called on it is SC063E, and `&c.v` is a `*const` ([ExprTyping.md](ExprTyping.md)). A `mutable var` field, a static, and what a pointer that the object holds points to stay writable.

In a generic body, the same call through a const object whose type is a dependent instance of an imported class template (`const v: cxx::std::vector<T>`, or `self.v` under `const self`) is SC063E when every candidate that the primary template declares is a method with a non-const `self`. With any const, static or non-function candidate the call is resolved per instance.
