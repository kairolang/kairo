// Members of a class defined out of line in another file than the class
// (inputs/out_of_line_other_file): shape.k declares Shape, shape_impl.k
// defines its constructor, methods and a static method, and imports scale.k,
// which shape.k never sees. The bodies belong to shape_impl.k's object:
// spelled with shape_impl.k's names, planned with its imports, and present
// when shape_impl.k is compiled on its own.

// REQUIRES: clang, llvm-nm
// RUN: rm -rf %t.d %t.e %t.exe
// RUN: cd %S/inputs/out_of_line_other_file && %kairo app.k --type-check-only
// RUN: cd %S/inputs/out_of_line_other_file && %kairo app.k -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 19
// RUN: %nm -C %t.d/shape_impl.o | FileCheck %s --check-prefix=IMPL
// RUN: %nm -C %t.d/shape.o | FileCheck %s --check-prefix=DECL
// RUN: cd %S/inputs/out_of_line_other_file && %kairo shape_impl.k -c --emit-scope inputs --cache-dir %t.e
// RUN: %nm -C %t.e/shape_impl.o | FileCheck %s --check-prefix=IMPL

// IMPL-DAG: T shape::Shape::area() const
// IMPL-DAG: T shape::Shape::grow(int)
// IMPL-DAG: T shape::Shape::tag()
// IMPL-DAG: T shape::Shape::square(int)

// DECL-NOT: T shape::Shape::area
// DECL-NOT: T shape::Shape::square
