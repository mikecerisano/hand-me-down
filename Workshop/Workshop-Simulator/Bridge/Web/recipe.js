// This is the shared contract used by both the web workshop and the offline checker.
const Recipe = (() => {
  const fields = {
    format:{enum:["handmedown-workshop-3","handmedown-workshop-2"]},
    name:{type:"string",minLength:1,maxLength:22,pattern:"^(?=.*\\S)[^\\u0000-\\u001f\\u007f\\u202a-\\u202e\\u2066-\\u2069]+$"},
    body:{enum:["Compact","Instant","Rangefinder"]},
    finish:{enum:["Enamel","Aluminium","Rubber"]},
    shell:{type:"string",pattern:"^#[0-9a-fA-F]{6}$"},
    accent:{type:"string",pattern:"^#[0-9a-fA-F]{6}$"},
    shutter:{enum:["Round","Pill","Square"]},
    detail:{enum:["Stripes","Tape","Plain"]},
    frame:{enum:["4:3","1:1","2.39:1"]},
    palette:{enum:["Colour","Silver","Sepia"]}
  };
  const knobs = {exposure:[-20,20],contrast:[-100,100],shadows:[-100,100],highlights:[-100,100],
    warmth:[-100,100],tint:[-100,100],saturation:[-100,100],fade:[0,100],
    grain:[0,100],bloom:[0,100],halation:[0,100],vignette:[0,100]};
  for(const [key,[minimum,maximum]] of Object.entries(knobs)){
    fields[key]={type:"integer",minimum,maximum};
  }
  const legacySchema={$schema:"https://json-schema.org/draft/2020-12/schema",title:"HandMeDown workshop prototype 3",
    type:"object",properties:fields,required:Object.keys(fields),additionalProperties:false};
  const geometry=typeof module!=="undefined"?require("./layout.js"):Layout;
  const variants=Object.entries(geometry.specs).map(([kind,[,,minimum,maximum]])=>({
    type:"object",properties:{kind:{const:kind},size:{type:"integer",minimum,maximum},
      x:{type:"integer",minimum:20,maximum:1180},y:{type:"integer",minimum:20,maximum:770},
      ...(kind==="Finder"?{shape:{enum:["Square","Wide"]}}:{})},
    required:["kind","size","x","y"],additionalProperties:false
  }));
  const flares=["Blue","Amber","White"];
  const grains=["Medium format","35mm","16mm","Super 8","Pushed","Silver","Digital"];
  const grainKnobs={grainSize:[-100,100],roughness:[-100,100]};
  const schema={...legacySchema,title:"HandMeDown workshop 6",
    description:"Structural checks only. Run Recipe.check for part spacing and dynamic fit.",
    properties:{...fields,format:{const:"handmedown-workshop-6"},
      grainStyle:{enum:grains},grainSize:{type:"integer",minimum:-100,maximum:100},
      roughness:{type:"integer",minimum:-100,maximum:100},body:{enum:geometry.bodies},
      flare:{enum:flares},streak:{type:"integer",minimum:0,maximum:100},span:{type:"integer",minimum:10,maximum:100},halation:{type:"integer",minimum:0,maximum:200},
      by:{anyOf:[{const:""},{...fields.name,maxLength:32}]},
      parts:{type:"array",minItems:2,maxItems:24,items:{oneOf:variants}}},
    required:[...Object.keys(fields),"by","parts","flare","streak","span","grainStyle","grainSize","roughness"]};
  function check(p){
    if(!p || typeof p!=="object" || Array.isArray(p)) throw Error("Choose a recipe object.");
    const textured=p.format==="handmedown-workshop-6";
    const latest=textured||p.format==="handmedown-workshop-5";
    if(latest||p.format==="handmedown-workshop-4"){
      const {by,parts,...rest}=p;
      if(!Number.isInteger(rest.halation)||rest.halation<0||rest.halation>200)throw Error("Check the halation field.");
      const options={};
      if(latest){
        if(!geometry.bodies.includes(p.body)||!flares.includes(p.flare)||!Number.isInteger(p.streak)||p.streak<0||p.streak>100||
           !Number.isInteger(p.span)||p.span<10||p.span>100)throw Error("Check the body and lens flare settings.");
        for(const key of ["flare","streak","span"]){options[key]=rest[key];delete rest[key]}
        if(textured){
          if(!grains.includes(p.grainStyle))throw Error("Choose a grain style.");
          for(const [key,[min,max]] of Object.entries(grainKnobs))
            if(!Number.isInteger(p[key])||p[key]<min||p[key]>max)throw Error("Check the grain controls.");
          for(const key of ["grainStyle","grainSize","roughness"]){options[key]=rest[key];delete rest[key]}
        }
        rest.body="Compact"
      }
      const core=check({...rest,halation:0,format:"handmedown-workshop-3"});
      core.body=p.body;
      core.halation=rest.halation;
      if(typeof by!=="string"||Array.from(by).length>32||by!==""&&!new RegExp(fields.name.pattern,"u").test(by))
        throw Error("Use up to 32 printable characters for the credit.");
      const valid=geometry.validate(parts);
      if(!latest&&(valid.length>18||valid.some(q=>!Object.keys(geometry.specs).slice(0,18).includes(q.kind))))throw Error("New hardware requires Workshop 5.");
      return {...core,format:p.format,by,parts:valid,...options};
    }
    const out={};
    for (const k of Object.keys(p)) if (!Object.hasOwn(fields,k)) throw Error("Unknown field "+k.slice(0,32));
    for (const [k,f] of Object.entries(fields)){
      if (!Object.hasOwn(p,k)) throw Error("Missing "+k);
      const v=p[k];
      if(f.const? v!==f.const : f.enum? !f.enum.includes(v) : f.type==="integer"?
        !Number.isInteger(v)||v<f.minimum||v>f.maximum :
        typeof v!=="string"||!new RegExp(f.pattern,"u").test(v)||Array.from(v).length>(f.maxLength||7)){
        throw Error("Check the "+k+" field.");
      }
      out[k]=v;
    }
    return out;
  }
  const base={format:fields.format.enum[0],name:"Rink Rat 98",body:"Compact",finish:"Enamel",
    shell:"#58b4a7",accent:"#f45334",shutter:"Round",detail:"Stripes",frame:"4:3",palette:"Colour",
    exposure:0,contrast:14,shadows:8,highlights:-14,warmth:-18,tint:-8,saturation:8,fade:7,grain:24,bloom:24,halation:12,vignette:23};
  const instant={...base,name:"Sunroom",body:"Instant",shell:"#efadba",accent:"#fa713e",shutter:"Square",finish:"Rubber",
    detail:"Tape",frame:"1:1",warmth:24,contrast:-18,saturation:-18,fade:26,bloom:55,halation:18,grain:15};
  const range={...base,name:"Night Shift",body:"Rangefinder",shell:"#b4bac3",accent:"#bc3223",shutter:"Pill",detail:"Plain",
    finish:"Aluminium",frame:"2.39:1",palette:"Silver",contrast:48,shadows:-12,grain:62,fade:3,vignette:54,bloom:8};
  // V3 stored the body family alone. Resolve it for drawing and hit testing
  // without changing the saved recipe, which is also the camera's identity.
  function withLayout(p){
    if(p.format!=="handmedown-workshop-3"||p.parts)return p;
    return {...p,format:"handmedown-workshop-4",by:"",parts:geometry.standard(p.body)}
  }
  // Classic uses the earlier wire format, so ordinary edits still travel to older builds.
  function withGrain(camera,style,size=0,rough=0){
    const {grainStyle,grainSize,roughness,...p}=camera;
    if(!style)return grainStyle?{...p,format:"handmedown-workshop-5"}:p;
    return {...withLayout(p),format:"handmedown-workshop-6",flare:p.flare??"Blue",streak:p.streak??0,
      span:p.span??55,grainStyle:style,grainSize:size,roughness:rough}
  }
  return {fields,knobs,schema,flares,grains,grainKnobs,withGrain,legacySchema,check,withLayout,examples:[base,instant,range].map(check)};
})();
if(typeof module!=="undefined") module.exports=Recipe;
