// A record with code tied to its address has no by-value form in the C ABI:
// as a parameter or the result of an 'ffi "c"' function, or in the signature
// of a function pointer such a function takes, it is SC516E. That is a
// destructor, a copy or move constructor of its own (a deleted one counts), a
// virtual function, and a field, a base or a payload that has one. The notes
// lead to the declaration that decides. A pointer, a defaulted constructor or
// destructor, and a '@relocatable' record are fine.

class Dtor {
    pub var a: i32 = 0
    fn op finally(self) { self.a = 0 }
}

class Copier {
    pub var a: i32 = 0
    fn Copier(self) { }
    @copy fn Copier(self, const other: Self) { self.a = other.a }
}

class NoCopy {
    pub var a: i32 = 0
    fn NoCopy(self) { }
    @copy fn NoCopy(self, const other: Self) = delete
}

class Virt {
    pub var a: i32 = 0
    virtual fn f(self) -> i32 { return 1 }
}

class Derived derives Dtor { pub var b: i32 = 0 }

struct Holds { var x: i32; var d: Dtor }

enum Either { Full { d: Dtor }, Empty }

class Plain { pub var a: i32 = 0 }

class Defaulted {
    pub var a: i32 = 0
    fn Defaulted(self) { }
    @move fn Defaulted(self, other: Self) = default
    fn op finally(self) = default
}

@relocatable
class Rel {
    pub var a: i32 = 0
    fn op finally(self) { self.a = 0 }
}

struct HoldsRel { var r: Rel; var x: i32 }

ffi "c" fn take_dtor(v: Dtor) -> i32
ffi "c" fn take_const(const v: Dtor) -> i32
ffi "c" fn take_copier(v: Copier) -> i32
ffi "c" fn take_no_copy(v: NoCopy) -> i32
ffi "c" fn take_virt(v: Virt) -> i32
ffi "c" fn take_derived(v: Derived) -> i32
ffi "c" fn take_holds(v: Holds) -> i32
ffi "c" fn take_either(v: Either) -> i32
ffi "c" fn give_dtor() -> Dtor
ffi "c" fn call_with(f: unsafe fn(Dtor) -> i32) -> i32
ffi "c" fn call_for(f: unsafe fn(i32) -> Dtor) -> i32
ffi "c" fn defined_here(v: Dtor) -> i32 { return v.a }

ffi "c" fn ok_pointer(v: *Dtor, w: unsafe *Virt) -> unsafe *Dtor
ffi "c" fn ok_plain(v: Plain, d: Defaulted) -> Plain
ffi "c" fn ok_rel(v: Rel, h: HoldsRel) -> Rel
ffi "c" fn ok_call(f: unsafe fn(Rel, *Dtor) -> Plain) -> i32
ffi "c" fn ok_array(const v: [Dtor; 2], const w: [Virt; 2]) -> i32
ffi "c" fn ok_runtime_array(n: usize, const v: [Dtor; n]) -> i32
ffi "c++" fn ok_cxx(v: Dtor) -> Dtor

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: 54:25: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_dtor' has type 'Dtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 11:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
// CHECK: 55:32: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_const' has type 'Dtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 11:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
// CHECK: 56:27: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_copier' has type 'Copier', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 17:14: note [SC516N]: 'Copier' is not passed as its bytes: it has a transfer constructor with a body and is not marked '@relocatable'
// CHECK: 57:28: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_no_copy' has type 'NoCopy', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 23:14: note [SC516N]: 'NoCopy' is not passed as its bytes: it has a deleted transfer constructor
// CHECK: 58:25: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_virt' has type 'Virt', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 28:16: note [SC516N]: 'Virt' is not passed as its bytes: it is polymorphic
// CHECK: 59:28: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_derived' has type 'Derived', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 9:7: note [SC516N]: 'Derived' is not passed as its bytes: its base 'Dtor' is not relocatable
// CHECK-NEXT: 11:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
// CHECK: 60:26: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_holds' has type 'Holds', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 33:32: note [SC516N]: 'Holds' is not passed as its bytes: its field 'd' is not relocatable
// CHECK-NEXT: 11:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
// CHECK: 61:27: error [SC516E]: parameter 'v' of 'ffi "c"' function 'take_either' has type 'Either', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 35:22: note [SC516N]: 'Either' is not passed as its bytes: an enum with payloads is relocatable only when every payload is trivially copyable and trivially destroyed
// CHECK-NEXT: 11:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
// CHECK: 62:27: error [SC516E]: 'ffi "c"' function 'give_dtor' returns 'Dtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 11:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
// CHECK: 63:32: error [SC516E]: the function pointer 'unsafe fn (Dtor) -> i32' of 'ffi "c"' function 'call_with' takes 'Dtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 11:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
// CHECK: 64:31: error [SC516E]: the function pointer 'unsafe fn (i32) -> Dtor' of 'ffi "c"' function 'call_for' returns 'Dtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 11:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
// CHECK: 65:28: error [SC516E]: parameter 'v' of 'ffi "c"' function 'defined_here' has type 'Dtor', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi "c++"'
// CHECK-NEXT: 11:5: note [SC516N]: 'Dtor' is not passed as its bytes: it has a destructor and is not marked '@relocatable'
