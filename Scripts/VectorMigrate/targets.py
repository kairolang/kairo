"""The five-way stage of Scripts/VectorMigrate: what each flow class should become.

build.py groups the declarations whose values flow into each other into classes and says
whether the tool can rewrite a class (CONVERT, MANUAL, KEEP, LLVM). This stage says what
each class becomes, and records a reason and a confidence for it:

    [T]            a Kairo vector: the default;
    [const T;]     a slice: a parameter that reads the vector and keeps nothing of it
    [T;]           past the call ('const' when nothing writes an element through it);
    [T; N]         a fixed array: one owner, built with a constant count, never resized;
    StackBuf       a local built and dropped in one function, with a small bound, within
                   the limits of kairo::std::StackBuf<T, N> (Native/Types.hh): an element
                   trivially copied and destroyed, never copied, moved, returned, stored,
                   looped over or handed to a function;
    FrozenList     the field of a record that lives in an arena (or that owns one), filled
    ArenaList      by whole values in one place and then only read (FrozenList), growing
    scoped [T]     in several places or with element addresses held across a growth
                   (ArenaList), or filled in one function of a record nothing destroys
                   (a [T] under an allocator scope, which needs an adapter over the
                   compiler's arena before it can be written);
    keep C++       a pin says C++ takes or gives the value (keep LLVM: an LLVM range).

A decision is the class's: every declaration of a class is given its part in it (the
owner, a name of the owner's vector, a view, a builder). The one cut made in a class is
at a 'const' parameter that becomes a slice: an argument does not tie its declaration to
such a parameter, so a helper that only reads a vector does not tie its callers to each
other. The cut holds while every argument's class ends as contiguous Kairo storage;
otherwise the parameter goes back into the class of its arguments.

Confidence is 'high' when the facts of the walk prove the rule and 'low' when the rule
rests on a heuristic or the class has uses the walk does not model.
"""
import bisect
import random
import re
from collections import Counter, defaultdict

READS = {"size", "empty", "back", "front", "at"}
PUSHES = {"push_back", "emplace_back", "insert"}
SMALL_MAX = 16     # the largest bound a StackBuf candidate may show
# What kairo::std::StackBuf offers of the members the tool sees called on a std::vector
# ('empty' as is_empty; 'emplace_back' of one value as push_back; a reserve is dropped,
# its count being the buffer's own).
STACK_BUF_HAS = {"push_back", "emplace_back", "size", "empty", "clear", "data", "reserve"}
ARRAY_MAX = 4096   # the largest count a fixed array is proposed for
CONTIGUOUS = {"[T]", "scoped [T]", "[T; N]"}
SLICES = {"[const T;]", "[T;]"}

# A MANUAL class with one of these among its reasons has flows the walk did not see: the
# target chosen for it rests on incomplete facts.
UNKNOWN_FLOW = ("cannot follow", "does not model", "not resolved when", "closure's parameter",
                "container that holds the vector", "is an argument of", "reached through the type",
                "resolves per instance", "used as a value", "is an operator", "virtual or an interface",
                "@create and other forwarding", "gave no row for", "no vector the walk can see",
                "macro expansion", "generic element", "does not name the vector", "does not model",
                "no source range")

# A keep pin that hands C++ the vector's iterators or its storage, not the vector: the call
# is rewritten (a slice has sort, reverse, contains, data) and the vector need not stay.
STORAGE = "its iterators or storage are handed to C++"
NESTED = "the vector is an argument of "
# What ArenaList offers of the members the tool sees called on a std::vector.
ARENA_LIST_HAS = {"push_back", "emplace_back", "pop_back", "size", "empty", "clear", "back", "front", "at"}

INDEXED = re.compile(rb"for\s+var\s+(\w+)\s*(?::\s*\w+)?\s*=\s*(\d+)\s*;\s*(\w+)\s*(<=|<)\s*(\d+)\s*;"
                     rb"\s*(?:\+\+\s*(\w+)|(\w+)\s*\+\+|(\w+)\s*\+=\s*1)\s*$")
RANGED = re.compile(rb"for\s+\w+\s+in\s+(\d+)\s*\.\.(=?)\s*(\d+)\s*$")


def literal(text: bytes):
    """The value of an integer literal, or None."""
    t = text.strip().replace(b"_", b"")
    m = re.fullmatch(rb"(\d+)(?:[ui](?:8|16|32|64|size))?", t)
    return int(m.group(1)) if m else None


