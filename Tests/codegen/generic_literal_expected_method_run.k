import std::io::*

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

fn <T> mk(x: T) -> Box<T> { return Box<T>(x) }
fn <T> width(b: Box<T>) -> usize = sizeof T

class Bag {
    pub var items: [Box<f64>]
    pub fn Bag(self) { }
    pub fn add_written(self, b: Box<f64>) { self.items.push(b) }
    pub fn add_inferred(self) { self.items.push(Box(5)) }
    pub fn add_arg_written(self) { self.add_written(Box<f64>(6)) }
    pub fn add_arg_inferred(self) { self.add_written(Box(7)) }
}

class <T> Stack {
    pub var items: [T]
    pub fn Stack(self) { }
    pub fn put(self, x: T) { self.items.push(x) }
    pub fn put2(self, n: i32, x: T) { self.items.push(x) }
}

fn take(b: Box<i64>) -> i64 = (b.v) + (width(b) as i64)

fn main() -> i32 {
    var bs: [Box<f64>]
    bs.push(Box<f64>(1))
    bs.push(Box(2))
    bs.insert(0, Box<f64>(3))
    bs.insert(0, Box(4))
    println(f"{bs.size()} {width(bs[0])} {bs[0].v as i32} {bs[1].v as i32} {bs[2].v as i32} {bs[3].v as i32}")

    var bag = Bag()
    bag.add_inferred()
    bag.add_arg_written()
    bag.add_arg_inferred()
    bag.items.push(Box<f64>(8))
    bag.items.push(Box(9))
    println(f"{bag.items.size()} {width(bag.items[0])} {bag.items[0].v as i32} {bag.items[1].v as i32} {bag.items[2].v as i32} {bag.items[3].v as i32} {bag.items[4].v as i32}")

    var p: *[Box<f64>] = &bs
    p->push(Box<f64>(10))
    p->push(Box(11))
    println(f"{p->size()} {width((*p)[4])} {(*p)[4].v as i32} {(*p)[5].v as i32}")

    var st: Stack<Box<f64>>
    st.put(Box<f64>(12))
    st.put(Box(13))
    st.put2(1, Box<f64>(14))
    st.put2(1, Box(15))
    println(f"{st.items.size()} {width(st.items[1])} {st.items[0].v as i32} {st.items[1].v as i32} {st.items[2].v as i32} {st.items[3].v as i32}")

    var m: {i32: Box<f64>}
    m.insert(1, Box<f64>(16))
    m.insert(2, Box(17))
    println(f"{m.size()} {width(m[1])} {m[1].v as i32} {m[2].v as i32}")

    println(f"{take(mk<i64>(18))} {take(mk(19))} {take(Box<i64>(20))} {take(Box(21))}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}4 8 4 3 1 2{{$}}
// CHECK-NEXT: {{^}}5 8 5 6 7 8 9{{$}}
// CHECK-NEXT: {{^}}6 8 10 11{{$}}
// CHECK-NEXT: {{^}}4 8 12 13 14 15{{$}}
// CHECK-NEXT: {{^}}2 8 16 17{{$}}
// CHECK-NEXT: {{^}}26 27 28 29{{$}}
