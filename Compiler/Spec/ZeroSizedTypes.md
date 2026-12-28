# Zero-sized types

Document identifier: KS-TYP-0007  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: ZEROSIZE  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Definition of a zero-sized type

A zero-sized type is a type `T` with `sizeof T == 0`. A value of a zero-sized type stores nothing. A program declares, copies and passes it as it does any other value. The type `void` is the primitive zero-sized type.

This page specifies which types are zero-sized, how they are laid out, and what C++ code sees of them. The language reference (structures, type system, functions, pointers) gives the rules that a program follows.

## 3 Requirements

### 3.1 Compile-time knowledge, evaluation, lifecycle and length

ZEROSIZE-1 The compiler knows at compile time whether a type is zero-sized. For a generic type, it decides the answer for each instance.

ZEROSIZE-2 An expression that produces a zero-sized value is evaluated as often as any other expression, and at the same place in the order of evaluation.

ZEROSIZE-3 The constructor and the destructor of a zero-sized class run once for each object.

ZEROSIZE-4 An array of zero-sized elements has its length.

### 3.2 Which types are zero-sized

ZEROSIZE-5 The types that table 1 lists in 3.2 are zero-sized, with the alignment that the table gives.

TABLE 1. Which types are zero-sized

| Type | Alignment |
|---|---|
| `void` | 1 byte |
| a struct whose per-object fields are all zero-sized | as ZEROSIZE-8 states |
| a class for which ZEROSIZE-6 holds | as ZEROSIZE-8 states |
| a union whose members are all zero-sized | the largest alignment of a member |
| a union with no member | 1 byte |
| `[T; 0]`, for any `T` | that of `T` |
| `[Z; N]`, with `Z` zero-sized | that of `Z` |
| an ADT enum with one variant whose payload fields are all zero-sized | the largest alignment of a field |
| a closed one-variant plain enum at file or module scope, without `derives` | 1 byte |

ZEROSIZE-6 A class is zero-sized when all of these hold:

a. The class has no base.

b. The class has no virtual method.

c. The per-object fields of the class are all zero-sized.


ZEROSIZE-7 A struct or a class of that kind with no fields is zero-sized too.

ZEROSIZE-8 The alignment of a zero-sized struct or class is the largest alignment of a field, or 1 byte when it has no field. The attribute `@align` gives another alignment.

ZEROSIZE-9 Constructors, a destructor, methods, static fields and an `impl` do not change the answer for a class.

ZEROSIZE-10 The type `Z?` is not zero-sized for a zero-sized `Z`. It is its presence flag, padded to the alignment of `Z`, so `void?` is 1 byte.

ZEROSIZE-11 An enum with two or more variants is not zero-sized. When every payload is zero-sized, the enum is its tag, padded to its alignment.

ZEROSIZE-12 A plain enum with one variant is not zero-sized when it is `@open` or names an underlying type. It has the size of its underlying type.

ZEROSIZE-13 An empty class that a program imports from C++ and an empty `ffi` struct are not zero-sized. Each has the size that C++ gives it, 1 byte, as a field too.

### 3.3 Layout

ZEROSIZE-14 The layout rule of a struct or a class has no exception for zero-sized fields.

ZEROSIZE-15 A zero-sized field is at the current offset, rounded up to the alignment of the field, and advances the offset by 0 bytes. The current offset follows the order in which the record stores its fields.

ZEROSIZE-16 The alignment of a record is the largest alignment of any field. The size of the record is the final offset, rounded up to that alignment.

A zero-sized field therefore changes the size of a record only through its alignment. Two fields can have one offset, and the offset of a zero-sized field can equal the size of the record.

EXAMPLE: The comments state the size, the alignment and the offsets of each record.

```kairo
struct Marker { }

struct Tagged  { var a: Marker; var b: void; var x: u8 }          // size 1
struct Mixed   { var m: Marker; var k: u64; var z: [void; 9] }    // size 8; k at 0, z at 8
struct Aligned { var z: [u64; 0]; var x: u8 }                     // size 8, alignment 8; x at 0
struct Tail    { var x: u8; var z: [u64; 0] }                     // size 8, alignment 8

struct <K, V> Entry { var key: K; var val: V }                    // Entry<u64, void>: size 8
```

ZEROSIZE-17 The address of a zero-sized field is the address of its record plus its `offsetof`.

ZEROSIZE-18 The expression `offsetof S.f` of a zero-sized `f` is `SC441E` when Sema does not compute the layout of the record. Such a record is one of these:

a. A class with a base or a virtual method.

b. A record that holds an imported record.


ZEROSIZE-19 An instance of a generic record is `SC442E`, at the use that makes the instance, when both of these hold:

a. A field whose type is a parameter is zero-sized in the instance.

b. The alignment of that field moves the field after it.


RATIONALE: A generic record has one definition for all its instances.

ZEROSIZE-52 A Kairo record that is zero-sized is, on its own, an empty C++ class, whose `sizeof` in C++ is 1 byte.

ZEROSIZE-53 Inside a record, a zero-sized record takes no storage in C++ either. A record has the same size and the same offsets for Kairo and for a C++ includer, under the Itanium and the MSVC ABI.

ZEROSIZE-54 C++ code that needs the size that Kairo gives a type reads `::__kairo_sizeof<T>`.

ZEROSIZE-55 C++ code sees the Kairo entities of table 12 in 5.1 as the table lists.

### 3.4 Addresses

ZEROSIZE-20 A zero-sized object has an address, and the address is aligned.

