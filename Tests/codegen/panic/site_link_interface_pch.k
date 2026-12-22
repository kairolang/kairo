// The constructor that puts a link unit's panic site table on the process
// chain (and the destructor that takes it off) is a static definition: one
// in the interface PCH would be emitted into every TU loading the PCH. So
// the TU with a panic site writes the pair, and a TU with none gets no
// constructor. Under --interface-pch=on: thrower.k has a site, quiet.k none.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && rm -f %t.exe
// RUN: cd %S/inputs/site_link_pch && %kairo main.k --interface-pch=on -O0 --emit=llvm-ir --cache-dir %t.d/ir -o %t.d/main.ll
// RUN: %FileCheck %s --check-prefix=%if host-darwin %{MACHO%} %else %{SITE%} < %t.d/ir/thrower.ll
// RUN: %FileCheck %s --check-prefix=QUIET < %t.d/ir/quiet.ll
// SITE: @llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 {{[0-9]+}}, ptr @_ZL24__kairo_panic_sites_ctorv,
// SITE: @llvm.global_dtors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 {{[0-9]+}}, ptr @_ZL24__kairo_panic_sites_dtorv,
// On Mach-O the constructor is a row of the object's init table.
// MACHO: @llvm.global_dtors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 {{[0-9]+}}, ptr @_ZL24__kairo_panic_sites_dtorv,
// MACHO: @__kairo_init_table = internal global [1 x { i32, ptr }] [{ i32, ptr } { i32 {{[0-9]+}}, ptr @_ZL24__kairo_panic_sites_ctorv }]
// QUIET-NOT: __kairo_panic_sites_ctor
// QUIET-NOT: __kairo_panic_sites_dtor
//
// The panic is still caught where the PCH holds the table's code.
// RUN: cd %S/inputs/site_link_pch && %kairo main.k --interface-pch=on -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe; test $? -eq 47
