// A member that does not exist on a value of an imported C++ type that its
// library gives an alias names the type by the alias a user writes
// (`cxx::std::string_view`), not by the template it expands to.
ffi "c++" import "string_view"

fn on_value(v: cxx::std::string_view) {
    v.nosuch()
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='basic_string_view'
// CHECK: member_miss_alias_name.k:7:7: error [R025E]: no member named 'nosuch' in 'cxx::std::string_view'
