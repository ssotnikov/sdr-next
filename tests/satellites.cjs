const fs = require("node:fs"), vm = require("node:vm"), assert = require("node:assert/strict")
function load(name) {
    const context = {}
    vm.runInNewContext(fs.readFileSync("app/"+name+".js","utf8"),context)
    return context
}
const lib = load("SatelliteLib").api, o = load("Orbit"), locator = load("SwlLog").locator
// Vallado verification case 5, SGP4-VER.TLE and tcppver.out
const tle = "1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753\n"+
            "2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667"
const input = {name:"Vanguard",grid:"JN58",hz:145800000,mask:10,tle}
const ctx = o.setup(input,lib,locator)
const pos = lib.sgp4(ctx.record,0).position
for(const [k,v] of Object.entries({x:7022.46529266,y:-1400.08296755,z:0.03995155}))
    assert.ok(Math.abs(pos[k]-v)<1e-5)
assert.throws(()=>o.tle(tle.slice(0,-1)+"8"),/checksum/)
assert.throws(()=>o.setup({...input,grid:"??"},lib,locator),/locator/)
assert.throws(()=>o.setup({...input,hz:0},lib,locator),/input/)
const job = o.start(ctx,ctx.epoch)
while(!o.advance(job,60)) {}
assert.ok(job.passes.length)
for(const row of job.passes) {
    assert.ok(row.rise < row.peak && row.peak < row.end && row.el>=10)
    assert.ok(!o.track(ctx,row.rise-300).visible && o.track(ctx,row.rise).visible)
    assert.ok(o.track(ctx,row.end-300).visible && !o.track(ctx,row.end).visible)
}
assert.ok(job.passes.some(p=>o.track(ctx,p.rise).shift>0 && o.track(ctx,p.end).shift<0))
const row = job.passes[0]
const plans = o.add([],row)
assert.throws(()=>o.add(plans,{...row,rise:row.rise+100}),/duplicate/)
assert.equal(o.validate({version:1,plans,config:input},lib,locator).plans.length,1)
assert.throws(()=>o.validate({version:1,plans:[{...row,end:0}]},lib,locator),/plan/)
assert.equal(JSON.parse(o.exportPlan(row)).pass.config.hz,input.hz)
let reads=0, stored=""
const backend = {
    readCollection() { reads++; return stored ? {json:stored} : {missing:true} },
    writeCollection(k,data) { assert.equal(k,"satellites"); stored=data; return "" }
}
assert.throws(()=>o.readStore(backend,true,lib,locator),/disabled/)
assert.throws(()=>o.writeStore(backend,true,input,plans,lib,locator),/disabled/)
assert.equal(reads,0)
assert.equal(stored,"")
assert.equal(o.readStore(backend,false,lib,locator).plans.length,0)
o.writeStore(backend,false,input,plans,lib,locator)
assert.equal(o.readStore(backend,false,lib,locator).plans[0].rise,row.rise)
assert.throws(()=>o.writeStore({writeCollection:()=>"size"},false,input,[],lib,locator),/write/)
assert.equal(o.due(plans,row.rise-60001,[]).alerts.length,0)
const notice = o.due(plans,row.rise-60000,[])
assert.equal(notice.alerts.length,1)
assert.equal(o.due(plans,row.rise,notice.active).alerts.length,0)
assert.equal(o.due(plans,row.end,[]).active.length,0)
console.log("SGP4 reference, TLE, Doppler, UTC passes, storage and export OK",job.passes.length)
