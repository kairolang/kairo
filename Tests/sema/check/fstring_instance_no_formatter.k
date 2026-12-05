// A generic body's f-string hole is formatted per instance by the concrete
// hole's rule. An instance whose value has no formatter is SC081E at the use
// that makes the instance, with a note at the hole naming its type there and
// one per instantiation hop; a second bad hole of the same instance is a note
// of the one report. An instance whose value formats is fine.

class Plain {
    pub var v: i32 = 0
}

fn <T> show(const x: T) -> string {
    return f"v={x}"
}

fn <T> pair(const x: T, const y: T) -> string {
    return f"{x} {y}"
}

fn <T> outer(const x: T) -> string {
    return show(x)
}

fn main() -> i32 {
    const a: [i32; 2] = [1, 2]
    const b: [u8; 3]  = [1, 2, 3]
    const c: [i64; 1] = [4]
    var   n: i32?     = 3
    var   s           = show(a)
    var   t           = show(n)
    var   u           = pair(c, c)
    var   w           = outer(b)
    var   ok          = show(7) + show("hi") + show(Plain())
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=ARR
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=NUL
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=TWO
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=HOP
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// COUNT: {{^}}4{{$}}

// ARR: fstring_instance_no_formatter.k:28:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[i32; 2]' has no formatter
// ARR-NEXT: fstring_instance_no_formatter.k:12:17: note [I900N]: this hole is '{{.*}}', which is '{{.*}}[i32; 2]{{.*}}' in 'show<{{.*}}[i32; 2]>'

// NUL: fstring_instance_no_formatter.k:29:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}i32?' has no formatter yet; test it and format the inner value
// NUL-NEXT: fstring_instance_no_formatter.k:12:17: note [I900N]: this hole is '{{.*}}', which is '{{.*}}i32?{{.*}}' in 'show<{{.*}}i32?>'

// TWO: fstring_instance_no_formatter.k:30:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[i64; 1]' has no formatter
// TWO-NEXT: fstring_instance_no_formatter.k:16:15: note [I900N]: this hole is '{{.*}}', which is '{{.*}}[i64; 1]{{.*}}' in 'pair<{{.*}}[i64; 1]>'
// TWO-NEXT: fstring_instance_no_formatter.k:16:19: note [I900N]: this hole too: a value of type '{{(const )?}}[i64; 1]' has no formatter

// HOP: fstring_instance_no_formatter.k:31:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[u8; 3]' has no formatter
// HOP-NEXT: fstring_instance_no_formatter.k:12:17: note [I900N]: this hole is '{{.*}}', which is '{{.*}}[u8; 3]{{.*}}' in 'show<{{.*}}[u8; 3]>'
// HOP-NEXT: fstring_instance_no_formatter.k:20:{{[0-9]+}}: note [I900N]: in instantiation of 'show<{{.*}}[u8; 3]>' required here

// The error stops the build in Sema: the backend never sees the instance.
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD
// BUILD-NOT: CL001E
// BUILD: error [SC081E]
// BUILD-NOT: CL001E
