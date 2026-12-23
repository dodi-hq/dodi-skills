#!/usr/bin/env python3
"""KPR-939: the read-gate matrix's injector launcher.

The shims of test-read-gate-matrix.py call this file (`python3 -S read-gate-matrix-inject.py
linear|stub|git <run dir> ...`) in place of running the 180 KB matrix as a main script, which Python
recompiles on every call. It loads the matrix file, which stays its own injector, as a bytecode-cached
import and calls its injector entry point. It is not a `test-*` file, so the tier runner never selects it.
"""
import importlib.util
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("test_read_gate_matrix", os.path.join(here, "test-read-gate-matrix.py"))
matrix = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = matrix
spec.loader.exec_module(matrix)
sys.exit(matrix.inject_main(sys.argv[1:]))
