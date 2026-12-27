// sys::watch's portable cores, driven by tables on Linux: they carry the
// kqueue and FSEvents backends' logic, which has no runner here. The hash
// table (collisions, removal by backward shift, growth), the rename slots
// (eviction, expiry), the listing comparison (renames, swaps, chains,
// replacement by a rename, links, a large shuffled listing) and the
// settling of an FSEvents record's unordered flags.

import sys::handle
import sys::watch

fn say(const s: string) {
    try {
        handle::write(handle::stdout(), s.bytes())
        handle::write(handle::stdout(), b"\n")
    } catch e {
    }
}

fn main() -> i32 {
    // keys that share a home slot, removed between, and a table past growth
    say(f"table {watch::test_table([1, 2, 1, 1, 3, 1], 1)}")
    say(f"table {watch::test_table([16, 32, 48, 64, 80], 48)}")
    var many: [u64]
    for var i: u64 = 0; i < 1000; ++i {
        many.push(i % 37)
    }

    say(f"table {watch::test_table(many, 5)}")
    // nine halves: the oldest is evicted; expiry takes the oldest due
    say(f"pairs {watch::test_pairs([5, 6, 7, 8, 9, 10, 11, 12, 13], [0, 1, 2, 3, 4, 5, 6, 7, 8], [6, 0, 13, 99], 20000000)}")
    say(f"pairs {watch::test_pairs([1, 2], [0, 50000000], [0, 0, 0], 30000000)}")
    // listings
    say(f"compare {watch::test_compare("a:1 b:2 c:3", "a:1 d:2 c:4 e:5")}")
    say(f"compare {watch::test_compare("g:1 h:2", "g:2")}")
    say(f"compare {watch::test_compare("a:1 b:2", "b:1 a:2")}")
    say(f"compare {watch::test_compare("a:1 b:2 c:3", "b:1 c:2 d:3")}")
    say(f"compare {watch::test_compare("x:1 y:1", "x:1")}")
    say(f"compare {watch::test_compare("", "n:7")}")
    say(f"compare {watch::test_compare("n:7", "")}")
    // a shuffled listing of 3000 names, one renamed, one gone, one new
    var old = ""
    var cur = ""
    for var i: i32 = 0; i < 3000; ++i {
        const k = (i * 1777) % 3000
        old.push_string(f"f{k}:{k + 1} ")
        if k == 10 {
            cur.push_string(f"moved:{k + 1} ")
        } else if k != 20 {
            cur.push_string(f"f{k}:{k + 1} ")
        }
    }

    cur.push_string("new:9999")
    say(f"compare {watch::test_compare(old, cur)}")
    // FSEvents flags: unordered unions settled by whether the path exists
    say(f"settle {watch::test_settle("cr", true)} {watch::test_settle("cr", false)} {watch::test_settle("n", true)} {watch::test_settle("n", false)}")
    say(f"settle {watch::test_settle("cma", true)} {watch::test_settle("rm", false)} {watch::test_settle("s", true)} {watch::test_settle("R", true)} {watch::test_settle("M", false)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux || host-darwin
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -DKAIRO_SYS_TEST %s -o %t/cores.exe
// RUN: %t/cores.exe | %FileCheck %s
// CHECK: table 0,2
// CHECK-NEXT: table 2
// CHECK-NEXT: table 42,116,{{.*}},930
// CHECK-NEXT: pairs evict 5;6;7;13;0;
// CHECK-NEXT: pairs 1;0;0;
// CHECK-NEXT: compare b>d ~c +e
// CHECK-NEXT: compare h>g !g
// CHECK-NEXT: compare a>b b>a
// CHECK-NEXT: compare a>b b>c c>d
// CHECK-NEXT: compare -y
// CHECK-NEXT: compare +n
// CHECK-NEXT: compare -n
// CHECK-NEXT: compare f10>moved -f20 +new
// CHECK-NEXT: settle C D T F
// CHECK-NEXT: settle Cma D S X S
