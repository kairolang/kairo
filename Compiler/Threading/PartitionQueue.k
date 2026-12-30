/// --- The Kairo Project ------------------- Threading/PartitionQueue.k --- ///
///
///   PartitionQueue: the lock-free circular task buffer of one pool thread.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/SmallFunction.hh"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Thread.hh" // SeqCell
ffi "c++" import "vector"

import Support::Tuning::WORKER_STACK_BYTES
import Threading::CacheLines::CACHE_LINE
import Threading::Task::Task
import builtin::base::alloc::Global
import std
import std::io

/// Default ring capacity, in tasks, for a PartitionQueue and so for each of
/// a ThreadPool's queues. A thread pushes to one queue and, when that is full,
/// to the next; past both it spins until a worker pops, so this is also how
/// many tasks a producer may queue ahead of the workers. Module scope: Kairo
/// has no class-level constant.
pub
const DEFAULT_QUEUE_SIZE: usize = 1 << 14

/// Lock-free circular buffer for per-thread task storage.
///
/// Implements a cache-aligned ring buffer with atomic sequence counters for
/// enqueue/dequeue coordination. Each queue supports concurrent
/// producers and consumers through relaxed atomic operations.
/// `push()` and `pop()` follow a bounded MPMC pattern using
/// `compare_exchange_weak` for contention resolution, while `steal()`
/// allows cross-queue task acquisition.
///
/// **Warning:**
/// - Capacity must be a power of two.
/// - Each cell maintains a monotonic sequence to prevent ABA hazards.
///
/// See Task, ThreadPool.
pub class PartitionQueue {
    /// Cache-aligned storage cell for a single task entry in the
    /// partitioned queue.
    ///
    /// The `Cell` struct represents one slot in the lock-free circular
    /// buffer backing each `PartitionQueue`. Each cell maintains an
    /// atomic sequence counter and a stored `Task`. Producers and consumers
    /// synchronize through the counter, without locks.
    ///
    /// The `seq` field, plus the cell's index in the ring, is its ticket:
    ///     - When `ticket == position`, the cell is available for enqueue.
    ///     - When `ticket == position + 1`, the cell contains a valid task for
    ///       dequeue.
    ///     - When `ticket` advances beyond the current window, the cell is
    ///       recycled for reuse.
    ///
    /// The `val` field holds the actual task to be executed.
    ///
    /// Each cell is cache-line aligned to prevent false sharing between adjacent
    ///     queue entries during concurrent access by multiple threads.
    ///
    /// ### Constructors and Operators
    ///     - Default constructor: Initializes an empty cell with `seq = 0`.
    ///     - Move constructor: Transfers ownership of the stored task and
    ///       sequence counter in a relaxed, lock-free manner for relocation
    ///       of queue buffers.
    ///     - Move assignment: Same as move construction, but guards self-
    ///       assignment and preserves sequence ordering.
    ///     - Copy operations: Explicitly deleted to enforce unique cell
    ///       ownership and prevent accidental data duplication.
    ///
    /// ### Memory Ordering
    ///     - `push()` and `pop()` load `seq` with acquire and store it with
    ///       release: whoever reads a ticket sees what was done to `val`
    ///       before the ticket was written.
    ///     - A move of the cell itself is relaxed: nobody else may use the
    ///       ring at that time.
    ///
    /// **Warning:**
    /// - Instances must not be copied.
    /// - Sequence counter integrity must be maintained; modifying `seq`
    /// directly outside queue operations can lead to corruption.
    /// - Cache-line alignment (`CACHE_LINE`) is mandatory for avoiding
    /// performance degradation due to false sharing.
    ///
    /// See PartitionQueue, Task, ThreadPool.
    ///
    /// The cell is Native/Thread.hh's SeqCell: Kairo has no `alignas`, and
    /// its move has to relax through the atomic counter.
    type Cell = kairo::SeqCell<Task, CACHE_LINE>

    /// The ring, zeroed memory that no cell is constructed in: a zero cell is
    /// an empty one, so the pages of a ring this large are taken as pushes
    /// reach them, never all at the start. Two facts make it so: a Task of zero
    /// bytes holds no callable, and a cell stores its ticket less its own
    /// index (_ticket, _set_ticket).
    priv var _buf:  unsafe *Self::Cell = &null
    priv var _mask: u64                = 0
    priv var _cap:  u64                = 0

