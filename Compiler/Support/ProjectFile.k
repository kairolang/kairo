/// --- The Kairo Project ---------------------- Support/ProjectFile.k --- ///
///
///   kairo_compile.json, the project file: its name, and the merge that
///   `kairo --emit-project` writes it with. The language server reads the
///   format (Analyzer/Workspace/CompileCommandsLoader.k).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "string"
ffi "c++" import "utility"
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/JSON.h"
ffi "c++" import "llvm/Support/Path.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "Native/Types.hh" // sref

import Support::Ascii::string_from_ref

pub fn project_file_name() -> string {
    return "kairo_compile.json"
}

/// `path` without its `.` components and with `/` separators, so two spellings
/// of one entry match and hosts that share the file write the same one. The
/// directory `.` itself comes out empty
priv fn _plain_path(const path: string) -> string {
    var buf = llvm::SmallString<256>(kairo::sref(path))
    llvm::sys::path::remove_dots(&buf, false)
    return kairo::std::from_std_string<string>(
        llvm::sys::path::convert_to_slash(buf.str()),
    )
}

priv fn _key(const s: string) -> llvm::json::ObjectKey {
    return llvm::json::ObjectKey(kairo::std::to_std_string(s))
}

priv fn _json_text(const s: string) -> llvm::json::Value {
    return llvm::json::Value(kairo::std::to_std_string(s))
}

/// The project file with one entry per name of `files`, each with `args` and
/// the file's own directory. `old` is the text the file holds, "" for none.
/// Every other entry and member stays; an entry with the same `entry` and
/// `directory` is replaced.
///
/// False, with the reason in `why`, when `old` is not a project file or a word
/// is not UTF-8: JSON text holds no other bytes
pub fn merge_project(const old:   string,
                     const files: [string],
                     const args:  [string],
                     out:         *string,
                     why:         *string) -> bool {
    var seed = if old.is_empty() => ("{\"version\": 1, \"entries\": []}") else => old.copy()
    var parsed = llvm::json::parse(kairo::sref(seed))
    if !(parsed as bool) {
        *why = kairo::std::from_std_string<string>(
            llvm::toString(parsed.takeError()),
        )

        return false
    }

    var unsafe *top = parsed->getAsObject()
    if top == &null {
        *why = "it is not a JSON object"
        return false
    }

    if top->get("entries" as llvm::StringRef) == &null {
        top->try_emplace(_key("entries"), llvm::json::Array())
    }

    var unsafe *entries = top->getArray("entries" as llvm::StringRef)
    if entries == &null {
        *why = "\"entries\" is not an array"
        return false
    }

    for const *a in args {
        if !llvm::json::isUTF8(kairo::sref(*a)) {
            *why = "an argument is not UTF-8"
            return false
        }
    }

    for const *f in files {
        if !llvm::json::isUTF8(kairo::sref(*f)) {
            *why = "an input path is not UTF-8"
            return false
        }

        var name  = _plain_path(*f)
        var words = llvm::json::Array()
        for const *a in args {
            words.push_back(_json_text(*a))
        }

        var made = llvm::json::Object()
        made.try_emplace(_key("entry"), _json_text(name))
        made.try_emplace(_key("args"), llvm::json::Value(cxx::std::move(words)))
        made.try_emplace(_key("directory"), _json_text("."))

        var replaced = false
        for var i: usize = 0; i < entries->size(); ++i {
            var unsafe *e = (*entries)[i].getAsObject()
            if e == &null {
                *why = "an entry is not an object"
                return false
            }

            var had = e->getString("entry" as llvm::StringRef)
            var dir = e->getString("directory" as llvm::StringRef)
            if had.has_value()
                && _plain_path(string_from_ref(had.value())) == name
                && (!dir.has_value() || _plain_path(string_from_ref(dir.value())).is_empty()) {
                (*entries)[i] = llvm::json::Value(cxx::std::move(made))
                replaced      = true
                break
            }
        }

        if !replaced {
            entries->push_back(llvm::json::Value(cxx::std::move(made)))
        }
    }

    var text   = cxx::std::string()
    var os     = llvm::raw_string_ostream(&text)
    var writer = llvm::json::OStream(&os, 2)
    writer.value(*parsed)
    *out = kairo::std::from_std_string<string>(text) + "\n"
    return true
}
