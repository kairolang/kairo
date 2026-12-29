# Expression typing

Document identifier: KS-TYP-0001  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: EXPR  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

Expression typing gives every expression in a translation unit its type and its value category. It resolves every call and every user operator to one declaration, and checks every implicit conversion. KS-TLC-0009 1.0-w01 3.2 gives its place in the order of phases, and KS-TLC-0009 1.0-w01 3.4 gives the invariants that it keeps.

Overload resolution, inference and checking are one system. The choice of an overload needs the types of the arguments, and the type of the call needs the overload. A type mismatch is what remains when no conversion exists.

## 3 Requirements

### 3.1 Expression typing

#### 3.1.1 Terminal states

EXPR-1 Every expression ends in one of the states of table 1 in 3.1.1.

TABLE 1. Terminal states

| State | Meaning |
|---|---|
| typed | it has a type |
| reported | an error was reported for it |
| unknown | its type cannot be named yet |
| type-denoting or module-denoting | it names a type or a module |
| callable | it names a function or an overload set |

EXPR-2 The compiler checks nothing further on a reported expression.

EXPR-3 The type of an unknown expression is dependent, foreign, or left to a later step. The compiler skips the checks on such an expression.

EXPR-4 Only a callee or the head of an initializer can be type-denoting or module-denoting.

EXPR-5 A callable expression is legal only as a callee (see KS-TYP-0001 1.0-w01 3.1.12).

EXPR-6 A use of a declaration whose type failed to infer is reported and not unknown. The report stands at the declaration, at its written type, or at the initializer or expression body that gives the type.

EXPR-7 The binders of a reported value are reported unless they write a type.

EXPR-8 A closure with no written return type is reported when its expression body, or the value of one of its `return` statements, is reported. The compiler does not infer `void` for it.

EXPR-9 An expression that ends in none of these states is a defect of the compiler. The compiler reports `I011W` at the expression, and then the internal error `I003E`.

EXPR-10 A value is required in each of these places:

a. An initializer, an argument or an operand.

b. The operand of a cast, or a value that is converted.

c. A returned value, or the value of an expression body.


EXPR-11 In a place of EXPR-10, an expression that denotes a type is `SC094E` with the message `'P' is a type, not a value`. On the name of a record, a fix-it adds `()`.

EXPR-12 In a place of EXPR-10, an expression that denotes a module or a namespace is `SC094E` with the message `'m' is a module, not a value`.

EXPR-13 In a place of EXPR-10, `typeof x` is `SC271E`.

EXPR-14 The name `cxx` alone is `R053E`.

EXPR-15 An expression is unknown only when its type cannot be named. A dependent type that can be named is a type.

EXAMPLE: In a generic body, `Cell<T>{ x: v, n: 0 }` has the type `Cell<T>`.

EXPR-16 For an initializer of such a dependent type, the compiler looks the fields up on the declaration of the record. It types each value against the field as read through the arguments of the head.

EXPR-17 For an initializer of a dependent type, the instance decides convertibility when either side is dependent.

EXPR-18 The call form follows the same rules: `Box<T>(p)` in a generic body has the type `Box<T>`. KS-TYP-0001 1.0-w01 3.3.6 states how the compiler chooses its constructor.

EXPR-19 Among the named forms, only a head with no record behind it is unknown, such as `T::Inner` on an unbounded `T`.

#### 3.1.2 Expected type

EXPR-20 An expected type flows into an expression only where the expression uses it. These expressions use it:

a. A literal and `null`.

b. An aggregate, named or anonymous initializer.

c. A closure.

#### 3.1.3 Literals

The language reference states the language rules for literal inference (primitives, "Literal inference").

EXPR-21 A function that is named where a value of its result type is expected is an error when a call of it needs no arguments. The error suggests the call.

EXPR-22 A literal is untyped until the program assigns it. The compiler tries the expected type first, and checks the fit at the literal.

EXPR-23 With no expected type, an integer literal is the first of `i32`, `i64` and `i128` that holds it. A literal that none of them holds is too large without a suffix.

EXPR-24 A leading `-` is part of the fit of a literal.

EXPR-25 A literal fits a float type when its rounded value is finite. At `f16`, `70000` is `SC075E`, and `65519` rounds to `65504` and fits.

EXPR-26 The compiler does not check the fit of a literal at `f256` and `f512`. At the `f8` formats, a literal that is too large saturates or becomes an infinity.

EXPR-27 The compiler rounds a literal once, from its digits, to the type at which the program uses it.

EXPR-28 A literal that rounds to zero is `SC490W`, with the rounded value and a fix-it.

EXPR-29 The compiler does not report an integer literal that is not exact at its float type.

EXPR-30 A literal with a suffix has the type of its suffix. The suffixes are `iN` and `uN`, `usize` and `isize`, `fN` and `bf16`.

EXPR-31 A float suffix on an integer body, as in `5f32`, makes that float. Any other suffix is `SC074E`.

EXPR-32 Against a parameter, an untyped literal ranks Exact for any type that it fits. The literal takes the type and is not converted.

EXPR-33 Non-negative builtin integer arithmetic over untyped literals ranks as one literal of the folded value.

EXAMPLE: The argument of `ArenaAllocator(256 * 1024)` is such arithmetic.

EXPR-34 A literal inside a call that returns its own generic parameter, as in `id(1)`, reaches an overload set as the result of that call. It competes only among the candidates of its kind, which is integer without `char`, or floating.

EXPR-35 For a literal of EXPR-34, the number of candidates of its kind decides the call:

a. The program calls a single candidate.

b. Two or more are `SC064E`, except that `f64` wins among the floating ones.

c. With none, the call keeps the type that it deduces.


EXPR-36 As an argument, a construction such as `Box(7)` is tried at the parameter type of each candidate when a literal alone decides its type arguments. The rule also covers a generic call whose result is more than its type parameter alone.

EXPR-37 When two or more candidates take an argument of EXPR-36, the call is `SC064E` and names them. The candidate at the default type of the literal counts too.

EXPR-38 A typed argument decides its own type.

EXPR-39 At a dependent parameter of a Kairo function, an untyped literal deduces nothing when another argument deduces the parameter. The literal takes the deduced type, on either side of that argument.

EXPR-40 An imported template deduces from a literal by the rules of C++.

EXPR-41 A byte string literal has the type `[const u8;]`, whatever type is expected. No C string parameter takes it.

EXPR-42 In an eval context, a byte string literal is `SC116E`.

EXPR-43 A range literal `a..b` whose bounds are integer literals takes its element type from the expected type.

EXAMPLE: The argument of `v.drain(0..2)` is a `Range<usize>`, because the parameter is one.

EXPR-44 The open forms `a..` and `..b` are valid where a `RangeFrom` or a `RangeTo` is expected.

EXPR-45 A bound that has a type of its own decides the type of the range.

#### 3.1.4 List literals

EXPR-46 A `[...]` literal takes its type from its target, as a scalar literal does. The target is one of these:

a. An array `[T; N]`, where the count of the elements is `N`.

b. A slice `[T;]`.

c. A vector `[T]`.


EXPR-47 With no container target, a `[...]` literal is a `[T; N]` over the join of its elements.

EXPR-48 An empty literal with no target is an error, as `null` is.

EXPR-49 A repeat literal `[x; n]` is the list literal of `n` elements that are each the expression `x`. The program evaluates `x` once for each element, in index order.

EXPR-50 Where `x` in `[x; n]` is a place, each element is a copy of it, so its type shall be Copyable (`SC408E`).

EXPR-51 In the declaration of a local, a run-time count builds a runtime array or, with a vector as the target, a vector.

EXPR-52 A slice argument and the initializer of a global take no run-time count (`SC116E`).

EXPR-53 A literal of a slice type is a lifetime error (`SC082E`) in each of these positions:

a. A returned or yielded value, or an expression body.

b. The right side of `=`.

c. A field default or a parameter default.

d. The value of a field of slice type in an initializer.


RATIONALE: These positions have no scope in which the backing array could live.

#### 3.1.5 List, set and map literals as arguments

EXPR-54 In argument position, the compiler ranks a list literal by its shape, and types it after it selects the overload.

EXPR-55 Against `[T; N]` with a matching count, a list literal ranks as its worst element does.

EXPR-56 Against a slice and against a vector, a list literal is Converted. The two are unordered, so those two overloads alone are ambiguous.

EXPR-57 Against a dependent parameter, the compiler joins the elements of a list literal. The literal is an array, a slice or a vector by the shape of the parameter.

EXPR-58 The compiler defers a set literal and a map literal in argument position in the same way as a list literal.

EXPR-59 A set literal takes a set parameter, and `{}` takes a map parameter as well. A map literal takes a map parameter.

EXPR-60 The compiler ranks each element, key and value of the literal against the element, key and value type of the parameter. The literal ranks as its worst element does.

Overloads that differ only in the width of an integer key or element are therefore ambiguous for a set or a map literal.

EXPR-61 Against a dependent parameter, the compiler joins the elements of a set, and the keys and the values of a map separately.

EXPR-62 Only the instance resolves some calls, such as a call beside a forwarded pack. In such a call, the compiler types a list, set or map literal with the parameter at its place when both of these hold:

a. Every candidate has one parameter at that place.

b. The literal is viable against that parameter, as a range literal is.


EXPR-63 Where EXPR-62 does not apply to a literal of such a call, the compiler types the literal with nothing expected.

#### 3.1.6 Vectors from slices and arrays

EXPR-64 The conversion from `[T;]` to `[T]` is not implicit, because it allocates.

EXPR-65 The cast `s as [T]` on a `[T;]` or a `[const T;]` is the `op as` of the slice. It makes a new vector that holds a copy of each element.

EXPR-66 The compiler checks the clause `requires T impl Copyable` of this `op as` at the cast (`SC153E`).

EXPR-67 A cast of a slice to a vector of other elements is `SC027E`.

EXPR-68 An array `[T; N]` has no conversion to a vector, and `a as [T]` is `SC027E`. The owning copy is `a.to_vec()`.

#### 3.1.7 Fixed arrays

EXPR-69 A fixed array `[T; N]` is a C array. These rules state what a program cannot do with it, and the form that it takes:

a. The program cannot copy it. A list literal initializes it, or `s as [T; N]` builds it in place.

b. The program cannot assign it.

c. The program cannot pass it by value. The parameter is `const` or `@inout`, or takes a slice.

d. The program cannot return it. The function returns a `[T]`, or fills an `@inout` parameter.


EXPR-70 A fixed array can be a local, a field, a literal, a `const` or `@inout` parameter, and what a slice views.

EXPR-71 The members of a fixed array are those of its slice view (see KS-TYP-0008 1.0-w01 3.1.5).

EXPR-72 An array whose length is a run-time value follows the same rules, with the exceptions in KS-TYP-0003.

EXPR-73 A fixed array and a runtime array bind to each other only through `as` (`SC414E`). A fixed array for a runtime array parameter is the one exception.