    priv var _enqueue_pos: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)
    priv var _dequeue_pos: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)

    /// Constructs a partitioned queue with the specified capacity.
    ///
    /// ### Parameters
    /// - `cap_req`: Desired capacity (rounded up to next power of two).
    ///
    /// Allocates the internal circular buffer at the smallest power-of-two
    /// size greater than or equal to `cap_req`, every cell empty.
    ///
    /// **Warning:** Capacity must be a power of two for correct operation.
    ///
    /// See push, pop, steal.
    fn PartitionQueue(self, cap_req: usize) {
        // two at least: with one cell a full ticket (pos + 1) and a free one
        // (pos + _cap) are the same number
        var c: usize = 2

        while c < cap_req {
            c <<= 1
        }

        self._cap  = (c as u64)
        self._mask = ((c - 1) as u64)

        var        bytes = c * sizeof(Self::Cell)
        var unsafe *mem  = Global::alloc_zeroed(bytes, alignof(Self::Cell))
        if mem == &null {
            kairo::std::out_of_memory(bytes)
        }

        self._buf = unsafe (mem as unsafe *Self::Cell)
    }

    /// Destroys the tasks still queued. A popped cell's task was moved out, so
    /// no other cell holds anything to destroy.
    fn op finally (self) {
        var left = Task()
        while self.pop(&left) { }

        Global::free(
            unsafe (self._buf as unsafe *u8),
            (self._cap as usize) * sizeof(Self::Cell),
            alignof(Self::Cell),
        )
    }

    /// The sequence of the cell at `idx`, as the ticket system reads it.
    priv inline fn _ticket(self, cell: *Self::Cell, idx: usize) -> u64 {
        return cell->seq.load(kairo::std::MemoryOrder::acquire) + (idx as u64)
    }

    /// Publishes `ticket`: `pos + 1` or `pos + _cap` for a `pos` that maps to
    /// `idx`. So `seq` is a multiple of _cap in a free cell and one more in a
    /// full one, and a zero cell never reads as full. That holds when the
    /// positions wrap past 2^64 too: _cap divides it.
    priv inline fn _set_ticket(self, cell: *Self::Cell, idx: usize, ticket: u64) {
        cell->seq.store(ticket - (idx as u64), kairo::std::MemoryOrder::release)
    }

    /// Inserts a task into the queue.
    ///
    /// ### Parameters
    /// - `v`: Task to enqueue (moved on success).
    ///
    /// ### Returns
    /// `true` if the task was successfully enqueued, otherwise `false` if full.
    ///
    /// `v` is moved from only when the push succeeds (it returns true), and
    /// the caller keeps it whole across a failed attempt.
    inline fn push(self, @inout v: Task) -> bool {
        var pos = self._enqueue_pos.load(kairo::std::MemoryOrder::relaxed)

        while true {
            var idx   = ((pos & self._mask) as usize)
            var *cell = &self._buf[idx]
            var seq   = self._ticket(cell, idx)
            var dif   = (seq as i64) - (pos as i64)

            if dif == 0 {
                if self._enqueue_pos.compare_exchange_weak(
                    &pos,
                    pos + 1,
                    kairo::std::MemoryOrder::acq_rel,
                    kairo::std::MemoryOrder::relaxed,
                ) {
                    cell->val = std::move(v)
                    self._set_ticket(cell, idx, pos + 1)
                    return true
                }
            } else if dif < 0 {
                return false
            } else {
                kairo::thread_pause()
            }

            pos = self._enqueue_pos.load(kairo::std::MemoryOrder::relaxed)
        }
    }

    /// Removes a task from the queue.
    ///
    /// ### Parameters
    /// - `out`: Pointer to receive dequeued task.
    ///
    /// ### Returns
    /// `true` if successful, `false` if queue is empty.
    inline fn pop(self, out: *Task) -> bool {
        var pos = self._dequeue_pos.load(kairo::std::MemoryOrder::relaxed)

        while true {
            var idx   = ((pos & self._mask) as usize)
            var *cell = &self._buf[idx]
            var seq   = self._ticket(cell, idx)
            var dif   = (seq as i64) - ((pos + 1) as i64)

            if dif == 0 {
                if self._dequeue_pos.compare_exchange_weak(
                    &pos,
                    pos + 1,
                    kairo::std::MemoryOrder::release,
                    kairo::std::MemoryOrder::relaxed,
                ) {
                    *out = std::move(cell->val)
                    self._set_ticket(cell, idx, pos + self._cap)
                    return true
                }
            } else if dif < 0 {
                return false
            } else {
                kairo::thread_pause()
                pos = self._dequeue_pos.load(kairo::std::MemoryOrder::relaxed)
            }
        }
    }

    /// Attempts to steal a task from the queue.
    ///
    /// ### Parameters
    /// - `out`: Pointer to receive stolen task.
    ///
    /// ### Returns
    /// `true` if a task was stolen, otherwise `false`.
    inline fn steal(self, out: *Task) -> bool {
        return self.pop(out)
    }
}

// --- Test() ------------------------------------------------------------------
// The ring, a lap at a time from one thread, then under two producers and one
// thief. Each task writes down the item it stands for, so what comes out is
// checked against what went in.

class PartitionQueueChecks {
    var failed: i32 = 0

    fn that(self, ok: bool, what: string) {
        if !ok {
            io::println(f"PartitionQueue: {what}")
            self.failed += 1
        }
    }
}

fn partition_queue_test_task(to: *u64, item: u64) -> Task {
    var t = Task()
    t._fn = kairo::SmallFunction<64>(fn () |to, item| { *to = item })
    return t
}

