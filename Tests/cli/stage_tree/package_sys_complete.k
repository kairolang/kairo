// Scripts/release.py package's check_sys: the lib/sys an archive ships must be
// Scripts/gen.py sys's whole output for the checkout's Lib/sys, so a partial or
// stale tree stops packaging instead of shipping.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 -c "import sys;sys.path.insert(0,sys.argv[1]);import pathlib;from gen.sys_gen import generate_tree;generate_tree(pathlib.Path(sys.argv[2])/'sys',pathlib.Path(sys.argv[2])/'os',sys.argv[3],maps=False)" %S/../../../Scripts %S/../../../Lib %t/sys
// RUN: { python3 -c "import sys,pathlib;sys.path.insert(0,sys.argv[1]);from release import package as p;p.check_sys(pathlib.Path(sys.argv[2]));print('whole ok')" %S/../../../Scripts %t/sys; echo "exit $?"; } | %FileCheck %s --check-prefix=WHOLE
// RUN: rm %t/sys/env.k
// RUN: { python3 -c "import sys,pathlib;sys.path.insert(0,sys.argv[1]);from release import package as p;p.check_sys(pathlib.Path(sys.argv[2]))" %S/../../../Scripts %t/sys; echo "exit $?"; } | %FileCheck %s --check-prefix=PARTIAL
// WHOLE: whole ok
// WHOLE: exit 0
// PARTIAL: FAIL: {{.*}}sys is not Scripts/gen.py sys's output for Lib/sys{{.*}}missing ['env.k']
// PARTIAL: exit 1
