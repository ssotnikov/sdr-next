var mib=1048576
function plan(kind,rate,minutes,part,available){
    if(!["iq","wav","both"].includes(kind) || !Number.isInteger(minutes) || minutes<1 ||
       minutes>525600 || !Number.isInteger(part) || part<1 || part>1048576 ||
       (kind!=="wav" && (!Number.isInteger(rate) || rate<48000 || rate>20000000)))throw new Error("input")
    const seconds=minutes*60
    const iq=kind==="wav"?0:seconds*rate*8
    const audio=kind==="iq"?0:seconds*48000*2
    const wavPayload=Math.floor(Math.min(part*mib-44,4294967295-36)/2)*2
    const wavParts=Math.ceil(audio/wavPayload)
    const iqParts=Math.ceil(iq/(part*mib))
    const bytes=iq+audio+44*wavParts
    return {kind:kind,rate:kind==="wav"?48000:rate,minutes:minutes,part:part,bytes:bytes,
        wavParts:wavParts,iqParts:iqParts,enough:Number.isFinite(available) && available>=0?available>=bytes:null}
}
function validDate(ms){return Number.isSafeInteger(ms) && ms>=0 && ms<8640000000000000}
function text(s,n){return typeof s==="string" && s.length<=n && !/[\x00-\x1f]/.test(s)}
function validate(r){
    if(!r || !text(r.url,4096) || !/^file:\/\/\/[^/]/i.test(r.url) || !text(r.name,512) ||
       !["wav","iq"].includes(r.kind) || !Number.isSafeInteger(r.bytes) || r.bytes<=0 ||
       !Number.isSafeInteger(r.rate) || r.rate<1 || r.rate>20000000 ||
       !Number.isSafeInteger(r.samples) || r.samples<=0 ||
       r.bytes!==(r.kind==="iq"?r.samples*8:44+r.samples*2) ||
       (r.kind==="wav" && r.rate!==48000) || !validDate(r.start) ||
       !Number.isSafeInteger(r.hz) || r.hz<0 || r.hz>1e12 || !text(r.mode,32) ||
       !text(r.comment,512) || typeof r.complete!=="boolean" ||
       !Number.isSafeInteger(r.gaps) || r.gaps<0 || !Array.isArray(r.marks) || r.marks.length>128 ||
       !r.marks.every(m=>m && text(m.name,64) && m.name.trim() && Number.isSafeInteger(m.sample) &&
            m.sample>=0 && m.sample<r.samples))throw new Error("input")
    return r
}
function duration(r){return r.samples/r.rate}
function describe(file){
    const row={url:file.url,name:file.name,bytes:file.bytes,kind:file.kind,mode:"",comment:"",marks:[],
        complete:true,gaps:0,hz:0,start:0}
    if(file.kind==="iq"){
        const m=file.meta
        if(!m || m.version!==1 || m.datatype!=="cf32_le" || m.time_domain!=="file_sample_index" ||
           typeof m.started_utc!=="string" || !m.started_utc.endsWith("Z") ||
           !Array.isArray(m.discontinuities) || !m.discontinuities.every(n=>Number.isSafeInteger(n) && n>=0 && n<m.samples))
            throw new Error("metadata")
        Object.assign(row,{rate:m.sample_rate,samples:m.samples,hz:m.center_hz,start:Date.parse(m.started_utc),
            complete:m.complete,gaps:m.discontinuities.length})
    }else{
        const stamp=/^sdr-(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)(\d\d)-(\d{3})-[a-f0-9]{8}\.wav$/i.exec(file.name)
        if(stamp)row.start=Date.parse(stamp.slice(1,4).join("-")+"T"+stamp.slice(4,7).join(":")+"."+stamp[7]+"Z")
        row.rate=48000
        row.samples=(file.bytes-44)/2
    }
    return validate(row)
}
function upsert(list,file){
    const r=describe(file)
    const i=list.findIndex(v=>v.url===r.url)
    if(i<0){
        if(list.length>=256)throw new Error("limit")
        return [r].concat(list)
    }
    const old=list[i]
    if(r.bytes!==old.bytes || r.rate!==old.rate || r.start!==old.start ||
       (r.kind==="iq" && r.hz!==old.hz))throw new Error("changed")
    const copy=list.slice()
    copy[i]=validate(Object.assign({},old,{complete:r.complete,gaps:r.gaps}))
    return copy
}
function edit(row,hz,mode,comment){
    return validate(Object.assign({},row,{hz:row.kind==="iq"?row.hz:hz,mode:mode.trim(),comment:comment.trim()}))
}
function mark(row,sample,name){
    const marks=row.marks.filter(m=>m.sample!==sample)
    if(name!==null)marks.push({sample:sample,name:name.trim()})
    return validate(Object.assign({},row,{marks:marks.sort((a,b)=>a.sample-b.sample)}))
}
function includesHz(r,hz){
    return r.hz>0 && (r.kind==="wav"?hz===r.hz:hz>=r.hz-r.rate/2 && hz<r.hz+r.rate/2)
}
function links(r,events){
    if(!r.start || !r.hz)return []
    return events.filter(e=>e.source==="fft" && e.end>=r.start && e.start<r.start+duration(r)*1000 && includesHz(r,e.hz))
}
function date(r){return r.start?new Date(r.start).toISOString().slice(0,19).replace("T"," "):"—"}
function search(list,query,bands){
    const q=query.trim().toLowerCase()
    return list.filter(r=>[r.name,date(r),r.hz||"",r.mode,r.comment,...r.marks.map(m=>m.name),
        ...bands.filter(b=>r.hz>=b.low && r.hz<=b.high).map(b=>b.name)].join(" ").toLowerCase().includes(q) ||
        (/^\d+$/.test(q) && includesHz(r,Number(q))))
}
