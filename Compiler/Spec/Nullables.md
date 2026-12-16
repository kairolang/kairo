# Nullable types

How the compiler types `T?`, its operators and the uses of a nullable value. There are three parts: the type; the operators `x?`, `== null`, `===`, `??`, `?.` / `?->` and `unwrap!()`; and a flow analysis that runs during typing and lets a place that the compiler has proven non-null be used as its `T`, with nothing written at the use. The language rules (what each operator means, which uses need a check, how `match` treats null) are in the language reference (nullables). What a C++ host sees of a nullable is specified in [Interop.md](Interop.md).

## The type

The `?` suffix is the only spelling of a nullable type. Any `T` may be wrapped: a pointer, a record, an ADT, another nullable. `T?` holds its `T` by value, so a record cannot contain a nullable of itself: the field is a by-value cycle, SC002E ([SemanticChecks.md](SemanticChecks.md)). The value exists only while the nullable holds one. It is constructed in place and destroyed once, and copy and move of a `T?` follow those of `T`.

### Conversions

`T` converts implicitly to `T?`, and `null` converts to every `T?`. `&null` typed as a `(*T)?` is the null of that type, and `&null` against a plain pointer is the null pointer. An implicit conversion from `T?` to `U?` between inner types that convert, as in `i32?` to `i64?` or `*D?` to `*B?`, tests the source once, keeps its null and converts only the value. A conversion between inner types that are themselves nullable is left to the backend. The explicit `x as U?` is specified in [Casts](#casts).The explicit `x as U?` is specified in [Casts](#casts). In a `: type` body a value whose type only the instance knows converts to a declared `*U?` as a concrete one does.

### Layout

`(*T)?` is one pointer, with the null pointer as null. A nullable of a closed enum uses a spare value of the enum's integer type, when the enum is declared at namespace scope and its variants have the values 0 to N-1: with three variants and `derives u8` it is one byte, and so is a nullable of that nullable. `((*T)?)?` carries a tag, because the one spare pattern of the pointer is taken. A nullable of an `@open` enum carries a tag, and so does `bool?`.

### Nested nullables

`(T?)?` is a distinct type and is never collapsed, including by generic substitution: `V?` with `V` bound to `User?` is `(User?)?`. `T??` does not parse as a type (S055E), since `??` is the operator. A written `(T?)?` is S055W ("nested nullable '(T?)?': legal and distinct from 'T?', but rarely what you want"). A conversion wraps one level: `T` to `(T?)?` is SC028E, `T?` to `(T?)?` makes the outer value present, and `null` is the outer null. `?.` is the one operator that flattens ([Safe access](#safe-access)). The compiler prints the type as `(i32?)?`.

### The pointer suffix

`*T?` is `(*T)?`, a nullable pointer. A pointer to a nullable is written `*(T?)`, and the compiler prints it with the parentheses.

### Declaration shorthands

`var x? = e` declares `x` with the type of `e` made nullable, or with the type of `e` when that is already nullable. It applies to `var`, `const` and `static`, at local and at file scope. In a generic body the rule is applied to the dependent type, so `T` bound to `i32?` gives `(i32?)?`. `var x? = null`, or `= &null`, is SC076E ("nothing to infer the nullable's type from"). `var x?: T` is S058E, with a fix-it that moves the `?` onto the type. The shorthand is refused on a field, since a field never infers its type.

`var *y = e` declares `y` with the type of `e` and states that it is a pointer. The number of stars is the pointer depth, as in `var **z = &y`. It never converts: `e` must already be a pointer. `unsafe` counts only directly before a star.

- A depth mismatch, an `e` that is not a pointer, or an `unsafe` that disagrees with the outermost pointer is SC266E, with a fix-it that rewrites the stars, or removes them when `e` is not a pointer. `y` keeps the type of `e`.
- `var *y = e` with `e` of type `(*T)?` and no `?` is SC266E, with a fix-it that inserts the `?`, unless `e` is a place proven non-null, which is read as its value. `var *y? = e` is the nullable pointer, and wraps once when `e` is a `*T`.
- In a generic body the shorthand is checked against the type as written. When the visible pointer prefix ends in a type parameter, more stars than are visible are accepted and are not checked again.

`var *y: T` and a field `var *f` are S058E. The binder shorthand in destructuring and in `for`, as in `for var *x in xs`, is a different feature: it reshapes the binder to point at the element. A binder takes one star; `for **x in xs` is S058E. The initializer of a C-style `for` is a declaration and takes the declaration shorthand at any depth.

A `var x = e`, `const x = e` or `static x = e` with no annotation and no shorthand is SC226W when `e` is nullable, a pointer, or both. The fix-it inserts `?` after the name for a nullable, and the stars for a pointer, with `unsafe *` for an unsafe pointer. A partial shorthand, as in `var c? = &n`, is not reported. The initializer of a C-style `for` and the locals inside a closure are reported. Captures, destructuring and `for` binders, dependent types, implicit declarations and `eval` declarations are not. Library files are checked as user files are.

## Null tests

The present tests are `x?`, `x != null` and `null != x`. The absent tests are `!x?`, `x == null` and `null == x`. A test is recognized through parentheses and through `!` and `not` at any depth, each of which flips it. The operand must be nullable and the operator the builtin one: a user `op ?` on a record is not a null test, and `p == &null` on an `unsafe *T` is a pointer comparison. A null test asks the outer level only, so on a `(T?)?` it asks the outer nullable.

`x?` is `bool` on a nullable, a generic `T?` included. On a non-nullable it is SC066E, with a note at the declaration; a value of a type parameter `T` is never nullable.

### Comparison with null

`x == null` and `x != null` on a nullable are `bool`, and the literal takes the type of the nullable. On a non-nullable the comparison is SC260E ("comparing it with 'null' is meaningless"), with a note. On a raw pointer it is SC261E, with a fix-it from `null` to `&null`; `raw == &null` is a pointer comparison. `a == b` on two nullables whose payload is a record with a Kairo `op ==` is SC063E. `==` and `!=` between a `T?` and a `U?` of different types whose values compare (`*D?` and `*B?`, `*B?` and `*const B?`, `i32?` and `i64?`) test null-ness first: two nulls are equal and a null never equals a value. Two values compare as the type one converts to; where an operand's type depends on a generic parameter, the two values are compared per instance. An `op ==` of a record that takes a `T?` is never consulted for `rec == null`.

A safe pointer `*T` never holds `&null`, so `p == &null` and `p != &null` have a fixed answer. Either one, with the `&null` on either side, is SC403W, with a note at the declaration of the pointer and a fix-it that makes it `*T?`. A `*T?`, an `unsafe *T`, an operand whose type depends on a generic parameter and code in the standard and builtin libraries are not reported. `-Wno-nonnull-compare` or `-A SC403` turns it off.

A safe pointer `*T` has no default value, because null is not one: a local of that type holds nothing until it is assigned ([Locals with no default](SemanticChecks.md#locals-with-no-default)), and a field of that type needs an initializer or a constructor that sets it ([Fields with no default](SemanticChecks.md#fields-with-no-default)). A `*T?` and an `unsafe *T` default to null.

### Identity

`a === b` requires at least one nullable operand (SC034E) and is not overloadable. It holds when every nullable operand holds a value and the values are equal by the `==` of the unwrapped types: it is equivalent to `(a? && b?) && a == b`, where a side that is not nullable contributes no test. Each operand is evaluated once, left to right.

- When a nullable operand holds a pointer, the comparison is of the pointees, one level, as in `*a == *b`, and both sides must be pointers: `(*i32)? === i32?` and `p === 3` are SC033E. Record sides with no `==` are SC066E.
- A nullable raw pointer needs `unsafe` (SC263E), since `===` dereferences.
- `x === null` and `null === x` are SC264E "never true", with a fix-it to `!x?` when `x` is a name or a field path.
- A literal side is typed against the `T` of the other side, as in `u8? === 7`.
- A true `===` narrows each nullable operand that is a place. The false branch learns nothing.
- In a generic body, `===` on a `T?` uses the `op ==` that the bounds of `T` declare, and is R051E or R025E without one. A bounded `T` is never treated as a pointer, so only a written `(*T)?` compares pointees.

### Coalesce

`x ?? y` is equivalent to `if x? => x else => y`, with `x` evaluated once. Its type is the join of `T` and the type of `y`, asked as written first, so `(i32?)? ?? i32?` is `i32?`. `y` is typed against the `T` of `x`, so a literal fallback takes it: `u8? ?? 7` is `u8`. `y` is typed in the state after `x`, with nothing assumed about `x`. In a generic body, `t ?? d` with `t` of type `T?` is `T`, or `T?` when `d` is a `T?`; other shapes are deferred, and the backend joins the two sides per instance. A non-nullable left side is SC065W, and the expression is then its left side. Operand types with no join are SC033E.

A `??` whose result is only read where it is borrows its operands when the payload cannot be copied and the left operand is one of:

- a name;
- a field path;
- a `?.` chain of fields off a name whose last field is the payload or a nullable of it.

The places where a result is only read are the receiver of a `const self` method, an argument to a `const` parameter, the base of a field read, and a `string` hole of an f-string. Neither operand moves, and the result is the operand chosen, read where it is. For a `?.` chain every test of the chain is made first; when one fails the result is the right operand. A right operand that is a temporary lives to the end of the full-expression. Any other use takes the value: a local or by-value parameter read for the last time moves, and any other place is SC182E. A `?.` chain of a move-only field that is bound, passed by value or passed on its own is SC182E too.

A move-only `T?` passed to a `const` parameter is borrowed, not copied.

### Safe access

`x?.m` is `M?` for a member of type `M`, and stays `M?` when `M` is already nullable: this is the one flattening. A call `x?.f()` is `R?`, or `R` when `R` is nullable, and `void` for a method that returns `void` or is `-> !`. `?->` is the same over a nullable pointer. `?.` or `?->` on a non-nullable is SC260E, with a note at the declaration and a fix-it that removes the `?`. The result is an rvalue: `f?.v = 3` is SC071E.

The value of `x?.m` is the field taken out of `x` as an `if` arm takes a field: a field whose type cannot be copied is SC182E, and `x?.m.copy()` copies it.

Steps after a `?.`, up to the next one, act on the value, so `f?.inner.w` is the type of `w` made nullable. A call ends the chain: `f?.me().v` reads `.v` on a `Foo?` and is R025E. `a?.b?.c` tests each nullable prefix from left to right and is null at the first one that is null: it is equivalent to `if a? && a.b? => a.b.c else => null`. A base is evaluated once. The arguments of a call are evaluated only when every prefix before a `?.` holds a value, and they are typed with each such prefix that is a place known non-null: `x?.f(x.v)` reads `x.v` as a value. A prefix that is not a place (a call's result) proves nothing. After the call the prefixes are as they were before it.

### Unwrap

`unwrap!(x)` has type `T`, with constness kept; a dependent `T?` gives `T`. The name `unwrap` is reserved before `!`, as `label` and `jump` are, and a malformed `unwrap!` is S060E. A non-nullable operand is SC260E, with fix-its that remove `unwrap!(` and `)`. It is an lvalue when its operand is a place that is itself an lvalue, and an operand that is not a place is evaluated once. It needs no proof of `x`, and after it a place `x` is NonNull.

On null the program terminates: it writes "unwrap!(x) on null at `<file>`:`<line>`:`<col>`" to standard error and aborts. This is not a panic: no `try` catches it, and it is in no panic set ([Panic.md](Panic.md)).

## Nullness analysis

The analysis runs during typing, because the type of a use depends on it: `if a != null { r += a }` types `a` as `i32` only through narrowing. It is sound and incomplete: when it cannot tell, the answer is Maybe. No mode inserts a run-time guard: a value read of a place that is Maybe or Null is a compile error in every mode.

A nullable of a type parameter or of an associated type, `T?` or `J::Item?`, narrows as a concrete one does. Two types are one in every instance when they are spelled alike, or when they are known only by their bounds and a `requires __builtin_is_same` of the declaration equates them. A `T?` handed to such a `T` is a read of its value, which is decidable before instantiation, so an unproven one is SC265E in the generic body.

### Places and states

A place is a local, a parameter or a global, with a path of fields read with `.`, as in `o.cache.v`. Its state is NonNull, Null or Maybe, and a place with no recorded state is Maybe. Where control flow joins, the weaker state wins: NonNull joined with Null is Maybe. Unreachable code takes no part in a join, and a read there is allowed. Assigning a place drops what is known of every path under it. A `->` step and a subscript are not places: a value read through one is SC265E, with the advice to copy it to a local.

### Definitions and conditions

A definition or an assignment sets the state of the place from its right side. A value of non-nullable type converted to `T?`, and `&e`, give NonNull. `null` gives Null. Another place gives the state of that place. Anything else gives Maybe: a call that returns `T?`, an untracked field, `??` with a nullable right side. A nullable parameter starts Maybe, and a `var x: T?` with no initializer starts Null.

A condition has a true set and a false set. `x?` gives NonNull and Null. `!c` swaps the sets. In `a && b`, `b` is typed under the true set of `a`; the true set of the whole is both true sets, and its false set is the join of the false set of `a` with the case where `a` is true and `b` is false. `a || b` is the dual. An `if` and an `if` expression start their arms from these sets. The code after a `return`, `break`, `continue`, `panic` or a call of a `-> !` function is unreachable, so after `if !x? { return }` the join leaves `x` NonNull.

### Weakening

A write whose value the analysis cannot see makes a place Maybe, and the cause is kept for the note of a later diagnostic:

- An `@inout` argument, whether marked, unmarked or passed through a `fn` pointer, weakens the place and every path under it.
- A call of a non-const method, or of a user operator that is a method with a mutable `self`, weakens every path strictly under its receiver. The receiver itself stays NonNull. A free user operator weakens nothing under its operands.
- Taking `&x` weakens nothing by itself. Until a consumer accounts for the pointer (the `@inout` marker, a `*const` parameter) it has escaped, and every later call, and every write that the analysis cannot place (`*p = v`, `p->f = v`, `++*p`, a mutable `(*p).m()`), weakens `x`.

A `const` pointer, a call with `const self` and a pass by value weaken nothing. A move does not change the state; a later use is reported as a use after a move (SC052E).

### Loops

The body of a loop is typed once, so what holds at the head must hold on every back edge: the end of the body, each `continue`, and then the update of a `for`. A place that is NonNull at the head stays NonNull in the body only if every path to a back edge either leaves it alone or gives it a value known to be non-null. A place that is Null at the head stays Null only if every path leaves it alone. Known to be non-null means one of: a literal, `&e`, a constructor, a call of a function declared `-> T` for every candidate, a place declared `T`, a builtin operator on scalars, a cast to `T`, `unwrap!`, a null test, `??` with a non-null fallback, an `if` expression of those, or a local declared in the loop body, read in that same loop, that holds such a value on every path to the read. Globals and escaped places are Maybe at every head.

The condition is typed at the head, so `while x?` proves `x` at the top of the body whatever the body does. After a `while`, the state is its false set joined with each `break`. After a ranged `for`, it is the head joined with each `break`, and after a C-style `for` with a condition, the false set of the condition joined with each `break`. After a `loop`, it is the breaks. A labeled `break` joins into the loop it names. A `catch` arm starts from the state before the `try`, less what the body may change; every global is dropped there, and every escaped place is weakened.

### Match

A match on a `T?` answers null first. When the first arm is a lone, unguarded `case null`, that arm starts Null, every later arm starts NonNull, `default` included, and a binding pattern binds the unwrapped `T`. The match is then equivalent to a null test, with the first arm's body on null and a match on the value otherwise.

Any other match on a `T?` is SC254E "a match on 'T?' must answer null first", at the scrutinee. An empty match is exempt. The error carries a fix-it that inserts `case null { }` when no arm mentions `null` and the match is a statement, a note for the expression form, where a fix-it cannot invent the value, and a note at a `case null` that is late, guarded or part of an alternation. A match that is SC254E has its arms typed as if the scrutinee held a value, so they report nothing more. That proves nothing: after the match the place of the scrutinee has the state it had before. A `case null` after a valid first arm is its own error, unless `T` is itself nullable.

The true set of a guard refines its arm. After a match, the state is the join of the end states of the arms, diverging arms excluded.

A match whose scrutinee is a `T?` place that is proven non-null where it is written matches the value: the scrutinee is a narrowed read, and no `case null` is needed. A lone, unguarded first `case null` is still accepted there; its body is unreachable and adds nothing to the join after the match. This paragraph does not apply when the scrutinee is not a proven place, when `T` is itself nullable (a `case null` may then be the null of `T`), or when an arm other than the first names `null`.

### Aliases and closures

A carrier is a local that holds a pointer, or a closure that captures by non-const pointer. It carries the places that a write through it, or a call of it, may change. `var p = &x` carries `x`. A closure carries what it captures by a named non-const pointer (`|*x|`), every outer local that its body names under `|*|`, and what each carrier that it captures by copy carries. A copy, `var q = p`, carries the same.

Escape is lazy, as for a fresh `&x`: a use of a carrier escapes it unless a consumer accounts for the use. The uses accounted for are `*p`, `p->`, a call of it (which weakens what it carries), a copy into a local, a `*const` parameter and the `@inout` marker. Any other use leaves it escaped, and from then on every call weakens what it carries. A null test of a carrier (`p?`, `p == null`) is one of the uses accounted for. A write through something that is no place weakens what its pointer carries when that pointer is a carrier, and every escaped place otherwise.

A closure body starts with each by-copy capture in the state it had where the closure was made, less what the body assigns to it other than a value known to be non-null, since the copy persists between calls. Inside a `|*x|` closure, `x` has the type `*T` and is no place. `*x` is the place of the variable: it starts Maybe and is treated as a global, since anything that holds a pointer to it may write it during a call. `self` is excluded under `|*|`. A pointer that may outlive one iteration of a loop is lost at the head.

### Globals

A global or a static is Maybe at function entry, and Maybe again after any call. A check narrows it until the next call.

### Narrowed reads

A read is narrowed by its consumer, and the name itself only records the state its place had at that point. A consumer that is typed after a later assignment, as in `f(x, x = null)`, therefore still reads the state where the name was written. A consumer that needs the value asks for it, and on NonNull the use is typed `T`. The consumers are:

- every binary operator but `==`, `!=`, `??`, `===` and `in`; `==` and `!=` when the other side is not nullable, where a proven place is read as its value and an unproven one is compared as a nullable, with no error, and when the other side has no type until instantiation, where a proven place is read as its value; every unary operator but `&` and postfix `?`; both sides of a compound assignment;
- `.` and `->`, on the base or on the path so far, and the base of a subscript;
- a conversion where a `T` is wanted and a `T?` is given (an initializer, a `return`, an argument through a `fn` pointer), also in a generic body, and the initializer of a pointer shorthand `var *y = e`;
- call arguments, only when no candidate takes the arguments as written and one does with the nullable places read, so a `T?` overload wins and a `T?` parameter never asks. The same holds for the `op []` and `op []=` of a type and for an infix user operator other than `==`, `!=`, `===` and `??`;
- each bound of a range (`a..b`, `a..=b`, an open range, a `for` header, a slice), where an unproven bound is SC085E;
- the index of a builtin index on a fixed array or a pointer, where an unproven index is SC103E;
- a condition, as in `if b` on a `bool?`, and a call through a nullable `fn` pointer;
- a hole of an f-string and an arm of an `if` expression, where a proven place narrows and an unproven one keeps its `T?` and its ordinary error;
- a cast toward a non-nullable target ([Casts](#casts));
- the scrutinee of a match ([Match](#match)).

Uses that need no value never ask: assigning the whole nullable, passing it to a `T?` parameter, `x?`, `== null`, `??`, `?.`, `===` and `unwrap!()`. So `var y = x` stays a `T?`. A member access on a nullable that is no place, as in `mk().v`, is R025E. A narrowed read is the value in place, so a write through a narrowed record writes the value that the nullable holds.

### Casts

`x as T?` from a `T` is the implicit wrap ([ExprTyping.md](ExprTyping.md#casts)).

`x as U?` with `x` of type `T?` keeps null: it is equivalent to `if x? => x as U? else => null`. This applies when the nullable has no conversion of its own to `U?` (no implicit one, and no `op as` that an `extend T?` declares) and neither side is dependent. The cast is then judged as `T as U?`, so every conversion of the value applies: a numeric conversion, the `op as` of the value, a converting constructor of `U`, a closed enum, and the checked downcast `p as *D?` from a `(*B)?`. With a generic pointee the checked downcast is checked per instance by the backend. A conversion that `T as U?` lacks is SC027E, which names the `T?` as written. The operand needs no proof. A dependent source, `T?` or `Wrap<T>?` in a generic body, is SC027E.

Toward a non-nullable target, `x as i64`, `p as usize` and `x as T` read the value of a proven place. For an unproven place, `T?` to `T` is SC029E and `T?` to anything else is SC027E. When the `op as` of the value yields the target, the SC027E reads "'T' converts, but this 'T?' may be null", and its note names the null test, `??` and `as U?`. Into a slot of exactly the target type, the cast of a narrowed read is redundant (SC031W). Elsewhere it is what makes the value a `T`, since `var a = x` keeps the `T?`.

### Access diagnostics

A value read of a Maybe place is SC265E "'x' may be null here; check it with 'if x?' first". A value read of a Null place is SC265E "'x' is always null here". One note names the cause: the definition or assignment that made the place Maybe or Null, the failed test on this path, a call that may change a global or a place that a closure reaches, a loop that may change it, an `@inout` argument, a call with a mutable `self`, a `try` body, a write through a pointer, a call that runs a closure holding a pointer, an escaping pointer, a nullable parameter, a global, a captured variable, or otherwise "declared nullable here".

In `if a? && a > 0 || a < 0`, the `a < 0` is typed under the false set of `a? && a > 0`, where `a` is Maybe. In `t && y || z`, where `t` is a present test of a place and `y` is not a test of it, the access errors in `z` are examined together. If every one of them reads that place, the first carries two fix-its, which insert `(` before `y` and `)` after `z` and give `a? && (a > 0 || a < 0)`, and its note names `unwrap!`. Otherwise the errors are reported plainly.

## Diagnostics

| Code | Meaning |
|---|---|
| S055W | a written nested nullable, `(T?)?` |
| S058E | `var x?: T`, `var *y: T`, a shorthand on a field |
| S060E | a malformed `unwrap!` |
| SC028E | `T` to `(T?)?` |
| S055E | `T??` written as a type |
| SC033E | `??` operands with no join; `===` sides that do not unify |
| SC034E | `===` with no nullable operand |
| SC065W | `??` on a non-nullable left side |
| SC066E | postfix `?` on a non-nullable |
| SC076E | `var x? = null` |
| SC226W | a declaration that hides a nullable or a pointer behind an inferred type |
| SC254E | a match on a nullable that does not answer null first |
| SC260E | `== null`, `?.` / `?->` or `unwrap!` on a non-nullable |
| SC261E | a raw pointer used as a nullable |
| SC263E | `===` on nullable raw pointers outside `unsafe` |
| SC264E | `=== null` |
| SC265E | a value read of a Maybe or Null place |
| SC266E | a pointer shorthand that does not match its initializer |
