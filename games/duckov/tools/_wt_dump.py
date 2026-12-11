import sys

t = open(sys.argv[1], encoding="utf-8").read()
for i, l in enumerate(t.splitlines()):
    print("%3d|%s" % (i, l))
