// Sample indices refer to complete mono samples or interleaved I/Q pairs.
function budget(format,rate,seconds){
    if(!["CF32","SC16","PCM16"].includes(format) || !Number.isInteger(rate) || rate<1 || rate>20000000 ||
       !Number.isInteger(seconds) || seconds<1 || seconds>3600)throw new Error("input")
    return (format==="PCM16"?48000:rate)*seconds*(format==="CF32"?8:format==="SC16"?4:2)
}
function ring(format,capacity){
    const stride=format==="PCM16"?1:2
    if(!["CF32","SC16","PCM16"].includes(format) || !Number.isInteger(capacity) || capacity<1 ||
        capacity*stride*(format==="CF32"?4:2)>64*1024*1024)throw new Error("limit")
    const data=format==="CF32"?new Float32Array(capacity*stride):new Int16Array(capacity*stride)
    return {data:data,capacity:capacity,stride:stride,start:0,end:0}
}
function append(r,first,block){
    const count=block.length/r.stride
    if(!(block instanceof r.data.constructor) || !Number.isSafeInteger(first) || first<0 ||
       !Number.isSafeInteger(count) || count<=0 || !Number.isSafeInteger(first+count))throw new Error("input")
    if(r.end!==first)r.start=first
    r.end=first+count
    r.start=Math.max(r.start,r.end-r.capacity)
    const from=Math.max(first,r.start)
    const pos=(from%r.capacity)*r.stride
    const input=block.subarray((from-first)*r.stride)
    const n=Math.min(input.length,r.data.length-pos)
    r.data.set(input.subarray(0,n),pos)
    if(input.length>n)r.data.set(input.subarray(n),0)
}
function before(r,event,count){
    if(!Number.isSafeInteger(event)||event<0||!Number.isSafeInteger(count)||count<=0)throw new Error("input")
    const start=Math.max(event-count,r.start)
    const end=Math.min(event,r.end)
    if(start>=end)return null
    const data=new r.data.constructor((end-start)*r.stride)
    const pos=(start%r.capacity)*r.stride
    const n=Math.min(data.length,r.data.length-pos)
    data.set(r.data.subarray(pos,pos+n))
    if(n<data.length)data.set(r.data.subarray(0,data.length-n),n)
    return {start:start,end:end,data:data,complete:end===event && end-start===count}
}
function same(a,b){
    return !!a && !!b && a.center===b.center && a.rate===b.rate && a.data.length===b.data.length
}
function valid(f){
    return !!f && Number.isFinite(f.center) && f.center>=0 && f.center<=1e12 &&
        Number.isFinite(f.rate) && f.rate>0 && f.rate<=20000000 &&
        typeof f.source==="string" && f.source.length<=128 && Number.isSafeInteger(f.utc) &&
        f.utc>=0 && f.utc<8640000000000000 && Number.isSafeInteger(f.us) && f.us>=0 &&
        Array.isArray(f.data) && f.data.length===2048 && f.data.every(v=>Number.isFinite(v) && v>=-500 && v<=200)
}
function push(rows,data,us,utc,center,rate,source,seconds){
    const last=rows[rows.length-1]
    const frame={data:data,us:us,utc:utc,center:center,rate:rate,source:source}
    const gap=last && (!same(last,frame) || last.source!==source || us<last.us || us-last.us>2000000)
    if(last && !gap && us-last.us<100000)return rows
    frame.data=Array.from(data)
    if(!valid(frame))return rows
    if(gap)return [frame]
    return rows.filter(r=>us-r.us<=seconds*1e6).concat([frame]).slice(-601)
}
function nearest(rows,us){
    if(!rows.length)return -1
    let lo=0,hi=rows.length-1
    while(lo<hi){
        const mid=Math.floor((lo+hi)/2)
        if(rows[mid].us<us)lo=mid+1
        else hi=mid
    }
    return lo>0 && us-rows[lo-1].us<=rows[lo].us-us?lo-1:lo
}
function region(rows,from,to,left,right){
    if(!rows.length || ![from,to,left,right].every(Number.isFinite))return null
    const lo=Math.min(from,to),hi=Math.max(from,to)
    const a=rows.findIndex(f=>f.us>=lo)
    let b=rows.length-1
    while(b>=0 && rows[b].us>hi)--b
    if(a<0 || b<a)return null
    const f=rows[a],n=f.data.length
    const i=Math.round(Math.max(0,Math.min(1,Math.min(left,right)))*(n-1))
    const j=Math.round(Math.max(0,Math.min(1,Math.max(left,right)))*(n-1))
    let peak=-Infinity
    for(let k=a;k<=b;k++)for(let m=i;m<=j;m++)peak=Math.max(peak,rows[k].data[m])
    return {first:a,last:b,low:i,high:j,peak:peak,hz:f.center-f.rate/2+(i+j)*f.rate/(2*n),
        width:(j-i+1)*f.rate/n,seconds:(rows[b].us-f.us)/1e6,complete:lo>=rows[0].us && hi<=rows[rows.length-1].us}
}