#### 3.1.8 Tuple literals

EXPR-74 A tuple literal converts element by element where it meets an expected tuple of its arity. The places are an initialization, an assignment, a `return`, a `yield` and an argument.

EXPR-75 In a conversion of EXPR-74, the compiler checks each element against the expected element as an initialization of its own. The literal then has the expected type.

EXPR-76 A tuple value that is not a literal converts to nothing (`SC028E`). A tuple that the program first holds in a local is such a value.

EXPR-77 An element of an argument tuple literal can have no type of its own. The compiler then ranks the literal element by element against the tuple parameter of each candidate. The literal takes the type of the chosen parameter.

EXAMPLE: The call `f((null, 2))` is valid for `(i32?, i32)`, and `f((1, 2))` is valid for `(u8, i64)`.

EXPR-78 The elements that have no type of their own are `null`, an untyped number and a list literal.

EXPR-79 The element types of a tuple literal are unqualified.

#### 3.1.9 Dotted variants and variant construction

EXPR-80 The forms `.V` and `.V { .. }` take their enum from the expected type, as a `.V` pattern takes it from the scrutinee. The compiler looks through a reference, constness and a nullable.

EXPR-81 The dotted form `.V` is `SC123E` in each of these cases:

a. No type is expected.

b. The expected type is not an enum.

c. The enum has no variant `V`.


EXPR-82 Against a bare generic parameter, `.V` is unknown, with no diagnostic of its own.

EXPR-83 As an operand of an operator on a checked parameter that has no bound at all, `.V` is `R051E`, the error that `t == u` gets.

EXPR-84 As an operand of an operator on a `: type` parameter, `.V` is left to the instance.

EXPR-85 In argument position, the compiler defers `.V` as it defers a literal. The form is Exact against a parameter whose enum has that variant, and matches nothing otherwise.

EXPR-86 A dependent parameter deduces nothing from `.V`, so `f(.A)` against `fn <T> f(x: T)` has no viable candidate.

EXPR-87 The compiler checks a variant construction field by field. The construction shall give every field of the payload exactly once.

EXPR-88 A variant of an ADT with no payload that is named as a value, as in `Opt::None`, is a construction too.

#### 3.1.10 Calls

EXPR-89 A callee has the meaning that table 2 in 3.1.10 gives for its form.

TABLE 2. Calls

| Callee | Meaning |
|---|---|
| a name | a function, an overload set, a type or a `fn` value |
| a chain | a method or set with its receiver, a type, a `fn` value |
| anything else | a `fn` value |

EXPR-90 A call whose callee is a type is a constructor call.

EXPR-91 A callee that is neither a name nor a chain shall be a `fn` value.

EXPR-92 A type with no constructor is default-constructed when it is called with no arguments.

EXPR-93 The compiler types the arguments before resolution, except the deferred ones. The deferred arguments are untyped literals, list, set and map literals, and `.V`.

EXPR-94 The compiler ranks a deferred argument by its shape, and types it after resolution.

EXPR-95 The type of a call is the declared return type of the callee. A function that is declared `-> !` never returns.

EXPR-96 The compiler infers the return type of a function with an expression body and no annotation on demand.

EXPR-97 The callee of an allocation attribute is an overload set of the library function (see KS-SYN-0004 1.0-w01 3.1.4). The type of the operand chooses from it.

EXPR-98 The diagnostics of an allocation attribute name the attribute as written, such as `@alloc`.

EXPR-99 An unqualified call gets argument-dependent lookup over its arguments (see KS-TYP-0008 1.0-w01 3.1.7), unless ordinary lookup found a method.

EXPR-100 A class is abstract when it has a pure virtual method that it and its bases leave without an override. The construction of an abstract class is `SC249E`, with the note `SC249N` at the method.

EXPR-101 A pointer to an abstract class is valid.

EXPR-102 The default parameters of a closure belong to the binding and not to its `fn` type, so a `fn` value carries none.

EXPR-103 A call through a local that a closure literal initializes takes the defaults of the literal for the trailing arguments that it omits. The call takes only literal defaults.

EXPR-104 The defaults of EXPR-103 apply only while the variable cannot hold another function. One of these shall hold:

a. The variable is `const`.

b. Nothing in its function assigns the variable, takes its address or captures it by pointer.


EXPR-105 A global that is not `const` never meets EXPR-104.

EXPR-106 A call that omits an argument without a default from EXPR-103 and EXPR-104 is `SC099E`.

#### 3.1.11 Fixed arrays and const types in generic calls

EXPR-107 A by-value parameter whose declared type is generic, as in `fn <T> f(a: T)`, is `SC045E` at the argument when a call binds it to a fixed array.

EXPR-108 The parameters `const a: T` and `@inout a: T` take a fixed array in place.

EXPR-109 A call can bind a type parameter to a fixed array by deduction. It is `SC083E` at the argument, with a note at the copy, when the body of the callee does one of these:

a. It copies a value of exactly that parameter.

b. It returns a value of exactly that parameter by value.


EXPR-110 A call can bind a type parameter of the callee to a const type by deduction. It is `SC071E` when the body of the callee writes a place of exactly that parameter. The error stands at the argument that deduces the parameter, with a note at the write.

EXPR-111 For EXPR-110, these are the writes:

a. An assignment, `++` or `--`.

b. The operator `&` on a subscript of a slice or a vector.

c. The `@inout` marker.


EXPR-112 Under EXPR-110, a body that only reads the place is valid.

EXPR-113 A parameter of a generic record is bound by its instance and is not part of EXPR-109 and EXPR-110. A constructor that initializes a const field is therefore valid.

EXPR-114 A copy inside a callee of the body of EXPR-109 belongs to the check of that inner call.

#### 3.1.12 Chains

##### 3.1.12.1 Types of the steps

EXPR-115 A step of a chain has the type that table 3 in 3.1.12.1 gives for what it binds.

TABLE 3. Types of the steps

| A step that binds | Has the type |
|---|---|
| a field, a variable, a parameter | the declared type, read through the receiver |
| a variant | the enum |
| a method or an overload set | none |
| a nested type or an alias | it denotes the type |
| `.0` | the element of the tuple |

EXPR-116 A step that binds a field, a variable or a parameter is an lvalue, except a field of a temporary.

EXPR-117 A step that binds a method or an overload set is legal only as a callee.

##### 3.1.12.2 Constness through a chain

EXPR-118 A field, a tuple element or an array element of a const object is const, at any depth of a chain of `.` and `[]`.

EXAMPLE: The places `c.inn.w`, `t.0` and `arr[0].w` are such chains.

EXPR-119 The object of EXPR-118 is const when it is one of these:

a. A `const` or `eval` binding.

b. The `self` of a `const self` method.

c. The pointee of a `*const T`.


The `const` bindings include a local, a parameter, a global, a `static const`, a `for const x` binder and a const capture of a closure.

EXPR-120 A write to a const place of EXPR-118 is `SC071E`. The message names the root, as in `cannot assign to a field of 'c': 'c' is const`, with a fix-it to `var`.

EXPR-121 The message of that `SC071E` uses these words for the other cases:

a. For an element, `an element of 'c'`.

b. For a compound assignment, `cannot update`.

c. For `++` and `--`, `cannot increment or decrement`.

d. For a write through a pointer, `'pc' points to const`.


EXPR-122 A call of a method that is not `const` on a const place of EXPR-118 is `SC063E`.

EXPR-123 For a const field `v`, `&c.v` is a `*const`, and is `SC028E` where a `*T` is required.

EXPR-124 A `mutable var` field is not made const, and a program can write it.

EXPR-125 A step through `->` reads the constness of the pointee, so constness does not pass through a pointer. What a pointer field of a const object points to stays writable.

##### 3.1.12.3 Fields of a temporary

EXPR-126 A field step through `.` on a temporary gives a temporary as well. The temporary is the result of one of these:

a. A by-value call.

b. A by-value `op []`.

c. A brace initializer.

d. A field of any of the others in this list.


EXPR-127 A write form does not bind to a temporary of EXPR-126. The operator `=`, a compound assignment and `++` or `--` are `SC071E` (`not assignable`).

EXPR-128 The operator `&` on a temporary of EXPR-126, and so an `@inout` argument, is `SC069E`.

EXPR-129 A step through `->`, a static that is named through a type, and every step on an lvalue object are lvalues.

EXPR-130 These rules do not affect a method call on the temporary itself.

##### 3.1.12.4 Safe access and callables as values

EXPR-131 The operator `?.` looks through the nullable and wraps the result again (see KS-TYP-0002 1.0-w01 3.2.5).

EXPR-132 A callable has no type, with two exceptions that are `fn` values:

a. A unique function that is not a method, named as a value.

b. A generic function that is named with every type argument written, as in `pick<i32>`.


EXPR-133 A generic function that is named short of its arguments, where the value converts to a `fn` type, is the instance that the type deduces.

EXPR-134 The target of EXPR-133 and EXPR-137 is a declared variable, an assignment, a `return`, an argument, or a type alias of these types.

EXPR-135 As an argument to a parameter that names the generic parameters of the callee, such a generic function deduces nothing. The parameter type, at what the other arguments deduce, picks the instance.

EXPR-136 When the other arguments deduce no type for that parameter, the call has no viable candidate.

EXPR-137 Where a `fn` type is the target, an overload set is the one member whose type converts to it. The compiler prefers a non-generic member to a generic one.

EXPR-138 A C++ function template or a C++ overload set can be an argument or operand for a parameter of a raw function pointer type. The type picks the member, which is one of these:

a. A non-template member of exactly that type.

b. A template member whose arguments deduce from the type to exactly that type.


NOTE: These are the rules of C++ in the sections `[over.over]` and `[temp.deduct.funcaddr]` of its standard.

EXPR-139 A member for EXPR-138 is `SC094E` when no member or more than one fits.

EXPR-140 The rules EXPR-137 and EXPR-138 hold in every value position. An argument and an arm of a value-producing `if`, `match` or `try` are such positions.

EXPR-141 A C or C++ overload set is picked only at a raw `unsafe fn` target.

EXPR-142 A callable is `SC094E` in a value position in each of these cases:

a. No member of the set converts to the target.

b. Two members of one kind convert to the target.

c. The callable is a method.

d. The callable has no `fn` target.


EXPR-143 A chain whose base is a callable with no type is `SC100E` with the message `cannot access a member of a function`.

##### 3.1.12.5 Dependent heads and generic instances

EXPR-144 Names that a chain reaches through a dependent head, such as `T::Item` or `x.f()` on a bounded `T`, follow the bounds (see KS-GEN-0003 1.0-w01 3.3).

KS-GEN-0002 1.0-w01 3.1.6 specifies the member types of a generic instance.

#### 3.1.13 Operators

##### 3.1.13.1 Arithmetic and shifts

EXPR-145 Builtin operators on primitives follow the operator table of the conversion lattice in the language reference, so `u32 + i32` is an error.

