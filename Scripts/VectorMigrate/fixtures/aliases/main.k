// A slice does not follow its vector when that grows, so a call must give
// its callee no second name for the vector a slice parameter views.
//
// Each function reads `xs`, has `grow` push through `out`, and returns
// what `xs` holds then. The push is not written in the function itself, so
// only its calls say whether `xs` and `out` can be one vector. `spread` is
// always called with two vectors: `xs` becomes a slice. `mix` is called
// with one vector both ways, an argument on each line (the name is long
// so that the formatter keeps them apart), and `echo` with a vector and a
// local pointer to it: there `xs` sees the pushes, which only a reference
// does, so it stays one.

ffi "c++" import "vector"

fn grow(out: *cxx::std::vector<u32>, x: u32) {
    out->push_back(x)
}

fn spread(const xs: cxx::std::vector<u32>, out: *cxx::std::vector<u32>) -> usize {
    var n = xs.size()
    for var i: usize = 0; i < n; ++i {
        grow(out, xs[i] + 1)
    }

    return xs.size()
}

fn mix(const xs: cxx::std::vector<u32>, out: *cxx::std::vector<u32>) -> usize {
    var n = xs.size()
    for var i: usize = 0; i < n; ++i {
        grow(out, 7)
    }

    return xs.size()
}

fn echo(const xs: cxx::std::vector<u32>, out: *cxx::std::vector<u32>) -> usize {
    var n = xs.size()
    for var i: usize = 0; i < n; ++i {
        grow(out, 9)
    }

    return xs.size()
}

fn pair() -> cxx::std::vector<u32> {
    var out = cxx::std::vector<u32>()
    out.push_back(1)
    out.push_back(2)
    return out
}

pub fn main() -> i32 {
    var a     = pair()
    var b     = cxx::std::vector<u32>()
    var apart = spread(a, &b)

    var one_vector_that_is_read_and_grown_under_two_names = pair()
    var same = mix(
        one_vector_that_is_read_and_grown_under_two_names,
        &one_vector_that_is_read_and_grown_under_two_names,
    )

    var w = cxx::std::vector<u32>()
    w.push_back(3)
    var *p    = &w
    var named = echo(w, p)

    if apart == 2 && b.size() == 2 && same == 4 && named == 2 {
        return 0
    }

    return 1
}
