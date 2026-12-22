import std::io

// clang::basic named by its full path, with no import of it. Span and
// from_b are basic_b.k's, which is not the file the path resolves to first.
fn total(s: clang::basic::Span) -> i32 {
    return s.len + clang::basic::from_b()
}

fn main() -> i32 {
    io::println(f"{total(clang::basic::Span())}")
    return 0
}
