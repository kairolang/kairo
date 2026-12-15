// `@move` is checked against the parameter's type (functions-parameter-modes.mdx,
// "`@move` is checked"): on a copy-only class (a written `@copy` constructor, so
// no move) it is an error at the declaration, with a note at the class and a
// fix-it that removes the mode. A generic `T`, a move-only class, a class that
// writes no transfer constructor and a C++ class are accepted.
ffi "c++" import "<string>"

class Cp {
    pub var id: i32 = 0
    fn Cp(self, id: i32) { self.id = id }
    @copy fn Cp(self, const other: Self) { self.id = other.id }
}

class Mv {
    pub var id: i32 = 0
    fn Mv(self, id: i32) { self.id = id }
    @move fn Mv(self, other: Self) { self.id = other.id; other.id = 0 }
}

struct Plain {
    var a: i32 = 1
}

class Sink {
    fn Sink(self) = default
    fn take(self, @move c: Cp) -> i32 { return c.id }
}

fn bad_free(@move c: Cp) -> i32 { return c.id }

fn <T> generic_ok(@move x: T) -> i32 { return 0 }

fn move_class_ok(@move m: Mv) -> i32 { return m.id }

fn plain_ok(@move p: Plain) -> i32 { return p.a }

fn cxx_ok(@move s: cxx::std::string) -> usize { return s.size() }

fn caller() -> i32 {
    var a = Cp(1)
    var b = Cp(2)
    var m = Mv(3)
    var p = Plain()
    var s = Sink()
    return bad_free(a) + s.take(b) + generic_ok(Mv(4)) + move_class_ok(m) + plain_ok(p)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: move_param_copy_only.k:26:19: error [SC001E]: parameter 'c' cannot be '@move': 'Cp' is copy-only and has no move
// CHECK: move_param_copy_only.k:8:1: note [{{[A-Z0-9]+}}]: 'Cp' declares '@copy' and no '@move' constructor
// CHECK: move_param_copy_only.k:29:13: error [SC001E]: parameter 'c' cannot be '@move': 'Cp' is copy-only and has no move
// CHECK: move_param_copy_only.k:8:1: note [{{[A-Z0-9]+}}]: 'Cp' declares '@copy' and no '@move' constructor
//
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=FIX
// FIX: fix-it:"{{.*}}move_param_copy_only.k":{26:19-26:{{[0-9]+}}}:""
// FIX: fix-it:"{{.*}}move_param_copy_only.k":{29:13-29:{{[0-9]+}}}:""
