// A repeat literal whose count only an instance knows: a move-only value is
// not copied into the elements, an instance of length 0 is refused where it
// is made, and a count that is not the array's own length, or an array that
// is no local, has no lowering yet.
class Conn {
    var id: i32 = 0
    fn Conn(self) { }
    @copy fn Conn(self, other: Self) = delete
}

fn <eval N: usize> copied() {
    var c            = Conn()
    var a: [Conn; N] = [c; N]
}

fn <eval N: usize> ones() -> u8 {
    var a: [u8; N] = [1; N]
    return a[0]
}

fn <eval N: usize, eval M: usize> other() {
    var a: [u8; N] = [1; M]
}

class <eval N: usize> Buf {
    var b: [u8; N] = [1; N]
    fn Buf(self) { }
}

fn main() -> i32 {
    other<2, 2>()
    return ones<2>() + ones<0>()
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: repeat_count_generic_errors.k:13:25: error [SC408E]: 'Conn' is not Copyable; '[x; n]' copies 'x' into each element
// CHECK: repeat_count_generic_errors.k:22:22: error [SC116E]: the repeat literal '[x; n]' is not yet supported
// CHECK: repeat_count_generic_errors.k:26:22: error [SC116E]: the repeat literal '[x; n]' is not yet supported
// CHECK: repeat_count_generic_errors.k:32:24: error [SC079E]: an array literal needs at least one element
