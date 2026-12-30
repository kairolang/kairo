import std::io

ffi "c" fn show()

fn main() {
    var own: [string] = []
    for i in 0..3 {
        own.push("a string of the program, too long for a buffer in place")
    }

    show()
    io::println(f"{own.size()} {own[2].size()}")
}
