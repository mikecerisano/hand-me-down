"""Assemble the local editor shell. Proof images remain separate app resources."""
from pathlib import Path
from html import escape
import base64,re,shutil,sys
root=Path(__file__).resolve().parent
web=root/'Web'
dest=root.parent/'App'/'SnapshotDrawer'/'Workshop'
if '--app' in sys.argv:
    dest=root.parents[2]/'SnapshotDrawer'/'Workshop'
s=(web/'index.html').read_text()
css='\n'.join((web/(n+'.css')).read_text() for n in ['style','roll','bag','parts','field','pocket'])
s=s.replace('<link rel="stylesheet" href="style.css">','<style>'+css+'\n'+(root/'Mobile.css').read_text()+'</style>')
for name in re.findall(r'<script src="(\w+\.js)"></script>',s):
    s=s.replace('<script src="'+name+'"></script>','<script>\n'+(web/name).read_text()+'\n</script>')
s=s.replace('</body>','<script>\n'+(root/'Mobile.js').read_text()+'\n;'+(root/'HandOff.js').read_text()+'\n</script></body>')
s=s.replace('See the two OFL licenses in the assets folder.',escape('\n'.join(p.read_text() for p in sorted((web/'assets').glob('*.txt')))))
def inline(m):
    path=web/m[0]
    mime="image/png" if path.suffix==".png" else "font/woff2"
    return 'data:'+mime+';base64,'+base64.b64encode(path.read_bytes()).decode()
s=re.sub(r'assets/(?:handmedown\.png|[a-z0-9.-]+\.woff2)',inline,s)
for name in ['pier.png','neon.jpg','pub.jpg','dogs.jpg']:
    shutil.copyfile(web/'assets'/name,dest/('workshop-'+name+'.bin'))
(dest/'Mobile.html').write_text(s)
