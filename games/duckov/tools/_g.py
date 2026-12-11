from PIL import Image
import numpy as np
for f in ["_grass_g1_eye.png","_grass_g2_eye.png","_grass_g3_eye.png","_grass_g4_eye.png","_grass_g1_hi.png","_grass_g4_hi.png"]:
    a=np.asarray(Image.open(f).convert("RGB")).astype(float)
    r,g,b=a[...,0],a[...,1],a[...,2]
    lo=int(a.shape[0]*0.45)
    m=(g[lo:]>r[lo:]+10)&(g[lo:]>b[lo:]+10)
    print("%-22s 全图绿 %.1f%%  下半屏绿 %.1f%%  下半屏均值RGB (%.0f,%.0f,%.0f)" % (f, ((g>r+10)&(g>b+10)).mean()*100, m.mean()*100, r[lo:].mean(), g[lo:].mean(), b[lo:].mean()))
