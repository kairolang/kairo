// A method that returns a view of a vector or an array its receiver owns
// (`return self.items` as `[T;]`) borrows the receiver (collections.mdx,
// How long a slice literal's storage lives). Called on a temporary, the
// view dangles once the statement ends; called on a local, it dangles once
// the local's block ends. An error at the kept view with a note at what
// it borrows. Using the view inside the statement, or keeping the
// receiver in a `var` that outlives the view, is fine.

class Box {
    pub var items: [i32]
    pub var fixed: [i32; 2] = [7, 8]

    fn view(self) -> [i32;] {
        return self.items
    }

    fn view_via(const self) -> [const i32;] {
        var t: [const i32;] = self.items
        return t
    }

    fn fixed_view(self) -> [i32;] {
        return self.fixed
    }
}

fn mk_box() -> Box {
    var b = Box()
    b.items = [4, 5]
    return b
}

fn first(xs: [i32;]) -> i32 {
    return xs[0]
}

fn leak() -> [i32;] {
    var b = mk_box()
    return b.view()
}

fn main() -> i32 {
    var s = mk_box().view()
    var c = mk_box().view_via()
    var f = mk_box().fixed_view()
    var b = mk_box()
    s = b.view()
    s = mk_box().view()
    var n  = first(mk_box().view())
    var ok = b.view()
    return n + ok[0] + s[0] + c[0] + f[0]
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: view_of_temp_receiver.k:39:12: error [SC001E]: a slice that borrows 'b' is returned from the function, but 'b' is destroyed at the end of its block
// CHECK-NEXT: view_of_temp_receiver.k:39:12: note [I900N]: the slice borrows 'b' here
// CHECK: view_of_temp_receiver.k:43:13: error [SC001E]: a slice that borrows a temporary initializes 's', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: view_of_temp_receiver.k:43:13: note [I900N]: the slice borrows this temporary
// CHECK: view_of_temp_receiver.k:44:13: error [SC001E]: a slice that borrows a temporary initializes 'c', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: view_of_temp_receiver.k:44:13: note [I900N]: the slice borrows this temporary
// CHECK: view_of_temp_receiver.k:45:13: error [SC001E]: a slice that borrows a temporary initializes 'f', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: view_of_temp_receiver.k:45:13: note [I900N]: the slice borrows this temporary
// CHECK: view_of_temp_receiver.k:48:9: error [SC001E]: a slice that borrows a temporary is assigned, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: view_of_temp_receiver.k:48:9: note [I900N]: the slice borrows this temporary
