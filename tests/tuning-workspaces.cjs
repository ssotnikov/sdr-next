const assert=require("node:assert/strict")
const fs=require("node:fs"), vm=require("node:vm")
function load(name) {
    const env={}
    vm.runInNewContext(fs.readFileSync("app/"+name+".js","utf8"),env)
    return env
}
const t=load("Tuning"),p=load("Personalization")
const center=14192000
const s={center,rate:192000,half:9000,min:100000,max:50000000,span:.25,position:.5}
const plan=(mode,diff,delta=0)=>t.plan({...t.initial,mode,delta},s,center+diff)
assert.equal(plan("FREE",87000).offset,87000)
assert.equal(plan("FREE",87001).error,"band")
assert.equal(plan("LOCK",-87001).error,"lock")
assert.equal(plan("LOCK",2000).center,center)
assert.equal(plan("CENTER",12000).position,.5625)
assert.equal(plan("CENTER",85000).center,center+85000)
assert.equal(plan("CENTER",85000).position,.5)
assert.equal(t.plan({...t.initial,mode:"CENTER"},{...s,span:1},center+1000).center,center+1000)
assert.equal(t.plan({...t.initial,mode:"OFFSET",delta:3000},s,101000).error,"center")
assert.equal(t.check(center,87000,192000,t.guard("AM",192000),0,1e9),"")
assert.equal(t.check(center,87001,192000,t.guard("AM",192000),0,1e9),"band")
assert.equal(plan("FOLLOW",1000).position,.5)
assert.equal(plan("FOLLOW",20000).position,.5+20000/192000)
assert.equal(plan("FOLLOW",88000).center,center+88000)
assert.equal(plan("OFFSET",88000,3000).center,center+85000)
assert.equal(plan("OFFSET",88000,-3000).offset,-3000)
assert.equal(plan("OFFSET",88000,88000).error,"band")
assert.equal(t.plan({...t.initial,mode:"FOLLOW"},{...s,others:[{hz:center-50000,half:1000}]},center+100000).error,"band")
assert.equal(t.guard("AM",192000),9000)
assert.equal(t.guard("NFM",2400000),13000)
assert.equal(t.guard("WFM",192000),96000)
assert.equal(t.guard("WFM",48000),-1)
assert.equal(t.guard("plugin",192000),0)
for(const shape of t.shapes.slice(1)) {
    const v={...t.initial,shape}
    const [a,b]=t.bounds(v)
    assert.equal(b-a,shape==="AM/FM"?5800:2600)
    if(shape==="USB") assert.equal(a,300)
    if(shape==="LSB") assert.equal(b,-300)
    for(const i of [0,1]) for(const hz of [-150000,-420,0,350,112000]) {
        const r=t.drag(v,i,hz)
        assert.ok(t.validTuning(r))
        const [lo,hi]=t.bounds(r)
        assert.ok(hi-lo>=10)
    }
}
const doc=p.defaults(t.initial)
assert.ok(p.valid(doc,t.validTuning))
assert.equal(p.normalize("shift + ctrl + k"),"Ctrl+Shift+K")
for(const key of ["Esc","escape","ctrl+o","Alt+M","Alt+F4","Ctrl+C"])
    assert.equal(p.shortcuts({...p.keys,rx:key}).error,"conflict")
for(const key of ["Ctrl+Ctrl+X","Q","Ctrl+","", "Shift+B","F25"])
    assert.equal(p.shortcuts({...p.keys,rx:key}).error,"key")
const w={right:true,width:340,tab:2,span:.25,position:.5,display:{version:1},analysis:true}
let saved=p.edit(doc,"workspace"," Evening ",w).value
assert.equal(doc.workspace.length,0)
assert.equal(saved.workspace[0].name,"Evening")
assert.equal(p.edit(saved,"workspace","evening",w).error,"duplicate")
assert.equal(p.edit(saved,"workspace","evening",{...w,tab:9},true).error,"input")
assert.equal(p.edit(saved,"workspace","Evening",null).value.workspace.length,0)
assert.equal(p.edit(doc,"device","Test",{sourceId:""}).error,"input")
const device={sourceId:"synthetic",rate:2400000,gain:10,ppm:0,directSampling:0}
assert.ok(p.valid(p.edit(doc,"device","Test",device).value,t.validTuning))
assert.equal(p.edit(doc,"device","Test",{...device,rate:0}).error,"input")
const rx={mode:"AM",center,offset:300,squelch:-90,tuning:t.initial}
for(let n=0;n<12;n++) saved=p.edit(saved,"receive","R"+n,rx).value
assert.equal(p.edit(saved,"receive","R13",rx).error,"limit")
assert.ok(p.valid(JSON.parse(JSON.stringify(saved)),t.validTuning))
assert.ok(!p.valid({...doc,version:2},t.validTuning))
console.log("Tuning, geometry, shortcuts, profiles OK")
