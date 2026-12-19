// Shared by io_noos_type_check.k and io_freestanding.k: a program of the std root's
// println and std::io's print family.
import std
import std::io

fn main() {
    std::println("hi")
    io::print("a")
    io::eprintln("b")
    io::flush()
}
