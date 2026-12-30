// The Microsoft C++ ABI passes some records by address that every other target
// passes as their bytes, so at an 'ffi "c"' signature they are SC516E there: a
// '@relocatable' record with a destructor or a transfer constructor of its own
// as a result, and on a 64-bit target one with such a constructor, or one that
// only moves, as a parameter. The error offers no '@relocatable'. 32-bit x86
// passes the bytes of each parameter on the stack.

struct Plain { var a: i32 }

class Dtor {
    pub var a: i32 = 0
    fn op finally(self) { self.a = 0 }
}

@relocatable
class RelDtor {
    pub var a: i32 = 0
    fn op finally(self) { self.a = 0 }
}

@relocatable
class RelCopy {
    pub var a: i32 = 0
    fn RelCopy(self) { }
    @copy fn RelCopy(self, const other: Self) { self.a = other.a }
}

@relocatable
class RelMove {
    pub var a: i32 = 0
    fn RelMove(self) { }
    @move fn RelMove(self, other: Self) { self.a = other.a }
}

class DefMove {
    pub var a: i32 = 0
    fn DefMove(self) { }
    @move fn DefMove(self, other: Self) = default
}

struct Holds { var r: RelCopy }
class Derived derives RelMove { }

ffi "c" fn ok_plain(v: Plain) -> Plain
ffi "c" fn ok_pointer(v: *RelCopy) -> unsafe *RelMove
ffi "c" fn ok_dtor_param(v: RelDtor)
ffi "c" fn ok_move_result() -> DefMove
ffi "c++" fn ok_cxx(v: RelCopy) -> RelCopy

ffi "c" fn give_dtor() -> RelDtor
ffi "c" fn give_copy() -> RelCopy
ffi "c" fn give_holds() -> Holds
ffi "c" fn give_derived() -> Derived
ffi "c" fn give_for(f: unsafe fn() -> RelMove)

ffi "c" fn take_copy(v: RelCopy)
ffi "c" fn take_move(v: RelMove)
ffi "c" fn take_def_move(v: DefMove)
ffi "c" fn take_holds(v: Holds)
ffi "c" fn take_derived(v: Derived)
ffi "c" fn take_for(f: unsafe fn(RelCopy) -> void)

// On every target; the reason names '@relocatable' only where it helps.
ffi "c" fn take_unmarked(v: Dtor)

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-msvc, sysroot-i686-windows-msvc
// RUN: { %kairo %s --type-check-only --target=x86_64-windows-msvc 2>&1 || true; } | %FileCheck %s --check-prefix=MS64 --implicit-check-not='error [' --implicit-check-not="marked '@relocatable'"
// RUN: { %kairo %s --type-check-only --target=i686-windows-msvc 2>&1 || true; } | %FileCheck %s --check-prefix=MS32 --implicit-check-not='error [' --implicit-check-not="marked '@relocatable'"
// RUN: { %kairo %s --type-check-only --target=x86_64-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=GNU --implicit-check-not='error ['
// MS64: 50:27: error [SC516E]: 'ffi "c"' function 'give_dtor' returns 'RelDtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 16:7: note [SC516N]: 'RelDtor' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS64: 51:27: error [SC516E]: 'ffi "c"' function 'give_copy' returns 'RelCopy', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 22:7: note [SC516N]: 'RelCopy' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS64: 52:28: error [SC516E]: 'ffi "c"' function 'give_holds' returns 'Holds', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 41:8: note [SC516N]: 'Holds' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS64: 53:30: error [SC516E]: 'ffi "c"' function 'give_derived' returns 'Derived', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 42:7: note [SC516N]: 'Derived' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS64: 54:31: error [SC516E]: the function pointer 'unsafe fn () -> RelMove' of 'ffi "c"' function 'give_for' returns 'RelMove', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 29:7: note [SC516N]: 'RelMove' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS64: 56:25: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_copy' has type 'RelCopy', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 22:7: note [SC516N]: 'RelCopy' is not passed as its bytes: it has a transfer constructor with a body or only moves, and this target passes the address of such a record
// MS64: 57:25: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_move' has type 'RelMove', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 29:7: note [SC516N]: 'RelMove' is not passed as its bytes: it has a transfer constructor with a body or only moves, and this target passes the address of such a record
// MS64: 58:29: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_def_move' has type 'DefMove', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 35:7: note [SC516N]: 'DefMove' is not passed as its bytes: it has a transfer constructor with a body or only moves, and this target passes the address of such a record
// MS64: 59:26: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_holds' has type 'Holds', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 41:8: note [SC516N]: 'Holds' is not passed as its bytes: it has a transfer constructor with a body or only moves, and this target passes the address of such a record
// MS64: 60:28: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_derived' has type 'Derived', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 42:7: note [SC516N]: 'Derived' is not passed as its bytes: it has a transfer constructor with a body or only moves, and this target passes the address of such a record
// MS64: 61:31: error [SC516E]: the function pointer 'unsafe fn (RelCopy)' of 'ffi "c"' function 'take_for' takes 'RelCopy', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 22:7: note [SC516N]: 'RelCopy' is not passed as its bytes: it has a transfer constructor with a body or only moves, and this target passes the address of such a record
// MS64: 64:29: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_unmarked' has type 'Dtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS64-NEXT: 12:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor
// MS32: 50:27: error [SC516E]: 'ffi "c"' function 'give_dtor' returns 'RelDtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS32-NEXT: 16:7: note [SC516N]: 'RelDtor' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS32: 51:27: error [SC516E]: 'ffi "c"' function 'give_copy' returns 'RelCopy', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS32-NEXT: 22:7: note [SC516N]: 'RelCopy' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS32: 52:28: error [SC516E]: 'ffi "c"' function 'give_holds' returns 'Holds', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS32-NEXT: 41:8: note [SC516N]: 'Holds' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS32: 53:30: error [SC516E]: 'ffi "c"' function 'give_derived' returns 'Derived', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS32-NEXT: 42:7: note [SC516N]: 'Derived' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS32: 54:31: error [SC516E]: the function pointer 'unsafe fn () -> RelMove' of 'ffi "c"' function 'give_for' returns 'RelMove', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS32-NEXT: 29:7: note [SC516N]: 'RelMove' is not passed as its bytes: it has a destructor or a transfer constructor with a body, and this target returns the address of such a record
// MS32: 64:29: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_unmarked' has type 'Dtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// MS32-NEXT: 12:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor
// GNU: 64:29: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_unmarked' has type 'Dtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// GNU-NEXT: 12:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