class Stage:
    def __init__(self, B, a, model, tree, walked):
        self.B, self.a, self.m, self.tree, self.walked = B, a, model, tree, walked
        m = model
        # y's value flows into x: out[y] lists the x, inn[x] the y.
        self.out, self.inn = defaultdict(list), defaultdict(list)
        for x, y, f, line, why, s, e in m.edges:
            self.out[y].append((x, f, line, why, s, e))
            self.inn[x].append((y, f, line, why, s, e))
        self.fn_spans = {f: sorted(set(v)) for f, v in m.fns.items()}
        self.fn_by_key = {}
        for f, v in m.fns.items():
            for s, e, key, kind, name in v:
                self.fn_by_key.setdefault(key, (f, s, e, kind, name))
        self.loop_spans = {f: sorted(set(v)) for f, v in m.loops.items()}
        # Where each known record starts, per file.
        self.records = defaultdict(set)
        known = set(m.owners.values()) | set(m.made) | set(m.holds)
        for owners in m.holds.values():
            known |= owners
        for r in known:
            at = r.rsplit(":", 1)[1]
            if at.isdigit():
                self.records[B.key_file(r)].add(int(at))
        self.records = {f: sorted(v) for f, v in self.records.items()}
        # The classes as build.py's report has them: what an argument ties together.
        self.base = B.Decider(a, model, tree, walked, audit=False)
        self.not_view, self.soft, self.dropped, self.twins, self._spelled = {}, {}, {}, {}, None
        slices, arrays, bufs, rounds = self.slice_candidates(), {}, {}, 0
        while True:
            rounds += 1
            self.stack_miss = {}
            self.d = B.Decider(a, model, tree, walked, slices=slices, arrays=arrays, stackbufs=bufs, audit=False)
            self.decide()
            drop = self.unfit_slices()
            found = {c["owner"]: c for c in self.cls.values() if c["target"] == "[T; N]"}
            stack = {c["owner"]: c for c in self.cls.values() if c["target"] == "StackBuf"}
            if (not drop and set(found) == set(arrays) and set(stack) == set(bufs)) or rounds > 24:
                break
            for k, why in drop.items():
                slices.pop(k, None)
                self.dropped[k] = why
            arrays, bufs = found, stack
        self.settle()

    # --- places ----------------------------------------------------------------------------

    def fn_at(self, file: str, off: int):
        """The innermost function or closure that holds byte 'off': (key, kind, name)."""
        spans = self.fn_spans.get(file, [])
        i = bisect.bisect_right(spans, (off, float("inf"))) - 1
        while i >= 0:
            s, e, key, kind, name = spans[i]
            if s <= off < e:
                return key, kind, name
            i -= 1
        return None, "", ""

    def trips(self, file: str, off: int, decl: int):
        """How often the statement at 'off' runs for each run of the declaration at 'decl':
        the product of the trip counts of the loops that hold the first and not the
        second, or None when one of them has no constant count in its header."""
        text, n = self.d.text(file), 1
        for s, e, kind, hdr in self.loop_spans.get(file, []):
            if s > off:
                break
            if not (s <= off < e) or s <= decl < e:
                continue
            head = text[s:hdr] if hdr > s else b""
            got = None
            if kind == "indexed":
                got = INDEXED.search(head.strip())
            elif kind == "ranged":
                got = RANGED.search(head.strip())
            if got is None:
                return None
            if kind == "indexed":
                var, step = got.group(1), got.group(6) or got.group(7) or got.group(8)
                if got.group(3) != var or step != var:
                    return None
                count = int(got.group(5)) - int(got.group(2)) + (1 if got.group(4) == b"<=" else 0)
            else:
                count = int(got.group(3)) - int(got.group(1)) + (1 if got.group(2) else 0)
            if count < 0:
                return None
            n *= count
        return n

    def in_loop(self, file: str, off: int) -> bool:
        return any(s <= off < e for s, e, _k, _h in self.loop_spans.get(file, []))

    # --- what a declaration is -------------------------------------------------------------

    def role(self, k: str) -> str:
        """store: a field or a global, which holds its vector for as long as its owner
        lives; temp: a local, a by-value parameter or a return value, which holds one for
        a call; name: a pointer, an @inout or const parameter, a loop binder, which names
        another declaration's vector; type: a type alias."""
        n = self.m.nodes.get(k)
        if n is None:
            return "name"
        if n.kind == "alias":
            return "type"
        if "ptr" in n.flags or k in self.m.refers:
            return "name"
        if n.kind in ("field", "global"):
            return "store"
        if n.kind in ("local", "return"):
            return "temp"
        return "temp" if n.mode in ("value", "move") else "name"

    def events(self, k: str) -> list:
        """Where the vector of 'k' changes its size or its storage: (file, offset, line, what).
        A fresh vector assigned to it ('v = cxx::std::vector<T>()') is one: the walk
        writes no flow for a construction, only its spelling."""
        out = [(mem["file"], mem["ns"], mem["line"], mem["name"]) for mem in self.m.members.get(k, [])
               if mem["name"] in self.B.GROWS]
        out += [(f, s, line, "assigned") for _y, f, line, why, s, _e in self.inn.get(k, []) if why == "assigned"]
        n = self.m.nodes.get(k)
        if n is not None and n.kind != "return":
            for form, file, s, _b, _e, _end, name_end in self.m.sites.get(k, []):
                if form == "ctor" and not name_end and not self.own_initialiser(k, file, s):
                    out.append((file, s, self.base.line_col(file, s)[0], "assigned"))
        return out

    def own_initialiser(self, k: str, file: str, at: int) -> bool:
        """True when the construction at 'at' initialises the declaration 'k' itself:
        nothing but '=' stands between its written type and the construction."""
        span = self.m.type_spans.get(k)
        if span is None or span[0] != file or at < span[1]:
            return False
        return self.B.squeeze(self.base.text(file)[span[2]:at].decode(errors="replace")) in ("=", "")

    def named(self, k: str) -> str:
        n = self.m.nodes.get(k)
        return f"{n.kind} '{n.name}' ({n.file}:{n.line})" if n else k

    def element(self, k: str) -> str:
        """The element type of 'k' as written at its outermost spelling, or ''."""
        best = None
        for form, file, s, b, e, end, _n in self.m.sites.get(k, []):
            if best is None or s < best[1]:
                best = (file, s)
        for built in self.m.ctor_args.get(k, []):
            if best is None:
                best = (built["file"], built["cs"])
        if best is None:
            return ""
        text = self.d.text(best[0])
        b = self.B.opener_end(text, best[1])
        gt = self.B.closer(text, b) if b > 0 else -1
        return text[b:gt].decode(errors="replace").strip() if gt > 0 else ""

    # --- slices ----------------------------------------------------------------------------

    def view_shape(self, k: str):
        """(kind, reason, passes on to): kind is 'const' or 'mut' when parameter 'k' reads
        its vector, or writes elements of it, and neither grows it nor keeps it past the
        call; None with the reason otherwise."""
        m, B = self.m, self.B
        n = m.nodes.get(k)
        if n is None or n.kind != "param":
            return None, "it is not a parameter", ()
        if n.flags & {"unres", "dep", "fixed", "view"}:
            return None, "its element is generic, unresolved, an LLVM view or cannot be moved", ()
        shape = B.squeeze(n.text)
        ptr = "ptr" in n.flags
        if not ptr and shape != B.vector_part(n.text):
            return None, "its type is not the vector alone", ()
        if ptr and not re.fullmatch(r"(unsafe)?\*(const)?" + re.escape(B.vector_part(n.text)), shape):
            return None, "its type is not one pointer to the vector", ()
        if n.mode == "move":
            return None, "it takes the vector over (@move)", ()
        if m.pins.get(k):
            return None, m.pins[k][0][4], ()
        if self.base.untied(k, n):
            return None, "its function is not tied to every call of it", ()
        if k in m.captured:
            return None, "a closure reads it, and may keep it past the call", ()
        if m.moves.get(k) or m.copies.get(k):
            return None, "its whole value is taken (copied or moved): the function wants a vector of its own", ()
        if m.nullable.get(k):
            return None, "it may be null, and a slice cannot say so", ()
        names = sorted({mem["name"] for mem in m.members.get(k, [])} - READS)
        if names:
            return None, f"'{names[0]}' is called on it", ()
        for _y, _f, line, why, _s, _e in self.inn.get(k, []):
            if not why.startswith("passed to"):
                return None, f"it is {why} in its function (line {line})", ()
        on = []
        writes = bool(m.writes.get(k) or m.borrows.get(k)) or any(not c for _f, _l, _a, c in m.binders.get(k, []))
        for x, _f, line, why, _s, _e in self.out.get(k, []):
            if why == "loop binder":
                # The binder names an element that is itself a vector.
                if m.pins.get(x):
                    return None, f"a loop binder over it: {m.pins[x][0][4]}", ()
                if any(mem["name"] not in READS for mem in m.members.get(x, [])) or m.writes.get(x):
                    writes = True
            elif why.startswith("passed to"):
                on.append(x)
            else:
                return None, f"its value is kept past the call: {why} (line {line})", ()
        if n.mode == "const":
            return "const", "", on
        if n.mode == "value" and not ptr and writes:
            return None, "it changes the copy it is given", ()
        return ("mut" if writes else "const"), "", on

    def sources(self, k: str, views) -> set:
        """The declarations whose vectors reach view 'k' as an argument, through other
        views as well."""
        out, seen, work = set(), {k}, [k]
        while work:
            v = work.pop()
            for y, _f, _l, why, _s, _e in self.inn.get(v, []):
                if not why.startswith("passed to"):
                    continue
                if y in views:
                    if y not in seen:
                        seen.add(y)
                        work.append(y)
                else:
                    out.add(y)
        return out

    def grows_during_call(self, k: str, views):
        """Why a slice in place of parameter 'k' could dangle during a call: a vector the
        argument may be (a field, a global, one named through a pointer of the argument's
        class) changes its size inside the function. A const reference follows such a
        growth; a pointer and a length do not."""
        m = self.m
        fn = m.fn_of.get(k)
        span = self.fn_by_key.get(fn[0]) if fn else None
        if span is None:
            return "the range of its function is not known"
        file, s, e, _kind, _name = span
        classes = {self.base.ids[y] for y in self.sources(k, views) if y in self.base.ids}
        classes.add(self.base.ids[k])
        for c in sorted(classes):
            for y in self.base.classes[c]:
                # A local or a by-value parameter of the function is storage of its own.
                if self.role(y) == "temp":
                    continue
                for f, off, line, what in self.events(y):
                    if f == file and s <= off < e:
                        return (f"a vector of its class ({self.named(y)}) changes size inside the function "
                                f"('{what}', line {line}): a slice of it would dangle where a const reference does not")
        return None

    def slice_candidates(self) -> dict:
        """The 'const' parameters that become slices, as {key: 'const'}; the other
        parameters with a view's shape go to self.soft (a person rewrites those)."""
        m, shapes = self.m, {}
        for k in m.nodes:
            kind, why, on = self.view_shape(k)
            if kind:
                shapes[k] = (kind, on)
            elif m.nodes[k].kind == "param":
                self.not_view[k] = why
        changed = True
        while changed:
            changed = False
            for k, (kind, on) in list(shapes.items()):
                lost = [x for x in on if x not in shapes]
                # A value read here and written by the parameter it is passed on to.
                wrote = [x for x in on if x in shapes and shapes[x][0] == "mut"]
                why = None
                if lost:
                    why = f"it passes its vector on to {self.named(lost[0])}, which is no view"
                elif wrote and kind == "const" and m.nodes[k].mode != "const":
                    shapes[k] = ("mut", on)
                    changed = True
                    continue
                elif m.nodes[k].mode == "const" and "ptr" not in m.nodes[k].flags:
                    why = self.grows_during_call(k, shapes)
                if why:
                    del shapes[k]
                    self.not_view[k] = why
                    changed = True
        cut = {}
        for k, (kind, _on) in shapes.items():
            n = m.nodes[k]
            if n.mode == "const" and "ptr" not in n.flags and self.base.in_scope(n.file):
                cut[k] = "const"
            else:
                self.soft[k] = kind
        return cut

    def slice_confidence(self, k: str):
        """('high' | 'low', why) for the slice parameter 'k'."""
        m, d = self.m, self.d
        srcs = self.sources(k, d.slices)
        shared = sorted(y for y in srcs if self.role(y) != "temp")
        if shared:
            return "low", (f"an argument of it is {self.named(shared[0])}, storage other code can reach "
                           "while the call runs: a slice does not follow its vector when that grows")
        # A caller's local is out of the callee's reach unless something else names it:
        # a closure that captured it, or a pointer to a vector of its class kept in a
        # field or a global.
        for y in sorted(srcs):
            if y in m.captured:
                return "low", f"an argument of it is {self.named(y)}, which a closure also reads"
            for z in self.base.classes[self.base.ids[y]] if y in self.base.ids else ():
                n = m.nodes.get(z)
                if n is not None and n.kind in ("field", "global") and "ptr" in n.flags:
                    return "low", (f"a pointer to a vector of its argument's class is kept in {self.named(z)}: "
                                   "the vector can be grown through it while the slice is read")
        for y, f, line, why, _s, _e in self.inn.get(k, []):
            if not why.startswith("passed to"):
                continue
            for x2, f2, line2, why2, _s2, _e2 in self.out.get(y, []):
                if x2 != k and x2 not in d.slices and f2 == f and line2 == line and why2.startswith("passed to"):
                    return "low", (f"the call at {f}:{line} also hands the same vector to {self.named(x2)}, "
                                   "which may grow it while the slice is read")
        if not srcs:
            return "high", "no call of it is in the walked code"
        return "high", "every argument is a local, a by-value parameter or a temporary of its caller"

    def unfit_slices(self) -> dict:
        """The slice parameters an argument of which ends as storage that gives no slice."""
        d, drop = self.d, {}
        for k in d.slices:
            for y, f, line, why, _s, _e in self.inn.get(k, []):
                if not why.startswith("passed to") or y in d.slices or y not in d.ids:
                    continue
                t = self.node_target(d.ids[y], y)[1]
                if t not in CONTIGUOUS and t not in SLICES:
                    drop[k] = f"an argument of it ({f}:{line}) is {self.named(y)}, which becomes {t}: that gives no slice"
                    break
            # A slice parameter is alone in its class with the binders of the loops over
            # it: one that hands its vector on to a parameter that stays a reference
            # shares that parameter's class, and its arguments' with it.
            binders = {x for x, _f, _l, why, _s, _e in self.out.get(k, []) if why == "loop binder"}
            others = sorted(x for x in d.classes[d.ids[k]] if x != k and x not in binders)
            if k not in drop and others:
                drop[k] = f"it hands its vector on to {self.named(others[0])}, which stays a reference"
                self.soft[k] = "const"
            # A function that goes when its callers pass Kairo vectors is not respelled.
            if k not in drop and self.fn_twin(self.m.fn_of.get(k, (None,))[0]):
                drop[k] = "its function has an overload that already takes the Kairo vector"
            # A slice the tool cannot spell must not hold back the class it was cut from.
            if k not in drop and d.verdict[d.ids[k]] != "CONVERT":
                why = d.why[d.ids[k]]
                drop[k] = "the tool cannot write it as a slice" + (f": {why[0][1]}" if why else "")
            # Only a slice the facts prove safe is cut out of its class and written: the
            # others stay const references, which follow a vector that grows.
            if k not in drop:
                conf, why = self.slice_confidence(k)
                if conf == "low":
                    drop[k] = why
                    self.soft[k] = "const"
        return drop

    # --- owners ----------------------------------------------------------------------------

    def decide(self):
        d = self.d
        self.cls = {}
        for i, c in enumerate(d.classes):
            sl = [k for k in c if k in d.slices]
            if sl:
                conf, why = self.slice_confidence(sl[0])
                self.cls[i] = dict(target="[const T;]", conf=conf, owner=sl[0],
                                   reason="a const parameter that only reads its vector and keeps nothing of it; " + why)
            else:
                self.cls[i] = self.owner_class(i, c)

    def owner_class(self, i: int, c: list) -> dict:
        d, order = self.d, lambda w: (self.B.place_key(w[0]), w[1])
        v, why, all_why = d.verdict[i], d.why[i], d.reasons[i]
        first = sorted(set(why), key=order)[0] if why else ("", "")
        kept = sorted((w for w in set(all_why["keep"]) if STORAGE not in w[1]), key=order)
        if kept:
            return dict(target="keep C++", conf="high", owner=None, reason=f"{kept[0][1]} ({kept[0][0]})")
        if v == "LLVM":
            return dict(target="keep LLVM", conf="high", owner=None,
                        reason=f"{first[1] or 'its element is an LLVM view'} ({first[0]}): llvm::SmallVector, "
                               "as build.py writes it")
        nested = self.nested_in_cxx(c)
        if nested and not [k for k in c if self.role(k) in ("store", "temp") and k not in nested]:
            k = sorted(nested)[0]
            return dict(target="keep C++", conf="low", owner=None, manual=nested[k],
                        reason=f"{nested[k]}: it changes type when that container does, not on its own")
        res = self.array(i, c) or self.arena(i, c) or self.stackbuf(i, c)
        if res is None:
            res = dict(target="[T]", conf="high", owner=None,
                       reason="it owns a vector that grows without a proven bound and no arena owns it")
            miss = [self.stack_miss[k] for k in c if k in self.stack_miss]
            if miss:
                res["reason"] = f"a small local that is no StackBuf: {miss[0]}"
        if nested:
            k = sorted(nested)[0]
            res["conf"], res["nested"] = "low", nested
            res["manual"] = (f"{nested[k]}, which stays C++ until that container changes: values pass between "
                             "it and the rest of the class, a copy at that edge")
        if any(any(u in w for u in UNKNOWN_FLOW) for _p, w in all_why["manual"]):
            res["conf"] = "low"
            res["reason"] += "; the walk does not see every use of the class"
        storage = sorted((w for w in set(all_why["keep"]) if STORAGE in w[1]), key=order)
        if storage:
            # Its verdict is KEEP in the plain report: the tool writes no edit for it.
            res["manual"] = (f"{storage[0][1]} ({storage[0][0]}; {len(storage)} such call(s)): each is respelled on "
                             "the Kairo vector (sort, reverse, contains, data)")
        twin = self.twin_of(c)
        if twin and res["target"] in ("[T]", "StackBuf", "[T; N]", "scoped [T]"):
            other = sorted(set(all_why["manual"]), key=order)
            res["manual"] = twin + (f"; also: {other[0][1]} ({other[0][0]})" if other else "")
        return res

    def exact(self, k: str) -> bool:
        """True when the type of 'k' is the vector itself, or pointers to it."""
        n = self.m.nodes.get(k)
        if n is None or not n.written:
            return n is not None
        shape = re.sub(r"^(unsafe|const|\*|\?)+", "", self.B.squeeze(n.text))
        return shape.rstrip("?") == self.B.vector_part(n.text)

    def nested_in_cxx(self, c: list) -> dict:
        """The declarations of the class that hold their vector as an argument of an LLVM
        or C++ template (a DenseMap's value), each with a phrase that says so."""
        m, out = self.m, {}
        for k in sorted(c):
            n = m.nodes.get(k)
            for _kind, _f, _l, _c, why in m.pins.get(k, []):
                if not why.startswith(NESTED) or n is None:
                    continue
                name = why[len(NESTED):]
                if re.search(r"(llvm|cxx::std|clang)::(\w+::)*" + re.escape(name) + r"\s*<", n.text):
                    out[k] = f"{self.named(k)} holds its vector inside the C++ container {name}"
        return out

    def signature(self, file: str, start: int, end: int, respell: bool) -> str:
        """The name and parameter list of the function at [start, end), without the
        parameters' names and without spaces; with 'respell', each cxx::std::vector<T> in
        it written as the Kairo vector [T]."""
        B, text = self.B, self.d.text(file)
        fn = re.search(rb"\bfn\b", text[start:end])
        i = text.find(b"(", start, end)
        if fn is None or i < 0:
            return ""
        depth, j = 0, i
        while j < end:
            ch = text[j:j + 1]
            if ch == b"(":
                depth += 1
            elif ch == b")":
                depth -= 1
                if depth == 0:
                    break
            j += 1
        sig = text[start + fn.end():j + 1]
        if respell:
            while True:
                at = sig.find(b"cxx::std::vector")
                b = B.opener_end(sig, at) if at >= 0 else -1
                gt = B.closer(sig, b) if b > 0 else -1
                if gt < 0:
                    break
                sig = sig[:at] + b"[" + sig[b:gt] + b"]" + sig[gt + 1:]
        sig = re.sub(rb"([(,]\s*(?:@\w+\s+|const\s+)*)\w+\s*:(?!:)", rb"\1:", sig)
        return B.squeeze(sig.decode(errors="replace"))

    def fn_twin(self, fn: str):
        """Why the function 'fn' cannot be respelled in place: an overload beside it has
        the parameter list this one would have with Kairo vectors, so the rewrite would
        declare that overload twice. None when there is no such overload."""
        span = self.fn_by_key.get(fn)
        if span is None:
            return None
        if fn not in self.twins:
            file, s, e, kind, name = span
            mine, self.twins[fn] = self.signature(file, s, e, True), None
            for s2, e2, key2, kind2, name2 in self.fn_spans.get(file, []):
                if key2 != fn and name2 == name and kind2 != "closure" and mine and \
                        self.signature(file, s2, e2, False) == mine:
                    text = self.d.text(file)
                    self.twins[fn] = (f"'{name}' ({file}:{text.count(b'\n', 0, s) + 1}) has an overload that "
                                      f"already takes the Kairo vector (line {text.count(b'\n', 0, s2) + 1}): "
                                      "respelling this one would declare it twice; it goes when its callers "
                                      "pass Kairo vectors")
        return self.twins[fn]

    def twin_of(self, c: list):
        """The reason of fn_twin for the first function a parameter or the return of
        which is in class 'c'."""
        m = self.m
        for k in sorted(c):
            n = m.nodes.get(k)
            if n is None or n.kind not in ("param", "return"):
                continue
            twin = self.fn_twin(k[:-len("#ret")] if n.kind == "return" else m.fn_of.get(k, (None,))[0])
            if twin:
                return twin
        return None

    def array(self, i: int, c: list):
        """[T; N]: one owner, built with a constant count and never resized or assigned."""
        m = self.m
        owners = [k for k in c if self.role(k) in ("store", "temp")]
        if len(owners) != 1:
            return None
        o = owners[0]
        n = m.nodes[o]
        if n.kind not in ("local", "field", "global") or m.copies.get(o) or m.moves.get(o):
            return None
        if o in m.captured or self.inn.get(o) or not self.exact(o):
            return None
        for x, _f, _l, why, _s, _e in self.out.get(o, []):
            passed = why.startswith("passed to") and (x in self.d.slices or self.role(x) == "name")
            if why != "loop binder" and not passed:
                return None
        events = [(k,) + e for k in c for e in self.events(k)]
        built = m.ctor_args.get(o, [])
        count, how = None, ""
        if len(built) == 1 and not events and len(built[0]["args"]) in (1, 2):
            a = built[0]["args"][0]
            count = literal(self.d.text(built[0]["file"])[a[0]:a[1]])
            how = "constructed with a constant count"
        elif not built and len(events) == 1 and events[0][0] == o and events[0][4] == "resize":
            mem = [x for x in m.members[o] if x["name"] == "resize"][0]
            first = min(x["ns"] for x in m.members[o] if x["file"] == mem["file"])
            place = self.fn_at(mem["file"], mem["ns"])
            if mem["args"] and mem["stmt"] and mem["ns"] == first and (n.kind == "local" or place[1] == "ctor"):
                count = literal(self.d.text(mem["file"])[mem["args"][0][0]:mem["args"][0][1]])
                how = "sized once with a constant count" + ("" if n.kind == "local" else " in its constructor")
        if count is None or count == 0 or count > ARRAY_MAX:
            return None
        elem = self.element(o)
        if "".join(elem.split()) in ("bool", ""):
            return None
        return dict(target="[T; N]", conf="high", owner=o, n=count,
                    reason=f"{how} ({count}) and never resized, assigned or handed over whole: [{elem}; {count}]")

    def arena_kind(self, r):
        """How the record 'r' is stored: ('plain' | 'cleanup' | 'mixed' | 'placed' | 'phase' |
        'none', whether that is all the walk saw, a phrase). plain: built in an arena that
        never runs its destructor; cleanup: built in an arena that runs it when it is torn
        down; placed: built with construct_at in memory its builder got elsewhere (an
        arena, in this tree), where the walk does not know what destroys it; phase: it,
        or a record that holds it by value, holds an arena of its own."""
        m = self.m
        if r is None:
            return "none", True, ""
        seen, work, fams, heap, places = set(), [r], set(), False, []
        while work:
            x = work.pop()
            if x in seen:
                continue
            seen.add(x)
            for fam in sorted(m.made.get(x, ())):
                fams.add(fam)
                if fam != "value":
                    places.append(m.made_at.get((x, fam), ""))
            for own in sorted(m.holds.get(x, ())):
                if (own, x) in m.held_as_element:
                    heap = True   # held in a vector's block, on the heap
                else:
                    work.append(own)
        arena = fams & {"plain", "cleanup"}
        sure = "value" not in fams and not heap
        where = min(places, key=self.B.place_key) if places else ""
        if arena:
            kind = "plain" if arena == {"plain"} else "cleanup" if arena == {"cleanup"} else "mixed"
            return kind, sure and "placed" not in fams, f"its record is built in an arena ({where})"
        if "placed" in fams:
            return "placed", sure, f"its record is placed with construct_at in memory from an arena ({where})"
        if any(x in m.arena_owners for x in seen):
            return "phase", False, "its record holds an arena of its own"
        return "none", True, ""

    def arena(self, i: int, c: list):
        """The arena family, for a class whose vector is held by a record in an arena."""
        m, d = self.m, self.d
        stores = [k for k in c if self.role(k) == "store"]
        if not all(self.exact(k) for k in stores):
            return None
        kinds = {k: self.arena_kind(m.owners.get(k)) for k in stores}
        ar = sorted(k for k in stores if kinds[k][0] != "none")
        if not ar:
            return None
        o = ar[0]
        kind, sure, phrase = kinds[o]
        others = sorted(k for k in stores if k not in ar)
        if others or len({kinds[k][0] for k in ar}) > 1:
            other = others[0] if others else [k for k in ar if kinds[k][0] != kind][0]
            return dict(target="[T]", conf="low", owner=o,
                        reason=f"{self.named(o)}: {phrase}, but the class also holds its values in {self.named(other)}, "
                               "which is stored another way: one container type has to serve both")
        names = [k for k in c if self.role(k) != "temp"]
        events = [(k,) + e for k in names for e in self.events(k)]
        fills = [e for e in events if e[4] != "assigned"]
        fns = sorted({self.fn_at(e[1], e[2])[0] or f"{e[1]}:{e[2]}" for e in events})
        written = sorted((w for k in names for w in m.writes.get(k, []) if w[3] != "called"),
                         key=lambda w: (w[0], w[1]))
        held = d.held_borrows(c)
        flags = set()
        for k in ar:
            flags |= m.nodes[k].flags & {"triv", "own"}
        triv = flags == {"triv"}
        conf = "high" if sure and kind in ("plain", "cleanup", "mixed") else "low"
        base = f"{self.named(o)}: {phrase}"
        lacks = sorted({mem["name"] for k in c for mem in m.members.get(k, [])} - ARENA_LIST_HAS - {"reserve"})
        lack = ""
        if lacks:
            more = f" (nor {len(lacks) - 1} more of the members called)" if len(lacks) > 1 else ""
            lack = f"; ArenaList has no '{lacks[0]}'{more}"
        if held:
            return dict(target="ArenaList", conf="low" if lack or not sure else conf, owner=o,
                        reason=f"{base}; {held[0][1]} ({held[0][0]}): its elements must not move when it grows{lack}")
        if not sure and kind != "phase":
            return dict(target="[T]", conf="low", owner=o,
                        reason=f"{base}, and elsewhere by value or inside a heap vector: a container that lives in "
                               "an arena does not fit a record that is also an ordinary value")
        if not triv:
            return dict(target="[T]", conf="low", owner=o,
                        reason=f"{base}; its element owns memory (it is not trivially copied and destroyed), which "
                               "FrozenList cannot hold and an arena never releases: a vector on the global heap, "
                               "as it is today")
        if triv and not fills and not written:
            how = (f"it is given whole values in {len(events)} place(s)" if events else
                   "it is given its value when its record is built")
            return dict(target="FrozenList", conf=conf if events or self.inn.get(o) else "low", owner=o,
                        reason=f"{base}; {how} and after that only read; its element is trivially copied")
        # One function fills it once only when that function is where its record is built.
        builds = len(fns) == 1 and self.builds_record(fns[0], m.owners.get(o))
        place = self.fn_by_key.get(fns[0], ("", 0, 0, "", fns[0]))[4] if fns else ""
        if triv and builds and not [w for w in written if self.fn_at(w[0], w[1])[0] != fns[0]]:
            return dict(target="FrozenList", conf=conf, owner=o,
                        reason=f"{base}; every fill of it is in the function that builds its record ('{place}') and "
                               "after that it is only read: build it there, then freeze it; its element is "
                               "trivially copied")
        loops = [e for e in fills if e[4] in PUSHES and self.in_loop(e[1], e[2]) and not self.reserved(e)]
        if len(fns) > 1 or loops or (fns and not builds):
            how = (f"it grows in {len(fns)} functions" if len(fns) > 1 else
                   f"it is pushed to in a loop with no reserve before it ({loops[0][1]}:{loops[0][3]})" if loops else
                   f"it grows in '{place}', which is not where its record is built, so once per call of it")
            return dict(target="ArenaList", conf="low" if lack else conf, owner=o,
                        reason=f"{base}; {how}: a vector in a bump arena would abandon a block at each growth{lack}")
        if kind == "plain" and sure:
            place = place or "its constructor"
            return dict(target="scoped [T]", conf="high", owner=o,
                        reason=f"{base}, which never runs a destructor; every growth of it is in one function "
                               f"('{place}'), where the allocator scope would open: its block is never freed or "
                               "grown outside the scope")
        why = {"cleanup": "its record is destroyed when the arena is torn down, outside any allocator scope: "
                          "a block from a scope would be freed to the global heap",
               "mixed": "its record is built in more than one kind of arena, one of which destroys it outside any "
                        "allocator scope",
               "phase": "its record is destroyed as an ordinary object, outside any allocator scope",
               "placed": "the walk does not know whether anything destroys its record, which would free the "
                         "block outside any allocator scope",
               "plain": "its record is also built outside the arena, where its destructor frees the block outside "
                        "any allocator scope"}[kind]
        return dict(target="[T]", conf="high" if kind in ("cleanup", "mixed") and sure else "low", owner=o,
                    reason=f"{base}; it is neither frozen nor an ArenaList case, and {why}")

    def builds_record(self, fn: str, r) -> bool:
        """True when the function 'fn' is a constructor of record 'r', or holds a place
        where 'r' (or a record that holds it by value) is built in an arena."""
        span = self.fn_by_key.get(fn)
        if span is None or r is None:
            return False
        file, s, e, kind, _name = span
        seen, work = set(), [r]
        while work:
            x = work.pop()
            if x in seen:
                continue
            seen.add(x)
            work += [own for own in self.m.holds.get(x, ()) if (own, x) not in self.m.held_as_element]
        if kind == "ctor":
            # A constructor is declared inside its record: the last record that starts
            # before it in its file.
            before = [o for o in self.records.get(file, []) if o < s]
            if before and f"{file}:{before[-1]}" in seen:
                return True
        return any(f == file and s <= off < e for x in seen for f, off in self.m.made_sites.get(x, []))

    def reserved(self, event) -> bool:
        """True when 'reserve' is called on the same declaration earlier in the function
        of the growth 'event'."""
        k, file, off, _line, _what = event
        fn = self.fn_at(file, off)[0]
        return any(mem["name"] == "reserve" and mem["file"] == file and mem["ns"] < off
                   and self.fn_at(file, mem["ns"])[0] == fn for mem in self.m.members.get(k, []))

    def stackbuf(self, i: int, c: list):
        """StackBuf: a local built and dropped in one function, with a small bound, that
        kairo::std::StackBuf<T, N> can hold. N is a hint (the buffer spills to the heap
        past it), so a bound the facts do not prove is still a correct candidate."""
        m = self.m
        owners = [k for k in c if self.role(k) in ("store", "temp")]
        if len(owners) != 1:
            return None
        o = owners[0]
        n = m.nodes[o]
        if n.kind != "local" or o in m.captured or m.copies.get(o) or m.moves.get(o) or m.ctor_args.get(o):
            return None
        if self.inn.get(o) or m.pins.get(o) or not self.exact(o):
            return None
        handed = None
        for x, f, line, why, _s, _e in self.out.get(o, []):
            if why.startswith("passed to") and x in self.d.slices:
                handed = handed or f"it is handed to {self.named(x)}, and a StackBuf gives no slice"
            else:
                return None
        if [k for k in c if k != o] or [e for e in self.events(o) if e[3] == "assigned"]:
            return None
        bound, proven, reserve, pushes = 0, True, None, 0
        for mem in m.members.get(o, []):
            name = mem["name"]
            arg = literal(self.d.text(mem["file"])[mem["args"][0][0]:mem["args"][0][1]]) if mem["args"] else None
            if name == "reserve":
                reserve = arg if arg is not None and (reserve is None or arg > reserve) else reserve
            elif name in PUSHES:
                pushes += 1
                t = self.trips(mem["file"], mem["ns"], n.off)
                if t is None:
                    proven = False
                else:
                    bound += t
            elif name == "resize":
                if arg is None:
                    proven = False
                else:
                    bound += arg
            elif name in ("assign", "swap"):
                proven = False
        if proven and 0 < bound <= SMALL_MAX:
            count, conf = bound, "high"
            how = (f"at most {bound} element(s), from {pushes} push site(s), none of which is in a loop without a "
                   "constant count")
        elif not proven and reserve is not None and 0 < reserve <= SMALL_MAX:
            count, conf = reserve, "low"
            how = f"reserve({reserve}) suggests a small bound, which its pushes in a loop do not prove"
        else:
            return None
        # The limits of StackBuf.
        lacks = sorted({mem["name"] for mem in m.members.get(o, [])} - STACK_BUF_HAS)
        miss = handed
        if "triv" not in n.flags:
            miss = "its element is not trivially copied and destroyed"
        elif m.ranged.get(o) or m.binders.get(o):
            line = (m.ranged.get(o) or m.binders.get(o))[0][1]
            miss = miss or f"a 'for' runs over it (line {line}), and a StackBuf has no iterator"
        elif lacks:
            miss = miss or f"'{lacks[0]}' is called on it, which a StackBuf does not have"
        elif m.borrows.get(o):
            miss = miss or "the address of an element is taken"
        if miss:
            self.stack_miss[o] = f"{how}, but {miss}"
            return None
        size = 2
        while size < count:
            size *= 2
        fn = self.fn_at(n.file, n.off)[2] or "its function"
        return dict(target="StackBuf", conf=conf, owner=o, n=size, bound=count,
                    reason=f"a local built and dropped in '{fn}': {how}; its element is trivially copied and "
                           f"destroyed and it is never copied, moved, looped over or handed on: "
                           f"kairo::std::StackBuf<{self.element(o)}, {size}>")

    # --- per declaration -------------------------------------------------------------------

    def node_target(self, i: int, k: str):
        """(role, target, reason, confidence) of declaration 'k' of class 'i'."""
        m, d, cls = self.m, self.d, self.cls[i]
        t, role = cls["target"], self.role(k)
        n = m.nodes.get(k)
        if k in d.slices:
            return "view", t, cls["reason"], cls["conf"]
        if t in SLICES:
            return "binder", t, "it names an element of a slice parameter's vector", cls["conf"]
        if t.startswith("keep"):
            return role, t, cls["reason"], cls["conf"]
        if k in cls.get("nested", ()):
            why = f"{cls['nested'][k]}: it changes type when that container does, not on its own"
            return role, "keep C++", why, "low"
        if k in self.soft and t in CONTIGUOUS:
            kind = "[const T;]" if self.soft[k] == "const" else "[T;]"
            if n.mode == "const" and "ptr" not in n.flags:
                return "view", kind, ("a const parameter that only reads its vector and keeps nothing of it, but "
                                      f"{self.dropped.get(k, 'not proven safe as a slice')}. Its class: {t}"), "low"
            how = {"value": "by value", "inout": "@inout"}.get(n.mode, "through a pointer")
            if "ptr" in n.flags:
                how = "through a pointer"
            reads = "only reads its vector"
            if self.soft[k] != "const":
                reads = "writes elements of its vector and never grows it"
            why = (f"a parameter taken {how} that {reads} and keeps nothing of it: a slice; which writes it makes "
                   f"is a heuristic for a parameter that is not const. Its class: {t}")
            return "view", kind, why, "low"
        if role == "temp" and t in ("FrozenList", "ArenaList"):
            return "builder", "[T]", (f"a value of its own that is handed to {self.named(cls['owner'])}, which becomes "
                                      f"{t}: it stays a vector and is copied into the arena there"), cls["conf"]
        if role == "name":
            return role, t, f"it names a vector of its class: {cls['reason']}", cls["conf"]
        return role, t, cls["reason"], cls["conf"]

    def settle(self):
        """What can be done with each class now. A slice parameter and the classes of its
        arguments change together, or not at all."""
        d, B = self.d, self.B
        group = B.Sets()
        for i in range(len(d.classes)):
            group.find(i)
        for k in d.slices:
            for y, _f, _l, why, _s, _e in self.inn.get(k, []):
                if why.startswith("passed to") and y in d.ids:
                    group.join(d.ids[k], d.ids[y])
        self.action, own = {}, {}
        for i in range(len(d.classes)):
            t, v = self.cls[i]["target"], d.verdict[i]
            why = sorted(set(d.why[i]), key=lambda w: (B.place_key(w[0]), w[1]))
            first = f"{why[0][1]} ({why[0][0]})" if why else ""
            if t.startswith("keep"):
                own[i] = "keep" if not self.cls[i].get("manual") else "keep: until its container changes"
            elif t == "scoped [T]":
                own[i] = "blocked: no allocator scope over the compiler's arena (an adapter is needed)"
            elif t == "ArenaList":
                own[i] = ("manual: which arena it grows in is a person's choice, and its uses are respelled "
                          "(ArenaList has no subscript and no loop)")
            elif t == "FrozenList":
                own[i] = "manual: where it is frozen, and into which arena, is a person's choice"
            elif self.cls[i].get("manual"):
                own[i] = f"manual: {self.cls[i]['manual']}"
            elif v != "CONVERT":
                own[i] = f"manual: {first}"
            elif self.cls[i]["conf"] != "high":
                own[i] = "review: the tool can write it, on a target a person confirms first (low confidence)"
            else:
                own[i] = "auto"
        blocked = {}
        for i in sorted(own):
            if own[i] != "auto":
                blocked.setdefault(group.find(i), i)
        for i in own:
            b = blocked.get(group.find(i))
            if own[i] == "auto" and b is not None:
                self.action[i] = f"waits: it changes together with class c{b:04d} ({own[b].split(':')[0]})"
            else:
                self.action[i] = own[i]
        self.edits = {i: d.edits[i] for i in d.edits if self.action[i] == "auto"}

    def rows(self) -> list:
        """One row per declaration in scope: a dict of the columns of the decision table."""
        m, d, out = self.m, self.d, []
        spelled = self.spellings()
        for i, c in enumerate(d.classes):
            for k in sorted(c):
                n = m.nodes.get(k)
                if n is None or not d.in_scope(n.file):
                    continue
                role, target, reason, conf = self.node_target(i, k)
                action = self.action[i]
                if role == "view" and k not in d.slices:
                    action = ("manual: the tool writes a slice only for a 'const' parameter it can prove safe"
                              + ("; it converts with its class meanwhile" if self.action[i] == "auto" else ""))
                elif role == "builder":
                    action = "manual: it changes with the arena container it is handed to"
                elif target == "keep C++" and not self.cls[i]["target"].startswith("keep"):
                    action = "keep: until its container changes"
                out.append(dict(
                    node=k, where=f"{n.file}:{n.line}", cls=f"c{i:04d}", target=target, reason=reason, confidence=conf,
                    action=action, role=role, kind=n.kind, name=n.name,
                    type=self.B.shown_type(n.text) if n.text else "(inferred)",
                    verdict=d.verdict[i], report_class=f"c{self.base.ids.get(k, -1):04d}",
                    report_verdict=self.base.verdict.get(self.base.ids.get(k, -1), "-"),
                    spellings=len(spelled["by_node"].get(k, ())), n=self.cls[i].get("n", "")))
        for file, at, line, what in spelled["loose"]:
            out.append(dict(node="-", where=f"{file}:{line}", cls="-", target="undecided", confidence="low",
                            reason=f"a vector {what}: no declaration the walk follows accounts for it",
                            action="manual: read it", role="-", kind="-", name="-", type="-", verdict="-",
                            report_class="-", report_verdict="-", spellings=1, n=""))
        return out

    def spellings(self) -> dict:
        """Every 'cxx::std::vector' in the text of a walked file in scope, outside
        comments and string literals, with the declaration that accounts for it: one a
        spelling of which starts there, else one whose written type holds it."""
        if self._spelled:
            return self._spelled
        m, d = self.m, self.d
        starts, spans = defaultdict(dict), defaultdict(list)
        for k, sites in m.sites.items():
            for form, file, s, *_ in sites:
                starts[file].setdefault(s, k)
        for k, built in m.ctor_args.items():
            for b in built:
                starts[b["file"]].setdefault(b["cs"], k)
        for k, (file, s, e) in m.type_spans.items():
            spans[file].append((s, e, k))
        by_node, loose, total = defaultdict(list), [], 0
        for file in sorted(m.files):
            if not d.in_scope(file):
                continue
            text = d.text(file)
            for hit in self.B.SPELLED.finditer(text):
                at = hit.start()
                before = text[text.rfind(b"\n", 0, at) + 1:at]
                if b"//" in before or before.count(b'"') % 2:
                    continue
                total += 1
                k = starts[file].get(at)
                if k is None:
                    k = next((key for s, e, key in spans[file] if s <= at <= e), None)
                if k is None:
                    # A construction the walk pinned instead of spelling.
                    k = next((key for o, key in m.pin_at[file].items() if at <= o <= hit.end()), None)
                if k is not None and k in m.nodes:
                    by_node[k].append(at)
                else:
                    line = text.count(b"\n", 0, at) + 1
                    what = "spelled here"
                    for uf, ul, _uc, uw in m.unclaimed:
                        if uf == file and ul == line:
                            what = uw
                    loose.append((file, at, line, what))
        self._spelled = dict(by_node=by_node, loose=loose, total=total)
        return self._spelled


