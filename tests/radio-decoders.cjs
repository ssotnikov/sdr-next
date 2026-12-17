const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm")
const d={}
vm.runInNewContext(fs.readFileSync("app/RadioDecode.js","utf8"),d)
const data=new Int16Array(48000*38)
let cursor=0,phase=0
function play(hz,ms) {
    for(let i=0;i<Math.round(ms*48);i++) {
        phase+=2*Math.PI*hz/48000
        data[cursor++]=hz?Math.round(Math.sin(phase)*15000):0
    }
}
assert.equal(d.morse(data.subarray(0,4800),700,20,0).text,"")
play(700,1000)
assert.equal(d.morse(data.subarray(0,cursor),700,20,0).text,"")
assert.throws(()=>d.morse(data,700,0,0),/settings/)
for(const wpm of [5,20,50]) {
    cursor=0
    const u=1200/wpm
    play(0,100)
    for(const word of ["... --- ...",".----"]) {
        for(const letter of word.split(" ")) {
            for(const mark of letter){play(700,mark==="."?u:u*3);play(0,u)}
            play(0,u*2)
        }
        play(0,u*4)
    }
    const audio=d.pcm(data.slice(0,cursor).buffer)
    const result=d.morse(audio,700,wpm,7)
    assert.equal(result.text,"SOS 1")
    assert.ok(Math.abs(result.rows[0].time-7.1)<.01)
    assert.equal(d.morse(audio,1400,wpm,0).text,"")
}
assert.throws(()=>d.pcm(new ArrayBuffer(3)),/audio/)
cursor=0
play(1900,300);play(1200,30)
for(let i=0;i<240;i++){
    play(1200,9);play(1500,3)
    play(i%2?1900:1700,88)
    play(i%2?2300:1500,4.5);play(1900,1.5)
    play(i%2?1900:2100,44)
}
assert.throws(()=>d.frameStart(data.subarray(0,cursor-4800),0),/frame/)
const frame=d.frameStart(data.subarray(0,cursor),2)
assert.ok(Math.abs(frame.time-2.33)<.001)
assert.throws(()=>d.imageRecord(frame,"demo.wav"),/frame/)
assert.equal(d.advanceFrame(frame,1),false)
assert.equal(d.advanceFrame(frame,119),true)
for(let i=0;i<240;i++){
    const p=(320*i+160)*3
    assert.ok(Math.abs(frame.rgb[p]-(i%2?217:153))<6)
    assert.ok(Math.abs(frame.rgb[p+2]-(i%2?127:63))<6)
}
const record=d.imageRecord(frame,"test.wav")
const rows=d.insert([],record)
assert.throws(()=>d.insert(rows,record),/duplicate/)
assert.throws(()=>d.gallery({version:1,rows:[{...record,hex:"ff"}]}),/gallery/)
assert.throws(()=>d.gallery({version:1,rows:Array(13).fill(record)}),/gallery/)
console.log("CW 5/20/50 WPM, silence, off-tone, Robot 36 timing, color, truncation and gallery OK")
