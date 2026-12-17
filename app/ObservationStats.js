var hour=3600000
var limit=8192
function empty(){return {bins:new Map(),previous:new Map(),last:null,utc:0,trimmed:false}}
function reset(s){s.previous.clear();s.last=null}
function key(p,threshold){return JSON.stringify([p.source,p.device,p.channel,p.hz,threshold])}
function bucket(s,p,threshold,utc){
    const start=Math.floor(utc/hour)*hour
    const id=key(p,threshold)+":"+start
    let row=s.bins.get(id)
    if(!row){
        row={source:p.source,device:p.device,channel:p.channel,hz:p.hz,threshold:threshold,start:start,
            observed:0,busy:0,power:0,peak:null,hits:0}
        if(s.bins.size>=limit){
            s.bins.delete(s.bins.keys().next().value)
            s.trimmed=true
        }
        s.bins.set(id,row)
    }
    return row
}
function observe(s,points,ms,now,threshold,events){
    if(!Number.isFinite(ms) || !Number.isFinite(now) || ms===s.last)return false
    const dt=s.last===null?0:ms-s.last
    const continuous=dt>0 && dt<=2000 && Math.abs(now-(s.utc+dt))<=2000
    const utc=continuous?s.utc+dt:now
    const next=new Map()
    let changed=false
    for(const p of points){
        if(!Number.isFinite(p.db) || p.db>100 || p.db< -500)continue
        const id=key(p,threshold)
        if(next.has(id))continue
        next.set(id,p)
        const old=s.previous.get(id)
        if(continuous && old){
            let t=s.utc
            while(t<utc){
                const row=bucket(s,old,threshold,t)
                const stop=Math.min(utc,row.start+hour)
                const length=stop-t
                row.observed+=length
                if(old.db>=threshold)row.busy+=length
                row.power+=length*Math.pow(10,old.db/10)
                row.peak=row.peak===null?old.db:Math.max(row.peak,old.db)
                t=stop
                changed=true
            }
        }
        if(events.some(e=>e.reason==="start" && e.source===p.source && e.device===p.device &&
            e.channel===p.channel && e.hz===p.hz)){
            const row=bucket(s,p,threshold,utc)
            ++row.hits
            row.peak=row.peak===null?p.db:Math.max(row.peak,p.db)
            changed=true
        }
    }
    s.last=ms
    s.utc=utc
    s.previous=next
    return changed
}
function restore(rows,trimmed){
    if(!Array.isArray(rows) || rows.length>limit || typeof trimmed!=="boolean")throw new Error("read")
    const s=empty()
    for(const r of rows){
        if(!r || !["demo","fft"].includes(r.source) || typeof r.device!=="string" || r.device.length>128 ||
           !Number.isInteger(r.channel) || r.channel<0 || r.channel>8 ||
           !Number.isSafeInteger(r.hz) || r.hz<=0 || r.hz>1e12 || !Number.isFinite(r.threshold) ||
           !Number.isSafeInteger(r.start) || r.start<0 || r.start%hour || r.start>=8640000000000000 ||
           ![r.observed,r.busy,r.power,r.hits].every(n=>Number.isFinite(n) && n>=0) ||
           r.busy>r.observed || !Number.isSafeInteger(r.hits) || !Number.isFinite(r.peak) ||
           (r.observed>0 && r.power<=0))throw new Error("read")
        s.bins.set(key(r,r.threshold)+":"+r.start,r)
    }
    if(s.bins.size!==rows.length)throw new Error("read")
    s.trimmed=trimmed
    return s
}
function context(r){return JSON.stringify([r.source,r.device,r.channel,r.threshold])}
function day(r){return new Date(r.start).toISOString().slice(0,10)}
function metric(r){
    return {hits:r.hits,peak:r.peak,seconds:r.observed/1000,
        average:r.observed?10*Math.log10(r.power/r.observed):null,
        percent:r.observed?100*r.busy/r.observed:null}
}
function matrix(rows,group,date){
    const first=new Map(),table=new Map()
    for(const r of rows){
        if(context(r)!==group)continue
        if(r.hits && (!first.has(r.hz) || first.get(r.hz)>r.start))first.set(r.hz,r.start)
        if(day(r)!==date)continue
        if(!table.has(r.hz))table.set(r.hz,{hz:r.hz,cells:Array(24).fill(null)})
        table.get(r.hz).cells[new Date(r.start).getUTCHours()]=metric(r)
    }
    const result=Array.from(table.values()).sort((a,b)=>a.hz-b.hz)
    for(const line of result)line.fresh=first.has(line.hz) && day({start:first.get(line.hz)})===date
    return result
}
function exportRows(rows){
    return rows.map(r=>Object.assign({utc:new Date(r.start).toISOString(),source:r.source,
        device:r.device,channel:r.channel,hz:r.hz,threshold:r.threshold},metric(r)))
}
function csv(rows,cell){
    const names=["utc","source","device","channel","hz","threshold","seconds","hits","percent","average","peak"]
    return [names.join(",")].concat(exportRows(rows).map(r=>names.map(k=>r[k]===null?"":cell(r[k])).join(","))).join("\r\n")+"\r\n"
}
