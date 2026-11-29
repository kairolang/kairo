"""The size profile of Scripts/VectorMigrate: how many elements each temp holds.

A temp (targets.py: a local whose vector is built and dropped inside one function) can
live in a small buffer, whose inline size should hold the vectors the site really builds.
Where the facts prove no bound, this measures one:

    write(stage, copy)   puts a probe after the declaration of each temp in 'copy', a
                         scratch copy of the tree whose files are byte for byte the walked
                         ones, and the probe's header (Native/VecProbe.hh) beside
                         Native/Types.hh. Returns the sites, one per probe.
    read(sites, dumps)   reads what a run of a compiler built from that copy wrote (one
                         file per process in $KAIRO_VEC_PROFILE) and gives, per site, how
                         many vectors it built and the inline size that holds
                         targets.SMALL_SHARE of them.

A probe is a 'finally' block after the declaration, so it runs wherever the local's block
is left, and records the vector's size and capacity there. The high-water size of one
vector is its capacity: libc++ grows a vector that is pushed to by doubling from 1, so the
capacity is the power of two at or above the most elements it ever held, which is the
inline size that would have held it. A reserve, a resize, an assign or a construction with
a count sets the capacity directly; at a site that calls one of those the size at the end
of the block is used instead, which is the high-water size when nothing shrinks the
vector, and the capacity again (an upper bound) when something does.

Nothing here touches the tree itself or Lib/: the copy is the only thing written.
"""
import re
from collections import Counter, defaultdict
from pathlib import Path

# The upper bound of each bucket of the probe's histograms; the last holds everything larger.
BUCKETS = [0, 1, 2, 4, 8, 16, 32, 64, 128, 256]
SETS_CAPACITY = {"reserve", "resize", "assign", "shrink_to_fit", "swap"}
SHRINKS = {"clear", "pop_back", "erase", "resize", "assign", "swap"}
MAX_SITES = 4096

HEADER = r"""// Size probes of Scripts/VectorMigrate/size_profile.py. Not part of the toolchain: it exists
// only in a scratch copy of the tree.
#ifndef __KAIRO_VEC_PROBE_HH__
#define __KAIRO_VEC_PROBE_HH__

#include <atomic>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <unistd.h>

namespace kairo::std {

struct VecProbeTable {
    static constexpr unsigned SITES   = %(sites)d;
    static constexpr unsigned BUCKETS = %(buckets)d;
    ::std::atomic<unsigned long long> size[SITES][BUCKETS]{};
    ::std::atomic<unsigned long long> cap[SITES][BUCKETS]{};
    ::std::atomic<unsigned long long> most[SITES]{};

    static unsigned bucket(::std::size_t n) {
        static const ::std::size_t bounds[] = {%(bounds)s};
        unsigned b = 0;
        while (b + 1 < BUCKETS && n > bounds[b]) { ++b; }
        return b;
    }

    // One line per site that built a vector: its id, the largest size, the sizes'
    // histogram, the capacities' histogram.
    ~VecProbeTable() {
        const char *dir = ::getenv("KAIRO_VEC_PROFILE");
        if (dir == nullptr || *dir == 0) { return; }
        char path[4096];
        ::snprintf(path, sizeof(path), "%%s/%%ld.tsv", dir, (long)::getpid());
        FILE *f = ::fopen(path, "w");
        if (f == nullptr) { return; }
        for (unsigned s = 0; s < SITES; ++s) {
            unsigned long long total = 0;
            for (unsigned b = 0; b < BUCKETS; ++b) { total += size[s][b].load(); }
            if (total == 0) { continue; }
            ::fprintf(f, "%%u\t%%llu", s, most[s].load());
            for (unsigned b = 0; b < BUCKETS; ++b) { ::fprintf(f, "\t%%llu", size[s][b].load()); }
            for (unsigned b = 0; b < BUCKETS; ++b) { ::fprintf(f, "\t%%llu", cap[s][b].load()); }
            ::fprintf(f, "\n");
        }
        ::fclose(f);
    }
};

inline VecProbeTable &vec_probe_table() {
    static VecProbeTable table;
    return table;
}

inline void vec_probe(unsigned site, ::std::size_t size, ::std::size_t cap) {
    VecProbeTable &t = vec_probe_table();
    if (site >= VecProbeTable::SITES) { return; }
    t.size[site][VecProbeTable::bucket(size)].fetch_add(1, ::std::memory_order_relaxed);
    t.cap[site][VecProbeTable::bucket(cap)].fetch_add(1, ::std::memory_order_relaxed);
    unsigned long long seen = t.most[site].load(::std::memory_order_relaxed);
    while (size > seen && !t.most[site].compare_exchange_weak(seen, size, ::std::memory_order_relaxed)) {}
}

}  // namespace kairo::std

#endif  // __KAIRO_VEC_PROBE_HH__
"""


