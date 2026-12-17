function wav(header,size){
    const h=new DataView(header)
    function text(i,n){
        let s=""
        for(let k=0;k<n;k++)s+=String.fromCharCode(h.getUint8(i+k))
        return s
    }
    const u32=i=>h.getUint32(i,true),u16=i=>h.getUint16(i,true)
    if(h.byteLength<44 || text(0,4)!=="RIFF" || text(8,4)!=="WAVE" || u32(4)+8!==size)
        throw new Error("header")
    let fmt=null
    for(let p=12;p+8<=h.byteLength;){
        const chunk=text(p,4),len=u32(p+4)
        if(p+8+len>size)throw new Error("size")
        if(chunk==="fmt "){
            if(len<16 || p+24>h.byteLength || u16(p+10)!==2 || fmt)throw new Error("header")
            const format=u16(p+8),bits=u16(p+22)
            const datatype=format===1 && bits===16?"ci16_le":format===3 && bits===32?"cf32_le":""
            if(!datatype || u16(p+20)!==bits/4 || u32(p+16)!==u32(p+12)*bits/4)throw new Error("header")
            fmt={type:datatype,rate:u32(p+12),center:0}
        }
        if(chunk==="data" && fmt)return Object.assign(fmt,{offset:p+8,length:len})
        p+=8+len+(len%2)
    }
    throw new Error("header")
}
function inspect(file){
    const size=file.size
    if(!Number.isSafeInteger(size) || size<=0)throw new Error("size")
    let info={offset:0,length:size,gaps:[]}
    if(file.kind==="wav")Object.assign(info,wav(file.header,size))
    else{
        const doc=JSON.parse(file.json)
        if(file.kind==="sigmf"){
            const g=doc.global,c=doc.captures
            if(!g || !/^1\.\d+\.\d+$/.test(g["core:version"]) || !Array.isArray(c) || c.length>1 ||
               !Array.isArray(doc.annotations) || (g["core:num_channels"]??1)!==1 ||
               g["core:metadata_only"] || g["core:dataset"] || g["core:offset"] || g["core:trailing_bytes"] ||
               (c.length && (c[0]["core:sample_start"]!==0 || c[0]["core:header_bytes"])))
                throw new Error("unsupported")
            info.type=g["core:datatype"]
            info.rate=g["core:sample_rate"]
            info.center=c.length?(c[0]["core:frequency"]??0):0
        }else if(file.kind==="cf32"){
            if(doc.version!==1 || doc.datatype!=="cf32_le" || doc.complete!==true ||
               !Number.isSafeInteger(doc.samples) || doc.samples*8!==size || !Array.isArray(doc.discontinuities))
                throw new Error("size")
            info.type=doc.datatype
            info.rate=doc.sample_rate
            info.center=doc.center_hz
            info.gaps=doc.discontinuities
        }else throw new Error("unsupported")
    }
    if(!["cf32_le","ci16_le"].includes(info.type) || !Number.isFinite(info.rate) ||
       info.rate<=0 || info.rate>2e7 || !Number.isFinite(info.center) || Math.abs(info.center)>1e12)
        throw new Error("unsupported")
    info.stride=info.type==="cf32_le"?8:4
    info.count=info.length/info.stride
    if(!Number.isSafeInteger(info.count) || info.count<1 ||
        !info.gaps.every(v=>Number.isSafeInteger(v) && v>=0 && v<info.count))throw new Error("size")
    return info
}
function selection(info,start,count,low,high){
    if(![start,count].every(Number.isSafeInteger) || start<0 || count<=0 || start>info.count-count ||
       !Number.isFinite(low) || !Number.isFinite(high) || low>=high ||
       low<info.center-info.rate/2 || high>info.center+info.rate/2)throw new Error("bounds")
    if(info.gaps.some(k=>k>start && k<start+count))throw new Error("gap")
    return {first:start,count:count,low:low,high:high,offset:info.offset+start*info.stride,
        bytes:count*info.stride,seconds:count/info.rate}
}
function samples(buffer,type){
    const stride=type==="cf32_le"?4:2
    const h=new DataView(buffer),out=[]
    if(!h.byteLength || h.byteLength%(stride*2) || h.byteLength>8192*stride)throw new Error("size")
    for(let i=0;i<h.byteLength;i+=stride){
        const value=stride===4?h.getFloat32(i,true):h.getInt16(i,true)/32768
        if(!Number.isFinite(value))throw new Error("input")
        out.push(value)
    }
    return out
}
function metadata(info,part){
    return {global:{"core:version":"1.2.6","core:datatype":info.type,"core:sample_rate":info.rate},
        captures:[{"core:sample_start":0,"core:frequency":info.center}],
        annotations:[{"core:sample_start":0,"core:sample_count":part.count,
            "core:freq_lower_edge":part.low,"core:freq_upper_edge":part.high}]}
}
