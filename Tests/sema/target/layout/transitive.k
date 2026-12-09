// RUN: %if sysroot-x86_64-macosx %{ { %kairo %s --type-check-only --target x86_64-apple-macosx --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=MAC --implicit-check-not=error %}
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error
//
// The layout error of mac.k with the line two imports away: neither this file
// nor the one it imports has a `@set_file_target` line, and a record behind
// that file's pointer field is declared in a file that has one.

import self::inputs::plain_mid

// The imported file's own field is the same error, at its declaration.
// MAC: plain_mid.k:7:9: error [SC001E]: 'S' holds '__builtin_f32x8', whose alignment on this target depends on 'avx': 'wide_line.k' is built with it and 'plain_mid.k' without
// MAC: transitive.k:[[@LINE+2]]:6: error [SC001E]: 'S' holds '__builtin_f32x8', whose alignment on this target depends on 'avx': 'wide_line.k' is built with it and 'transitive.k' without
// MAC: transitive.k:[[@LINE+1]]:6: note [I900N]: share a '*f32' and a length, or build both files at one level
fn f(w: *plain_mid::W) { }
