import io
p='_diag_near.gd'
s=io.open(p,encoding='utf-8').read()
if not s.startswith('extends'):
    s='extends SceneTree\n'+s
io.open(p,'w',encoding='utf-8').write(s)
