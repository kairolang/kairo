// A record temporary passed to a `const` parameter ahead of an argument with
// an effect is alive for the read through the returned pointer in a
// condition, on the right of `&&`, in a loop's condition and twice in one
// expression. The destructor poisons the value and counts itself: each
// temporary ends once, on every turn of the loop, and one whose operand
// never runs is never made.

var drops: i32 = 0
var made:  i32 = 0

struct Pair {
    var n: i32
}

class Box {
    pub var p: Pair
    fn Box(self, n: i32) {
        self.p.n = n
        made += 1
    }

    fn op finally(self) {
        self.p.n = -9
        drops += 1
    }
}

fn side() -> i32 {
    return 0
}

fn at(const b: Box, k: i32) -> unsafe *const Pair {
    return unsafe &b.p
}

fn main() -> i32 {
    unsafe {
        if (*at(Box(10), side())).n != 10 {
            return 1
        }

        if drops != 1 {
            return 2
        }

        var h = side() == 0 && (*at(Box(11), side())).n == 11
        if !h || drops != 2 {
            return 3
        }

        // the right operand never runs
        var none = side() == 1 && (*at(Box(12), side())).n == 12
        if none || made != 2 || drops != 2 {
            return 4
        }

        var i = 0
        while (*at(Box(i), side())).n < 4 && i < 9 {
            i += 1
        }

        // four turns and the test that ends the loop
        if i != 4 || made != 7 || drops != 7 {
            return 5
        }

        var two = (*at(Box(1), side())).n + (*at(Box(2), side())).n
        if two != 3 || made != 9 || drops != 9 {
            return 6
        }
    }

    return 17
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe; test $? -eq 17
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe; test $? -eq 17
