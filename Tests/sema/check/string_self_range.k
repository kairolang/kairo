// Assigning to a string destroys the bytes it owns, so a view of them cannot
// be what it is assigned: a range of any form, trim, view and the other
// methods that return a part of the string, through parentheses, the arms of
// an `if` or `match` and `??`, or held by a local first. A string that owns
// its bytes on some path to the assignment, a loop's earlier rounds
// included, is one that owns them.

fn from(const x: string, const y: string) {
    var s = x.copy() + y
    s = s[2..]
    s = s[..4]
    s = (s[1..3])
    s = s[1..][1..]
}

fn methods(n: i32) {
    var s = f"  item {n}  "
    s = s.trim()
    s = s.trim_start()
    s = s.trim_end()
    s = s.view()
    s = s.trim()[1..].trim_end()
}

fn arms(c: bool, const x: string) {
    var s = x.copy()
    s = if c => s[1..] else => "z"
    s = if c => "z" else => s.trim()
    s = match c { case true => s[1..] default => "x" }
    s = s.strip_prefix("a") ?? "none"
}

fn nullable(const x: string) {
    var s: string? = x.copy() + "a"
    s = unwrap!(s)[1..]
}

fn param(s: string) {
    s = s[1..]
}

fn held(const x: string) {
    var s = x.copy()
    var t = s[1..]
    s = t
}

fn grown(c: bool, const x: string) {
    var s: string = "lit"
    if c {
        s += x
    }

    s = s[1..]
}

fn replaced(c: bool, const x: string) {
    var s = x.copy()
    if c {
        s = "lit"
    }

    s = s[1..]
}

fn next_round(const x: string, n: usize) {
    var s = x.view()
    for var i: usize = 0; i < n; ++i {
        s = s[1..]
        s.push('a')
    }
}

fn after_break(const x: string) {
    var s: string = ""
    loop {
        if x.size() > s.size() {
            s = x.copy()
            break
        }
    }

    s = s[1..]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: string_self_range.k:10:9: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{10:15-10:15}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:9:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:11:9: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{11:15-11:15}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:9:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:12:10: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{12:17-12:17}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:9:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:13:9: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{13:20-13:20}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:9:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:18:9: error [SC484E]: assigning to 's' frees the bytes the new value is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{18:17-18:17}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:17:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:19:9: error [SC484E]: assigning to 's' frees the bytes the new value is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{19:23-19:23}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:17:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:20:9: error [SC484E]: assigning to 's' frees the bytes the new value is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{20:21-20:21}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:17:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:21:9: error [SC484E]: assigning to 's' frees the bytes the new value is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{21:17-21:17}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:17:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:22:9: error [SC484E]: assigning to 's' frees the bytes the new value is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{22:33-22:33}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:17:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:27:17: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{27:23-27:23}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:26:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:28:29: error [SC484E]: assigning to 's' frees the bytes the new value is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{28:37-28:37}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:26:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:29:32: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{29:38-29:38}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:26:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:30:9: error [SC484E]: assigning to 's' frees the bytes the new value is a view of
// CHECK-NEXT: {{.*}}string_self_range.k:26:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:35:9: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{35:24-35:24}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:34:22: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:39:9: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{39:15-39:15}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:38:10: note [I900N]: 's' is taken by value, so it owns its bytes
// CHECK: string_self_range.k:45:9: error [SC484E]: assigning to 's' frees the bytes the new value is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{45:10-45:10}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:43:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:54:9: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{54:15-54:15}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:51:9: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:63:9: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{63:15-63:15}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:58:13: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:69:13: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{69:19-69:19}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:70:9: note [I900N]: 's' gets bytes of its own here
// CHECK: string_self_range.k:83:9: error [SC484E]: assigning to 's' frees the bytes the range is a view of
// CHECK-NEXT: fix-it:"{{.*}}string_self_range.k":{83:15-83:15}:".copy()"
// CHECK-NEXT: {{.*}}string_self_range.k:78:17: note [I900N]: 's' gets bytes of its own here
