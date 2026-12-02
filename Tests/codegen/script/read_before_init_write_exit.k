// What a direct call from main must not be reported for. A function that
// only assigns a deferred script variable (`reset`, `seed`) reads nothing of
// it. A read that follows a call that never returns (`-> !` in `stop_then`,
// C's `exit` in `exit_then`, one on a branch in `checked`) is not reached
// on every path. The reads that are reached on every path still are
// (`show`, `bump`, and the read in main).

ffi "c" import "stdlib.h"

import std::io::println

fn load() -> i32 { return 1 }
fn die() -> ! { while true { } }
fn reset() { count = 7 }
fn seed(n: i32) { count = (n + 1) }
fn stop_then() {
    die()
    println(f"{count}")
}
fn exit_then() {
    exit(1)
    println(f"{count}")
}
fn checked(ok: bool) {
    if !ok { die() }
    println(f"{count}")
}
fn show() { println(f"{count}") }
fn bump() { count = count + 1 }

reset()
seed(2)
stop_then()
exit_then()
checked(true)
show()
bump()
println(f"{count}")
var count = load()

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
// DIAG:      read_before_init_write_exit.k:36:1: error [SC236E]: 'show' reads script variable 'count' before the line that gives it a value has run
// DIAG-NEXT: read_before_init_write_exit.k:28:24: note [SC236N]: 'show' reads 'count' here
// DIAG-NEXT: read_before_init_write_exit.k:39:1: note [SC236N]: 'count' is given its value here, later
// DIAG:      read_before_init_write_exit.k:37:1: error [SC236E]: 'bump' reads script variable 'count' before the line that gives it a value has run
// DIAG-NEXT: read_before_init_write_exit.k:29:21: note [SC236N]: 'bump' reads 'count' here
// DIAG-NEXT: read_before_init_write_exit.k:39:1: note [SC236N]: 'count' is given its value here, later
// DIAG:      read_before_init_write_exit.k:38:12: error [SC236E]: script variable 'count' is read before the line that gives it a value has run
// DIAG-NEXT: read_before_init_write_exit.k:39:1: note [SC236N]: 'count' is given its value here
