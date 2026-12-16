window.addEventListener("load",async()=>{
  const result=item("p",document.body,"RUNNING");
  result.id="result";
  function assert(ok,reason){if(!ok)throw Error(reason)}
  function hash(id="photo"){
    const c=$(id),a=c.getContext("2d").getImageData(0,0,c.width,c.height).data;
    let h=17;
    for(let j=0;j<a.length;j+=131) h=(Math.imul(h,31)+a[j])>>>0;
    return h
  }
  function tap(name){
    const b=[...document.querySelectorAll("button")].find(b=>b.textContent===name);
    assert(b,"Missing "+name);b.click()
  }
  function change(el,v){el.value=v;el.dispatchEvent(new Event("input"));el.dispatchEvent(new Event("change"))}
  try{
    await document.fonts.ready;
    assert(source?.w,"Sample did not render");
    const back=hash("back"),first=hash();
    tap("Instant");assert(hash("back")!==back&&hash()===first,"body swap");
    tap("Rangefinder");tap("Rubber");tap("Tape");tap("Square");
    change($("name"),"Camera 52");
    tap("Film");tap("Silver");assert($("warmth").parentElement.hidden,"monochrome");
    tap("Colour");change($("exposure"),12);refresh();assert(hash()!==first,"exposure");
    tap("Lens");tap("2.39:1");assert($("photo").height===418,"crop");
    change($("halation"),76);refresh();const target=hash();
    $("trigger").click();assert(proof&&!$("print").hidden&&hash()===target,"print and finder");
    $("compare").click();assert(hash()!==target,"original");$("compare").click();assert(hash()===target,"restore");
    let captured;const create=URL.createObjectURL;URL.createObjectURL=blob=>{captured=blob;return create(blob)};
    HTMLAnchorElement.prototype.click=function(){};
    $("save").click();const data=await captured.text();
    assert(captured.size<8192&&data===json(),"settings only");
    tap("Sunroom");assert(hash()!==target,"switch presets");
    const files=new DataTransfer();files.items.add(new File([data],"new.json"));$("recipeFile").files=files.files;
    await $("recipeFile").onchange();assert(target===hash()&&model.name==="Camera 52","reload");
    tap("Recipe");
    const invalid=[{...model,grain:101},{...model,name:" "},{...model,remote:"https://example.invalid"},{...model,frame:"bad"},{...model,shell:"#123"},{...model,fade:0.3},{...model,format:null},{...model,body:null}];
    for(const bad of invalid){
      const was=json();change(document.querySelector("textarea"),JSON.stringify(bad));tap("Apply recipe");
      assert(dirty&&was===json()&&hash()===target,"invalid recipe changed state")
    }
    change(document.querySelector("textarea"),JSON.stringify({...model,grain:0}));
    tap("Apply recipe");assert(!dirty&&model.grain===0,"edited recipe");
    tap("Undo");assert(hash()===target,"undo");
    tap("Camera");tap("Lens");tap("Night Shift");
    const finalLook=json(),night=hash();
    $("proofs").click();assert($("pair").open,"comparison did not open");
    assert(hash("newPrint")===night&&hash("oldPrint")!==night,"comparison");
    const older=hash("oldPrint");
    $("target").click();assert(hash("newPrint")!==night,"test chart");
    $("done").click();assert(hash()===night&&json()===finalLook,"preview changed recipe");
    read(finalLook.replace("workshop-3","workshop-2"));
    assert(hash()===older&&JSON.parse(json()).format==="handmedown-workshop-2","preserve earlier look");
    $("proofs").click();$("convert").click();
    assert(hash()===night&&json()===finalLook,"v3 conversion");
    $("undo").click();assert(hash()===older,"restore v2");
    set({...Recipe.examples[0],exposure:10});
    $("proofs").click();
    result.textContent="PASS "+innerWidth;
  }catch(e){result.textContent="FAIL "+e.message}
})
