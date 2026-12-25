// A C++ program includes the emitted header of a Kairo shared library whose
// export list names one function. The header registers the program's table of
// panic sites with the runtime: the library has that part of the runtime and
// does not export it, so the program's link brings the one file. The program
// holds no Kairo code, and takes neither the rest of the runtime nor its heap.

pub struct Point {
    pub var x: i32
}

pub fn name_len(s: string) -> usize {
    return s.size()
}

@export("plain")
pub ffi "c" fn plain(x: i32) -> i32 {
    return x + 1
}

// SITES: {{[TW]}} kairo_rt_sites_register

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-nm, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf '{ global: plain; local: *; };\n' > %t.d/plain.map
// RUN: %kairo %s -I %S --shared --version-script=%t.d/plain.map --emit-headers=%t.d/h -o %t.d/libexports.so --cache-dir %t.d/c
// RUN: %nm -D --defined-only %t.d/libexports.so | %FileCheck %s --check-prefix=EXPORTS --implicit-check-not=kairo_rt
// EXPORTS: plain
// RUN: %kcc -std=c++23 -I %t.d/h %S/inputs/export_list_host.cc -L %t.d -lexports -Wl,-rpath,%t.d -o %t.d/app
// RUN: %t.d/app
// RUN: %nm %t.d/app | %FileCheck %s --check-prefix=SITES --implicit-check-not=mi_malloc --implicit-check-not=kairo_rt_crash
//
// An object compiled apart is asked as one of this run is.
// RUN: %kcc -std=c++23 -I %t.d/h -c %S/inputs/export_list_host.cc -o %t.d/host.o
// RUN: %kcc %t.d/host.o -L %t.d -lexports -Wl,-rpath,%t.d -o %t.d/app2
// RUN: %t.d/app2
//
// A DLL exports what its .def file names, and the program links its import
// library.
// RUN: %if sysroot-x86_64-windows-gnu %{ printf 'EXPORTS\n    plain\n' > %t.d/plain.def %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s -I %S --target=x86_64-windows-gnu --shared --def=%t.d/plain.def --emit-headers=%t.d/hw --implib=%t.d/libexports.dll.a -o %t.d/exports.dll --cache-dir %t.d/cw %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %kcc --target=x86_64-windows-gnu -std=c++23 -I %t.d/hw %S/inputs/export_list_host.cc %t.d/libexports.dll.a -o %t.d/app.exe %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %nm %t.d/app.exe | %FileCheck %s --check-prefix=SITES --implicit-check-not=mi_malloc --implicit-check-not=kairo_rt_crash %}
