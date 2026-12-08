// Started with no arguments, this program starts itself with each string
// of CASES as an argument and checks that the child read every one back
// unchanged; started with arguments, it is that child. On Windows the
// arguments cross as one command line that sys::process quotes and the
// child's C runtime splits.

import sys::args
import sys::error::*
import sys::os_str::*
import sys::process

const CASES: [string; 11] = [
    "plain",
    "two words",
    "",
    "tab\there",
    "quote\"inside",
    "trailing\\",
    "back\\\\slashes\\\" mix",
    "\\\"",
    "a\\\\b c\\",
    "\"\"",
    "caf\u00e9",
]

fn child() -> i32 {
    if args::count() != CASES.size() + 1 { return 1 }
    for var i: usize = 0; i < CASES.size(); ++i {
        const got: OsStr? = args::get(i + 1)
        if got == null { return 2 }
        const want = CASES[i].bytes()
        const have = got.bytes()
        if have.size() != want.size() { return 3 }
        for var j: usize = 0; j < want.size(); ++j {
            if have[j] != want[j] { return 4 }
        }
    }

    return 0
}

fn parent() panic(SpawnError!) -> i32 {
    var list: [OsStr]
    for s in CASES {
        list.push(OsStr::of(s))
    }

    const me = process::exe_path()
    var c = process::start(process::Command { program: me.as_os_str(), args: list, env: null, cwd: null })
    match c.wait() {
        case .Exited(var code) { return code }
        default { return 10 }
    }
}

fn main() -> i32 {
    if args::count() > 1 {
        return child()
    }

    try {
        return parent()
    } catch {
        return 20
    }
}