# --- the table, the comparison and the summary ---------------------------------------------

COLUMNS = ["node", "where", "cls", "target", "reason", "confidence", "action", "role", "kind", "name", "type",
           "n", "spellings", "verdict", "report_class", "report_verdict"]
HEADER = ["node", "file:line", "flow class", "target", "reason", "confidence", "action", "role", "kind", "name",
          "type as written", "N", "spellings", "tool verdict", "report class", "report verdict"]


def table(rows: list) -> str:
    out = ["\t".join(HEADER)]
    for r in sorted(rows, key=lambda r: (r["where"].rsplit(":", 1)[0], int(r["where"].rsplit(":", 1)[1]), r["node"])):
        out.append("\t".join(str(r[c]).replace("\t", " ") for c in COLUMNS))
    return "\n".join(out) + "\n"


def family(target: str) -> str:
    """A target as the survey's column names it, with the targets the survey lacks."""
    if target in ("[T]", "scoped [T]") or target in SLICES:
        return "vector"
    if target in ("ArenaList", "FrozenList"):
        return "arena"
    return {"StackBuf": "stackbuf", "[T; N]": "array", "keep C++": "keep", "keep LLVM": "llvm"}.get(target, "undecided")


def audit_family(text: str) -> str:
    t = text.strip()
    if t.startswith("kairo-vector"):
        return "vector"
    if t.startswith("keep"):
        return "keep"
    if "SmallVector" in t:
        return "llvm"
    if t.startswith("fixed array"):
        return "array"
    if t.startswith("unsure"):
        return "unsure"
    return "other"


