from PIL import Image

logo = Image.open(r'D:\Naqaa_Android\assets\branding\logo.png').convert('RGBA')

# legacy icon: navy bg + logo 78%
c = Image.new('RGBA', (1024, 1024), (0x26, 0x32, 0x3F, 255))
inner = 800
lg = logo.resize((inner, inner), Image.LANCZOS)
c.paste(lg, (112, 112), lg)
c.save(r'D:\Naqaa_Android\assets\branding\ic_launcher.png')

# adaptive foreground: transparent + logo 62% centered
f = Image.new('RGBA', (1024, 1024), (0, 0, 0, 0))
inner = 634
lg = logo.resize((inner, inner), Image.LANCZOS)
f.paste(lg, (195, 195), lg)
f.save(r'D:\Naqaa_Android\assets\branding\ic_launcher_foreground.png')

print('done')
