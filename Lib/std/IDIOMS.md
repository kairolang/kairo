# Kairo idioms

Every file in Lib/builtin, Lib/std, Lib/sys and Lib/os follows this page. Each idiom is the one way to say its thing in a public API; a second way is a review reject. A rule changes by editing this page in the same commit as the code that needs it.

## 1. Failure, absence and crashes

1.1 Absence is `T?`. A lookup that can miss, a pop from an empty container, a variable that is not set: the answer is null.

```kairo
var c = text.pop()            // char?: null when the string is empty
var e = v.first()             // *const T?: null when v is empty
if c != null { use(c) }       // narrowed: no unwrap needed after the check
```

1.2 Failure is `panic` with a fixed set. Every pub function names its exact set; none is inferred.

```kairo
pub inline fn open(path: OsStr, opts: OpenOptions)
    panic(NotFound, AlreadyExists, PermissionDenied, Unsupported, IoError) -> Handle

var f = try sys::fs::open(p, opts) catch e: NotFound => make_default(p)
var g = try sys::fs::open(p, opts) catch => null        // Handle?
```

1.3 A pub signature never contains:
    - a type whose job is "value or error", or "value or nothing";
    - a success flag: `-> bool` with an out-parameter, `(bool, T)`;
    - a sentinel meaning "none": -1, `usize::MAX`, a named no-match constant, a null pointer in a non-nullable type.
    A function that can miss returns `T?`. A function with several outcomes returns an enum.

```kairo
fn find(const self, const p: string) -> usize?          // not usize with usize::MAX
fn binary_search(const self, const v: T) -> usize?      // not (bool, usize)
```

1.4 A crash (a trap that ends the program with a message) is allowed only when (a), (b), and one of (c) or (d) hold:
    a. Ergonomics: the operation is used so widely that a check at every call would put handling code on most call sites.
    b. Likelihood: a correct program almost never reaches the crash: out of memory, a resource limit, or a caller bug.
    c. An escape exists: a `try_` form where a correct program can expect the failure; a `T?` accessor where the failure is a caller bug.
    d. Or: the operation has a single failure reason whose likelihood is astronomically low (reading the monotonic clock).
    A crash is deterministic in every build mode and its message names the operation and the values involved.

```kairo
var *cfg = @create Config(8080)                          // crashes when out of memory
var *b = try @try_create Box(2) catch e: AllocError => fallback
```

1.5 Names of pairs.
    - The plain name is the everyday form. It crashes where 1.4 allows; otherwise it returns `T?` or raises.
    - `try_X` is the checked form of a plain form that crashes. It raises its fixed set.
    - A plain form that returns `T?` has a `try_` form when the caller needs the reason; it raises its fixed set (`parse` and `try_parse`). A plain form that raises has no `try_` form. `try x catch => null` is the null form of any raising call. The whole-file functions of `std::fs` are such pairs: `read`, `read_to_string` and `write` answer with a `T?` or a `bool`, and `try_read`, `try_read_to_string` and `try_write` raise.

1.6 Caller-bug failures have three forms, in this order of use:

| Form | On a bad index or missing key |
| --- | --- |
| `v[i]`, `m[k]` | crash |
| `v.get(i)`, `m.get(k)` | `*const T?` |
| `unsafe v[i]`, `unsafe v.get(i)` | not checked |

1.7 `@assume(cond)` is an optimizer hint that asserts in debug builds. It is never how a program detects a failure.

1.8 An error type is 8 bytes or less, owns no heap memory, and carries no message or path. The compiler warns when a panic payload is larger.

## 2. Types

2.1 Plain data is a `struct`: no methods, copied as bytes, operators and constructors allowed.

```kairo
pub struct Metadata {
    pub var size: u64
    pub var kind: FileType
}
```

2.2 A type that owns a resource is a move-only `class`. A second owner comes only from an explicit call that can fail. Copying an owning type is always written: `.copy()`.

```kairo
var h2 = try h.dup() catch e: IoError => return e.code   // the only way to a second owner
var names2 = names.copy()
```

2.3 Alternatives that carry data are ADT enums, consumed with `match`.

```kairo
pub enum Stdio {
    Inherit,
    Null,
    Use { handle: RawHandle },
}

match s {
    case .Use(var handle) { attach(handle) }
    default { use_default() }
}
```

2.4 A closed enum is a fixed set. A value that an outside source (the OS, a file format) may extend is an `@open` enum.
2.5 Shared behaviour is an interface, conformed with `extend`. A virtual class hierarchy only where a vtable is the point.

```kairo
pub interface Hash { fn hash(const self) -> u64 }
extend Point impl Hash { fn hash(const self) -> u64 { return mix(self.x, self.y) } }
```

2.6 Members added to an existing type go in `extend`, never in free functions that take the type first.
2.7 A tuple is fine for a result with a few unnamed parts (`split_at -> ([T;], [T;])`). Use a struct or an enum when the parts need names or the result has cases.
2.8 A `union` is allowed where it measurably improves layout or generated code. It never appears in a pub signature outside `std::intrinsics` or `std::experimental`. Everywhere else the public type is an ADT enum.
2.9 A public type prefers 8 bytes or less and `@relocatable`. A larger or non-relocatable public type says why in its doc comment.
2.10 Three or more equality or label tests on one operand are one `match` on that operand, not an `if` / `else if` chain or a ladder of sibling `if`s. A match that yields a value is an expression body, several labels share an arm (`case A, B => v`), a statement arm uses braces, and `default` takes what the chain's last `else` took. An enum match that names every variant needs no `default`. The `if` chain stays for tests on different operands, ranges and inequalities, and an operand that is costly or has side effects, since `match` evaluates it once. Two labels with one value are an error (SC121E, SC122E), a label has the scrutinee's type, and a pattern takes no cast.

