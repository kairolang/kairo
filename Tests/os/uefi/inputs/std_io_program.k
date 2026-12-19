// Shared by std_io_x86_64.k: the std::io writers on a UEFI application. Output goes to
// the console, stdout and stderr alike, in call order.
import std::io

fn main() {
    io::print("a")
    io::print("b")
    io::println("c")
    io::eprint("e1 ")
    io::eprintln("e2")
    io::println("")
    var n: i32 = 3
    io::print(f"n={n}\n")
    io::eprintln(f"err n={n}")
    io::flush()

    // longer than the stack page a short line is built in: two writes
    var big: string = ""
    for var i: i32 = 0; i < 5000; ++i {
        big.push('x')
    }

    io::println(big)
    io::println("end")
}
