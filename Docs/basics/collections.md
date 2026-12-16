# Collections

Collections are built-in generic types with literal syntax. There are three sequence types, which differ in who owns the elements:

| Type | Name | Owns its elements | Storage |
|---|---|---|---|
| `[T; N]` | Array | yes | `N` elements inline, where the array is |
| `[T;]` | Slice | no | pointer + length over storage owned by something else |
| `[T]` | Vector | yes | a heap copy of its elements |

Maps and sets are heap-allocated. Vectors, maps and sets are move-only, as is `string`: `var b = a` moves `a`, and `a.copy()` is the explicit duplicate.

## Arrays `[T; N]`

A contiguous block of `N` elements stored inline (in the local, the enclosing struct, or the enclosing array). `N` is a compile-time constant; a length that is a value computed when the program runs makes a [runtime-sized array](#runtime-sized-arrays).

```kairo
var rgb: [u8; 3] = [255, 128, 0]
rgb[0] = 10
// rgb.push(42)  // compile error: fixed size
```

An array is **not a value type**. It cannot be copied, assigned, passed by value, or returned. It can be a local, a field, or an element of another array; it can be viewed by a slice, pointed to, and passed as a `const` or [`@inout` parameter](../expressions/functions/parameter-modes.md). Each of the following is a compile error, and each diagnostic names the fix: The same error (SC045E) is reported at a call that passes an array to a generic parameter taken by value (`fn <T> f(a: T)`). A constant index outside `0..N-1` is a compile error (SC291E). A generic function that copies its `T` cannot be called with a fixed array (SC083E at the call). A vector, set or map literal of copyable elements copies them; a vector literal of move-only elements moves them in.

A fixed array is a valid type argument and a valid pointee: `[[i32; 4]]`, `{string: [u8; 16]}`, `Box<[i32; 2]>` and `*[i32; 2]` all work, and the array stays inline in its owner. The array itself is still not a value type, so a function that takes or returns one by value is still an error (SC044E at a return).

```kairo
var a = [1, 2, 3]              // [i32; 3]

var b = a                      // compile error SC083E: an array is not copyable
b = a                          // compile error SC071E: an array is not assignable
fn f(xs: [i32; 3]) { }         // compile error: takes an array by value
fn g() -> [i32; 3] { }         // compile error SC044E: returns an array
```

- To copy, copy the elements, or view the source through a slice or a pointer.
- To assign, assign the elements, or go through a slice.
- To capture an array in a closure, capture it by pointer (`fn ()|*|`): a closure that captures an array of non-copyable elements by copy is SC083E.
- To take an array, write `const xs: [i32; 3]` or `@inout xs: [i32; 3]` (both pass by reference), or take a slice `[i32;]`.
- To produce one, return a `[T]`, or fill an `@inout` parameter.

```kairo
fn sum(const xs: [i32; 3]) -> i32 { return xs[0] + xs[1] + xs[2] }
fn zero(@inout xs: [i32; 3]) { xs[0] = 0; xs[1] = 0; xs[2] = 0 }

var a = [1, 2, 3]
sum(a)       // 6
zero(&a)     // a is now [0, 0, 0]
```

`[x; n]` is a repeat literal: it builds `n` elements, each the expression `x`, evaluated once per element, so `[0; 256]` is an array of 256 zeros and `[make(); 3]` calls `make` three times. An element that is a place (a variable or a field) is copied, so its type must be `Copyable` (SC408E). `fill` and a vector's `filled` do the same:

```kairo
var a: [i32; 256]
a.fill(0)
var v = [i32]::filled(256, 0)
```

The count of `[x; n]` can be a generic value parameter when it is the length of the local array it builds.

Indexing an array with a range, `a[i..j]`, gives a slice over those elements:

```kairo
var a = [1, 2, 3, 4]
var mid = a[1..3]    // [i32;] viewing a[1] and a[2]
```

An array has the members of its slice, with the same names and results as a slice and a vector: `size()`, `is_empty()`, `get`, `at`, `first`, `last`, `contains`, `sort`, `reverse`, `fill` and the rest. `a.m(args)` means `a[0..].m(args)`, so a member that changes elements changes the array. `size()` is a compile-time constant for a fixed array, and the length read when the declaration ran for a runtime-sized one. A member that changes the length (`push`, `insert`) does not exist on an array, and the error says the array has a fixed size. A `const` array has only the members that read. The pointer accessor is `data()` / `data_mut()`, as on a slice. Inside a generic function `[T; 4]` has the same members and operators as a concrete array; `==`, `!=` and `in` compare elements and need `T` bounded by `Eq` (R051E without it). An array is `Eq` when its element type is: `==` and `!=` compare element by element at every depth, so arrays of arrays compare and an array meets an `impl Eq` bound. An array whose element is not `Eq` is not `Eq` either (SC162E). The members of an array are also reached through `?.` and `?->` on a nullable: `h?->items.size()` is null when `h` is.

```kairo
var a: [i32; 3] = [3, 1, 2]
a.sort()               // a is [1, 2, 3]
a.size()               // 3
a.push(4)              // error: no member 'push' in '[i32; 3]': an array has a fixed size
```

## Runtime-sized arrays

An array whose length is a value computed when the program runs is a runtime-sized array: `[T; n]` where `n` is a variable, a parameter or a call of a function that is not `eval`. The length is read once, when the declaration runs, and converted to `usize`; a negative length stops the program. `a.size()` is that length, and every index is checked against it. The array lives in the stack frame when it fits and on the heap when it does not, and is released at the end of its scope either way. An array fits when it is at most 256 KiB and leaves 64 KiB of the thread's stack free (on a target whose stack is a constant below 1 MiB, a quarter of the stack and an eighth); the stack of a hosted main thread counts as the smaller of its real size and 8 MiB, and a thread whose limit is unknown uses the heap. The heap path takes the memory from the scoped allocator in effect, else the global one. A failed allocation calls `@oom_handler`, which retries on the same allocator when it returns true, and ends in the crash path otherwise. Hosted programs on Linux (glibc and musl), macOS and Windows use the stack on every thread; the BSDs and WASI use the heap.

```kairo
fn sum_of_squares(n: usize) -> u64 {
    var a = [0u64; n]
    for i in 0..a.size() {
        a[i] = (i * i) as u64
    }

    var total: u64 = 0
    for x in a {
        total += x
    }

    return total
}
```

A runtime-sized array can be a local, a parameter taken by `const` or `@inout`, a global, a `static` or a `thread` variable declared by its length (`var g: [u8; n]`), or an element of another array (`[[T; n]; m]`). Like a fixed array it is not a value: it cannot be copied, assigned, passed by value or returned. It cannot be a generic argument, a tuple member, a nullable, an element of a vector, map or set, or the target of a pointer; hold a slice `[T;]` instead, which a runtime-sized array converts to with no copy. `sizeof a` is the length times the element size, read at run time.

A parameter's length can name the parameters before it. A fixed or a runtime-sized array binds to it, and the length is checked when the function is entered:

```kairo
fn sum(n: usize, const a: [i32; n]) -> i32 {
    var total = 0
    for i in 0..n {
        total += a[i]
    }

    return total
}
```

A fixed array and a runtime-sized array never bind to each other without `as`, except a fixed array given to a runtime-array parameter. `as` compares the lengths and throws `ArraySizeError` when they differ.

A length that is a `const` name (`const C = 4`) also gives a runtime-sized array, with a warning (SC406W) and a fix-it that declares the constant `eval` for a fixed array. See [Runtime-sized array errors](../errors/diagnostics.md#runtime-sized-arrays).

---

## Slices `[T;]`

A view over contiguous elements: a pointer and a length. A slice does not own the storage it points into and never frees it.

```kairo
var s: [i32;] = [1, 2, 3]      // the storage lives as long as s
s[0]                           // 1
```

An array converts to a slice implicitly. The slice is a view of the array, so nothing is copied. A `const` array converts only to `[const T;]`. A vector also converts to a slice implicitly. A [byte string](primitives/README.md#byte-strings), `b"..."`, is a `[const u8;]` over the literal's static bytes.

```kairo
fn total(xs: [i32;]) -> i32 { ... }

var a = [1, 2, 3]
total(a)                       // a viewed as [i32;]
```

## Vectors `[T]`

A growable, owning, contiguous array. Layout: two words, a pointer and a length (the capacity is stored in the heap block before the first element). A vector owns its elements. They live in a heap block, except that with optimisation on, a vector that never leaves its function may keep its first, small block in the function's stack frame; it moves to the heap when it outgrows that block. Size, capacity, growth and destruction behave the same either way.

```kairo
var nums: [i32] = [1, 2, 3]
nums.push(4)
nums[0]    // 1 bounds-checked
```

A vector is Eq and Hash where its element is, so `x in v` works on a `[[i32]]`, and a vector can be a set element (`{[i32]}`) or a map key (`{[u8]: V}`).

A literal whose elements cannot be copied moves each element in. A temporary is built in place; a named variable used as an element is moved from and cannot be used afterwards. A `const` binding cannot be an element; write `x.copy()`. Tuple and fixed-array literals do the same.

### Bounds checks

Every indexing operation of a slice, a vector, a string and a fixed array (`[T; N]`) is bounds-checked, inside `unsafe` too, and a failed check stops the program with a message that names the index or the range and the length:

| Operation | Message |
|---|---|
| `xs[i]` out of range | `index 3 is out of bounds for length 3` |
| `xs[a..b]` out of range or reversed | `range 2..1 is out of bounds for length 3` |
| `s[i]` off a character boundary of a string | `index 2 is not on a char boundary of text of length 6` |
| `m[k]` for a key a map does not hold | `key is not in the map` |

A fixed-array index the compiler proves in range carries no check: a constant below `N`, or the variable of `for i in lo..hi` with constant bounds inside `0..N` when the body never writes `i`. A constant index out of range is an error at compile time (SC291E).

`first`, `last`, `get`, `at` and `nth` do not stop the program: they return `null` when there is no such element.

A slice never becomes a vector implicitly, because that allocates. Write the conversion:

```kairo
var s: [i32;] = [1, 2, 3]
var v = s.to_vec()             // copies the elements into a new vector
var w = s as [i32]             // the same copy, written as a cast
var t = s.copy()               // another view of the same elements; no allocation
```

## List literals

`[a, b, c]` is an array, `[T; 3]`, unless the context asks for a slice or a vector:

```kairo
var a = [1, 2, 3]              // [i32; 3]
var s: [i32;] = [1, 2, 3]      // slice over storage that lives as long as s
var v: [i32]  = [1, 2, 3]      // vector, owns a copy
f([1, 2, 3])                   // takes the parameter's type: array, slice, or vector
```

The element type is the target's element type. With no target, it is the join of the element types.

An empty `[]` has no element type to infer. Annotate the target as `[T;]` or `[T]`:

```kairo
var e = []                     // compile error: cannot infer the type of an empty list here
var f: [i32] = []              // ok
```

A literal whose element count does not match `[T; N]` is an error. It never falls back to a slice:

```kairo
var x: [i32; 4] = [1, 2, 3]    // compile error: array literal has 3 elements, but '[i32; 4]' needs 4
```

### How long a slice literal's storage lives

A list literal that becomes a slice is a view of a temporary array. That array lives:

- for the **statement**, when the literal is a function argument;
- for the **enclosing scope**, when the literal directly initializes a `var`.

So a slice literal is an error anywhere the view would outlive its storage:

```kairo
fn make() -> [i32;] {
    return [1, 2]              // compile error: returned from a function
}

var s: [i32;] = [1]
s = [1, 2]                     // compile error: assigned to a slice

struct S {
    var xs: [i32;] = [1]       // compile error: used as a field default
}

var t = S{ xs: [1, 2] }        // compile error: stored in a field
```

The fix is the same in every case: use `[T]` so the elements are owned, or bind the literal to a `var` first and use that.

> [!WARNING]
> A slice literal or a temporary vector passed to a function that stores the slice is an error (SC484E) when the function's own body stores it, directly, through a local or through another call. A store the compiler does not follow is not caught: a call through a function value, a virtual method or a closure, a function from a precompiled library. A slice that borrows a temporary and is pushed or inserted into a container of slices is an error (SC484E) at the argument.

### Slices in fields

A `[T;]` field is a borrowed view; the type holding it does not own the data. A type that keeps its data declares `[T]` or `[T; N]`:

```kairo
struct Packet {
    var header: [u8; 4]        // owned, inline
    var payload: [u8]          // owned, heap
    var source: [u8;]          // borrowed, must outlive the Packet
}
```

### Conversions between the three

| From | To | How |
|---|---|---|
| list literal | `[T; N]`, `[T;]`, `[T]` | implicit, when the target asks for it |
| slice `[T;]` or `[const T;]` | vector `[T]` | explicit only: `s.to_vec()` or `s as [T]`, for `T impl Copyable` (allocates and copies each element) |
| array `[T; N]` | vector `[T]` | explicit only: `a.to_vec()` (allocates and copies each element); `a as [T]` is an error |
| array `[T; N]` | slice `[T;]` | implicit, a view (no copy); a `const` array only to `[const T;]` |
| vector `[T]` | slice `[T;]` | implicit, a view (no copy) |
| array `[T; N]` | array `[T; N]` | never: arrays are not copyable |

## Maps `{K: V}`

A hash map from keys of type `K` to values of type `V`.

```kairo
var ages: {string: i32} = {"Alice": 30, "Bob": 25}
ages["Charlie"] = 35
fn show(m: {string: i32}) { }
show({"Dana": 41})             // takes the parameter's key and value types
```

## Sets `{T}`

A hash set of unique elements.

```kairo
var primes: {i32} = {2, 3, 5, 7, 11}
fn take(s: {i32}) { }
take({2, 3})                   // takes the parameter's element type
```

## Tuples `(T1, T2, ...)`

A fixed-size, heterogeneous, ordered group of values. Stored contiguously with padding for alignment.

```kairo
var point: (f64, f64) = (1.0, 2.0)
var record: (i32, string, bool) = (42, "Answer", true)
```

Two tuples of the same type compare with `==` and `!=`, element by element from the first, at any size. A tuple is Eq and Hash where every element is, so it can be the element of `x in v`, a set element or a map key. A tuple with an element that is not Eq, such as a struct with no `op ==`, is SC162E, which names that element. A comparison of tuples whose elements are all primitives (nested tuples of them included) is evaluable at compile time. A tuple literal takes the tuple type its target asks for, element by element, an argument included: `f((null, 2))` with `f(t: (i32?, i32))`.

## Function Pointers `fn (T1, T2, ...) -> R`

[A pointer to a function](../expressions/functions/README.md#function-pointers) with the given signature. Platform-dependent size.

```kairo
fn add(a: i32, b: i32) -> i32 { return a + b }
var f: fn (i32, i32) -> i32 = add
f(3, 4)  // 7
```

> [!IMPORTANT]
> The stdlib API for vectors, maps, and sets is still being finalized. Detailed method documentation will be added in a future update.

---

## See also

- [Primitives](primitives/README.md)
- [Conversion Lattice](../conversions/conversion-lattice.md#list-literal-arguments)
- [Casting](../conversions/README.md)
- [Pointers](../memory/pointers.md)
- [Tether](../memory/tether/README.md)
- [Type System](../types/type-system/README.md)
- [Destructuring](variables.md#destructuring)
- [Parameter Modes](../expressions/functions/parameter-modes.md)
