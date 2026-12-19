// A `for` over a string's own generators (`op in`, `char_indices`, `lines`,
// `fields`) is written in push form: the body runs inside the generator's
// loop and no coroutine frame is made. The string's generators are declared
// in the builtin module outside a template, so the loop sees their body only
// where they are `inline`; a plain declaration keeps the coroutine, which
// costs a heap frame per loop and an indirect resume per character.

fn main() -> i32 {
    var t: i32 = 0
    var s = "a\nb c\nd"
    for (i, c) in s.char_indices() { t += (i as i32) + (c as i32) }
    for l in s.lines() { t += l.size() as i32 }
    for f in s.fields() { t += f.size() as i32 }
    for c in s { t += 1 }
    return t - 227
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
//
// No loop keeps a generator local; each one calls the push form.
// RUN: %kairo %s --print-ir-no-deps -w 2>&1 | %FileCheck %s --check-prefix=NOCORO
// NOCORO-NOT: Yield<{{.*}}> __kairo_it{{[0-9]+}} =
//
// RUN: %kairo %s --print-ir-no-deps -w 2>&1 | %FileCheck %s --check-prefix=PUSH
// PUSH: __kairo_ext_string::char_indices({{.*}}, ::__kairo_each<
// PUSH: __kairo_ext_string::lines({{.*}}, ::__kairo_each<
// PUSH: __kairo_ext_string::fields({{.*}}, ::__kairo_each<
// PUSH: .__kairo_iter( ::__kairo_each<char32_t> {
//
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
