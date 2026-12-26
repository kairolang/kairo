// Allocates, then prints this program's own mappings: the shell it starts reads
// its parent's smaps.
ffi "c" import "stdlib.h"

fn main() -> i32 {
    var kept: [i64] = []
    for var i: i64 = 0; i < 100000; i += 1 {
        kept.push(i)
    }

    if system("cat /proc/$PPID/smaps") != 0 {
        return 1
    }

    if kept[99999] != 99999 {
        return 1
    }

    return 0
}