/// Fills a ring made for `cap_req` tasks, checks that it refuses one more,
/// takes about half out and goes again, for more than four laps. `at` is the
/// position the ring starts from, a multiple of its capacity.
fn partition_queue_test_laps(c: *PartitionQueueChecks, cap_req: usize, at: u64) {
    var q   = PartitionQueue(cap_req)
    var cap = q._cap as usize
    if at != 0 {
        q._enqueue_pos.store(at)
        q._dequeue_pos.store(at)
        for var i: usize = 0; i < cap; ++i {
            q._buf[i].seq.store(at)
        }
    }

    var got:    u64 = 0
    var pushed: u64 = 0
    var popped: u64 = 0
    var out         = Task()
    c->that(!q.pop(&out), "an empty queue has nothing to pop")

    for var round: usize = 0; round < 9; ++round {
        while pushed - popped < cap as u64 {
            var t = partition_queue_test_task(&got, pushed)
            if !q.push(&t) {
                c->that(false, "a queue with room takes a push")
                return
            }

            pushed += 1
        }

        var extra = partition_queue_test_task(&got, u64::MAX)
        if q.push(&extra) {
            c->that(false, "a full queue refuses a push")
            return
        }

        c->that(
            extra._fn.valid(),
            "a refused push leaves the task with its caller",
        )

        for var n: usize = 0; n < cap / 2 + round % 2; ++n {
            if !q.pop(&out) {
                c->that(false, "a queue that holds a task pops one")
                return
            }

            out._fn()
            c->that(got == popped, "tasks come out in the order they went in")
            popped += 1
        }
    }

    while q.steal(&out) {
        out._fn()
        c->that(got == popped, "a steal takes the oldest task")
        popped += 1
    }

    c->that(popped == pushed, "every task comes out")
}

/// Items each producer of the race pushes.
const PARTITION_QUEUE_RACE_ITEMS: u64 = 50000

/// Threads 0 and 1 push, thread 2 steals. One producer's items must come out
/// as 0, 1, 2 and so on, which a lost, a doubled and a reordered one all break.
class PartitionQueueRace {
    var q:         *PartitionQueue
    var producing: kairo::std::Atomic<u32> = kairo::std::Atomic<u32>(2)
    var running:   kairo::std::Atomic<u32> = kairo::std::Atomic<u32>(3)
    /// The thief's: the next item due from each producer, and what came out
    /// of turn.
    var next:  [u64; 2]
    var wrong: u64      = 0

    fn PartitionQueueRace(self, q: *PartitionQueue) {
        self.q       = q
        self.next[0] = 0
        self.next[1] = 0
    }

    fn take(self, from: usize, item: u64) {
        if self.next[from] != item {
            self.wrong += 1
        }

        self.next[from] = item + 1
    }

    fn produce(self, id: usize) {
        for var item: u64 = 0; item < PARTITION_QUEUE_RACE_ITEMS; ++item {
            var t = Task()
            t._fn = kairo::SmallFunction<64>(
                fn () |self, id, item| {
                    self.take(id, item)
                },
            )

            while !self.q->push(&t) {
                kairo::thread_pause()
            }
        }

        self.producing.fetch_sub(1)
    }

    fn consume(self) {
        var t = Task()
        while true {
            // read before the steal: empty after the last push is empty for good
            var last = self.producing.load() == 0
            if self.q->steal(&t) {
                t._fn()
            } else if last {
                return
            } else {
                kairo::thread_pause()
            }
        }
    }

    fn worker_loop(self, id: usize) {
        if id < 2 {
            self.produce(id)
        } else {
            self.consume()
        }

        self.running.fetch_sub(1)
    }
}

fn partition_queue_test_race(c: *PartitionQueueChecks) {
    var q    = PartitionQueue(256)
    var race = PartitionQueueRace(&q)
    kairo::spawn_pool_workers(unsafe &race, 3, WORKER_STACK_BYTES)
    while race.running.load() > 0 {
        kairo::thread_pause()
    }

    c->that(race.wrong == 0, "a thief sees each producer's tasks in order")
    c->that(
        race.next[0] == PARTITION_QUEUE_RACE_ITEMS && race.next[1] == PARTITION_QUEUE_RACE_ITEMS,
        "a thief sees every task of both producers",
    )
}

pub fn Test() -> i32 {
    var c = PartitionQueueChecks()
    partition_queue_test_laps(&c, 1, 0)
    partition_queue_test_laps(&c, 2, 0)
    partition_queue_test_laps(&c, 8, 0)
    partition_queue_test_laps(&c, DEFAULT_QUEUE_SIZE, 0)
    // the positions pass 2^63, then 2^64
    partition_queue_test_laps(&c, 8, (1 as u64 << 63) - 16)
    partition_queue_test_laps(&c, 8, u64::MAX - 15)
    partition_queue_test_race(&c)
    return if (c.failed == 0) => 0 else => 1
}