EXPR-146 A shift types its right operand on its own. A compound assignment converts only its right operand.

EXPR-147 Integer arithmetic wraps at the type of the expression.

EXPR-148 The program evaluates operands from left to right.

EXPR-149 A shift takes its count modulo the register width of the type. The register width is the first of 32, 64 and 128 bits that holds the type. For a wider type, it is the width of the type.

EXPR-150 The program does the shift at the width of EXPR-149 and truncates the result. For `u8`, a run-time count of 9 gives 0, and a run-time count of 33 shifts by 1.

EXPR-151 A signed `>>` of a narrow type fills with the sign.

EXPR-152 A constant count that is negative or not less than the width of the type is `SC262E`.

EXPR-153 The flag `-Wshift-count-unproven` reports `SC241W` on ARM32 for each shift in user code whose count is not proven to be in range.

EXPR-154 An integer `/`, `%`, `/=` or `%=` whose divisor is 0 at compile time is `SC470E` at the divisor. The divisor is one of these:

a. A divisor that folds to 0, with a note at the constant that it names.

b. A `sizeof` of a zero-sized type.


A literal, a `const` or `eval` value, and arithmetic over these can fold to 0.

EXPR-155 In a generic, the compiler judges `sizeof T` at each instance. The error `SC470E` names the instance, with a note at the use that made it.

EXPR-156 Code that a type fact rules out for the instance reports no `SC470E`. These are the two cases:

a. The branch of an `if`, a value `if` or an `eval if` whose condition is false for the instance.

b. The statements after an `if` whose taken branch does not fall through.


EXPR-157 For EXPR-156, the compiler decides the condition `sizeof T == 0`, because the size of a zero-sized type is 0 bytes.

EXPR-158 A divisor that only the run time knows crashes on 0 (see KS-ERR-0001 1.0-w01 3.7).

EXPR-159 A float divided by 0 is an infinity or a NaN.

EXPR-160 The value of `MIN / -1` is `MIN`, and the value of `MIN % -1` is 0.

EXPR-161 A cast of an integer of 32 bits or more to `bf16` rounds once, so the run-time result equals the compile-time result on every target.

EXPR-162 Operators of imported C++ types keep the semantics of C++.

EXPR-163 The operators `%` and `%=` require integer operands (`SC067E`).

EXPR-164 The type `byte` takes `<<`, `>>`, `<<=` and `>>=` with an integer count. The result is a `byte`, shifted as an unsigned 8-bit value.

EXPR-165 For a shift of EXPR-164, the count has these limits:

a. A count that is not an integer is `SC067E`.

b. A constant count of 8 or more is `SC262E`.

c. A run-time count from 8 to 31 gives 0.


EXPR-166 Every other arithmetic operator on `byte` is `SC067E`.

##### 3.1.13.2 Result types of operators

EXPR-167 A builtin comparison is `bool`, and a builtin `<=>` is `Ordering`.

EXPR-168 A declared comparison, `op <=>` included, can return any type. A use of it has the declared result.

EXPR-169 Where a `bool` is read, a comparison with a result that is not `bool` is `SC084E` or `SC067E`, with a note at the operator. The places are a condition, `&&`, `||`, `!` and a constant pattern.

EXPR-170 A comparison on imported C++ operands has the declared result type of the C++ operator.

EXPR-171 In a body that is checked per instance (`: type`), a comparison is `bool` when both of these hold:

a. Each operand is a builtin value or a call that is bound to one member function with a builtin result.

b. The types of the operands unify.


EXPR-172 In such a body, any other comparison with an operand that is typed only per instance has the type of the instance.

RATIONALE: An imported operator can return another type.

EXPR-173 The operator `??` on a `T?` joins the inner type with the right operand (see KS-TYP-0002 1.0-w01 3.2.4).

EXPR-174 The operator `^^` on primitives needs an integer exponent.

EXPR-175 The expression `*p` gives the pointee as an lvalue.

##### 3.1.13.3 The address of a place

EXPR-176 The operand of `&x` shall be an lvalue. The result is a `*T`, or a `*const T` for a const place.

EXPR-177 The expression `const &x` gives a `*const T`, whatever the constness of `x`.

EXPR-178 The form `const &x` is never the `@inout` marker, so an `@inout` parameter is not viable for it. At the `@inout` position of a `fn` value, it is `SC097E`, with a fix-it that deletes `const`.

EXPR-179 The expression `unsafe const &x` is an `unsafe *const T`.

EXPR-180 The form `const &` of a type, a module or a function gets the error that a plain `&` gets (`SC094E`, `SC069E`).

EXPR-181 Where a plain `&x` of type `*T` converts implicitly to a pointer to const, `SC310W` asks for `const &x`, with the fix-it.

EXPR-182 The warning of EXPR-181 is on by default, and `-A SC310W` silences it.

EXPR-183 The compiler does not give the warning of EXPR-181 in these cases:

a. The `@inout` marker.

b. The form `unsafe &x`.

c. An `&` that a macro body wrote.

d. An `&` of a temporary.

e. Library code.

##### 3.1.13.4 Operators on pointers

EXPR-184 The expressions `p + n` and `p - n` with any integer `n` are builtin on both kinds of pointer.

EXPR-185 The expression `p - q` is an `isize`, and is for raw pointers only.

EXPR-186 The operators `<`, `<=`, `>` and `>=` compare two pointers of one type.

EXPR-187 Arithmetic on a pointer to `void` is `SC067E`. The difference `p - q` over a zero-sized pointee is `SC404E` (see KS-TYP-0007 1.0-w01 3.6).

##### 3.1.13.5 Operands that are not primitives

EXPR-188 For operands that are not primitives, the candidates of an operator are these, in one set:

a. The members and the extensions of the left operand.

b. The free operator functions that argument-dependent lookup finds in the modules of the type of either operand.

c. The free operators at the top level of the file that declares the record (see KS-TYP-0008 1.0-w01 3.1.7).

d. The functions that unqualified lookup finds at the use, and the hidden friends of the C++ class of either operand.


EXPR-189 The compiler ranks members and free functions together, so a tie between them is ambiguous.

##### 3.1.13.6 Dependent operands

EXPR-190 The expression `x in y` where `y` has a dependent type binds to the `op in` of `y`, as on a concrete record.

EXPR-191 A generic class that declares no `op in` is `SC066E` at the definition, as a concrete class is.

EXAMPLE: The message is `'in' needs an 'op in' on 'Bag<T>' taking a 'T'`.

EXPR-192 A container whose only `op in` is the iteration form is `SC063E` at the definition, as a concrete one is. The iteration form takes no `x`.

EXPR-193 A binary operator whose left operand is a dependent record binds to a viable operator that the record itself declares. It has the declared result type.

EXPR-194 An operator from an extension or a free function on a dependent record stays deferred, and the backend resolves it for each instance.

##### 3.1.13.7 Derived comparisons

EXPR-195 A record that declares some comparisons has these derived ones:

a. The operator `!=` comes from an `op ==` that returns `bool`.

b. The operators `<`, `<=`, `>` and `>=` come from an `op <=>` that returns `Ordering`.

c. The operators `==` and `!=` come from `op <=>` when no `op ==` answers.


EXPR-196 An operator with another result derives nothing. The comparison is then missing (`SC066E`, with a note at the operator).

EXPR-197 Item c of EXPR-195 is a rule of Kairo and never applies to an imported record.

EXPR-198 A comparison that a type declares beside an `op <=>` wins every use. `SC202W` warns that it shadows the derived one.

##### 3.1.13.8 Equality of ADT values

EXPR-199 The operators `==` and `!=` on two values of one ADT enum with no `op ==` compare variants and not payloads.

EXPR-200 A nullable ADT operand keeps builtin equality.

EXPR-201 Two instances of one generic enum have no `==`.

##### 3.1.13.9 Operands that take their type from context

EXPR-202 An operand that takes its type from context takes the type of the other operand, on either side. Such an operand is one of these:

a. An untyped scalar literal.

b. The literal `null`, or `&null`.

c. A list literal.

d. A dotted variant `.V`.


EXAMPLE: The expressions `1 + b`, `[1, 2] == a` and `.North == d` work as their mirrors do.

EXPR-203 The rule EXPR-202 changes only the order of typing. The program still evaluates the operands from left to right.

EXPR-204 The result of a shift has the type of its left operand. A literal left operand therefore takes the expected type, and otherwise the type of an integer count.

EXAMPLE: The expression `1 << 4u8` is a `u8` shift.

EXPR-205 Two untyped number literals take the wider of their two defaults, in either order. An integer literal beside a float literal takes the default of the float.

EXPR-206 The arms of an `if`, a `match` or a `try` that are all untyped literals join in the same way.

EXPR-207 The operands of a shift keep their defaults, so `1 << 4` is an `i32`.

EXPR-208 The comparison `.A == .B` is `SC123E`.

EXPR-209 The rule EXPR-202 does not cover `in`.

#### 3.1.14 Lane vectors

EXPR-210 The rules of this clause type a lane vector or a mask (see KS-TYP-0005 1.0-w01 3.1.10), and no overload does.

EXPR-211 A `[...]` literal with exactly one element for each lane is a lane vector where one is expected. The compiler types each element against the lane type.

EXPR-212 A `[...]` literal with another count of elements for a lane vector is `SC421E`.

EXPR-213 A mask takes `bool` elements.

EXPR-214 In overload ranking, the literal of EXPR-211 is converted, never exact.

EXPR-215 A lane vector has no call form `V(...)` and no constant pattern.

EXPR-216 The expression `v[i]` is the builtin element access. It has the lane type for a vector and `bool` for a mask.

EXPR-217 A program can assign to `v[i]` on a mutable place. An assignment on a `const` vector or a temporary is `SC071E`.

EXPR-218 The index of a lane has these limits:

a. A constant index that is outside the count is `SC291E`.

b. A negative constant index is `SC075E`.

c. The program checks a variable index against the count at run time.


EXPR-219 A lane has no address.

EXPR-220 A binary operator takes two operands of one lane vector type. The result is that type or, for a comparison, a mask of the lane width and count.

EXPR-221 The operator set of a lane kind is the scalar set without these:

a. The integer `/` and `%`.

b. The float `%`.

c. Every bitwise operator on floats.


EXPR-222 A mask takes the operators `&`, `|`, `^`, `~`, `==` and `!=`.

EXPR-223 For an operator on a lane vector, these operands are errors:

a. A different lane vector type is `SC066E`, with an `as` fix-it where the conversion exists.

b. A scalar beside a vector is `SC066E`, with a fix-it that splats it.

c. An operator that the lane kind lacks is `SC067E`.


EXPR-224 The count of `<<` and `>>` is an integer lane vector of the same lane width and count, or any scalar integer. A scalar shifts every lane by one count.

EXPR-225 A mask where a `bool` is read is `SC084E`.

EXPR-226 The cast `as` converts for each lane by the scalar rules between these types:

