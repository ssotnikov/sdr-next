var fields=["name","type","bands","polarization","height","azimuth","gain","loss","photo","pattern","calculation","description"]
var links=["photo","pattern","calculation"]
function blank(){
    const a={id:"",sweep:null}
    for(const k of fields)a[k]=""
    return a
}
function empty(){return {version:1,active:"",home:"",profiles:[]}}
function checkSweep(s){
    if(!s || !Number.isFinite(s.z0) || s.z0<=0 || s.z0>1e6 || !Array.isArray(s.points) ||
       !s.points.length || s.points.length>4096)throw new Error("sweep")
    let last=-1
    for(const p of s.points){
        if(!Array.isArray(p)||p.length!==3||!p.every(Number.isFinite)||p[0]<0||p[0]>1e12||
           p[0]<=last || Math.abs(p[1])>1e6 || Math.abs(p[2])>1e6)throw new Error("sweep")
        last=p[0]
    }
    return {z0:s.z0,points:s.points}
}
function profile(input){
    const a=blank()
    for(const k of fields){
        const v=input[k]
        if(typeof v!=="string" || v.length>(links.includes(k)?2048:k==="description"?512:128) ||
           /[\x00-\x1f]/.test(v))throw new Error("input")
        a[k]=v.trim()
        if(links.includes(k)&&a[k]&&!/^file:\/\/\/[^/]/i.test(a[k]))throw new Error("link")
    }
    if(!a.name || typeof input.id!=="string" || !/^[a-z0-9-]{1,64}$/.test(input.id))throw new Error("name")
    a.id=input.id
    const limits={height:[0,10000],azimuth:[0,360],gain:[-200,200],loss:[0,200]}
    for(const k of Object.keys(limits)){
        if(!a[k])continue
        const n=a[k].replace(",",".")
        if(!/^[+-]?(\d+(\.\d*)?|\.\d+)$/.test(n) || Number(n)<limits[k][0] || Number(n)>limits[k][1])throw new Error("range")
        a[k]=String(Number(n))
    }
    a.sweep=input.sweep===null?null:checkSweep(input.sweep)
    return a
}
function validate(d){
    if(!d || d.version!==1 || !Array.isArray(d.profiles) || d.profiles.length>32 ||
       typeof d.home!=="string" || (d.home && !/^[A-R]{2}\d{2}([A-X]{2}(\d{2})?)?$/.test(d.home)))throw new Error("input")
    const profiles=d.profiles.map(profile)
    if(new Set(profiles.map(p=>p.id)).size!==profiles.length ||
       new Set(profiles.map(p=>p.name.toLowerCase())).size!==profiles.length)throw new Error("duplicate")
    if(d.active!=="" && !profiles.some(p=>p.id===d.active))throw new Error("missing")
    return {version:1,profiles:profiles,active:d.active,home:d.home}
}
function edit(d,id,item){
    const profiles=d.profiles.slice()
    const i=profiles.findIndex(p=>p.id===id)
    if(id && i<0)throw new Error("missing")
    if(!id && item)profiles.push(item)
    else if(i>=0 && item)profiles[i]=Object.assign({},item,{id:id})
    else if(i>=0)profiles.splice(i,1)
    else throw new Error("missing")
    return validate(Object.assign({},d,{profiles:profiles,active:!item && d.active===id?"":d.active}))
}
function exchange(a){return JSON.stringify({kind:"sdr-next-antenna",version:1,profile:profile(a)})}
function imported(json,id){
    const d=JSON.parse(json)
    if(!d || d.version!==1 || d.kind!=="sdr-next-antenna")throw new Error("input")
    return profile(Object.assign({},d.profile,{id:id}))
}
function parse(text,ports){
    if(![1,2].includes(ports)||typeof text!=="string" || text.length>2097152)throw new Error("sweep")
    const unit={HZ:1,KHZ:1e3,MHZ:1e6,GHZ:1e9}
    let scale=1e9,format="MA",z0=50,header=false
    const values=[]
    for(const raw of text.replace(/^\uFEFF/,"").split(/\r?\n/)){
        const line=raw.split("!")[0].trim().toUpperCase()
        if(!line)continue
        if(line[0]==="#"){
            if(header||values.length)throw new Error("sweep")
            header=true
            const parts=line.slice(1).trim().split(/\s+/).filter(Boolean)
            const seen=new Set()
            for(let i=0;i<parts.length;i++){
                const k=parts[i]
                let tag=k
                if(unit[k]){scale=unit[k];tag="unit"}
                else if(["MA","RI","DB"].includes(k)){format=k;tag="format"}
                else if(k==="R")z0=Number(parts[++i])
                else if(k!=="S")throw new Error("sweep")
                if(seen.has(tag))throw new Error("sweep")
                seen.add(tag)
            }
        }else{
            if(!header)throw new Error("sweep")
            for(const word of line.split(/\s+/)){
                if(!/^[+-]?(\d+(\.\d*)?|\.\d+)(E[+-]?\d+)?$/.test(word)||!Number.isFinite(Number(word)))throw new Error("sweep")
                values.push(Number(word))
                if(values.length>4096*(1+2*ports*ports))throw new Error("limit")
            }
        }
    }
    const step=1+2*ports*ports,points=[]
    if(values.length%step)throw new Error("sweep")
    for(let i=0;i<values.length;i+=step){
        const a=values[i+1],b=values[i+2],hz=values[i]*scale
        if(format==="RI")points.push([hz,a,b])
        else{
            if(format==="MA" && a<0)throw new Error("sweep")
            const m=format==="DB"?Math.pow(10,a/20):a
            points.push([hz,m*Math.cos(b*Math.PI/180),m*Math.sin(b*Math.PI/180)])
        }
    }
    return checkSweep({z0:z0,points:points})
}
function measure(p,z0){
    const [hz,re,im]=p,m=Math.hypot(re,im),d=(1-re)*(1-re)+im*im
    return {hz:hz,re:re,im:im,swr:m<1?(1+m)/(1-m):m===1?Infinity:null,
        db:m?20*Math.log10(m):-Infinity,r:d?z0*(1-re*re-im*im)/d:null,x:d?2*z0*im/d:null}
}
function nearest(s,hz){
    if(!s || !Number.isFinite(hz) || hz<s.points[0][0] || hz>s.points[s.points.length-1][0])return null
    const p=s.points.reduce((a,b)=>Math.abs(a[0]-hz)<=Math.abs(b[0]-hz)?a:b)
    return measure(p,s.z0)
}
