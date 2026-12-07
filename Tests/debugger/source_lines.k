// Debug info puts each definition on its own line, each row of the line
// table on the statement or declaration it implements, and the members the
// compiler writes for an enum with payloads on the enum's lines. A comment
// line gets no row.

enum <T> Outcome {
    Parsed { value: T, used: i32 },
    Failed { message: string, at: i32 },
    Empty,
}

// No row of the line table may land on these comment lines, however far
// the members written for Outcome run past the enum's own text.

struct Point {
    pub var x: f64
    pub var y: f64
}

extend Point {
    fn manhattan(const self) -> f64 {
        return self.x + self.y
    }
}

module outer {
    module inner {
        pub fn deep_double(x: i32) -> i32 {
            return x * 2
        }
    }

    pub fn shallow_inc(x: i32) -> i32 {
        return inner::deep_double(x) + 1
    }
}

fn <T> echo_back(x: T) -> T {
    return x
}

fn count_up(n: i32) -> yield i32 {
    for var i = 0; i < n; ++i {
        yield i
    }
}

fn pick_or(o: i32?) -> i32 {
    return o ?? -1
}

fn tally(result: Outcome<f64>) -> i32 {
    match result {
        case .Parsed(var value, var used) {
            return used
        } case .Failed(const message, const at) {
            return at
        } case .Empty {
            return 0
        }
    }
}

fn main() -> i32 {
    var opt:  i32?          = 5
    var none: i32?          = null
    var nums: [i32]         = [1, 2, 3]
    var ages: {string: i32} = {"a": 1}
    var pair                = (1, "two")
    var x                   = 10
    var add_x               = fn (y: i32) -> i32 { return x + y }
    var out                 = Outcome<f64>::Parsed { value: 3.14, used: 4 }
    var p                   = Point { x: 1.0, y: 2.0 }
    var total               = 0
    for v in count_up(3) {
        total += v
    }

    total += pick_or(opt) + pick_or(none)
    total += echo_back<i32>(4)
    total += outer::shallow_inc(2)
    total += tally(out)
    total += add_x(1)
    total += p.manhattan() as i32
    total += nums[0] + ages["a"] + pair.0
    return total
}

// --- lit wiring -----------------------------------------------------------
// Every DW_AT_decl_line of each definition, deduplicated, is its own line:
// the declaration, the out-of-line definition and a generator's split
// clones alike. The enum's members all sit on the enum's first line.
//
// REQUIRES: dwarfdump
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %s -o %t.exe --cache-dir %t.cache
// RUN: %dwarfdump --regex --name='^(.*::)?~?Outcome(<.*>)?$' %t.exe | grep -o 'DW_AT_decl_line.*' | sort -u | %FileCheck %s --check-prefix=ENUM --implicit-check-not=DW_AT_decl_line
// RUN: %dwarfdump --regex --name='^(.*::)?manhattan$' %t.exe | grep -o 'DW_AT_decl_line.*' | sort -u | %FileCheck %s --check-prefix=METHOD --implicit-check-not=DW_AT_decl_line
// RUN: %dwarfdump --regex --name='^(.*::)?deep_double$' %t.exe | grep -o 'DW_AT_decl_line.*' | sort -u | %FileCheck %s --check-prefix=DEEP --implicit-check-not=DW_AT_decl_line
// RUN: %dwarfdump --regex --name='^(.*::)?shallow_inc$' %t.exe | grep -o 'DW_AT_decl_line.*' | sort -u | %FileCheck %s --check-prefix=SHALLOW --implicit-check-not=DW_AT_decl_line
// RUN: %dwarfdump --regex --name='^(.*::)?echo_back(<.*>)?$' %t.exe | grep -o 'DW_AT_decl_line.*' | sort -u | %FileCheck %s --check-prefix=GENERIC --implicit-check-not=DW_AT_decl_line
// RUN: %dwarfdump --regex --name='^(.*::)?count_up$' %t.exe | grep -o 'DW_AT_decl_line.*' | sort -u | %FileCheck %s --check-prefix=GENERATOR --implicit-check-not=DW_AT_decl_line
// RUN: %dwarfdump --regex --name='^(.*::)?pick_or$' %t.exe | grep -o 'DW_AT_decl_line.*' | sort -u | %FileCheck %s --check-prefix=NULLABLE --implicit-check-not=DW_AT_decl_line
// RUN: %dwarfdump --regex --name='^(.*::)?tally$' %t.exe | grep -o 'DW_AT_decl_line.*' | sort -u | %FileCheck %s --check-prefix=MATCH --implicit-check-not=DW_AT_decl_line
// RUN: %dwarfdump --regex --name='^(.*::)?main$' %t.exe | grep -o 'DW_AT_decl_line.*' | sort -u | %FileCheck %s --check-prefix=MAIN
// ENUM:      DW_AT_decl_line (6)
// METHOD:    DW_AT_decl_line (21)
// DEEP:      DW_AT_decl_line (28)
// SHALLOW:   DW_AT_decl_line (33)
// GENERIC:   DW_AT_decl_line (38)
// GENERATOR: DW_AT_decl_line (42)
// NULLABLE:  DW_AT_decl_line (48)
// MATCH:     DW_AT_decl_line (52)
// A debug-info C runtime (llvm-mingw's crtexewin.c on Windows arm64) declares main too, at its own line.
// MAIN:      DW_AT_decl_line (64)