a. Two lane vectors of one count.

b. A mask and an integer lane vector of the same count, in both directions.

c. Two masks of the same count.


EXPR-227 A cast between a mask and a float lane vector is `SC027E`, and so is any other pair that EXPR-226 does not list.

EXPR-228 No implicit conversion to or from a lane vector or a mask exists.

EXPR-229 The form `__builtin_bitcast` reinterprets between two types of equal size. Both are lane vectors, or one is a lane vector and the other is another trivially copyable type.

EXPR-230 The form `__builtin_bitcast` takes no mask.

EXPR-231 Each `__builtin_simd_` form has a result type that its name fixes and operand rules that its table row fixes. Every operand is exactly the type of the form, with no implicit conversion.

EXPR-232 For a `__builtin_simd_` form, each of these is an error with a note:

a. A lane kind that the form does not take.

b. A wrong count of operands.

c. A shuffle index that is out of range or that EXPR-233 does not cover.

d. A lookup whose index is not the integer lane vector of the same width and count.

e. A type argument that is not a type that the form takes.


EXPR-233 A shuffle index shall be an integer constant that the compiler computes itself. Such a constant is one of these:

a. A literal.

b. An `eval` constant that the compiler can fold.

c. A generic value parameter.

d. Arithmetic over the others in this list.


EXPR-234 Where the type argument of a form is or contains a type parameter, the compiler types the form from its result at the definition. It checks the operand rules at each instance.

#### 3.1.15 Operators on builtin records

##### 3.1.15.1 Records of the builtin library

EXPR-235 The types `[T]`, `{T}`, `{K: V}`, `[T;]` and `string` are records of the builtin library (see KS-TYP-0005 1.0-w01 3.1.9).

EXPR-236 Every operator on such a record resolves as on any user type, from its own members and those of its extensions, bounds and generic instances.

##### 3.1.15.2 Iteration

EXPR-237 A loop `for x in c` asks for the `op in (self) -> yield T` of the record first.

EXPR-238 A containment form `op in (self, x)` is not an iteration form.

EXPR-239 The compiler resolves the iteration form on the constness of the iterable. A const iterable takes `op in (const self)`.

A const iterable is a const binding or parameter, or a field through `const self`.

EXPR-240 A loop over a const iterable is `SC063E` when the type has only `op in (self)`. The note says `'op in' is not const; it cannot be called on a const object`.

EXPR-241 Over a mutable object, what the loop does picks the form:

a. A loop with a mutable pointer binder takes `op in (self)`. Such a binder is `*x` or `unsafe *x`, also in a list.

b. Every other loop takes `op in (const self)` when the type declares one, and `op in (self)` when it does not.


EXPR-242 A loop through `op in (const self)` only reads its iterable (see KS-MEM-0002 1.0-w01 3.1.15).

EXPR-243 A type can declare both `op in (self)` and `op in (const self)`. The two shall yield one form (`SC299E`).

EXPR-244 The yield that the selected form declares decides the binders, as table 4 in 3.1.15.2 lists.

TABLE 4. Iteration

| `op in` | Binders |
|---|---|
| `(self) -> yield T` | `for x` |
| `(const self) -> yield T` | `for x`, `for const x` |
| `(self) -> yield *T` | `for x`, `for *x` |
| `(const self) -> yield *T` | `for x`, `for const x`, `for const *x` |
| `(self) -> yield unsafe *T` | `for unsafe *x` |
| `(const self) -> yield unsafe *T` | `for unsafe *x`, `for const unsafe *x` |
| `-> yield (A, B, ...)` with a pointer element | a binder list, one binder for each element |

EXPR-245 Over a yielded `*T`, the binder `x` is a copy of the pointee and `*x` is the yielded pointer. Through `op in (const self)`, `const *x` is a `*const T`.

EXPR-246 A yield of `*const T` reads as the `const self` row of table 4 in 3.1.15.2, through either form.

EXPR-247 A tuple whose elements are all values is a value yield.

EXPR-248 For a yielded tuple with a pointer element, the compiler reads each element as declared. Each binder follows table 5 in 3.1.15.2, and EXPR-245 states what it holds.

TABLE 5. Iteration

| Element | Through `op in (self)` | Through `op in (const self)` |
|---|---|---|
| `T` | `x` | `x`, `const x` |
| `*T` | `x`, `*x` | `x`, `const x`, `const *x` |
| `*const T` | `x`, `const x`, `const *x` | `x`, `const x`, `const *x` |
| `unsafe *T` | `unsafe *x` | `unsafe *x`, `const unsafe *x` |

EXPR-249 The binder `_` takes any element.

EXPR-250 A lone binder over a tuple with a pointer element is `SC298E`, and a lone `_` is valid.

RATIONALE: Nothing says whether a lone binder is the tuple of pointers or a copy of what they point at.

EXPR-251 A binder list of another arity than the tuple is `SC042E`.

EXPR-252 Every other binder that its row does not allow is `SC298E`. The error names the spellings that the form takes, with a note at the `op in` and a fix-it to the nearest one.

EXPR-253 The binder rules of EXPR-244 apply only to a loop over the `op in` of a record. They do not apply to a loop over a generator value, an array, a slice, a range or a C++ range.

EXPR-254 The builtin containers follow the same rules. They declare these forms:

a. The vector `[T]` declares `op in (self) -> yield *T` and `op in (const self) -> yield *const T`.

b. The set `{T}` declares only `op in (const self) -> yield *const T`, because its elements are keys.

c. The map `{K: V}` declares `op in (self) -> yield (*const K, *V)` and `op in (const self) -> yield (*const K, *const V)`.


EXPR-255 A key of a map is never writable through iteration.

EXPR-256 Over a C++ range, a `*x` binder points to const when the element is a const lvalue.

EXPR-257 An element of a C++ range that is a temporary is copied, and the binder points at the copy.

EXPR-258 Over a generator that the loop calls directly as the iterable, `x` points to const unless every `yield` of the generator names a mutable lvalue.

EXPR-259 The rule EXPR-258 covers a generator that is declared after the loop, generic or not, and an extension member.

EXPR-260 In a generic body, a yield whose place only the instance knows reads as const.

##### 3.1.15.3 Subscripts

EXPR-261 A subscript `c[i]` on a vector, a map or a string resolves among the `op []` that the type declares.

EXPR-262 Arrays, tuples and pointers have the builtin element access.

EXPR-263 The receiver of a subscript keeps the constness of the object, so a const container offers only its `const self` `op []`. An `op []` with only `self` on a const object is `SC063E`, whose note says `'op []' is not const`.

EXPR-264 An element of a const array, vector or map is a const place. A slice keeps the constness of its own elements.

EXPR-265 A write to an element of a const container is `SC071E`, which names the container. The address `&cb[i]` of such an element is a `*const T`.

EXPR-266 An element of a string is no place: `s[i]` is a temporary `char`. A write to it is `SC071E` and its address is `SC069E`, whether or not the string is const.

EXPR-267 An imported C++ `operator[]` is a place only when it returns a reference. A by-value result is a temporary.

EXPR-268 For a by-value result of a C++ `operator[]`, a write, `+=` and `++` are `SC071E`, and `&c[i]` is `SC069E`.

##### 3.1.15.4 The split subscript

EXPR-269 A type that declares `op []=` has two subscript forms. The operator `op []` is the read form, and `op []=` is the place form.

EXPR-270 What a use does decides which form it calls, and the return type never does.

EXPR-271 A write takes the place form. On a const container, it is `SC071E`. These are writes to `x[i]`:

a. The left side of `=` or of a compound assignment.

b. The operand of `++` or `--`.

c. The container of either, reached through a field, a tuple index or a nested subscript, as in `x[i].a = v`.


EXPR-272 The forms `&x[i]`, `for *e in x[...]` and `var t = a[i..j]` take the place form on a mutable container. They take the read form on a const container, or where a `*const T` is the target.

EXPR-273 `SC281W` warns when the program only reads the `t` of the last form of EXPR-272.

EXPR-274 A method receiver `x[i].m()` and a `for` iterable take the place form on a mutable container only when the chosen method or `op in` takes `self`.

EXPR-275 Every use that EXPR-271, EXPR-272 and EXPR-274 do not cover reads, a call argument included.

EXPR-276 A range subscript of a mutable container is `[const T;]` as an argument, and a `[T;]` parameter refuses it (`SC063E`). The note of the candidate suggests `var s: [T;] = v[a..b]`, which binds the place form first.

EXPR-277 A read through a type that declares only `op []=` is `SC279E`.

EXPR-278 A type with no `op []=` has the single `op []`.

##### 3.1.15.5 The setter form of op []=

EXPR-279 An `op []=` with no return type is a setter.

EXPR-280 A setter store is a subscript that is the whole left side of a plain `=` that the program evaluates for effect only. An expression statement and the update of a `for` are such evaluations.

EXPR-281 On a container that is not const, a store of EXPR-280 calls a setter in each of these cases:

a. A setter is viable for the index and the value.

b. The type has no place form.


EXPR-282 The assignment of EXPR-281 is one call, and its type is `void`.

EXPR-283 A store of EXPR-280 that EXPR-281 does not cover is a write through the place form (see KS-TYP-0001 1.0-w01 3.1.15.4).

EXPR-284 Every other context selects among place forms only. A write with no place form is `SC355E`.

#### 3.1.16 Checked parameters

A checked parameter is a bare type parameter with no `derives` bound. KS-GEN-0002 1.0-w01 3.1.2 has the table for each construct.

EXPR-285 These uses of a value of a checked parameter bind only to the requirements of its bounds:

a. A binary, unary or compound operator, and `^^`.

b. The derived `!=`, the relational operators and `a + b`.

c. The operator `===`, the cast `as T` and a hole of an f-string.


EXPR-286 The compiler reads an `op as` requirement through the arguments of the bound that declares it. Under `T impl To<U>`, `x as U` has the `U` of the function itself.

EXPR-287 A use of EXPR-285 that no bound grants is an error at the definition and never deferred. It is `R051E` for an unbounded parameter, and `R025E` for bounds that do not declare it.

EXPR-288 A hole of an f-string is the exception to that rule. With no bound that grants a string, the compiler defers the hole.

EXPR-289 An instance whose value has no formatter fails at that instance (see KS-TLC-0017).

EXPR-290 A concrete value does not convert into a checked parameter. It is `SC028E` at the definition, with a note at the parameter. This covers a `return`, an initializer, an assignment, a field default and an argument.

RATIONALE: No bound converts a value to its parameter. A constructor requirement is a call, `A(b)`.

EXPR-291 Another argument can bind the `T` of a callee to a checked `U` of the caller. A literal at `T` is then refused in the same way, and the error is at `U`.

EXPR-292 A candidate that refuses a literal in this way keeps the lowest rank, so an overload whose parameter takes the literal still wins.

EXPR-293 The check EXPR-290 applies to a call on a receiver of a generic record, and reads the parameter at the arguments of the receiver.

