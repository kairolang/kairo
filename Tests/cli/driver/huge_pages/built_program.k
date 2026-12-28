// A program kairo builds keeps the host's page size: its allocator's mapping is
// advised for huge pages, as the runtime's allocator asks.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %S/inputs/maps.k -o %t.exe
// RUN: %t.exe > %t.smaps
// RUN: grep -q '^VmFlags:.* hg ' %t.smaps