# Why the survey and the tool differ, per (the survey's family, the tool's).
WHY = {
    ("vector", "keep"): "the survey read one file at a time; the class reaches C++ through a declaration in "
                        "another file, or through a call the survey did not follow",
    ("vector", "llvm"): "an LLVM range (ArrayRef, SmallVectorImpl) is taken of a declaration of the class, which "
                        "a Kairo vector does not give",
    ("vector", "arena"): "a refinement: the survey had no arena target; the vector is a field of a record that "
                         "lives in an arena",
    ("vector", "stackbuf"): "a refinement: the survey named no small-buffer target; the local has a small bound",
    ("vector", "array"): "a refinement: the vector is built with a constant count and never resized",
    ("keep", "vector"): "the survey's reason (a C++ or LLVM boundary in the file) is not on this declaration's "
                        "class, or C++ takes only its iterators or storage, which a Kairo vector also gives",
    ("keep", "arena"): "as for keep and vector, and the vector is a field of a record that lives in an arena",
    ("keep", "stackbuf"): "as for keep and vector, and the local has a small bound",
    ("keep", "llvm"): "both keep it out of Kairo; the tool names the LLVM vector the range needs",
    ("llvm", "vector"): "the survey chose llvm::SmallVector for an element or a use the walk finds no LLVM range for",
    ("llvm", "keep"): "the class hands its value to C++ itself, which an llvm::SmallVector would not satisfy either",
    ("llvm", "stackbuf"): "the survey's llvm::SmallVector was a small-buffer choice; the tool names the compiler's own",
    ("array", "vector"): "a vector the survey wanted as a fixed array; the walk finds no constant count, or it is "
                         "resized",
    ("array", "keep"): "the class reaches C++",
}


