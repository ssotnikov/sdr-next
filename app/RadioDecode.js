// Input is signed PCM16 mono at 48 kHz. Times are seconds from the WAV origin.
function pcm(buffer) {
    if (!buffer.byteLength || buffer.byteLength % 2 || buffer.byteLength > 5760000) throw Error("audio")
    const view = new DataView(buffer)
    const samples = new Int16Array(buffer.byteLength/2)
    for (let i=0;i<samples.length;i++) samples[i]=view.getInt16(i*2,true)
    return samples
}
function morse(samples, tone, wpm, offset) {
    if (!(tone>=300 && tone<=1500 && wpm>=5 && wpm<=50)) throw Error("settings")
    const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.,?/=+-"
    const codes = ".- -... -.-. -.. . ..-. --. .... .. .--- -.- .-.. -- -. --- .--. --.- .-. ... - ..- ...- .-- -..- -.-- --.. ----- .---- ..--- ...-- ....- ..... -.... --... ---.. ----. .-.-.- --..-- ..--.. -..-. -...- .-.-. -....-".split(" ")
    const step=240, unit=240/wpm
    const k=2*Math.cos(2*Math.PI*tone/48000)
    const energy=[]
    let peak=0
    for(let i=0;i+step<=samples.length;i+=step) {
        let a=0,b=0,total=0
        for(let j=i;j<i+step;j++) {
            const v=samples[j], next=v+k*a-b
            b=a; a=next; total+=v*v
        }
        const power=(a*a+b*b-k*a*b)/step
        const score=power>total*.23 ? power : 0
        energy.push(score)
        peak=Math.max(peak,score)
    }
    const marks=[]
    for(let i=0;i<energy.length;) {
        if(energy[i]<=Math.max(peak*.09,step*100)) { i++;continue }
        const start=i
        while(i<energy.length && energy[i]>peak*.05)i++
        // Reject carriers longer than a dash with timing tolerance.
        if(i-start>=unit*.45 && i-start<=unit*4.25)marks.push({start:start,end:i})
    }
    const rows=[]
    let text="",code="",first=0
    for(let i=0;i<marks.length;i++) {
        const m=marks[i]
        if(!code)first=m.start
        code+=m.end-m.start>=2*unit?"-":"."
        const gap=i+1<marks.length?marks[i+1].start-m.end:Infinity
        if(gap>=2*unit) {
            const symbol=alphabet[codes.indexOf(code)]||"�"
            rows.push({time:offset+first*.005,end:offset+m.end*.005,code:code,symbol:symbol})
            text+=symbol+(gap>=5*unit && i+1<marks.length?" ":"")
            code=""
        }
    }
    return {text:text,rows:rows}
}
// Track positive zero crossings with sub-sample interpolation. A sync ends
// just before the 3 ms porch, even when it follows the VIS stop tone.
function crossings(samples) {
    const edges=[]
    for(let i=1;i<samples.length;i++) {
        const a=samples[i-1],b=samples[i]
        if(a<=0 && b>0) {
            if(edges.length>=360000)throw Error("frame")
            edges.push(i-b/(b-a))
        }
    }
    return edges
}
function level(edges,time) {
    let lo=1, hi=edges.length-1
    while(lo<hi) {
        const mid=(lo+hi)>>1
        if(edges[mid]<time)lo=mid+1
        else hi=mid
    }
    const period=edges[lo]-edges[lo-1]
    if(!(period>0 && period<60))return 128
    return Math.max(0,Math.min(255,(48000/period-1500)*255/800))
}
function frameStart(samples,offset) {
    const edges=crossings(samples)
    const sync=[]
    let count=0
    for(let i=1;i<edges.length;i++) {
        const width=edges[i]-edges[i-1]
        if(width>=38 && width<=42) {count++;continue}
        if(count>=8) {
            const end=edges[i-1]+width/2
            const sep=level(edges,end+93*48)
            if(sep<55 || sep>200)sync.push({end:end,red:sep<55})
        }
        count=0
    }
    let run=0
    for(let i=0;i<sync.length;i++) {
        const s=sync[i]
        if(run && (Math.abs(s.end-sync[i-1].end-7200)>96 || s.red!==(run%2===0)))run=0
        if(run || s.red)run++
        if(run===240) {
            const lines=sync.slice(i-239,i+1)
            if(lines[239].end+141*48>samples.length+24)break
            return {edges:edges,lines:lines,time:offset+Math.max(0,lines[0].end-432)/48000,
                next:0,rgb:new Uint8Array(320*240*3)}
        }
    }
    throw Error("frame")
}
function clamp(v) {return Math.max(0,Math.min(255,Math.round(v)))}
function advanceFrame(job,pairs) {
    for(let n=0;n<pairs && job.next<240;n++) {
        const y=job.next
        const a=job.lines[y].end,b=job.lines[y+1].end
        for(let x=0;x<320;x++) {
            const fraction=(x+.5)/320
            const t=(97+44*fraction)*48
            const cr=level(job.edges,a+t)-128,cb=level(job.edges,b+t)-128
            for(let j=0;j<2;j++) {
                const luma=level(job.edges,(j?b:a)+(3+88*fraction)*48)
                const i=((y+j)*320+x)*3
                job.rgb[i]=clamp(luma+1.402*cr)
                job.rgb[i+1]=clamp(luma-.344136*cb-.714136*cr)
                job.rgb[i+2]=clamp(luma+1.772*cb)
            }
        }
        job.next+=2
    }
    return job.next===240
}
function imageRecord(job,name) {
    if(job.next!==240 || job.rgb.length!==230400)throw Error("frame")
    const chunks=[]
    for(let i=0;i<job.rgb.length;i+=960) {
        let line=""
        for(let j=i;j<i+960;j++)line+=("0"+job.rgb[j].toString(16)).slice(-2)
        chunks.push(line)
    }
    return {name:name,time:job.time,hex:chunks.join("")}
}
function gallery(doc) {
    if(!doc || doc.version!==1 || !Array.isArray(doc.rows) || doc.rows.length>12)throw Error("gallery")
    for(const r of doc.rows) {
        if(!r || typeof r.name!=="string" || r.name.length>255 || !Number.isFinite(r.time) || r.time<0 ||
           typeof r.hex!=="string" || r.hex.length!==460800 || /[^0-9a-f]/.test(r.hex))throw Error("gallery")
    }
    return doc.rows
}
function insert(rows,record) {
    if(rows.some(r=>r.hex===record.hex))throw Error("duplicate")
    return gallery({version:1,rows:[record].concat(rows)})
}
