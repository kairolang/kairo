// A method call on a range subscript of a container that declares both `op []`
// and `op []=` types the subscript as its place form until the method is
// known. A method that only reads moves the subscript to its read form,
// `[const T;]`, a specialization of `Slice` whose members the backend
// resolves: the call must name that specialization's member, as the
// backend does, and a method that writes keeps the place form.
import std::io

class <T> Holder {
    var p: *T?

    fn Holder(self) {
        self.p = null
    }

    fn op [] (const self, i: usize) -> [const T;] {
        return Slice<const T>()
    }

    fn op []= (self, i: usize) -> [T;] {
        return Slice<T>()
    }
}

fn <T> window_len(const v: [T]) -> usize {
    return v[1..].size()
}

fn main() -> i32 {
    var a: [(i32, string); 3] = [(1, "a"), (2, "b"), (3, "c")]
    var v: [i32]              = [3, 1, 2]
    var h                     = Holder<i32>()
    io::println(
        f"{a[0..].size()} {a[1..].size()} {a[..2].size()} {a[0..3].size()}",
    )

    io::println(f"{v[0..].size()} {v[2..].size()} {window_len(v)}")
    io::println(f"{h[0].size()}")
    v[0..].reverse()
    io::println(f"{v[0]} {v[1]} {v[2]}")
    return 0
}

// --- lit wiring ---
// XFAIL until a read-only method called on a range subscript binds the read
// form's member (Sema still binds the primary Slice<T>::size). When it
// XPASSes, delete the XFAIL.
// XFAIL: *
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=AGREE --allow-empty
// AGREE-NOT: I012W
// AGREE-NOT: error [

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      3 2 2 3
// OUT-NEXT: 3 1 2
// OUT-NEXT: 0
// OUT-NEXT: 2 1 3
