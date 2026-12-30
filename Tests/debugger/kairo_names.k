// The names debug info gives a Kairo program: types as Kairo writes them
// (`i32?`, `[i32]`, `{string: i32}`, `(i32, string)`), a record with its
// module path, a function by its Kairo path with no linkage name beside
// it, a member through its type, a closure through its function, and a
// local under the name the source gave it.
//
// kairo_names_lldb.k and kairo_names_gdb.k run the debuggers on this
// program.
enum <T> Parsed {
    Success { value: T, used: i32 },
    Failure { message: string, at: i32 },
    Empty,
}

enum Color { Red, Green, Blue }

struct Point {
    pub var x: f64
    pub var y: f64
}

extend Point {
    fn length(const self) -> f64 {
        return self.x + self.y
    }

    fn op +(self, other: Point) -> Point {
        return Point { x: self.x + other.x, y: self.y + other.y }
    }
}

class Circle {
    pub var r: f64 = 1.0

    fn area(const self) -> f64 {
        return self.r * self.r * 3.0
    }

    class Inner {
        pub var depth: i32 = 2
    }
}

class <T> Box {
    pub var item: T

    fn get(const self) -> T {
        return self.item
    }
}

module outer {
    module inner {
        pub fn deep(x: i32) -> i32 {
            return x * 2
        }
    }

    pub fn shallow(x: i32) -> i32 {
        return inner::deep(x) + 1
    }
}

fn <T> ident(x: T) -> T {
    return x
}

fn count_to(n: i32) -> yield i32 {
    for var i = 0; i < n; ++i {
        yield i
    }
}

fn mixed(xs: [i32;], n: usize, wide: u64, small: i16, p: *i32, raw: unsafe *i32, maybe: *i32?) -> usize {
    return n + (wide as usize) + (small as usize) + (*p as usize) + xs.size()
}

fn used_of(result: Parsed<f64>) -> i32 {
    match result {
        case .Success(var value, var used) {
            return used
        }
        case .Failure(const message, const at) {
            return at
        }
        case .Empty {
            return 0
        }
    }
}

fn main() -> i32 {
    var v_opt: i32? = 5
    var v_vec: [i32] = [1, 2, 3]
    var v_slice: [i32;] = v_vec
    var v_arr: [i32; 3] = [4, 5, 6]
    var v_map: {string: i32} = {"a": 1}
    var v_set: {i32} = {7, 8}
    var v_str: string = "hello"
    var v_tup = (1, "two")
    var v_int = 10
    var v_size: usize = 1
    var v_wide: u64 = 2
    var v_small: i16 = 4
    var v_ptr: *i32 = &v_int
    var v_raw: unsafe *i32 = unsafe &v_int
    var v_maybe: *i32? = &v_int
    var v_f32: f32 = 1.5
    var v_char: char = 'a'
    var v_byte: u8 = 7
    var v_flag = true
    var v_add = fn (y: i32) -> i32 { return v_int + y }
    var v_fn: fn(i32) -> i32 = v_add
    var v_parsed = Parsed<f64>::Success { value: 3.25, used: 4 }
    var v_color = Color::Green
    var v_circle = Circle()
    var v_inner = Circle::Inner()
    var v_box = Box<i32> { item: 3 }
    var v_boxed = Box<Circle> { item: Circle() }
    var v_circles: [Circle] = [Circle()]
    var v_point = Point { x: 1.0, y: 2.0 }
    var v_sum = v_point + v_point
    const v_twice = 4
    const v_twice = v_twice * 2
    var total = 0
    for step in count_to(3) {
        total += step
    }

    total += ident<i32>(4) + outer::shallow(2) + used_of(v_parsed) + v_fn(1)
    total += v_box.get() + v_inner.depth + v_twice + (v_opt ?? 0)
    total += (v_circle.area() + v_sum.length() + v_boxed.item.r) as i32
    total += v_arr[0] + v_map["a"] + v_tup.0 + (v_str.size() as i32) + (v_circles.size() as i32)
    total += mixed(v_slice, v_size, v_wide, v_small, v_ptr, v_raw, v_maybe) as i32
    total += (v_f32 as i32) + (v_byte as i32) + (v_set.size() as i32)
    if v_color == Color::Green && v_char == 'a' && v_flag {
        total += 1
    }

    return total
}

