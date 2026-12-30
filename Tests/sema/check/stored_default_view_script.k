// A variable at the top level of a script has static storage: a function or a
// constructor that runs before its first assignment may read it. So one whose
// default keeps a view of a temporary is an error where it is declared, and the
// value belongs in the declaration.

fn mk() -> string {
    var n = 1
    return f" text {n} "
}

class Kept {
    pub var s: string

    fn Kept(self, s: string = mk().trim()) {
        self.s = s
    }
}

class Plain {
    pub var k: Kept
}

var later: Plain
later = Plain { k: Kept("later") }

var at_once = Plain { k: Kept("at once") }

fn in_a_function() -> usize {
    var a: Plain
    a = Plain { k: Kept("a") }
    return a.k.s.size()
}

var n = later.k.s.size() + at_once.k.s.size() + in_a_function()

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="on a path"
// CHECK-DAG: stored_default_view_script.k:23:5: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: note [{{.*}}]: give 'later' its value where it is declared
