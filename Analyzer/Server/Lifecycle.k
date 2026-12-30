/// --- The Kairo Project ------------------- Analyzer/Server/Lifecycle.k --- ///
///
///   Session start and end: the project file, initialize and the capabilities it answers.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///


ffi "c++" import "Native/Types.hh"
ffi "c" import "stdlib.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Support/Program.h"
ffi "c++" import "optional"
ffi "c++" import "string"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "chrono"

import API::FS::LinkFS
import DocumentStore::{
    DocumentStore,
    fnv1a,
    path_to_uri,
    uri_to_path,
}
import Index::Legend::*
import Index::Snapshot::*
import Json::{
    JsonDoc,
    JsonWriter,
    json_none,
}
import JsonRpc::Transport
import Protocol::*
import Server::ClangdBridge::*
import Server::CodeActions::*
import Server::Completion::*
import Server::Diagnostics::*
import Server::DocComments::*
import Server::Features::*
import Server::Formatting::*
import Server::LiveIndex::*
import Server::Lookup::*
import Server::Navigation::*
import Server::Output::*
import Server::Scheduling::*
import Server::Server::*
import Server::SignatureHelp::*
import Server::Structure::*
import Server::TextUtil::*
import Server::Tokens::*
import Server::Workers::*
import Support::FileIO::AtomicFile::{
    now_ns,
    sweep_leftover_temps_tree,
    sweep_temps_of,
}
import Support::FileIO::Path::Path
import TextScan::{
    InterfacePlan,
    Span,
    call_at,
    interface_for,
    spans,
}
import Tuning::*
import Workspace::CompileCommandsLoader::Project
import std::io

