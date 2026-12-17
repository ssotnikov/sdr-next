var modes = ["FREE","CENTER","FOLLOW","LOCK","OFFSET"]
var shapes = ["OFF","USB","LSB","AM/FM"]
var initial = {mode:"FREE",delta:0,shape:"OFF",near:300,far:2900,tint:"",alpha:18}
function validTuning(t) {
    return !!t && modes.includes(t.mode) && shapes.includes(t.shape) &&
        Number.isSafeInteger(t.delta) && Math.abs(t.delta)<=10000000 &&
        Number.isInteger(t.near) && Number.isInteger(t.far) && t.near>=0 &&
        t.near+10<=t.far && t.far<=100000 &&
        typeof t.tint==="string" && (!t.tint || /^#[0-9a-f]{6}$/i.test(t.tint)) &&
        Number.isInteger(t.alpha) && t.alpha>=0 && t.alpha<=100
}
function bounds(t) {
    if(t.shape==="USB") return [t.near,t.far]
    if(t.shape==="LSB") return [-t.far,-t.near]
    return t.shape==="AM/FM" ? [-t.far,t.far] : [0,0]
}
function drag(t,index,hz) {
    const next=Object.assign({},t)
    const n=Math.round(hz/10)*10
    if(t.shape==="AM/FM") {
        next.far=Math.max(10,Math.min(100000,index ? n : -n))
        next.near=Math.min(next.near,next.far-10)
    } else {
        const d=t.shape==="USB"?n:-n
        if(index===(t.shape==="USB"?0:1)) next.near=Math.max(0,Math.min(t.far-10,d))
        else next.far=Math.min(100000,Math.max(t.near+10,d))
    }
    return validTuning(next) ? next : t
}
// Same channel margin as Demodulator::configure (ADR-035).
function guard(mode,rate) {
    if(!Number.isFinite(rate) || rate<48000 || rate>20000000 || (mode==="WFM" && rate<192000)) return -1
    if(!["AM","NFM","WFM"].includes(mode)) return 0
    const channel=rate/Math.floor(rate/(mode==="WFM"?192000:48000))
    const cutoff=mode==="WFM"?85000:mode==="NFM"?10000:6000
    return Math.min(channel/2,Math.min(cutoff,.45*channel)+channel/16)
}
function check(center,offset,rate,half,min,max) {
    if(![center,offset,rate,half].every(Number.isFinite) || !(rate>0) || half<0) return "input"
    if(center<min || center>max || center+offset<0) return "center"
    if(Math.abs(offset)>=rate/2 || Math.abs(offset)+half>rate/2) return "band"
    return ""
}
function plan(t,s,hz) {
    if(!validTuning(t) || !Number.isFinite(hz)) return {error:"input"}
    let center=s.center
    if(t.mode==="OFFSET") center=hz-t.delta
    const outside=Math.abs(hz-center)+s.half>s.rate/2 || Math.abs(hz-center)>=s.rate/2
    if((outside && t.mode==="FOLLOW") || (t.mode==="CENTER" && (outside || Math.abs(hz-center)>s.rate*(1-s.span)/2)))
        center=Math.max(s.min,Math.min(s.max,hz))
    const offset=hz-center
    const error=check(center,offset,s.rate,s.half,s.min,s.max)
    if(error) return {error:t.mode==="LOCK" && error==="band"?"lock":error}
    for(const other of s.others || [])
        if(Math.abs(other.hz-center)+other.half>s.rate/2) return {error:"band"}
    return {center:center,offset:offset,position:position(t.mode,offset,s)}
}
function position(mode,offset,s) {
    const half=s.span/2, at=.5+offset/s.rate
    const edge=Math.abs(at-s.position)+s.half/s.rate
    if(mode==="CENTER" || (mode==="FOLLOW" && edge>=half*.85))
        return Math.max(half,Math.min(1-half,at))
    return s.position
}
