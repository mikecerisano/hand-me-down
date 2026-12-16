"""Write the cacheable web edition to the local preview. Offline HTML stays separate."""
from pathlib import Path
from shutil import copyfile
from html import escape
import re
root=Path(__file__).resolve().parent
out=root.parent.parent/'Site'/'hand-me-down'/'workshop'
(out/'assets').mkdir(exist_ok=True,parents=True)
s=(root/'index.html').read_text().replace('<title>', '''<meta name="referrer" content="no-referrer">
<script>if(location.protocol==="file:")location.replace("offline.html"+location.hash)</script>
<title>''')
css='\n'.join((root/(name+'.css')).read_text() for name in ['style','roll','bag','parts','field','pocket'])
(out/'style.css').write_text(css)
assets=s+css
for script in re.findall(r'<script src="(\w+\.js)">',s):
    copyfile(root/script,out/script)
    assets+=(root/script).read_text()
for asset in set(re.findall(r'assets/[a-z0-9.-]+\.(?:woff2|png|jpg)',assets)):
    copyfile(root/asset,out/asset)
s=s.replace('See the two OFL licenses in the assets folder.',escape('\n'.join(f.read_text() for f in sorted((root/'assets').glob('*.txt')))))
(out/'index.html').write_text(s)
copyfile(root/'Workshop.html',out/'offline.html')
