// Run from the repository root with node tests/appearance.cjs.
const fs = require("node:fs")
const vm = require("node:vm")
const assert = require("node:assert/strict")
const a = {}
for (const name of ["BrandTokens","Appearance"])
    vm.runInNewContext(fs.readFileSync("app/"+name+".js","utf8").replace(".pragma library",""),a)
const base = a.builtins(a.themes,["#000000","#ffffff"])
const folder = "docs/sdr/examples/appearance/"
const fixtures = fs.readdirSync(folder).filter(n=>n.endsWith(".json") && !n.includes("fragment"))
    .map(n=>JSON.parse(fs.readFileSync(folder+n)))
for (const r of [...base.flatMap(Object.values),...fixtures]) {
    a.validate(base,r)
    for (const patch of [{id:"../bad"},{format:"1"},{format:2},{name:""},{unknown:1},{kind:null}])
        assert.throws(()=>a.validate(base,{...r,...patch}))
}
const map = base[3]["builtin:next"]
const stops = map.stops
for (const pos of [-1,0,1,1.1,NaN,Infinity,"0.5"])
    assert.throws(()=>a.validate(base,{...map,stops:[stops[0],{pos,color:"#ffffff"},stops.at(-1)]}))
assert.throws(()=>a.validate(base,{...map,colors:[]}))
const dense = {format:1,kind:"color-map",id:"m",name:"M",colors:Array(4096).fill("#123456")}
a.validate(base,dense)
assert.equal(a.strip(a.stops(dense),256)[255],"#123456")
dense.colors.push("#000000")
assert.throws(()=>a.validate(base,dense))
for(const patch of [{readout:"#101c2c"},{traceFill:"#ff0000"},{trace:"#101c2c"},{traceFill:"#7ee4e0ff"},{grid:"red"},{__unknown:1}]) {
    const s=a.copy(base[1]["builtin:classic-teal"])
    Object.assign(s.variants.light.colors,patch)
    assert.throws(()=>a.validate(base,s))
}
const errors=[]
const files=fixtures.map(r=>({json:JSON.stringify(r),directoryKind:r.kind}))
const cat=a.catalog(base,[...files,...files,{json:"{"}],errors)
assert.equal(errors.length,files.length+1)
const choice=a.selection({theme:2,palette:1})
assert.equal(choice.mode,"system")
assert.equal(choice.colorMapId,"builtin:amber")
choice.uiThemeId="user:missing"
choice.waterfallStyleId="user:classic-teal"
const resolved=a.resolve(cat,choice)
assert.equal(resolved[0],base[0]["builtin:sdr-next"])
assert.equal(choice.uiThemeId,"user:missing")
assert.equal(resolved[2].id,"classic-teal")
assert.equal(a.selection({}).colorMapId,"builtin:next")
console.log("Appearance OK,",fixtures.length,"fixtures")
