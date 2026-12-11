from PIL import Image
import numpy as np
for n in ["_car_on","_car_off","_car_empty"]:
    im=Image.open(n+".png").convert("RGB")
    a=np.asarray(im).astype(int)
    print(n, a[300:420, 560:720].reshape(-1,3).mean(0).round(1))
on=np.asarray(Image.open("_car_on.png").convert("RGB")).astype(int)
off=np.asarray(Image.open("_car_off.png").convert("RGB")).astype(int)
d=np.abs(on-off).sum(2)
print("diffmean", round(float(d.mean()),2), "frac>30", round(float((d>30).mean()),3))
