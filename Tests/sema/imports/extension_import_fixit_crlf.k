// A CRLF source (a Windows checkout) gets the import fix-it its LF copy gets:
// the insertion goes at the end of the last import's line, before its `\r`.
// The checks are those of the LF tests, run on a CRLF copy of the fixture.

// RUN: rm -rf %t.d && python3 %S/../../crlf_copy.py %S/extension_import_fixit %t.d
// RUN: cd %t.d && { %kairo after_last_import.k --type-check-only 2>&1 || true; } | %FileCheck %S/extension_import_fixit/after_last_import.k --implicit-check-not="error ["
// RUN: cd %t.d && { %kairo module_exports.k --type-check-only 2>&1 || true; } | %FileCheck %S/extension_import_fixit/module_exports.k --implicit-check-not="error ["
// RUN: cd %t.d && { %kairo no_imports.k --type-check-only 2>&1 || true; } | %FileCheck %S/extension_import_fixit/no_imports.k --implicit-check-not="error ["
