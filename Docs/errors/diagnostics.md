# Diagnostics

This page lists compiler error messages verbatim so they can be searched. Placeholders are written in braces: `{n}` is a number, `{x}` a parameter name, `{f}` a function name, and `[T; M]` the type as written in your code.

Some syntax errors are repaired exactly: the compiler reads the code as its fix-it writes it. When every syntax error in a build is one of these, type checking still runs and reports its own errors in the same build. The build fails either way, and no output is written.

---

## List Literals

### `array literal has {n} element(s), but '[T; M]' needs {m}`

A [list literal](../basics/collections.md#list-literals) initializes a fixed array of a different length. The literal is not silently turned into a slice.

```kairo
var x: [i32; 4] = [1, 2, 3]    // error: array literal has 3 element(s), but '[i32; 4]' needs 4
```

**Fix:** give the literal the right number of elements, or change the target to `[T;]` or `[T]`.

### `cannot infer the type of an empty list here; annotate the target as '[T;]' or '[T]'`

`[]` has no elements to take a type from and no target to take one from.

```kairo
var e = []                     // error
var f: [i32] = []              // ok
```

**Fix:** annotate the target.

---

## Slice Literal Lifetime

A list literal that becomes a slice `[T;]` is a view of a temporary array. These errors report the positions where the view would outlive that array. See [Primitives](../basics/collections.md#how-long-a-slice-literals-storage-lives).

### `a list literal returned from a function is a view of a temporary array and would outlive it; use '[T]' to own the elements, or bind the literal to a 'var' first`

```kairo
fn make() -> [i32;] {
    return [1, 2]              // error
}
```

### `a list literal assigned to a slice is a view of a temporary array and would outlive it; use '[T]' to own the elements, or bind the literal to a 'var' first`

```kairo
var s: [i32;] = [1]
s = [1, 2]                     // error
```

### `a list literal used as a field default is a view of a temporary array and would outlive it; use '[T]' to own the elements, or bind the literal to a 'var' first`

```kairo
struct S {
    var xs: [i32;] = [1]       // error
}
```

### `a list literal stored in a field is a view of a temporary array and would outlive it; use '[T]' to own the elements, or bind the literal to a 'var' first`

```kairo
var t = S{ xs: [1, 2] }        // error
```

**Fix, for all four:** declare the target `[T]` so it owns its elements, or bind the literal to a `var` in a scope that outlives the slice and use that variable.

> [!NOTE]
> Passing a slice literal or a temporary vector to a function that stores the slice is SC484E when the function's own body stores it. A store through a function value, a virtual method, a closure, or a precompiled library function is not followed. A slice that borrows a temporary and is pushed or inserted into a container of slices is SC484E at the argument.

---

## Arrays

A fixed array `[T; N]` is not a value type. See [Primitives](../basics/collections.md#arrays-t-n).

### `an array is not copyable; initialize it from a list literal, or view the source through a slice or a pointer`

```kairo
var a = [1, 2, 3]
var b = a                      // error
```

### SC162E note: `'[Mv]' is not a COPY type, and its 'copy' is declared only where 'Mv impl Copyable'`

This note follows SC162E "`'[Mv]' does not conform to 'Copyable'`" when a generic type's `copy` is declared in a bounded extension, which gives it only to instances whose argument meets the bound:

```kairo
extend <T impl Copyable> Vector<T> {
    fn copy(const self) -> Self { ... }
}
var a: [Mv] = ...              // Mv has no copy
var b = a.copy()               // SC162E, with this note at the use and one at the bound
```

A second note at the bound says which argument does not conform. **Fix:** make the argument type conform, or do not copy the container.

### `an array is not assignable; assign its elements, or go through a slice`

```kairo
var a = [1, 2, 3]
var b = [4, 5, 6]
b = a                          // error
```

### `parameter '{x}' takes an array by value; write 'const', '@inout', or take a slice`

```kairo
fn f(xs: [i32; 3]) { }         // error
fn f(const xs: [i32; 3]) { }   // ok
fn f(@inout xs: [i32; 3]) { }  // ok
fn f(xs: [i32;]) { }           // ok
```

### `'{f}' returns an array; an array is not returned by value, return '[T]' or fill an '@inout' parameter`

```kairo
fn g() -> [i32; 3] { ... }     // error
fn g() -> [i32] { ... }        // ok
fn g(@inout out: [i32; 3]) { } // ok
```

### SC027E: no conversion from a slice to a vector of other elements

Message: `no conversion from '[i32;]' to '[i64]': a slice converts only to a vector of its own elements, '[i32]'`

A slice casts to the vector of its own elements, `s as [T]`, which allocates and copies each element as `s.to_vec()` does. A vector of other elements is no conversion, and there is no fix-it, since the copy keeps the elements as they are:

```kairo
fn f(s: [i32;]) -> usize {
    var v = s as [i32]               // ok: a new vector
    var w = s as [i64]               // error SC027E
    return v.size() + w.size()
}
```

A slice of move-only elements is SC153E instead: `'as [Token]' on '[Token;]' needs 'Token impl Copyable', which its 'op as' requires`, with a note at `Token`'s declaration. See [Casting](../conversions/README.md#conversion-through-a-constructor).

---

---

## Macros and Methods

### R008E: a macro call has more arguments than the macro takes

Message: `macro 'one!' expects at most 1 arguments, got 2`

A call that passes more arguments than the macro declares is R008E; match the call to the macro's parameter list:

```kairo
macro one!(a) { a }
var x = one!(1, 2)               // error R008E
```

### SC062E: `len`, `length` and `count` on a vector

Message: `'len' is a field of '[i32;]', not a method; its length is 'size()'`

`len()`, `length()` and `count()` on a vector or slice are not methods. The fix-it replaces the name with `size()`:

```kairo
fn f(v: [i32]) -> usize {
    return v.len()               // error SC062E, fix-it: size
}
```

---

## Overload Resolution

### `call to '{f}' is ambiguous: more than one candidate matches at the same rank`

Two or more [overloads](../expressions/functions/overloading.md#overload-resolution) are viable and neither is an exact match, so there is nothing to choose between them. Conversions are not ranked against each other.

```kairo
fn f(xs: [i32;]) { }
fn f(xs: [i32]) { }

f([1, 2, 3])                   // error: call to 'f' is ambiguous
f([1, 2, 3] as [i32])          // ok
```

**Fix:** make the argument's type explicit with `as` or a typed local. See [Primitives](../conversions/conversion-lattice.md#list-literal-arguments).

---

## Where Clauses

### `no fallback overload for '{f}' when where condition fails`

Every [`where`](../abstraction/where.md#fallback-requirement)-constrained overload needs a fallback: an overload of the same signature with no `where` clause, or conditions the compiler can prove cover every value. A note says what to add.

```kairo
fn root(x: f64) -> f64 where x >= 0.0 { return x }   // error: no fallback
fn root(x: f64) -> f64 { return 0.0 }                 // ok: the fallback
```

**Fix:** add an overload without a `where` clause.

### `'where' is not allowed on ...`

A `where` clause is runtime dispatch among overloads, so it is an error on a type (`'where' is not allowed on a class`, with a fix-it to `requires`), on an interface method, on an `unsafe` function (SC228E: unsafe functions take no part in `where` dispatch), and on a closure. A guarded overload also needs a body (`a guarded overload of '{f}' needs a body`).

### `every overload in the 'where' dispatch of '{f}' must have the same {what}`

The overloads of one dispatch become one function, so they must agree on return type, `const self`, `inline`, `-> !` and linkage. A note points at the first overload.

### `'where' guard of '{f}' is unreachable` / `overlaps an earlier one` / `never holds` (warnings)

The compiler compares conditions that test integer parameters against constants. A condition inside an earlier one never fires (a note points at the earlier one); a condition that partly overlaps an earlier one sends the shared values to the earlier overload; a contradictory one (`x > 5 && x < 3`) never holds. See [Declaration Order](../abstraction/where.md#declaration-order-determines-priority).

---

## Default Arguments

### SC106E: a default argument refers to another parameter or `self`

A default is evaluated with no access to the call's other arguments, so it cannot name them.

```kairo
fn a(x: i32, y: i32 = x) { }          // error SC106E
fn m(self, y: i32 = self.v) { }       // error SC106E
```

**Fix:** add an overload that leaves the parameter out and forwards the value. See [Functions](../expressions/functions/parameters.md#a-default-stands-alone).

### SC107E: a named argument skips a defaulted parameter of an imported C++ function

C++ leaves out only trailing arguments and applies the defaults of the omitted ones. A call that names a later parameter while an earlier defaulted one is omitted passes that parameter its default's value when the default is a constant (an integer, an enumerator, a `bool`, a `float` or `double`, a null pointer). A default that is not a constant has no value to pass.

```kairo
// C++: int next_scale();  void blit(int x, int y = next_scale(), int scale = 1);
blit(4, scale: 2)            // error SC107E: y's default is a call
```

**Fix:** pass the earlier arguments explicitly: `blit(4, y: 0, scale: 2)`. See [Functions](../expressions/functions/parameters.md#defaults-on-imported-c-functions).

---

## Lifecycle

### SC057E: more than one transfer constructor

A class has exactly one transfer constructor. It is an error to declare both a `@copy` and a `@move` transfer constructor, unless both are `= delete` (the non-transferable form), and it is an error to declare two transfer constructors of the same kind, such as `@copy` with and without `const`.

```
'{X}' declares both a '@copy' and a '@move' transfer constructor; pick one (both may be '= delete' together, which makes the class non-transferable)
'{X}' declares more than one '@copy' transfer constructor; a class has exactly one transfer constructor
```

```kairo
class Bad {
    @copy fn Bad(self, const other: Self) = default
    @move fn Bad(self, other: Self) = default       // error SC057E
}

class TwoCopies {
    @copy fn TwoCopies(self, const other: Self) = default
    @copy fn TwoCopies(self, other: Self) = default // error SC057E
}
```

**Fix:** keep one transfer constructor. See [Classes](../types/classes/lifecycle.md#the-transfer-constructor).

### SC110E: a constructor has the shape of a transfer constructor but is not declared as one

A constructor that takes `Self` first and defaults every later parameter is a transfer constructor, and is written only as `@copy fn X(self, const other: Self)` or `@move fn X(self, other: Self)`.

```kairo
class A {
    fn A(self, other: Self) { }               // error SC110E: no marker
}
class B {
    fn B(self, @move other: Self) { }         // error SC110E: a mode on the parameter
}
class C {
    fn C(self, other: Self, k: i32 = 0) { }   // error SC110E: a defaulted extra parameter
}
```

**Fix:** put `@copy` or `@move` on the constructor and write the parameter bare. See [Classes](../types/classes/lifecycle.md#the-transfer-constructor).

### SC129E: a defaulted transfer constructor cannot be generated

A defaulted `@copy` constructor needs every base and field to be copyable; a defaulted `@move` needs every base and field to be movable or copyable. The error names the field or base that is not.

```
'{X}' cannot have a defaulted copy constructor: field '{f}' of type '{T}' is move-only
'{X}' cannot have a defaulted move constructor: field '{f}' of type '{T}' is not transferable
'{X}' cannot have a defaulted copy constructor: base '{B}' is not transferable
```

```kairo
class Unique {
    @move fn Unique(self, other: Self) = default
}

class CopiesUnique {
    var u: Unique
    @copy fn CopiesUnique(self, const other: Self) = default   // error SC129E: 'u' is move-only
}
```

**Fix:** write the transfer constructor body yourself, change its kind, or `= delete` it. See [Classes](../types/classes/lifecycle.md#defaulted-moves-of-non-movable-members).

### SC356E: `@relocatable` on a record that cannot be relocated

`@relocatable` says a value of the record may be moved by copying its bytes, so the record is passed and returned like a plain struct of the same layout. That holds only when it holds for every part of the record. The error is reported on a record that is polymorphic, whose transfer constructors are deleted, or that holds a base or field that is not relocatable; the note points at that base or field and says why. A field whose type is a generic parameter is checked for each instance. The list of relocatable types is in [Attributes](../compile-time/attributes/README.md).

```kairo
class Name {
    var p: *u8?
    @move fn Name(self, other: Self) { }
    fn op finally(self) { }
}

@relocatable            // error SC356E: field 'name' of type 'Name'
class Entry {
    var name: Name
    var id: i32
}
```

**Fix:** mark the field's type `@relocatable` too, if moving its bytes is correct for it; hold it through a pointer; or remove `@relocatable` from the record.

---

### SC361E: an `extend` block on a union

A union cannot be extended.

```kairo
union Bits { var i: i32; var f: f32 }
extend Bits { fn zero(self) { } }   // error SC361E
```

**Fix:** write a free function, or wrap the union in a struct and extend that. See [Extends](../abstraction/extends.md#what-can-be-extended).

### SC377W: a `@move` constructor never writes its source

Message: `the '@move' constructor of '{X}' never writes 'other', so both objects keep the resource and the destructor runs on each`

A `@move` constructor with a body that only reads `other`, in a class with a destructor, leaves source and target holding the same address, and the destructor then runs on both. The warning appears only when the class holds a pointer: a pointer field, directly or inside a by-value part that has no destructor of its own (a fixed array, a nullable, a tuple, a trivially destroyed struct), or a base class that holds one. A field whose type has a destructor (a `string`, a vector) releases what it holds itself, and a field whose type is a generic parameter is not counted. A class of plain numbers is not reported.

```kairo
class Owns {
    var p: unsafe *i32

    fn Owns(self) { self.p = &null }
    @move fn Owns(self, other: Self) { self.p = other.p }   // warning SC377W
    fn op finally(self) { /* releases self.p */ }
}
```

**Fix:** in the constructor, reset every pointer the source holds, including one inside an array or tuple field (`other.p = &null`).

---

---

## Enums

The same code is an error for a defaulted `@move` constructor (`= default`) in a class whose destructor has a body and that holds a pointer: `'Owner' cannot have a defaulted '@move' constructor: it would leave the address in 'node' in the moved-from value, and the destructor runs on both`. Write the `@move` constructor and reset the source's fields.

### SC128E: an enum discriminant does not evaluate or does not fit

A discriminant must be an integer constant expression whose value fits the enum's underlying type. The message says which part failed.

```
an enum discriminant must be an integer constant that fits '{T}'; this one does not evaluate: {reason}
an enum discriminant must be an integer constant that fits '{T}'; it is {n}, which does not fit
```

```kairo
enum Small derives u8 {
    Top = 255,
    Past,              // error SC128E: 'Past' is one past 'Top', so it is 256
}

enum Order {
    A = Late,          // error SC128E: 'Late' is declared below this variant
    Late = 1,
}
```

**Fix:** use only literals, operators, `as` to an integer type, and earlier variants, and keep the value in range or widen the underlying type. See [Enums](../types/enums/plain.md#discriminant-values).

### SC130E: two variants of an enum have the same value

```
'{V}' has the same value as '{W}' ({n})
```

```kairo
enum Flags {
    A = 1,
    B = 1,             // error SC130E
}
```

Imported C++ enums are exempt.

**Fix:** give each variant a distinct value. See [Enums](../types/enums/plain.md#discriminant-values).

### SC252E: a constant cast into a closed enum is no variant's value

`as` into a [closed](../types/enums/plain.md#closed-and-open-enums) plain enum with a constant that no variant has.

```
{n} is not a value of '{E}': a closed enum holds only its variants' values
```

```kairo
enum Color derives u8 { Red, Green, Blue }

var c = 3 as Color     // error SC252E: 3 is not a value of 'Color'
```

The note points at the enum. When the enum is declared in the same file, a fix-it inserts `@open` before its `enum` keyword.

**Fix:** cast a value one of the variants has, or declare the enum `@open` if it is meant to hold other values. A non-constant operand is not an error: it is checked when it runs and crashes on a miss.

### SC143E: `@open` on something other than a plain enum

```
'@open' does not apply to an ADT enum: no cast makes its tag, so it is always closed
'@open' does not apply to this declaration; only a plain enum can be open
```

The fix-it removes the attribute.

### SC145E: an unknown or misplaced attribute

```
unknown attribute '@fast_call'
'@packed' applies only to a class, struct or union
'@align' expects one integer literal that is a power of two, at most 268435456: '@align(16)'
'@no_warn' 'SC145E' is an error; only a warning can be suppressed
```

The unknown name is SC145E, a built-in attribute where it does not apply is SC143E, and a bad argument is SC144E.

No [attribute](../compile-time/attributes/README.md#unknown-and-misplaced-attributes) is accepted and ignored: a name the compiler does not know, a built-in attribute where it does not apply, and a bad argument are errors. A note suggests a close built-in name; the fix-it removes the attribute.

### SC205E: a pack-expanded variant is malformed

A [pack-expanded variant](../types/enums/adt.md#variadic-enums) `V { e: E }...` must have a payload that names the enum's type pack, must be the enum's last variant, and must be its only one. A pack named in a variant without `...` is the same error.

```
variant '{V}' is followed by ... but has no payload, so there is nothing to expand
variant '{V}' is followed by ..., but its payload names no type pack of '{E}'
pack-expanded variant '{V}' must be the last variant of '{E}'
'{E}' already has a pack-expanded variant, '{V}'; an enum expands its pack once
variant '{V}' names the type pack '{P}', but is one variant; add ... after it to make one variant per element of '{P}'
```

```kairo
enum <T, ...E> R {
    Err { e: E },        // error SC205E: add ... after it
    Ok { v: T },
}
```

A fix-it removes a `...` that expands nothing, or adds the missing one.

**Fix:** follow the variant that holds the pack with `...` and put it last.

### SC256E: no expansion of a pack-expanded variant fits

A construction or a pattern names a pack-expanded variant, and its payload type picks no expansion, or several. A pattern must write the type on the binder of the pack field when there is more than one expansion; a fix-it writes the first one's. The note lists the expansions.

```
no '{V}' of '{T}' holds a '{U}'
a '{U}' fits more than one '{V}' of '{T}'; the payload's type must pick one
'{V}' is one variant per element of a pack in '{T}'; name the payload's type to pick one
'{T}' has no '{V}' variant: its pack is empty
```

The last message, for a pack with no elements, is SC255E.

```kairo
enum <T, ...E> Outcome { Ok { value: T }, Err { error: E }... }

var o: Outcome<i32, i64, f64> = .Err { error: 1 }   // error SC256E: an i32 fits both
match o {
    case .Err(var error) { }                         // error SC256E: name the type, 'var error: i64'
    default { }
}
```

**Fix:** give the payload a value of exactly one element's type, and write `var error: T` in the pattern.

### SC203E: a type pack or a pack parameter where one value or type is expected

A type pack (`...T`) stands for several types and a pack parameter (`...xs: T`) for several values, so neither can be used as one. A pack is written expanded as an argument (`Box<T...>`, `f(xs...)`), as the type of a `...` parameter, or, for a pack parameter, iterated with `for`.

```
'{T}' is a type pack and stands for several types; a field cannot have it as its type
'{xs}' is a pack of values with different types; pass it on expanded as an argument, or iterate it with a for loop
a pack expansion is written only as a call argument, where it passes each element as its own argument
only a pack parameter can be expanded
```

The first message is SC203E, the second SC207E, and the last two SC206E.

```kairo
class <...T> Holder { var xs: T }     // error SC203E
fn <...T> f(...xs: T) {
    var y = xs                         // error SC207E
    for x in xs { }                    // fine
    g(xs...)                           // fine
}
```

**Fix:** expand the pack, or iterate it.

### SC123E: a variant name does not fit the expected type

A `.V`, or a pattern head, must name a variant of the enum it is checked against. It covers construction as well as [`match` patterns](../expressions/pattern-matching.md#enum-variant-matching): `.V` with no expected enum type, `.V` against a type that is not an enum, a variant the enum does not have, a variant of another enum, a type that is not the matched type, and a name that is not a variant, a constant or a type.

```
'.{V}' names an enum variant, but nothing here gives it an enum type; write the enum's name before it
'.{V}' names an enum variant, but the expected type is '{T}', not an enum
'.{V}' names an enum variant, but the matched value is '{T}', not an enum
'{E}' has no variant named '{V}'
'{E}::{V}' is a variant of another enum; the matched value is '{T}'
this pattern matches '{T}', but the matched value is '{U}'
'{E}' is an enum; name one of its variants
'{x}' is not a variant, a constant or a type, so it cannot be matched against; to bind the value to a new name, write 'var {x}'
```

```kairo
enum Dir { North, South }

fn main() -> i32 {
    var a = .North           // error SC123E: nothing gives '.North' an enum type
    var b: i32 = .North      // error SC123E: 'i32' is not an enum
    var c: Dir = .East       // error SC123E: 'Dir' has no variant named 'East'
    match 3 {
        case .North { }      // error SC123E: the matched value is 'i32', not an enum
        default { }
    }
    return 0
}
```

**Fix:** give `.V` an expected enum type, or write the enum's name before it (`Dir::North`). See [Enums](../types/enums/README.md#shorthand-syntax).

### SC131E: a variant is built with the wrong shape

A variant is built from its own payload: every field once, by name, in braces exactly when it has a payload. A field name the payload does not have is SC040E, as for a struct.

```
'{E}::{V}' carries a payload; give its fields in braces after the name
'{E}::{V}' carries no payload; write it without braces
'{E}::{V}' is missing field '{f}'
field '{f}' of '{E}::{V}' is given twice
```

```kairo
enum Shape { Circle { r: i32 }, Rect { w: i32, h: i32 }, Empty }

fn main() -> i32 {
    var a = Shape::Rect { w: 1 }               // error SC131E: missing field 'h'
    var b = Shape::Rect { w: 1, w: 2, h: 3 }   // error SC131E: 'w' given twice
    var c = Shape::Empty { }                   // error SC131E: no payload, no braces
    var d = Shape::Circle                      // error SC131E: a payload needs braces
    return 0
}
```

**Fix:**

```kairo
enum Shape { Circle { r: i32 }, Rect { w: i32, h: i32 }, Empty }

fn main() -> i32 {
    var a = Shape::Rect { h: 2, w: 1 }
    var c = Shape::Empty
    var d: Shape = .Circle { r: 3 }
    return 0
}
```

See [Enums](../types/enums/adt.md#construction).

### SC173E: a constructor does not initialize a field that has no default

A field with no initializer whose type has no default (`bool`, an enum with payloads, a class with no default constructor, an array of any of these) is initialized by every constructor, like a `const` member: the constructor's first whole write of it is its initialization, and an array field may instead be built element by element, each element written once with a constant index. See [Classes](../types/classes/README.md#fields-without-a-default).

```
constructor of '{C}' does not initialize field '{f}', and {why}
field '{f}' is not initialized on every path through the constructor of '{C}', and {why}
'{f}' is written in part before it is initialized, and {why}
a defaulted constructor of '{C}' cannot initialize field '{f}', and {why}
array field '{f}' is initialized on some paths through the constructor of '{C}' only; an array is not assignable, so its one initialization must be on every path
'self' is used before the constructor has initialized its fields
array field '{f}' is built element by element, but element 1 is (elements 1 and 3 are) not initialized on every path through the constructor of '{C}', and {why}
element {k} of '{f}' may already be initialized here; each element is initialized exactly once before '{f}' is whole
the index of an element write that builds '{f}' must be a constant
index {k} is out of range for '{f}', which has {N} elements
an element of '{f}' is initialized inside a loop; each element of an array field built element by element is written exactly once, with a constant index
'{f}' is read before all of its elements are initialized: elements 1 and 2 are not initialized yet on every path
```

`{why}` says why the type has no default, the same reason a local gets (`'Frame' is an enum with payloads, so no variant is its default`). The note points at the field. Element by element, the messages name the elements still missing, the earlier write of a duplicate, or where the array started being built; a write into an element (`self.toks[0].n = 1`) or into an array of arrays does not build anything, and a note says so.

```kairo
enum Frame { Burst { base: i32, count: i32 }, Idle }

class Batch {
    var frames: [Frame; 3]

    fn Batch(self, c: bool) {    // error SC173E: elements 1 and 2 are not initialized on every path
        self.frames[0] = .Idle
        if c { self.frames[1] = .Idle }
    }
}
```

**Fix:** build the field on every path before any method call, whole (`self.frames = [.Idle, .Idle, .Idle]`) or one write per element; or give it an initializer at its declaration.

An array field's one whole write in a constructor is its initialization, so a second one, one inside a loop, or one after an element was already built, is SC071E (`an array is not assignable; 'frames' may already be initialized here`).

---

## Panic

These are the [panic](panic.md) effect checks: every error a call or a `panic` may produce is handled with `try`/`catch` or propagated by a `panic` function. Messages name every type involved; a set is listed in a fixed order.

### SC179E: a variable used before it is initialized

`'ok' is used before it is initialized on every path` / `'n' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables`. A variable declared without an initializer starts from its type's default. A local whose type has none (`bool`, an enum with payloads, a record with no default constructor, an array of these) may be assigned later, and holds no object until a whole assignment builds it. Reading it, passing it, capturing it or writing part of it on a path that has not assigned it is this error at that use, with a note at the declaration. A local that nothing assigns is allowed; only a use of it is this error. At the declaration it is this error for a static, a global, a `const`, the variable of a C-style `for`, a local of a constructor, of an `eval`, `async` or `finally` body or of a script's top-level statements, a local assigned inside a `finally` body, and a fixed-size array that a later statement assigns. A field of a record with no constructor that braces, `R()` or `var r: R` left unset follows the same rule: reading the field, or the record, before it is set is this error.

**Fix:** give the variable an initializer, or assign it on every path before it is used. See [Default Initialization](../basics/variables.md#default-initialization).

### SC221E: `unhandled panic: '{f}' may panic with '{E}', and '{g}' is not marked 'panic'`

A call to a panicking function, or a `panic` statement, in a function with no `panic` specifier, where no enclosing `try` catches the types listed. Two fix-its: mark the function `panic` to propagate, or wrap the call in `try ... catch => crash!()` to handle it there. The same check applies to a closure (`... and the closure is not marked 'panic'`).

```kairo
fn parse_port(s: string) panic -> i32 { ... }

fn bad() -> i32 {
    return parse_port("8080")   // error SC221E
}
```

**Fix:** mark `bad` `panic`, or handle the error: `return try parse_port("8080") catch => 8080`.

### SC221E: `'{E}' is not in the declared panic set of '{f}'`

A function (or closure) with a [declared set](panic.md#declared-panic-sets) `panic(E1, E2)` panics with, or propagates, a type outside it. The note points at the callee the type comes from; the fix-it adds the type to the list.

```kairo
fn load(path: string) panic(IOError) -> i32 {
    return parse_port(read_file(path))   // error: 'RangeError' is not in the declared panic set of 'load'
}
```

### SC213E: `'main' cannot panic` / `a panic cannot reach 'main'`

`main` can never be `panic` (SC213E, fix-it: remove it), and an error that would reach `main` unhandled is SC221E, reported at the call that propagates it, with a fix-it handling it there or stopping the program with [`crash!()`](panic.md#main-and-crash). A script's top-level code follows the same rule (`a panic cannot reach a script's top level`).

### SC214E: `'{f}' cannot be both 'panic' and '-> !'`

A `panic` function returns its error to the caller; a `-> !` function never returns. Fix-it: remove `panic`.

### SC215E: `{what} cannot panic: it runs where no call is written, so nothing could handle the error`

An `@implicit` conversion and `op panic` are called by the language where no call is written, so an error from them could never be caught. Fix-it: remove `panic`.

### SC215E: `a constructor cannot panic` / `a destructor cannot panic`

No constructor (one with parameters, the default constructor, a transfer constructor) and no destructor (`op finally`) can [panic](../types/classes/lifecycle.md#constructors-and-destructors-never-panic): an object is built whole or not at all, and a destructor runs on every exit, where nothing could take an error. Marking one `panic` is `a constructor cannot panic: an object is either built whole or not at all` (or the destructor's reason), with a fix-it removing `panic`. A panic that would escape one's body is SC221E, `a constructor cannot panic: '{f}' may panic with '{E}', which is not handled`, with fix-its handling it there or stopping the program with `crash!()`. For a constructor, a note says that construction which can fail belongs in a static factory function.

```kairo
class Conn {
    var fd: i32
    fn Conn(self, n: i32) { self.fd = open_fd(n) }   // error: a constructor cannot panic
    static fn open(n: i32) panic -> Conn { return Conn(open_fd(n)) }   // fine
}
```

### SC212E: `type '{T}' cannot be panicked: {why}`

An error is returned and propagated by value, so a type a `panic` raises, a declared set names, or a `catch` names (`cannot be caught`) must be movable, complete, and a value: not a reference. `void` is refused too (`'void' carries no information; an error is a type that says what failed`). The reason says which rule failed, and a note points at the type.

```kairo
class Pinned {
    fn Pinned(self) {}
    @move fn Pinned(self, other: Pinned) = delete
}
fn f() panic -> i32 { panic Pinned() }   // error: it is not movable
```

### SC222E: `a global's initializer cannot panic` / `cannot hold a 'try'`

A global's (or static field's) initializer runs at file scope: there is no function for an error to propagate to, and no place for a `try`. Initialize it in a function instead. A field's default and a parameter's default may call a panicking function only inside a `try` that handles everything (`a field's default cannot panic: ...`, SC221E).

### SC218E: `the panic set of ... must be declared`

A bare `panic` where the set is a contract or has no body to infer from: a [function type](panic.md#where-a-declared-set-is-required) (`the panic set of a 'fn' type must be declared`), an interface requirement, a `virtual` method of a base class, or a closure (`a closure's panic set must be declared`). Where there is a body, the fix-it writes the set it was inferred to be (or removes `panic` when nothing panics); otherwise a note says there is no body to infer from.

```kairo
var retry = fn () panic -> string { return read_file("x") }   // error: write 'panic(IOError)'
```

### SC208E: `'{E}' is not in the panic set of '{Base::m}', which this overrides` / `implements`

An [override](panic.md#subsets)'s set must be a subset of the base method's, and a conforming method's a subset of the interface requirement's. The fix-it adds the type to the base's or the requirement's declared set. Overriding a method that does not panic with one that does is `an override cannot panic when '{Base::m}', which it overrides, does not`. A generic base's or interface's set is read at the arguments the class derives it at or conforms to (`class D derives Base<B>` holds `run` to `Base<T>::run`'s `panic(T, A)` as `panic(B, A)`), and then no fix-it is offered: the base's own list names its parameters.

### SC219E: `'{f}' is used as a value, but its panic set is inferred`

A function value's type carries its panic set (`fn() panic(IOError) -> i32`), and a set inferred from the body is not known when the value's type is given. Declare it; the fix-it writes the inferred set. Converting between function types follows the [subset rule](panic.md#subsets): a function whose set is not a subset of the target's is a type mismatch (`cannot convert 'fn () panic(E, F) -> i32' to 'fn () panic(E) -> i32'`).

### SC217W: `the panic set of public function '{f}' is inferred ({E}); declare it ...`

Only when building a library (`--shared`): a `pub` function's inferred set is API surface that changes when the body does. The fix-it writes the set.

### SC210W: `this arm never runs: '{T}' is not in the panic set of its 'try' (...)`

A `catch e: T` whose `T` the `try` body cannot panic with. A warning, not an error, so that a library removing an error from a function's set does not break callers that still catch it. The fix-it removes the arm. Arms match [exact types](panic.md#arms-match-exact-types): `catch e: Base` does not catch a `Derived`. A C++ type outside the set is a [C++ exception](../interop/exceptions.md#exceptions) arm and is never reported.

### SC253W: `'{p as *D}' crashes the program when the object is not a '{D}'; use '{p as *D}?' and test the result for cleaner handling`

Every [asserting downcast](../conversions/README.md#downcasting-base-to-derived) warns: on the wrong dynamic type it crashes the program (it is not a panic and cannot be caught). The fix-it appends `?`, turning it into the checked downcast, which yields null on a miss.

### SC209E: `a second 'catch' arm for '{T}': the first one already catches it`

Two arms of one `try` name the same type. The error is on the second arm, a note points at the first, and a fix-it removes the second.

### SC240E: `no 'catch' arm may follow a bare 'catch': it already handles everything`

Any arm after a bare `catch`, which has already handled everything, is an error with a fix-it removing the arm; the note points at the bare `catch`. In the expression form an arm after the default is a syntax error (S054E).

### SC209E: `two 'catch' arms of one 'try' catch '{T}' in '{f<A>}': the first takes every '{T}', and the second never runs`

In a [generic function](panic.md#generic-functions), two arms that name different types in the body (`catch e: T` beside `catch e: Missing`) catch the same type at some instantiation (`T = Missing`). Reported where that instantiation is used, with notes at both arms and, when a generic body reached the instantiation, one note per call in the chain. Catch the parameter's type in its own function, or bound the parameter so the two cannot meet.

### SC216E: `the panic set of '{f}' grows without bound: it calls itself (or a function that calls it) at ever-larger type arguments`

A [generic function](panic.md#generic-functions) whose inferred set includes what a recursive call at a larger type raises (`f(Box<T> { v: x })` inside `f<T>` lets `Box<T>` through, which lets `Box<Box<T>>` through, and so on). Declare the set, and catch what the recursive call adds outside it.

### SC220E: `'catch' of the C++ exception '{T}' in a build without C++ exceptions (-fno-exceptions, or a target with no OS)`

A `catch e: T` arm whose `T` is a C++ type outside the `try` body's panic set [catches a C++ exception](../interop/exceptions.md#c-to-kairo), which needs C++ exceptions. They are off with `-fno-exceptions`, and by default for a target with no OS (or `--freestanding`). A note points at the C++ type; the fix-it removes the arm.

**Fix:** remove the arm, or build with `-fexceptions`.

### SC201E: `'op panic' takes 'const self'` / `'op panic' must return 'string'`

[`op panic`](../abstraction/operator-overloading.md#op-panic) is optional, but when a type defines it, it is `fn op panic (const self) -> string`. Fix-its insert `const` and write `string`. An operand besides `self` is SC055E (`'op panic' takes no operand besides the receiver`).

### S055E: `an explicit panic set names at least one error type`

`panic()` with nothing inside, in a function header, a closure or a function type. A bare `panic` already means an inferred set. Fix-it: remove the parentheses.

### SC223E: `'{A}' and '{B}' cannot be in one panic set: both have type id 0x{id}`

Every error type has a 32-bit type id, the tag its errors are stored with, computed from the type's full name so every file agrees on it. Two types whose ids are equal cannot be in one panic set: their errors would be indistinguishable. This is astronomically rare; it is reported where the set is formed, with a note at each type.

One case is not rare: two builtins that are the same C++ type on the target. `usize` is C++'s `size_t`, which is `u64` on most 64-bit targets (and `u32` on 32-bit ones); `isize` likewise is `i64` or `i32`. On such a target the pair has one type id, and the message says so instead: `'usize' and 'u64' cannot be in one panic set: on this target both are the C++ type 'unsigned long', so their tags are one`. Where `size_t` is a type of its own (Darwin), the two can share a set.

**Fix:** rename one of the two types, or keep them in different sets (handle one of them before the other propagates). For a builtin pair, panic with one of the two, or wrap one in a struct.

### OPT002R: `'{Panic}' is {n} bytes, so a function returning it returns through memory, not in two registers`

A remark, not a warning. A panicking function's result is returned in two registers while it is at most 16 bytes: the tag and site word, plus a payload of at most 8 bytes. One wider error type (or a wider return type) makes every function with that set return through memory: correct, just slower. The remark names the widest payload.

**Fix:** nothing is required. To keep the fast path, panic with a small error (an id, or a pointer to the details).

### OPT003W: `'{S}' is {n} bytes; ordered by alignment it would be {m}`

A struct, class or enum variant payload is laid out field by field, each at its alignment, so a narrow field before a wider one leaves a gap. The compiler stores the fields of most records in the order that leaves the least padding, whatever order they are declared in. The warning fires for a record that keeps an order the compiler may not change (it or a field carries `@align`, a field has a constructor or a destructor, a field's size is not known where the order is decided, or it is `@layout(declared)`) and that is larger than the same fields ordered by alignment and then size, widest first. With `-Wfield-order` it also fires for a record the compiler stores in a better order than declared, and then gives the size in declaration order and the size as stored. A note (OPT003N) at the first field lists that order; fields that tie keep their declared order. For an enum payload that starts after the tag, the narrowest-first order is suggested when it is smaller, since it fills the gap behind the tag.

```kairo
@layout(declared)
struct S {      // warning OPT003W: 'S' is 24 bytes; ordered by alignment it would be 16
    var a: u8   // note OPT003N: order the fields b, a, c
    var b: u64
    var c: u8
}
```

An enum is as large as its widest payload, so a payload is reported only when reordering lowers that maximum. Not reported: a union, an `@packed` or `@pack(N)` record, a record with a `@bitfield` field, an `ffi` or imported record, a generic record, a class with a base or a virtual method, a record with a field whose size is not known, and library code.

**Fix:** declare the fields in the order the note lists.

---

## Imports

### R068E: plain import reaches a file beside the importer

`'{util}' is not in any library or search directory; it is the file beside this one, which a plain import does not reach: write 'self::{util}'`

A plain `import util` looks only in the libraries and search directories ([Resolution Semantics](../modules/imports.md#resolution-semantics)). None of them holds `util`, but the importing file's directory does. The import resolves to that file anyway, so the rest of the file still type-checks, with this error and a fix-it that inserts `self::`.

```kairo
// app/main.k, with app/util.k beside it
import util          // error R068E; fix-it: import self::util
```

**Fix:** apply the fix-it, or write `module::util` for a file at the module root.

---

### R069E: `cannot import 'module::{x}': this file is in no module`

`import module::x` resolves from the importing file's [module root](../modules/imports.md#module-imports), the nearest directory at or above it that holds a `module.k`, and there is none. A note (R069N) says what is missing.

**Fix:** add a `module.k` (an empty one is enough) to the directory that should be the module root, or write `import self::x` for a file beside this one.

---

### R005E: `ambiguous module '{x}': both '{x.k}' and '{x/module.k}' are that module`

The one place the import looks holds both a file `x.k` and a library entry `x/module.k`, and each would be module `x`. The file answers, so the import does not also fail, but the layout is an error.

**Fix:** rename or remove one of the two.

---

### S089E: `'import module foo' is not a form of import`

`import module foo` (with a space) is not a form of import. Each import form looks in one place, where a file and a library entry with one name are already an error, so a form that forces the library entry does not exist. A fix-it deletes `module`, and the line is then read as a plain `import foo`.

**Fix:** apply the fix-it and pick the form for where `foo` is: `import foo` (a library or search directory), `import self::foo` (beside this file) or `import module::foo` (from the module root).

---

### S090E: `the destructor is spelled 'fn op finally(self)'; 'op delete' is not a destructor`

The [destructor](../types/classes/lifecycle.md#destructors---op-finally) is `fn op finally(self)`. `fn op delete(self)` (and `x.op delete()` in an expression) is an error with a fix-it that renames `delete` to `finally`.

**Fix:** apply the fix-it.

---

### S091E: `Kairo has no 'delete' expression`

Running a destructor and freeing memory are separate steps. Memory from `@create` is freed with `@destroy p` (the fix-it), which runs the destructor and returns the block to the allocator it came from. Memory C++ allocated is freed with `@cxx::delete p`, or `@cxx::delete [] p` for an array (the fix-it for `delete [] p`). `x.finally()` runs a local's destructor early without freeing anything ([Running cleanup early](../types/classes/lifecycle.md#running-cleanup-early)). See [Freeing memory](../types/classes/lifecycle.md#freeing-memory).

**Fix:** apply the fix-it, or use `@cxx::delete` for C++ memory.

### S098E: `expected 'new' or 'delete' after '@cxx::'`

`@cxx::` introduces C++'s own allocation forms, and only `new` and `delete` may follow.

**Fix:** write `@cxx::new` or `@cxx::delete`, or name the symbol without the prefix.

### S099E: a visibility modifier on something that is not a declaration

`a visibility modifier cannot be applied to {what}`. A visibility modifier applies to declarations only. On an expression, a statement, a type or the target of a global-allocator attribute it is rejected.

**Fix:** remove it, or move it onto the declaration.

### S100E: an invalid visibility group

`explicit visibility is not allowed inside a visibility group` / `annotations and attributes cannot be applied to a visibility group`. A module-level visibility group `pub { ... }` gives all its members one visibility and carries no annotations or attributes, and its members may not repeat a visibility. A note points at the group.

**Fix:** drop the member's visibility, and put annotations on the members.

### S101E: partial specialization of a function

`partial specialization is not allowed on functions; only classes, structs, and unions may be partially specialized`. A function has a primary template and explicit specializations only.

**Fix:** overload the function, or use a generic parameter list.

### S102E: a parenthesis that is never closed

`expected ')' to close ...`. A `(` for a call, an attribute argument list, `@set_global_allocator(` or another parenthesised construct has no `)`.

**Fix:** add the `)` and check for a missing comma.

### S103E: a generic attribute with no argument list

`expected '(' after '@name<...>'; the generic form is a call: '@name<T>(...)'`. An attribute written `@name<...>` is a call and needs an argument list.

**Fix:** add `()` or drop the generic arguments.


---

### SC149E: `a class cannot declare its own allocator ('op new')`

A `static fn op new` / `static fn op delete` pair would give a class its own allocator, which breaks the pairing every `@create` / `@destroy` and every C++ `delete` of a Kairo object relies on. Kairo does not allow it.

**Fix:** remove the operator; allocate from a pool through the [allocator interface](../memory/allocators.md) (`@create(in: A) T(args)`), a scoped allocator, or `@set_global_allocator`.

---

### R016E: `ambiguous import: '{name}' names more than one non-function symbol`

One imported name refers to more than one thing that is not a function, for example two types imported from two modules. Functions merge into one overload set; other declarations cannot.

```kairo
import bar::Box
import baz::Box    // error R016E, reported here
```

When a Kairo import is involved, the error is reported at the import. When every candidate comes from C or C++ headers, it is reported where the name is used, as C++ does, and a note points at each candidate and says what it is (variable, typedef, struct, ...). Importing such headers is not an error by itself.

A header struct and a variable or function with the same name are not ambiguous: the name means the variable or function, and the struct can be named with `ffi "c" struct T`. See [Tags and ordinary names](../interop/calling.md#tags-and-ordinary-names).

**Fix:** import one of the conflicting names under an alias (`import Foo::{Bar as FooBar}`), or import a header under an alias (`ffi "c++" import "a.h" as a`) and qualify the name.

---

### R058W: import cycle

`import cycle: {a.k -> b.k -> a.k}; a cycle hinders maintainability: no module on it can be read, built or tested without the others` (for a file that imports itself: `'{s.k}' imports itself; ...`)

Modules import each other in a cycle: `a` imports `b` and `b` imports `a`, a longer chain, or a file that imports itself ([Circular Dependencies](../modules/README.md#circular-dependencies)). The cycle compiles; the warning sits on the import that closes it, a note points at each import on the cycle, and a last note suggests a third module. For a self-import, a fix-it removes the import instead: a file sees its own declarations without importing itself.

```kairo
// a.k
import b::*
// b.k
import a::*    // warning R058W: import cycle: a.k -> b.k -> a.k
```

Under `-fno-import-cycles` the same diagnostic is the error **R058E** (`...; import cycles are disabled (-fno-import-cycles)`), and the build stops after parsing. `-Werror` promotes the warning; `-w` silences it.

**Fix:** move what both modules need into a third module that each imports.

### R079W: a module named by its full path many times

A full path reaches a module the file does not import: `std::io::println("hi")` needs no `import std::io`, and neither does `self::util::trim(s)` for the `util.k` beside the file ([Full paths without an import](../modules/imports.md#full-paths-without-an-import)). Up to three uses of one module in a file are fine. The fourth is this warning, once per module, with a note at each earlier use.

```kairo
fn main() -> i32 {
    std::io::println("a")
    std::io::println("b")
    std::io::println("c")
    std::io::println("d")    // warning R079W: 'std::io' is named by its full path 4 times
    return 0
}
```

**Fix:** `import std::io` and write `io::println(...)`. The fix-it adds the import and shortens each use. It is not offered when the name the import would bind already names something in the file; a use where that name means something else keeps its full path.

---

## Access

### SC242E: `{kind} '{m}' of '{T}' is private` / `... is protected`

Using a `priv` member outside the file that declares its class, or a `prot` member outside that file and outside a subclass. Operators count: `a + b` uses `op +`. The fix-it makes the member `pub`.

### SC242E: `protected {kind} '{m}' of '{B}' is reached here through a '{X}', not through '{D}' or a class deriving from it`

A subclass `D` in another file used an instance `prot` member of its base through an object that is not a `D` (a `*B`, or a sibling subclass):

```kairo
class Counter derives Base {
    fn via_base(self, b: *Base) -> i32 { return b->hits }   // error SC242E
}
```

Reach it through `self` or another `Counter`, or make the member `pub`.

### SC242E: `this constructor of '{B}' is protected: a class deriving from '{B}' calls it only as a base initializer, not to build a separate '{B}'`

A subclass in another file built a standalone object with a `prot` constructor (`var b = Base(5)`). Only `Base::Base(self, ...)` at the start of the subclass's constructor may call it.

### SC162E: `'{X}' does not conform to '{I}': its '{m}' is not public, and its file declares no 'impl {I}'`

A `priv` or `prot` member satisfies an interface requirement only when its type's own file declares the conformance. Declare `impl I` on the type (or `extend X impl I` in its file), or make the member `pub` (the fix-it).

### R071E: a visibility keyword on an out-of-line definition

How visible a member is belongs to its in-class declaration: the class is the interface. An [out-of-line definition](../types/classes/out-of-line.md#rules) `fn C::m(...)` writes no `pub`, `prot` or `priv`; the member is as visible as the declaration in the class says, and with no keyword there it has the default. The note points at the in-class declaration.

```kairo
class C {
    pub fn m(self) -> i32
}
pub fn C::m(self) -> i32 { return 1 }   // error R071E
```

**Fix:** remove the keyword from the definition; the fix-it does. To change the member's visibility, write the keyword on the in-class declaration.


### R072E: a macro import written with an alias

A macro is bound under its own name. `as` renames a declaration at an import and does not apply to a macro import (`import Foo::mac! as m`).

**Fix:** drop the alias and invoke the macro by its own name: `import Foo::mac!`, then `mac!(...)`.

### R073E: an imported name defined differently by two headers

Two imported C or C++ headers define the same record or name and the definitions differ. A program sees one definition of each entity, so Kairo keeps one. The members of the other definition are not imported, and using one is this error. The note points at the definition Kairo kept.

**Fix:** import only one of the headers, put one of the definitions in a namespace, or give one of them a different name. Making the two definitions agree does not help: identical definitions in two headers are still an error (R094E).

### R074E: an out-of-line qualifier names a generic class without its type parameters

`'Inner' is generic: its out-of-line qualifier names its parameters too, as 'Inner<U>'`. Once one segment of an out-of-line qualifier names its type parameters, every generic segment must.

```kairo
class <T> Outer {
    pub class <U> Inner {
        pub fn f(self)
    }
}
fn <T> Outer<T>::Inner::f(self) { }    // error R074E
```

**Fix:** write the parameters after the name and declare them after `fn`: `fn <T, U> Outer<T>::Inner<U>::f(self)`. The fix-it adds the list.

### R075E: an out-of-line definition renames a type parameter of its declaration

`an out-of-line definition names the parameters of 'Pair' as 'Pair' declares them: expected 'A'`. The type parameters in an out-of-line qualifier are the names the declaration uses, in the same order. The note points at the declared parameter.

**Fix:** write the declared name; the fix-it does.

### R076E: an out-of-line definition does not declare the owner's type parameters after `fn`

`the type parameters of 'Box' are declared again after 'fn' in an out-of-line definition: 'fn <T> Box<T>::...'`. An out-of-line member of a generic type declares the owner's type parameters again after `fn`.

```kairo
class <T> Box {
    pub var v: T
    pub fn get(self) -> T
}
fn Box<T>::get(self) -> T { return self.v }    // error R076E
```

**Fix:** `fn <T> Box<T>::get(self) -> T`; the fix-it adds the list where the definition has none.

### R077E: one header defined two ways by two files' header lists

Two Kairo files of one program import the same C or C++ header, and the macros in effect before it differ between their header lists, so the header defines a record, function, enum or typedef differently for each file. A program sees one definition of each entity, so one of the two files would be built against a definition its own type check never saw. The error is at the definition, with notes at the other definition and at the macro defined differently for the two lists.

```kairo
// big.h:  #define BIG 1
// buf.h:  #ifdef BIG
//         typedef struct buf_s { char d[64]; } buf_t;
//         #else
//         typedef struct buf_s { char d[16]; } buf_t;
//         #endif
// f1.k
ffi "c" import "buf.h"            // buf_s is 16 bytes
// f2.k
ffi "c" import "big.h"
ffi "c" import "buf.h"            // error R077E: buf_s is 64 bytes here
```

**Fix:** give every file that imports the header the same macros before it: import `big.h` before `buf.h` in each of them, or define the macro in one header both import first.

### R052E: two declarations that are one to the backend

Two declarations whose types differ only in pointer kind (`*T` against `unsafe *T`), or in `usize` against its fixed-width integer where the target makes them one type, are one declaration to the backend, at any depth of a type. That covers `f(V<*P>)` beside `f(V<unsafe *P>)`, extensions of `V<*X>` and `V<unsafe *X>` that declare one member with one signature, `fn <> pick<*P>` beside `fn <> pick<unsafe *P>`, and two class specializations or two partial specializations over such patterns (`class <X> V<*X>` and `class <X> V<unsafe *X>`). Two partial specializations of one primary whose patterns are the same over renamed parameters are R029E, a redefinition. Partials with bounds or a `requires` clause are ordered by constraint and are not compared.

**Fix:** keep one of the declarations, or give them different names.

### I003E: `code generation refuses an access Kairo accepted ...`

An internal error: Kairo admitted a member access and code generation refused it. The error includes the underlying compiler's message. Please report it with the source; meanwhile making the member `pub` works around it.

---

## Members

### SC259E: `'&null' cannot be stored in '{T}': a safe pointer is never null`

`&null` where a value lands in a safe pointer `*T`: a variable's or field's initializer, an assignment, an argument, a default argument, a `return`, a struct literal's field, an `if` arm or the fallback of `??`. A `*T` always points at something ([Pointers](../memory/pointers.md)).

```kairo
var p: *i32 = &null        // error SC259E
fn give() -> *i32 { return &null }   // error SC259E
```

The note points at the declared type of the variable, field, parameter or return and names both ways out; the fix-it makes that type nullable (`*i32?`). A call through a `fn` value has no declaration to point at, and gets the note alone. Comparing a `*T` with `&null` is not this error.

**Fix:** declare the pointer `*T?` if it may be absent (its null is `null`, and `&null` converts to it), or `unsafe *T` for a raw pointer that may hold the null address.

### SC151E: `'{f}' is a named function declared in a body, and cannot use '{x}' from the function around it`

A function declared inside another function's body (a local `fn`, or a method of a local class) uses a local, a parameter, `self` or a `static` local of an enclosing function. A named function captures nothing ([Closures vs Inner Functions](../expressions/closures.md#closures-vs-inner-functions)). Each use is reported once, by the innermost function that makes it.

```kairo
fn outer() -> i32 {
    var x = 10
    fn inner(y: i32) -> i32 { return y + x }   // error SC151E
    return inner(1)
}
```

The note points at the binding.

**Fix:** pass the value as a parameter, or use a closure.

### SC243W: `nested type '{N}' of '{T}' is named without a qualifier; write 'Self::{N}' so it reads as a member`

A nested type, type alias (`type alias '{N}'`) or associated type (`associated type '{N}'`) of the enclosing type, named bare inside its body. It is legal, the one exception to [Members always need a qualifier](../types/classes/README.md#members-always-need-a-qualifier), but nothing at the use says the name is a member. Warned in type and expression position, in a class, struct, union or interface body, an `extend` block, an out-of-line `fn Type::method` and a closure in any of those.

```kairo
class Tree {
    struct Node { var value: i32 }

    fn root(self) -> i32 {
        var n = Node { value: 0 }   // warning SC243W: write 'Self::Node'
        return n.value
    }
}
```

The note points at the declaration, and a fix-it inserts `Self::`. Only the innermost type counts: inside a nested type, its own name and the members of the type around it are not warned. Nested modules are not warned.

**Fix:** write `Self::Node`.

### SC247E: `'{f}' is a static requirement; it takes no 'self' and is called through the type, not a value`

A static [interface requirement](../abstraction/interfaces/requirements.md) (one with no `self`) called through a value: `y.make(2)` on `y: T` with `<T impl I>`. The same error reads `static extension member` for a static method added by an [`extend`](../abstraction/extends.md) block. A requirement dispatches on the type, so a value names nothing to call it on. A plain class's `static` method called through a value is not an error.

```kairo
interface I { fn make(x: i32) -> i32 }

fn <T impl I> f(y: T) -> i32 {
    return y.make(2)    // error SC247E: write 'T::make(2)'
}
```

The note points at the declaration, and a fix-it replaces the receiver with its type: `T::make(2)`.

**Fix:** call it through the type.

### SC115E: `@implicit` on something that is not a conversion operator

`'@implicit' applies only to a conversion operator: 'fn op as (self) -> T' in a type's body or an extension`. `@implicit` lets the compiler apply an `op as` where its exact result type is wanted; it means nothing on any other declaration.

**Fix:** remove `@implicit`, or put it on an `op as`.

### SC340E: a conversion is declared in more than one place

`the conversion from 'Feet' to 'i32' is ambiguous: ... both declare it`. An `op as` to one target type may be declared in the type's body or in an [extension](../abstraction/extends.md#what-extends-can-add). When the body and an extension the file sees both declare it, or two extensions do, nothing ranks one above the other: a member is never replaced by an extension a file happens to import. The use is an error, with a note at each declaration; each declaration alone is not.

```kairo
struct Feet {
    var v: i32
    fn op as (const self) -> i32 { return self.v }
}

extend Feet {
    fn op as (const self) -> i32 { return self.v * 12 }
}

var n = Feet{v: 1} as i32       // error SC340E: the body and an extension both declare it
```

**Fix:** keep one of the two, or stop importing the file whose extension adds the second. A named method (`fn to_inches(const self) -> i32`) never competes with a conversion.

### SC343E: a conditional extension's member is used from unconditional code of its own file

`this uses a member of an extension that exists only where 'cxx::std::string' is declared, from code that exists everywhere; move the use into an extension with the same 'requires' clause`. An extension whose `requires` clause asks `__builtin_is_declared<P>()` [exists only in the files that declare `P`](../abstraction/extends.md#extensions-that-exist-only-where-a-name-is-declared). When its own file does not declare `P`, the rest of that file exists in every build, including one where no file declares `P`, so it cannot use the extension's members. The note points at the extension.

```kairo
extend string requires __builtin_is_declared<cxx::std::string>() {
    pub fn to_cxx(const self) -> cxx::std::string { ... }
}

pub fn len(const s: string) -> usize { return s.to_cxx().size() }      // error SC343E
```

**Fix:** put the use in an extension with the same `requires` clause, or import the header in this file.

## Inheritance

### SC353E: a class derives a type that cannot be its base

A class [derives](../types/classes/inheritance.md) classes: a Kairo class, or a class or struct of an imported C++ header, that is not `final`. Nothing else can follow `derives` on a class: not a primitive, an enum, a union or a Kairo struct, and not an interface, which a class conforms to with `impl`. The note points at the declaration of the type named as the base.

```kairo
interface Shape { fn area(self) -> f64 }
final class Sealed { }
struct Point { var x: i32 = 0 }

class A derives i32 { }      // error SC353E: 'i32' is not a class
class B derives Shape { }    // error SC353E: an interface; write 'class B impl Shape'
class C derives Sealed { }   // error SC353E: 'Sealed' is final
class D derives Point { }    // error SC353E: a struct
```

**Fix:** derive a class that is not `final`; conform to an interface with `impl`; hold a struct as a field.

## Structs

### S110E: a struct with a lifecycle of its own

A struct is its fields: copy, move and destruction are memberwise and run no struct code. `@copy`, `@move` and `fn op finally` in the body of a struct or a union, inside a visibility group too, and `fn op finally` in an `extend` of a struct, are this error. A note says a class can declare them.

```kairo
struct D {
    var x: i32
    fn op finally(self) { }   // error S110E
}
```

**Fix:** declare a `class`.

### S111E, S112E, S113E: a struct that derives, is virtual or is final

`derives` on a struct is S111E; `virtual` or `override` on a struct or union, or on one of its members, is S112E; `final` on one is S113E. A struct has no base, no virtual methods and nothing derived from it.

```kairo
virtual struct V { var x: i32 }   // error S112E
final struct F { var x: i32 }     // error S113E
```

**Fix:** the fix-it removes `virtual` or `override`. Declare a `class` for a type that needs a base or virtual methods; embed a struct to reuse its fields.

### S114W: `priv` or `prot` on a struct member

The members of a struct are `pub`. `priv` or `prot` on one, in a program (not in a library), is a warning: a type that hides its members is a class.

### SC394E: a reordered struct at an `ffi "c"` signature

The compiler may store a struct's fields in another order than they are declared, to leave less padding. C reads the fields in the order a header lists them, so such a struct cannot be a parameter or the return type of an `ffi "c"` function, by value or through a pointer, and neither can a struct that holds one by value at any depth.

```kairo
struct Sample { var tag: u8; var value: u64; var flags: u8 }

ffi "c" fn record(s: Sample) -> i32       // error SC394E
ffi "c" fn record_at(s: *Sample) -> i32   // error SC394E
```

**Fix:** put `@layout(declared)` on the struct stored in another order (the fix-it does), or `@layout(c)` to also check that every field is plain data, or declare the struct `ffi "c"`.

### SC397E: a `@layout(c)` field that is not plain data

`@layout(c)` says a struct is plain data in declared order. A field whose type owns memory or has a destructor (`string`, `[T]`, a map, a class with `op finally`, a struct or enum holding one), a field that holds by value a struct or class stored in another order, and a field whose type is a generic parameter are this error, with a note at the attribute.

```kairo
@layout(c) struct Timespec { var sec: i64; var nsec: i64 }   // ok
@layout(c) struct Named { var id: u32; var name: string }    // error SC397E
```

**Fix:** keep the data plain (a pointer or a fixed array in place of the owning field), or use `@layout(declared)`, which allows any field.

### SC398E: a field with no operation for a memberwise member

`impl Eq`, `impl Hash` or `impl Ord` on a struct with no member of its own writes `==`, `hash` or `<=>` from the fields. Every field's type must implement the same interface, and a pointer is not hashed this way. The error is at the field, with a note at the `impl`.

```kairo
struct Point impl Eq, Hash { var x: f64; var y: f64 }   // error SC398E: 'f64' does not implement 'Hash'
```

**Fix:** change the field's type, or write the member yourself (`op ==` or `op <=>` in the body, `hash` in an `extend`).

### SC399E: a memberwise member that disagrees with a written one

When a struct writes its own `==` or `<=>`, which may read only some fields, the compiler does not write a `hash` or `<=>` from every field beside it: two values that are `==` must hash alike. Each member it would write is this error, at the `impl`, with a note at the written member.

```kairo
struct Key impl Eq, Hash {
    var id: i32
    var tag: i32
    fn op ==(const self, o: Self) -> bool { return self.id == o.id }   // error SC399E at 'impl Hash'
}
```

**Fix:** write `hash` (in an `extend`) or `op <=>` (in the body) from the same fields the written member reads, or remove the written member.

## Generics

### R051E / R025E: `'{op}' on '{T}' needs a bound that declares '{requirement}'`

A generic body uses an operator, a conversion or an interpolation on a value of a type parameter that nothing grants. The body is [checked once against its bounds](../abstraction/generics.md#type-parameter-constraints), so the error is at the use, in the generic, whatever the generic is later used with. R051E when the parameter has no bound at all (a note points at it: `'T' is declared with no bound`); R025E, ending `; none of the bounds of 'T' does`, when it has bounds and none declares the requirement. The forms: `'==' on 'T' needs a bound that declares 'op =='` (`!=` names `op !=` or `op ==`, a relational `op <=>`, `+` `op +=`, `+=` `op +`), `'===' on 'T?' compares the values with 'op ==', so it needs a bound on 'T' that declares 'op =='`, `'as string' on 'T' needs a bound that declares 'op as' returning 'string'`, and `formatting a 'T' needs a bound that declares 'fn repr(self) -> string' or 'op as' returning 'string'`.

The note points at the parameter, or at what looks like a bound and is not one: an `X impl I` on one side of `||` or under `!` in the `requires` clause.

```kairo
fn <T> eq(a: T, b: T) -> bool = a == b              // error R051E
interface Same { fn op ==(const self, other: Self) -> bool }
fn <T impl Same> eq2(a: T, b: T) -> bool = a == b   // ok: the bound's 'op =='
```

A null test on a `T` (`t?`, `t == null`) is the ordinary "is not nullable" error: a `T` is never null.

**Fix:** bound the parameter with an interface that declares the operator, or take the value at its concrete type.

The same pair reports a type parameter passed to a bounded generic without the bound: `'{f}' needs '{T}' to implement '{I}'`, at the call, with a note at the callee's bound. R051E carries a fix-it adding `impl {I}` to the parameter. A bound that derives `{I}` meets it, and a forwarded pack (`print_all(args...)`) is held to the same rule per element.

```kairo
fn <T impl Named> one(x: T) -> string = x as string
fn <T> fwd(x: T) -> string = one(x)                  // error R051E
fn <T impl Named> fwd2(x: T) -> string = one(x)      // ok
```

### SC257E: `a value of type '{T}' can only be matched by a binding, '_' or 'default' (with a 'where' guard)`

A `match` pattern other than a binding or `_` on a value of a type parameter. No bound gives `T` variants, fields or values a literal could equal; a note points at the parameter.

**Fix:** bind the value and test it in a `where` guard through a bound's requirement, or match on a type whose variants are known (a generic ADT `Rep<T>` is fine).

### SC162E: `'{X}' does not conform to '{I}'`, in an instance a generic reached

A bound is checked where it meets a concrete argument, including in an instance that only another generic's body asks for: `outer<Metric>` calling `inner(Wrap<T> { item: a })` instantiates `inner<Wrap<Metric>>`, and its `U impl Named` bound is checked with `U = Wrap<Metric>`. The error is at the use that started the chain, the one written in your code. Notes name the bound and the missing requirement, then one note per step of the chain, innermost first, at the call in the generic's body that needed the instance:

```kairo
pub fn <U impl Named> inner(a: U) -> i32 { return a.name_len() }
pub fn <T impl Scalable> outer(a: T) -> i32 {
    return inner(Wrap<T> { item: a })      // note: in instantiation of 'inner<Wrap<Metric>>' required here
}
fn main() -> i32 {
    return outer(Metric { base: 3 })      // error SC162E: 'Wrap<Metric>' does not conform to 'Named'
}
```

A chain longer than five steps shows the innermost three, a note counting the steps left out, and the outermost two. `--cmax-generic-backtrace=N` changes the five; `0` shows every step. An instance that fails is reported once, at the first use that needs it.

**Fix:** make the argument conform (an extension can add the missing member to `Wrap`), or bound the outer generic so the call cannot be made with it.

### SC158E: `cannot decide whether a partial specialization of '{X}' applies to these arguments`

A [partial specialization selected by `requires`](../abstraction/requires.md#partial-specializations-selected-by-requires) matches an instantiation by its pattern, but its clause needs something the compiler does not compute while choosing (the `sizeof` of a struct, an `eval` function). It is not chosen, and the use is an error; a note points at the partial. The error is also reported at a type that names a member of an instantiation whose partial is selected by a conformance (`Pick<A, S>::Member`) when the argument does not meet that conformance; the note points at the conformance. Two partials that both apply with neither more specialized are `ambiguous partial specializations of '{X}' for these arguments` (SC157E).

**Fix:** select by the pattern instead, test a builtin type's size, or name the member in an expression where the argument conforms.

### SC228E: `every overload in the 'where' dispatch of '{f}' must have the same {what}; they compile to one function`

Besides the return type and `const self`, a [`where` group of generic functions](../abstraction/where.md#fallback-requirement) must agree on its type parameters' names and its bounds (`generic parameter names`, `bounds`). A second overload with no `where` clause is R029E, a redefinition.

### SC160E: `instantiation depth exceeds {n}: ...`

Each instance a generic body reaches can reach more. A chain that never ends, such as a function that calls itself with its argument wrapped once more, is reported once it is longer than `--cmax-generic-depth` (128 by default), at the use that started it. The message names the first three and the last three instances of the chain, and a note points at the call that would have gone one step deeper.

```kairo
pub fn <T> f(x: T) -> i32 {
    return f(Wrap<T> { item: x })   // note: 'f<Wrap<...<i32>...>>' is required here, instantiation 129 of the chain
}
fn main() -> i32 {
    return f(1)   // error SC160E: instantiation depth exceeds 128: 'f<i32>' -> 'f<Wrap<i32>>' -> ...
}
```

A pointer to the class itself at a bigger argument (`var p: *L<Wrap<T>>` in `L<T>`) is reported the same way, although following a pointer instantiates nothing.

**Fix:** end the recursion at a fixed type (dispatch on a value instead of a type, or stop wrapping), or raise the limit with `--cmax-generic-depth=N` when the chain is finite and just long.

### SC351E: a class derives its own type parameter in a form that is not supported

`'Hooked' cannot derive its type parameter 'A': {why}`. A generic class may [derive one of its own type parameters](../types/classes/inheritance.md#deriving-a-type-parameter); its body is checked once, against what the parameter's `derives` bound promises. The form is accepted when the parameter belongs to the class itself and is a type parameter (no pack, no value, no `: type`), has exactly one `derives` bound naming a class, is the class's only parameter base, and the edge is not `virtual`. The base is built by its default constructor, so a base initializer `A::A(self, ...)` cannot be written (`a base initializer for the type-parameter base 'A' is not supported yet: ...`), and the class cannot write its own `@copy` or `@move` constructor (`= default` or none is fine). The note points at the parameter.

**Fix:** give the parameter a class bound (`<A derives Base>`), or derive the class you mean directly. To pass constructor arguments to the base, derive a concrete class.

### SC352E: this type cannot be the base a generic class derives through its type parameter

`'Hooked<Sealed>' cannot derive 'Sealed': {why}`. `class <A derives Base> Hooked derives A` derives its argument, so `Hooked<X>` needs `X` to be a class that can be derived from: not `final`, with a default constructor. `X` must also leave the members of `Base` in place: it may override a `virtual` and add overloads, but a field with the name of one of `Base`'s, or a method with the name and parameter types of a non-virtual one, would be found first in each instance while the body was bound to `Base`'s. If `X` has a virtual destructor, `Base` must have one. The error is at the use; the note points at the base clause.

```kairo
final class Sealed derives Base { }
var h = Hooked<Sealed>()        // error SC352E: 'Sealed' is final

class Shadow derives Base { pub var n: f64 = 0.0 }   // Base has a field 'n'
var s = Hooked<Shadow>()        // error SC352E: 'Shadow' declares a field 'n' that hides Base's
```

**Fix:** use an argument that can be derived from: remove `final`, give it a default constructor, or rename the member that hides the bound's.

### S106E: a pack declared with '...' after its name

`a pack is declared with '...' before its name: '...T'`. A pack is declared with `...` before its name, in a generic parameter list (`<...T>`) and in a pack parameter (`...xs: T`). `<T...>`, `xs: T...`, `xs: ...T` and `xs...: T` are this error. The fix-its write the `...` before the name and remove the stray one, and the declaration is read as the fixed spelling. See [Pack expansion and forwarding](../expressions/functions/parameters.md#pack-expansion-and-forwarding).

### S107E: a pack expanded with '...' before it

`a pack is expanded with '...' after it: 'T...'`. A type pack, and a value pack passed as a call argument, is expanded with `...` after it: `Box<T...>`, `fn(T...)`. `Box<...T>` is this error. The fix-its remove the `...` and write it after the type, and the type is read as the expansion. The same holds for a call argument: `f(...args)` is this error, with fix-its that write `f(args...)`.

### S108E: '..' where a pack needs '...'

`'..' is a range; a pack is declared with '...' before its name: '...T'` / `'..' is a range; a pack is expanded with '...': 'T...'`. In a generic parameter list, a generic argument list and a parameter, `..` is read as the pack's `...`: `<..T>`, `xs: ..T` and `Box<T..>` are this error. The fix-it writes `...` where it belongs. In an expression `xs..` is an open range.

### S109E: a macro defined in an `eval if` branch decided after macros expand

`macro 'WORD!' is defined in an 'eval if' branch that is decided only after macros are expanded`, with a note at the part of the condition the preprocessor cannot decide. Macros expand before an `eval if` is folded, so a macro in a branch whose condition reads an `eval` constant, a comparison, a type fact, or (in a file with an `ffi` import) a name a header may define would exist whether or not the branch is kept. A condition of `true`, `false`, `!`, `&&`, `||`, parentheses and `defined!` is decided in time ([`eval if`](../compile-time/eval.md#eval-if)).

```kairo
eval if sizeof usize == 8 {
    macro WORD! { 8 }           // error S109E
}
```

**Fix:** define the macro outside the branch and select its value with an `eval` constant, or test the condition with `defined!` and literals only.

## Compile-Time Values

The errors of [array lengths and generic value arguments](../abstraction/generics.md#computed-lengths-and-arguments) that are computed at compile time.

### SC192E: `an array length can call only 'eval' functions; '{f}' is not 'eval'`

A length or value argument is computed at compile time, so a function it calls must be `eval`. A note points at the function; when it is yours, the fix-it adds `eval`. (`a generic value argument can call ...` is the same for an argument.)

### SC183E: `'{T}' cannot be the type of a generic value parameter: {why}`

An [eval class](../abstraction/generics.md#eval-classes-as-value-parameters) used as a value parameter's type must be structural: `{why}` names the first field that is not `pub`, is `mutable` or points to mutable memory (through nested fields: `its field 'inner' is a 'Hidden', and its field 'secret' is not 'pub'`), or the first of its constructors that is not `eval`, or a destructor. A note points at it.

### SC132E: a declaration-scope `eval if` depends on a type parameter

An [`eval if`](../compile-time/eval.md#eval-if) outside a function body chooses which declarations exist. A generic's members are the same for every instance, so they cannot differ from one instance to another. A condition that reads a type parameter (`is_trivially_copyable!(T)`, `sizeof T`) would need exactly that.

```kairo
class <T> Holder {
    eval if is_trivially_copyable!(T) {   // error SC132E: depends on T
        var fast: T
    } else {
        var slow: *T
    }
}
```

A condition inside a generic that names no parameter (`is_trivially_copyable!(Plain)`, `sizeof usize < 8`) is decided once, after types are resolved. The note (SC132N) spells the partial specialization to write instead.

**Fix:** select a type: declare each member set as a partial specialization chosen by a `requires` clause (`class <T> Holder<T> requires <condition>`). In a function body an `eval if` on a type parameter is decided per instantiation and needs no change.

### SC341E: `__builtin_is_declared` is not written as a query of one path

`'__builtin_is_declared' is written '__builtin_is_declared<path>()': {why}`. [`__builtin_is_declared<P>()`](https://www.kairolang.org/docs/library/core/intrinsics/#__builtin_is_declared) asks whether the path `P` names a declaration in the file the call is written in. `P` is a path of plain names between `<` and `>`, and the call takes no arguments. A template is named without its arguments; a pointer, an array or a function type is not a name. Declaring a function with that name is the same error.

```kairo
eval HAS = __builtin_is_declared<cxx::std::vector<i32>>()   // error SC341E
eval HAS = __builtin_is_declared<cxx::std::vector>()        // ok
```

A path that names nothing is not an error: the answer is `false`.

### SC342E: `__builtin_is_declared` is asked where its answer cannot be used

`'__builtin_is_declared' cannot be used here: {why}`. The answer belongs to one file, so it cannot decide the condition of an `eval if` in a type's body (a type has one list of members in every file that sees it), and in an extension's `requires` clause it must be a whole operand of the `&&` chain, not under `!` or `||`. An extension whose clause asks it cannot declare `impl`.

```kairo
class Text {
    eval if __builtin_is_declared<cxx::std::string>() {     // error SC342E
        fn to_cxx(const self) -> cxx::std::string { ... }
    }
}

extend Text requires __builtin_is_declared<cxx::std::string>() {   // ok
    fn to_cxx(const self) -> cxx::std::string { ... }
}
```


### SC470E: integer division or remainder by zero

An integer `/` or `%` (or `/=`, `%=`) whose divisor is 0 at compile time can only crash, so it does not compile. The divisor is 0 at compile time when it folds to 0 (a literal, a `const` or `eval` value, arithmetic on them) or is `sizeof` of a zero-sized type. In a generic, `sizeof T` is judged at each instance, and the error names the instance.

```kairo
const Z: i32 = 0
var a = n / Z              // error: the divisor is 0
struct Marker { }
fn <T> per() -> usize {
    return 64 / sizeof T   // error in 'per<Marker>': 'sizeof T' is 0 there
}
```

Code that a type fact rules out for the instance reports nothing: a branch on `sizeof T == 0`, or an `eval if`. A divisor known only at run time is not this error: a zero there still crashes. A float divided by 0 is infinity or NaN.

**Fix:** Divide by a value that is not 0, or branch on `sizeof T == 0` before the division:

```kairo
fn <T> per() -> usize {
    if sizeof T == 0 {
        return 0
    }

    return 64 / sizeof T
}
```

---

## Runtime-Sized Arrays

### SC406W: a 'const' length makes a runtime array

An array length is a compile-time value only when it is an integer literal, an `eval` constant, a generic value parameter, or an expression over those. A `const` holds its value at run time, so `[T; C]` with a `const C` is a runtime array: its length is read when the declaration runs, it does not bind to a `[T; 4]` parameter, and its storage is chosen at run time (the compiler still gives it fixed storage when it knows the value).

A note points at the 'const' declaration the length reads.

**Fix:** Declare the constant `eval` for a fixed array (the fix-it does), or keep `const` when a runtime array is what was meant.

### SC407E: array length or repeat count is not an integer

The length of an array type, `[T; n]`, and the count of a repeat literal, `[x; n]`, are integers of any integer type. A length read at run time is converted to `usize` when the declaration runs, and a negative one stops the program.

**Fix:** Write an integer expression, converting with `as` where the value is another type.

### SC408E: repeat literal copies a value that is not Copyable

A repeat literal evaluates its element expression once per element. When that expression is a place (a variable, a field), each element is a copy of it, so its type must be `Copyable`.

**Fix:** Write an expression that builds a new value, `[Conn(); 3]`, which is evaluated three times; or make the type copyable.

### SC409E: parameter length names a later parameter

The length of a runtime-array parameter, `[T; n]`, is evaluated from the arguments when the function is entered, in parameter order, and the argument's length is checked against it. A length can therefore read only the parameters before it and compile-time values.

A note points at the parameter whose length names the later parameter.

**Fix:** Move the length parameter before the array.

### SC410E: 'typeof' of a runtime array declares a variable

All runtime arrays of one element type are one type; the length belongs to each array object. `typeof a` over a runtime array names that type with no length, so a variable declared with it would have no length to be built with.

**Fix:** Write the length out: `var b: [u8; a.size()]`.

### SC413E: runtime array deduced as a generic argument

A generic function is instantiated once per argument type, and every instance needs the size of its types at compile time. A runtime array's length is known only when its declaration runs, so a parameter whose type is a generic parameter cannot take one.

A note points at the generic parameter that takes its type from the argument.

**Fix:** Take a slice of the element type, `[T;]`: a runtime array converts to one with no copy.

### SC414E: fixed and runtime arrays bound without 'as'

A runtime array's length is known at run time, a fixed array's at compile time. Neither binds to the other implicitly, except a fixed array given to a runtime-array parameter: a parameter, an initializer or an assignment of the other kind needs `as`, which compares the lengths and throws `ArraySizeError` when they differ.

**Fix:** Convert with `w as [i32; 3]`, inside a `try` that catches `ArraySizeError`.

### SC415E: pointer to a runtime array

A pointer is one address. A runtime array's length belongs to the array object, so a pointer to one could not say how many elements it reaches.

**Fix:** Take a slice, `[u8;]`, which carries the address and the length.

### SC416E: runtime array held as a value

A runtime array lives in the scope that declares it; it is not copied, moved or returned. A tuple member, a nullable, and an element or key of a vector, map or set are values, so none of them can be a runtime array.

**Fix:** Hold the elements in a vector, `[u8]`, or keep the array as a local and pass a slice.

### SC417E: constant argument length differs from the parameter's

A runtime-array parameter's length is evaluated from the arguments when the function is entered, and an argument of another length stops the program there. When both lengths are constants at a direct call, that stop would happen on every run, so the call does not compile.

A note points at the parameter whose length the argument does not match.

**Fix:** Pass the length the array has, `sum(3, v)`, or `v.size()`.

### SC418E: 'ffi "c"' function with a runtime array parameter used as a value

C's ABI passes an array as its pointer alone. A direct call to such a function checks the argument's length at the call, where the length is known. A `fn` value of it would call through C's ABI with no length to check, so the function cannot be read as a value.

**Fix:** Call the function directly, or wrap the call in a Kairo function and use that as the value.


---

## Layout Attributes

### SC474E: '@bitfield' on a field whose type cannot be a bit-field

`@bitfield(N)` stores a field in N bits. Only a field of an integer type, `bool` or a plain enum (one without payloads) can be stored that way: a float, a string, a pointer, a record or an enum with payloads has no value that fits in part of a byte.

```kairo
struct S {
    @bitfield(3) var f: f32     // error: '@bitfield' needs a field of integer, 'bool' or plain enum type
}
```

**Fix:** Change the field's type to an integer, `bool` or plain enum, or remove the attribute.

### SC475E: address of a '@bitfield' field

A `@bitfield(N)` field shares its bytes with the fields next to it and may start in the middle of a byte, so it has no address. `&s.f`, `const &s.f`, `unsafe &s.f`, `offsetof` of it, and passing it as an `@inout` argument (`g(&s.f)`) all need one. An extension method or operator that takes its receiver by reference (not `const self`) is also SC475E on a bit-field, as it needs the field's address; call it on a copy of the field, or declare it `const self`.

```kairo
struct S {
    @bitfield(3) var f: u8
}

fn bump(@inout x: u8) { x += 1 }

fn main() -> i32 {
    var s = S()
    bump(&s.f)                  // error: 'f' is a '@bitfield' field and has no address
    return 0
}
```

**Fix:** Copy the value into a local, work on the local, and store it back: `var v = s.f; bump(&v); s.f = v`. Reading and assigning the field (`s.f += 1`) need no address.

### SC476E: layout attributes that cannot be combined

Some layout attributes have no defined meaning together on one declaration:

- `@packed` with `@pack(N)` on one record: both cap every member's alignment, at 1 and at N,
  and the two caps contradict each other;
- `@bitfield(N)` with `@align(N)` on one field: a bit-field takes bits of a storage unit
  and has no alignment of its own.

`@packed @align(N)` is not one of them: its members are packed and the record is aligned at N.

```kairo
@packed @pack(4)
struct P {                      // error: '@pack' cannot be combined with '@packed' on one record
    var a: u8
    var b: u32
}
```

**Fix:** Keep one of the two attributes: `@packed` caps the members at 1, `@pack(N)` at N.

### SC477E: a layout attribute on a record whose layout Kairo cannot shape

`@pack(N)` above 1 and `@bitfield(N)` change how a record's fields are laid out, and the compiler works out that layout itself, so `sizeof`, `alignof` and `offsetof` give the sizes and offsets the program has, on every target. It cannot do that for every record:

- `@pack(N)` with N above 1 on a generic record, a class with a base or a virtual method,
  or a record with a field whose alignment is not known where the record is declared;
- `@bitfield(N)` on a field of a generic record or of a class with a base or a virtual
  method;
- `@bitfield(N)` in an `@pack(M)` record when the field's type is aligned above M: the two
  C++ ABIs place such a field differently.

`@pack(1)` is `@packed`, which has none of these limits.

```kairo
@pack(2)
struct <T> Box {                // error: '@pack(2)' cannot cap the members of a generic record
    var v: T
}

@pack(2)
struct R {
    @bitfield(3) var a: u32     // error: '@bitfield' is not supported on a field of an '@pack(2)' record
}
```

**Fix:** Use `@packed`, a field type aligned to M or less in an `@pack(M)` record, or move the packed fields into a struct of their own that is not generic and has no base.

---

## Not Yet Supported

### SC116E: a feature is not yet supported

The construct is part of the language but the current compiler does not handle it yet. The message names it:

```
{what} is not yet supported
```

It is reported for:

- `for ... in` over a Kairo `string` (`iterating a string is not yet supported`); vectors, sets, maps, slices, arrays and ranges work
- `label!` and `jump!` in user code
- `x.finally()` on a fixed-size array, a local of an `eval fn`, the variable of a C-style `for`, a call inside a `finally { }` block, or a whole assignment inside a `finally { }` block to a local `finally()` may have ended (`finally() on 'x': ... is not supported yet`)
- matching a string against a pattern that isn't a string literal or a constant initialized with one
- matching a record value against a literal-style pattern
- an initializer on an `eval` array-typed field (`eval E: [i32; 2] = [1, 2]`)
- in a constructor that initializes a `const` field or a field without a default: a constructor with an expression body; `try`, `finally`, an `inline` block, `label!` or `jump!` before the last such initialization; a `static` or array local declared before it and used after it
- a vector, set, map or f-string in an `eval` context (`a vector in an eval context is not yet supported`); a string literal is fine; an f-string hole that prints a lane vector is an f-string too
- an array length computed by C++ from an `eval` constant of the field's own class (`an array length computed by C++ from 'J', an 'eval' constant of the field's own class, is not supported`): inside its own body the class is incomplete. A note points at the constant; the fix-it moves it to module scope
- an array length or generic value argument that calls an `eval fn` (or reads an `eval` constant computed by one) in a declaration's type, a field or a signature (`... is not yet supported in a declaration's type; write it inside a function body, or make the constant fold`); inside a function body it is accepted
- a generic value parameter whose type is neither an integer nor an eval class (`<eval B: bool>`, `<eval F: f32>`, and a [lane vector](../basics/primitives/lane-vectors.md#generic-code) or mask)
- a generic record's field default that reads another field
- an attribute applied to an expression other than `@create T(args)` and `@destroy p`, which compile (`the expression attribute '@likely' is not yet supported`); the initializer form `@create T{...}` is rejected too
- `@unreachable`, and a user-defined attribute macro (`the attribute macro '@trace' is not yet supported: attribute macros are not expanded yet`)
- building or matching a [pack-expanded variant](../types/enums/adt.md#variadic-enums) at a type that depends on a generic parameter, and a pack-expanded variant's field whose type is built from the pack (`e: *E`)
- naming the panic result type `Panic<T, E...>` in source (`a panic result type cannot be named yet`): a panicking call's result is handled with `try` or propagated, not stored
- keeping a panic result in a variable (`a stored panic result is not yet supported`), such as `var copy = e` for a bare `catch e`'s binding (re-panicking it with `panic e` is fine), and a function type whose panic set names a generic parameter
- a call of a panicking `op []` that returns a pointer (`a call of a panicking place operator ('op []' returning a pointer) is not yet supported`), a cast through a panicking `op as` (`a call of a panicking 'op as' is not yet supported`), and `===` through a panicking `op ==`. Any other panicking operator is called like a function, its derived forms (`!=` from `==`, `<` from `<=>`, `+=` from `+`) included
- a method that implements two interface requirements, or overrides a method and implements a requirement, whose panic sets differ (`a method meeting both 'Source::read' and 'Stream::read', whose panic sets differ, is not yet supported`), with a note at each. Equal sets, written in any order, are fine
- a panicking interface requirement whose result names `Self` (`interface <E> Grow { fn add(const self, o: Self) panic(E) -> Self }`: `a panicking interface requirement whose result names 'Self' ('add') is not yet supported`); a requirement with a concrete result works, through a bound too
- a generic `panic` closure, a `panic` `async` function or closure, and a `panic` statement or a call that may panic inside such a body (bounded and unbounded generics are [supported](panic.md#generic-functions))
- a [generator that may panic](panic.md#generators) with an inferred set, called outside the header of a `for` loop (`a call of a generator that may panic, outside the header of a 'for' loop, is not yet supported`), or used as a value, a `panic` generator that is an interface requirement, a `virtual` method or an `eval` generator, and a generator whose panic set names a generic parameter
- a call whose callee's panic set names a generic parameter the call does not bind (no bound declares the requirement it calls)
- a `fn`, class, struct, union or enum declared in a function body that uses a generic parameter of the function or class around it (`'echo' is declared in a body and uses 'T', a generic parameter of 'wraps'; that is not yet supported`); a note points at the parameter. One that is generic in its own right, or names no outer parameter, compiles
- an `extend` in a function body
- a Kairo definition of a C++ constructor, destructor, function template or member of a class template (write it in C++)
- an `ffi` block in a function body (`an 'ffi' block in a function body is not yet supported`), a context binding (`x as var r { }`: `a context binding ('as var') is not yet supported`), a `test "name" { }` block (`a 'test' block is not yet supported`), and a pack expansion over a pattern, `Box<T>...`, `[T]...` or `*T...`, in a pack parameter's type (with or without the trailing `...`) or a type argument (`a pack expansion over a pattern is not yet supported`, with a note at the pack)
- [`where` dispatch](../abstraction/where.md) on a generic function with a pack parameter, a `virtual` or `override` method, an `extend` member, an operator, a constructor, an out-of-line definition, a forward declaration, a generator, an `async` function, a variadic function, or an overload with a default argument (`'where' dispatch on a generic function with a pack parameter is not yet supported`)

It means "not yet supported", not "invalid": the code is correct Kairo that the current compiler cannot build.

```kairo
struct P { var x: i32  var y: i32 }

fn by_name(p: P) -> i32 {
    var {x, y} = p        // error SC116E
    return x + y
}
```

> [!NOTE]
> For struct destructuring, read the fields one by one: `var x = p.x`.

**Fix:** rewrite around the construct for now. See [Status](https://www.kairolang.org/docs/status/).

---

## Scripts

The errors of [script mode](../modules/README.md#scripts): a file with top-level statements and no `fn main`.

### `script variable '{x}' is read before the line that gives it a value has run`

A top-level variable whose initializer is not a constant gets its value at its own line. Reading it in the top-level code above that line, or in its own initializer, reads a value that does not exist yet. A note points at the line.

```kairo
import std::io::println

fn load() -> i32 { return 1 }

println(f"{count}")      // error: read before its line
var count = load()
```

**Fix:** move the read below the line, or give the variable a constant initializer.

### `'{f}' reads script variable '{x}' before the line that gives it a value has run`

A top-level call, made above `x`'s line, of a function in the file that reads `x` on every path. Notes point at the read and at the line. A function that reads it only on some path, or through another function, is not reported: that read is checked when it runs, and stops the program with `script variable '{x}' used before its line ran ({file}:{line})`.

**Fix:** call the function after the line.

### `this 'jump!' crosses the line that gives script variable '{x}' its value`

A top-level `jump!` whose path passes over a line whose initializer runs there: forward, the initializer would be skipped while the reads after the label assume it ran; back, it would run again. Notes point at the line and at the label. (A `jump!` written by the user is also [SC116E](#sc116e-a-feature-is-not-yet-supported) for now.)

### `a file with 'fn main' cannot also have top-level statements; 'main' is where the program starts`

The statements would never run. A note points at `main`.

**Fix:** move them into `main`, or delete `main` to make the file a script.

### `a top-level statement runs only in the program's root file; this file is imported as a module`

Only the file the program starts from runs top-level statements. An imported module, or a `.k` file included from C++, runs none.

**Fix:** move the statement into a function, or into the file the program starts from.

### `two script files in one program: '{a}' and '{b}' each run top-level statements as 'main'`

Every command-line input may be a script, and each script is a `main`, so two in one link are two programs. Reported at the second script's first statement, with a note at the first's. Compiling them with `-c` and no link is not an error.

### `a top-level 'return' gives the program's exit status, an integer; this value is a '{T}'`

A top-level `return` returns from the script's `main`: bare it returns `0`, and a value must be an integer.

### `'{x}' redefined`

A name defined twice in one scope; at the top level that includes two bindings of one name, whatever keyword declares each (`static count` and `var count`). A note points at the first. When both are file-scope bindings, a fix-it renames the second to the first free `{x}2`, `{x}3`, ...; a duplicate field or local gets the error and the note only.

---

## Control Flow

### SC003W: unreachable code

Message: `unreachable code; the statement above always transfers control out of this block`

A statement can never run because the one before it in the same block always leaves: a `return`, `break`, `continue`, `panic` or `jump!`; a call to a function that returns `!`; an `if` with an `else` whose every branch leaves; an exhaustive `match` whose every arm leaves; or an infinite `loop` / `while true` that no `break` exits.

```kairo
fn stop() -> ! { loop { } }

fn f(c: bool) -> i32 {
    if c { return 1 } else { return 2 }
    return 3         // warning SC003W
}

fn g() -> i32 {
    stop()
    return 0         // warning SC003W
}
```

One warning covers the whole dead run of statements, up to the end of the block or the next `label!` (a `jump!` target makes what follows it reachable again). A note points at the statement that leaves. A `return` inside a closure ends only the closure, so code after the closure is not affected. A `match` arm that can never match is reported separately, as SC121E.

The top level of a [script](../modules/README.md#scripts) is a block too: code after a top-level `return` is reported. A declaration between the statements (a function, a type, a binding with a constant initializer) is never dead code and is left out of the warning and its fix-it; the dead code after it gets a warning of its own.

**Fix:** delete the dead statements (the fix-it does), or move them above the statement that leaves. See [Control Flow](../expressions/control-flow.md).

---

## Const Lint (opt-in)

These warnings are off by default. Turn them on with `-Wconst-self`. Each comes with a fix-it, so a whole tree can be updated in one pass.

### SC273W: a method never mutates `self`

Message: `method '{f}' never mutates 'self'; declare it 'const self'`

The method takes `self`, but nothing in its body changes the object. Every use of `self` reads a field, calls a `const self` method, or passes the object somewhere it is only read. A call to another method of the same file that this warning also finds counts as a read: the methods are decided together.

```kairo
class Counter {
    var n: i32 = 0

    fn get(self) -> i32 { return self.n }      // warning SC273W
    fn twice(self) -> i32 { return self.get() * 2 } // warning SC273W: get() only reads
    fn bump(self) { self.n += 1 }              // no warning: writes self.n
}
```

No warning for a method that writes a field, calls a method that is not `const self` and is not found const-able itself, takes `&self`, or uses `self` inside a closure. Also none for a constructor, `op finally`, an assignment operator, a `virtual` or `override` method (or any method of a class with a polymorphic base), a method of a type or extension that implements an interface, a generic method or a method of a generic type, and an out-of-line definition.

**Fix:** write `const self` (the fix-it inserts `const`).

### SC274W: an `@inout` parameter is never mutated

Message: `'@inout' parameter '{x}' is never mutated; declare it 'const'`

`@inout` tells callers the function may change the argument, so each caller has to pass a mutable place. This body only reads it. `const` passes the argument without a copy too, and a caller may then pass a constant or a temporary.

```kairo
fn total(@inout xs: [i32]) -> i32 {   // warning SC274W
    var s = 0
    for x in xs { s += x }
    return s
}
```

A by-value parameter of a copyable record type that is never mutated is SC224W, which is on by default. A MOVE record is exempt, since taking ownership is the point of the parameter, and so is a trivially copyable record:

```
parameter 'x' is never mutated; declare it 'const'
```

The fix-it adds `const`. For a `priv` function or one local to another function the parameter is then passed as `const T&` either way, because the compiler already infers it. For a function other files can call (`pub`, `prot`, `internal`, `ffi`) the written by-value form is kept, so adding `const` is what makes the parameter a reference. See [How `x: T` is passed](../expressions/functions/parameter-modes.md#how-x-t-is-passed).

**Fix:** replace `@inout` with `const` (the fix-it does), then drop the `&` at each call: `total(&v)` becomes `total(v)`. The fix-it edits only the declaration, so the calls report an error until they are changed.

---

## Generators


### SC290E: a destructor cannot be `eval`

`eval fn op finally` is rejected: a compile-time object is never destroyed.

### SC291E: a constant index past a fixed array's extent

`index {k} is out of range for '[T; N]', which has N elements`. A constant index into a fixed array is checked at compile time; valid indices are `0..N-1`.

The same check applies to a constant lane index of a [lane vector](../basics/primitives/lane-vectors.md#lanes): `index 5 is out of range for '__builtin_f32x4', which has 4 lanes`, also inside an `eval` context. A negative constant index is SC075E, as for an array.

### SC292E: a kind bound is not met

`'T' is not a class, so it cannot be 'T'`. A generic parameter bounded `: class`, `: struct`, `: enum` or `: union` was given an argument of another kind. The note points at the bound.

SC249E also covers a by-value parameter, return or field of an abstract class, and SC227E a by-value parameter of a record that is only forward-declared.

### SC111E: `yield` where nothing can yield

`yield` is allowed only in a function declared `-> yield T`. It is an error outside a function, inside a closure, or in a function with any other return type.

```kairo
fn count() -> i32 {
    yield 1          // error SC111E
    return 0
}
```

**Fix:** declare the function `-> yield T`, or remove the `yield`. See [Generators](../expressions/functions/generators.md#generators).

### SC112E: this kind of function cannot be a generator

`main`, constructors, destructors (`op finally`), `eval` functions, C-variadic functions, and functions returning `!` cannot be declared `-> yield T`.

```kairo
fn main() -> yield i32 { }   // error SC112E
```

**Fix:** move the sequence into a separate `-> yield T` function and call it from here.

---

## Moves, Loops and Foreign Blocks

### SC052E: a value is used after being moved

`'h.p.a' is used after being moved`. The storage does not have to be a whole variable: a field, a field of `self`, what a pointer points at, or a container an element was moved out of. The notes say where the move happened:

- `'x' was moved here, into 'a'`: a move in the same function.
- `by the call to 'take_a'`, with a second note at the move inside that function: the function returned while a part of `self`, of an `@inout` argument or of a pointee was still moved-from.
- `by the call to 'push', when it returns true` (or `when it does not return null`, `when it panics`): the function moves only on that outcome, and the use is on a path where it happened.
- `by the call to 'native', whose body cannot be read and is taken to move it`: a function with no body. Write its parameter `@move` if it takes the value, or `const` if it only reads it.
- `by the call to 'steal'`, with a note in a C++ header: the C++ body moves out of a `T&` or `T*` argument.

Assign a new value to the storage before using it again. See [Moves](../memory/moves.md#moving-a-part).

### SC298E: a loop binder the `op in` does not bind

`'for *p' does not bind what 'op in (self)' yields: 'i32' binds only 'for p'; to bind a pointer to the element, declare 'op in (self) -> yield *i32'`. What a type's `op in` yields decides which loop binders are allowed; the fix-it rewrites the binder to the nearest allowed one. See [Iteration: `op in` and loop binders](../abstraction/operator-overloading.md#iteration-op-in-and-loop-binders).

### SC299E: the two iteration forms yield different kinds

A type's `op in (self)` and `op in (const self)` must both yield values, both `*T`, or both `unsafe *T`.

### S096E: `'unsafe' comes before 'const' in an address-of`

`const unsafe &x` is written `unsafe const &x`, the order of the type it makes (`unsafe *const T`). The fix-it swaps the two words.

### S095E: an inline foreign block in a language Kairo does not embed

`'inline "c++"' is not part of Kairo: declare the code in a header and import it with 'ffi "c++" import'`. Only `inline "asm"`, inside `unsafe`, is an inline foreign block.

### SC300E: a `requires` clause does not hold

`'Dog' implements 'Named' and 'Dog' derives 'Base'` ... `this is false for T = i64`. A declaration was used with arguments for which its `requires` clause is false. The note says which part of the clause is false and why.

### SC301E: a `const` argument to a `@move` parameter

`'a' is const, so it cannot be passed to a '@move' parameter`. A `@move` parameter takes the value out of its argument, which a `const` binding does not allow. Pass a non-const value, or a copy. The same holds for `cxx::std::move(x)` of a const place whose type cannot be copied (an element of a const container, a const binding, a field of `const self`).

### SC302E: a copy the class cannot make

`'Box' cannot be copied here: ... its copy constructor takes a non-const 'other' (C++ 'Box(Box&)') and it has no move constructor`. A class whose `@copy` constructor takes a non-const `other` is copied from a `const` object, assigned a temporary, returned, or put in a C++ container. The fix-it writes `@copy fn X(self, const other: Self)`.

### CL002E: a C++ template instantiated from this Kairo code does not compile

`instantiating function template specialization 'count_of<Bag>' here does not compile in C++: no member named 'count' in 'Bag'`. The error is placed at the Kairo call; the reason is the message from instantiating the imported C++ template, and its location in the header is a note. `--diag-cxx-chain` prints every instantiation step. C++ reports a failing instantiation once, at its first use.

### SC303E: a local is used after `finally()`

`x.finally()` ran the local's destructor, and something reads, calls or assigns `x` afterwards on a path from the call (`use of finalized value 'x'`). Assigning the whole local a new value is not a use: it builds a new object there. Writing a part of it is. The note points at the `finally()` call. Move the use before the call, or declare a new local for the new value.

### SC304E: a local is finalized twice

A second `x.finally()` is reached on a path where the first already ran (`'x' already finalized`), for example once in a branch and again after it, or once in a loop body. Call it once on each path.

### SC305E: `finally()` on something that is not a local

`finally()` ends a local variable declared in the body that calls it. A parameter, `self`, a field, a global, a static, or a local of an enclosing function seen from a closure is destroyed by its owner (`finally() has no effect on 'p'; it is a parameter, which the caller destroys`). Move the value into a local first. With a trivially destroyed local the call is accepted and does nothing (SC305W, `finally() has no effect on 'n'; its type 'i32' is trivially destroyed`).

### SC320E: overloads a generic's bounds do not decide

`call to 'say' cannot be resolved in this generic body: ...`. Overloads that differ only in their `requires` clauses are chosen from the generic's bounds where the call is written. Each note names the bound that selects a candidate, or says none can (a negated conformance, a value predicate).

### SC330E: a function specialization that matches no primary

`fn <> name<Args>(...)` replaces the body of one generic function for those arguments. It is an error when no generic `name` is in scope, when the arguments do not fill every generic parameter, when the signature is not the primary's with the arguments substituted (parameter types and modes, return type, qualifiers), or when more than one primary matches. The note points at the primary and names the part that differs.

### SC331E: a primitive type's name cannot name a declaration

`var u8 = 1` is an error: `u8` always denotes the type, so the variable could never be read. Choose another name; a name containing `#`, such as `#u8`, is a plain identifier.

### SC310W: `&x` converted to a pointer to const

`'&' makes a '*T' where a '*const T' is expected; write 'const &' to take a pointer to const`. The fix-it inserts `const `. Not reported for the `&` marker of an `@inout` argument, for `const &x` or `unsafe &x`, for a pointer held in a variable, inside macro bodies, or in library code. On by default; `-A SC310W` silences it.

### SC333E: two method specializations both apply

A specialization for every instance (`extend <T> G<T> { fn <> m<i32>... }`) and one for an instance (`extend G<u8> { fn <U> m... }`) both apply to a call, and neither fixes both arguments. Specialize the combination in an extension of the instance (`extend G<u8> { fn <> m<i32>... }`).

### SC332E: an interface is not a type

An interface is a set of requirements with no values of its own. A pointer to an interface not declared `virtual` is this error too. It cannot be the type of a variable, parameter, field or return value, an element or generic argument, or the operand of `sizeof` / `alignof`. Bound a generic parameter with it (`fn <T impl Shape> f(x: T)`).

### SC162E: a declared `impl` does not hold

`'Sq' declares 'impl Shape' but does not conform to it: it has no 'name' with the requirement's signature`. Reported at the `impl` clause of a class, struct or union, or of an `extend X impl I`, with a note at each missing requirement in the interface and a fix-it that inserts a stub for each missing method. It is `SC161E` when only associated types are missing. A generic type is checked only for what no type argument can change. See [Declared `impl` is checked at its clause](../abstraction/interfaces/README.md#declared-impl-is-checked-at-its-clause).

### SC162E: an unmarked member does not satisfy an interface

`'Bump' does not conform to 'Allocator': its 'alloc' is not public`. A member with no visibility written is not public, so it does not make its type conform. Write `pub` on the member. The same code reports `cannot choose an overload here: 'Cfg' has a 'copy' that would implement 'CopiesItself', but it is not public`, with a fix-it adding `pub`.

### SC364E: an allocation attribute with an operand it cannot take

`@create` and `@try_create` take a construction, `@create T(args)` or `@create T { field: value }`; `@alloc` takes a type and constructs nothing; `@destroy` takes one pointer. Each applies to the one unary expression after it, so a member of the new object is reached through parentheses: `(@create T(args))->member`, which the fix-it writes. `@create Config(8080).port`, `@create 3`, `@alloc Config(8080)`, `@destroy(a) b` and `@create [T](...)` (a type that is not a name; give it a `type` alias) are this error.

An allocation attribute also takes no generic arguments: `'@create' takes no generic arguments` / `'@destroy' takes no generic arguments`. `@create<T>(args)` is written `@create T(args)` (the fix-it); `@destroy<T>(p)` is written `@destroy(p)` or `@destroy p` (the fix-it removes the arguments), since `@destroy` infers the type from the pointer. See [`@create` and `@destroy`](../compile-time/attributes/builtin.md#the-allocation-attributes).

### SC365E: an allocation attribute given arguments it does not take

The allocation attributes take keyword arguments only, each form a fixed set: `count:`, `size:`, `new_size:`, `align:`, and `in: A` on every form. A missing, unknown or repeated keyword, a positional argument (`@create(Arena) T()`: write `in: Arena`), a combination no form has (`@alloc(size: 64)` needs `align:`) and an `in:` that is not a type are this error. See [the allocation attributes](../compile-time/attributes/builtin.md#the-allocation-attributes).

### SC366E: `@set_scoped_allocator` written where it does not apply

The attribute takes one type argument and goes on a function with a body, a block, a class or a struct. It is this error with no argument, several, a keyword argument or an argument that is not a type; on a function with no body (a declaration, `= default`, an interface requirement, an `ffi` function); on a function or method with an expression body and no written return type; on an `extend` (the fix-it removes it; put it on the type); twice on one class or struct; and on a class or struct in a build with no allocation module (`--no-builtins`). See [`@set_scoped_allocator`](../compile-time/attributes/builtin.md#set_scoped_allocator).

### SC367E: a scoped allocator open across a `yield`

A scope stays in effect for everything the thread runs until it closes, and scopes close in reverse order. A generator that yields inside a `@set_scoped_allocator` function or block, or a generator method of a class or struct with the attribute, would hand control back with its scope open. Open the scope on a block with no `yield`, or write the generator as a free function that takes the object. A generator declared inside a scoped function is not inside the scope.

### SC368E: a value that owns memory leaves its allocator scope or arena

A string, a container, or any value whose destructor frees memory holds blocks from the allocator in effect where it was built: inside a `@set_scoped_allocator(A)` function or block that is the scope, and inside a method of a `@set_scoped_allocator(A)` class or struct it is the object's arena. These are errors:

- returning or raising such a value while a scope or an arena is open;
- storing it where it outlives the scope: a static, a variable declared before the scope opened, or a place reached through a parameter (in a method of an arena class, a field of `self` may take it);
- outside the methods of an arena class: calling a non-`const` method on a field that owns memory, assigning to it, writing an element of it, or moving it or a part of it out;
- inside an allocator scope, changing a value that owns memory and outlives the scope: a non-`const` method call, an element store, a compound assignment or an `@inout` argument.

A use of an arena class's field from outside its methods is allowed when the innermost scope serves the class's allocator and the object dies inside that scope; a move out of the field is still an error.

**Fix:** grow the value before the scope opens or after it closes, keep it inside the object, or `.copy()` it.

### SC369E: a function that cannot be exported with a C name

`generic function 'f' cannot be exported: ...` / `parameter 's' of 'greet' has type 'string', which is not a C type` / `'f' returns '[i32]', which is not a C type` / `parameter 'x' of 'f' is passed @inout, as a C++ reference, which C has no type for; take a pointer instead`. An [`@export("name")`](../compile-time/attributes/builtin.md#export) function is also a C function, so it cannot be generic, `eval` or `async`, or able to panic, and every parameter and its result must be a C type passed by value: `bool`, an integer of at most 64 bits, `f32`, `f64`, a pointer, an `unsafe fn` pointer or a plain enum. A zero-sized parameter or result (`void` as a parameter, a record with no fields) is an error too: C has no zero-sized type both sides agree on, so pass a pointer or leave it out. A note points at the attribute.

### SC370E: two functions define one C symbol

`'render' is already the C name of 'render_table'; two functions cannot define one C symbol`. Two `@export` attributes in one file give the same name, or one gives the name of an `ffi "c"` function the file defines. A note points at the first. The same name exported from two files is a duplicate symbol at the link.

### SC371E: a field of a record with no constructor has no default and no value to assume

`'Holder' declares no constructor, so field 'mode' needs a default, and 'Mode' is an enum with payloads, so no variant is its default`. A field of an enum with payloads, a record without a default constructor, or an array of these is the error. A field of `bool`, a mask, a safe pointer or a closed enum with no variant of value 0 is not: it stays unset until it is set (SC179E at a read before). A struct or class that declares no constructor is built by its implicit default constructor or by braces, and either way a field with no initializer starts from its type's default. A field of `bool`, an enum with payloads, a record without a default constructor, or an array of these is an error at the record, once per field, with a note at the field. Using the record is not a second error. A `const` field and a field whose type is a generic parameter are not this error.

**Fix:** give the field an initializer, or, in a class, declare a constructor that sets it. See [Default Initialization](../basics/variables.md#default-initialization).

### SC372E: an allocation count that is not an integer

`the count of '@cxx::new [T; n]' is an integer, not 'f64'`. The count of `@cxx::new [T; n]` is a number of elements, so it must be an integer.

**Fix:** convert a computed value with `as usize`.

### SC373E: a move out through a pointer or a reference

`cannot move a value of type 'Tok' out of 'p->a': it is reached through a pointer or a reference`. A value reached through a pointer or a reference (`p->f`, `*p`, `p[i]`) belongs to the object it is part of, and moving it out would leave that object moved-from for every other reader. Notes name the transfer and the borrow that avoids it.

**Fix:** copy it (`p->a.copy()`), borrow it (`var *a = &p->a`, the fix-it), or hand it off with `std::move(...)`. See [Moving out through a pointer or reference](../memory/moves.md#moving-out-through-a-pointer-or-reference-sc373e).

### SC374E: `override` on a method no base declares `virtual`

`'g' is marked 'override' but overrides nothing: no base of 'Derived' declares a 'virtual' method 'g' taking 0 parameters`. `override` needs a base method of the same name and number of parameters, declared `virtual`.

**Fix:** match the base method's name and parameters, mark the base method `virtual`, or drop `override`.

### SC375E: `virtual` or `override` on a function that cannot be virtual

`'h' cannot be 'virtual': a function that is not a method is never virtual and overrides nothing` / `'g' cannot be 'virtual': a method declared in an extension is never virtual and overrides nothing`. Only a method in a class's own body takes a dispatch slot.

**Fix:** remove the keyword, or move the method into the class.

### SC376E: a constructor declared in an extension

`a constructor of 'S' cannot be declared in an extension; an extension adds no constructors`.

**Fix:** declare the constructor in the record, or write a static method that builds the value. See [Extends](../abstraction/extends.md).

### SC378E: a special member named as a value

`'copy' on a 'i32' is its copy constructor, which is not a value; call it, as 'x.copy()'` / `the destructor is called as 'x.finally()'; it is not a value`.

**Fix:** call it with `()`.

### SC379E: an argument borrows a value that a later argument moves

`'f' is borrowed by this argument and moved by a later argument of the same call, so the call reads a moved-from value`. A note points at the move. See [Borrowed and moved by the same call](../memory/moves.md#borrowed-and-moved-by-the-same-call).

**Fix:** pass `f.copy()` to the moving parameter, or move into a local first.

### SC380E: an operator in an extension of a nullable type

`an extension of a nullable type cannot declare an operator yet; write a method, or extend the non-nullable type`. A binary operator on the nullable of a record is the one allowed form.

### SC381E: an allocation function called by name

`'create' is not called by name; write '@create T(args)'`. `create`, `try_create`, `alloc` and their `_in` and slice forms are used through their attribute form, and the message names it. See [the allocation attributes](../compile-time/attributes/builtin.md#the-allocation-attributes).

### SC382E: `finally()` called with arguments

`'finally()' takes no arguments`.

**Fix:** call `x.finally()`.

### SC383E: a range in a generic body with no element type

`this range has no element type: a bound is typed only per instance and the other bound has no type of its own`. A note points at the bound that only the instance types.

**Fix:** give a bound a concrete type, or declare the range's type.

### SC384E: an operator that a nullable and its payload type both declare

`'op +' on 'Both?' is ambiguous: 'Both?' declares it, and 'Both' has one too; which one a nullable operand calls is not decided yet`. Notes point at both declarations.

**Fix:** call the one you mean as a method, or unwrap the operands.

### SC385E: declaration type inference nested too deep

`inferring the type of 'v12' exceeded the nested scope limit (12)`.

**Fix:** write a type somewhere in the chain, or raise the limit with `--cmax-scope-depth`.

### SC386E: a binder form that a loop over a dependent range cannot take

`a loop over a C++ range that depends on a type parameter binds a name, '*name' or '_' (no type, no '?', '*' only on a single binder)` / `a loop over a range whose bound only the instance can type binds one name or '_' (no type, no '*' or '?')`. In a generic body the element type of such a range is the instance's, so a typed binder, a `?` binder or several binders are errors.

### SC387E: a mutable pointer binder over a stored generator value

`'for *x' over the generator value 'g' points to const: the loop cannot see what it yields, so a write through 'x' could be lost; write 'for const *x'`.

**Fix:** use `for const *x`, or loop over the generator call directly.

### SC005W: a name reserved for C++ interop

Kairo names reach C++ unchanged (in `--emit-headers` headers and through `#include "file.k"`), so a name C++ reserves is warned. `__x` and `_Upper` warn on every name, fields, parameters and locals included. A plain leading underscore (`_count`) warns only on a declaration C++ code can name: a `pub` one, or an unmarked or `prot` one in a file under a `module.k`. `priv` declarations, parameters and locals do not warn.

## Naming Conventions

### SC388W: a name that does not follow the naming convention

Message: `constant 'max_size' is not UPPER_SNAKE_CASE; the convention is 'MAX_SIZE'`. The first word names the kind (`variable`, `parameter`, `field`, `function`, `constant`, `struct`, `generic parameter`, ...) and the message names the conforming spelling when there is one. The conventions are in [Naming Conventions](../basics/variables.md#naming-conventions): variables, parameters, fields, pattern bindings, functions and methods are snake_case; constants (a file-scope `const`, an `eval` binding, a generic value parameter) are UPPER_SNAKE_CASE; types and generic type parameters are PascalCase.

```kairo
const max_size = 64           // warning SC388W
struct http_server { }        // warning SC388W
fn GetName() -> string { return "" }   // warning SC388W
```

Leading and trailing `_`, the `#` escape and digits are not part of the test. Not checked: constructors, operators, `main`, enum variants, modules, overrides, names C or C++ spells (`ffi`, imported, `@export`), names a macro expansion makes, and library code.

**Fix:** the fix-its rename the declaration and every name in the same file bound to it (uses, calls, member accesses, type names, named arguments, initializer fields, other declarations of it, the constructors of a renamed type). Uses in other files are not edited. No fix-it is offered when the rename could break the file: a use a macro expansion makes, a same-spelled name nothing is bound to (a use in a generic body), or the new spelling already naming something else. To keep a name, put `@no_warn(SC388W)` on its declaration, or pass `-A SC388`.

### SC393E: an extend of a type a final extend closes

A `final extend` closes the type it extends: no other `extend` block of that type may be written in a file that sees the final one. This covers a plain extend and an `extend X impl I`, in any file or module, before or after the final block. A generic `final extend <T> Box<T>` closes every instance its pattern matches; `final extend Box<i32>` closes `Box<i32>` alone.

```kairo
struct Point { var x: i32 = 0 }
final extend Point { pub fn len(const self) -> i32 { return self.x } }

extend Point { pub fn twice(const self) -> i32 { return self.x * 2 } }   // error
```

The note points at the `final extend`.

**Fix:** move the members into the final block, or remove `final` from it.

---

## Characters and String Literals

### S011E: a character that cannot appear in source

`NUL byte in source; a source file is text and cannot contain U+0000` / `character U+1F600 cannot appear in an identifier, or anywhere outside a string, a character literal or a comment` / `character U+0301 cannot start an identifier` / `character '$' cannot appear outside a string, a character literal or a comment`. A NUL byte is an error anywhere in a file, in a string or comment too. A non-ASCII character outside a string, character literal or comment must be `XID_Start` / `XID_Continue` (part of a name) or `White_Space`. `$`, a backtick, `\` outside a literal and DEL are not part of any token: a run of them is reported once, where it reaches code; inside a macro argument that is stringified or dropped it is not an error. See [Identifiers](../basics/variables.md#identifiers).

### S022W: `\{` or `\}` outside an f-string

The escape is the brace and the literal is kept; the fix-it removes the backslash.

### S025W: an octal escape outside a byte string

`octal escape '\033' outside a byte string; write '\x1b' (octal escapes are for byte strings, b"...")`. The fix-it writes the hex escape.

### S097E: malformed byte string

One of: a non-ASCII character in `b"..."`; `br` / `rb` (no raw byte string); `bf` / `fb` (no interpolation); a suffix; a byte string joined with a string. `\u` / `\U` in a byte string is S029E, `\b` is S032E. See [Byte strings](../basics/primitives/README.md#byte-strings).


### S104E: a base prefix with no digits

`'0x' must be followed by at least one base-16 digit`. `0x`, `0b` and `0o` need at least one digit of their base.

**Fix:** write the digits.

### S105E: a character literal that does not hold one character

`empty character literal` / `character literal holds 2 characters; it must hold exactly one`. A character literal holds exactly one character. The fix-it offers a string literal when the literal is plain.

### S064E: a prefixed string as an ffi language or header path

`the language of 'ffi' is a plain string; remove the 'r' prefix` / `an ffi header path is a plain or raw string; remove the 'b' prefix`. The language string takes no prefix; the header path is a plain or a raw string, never `f` or `b`. The fix-it removes the prefix, except when the prefix keeps a letter the path takes (`rf`). See [FFI Header Imports](../modules/imports.md#ffi-header-imports).

### S060E: a prefixed string as the language of `inline`

`the language of 'inline' is a plain string; remove the 'r' prefix`. The fix-it removes the prefix.

## Portability

### P003E: a primitive type is not available on the target

`f80` exists only where the target ABI's `long double` is x87 extended precision. The error names the target and what its `long double` is.

**Fix:** use `f64` where `long double` is binary64, or `f128` where it is binary128. See [Primitives](../basics/primitives/README.md#f80-follows-the-targets-long-double).

Under `--kernel-mode` on x86-64 the message is `'f80' needs x87, which --kernel-mode turns off`; use `f64`, or build without `--kernel-mode`. `f16` gives `'f16' needs SSE2, which this compile does not have`, and `bf16` says the same for `bf16`.

### P011E: a target Kairo programs cannot be built for

`target 'wasm32-unknown-unknown' is not supported: a WebAssembly target with no operating system has no C library, which Kairo's runtime needs`, with a note naming `--target=wasm32-wasi`. Any WebAssembly triple with no operating system is refused this way (`wasm32`, `wasm32-unknown-none`, `wasm64-unknown-unknown`), with or without `--freestanding`, when Kairo code is compiled or linked: a `.k` input, a C++ input that includes a `.k`, or an object that carries Kairo code. A plain C or C++ build for such a target (with `kcc`, or `kairo` given only C/C++ inputs) is not refused. A `wasm32-wasi` module also runs in a browser: see [Kairo in the browser](https://www.kairolang.org/docs/toolchain/kairo/#kairo-in-the-browser).

### P007E: bundled sysroot for the target is malformed

A `--target` matched a folder under `<prefix>/sysroot/`, but the folder is not a directory, has no `SYSROOT.toml`, the manifest does not parse, or its `llvm_version` is of another major than the compiler's LLVM. A note says which.

**Fix:** restore the manifest by re-extracting the sysroot, rebuild a sysroot made for another LLVM with `ksys build <target> --out <dir>`, or remove the folder to fall back to `--sysroot`. See [Cross-compilation](../interop/toolchain.md#cross-compilation).

---

## Value Arms

The value forms of `if`, `match`, and `try`. See [Control Flow](../expressions/control-flow.md#if-as-an-expression-ternary-equivalent).

### S073E: braced value arm in an 'if', 'try' or 'match' expression

Messages:

- `value arms are written '=> expr'; '{ }' arms are statement-only`
- `an arm is a single expression, not a block; use a statement expression '({ ... })'`
- `a statement arm takes no '=>': write the block alone`
- `a value arm takes no braces: write the value after '=>'`

#### value arms are written '=> expr'

the expression forms of `if`, `try` and `match` give each arm its value with `=>`. a `{ }` after a control keyword is always a statement block, so braces cannot hold an arm's value. `=>` introduces exactly one value expression.

##### example

```kairo
var z = if a == b { 2 } else { 0 }                  // error
var n = try { parse(s) } catch { 0 }                // error
var k = match s { case 2 { x + y } default { 0 } }  // error
```

##### how to fix

replace each `{` with `=>` and drop its `}`; the fix-it does this when the braces hold a single expression:

```kairo
var z = if a == b => 2 else => 0
var n = try parse(s) catch => 0
var k = match s {
    case 2 => x + y
    default => 0
}
```

an arm that needs several statements belongs in the statement form (`if c { ... }`, a statement-form `match`), or in a `({ ... })` statement expression. to `try` a brace expression such as a set literal, parenthesize it: `try ({1, 2}) catch => {}`.

##### '=>' followed by braces

an arm is one form or the other, never both. `=>` and braces together is how an arm is written in languages whose arms are blocks:

```kairo
match x {
    case 1 => { e }           // error: a value arm takes no braces
    case 2 => { x(); y(); }   // error: a statement arm takes no '=>'
}
```

```kairo
match x {
    case 1 => e               // value form: the arm yields e
    case 2 { x(); y(); }      // statement form: the arm yields nothing
}
```

the fix-it drops the braces around a single expression and drops the `=>` in front of statements. a one-element set literal as an arm's value takes a trailing comma: `=> { e, }`.

### S073E: `unsafe { e }` in an expression

`'unsafe { e }' in an expression is a set literal; the expression form is 'unsafe (e)'`. In expression position the braces after `unsafe` hold one element of a set literal, not a block. The fix-it rewrites the braces to parentheses:

```kairo
var a = unsafe { 1 + 2 }   // error
var b = unsafe (1 + 2)     // ok
```

A set with two elements or a trailing comma (`unsafe { 1, 2 }`, `unsafe { 3, }`) stays a set, and the statement block `unsafe { a = 5 }` is unchanged.

### S074E: expected '=>' before a value arm

Messages:

- `expected '=>' after condition`
- `expected '=>' after 'else'`
- `expected '=>' after pattern`
- `expected '=>' after catch arm`

#### expected '=>'

in the expression forms of `if`, `try` and `match`, the condition, the `else`, the case pattern and the catch arm are each followed by `=>` and then the arm's value.

##### example

```kairo
var z = if c 1 else => 2      // missing '=>' after the condition
var z = if c => 1 else 2      // missing '=>' after 'else'
```

##### how to fix

insert `=>` where the fix-it points: `var z = if c => 1 else => 2`.

### S075E: match arms mix '=>' and '{ }' forms

Messages:

- `match arms mix '=>' and '{ }' forms`

#### match arms mix '=>' and '{ }' forms

a `match` in statement position is either a statement (every arm is a `{ }` block) or a value (every arm is `=> expr`). an arm of each kind in one `match` is neither.

##### example

```kairo
match s {
    case 1 { f() }
    default => g()     // the other arms are blocks
}
```

##### how to fix

pick one form for every arm: `default { g() }` for a statement match, or `case 1 => f()` for a value match.

### S076E: match arms separated by a comma

Messages:

- `match arms are not separated by ','`

#### match arms are not separated by ','

the arms of a `match` follow each other directly; a value arm ends where its expression does. a `,` after an arm (the Rust spelling) is not part of the grammar.

##### example

```kairo
var k = match s {
    case 1 => a,       // error
    default => b
}
```

##### how to fix

delete the comma.

### S077E: nested 'if' or 'try' expression must be parenthesized

Messages:

- `an 'if' expression here must be parenthesized`
- `a 'try' expression here must be parenthesized`

#### nested 'if' or 'try' expression must be parenthesized

the last arm of an `if` or `try` expression runs to the end of the surrounding expression. where such an expression sits in front of more of the enclosing construct, it is ambiguous to the reader which construct the following `else`, `=>` or `catch` belongs to, so it must be parenthesized. the positions are:

- the `then` arm, or an `else if` arm, of an `if` expression
- the condition of an `if` or `else if`
- a [`where` guard](../expressions/pattern-matching.md#where-guards)
- the operand of a `try` expression, or any catch arm except the last
- a `match` scrutinee

##### example

```kairo
var z = if a => if b => 1 else => 2 else => 3      // error
var n = try try f() catch => 1 catch => 2          // error
```

##### how to fix

parenthesize the inner expression:

```kairo
var z = if a => (if b => 1 else => 2) else => 3
var n = try (try f() catch => 1) catch => 2
```

an inner `try` takes every `catch` that follows it, so in `try try f() ...` the outer `try` is left without arms and the intended split cannot be recovered; no fix-it is offered there. parenthesize the inner `try` together with its own arms.

an `if` or `try` needs no parentheses as the final `else` arm, the final catch arm, a match arm value, a whole initializer, a call argument or a return value.

### S078W: 'if' or 'try' expression as an operator's operand

Messages:

- `this 'if' expression extends to the end of the expression`
- `this 'try' expression extends to the end of the expression`

#### this 'if'/'try' expression extends to the end of the expression

the last arm of an `if` or `try` expression takes everything up to the end of the surrounding expression. as the right operand of a binary operator, or the operand of a prefix operator, that is easy to misread:

```kairo
var z = x + if c => 1 else => 2 + 5     // x + (if c => 1 else => (2 + 5))
```

the parse is well-defined; the warning is only about readability. assignment operators and variable initializers are exempt, since their right side runs to the end of the expression anyway.

##### how to fix

parenthesize the `if` or `try`: `x + (if c => 1 else => 2) + 5`.

### S079W: '=>' between 'else' and 'if' is redundant

Messages:

- `write 'else if'`

#### write 'else if'

`else => if c => a else => b` and `else if c => a else => b` parse to the same thing, an `if` expression whose final arm is another `if`. only `else if` is idiomatic.

##### how to fix

delete the `=>`; the fix-it does this. to keep a nested `if` as the final arm on purpose, parenthesize it: `else => (if c => a else => b)`.

## Calling Conventions

The rules these enforce are in [Calling conventions](../expressions/functions/declarations.md#calling-conventions). A forward declaration or out-of-line definition whose convention differs from the other declaration is R039E (redeclared with a different qualifier), with the convention named in the error and the note.

### SC133E: two calling conventions on one function

```
'@preserve_most' and '@preserve_all' cannot both be on one function; a function has one calling convention
```

```kairo
@preserve_most @preserve_all     // error SC133E
priv fn slow_path(n: usize) { }
```

**Fix:** keep one: `@preserve_all` when callers keep floating-point or vector values live across the call, `@preserve_most` when they keep only integers. The fix-it removes the second.

### SC134E: a calling convention on a function that cannot have one

```
a calling convention cannot be set on {kind}
```

`{kind}` is a constructor, a destructor, an operator, `'main'`, a generator, an `'async'` function, a closure or an `'eval fn'`. Code Kairo does not write calls each of these (object lifetime, the C runtime, coroutine support, closure calls, the constant evaluator), and it always calls with the C convention.

```kairo
priv class Buffer {
    @preserve_most          // error SC134E: a constructor
    fn Buffer(self) { }
}
```

**Fix:** move the slow work into a `priv` free function that carries the convention, and call it from here.

### SC135E: an override disagrees with the convention of the method it overrides

```
'{m}' has {convention}, but the method it overrides has {convention}
```

A call through a base reference uses the base method's convention, whichever override it reaches, so every method of one override set needs the same convention (or none). The rule covers a method that overrides a base virtual without the keyword.

```kairo
priv class Base {
    @preserve_most virtual fn tick(self) { }
}
priv class Derived derives Base {
    override fn tick(self) { }     // error SC135E
}
```

**Fix:** write the same convention on every method of the set, or on none.

### SC136E: a calling convention cannot cross the C/C++ boundary

```
'@preserve_most' cannot cross the C/C++ boundary: GCC cannot call it
```

GCC has no spelling for these conventions. An `ffi "c"` / `ffi "c++"` declaration, or any function that is not `priv`, written or by default (an unmarked function is `priv` when no `module.k` is above its file, and `prot` under one), is in the module's emitted C++ header and its `#include "x.k"` interface, where code GCC compiled could call it.

```kairo
@preserve_most
pub fn grow(n: usize) { }        // error SC136E: not priv

@preserve_most
priv fn grow_slow(n: usize) { }  // fine
```

**Fix:** make the function `priv`, or give the public entry point the default convention and have it call a `priv` function that carries one.

### SC137E: the calling convention is not available on the target

```
'@preserve_most' is not available on {triple}
```

LLVM implements the three conventions on x86-64 and AArch64 only (any operating system). Elsewhere the attribute would be dropped with a warning and the call would use the C convention, so Kairo makes it an error.

**Fix:** remove the attribute, or keep the declaration that carries it in code built only for x86-64 and AArch64.

---

## Assumptions, member types, overrides and `in`

### SC362W: an unchecked assumption outside `unsafe`

`'@assume' is unchecked at this optimization level: a false condition is undefined behavior; wrap it in 'unsafe' to acknowledge`, and the same for `'__builtin_unreachable'` (`reaching it is undefined behavior`). From `-O1` the assert that tests the condition at `-O0` is stripped, so a false condition is undefined behavior. The warning appears at `-O1` and above only, and not inside `unsafe`:

```kairo
fn f(n: i32) -> i32 {
    @assume(n > 0)             // warning at -O1 and above
    unsafe { @assume(n > 1) }  // no warning
    return n
}
```

### R021E: a base's member type written bare in a derived class

`'Inner' is not a member of 'D'; 'B::Inner' is`. A member type of a base is named through a qualified path in a derived class, never by its bare name. The fix-it inserts the qualifier:

```kairo
class B {
    pub class Inner { pub var v: i32 = 0 }
}

class D derives B {
    pub var i: Inner = Inner()                   // error
    pub var j: B::Inner = B::Inner()             // ok
    pub var k: Self::Inner = Self::Inner()       // ok
}
```

### SC150E: an `override` that overrides nothing

`'f' is marked 'override' but overrides nothing: one of its parameters is passed differently from the base method's; an override keeps the base's parameter passing`. A note at the base method says how the two forms differ: a `const x: T` parameter is passed by reference and `x: T` by value. An override repeats the base method's passing:

```kairo
class Base {
    virtual fn f(self, s: string) -> i32 { return 1 }
}

class D derives Base {
    override fn f(self, const s: string) -> i32 { return 7 }   // error: the base takes 's' by value
}
```

### SC066E: `in` without an `op in`

`'in' needs an 'op in' on 'Plain' taking a 'i32'`. `x in y` calls the `op in` of `y`'s type that takes `x`. A type with none is rejected where the expression is written, in a generic class too: `v in self` in a method of `class <T> Bag` with no `op in` is SC066E at the definition, not at an instantiation.

### SC066E: no operator for lane vector operands

A [lane vector](../basics/primitives/lane-vectors.md#operators) takes another operand of its own type. A scalar beside it is not broadcast (`'+' mixes '__builtin_f32x4' and 'f64': a scalar is not broadcast`; the fix-it wraps a number or a bool in `__builtin_simd_splat`), two different lane vector types are not converted (the fix-it adds ` as V`, parenthesising a compound operand), a shift count must be an integer or an integer lane vector of the same count and lane width, and `==` on a nullable lane vector has no `op ==`. The same rules apply to the operands of a `__builtin_simd_` form, also at an instance of a generic.

### SC402E: a reserved lane name

`'__builtin_f32x8' is a compiler builtin and cannot be declared`. Every `__builtin_<lane>x<N>` type spelling and every `__builtin_simd_` name is reserved in every file. The reserved prefix of SC017E is a different rule.

### SC403W: a safe pointer compared with &null

`p == &null` and `p != &null` where `p` is a safe `*T` (or `*const T`), with the `&null` on either side: a safe pointer never holds `&null`, so the test is always false (`==`) or always true (`!=`). A note points at the declaration of the pointer, where the fix-it adds `?` to a local, a parameter, a field or a function's return type.

**Fix:** declare the pointer `*T?` when it may really be absent, and test it with `p?` or `p == &null`; delete the test when it never is. A pointer from C or C++ that has to be tested without a null check is cast first: `unsafe (p as unsafe *T) == &null`. Not reported: a `*T?`, an `unsafe *T`, an operand whose type depends on a generic parameter, and code in the standard and builtin libraries. `-Wno-nonnull-compare` or `-A SC403` turns the warning off. See [Safe pointers](../memory/pointers.md#non-null-guarantee).


### SC404E: a pointer difference over a zero-sized type

`a pointer difference counts pointees, and 'unsafe *Marker' points to a zero-sized type, whose pointees all fit in no bytes: the count is unknowable; keep a count of the elements instead`. `p - q` divides the byte distance by the size of the pointee, and a zero-sized pointee has size 0. A generic function is checked once per instance. `p + n` and `p[i]` stay legal.

```kairo
struct Marker { }

fn count(first: unsafe *Marker, last: unsafe *Marker) -> isize {
    return unsafe (last - first)   // SC404E
}
```

**Fix:** keep the number of elements beside the pointer; a slice does.

### SC405W: an address comparison of two zero-sized objects

`'&a == &b' may or may not be true and is unspecified: 'a' and 'b' are zero-sized, so they may share an address`. Either answer is correct, and it can differ between builds. Two fields of one record and two elements of one array are not reported.

```kairo
struct Marker { }

fn same() -> bool {
    var a: Marker
    var b: Marker
    return &a == &b   // SC405W
}
```

### SC182E: a value that cannot be copied or moved out

<a id="sc182e-an-if-arm-that-cannot-be-moved-or-copied"></a>

A value is transferred by value (into a variable, a by-value parameter, a `return`, a container, the result of an expression), the transfer cannot move it, and its type cannot be copied. The message says which: `cannot copy a value of type 'File': it declares a move constructor and no copy constructor`. A move out of a place reached through a pointer or a reference is [SC373E](#sc373e-a-move-out-through-a-pointer-or-a-reference). A note says why the value cannot be moved. The cases:

- **A `const` value.** A `const` local or parameter is never moved from, so passing one by value copies it.
- **A borrowing binder.** A `for` or `case` binder over an element that cannot be copied borrows it, so passing it by value copies it. Moving a `case` binder out of a `match` over a value the match does not own (a `const` parameter, a pointer's target) is the same error.
- **A copying binder.** `case var v` and a plain binder in a binder list (`for (k, v) in m`, `var (a, *b) = t`) copy their part. The fix-it binds it in place: `case const v`, or `const *v` over a pointer part. Over a loop whose `op in` yields the element read-only (a `const` vector, a set, a type with only `op in (const self)`), the note suggests `const *x`.
- **An `if` arm or a `??` operand.** An arm, or either side of `x ?? y`, that names a field, an element, a `const` parameter or a pointer's target is copied into the result. A local or a by-value parameter there moves.
- **A copy the type does not allow.** A deleted copy constructor (the note points at it); a copy constructor whose requirements fail for this type (`copying it copies each 'T', and 'T' cannot be copied`); the derived `a + b` of a type that cannot be copied, which copies `a` (write `a += b`).
- **Collection literals.** A vector, set or map literal copies its elements out of the literal, so a literal of elements that cannot be copied is SC182E unless it is the whole initializer of a `var` of the collection type. A `const` element is never copied implicitly: write `x.copy()`.
- **Generic instances.** A transfer out of a `const` place or a pack element copies, and an instance whose type cannot be copied is SC182E at the instantiation, with a note at the copy.
- **A C++ body's copy.** A value passed to a C++ `const T&` whose template body copies it (`v.push_back(s)` with a `const` string) is SC182E at the argument when the program is built, with a note at the C++ function. Type checking alone does not report it.

Fix it by borrowing the value (`const`, `*x`, `&x`), by copying it explicitly (`x.copy()`, where the type has a `copy` method), or by moving from a local that owns it.

---

## Names and Initialization

### R078N: did you mean

A name, type, member, selective-import name or import path that is not found is followed by a note naming the declaration it most likely means.

```kairo
fn f() -> i32 {
    var count = 1
    return coutn        // error R020E, note R078N: did you mean 'count'?
}
```

A candidate is offered when it differs only in case or underscores, or is at most a third of the name's length in edits away (a swap of two neighbouring letters is one edit). Among candidates, a function whose parameters fit the call's argument count comes first, then the fewest edits, then the nearest scope. One clear winner carries a fix-it that replaces the name, and a note at its declaration. A tie lists up to three names and offers no fix-it. A near miss the file cannot see is named with the reason instead (a `priv` field, a file-private function); the private names of a library are never suggested. A declaration in a file of the program that this file reaches only through another file's import gets a fix-it that adds the `import`.

### SC396E: use of an unavailable declaration

The function, `eval` constant, enum variant or field is marked [`@unavailable("reason")`](../compile-time/attributes/builtin.md#unavailable). Every use is this error: a call, a function value of it, a reference to the constant, the variant in an expression or a pattern, a read or write of the field. The message carries the reason, and a note points at the attribute. A use inside another `@unavailable` declaration is not reported.

```kairo
@unavailable("this target has no dup")
fn dup(fd: i32) -> i32

fn main() -> i32 { return dup(1) }   // error SC396E: 'dup' is unavailable: this target has no dup
```

**Fix:** use what the reason names, or define the declaration for the target where it is needed.

### SC395E: init priority out of range

`@init_priority(N)` with an `N` outside the program's range, 401 to 65534. Values from 102 to 399 are the libraries'.

```kairo
fn load() -> i32 { return 1 }

@init_priority(300) var a = load()    // error SC395E
@init_priority(500) var b = load()    // fine
```

**Fix:** use an `N` in range, or declare the globals in one file in the order they must run. See [`@init_priority`](../compile-time/attributes/builtin.md#init_priority).

### SC400E: `@always_inline` and `@no_inline` on one function

A function carries one of them, on one declaration or across its declarations. The fix-it removes the second.

### SC401E: an `@always_inline` function with a call that cannot be inlined

Every call of the function is inlined, so every call must be one that can be. The message names the reason: no body (an `ffi` declaration, an interface requirement), `virtual` or `override`, a generator or `async` function, a body that other files cannot see (the function needs `inline`), a call path that returns to the function, or a use as a value.

```kairo
@always_inline
fn fact(n: u64) -> u64 {
    return if (n < 2) => (1) else => n * fact(n - 1)   // error SC401E: calls itself
}
```

**Fix:** remove the attribute, or the cause: write the body, add `inline`, end the recursion, or call the function from a closure where a value is needed. See [`@always_inline`](../compile-time/attributes/builtin.md#always_inline).

### SC392E, SC392W: no crash handler on a target with no operating system

A program on a target with no operating system and no os layer must define a `@crash_handler` (SC392E; the fix-it adds a stub). UEFI and x86 with no operating system have a default, `--freestanding` included, and an x86 program whose `main` can crash, raise a signal or run out of memory without a handler of its own gets SC392W: the default runs. A UEFI application enters at `efi_main`, which the check does not read. `--no-oslib` removes the default.

**Fix:** define the handler, or silence the warning with `@no_warn(SC392W)` on the entry function. See [Allocation handlers](../compile-time/attributes/builtin.md#program-handlers).

---

## Driver and Command Line

### I958F: no clang backend available

`cannot compile the runtime: no clang backend` / `cannot compile C/C++ sources: no clang backend`. The driver needs the bundled clang backend to compile the runtime or C and C++ sources, and none is available. The backend ships in the toolchain tree beside the `kairo` binary, and a binary copied out of that tree has nothing to load it from.

**Fix:** run `kairo` from the installed toolchain tree, or reinstall it. A relocated tree keeps its `bin` and `lib` directories together.

### I959F: `-o` names one output but the build produces several

`-o {file} names one output, but this build emits {n}` / `-o {file} names one output, but this build preprocesses {n} inputs`. `-o` names a single file, and the build writes more than one: several inputs preprocessed, several `--emit` kinds, or several inputs compiled with `-c`.

**Fix:** drop `-o`, build one input at a time, or use `--cache-dir <dir>`.

### I960F: `-o` names a directory

`-o {path} is a directory; -o names the output file, and object files go to --cache-dir <dir>`. The path is a directory or ends in `/`.

**Fix:** give a file path such as `-o build/main`.

### I961F: `--emit` names no output to write

The selected `--emit` mode produces no file.

**Fix:** pick a mode that emits output, or drop `--emit`.

### U027E: `--init` could not create the project

The argument is bad, the target path already exists, a template could not be read, or a file could not be written. The message names which.

**Fix:** correct what the message names and run the command again.

### U028E: a required command-line argument is missing

No input files were given, or a flag the command requires was not passed.

**Fix:** give the missing input file or flag.

### U029E: no command-line arguments were provided to the parser

The command-line parser was called with an empty argument vector.

### U030E: `--incr-verify` found an unsound dependency record

`incremental verification found an unsound dependency record`. `--incr-verify` found recorded dependency rows that leave out a module a full run changes, or a recorded hit whose result differs from the full run.

**Fix:** clear the incremental cache and run again.

### U003E: a flag given an invalid value

A well-formed flag with a value it cannot take: a bad boolean, enum, integer or float, a value on a flag that takes none, an unknown `--emit` or `--emit-scope` value, an `--emit` value that is not implemented, a `--disable-kairo-pass` naming a pass that does not exist, or a `--progress` value outside `auto`, `always`, `never`, `lines`.

### U023F: an output file could not be written

Every output file written on request (statistics, time trace, import use, interface and dependency dumps, `--emit-ast-bin`) reports a failed write as U023. The fatal form is a failed `--emit-ast-bin` write.


### U033E: --cpu-dispatch=runtime cannot be combined with --kernel-mode

Runtime dispatch selects vector variants of a kernel when the program starts. A kernel-mode build emits no vector code and saves no vector state, so no variant above the baseline can run. The build is refused instead of silently made static.

A note says why no variant can run in kernel mode and names the alternatives.

**Fix:** Drop `--cpu-dispatch=runtime`, or use `--cpu-dispatch=static`.

### U034W: --heaplib=kairo has no effect with a sanitizer

A sanitizer runtime defines `malloc`, `free` and `operator new` itself, so the program's heap leaves them to it whatever `--heaplib` says. Kairo's own allocations stay on mimalloc.

**Fix:** Drop `--heaplib=kairo`, or drop the sanitizer.

### U035W: --lto has no effect for this target

Link-time optimization is built only for ELF targets with an operating system and its C library. On any other target an explicit `--lto` builds as if it were not given.

**Fix:** Drop `--lto`, or build for a target that supports it.

### U036E: cannot read the current directory

The process's working directory was removed or is not accessible, so relative paths have no base. The message names the directory when the shell still knows it.

**Fix:** Change to an existing directory, or pass `--working-dir`.

### U037W: --incremental-sema ignored because of --no-cache

`--incremental-sema` asks for dependency records to be kept between runs. `--no-cache` bypasses every persistent cache, so the records are dropped and the run is a full check.

**Fix:** Drop one of the two flags.

### U038E: --incr-replay script or step failed

`--incr-replay` replays a script of edits and checks. It stopped because an edit stands before the first `step`, a step failed to apply or to check, or the aside run failed. The message names the step and the reason.

**Fix:** Correct the script the message names and run it again.

---

## C and C++ Imports

### R090E: unsafe 'ffi' export beside a safe function of the same name

An 'ffi' export has an unmangled name that a C or C++ caller spells without any Kairo qualification. When an unsafe export and a safe function share a name, a caller cannot tell which of the two a spelling means, because the safe/unsafe split exists only in Kairo. The unsafe export is rejected.

A note points at the safe function of the same name.

**Fix:** Rename the unsafe export, or drop the safe function of the same name.

### R091E: a plain function has the signature of a C++ function a header declares

A function declared in Kairo with the name and signature of a C++ function that an imported header declares in a namespace or class is a second declaration of that function, and a plain function cannot redeclare it. The declaration is rejected.

A note points at the C++ declaration.

**Fix:** Define the function with its qualified name, as in `fn ns::name(...)`, so the definition belongs to the C++ declaration, or give the Kairo function another name.

### R092E: a C++ import would bind the name 'std'

The name `std` is Kairo's standard library. Importing the C++ namespace `std` (or writing `as std` on any C++ import) would bind that name to something else, so it is rejected.

```kairo
ffi "c++" import "vector"

import cxx::std              // error R092E
import cxx::std as cstd      // ok
```

**Fix:** Import the C++ name under another name with `as`.

### R093E: a C++ namespace imported with '*'

A C++ namespace is open: any header can add names to it, and a glob over it would take each name once per header that opens it. A wildcard import of a C++ namespace is rejected.

```kairo
ffi "c++" import "vector"

import cxx::std::*           // error R093E
import cxx::std::{vector}    // ok
```

**Fix:** Name each item: `import cxx::std::{a, b}`.

### R094E: a name defined twice by imported headers

Two imported C or C++ headers define the same record or name. Every header a program imports is compiled into one translation unit, where two definitions are a redefinition even when their members agree. When the members differ the error is R073E instead.

**Fix:** Import only one of the headers, put one of the definitions in a namespace, or give one of them a different name.

### R095E: a C macro is not visible to the file

`NAME!` reads the C macro `NAME` as the headers the file imports see it. The macro is not visible when the last of those headers to mention it undefines it, or when only a header the file does not import (or the compiler's predefined macros) defines it. The use is rejected.

A note points at the definition or undefinition the file's headers do or do not reach.

**Fix:** Import the header that defines the macro, or define the constant in Kairo.

### R096E: a C macro cannot be used as an integer constant

`NAME!` reads a C macro as an integer constant. A function-like macro, a macro whose body is empty, a string, floating or boolean value, an expression that overflows its C type or divides by zero, and a macro that expands one of those has no integer value, and the use is rejected. The message says which.

A note points at the macro's definition.

**Fix:** Use a macro whose body is an integer constant expression, or write the value in Kairo.

### R097W: a C macro is redefined by a header the file does not import

The macro's definition in the headers the file imports is the newest the file sees, but a header the file does not import redefines or undefines it later. A program that included that header would see another value. The use takes the definition the imported headers give.

A note points at the redefinition and at the definition used.

**Fix:** Import the header that redefines the macro if its value is the one meant, or use the constant under another name.

### R120E: a toolchain library has no directory in this build

The file imports a toolchain library (such as `os` or `sys`), but the build found no directory for it, so the import cannot resolve. The message names the library, the directory it looked for and the flag that supplies one.

```kairo
import os::env      // error R120E when no 'os' directory was found
```

**Fix:** Pass the flag the message names (for example `--os-dir=<dir>`), or install the toolchain with its library directory.

---

## Lane Forms and Target Features

### SC420E: a lane of a vector has no address

A lane vector keeps its lanes in a vector register, so `&v[i]` has no address to take. Only the vector as a whole has one.

```kairo
var v: __builtin_f32x4
var p = &v[0]            // error: a lane of '__builtin_f32x4' has no address
```

**Fix:** Take `&v`, or copy the lane into a variable and take its address.

### SC421E: lane count and element count differ

A list literal that builds a lane vector, and the index list of `__builtin_simd_shuffle`, have exactly one element per lane. A list with more or fewer elements is refused.

```kairo
var v: __builtin_f32x4 = [1.0, 2.0, 3.0]    // error: 4 lanes; the literal has 3 elements
```

**Fix:** Write one element for each lane.

### SC422E: a lane form does not take this type

Every `__builtin_simd_` form takes a lane vector or mask type, and some take only a mask, only float lanes, only integer lanes or only signed lanes. A type outside that set, or a mask where the form is not defined for one, is refused. The type forms `__builtin_simd_lane<T>` and `__builtin_simd_mask<T>` take a lane vector or mask type in the same way.

```kairo
var i: __builtin_i32x4
var r = __builtin_simd_sqrt(i)    // error: sqrt takes float lanes
```

**Fix:** Pass a type of the kind the form takes, or convert the operand first with `as`. A generic body can require `__builtin_simd_is_vector<V>()`.

### SC423E: a lane type has no constructor

A lane vector or mask is built from a list literal or with `__builtin_simd_splat`; the name of the type is not a constructor you can call.

```kairo
var v = __builtin_f32x4(1.0)     // error: '__builtin_f32x4' has no constructor
```

**Fix:** Write a list literal, or `__builtin_simd_splat<__builtin_f32x4>(x)`.

### SC424E: a lane form takes another number of arguments

Each `__builtin_simd_` form takes a fixed number of arguments and at most one type argument. A call with another number is refused.

```kairo
var r = __builtin_simd_fma(a, b)    // error: takes 3 arguments; found 2
```

**Fix:** Pass the arguments the form takes, and at most one type argument.

### SC425E: a lane form is spelled the wrong way

A lane form that takes a type argument is written with it (`__builtin_simd_min<V>(a, b)`), and the argument is a type, not a value. `__builtin_simd_lane` and `__builtin_simd_mask` are written with exactly one type argument: `__builtin_simd_lane<V>`.

```kairo
var r = __builtin_simd_splat<4>(x)    // error: '4' is a value, the form takes a type
```

**Fix:** Write the form as the note shows: add the type argument, or replace the value with a type.

### SC426E: a lane form or lane type used as a value

`__builtin_simd_lane<V>` and `__builtin_simd_mask<V>` name a type. They have no value, so reading one where a value is expected is refused. A builtin lane form such as `__builtin_simd_any` is only called, so it is refused as a value too.

```kairo
var x = __builtin_simd_lane<__builtin_f32x4>     // error: names a type
```

**Fix:** Use a type where a type goes, for example in a declaration, and call a form with its arguments.

### SC427E: an operand of a lane form has the wrong type

The operands of `select`, `lookup` and `shuffle` have fixed relations: the mask of `select` is the mask of the vectors, the index of `lookup` is an integer vector of the same lane count and width, and the result of `shuffle` has the lane type of its operands or is a mask of the same width. An operand that breaks the relation is refused.

```kairo
var r = __builtin_simd_select(m, a, b)    // error: 'm' is not the mask of 'a'
```

**Fix:** Pass operands of matching types, or convert them with `as`.

### SC428E: shuffle indices are not a list literal

`__builtin_simd_shuffle` reads its indices at compile time, so they are written as a list literal.

```kairo
var r = __builtin_simd_shuffle<R>(a, b, idx)    // error: write a list literal
```

**Fix:** Write the indices in place: `[0, 4, 1, 5]`. `__builtin_simd_lookup` takes run-time indices.

### SC429E: shuffle index is out of range

The operands of a shuffle have n lanes each, so an index is 0 to 2n - 1: the first n select from the first operand and the rest from the second.

```kairo
var r = __builtin_simd_shuffle<R>(a, b, [0, 8, 1, 2])    // error: index 8, operands have 4 lanes
```

**Fix:** Use an index inside the range.

### SC430E: shuffle index is not a constant integer

A shuffle index is an integer constant the compiler computes itself. A float, a run-time value and a call to an `eval fn` are refused.

```kairo
var r = __builtin_simd_shuffle<R>(a, b, [0, n, 1, 2])    // error: 'n' is a run-time value
```

**Fix:** Write an integer constant, or use `__builtin_simd_lookup`, which takes run-time indices.

### SC439E: __builtin_bitcast of a mask

A mask is not a bit pattern: its lane representation depends on the target. `__builtin_bitcast` therefore refuses a mask on either side.

```kairo
var r = __builtin_bitcast<__builtin_i32x4>(m)    // error
```

**Fix:** Convert the mask with `as`: `m as __builtin_i32x4`.

### SC440E: __builtin_bitcast operands cannot be reinterpreted

`__builtin_bitcast` reinterprets the bits of a value as another type, so both types must be trivially copyable and have the same size.

```kairo
var r = __builtin_bitcast<u32>(x_u64)    // error: 8 bytes and 4 bytes
```

**Fix:** Use types of one size, or convert with `as`.

### SC463E: a lane-query name used as a type but not as a lane or mask form

Only `__builtin_simd_lane<T>` and `__builtin_simd_mask<T>` name types. Every other `__builtin_simd_` form is a value operation and cannot be written where a type is expected.

**Fix:** Call the form as a value, or name one of the two type forms.

### SC485E: a lane vector or mask has no constant pattern

`==` on lane vectors gives a mask, not a `bool`, so a lane vector or mask cannot be matched against a constant pattern.

**Fix:** Compare with `==` and reduce the mask with `__builtin_simd_all` or `__builtin_simd_any`.

### S115E: a file has one '@set_file_target'

`@set_file_target` sets the target features of the whole file, so a file can carry only one. The note points at the first.

```kairo
@set_file_target("avx2")
@set_file_target("fma")      // error S115E
```

**Fix:** Merge the features into one string: `@set_file_target("avx2,fma")`.

### S116E: '@set_file_target' is not the first item of a file

The file's target features decide what `defined!` and the file's conditional imports see, so the attribute must come before any declaration, import or statement. Only comments and blank lines may stand before it.

```kairo
import std::io
@set_file_target("avx2")     // error S116E
```

**Fix:** Move the attribute to the top of the file, above everything but comments.

### SC431E: declaration not allowed in a file with a file target

`@set_file_target` builds every function of a file with a CPU level of its own. A declaration that is entered with no call that could check the CPU, or that runs before main (a global with a run-time initializer or a destructor, a static with either, `main`, an async function, a generator, a virtual method or override, a method that implements an interface requirement, a crash, OOM or signal handler), cannot be declared in such a file.

```kairo
@set_file_target("avx2")
var g = compute()        // error: a global with a run-time initializer
```

**Fix:** Move the declaration to a file without `@set_file_target`.

### SC432E: target feature missing from the wasm32 build level

A WebAssembly module that contains an instruction its engine lacks does not load, whether the function is called or not. `@target` and `@set_file_target` therefore take only features the build's level already has on wasm32.

```kairo
// built with --target=wasm32-wasi
@target("simd128")
fn f() { }               // error on the baseline level: needs 'simd128'
```

**Fix:** Build with a level that includes the feature (`-mcpu=`), or drop the attribute.

### SC433E: call needs target features its caller lacks

A function built with extra target features runs only on a CPU that has them. Calling it from code without them could run the instruction on a CPU without it. A call inside `unsafe` is accepted, except a call to a function that is always inlined, or an implicit one (a constructor, destructor, copy or operator), which cannot be marked `unsafe`.

```kairo
// built with --mcpu baseline
@target("avx2")
fn k() { }
fn f() { k() }           // error: 'f' is not built with 'avx2'
```

**Fix:** Check the CPU, then call it inside `unsafe`; or add `@target("...")` to the caller.

### SC434E: function value drops target features

A function value carries no target features, so taking a function built with extra features as a value would let code without them call it.

```kairo
// built with --mcpu baseline
@target("avx2")
fn k() { }
fn f() { var p = k }     // error: drops 'avx2'
```

**Fix:** Take it inside `unsafe` after checking the CPU.

### SC435E: function value passes a vector at the file level

Code that calls through a function value passes lane vectors at the level the compile line names, which a `@set_file_target` line does not raise. A function built with a higher level, or a function type that takes a vector that level cannot pass, cannot become a function value.

```kairo
// built with --mcpu baseline
@target("avx")
fn k(v: __builtin_f32x8) -> f32 { return 0.0 }
var p: fn (__builtin_f32x8) -> f32 = k    // error
```

**Fix:** Take the vector by pointer.

### SC436E: lane vector passed by value across CPU levels

A lane vector is passed in registers whose width depends on the CPU level. A call between two sides built at different levels, a function visible outside its file, or an imported function, that passes a vector by value would disagree with its caller on where the bytes are.

```kairo
// built with --mcpu baseline
@target("avx")
fn wide(v: __builtin_f32x8) { }
fn f(v: __builtin_f32x8) { unsafe wide(v) }    // error: passed between 'wide' and 'f'
```

**Fix:** Pass the vector by pointer, mark the function `inline` or `priv`, or build both sides at one level.

### SC437E: no vector registers to pass a lane vector

A lane vector cannot be passed by value when the target has no vector registers enabled (`--kernel-mode`), or when the target passes no vector by value.

```kairo
fn f(v: __builtin_f32x4) { }    // error with --kernel-mode
```

**Fix:** Pass the vector by pointer.

### SC438E: alignment of a lane vector depends on the CPU level

On some targets a lane vector is aligned by the features its file is built with. A type that holds one, or a declaration that mentions it, shared by two files built at different levels would have two layouts.

```kairo
// on x86_64-apple-macosx; lib.k built with 'avx', main.k without
// lib.k
pub struct S { var v: __builtin_f32x8 }

// main.k
import self::lib
fn f(s: *lib::S) { }               // error in main.k
```

**Fix:** Share a pointer and a length instead of the vector, or build both files at one level.

### SC462E: redeclared with different target features

Two declarations of one function carry different `@target` attributes. One function has one set of target features, so the redeclaration is rejected.

**Fix:** Give both declarations the same `@target`, or none.

### SC471E: address of a header function that exists only at the file's '@set_file_target' level

A file with `@set_file_target` reads its imported headers at its own level, so a header can declare a function there that the compile line's level does not have, behind a feature macro:

```c
// fast.h
#ifdef __AVX2__
void sum_avx2(const float *p, unsigned long n);
#endif
```

Calling such a function from the file works. Its address cannot be the same function anywhere else in the program, since no other level of the program declares it, so the file may not take it as a function value.

```kairo
@set_file_target("avx2")

ffi "c" import "fast.h"

pub fn pick() {
    var p = sum_avx2                  // error: only this level declares 'sum_avx2'
}
```

A note points at the header that declares the function only under a feature macro.

**Fix:** Call the function directly, or wrap the call in a function of the file and take that function's value. A header can also declare the function at every level and leave only its body behind the macro.

### SC472E: a header imported into a '@set_file_target' file runs code at load time

The code of a file with `@set_file_target` is built with the line's CPU features, and nothing may run it before the program has checked that the CPU has them. A header function with a constructor or destructor attribute, or a header variable that is not `inline` and whose initialiser or destructor runs code, is compiled into every file that sees the header and runs when the program loads, before any check could run:

```c
// init.h
static void setup(void) __attribute__((constructor));
static void setup(void) { /* ... */ }
```

```kairo
@set_file_target("avx2")

ffi "c" import "init.h"           // error: 'init.h' runs 'setup' at load time

pub fn f() { }
```

**Fix:** Import the header from a file without `@set_file_target`, and call the line file's functions from there. A header variable that must run code to start can be declared `inline`: its initialiser then runs once, at the compile line's level.

### SC473E: a shared body names a header function that exists only at the file's '@set_file_target' level

A file with `@set_file_target` reads its imported headers at its own level, so a header can declare a function there that the compile line's level does not have, behind a feature macro:

```c
// fast.h
#ifdef __AVX2__
float twice_avx2(float x);
#endif
```

The file's own functions may call it. An `inline` function that calls it is built once, in the file's own object at the line's level, and every importer calls that one copy. Two kinds of body cannot be handled that way, since each file that uses them builds them again at its own level, where the header function does not exist:

- a generic function, or a method of a generic type: each instance is built by the file
  that uses it;
- an `inline` function that takes or returns a lane vector by value in a form the compile
  line's level passes differently (a 256-bit vector when the line adds `avx`): a caller
  at the compile line's level cannot call the line's copy.

```kairo
@set_file_target("avx2")

ffi "c" import "fast.h"

pub fn <T> scale(x: T) -> f32 {
    return twice_avx2(2.0)         // error: generic, and only this level declares 'twice_avx2'
}
```

A note points at the header declaration only the line's level has, at the body that every user builds, and at the file's '@set_file_target' line.

**Fix:** Move the call into a function of the file that is neither generic nor `inline`, and call that function from the generic or `inline` body. Pass a lane vector by pointer instead of by value. A header can also declare the function at every level and leave only its body behind the macro.

---

## Unsafe Calls and Operators

### SC467E: an unsafe function called without the unsafe prefix

A call that can only select unsafe functions must be written `unsafe f(...)`. An unsafe function does not run in a call that does not say so, even inside an `unsafe` scope.

A note points at the unsafe candidates.

**Fix:** Prefix the call with `unsafe`.

### SC468E: operator syntax cannot call an unsafe operator

An operator declared `unsafe` is not selected by operator syntax, not even in an `unsafe` scope, when no safe operator of the same form exists.

A note points at the unsafe operator.

**Fix:** Call it by name with the prefix: `unsafe x.op+(y)`.

### SC469W: a call with a safe and an unsafe overload selects the safe one

Inside an `unsafe` scope a call to a name with a safe and an unsafe overload, written without the `unsafe` prefix, selects the safe one. That is often not the one meant there.

A note points at the unsafe overload.

**Fix:** Prefix the call with `unsafe` to select the unsafe overload. A call that means the safe one can move out of the unsafe scope.

### SC487W: an unsafe operator is not called by operator syntax

Operator syntax never calls an unsafe operator, not even in an unsafe block or as `unsafe (a + b)`. The declaration looks usable as an operator but only the explicit `unsafe a.op+(b)` form calls it. A subscript is not reported: `unsafe v[i]` calls it.

A note points at the safe operator of the same name that operator syntax calls.

**Fix:** Call it as `unsafe a.op+(b)`, or as `a.op+(b)` inside an unsafe block, or declare the operator safe.

---

## Declarations, Initializers and Lifetimes

### SC460E: 'offsetof' on a type parameter

`offsetof` reads the layout of a type, and a type parameter has none until it is instantiated. A path that starts at a type parameter is rejected.

**Fix:** Take the offset in a context where the type is concrete, or bound the generic so its layout does not matter to the caller.

### SC461E: 'offsetof' path passes through a nullable, pointer or payload

Each step of an `offsetof` path must stay inside one object. A step through a pointer (in the type form), a nullable, or the payload of an enum is not at a fixed place in the object, so no offset exists.

**Fix:** Take the offset of the pointer or nullable field itself, or start a new `offsetof` at the pointee.

### SC441E: offset of a zero-sized field in a record the compiler cannot lay out

`offsetof S.f` is a constant the compiler computes from the record's layout. A zero-sized field's offset is where the layout rule puts it, which is also where its address is (`&s.f` is the address of `s` plus `offsetof S.f`). The compiler cannot compute that offset for a class with a base or a virtual method, or for a record with a field whose type's layout it does not know (a C or C++ record it imported).

```kairo
ffi "c" import "time.h"
struct Marker { }
struct Stamp { var t: tm; var m: Marker }
var k = offsetof Stamp.m      // error: the layout of 'tm' is not known here
```

A note points at the zero-sized field whose offset was asked for.

**Fix:** Take the offset through an object: `offsetof s.m` is the field's address, and subtracting the object's address gives the offset at run time.

### SC442E: field after a parameter-typed field zero-sized and over-aligned in this instance

A zero-sized field's offset is the offset so far rounded up to its alignment, and the next field follows from there. The backend does not move a field for a zero-sized one before it, so the compiler gives that field the alignment that puts it in place. A generic record has one definition for every instance, so this works only where the fields before it are zero-sized in every instance (`[T; 0]`, a zero-sized record). A field typed by a parameter may be zero-sized and aligned above 1 in one instance and hold bytes in another, where no one alignment for the next field is right in both: the instance where it is zero-sized and moves the next field is refused, where it is used.

```kairo
struct Al0 { var z: [u64; 0] }                 // zero-sized, aligned to 8
struct <T> M { var x: u8; var m: T; var y: u8 }
var a = M<Al0> { x: 1, y: 2 }                  // error at 'M<Al0>': 'y' is at offset 8
var b = M<u64> { x: 1, y: 2 }                  // fine
```

A note points at the zero-sized field before the misplaced field, and says its alignment.

**Fix:** Put the parameter-typed field last, or give the field after it that alignment (`@align(8)` above).

### SC443E: '@overlap' on a field that is not zero-sized

`@overlap` marks a zero-sized field that shares storage with the next field. The layout already gives every zero-sized field no byte of its own, so on such a field the attribute states what the layout does and changes nothing. It never moves a field that takes bytes: on a field with a size, or one that is zero-sized only in some instances of a generic record, it is an error.

```kairo
struct Marker { }
struct R {
    @overlap var m: Marker    // ok: 'm' is zero-sized
    @overlap var x: u32       // error: 'x' has size 4
}
```

A note points at the field the attribute is on.

**Fix:** Remove `@overlap` from the field.

### SC466E: a partial specialization never names one of its generic parameters

Every generic parameter of a partial specialization must appear in its pattern, directly or inside another argument, so an argument list can bind it. A parameter the pattern never names is never deduced and the specialization would never be selected.

A note points at the pattern that binds nothing to the parameter.

**Fix:** Name the parameter in the pattern, or remove it.

### SC480E: an initializer field cannot run in the order written

Initializer fields run in the order they are written. A field whose type cannot be moved is built in place in its slot, and so is a field whose type is known only per instance of a generic body, so it cannot be hoisted ahead of the fields declared before it. When such a field is written ahead of a field declared earlier, the written order cannot be kept: this field and the ones after it run in declaration order instead, and an expression with a side effect would run out of the order it was written in. This is an error rather than a silent reorder.

A note points at the field written before it that is declared after it, or at a specialization that declares the fields in another order.

**Fix:** Write the fields in declaration order, or initialize a local with the value first: a local is built in the order written.

### SC481E: a union field is not trivially copyable

A union stores one field at a time and does not track which one is live, so it cannot run the copy or the destructor of a field. Every field of a union has a type whose copy and destruction run no code. A field of an enum with payloads has the same problem for the same reason.

```kairo
union Bad { var text: string; var n: i32 }    // error: 'string' is not trivially copyable
```

**Fix:** Store a pointer to the value, a plain data type, or a tagged enum with payloads, which tracks the live variant.

### SC482W: a panic payload is wider than a register return

The error type of a panic set is returned beside a tag word. A payload of 8 bytes or less fits the registers of a return; a wider one makes every function whose panic set holds it return through memory, which costs on every call.

**Fix:** Keep the bulky part of the error type behind a pointer so the type is 8 bytes or less.

### SC483E: offsetof of a non-public field at namespace scope

At namespace scope a use of `offsetof` is folded before the record's layout is known, and the layout of a record is only decided in code that can see the field. A field that is not public cannot be named from there.

**Fix:** Take the offset inside a function, or make the field `pub`.

### SC484E: a generator or slice borrows storage that dies first

A generator, a slice, a closure or a pointer that captures, views or points into a local, a parameter or a temporary holds an address that stops being valid when that object is destroyed: at the end of its statement for a temporary, at the end of its block for a local, when the function returns for a parameter. Returning it, storing it to something that lives longer, or keeping it past that point is an error.

**Fix:** Bind a temporary to a `var` first, move or copy the borrowed value into the generator, or keep the value alive for as long as the generator is used. A generator copies in only its plain parameters: `self` and an `@inout`, `@move` or `const` record argument stay the caller's.

### SC486E: a value that cannot be destroyed is held by value

A variable, field, parameter, return value or temporary of a type whose destructor is deleted or not accessible is an error: its scope end has no way to destroy it. The same holds for a constructor of a type with a part that cannot be destroyed, because the constructor must destroy every part it has built when it fails. The message names the reason the type cannot be destroyed.

**Fix:** Hold the value through a pointer, or give the type a destructor that can be called.

### SC488W: a bodiless declaration differs from its definition only in nullability or const

A function declared without a body and defined nowhere in the file, whose definition differs from it only in pointer nullability or `const`, is another overload. A call that selects the declaration has nothing to link to.

A note points at the definition whose parameters the declaration should take.

**Fix:** Declare it with exactly the parameter types of the definition.

### SC489E: a field is given twice in an initializer

An initializer gives each field of the record once. A variant's payload field given twice is SC131.

```kairo
struct S { var t: i32 }
var s = S { t: 1, t: 2 }       // error: field 't' of 'S' is given twice
```

A note points at the first place the field was given.

**Fix:** Remove one of the two.

### SC490W: a float literal rounds to zero

A literal whose magnitude is below the smallest value of its type rounds to 0.0, so the program does not hold the number it spells.

**Fix:** Write the number in a wider type, or write 0.0 if zero was meant.

### SC491E: a conversion of a temporary would outlive it

A conversion that takes a pointer or view into its operand, applied to a temporary, gives a value that refers to storage destroyed at the end of the statement.

**Fix:** Bind the temporary to a `var` first and convert that; the pointer or view stays valid while the `var` lives.

### SC493E: a function is used where a value is expected

A name that is a function, or a variable that holds one, is written where its result is wanted, without the call.

```kairo
fn ready() -> bool { return true }
if ready { }          // error: 'ready' is a function; did you mean to call it?
```

**Fix:** Add the parentheses and arguments of the call.

### SC495W: an attribute has no effect on a record with ffi linkage

A record declared with ffi linkage stores its fields in declaration order, so an attribute that reorders them does nothing.

**Fix:** Remove the attribute.

### SC496E: a function is used but no file defines it

A use needs the body of the function at compile time: an `eval` function is evaluated from its body, and an instance of a generic function or a member template is made from its body. No file in the build defines it, and no specialization covers the use.

**Fix:** Define the function in a file the program imports.

### S117E: 'assert static' is not a statement

A compile-time assertion is spelled `eval assert`. `assert static` is not a spelling of it. The compiler parses the line as `eval assert` so later errors do not cascade.

```kairo
assert static sizeof u32 == 4     // error S117E
eval assert sizeof u32 == 4       // fine
```

**Fix:** Apply the fix-it, or write `eval assert`.

---

## See also

- [Panic](panic.md)
- [Collections](../basics/collections.md)
- [Function Overloading](../expressions/functions/overloading.md)
- [Default Parameters](../expressions/functions/parameters.md#default-parameters)
- [Class Lifecycle](../types/classes/lifecycle.md)
- [Plain Enums](../types/enums/plain.md)
- [Generators](../expressions/functions/generators.md)
- [Pattern Matching](../expressions/pattern-matching.md)