EXAMPLE: The call `self.put(5)` is such a call when `put` takes the `T` of the record.

EXPR-294 A type parameter of the method itself still deduces from the argument.

EXPR-295 The check EXPR-290 does not apply to these:

a. A `: type` parameter or a C++ template parameter.

b. A source that is itself `T`, `*T` or `T?`.

c. A parameter that a `requires` clause equates with the type of the source.


EXPR-296 A checked parameter is never nullable.

EXPR-297 A pattern on a checked parameter other than a binder or `_` is an error.

EXPR-298 An element of a pack is the binding of `for x in xs` over `...xs: T`. It has the type of the pack and is the same checked parameter, with the bounds that every element meets.

EXPR-299 The compiler matches a generic ADT at dependent arguments, `Rep<T>`, against the variants of `Rep`.

EXPR-300 A call can bind an `impl`-bounded parameter of the callee to a checked parameter of the caller. A call `one(x)` and a forwarded pack `args...` can do so. The compiler checks such a call at the call against the bounds of the caller.

EXPR-301 The interface of the callee, or one that derives it, meets the bound in EXPR-300. The compiler takes a `derives` bound on trust.

EXPR-302 With no bound that meets it, a call of EXPR-300 is `R051E`, with a fix-it that adds the bound, or `R025E`. The compiler never leaves it to the instance.

EXPR-303 The rule EXPR-300 covers the bounds of an imported callee as well.

EXPR-304 The same rule governs a cast `a as R` and a construction `R(a)` with `a` a checked parameter. The compiler takes a generic constructor of `R` only when the bounds of `T` grant its bound.

EXPR-305 The operators on a `derives`-bounded parameter follow EXPR-285 over the interface bounds first, and then over the bases. A base binds the operator as an ordinary member when it declares the operator, or one from which that operator is derived.

EXPR-306 An operator that no bound of a `derives`-bounded parameter declares is `R025E` at the definition.

EXPR-307 The compiler does not consult the free operators of a base for EXPR-305 (`SC063E`).

EXPR-308 The conversions, the holes of f-strings and the patterns of a `derives`-bounded parameter read only the interface bounds, and otherwise defer.

#### 3.1.17 Casts

EXPR-309 The written target of a cast is the type of the result.

EXPR-310 A cast to the type that the source already has is valid first and converts nothing. The expression `x as T` of an `x` of type `T` is `x`, so a transfer of it is a transfer of `x`.

EXPR-311 For any other cast, the first case that matches decides:

a. The target is the source with `const` added, on the type or on the pointee.

b. The target is `T?`, and the source is a `T`.

c. The target is an `unsafe *X`.

d. The target is a `*X`, and the source is a related `*S`.

e. The target is a `*X` where `X` is a bare generic parameter whose `derives` bound is `S` or reaches it.

f. The target is a `*X?`, and the types are related.

g. The types are on the primitive ladder of the language reference.

h. The types are a plain enum and its exact underlying type.

i. The cast is `[T; N] as [T;]`.

j. The source is a named function, and the target is a `fn` type.

k. An `op as` of the source, or of an extension that the translation unit sees, gives the target.

l. The cast is from a slice to a vector, and EXPR-311 item k does not take it.

m. The target has a converting constructor, which is one with one parameter.


EXPR-312 A cast that no case of EXPR-311 matches is an error.

EXPR-313 Case a of EXPR-311 is a const cast, such as `*T as *const T`. It goes one way.

EXPR-314 Case b of EXPR-311 is the implicit wrap, and the operand transfers into the nullable as at an implicit site. Into a slot of exactly that type, a lint calls the cast redundant.

EXPR-315 Case c of EXPR-311 is a reinterpretation, from any pointer or an integer. It needs an unsafe context.

EXPR-316 Case d of EXPR-311 is an upcast, which a lint calls redundant, or the asserting downcast. For a downcast, `S` shall be polymorphic.

EXPR-317 Case e of EXPR-311 is a static downcast that the bound proves.

EXPR-318 Case f of EXPR-311 is the checked downcast. It gives null on a miss.

EXPR-319 The primitive ladder of case g is implicit, widening with a lint, explicit, unsafe, or an error.

EXPR-320 Case h of EXPR-311 is a value cast. Case i is the array view, and case j makes a `fn` value.

EXPR-321 For case k of EXPR-311, a member and an extension that both give the target are `SC340E`, and so are two extensions.

EXPR-322 An `op as` that gives an `unsafe *X` serves `as unsafe *X`, and needs no `unsafe` block.

EXPR-323 For `as unsafe *X`, a source that is neither a pointer nor an integer and has no `op as` of EXPR-322 is `SC026E`.

EXPR-324 Case l of EXPR-311 is `SC027E`.

EXPR-325 The form `as static` refuses the downcasts of cases d and f of EXPR-311 (`SC024E`). An upcast still passes.

EXPR-326 A static downcast is an error, except in case e of EXPR-311.

EXPR-573 In a generic body, `p as *T` with `T derives B` is allowed only from a type that names `T`, as in a mixin.

EXPR-574 A cast through a constructor whose bounds do not hold for the value is `SC027E`.

EXPR-327 The form `as const` asserts case a of EXPR-311.

EXPR-328 An `op as` with a `requires` clause converts only a source whose arguments meet it. A clause that does not hold is `SC153E`, which names the cast and the bound, with a note at the declaration of the argument.

EXPR-329 The cast `T? as T` is `SC029E`, whose note names `??` (see KS-TYP-0002 1.0-w01 3.3.10).

EXPR-330 The cast `T? as U?` keeps null and converts the value, as KS-TYP-0002 1.0-w01 3.3.10 specifies.

EXPR-331 Casts between pointers and integers have these rules:

a. The cast `ptr as usize` needs no unsafe context.

b. The cast `ptr as u8` is an error.

c. The cast `int as unsafe *T` needs an unsafe context.

d. The cast `int as *T` is an error.

e. The casts `*T as unsafe *T` and `unsafe *T as *T` need an unsafe context.


EXPR-332 The cast `x as T` between `f8e4m3` or `f8e5m2` and `f256` or `f512` is `SC116E`. The message names the route through `f32` or `f64`.

EXPR-333 Every plain enum that is not marked `@open` is closed. An imported C++ enum is open.

EXPR-334 A cast into a closed enum shall give the value of a variant.

EXPR-335 For EXPR-334, the compiler checks a constant operand at once (`SC252E`). On an enum that the file declares, a fix-it adds `@open`.

EXPR-336 For EXPR-334, the program checks any other operand at run time, and crashes on a miss (see KS-ERR-0001 1.0-w01 3.7).

EXPR-337 The attribute `@open` gives up the check of EXPR-334 and the compact layout of a nullable of the enum (see KS-TYP-0002 1.0-w01 3.1.3).

EXPR-338 The asserting downcast is `p as *D` with `D` derived from the polymorphic pointee of `p`. It always warns (`SC253W`), with a fix-it that appends `?`.

EXPR-339 The cast of EXPR-338 crashes when the source was not null and is not a `D`.

EXPR-340 The form `p as *D` is `SC091E` in each of these cases:

a. The target pointee is a type parameter that no bound derives from the source pointee.

b. The source pointee is a type parameter that no bound derives from the target pointee.


EXAMPLE: Inside `class <X derives Mixin<X>> Mixin`, the bound proves `&self as *X`.

EXPR-341 A cast of case e of EXPR-311 that drops `const` is `SC030E`.

EXPR-342 The compiler checks the bound of case e at the use of the instance.

#### 3.1.18 Control expressions

EXPR-343 The expressions `if`, `match` and `try` join their arms (see KS-TYP-0001 1.0-w01 3.2.3). Every arm shall convert to the join.

EXPR-344 A closure has its `fn` type. Its parameters shall have annotations, and its return type is declared or inferred.

EXPR-345 These expressions have these types:

a. The expression `a..b` is a `Range` of its element type.

b. The expression `await` on a `Future<T>` is a `T`.

c. The expressions `spawn` and `thread` give a `Future<T>`.

d. The expressions `sizeof` and `alignof` are `usize`.


EXPR-346 The operand of `offsetof` is a field path.

EXPR-347 With a type at the head of the path, `offsetof` is a constant of type `usize`. It is the byte offset of the field in the layout of that type.

EXPR-348 With an object at the head of the path, `offsetof` is an `unsafe *F`, the address that `&` takes of the same place. The program evaluates the operand as a place and reads nothing.

EXPR-349 The path of `offsetof` shall not pass through any of these:

a. A pointer, in the form EXPR-347.

b. A nullable.

c. An enum payload.


EXPR-350 A type parameter at the head of the path is refused, because no bound can promise fields.

EXPR-351 At namespace scope, a field on the path that is not public is refused when the plain layout rule cannot lay out its record.

RATIONALE: Only the backend knows the layout of such a record.

EXPR-352 The expression `typeof x` denotes a type. As a value it is `SC271E`, and `var x: typeof x` is `SC043E`.

EXPR-353 A `typeof` type that is not the whole declared type of a variable is `SC270E`. It is nested, or it stands in a parameter, a return, a field or a cast.

EXPR-354 The expression `unsafe e` is an unsafe context for `e`.

EXPR-355 The call `x.finally()` has the type `void`. A receiver that is not a plain name is `SC305E`, and arguments are `SC382E` (see KS-MEM-0002 1.0-w01 3.1.16).

EXPR-356 The operand of `@cxx::delete` shall be a pointer.

EXPR-357 A statement expression `({ s...; e })` types its statements in order, and then `e` against the expected type.

EXPR-358 The result of EXPR-357 is a temporary of the type of `e`, without its top-level constness. A fixed array as `e` is an error.

EXPR-359 In EXPR-357, an `e` of a MOVE type that names a local or a by-value parameter is a transfer into the value. Any other place of a type that cannot be copied is `SC182E`.

EXPR-360 The value of EXPR-357 is the value of `e` as an expression. A postfix `++` or `--` therefore gives the old value, and a compound assignment gives the stored one.

EXPR-361 A statement expression that is a whole statement has no value.

EXPR-362 A named initializer looks its fields up by name in the record. It types each value against the type of the field, read through the receiver.

EXPR-363 An anonymous initializer needs an expected record type.

EXPR-364 A record initializer names each field at most once (`SC489E`), and so does the payload of a variant (`SC131E`).

EXPR-365 When a field is named twice, the second one is the error. The compiler types its value and does not bind it to the field.

#### 3.1.19 Statements

EXPR-366 Each of these is an error:

a. A `return` with no value in a function that returns a value.

b. A `return` with a value of another type in a `void` function.

c. Any `return` in a `-> !` function.


EXPR-367 The declaration `var x = e` gives `x` the type of `e`. A `var x` with neither a type nor an initializer is an error.

EXPR-368 An initializer of type `void` declares a `void` variable (see KS-TYP-0007 1.0-w01 3.7).

EXPR-369 A condition and a guard shall be `bool`.

