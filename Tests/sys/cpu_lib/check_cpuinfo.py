"""Compare what sys::cpu reports (cpu_detect_run.k's output, one `<feature> <0|1>` per line and
`level <n>`) with the flags the kernel lists in /proc/cpuinfo. Prints `cpu agrees` or every
difference."""
import sys

# sys::cpu's feature name -> the /proc/cpuinfo flag the kernel shows for it
FLAG = {"sse2": "sse2", "sse3": "pni", "ssse3": "ssse3", "sse41": "sse4_1", "sse42": "sse4_2",
        "popcnt": "popcnt", "avx": "avx", "avx2": "avx2", "bmi1": "bmi1", "bmi2": "bmi2", "fma": "fma",
        "lzcnt": "abm", "movbe": "movbe", "avx512f": "avx512f", "avx512bw": "avx512bw",
        "avx512cd": "avx512cd", "avx512dq": "avx512dq", "avx512vl": "avx512vl", "aes": "aes",
        "pclmul": "pclmulqdq", "sha": "sha_ni", "rdrand": "rdrand", "rdseed": "rdseed",
        "invariant_tsc": "nonstop_tsc"}
# x86-64's levels above v1, each with the levels below it
LEVELS = [["pni", "ssse3", "sse4_1", "sse4_2", "popcnt"],
          ["avx", "avx2", "bmi1", "bmi2", "fma", "abm", "movbe"],
          ["avx512f", "avx512bw", "avx512cd", "avx512dq", "avx512vl"]]

flags = set()
with open("/proc/cpuinfo") as f:
    for ln in f:
        if ln.startswith("flags"):
            flags = set(ln.split(":", 1)[1].split())
            break
got = dict(ln.split() for ln in open(sys.argv[1]) if ln.strip())
bad = []
for name, flag in FLAG.items():
    want = "1" if flag in flags else "0"
    if got.get(name) != want:
        bad.append(f"{name}: sys::cpu says {got.get(name)}, /proc/cpuinfo says {want} ({flag})")
level = 0
for need in LEVELS:
    if not all(n in flags for n in need):
        break
    level += 1
if got.get("level") != str(level):
    bad.append(f"level: sys::cpu says {got.get('level')}, /proc/cpuinfo's flags make {level}")
print("\n".join(bad) if bad else "cpu agrees")
