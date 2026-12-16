# Pointers & Raw Pointers

Kairo has two pointer types: safe pointers (`*T`) with compiler-tracked lifetime and a non-null guarantee, and raw pointers (`unsafe *T`) with no tracking and no checks. Both are 8 bytes on 64-bit platforms and hold a memory address.

---

## Safe Pointers (`*T`)

`*T` is the default pointer type. The compiler tracks its provenance via [Tether](tether/README.md). It is never null, so a dereference needs no check:

```kairo
var x = 42
var p: *i32 = &x     // p points to x
*p = 100              // dereference and assign, no null check
std::io::println(*p)      // 100
```

### Non-Null Guarantee

`*T` cannot hold null. Attempting to assign `&null` to a `*T` is a compile error:

```kairo
var p: *i32 = &null   // compile error: *T is non-null

var x = 42
var p: *i32 = &x      // ok: p is guaranteed valid
*p = 100              // no null check needed
```

Comparing a `*T` with `&null` has a fixed answer, so the compiler warns ([SC403W](../errors/diagnostics.md#sc403w-a-safe-pointer-compared-with-null)) and offers to make the declaration `*T?`. A `*T` has no default value: declare it with a value, assign it before reading it, or set the field in every constructor.

If you need a pointer that might be absent, use `*T?`, a nullable pointer (see [Pointers and Nullable Types](#pointers-and-nullable-types)):

```kairo
var p: *i32? = get_pointer()   // might be null

if p? {
    std::io::println(*p)   // safe: compiler has verified p is non-null
}
```

For a raw pointer with no compiler tracking, use `unsafe *T`. It is the only pointer that can hold the null address, written `&null`. A bare `null` is a nullable's null and never a pointer: `var raw: unsafe *i32 = null` is a compile error. A null check compares against `&null` by hand:

```kairo
var raw: unsafe *i32 = &null   // ok: raw pointers can be null
if raw != &null {
    std::io::println(*raw)
}
```

### Member access

Use `->` to access members through a pointer:

```kairo
class Config {
    pub var port: i32
    fn Config(self, port: i32) { self.port = port }
}

var cfg = Config(8080)
var ptr: *Config = &cfg
ptr->port   // 8080
```

---

## Raw Pointers (`unsafe *T`)

[`unsafe *T`](unsafe.md#raw-pointers-unsafe-t) is an untracked pointer with no null checks, no bounds checks, and no [Tether provenance tracking](tether/bounds.md). It is equivalent to a raw C/C++ pointer:

```kairo
var x = 42
var p: unsafe *i32 = unsafe &x   // create raw pointer from safe binding
*p = 100                          // no null check
```

Dereferencing a null `unsafe *T` is undefined behavior. The compiler will not insert a check.

Raw pointers are required for [C/C++ interop](../interop/README.md), custom allocators, hardware register access, and any scenario where Tether tracking is not possible or not desired.

### Creating raw pointers

```kairo
// From a safe binding
var x = 42
var raw: unsafe *i32 = unsafe &x

// From heap allocation
var raw: unsafe *i32 = unsafe std::alloc<i32>(sizeof i32)

// From an integer address (requires an unsafe block: fabricates provenance)
unsafe {
    var unsafe *raw = 0x7FFE_0000_1000 as unsafe *i32
}

// Null
var raw: unsafe *i32 = &null
```

---

## Const Pointers

A pointer declaration makes two independent properties visible:

1. **Can I change the pointer?** Answered by the declaration keyword: `var ptr` or `const ptr`.
2. **Can I change the pointee?** Answered directly after the `*`: `*T` or `*const T`.

| Declaration | Change the pointer? | Change the pointee? |
|---|---|---|
| `var ptr: *i32` | Yes | Yes |
| `const ptr: *i32` | No | Yes |
| `var ptr: *const i32` | Yes | No |
| `const ptr: *const i32` | No | No |

```kairo hints
var a: *i32 = &x
a = &y       // ok
*a = 10      // ok

const b: *i32 = &x
b = &y       // compile error: the pointer is const
*b = 10      // ok

var c: *const i32 = const &x
c = &y       // ok
*c = 10      // compile error: the pointee is const

const d: *const i32 = const &x
d = &y       // compile error
*d = 10      // compile error
```

Each question has exactly one place it can be answered. `var ptr: const *const i32` would mean the same thing as `const ptr: *const i32`, but it is rejected, because the pointer question belongs to the declaration keyword.

See [Variables](../basics/variables.md#the-const-binding-rule) for the full `const` model.

---

### Taking a const address

`const &x` is the address of `x` as a `*const T`, whatever `x`'s own mutability. `unsafe const &x` is an `unsafe *const T`: the words come in the order of the type, and `const unsafe &x` is an error with a fix-it (S096E). It works wherever `&x` does.

`offsetof p->f` is `unsafe &p->f`: the same address, as a raw pointer. See [Type inspection](../basics/operators.md#type-inspection).

```kairo
var x = 5
var *p = const &x     // *const i32
*p = 6                // error: writes through a pointer to const
```

Passing a plain `&x` where a `*const T` is expected warns (SC310W); the fix-it writes `const &x`. `const &x` is never the `&` marker of an `@inout` argument.

### The address of a const binding

`&x` of a `const` binding or of an `eval` binding is a `*const T` with no `const &` written. The binding's const carries into the pointer, so the pointer cannot write through the pointee. A `const` local works the same way.

```kairo
struct SecretBox {
    pub var v: i32
}

pub eval BOX = SecretBox { v: 4 }

fn main() {
    var *p = &BOX                  // p is *const SecretBox
    var v = p->v
    std::io::println(f"{v}")       // 4
}
```

Each of these is rejected:

```kairo hints
struct SecretBox {
    pub var v: i32
}

pub eval BOX = SecretBox { v: 4 }

fn main() {
    var *p = &BOX                // p is *const SecretBox
    p->v = 5                     // error SC071E: 'p' points to const
    var q: *SecretBox = &BOX     // error SC028E: cannot convert '*const SecretBox' to '*SecretBox'
    BOX.v = 3                    // error SC071E: 'BOX' is const
}
```

A plain `as *T` cast does not remove the const: `&BOX as *SecretBox` is SC030E. The const comes off only through `as unsafe *T` inside an `unsafe` block.

## Pointer Arithmetic

### On safe pointers (`*T`)

Safe pointers support offset arithmetic with integers. The offset is in units of `sizeof T`:

```kairo
var arr: [i32; 4] = [10, 20, 30, 40]
var p: *i32 = &arr[0]

var second = *(p + 1)    // 20
var third = *(p + 2)     // 30
p = p + 4                // ok: one past the end, may be compared but not dereferenced
p = p - 1                // ok: back to the last element
--p                      // ok: `p -= 1`; `++p`, `p++` and `p--` step the same way
```

`++` and `--` on a pointer move it by one element, as `p += 1` and `p -= 1` do, on both kinds of pointer. That is how a C++-style iterator loop is written:

```kairo
var v: [i32] = [1, 2, 3]
var sum = 0
var *first = &v[0]
var *last = first + v.size()
for var *it = first; it != last; ++it { sum += *it }   // 6
```

A pointer to `void` has no element size and cannot be stepped. A nullable pointer (`*T?`) must be checked first.

A safe pointer must always stay within its allocation or exactly one past its end. Forming one outside that range (`&arr[0] - 1`, `&arr[0] + 5`) is a compile error (SC363E, below) when the offset is a constant. A runtime offset is unchecked: the runtime check comes with Tether (targeted for 0.5.0), and a predicate that does it is never run on elements ahead of a scan. See [Forming versus dereferencing](tether/bounds.md#forming-versus-dereferencing-and-one-past-the-end).

Pointer-to-pointer arithmetic (`p1 - p2`) is not permitted on safe pointers use `unsafe *T` for that.

> [!CAUTION]
> Safe pointer arithmetic needs provenance [Tether](tether/bounds.md#pointer-arithmetic) can track. A safe pointer whose allocation Tether cannot determine (for example, one that came from C++ untracked) cannot be offset or dereferenced in safe code; use an `unsafe` block. Prefer array/vector indexing over pointer arithmetic when possible.

A constant offset from the address of a fixed-array element that lands before the first element or past one past the last is an error (SC363E):

```kairo
var a: [i32; 4] = [1, 2, 3, 4]
var *p = &a[1]
var *q = p + 5    // error SC363E: offset 6 is outside 0..4
```

### On raw pointers (`unsafe *T`)

Raw pointers support all arithmetic operations with no checks:

```kairo
var p: unsafe *i32 = get_buffer()
var q: unsafe *i32 = p + 10      // offset by 10 i32s (40 bytes)

var distance = q - p              // 10 (pointer difference in units of sizeof i32)
```

Out-of-bounds access through raw pointer arithmetic is undefined behavior.

The difference of two pointers to a zero-sized type, such as `void` or a record with no fields, is an error ([SC404E](../errors/diagnostics.md#sc404e-a-pointer-difference-over-a-zero-sized-type)): every element sits at one address, so no count can be read from two. `p + n` and `p[i]` stay legal.

---

## Array-Style Indexing

Pointers support bracket indexing, which desugars to offset + dereference:

```kairo
var p: *i32 = &arr[0]
p[0]    // same as *(p + 0)
p[2]    // same as *(p + 2)
```

Bounds checking follows the same rules as pointer arithmetic Tether checks when provenance is trackable, no checks on `unsafe *T`.

---

## Void Pointers

`*void` and `unsafe *void` are opaque pointers that hold an address without type information. They cannot be dereferenced or indexed; cast to a typed pointer first:

```kairo
var handle: unsafe *void = get_opaque_handle()

// *handle             // compile error: cannot dereference void pointer
var unsafe *typed = handle as unsafe *i32
var value = *typed     // ok: typed pointer
```

Void pointers are used for type-erased APIs, opaque handles, and [C interop](../interop/calling.md#pointers-and-references) where the concrete type is not known at the Kairo call site.

---

## Double Pointers

Pointers to pointers are legal and follow the same rules recursively:

```kairo
var x = 42
var p: *i32 = &x
var pp: **i32 = &p

**pp = 100   // x is now 100
```

`const` applies at each level independently, one question per level:

```kairo hints
const pp: *const *i32 = &p
// pp cannot be reassigned
// *pp (the inner pointer) cannot be reassigned
// **pp (the i32) can be modified
```

---

## Smart Pointer Promotion

Smart pointer promotion is part of [Tether](tether/README.md), which is not in 0.3.3. The types below are not in the standard library yet: naming `std::Unique`, `std::Shared` or `std::Weak` is R021E (unknown type name), and `-ftether-writes` is rejected as an unknown flag. A pointer that escapes with an owner is not diagnosed; ownership is written with a class that owns its allocation and frees it in its destructor. See [Status](https://www.kairolang.org/docs/status/).

The design is that Tether analyzes pointer usage and determines when a safe pointer needs smart pointer ownership semantics. That situation is a hard error naming the type to annotate, in every build mode, and under `-ftether-writes` Tether performs the promotion in the compiled program and warns. The smart pointer types are exposed through the standard library:

| Type | Description |
|---|---|
| `std::Unique<T>` | Single-owner, exclusive access, freed on drop |
| `std::Shared<T>` | Reference-counted, multiple owners, freed when count reaches zero |
| `std::Weak<*T>` | Non-owning reference to a `Shared` allocation, does not prevent deallocation |

Tether picks the smart pointer type from how the pointer is used across the program. If it cannot determine a safe promotion path (for example, the pointer escapes in a way that prevents tracking), it emits a compile error, with or without `-ftether-writes`. Spelling the smart pointer type explicitly is the fix, and it is also how to choose a different type than the one Tether would pick.

See [Tether](tether/README.md) for the full lifetime and promotion model, and [Ownership](ownership.md) for borrowing semantics.

---

## Heap Allocation

Stack allocation is the default. Heap allocation uses `@create T()`:

```kairo
var stack_val = Config(8080)                    // stack-allocated
var *heap_ptr = @create Config(8080)        // heap-allocated, Tether chooses pointer type
```

For raw heap allocation without Tether tracking:

```kairo
var unsafe *raw = unsafe std::alloc<i32>(sizeof i32 * 10)   // raw allocation, 10 i32s
// must be manually freed
unsafe std::free(raw)
```

A type that cannot be destroyed can still be created with `@create` and held through the pointer.

A heap object is freed with `@destroy p`, which runs the object's destructor ([`fn op finally`](../types/classes/lifecycle.md#destructors---op-finally)) and returns the memory to the same allocator `@create` used. Kairo has no `delete` expression.

```kairo
var *obj = @create Config(8080)
// ...
@destroy obj
```

For memory that comes from or goes to C++ code, `@cxx::new T(args)` is a plain C++ `new` (an `unsafe *T`) and `@cxx::delete p` a plain C++ `delete`; see [C++ memory](../interop/memory.md#memory-that-belongs-to-c-cxxnew-and-cxxdelete).

See [Tether](tether/README.md) for how allocation interacts with lifetime tracking.

---

## Pointer Comparison

| Operator | Behavior |
|---|---|
| `==` | Compares addresses do both pointers point to the same location? |
| `!=` | Negation of `==` |
| `<` `<=` `>` `>=` | Address order. On safe pointers, both operands must point into the same allocation (one-past included); otherwise it is a compile error (diagnosed with Tether, targeted for 0.5.0; not diagnosed in 0.3.3) |
| `===` | Null-aware equality on nullable pointers (`*T?`): true when both are non-null and the values they point to are equal (one level: on `(**T)?` it compares the `*T` addresses) |

```kairo
var a = 42
var b = 42
var p: *i32? = &a
var q: *i32? = &b

p == q    // false: different addresses
p === q   // true: both point to 42

var r: *i32? = &a
p == r    // true: same address
```

`===` needs at least one nullable operand; on two `*T` it is an error. To compare what two `*T` point to, dereference them: `*x == *y`. For raw pointers (`unsafe *T`), use `==` for address comparison and dereference manually after a null check.

Two zero-sized variables may share an address, so `&a == &b` for two of them is unspecified and warns ([SC405W](../errors/diagnostics.md#sc405w-an-address-comparison-of-two-zero-sized-objects)). Two fields of one record, and two elements of one array, are not reported.

See [Operators](../basics/operators.md#comparison) for the full comparison model.

---

## Function Pointers

Function pointers (`fn(T) -> R`) are a separate type from `*T`. They are opaque values that cannot be cast to data pointers or vice versa:

```kairo
fn add(a: i32, b: i32) -> i32 = a + b
var f: fn(i32, i32) -> i32 = add

// var p = f as unsafe *void   // compile error: function pointers are not data pointers
```

See [Functions](../expressions/functions/README.md#function-pointers) for function pointer syntax and [Closures](../expressions/closures.md) for closures as function pointers.

---

## Pointers and Nullable Types

`*T` is non-null by construction. To represent a pointer that might not exist, use `*T?` which wraps the pointer in the standard [`Null<T>` system](../basics/nullables.md#pointers-and-nullability).

`*T?` reads as `(*T)?`: the `?` applies to the whole pointer type, so the pointer itself may be null. A pointer to a nullable value is a different type, written with parentheses as `*(T?)`: the pointer is never null, and the value it points to may be.

```kairo
var a: *i32? = find_ptr()   // (*i32)?: maybe a pointer; check a? before *a
var b: *(i32?) = &slot      // slot: i32?; b is always valid, *b may be null
```

A nullable safe pointer is one pointer wide: null is stored as `0x0`, with no separate flag.

| | `*T` | `*T?` | `unsafe *T` |
|---|---|---|---|
| Can be null | No | Yes | Yes |
| Null check mechanism | N/A | `val?`, `== null`, `?.`, `?->`, `??`, `unwrap!()` | `ptr != &null` (manual) |
| Dereference null | Cannot happen | Compile error (must check first) | Undefined behavior |
| Tether tracked | Yes | Yes | No |

`*T?` supports the same null-handling operators as any other nullable type. `unsafe *T` uses manual null comparison, it does not participate in the `Null<T>` system.

```kairo
var p: *i32 = &x            // always valid, no null check needed
var q: *i32? = find_ptr()   // might be null must check before use
var r: unsafe *i32 = &null  // raw pointer, may hold &null, no tracking

if q? {
    std::io::println(*q)         // compiler knows q is non-null here
}

var *val = q ?? &fallback    // *i32: use fallback pointer if q is null
var *forced = unwrap!(q)     // *i32: aborts if null
```

See [Nullables](../basics/nullables.md#nullable-types) for the full nullable type system.

---

## Summary

```kairo
// Safe pointer
var x = 42
var p: *i32 = &x
*p = 100

// Raw pointer
var raw: unsafe *i32 = unsafe &x

// Nullable pointer (*T itself is never null)
var maybe: *i32? = null
if maybe? {
    std::io::println(*maybe)
}

// Const pointer
var ptr: *const i32 = const &x    // can change the pointer, cannot change the pointee
const ptr: *i32 = &x        // cannot change the pointer, can change the pointee

// Pointer arithmetic
var arr: [i32; 4] = [10, 20, 30, 40]
var p: *i32 = &arr[0]
*(p + 2)   // 30

// Heap allocation
var *heap = @create Config(8080)

// Void pointer
var opaque: unsafe *void = get_handle()
var unsafe *typed = opaque as unsafe *i32

// Double pointer
var pp: **i32 = &p
**pp = 999

// Comparison
p == q     // address comparison
*p == *q   // value comparison
maybe === other   // pointee equality on nullable pointers (one level)
```

## See also

- [Ownership](ownership.md)
- [Unsafe](unsafe.md)
- [Tether](tether/README.md)
- [Bounds and Provenance](tether/bounds.md)
- [Ownership and Promotion](tether/promotion.md)
- [Nullables](../basics/nullables.md)
- [Calling C and C++ from Kairo](../interop/calling.md#pointers-and-references)