extend Server {
    /// Removes the temporaries a publish left when its process died between
    /// the write and the rename. Only files older than ten minutes go: a
    /// publish of one file takes well under a second, so anything that old
    /// has no live writer, while a second kals on the same root keeps the
    /// temporary it is writing now.
    fn sweep_bridge_temps_(self) {
        var root = self.bridge_root_()
        if root.is_empty() {
            return
        }

        // Only what the bridge publishes: `.clangd` in the project root,
        // where other files live (so by name), and everything in its own
        // cache directory, which only it writes.
        var age:  u64 = 600000000000
        var n         = sweep_temps_of(root, ".clangd", age)
        var cache     = self.bridge_dir_()
        if LinkFS::is_dir(cache) {
            n += sweep_leftover_temps_tree(cache, age)
        }

        if n > 0 {
            self.trace(f"swept {n} leftover temporaries")
        }
    }

    /// (Re)reads the project file and rebuilds the entry list from it.
    fn load_project(self) {
        self.memo_drop_()
        var since = now_ns()
        self.project.load(self.root)
        self.disk.stale = true
        for const p in self.project_inputs_() {
            self.disk.seek(p, since, now_ms())
        }

        if !self.project.error.is_empty() {
            self.show(MSG_WARNING, self.project.error)
        }

        // Snapshots of the old list describe commands that may not exist in
        // the new one; start over. Anything parked is retried against the new list.
        for var i: usize = 0; i < self.entries.size(); ++i {
            self.clear_published_(i)
        }

        // Runs in flight are of the old list's commands: killed, and their
        // results dropped (their entry ids are gone). Left to finish they
        // would also hold the worker slots the new list's runs wait for.
        self.disown_runs_(0)
        self.entries.clear()
        self.live_stop_all()
        for var i: usize = 0; i < self.project.entries.size(); ++i {
            var e = Entry()
            e.entry      = self.project.entries[i].entry.copy()
            e.dir        = self.project.entries[i].dir.copy()
            e.args       = self.project.entries[i].args.copy()
            e.change_rev = self.rev
            // Not analysed until a buffer needs it (ensure_entry): a project
            // file may list a dozen entry points, each a whole compile.
            e.dirty = false
            self.add_entry_(&e)
        }

        // The open buffers need them now: their diagnostics were cleared
        // above, and with no entry dirty nothing ran until a request or an
        // edit arrived, so a reload left every open file without its
        // errors.
        for var k: usize = 0; k < self.docs.docs.size(); ++k {
            self.ensure_entry(self.docs.docs[k].path)
        }
    }

    fn initialize(self, d: *const JsonDoc, params: u32, const id: string) {
        var root = d->get_str(params, "rootUri")
        var wf   = d->first(d->get(params, "workspaceFolders"))
        if wf != json_none() {
            root = d->get_str(wf, K_URI)
        }

        if root.is_empty() {
            var rp = d->get_str(params, "rootPath")
            if !rp.is_empty() {
                root = path_to_uri(rp)
            }
        }

        if root.is_empty() {
            self.root = Path::cwd().full_path()
        } else {
            self.root = Path::real_path_of(uri_to_path(root))
        }

        self.project.dir = self.root.copy()

        var opts = d->get(params, "initializationOptions")
        var dms  = d->get_int(opts, OPT_DEBOUNCE_MS)
        if d->is_number(d->get(opts, OPT_DEBOUNCE_MS))
            && (dms >= 0)
            && (dms <= MAX_DEBOUNCE_OPTION_MS) {
            self.debounce_ms = dms
        }

        var sms = d->get_int(opts, OPT_SYNTAX_DEBOUNCE_MS)
        if d->is_number(d->get(opts, OPT_SYNTAX_DEBOUNCE_MS))
            && (sms >= 0)
            && (sms <= MAX_DEBOUNCE_OPTION_MS) {
            self.syntax_ms = sms
        }

        self.highlight_panics = d->get_bool(opts, OPT_HIGHLIGHT_PANICS)

        var iml = d->get_int(opts, OPT_INLAY_MAX_LENGTH)
        if d->is_number(d->get(opts, OPT_INLAY_MAX_LENGTH)) && (iml >= 0) {
            self.inlay_max = iml as usize
        }

        self.inlay_defaults = (d->get(opts, OPT_INLAY_DEFAULTS) == json_none())
            || d->get_bool(opts, OPT_INLAY_DEFAULTS)

        // On unless the client says `liveCheck: false` (the default, see
        // LanguageServer.md section 10). The environment
        // decides for a whole session whatever the editor sends:
        // KALS_LIVE_CHECK=0 is off, =1 is on (a test suite run in one mode).
        self.live_on = (d->get(opts, OPT_LIVE_CHECK) == json_none())
            || d->get_bool(opts, OPT_LIVE_CHECK)
        var unsafe *lenv = getenv(r"KALS_LIVE_CHECK")
        if (lenv != &null) && ((lenv[0] as u8) == ('1' as u8)) {
            self.live_on = true
        }

        if (lenv != &null) && ((lenv[0] as u8) == ('0' as u8)) {
            self.live_on = false
        }

        // Completion from the index, unless the client or the environment
        // says no (a comparison of the two ways, Dev/completion_oracle.py).
        self.index_completion = (d->get(opts, OPT_INDEX_COMPLETION) == json_none())
            || d->get_bool(opts, OPT_INDEX_COMPLETION)
        var unsafe *ienv = getenv(r"KALS_INDEX_COMPLETION")
        if (ienv != &null) && ((ienv[0] as u8) == ('0' as u8)) {
            self.index_completion = false
        }

        var ccap = d->get(
            d->get(d->get(params, K_CAPABILITIES), K_TEXT_DOCUMENT),
            "completion",
        )

        self.snippet_ok = d->get_bool(
            d->get(ccap, "completionItem"),
            "snippetSupport",
        )

        var idf = d->first(
            d->get(d->get(ccap, "completionList"), K_ITEM_DEFAULTS),
        )

        while idf != json_none() {
            if d->str(idf) == K_EDIT_RANGE {
                self.edit_default_ok = true
            }

            idf = d->next(idf)
        }

        var tdc = d->get(d->get(params, K_CAPABILITIES), K_TEXT_DOCUMENT)
        self.hover_md = markdown_ok(
            d,
            d->get(d->get(tdc, "hover"), "contentFormat"),
        )

        self.item_doc_md = markdown_ok(
            d,
            d->get(d->get(ccap, "completionItem"), "documentationFormat"),
        )

        self.sig_doc_md = markdown_ok(
            d,
            d->get(
                d->get(d->get(tdc, "signatureHelp"), "signatureInformation"),
                "documentationFormat",
            ),
        )

        self.snippet_edit_lsp = d->get_bool(
            d->get(
                d->get(d->get(params, K_CAPABILITIES), K_WORKSPACE),
                "workspaceEdit",
            ),
            "snippetEditSupport",
        )

        self.snippet_edit_exp = d->get_bool(
            d->get(d->get(params, K_CAPABILITIES), "experimental"),
            "snippetTextEdit",
        )

        self.progress_ok = d->get_bool(
            d->get(d->get(params, K_CAPABILITIES), "window"),
            "workDoneProgress",
        )

        self.watch_ok = d->get_bool(
            d->get(
                d->get(d->get(params, K_CAPABILITIES), K_WORKSPACE),
                "didChangeWatchedFiles",
            ),
            "dynamicRegistration",
        )

        var mw = d->get_int(opts, OPT_MAX_WORKERS)
        if d->is_number(d->get(opts, OPT_MAX_WORKERS)) && (mw >= 1) && (mw <= MAX_WORKERS_OPTION) {
            self.max_index = mw as usize
        }

        var ws = d->get(d->get(params, K_CAPABILITIES), K_WORKSPACE)
        self.refresh_tokens = d->get_bool(
            d->get(ws, "semanticTokens"),
            K_REFRESH_SUPPORT,
        )

        self.refresh_inlays = d->get_bool(
            d->get(ws, "inlayHint"),
            K_REFRESH_SUPPORT,
        )

        self.refresh_lenses = d->get_bool(
            d->get(ws, "codeLens"),
            K_REFRESH_SUPPORT,
        )

        var w = JsonWriter()
        w.begin_object()
        w.key(K_CAPABILITIES)
        w.begin_object()
        // UTF-16 is the encoding every client speaks; none is negotiated.
        w.field("positionEncoding", "utf-16")
        w.key("textDocumentSync")
        w.begin_object()
        w.field_bool("openClose", true)
        w.field_int("change", TDS_INCREMENTAL)
        w.field_raw("save", "{\"includeText\":false}")
        w.end_object()
        w.key("semanticTokensProvider")
        w.begin_object()
        w.key("legend")
        w.begin_object()
        w.field_raw("tokenTypes", token_type_names())
        w.field_raw("tokenModifiers", token_modifier_names())
        w.end_object()
        w.field_raw("full", "{\"delta\":true}")
        w.field_bool(K_RANGE, true)
        w.end_object()
        w.field_bool("definitionProvider", true)
        w.field_bool("hoverProvider", true)
        w.field_bool("documentHighlightProvider", true)
        w.field_bool("referencesProvider", true)
        w.field_raw("renameProvider", "{\"prepareProvider\":true}")
        w.field_bool("typeDefinitionProvider", true)
        w.field_bool("declarationProvider", true)
        w.field_bool("workspaceSymbolProvider", true)
        w.field_bool("foldingRangeProvider", true)
        w.field_bool("selectionRangeProvider", true)
        w.field_raw("documentLinkProvider", "{\"resolveProvider\":false}")
        w.field_raw(
            "signatureHelpProvider",
            "{\"triggerCharacters\":[\"(\",\",\"]}",
        )

        w.field_bool("implementationProvider", true)
        w.field_bool("callHierarchyProvider", true)
        w.field_bool("typeHierarchyProvider", true)
        w.field_bool("documentRangeFormattingProvider", true)
        w.field_raw("codeLensProvider", "{\"resolveProvider\":false}")
        w.field_bool("documentSymbolProvider", true)
        w.field_bool("documentFormattingProvider", true)
        // The object form, not `true`: both are valid, and a client that
        // only looks for the options object then still sees the capability.
        w.field_raw("inlayHintProvider", "{\"resolveProvider\":false}")
        w.field_raw(
            "codeActionProvider",
            "{\"codeActionKinds\":[\"" + KIND_QUICKFIX + "\",\"" + KIND_REFACTOR_INLINE + "\",\"" + KIND_REFACTOR_EXTRACT + "\",\"" + KIND_REFACTOR_REWRITE + "\"]}",
        )

        // `.` `:` `>`: a member (`a.`, `a::`, `a->`). `@`: an attribute.
        // `"` and `/`: a header's path (`ffi "c++" import "`, then a
        // directory), which is inside a string, where an editor does not
        // ask on its own. A name needs none: every editor asks as a word
        // is typed. Not a space (after `import`): it would ask after every
        // word of a line. `#`, `*`, `-`: a heading, a label, a list item in
        // a `///` comment; anywhere else they are answered with nothing
        // (DocComments.k, doc_complete_).
        w.field_raw(
            "completionProvider",
            "{\"triggerCharacters\":[\".\",\":\",\">\",\"@\",\"\\\"\",\"/\",\"#\",\"*\",\"-\"],\"resolveProvider\":true}",
        )

        w.field_raw(
            "documentOnTypeFormattingProvider",
            "{\"firstTriggerCharacter\":\"}\"}",
        )

        w.end_object()
        w.key("serverInfo")
        w.begin_object()
        w.field(K_NAME, "kals")
        w.end_object()
        w.end_object()
        self.respond(id, w.out)
    }
}
