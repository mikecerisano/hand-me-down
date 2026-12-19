// Each body is an in-app screenshot. The prints are separate samples, developed
// by HandMeDown from the public reference scenes credited below.
const scenes = {
  cat: ['Tabby cat in a Christmas tree', 'Mikael Häggström, M.D. · CC0'],
  neon: ['Dotonbori at night', 'Tokumeigakarinoaoshima · CC0'],
  dogs: ['Leland Melvin with Jake and Scout', 'NASA · Public domain'],
  pub: ['English pub', '55belgianbeerfan · CC0']
};

const cameras = [
  ['marquee-x','Marquee X','cinema-blockbuster','neon','2007','Anamorphic cinema camera',
    'Stand across the street from a neon sign. Leave some darkness on either side and watch a blue flare stretch across the wide 2.39:1 frame.'],
  ['pixie-p80','Pixie P80','pink-compact','cat','2008','Pink pocket digicam',
    'Flash on, friends close, background dark. That little pop of light is half the fun of passing a pink point-and-shoot around a party.'],
  ['nocturne-500t','Nocturne 500T','cinema-midnight','neon','1998','Tungsten night film',
    'Wait for the streetlights to come on. The shadows go cool and a thin red halo gathers around the hottest lights. Look at the edges of the signs.'],
  ['funsnap-27','FunSnap 27','disposable','cat','1996','Disposable camera',
    'Wind the wheel between shots, just like the cardboard camera you took on a school trip. The corners go dark and the grain catches the warm light.'],
  ['storybook-35','Storybook 35','cinema-storybook','dogs','1965','Pastel 35 mm film',
    'Try a portrait beside a window. The blacks soften, colours turn warm and a fine layer of grain stays visible in the quieter parts of the frame.'],
  ['popprint','Popprint','instant','cat','1999','Square instant camera',
    'Put one face in the middle and fill the square. The colours come out a little sun-faded, with room under the picture to write down what happened.'],
  ['spark-s3','Spark S3','digicam-spark','neon','2003','Starburst digicam',
    'Catch the lights on a Christmas tree or the glint off a glass. Tiny four-point stars appear on bright spots. Switch on the flash for icy party colour.'],
  ['kestrel-ii','Kestrel II','bw-rangefinder','cat','1957','Black-and-white rangefinder',
    'Follow the line between sun and shade. A face, a wall and a hard shadow are plenty for this little chrome rangefinder.'],
  ['ember','Ember','experimental-ember','pub','1991','False-colour camera',
    'Aim up through a tree on a clear day. Leaves shift towards crimson while the sky holds its deep blue. A familiar walk can look like another planet.'],
  ['tapemate-dv','TapeMate DV','camcorder','cat','2001','MiniDV-style camcorder',
    'Hand it to whoever is usually behind the camera. Soft detail and faint lines give even a still photo the look of a frame paused on the family TV.'],
  ['sitter-400','Sitter 400','professional-sitter','dogs','1998','Portrait film',
    'Try an outdoor portrait with a hedge or a tree behind your subject. Quiet greens keep the background in check and highlights fall gently across faces.'],
  ['pocketron','Pocketron','flip-phone','cat','2001','Four-tone pocket camera',
    'Move in until the subject reads as a silhouette. Four shades of green and a grid of big dots are all Pocketron has to draw with.'],
  ['peel-88','Peel 88','instant-peel','dogs','1971','Peel-apart instant film',
    'Keep an eye on the corners of the square. They come out soft and a little uneven, like a print you peeled apart a few seconds early.'],
  ['argenta-2','Argenta 2.0','silver-brick','cat','2002','Two-megapixel compact',
    'Look for a pale sky or a blue wall. Argenta has the cool colour and slightly soft detail of the silver brick that used to live in a kitchen drawer.'],
  ['ripcord-16r','Ripcord 16R','cinema-grindhouse','pub','1972','16 mm movie camera',
    'Shoot a short clip from the passenger seat. Watch the frame shift just a little as it plays. Even in a still, the coarse grain gives Ripcord away.'],
  ['bloop-jr','Bloop Jr.','toy','cat','2006','Toy camera',
    'Get down to the height of a kid with their first camera. Big blocks of colour and chunky pixels suit bright toys, painted doors and very patient pets.'],
  ['reverie-s','Reverie S','cinema-dreamscape','pub','1978','Soft-focus cinema camera',
    'Put a bright window just behind someone. Light spills past the edge of the frame and softens the outline of their hair.'],
  ['rhino-wp','Rhino WP','tough','cat','2009','Rugged holiday compact',
    'Take it to the beach for bright towels and blue skies. The chunky yellow body and punchy colour borrow from old waterproof compacts. Keep your phone dry.'],
  ['attic-36','Attic 36','analog-attic','pub','1983','Expired colour film',
    'Try a plain wall in daylight. The colour drifts as you follow it out to the edges, like a roll forgotten in a warm cupboard.'],
  ['vesper-35','Vesper 35','superzoom','cat','1994','Pocket 35 mm camera',
    'Catch the last patch of sunlight on a familiar street. Vesper gives the scene a golden cast, the way you might remember it years later.']
].map(([id,name,file,scene,year,kind,tip]) => ({
  name, year, kind, tip, scene: scenes[scene], url: '/collection/'+id+'/',
  body: scene==='cat' ? '/screenshots/'+file+'.jpg' : '/collection/'+file+'-body.jpg',
  print: scene==='cat' ? '/examples/'+file+'.jpg' : '/collection/'+file+'.jpg'
}));

module.exports = function collection({page,copy,join}) {
  const shelf=cameras.map(c=>`<li><a href="${c.url}"><div class="galleryShot">
    <img loading="lazy" width="1100" height="756" src="${c.body}" alt=""></div>
    <strong>${c.name}</strong><span>${c.kind}</span></a></li>`).join('');
  page('/collection/','20 vintage cameras for iPhone and iPad · HandMeDown',
    'Compare sample photos from 20 cameras, from a disposable and a pink digicam to 16 mm film and a widescreen cinema camera.',
    `<h1>Pick a camera.</h1><p class="lead">See a sample print and get a shot to try. All 20 cameras are free during the beta.</p>
    ${join}<ul class="collection lineup">${shelf}</ul>`);
  cameras.forEach((c,i)=>{
    if(c.body.startsWith('/collection/')) for(const file of [c.body,c.print])copy(__dirname,file.slice(1));
    const next=cameras[(i+1)%cameras.length];
    page(c.url,c.name+' · '+c.kind+' for iPhone and iPad | HandMeDown',c.tip,
      `<a class="back" href="/collection/">← All 20 cameras</a>
      <article class="showcase nativeCamera">
        <div class="pair"><img width="1100" height="756" src="${c.body}" alt="Back of the ${c.name} camera in HandMeDown">
          <a href="${c.print}" class="proof" aria-label="View larger sample print from ${c.name}"><img src="${c.print}" alt="${c.scene[0]}"></a></div>
        <div><p class="credit">${c.year} · ${c.kind}</p><h1>${c.name}</h1>
        <p>${c.tip}</p>${join}
        <p class="instructions">Free beta · iOS 27+ and iPadOS 27+</p></div>
      </article>
      <div class="nextCamera"><small><a href="${c.print}">Full sample</a> · ${c.scene[0]}<br>${c.scene[1]}</small>
      <a href="${next.url}" rel="next">Next up · ${next.name} →</a></div>`,c.body);
  });
};
