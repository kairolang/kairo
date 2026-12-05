// -fnonnull-safe-pointers tells the optimizer that a safe `*T` is never null:
// a `*T` parameter, a returned `*T` and a `*T` read from a field. A null test
// on such a value folds away at -O2. `*T?`, `unsafe *T` and a generic
// parameter that an instance makes a pointer are left alone. Without the
// flag nothing is said and every test stays.

class Box {
    pub var p: *i32
    pub var q: *i32?

    fn Box(self, p: *i32) {
        self.p = p
        self.q = &null
    }
}

@no_inline
fn read(p: *i32) -> i32 {
    if p == &null {
        return -1
    }

    return *p
}

@no_inline
fn field(b: *Box) -> i32 {
    var *x = b->p
    if x == &null {
        return -2
    }

    return *x
}

@no_inline
fn retype(p: unsafe *i32) -> *i32 {
    return unsafe (p as *i32)
}

@no_inline
fn read_opt(p: *i32?) -> i32 {
    if p == &null {
        return -1
    }

    return *p
}

@no_inline
fn read_raw(p: unsafe *i32) -> i32 {
    if p == &null {
        return -1
    }

    return unsafe (*p)
}

@no_inline
fn <T> is_null(p: *T) -> bool {
    return p == &null
}

@no_inline
fn <T> first(p: T, q: T) -> T {
    return p
}

fn main() -> i32 {
    var v  = 4
    var b  = Box(&v)
    var *r = retype(unsafe &v)
    var n  = read(&v) + field(&b) + read_opt(&v) + read_raw(unsafe &v) + *r
    if is_null(&v) {
        return 1
    }

    if first(&v, &n) == &null {
        return 2
    }

    return n
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.on %t.off
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.on -fnonnull-safe-pointers
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.off
// RUN: %FileCheck %s --check-prefix=ON < %t.on/nonnull_safe_ptr_ir.ll
// RUN: %FileCheck %s --check-prefix=OFF < %t.off/nonnull_safe_ptr_ir.ll

// A `*T` parameter: the null test is gone.
// ON-LABEL: define {{.*}}@_ZN{{[0-9]+}}nonnull_safe_ptr_ir4readEPi(
// ON-NOT:   icmp
// ON:       {{^}}}
// OFF-LABEL: define {{.*}}@_ZN{{[0-9]+}}nonnull_safe_ptr_ir4readEPi(
// OFF:       icmp eq ptr %p, null
// OFF:       {{^}}}

// A `*T` field read: the load carries !nonnull and the test is gone.
// ON-LABEL: define {{.*}}@_ZN{{[0-9]+}}nonnull_safe_ptr_ir5fieldEPNS_3BoxE(
// ON-NOT:   icmp
// ON:       load ptr, ptr %b{{.*}}!nonnull
// ON-NOT:   icmp
// ON:       {{^}}}
// OFF-LABEL: define {{.*}}@_ZN{{[0-9]+}}nonnull_safe_ptr_ir5fieldEPNS_3BoxE(
// OFF-NOT:   !nonnull
// OFF:       icmp eq ptr
// OFF:       {{^}}}

// A returned `*T`: the function returns a non-null pointer, though its
// `unsafe *T` parameter is told nothing.
// ON-LABEL: define {{.*}} nonnull ptr @_ZN{{[0-9]+}}nonnull_safe_ptr_ir6retypeEPi(
// OFF-LABEL: define {{.*}}@_ZN{{[0-9]+}}nonnull_safe_ptr_ir6retypeEPi(
// OFF-NOT:   nonnull
// OFF:       {{^}}}

// `*T?` and `unsafe *T` keep their tests.
// ON-LABEL: define {{.*}}@_ZN{{[0-9]+}}nonnull_safe_ptr_ir8read_optEN7builtin4NullIPiEE(
// ON:       icmp eq ptr
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN{{[0-9]+}}nonnull_safe_ptr_ir8read_rawEPi(
// ON:       icmp eq ptr %p, null
// ON:       {{^}}}

// A `*T` over a generic parameter, and a generic parameter an instance makes
// a pointer, are told nothing.
// ON-LABEL: define {{.*}}@_ZN{{[0-9]+}}nonnull_safe_ptr_ir7is_nullIiEEbPT_(
// ON:       icmp eq ptr %p, null
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN{{[0-9]+}}nonnull_safe_ptr_ir5firstIPiEE
// ON-NOT:   nonnull
// ON:       {{^}}}
