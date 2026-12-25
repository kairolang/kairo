/// --- The Kairo Project ------------------ Sema/Incremental/StepCost.k --- ///
///
/// What the steps of a live check cost, phase by phase: the time of each
/// phase and how many items it walked. KAIRO_LIVE_DEBUG=1 prints it after
/// every LiveCheck::replace_file and LiveCheck::drain:
///
///   [live] cost of 3 files: plan 3 in 90 us, ..., facts 3 in 41 us, ...
///
///   A phase whose items follow the files re-checked costs the edit; one
///   whose items follow the graph is paid again for every file of a drain.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "chrono"

/// The phases, in the order a step runs them, with what each one counts.
pub enum StepPhase derives usize {
    Plan,     ///< files of the edit's refresh set
    Retract,  ///< files taken out of the build-wide stores
    Prefer,   ///< queued files looked at to go towards a preferred file
    Closure,  ///< files walked for the queued imports of a step's file
    Queue,    ///< queue entries read
    Order,    ///< files put in import order
    Forget,   ///< diagnostics (and their owners) read
    Reread,   ///< files re-read, preprocessed, indexed and parsed
    Imports,  ///< times the search directories were read again for the imports
    Attach,   ///< files given their header and prelude imports
    Facts,    ///< files whose facts were written or copied
    Sema,     ///< files checked
    FirstUse, ///< entries compared to judge an instance's first use
    Layouts,  ///< files whose interface hashes were read
    Overlaps, ///< methods asked for overlapping specializations
    Count,
}

fn step_phase_name(p: StepPhase) -> string {
    match p {
        case StepPhase::Plan {
            return "plan"
        } case StepPhase::Retract {
            return "retract"
        } case StepPhase::Prefer {
            return "prefer"
        } case StepPhase::Closure {
            return "closure"
        } case StepPhase::Queue {
            return "queue"
        } case StepPhase::Order {
            return "order"
        } case StepPhase::Forget {
            return "forget"
        } case StepPhase::Reread {
            return "reread"
        } case StepPhase::Imports {
            return "imports"
        } case StepPhase::Attach {
            return "attach"
        } case StepPhase::Facts {
            return "facts"
        } case StepPhase::Sema {
            return "sema"
        } case StepPhase::FirstUse {
            return "first-use"
        } case StepPhase::Layouts {
            return "layouts"
        } case StepPhase::Overlaps {
            return "overlaps"
        } default {
            return "?"
        }
    }
}

/// Microseconds on a clock that never goes back.
pub fn step_clock_us() -> i64 {
    var t = cxx::std::chrono::steady_clock::now()
    return cxx::std::chrono::duration_cast<cxx::std::chrono::microseconds>(
        t.time_since_epoch(),
    ).count()
}

/// The counts since the last start(). Off, every call is one test: no
/// clock is read.
pub class StepCost {
    pub var  on:     bool  = false
    priv var _us:    [i64]
    priv var _items: [u64]

    pub fn StepCost(self) {
        self.start()
    }

    pub fn start(self) {
        self._us.clear()
        self._items.clear()
        for var p: usize = 0; p < (StepPhase::Count as usize); ++p {
            self._us.push(0)
            self._items.push(0)
        }
    }

    /// The clock, for add()'s `since`.
    pub fn tick(const self) -> i64 {
        return if self.on => step_clock_us() else => 0
    }

    pub fn count(self, p: StepPhase, items: usize) {
        if self.on {
            self._items[p as usize] += items as u64
        }
    }

    /// The time since `since` is `p`'s, and `since` is now: the next
    /// phase starts where this one ended.
    pub fn add(self, p: StepPhase, @inout since: i64, items: usize) {
        if !self.on {
            return
        }

        var now = step_clock_us()
        self._us[p as usize] += now - since
        self._items[p as usize] += items as u64
        since = now
    }

    pub fn line(const self, files: usize) -> string {
        var out = f"cost of {files} files:"
        for var p: usize = 0; p < (StepPhase::Count as usize); ++p {
            out += f"{if (p > 0) => "," else => ""} {step_phase_name(p as StepPhase)} {self._items[p]} in {self._us[p]} us"
        }

        return out
    }
}
