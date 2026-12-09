// Shared by the virt run tests (no RUN line). A program with the prelude,
// built without --freestanding; the text goes out through crash!, which
// the runtime writes to the UART. -D picks what it does:
//   (none)  a vector far larger than the heap's static buffer, an f-string
//           and a static string, through crash!
//   RET     returns 7 from main
//   OOB     an index past the end of a vector: the runtime's own crash
//   TRAP    __builtin_trap: a CPU fault

static greeting: string = "static data is ready"

fn main() -> i32 {
    eval if defined!(RET) {
        return 7
    }

    eval if defined!(OOB) {
        var one: [i32]
        one.push(1)
        var at = one.size() + 249
        return one[at]
    }

    eval if defined!(TRAP) {
        __builtin_trap()
    }

    var v: [i32]
    for var i: i32 = 0; i < 100000; ++i {
        v.push(i * 3)
    }

    crash!(f"hello from kairo: {v.size()} items, last {v[v.size() - 1]}; {greeting}")
}
