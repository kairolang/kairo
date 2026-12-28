# Runtime-sized arrays

Document identifier: KS-TYP-0003  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: RTA  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 What a runtime-sized array is and where it is specified

An array `[T; n]` whose length is a value computed at run time is a *runtime-sized array*. The language reference gives its use, on its page about collections. It says where such an array can be declared, when it is stored on the stack, and how `as` and `to_arr()` build one.

This page specifies these things:

a. When an array type is runtime-sized.

b. The identity of the type.

c. The lifetime of the elements.

d. The storage.

e. The symbols through which a program or a linker script describes a stack.

## 3 Requirements

### 3.1 The type

#### 3.1.1 Fixed or runtime-sized

RTA-1 An array whose length is a compile-time value is a fixed array. This holds too for a length that only the backend evaluates.

KS-SYN-0002 1.0-w01 3.1.6 specifies compile-time values.

RTA-2 Any other length of an integer type makes the array runtime-sized, in the type of each of these:

a. A local, or a `const` or `@inout` parameter.

b. A global, or a `static` or `thread` variable at file level or in a function, that has no initializer.

c. A row of a local array (see 3.5).


RTA-3 The length in a type alias, in a static field of a class and in a generic value argument shall be a compile-time value. Any other length there is `SC192E`.

RTA-4 A length that is not an integer is `SC407E`.

RTA-5 The form of the length decides the type. What the compiler can prove about the value of the length does not.

RTA-6 A `const` name as the length makes a runtime-sized array, also where the compiler knows the value. The array is reported as `SC406W`.

#### 3.1.2 Identity and limits of the type

RTA-7 All runtime-sized arrays of one element type are one type, which is distinct from every `[T; N]`. The length belongs to the object.

RTA-8 Two functions whose parameters differ only in a run-time length are one function, so the second definition is `R029E`.

RTA-9 A diagnostic writes the type as `[T; runtime]` where no declaration gives a length.

RTA-10 The form `typeof a` names the type with no length, so it declares no variable and is `SC410E` there.

RTA-11 Like a fixed array, a runtime-sized array is no value. It is not copied, assigned, passed by value or returned.

RTA-12 A runtime-sized array has no compile-time size, so table 2 of 3.1.2 gives the diagnostic of each use that needs one.

TABLE 2. Uses that need a compile-time size

| Use of a runtime-sized array | Diagnostic |
|---|---|
| as a generic argument | `SC413E` |
| as the pointee of a pointer | `SC415E` |
| its address, `&a` | `SC415E` |
| as part of a tuple, a nullable or a container | `SC416E` |

RTA-13 A runtime-sized array deduces no value parameter for the length of a `[T; N]`.

RTA-14 A generic body can declare `[T; n]` over its type parameter.

#### 3.1.3 Members and indices

RTA-15 The members of a runtime-sized array are those of the slice view, as for a fixed array.

KS-TYP-0008 1.0-w01 3.1.5 specifies the members of a fixed array.

RTA-16 The member `size()` gives the length that the object was built with.

RTA-17 The program checks every index at run time, a constant index too.

RTA-18 The one exception from RTA-17 is the binder of `for i in 0..a.size()` in a body that never writes `i`. The index `a[i]` has no check there.

RATIONALE: The length of `a` cannot change.

### 3.2 Construction and destruction

RTA-19 The program evaluates the length once, when the declaration runs, before the initializer. A later write to a variable that the length read does not change the array.

RTA-20 For an array of rows, the program evaluates the outer length first.

RTA-21 A length of 0 is valid.

RTA-22 Each of these ends the process as a failed index check does, and is not a panic:

a. A negative length.

b. A length that `usize` cannot hold.

c. A size in bytes that overflows.


KS-ERR-0001 1.0-w01 specifies panics.

RTA-23 The elements are constructed in index order. They are destroyed in reverse order at the end of the scope, on every exit from it.

RTA-24 The storage is released after the elements are destroyed.

RTA-25 An array that is declared in a loop body is a new array in each iteration. Its storage does not outlive the iteration.

RTA-26 With no initializer, each element is default-initialized.

RTA-27 When `T` has no default, an array with no initializer is unset, and a use of it is `SC179E`.

RTA-28 A list literal whose count differs from a run-time length raises `ArraySizeError`, and so does a conversion with `as`.