ZEROSIZE-21 The address of a zero-sized object is not unique. Two objects can share an address, and an object can have the address of a neighbor that has a size.

ZEROSIZE-22 The result of `&a == &b` for two zero-sized variables is unspecified (`SC405W`).

ZEROSIZE-23 Every element of a fixed array or a vector of zero-sized elements has the same address.

ZEROSIZE-24 A field is at its offset from the record.

### 3.5 Arrays

ZEROSIZE-25 The array `[Z; N]` of a zero-sized `Z` has size 0 bytes and length `N`.

ZEROSIZE-26 An index into `[Z; N]` is checked against `N`.

ZEROSIZE-27 A `for` over `[Z; N]` runs `N` times.

ZEROSIZE-28 The program constructs and destroys `N` elements of `[Z; N]`.

ZEROSIZE-29 The array `[Z; N]` converts to a slice of length `N`.

ZEROSIZE-30 The array `[T; 0]` has no element, so every constant index into it is `SC291E`.

ZEROSIZE-58 The `operator[]` of the C++ class for `[Z; N]` or `[T; 0]` does not check its index.

### 3.6 Pointers

ZEROSIZE-31 The step of a pointer to a zero-sized type is 0 bytes: `p + n` and `p - n` are `p`, and `p[n]` is `*p`.

ZEROSIZE-32 The program still evaluates `n` in `p + n`, `p - n` and `p[n]`.

ZEROSIZE-33 The difference `p - q` of two pointers to a zero-sized type is `SC404E`, because two equal addresses give no count.

ZEROSIZE-34 An integer division by `sizeof T` for a zero-sized `T` is `SC470E`.

ZEROSIZE-35 In a generic body, the compiler reports `SC404E` and `SC470E` for the instance whose `T` is zero-sized.

ZEROSIZE-36 A pointer that the source writes as a pointer to `void` is opaque. A dereference of it or an index into it is `SC070E`, and arithmetic on it is `SC067E`.

ZEROSIZE-37 Where the pointee is a type parameter and the instance is `void`, the pointer follows the rules of any zero-sized pointee.

ZEROSIZE-59 A zero-sized type does not cross into C by value. It is `SC369E` in each of these positions:

a. A parameter or the result of an `@export` function.

b. A parameter or the result of an `ffi "c"` function.

c. A field of an `ffi "c"` struct.


RATIONALE: ISO C has no such type. The C and C++ dialects that accept an empty struct disagree on its size.

ZEROSIZE-60 A pointer to a zero-sized type crosses into C as any pointer does.

### 3.7 Type void

#### 3.7.1 The value and the type void

ZEROSIZE-38 The type `void` has one value, written `()`.

ZEROSIZE-39 The form `()` is an expression and never a type (`S055E`).

ZEROSIZE-40 A call of a function that returns `void` has the value `()`.

The declaration `var u = f()` therefore declares a `void` variable. The statement `return e` with a `void` `e` is valid in a function that returns `void`.

ZEROSIZE-41 Each of these can be `void`:

a. A local, a parameter or a captured variable.

b. A field of a struct or a class, or a payload field.

c. An element of a fixed array or of a runtime array.

d. The value of a nullable or of a map.

e. A generic argument.


ZEROSIZE-42 An error type cannot be `void` (`SC212E`, see KS-ERR-0001).

ZEROSIZE-43 The type `void` is distinct from every other type. The types `fn(void) -> void` and `fn() -> void` are two types.

ZEROSIZE-44 The functions `f()`, `f(x: void)` and `f(x: Marker)` are three overloads.

ZEROSIZE-45 An argument for a `void` parameter can be a value of any zero-sized type. The program evaluates the argument and drops it.

ZEROSIZE-46 In every other position, a zero-sized value becomes `void` only through `e as void`, which evaluates `e` once.

ZEROSIZE-47 Nothing converts from `void`.

ZEROSIZE-56 The value of the class `::__kairo_unit` is `::__kairo_unit{}`.

ZEROSIZE-57 The C++ type of `Entry<u64, void>` is not the C++ type `Entry<std::uint64_t, void>`.

#### 3.7.2 Parameters of type void

ZEROSIZE-48 A direct call passes nothing for a `void` parameter of a function, a method or a constructor.

ZEROSIZE-49 The program evaluates the argument for a `void` parameter at its place among the arguments.

ZEROSIZE-50 A `void` parameter remains part of the type of the function and of the declaration that C++ sees.

ZEROSIZE-51 These calls pass a `void` parameter as an empty class:

a. A call through a `fn` value or a vtable.

b. A call of a generic function.

c. A call of a function that also takes, by value, a type that can be neither copied nor moved.

## 5 Interop

### 5.1 C and C++

C++ has no zero-sized object.

Clause 3.3 states the size and the layout that C++ code sees, and that table 12 lists how it sees the Kairo entities. Clause 3.5 states the index into the C++ class of an array, and clause 3.7.1 states the classes of `void`. Clause 3.6 states what crosses into C.

TABLE 12. C and C++

| Kairo | What C++ sees |
|---|---|
| the result of a function declared `-> void` | `void` |
| a parameter, a generic argument or a nullable value of type `void` | `::__kairo_unit`, an empty class |
| `Entry<u64, void>` | `Entry<std::uint64_t, ::__kairo_unit>` |
| `void` as an argument of an imported C++ template | `void` |
| a zero-sized field `f` of a record that is not generic | a member whose `f.get()` is a reference to the object |
| `[Z; N]` and `[T; 0]` | an empty class with `size()` and an `operator[]` |
| a zero-sized plain enum | an empty class with a constant for its variant, `E::A` |
