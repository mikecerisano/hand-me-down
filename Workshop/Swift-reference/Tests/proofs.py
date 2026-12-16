from pathlib import Path
import sys,json,base64
d=Path(sys.argv[1])
def packed(p):return base64.b64encode(p.read_bytes()).decode()
sources=[
 ('dogs',750,"NASA · Leland Melvin with Jake and Scout","NASA_astronaut_Leland_D._Melvin_with_his_dogs_Jake_and_Scout.jpg"),
 ('pub',1000,"55belgianbeerfan · English pub · CC0","Interior_of_an_English_pub.jpg"),
 ('neon',418,"Tokumeigakarinoaoshima · Dotonbori at night · CC0","Neon_signs_in_Dotonbori_at_night%2C16th_August_2014_%283%29.JPG")]
examples=[]
for k,h,title,url in sources:
 examples.append(dict(recipe=json.loads((d/(k+'-0.json')).read_text()),height=h,credit=title,url="https://commons.wikimedia.org/wiki/File:"+url,source=packed(d/(k+'.rgba')),swift=packed(d/(k+'.swift-rgba'))))
template=Path('Tests/proofs.html').read_text()
Path("Recipe-proofs.html").write_text(template.replace('/*RENDERER*/',Path("Web/look.js").read_text()).replace('/*SAMPLES*/',json.dumps(examples)))
