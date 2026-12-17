var fields=["utc","station","hz","mode","band","country","home","grid","level","snr","device","antenna",
            "tags","notes","audio","iq","waterfall","prefix","dxcc","cq","itu","region"]
var links=["audio","iq","waterfall"]
function locator(s){
    const code=s.trim().toUpperCase()
    if(!/^[A-R]{2}[0-9]{2}([A-X]{2}([0-9]{2})?)?$/.test(code))throw new Error("locator")
    let lon=-180,lat=-90,step=180
    for(let i=0;i<code.length;i+=2){
        step/=[18,10,24,10][i/2]
        const base=i%4===0?65:48
        lon+=2*step*(code.charCodeAt(i)-base)
        lat+=step*(code.charCodeAt(i+1)-base)
    }
    return {lat:lat+step/2,lon:lon+step}
}
function route(home,grid){
    if(!home || !grid)return null
    const a=locator(home),b=locator(grid),rad=Math.PI/180
    const p=a.lat*rad,q=b.lat*rad,d=(b.lon-a.lon)*rad
    const x=Math.cos(p)*Math.sin(q)-Math.sin(p)*Math.cos(q)*Math.cos(d)
    const y=Math.sin(d)*Math.cos(q)
    const angle=Math.atan2(Math.hypot(x,y),Math.sin(p)*Math.sin(q)+Math.cos(p)*Math.cos(q)*Math.cos(d))
    return {km:6371.0088*angle,azimuth:Math.hypot(x,y)<1e-12?null:(Math.atan2(y,x)/rad+360)%360}
}
function draft(now){
    const r={}
    for(const k of fields)r[k]=""
    r.utc=new Date(now).toISOString().slice(0,19).replace("T"," ")
    return r
}
function fromEvent(e,home){
    if(!e || e.source!=="fft")throw new Error("event")
    return Object.assign(draft(e.start),{home:home,hz:String(e.hz),mode:e.mode,band:e.band,
        level:String(e.peak),device:e.device})
}
function normalize(input){
    if(!input || Object.keys(input).length!==fields.length)throw new Error("input")
    const row={}
    for(const key of fields){
        const value=input[key]
        if(typeof value!=="string" || value.length>(links.includes(key)?2048:key==="notes"?512:128) ||
           /[\x00-\x1f]/.test(value))throw new Error("input")
        row[key]=value.trim()
        if(links.includes(key) && row[key] && !/^file:\/\/\/[^/]/i.test(row[key]))throw new Error("link")
    }
    const iso=row.utc.replace(" ","T")+"Z"
    if(!/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$/.test(row.utc) ||
       !Number.isFinite(Date.parse(iso)) || new Date(iso).toISOString().slice(0,19)!==iso.slice(0,19))throw new Error("utc")
    if(!/^\d+$/.test(row.hz) || Number(row.hz)<=0 || Number(row.hz)>1e12)throw new Error("hz")
    row.hz=String(Number(row.hz))
    for(const k of ["level","snr"]){
        if(!row[k])continue
        row[k]=row[k].replace(",",".")
        if(!/^[+-]?(\d+(\.\d*)?|\.\d+)$/.test(row[k]) || Math.abs(Number(row[k]))>500)throw new Error("level")
    }
    for(const k of ["home","grid"]){
        row[k]=row[k].toUpperCase()
        if(row[k])locator(row[k])
    }
    for(const k of ["cq","itu","dxcc"]){
        if(row[k] && (!/^[1-9]\d*$/.test(row[k]) || Number(row[k])>({cq:40,itu:90,dxcc:999})[k]))throw new Error("zone")
    }
    row.mode=row.mode.toUpperCase()
    return row
}
function document(rows){
    if(!Array.isArray(rows) || rows.length>1000)throw new Error("limit")
    return {version:1,kind:"swl",rows:rows.map(normalize)}
}
function read(text){
    const doc=JSON.parse(text)
    if(!doc || doc.version!==1 || doc.kind!=="swl")throw new Error("input")
    return document(doc.rows)
}
function change(doc,index,row){
    const rows=doc.rows.slice()
    if(index===-1 && row)rows.unshift(normalize(row))
    else if(!Number.isInteger(index)||!rows[index])throw new Error("input")
    else if(row)rows[index]=normalize(row)
    else rows.splice(index,1)
    if(rows.length>1000)throw new Error("limit")
    return {version:1,kind:"swl",rows:rows}
}
function filter(rows,query,mode){
    const q=query.toLowerCase().trim()
    const result=[]
    rows.forEach((r,i)=>{
        if((!mode || r.mode===mode) && (!q || fields.some(k=>r[k].toLowerCase().includes(q))))result.push(i)
    })
    return result.sort((i,j)=>rows[j].utc.localeCompare(rows[i].utc))
}
function summary(rows){
    function distinct(k){return new Set(rows.filter(r=>r[k]).map(r=>r[k].toLowerCase())).size}
    return {count:rows.length,stations:distinct("station"),countries:distinct("country"),bands:distinct("band")}
}
function csv(rows,cell){
    return [fields.join(",")].concat(rows.map(r=>fields.map(k=>cell(["hz","level","snr"].includes(k)&&r[k]?Number(r[k]):r[k])).join(","))).join("\r\n")+"\r\n"
}