EXPR-370 A loop `for x in xs` takes its element from the `op in` of the container, the `char` of a string or the argument of a `Range`.

EXPR-371 Destructuring is by position or by field name.

EXPR-372 The compiler types `yield e` against the `yield T` of the function.

EXPR-373 The compiler types the default of a parameter against its parameter.

EXPR-374 The default of a parameter shall be none of these:

a. An expression that refers to another parameter or to `self` (`SC106E`).

b. A slice literal (`SC082E`).


EXPR-375 The compiler types the discriminant of an enum against the underlying type, `u32` when none is written. The variants of the enum read as that integer, and the compiler then evaluates the discriminant exactly.

EXPR-376 In a discriminant, `~x` is taken in the type of `x`, so `~0` is all ones.

EXPR-377 A variant without a discriminant is the previous value plus one, and the first is 0. The value of an ADT variant is its position.

EXPR-378 A discriminant can read only the variants that precede its own.

EXPR-379 A discriminant can call an `eval fn` whose arguments are literals and `eval` constants. A call of a function that cannot be evaluated, or a call that takes an earlier variant, is `SC128E`.

EXPR-380 A discriminant that does not evaluate or does not fit is `SC128E`. A literal that is too large for the underlying type is `SC075E`.

EXPR-381 A discriminant value that repeats the value of an earlier variant is `SC130E`.

#### 3.1.20 Patterns

EXPR-383 The head that a pattern names is a variant, a record type, or a `const` or `eval` constant.

EXPR-384 The compiler matches the subpatterns of a payload to fields by name first, and then by position.

EXPR-385 A binder takes the type of the scrutinee.

EXPR-386 The compiler checks literal and range patterns against the type of the scrutinee. A tuple pattern splits the scrutinee.

EXPR-387 The compiler checks these after expression typing:

a. The legality of constructor heads, exhaustiveness and dead arms (see KS-TLC-0013).

b. Panic effects (see KS-ERR-0001 1.0-w01 3.2).

c. Access control.

### 3.2 Conversions

#### 3.2.1 Conversion classes

The language reference names the conversion classes I, W, E, U and X in its conversion lattice. The lattice also gives the rule set for primitives and the binary operator table. The page on primitives of the language reference describes the implicit conversions. This page states the implicit relation.

#### 3.2.2 Ranks

EXPR-388 The relation has two ranks, Exact and Converted. Exact is class I.

EXPR-389 The rank Converted covers these conversions:

a. Class W.

b. The conversion of `T` to `T?`.

c. The pointer conversions: `*Derived` to `*Base` of the same safety, qualification, and `unsafe *T` to `unsafe *void`.

d. The `fn` value conversions.

e. The conversion of `!` to anything.

f. ABI widening (see KS-TYP-0001 1.0-w01 3.2.4).

g. The user conversions of KS-TYP-0001 1.0-w01 3.2.6.


EXPR-390 The rank Converted has no ordering inside it. The tiebreaks that exist are rules of overload resolution (see KS-TYP-0001 1.0-w01 3.3.2).

EXPR-391 Under `-fcxx-implicit-conv`, a C++ user conversion ranks after both.

EXPR-392 The flag `-fno-implicit-conv` turns class W off for primitives, and with it the widening of KS-TYP-0001 1.0-w01 3.2.4.

EXPR-393 The flag of EXPR-392 never makes a call select a different candidate. A call that resolved either resolves to the same candidate or becomes an error.

EXPR-394 The flag of EXPR-392 governs only the rules of Kairo. The flag `-fcxx-implicit-conv` decides whether the implicit conversions of C++ apply where a value crosses into C++ (see KS-TYP-0001 1.0-w01 3.2.5).

EXPR-395 Neither of the two flags reads the other.

EXPR-396 Neither flag has any effect inside the builtin and the standard library.

#### 3.2.3 The implicit sequence

##### 3.2.3.1 Steps

EXPR-397 The compiler tries an implicit conversion from one type to another in the order of the rows of table 6 in 3.2.3.1.

TABLE 6. Steps

| Step | Rule |
|---|---|
| identity | the same type: Exact |
| never | `!` to anything: Converted |
| a C++ reference target | reference binding |
| a C++ reference source | read as its referee |
| top-level constness | removed on both sides; equal afterwards is Exact |
| primitives | class W is Converted; any other class is nothing |
| `T` to `T?` | always Converted, as EXPR-400 states |
| pointers | the same safety on both sides, as EXPR-401 states |
| `fn` values | the same signature, as EXPR-402 states |
| user conversions | the steps of EXPR-404 |

EXPR-398 Only imported signatures carry references.

EXPR-399 Under `-fno-implicit-conv`, class W of the primitives is nothing.

EXPR-400 The step from `T` to `T?` follows these rules:

a. It adds one level for each conversion, so `T` to `(T?)?` is nothing.

b. The conversion of `T?` to `(T?)?` wraps the whole nullable.

c. The conversions `T?` to `U?` and `T` to `U?` hold when the inner types relate through the builtin steps.


EXPR-401 The pointer step loses no qualifier. It covers derived to base, qualification, and `unsafe *T` to `unsafe *void`.

EXPR-402 The step for `fn` values needs all of these:

a. The signature, the parameter modes and the calling convention are the same.

b. The panic set of the source is within that of the target (see KS-ERR-0001 1.0-w01 3.2.4).


EXPR-403 A raw `unsafe fn` converts to a `fn` value, and a `fn` value never converts to a raw `unsafe fn`.

EXPR-404 The compiler tries the user conversions in this order:

a. The conversions `[T;]` and `[T]` to `[const T;]`.

b. The conversion `[T; N]` to `[T;]`.

c. An `@implicit op as` (see KS-TYP-0001 1.0-w01 3.2.6).

##### 3.2.3.2 Floats and characters

EXPR-405 A pair of float types is of class W when the target holds every value of the source exactly and is at most 64 bits wide. These are the pairs:

a. The types `f8e4m3` and `f8e5m2` into `f16`, `bf16`, `f32` and `f64`.

b. The types `f16` and `bf16` into `f32` and `f64`.

c. The type `f32` into `f64`.


EXPR-406 The type `char` is a 32-bit Unicode scalar. It converts implicitly to an integer only when the target is one of these:

a. An unsigned type of at least 32 bits.

b. A signed type of more than 32 bits.


EXPR-407 An integer converts implicitly to `char` only when it is unsigned and at most 32 bits wide.

EXPR-408 Every other pair of `char` and an integer type is explicit, and so are `usize` and `isize` in both directions.

EXPR-409 Both directions between `char` and `u32` are implicit, so `char + u32` does not unify and needs a cast.

EXPR-410 The C character types `c_char`, `c_wchar`, `c_char16` and `c_char8` convert only explicitly. None of them converts to another one or to `char`.

EXPR-411 An untyped literal takes a C character type when its value fits on every target. These are the ranges:

a. For `c_char`, `0..=127`.

b. For `c_wchar` and `c_char16`, `0..=0xFFFF`.

c. For `c_char8`, `0..=255`.

##### 3.2.3.3 C++ constructors and enums

EXPR-412 No C++ converting constructor is an implicit conversion in this relation.

EXPR-413 No enum converts implicitly to an integer, an imported unnamed C++ enum included. The conversion needs `as`.

EXPR-414 An imported unscoped C++ enum promotes to an integer in `&`, `|`, `^` and `~`, by the rule of C++. A scoped one needs `as`.

##### 3.2.3.4 Joins

EXPR-415 The join of two types is the type of an `if`, a `match` or a `try` expression. It is one of these:

a. The type itself, when both are the same type.

b. The other side, when one side is `!`.

c. The side to which the other one converts by the builtin steps, when the reverse conversion does not hold.


EXPR-416 Two types that EXPR-415 does not cover have no join, and the expression is an error.

EXPR-417 The join carries no top-level constness.

#### 3.2.4 Boundary rules

EXPR-418 The two rules of this clause, ABI widening and the C string literal, apply only to the arguments of imported callees. Kairo signatures, assignments and joins never see them.

EXPR-419 ABI widening ranks Converted. The compiler tries it only after the steps of KS-TYP-0001 1.0-w01 3.2.3.1 found nothing.

EXPR-420 ABI widening applies when one side is `usize` or `isize` and neither side is wider than 64 bits.

EXPR-421 For ABI widening, `usize` and `isize` stand for the range of widths from 32 to 64 bits over every supported target. An integer of fixed width stands for its own width.

EXPR-422 In ABI widening, a source converts when its largest width is at most the smallest width of the target. From unsigned to signed, the largest width shall be less, and signed to unsigned never converts.

EXAMPLE: A `u32` reaches a `size_t` parameter without `as`, and `usize` to `u64` holds. The conversions `u32` to `isize` and `u64` to `usize` do not.

EXPR-423 The result of ABI widening is the same on every 32-bit and 64-bit target. A 16-bit target refuses `u32` to `usize`.

EXPR-424 ABI widening is off under `-fno-implicit-conv`.

EXPR-425 A plain string literal binds as a C string, and ranks Exact, at a parameter of an imported callee whose type is one of these:

a. A pointer of either kind to `const c_char` or `const u8`.

b. A C++ `const T&` or `T&&` whose `T` is such a pointer.


EXPR-426 A plain string literal is not an f-string, not a byte string and not in parentheses.

EXPR-427 By EXPR-425, a candidate that is not generic beats a template that is deduced from the `string` of the literal.

EXPR-428 A C `...` tail takes a string literal in the same way. Any other `string` there is `SC245E`, with a fix-it that writes `.c_str().c_ptr()`.

EXPR-429 A value of any class is `SC245E` at a C `...` tail, because the tail has no parameter type to convert to.

EXPR-430 The error of EXPR-429 gives this advice:

a. For a `CString`, the program passes `.c_ptr()`.

b. For a class with one implicit conversion to a pointer, the program writes that conversion, as in `as *const T`.


EXPR-431 When such a class has exactly one matching const getter, the advice of EXPR-429 uses the getter.

EXPR-432 A `string` that is not a literal at a C string parameter gets the fix-it `.c_str().c_ptr()` on its note.

#### 3.2.5 C++ implicit conversions at a crossing

EXPR-433 A value crosses into C++ in each of these places:

a. An argument of an imported callee.

b. An initialization, an assignment or a return whose target is a C++ class.


At such a place, C++ applies one implicit user-defined conversion. It is a converting constructor or a conversion function that is not explicit, or it takes a string literal as an array of characters.

EXPR-434 Kairo applies this conversion only under `-fcxx-implicit-conv`, which is off by default.

EXPR-435 Under `-fcxx-implicit-conv`, the conversion ranks after every standard conversion, and the backend performs it.

EXPR-436 At an initialization, an assignment or a return, the flag covers a string literal and a value of a C++ class.

EXPR-437 At a call, the flag does not cover a plain `T&` parameter or an argument that is marked `&`.

