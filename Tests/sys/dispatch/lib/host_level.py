#!/usr/bin/env python3
"""Prints `variant <n>`, the x86-64 level of this machine by /proc/cpuinfo's flags, as
disp.k's copies number them: 4 with AVX-512BW, 3 with AVX2, 2 with SSE4.2, else 1."""

flags = set()
with open("/proc/cpuinfo") as f:
    for line in f:
        if line.startswith("flags"):
            flags = set(line.split(":", 1)[1].split())
            break
level = 4 if {"avx512f", "avx512bw", "avx512cd", "avx512dq", "avx512vl"} <= flags else \
    3 if {"avx2", "bmi1", "bmi2", "fma", "movbe"} <= flags else 2 if {"sse4_2", "popcnt", "ssse3"} <= flags else 1
print(f"variant {level}")
