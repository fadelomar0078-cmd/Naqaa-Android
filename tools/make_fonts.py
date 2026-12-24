import os
from fontTools.varLib.instancer import instantiateVariableFont
from fontTools.ttLib import TTFont

src = os.path.join(os.environ['TEMP'], 'Cairo-var.ttf')
for name, wght in [('Cairo-Regular', 400), ('Cairo-Bold', 700)]:
    f = TTFont(src)
    instantiateVariableFont(f, {'wght': wght, 'slnt': 0}, inplace=True)
    for rec in f['name'].names:
        if rec.nameID in (1, 16):
            rec.string = 'Cairo'
        if rec.nameID == 4:
            rec.string = 'Cairo ' + ('Regular' if wght == 400 else 'Bold')
        if rec.nameID == 6:
            rec.string = 'Cairo-' + ('Regular' if wght == 400 else 'Bold')
    out = rf'D:\Naqaa_Android\assets\fonts\{name}.ttf'
    f.save(out)
    print(out, os.path.getsize(out))
