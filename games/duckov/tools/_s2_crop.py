from PIL import Image

im = Image.open("_rust_fog_hud.png")
print(im.size)
im.crop((1080, 12, 1268, 200)).resize((564, 564), Image.NEAREST).save("_rust_fog_mini.png")
im.crop((0, 590, 760, 720)).resize((1520, 260), Image.NEAREST).save("_rust_fog_bottom.png")
im.crop((380, 10, 920, 90)).resize((1080, 160), Image.NEAREST).save("_rust_fog_top.png")
print("ok")
