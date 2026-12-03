// `todo!()` and `unreachable!()` with no message write a fixed text and
// the macro's file:line:col to stderr, then SIGABRT. The bare form with no
// parentheses is the same call. With a message, only the message is written.
// `unreachable_unchecked!` and `crash!()` write nothing.

import std::io::println

macro later!() { todo!() }

fn pick(k: i32) -> i32 {
    if k == 0 {
        return 10
    }

    eval if defined!(TODO) {
        todo!()
    }

    eval if defined!(TODO_BARE) {
        todo!
    }

    eval if defined!(UNREACHABLE_BARE) {
        unreachable!
    }

    eval if defined!(TODO_MSG) {
        todo!("parse the header")
    }

    eval if defined!(UNREACHABLE_MSG) {
        unreachable!("bad state")
    }

    eval if defined!(IN_MACRO) {
        later!()
    }

    eval if defined!(CRASH) {
        crash!()
    }

    unreachable!()
}

fn main() -> i32 {
    println(f"pick {pick(0)}")
    println(f"after {pick(1)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
//
// RUN: %kairo %s -DTODO -o %t.exe --cache-dir %t.d
// RUN: not --crash %t.exe > %t.out 2> %t.err
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// RUN: %FileCheck %s --check-prefix=TODO --match-full-lines < %t.err
// OUT: pick 10
// OUT-NOT: after{{.*}}
// TODO: not yet implemented ({{.*}}todo_unreachable_default_message.k:16:9)
//
// RUN: rm -f %t.exe
// RUN: %kairo %s -DTODO_BARE -o %t.exe --cache-dir %t.d
// RUN: not --crash %t.exe 2> %t.err
// RUN: %FileCheck %s --check-prefix=TODO-BARE --match-full-lines < %t.err
// TODO-BARE: not yet implemented ({{.*}}todo_unreachable_default_message.k:20:9)
//
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: not --crash %t.exe 2> %t.err
// RUN: %FileCheck %s --check-prefix=UNREACHABLE --match-full-lines < %t.err
// UNREACHABLE: entered unreachable code ({{.*}}todo_unreachable_default_message.k:43:5)
//
// RUN: rm -f %t.exe
// RUN: %kairo %s -DUNREACHABLE_BARE -o %t.exe --cache-dir %t.d
// RUN: not --crash %t.exe 2> %t.err
// RUN: %FileCheck %s --check-prefix=UNREACHABLE-BARE --match-full-lines < %t.err
// UNREACHABLE-BARE: entered unreachable code ({{.*}}todo_unreachable_default_message.k:24:9)
//
// RUN: rm -f %t.exe
// RUN: %kairo %s -DTODO_MSG -o %t.exe --cache-dir %t.d
// RUN: not --crash %t.exe 2> %t.err
// RUN: %FileCheck %s --check-prefix=TODO-MSG --match-full-lines --implicit-check-not=todo_unreachable < %t.err
// TODO-MSG: parse the header
//
// RUN: rm -f %t.exe
// RUN: %kairo %s -DUNREACHABLE_MSG -o %t.exe --cache-dir %t.d
// RUN: not --crash %t.exe 2> %t.err
// RUN: %FileCheck %s --check-prefix=UNREACHABLE-MSG --match-full-lines --implicit-check-not=todo_unreachable < %t.err
// UNREACHABLE-MSG: bad state
//
// The location of a todo!() written in a macro body is where it is written.
// RUN: rm -f %t.exe
// RUN: %kairo %s -DIN_MACRO -o %t.exe --cache-dir %t.d
// RUN: not --crash %t.exe 2> %t.err
// RUN: %FileCheck %s --check-prefix=IN-MACRO --match-full-lines < %t.err
// IN-MACRO: not yet implemented ({{.*}}todo_unreachable_default_message.k:8:18)
//
// RUN: rm -f %t.exe
// RUN: %kairo %s -DCRASH -o %t.exe --cache-dir %t.d
// RUN: %t.exe 2> %t.err; test $? -eq 134
// RUN: test ! -s %t.err