def decl_end(stage, k: str):
    """The byte offset where the declaration of the local 'k' ends: after its written
    type, or after the construction that initialises it. None when the facts do not
    place it."""
    B, m, d = stage.B, stage.m, stage.d
    n = m.nodes[k]
    text, ends = d.text(n.file), []
    for form, file, s, _b, _e, _end, name_end in m.sites.get(k, []):
        if file != n.file:
            return None
        b = B.opener_end(text, s)
        gt = B.closer(text, b) if b > 0 else -1
        if gt < 0:
            return None
        if form == "type":
            ends.append(gt + 1)
        elif name_end or stage.own_initialiser(k, file, s):
            end = B.after_call(text, gt + 1)
            if end < 0:
                return None
            ends.append(end)
    for built in m.ctor_args.get(k, []):
        if built["file"] == n.file and (built["name_end"] or stage.own_initialiser(k, built["file"], built["cs"])):
            ends.append(built["ce"])
    return max(ends) if ends else None


def site_keys(stage) -> dict:
    """{declaration key: site name} for every local of a function. The name is
    'file|function#i|local#j': the innermost named function that holds the local (a
    closure belongs to the function it is written in), which of the file's functions of
    that name it is, and which of that function's locals of that name the local is, both
    counted in source order. An edit elsewhere in the file moves byte offsets and leaves
    these names alone; adding or removing a function or a local of the same name before
    one does rename it, and a profile row whose name no declaration has is reported."""
    m = stage.m
    named = {f: [(s, e, name) for s, e, _key, kind, name in spans if kind != "closure" and name]
             for f, spans in stage.fn_spans.items()}
    order = {}
    for f, spans in named.items():
        seen = {}
        for s, e, name in sorted(spans):
            seen[name] = seen.get(name, -1) + 1
            order[(f, s, e)] = seen[name]
    held = {}
    for k, n in m.nodes.items():
        if n.kind != "local":
            continue
        inner = None
        for s, e, name in named.get(n.file, []):
            if s <= n.off < e and (inner is None or s >= inner[0]):
                inner = (s, e, name)
        if inner is not None:
            held.setdefault((n.file, inner), []).append((n.off, n.name, k))
    out = {}
    for (f, inner), locals_ in held.items():
        seen = {}
        for _off, name, k in sorted(locals_):
            seen[name] = seen.get(name, -1) + 1
            out[k] = f"{f}|{inner[2]}#{order[(f, inner[0], inner[1])]}|{name}#{seen[name]}"
    return out


def sites(stage) -> list:
    """The temps a probe can follow (the stack candidates: temps in a class the walk sees
    every use of): each a dict of its declaration and where the probe goes. A temp is
    skipped when its declaration is not a statement that ends its line."""
    m, d, out = stage.m, stage.d, []
    for i, c in enumerate(d.classes):
        for k in sorted(c):
            n = m.nodes.get(k)
            # A stack candidate, not only a temp by its own edges: a class with a flow the
            # walk does not see may move the vector away (through an @inout parameter into
            # a constructor), and a probe would then read a moved-from local.
            if n is None or not d.in_scope(n.file) or not stage.stack_candidate(i, k).startswith("yes"):
                continue
            text, end = d.text(n.file), decl_end(stage, k)
            if end is None or end < n.off:
                continue
            eol = text.find(b"\n", end)
            rest = text[end:eol].strip()
            start = text.rfind(b"\n", 0, n.off) + 1
            head = text[start:n.off]
            if eol < 0 or (rest and not rest.startswith(b"//")) or re.fullmatch(rb"\s*(var|const)\s+", head) is None:
                continue
            if re.fullmatch(r"\w+", n.name) is None:
                continue
            called = {mem["name"] for x in c for mem in m.members.get(x, [])}
            built = bool(m.ctor_args.get(k))
            if stage.site_key(k) is None:
                continue
            out.append(dict(node=k, site=stage.site_key(k), file=n.file, line=n.line, name=n.name,
                            fn=stage.fn_at(n.file, n.off)[2],
                            at=eol + 1, indent=head[:len(head) - len(head.lstrip())].decode(),
                            sets=bool(called & SETS_CAPACITY) or built, shrinks=bool(called & SHRINKS),
                            target=stage.cls[i]["target"], elem=stage.element(k)))
    out.sort(key=lambda s: (s["file"], s["at"]))
    for i, s in enumerate(out):
        s["id"] = i
    if len(out) > MAX_SITES:
        raise SystemExit(f"{len(out)} probe sites: raise MAX_SITES")
    return out


