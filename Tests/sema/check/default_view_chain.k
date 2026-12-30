// A default that calls the next function twice with its default left out. Each
// default is judged once, and the last of them still views what the first makes. Judged again at
// every call, that would be 2 to the 40th judgements.

fn mk() -> [i32] {
    return [1, 2, 3]
}

class Kept {
    pub var s: [i32;]

    fn Kept(self, s: [i32;]) {
        self.s = s
    }
}

fn two(a: [i32;], b: [i32;]) -> [i32;] {
    if a.size() > 1 {
        return a
    }

    return b
}

fn v0(s: [i32;] = mk()) -> [i32;] {
    return s
}

fn v1(s: [i32;] = two(v0(), v0())) -> [i32;] {
    return s
}

fn v2(s: [i32;] = two(v1(), v1())) -> [i32;] {
    return s
}

fn v3(s: [i32;] = two(v2(), v2())) -> [i32;] {
    return s
}

fn v4(s: [i32;] = two(v3(), v3())) -> [i32;] {
    return s
}

fn v5(s: [i32;] = two(v4(), v4())) -> [i32;] {
    return s
}

fn v6(s: [i32;] = two(v5(), v5())) -> [i32;] {
    return s
}

fn v7(s: [i32;] = two(v6(), v6())) -> [i32;] {
    return s
}

fn v8(s: [i32;] = two(v7(), v7())) -> [i32;] {
    return s
}

fn v9(s: [i32;] = two(v8(), v8())) -> [i32;] {
    return s
}

fn v10(s: [i32;] = two(v9(), v9())) -> [i32;] {
    return s
}

fn v11(s: [i32;] = two(v10(), v10())) -> [i32;] {
    return s
}

fn v12(s: [i32;] = two(v11(), v11())) -> [i32;] {
    return s
}

fn v13(s: [i32;] = two(v12(), v12())) -> [i32;] {
    return s
}

fn v14(s: [i32;] = two(v13(), v13())) -> [i32;] {
    return s
}

fn v15(s: [i32;] = two(v14(), v14())) -> [i32;] {
    return s
}

fn v16(s: [i32;] = two(v15(), v15())) -> [i32;] {
    return s
}

fn v17(s: [i32;] = two(v16(), v16())) -> [i32;] {
    return s
}

fn v18(s: [i32;] = two(v17(), v17())) -> [i32;] {
    return s
}

fn v19(s: [i32;] = two(v18(), v18())) -> [i32;] {
    return s
}

fn v20(s: [i32;] = two(v19(), v19())) -> [i32;] {
    return s
}

fn v21(s: [i32;] = two(v20(), v20())) -> [i32;] {
    return s
}

fn v22(s: [i32;] = two(v21(), v21())) -> [i32;] {
    return s
}

fn v23(s: [i32;] = two(v22(), v22())) -> [i32;] {
    return s
}

fn v24(s: [i32;] = two(v23(), v23())) -> [i32;] {
    return s
}

fn v25(s: [i32;] = two(v24(), v24())) -> [i32;] {
    return s
}

fn v26(s: [i32;] = two(v25(), v25())) -> [i32;] {
    return s
}

fn v27(s: [i32;] = two(v26(), v26())) -> [i32;] {
    return s
}

fn v28(s: [i32;] = two(v27(), v27())) -> [i32;] {
    return s
}

fn v29(s: [i32;] = two(v28(), v28())) -> [i32;] {
    return s
}

fn v30(s: [i32;] = two(v29(), v29())) -> [i32;] {
    return s
}

fn v31(s: [i32;] = two(v30(), v30())) -> [i32;] {
    return s
}

fn v32(s: [i32;] = two(v31(), v31())) -> [i32;] {
    return s
}

fn v33(s: [i32;] = two(v32(), v32())) -> [i32;] {
    return s
}

fn v34(s: [i32;] = two(v33(), v33())) -> [i32;] {
    return s
}

fn v35(s: [i32;] = two(v34(), v34())) -> [i32;] {
    return s
}

fn v36(s: [i32;] = two(v35(), v35())) -> [i32;] {
    return s
}

fn v37(s: [i32;] = two(v36(), v36())) -> [i32;] {
    return s
}

fn v38(s: [i32;] = two(v37(), v37())) -> [i32;] {
    return s
}

fn v39(s: [i32;] = two(v38(), v38())) -> [i32;] {
    return s
}

fn v40(s: [i32;] = two(v39(), v39())) -> [i32;] {
    return s
}

fn main() -> i32 {
    var k = Kept(v40())
    return k.s.size() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: default_view_chain.k:190:18: error [SC484E]: a 'Kept' that borrows a temporary initializes 'k', but the temporary is destroyed at the end of the statement