EXPR-438 Without the flag, the crossing is an error, `SC063E` at a call and `SC028E` at an initialization. The note names the C++ conversion and the flag `-fcxx-implicit-conv`, and the fix-it writes ` as T`.

EXPR-439 The cast `as` reaches the same conversion under every setting of the flags.

EXPR-440 A string literal that reaches a C++ class needs no Kairo conversion, so `-fno-implicit-conv -fcxx-implicit-conv` accepts it.

EXPR-441 The builtin steps of Kairo judge the conversion of a Kairo argument to the parameter of a converting constructor, as from `i32` to `Wide(long)`. Under `-fno-implicit-conv` it is refused, with or without `-fcxx-implicit-conv`.

EXPR-442 C++ sources that `kcc` compiles read neither flag.

#### 3.2.6 User conversions

EXPR-443 Each user conversion is Converted.

EXPR-444 No user conversion applies inside a join, when operands are unified, or under `T` to `U?`. At most one therefore applies for each conversion.

EXPR-445 The conversions `[T;]` and `[T]` to `[const T;]` give a read-only view of the same elements. The program evaluates the source once.

EXPR-446 The conversion `[T; N]` to `[T;]` is a view and copies nothing. A const array has only the view `[const T;]`.

EXPR-447 The expression `a[i..j]` on an array is the same view.

EXPR-448 The function `@implicit fn op as (self) -> T` is an implicit conversion when its result, read through the generic arguments of the receiver, is exactly the target. It is a member, or a member of an extension that the translation unit sees.

EXPR-449 Conversions do not chain.

EXPR-450 The attribute `@implicit` on anything but an `op as` in the body of a type or in an extension is `SC115E`.

EXPR-451 The conversion `[T]` to `[T;]` is a conversion of EXPR-448 in the library.

EXPR-452 The compiler finds an `op as` of an extension for any source type.

EXPR-453 A member and an extension that give the same target are `SC340E` at the site of the conversion, and so are two extensions. A note stands at each declaration.

#### 3.2.7 Pointers that a conversion yields from a temporary

EXPR-454 A pointer that an `@implicit op as` gives from a temporary with a destructor shall not be stored (`SC491E`). These are the stores:

a. The initializer of a `var`.

b. An assignment, or a store to a field.

c. A `return`, or an expression body.

d. The initializer or the default of a field.


RATIONALE: Such a pointer dangles once the statement ends.

EXPR-455 An argument can take the pointer of EXPR-454, because the temporary lives to the end of the statement.

EXPR-456 A note of the `SC491E` stands at the `op as` and suggests that the program bind the operand first.

EXPR-457 The `SC491E` has a fix-it at a typed `var`, a `return` or an assignment that starts its line. The fix-it inserts `var tmp = <operand>` before the statement and replaces the operand with `tmp`.

EXPR-458 The fix-it uses a name that the function does not already use.

#### 3.2.8 Properties of the relation

EXPR-459 The relation on primitives keeps these properties over the full set of primitives:

a. Reflexivity: every type converts to itself as class I.

b. Antisymmetry: class W in both directions implies equal types.

c. Transitivity: class W from A to B and from B to C implies class W from A to C.

d. Value preservation: every W pair preserves every value of its source.

e. Target independence: the classes are the same on every supported 32-bit and 64-bit target, ABI widening included.

f. Totality: every ordered pair has exactly one class.

### 3.3 Overload resolution

#### 3.3.1 Viability

EXPR-460 A candidate is viable when all of these hold:

a. Every argument lands on exactly one parameter, after defaults: positional, named, or the tail of a pack.

b. Every placed argument reaches its parameter at Exact or Converted.

c. The deduction of a generic candidate binds every parameter that is not a pack.

d. The `requires` clause of the candidate holds for the arguments, where Sema can decide it.

e. The generic arguments that the call writes fit the parameters of the candidate.


EXPR-461 An imported C function with a `...` tail accepts any number of trailing positional arguments, each Converted.

EXPR-462 A call `f(args...)` can forward a whole pack into a set. It is `R051E` or `R025E` when every candidate bounds its type pack by an interface that the forwarded pack does not promise.

EXPR-463 A candidate that can take the expansion of the pack leaves the call to the instance.

EXPR-464 The compiler looks up defaults across all the redeclarations of the function.

EXPR-465 A call of an imported C++ callee omits only trailing defaults.

EXPR-466 A named argument can fill a parameter after a defaulted one that the call does not fill. The skipped parameter then takes the value of its default when the import folded the default to a constant, typed as the parameter.

EXPR-467 For EXPR-466, these defaults fold to a constant:

a. An integer or an enumerator.

b. A `bool`, a `float` or a `double`.

c. A null pointer.

d. A `constexpr` read.


EXPR-468 For EXPR-466, any other default is `SC107E`, whose note spells it.

EXPR-469 A forward declaration and its definition are one candidate.

EXPR-470 Specializations are not candidates (see KS-GEN-0002 1.0-w01 3.2.4).

EXPR-471 A function that is declared `= delete` takes part in overload resolution, and a call that selects it is `SC250E`.

EXPR-472 An imported C++ function that is declared `= delete` is not part of that check. The backend checks it.

EXPR-473 A pack of one type ranks each argument against its element. A type pack deduces one element for each argument, by value.

EXPR-474 The pattern of an imported pack through a reference deduces in the same way. The patterns `Args&&...` and `const Ts&...` take any argument, and `Ts&...` takes only an lvalue.

EXPR-475 A candidate stays viable when deduction does not bind an imported template parameter that has a C++ default. The backend fills it.

#### 3.3.2 Ranking and tiebreaks

##### 3.3.2.1 Ranks and tiebreaks

EXPR-476 The rank of a candidate is the worst of the ranks of its arguments.

Among the candidates of the best rank, one candidate can remove another before the tiebreaks. It does so when it takes every argument at least as well as the other, and one argument better (`_args_better`, `_unbeaten` / `TieOrder`, `_winners`).

The comparison of one argument is its rank, then the tiebreaks of reference kind, integer, pointer conversion and float literal. The implicit object is an argument when both candidates are methods of one declaring type, or a method and a free operator. An argument whose rank waits for an instance is not compared.

These candidates never remove another (`_surely_callable`):

a. A deleted candidate.
b. A candidate that is not imported and that the use site has no access to.
c. A candidate with an `@inout` parameter whose argument lacks the `&` marker.
d. A candidate that copies an array.
e. A candidate that is not imported and whose `requires` clause the use site does not decide.

When every viable candidate is imported, ranks are those of C++ (`CxxRank`): identity and qualification, promotion, conversion, then a user conversion, then ellipsis. The worst of them is taken first. If the C++ ranks leave a tie, the Kairo ranks decide.

At an imported callee an untyped integer literal prefers its own C type. That type is `int`, and `long` for a value past `int`. Where `long` has 32 bits, it is `long long` in place of `long`. A based literal of at least 2^31 and less than 2^32 prefers `unsigned`, unless it is negated.

EXPR-477 Before the compiler ranks candidates, hiding removes base methods (see KS-TYP-0008 1.0-w01 3.1.2).

EXPR-478 Among the candidates of the best rank, the tiebreaks of table 7 in 3.3.2.1 apply in the order of its rows.

EXPR-479 A tie that remains after EXPR-478 is ambiguous (`SC064E`), even when one conversion looks narrower. In a generic body, there are two exceptions:

a. The instance decides a tie among imported templates whose substitution waits on a type parameter.

b. A tie among candidates whose `requires` clauses test a parameter that the bounds do not decide is `SC320E`.


TABLE 7. Ranks and tiebreaks

| Tiebreak | Rule |
|---|---|
| reference kind | EXPR-480 |
| integer | EXPR-481 |
| pointer conversion | EXPR-483 |
| float literal | EXPR-484 |
| generic | a candidate that is not generic beats a generic one |
| specialization | EXPR-486 |
| `enable_if` | EXPR-487 |

EXPR-480 Where both candidates bound a C++ reference at Exact, an rvalue prefers `T&&` to `const T&`. A non-const lvalue prefers `T&` to `const T&`.

EXPR-481 This tiebreak applies where both candidates bound a typed integer at Exact. The C type that the target uses for that width beats an alias of the same width.

EXAMPLE: An `i32` prefers `int` to a 32-bit `long`.

EXPR-482 In the integer tiebreak, a string literal prefers a pointer to `const c_char` to a pointer to `const u8`.

EXPR-483 Where both candidates bound a pointer, these rules decide:

a. For the same pointee, `*T` beats `*const T`.

b. For a pointer argument whose pointee is not `void`, any other pointer target beats a pointer to `void`.


EXPR-484 Where an untyped float literal bound Exact to a float that is not dependent, `f64` beats every other float. A lone `f32` parameter still takes the literal.

EXPR-485 In the float literal tiebreak, an untyped integer literal at an imported callee prefers the C `int` in the same way.

EXPR-572 An `@inout` parameter of a Kairo function is viable only for an argument with the `@inout` marker. Where a `const` or by-value overload stands beside it, `f(x)` calls that overload and `f(&x)` calls the `@inout` one.

EXPR-486 Among generic candidates that are still tied, the one that is more specialized than every other wins.

EXPR-487 Among imported functions that are still tied, those whose `enable_if` conditions are all constant and true beat those with none.

EXPR-488 The backend decides, at the call, an `enable_if` condition that names a parameter or that the compiler cannot evaluate. Such a candidate is neither preferred nor removed.

EXPR-489 When a candidate of EXPR-488 is among the tied ones, the compiler skips the tiebreak EXPR-487.

EXPR-490 An imported function whose `enable_if` condition is constant and false is no candidate. Its note in an error for no viable candidate quotes the message of the attribute.

##### 3.3.2.2 Forwarding references and the category of an argument

A forwarding reference of an imported function template is `S&&`, where `S` is a cv-unqualified parameter of the function itself.

EXPR-491 An lvalue argument at a forwarding reference deduces `S` as an lvalue reference to the type of the argument, `const` for a const lvalue.

EXPR-492 A reference to a reference collapses, so a call that returns `S&&`, `S&` or `S` is an lvalue of the type that EXPR-491 deduces.

EXPR-493 The cv-qualifiers that reach a reference type through a template argument are ignored, by the rule `[dcl.ref]/1` of C++.

EXAMPLE: The type `const S` with `S = U&` is `U&`.

EXPR-494 A dependent `T&&` ranks by the category of the argument.

EXPR-495 A value of a type with no copy is borrowed (see KS-MEM-0002) at a C++ forwarding reference that the callee returns. The callee returns it when its parameter is `S&&` and its return type is `S&` or `S&&`.

EXPR-496 The argument of EXPR-495 is an lvalue. It ranks and deduces as `S = T&`, so a template that is constrained to rvalues is no candidate for it.

EXPR-497 An `if` expression whose arms are all lvalues of its type ranks as an lvalue. This holds for an argument and for the object of a method call. A Kairo `@inout` still refuses it. So does a C++ `T&` parameter, as `SC357E` with no fix-it.

