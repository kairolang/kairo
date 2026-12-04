// Functions one macro invocation declares, overloads of one name among
// them. All of them are written at the invocation, so the Sema agreement
// check tells them apart by name and, among the overloads, by rank. A
// call bound right agrees; a call clang bound to another function of the
// same invocation is a finding. A finding names the function Kairo chose
// by its own name, and a repair goes to that function, not to the first
// one the invocation declares (`head`, same type as `last`).
//
// The hidden --test-sema-agreement-swap=from:to tells the check that
// Kairo bound every call of `from` to the first function named `to` in
// its scope; `pick:pick` thus moves `pick(2)` to `pick(x: bool)`.

import std::io::println

macro over!(n) {
    fn head(x: i32) -> i32 { return 5 }
    fn n(x: bool) -> i32 { return 1 }
    fn n(x: i32) -> i32 { return 2 }
    fn tail(x: i32) -> i32 { return 3 }
    fn last(x: i32) -> i32 { return 4 }
}

over!(pick)

fn plain(x: i32) -> i32 { return 9 }

fn main() -> i32 {
    println(f"{pick(true)} {pick(2)} {tail(3)} {plain(4)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang

// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=AGREES --allow-empty
// AGREES-NOT: I012W
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 1 2 3 9

// One overload for the other: same name, told apart by rank.
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d --test-sema-agreement-swap=pick:pick 2>&1 | %FileCheck %s --check-prefix=RANK
// RANK: macro_sibling_overloads.k:28:29: warning [I012W]: internal: clang resolved this call to '{{.*}}pick(int)', but Kairo's Sema chose 'pick'
// RANK-NOT: I012W
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines

// Another name of the same invocation.
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d --test-sema-agreement-swap=tail:pick 2>&1 | %FileCheck %s --check-prefix=NAME
// NAME: macro_sibling_overloads.k:28:39: warning [I012W]: internal: clang resolved this call to '{{.*}}tail(int)', but Kairo's Sema chose 'pick'
// NAME-NOT: I012W
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines

// Same type: the call is re-pointed at the function Kairo chose, which
// the run shows.
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d --test-sema-agreement-swap=tail:last 2>&1 | %FileCheck %s --check-prefix=REPAIR
// REPAIR: macro_sibling_overloads.k:28:39: warning [I012W]: internal: clang resolved this call to '{{.*}}tail(int)', but Kairo's Sema chose 'last'
// REPAIR-NOT: I012W
// RUN: %t.exe | %FileCheck %s --check-prefix=REPAIRED --match-full-lines
// REPAIRED: 1 2 4 9

// clang's callee is an ordinary function, Kairo chose a macro's: the
// repair goes to `last`, not to `head`, the invocation's first function.
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d --test-sema-agreement-swap=plain:last 2>&1 | %FileCheck %s --check-prefix=PLAIN
// PLAIN: macro_sibling_overloads.k:28:49: warning [I012W]: internal: clang resolved this call to '{{.*}}plain(int)', but Kairo's Sema chose 'last'
// PLAIN-NOT: I012W
// RUN: %t.exe | %FileCheck %s --check-prefix=PLAINED --match-full-lines
// PLAINED: 1 2 3 4