def write(stage, copy: Path, tree: Path) -> list:
    """Writes the probes into 'copy' and returns the sites. Refuses a file of the copy
    that is not the walked file byte for byte: the offsets would be another text's."""
    B, m, d = stage.B, stage.m, stage.d
    found = sites(stage)
    per_file = defaultdict(list)
    for s in found:
        probe = (f"{s['indent']}finally {{\n{s['indent']}    kairo::std::vec_probe({s['id']}, {s['name']}.size(), "
                 f"{s['name']}.capacity())\n{s['indent']}}}\n\n")
        per_file[s["file"]].append((s["at"], s["at"], probe))
    for file, edits in sorted(per_file.items()):
        src, dst = tree / file, copy / file
        if not dst.is_file() or dst.read_bytes() != src.read_bytes():
            raise SystemExit(f"{dst} is not {src} byte for byte: make the copy from the walked tree")
        end, headers = m.files.get(file, (0, ""))
        if "Native/VecProbe.hh" not in headers:
            if not end:
                raise SystemExit(f"{file} has no ffi import to add Native/VecProbe.hh after")
            edits.append((end, end, '\nffi "c++" import "Native/VecProbe.hh"'))
        dst.write_bytes(B.splice(d.text(file), edits))
    header = copy / "Compiler" / "Native" / "VecProbe.hh"
    header.write_text(HEADER % dict(sites=MAX_SITES, buckets=len(BUCKETS) + 1,
                                    bounds=", ".join(str(b) for b in BUCKETS)))
    return found


SITE_COLUMNS = ["id", "site", "node", "file", "line", "name", "fn", "target", "elem", "sets", "shrinks"]


def sites_table(found: list) -> str:
    return "\n".join(["\t".join(SITE_COLUMNS)] + ["\t".join(str(s[c]) for c in SITE_COLUMNS) for s in found]) + "\n"


def load_sites(path: Path) -> list:
    lines = path.read_text().splitlines()
    out = []
    for l in lines[1:]:
        r = dict(zip(lines[0].split("\t"), l.split("\t")))
        r["id"], r["line"] = int(r["id"]), int(r["line"])
        r["sets"], r["shrinks"] = r["sets"] == "True", r["shrinks"] == "True"
        out.append(r)
    return out


def read(found: list, dumps: Path, share: float) -> list:
    """The sites with what the run measured: 'count' vectors built, the histogram of
    their high-water sizes ('hist', one count per bucket), the largest size seen at the
    end of a block ('max'), the bucket bound that holds 'share' of them ('held') and the
    inline size for it ('n': the power of two at or above 'held', at least 2)."""
    nb = len(BUCKETS) + 1
    size, cap, most = defaultdict(lambda: [0] * nb), defaultdict(lambda: [0] * nb), Counter()
    for f in sorted(dumps.glob("*.tsv")):
        for line in f.read_text().splitlines():
            x = [int(v) for v in line.split("\t")]
            most[x[0]] = max(most[x[0]], x[1])
            for b in range(nb):
                size[x[0]][b] += x[2 + b]
                cap[x[0]][b] += x[2 + nb + b]
    out = []
    for s in found:
        # The capacity is the high-water size unless the site sets it; the size at the
        # end of the block is, when the site sets the capacity and nothing shrinks.
        by_size = s["sets"] and not s["shrinks"]
        hist = list(size[s["id"]] if by_size else cap[s["id"]])
        count = sum(hist)
        held, seen = 0, 0
        for b, c in enumerate(hist):
            seen += c
            if count and seen >= share * count:
                held = BUCKETS[b] if b < len(BUCKETS) else 2 * BUCKETS[-1]
                break
        n = 2
        while n < held:
            n *= 2
        out.append(dict(s, count=count, hist=hist, max=most[s["id"]], held=held, n=n,
                        measure="size at the end" if by_size else
                        "capacity (an upper bound: it is reserved and shrunk)" if s["sets"] else "capacity"))
    return out


PROFILE_COLUMNS = ["site", "n", "count", "held", "max", "node", "file", "line", "name", "fn", "target", "elem", "measure",
                   "hist"]


def profile_table(rows: list) -> str:
    out = ["\t".join(PROFILE_COLUMNS)]
    for r in rows:
        out.append("\t".join(" ".join(str(x) for x in r[c]) if c == "hist" else str(r[c]) for c in PROFILE_COLUMNS))
    return "\n".join(out) + "\n"


def load_profile_rows(path: Path) -> list:
    """The rows of a profile file, as profile_table wrote them."""
    lines = path.read_text().splitlines()
    out = []
    for l in lines[1:]:
        r = dict(zip(lines[0].split("\t"), l.split("\t")))
        for c in ("n", "count", "held", "max", "line"):
            r[c] = int(r[c])
        r["hist"] = [int(x) for x in r["hist"].split()]
        out.append(r)
    return out