```kairo
enum Kind { NotFound, Exists, Denied, Other }

fn demote(code: i32) -> Kind = match code {
    case 2 => Kind::NotFound
    case 17 => Kind::Exists
    case 13, 1 => Kind::Denied
    default => Kind::Other
}

fn main() -> i32 {
    match demote(2) {
        case Kind::NotFound { return 0 }
        default { return 1 }
    }
}
```

## 3. Ownership, parameters, cleanup

3.1 Move is the default transfer.
3.2 A parameter that is read and written is `@inout`; one that is consumed is `@move`. No out-pointers.

```kairo
pub inline fn read(h: RawHandle, @inout buf: [u8;]) panic(IoError) -> usize
pub inline fn close(@move h: Handle) panic(IoError)
```

3.3 Cleanup is `op finally` and `finally` blocks. A type may add a consuming `close` that reports the error its destructor swallows. Nothing requires a caller to remember a cleanup call.

## 4. Pointers

4.1 `*T` is never null. `*T?` is the nullable pointer. `unsafe *T` only where no safe form can say it.
4.2 Access to contents is exactly these, never `data()`:

```kairo
fn c_ptr(const self) -> *const T                     // read the contents
fn c_ptr(const self) unsafe -> unsafe *const T
fn c_ptr_mutable(self) -> *T                         // write the contents
fn c_ptr_mutable(self) unsafe -> unsafe *T
```

    Member functions do not overload on `const self`, so the writable form has its own name.
4.3 An accessor never allocates and never changes its object.
4.4 `c_str()` is a conversion, not an accessor. It returns a `CString`, which borrows the string when it already ends in NUL and holds a copy otherwise. A `CString` converts implicitly to the pointer a C parameter takes, so the call reads plainly:

```kairo
var fd = open(path.c_str(), flags)
```

    Storing that pointer (in a variable, a field, a return value) is a compile error: the `CString` is gone at the end of the statement.
4.5 The members C++ code looks for by name (`data`, `size`, `begin`, `end`) are generated by the compiler from `c_ptr` and `op in`. They are not written in Kairo and not callable from Kairo.

## 5. Iteration and containment

5.1 A type is iterated through `op in`. The loop's binder decides what each step gives:

```kairo
for x in v { use(x) }                 // a copy of a copyable element; a read-only borrow otherwise
for const x in v { read(x) }          // always a borrow
for *x in v { *x = 7 }                // a pointer; writes the element
for (const *k, *v) in m { *v += 1 }   // a map's entries, no copy
```

    Language reference: Operator Overloading, "Iteration: op in and loop binders".
5.2 A named walk is a method that returns `yield T`.

```kairo
pub fn lines(const self) -> yield string
for line in text.lines() { handle(line) }
```

5.3 Every type with `op in` has the adapters (`filter`, `map`, `zip`, `take`, `enumerate`, ...) without declaring anything. An adapter is itself a generator.
5.4 No public type has `next()`. No pub function returns an iterator object.
5.5 Containment is the other `op in`: `fn op in (const self, const x: T) -> bool`, used as `if x in s`.

## 6. Allocation

6.1 Allocation is written with attributes only: `@create`, `@try_create`, `@destroy`, `@alloc`, `@free`, `@resize`. The functions behind them are not public.
6.2 `@create` crashes when out of memory (1.4). `@try_create` raises `AllocError`. `@alloc` returns `Uninitialized<T>?`: it is the implementer's form, where running out is an ordinary outcome.

## 7. Compile time

7.1 Anything known at build time is `eval` or `eval if`, never a runtime flag.

```kairo
eval if defined!(__linux__) { pub import self::linux::* }
```

## 8. Names and module layout

8.1 A public path is at most `root::module::name`: `std::fs::open`, `sys::fs::open`, `os::linux::read`. A module inside a module is not part of the public surface.
8.2 A name is at the top level of `std` only when all four hold:
    a. it appears in ordinary application code, not library internals;
    b. it reads correctly alone (`println`, `move`); `open` and `read` do not;
    c. it is a function or a core vocabulary type, never machinery (adapter classes, allocator types, type predicates, intrinsics);
    d. it is named in the explicit list in `std/module.k`. The root has no glob re-export.
    Today's list: `print`, `println`, `eprint`, `eprintln`, `move`, `copy`, `iter`, `c_char`, `c_wchar`, `c_char16`, `c_char8`.
8.3 A top-level name also resolves through its module (`std::io::println`). Documentation and library code write the short form.

## 9. Layers

- `os` is the raw binding layer. Its functions return what the OS returns: negative errno values, C return conventions, raw pointers. Sections 1, 4.2 and 5 do not apply to it; sections 2, 7 and 8 do.
- `sys` is the portable layer over `os`. It imports no header.
- `std` reaches the host only through `sys`.

## 10. Waiting on the compiler

These idioms need features that are designed and not built. Until each lands, follow the note.

- 4.2 and 1.6 need a safe and an unsafe function with the same parameters to coexist. Until then a type declares the safe form only.
- 4.5 needs the compiler to generate the C++ members.
- 5.3 needs the blanket extension over every type with `op in`.