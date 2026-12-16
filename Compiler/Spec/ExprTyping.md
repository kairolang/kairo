# Expression typing

Expression typing gives every expression in a TU its type and value category, resolves every call and user operator to one declaration, and checks every implicit conversion. Its place in the order of phases is in [Pipeline.md](Pipeline.md#compilation-phases), and the invariants it keeps are in [Pipeline.md](Pipeline.md#invariants).

Overload resolution, inference and checking are one system: choosing an overload needs the types of the arguments, typing the call needs the overload, and a type mismatch is what remains when no conversion exists.

## Expression typing

### Terminal states

Every expression ends in one of these states:

| State | Meaning |
|---|---|
| typed | it has a type |
| reported | an error was reported for it, and nothing further is checked on it |
| unknown | its type cannot be named yet: it is dependent, foreign, or left to a later step. Checks on it are skipped. |
| type-denoting or module-denoting | it names a type or a module; only a callee or the head of an initializer may be one |
| callable | it names a function or an overload set; it is legal only as a callee ([Chains](#chains)) |

A use of a declaration whose type failed to infer is reported, not unknown: the declaration, its written type, or the initializer or expression body it is inferred from is reported. The binders of a reported value are reported unless they write a type.

A closure with no written return type is reported when its expression body, or a value one of its `return` statements returns, is reported; it is not inferred `void`.

An expression that ends in none of these states is a compiler defect: I011W is reported at it, and then the internal error I003E.

Where a value is required (an initializer, an argument, an operand, the operand of a cast, a converted, returned or expression-body value), an expression that denotes a type is SC094E "'P' is a type, not a value", with a `()` fix-it on the name of a record, and one that denotes a module or namespace is SC094E "'m' is a module, not a value". `typeof x` in such a place is SC271E. `cxx` alone is R053E.

An expression is unknown only when its type cannot be named. A dependent type that can be named is a type: in a generic body `Cell<T>{ x: v, n: 0 }` has the type `Cell<T>`. Its fields are looked up on the declaration of `Cell`, each value is typed against the field read through the arguments of the head, and convertibility is left to the instance when either side is dependent. The call form is treated in the same way: `Box<T>(p)` in a generic body has the type `Box<T>`, and its constructor is chosen as [Deferred constructor calls](#deferred-constructor-calls) describes. Unknown is reserved for a head with no record behind it, such as `T::Inner` on an unbounded `T`.

An expected type flows into an expression only where the expression uses it: a literal, `null`, an aggregate, named or anonymous initializer, and a closure.

### Literals

The language rules for literal inference are in the language reference (primitives, "Literal inference").

- A function named where a value of its result type is expected, and callable with no arguments, is an error that suggests the call.
- A literal is untyped until it is assigned. The expected type is tried first, and the fit is checked at the literal. With none, an integer is `i32`, then `i64`, then `i128`, and is then too large without a suffix. A leading `-` is part of the fit. At a float type the fit is the rounded value being finite, so `70000` at `f16` is SC075E and `65519` rounds to `65504` and fits; `f256` and `f512` are not checked, and the `f8` formats saturate or go to infinity instead. A literal is rounded once, from its digits, to the type it is used at. One that rounds to zero is SC001W with the rounded value and a fix-it; the integer literal that is not exact at its float type is not reported.
- A suffixed literal is typed from its suffix: `iN` and `uN`, `usize` and `isize`, `fN` and `bf16`. A float suffix on an integer body, as in `5f32`, makes that float. Any other suffix is SC074E.
- Against a parameter, an untyped literal ranks Exact for any type it fits: it takes the type and is not converted. Non-negative builtin integer arithmetic over untyped literals, as in `ArenaAllocator(256 * 1024)`, ranks as one literal of the folded value.
- At a dependent parameter of a Kairo function, an untyped literal deduces nothing when another argument deduces that parameter: it takes the deduced type, whichever side of that argument it is on. An imported template deduces from the literal as C++ does.
- A byte string literal has the type `[const u8;]` whatever is expected, and no C string parameter takes it. In an eval context it is SC116E.

A range literal `a..b` whose bounds are integer literals takes its element type from the expected type: `v.drain(0..2)` is a `Range<usize>` because the parameter is one. `a..` and `..b` are accepted where a `RangeFrom` or a `RangeTo` is expected. A bound that has a type of its own decides the type of the range.

### List literals

A `[...]` literal takes its type from its target, as a scalar literal does: `[T; N]`, where the count must match, a slice `[T;]`, or a vector `[T]`. With no container target it is a `[T; N]` over the join of its elements. An empty literal with no target is an error, as `null` is.

In argument position a list literal is ranked by its shape and typed after the overload is selected. Against `[T; N]` with a matching count it ranks as its worst element does. Against a slice and against a vector it is Converted, and the two are unordered, so those two overloads alone are ambiguous. Against a dependent parameter the elements are joined, and the literal is an array, a slice or a vector by the shape of the parameter.

In a call that only the instance resolves (beside a forwarded pack), a list, set or map literal is typed with the parameter at its place when every candidate has one parameter there and the literal is viable against it, as a range literal is. Otherwise it is typed with nothing expected.

A slice-typed literal that is returned or yielded, used as an expression body, as the right side of `=`, as a field default or a parameter default, or as the value of a slice-typed field in an initializer is a lifetime error (SC082E): those positions have no scope that the backing array could live in.

A pointer that an `@implicit op as` yields from a temporary that has a destructor dangles once the statement ends. Storing it is an error (SC001E): as a `var` initializer, in an assignment or a field store, in a `return`, in the initializer or default of a field, or as an expression body. An argument may still take it, because the temporary lives to the end of the call. A note points at the `op as` and suggests binding the operand first. At a typed `var`, a `return` or an assignment that starts its line, a fix-it inserts `var tmp = <operand>` before the statement and replaces the operand with `tmp`, choosing a name that the function does not already use.

A set literal and a map literal in argument position are deferred in the same way. A set literal takes a set parameter, and `{}` also a map parameter; a map literal takes a map parameter. Each element, key and value is ranked against the parameter's element, key and value type, and the literal ranks as its worst element does, so overloads that differ only in an integer key or element width are ambiguous for it. Against a dependent parameter the elements, the keys and the values are each joined.

`[T;]` to `[T]` is not implicit, because it allocates. `s as [T]` on a `[T;]` or a `[const T;]` is the slice's own `op as`, which makes a new vector that holds a copy of each element; its `requires T impl Copyable` is checked at the cast (SC153E). A cast to a vector of other elements is SC027E. An array `[T; N]` has no conversion to a vector: `a as [T]` is SC027E; the owning copy is `a.to_vec()`.

`[T; N]` is a C array. It is not copied (an array is initialized only from a list literal), not assigned, not passed by value (write `const` or `@inout`, or take a slice) and not returned (return a `[T]`, or fill an `@inout` parameter). It may be a local, a field, a literal, a `const` or `@inout` parameter, and what a slice views. Its members are those of its slice view ([MemberLookup.md](MemberLookup.md#fixed-array-members)).

### Dotted variants and variant construction

`.V` and `.V { .. }` take their enum from the expected type, as a `.V` pattern takes it from the scrutinee; a reference, constness and a nullable are looked through. With no expected type, with one that is not an enum, or with an enum that has no variant `V`, the form is SC123E. Against a bare generic parameter it is unknown, with no diagnostic of its own; as an operand of an operator on a checked parameter that has no bound at all it is R051E, the error `t == u` gets, and a `: type` parameter leaves it to the instance. In argument position `.V` is deferred as a literal is: it is Exact against a parameter whose enum has that variant and matches nothing otherwise. A dependent parameter deduces nothing from it, so `f(.A)` against `fn <T> f(x: T)` has no viable candidate.

A variant construction is checked field by field: every field of the payload must be given exactly once. A variant of an ADT with no payload that is named as a value, as in `Opt::None`, is a construction too.

### Calls

| Callee | Meaning |
|---|---|
| a name | a function, an overload set, a type (a constructor call) or a `fn` value |
| a chain | a method or a set with the receiver of the chain, a type (a constructor call) or a `fn` value |
| anything else | must be a `fn` value |

A type with no constructor, called with no arguments, is default-constructed. Arguments are typed before resolution, except the deferred ones (untyped literals, list, set and map literals, `.V`), which are ranked by shape and typed afterwards. The type of the call is the declared return type; `-> !` never returns; the return type of an expression-bodied function with no annotation is inferred on demand.

The callee of an allocation attribute ([NameResolution.md](NameResolution.md#allocation-attributes)) is an overload set of the library function, chosen by the type of the operand. Its diagnostics name the attribute as written, such as `@alloc`.

An unqualified call gets argument-dependent lookup over its arguments ([MemberLookup.md](MemberLookup.md#argument-dependent-lookup)), unless ordinary lookup found a method.

Constructing an abstract class, one with a pure virtual method that it and its bases leave without an override, is SC249E at the construction, with the note SC249N at the method. A pointer to one is allowed.

The default parameters of a closure belong to the binding and not to its `fn` type. A call through a local that is initialized with a closure literal takes the defaults of the literal for the trailing arguments it omits; a `fn` value carries none. Only literal defaults are taken. The defaults apply only while the variable cannot hold another function: it is `const`, or nothing in its function assigns it, takes its address or captures it by pointer. A global that is not `const` never qualifies. Otherwise the short call is SC099E.

### Chains

| A step that binds | Has the type |
|---|---|
| a field, a variable, a parameter | the declared type, read through the receiver; it is an lvalue, except a field of a temporary |
| a variant | the enum |
| a method or an overload set | none: it is legal only as a callee |
| a nested type or an alias | it denotes the type |
| `.0` | the element of the tuple |

A field, a tuple element or an array element reached through `.` or `[]` from a const object is const, at any depth (`c.inn.w`, `t.0`, `arr[0].w`). The object is const when it is a `const` or `eval` binding (a local, a parameter, a global, a `static const`, a `for const x` binder, a const capture of a closure), `self` in a `const self` method, or the pointee of a `*const T`. A write to such a place is SC071E. The message names the root: "cannot assign to a field of 'c': 'c' is const", with a fix-it to `var`; "an element of 'c'" for an element; "cannot update" for a compound assignment; "cannot increment or decrement" for `++` and `--`; and "'pc' points to const" through a pointer. A method that is not `const` called on such a field is SC063E. `&c.v` is a `*const`, and is SC028E where a `*T` is required. A `mutable var` field is not made const and may be written. A step through `->` reads the pointee's own constness, so constness does not pass through a pointer: what a pointer field of a const object points to stays writable.

A field step through `.` on a temporary (the result of a by-value call, of a by-value `op []`, a brace initializer, or a field of one of those) yields a temporary as well. No write form binds to it: `=`, a compound assignment and `++` or `--` are SC071E ("not assignable"), and `&`, and so an `@inout` argument, is SC069E. A step through `->`, a static named through a type, and every step on an lvalue object are lvalues. Calling a method on the temporary itself is unaffected.

`?.` looks through the nullable and wraps the result again ([Nullables.md](Nullables.md#safe-access)). A callable has no type, with two exceptions that are `fn` values: a unique function that is not a method, named as a value, and a generic one named with every type argument written, as in `pick<i32>`.a generic one named with every type argument written, as in `pick<i32>`. A generic function named without its arguments, where the value converts to a fn type, is the instance that type deduces (declared variable, assignment, return, argument, a type alias of either). As an argument to a parameter that names the callee's own generic parameters, it deduces nothing; the parameter at what the other arguments deduced picks the instance, and when they deduce none the call has no viable candidate. A C++ function template or C++ overload set passed as an argument or operand to a parameter of raw function pointer type is the member that type picks: a non-template member of exactly that type, or a template member whose arguments deduce from it to exactly that type ([over.over], [temp.deduct.funcaddr]). When no member or more than one fits, it is SC094E. This holds in every value position, an argument and an arm of a value-producing `if`, `match` or `try` included. Where a `fn` type is the target (a declared variable, an assignment, a `return`, an argument, a type alias), a generic function short of its arguments is the instance that type deduces, and an overload set is the one member whose type converts to it; a non-generic member is preferred to a generic one. A C or C++ overload set is picked only at a raw `unsafe fn` target. No member, two members of one kind, a method, or a callable with no `fn` target is SC094E. A chain whose base is such a callable is SC100E, "cannot access a member of a function".

Names reached through a dependent head, `T::Item` or `x.f()` on a bounded `T`, follow the bounds ([Interfaces.md](Interfaces.md#associated-types)). Member types of a generic instance are in [Generics.md](Generics.md#member-types-of-a-generic-instance).

### Operators

Builtin operators on primitives follow the language reference (conversion lattice, section 6): `u32 + i32` is an error, a shift types its right operand on its own, and a compound assignment converts only its right operand.

Integer arithmetic wraps at the type of the expression, and operands are evaluated left to right. The count of a shift is taken modulo the register width of the type (32 for a type of up to 32 bits, then 64 and 128, and the type's own width above that), and the shift is done at that width and truncated: `u8 << 9` is 0, and `u8 << 33` shifts by 1. A signed `>>` of a narrow type fills with the sign. A constant count that is negative or not below the width of the type is SC262E. `-Wshift-count-unproven` reports, on ARM32, each shift whose count is not proven to be in range (SC241W), in the user's own code. An integer `/` or `%` (and `/=`, `%=`) whose divisor is 0 at compile time is SC470E, at the divisor: a divisor that folds to 0 (a literal, a `const` or `eval` value, arithmetic over them), with a note at the constant it names, or `sizeof` of a zero-sized type. In a generic, `sizeof T` is judged at each instance, and the error names the instance with a note at the use that made it. Code that a type fact rules out for the instance reports nothing: the branch of an `if`, a value `if` or an `eval if` whose condition is decided false there (`sizeof T == 0` is decided, since a zero-sized type's size is 0), and the statements after an `if` whose taken branch does not fall through. A divisor known only at run time crashes on 0 ([Panic.md](Panic.md#crashes-are-not-panics)). A float divided by 0 is an infinity or a NaN. `MIN / -1` is `MIN`, and `MIN % -1` is 0. An integer of 32 bits or more cast to `bf16` is rounded once, so the run-time result equals the compile-time one on every target. Operators of imported C++ types keep C++ semantics.

`%` and `%=` require integer operands (SC067E).

`byte` takes `<<`, `>>`, `<<=` and `>>=` with an integer count, and the result is a `byte`, shifted as an unsigned 8-bit value. A count that is not an integer is SC067E, a constant count of 8 or more is SC262E, and a run-time count from 8 to 31 gives 0. Every other arithmetic operator on `byte` is SC067E.

A builtin comparison is `bool`, and a builtin `<=>` is `Ordering`. A declared comparison, `op <=>` included, may return any type, and a use has that declared result; where a `bool` is read (a condition, `&&`, `||`, `!`, a constant pattern) a non-`bool` result is SC084E or SC067E with a note at the operator. A comparison on imported C++ operands is the declared result type of the C++ operator. In a body checked per instance (`: type`), a comparison whose operands are each a builtin value or a call bound to one member function declaring a builtin result is `bool` when those types unify; any other comparison with an operand typed only per instance has the instance's type, since an imported operator may return another type. `??` on a `T?` joins the inner type with the right operand ([Nullables.md](Nullables.md#coalesce)). `^^` on primitives needs an integer exponent. `*p` yields the pointee as an lvalue.

`&x` needs an lvalue and yields a `*T`, or a `*const T` for a const place. `const &x` yields a `*const T` whatever the constness of `x`, and is never the `@inout` marker: an `@inout` parameter is not viable for it, and at the `@inout` position of a `fn` value it is SC097E, with a fix-it that deletes `const`. `unsafe const &x` is an `unsafe *const T`. `const &` of a type, a module or a function gets the error that a plain `&` gets (SC094E, SC069E). Where a plain `&x` of type `*T` is converted implicitly to a pointer to const, SC310W says to write `const &x`, with the fix-it. It is on by default, `-A SC310W` silences it, and it is not given for the `@inout` marker, for `unsafe &x`, for an `&` that a macro body wrote, for an `&` of a temporary, or in library code.

On pointers, `p + n` and `p - n` with any integer `n` are builtin on both kinds of pointer. `p - q` is an `isize` and is for raw pointers only. `<`, `<=`, `>` and `>=` compare two pointers of one type. A `void` pointee is SC067E.

For operands that are not primitives, the candidates are, in one set:

1. the members and extensions of the left operand;
2. the free operator functions found by argument-dependent lookup in the modules of the type of either operand;
3. the free operators in the file scope in which the record is declared ([MemberLookup.md](MemberLookup.md#argument-dependent-lookup));
4. the functions that unqualified lookup finds at the use, and the hidden friends of the C++ class of either operand.

Members and free functions are ranked together, so a tie between them is ambiguous.

`x in y` where `y` has a dependent type binds to the `op in` of `y` as on a concrete record. A generic class that declares no `op in` is SC066E at the definition ("'in' needs an 'op in' on 'Bag<T>' taking a 'T'"), as a concrete class is. A container whose only `op in` is the iteration form still defers. A binary operator whose left operand is a dependent record binds to a viable operator that the record itself declares, and has the declared result type; an operator from an extension or a free function stays deferred, and the backend resolves it per instance.

Derived comparisons: `!=` comes from an `op ==` that returns `bool`; `<`, `<=`, `>` and `>=` come from an `op <=>` that returns `Ordering`; an operator with another result derives nothing and the comparison is missing (SC066E, with a note at the operator); and `==` and `!=` come from `op <=>` when no `op ==` answers, which is a Kairo rule and is never applied to an imported record. A comparison declared beside an `op <=>` wins every use and is warned about as shadowing the derived one (SC202W).

`==` and `!=` on two values of one ADT enum with no `op ==` compare variants and not payloads. A nullable ADT operand keeps builtin equality, and two instances of one generic enum have no `==`.

An operand that takes its type from context (an untyped scalar literal, `null` or `&null`, a list literal, `.V`) takes the type of the other operand, on either side, so `1 + b`, `[1, 2] == a` and `.North == d` work as their mirrors do. Only the order of typing changes; evaluation stays left to right. The result of a shift has the type of its left operand, so a literal left operand takes the expected type, and otherwise the type of an integer count: `1 << 4u8` is a `u8` shift. Two untyped number literals take the wider of their two defaults, in either order, and an integer literal beside a float literal takes the float's default; the arms of an `if`, `match` or `try` that are all untyped literals join the same way. A shift's operands keep their defaults (`1 << 4` is an `i32`), and `.A == .B` is SC123E. `in` is not covered.

### Lane vectors

A lane vector or mask ([TypeResolution.md](TypeResolution.md#lane-vector-and-mask-types)) is typed by rules of its own and by no overload.

- A `[...]` literal with exactly one element per lane is a lane vector where one is expected, each element typed against the lane type; another count is SC001E. A mask takes `bool` elements. In overload ranking the literal is converted, never exact. No call form `V(...)` exists, and a lane vector has no constant pattern.
- `v[i]` is the builtin element access: the lane type for a vector, `bool` for a mask, assignable on a mutable place and not on a `const` vector or a temporary (SC071E). A constant index outside the count is SC291E, a negative one SC075E, and a variable index is bounds-checked at run time. A lane has no address.
- A binary operator takes two operands of one lane vector type; the result is that type, or a mask of the lane width and count for a comparison. The operator set per lane kind is the scalar set minus the integer `/` and `%`, the float `%` and every bitwise operator on floats; masks take `& | ^ ~ == !=`. A different lane vector type is SC066E with an `as` fix-it where the conversion exists, a scalar beside a vector is SC066E with a fix-it that splats it, and an operator the kind lacks is SC067E. `<<` and `>>` take an integer lane vector of the same lane width and count, or any scalar integer, which shifts every lane by one count. A mask where a `bool` is read is SC084E.
- `as` converts per lane between lane vectors of one count by the scalar rules, a mask to and from an integer lane vector of the same count, and a mask to a mask of the same count; a mask to or from a float lane vector, and any other pair, is SC027E. No implicit conversion exists in either direction. `__builtin_bitcast` reinterprets between two lane vectors, or a lane vector and another trivially copyable type, of equal size, and takes no mask.
- Each `__builtin_simd_` form has a result type fixed by its name and operand rules fixed by its table row; every operand is exactly the type of the form, with no implicit conversion. A form on a lane kind it does not take, a wrong count of operands, a shuffle index that is not an integer constant the compiler computes itself (a literal, an `eval` constant it can fold, a generic value parameter or arithmetic over those) or out of range, a lookup whose index is not the integer lane vector of the same width and count, and a type argument that is not a type the form takes are errors, each with a note. Where the type argument of a form is or contains a type parameter, the form is typed from its result at the definition and its operand rules are checked at each instance.

### Operators on builtin records

`[T]`, `{T}`, `{K: V}`, `[T;]` and `string` are records of the builtin library ([TypeResolution.md](TypeResolution.md#containers)), and every operator on one resolves as on any user type: its own members and those of its extensions, bounds, and generic instances.

#### Iteration

`for x in c` asks the record's `op in (self) -> yield T` first. A containment `op in (self, x)` is not an iteration form. The form is resolved on the constness of the iterable: a const iterable (a const binding or parameter, a field through `const self`) takes `op in (const self)`, and with only `op in (self)` the loop is SC063E, whose note says "'op in' is not const; it cannot be called on a const object". Over a mutable object the form is picked by what the loop does: a loop with a mutable pointer binder (`*x`, `unsafe *x`, alone or in a binder list) takes `op in (self)`; every other loop takes `op in (const self)` when the type declares one, and `op in (self)` when it does not. A loop through `op in (const self)` only reads its iterable ([Ownership.md](Ownership.md#parameter-passing)).

A type may declare both `op in (self)` and `op in (const self)`; the two must yield one form (SC299E). What the selected form declares that it yields decides the binders:

| `op in` | Binders |
|---|---|
| `(self) -> yield T` | `for x` |
| `(const self) -> yield T` | `for x`, `for const x` |
| `(self) -> yield *T` | `for x` (a copy of the pointee), `for *x` (the yielded pointer) |
| `(const self) -> yield *T` | `for x`, `for const x`, `for const *x` (a `*const T`) |
| `(self) -> yield unsafe *T` | `for unsafe *x` |
| `(const self) -> yield unsafe *T` | `for unsafe *x`, `for const unsafe *x` |
| `-> yield (A, B, ...)` with a pointer element | a binder list, one binder per element, each by the table below |

A `*const T` yield reads as the `const self` row through either form. A tuple whose elements are all values is a value yield. For a tuple with a pointer element, each element is read as declared:

| Element | Through `op in (self)` | Through `op in (const self)` |
|---|---|---|
| `T` | `x` | `x`, `const x` |
| `*T` | `x` (a copy of the pointee), `*x` (the yielded pointer) | `x`, `const x`, `const *x` |
| `*const T` | `x`, `const x`, `const *x` | `x`, `const x`, `const *x` |
| `unsafe *T` | `unsafe *x` | `unsafe *x`, `const unsafe *x` |

`_` takes any element. A lone binder over a tuple with a pointer element is SC298E, since nothing says whether it would be the tuple of pointers or a copy of what they point at; a lone `_` is accepted. A list of another arity is SC042E. Every other binder that its row does not allow is SC298E, which names the spellings that the form takes, with a note at the `op in` and a fix-it to the nearest one. The rule does not apply to a loop that is not over the `op in` of a record: a generator value, an array, a slice, a range, or a C++ range.

The builtin containers follow the same rule. `[T]` declares `op in (self) -> yield *T` and `op in (const self) -> yield *const T`. `{T}` declares only `op in (const self) -> yield *const T`, since its elements are keys. `{K: V}` declares `op in (self) -> yield (*const K, *V)` and `op in (const self) -> yield (*const K, *const V)`: a key is never writable through iteration.

Over a C++ range, a `*x` binder points to const when the element is a const lvalue; an element that is a temporary is copied, and the binder points at the copy. Over a generator that is called directly as the iterable, `x` points to const unless every `yield` of the generator names a mutable lvalue. A generator declared below the loop, generic or not, an extension member included, is read the same way. In a generic body, a yield whose place only the instance knows reads as const.

#### Fixed arrays in generic calls

A by-value parameter whose declared type is generic, `fn <T> f(a: T)`, that a call binds to a fixed array is SC045E at the argument; `const a: T` and `@inout a: T` take the array in place. A call whose deduction binds a type parameter to a fixed array, where the body of the callee copies a value of exactly that parameter or returns it by value, is SC083E at the argument, with a note at the copy. A call whose deduction binds a type parameter of the callee to a const type, where the body of the callee writes a place of exactly that parameter (an assignment, `++` or `--`, `&` on a subscript of a slice or a vector, or the `@inout` marker), is SC071E at the argument the parameter is deduced from, with a note at the write. A body that only reads it is valid. A parameter of a generic record is bound by its instance and is not part of this rule, so a constructor that initializes a const field is valid. A copy inside a callee of that body belongs to the check of that call.

#### Subscripts

`c[i]` on a vector, a map or a string resolves among the `op []` that the type declares. Arrays, tuples and pointers have the builtin element access. The receiver keeps the constness of the object: a const container offers only its `const self` `op []`, and a `self`-only `op []` on a const object is SC063E, whose note says "'op []' is not const". An element of a const array, vector, map or string is a const place; a slice keeps the constness of its own elements. A write to such an element is SC071E, which names the const container, and `&cb[i]` is a `*const T`.

An imported C++ `operator[]` is a place only when it returns a reference. A by-value result is a temporary: a write to it is SC071E, `&c[i]` is SC069E, and `+=` and `++` are SC071E.

#### The split subscript

A type that declares `op []=` has two subscript forms: `op []` is the read form and `op []=` the place form. Which one a use calls is decided by what the use does, never by the return type:

- a write (the left side of `=` or of a compound assignment, the operand of `++` or `--`, and the container of either reached through a field, a tuple index or a nested subscript, as in `x[i].a = v`) takes the place form; on a const container it is SC071E;
- `&x[i]`, `for *e in x[...]` and `var t = a[i..j]` take the place form on a mutable container, and the read form on a const one or where a `*const T` is the target. SC281W warns when the `t` of the last form is only read;
- a method receiver (`x[i].m()`) and a `for` iterable take the place form on a mutable container only when the method or the `op in` chosen takes `self`;
- every other use reads, a call argument included, so a range subscript of a mutable container passed to a `[T;]` parameter is `[const T;]` and is refused (SC063E); the candidate note suggests binding the place form first, `var s: [T;] = v[a..b]`. A read through a type that declares only `op []=` is SC279E.

A type with no `op []=` has the single `op []`.

#### Tuple literals

A tuple literal converts element by element wherever it meets an expected tuple of its arity (an initialization, an assignment, a `return`, a `yield`, an argument): each element is checked against the expected element as its own initialization would be, and the literal then has the expected type. A tuple value that is not a literal converts to nothing (SC028E), and a tuple that is first held in a local is such a value. An argument tuple literal with an element that has no type of its own (`null`, an untyped number, a list literal) is ranked element by element against each candidate's tuple parameter and takes the chosen parameter's type, so `f((null, 2))` into `(i32?, i32)` and `f((1, 2))` into `(u8, i64)` are accepted. The element types of a tuple literal are unqualified.

`x as T` between `f8e4m3` or `f8e5m2` and `f256` or `f512` is SC116E; the message names the route through `f32` or `f64`.

### Checked parameters

A value of a bare type parameter with no `derives` bound follows the bounded rule; the table per construct is in [Generics.md](Generics.md#body-regimes). An operator (binary, unary, compound, `^^`, and the derived `!=`, relational operators and `a + b`), `===`, `as T` and an f-string hole bind only to the requirements of the bounds. With none, the use is R051E for an unbounded parameter and R025E for bounds that do not declare it, at the definition and never deferred.

The f-string hole is the exception: with no bound that grants a string it is deferred, and an instance whose value has no formatter fails at that instance ([FormatStrings.md](FormatStrings.md)).

A concrete value does not convert into a checked parameter, because no bound converts a value to its parameter (a constructor requirement is a call, `A(b)`). A `return`, an initializer, an assignment, a field default or an argument whose source is concrete and whose target is a checked `T` is SC028E at the definition, with a note at the parameter. A literal at a callee's `T` that another argument bound to a checked `U` of the caller is refused at `U` in the same way, and the candidate keeps the lowest rank, so an overload whose parameter takes the literal still wins. The check applies to a call on a receiver of a generic record, reading the slot at the receiver's own arguments: `self.put(5)` with `put` taking the record's `T`. A method's own type parameter still deduces from the argument. Unchanged: `: type` parameters, C++ template parameters, sources that are themselves `T`, `*T` or `T?`, and a parameter a `requires` clause equates with the source type.

A checked parameter is never nullable, and a pattern on it other than a binder or `_` is an error. An element of a pack (the binding of `for x in xs` over `...xs: T`) has the type of the pack and is the same checked parameter, held to the bounds that every element meets. A generic ADT at dependent arguments, `Rep<T>`, is matched against the variants of `Rep`.

A call whose deduction binds an `impl`-bounded parameter of the callee to a checked parameter of the caller (`one(x)` with `x` of type `T`, or a pack forwarded with `args...`) is checked at the call against the bounds of the caller: the interface of the callee, or one that derives it, meets the bound, and a `derives` bound is taken on trust. With none, the call is R051E, with a fix-it that adds the bound, or R025E, and is never left to the instance. This holds for an imported callee's bounds as well. The same rule governs a cast `a as R` and a construction `R(a)` with `a` a checked parameter: a generic constructor of `R` is taken only when the bounds of `T` grant its bound.

The operators on a `derives`-bounded parameter follow the same rule over the interface bounds and then the bases: a base that declares the operator, or one that the derivations build from, binds it as an ordinary member, and an operator that no bound declares is R025E at the definition. The free operators of a base are not consulted (SC063E). The conversions, f-string holes and patterns of such a parameter read only the interface bounds, and otherwise defer.

### Casts

The written target is the type of the result. A cast to the type the source already has is accepted first and converts nothing: `x as T` of an `x` of type `T` is `x`, so a transfer of it is a transfer of `x`. Then the first case that matches decides:

1. The target is the source with `const` added, on the type or on the pointee (`*T as *const T`): a const cast, one way.
1a. The target is `T?` and the source a `T`: the implicit wrap. Into a slot of exactly that type a lint calls it redundant. The operand transfers into the nullable as at an implicit site.
2. The target is an `unsafe *X`: a reinterpretation, from any pointer or an integer, which needs an unsafe context.
3. The target is a `*X` and the source a related `*S`: an upcast, which a lint calls redundant, or the asserting downcast, for which `S` must be polymorphic.
4. The target is a `*X` where `X` is a bare generic parameter whose `derives` bound is `S` or reaches it: a static downcast that the bound proves.
5. The target is a `*X?` and the types are related: the checked downcast, null on a miss.
6. The primitive ladder of the language reference: implicit, widening with a lint, explicit, unsafe, or an error.
7. A plain enum and its exact underlying type: a value cast.
8. `[T; N] as [T;]`: the array view.
9. A named function as a `fn` value.
10. An `op as` of the source that yields the target, a member or one of an extension the TU sees. A member and an extension, or two extensions, that yield the target are SC340E. An `op as` that yields an `unsafe *X` serves `as unsafe *X` and needs no `unsafe` block; a source that is neither a pointer nor an integer and has no such `op as` is SC026E.
11. A slice to a vector that the previous case did not take is SC027E.
12. A converting constructor of the target, one with one parameter.

Anything else is an error.

- `as static` refuses the downcasts of cases 3 and 5 (SC024E); an upcast still passes. A static downcast is forbidden, except case 4.
- `as const` asserts case 1.
- An `op as` with a `requires` clause converts only a source whose arguments meet it: a clause that does not hold is SC153E, which names the cast and the bound, with a note at the declaration of the argument.
- `T? as T` is SC029E, whose note names `??` ([Nullables.md](Nullables.md#casts)). `T? as U?` keeps null and converts the value, as specified there.
- Pointers and integers: `ptr as usize` needs no unsafe context; `ptr as u8` is an error; `int as unsafe *T` needs an unsafe context; `int as *T` is an error; `*T as unsafe *T` and `unsafe *T as *T` need an unsafe context.

Every plain enum that is not marked `@open` is closed. An imported C++ enum is open. A cast into a closed enum must produce the value of a variant. A constant operand is checked at once (SC252E, with a fix-it to `@open` on an enum that the file declares); any other operand is checked at run time and crashes on a miss ([Panic.md](Panic.md#crashes-are-not-panics)). `@open` gives up the check and the compact layout of a nullable of the enum ([Nullables.md](Nullables.md#layout)).

The asserting downcast, `p as *D` with `D` below the polymorphic pointee of `p`, always warns (SC253W, with a fix-it that appends `?`) and crashes when the source was not null and is not a `D`. On a dependent pointee it is SC091E, except in case 4: inside `class <X derives Mixin<X>> Mixin`, `&self as *X` is proven by the bound. Dropping `const` there is SC030E. The bound itself is checked at the use of the instance.

### Control expressions

- `if`, `match` and `try` as expressions join their arms ([The implicit sequence](#the-implicit-sequence)), and every arm must convert to the join.
- A closure has its `fn` type. Its parameters must be annotated; the return type is declared or inferred.
- `a..b` is a `Range` of its element type; `await` on a `Future<T>` is a `T`; `spawn` and `thread` give a `Future<T>`; `sizeof` and `alignof` are `usize`.
- `offsetof` takes a field path. With a type at its head the result is `usize`, the field's byte offset in that type's layout, and is a constant. With an object at its head the result is `unsafe *F`, the address `&` takes of the same place; the operand is evaluated as a place and nothing is read. The path must not pass through a pointer (type form), a nullable or an enum payload. A type parameter at the head is refused: no bound can promise fields. At namespace scope a non-public field on the path of a record the plain layout rule cannot lay out is refused, since only the backend knows that layout.
- `typeof x` denotes a type. As a value it is SC271E. `var x: typeof x` is SC043E. A `typeof` type that is not the whole declared type of a variable (nested, or in a parameter, a return, a field or a cast) is SC270E.
- `unsafe e` is an unsafe context for `e`. `x.finally()` has the type `void`; a receiver that is not a plain name is SC305E, and arguments are SC382E ([Ownership.md](Ownership.md#destruction-and-freeing)). `@cxx::delete p` needs a pointer.
- `({ s...; e })` types its statements in order and then `e` against the expected type. The result is a temporary of the type of `e`, with top-level constness dropped; a fixed array is an error. Its value is the value of `e` as an expression, so a postfix `++` or `--` yields the old value and a compound assignment the stored one. A statement expression used as a whole statement has no value.
- A named initializer looks its fields up by name in the record and types each value against the type of the field, read through the receiver. An anonymous initializer needs an expected record type. A record initializer names each field at most once, and a variant's payload likewise (SC131E); the duplicate is the error and its value is typed but not bound to the field.

### Statements

- A `return` with no value in a function that returns a value, with a value in a `void` function, or at all in a `-> !` function, is an error.
- `var x = e` gives `x` the type of `e`. `var x` with neither a type nor an initializer is an error, and so is a `void` initializer.
- Conditions and guards must be `bool`.
- `for x in xs` takes its element from the `op in` of the container, the `char` of a string or the argument of a `Range`. Destructuring is by position or by field name.
- `yield e` is typed against the `yield T` of the function.
- A parameter default is typed against its parameter. It may not refer to another parameter or to `self` (SC106E), and it may not be a slice literal (SC082E).
- An enum discriminant is typed against the underlying type, `u32` when none is written, with the variants of the enum reading as that integer, and is then evaluated exactly. `~x` is taken in the type of `x`, so `~0` is all ones. A variant without a discriminant is the previous value plus one, and the first is 0; the value of an ADT variant is its position. Only variants above the one being defined may be read. A discriminant that does not evaluate or does not fit is SC128E (a literal that is too large for the underlying type is SC075E), and a value that repeats one above it is SC130E. ADTs and imported C++ enums are not checked.

### Patterns

The head that a pattern names is a variant, a record type, or a `const` or `eval` constant. Payload subpatterns are matched to fields by name first and then by position. A binder takes the type of the scrutinee, literal and range patterns are checked against it, and tuple patterns split it.

Checked after expression typing ([SemanticChecks.md](SemanticChecks.md)): the legality of constructor heads, exhaustiveness and dead arms; panic effects ([Panic.md](Panic.md#effect-sets)); access control.

## Conversions

The conversion classes (I, W, E, U, X), the primitive rule set and the binary operator table are in the language reference (conversion lattice, sections 1 to 6; primitives, "Implicit Conversions"). This section states the implicit relation.

### Ranks

There are two ranks: Exact, which is class I, and Converted. Converted covers class W, `T` to `T?`, the pointer conversions (`*Derived` to `*Base` of the same safety, qualification, `unsafe *T` to `unsafe *void`), the `fn` value conversions, `!` to anything, ABI widening ([Boundary rules](#boundary-rules)) and the user conversions below. The rank Converted has no ordering inside it; the tiebreaks that exist are rules of overload resolution ([Ranking and tiebreaks](#ranking-and-tiebreaks)). Under `-fcxx-implicit-conv` a C++ user conversion ranks below both.

`-fno-implicit-conv` turns the W class off for primitives, and with it the widening of [Boundary rules](#boundary-rules). It never makes a call select a different candidate: a call that resolved either resolves to the same candidate or becomes an error. It governs Kairo's rules only: whether C++'s own implicit conversions apply where a value crosses into C++ is `-fcxx-implicit-conv` ([C++ implicit conversions at a crossing](#c-implicit-conversions-at-a-crossing)), and neither flag reads the other. Neither has any effect inside the builtin and standard libraries.

### The implicit sequence

An implicit conversion from one type to another is tried in this order:

| Step | Rule |
|---|---|
| identity | the same type: Exact |
| never | `!` to anything: Converted |
| a C++ reference target | reference binding; only imported signatures carry references |
| a C++ reference source | read as its referee |
| top-level constness | removed on both sides; equal afterwards is Exact |
| primitives | class W is Converted, or nothing under `-fno-implicit-conv`; any other class is nothing |
| `T` to `T?` | one level per conversion: `T` to `(T?)?` is nothing; `T?` to `(T?)?` wraps the whole nullable; `T?` to `U?` and `T` to `U?` hold when the inner types relate through the builtin steps. Always Converted. |
| pointers | the same safety on both sides, and no qualifier lost: derived to base, qualification, and `unsafe *T` to `unsafe *void` |
| `fn` values | the same signature, parameter modes and calling convention, with the panic set of the source within that of the target ([Panic.md](Panic.md#the-fn-type)); a raw `unsafe fn` converts to a `fn` value and never the reverse |
| user conversions | `[T;]` and `[T]` to `[const T;]`; `[T; N]` to `[T;]`; then `@implicit op as` ([User conversions](#user-conversions)) |

The W pairs of floats are those where the target holds every value of the source exactly and is at most 64 bits wide: `f8e4m3` and `f8e5m2` into `f16`, `bf16`, `f32` and `f64`; `f16` and `bf16` into `f32` and `f64`; `f32` into `f64`.

`char`, a 32-bit Unicode scalar, converts implicitly to an integer only when the target is unsigned and at least 32 bits, or signed and wider than 32 bits, and from an integer only when the source is unsigned and at most 32 bits. Every other pair, and `usize` and `isize` in either direction, is explicit. Since both directions are implicit, `char + u32` does not unify and needs a cast. The C character types (`c_char`, `c_wchar`, `c_char16`, `c_char8`) convert only explicitly, and none converts to another or to `char`. An untyped literal takes `c_char` in 0..=127, `c_wchar` and `c_char16` in 0..=0xFFFF, and `c_char8` in 0..=255: the values that fit on every target.

No C++ converting constructor is an implicit conversion in this relation, and no enum converts implicitly to an integer, an imported unnamed C++ enum included: `as` is required.

The join of two types is the type of an `if`, `match` or `try` expression: the same type; or the other side when one side is `!`; or the side that the other converts to, when that holds in one direction only and through the builtin steps. With neither direction or both, there is no join and the expression is an error. The join carries no top-level constness.

### Boundary rules

Two rules apply only to the arguments of imported callees. Kairo signatures, assignments and joins never see them.

ABI widening ranks Converted. It is asked only after the steps above found nothing. It applies when one side is `usize` or `isize` and neither side is wider than 64 bits. For it, `usize` and `isize` stand for the range of widths 32 to 64 over every supported target, and a fixed-width integer for its own width. A source converts when its largest width is at most the smallest width of the target, strictly so from unsigned to signed, and never from signed to unsigned. So `u32` reaches a `size_t` parameter without `as`, and `usize` to `u64` holds, while `u32` to `isize` and `u64` to `usize` do not. The result is the same on every 32-bit and 64-bit target; a 16-bit target refuses `u32` to `usize`. It is off under `-fno-implicit-conv`.

The C string literal rule ranks Exact. A plain string literal, not an f-string, not a byte string and not parenthesized, passed to an imported callee at a parameter that is a pointer of either kind to `const c_char` or `const u8`, or a C++ `const T&` or `T&&` whose `T` is one, binds as a C string, so a candidate that is not generic beats a template deduced from the literal's `string`. A C `...` tail takes a literal in the same way; any other `string` there is SC245E, with a `.c_str()` fix-it. A `string` that is not a literal at a C string parameter gets the same fix-it on its note.

### C++ implicit conversions at a crossing

Where a value crosses into C++ (an argument of an imported callee; an initialization, an assignment or a return whose target is a C++ class), C++ would apply one implicit user-defined conversion: a converting constructor or conversion function that is not explicit, or a string literal taken as a character array. Kairo applies it only under `-fcxx-implicit-conv`, which is off unless given. It then ranks below every standard conversion, and the backend performs the conversion. At an initialization, an assignment or a return the rule covers a string literal and a value of a C++ class; at a call it does not cover a plain `T&` parameter or an argument marked `&`.

Without the flag the crossing is an error (SC063E at a call, SC028E at an initialization). Its note names the C++ conversion and says that `-fcxx-implicit-conv` allows it, and its fix-it writes ` as T`. `as` reaches the same conversion under every flag setting.

The two flags compose without overlap. A string literal that reaches a C++ class needs no Kairo conversion, so `-fno-implicit-conv -fcxx-implicit-conv` accepts it. The conversion of the Kairo argument to the parameter of a converting constructor, such as an `i32` to `Wide(long)`, is judged by Kairo's builtin steps, so under `-fno-implicit-conv` it is refused with or without `-fcxx-implicit-conv`. C++ sources compiled by kcc read neither flag.

### User conversions

Each is Converted. None applies inside a join, when operands are unified, or under `T` to `U?`, so at most one applies per conversion.

- `[T;]` and `[T]` to `[const T;]`: a read-only view of the same elements, with the source evaluated once.
- `[T; N]` to `[T;]`: a view, with nothing copied. A const array views only as a `[const T;]`. `a[i..j]` on an array is the same view.
- `@implicit fn op as (self) -> T`: an `op as` with the attribute, a member or one of an extension the TU sees, whose result is exactly the target, read through the generic arguments of the receiver. Conversions do not chain. `@implicit` on anything but an `op as` in the body of a type or in an extension is SC115E. `[T]` to `[T;]` is such a conversion of the library.

An `op as` of an extension is found for any source type. A member and an extension, or two extensions, that yield the same target are SC340E at the site that would accept the conversion, with a note at each declaration.

### Properties of the relation

The primitive relation keeps these properties over the full set of primitives:

1. Reflexivity: every type converts to itself as class I.
2. Antisymmetry: W in both directions implies equal types.
3. Transitivity: W from A to B and from B to C implies W from A to C.
4. Value preservation: every W pair preserves every value of its source.
5. Target independence: the classes are the same on every supported 32-bit and 64-bit target, ABI widening included.
6. Totality: every ordered pair has exactly one class.

## Overload resolution

### Viability

A candidate is viable when:

- every positional and named argument lands on exactly one parameter (positional, named, or the tail of a pack), after defaults;
- every placed argument reaches its parameter at Exact or Converted;
- the deduction of a generic candidate binds every parameter that is not a pack;
- for an imported C `...` function, any number of trailing positional arguments is accepted, each Converted;
- its `requires` clause holds for the arguments, where Sema can decide it, and the generic arguments written at the call fit its parameters.

A pack forwarded whole, `f(args...)`, into a set is R051E or R025E at the call when every candidate bounds its type pack by an interface that the forwarded pack does not promise. A candidate that may take the expansion leaves the call to the instance.

Defaults are looked up across all the redeclarations of the function. An imported C++ callee omits only trailing defaults. A named argument that fills a parameter after an unfilled defaulted one passes the skipped parameter its default's value when the import folded the default to a constant (an integer, an enumerator, a `bool`, a `float` or `double`, a null pointer, a `constexpr` read), typed as the parameter; any other default is SC107E with a note spelling it.

A forward declaration and its definition are one candidate. Specializations are not candidates ([Generics.md](Generics.md#function-specializations)).

A function declared `= delete` takes part in overload resolution; a call that selects it is ill-formed (SC250E). An imported C++ function is excluded; the backend checks it.

A pack of one type ranks each argument against its element. A type pack deduces one element per argument, by value. The pattern of an imported pack through a reference deduces in the same way: `Args&&...` and `const Ts&...` take any argument, and `Ts&...` only an lvalue. An imported template parameter with a C++ default is not required of deduction: the backend fills it.

### Ranking and tiebreaks

The rank of a candidate is the worst of its argument ranks. Before ranking, hiding removes base methods ([MemberLookup.md](MemberLookup.md#merge-not-hide)). Among the candidates of the best rank, these tiebreaks apply in this order. A tie that remains is ambiguous (SC064E), even when one conversion looks narrower, with two exceptions in a generic body: a tie among imported templates whose substitution waits on a type parameter is decided per instance, and a tie among candidates whose `requires` clauses test a parameter that the bounds do not decide is SC320E.

| Tiebreak | Rule |
|---|---|
| reference kind | where both bound a C++ reference at Exact, an rvalue prefers `T&&` to `const T&`, and a non-const lvalue prefers `T&` to `const T&` |
| integer | where both bound a typed integer at Exact, the C type that the target uses for that width beats an alias of the same width: `i32` prefers `int` to a 32-bit `long`. For a string literal, a pointer to `const c_char` beats a pointer to `const u8`. |
| pointer conversion | where both bound a pointer, `*T` beats `*const T` for the same pointee; and for an argument that is a pointer to a non-void type, a conversion to a pointer to any other type beats a conversion to a pointer to `void` |
| float literal | where an untyped float literal bound Exact to a float that is not dependent, `f64` beats every other float; a lone `f32` parameter still takes the literal. At an imported callee an untyped integer literal prefers the C `int` in the same way. |
| generic | a candidate that is not generic beats a generic one |
| specialization | among generic candidates still tied, the one that is more specialized than every other |
| `enable_if` | among imported functions still tied, those whose `enable_if` conditions are all constant and true beat those with none. A condition that names a parameter, or that cannot be evaluated here, is the backend's to decide at the call: such a candidate is neither preferred nor removed, and when one is among the tied candidates this tiebreak is skipped. |

An imported function whose `enable_if` condition is constant and false is no candidate; its note in a no-viable error quotes the message of the attribute.

An lvalue argument at a forwarding reference of an imported function template (`S&&`, `S` the function's own cv-unqualified parameter) deduces `S` as an lvalue reference to the argument's type, `const` for a const lvalue. A reference to a reference collapses, so a call returning `S&&`, `S&` or `S` is an lvalue of that type. cv-qualifiers that reach a reference type through a template argument are ignored ([dcl.ref]/1): `const S` with `S = U&` is `U&`.

An `@inout` parameter of a concrete slice type `[T;]` also takes the `@inout` marker on a mutable lvalue of `[T; N]` or `[T]`, ranked as a conversion, so an `@inout` parameter of the array type itself wins over it. The argument is a slice over the storage of the operand, the slice a by-value argument of that type converts to. It lives to the end of the full-expression: element writes reach the operand, and a new view bound to the parameter does not. A const operand and a temporary are not viable, and a dependent `[T;]` deduces from the operand, which is not a slice.

A dependent `T&&` ranks by the category of the argument. A value of a type with no copy, passed to a C++ forwarding reference that the callee returns (`S&&` with return type `S&` or `S&&`), is borrowed ([Ownership.md](Ownership.md)) and is an lvalue there: it ranks and deduces as `S = T&`, so a template constrained to rvalues is no candidate for it. An `if` expression whose arms are all lvalues of its type is ranked as an lvalue at an argument and as the object of a method call; a Kairo `@inout` still refuses it.

The object of a method call ranks as an argument does. A const object never binds a method that is not const. With no reference qualifier any other object binds, and of two candidates where the qualification of one contains that of the other, the less qualified wins. With one, `&` takes an lvalue, or anything if const, and `&&` takes an rvalue; between two qualified methods an rvalue object prefers `&&`.

The diagnostics of overload resolution are: no viable candidate, with a bounded number of candidate notes; an ambiguous call (SC064E, or SC320E in a generic body); and a name that is not callable.

### The unsafe axis

`unsafe` on a function is an overload axis of its own, orthogonal to the parameter types: a safe and an unsafe function with the same parameter types are two entities. After viability, a call written directly as the operand of an `unsafe` prefix (`unsafe f(x)`, `unsafe obj.m(x)`, `unsafe T(x)`) keeps only its viable unsafe candidates when there is one, and otherwise its safe ones. Any other call keeps only its safe candidates. When it has none, the call is in unsafe scope (an `unsafe { }` block, the operand of `unsafe e` parenthesized or not, the body of an unsafe function) and keeps the unsafe ones, or it is outside and ill-formed (SC001E, fix-it `unsafe `, note at the declaration). A call with no prefix in unsafe scope that has viable candidates on both sides selects the safe one and is warned (SC001W, same fix-it). A parenthesized operand, `unsafe (f(x))`, is unsafe scope and selects nothing. In a chain `unsafe a.f().g()` only `g` is the prefixed call; `a.f()` and the calls in arguments are not, and the fix-it on a call that is the receiver of a chain or subscript writes `(unsafe a.f()).g()`.

Operator syntax never selects an unsafe operator, in any scope: with no safe candidate viable it is SC001E naming the explicit form. `unsafe a.op+(b)`, and `a.op+(b)` in unsafe scope, follow the rules above. Declaring an unsafe operator is warned (SC001W), with a note at a safe namesake. A derived method hides a base method only on its own side of the axis, and an override is unsafe exactly when the method it overrides is.

Two declarations that differ only in `unsafe` are not a redeclaration. A constructor, an `op as` and a declaration in a generic `extend` block keep one backend name, so the pair is R052E. A safe and an unsafe method with the same parameters may be declared in different non-generic `extend` blocks of one type. An unsafe `ffi` export beside a safe function of its name is an error with a note at the safe one: the export keeps its name, so a C++ caller could not tell the two apart. Functions imported from C and C++ are never unsafe overloads.

A subscript ranks on the unsafe axis as a call does. The prefix written directly on a subscript selects the unsafe forms of the form its use takes (read, place or setter), and the safe ones when the type declares none. A subscript without the prefix selects only safe forms; outside an unsafe context one with only unsafe forms is SC001E, with the note at the declaration and no fix-it when the place form exists only as an unsafe overload and the use is soft (an address, a receiver, a setter store with a safe read form). An `unsafe` prefix written on a subscript that is assigned, updated, has its address taken or is a receiver denotes the place the subscript denotes; `unsafe (v[i])` selects nothing and is not assignable. Any other operator selects only safe operators by operator syntax.

An explicit call of `op []` or `op []=` has the operator's declared result type and is not a place.

### Receiver seeding

The parameters of a member can be bound from the receiver before any argument is ranked. Once they are, a dependent parameter ranks as its substituted type, so a literal takes that type and an argument converts to it, and an extension whose parameters are still unbound is not viable.

- An extension member: the target of the extension is unified with the receiver, so `extend <T> Vec<Box<T>>` binds what it names, and a receiver that it does not match makes the candidate not viable.
- A member of a generic record reached through a concrete instance: on `Opt<i32>`, `fn Opt(self, v: T)` takes an `i32` and never deduces `T` from the call. Members that a generic base declares are read at the instance of the base.
- A qualified requirement call, `Container<i32>::get(b, 0)`, is seeded from its qualifier. A call through a bound, `c.get(1)` with `C impl PW<i32>`, is seeded from the first interface bound of the receiver's parameter that declares the requirement, so `-> Wrap<V>` reads `Wrap<i32>`.

### Deduction

Deduction is a structural unification of the type of the parameter against the type of the argument. Conflicting bindings fail, and there is no search for a common type. At the top level, for a parameter that is not dependent, unification may succeed through the implicit relation, as Converted; inside a structure it is exact or nothing. A defaulted type parameter of an imported function template that no argument deduced is bound to its default. Inside a parameter's pattern, an argument of an imported class template that its C++ default supplies (the allocator of `vector<T>`) is not deduced from: it is that default over the deduced arguments, and the argument's type must match it. While those arguments are still dependent, it stays dependent.

### Deferred constructor calls

A constructor call whose record is dependent, `Box<T>(p)` in a generic body, is resolved against the constructors of the generic record, each parameter read through the arguments of the call's record. A parameter that is still dependent, or a dependent argument, is viable for anything and is not ranked; a concrete pair ranks, and errors, as in any call. An Exact candidate that assumed nothing beats one that assumed something. Where the best candidates tie only through such an assumption, or the one winner assumed something and another candidate is viable, the constructor is left for the backend to pick per instance.

### Imported function templates

An imported function template that Kairo found viable is deduced again by the backend, so substitution failure removes it as in C++: `enable_if` on a defaulted parameter, on the return type or on a parameter, `decltype` and `void_t` expressions, and requires-clauses.

- Only a substitution failure removes a candidate; a deduction mismatch keeps Kairo's verdict. The reason given is the backend's.
- A removal that read a Kairo record, of which the backend sees the layout and no methods, is soft: the candidate stays viable and loses any tie to one that the backend kept.
- Kairo candidates in the set are not touched, and ranking among the survivors is unchanged.
- An argument that is still dependent defers the verdict.
- An imported template is called with the generic arguments that the call wrote, and the backend deduces the rest.

## The setter form of `op []=`

An `op []=` with no return type is a setter. A subscript that is the whole left side of a plain `=` evaluated for effect only (an expression statement, the update of a `for`) calls a setter, on a container that is not const, when one is viable for the index and the value, or when the type has no place form: the assignment is then one call, and its type is `void`. Otherwise the use is a write through the place form ([Operators on builtin records](#operators-on-builtin-records)). Every other context selects among place forms only, and a write with none is SC355E.
