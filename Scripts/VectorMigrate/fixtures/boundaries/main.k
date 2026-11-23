// The uses that keep a vector as it is. A C++ function that takes it by
// reference, iterators handed to a C++ algorithm, and an element that
// cannot be moved keep the C++ type (KEEP). An iterator or the address
// of an element held in Kairo code, and cxx::std::move, have no certain
// translation (MANUAL). Only `plain` converts.

ffi "c++" import "vector"
ffi "c++" import "algorithm"
ffi "c++" import "utility"
ffi "c++" import "fill.hh"

pub fn main() -> i32 {
    var squares = cxx::std::vector<u32>()
    fill_squares(&squares, 4)

    var sorted = cxx::std::vector<u32>()
    sorted.push_back(3)
    sorted.push_back(1)
    cxx::std::sort(sorted.begin(), sorted.end())

    var walked = cxx::std::vector<u32>()
    walked.push_back(5)
    var it = walked.begin()

    var source = cxx::std::vector<u32>()
    source.push_back(8)
    var taken = cxx::std::move(source)

    var counters = cxx::std::vector<Counter<u32>>(2)
    counters[0].store(7)

    var held = cxx::std::vector<u32>()
    held.push_back(6)
    var *slot = &held[0]

    var plain = cxx::std::vector<u32>()
    plain.push_back(2)

    var ok = squares.size() == 4
        && sorted[0] == 1
        && *it == 5
        && taken.size() == 1
        && counters[0].load() == 7
        && *slot == 6
        && plain.size() == 1
    if ok {
        return 0
    }

    return 1
}
