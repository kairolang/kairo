// Two member specializations that both apply to one instance and argument
// list are an error of the check, with no code generated: two that fix the
// same arguments, or one that fixes the method's beside one that fixes the
// class's. One that fixes both resolves the second kind. The arguments are
// compared as types, whatever name spells them.

class <T> Same {
    fn <U> m(self) -> i32 { return 1 }
}

type Word = u8

extend Same<u8> {
    fn <> m<i32>(self) -> i32 { return 2 }
}

extend Same<Word> {
    fn <> m<i32>(self) -> i32 { return 3 }
    fn <> m<i64>(self) -> i32 { return 4 }
}

class <T> Cross {
    fn <U> m(self) -> i32 { return 1 }
}

extend <T> Cross<T> {
    fn <> m<i32>(self) -> i32 { return 2 }
}

extend Cross<u8> {
    fn <U> m(self) -> i32 { return 3 }
}

class <T> Resolved {
    fn <U> m(self) -> i32 { return 1 }
}

extend <T> Resolved<T> {
    fn <> m<i32>(self) -> i32 { return 2 }
}

extend Resolved<u8> {
    fn <U> m(self) -> i32 { return 3 }
}

extend Resolved<u8> {
    fn <> m<i32>(self) -> i32 { return 4 }
}

class Plain {
    fn <U> m(self) -> i32 { return 1 }
}

extend Plain {
    fn <> m<i32>(self) -> i32 { return 2 }
    fn <> m<i64>(self) -> i32 { return 3 }
}

extend Plain {
    fn <> m<i32>(self) -> i32 { return 4 }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: member_spec_overlap_check.k:18:{{[0-9]+}}: error [SC333E]: two specializations of 'm' both apply to one instance and argument list
// CHECK: member_spec_overlap_check.k:14:{{[0-9]+}}: note [SC333N]: the other specialization is here
// CHECK: member_spec_overlap_check.k:31:{{[0-9]+}}: error [SC333E]: two specializations of 'm' both apply to one instance and argument list
// CHECK: member_spec_overlap_check.k:27:{{[0-9]+}}: note [SC333N]: the other specialization is here
// CHECK: member_spec_overlap_check.k:60:{{[0-9]+}}: error [SC333E]: two specializations of 'm' both apply to one instance and argument list
// CHECK: member_spec_overlap_check.k:55:{{[0-9]+}}: note [SC333N]: the other specialization is here
