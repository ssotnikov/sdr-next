function transform(pcm,n,complex){
    const re=new Float64Array(n),im=new Float64Array(n)
    let sum=0
    for(let i=0,j=0;i<n;i++){
        if(!complex && (!Number.isFinite(pcm[i]) || Math.abs(pcm[i])>1))throw new Error("audio")
        const w=.5-.5*Math.cos(2*Math.PI*i/n)
        sum+=w
        re[j]=pcm[complex?2*i:i]*w
        if(complex)im[j]=pcm[2*i+1]*w
        let bit=n>>1
        while(j&bit){j^=bit;bit>>=1}
        j^=bit
    }
    for(let len=2;len<=n;len*=2){
        for(let k=0;k<len/2;k++){
            const angle=-2*Math.PI*k/len,c=Math.cos(angle),s=Math.sin(angle)
            for(let i=k;i<n;i+=len){
                const j=i+len/2
                const x=c*re[j]-s*im[j],y=s*re[j]+c*im[j]
                re[j]=re[i]-x;im[j]=im[i]-y
                re[i]+=x;im[i]+=y
            }
        }
    }
    return {re:re,im:im,sum:sum}
}
function iqPower(data,n){
    const t=transform(data,n,true)
    const power=[]
    for(let i=0;i<n;i++)power.push((t.re[i]*t.re[i]+t.im[i]*t.im[i])/(t.sum*t.sum))
    return power
}
function spectrum(pcm){
    const n=2048
    if(pcm.length!==n)throw new Error("audio")
    const t=transform(pcm,n,false)
    const re=t.re,im=t.im,sum=t.sum
    const out=[]
    for(let i=0;i<=n/2;i++){
        const gain=(i===0||i===n/2?1:2)/sum
        out.push(20*Math.log10(Math.max(1e-8,Math.hypot(re[i],im[i])*gain)))
    }
    return out
}
function imports(json,validate){
    const doc=JSON.parse(json)
    if(!doc || doc.version!==1 || !Array.isArray(doc.frames) || !doc.frames.length ||
       doc.frames.length>4 || !doc.frames.every(validate))throw new Error("input")
    return doc.frames.map(f=>({data:f.data,center:f.center,rate:f.rate,source:f.source,utc:f.utc,us:f.us}))
}
function compare(frame,ref,same){
    if(!same(frame,ref))throw new Error("grid")
    return frame.data.map((v,i)=>v-ref.data[i])
}
function trace(rows,bin){
    return rows.map(f=>({us:f.us,db:f.data[bin]}))
}
function csv(frame,ref,same){
    const delta=ref?compare(frame,ref,same):null
    const out=["hz,currentDbfs,referenceDbfs,deltaDb"]
    frame.data.forEach((v,i)=>out.push([frame.center+frame.rate*(i/frame.data.length-.5),v,
        ref?ref.data[i]:"",delta?delta[i]:""].join(",")))
    return out.join("\r\n")+"\r\n"
}
function audioCsv(data){
    return "hz,dbfs\r\n"+data.map((v,i)=>(i*48000/2048)+","+v).join("\r\n")+"\r\n"
}
