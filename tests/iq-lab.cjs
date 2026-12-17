const fs=require("node:fs"),vm=require("node:vm"),assert=require("node:assert/strict")
function load(file){
    const api={}
    vm.runInNewContext(fs.readFileSync("app/"+file+".js","utf8"),api)
    return api
}
const math=load("IqMath"),fmt=load("IqFormat"),fft=load("SpectrumLab").iqPower
const rate=192000,center=14192000
const tone=math.demo(0)
const r=math.analyze(tone,rate,center,fft)
assert.ok(Math.abs(r.rms-Math.SQRT1_2)<1e-7)
assert.ok(Math.abs(r.db+3.0103)<1e-4)
assert.equal(r.peakHz,center+12000)
assert.equal(r.width,3*rate/4096)
const inverse=tone.map((v,i)=>i%2?-v:v)
assert.equal(math.analyze(inverse,rate,center,fft).peakHz,center-12000)
assert.equal(math.analyze(Array(64).fill(0),rate,center,fft).width,null)
assert.throws(()=>math.analyze([0,1],rate,center,fft))
const qpsk=math.demo(1)
assert.ok(math.density(qpsk,fft).max>0)
assert.ok(math.analyze(math.demo(2),rate,center,fft).width>=36000)
assert.ok(math.csv(math.report("demo",{},0,r)).includes("bandwidth99Hz"))
function wav(float){
    const bytes=float?8:4
    const raw=Buffer.alloc(56+bytes*128)
    raw.write("RIFF");raw.writeUInt32LE(raw.length-8,4)
    raw.write("WAVEfmt ",8);raw.writeUInt32LE(16,16)
    raw.writeUInt16LE(float?3:1,20);raw.writeUInt16LE(2,22)
    raw.writeUInt32LE(rate,24);raw.writeUInt32LE(rate*bytes,28)
    raw.writeUInt16LE(bytes,32);raw.writeUInt16LE(bytes*4,34)
    raw.write("JUNK",36);raw.writeUInt32LE(3,40)
    raw.write("data",48);raw.writeUInt32LE(bytes*128,52)
    if(float){raw.writeFloatLE(.5,56);raw.writeFloatLE(-.25,60)}
    else {raw.writeInt16LE(16384,56);raw.writeInt16LE(-8192,58)}
    return raw
}
for(const float of [true,false]){
    const raw=wav(float)
    const file={kind:"wav",header:raw.buffer,size:raw.length}
    const info=fmt.inspect(file)
    assert.equal(info.offset,56)
    assert.equal(info.count,128)
    assert.equal(info.center,0)
    const p=fmt.selection(info,0,64,-96000,96000)
    const part=raw.buffer.slice(p.offset,p.offset+p.bytes)
    assert.deepEqual([...fmt.samples(part,info.type).slice(0,2)],[.5,-.25])
    const meta=fmt.metadata(info,p)
    assert.equal(meta.annotations[0]["core:sample_count"],64)
    const back=fmt.inspect({kind:"sigmf",size:p.bytes,json:JSON.stringify(meta)})
    assert.equal(back.count,64)
    assert.equal(back.type,info.type)
    meta.captures.push({"core:sample_start":32})
    assert.throws(()=>fmt.inspect({kind:"sigmf",size:p.bytes,json:JSON.stringify(meta)}))
    assert.throws(()=>fmt.inspect({...file,size:file.size-1}))
    raw.writeUInt16LE(1,22)
    assert.throws(()=>fmt.inspect(file))
}
const doc={version:1,datatype:"cf32_le",complete:true,sample_rate:rate,center_hz:center,samples:128,discontinuities:[64]}
const file={kind:"cf32",size:1024,json:JSON.stringify(doc)}
const info=fmt.inspect(file)
assert.equal(fmt.selection(info,64,64,center,center+1).offset,512)
assert.equal(fmt.selection(info,0,64,center,center+1).bytes,512)
assert.throws(()=>fmt.selection(info,1,65,center,center+1),/gap/)
assert.throws(()=>fmt.selection(info,65,64,center,center+1),/bounds/)
assert.throws(()=>fmt.selection(info,64,64,center,center+96001),/bounds/)
assert.throws(()=>fmt.inspect({...file,size:512}))
assert.throws(()=>fmt.samples(new Float32Array([NaN,0]).buffer,"cf32_le"))
console.log("Complex FFT, density, occupied bandwidth, IQ WAV, CF32, SigMF and selection OK")
