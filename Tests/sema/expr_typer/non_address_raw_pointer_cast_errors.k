// A source with no address is still refused by `as unsafe *T` unless its own
// `op as` yields exactly that pointer (op_as_raw_pointer_cast.k): a record
// without one, a float, and an `op as` to another type or another pointee
// stay SC026E. No second conversion follows a user one.

struct Plain {
    var n: i32
}

class Other {
    fn op as(const self) -> string {
        return "other"
    }
}

class Bytes {
    var p: unsafe *const u8

    fn Bytes(self, q: unsafe *const u8) { self.p = q }

    fn op as(const self) -> unsafe *const u8 {
        return self.p
    }
}

fn plain(s: Plain) -> unsafe *i32 {
    return s as unsafe *i32
// DIAG: non_address_raw_pointer_cast_errors.k:[[@LINE-1]]:12: error [SC026E]: only a pointer or an integer can be cast to 'unsafe *i32'; 'Plain' is neither
}

fn real(f: f64) -> unsafe *i32 {
    return f as unsafe *i32
// DIAG: non_address_raw_pointer_cast_errors.k:[[@LINE-1]]:12: error [SC026E]: only a pointer or an integer can be cast to 'unsafe *i32'; 'f64' is neither
}

fn other(o: Other) -> unsafe *i32 {
    return o as unsafe *i32
// DIAG: non_address_raw_pointer_cast_errors.k:[[@LINE-1]]:12: error [SC026E]: only a pointer or an integer can be cast to 'unsafe *i32'; 'Other' is neither
}

fn pointee(b: Bytes) -> unsafe *const i32 {
    return b as unsafe *const i32
// DIAG: non_address_raw_pointer_cast_errors.k:[[@LINE-1]]:12: error [SC026E]: only a pointer or an integer can be cast to 'unsafe *const i32'; 'Bytes' is neither
}

fn <T> unbounded(x: T) -> unsafe *i32 {
    return x as unsafe *i32
// DIAG: non_address_raw_pointer_cast_errors.k:[[@LINE-1]]:12: error [SC026E]: only a pointer or an integer can be cast to 'unsafe *i32'; 'T' is neither
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
