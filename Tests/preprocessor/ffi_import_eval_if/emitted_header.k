// The header `--emit-headers` writes keeps a guarded ffi import's `#if`,
// and an unguarded one plain.
ffi "c" import "feature.h"

eval if defined!(KAIRO_FFI_GUARD_ABSENT) {
    ffi "c" import "wrong_target.h"
}

pub fn answer() -> i32 { return feature_value() }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.h && mkdir -p %t.h
// RUN: %kairo %s --emit-headers %t.h --type-check-only
// RUN: %FileCheck %s --check-prefix=HDR < %t.h/emitted_header.hh
// HDR:      #include "{{.*}}feature.h"
// HDR-NEXT: }
// HDR-NEXT: #if defined(KAIRO_FFI_GUARD_ABSENT)
// HDR-NEXT: extern "C" {
// HDR-NEXT: #include "{{.*}}wrong_target.h"
// HDR-NEXT: }
// HDR-NEXT: #endif