def held_of(hist: list, share: float):
    """(held, n) of a histogram of high-water sizes: the bucket bound that holds 'share'
    of the vectors, and the inline size for it (a power of two, at least 2)."""
    count, held, seen = sum(hist), 0, 0
    for b, c in enumerate(hist):
        seen += c
        if count and seen >= share * count:
            held = BUCKETS[b] if b < len(BUCKETS) else 2 * BUCKETS[-1]
            break
    n = 2
    while n < held:
        n *= 2
    return held, n


def adopt(old: list, stage) -> tuple:
    """A profile measured on an earlier tree, whose rows name a site by byte offset
    ('node'), as rows of this walk: (rows, how many found no local). A row is given to
    the local of this walk with its file, its function and its name; where a function
    has several locals of one name, they pair up in source order when both trees have
    as many, and are dropped otherwise."""
    m = stage.m
    mine = defaultdict(list)
    for k, n in m.nodes.items():
        if n.kind == "local" and stage.site_key(k):
            mine[(n.file, stage.fn_at(n.file, n.off)[2], n.name)].append((n.off, k))
    theirs = defaultdict(list)
    for r in old:
        theirs[(r["file"], r["fn"], r["name"])].append(r)
    out, lost = [], 0
    for key, rows in sorted(theirs.items()):
        here = sorted(mine.get(key, []))
        rows.sort(key=lambda r: r["line"])
        if len(here) != len(rows):
            lost += len(rows)
            continue
        for r, (_off, k) in zip(rows, here):
            n = m.nodes[k]
            out.append(dict(r, site=stage.site_key(k), node=k, line=n.line))
    return out, lost


def merge(profiles: list, share: float) -> list:
    """Several profiles of one tree as one: a site's vectors are those of every run."""
    by, order = {}, []
    for rows in profiles:
        for r in rows:
            if r["site"] not in by:
                by[r["site"]] = dict(r, hist=list(r["hist"]))
                order.append(r["site"])
                continue
            x = by[r["site"]]
            width = max(len(x["hist"]), len(r["hist"]))
            x["hist"] = [(x["hist"][i] if i < len(x["hist"]) else 0) + (r["hist"][i] if i < len(r["hist"]) else 0)
                         for i in range(width)]
            x["max"] = max(x["max"], r["max"])
    out = []
    for site in order:
        x = by[site]
        x["count"] = sum(x["hist"])
        x["held"], x["n"] = held_of(x["hist"], share)
        out.append(x)
    return out


def distribution(rows: list, top) -> str:
    """The profile as Markdown: per directory, the share of the temps that hold at most
    4, 8, 16 and 64 elements, by site (each site once, at the size that holds 'share' of
    its vectors) and by vector (every vector the run built)."""
    marks = [4, 8, 16, 64]

    def shares(hist):
        total = sum(hist)
        out = []
        for mark in marks:
            upto = sum(c for b, c in enumerate(hist) if b < len(BUCKETS) and BUCKETS[b] <= mark)
            out.append(f"{100 * upto / total:.0f}%" if total else "-")
        return out

    dirs = defaultdict(lambda: dict(sites=0, reached=0, site_hist=[0] * (len(BUCKETS) + 1),
                                    vec_hist=[0] * (len(BUCKETS) + 1), vectors=0))
    for r in rows:
        for key in (top(r["file"]), "all"):
            d = dirs[key]
            d["sites"] += 1
            if not r["count"]:
                continue
            d["reached"] += 1
            d["vectors"] += r["count"]
            b = BUCKETS.index(r["held"]) if r["held"] in BUCKETS else len(BUCKETS)
            d["site_hist"][b] += 1
            for i, c in enumerate(r["hist"]):
                d["vec_hist"][i] += c
    out = ["| directory | temps probed | reached by the run | vectors built | sites <= 4 / 8 / 16 / 64 | "
           "vectors <= 4 / 8 / 16 / 64 |", "|---|---|---|---|---|---|"]
    for key in sorted(dirs, key=lambda k: (k == "all", k)):
        d = dirs[key]
        out.append(f"| {key} | {d['sites']} | {d['reached']} | {d['vectors']} | " + " / ".join(shares(d["site_hist"]))
                   + " | " + " / ".join(shares(d["vec_hist"])) + " |")
    sizes = Counter(r["n"] if r["held"] <= 64 else "more than 64" for r in rows if r["count"])
    out += ["", "Inline size per site reached (the power of two that holds the share of its vectors): "
            + ", ".join(f"{k}: {c}" for k, c in sorted(sizes.items(), key=lambda kv: (isinstance(kv[0], str), kv[0])))
            + "."]
    return "\n".join(out) + "\n"
