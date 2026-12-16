# Class Lifecycle

How instances of a [class](README.md) are destroyed, and how they are transferred between variables.

## Destructors - op finally

A destructor is written `fn op finally(self)`. It is the same idea as a standalone [`finally { }` block](../../expressions/control-flow.md#standalone-finally-scope-exit): code that runs when the object's scope ends, on every way out of it.

The destructor is always public: any code that holds a value destroys it. `pub fn op finally(self)` may be written; `priv` or `prot` on it is an error (S099E) with a fix-it that removes the keyword.

```kairo
class Resource {
    var handle: unsafe *void

    fn Resource(self, h: unsafe *void) {
        self.handle = h
    }

    fn op finally(self) {
        release_handle(self.handle)
    }
}
```

`fn op delete(self)` is not a destructor and is an error; the diagnostic carries a fix-it that renames it.

Destructors can be defaulted or deleted:

```kairo
fn op finally(self) = default   // compiler-generated, memberwise destroy in reverse declaration order
fn op finally(self) = delete    // prevent destruction: such a value is only held through a pointer
```

A type whose destructor is deleted, or a C++ type whose destructor is deleted or not public, cannot be destroyed. A field, local, global, by-value parameter, return value or temporary of it is an error where it is written, and so is an array, a nullable, a tuple or a container of it. Hold it through a pointer, or take it as a `const` or `@inout` parameter.

A destructor runs automatically at the end of the enclosing scope, in reverse declaration order. Kairo has no `delete` expression: running a destructor and freeing memory are separate steps, covered in [Freeing memory](#freeing-memory) below.

### Running cleanup early

`x.finally()` (or `x.op finally()`) runs the destructor of the local `x` where it is written. The scope's end does not run it again, so the destructor runs exactly once, on every path:

```kairo
fn copy_log(path: string) {
    var f = File(path)
    write_all(f)
    f.finally()          // the file is closed here
    report_done()        // f is already closed
}
```

`x` holds no object after the call: reading it, calling a method on it or writing one of its fields is an error on every path the call can reach ([SC303E](../../errors/diagnostics.md#sc303e-a-local-is-used-after-finally)), and so is a second `finally()` on a path where the first already ran ([SC304E](../../errors/diagnostics.md#sc304e-a-local-is-finalized-twice)). The call may sit on some paths only, `if done { f.finally() }`: on the others the scope's end destroys `x` as usual.

Assigning the whole local a new value, `f = File("next.txt")`, makes it usable again: the value is built in place, nothing old is destroyed or assigned, and the new object is destroyed at the scope's end or by another `finally()`. Writing part of it (`f.name = ...`) before that is still an error.Writing part of it (`f.name = ...`) before that is still an error. On a path where a move left a moved-from object in it (a move that is not destructive), that object is destroyed first.

A local's states around `finally()`:

```mermaid
stateDiagram-v2
    state "holds an object" as Holds
    state "holds no object" as Empty
    [*] --> Holds
    Holds --> Empty : x.finally() runs the destructor
    Empty --> Holds : the whole local is assigned a new value
    Holds --> [*] : end of scope, the destructor runs
    Empty --> [*] : end of scope, nothing runs
    note right of Empty
        Reading it, calling a method on it or writing a field is SC303E.
        A second finally() is SC304E.
    end note
```

`finally()` ends a local variable declared in the function or closure that calls it. On a parameter, `self`, a field, a global or a static it is an error, since their owner destroys them ([SC305E](../../errors/diagnostics.md#sc305e-finally-on-something-that-is-not-a-local)); on a local whose type has nothing to destroy (`i32`, a pointer, a class with no destructor) it does nothing and warns (SC305W). Not supported yet ([SC116E](../../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported)): a fixed-size array, a local of an `eval fn`, the variable of a C-style `for`, a call inside a `finally { }` block, and a whole assignment inside a `finally { }` block to a local `finally()` may have ended. In a generic function, `finally()` on a local of type `T` runs the destructor in each instance whose type has one and does nothing for a type without one.

A move out of a local of a Kairo MOVE class ends it too: a [move is destructive](../../memory/moves.md#destructive-moves) in the cases listed there (a plain function body, a whole local moved by value), so nothing is destroyed for the moved-from local at the end of its scope. In the other cases the moved-from object is destroyed as in C++. `finally()` on a moved-from local is the same error as any other use of a moved-from binding. A heap object is destroyed with `@destroy` (see [Freeing memory](#freeing-memory)). The destructor itself, `fn op finally(self)`, is unchanged.

### Constructors and destructors never panic

No constructor (one with parameters, the default constructor, or a transfer constructor) and no destructor can [panic](../../errors/panic.md). Marking one `panic` is a compile error, and so is a panic that would escape one: an unhandled panicking call or `panic` statement in its body, or in a field default it runs. An object is either built whole or not at all, and a destructor runs on every exit from its scope, where nothing could take an error. Handle the error inside with `try`/`catch`, or stop the program with `crash!()`. Construction that can fail belongs in a static factory function, which may panic and returns the object:

```kairo
class Conn {
    var fd: i32
    fn Conn(self, fd: i32) { self.fd = fd }
    static fn open(path: string) panic(IOError) -> Conn {
        return Conn(open_fd(path))   // open_fd may panic; the constructor never does
    }
}
```

### Freeing memory

`op finally` never frees the object's own storage. Heap memory is allocated with `@create T(args)` and freed with `@destroy p`, both through the [allocator in effect](../../memory/allocators.md). `@destroy p` runs the destructor of `*p` and then returns the memory to the allocator that produced it. There is no `delete` expression in Kairo.

```kairo
class MyClass {
    var data: unsafe *i32 = &null

    fn MyClass(self) = default

    fn init(self) {
        self.data = unsafe std::alloc<i32>(sizeof i32 * 10) // 10 i32's allocated
    }

    fn op finally(self) {
        if self.data != &null {
            unsafe std::free(self.data)
            self.data = &null
        }
    }
}

var obj = MyClass() // stack allocated the object itself
obj.init() // allocate the buffer data points to
// do something with obj.data

var *heap = @create MyClass()
heap->init()
@destroy heap // runs the destructor, then frees the object through the allocator
```

`@destroy` runs the destructor, which here frees the buffer owned by the `data` member, and then returns the object's own storage to the allocator. To run a destructor without freeing the storage, see [Running cleanup early](#running-cleanup-early).

Memory that comes from or goes to C++ code uses C++'s own allocation: `@cxx::new T(args)` is a plain C++ `new T(args)` (it returns an `unsafe *T`), and `@cxx::delete p` is `delete p`. See [C++ memory](../../interop/memory.md).

---

## Lifecycle Categories

Every class has a lifecycle category that determines how its instances can be transferred between variables. A class's category is what its transfer constructors leave usable. If it can be copied, it is **COPY**. If it can only be moved, it is **MOVE**. If it can be neither, it is **NON_TRANSFER**. Deleting either transfer constructor on its own makes the class NON_TRANSFER: a declared copy constructor, even a deleted one, means no move is generated, and a deleted move constructor removes the copy. The canonical form deletes both, which says so explicitly.

### Attribute syntax

`@copy` and `@move` are attributes attached to a constructor. The convention is one attribute per line above the declaration:

```kairo
@copy
fn Buffer(self, const other: Self) = default
```

Inline placement (`@copy fn Buffer(self, const other: Self) = default`) is permitted but discouraged. See [Attributes](../../compile-time/attributes/README.md) for the full attribute syntax.

### The transfer constructor

The **transfer constructor** governs how instances of the class are passed by value. It is written in exactly one of two forms, with the marker on the constructor and the parameter otherwise bare:

| Form | Meaning | C++ |
|---|---|---|
| `@copy fn X(self, const other: Self)` | the usual copy | `X(const X&)` |
| `@move fn X(self, other: Self)` | move | `X(X&&)` |

```kairo
class Buffer {
    @copy
    fn Buffer(self, const other: Self) = default
}

class UniqueFile {
    @move
    fn UniqueFile(self, other: Self) = default
}
```

`@copy` without `const` (`@copy fn X(self, other: Self)`, C++ `X(X&)`) is allowed, but the class then copies only from a non-const object that is not a temporary, and it has no move. Copying it from a `const` object, assigning a temporary to it (`x = make()`), and returning a local of it are errors (SC302E) whose fix-it adds `const`. A temporary that initializes a variable or a by-value parameter is built in place and is fine. A class that holds such a class by value and declares no transfer constructor is the same. A C++ container of it (`cxx::std::vector<X>`) does not compile, because `push_back` copies from `const X&`. `@move` cannot take `const`: a move leaves its source empty.

Any other constructor that takes `Self` first and defaults every later parameter is a compile error (SC110E):

```kairo
class X {
    fn X(self, other: Self) { }                 // error: no marker
    fn X(self, @move other: Self) { }           // error: a mode on the parameter is not a marker
    fn X(self, other: Self, k: i32 = 0) { }     // error: a defaulted extra parameter
    @move fn X(self, const other: Self) { }     // error: @move cannot take const
}
```

A constructor that takes `Self` first and then a parameter **without** a default is an ordinary constructor:

```kairo
class X {
    fn X(self, other: Self, extra: i32) { }     // ok: not a transfer constructor
}
```

A move is written bare at the call site, `X(h)`, with no marker on the argument.

A transfer constructor written `= default` copies or moves every field, which initializes each of them. One with a body is a constructor like any other: it must initialize every `const` member and every [field without a default](README.md#fields-without-a-default), and its first whole write of such a field is that field's initialization.

A class with no transfer constructor takes the weakest category its bases and fields allow: **COPY** if all of them are COPY, **MOVE** if any is move-only, **NON_TRANSFER** if any cannot be transferred. Its special members are compiler-generated to match. This holds with a destructor too: a COPY class with `op finally` is copied, never moved, so its destructor always runs on an intact object, and a class with a move-only field and `op finally` is moved.

A class cannot define both `@copy` and `@move` transfer constructors pick one:

```kairo
class Bad {
    @copy fn Bad(self, const other: Self) = default
    @move fn Bad(self, other: Self) = default   // compile error (SC057E)
}
```

The one exception is both being `= delete`, the canonical **NON_TRANSFER** form.

A class also cannot declare two transfer constructors of the same kind, such as `@copy` with and without `const` ([SC057E](../../errors/diagnostics.md#sc057e-more-than-one-transfer-constructor)).

### The four categories

| Category | Trigger | Semantics |
|---|---|---|
| **COPY** | `@copy` ctor (explicit or implicit) | Allows copy; Tether may silently elide a copy into a move when the source is unused after the transfer |
| **MOVE** | `@move` ctor | Allows move only; copying is a compile error |
| **NON_TRANSFER** | either transfer constructor `= delete` (canonically both) | Stack-only; cannot be assigned, copied, or moved |
| **DEFAULT** | no transfer ctor declared | Derived from bases and fields (see above) |

How a class gets its category:

```mermaid
flowchart TD
    K["a class"] --> Q{"which transfer constructors does it declare?"}
    Q -- "@copy" --> COPY["COPY"]
    Q -- "@move" --> MOVE["MOVE"]
    Q -- "either one = delete<br>(canonically both)" --> NT["NON_TRANSFER"]
    Q -- "both @copy and @move,<br>not both = delete" --> ERR["compile error SC057E"]
    Q -- "none (DEFAULT)" --> B1{"any base or field that<br>cannot be transferred?"}
    B1 -- "yes" --> NT
    B1 -- "no" --> B2{"any move-only base or field?"}
    B2 -- "yes" --> MOVE
    B2 -- "no, all COPY" --> COPY
```

A NON_TRANSFER class is the canonical scope guard:

```kairo
class ScopeLock {
    fn ScopeLock(self) = default

    @copy
    fn ScopeLock(self, const other: Self) = delete

    @move
    fn ScopeLock(self, other: Self) = delete

    fn op finally(self) { /* ... */ }
}
```

### The Rule of Three

The user writes at most three special members:

1. The default constructor (`fn Class(self)`)
2. **One** transfer constructor (`@copy` or `@move`, never both)
3. The destructor (`fn op finally(self)`)

Each may have a user body, `= default`, or `= delete`. Anything not written is compiler-generated.

A class with a destructor and no constructor, holding a move-only `T?` field, is SC358E: the move the compiler would generate cannot move the field. Declare a constructor.

A `= default` member is what the compiler would have generated: it is trivial when the same member of every base and field is. A transfer constructor or destructor with a body makes the class non-trivial, and so does a deleted one or a `virtual` destructor. A polymorphic class (a `virtual` method or a virtual base) is never trivially copyable, and neither is a NON_TRANSFER class.

```kairo
class Buffer {
    var data: unsafe *u8
    var size: usize

    fn Buffer(self, size: usize) {
        self.data = unsafe std::alloc<u8>(size)
        self.size = size
    }

    @move
    fn Buffer(self, other: Self) {
        self.data  = other.data
        self.size  = other.size
        other.data = &null
        other.size = 0
    }

    fn op finally(self) {
        unsafe std::free(self.data)
    }
}
```

### Assignment is auto-derived

`op =` is generated from the transfer constructor the user does not write it. Writing it explicitly is a compile error.

| Transfer ctor form | Generated `op =` |
|---|---|
| none written | member by member, like the compiler-generated transfer constructor |
| `= default` | `= default`: member by member |
| `= delete` | `= delete` |
| `{ body }` | checks for self-assignment, destroys `self`, rebuilds it in place through the transfer constructor, returns `self` |

The body case first checks for self-assignment: `x = x` does nothing. Otherwise it destroys `self`, builds a new value in its place by running the transfer constructor on the right-hand side, and returns `self`.

Member-by-member assignment needs every base and field to be assignable. If one is not, the class has no `op =`.

A polymorphic class whose transfer constructor has a body has no `op =` either. Rebuilding it in place would give the object this class's vtable pointer, which is wrong when the object is really a derived class or is the base part of one. A polymorphic class with a `= default` transfer constructor, or with none, assigns member by member as usual.

Assigning a value whose class has no `op =` is a compile error (SC071E). When the reason is a polymorphic class whose transfer constructor has a body, the error adds: "a polymorphic class whose transfer constructor has a body cannot be assigned; construct a new value".

This implies a consistency rule: if the transfer ctor has a body and `op finally` is `= delete`d, the class fails to compile the auto-derived `op =` needs to invoke the destructor and cannot. Fix by providing a destructor or by changing the transfer ctor to `= default` / `= delete`.

### Defaulted moves of non-movable members

`= default` on a `@move` ctor performs memberwise move: each member is moved through its own `@move` ctor. If a member is COPY-only (no `@move` available), that member is **copied** as part of the move matching C++ semantics. This is silent and almost always what you want; if a member must be moved or nothing, write the transfer ctor body explicitly and let the compiler error on the COPY-only field.

The converse is checked too. A defaulted `@copy` constructor requires every base and field to be copyable, and a defaulted `@move` requires every base and field to be movable or copyable. Otherwise it is a compile error ([SC129E](../../errors/diagnostics.md#sc129e-a-defaulted-transfer-constructor-cannot-be-generated)) naming the field. A transfer constructor with a body is exempt; it decides for itself how each field is transferred.

### Defaulted moves of a class that releases an address

A defaulted `@move` copies a pointer field and leaves the address in the moved-from value. When the class has a destructor with a body, that destructor runs on the moved-from value too, so every move that does not end the source's lifetime (a `@move` parameter, a local in a generic function, `std::move` through a pointer) would release the address twice. A defaulted `@move` is therefore a compile error in a class that:

- has a destructor whose body is not empty, and
- holds an address by value: a pointer field, safe (`*T`, `*T?`) or raw (`unsafe *T`), directly or inside a nullable, a fixed array, a tuple or a field whose type has no destructor of its own, or in a base.

```kairo
class Owner {
    var node: *Node?

    @move fn Owner(self, other: Self) = default   // error: leaves 'node' in the source
    fn op finally(self) { if self.node? { @destroy self.node } }
}
```

The error points at the field and at the destructor. Write the move constructor's body and reset the source, as `Buffer` does above. A non-nullable `*T` field cannot hold `&null`; declare it `*T?` so the move can reset it. A field whose type has a destructor releases what it holds itself and does not count, and an empty destructor body (`virtual fn op finally(self) { }` on a polymorphic base) releases nothing.

### Implicit-copy-with-custom-destructor warning

A class with a custom destructor but no explicit `@copy` or `@move` transfer constructor compiles, but emits a warning. The class is implicitly copyable, and a custom destructor almost always means the class owns a resource silent copies of that resource cause double-free and aliasing bugs. The warning applies only when the class is actually copyable; a class that is move-only or non-transferable because of its fields does not get it.

```kairo
class UniqueFile {
    var handle: unsafe *void

    fn op finally(self) { close_file(self.handle) }
    // warning: custom destructor with implicit copy constructor
    //   help: declare as @move, with a body that resets the source's 'handle':
    //           @move fn UniqueFile(self, other: Self) { ... }
    //   help: or make it non-transferable:
    //           @copy fn UniqueFile(self, const other: Self) = delete
}
```

The suggested `@move` is `= default` when the class holds no address its destructor could release. `UniqueFile` holds one in `handle`, so the suggestion is a written body: a defaulted move would be refused ([above](#defaulted-moves-of-a-class-that-releases-an-address)).

### Tether copy elision

For COPY classes, [Tether](../../memory/tether/README.md) may emit a move instead of a copy when it proves the source is unused after the transfer. This is a pure optimization with no observable semantic difference the source is destroyed either way, just earlier when elided. Tether does not elide if the move constructor is deleted. Users do not opt into or out of this optimization.

---

## See also

- [Classes](README.md)
- [Inheritance and Virtual Dispatch](inheritance.md)
- [Forward Declarations and Out-of-Line Definitions](out-of-line.md)
- [Ownership](../../memory/ownership.md)
- [Interface Requirements](../../abstraction/interfaces/requirements.md#lifecycle-attributes-on-constructor-requirements)
- [Tether](../../memory/tether/README.md)
- [Attributes](../../compile-time/attributes/README.md)
- [Built-in Attributes](../../compile-time/attributes/builtin.md)
- [Diagnostics](../../errors/diagnostics.md)
