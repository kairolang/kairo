// A class's pack expanded again after an expansion of it: at an instance with
// an element that cannot be copied the first one moved it, reported as for a
// function's own pack. An instance whose elements all copy is fine.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

fn <...E> count(...xs: E) -> i32 {
    var n = 0
    for x in xs {
        n += 1
    }

    return n
}

fn <...E> own(...xs: E) -> i32 {
    return count(xs...) + count(xs...)
}

class <...E> Row {
    fn add(self, ...xs: E) -> i32 {
        return count(xs...)
    }

    fn twice(self, ...xs: E) -> i32 {
        return self.add(xs...) + self.add(xs...)
    }
}

class <K, ...E> Keyed {
    static fn looped(...xs: E) -> i32 {
        var n = 0
        for var i = 0; i < 2; ++i {
            n += count(xs...)
        }

        return n
    }
}

fn main() -> i32 {
    // CHECK: class_pack_reread.k:[[@LINE+1]]:{{[0-9]+}}: error [SC052E]: 'xs' is used after being moved in 'own<string>'
    var f = own("a")
    var a = Row<i32, i64>()
    // CHECK: class_pack_reread.k:[[@LINE+3]]:{{[0-9]+}}: error [SC052E]: 'xs' is used after being moved in 'Row<i32, string>': 'string' cannot be copied, so the transfer moves it
    // CHECK-NEXT: class_pack_reread.k:25:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'xs' was moved here, as a 'string'
    // CHECK-NEXT: class_pack_reread.k:25:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: and used again here
    var b = Row<i32, string>()
    // the key is no element of the pack
    var n = Keyed<string, i32>::looped(1)
    // CHECK: class_pack_reread.k:[[@LINE+1]]:{{[0-9]+}}: error [SC052E]: 'xs' is used after being moved in 'Keyed<i32, string>'
    var m = Keyed<i32, string>::looped("a")
    return f + a.twice(1, 2) + b.twice(1, "a") + n + m
}
