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
| destructible | no `op finally = delete` on the type, its bases or its by-value fields |

User-provided means neither `= default` nor `= delete`. The facts of an imported record are those of its C++ declaration, with its imported constructors. An imported record that declares both transfers `= default` takes its category from its members, as one that declares none does, so `std::pair<Mv, i32>` is MOVE. An instance of an imported template that holds a value that cannot be copied (as its `value_type`, a field or a base) cannot be copied either, while one that only points at its argument, such as `shared_ptr<Mv>`, stays COPY.

An enum follows the record rule over every payload of every variant, and a plain enum is an integer. The facts of a tuple are those of its elements, folded.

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

| Case | Behaviour |
|---|---|
| a `@move` parameter | the argument moves, whatever its type. The type must be movable (SC051E, with the reason; `std::move` of a NON_TRANSFER value is that error). A const place cannot be the argument (SC301E), a COPY value and a primitive included. |
| a transfer of a MOVE value | it moves when it is passed to a by-value parameter or to a C++ `T&&`, when it initializes a variable, when it is assigned, and when it is returned, unless it is a bare local of exactly the return type. The operands of a user operator are its arguments. |
| a borrow | a C++ `T&` or `const T&` parameter, and a `const` parameter. A C++ `T&` or `T*` whose body moves out of its argument leaves it moved-from ([C++ bodies](#c-bodies)). |
| a const place | a const value is never moved from. A place is const by its type or by its root: a `const` binding or parameter, `const self`, a const field on the path, an element of a const array, an element reached through an `op []` that yields a `*const T`. A transfer of a MOVE value out of a const place, other than into a borrowing slot, is SC182E: the value can be neither moved nor copied. |
| a place reached through a pointer or a reference | a transfer of a MOVE value out of `*e`, a `->` step, a subscript of a pointer or a call that returns a reference is SC182E, with `.copy()` and borrow fix-its. `std::move`, or an imported one-argument `move` or `forward` that takes `T&&`, such as `cxx::std::move`, is the explicit hand-off, and `cxx::std::move(x[i])` leaves the container moved-from. A local, a by-value parameter and their parts move, and so do parts of `self` and of an `@inout` parameter ([What a body leaves behind](#what-a-body-leaves-behind)). |
| a temporary | it is moved without being recorded |
| an imported record with a deleted copy | a transfer of an lvalue of it is SC182E |
| a Kairo record whose copy needs a non-const source | `@copy fn X(self, other: Self)`, or a record that declares no transfer and holds such a record by value. A copy of it from a const place, an assignment from a temporary, and a returned local or by-value parameter are SC302E, with a fix-it that inserts `const` before `other`. A temporary that initializes a variable or a by-value parameter is constructed in place and is accepted, as are a copy from a non-const lvalue and a `const` parameter bound to a temporary. Where the copy is made inside a C++ template, such as `std::vector<X>::push_back`, the backend reports the error at the Kairo use ([Diagnostics.md](Diagnostics.md)). |
| a C++ `T&` to a Kairo record that cannot be copied | `var x = cv[0]` and `cv[0] = cv[1]` are SC182E: the place is never moved from |
| `v[i] = v[j]` of a MOVE element through a user or library `op []` | SC182E. On a fixed array, `arr[0] = arr[1]` moves. |
| `yield` of a const place | the value is copied; SC182E when the type cannot be copied |
| a `for` or `case` binder | with a written type it converts into a new value and is never a borrow, `const` included. Without one, `const` borrows, a plain binder of an element that cannot be copied borrows it read-only, and a plain binder of a COPY element copies. Over a generator a MOVE element is moved in, and a read of the binder after it was passed on is SC052E. |
| `a + b` through an `op +` derived from `op +=` | a left operand that can be copied is copied. One that cannot is moved into the result when it is a non-const local or a by-value parameter that nothing reads again and that the right operand does not name. From any other place it is SC182E, with the `.copy()` fix-it. A temporary `a` is constructed in place. |
| an arm of an `if` expression whose type is MOVE | a local or a by-value parameter that the arm names is moved into the value. An arm that names a field, an element or the target of a pointer is SC182E ("cannot copy a value of type 'M'"); its note says an `if` expression copies the arm into its value. An arm that names a `const` parameter is SC182E as a const place. |
| a binder list, `for (k, v) in m` | each plain binder is a copy of its part, and SC182E when the part cannot be copied. Over a generator value the parts are moved into the binders. |
| `var (x, y) = t` | a transfer of `t` when its type moves and no binder is `*x`, as `var w = t` is: a later read is SC052E. With a `*x` binder the value is read in place, and a plain binder of a part that cannot be copied is SC182E. |
| `case var v` | a copy of what the arm matched. With no written type, a binder whose type cannot be copied borrows what it matched, read-only; with a written type, a copy that cannot be made is SC182E, with a fix-it to `case const v`. A `case .V(var x)` binder of a type that cannot be copied borrows its payload, unless an arm moves it out and the match owns its scrutinee (a temporary, or a non-const local or by-value parameter). The binder then takes the payload by move, the scrutinee is moved-from from that point, and a later read of it is SC052E with a note at the match. Over any other scrutinee that transfer is SC182E. |
| a vector, set or map literal | elements that can be copied are copied in. Elements that cannot are moved in: a temporary is constructed in place, a named variable is moved from, and a `const` binding is SC182E. |
| a tuple or fixed-array literal | an element that cannot be copied is a transfer of the element, as an initializer is |

A generic body's by-value transfer of a `T` out of storage that the body does not own (`*p`, `p->f`, `self.f`) is decided per instance: it moves at an instance whose type cannot be copied and copies at every other. A read of that storage before it is assigned again is judged per instance as well: SC052E at an instance that cannot copy, and a copy out of a const place is SC182E there.

### Pending moves

Two transfers move only if the binding is not read again on any path, the next iteration of a loop included: a value whose category its generic instance decides (`var y = x` with `x` of type `T`), and an expansion `xs...` of a forwarding pack. Otherwise they stay copies. Neither marks the binding moved-from, and a binding whose address is taken anywhere in the body (`&x`, `&x.f`, a pointer capture, a C++ `T&` or `@inout` argument) never takes one. Where a later read keeps such a transfer a copy and the type at an instance cannot be copied, SC052E is reported at the use of the instance, with its instantiation chain.

### Conditional moves

The context of a call decides on which paths a part is marked: only on a path that an outcome in the part's record reaches.

### What is not tracked

Each of these leaves a moved-from value behind with no diagnostic:

In these cases a conditional move ([Conditional moves](#conditional-moves)) is treated as a move on every outcome, because the outcome is not known where the result is read:

- the result of the call is passed on to another call, as in `return pass_on(q.push(&t))`;
- the result is compared with anything but `null`, as in `q.push(&t) == true`;
- the result is held by a local that has stopped holding the outcome ([Stored results](#stored-results)), or by a local initialized from an expression around the call, as in `var ok = !q.push(&t)`;
- a `bool` function returns a value that is neither a call nor a condition on a call;
- a `T?` function returns a nullable value that is not a call of a function with the same `T?` return type;
- the result is the scrutinee of a `match`.

A call of a function whose panic set is inferred names no panic types, so the state it leaves when it panics reaches every catch arm ([The panic path of a call](#the-panic-path-of-a-call)).

### Parameter passing

A by-value parameter of a COPY record that its function never mutates is passed by reference, so a call borrows the value of the caller and does not copy it. A trivially copyable record is still passed by value, and the rule does not apply to a MOVE record, since taking ownership is the point of the parameter. It holds only for a function that stays in its TU: one that is `priv`, by itself or through an enclosing scope, or local to another function. Generic functions, virtual methods and overrides, interface members, generators and `async` functions are among those excluded. An exported function (`pub`, `prot`, `internal`, `ffi`) uses the written by-value form, because other TUs declare it from its signature alone. SC224W still asks for `const` there, which is how such a parameter is passed by reference.

### Destruction and freeing

The destructor is `fn op finally(self)`; `fn op delete(self)` is S090E, with a fix-it that renames it. It is the same member that a standalone `finally { }` block uses ([Lowering.md](Lowering.md#lifecycle)). Kairo has no `delete` expression, so destruction and freeing are separate:

An attribute takes no generic arguments: `@create<T>(args)` and `@destroy<T>(p)` are SC364E, with fix-its to `@create T(args)` and `@destroy(p)`. The `@cxx::` forms are not routed through the allocator. Pairing `@create` with `@cxx::delete`, or `@cxx::new` with `@destroy`, is the caller's error. How C++ code allocates a Kairo type is specified in [Interop.md](Interop.md).

## Move-only types

A MOVE value is transferred as above, and a NON_TRANSFER value is never transferred. A `const` parameter of a MOVE type borrows: the argument is not moved and stays usable. `string`, `Vector<T>`, `HashMap<K, V>` and `HashSet<T>` of the builtin library are MOVE.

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

