// A generic eval fn whose parameter is bounded and whose body compares with
// the bound's operator, called with no generic argument where a value is
// computed: the arguments are deduced and the call is run.

eval fn <T impl Ord> bigger(a: T, b: T) -> T {
    if a > b {
        return a
    }

    return b
}

struct <eval N: usize> Buf {
    pub var a: [u8; N]
}

fn main() -> i32 {
    var b: Buf<bigger(3 as usize, 5 as usize)>
    var c: [u8; bigger(2 as usize, 4 as usize)]
    if sizeof(b) != 5 || c.size() != 4 {
        return 1
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
