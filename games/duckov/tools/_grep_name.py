# -*- coding: utf-8 -*-
import io, os, sys

want = sys.argv[1].lower()
files = [r"D:\GodotProject\warducks\_nocollision.txt",
         r"D:\GodotProject\warducks\_carve.txt",
         r"D:\GodotProject\warducks\_bake_doors.txt"]
for f in files:
    print("==", os.path.basename(f))
    n = 0
    for line in io.open(f, encoding="utf-8", errors="replace"):
        if want in line.lower():
            print("   " + line.rstrip("\n")[:200])
            n += 1
            if n > 25:
                print("   ...")
                break
    if n == 0:
        print("   (无)")
