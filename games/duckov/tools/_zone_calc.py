import math
city=(285.98,165.05); energy=(495.34,285.88); resource=(702.09,405.2); outer=(1532.38,884.39)
def ar(a,b): return math.pi*a*b
ac=ar(*city); ae=ar(*energy); az=ar(*resource); ao=ar(*outer)
print("city area", round(ac,1))
print("cum r/e/c/o", round(az/ac,4), round(ae/ac,4), round(ao/ac,4))
print("ring r/e/c", round((az-ae)/ac,4), round((ae-ac)/ac,4), 1.0)
print("axis ratios", [round(a/b,5) for a,b in [city,energy,resource,outer]])
Ac=285.98; Ae=495.34
want=3*Ac*Ac+Ae*Ae
A=math.sqrt(want)
print("exact-3:1 resource A", round(A,2), "B", round(A/1.73270,2))
