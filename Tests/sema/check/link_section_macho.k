// A Mach-O section is named as a segment and a section; another name is an
// error that shows the form.

@link_section("mydata")
var bare: i32 = 1

@link_section("__DATA,mydata")
var named: i32 = 1

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --target=arm64-apple-macos --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: link_section_macho.k:4:15: error [SC144E]: '@link_section' on this target: {{.*}}; name both, as in '@link_section("__DATA,mydata")'
// RUN: %kairo %s --target=x86_64-linux-musl --type-check-only
