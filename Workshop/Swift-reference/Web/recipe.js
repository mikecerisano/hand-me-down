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
  const schema={$schema:"https://json-schema.org/draft/2020-12/schema",title:"HandMeDown workshop prototype 3",
    type:"object",properties:fields,required:Object.keys(fields),additionalProperties:false};
  function check(p){
    if(!p || typeof p!=="object" || Array.isArray(p)) throw Error("Choose a recipe object.");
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
  return {fields,knobs,schema,check,examples:[base,instant,range].map(check)};
})();
if(typeof module!=="undefined") module.exports=Recipe;
