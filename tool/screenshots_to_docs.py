"""Puts the emulator screenshots where the website and the store listing use them.

    python3 tool/screenshots_to_docs.py screenshots

screenshots/en_01_home.png becomes docs/screenshots/en-home.png, a small JPEG
in docs/screenshots/small/ and store/play/en/01.png (1080 x 1920), and the
website's list of available pictures (AVAIL in docs/index.html) is updated.
"""
import json
import os
import re
import sys

from PIL import Image

src = sys.argv[1] if len(sys.argv) > 1 else 'screenshots'
shots = []
for f in sorted(os.listdir(src)):
    m = re.fullmatch(r'(en|ar)_(\d+)_(\w+)\.png', f)
    if m:
        shots.append((m.group(1), int(m.group(2)), m.group(3), os.path.join(src, f)))
if not shots:
    sys.exit('no screenshots in ' + src)

os.makedirs('docs/screenshots/small', exist_ok=True)
for lang in {s[0] for s in shots}:
    os.makedirs(f'store/play/{lang}', exist_ok=True)
    for old in os.listdir(f'store/play/{lang}'):
        os.remove(f'store/play/{lang}/{old}')

avail = []
for lang, n, name, path in shots:
    im = Image.open(path).convert('RGB')
    im.save(f'docs/screenshots/{lang}-{name}.png', optimize=True)
    w, h = im.size
    im.resize((360, round(h * 360 / w)), Image.LANCZOS).save(f'docs/screenshots/small/{lang}-{name}.jpg', quality=82)
    # Google Play: 9:16, cut evenly from the top and the bottom.
    store = im.resize((1080, round(h * 1080 / w)), Image.LANCZOS)
    if store.height > 1920:
        top = (store.height - 1920) // 2
        store = store.crop((0, top, 1080, top + 1920))
    store.save(f'store/play/{lang}/{n:02d}.png', optimize=True)
    avail.append(f'{lang}-{name}')

page = open('docs/index.html', encoding='utf-8').read()
page = re.sub(r'const AVAIL = \[.*?\];', 'const AVAIL = ' + json.dumps(sorted(avail), ensure_ascii=False) + ';', page, count=1)
open('docs/index.html', 'w', encoding='utf-8').write(page)
print(len(avail), 'screenshots:', ', '.join(avail))