// --- lit wiring ---
// REQUIRES: dwarfdump
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %s -o %t.exe --cache-dir %t.cache
// RUN: %t.exe; test $? -eq 98
//
// Each local of main with the name of its type. The second `v_twice`
// rebinds the first: both carry the source's name.
// RUN: %dwarfdump --regex --name='^v_' %t.exe | grep -E 'DW_AT_(name|type)' | %FileCheck %s --check-prefix=VAR
// VAR:      DW_AT_name{{.*}}("v_opt")
// VAR-NEXT: DW_AT_type{{.*}} "i32?")
// VAR-NEXT: DW_AT_name{{.*}}("v_vec")
// VAR-NEXT: DW_AT_type{{.*}} "[i32]")
// VAR-NEXT: DW_AT_name{{.*}}("v_slice")
// VAR-NEXT: DW_AT_type{{.*}} "[i32;]")
// VAR-NEXT: DW_AT_name{{.*}}("v_arr")
// VAR-NEXT: DW_AT_type{{.*}} "[i32; 3]")
// VAR-NEXT: DW_AT_name{{.*}}("v_map")
// VAR-NEXT: DW_AT_type{{.*}} "{string: i32}")
// VAR-NEXT: DW_AT_name{{.*}}("v_set")
// VAR-NEXT: DW_AT_type{{.*}} "{i32}")
// VAR-NEXT: DW_AT_name{{.*}}("v_str")
// VAR-NEXT: DW_AT_type{{.*}} "string")
// VAR-NEXT: DW_AT_name{{.*}}("v_tup")
// VAR-NEXT: DW_AT_type{{.*}} "(i32, string)")
// VAR-NEXT: DW_AT_name{{.*}}("v_int")
// VAR-NEXT: DW_AT_type{{.*}} "i32")
// VAR-NEXT: DW_AT_name{{.*}}("v_size")
// VAR-NEXT: DW_AT_type{{.*}} "{{u64|unsigned long|usize}}")
// VAR-NEXT: DW_AT_name{{.*}}("v_wide")
// VAR-NEXT: DW_AT_type{{.*}} "u64")
// VAR-NEXT: DW_AT_name{{.*}}("v_small")
// VAR-NEXT: DW_AT_type{{.*}} "i16")
// VAR-NEXT: DW_AT_name{{.*}}("v_ptr")
// VAR-NEXT: DW_AT_type{{.*}} "*i32")
// VAR-NEXT: DW_AT_name{{.*}}("v_raw")
// VAR-NEXT: DW_AT_type{{.*}} "unsafe *i32")
// VAR-NEXT: DW_AT_name{{.*}}("v_maybe")
// VAR-NEXT: DW_AT_type{{.*}} "*i32?")
// VAR-NEXT: DW_AT_name{{.*}}("v_f32")
// VAR-NEXT: DW_AT_type{{.*}} "f32")
// VAR-NEXT: DW_AT_name{{.*}}("v_char")
// VAR-NEXT: DW_AT_type{{.*}} "char")
// VAR-NEXT: DW_AT_name{{.*}}("v_byte")
// VAR-NEXT: DW_AT_type{{.*}} "u8")
// VAR-NEXT: DW_AT_name{{.*}}("v_flag")
// VAR-NEXT: DW_AT_type{{.*}} "bool")
// VAR-NEXT: DW_AT_name{{.*}}("v_add")
// VAR-NEXT: DW_AT_type{{.*}} "fn (i32) -> i32")
// VAR-NEXT: DW_AT_name{{.*}}("v_fn")
// VAR-NEXT: DW_AT_type{{.*}} "fn (i32) -> i32")
// VAR-NEXT: DW_AT_name{{.*}}("v_parsed")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names::Parsed<f64>")
// VAR-NEXT: DW_AT_name{{.*}}("v_color")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names::Color")
// VAR-NEXT: DW_AT_name{{.*}}("v_circle")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names::Circle")
// VAR-NEXT: DW_AT_name{{.*}}("v_inner")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names::Circle::Inner")
// VAR-NEXT: DW_AT_name{{.*}}("v_box")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names::Box<i32>")
// VAR-NEXT: DW_AT_name{{.*}}("v_boxed")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names::Box<kairo_names::Circle>")
// VAR-NEXT: DW_AT_name{{.*}}("v_circles")
// VAR-NEXT: DW_AT_type{{.*}} "[kairo_names::Circle]")
// VAR-NEXT: DW_AT_name{{.*}}("v_point")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names::Point")
// VAR-NEXT: DW_AT_name{{.*}}("v_sum")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names::Point")
// VAR-NEXT: DW_AT_name{{.*}}("v_twice")
// VAR-NEXT: DW_AT_type{{.*}} "const i32")
// VAR-NEXT: DW_AT_name{{.*}}("v_twice")
// VAR-NEXT: DW_AT_type{{.*}} "const i32")
//
// A function is found under its Kairo path, and has no linkage name: a
// debugger would print that one, read as a C++ name, in the path's place.
// RUN: %dwarfdump --name='kairo_names::outer::inner::deep' --name='kairo_names::outer::shallow' --name='kairo_names::mixed' --name='kairo_names::ident<i32>' --name='kairo_names::count_to' --name='Circle::area' --name='Box<i32>::get' --name='Point::length' --name='Point::op +' --name='kairo_names::main::{closure#0}' --name='kairo_names::main::{for body#0}' %t.exe | grep -E 'DW_AT_(name|linkage_name)' | sort -u | %FileCheck %s --check-prefix=FN --implicit-check-not=DW_AT_linkage_name
// FN:      DW_AT_name{{.*}}("Box<i32>::get")
// FN-NEXT: DW_AT_name{{.*}}("Circle::area")
// FN-NEXT: DW_AT_name{{.*}}("Point::length")
// FN-NEXT: DW_AT_name{{.*}}("Point::op +")
// FN-NEXT: DW_AT_name{{.*}}("kairo_names::count_to")
// FN-NEXT: DW_AT_name{{.*}}("kairo_names::ident<i32>")
// FN-NEXT: DW_AT_name{{.*}}("kairo_names::main::{closure#0}")
// FN-NEXT: DW_AT_name{{.*}}("kairo_names::main::{for body#0}")
// FN-NEXT: DW_AT_name{{.*}}("kairo_names::mixed")
// FN-NEXT: DW_AT_name{{.*}}("kairo_names::outer::inner::deep")
// FN-NEXT: DW_AT_name{{.*}}("kairo_names::outer::shallow")
//
// An enum with payloads keeps its layout, a tag beside a union of the
// variants' payloads, under the variants' names.
// RUN: %dwarfdump --name='kairo_names::Parsed<f64>' -c %t.exe | grep -E 'DW_TAG_union_type|DW_AT_(name|type)' | %FileCheck %s --check-prefix=ADT
// ADT:      DW_AT_name{{.*}}("kairo_names::Parsed<f64>")
// ADT-NEXT: DW_AT_name{{.*}}("tag")
// ADT-NEXT: DW_AT_type{{.*}} "kairo_names::Parsed<f64>::{tag}")
// ADT:      DW_TAG_union_type
// ADT-NEXT: DW_AT_name{{.*}}("Success")
// ADT-NEXT: DW_AT_type{{.*}} "kairo_names::Parsed<f64>::Success")
// ADT-NEXT: DW_AT_name{{.*}}("Failure")
// ADT-NEXT: DW_AT_type{{.*}} "kairo_names::Parsed<f64>::Failure")
//
// RUN: %dwarfdump --name='kairo_names::Parsed<f64>::{tag}' -c %t.exe | grep DW_AT_name | %FileCheck %s --check-prefix=TAG
// TAG:      DW_AT_name{{.*}}("kairo_names::Parsed<f64>::{tag}")
// TAG-NEXT: DW_AT_name{{.*}}("Success")
// TAG-NEXT: DW_AT_name{{.*}}("Failure")
// TAG-NEXT: DW_AT_name{{.*}}("Empty")
//
// A nullable is the same shape: `Null` and `Value`.
// RUN: %dwarfdump --name='i32?' --name='i32?::{tag}' -c %t.exe | grep -E 'DW_TAG_(enumeration|structure|union)_type|DW_AT_(name|type)' | %FileCheck %s --check-prefix=OPT
// OPT:      DW_TAG_enumeration_type
// OPT-NEXT: DW_AT_type{{.*}} "u8")
// OPT-NEXT: DW_AT_name{{.*}}("i32?::{tag}")
// OPT-NEXT: DW_AT_name{{.*}}("Value")
// OPT-NEXT: DW_AT_name{{.*}}("Null")
// OPT:      DW_TAG_structure_type
// OPT-NEXT: DW_AT_name{{.*}}("i32?")
// OPT-NEXT: DW_AT_name{{.*}}("tag")
// OPT-NEXT: DW_AT_type{{.*}} "i32?::{tag}")
// OPT:      DW_TAG_union_type
// OPT-NEXT: DW_AT_name{{.*}}("Value")
// OPT-NEXT: DW_AT_type{{.*}} "i32?::Value")
//
// Nothing is left under the name the backend gave it.
// RUN: { %dwarfdump --name='Null<int>' --name='Vector<int>' --name='Slice<int>' --name='HashMap<builtin::string::string, int>' --name='Tuple2<int, builtin::string::string>' --name='Parsed<double>' --name='Box<int>' --name='Circle' %t.exe | grep -c DW_AT_name || true; } | %FileCheck %s --check-prefix=GONE
// GONE: {{^0$}}