##### 3.3.2.3 Slice parameters with @inout

EXPR-498 An `@inout` parameter of a concrete slice type `[T;]` also takes the `@inout` marker on a mutable lvalue of `[T; N]` or `[T]`.

EXPR-499 The argument of EXPR-498 ranks as a conversion, so an `@inout` parameter of the array type itself wins over it.

EXPR-500 The argument of EXPR-498 is a slice over the storage of the operand. It is the slice that a by-value argument of that type converts to, and it lives to the end of the full-expression.

EXPR-501 A write to an element through the parameter of EXPR-498 reaches the operand. A new view that the callee binds to the parameter does not.

EXPR-502 A const operand and a temporary are not viable for EXPR-498.

EXPR-503 For a generic `@inout` parameter of type `[T;]`, only a slice operand deduces `T`. A fixed array or a vector there is `SC063E`.

##### 3.3.2.4 The object of a method call

EXPR-504 The object of a method call ranks as an argument does.

EXPR-505 A const object never binds a method that is not const.

EXPR-506 With no reference qualifier, any object that is not const binds. Of two candidates where the qualification of one contains that of the other, the less qualified one wins.

EXPR-507 With a reference qualifier, `&` takes an lvalue, or any object when the method is const. The qualifier `&&` takes an rvalue.

EXPR-508 Between two methods with a reference qualifier, an rvalue object prefers `&&`.

##### 3.3.2.5 Diagnostics of overload resolution

EXPR-509 The diagnostics of overload resolution are these:

a. No viable candidate, with a bounded number of candidate notes.

b. An ambiguous call, which is `SC064E`, or `SC320E` in a generic body.

c. A name that is not callable.

#### 3.3.3 The unsafe axis

##### 3.3.3.1 Calls and constructions

EXPR-510 The keyword `unsafe` on a function is an overload axis of its own, orthogonal to the parameter types. A safe and an unsafe function with the same parameter types are two entities.

EXPR-511 A prefixed call is one that a program writes directly as the operand of an `unsafe` prefix, as in `unsafe f(x)`, `unsafe obj.m(x)` or `unsafe T(x)`.

EXPR-512 After viability, a prefixed call keeps only its viable unsafe candidates when there is one, and otherwise its safe ones.

EXPR-513 A call that is not prefixed keeps only its safe candidates.

EXPR-514 The unsafe scope consists of these places:

a. An `unsafe { }` block.

b. The operand of `unsafe e`, with or without parentheses.

c. The body of an unsafe function.


EXPR-515 In unsafe scope, a call that is not prefixed and has no safe candidate keeps the unsafe ones.

EXPR-516 Outside unsafe scope, a call that is not prefixed and has only unsafe candidates is `SC467E`. The fix-it writes `unsafe `, and a note stands at the declaration.

EXPR-517 In unsafe scope, a call that is not prefixed and has viable candidates on both sides selects the safe one. It is `SC469W`, with the same fix-it.

EXPR-518 An operand in parentheses, `unsafe (f(x))`, is unsafe scope and selects nothing.

EXPR-519 In the chain `unsafe a.f().g()`, only `g` is the prefixed call. The call `a.f()` and the calls in arguments are not.

EXPR-520 On a call that is the receiver of a chain or of a subscript, the fix-it writes `(unsafe a.f()).g()`.

EXPR-521 The construction that an allocation builds takes the prefix where the program writes the construction. These forms select the constructor as a direct `unsafe T(x)` does:

a. The form `@create unsafe T(x)`.

b. The form `@try_create unsafe T(x)`.

c. The `in:` forms of both.

d. The form `@cxx::new unsafe T(x)`.


EXPR-522 A prefix in front of the allocation, `unsafe @create T(x)`, belongs to the allocation, and `T(x)` is then a call in unsafe scope. With a safe and an unsafe constructor, it selects the safe one and is `SC469W`.

EXPR-523 The program writes one prefix of EXPR-521, directly on the construction: `@create unsafe (T(x))` is `SC364E`.

EXPR-524 Without the prefix of EXPR-521, a lone unsafe constructor is `SC467E`, and a pair in unsafe scope is `SC469W`. Both fix-its insert `unsafe ` before `T`.

##### 3.3.3.2 Operator syntax

EXPR-525 Operator syntax never selects an unsafe operator, in any scope. With no safe candidate viable, it is `SC468E`, which names the explicit form.

EXPR-526 The explicit forms `unsafe a.op+(b)`, and `a.op+(b)` in unsafe scope, follow the rules of KS-TYP-0001 1.0-w01 3.3.3.1.

EXPR-527 The declaration of an unsafe operator is `SC487W`, with a note at a safe operator of the same name.

##### 3.3.3.3 Declarations

EXPR-528 A derived method hides a base method only on its own side of the axis.

EXPR-529 An override is unsafe exactly when the method that it overrides is.

EXPR-530 Two declarations that differ only in `unsafe` are not a redeclaration.

EXPR-531 A safe and an unsafe declaration with the same parameters in one generic `extend` block are two overloads. Such a pair in two generic `extend` blocks of one type is `R041E`.

EXPR-532 A constructor and an `op as` pair freely.

EXPR-533 A program can declare a safe and an unsafe method with the same parameters in different `extend` blocks of one type that are not generic.

EXPR-534 An unsafe `ffi` export beside a safe function of its name is an error, with a note at the safe one.

RATIONALE: The export keeps its name, so a C++ caller could not tell the two apart.

EXPR-535 Functions that a program imports from C and C++ are never unsafe overloads.

##### 3.3.3.4 Subscripts

EXPR-536 A subscript ranks on the unsafe axis as a call does.

EXPR-537 A subscript takes the read, place or setter form by its use. A prefix that a program writes directly on the subscript selects the unsafe ones of that form. It selects the safe ones when the type declares no unsafe ones.

EXPR-538 A subscript without the prefix selects only safe forms. Outside an unsafe context, one with only unsafe forms is `SC467E`, with a note at the declaration.

EXPR-539 The error of EXPR-538 has no fix-it when the place form exists only as an unsafe overload and the use is soft. A soft use is an address, a receiver, or a setter store with a safe read form.

EXPR-540 An `unsafe` prefix on a subscript denotes the place that the subscript denotes. This holds for a subscript that is assigned, updated, a receiver, or the operand of an address-of.

EXPR-541 The form `unsafe (v[i])` selects nothing, and a program cannot assign to it.

EXPR-542 Operator syntax of any other operator selects only safe operators.

EXPR-543 An explicit call of `op []` or `op []=` has the declared result type of the operator and is not a place.

#### 3.3.4 Receiver seeding

EXPR-544 The compiler can bind the parameters of a member from the receiver before it ranks any argument. A dependent parameter then ranks as its substituted type, so a literal takes that type and an argument converts to it.

EXPR-545 An extension whose parameters are still unbound after EXPR-544 is not viable.

EXPR-546 For an extension member, the compiler unifies the target of the extension with the receiver. A receiver that the target does not match makes the candidate not viable.

EXAMPLE: The block `extend <T> Vec<Box<T>>` binds the `T` that it names.

EXPR-547 A member of a generic record that a concrete instance reaches takes the arguments of the instance. On `Opt<i32>`, `fn Opt(self, v: T)` takes an `i32` and never deduces `T` from the call.

EXPR-548 The compiler reads the members that a generic base declares at the instance of the base.

EXPR-549 A qualified requirement call, `Container<i32>::get(b, 0)`, is seeded from its qualifier.

EXPR-550 A call through a bound is `c.get(1)` with `C impl PW<i32>`. The first interface bound of `C`, the type parameter of the receiver, that declares the requirement seeds it.

EXAMPLE: For that call, the result type `-> Wrap<V>` reads `Wrap<i32>`.

#### 3.3.5 Deduction

EXPR-551 Deduction is a structural unification of the type of the parameter against the type of the argument. Conflicting bindings fail, and the compiler does not search for a common type.

EXPR-552 At the top level, for a parameter that is not dependent, unification can succeed through the implicit relation, as Converted. Inside a structure, the types are the same or the unification fails.

EXPR-553 A defaulted type parameter of an imported function template that no argument deduced is bound to its default.

EXPR-554 The pattern of a parameter can hold an argument of an imported class template that its C++ default supplies, such as the allocator of `vector<T>`. The compiler does not deduce from that argument.

EXPR-555 The argument of EXPR-554 is the default over the deduced arguments, and the type of the call argument shall match it. While the deduced arguments are still dependent, it stays dependent.

EXPR-556 The compiler deduces a type parameter that only a bound mentions from the bounds, after it ranks the arguments.

EXPR-557 The deduction EXPR-556 reads each `impl` bound whose subject is known and whose interface still has an open parameter. It finds the candidate instances of the interface in these sources:

a. The members of the subject. The signature of each requirement is unified with each member of its name.

b. The defaults of the parameters.


EXPR-558 In EXPR-556, conformance decides each candidate. Exactly one shall hold for its arguments to bind, and a binding can feed another bound.

EXPR-559 The compiler sets a candidate function that needed EXPR-556 aside when one without it is viable.

EXPR-560 The deduction EXPR-556 covers no operator, no generic constructor, and no argument that is itself open or dependent.

#### 3.3.6 Deferred constructor calls

EXPR-561 The compiler resolves a constructor call whose record is dependent, `Box<T>(p)` in a generic body, against the constructors of the generic record. It reads each parameter through the arguments of the record in the call.

EXPR-562 In EXPR-561, a parameter that is still dependent, or a dependent argument, is viable for anything and is not ranked. A concrete pair ranks, and reports errors, as in any call.

EXPR-563 An Exact candidate that assumed nothing beats one that assumed something by EXPR-562.

EXPR-564 The backend picks the constructor for each instance in these cases:

a. The best candidates tie only through an assumption of EXPR-562.

b. The one winner assumed something, and another candidate is viable.

#### 3.3.7 Imported function templates

EXPR-565 The backend deduces an imported function template that Kairo found viable again, so a substitution failure removes it by the rules of C++. These constructs can fail:

a. An `enable_if` on a defaulted parameter, on the return type or on a parameter.

b. A `decltype` or a `void_t` expression.

c. A `requires` clause.


EXPR-566 Only a substitution failure removes a candidate in EXPR-565. A deduction mismatch keeps the verdict of Kairo.

EXPR-567 The reason that a diagnostic gives for a removal is that of the backend.

EXPR-568 A removal that read a Kairo record is soft: the candidate stays viable and loses any tie to one that the backend kept.

RATIONALE: The backend sees the layout of a Kairo record and no methods.

EXPR-569 The rule EXPR-565 does not touch Kairo candidates in the set, and the ranking among the survivors is unchanged.

EXPR-570 An argument that is still dependent defers the verdict of EXPR-565.

EXPR-571 The program calls an imported template with the generic arguments that the call wrote, and the backend deduces the rest.
