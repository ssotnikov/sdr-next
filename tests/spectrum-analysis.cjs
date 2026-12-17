const assert = require("node:assert/strict")
const rf = {}
require("node:vm").runInNewContext(require("node:fs").readFileSync("app/SpectrumMath.js","utf8"),rf)
const frame = {data:[-95,-80,NaN,-70,-85,-65,-92,-40],center:100,rate:80}
assert.equal(rf.measure(frame,60,0).db,-95)
assert.equal(rf.measure(frame,59,0),null)
assert.equal(rf.measure(frame,140,0),null)
assert.equal(rf.measure(frame,null,0),null)
assert.equal(rf.measure(frame,80,0),null)
assert.equal(rf.measure(frame,85,1).hz,90)
assert.equal(rf.measure(frame,100,8,90,120).hz,110)
assert.equal(rf.measure(frame,100,8).hz,130)
for(const center of [14192000,7134000]) {
    for(const span of [192000,48000,12000]) {
        const ticks=rf.ticks(center-span/2,span,820)
        assert.ok(ticks.length>=3 && ticks.length<=9)
        for(let i=0;i<ticks.length;i++) {
            const t=ticks[i]
            assert.ok(Math.abs((center-span/2+t.fraction*span)-Number(t.text)*1e6)<1e-6)
            if(i) assert.ok((t.fraction-ticks[i-1].fraction)*820>=105.99)
        }
    }
}
const s=rf.history()
rf.advance(s,[-60,NaN],1e6,2,2,6)
rf.advance(s,[-80,-50],2e6,2,2,6)
assert.ok(Math.abs(s.mean[0]+62.967086)<1e-5)
assert.equal(s.peak[0],-60)
assert.equal(s.mean[1],-50)
rf.advance(s,[-80,NaN],3.5e6,2,2,6)
assert.equal(s.peak[0],-63)
assert.ok(Math.abs(s.mean[0]+80)<1e-6)
s.last=0
rf.advance(s,[-95,NaN],50e6,2,2,6)
assert.equal(s.peak[0],-63)
assert.ok(Number.isNaN(s.mean[1]))
for(const duration of [0,1]) {
    const t=rf.history()
    rf.advance(t,[-30],1e6,0,duration,0)
    rf.advance(t,[-90],10e6,0,duration,0)
    assert.equal(t.peak[0],duration===0?-30:-90)
    assert.equal(t.rows.length,0)
}
console.log("Spectrum analysis OK")
