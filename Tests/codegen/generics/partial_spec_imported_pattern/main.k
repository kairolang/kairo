// A partial specialization whose pattern names a record from an imported
// module, ranked after this file: the partial's declaration must still come
// after the record's. The instance that fits the pattern takes the partial,
// the one that does not takes the primary.
import pair::Pair

class <T> Box {
    static fn tag() -> i32 {
        return 0
    }
}

class <T> Box<Pair<T, i32>> {
    static fn tag() -> i32 {
        return 1
    }
}

fn main() -> i32 {
    return Box<Pair<u8, i32>>::tag() * 10 + Box<Pair<u8, u8>>::tag()
}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 10
