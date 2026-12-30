import std::io

fn main() {
    var own: [string] = []
    for i in 0..3 {
        own.push("a string of the program, too long for a buffer in place")
    }

    io::println(f"{own.size()} {own[2].size()}")
}
