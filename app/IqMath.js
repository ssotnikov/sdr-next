function demo(kind){
    let seed=17
    function random(){seed=(1664525*seed+1013904223)>>>0;return seed/4294967296}
    const data=[]
    let i=0,q=0
    for(let k=0;k<4096;k++){
        const a=2*Math.PI*k/16,b=-2*Math.PI*k/8
        if(kind===1){
            if(k%8===0){i=random()<.5?-.5:.5;q=random()<.5?-.5:.5}
            data.push(i+.08*(random()-.5),q+.08*(random()-.5))
        }else if(kind===2)data.push(.5*Math.cos(a)+.25*Math.cos(b),.5*Math.sin(a)+.25*Math.sin(b))
        else data.push(.70710678*Math.cos(a),.70710678*Math.sin(a))
    }
    return data
}
function analyze(data,rate,center,fft){
    const count=data.length/2
    if(!Number.isInteger(count) || count<16 || count>4096 || !(rate>0))throw new Error("window")
    let power=0,peak=0,n=1
    while(n*2<=count)n*=2
    for(let k=0;k<count;k++){
        const v=data[2*k]*data[2*k]+data[2*k+1]*data[2*k+1]
        if(!Number.isFinite(v))throw new Error("input")
        power+=v
        peak=Math.max(peak,v)
    }
    power/=count
    const values=fft(data,n)
    const bins=[]
    let total=0,max=-1,index=0
    for(let k=0;k<n;k++){
        const v=values[(k+n/2)%n]
        total+=v
        if(v>max){index=k;max=v}
        bins.push(v)
    }
    let low=0,high=n-1,left=0,right=0
    while(low<high && left+bins[low]<=total*.005)left+=bins[low++]
    while(high>low && right+bins[high]<=total*.005)right+=bins[high--]
    return {count:count,n:n,power:power,db:power?10*Math.log10(power):null,
        rms:Math.sqrt(power),peak:Math.sqrt(peak),peakHz:total?center+(index/n-.5)*rate:null,
        width:total?(high-low+1)*rate/n:null,low:low,high:high,
        spectrum:bins.map(v=>10*Math.log10(Math.max(1e-16,v)))}
}
function density(data,fft){
    const width=128,height=64
    const grid=new Uint16Array(width*height)
    let maximum=0
    for(let start=0;start+2*width<=data.length;start+=width){
        const power=fft(data.slice(start,start+2*width),width)
        for(let i=0;i<width;i++){
            const db=10*Math.log10(Math.max(1e-16,power[(i+width/2)%width]))
            const y=Math.min(height-1,Math.max(0,Math.floor(-db*height/160)))
            maximum=Math.max(maximum,++grid[y*width+i])
        }
    }
    return {width:width,height:height,grid:grid,max:maximum}
}
function report(source,info,first,stats){
    return {version:1,source:source,rate:info.rate,center:info.center,first:first,count:stats.count,
        fftLength:stats.n,rms:stats.rms,peak:stats.peak,power:stats.power,dbfs:stats.db,
        peakHz:stats.peakHz,bandwidth99Hz:stats.width}
}
function csv(report){
    const keys=Object.keys(report).filter(k=>k!=="source")
    return keys.join(",")+"\r\n"+keys.map(k=>report[k]===null?"":report[k]).join(",")+"\r\n"
}
