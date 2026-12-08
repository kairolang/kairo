// Shared by the BIOS run tests (no RUN line). A program with the prelude,
// built without --freestanding; the text goes out through crash!, which
// the runtime writes to the serial port. -D picks what it does:
//   (none)  a vector far larger than the heap's static buffer, an f-string
//           and a static string
//   SMALL   the same with 1000 items, which fit in what 16-bit code reaches
//   OOB     an index past the end of a vector: the runtime's own crash
//   DE      a divide by zero in C (inputs/fault.c): #DE
//   UD      __builtin_trap, which is ud2: #UD

ffi "c" {
    fn fault_divide(n: i32) -> i32
}

static greeting: string = "static data is ready"

eval if defined!(SMALL) {
    eval COUNT: i32 = 1000
} else {
    eval COUNT: i32 = 100000
}

fn main() -> i32 {
    eval if defined!(OOB) {
        var one: [i32]
        one.push(1)
        var at = one.size() + 249
        return one[at]
    }

    eval if defined!(DE) {
        return unsafe fault_divide(1)
    }

    eval if defined!(UD) {
        __builtin_trap()
    }

    var v: [i32]
    for var i: i32 = 0; i < COUNT; ++i {
        v.push(i * 3)
    }

    crash!(f"hello from kairo: {v.size()} items, last {v[v.size() - 1]}; {greeting}")
}
