// Offline reference model only. Linear response and nonlinear simulation are separate.
var types=["NB","Filter","DEM","NR","Notch","Auto notch","EQ","Compressor","Limiter"]
var ranges=[[2,10,5],[300,20000,6000],[0,2,0],[0,100,35],[100,11900,1800],[2,50,12],[-12,12,3],[-60,0,-18],[-40,0,-3]]
var modes=["AM","NFM","WFM"]
function block(type){
    const i=types.indexOf(type)
    if(i<0)throw new Error("input")
    return {type:type,enabled:true,value:ranges[i][2]}
}
function defaults(mode){
    const a=["NB","Filter","DEM","NR","Notch","EQ"].map(block)
    a[2].value=Math.max(0,modes.indexOf(mode))
    return {a:a,b:[block("Filter"),Object.assign({},a[2]),block("Limiter")]}
}
function check(chain){
    if(!Array.isArray(chain) || !chain.length || chain.length>12)throw new Error("limit")
    let audio=false
    for(const entry of chain){
        const i=types.indexOf(entry?.type)
        if(i<0 || typeof entry.enabled!=="boolean" || !Number.isInteger(entry.value) ||
           entry.value<ranges[i][0] || entry.value>ranges[i][1] || Object.keys(entry).length!==3)
            throw new Error("input")
        if(i===2){
            if(audio || !entry.enabled)throw new Error("demod")
            audio=true
        }else if(audio!==(i>2))throw new Error("order")
    }
    if(!audio)throw new Error("demod")
    return chain
}
function pair(value){
    if(!value || Object.keys(value).length!==2)throw new Error("input")
    return {a:check(value.a),b:check(value.b)}
}
function edit(chain,index,op,value){
    const next=chain.slice()
    if(op==="add"){
        const b=block(value)
        next.splice(types.indexOf(value)<2?next.findIndex(v=>v.type==="DEM"):next.length,0,b)
    }else{
        if(!next[index])throw new Error("input")
        if(op==="remove")next.splice(index,1)
        else if(op==="move"){
            if(Math.abs(value)!==1 || !next[index+value])throw new Error("order")
            next.splice(index+value,0,next.splice(index,1)[0])
        }else if(op==="bypass")next[index]=Object.assign({},next[index],{enabled:!next[index].enabled})
        else if(op==="set")next[index]=Object.assign({},next[index],{value:value})
        else throw new Error("input")
    }
    return check(next)
}
function profiles(obj){
    if(!obj || obj.version!==1 || !obj.slots || Array.isArray(obj.slots) || typeof obj.slots!=="object")throw new Error("input")
    const slots={}
    for(const key of Object.keys(obj.slots)){
        if(!/^[0-8]$/.test(key))throw new Error("input")
        slots[key]=pair(obj.slots[key])
    }
    return {version:1,slots:slots}
}
function save(doc,id,value){
    const slots=Object.assign({},doc.slots)
    slots[id]=pair(value)
    return profiles({version:1,slots:slots})
}
function coeff(b){
    const w=2*Math.PI*(b.type==="EQ"?1200:b.value)/48000
    const c=Math.cos(w),alpha=Math.sin(w)/(b.type==="Notch"?24:Math.SQRT2)
    if(b.type==="Filter")return [(1-c)/2,1-c,(1-c)/2,1+alpha,-2*c,1-alpha]
    if(b.type==="Notch")return [1,-2*c,1,1+alpha,-2*c,1-alpha]
    const gain=Math.pow(10,b.value/40)
    return [1+alpha*gain,-2*c,1-alpha*gain,1+alpha/gain,-2*c,1-alpha/gain]
}
function biquad(input,b){
    const v=coeff(b),out=[]
    for(let i=0;i<input.length;i++)
        out.push((v[0]*input[i]+v[1]*(input[i-1]||0)+v[2]*(input[i-2]||0)-
                  v[4]*(out[i-1]||0)-v[5]*(out[i-2]||0))/v[3])
    return out
}
function response(chain){
    const stages=check(chain).filter(b=>b.enabled && ["Filter","EQ","Notch"].includes(b.type)).map(coeff)
    const curve=[]
    for(let i=0;i<=240;i++){
        const w=i*Math.PI/480
        let db=0
        for(const v of stages){
            const mag=k=>Math.hypot(v[k]+v[k+1]*Math.cos(w)+v[k+2]*Math.cos(2*w),
                                     v[k+1]*Math.sin(w)+v[k+2]*Math.sin(2*w))
            db+=20*Math.log10(Math.max(1e-8,mag(0)/mag(3)))
        }
        curve.push(db)
    }
    return curve
}
function stimulus(){
    const i=[],q=[]
    for(let k=0;k<2048;k++){
        const t=k*2*Math.PI/48000,m=.25*Math.sin(t*750)+.15*Math.sin(t*1800)+.03*Math.sin(k*k)
        i.push((.6+m)*Math.cos(m)+(k%511===200?6:0))
        q.push((.6+m)*Math.sin(m))
    }
    return {i:i,q:q}
}
function strongest(x){
    let best=0,hz=0
    for(let k=2;k<120;k++){
        const a=2*Math.cos(k*Math.PI/240)
        let last=0,prev=0
        for(const v of x){const next=v+a*last-prev;prev=last;last=next}
        const power=last*last+prev*prev-a*last*prev
        if(power>best){best=power;hz=100*k}
    }
    return hz
}
function simulate(chain,input){
    let i=input.i,q=input.q,x=[],notch=null
    for(const b of check(chain)){
        if(!b.enabled)continue
        const v=b.value
        switch(b.type){
        case "NB":{
            const mask=i.map((s,k)=>Math.hypot(s,q[k])>v)
            i=i.map((s,k)=>mask[k]?0:s)
            q=q.map((s,k)=>mask[k]?0:s)
            break
        }
        case "Filter":i=biquad(i,b);q=biquad(q,b);break
        case "DEM":
            if(v===0){
                x=i.map((s,k)=>Math.hypot(s,q[k]))
                const mean=x.reduce((s,n)=>s+n,0)/x.length
                x=x.map(s=>s-mean)
            }else x=i.map((s,k)=>k?Math.atan2(q[k]*i[k-1]-s*q[k-1],s*i[k-1]+q[k]*q[k-1])*(v===1?4:1):0)
            break
        case "NR":{
            let y=0
            x=x.map(s=>{y+=(s-y)*(1-.009*v);return y})
            break
        }
        case "Auto notch":{
            const hz=strongest(x)
            if(hz){
                notch=hz
                const filtered=biquad(x,{type:"Notch",value:hz})
                x=x.map((s,k)=>s+(filtered[k]-s)*v/50)
            }
            break
        }
        case "Notch":case "EQ":x=biquad(x,b);break
        case "Compressor":case "Limiter":{
            const threshold=Math.pow(10,v/20),ratio=b.type==="Limiter"?0:.25
            x=x.map(s=>Math.sign(s)*(Math.min(Math.abs(s),threshold)+Math.max(0,Math.abs(s)-threshold)*ratio))
            break
        }
        }
    }
    return {rms:Math.sqrt(x.reduce((s,n)=>s+n*n,0)/x.length),peak:x.reduce((p,n)=>Math.max(p,Math.abs(n)),0),notch:notch}
}
