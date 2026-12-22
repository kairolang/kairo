import pathlib, re, sys

root = pathlib.Path(sys.argv[1]).resolve()
sys.path.insert(0, str(root / "Scripts"))
import ship_sysroot_inputs as s  # noqa: E402

pin = (root / "Lib/llvm-runtimes/cmake/Modules/LLVMVersion.cmake").read_text()
want = ".".join(re.search(rf"set\(LLVM_VERSION_{k} (\d+)\)", pin).group(1) for k in ("MAJOR", "MINOR", "PATCH"))
print("version matches pin:", s.LLVM_VERSION == want)
print("recipes carry it:", all(f'llvm_version  = "{want}"' in t for t in s.FAMILIES.values()))
print("written in the script:", (root / "Scripts/ship_sysroot_inputs.py").read_text().count(want))
