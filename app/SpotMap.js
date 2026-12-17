function fromLog(rows){
    return rows.map(r=>({name:r.station||r.grid||"—",grid:r.grid,mode:r.mode,band:r.band,
        hz:Number(r.hz),time:Date.parse(r.utc.replace(" ","T")+"Z"),snr:r.snr,antenna:r.antenna}))
}
// Adapter boundary for a future cluster feed. Coordinates and mode may be unknown.
function normalize(s){
    if(!s || !Number.isSafeInteger(s.hz) || s.hz<=0 || s.hz>1e12 ||
       !Number.isSafeInteger(s.time) || s.time<0 || s.time>=8640000000000000 ||
       !["name","grid","mode","band"].every(k=>typeof s[k]==="string" && s[k].length<=128))
        throw new Error("spot")
    return s
}
function demo(now){
    return [["JN58",14192000],["FN30",14235000],["PM95",7134000],["KG43",7074000],
            ["QF56",14142000],["GG66",7180000]].map((row,i)=>normalize({
        grid:row[0],hz:row[1],mode:row[1]>10000000?"USB":"LSB",band:row[1]>10000000?"20 m":"40 m",
        name:"DEMO "+(i+1),time:now-i*3*60000,snr:String(8+i*2),antenna:""
    }))
}
function filter(rows,band,mode,ttl,now){
    return rows.filter(s=>(!band||s.band===band)&&(!mode||s.mode===mode)&&
        (!ttl || (s.time<=now && now-s.time<ttl*60000))).sort((a,b)=>a.hz-b.hz||b.time-a.time)
}
function project(point,width,height,z,x,y){
    return {x:width*(.5+(point.lon-x)*z/360),y:height*(.5-(point.lat-y)*z/180)}
}
function bounds(rows){
    if(!rows.length)return {low:0,span:1}
    const low=rows[0].hz,high=rows[rows.length-1].hz
    const pad=Math.max(500,(high-low)*.07)
    return {low:low-pad,span:high-low+2*pad}
}
function route(a,b){
    const rad=Math.PI/180
    function xyz(p){
        const lat=p.lat*rad,lon=p.lon*rad
        return [Math.cos(lat)*Math.cos(lon),Math.cos(lat)*Math.sin(lon),Math.sin(lat)]
    }
    const p=xyz(a),q=xyz(b),out=[]
    const angle=Math.acos(Math.max(-1,Math.min(1,p.reduce((s,v,i)=>s+v*q[i],0))))
    if(angle<1e-8)return [a,b]
    if(Math.PI-angle<1e-8)return []
    for(let i=0;i<=64;i++){
        const f=Math.sin((1-i/64)*angle),g=Math.sin(i*angle/64)
        const v=p.map((n,k)=>n*f+q[k]*g)
        out.push({lon:Math.atan2(v[1],v[0])/rad,lat:Math.atan2(v[2],Math.hypot(v[0],v[1]))/rad})
    }
    return out
}
