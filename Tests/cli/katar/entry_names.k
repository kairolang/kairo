// Two entries that would be one file, or a name that names no file, refuse the
// archive before anything is written. Control bytes in a name are not printed
// raw, a run that stops half way counts what it wrote, and an entry larger than
// memory is copied in blocks. inputs/entry_names.py prints one line per case.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: host-windows
// RUN: mkdir -p %t.d
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { python3 -I %S/inputs/entry_names.py %t.d/ktextract %t.d/work || true; } | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK-DAG: PASS twice{{$}}
// CHECK-DAG: PASS twice_dot{{$}}
// CHECK-DAG: PASS dot{{$}}
// CHECK-DAG: PASS slash_dot{{$}}
// CHECK-DAG: PASS file_then_dir{{$}}
// CHECK-DAG: PASS dir_then_file{{$}}
// CHECK-DAG: PASS case{{$}}
// CHECK-DAG: PASS file_then_dir_apart{{$}}
// CHECK-DAG: PASS hidden_characters{{$}}
// CHECK-DAG: PASS deep_twice{{$}}
// CHECK-DAG: PASS deep_then_file{{$}}
// CHECK-DAG: PASS many_names{{$}}
// CHECK-DAG: PASS long_name{{$}}
// CHECK-DAG: PASS control_bytes{{$}}
// CHECK-DAG: PASS control_refused{{$}}
// CHECK-DAG: PASS half_way{{$}}
// CHECK-DAG: PASS blocks{{$}}
// CHECK-DAG: PASS larger_than_memory{{$}}
