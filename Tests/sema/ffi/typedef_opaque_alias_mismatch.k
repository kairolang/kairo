// Two typedefs of different C++ types stay different types, and a
// diagnostic about one names the typedef the header wrote, never the
// canonical spelling it is unified with.
ffi "c++" import "typedef_opaque_alias_mismatch.h"
ffi "c++" import "utility"

fn bad() {
    take_v(mkf())
    take_v(mkq())
    var q = mkq()
    take_rr(cxx::std::move(q))
    var m = mk()
    m = mkf()
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='int ::S::*' --implicit-check-not='float ::S::*'
// CHECK: typedef_opaque_alias_mismatch.k:8:5: error [SC063E]: no matching overload for call to 'take_v'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '::FP' to parameter 'm' of type '::MP'
// CHECK: typedef_opaque_alias_mismatch.k:9:5: error [SC063E]: no matching overload for call to 'take_v'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '::MQ' to parameter 'm' of type '::MP'
// CHECK: typedef_opaque_alias_mismatch.k:11:5: error [SC063E]: no matching overload for call to 'take_rr'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '{{.*}}T::*{{.*}}&&' to parameter 'm' of type '::MP&&'
// CHECK: typedef_opaque_alias_mismatch.k:13:9: error [SC028E]: cannot convert '::FP' to '::MP'