def compare(stage: Stage, rows: list, path) -> dict:
    """The survey's verdict per (file, type) next to the tool's, read-only."""
    B, d, m = stage.B, stage.d, stage.m
    from pathlib import Path
    by_type, by_node = defaultdict(list), {r["node"]: r for r in rows if r["node"] != "-"}
    for k, n in m.nodes.items():
        if k in by_node:
            by_type[(n.file, d.spelled(k, n))].append(by_node[k])
    out = dict(rows=0, gone=0, stale=[], pairs=Counter(), examples=defaultdict(list), mixed=0, agree=0,
               unsure=Counter(), other=Counter(), why=defaultdict(Counter), unsure_rows=0, other_rows=0,
               refined=0, differ=0)
    for line in Path(path).read_text().splitlines()[1:]:
        f = line.split("|")
        if len(f) < 8 or "cxx::std::vector" not in f[1]:
            continue
        out["rows"] += 1
        spelled, said = B.vector_part(f[1]), audit_family(f[7])
        mine = by_type.get((f[0], spelled), [])
        if not mine:
            text = B.squeeze(d.text(f[0]).decode(errors="replace")) if d.text(f[0]) else ""
            if spelled in text:
                out["stale"].append((f[0], spelled))
            else:
                out["gone"] += 1
            continue
        fams = Counter(family(r["target"]) for r in mine)
        if said == "unsure":
            out["unsure"].update(fams.keys())
            out["unsure_rows"] += 1
            continue
        if said == "other":
            out["other"].update(fams.keys())
            out["other_rows"] += 1
            continue
        if set(fams) == {said}:
            out["agree"] += 1
            continue
        # A row the tool only refines: the survey said vector, and what differs is a
        # target the survey had no name for.
        if said == "vector" and set(fams) <= {"vector", "arena", "stackbuf", "array"}:
            out["refined"] += 1
        else:
            out["differ"] += 1
        if said in fams:
            out["mixed"] += 1
        for fam in sorted(fams):
            if fam == said:
                continue
            out["pairs"][(said, fam)] += 1
            r = [x for x in mine if family(x["target"]) == fam][0]
            out["why"][(said, fam)][r["reason"].split(" (")[0][:90]] += 1
            if len(out["examples"][(said, fam)]) < 3:
                out["examples"][(said, fam)].append(f"{r['where']} {r['kind']} '{r['name']}': {r['reason'][:200]}")
    return out


