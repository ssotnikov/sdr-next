// One detector per channel. Wall time is for display, sample time measures duration.
function create() {return {active:{},serial:0,last:null}}
function close(detector,key,reason) {
    const row=detector.active[key]
    delete detector.active[key]
    return Object.assign({},row,{reason:reason})
}
function finish(detector,reason) {
    detector.last=null
    return Object.keys(detector.active).map(k=>close(detector,k,reason))
}
function frame(detector,points,ms,utc,threshold,hold) {
    if(!Number.isFinite(ms) || !Number.isFinite(utc)) return []
    if(detector.last!==null && ms===detector.last) return []
    const events=detector.last!==null && (ms<detector.last || ms-detector.last>2000)
        ? finish(detector,"gap") : []
    detector.last=ms
    const seen=new Set()
    for(const p of points) {
        const key=JSON.stringify([p.source,p.device,p.channel,p.hz])
        if(seen.has(key) || !Number.isFinite(p.db)) continue
        seen.add(key)
        let a=detector.active[key]
        if(p.db>=threshold) {
            if(!a) {
                a={id:String(utc)+"-"+(++detector.serial),source:p.source,device:p.device,channel:p.channel,
                   hz:p.hz,mode:p.mode,band:p.band,start:utc,end:utc,elapsed:0,peak:p.db,
                   firstMs:ms,quiet:null,reason:"start"}
                detector.active[key]=a
            } else a.reason="active"
            a.quiet=null
            a.elapsed=Math.round(ms-a.firstMs)
            a.end=a.start+a.elapsed
            a.peak=Math.max(a.peak,p.db)
            events.push(Object.assign({},a))
        } else if(a) {
            if(a.quiet===null) a.quiet=ms
            if(ms-a.quiet>=hold) events.push(close(detector,key,"lost"))
        }
    }
    for(const key of Object.keys(detector.active))
        if(!seen.has(key)) events.push(close(detector,key,"gap"))
    return events
}
function snapshot(e) {
    return {id:e.id,source:e.source,device:e.device,channel:e.channel,hz:e.hz,mode:e.mode,band:e.band,
            start:e.start,end:e.end,elapsed:e.elapsed,peak:e.peak,reason:e.reason}
}
function valid(r) {
    return r && ["demo","fft"].includes(r.source) && ["lost","stop","gap","grid","pause","skip"].includes(r.reason) &&
        ["id","device","mode","band"].every(k=>typeof r[k]==="string" && r[k].length<=128) &&
        Number.isSafeInteger(r.channel) && r.channel>=0 && r.channel<=8 &&
        Number.isSafeInteger(r.hz) && r.hz>0 && Number.isFinite(r.peak) &&
        [r.start,r.end,r.elapsed].every(x=>Number.isSafeInteger(x) && x>=0 && x<8640000000000000) &&
        r.end-r.start===r.elapsed
}
function search(rows,query,source) {
    const q=query.toLowerCase().trim()
    return rows.filter(r=>(!source || source===r.source) &&
        [r.hz,r.mode,r.band,r.device,r.reason,new Date(r.start).toISOString(),"VFO "+r.channel].join(" ").toLowerCase().includes(q))
}
function cell(v) {
    if(typeof v==="number") return String(v)
    const s=String(v)
    return '"'+(/^[\s]*[=+@-]/.test(s)?"'":"")+s.replace(/"/g,'""')+'"'
}
function csv(rows) {
    const lines=["startUTC,endUTC,durationMs,hz,mode,band,peakDbfs,source,device,channel,reason"]
    for(const r of rows) lines.push([new Date(r.start).toISOString(),new Date(r.end).toISOString(),
        r.elapsed,r.hz,r.mode,r.band,r.peak,r.source,r.device,r.channel,r.reason].map(cell).join(","))
    return lines.join("\r\n")+"\r\n"
}
