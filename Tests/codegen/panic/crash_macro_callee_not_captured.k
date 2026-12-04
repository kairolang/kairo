// The call `todo!` and `unreachable!` expand to reaches the builtin
// crash_with even where a user function or a local of that name is in
// scope: the message and a newline on stderr, then SIGABRT (134). The
// user's crash_with, which returns, is never called. The same holds for
// unreachable_unchecked! and a user __builtin_unreachable.

import std::io::println

// returns normally: taking the macro's call would end no path
fn crash_with(msg: string) {
    println(f"user crash_with: {msg}")
}

eval if defined!(UNCHECKED) {
    // a different shape: binding the expansion to it is SC021E
    fn __builtin_unreachable(code: i32) -> i32 {
        return code
    }
}

fn sign(x: i32) -> i32 {
    if x >= 0 {
        return 1
    }

    if x < 0 {
        return -1
    }

    unreachable_unchecked!
}

fn via_fn(stop: bool) -> i32 {
    if stop {
        unreachable!("unreachable beside a user fn")
    }

    todo!("todo beside a user fn")
}

fn via_local(stop: bool) -> i32 {
    var crash_with = 3
    println(f"local {crash_with}")
    if stop {
        unreachable!("unreachable beside a local")
    }

    todo!("todo beside a local")
}

fn main() -> i32 {
    println(f"sign {sign(5)}")
    eval if defined!(LOCAL) {
        eval if defined!(STOP) {
            println(f"not reached {via_local(true)}")
        } else {
            println(f"not reached {via_local(false)}")
        }
    } else {
        eval if defined!(STOP) {
            println(f"not reached {via_fn(true)}")
        } else {
            println(f"not reached {via_fn(false)}")
        }
    }

    return 0
}

// --- lit wiring ---
// RUN: %kairo %s --type-check-only -DUNCHECKED
//
// RUN: rm -rf %t.d %t.fn.exe %t.fnstop.exe %t.loc.exe %t.locstop.exe
// RUN: %kairo %s -o %t.fn.exe --cache-dir %t.d
// RUN: %t.fn.exe > %t.fn.out 2> %t.fn.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=FN-OUT --match-full-lines < %t.fn.out
// RUN: %FileCheck %s --check-prefix=FN-ERR --match-full-lines < %t.fn.err
// FN-OUT: sign 1
// FN-OUT-NOT: {{.*}}crash_with{{.*}}
// FN-OUT-NOT: not reached{{.*}}
// FN-ERR: todo beside a user fn
//
// RUN: %kairo %s -DSTOP -o %t.fnstop.exe --cache-dir %t.d
// RUN: %t.fnstop.exe > %t.fnstop.out 2> %t.fnstop.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=FN-OUT --match-full-lines < %t.fnstop.out
// RUN: %FileCheck %s --check-prefix=FN-STOP --match-full-lines < %t.fnstop.err
// FN-STOP: unreachable beside a user fn
//
// RUN: %kairo %s -DLOCAL -o %t.loc.exe --cache-dir %t.d
// RUN: %t.loc.exe > %t.loc.out 2> %t.loc.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=LOC-OUT --match-full-lines < %t.loc.out
// RUN: %FileCheck %s --check-prefix=LOC-ERR --match-full-lines < %t.loc.err
// LOC-OUT: sign 1
// LOC-OUT-NEXT: local 3
// LOC-OUT-NOT: {{.*}}crash_with{{.*}}
// LOC-OUT-NOT: not reached{{.*}}
// LOC-ERR: todo beside a local
//
// RUN: %kairo %s -DLOCAL -DSTOP -o %t.locstop.exe --cache-dir %t.d
// RUN: %t.locstop.exe > %t.locstop.out 2> %t.locstop.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=LOC-OUT --match-full-lines < %t.locstop.out
// RUN: %FileCheck %s --check-prefix=LOC-STOP --match-full-lines < %t.locstop.err
// LOC-STOP: unreachable beside a local