def summary(stage: Stage, rows: list, cmp) -> str:
    """The counts of the decision table, its comparison with the survey ('cmp', from
    compare) and sample rows, as Markdown."""
    d, m = stage.d, stage.m
    real = [r for r in rows if r["node"] != "-"]
    out = ["## Counts", "",
           "Declarations per target and confidence, the classes they form, the `cxx::std::vector` spellings they",
           "account for, and how many the tool can write now.", "",
           "| target | high | low | all | classes | spellings | auto now |", "|---|---|---|---|---|---|---|"]
    targets = ["[T]", "[const T;]", "[T;]", "[T; N]", "StackBuf", "FrozenList", "ArenaList", "scoped [T]",
               "keep C++", "keep LLVM", "undecided"]
    tot = Counter()
    for t in targets:
        sel = [r for r in rows if r["target"] == t]
        hi = sum(r["confidence"] == "high" for r in sel)
        sp = sum(int(r["spellings"]) for r in sel)
        auto = sum(r["action"] == "auto" for r in sel)
        classes = len({r["cls"] for r in sel if r["cls"] != "-"})
        out.append(f"| `{t}` | {hi} | {len(sel) - hi} | {len(sel)} | {classes} | {sp} | {auto} |")
        tot.update(high=hi, low=len(sel) - hi, all=len(sel), sp=sp, auto=auto)
    out.append(f"| total | {tot['high']} | {tot['low']} | {tot['all']} | {len(d.classes)} | {tot['sp']} | "
               f"{tot['auto']} |")
    low_auto = sum(r["action"] == "auto" and r["confidence"] != "high" for r in rows)
    out += ["", f"Every `auto` row is high confidence ({low_auto} are not)." if not low_auto else
            f"{low_auto} `auto` rows are not high confidence.", "",
            "By what can be done with the class now:", "", "| action | declarations | spellings |", "|---|---|---|"]
    acts, sps = Counter(), Counter()
    for r in rows:
        a = r["action"].split(":")[0]
        acts[a] += 1
        sps[a] += int(r["spellings"])
    for a, c in acts.most_common():
        out.append(f"| {a} | {c} | {sps[a]} |")
    sp = stage.spellings()
    out += ["", f"Spellings: {sp['total']} in the text of the {len([f for f in m.files if d.in_scope(f)])} walked files "
            f"(outside comments and strings); {sum(len(v) for v in sp['by_node'].values())} belong to a declaration "
            f"of the table, {len(sp['loose'])} to none (the `undecided` rows).", "",
            "By role within a class:", "", "| role | declarations |", "|---|---|"]
    for role, c in Counter(r["role"] for r in real).most_common():
        out.append(f"| {role} | {c} |")
    out += ["", f"Classes: {len(d.classes)} after the cut at slice parameters ({len(stage.base.classes)} in the plain "
            f"report). {len(d.slices)} `const` parameters are slices; {len(stage.dropped)} more had the shape and went "
            "back into their class (an argument gives no slice, or is storage other code can reach during the call); "
            f"{len(stage.soft)} parameters have a view's shape and are left to a person (role `view`, not `auto`).", "",
            "Declarations the tool can write now, per directory:", "", "| directory | auto | all |", "|---|---|---|"]
    dirs, alls = Counter(), Counter()
    for r in real:
        top = stage.B.top(r["where"].rsplit(":", 1)[0])
        alls[top] += 1
        dirs[top] += r["action"] == "auto"
    for top in sorted(alls):
        out.append(f"| {top} | {dirs[top]} | {alls[top]} |")
    out.append("")
    if cmp:
        out += ["## Agreement with the survey", "",
                f"The survey has {cmp['rows']} rows whose type is a `cxx::std::vector`, one per (file, type). It "
                "reads one file at a time, and the tree may have changed since it was written.", "",
                f"- {cmp['gone']} rows: the file does not spell that type (converted after the survey, or the code "
                "moved).",
                f"- {len(cmp['stale'])} rows: the type is still in the file's text but no declaration of the table has "
                "exactly that written type (the survey's spelling differs, or the vector is inside a larger type).",
                f"- {cmp['agree']} rows agree: every declaration of that type in the file ends in the survey's family.",
                f"- {cmp['refined']} rows are refined: the survey says vector, and the tool gives some of the row's "
                "declarations a target the survey had no name for (an arena container, a StackBuf, a fixed array).",
                f"- {cmp['differ']} rows differ ({cmp['mixed']} of the refined and differing rows agree in part).",
                f"- {cmp['unsure_rows']} rows are unsure in the survey: the tool decides them as {dict(cmp['unsure'])}.",
                f"- {cmp['other_rows']} rows: the survey wants another container (a map, a set, a string) for a "
                f"vector type; the tool says {dict(cmp['other'])} and writes no such container.", "",
                "The differences by family, one line per (the survey's family, the tool's); a row with two "
                "differing families counts in two lines:", "",
                "| survey says | tool says | (file, type) rows | why |", "|---|---|---|---|"]
        for (said, fam), c in sorted(cmp["pairs"].items(), key=lambda kv: -kv[1]):
            out.append(f"| {said} | {fam} | {c} | {WHY.get((said, fam), 'see the examples')} |")
        out.append("")
        for (said, fam), ex in sorted(cmp["examples"].items(), key=lambda kv: -cmp["pairs"][kv[0]]):
            out.append(f"- survey {said}, tool {fam}; most frequent tool reasons: "
                       + "; ".join(f"{w} ({c})" for w, c in cmp["why"][(said, fam)].most_common(3)))
            out += [f"  - {e}" for e in ex]
        out.append("")
    rng = random.Random(20261128)
    for title, conf, count in (("20 random high-confidence rows", "high", 20),
                               ("10 random low-confidence rows", "low", 10)):
        pool = [r for r in real if r["confidence"] == conf]
        out += [f"## {title}", "", "| file:line | declaration | class | target | action | reason |",
                "|---|---|---|---|---|---|"]
        for r in rng.sample(pool, min(count, len(pool))):
            out.append(f"| {r['where']} | {r['kind']} `{r['name']}`: `{r['type']}` | {r['cls']} | `{r['target']}` | "
                       f"{r['action']} | {r['reason']} |")
        out.append("")
    small = [r for r in real if r["target"] == "StackBuf"]
    used = Counter()
    for r in small:
        for mem in m.members.get(r["node"], []):
            used[mem["name"]] += 1
    missed = Counter(re.sub(r"^.*, but ", "", w) for w in stage.stack_miss.values())
    missed = Counter(re.sub(r"\(line \d+\)|param '[^']*' \([^)]*\)|'[^']*'", "..", w) for w in missed.elements())
    out += ["## The StackBuf candidates", "",
            f"{len(small) + len(stage.stack_miss)} locals are built and dropped in one function with a small bound. "
            f"{len(small)} are within StackBuf's limits; the other {len(stage.stack_miss)} are not: "
            + "; ".join(f"{w} ({c})" for w, c in missed.most_common()) + ".",
            f"The {len(small)} candidates call these `std::vector` members: "
            + ", ".join(f"`{k}` ({c})" for k, c in used.most_common()) + ".",
            "Buffer sizes (N: candidates): "
            + ", ".join(f"{k}: {c}" for k, c in sorted(Counter(int(r["n"]) for r in small if r["n"] != "").items()))
            + ".",
            ""]
    return "\n".join(out)
