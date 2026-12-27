// The pairs of member_spec_one_type.k that hang on the size types: on Darwin
// `usize` and `u64` are two types, so both specializations stand
// REQUIRES: host-darwin || sysroot-arm64-macosx

class <T> G {
    fn <U> m(self) -> i32 { return 1 }
}

extend G<u8> {
    fn <> m<usize>(self) -> i32 { return 2 }
}

extend G<u8> {
    fn <> m<u64>(self) -> i32 { return 3 }
}

extend G<u8> {
    fn <> m<isize>(self) -> i32 { return 4 }
    fn <> m<i64>(self) -> i32 { return 5 }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only --target=arm64-apple-macosx 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: error [
