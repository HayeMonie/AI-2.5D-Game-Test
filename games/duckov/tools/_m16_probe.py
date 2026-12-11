import io, os, sys

root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
p = os.path.join(root, "tools", "ci", "run_ci.py")
s = io.open(p, encoding="utf-8").read()
print("lines", len(s.split("\n")))
import re
for i, ln in enumerate(s.split("\n")):
    if re.search(r"(^def gate_|^GATES|^ORDER|^DEFAULT_GATES|^TAGS|map0_|def main|add_argument)", ln):
        print("%5d: %s" % (i + 1, ln[:150]))
