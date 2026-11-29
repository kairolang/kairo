// A position given as an iterator is an index on a Kairo vector.
//
// `v.insert(v.cbegin() + i, x)` is insert(i, x), `v.erase(v.cbegin() + i)`
// is remove(i), and a sort of the whole vector with no comparator is
// v.sort() (`build`). So is a sort by a function that is `<` on two
// strings or two numbers (`natural`: `u32_less`, with an argument on
// each line). A sort with any other comparator stays as it is, and its
// vector with it: a Kairo sort_by takes a function that returns an
// Ordering, which a person writes (`down`).

ffi "c++" import "vector"
ffi "c++" import "algorithm"

fn build() -> cxx::std::vector<u32> {
    var v = cxx::std::vector<u32>()
    v.push_back(5)
    v.push_back(1)
    v.push_back(4)
    v.insert(v.cbegin() + (1 as isize), 9)
    v.insert(v.cbegin(), 7)
    var at: usize = 2
    v.erase(v.cbegin() + (at as isize))
    cxx::std::sort(v.begin(), v.end())
    return v
}

fn u32_less(const a: u32, const b: u32) -> bool {
    return a < b
}

fn natural() -> cxx::std::vector<u32> {
    var numbers_in_the_order_they_were_given = cxx::std::vector<u32>()
    numbers_in_the_order_they_were_given.push_back(2)
    numbers_in_the_order_they_were_given.push_back(1)
    cxx::std::sort(
        numbers_in_the_order_they_were_given.begin(),
        numbers_in_the_order_they_were_given.end(),
        u32_less,
    )

    return numbers_in_the_order_they_were_given
}

fn before(a: u32, b: u32) -> bool {
    return a > b
}

fn down() -> cxx::std::vector<u32> {
    var d = cxx::std::vector<u32>()
    d.push_back(1)
    d.push_back(3)
    cxx::std::sort(d.begin(), d.end(), before)
    return d
}

pub fn main() -> i32 {
    var v = build()
    var d = down()
    var n = natural()
    if v.size() == 4 && v[0] == 1 && v[1] == 4 && v[3] == 7 && d[0] == 3 && n[0] == 1 {
        return 0
    }

    return 1
}
