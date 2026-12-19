// A safe `*T` with a sized pointee is told to the optimizer as aligned for T
// in an optimized build, and as dereferenceable for sizeof(T) bytes under
// -fnonnull-safe-pointers (the optimizer turns it into speculated loads and
// leaves no bundle behind): on a parameter, a returned value and a field read.
// A by-value parameter says the alignment as `align N` on the argument, with no
// instruction in the body; a returned value and a field read say it as an assume.
// `*T?`, `unsafe *T` and a zero-sized pointee get nothing. -O0 says nothing.

struct V { var a: i64; var b: i64; var c: i64; var d: i64 }
struct Z { }

class Box {
    pub var p: *V

    fn Box(self, p: *V) {
        self.p = p
    }
}

@no_inline
fn read(p: *V) -> i64 {
    return p->d
}

@no_inline
fn cond(p: *V, c: bool) -> i64 {
    if c {
        return p->d
    }

    return 0
}

@no_inline
fn same(p: *V) -> *V {
    return p
}

@no_inline
fn give(b: *Box) -> *V {
    return b->p
}

@no_inline
fn field(b: *Box) -> i64 {
    var *x = b->p
    return x->a
}

@no_inline
fn read_opt(p: *V?) -> i64 {
    if p == &null {
        return 0
    }

    return p->a
}

@no_inline
fn read_raw(p: unsafe *V) -> i64 {
    return unsafe (p->a)
}

@no_inline
fn touch(p: *Z) -> i32 {
    return 1
}

fn main() -> i32 {
    var v = V { a: 1, b: 2, c: 3, d: 4 }
    var z = Z{}
    var b = Box(&v)
    var n = read(&v) + cond(&v, true) + same(&v)->b + give(&b)->c + field(&b) + read_opt(&v) + read_raw(
        unsafe &v,
    ) + touch(&z) as i64
    if n == 0 {
        return 1
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.both %t.align %t.o0
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.both -fnonnull-safe-pointers
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.align
// RUN: %kairo %s --emit=llvm-ir -O0 --target=x86_64-linux-gnu --cache-dir %t.o0
// RUN: %FileCheck %s --check-prefix=BOTH < %t.both/safe_ptr_align_ir.ll
// RUN: %FileCheck %s --check-prefix=ALIGN < %t.align/safe_ptr_align_ir.ll
// RUN: %FileCheck %s --check-prefix=O0 < %t.o0/safe_ptr_align_ir.ll

// A parameter: the argument carries `align 8`, and the body has no assume.
// BOTH-LABEL: define {{.*}}safe_ptr_align_ir4readE{{.*}}align 8{{.*}}%p
// BOTH-NOT:   "align"
// BOTH:       {{^}}}
// ALIGN-LABEL: define {{.*}}safe_ptr_align_ir4readE{{.*}}align 8{{.*}}%p
// ALIGN-NOT:   llvm.assume
// ALIGN-NOT:   "dereferenceable"
// ALIGN:       {{^}}}

// The optimizer consumes the dereferenceable fact: a load under a condition
// is read speculatively (a select) only when the pointer is known to be
// dereferenceable, so the fact shows as the absence of a branch.
// BOTH-LABEL: define {{.*}}safe_ptr_align_ir4condE
// BOTH-NOT:   br i1
// BOTH:       select i1
// ALIGN-LABEL: define {{.*}}safe_ptr_align_ir4condE
// ALIGN:      br i1

// A returned `*T`.
// BOTH-LABEL: define {{.*}}safe_ptr_align_ir4giveE
// BOTH:       "align"(ptr %{{.*}}, i64 8)
// ALIGN-LABEL: define {{.*}}safe_ptr_align_ir4giveE
// ALIGN:       "align"(ptr %{{.*}}, i64 8)

// A `*T` field read.
// BOTH-LABEL: define {{.*}}safe_ptr_align_ir5fieldE
// BOTH:       "align"(ptr %{{.*}}, i64 8)
// ALIGN-LABEL: define {{.*}}safe_ptr_align_ir5fieldE
// ALIGN:       "align"(ptr %{{.*}}, i64 8)

// `*T?`, `unsafe *T` and a zero-sized pointee: nothing.
// BOTH-LABEL: define {{.*}}safe_ptr_align_ir8read_optE
// BOTH-NOT:   "dereferenceable"
// BOTH:       {{^}}}
// BOTH-LABEL: define {{.*}}safe_ptr_align_ir8read_rawE
// BOTH-NOT:   "dereferenceable"
// BOTH:       {{^}}}
// BOTH-LABEL: define {{.*}}safe_ptr_align_ir5touchE
// BOTH-NOT:   "dereferenceable"
// BOTH:       {{^}}}
// ALIGN-LABEL: define {{.*}}safe_ptr_align_ir8read_optE
// ALIGN-NOT:   "align"
// ALIGN:       {{^}}}
// ALIGN-LABEL: define {{.*}}safe_ptr_align_ir8read_rawE
// ALIGN-NOT:   "align"
// ALIGN:       {{^}}}
// ALIGN-LABEL: define {{.*}}safe_ptr_align_ir5touchE
// ALIGN-NOT:   "align"
// ALIGN:       {{^}}}

// -O0 ignores the fact, so the text does not carry it.
// O0-NOT: "align"
// O0-NOT: "dereferenceable"
