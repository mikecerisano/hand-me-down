from pathlib import Path
from base64 import b64encode
from html import escape
import re
root=Path(__file__).resolve().parent
def inline(match):
    asset=root/match[0]
    media={'.png':'image/png','.jpg':'image/jpeg','.woff2':'font/woff2'}[asset.suffix]
    return 'data:'+media+';base64,'+b64encode(asset.read_bytes()).decode()
s=(root/'index.html').read_text()
s=s.replace('<link rel="stylesheet" href="style.css">','<style>'+(root/'style.css').read_text()+'\n'+(root/'roll.css').read_text()+'\n'+(root/'bag.css').read_text()+(root/'parts.css').read_text()+(root/'field.css').read_text()+(root/'pocket.css').read_text()+'</style>')
for name in ['layout','recipe','legacy','flare','look','body','parts','phone','editor','proof','roll','catalog','bag','draft','transfer']:
    s=s.replace('<script src="'+name+'.js"></script>','<script>\n'+(root/(name+'.js')).read_text()+'\n</script>')
s=re.sub(r'assets/[a-z0-9.-]+\.(?:woff2|png|jpg)',inline,s)
s=s.replace('See the two OFL licenses in the assets folder.',escape('\n'.join(f.read_text() for f in sorted((root/'assets').glob('*.txt')))))
(root/'Workshop.html').write_text(s)
s=(root/'reviewer.html').read_text()
s=s.replace('<link rel="stylesheet" href="style.css">','<style>'+(root/'style.css').read_text()+'</style>')
for name in ['layout','recipe','flare','look','body','reviewer']:
    s=s.replace('<script src="'+name+'.js"></script>','<script>\n'+(root/(name+'.js')).read_text()+'\n</script>')
s=re.sub(r'assets/[a-z0-9.-]+\.(?:woff2|png|jpg)',inline,s)
s=s.replace('See the two OFL licenses in the assets folder.',escape('\n'.join(f.read_text() for f in sorted((root/'assets').glob('*.txt')))))
(root/'Review.html').write_text(s)
