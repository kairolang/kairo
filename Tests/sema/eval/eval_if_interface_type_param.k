// An `eval if` in a generic interface or extension body whose condition
// reads the declaration's own type parameter is SC132E. An extension is
// pointed at the `requires` clause that selects a member set; an interface
// gets no note, having no partial specializations, and is not also
// reported as requiring nothing (SC165E): its branch's members are unknown.

interface <T> OnParam {
    eval if sizeof(T) == 4 {
        fn f(self) -> i32
    }
}

class <T> Cell { var v: T }

extend <T> Cell<T> {
    eval if sizeof(T) == 4 {
        fn get(self) -> i32 { return 1 }
    }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="note ["
// CHECK: eval_if_interface_type_param.k:8:13: error [SC132E]: a declaration-scope 'eval if' cannot depend on a type parameter; select a type instead
// CHECK: eval_if_interface_type_param.k:16:13: error [SC132E]: a declaration-scope 'eval if' cannot depend on a type parameter; select a type instead
// CHECK: eval_if_interface_type_param.k:15:12: note [SC132N]: declare 'extend <T> ... requires <condition>' once per member set: each an extension whose body holds that set
