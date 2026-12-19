// The documented string spellings: `split` as a generator, `trim`, slicing with a
// range instead of a substring method, `find` for the position, `size()` for the length.
// A request-header parse like the HTTP server example.

struct Header {
    var name: string
    var value: string
}

fn parse(raw: string) -> i32 {
    var lines: [string] = []
    for line in raw.split("\r\n") {
        lines.push(line)
    }
    var parts: [string] = []
    for part in lines[0].split(" ") {
        parts.push(part)
    }
    var headers: [Header] = []
    var i: usize = 1
    while i < lines.size() && lines[i].size() > 0 {
        var colon? = lines[i].find(":")
        if !colon? { return 1 }
        headers.push(Header { name: lines[i][0..colon].trim(), value: lines[i][colon + 1..].trim() })
        i += 1
    }
    if parts.size() != 3 || headers.size() != 2 { return 2 }
    if headers[0].name != "Host" || headers[0].value != "x" || headers[1].value != "a:b" { return 3 }
    return 0
}

fn main() -> i32 {
    return parse("GET /p HTTP/1.1\r\nHost: x\r\nK:  a:b \r\n\r\nbody")
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
