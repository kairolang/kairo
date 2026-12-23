// The loop variable of a range inside an array's extent indexes the array
// with no bounds check while every use of the variable in the body takes a
// copy of its value.

ffi "c++" import "cstdlib"

import std::io::println

struct P { var v: i32 }

class <T> Box {
    pub var v: T

    fn Box(self, x: T) {
        self.v = x
    }

    fn put(self, x: T) {
        self.v = x
    }
}

enum E { A { v: i32 }, B }

fn value(x: i32) -> i32 {
    return x
}

fn fixed(const x: i32) -> i32 {
    return x
}

fn named(a: i32, b: i32 = 3) -> i32 {
    return a * b
}

fn <T> same(x: T) -> T {
    return x
}

fn plain_sum(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += (*xs)[i]
    }

    return s
}

fn copy(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        (*out)[i] = (*xs)[i]
    }

    return s
}

fn by_value(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += value(i) + (*xs)[i]
    }

    return s
}

fn by_const(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += fixed(i) + (*xs)[i]
    }

    return s
}

fn named(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += named(b: i, a: 1) + (*xs)[i]
    }

    return s
}

fn indexed_call(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += value((*xs)[i])
    }

    return s
}

fn generic_call(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += same(i) + (*xs)[i]
    }

    return s
}

fn formatted(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        println(f"{i} {i:04}")
        s += (*xs)[i]
    }

    return s
}

fn cast(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += (i as i64) as i32 + (*xs)[i]
    }

    return s
}

fn matched(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        match i {
            case 0     { s += 1 }
            case var w { s += w }
        }

        s += (*xs)[i]
    }

    return s
}

fn match_value(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += match (*xs)[i] { case 1 => i default => 0 }
        s += (*xs)[i]
    }

    return s
}

fn if_value(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += if i == 2 => i else => 3
        s += (*xs)[i]
    }

    return s
}

fn closure(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var c = fn (y: i32) -> i32 { return y + i }
        s += c(i) + (*xs)[i]
    }

    return s
}

fn copied_capture(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var c = fn ()|i| -> i32 { return i + 1 }
        s += c() + (*xs)[i]
    }

    return s
}

fn function_value(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var g = value
        s += g(i) + (*xs)[i]
    }

    return s
}

fn nested(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        for j in 0..4 {
            s += (*xs)[i] * (*xs)[j] + i * j
        }
    }

    return s
}

fn nested_range(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        for j in i..4 {
            s += j
        }

        s += (*xs)[i]
    }

    return s
}

fn pushed(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s        = 0
    var v: [i32] = [1, 2]
    for i in 0..4 {
        v.push(i)
        s += (*xs)[i]
    }

    return s
}

fn map_value(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s             = 0
    var m: {i32: i32} = {1: 2}
    for i in 0..4 {
        m[(*xs)[i]] = i
    }

    return s
}

fn box_method(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    var b = Box<i32>(0)
    for i in 0..4 {
        b.put(i)
        s += (*xs)[i]
    }

    return s
}

fn field(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var p = P { v: i }
        s += p.v + (*xs)[i]
    }

    return s
}

fn payload(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var e = E::A { v: i }
        s += (*xs)[i]
    }

    return s
}

fn tuple(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var t = (i, 1)
        s += t.0 + (*xs)[i]
    }

    return s
}

fn list(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var l: [i32; 2] = [i, i]
        s += l[0] + (*xs)[i]
    }

    return s
}

fn nullable(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var n: i32? = i
        s += (*xs)[i]
    }

    return s
}

fn coalesced(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s       = 0
    var a: i32? = null
    var b: i32? = null
    for i in 0..4 {
        s += (a ?? i) + (a ?? b ?? i) + (*xs)[i]
    }

    return s
}

fn copy_written(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var j = i
        j += 100
        s += (*xs)[i]
    }

    return s
}

fn shifted(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += (1 << i) + (*xs)[i]
    }

    return s
}

fn asserted(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        assert i < 4, "in range"
        s += (*xs)[i]
    }

    return s
}

fn cxx_value(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += cxx::std::abs(i) + (*xs)[i]
    }

    return s
}

fn returned(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        if (*xs)[i] == 3 {
            return i
        }
    }

    return s
}

fn float_cast(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += (i as f64 * 0.5) as i32 + (*xs)[i]
    }

    return s
}

fn negated(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += -i + ~i + (*xs)[i]
    }

    return s
}

fn written(xs: *const [i32; 4], out: *[i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        i += 1
        s += (*xs)[i]
    }

    return s
}

fn main() -> i32 {
    var xs:  [i32; 4] = [1, 2, 3, 4]
    var out: [i32; 4] = [0, 0, 0, 0]
    var s             = 0
    s += plain_sum(&xs, &out)
    s += copy(&xs, &out)
    s += by_value(&xs, &out)
    s += by_const(&xs, &out)
    s += named(&xs, &out)
    s += indexed_call(&xs, &out)
    s += generic_call(&xs, &out)
    s += formatted(&xs, &out)
    s += cast(&xs, &out)
    s += matched(&xs, &out)
    s += match_value(&xs, &out)
    s += if_value(&xs, &out)
    s += closure(&xs, &out)
    s += copied_capture(&xs, &out)
    s += function_value(&xs, &out)
    s += nested(&xs, &out)
    s += nested_range(&xs, &out)
    s += pushed(&xs, &out)
    s += map_value(&xs, &out)
    s += box_method(&xs, &out)
    s += field(&xs, &out)
    s += payload(&xs, &out)
    s += tuple(&xs, &out)
    s += list(&xs, &out)
    s += nullable(&xs, &out)
    s += coalesced(&xs, &out)
    s += copy_written(&xs, &out)
    s += shifted(&xs, &out)
    s += asserted(&xs, &out)
    s += cxx_value(&xs, &out)
    s += returned(&xs, &out)
    s += float_cast(&xs, &out)
    s += negated(&xs, &out)
    return if s == 0 => 1 else => 0
}

// --- lit wiring ---
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s
// CHECK-LABEL: signed int plain_sum({{.*}} noexcept {
// CHECK-NOT: __kairo_ix(
// CHECK-LABEL: signed int written({{.*}} noexcept {
// CHECK: [ ::__kairo_ix(i, 4)]