RTA-29 A conversion with `as` between two constant lengths that differ is a compile error.

### 3.3 Storage

#### 3.3.1 Alignment, and arrays that are not on the stack

RTA-30 The storage of a local is aligned to 16 bytes, or to the alignment of `T` when that is larger. The alignment is the same on the stack and on the heap.

RTA-31 An array in the body of a generator is always on the heap.

RATIONALE: The frame of a generator is suspended.

RTA-32 A global, a `static` or a `thread` variable holds up to 4 KiB of elements in place, and at least one element. It takes a longer array from the heap.

RTA-33 The program builds the arrays of RTA-32 at these times:

a. A global is built in declaration order.

b. A `static` in a function is built on the first call.

c. A `thread` variable is built on its first use in each thread.


RTA-34 Until a global is built, its length is 0. An index into it then fails its check.

#### 3.3.2 The stack limit

RTA-35 A local goes on the stack under two conditions. Its size is within the cap, and the stack pointer stays higher than the limit of the thread.

The language reference gives the cap and the margin.

RTA-36 The program finds the limit once per thread, on the first runtime-sized array of the thread. The limit comes from the first symbol of table 3 of 3.3.2 that answers.

RTA-37 With no answer, every runtime-sized array of the thread is on the heap.

TABLE 3. Symbols that give the stack limit, with C linkage

| Symbol | Kind | Meaning |
|---|---|---|
| `bool __kairo_stack_query(uintptr_t *low)` | function | the stack of the calling thread, by RTA-38 |
| `__kairo_stack_floor` | symbol of a linker script, on ELF targets | the lowest address of the stack |

RTA-38 The function `__kairo_stack_query` stores the lowest address of the stack of the calling thread and returns true. It returns false when that address is unknown.

RTA-39 The definition of `__kairo_stack_query` in the toolchain is weak. A strong definition in the program replaces it.

RTA-40 The answer is limited by the stack size that the program is built for, `__KAIRO_STACK_SIZE__`. A stack that is larger counts as that size.

KS-TLC-0002 1.0-w01 specifies `__KAIRO_STACK_SIZE__`.

RTA-41 Code that switches stacks calls `void __kairo_stack_set(uintptr_t low)`, which has C linkage.

RTA-42 The function of RTA-41 sets the limit of the calling thread. The limit is the lowest address that a runtime-sized array can reach, with any margin already added.

RTA-43 Under `--freestanding` the program has one limit, which all its code shares.

RTA-44 On Linux and the BSDs, a translation unit that declares a runtime-sized array is compiled with stack-clash probing. The flag `-fno-stack-clash-protection` turns the probing off.

RATIONALE: With the probing of RTA-44, a limit that is wrong faults on the guard page and does not step over it.

### 3.4 Parameters

RTA-45 The length of the array of a parameter shall be an expression over the parameters before it and compile-time values. Any other length is `SC409E`.

The parameter `@inout a: [i32; n * 2]` is an example.

RTA-46 A fixed array and a runtime-sized array both bind to such a parameter.

RTA-47 A Kairo function receives the array as its address and its length. When the function is entered, it compares that length with the length of the parameter.

RTA-48 The callee makes the test of RTA-47. A call through a `fn` value, a closure or a vtable is therefore tested as a direct call is.

RTA-49 Under RTA-47, a difference ends the process as a failed index check does.

RTA-50 A direct call in which both lengths are constants and differ is `SC417E`.

RTA-51 A call of an imported C function that is declared with such a parameter passes the address alone, as C does for an array parameter.

The declaration `ffi "c" fn f(n: usize, const a: [i32; n])` is an example.

RTA-52 The function of RTA-51 cannot be read as a value, because a `fn` value of it would have no length to test. Such a read is `SC418E`.

### 3.5 Rows

RTA-53 The array `[[T; n]; m]` is one block of `m` rows of `n` elements each. Row `i` starts `i * n` elements into the block, and `a[i].size()` is `n`.

RTA-54 The access `a[i][j]` checks both indices.

RTA-55 Either length of an array of rows can be a constant.

RTA-56 An array whose rows have a run-time length is a local with two levels. Each of these uses of such an array is `SC116E`:

a. As a parameter, a global or a `static`.

b. With a third level.

c. Under a range.

d. Under a method other than `size()`.

e. As the type operand of `sizeof`.
