function ticks(left,width,pixels,requested) {
    if (!(width>0) || !Number.isFinite(left) || !(pixels>0)) return []
    const raw=width/Math.max(1,Math.floor(pixels/106))
    const decade=Math.pow(10,Math.floor(Math.log10(raw)))
    const step=Number.isSafeInteger(requested) && requested>0
        ? requested*Math.max(1,Math.ceil(raw/requested))
        : [1,2,5,10].find(n=>n*decade>=raw)*decade
    const digits=requested ? 6 : Math.min(8,Math.max(3,6-Math.floor(Math.log10(step))))
    const out=[]
    const first=Math.ceil(left/step)
    for(let i=0;i<100 && (first+i)*step<=left+width;i++) {
        const hz=(first+i)*step
        out.push({fraction:(hz-left)/width,text:(hz/1e6).toFixed(digits)})
    }
    return out
}
function measure(frame,hz,radius,left,right) {
    if (!frame || !Number.isFinite(hz)) return null
    const start=frame.center-frame.rate/2
    const data=frame.data, step=frame.rate/data.length
    if(hz<start || hz>=start+frame.rate) return null
    const index=Math.min(data.length-1,Math.round((hz-start)/step))
    let best=-1
    for(let i=Math.max(0,index-radius); i<=Math.min(data.length-1,index+radius);i++) {
        const f=start+i*step
        if(f<left || f>right || !Number.isFinite(data[i])) continue
        if(best<0 || data[i]>data[best] || (data[i]===data[best] && Math.abs(i-index)<Math.abs(best-index))) best=i
    }
    return best<0 ? null : {hz:start+best*step,db:data[best]}
}
function history() {
    return {rows:[],sums:[],counts:[],mean:[],peak:[],age:[],last:0}
}
function advance(state,data,us,window,hold,decay) {
    const dt=state.last>0 ? Math.max(0,(us-state.last)/1e6) : 0
    state.last=us
    const old=window && state.rows.length>=window ? state.rows.shift() : null
    const next=[]
    for(let i=0;i<data.length;i++) {
        const db=data[i],valid=Number.isFinite(db)
        if(window) {
            const power=valid ? Math.pow(10,db/10) : 0
            next.push(power)
            const removed=old ? old[i] : 0
            const count=(state.counts[i]||0)+(power>0?1:0)-(removed>0?1:0)
            state.counts[i]=count
            let sum=(state.sums[i]||0)-removed+power
            // Recompute after cancellation when a very strong signal leaves the window.
            if(count && sum<=removed*1e-10)
                sum=state.rows.reduce((s,row)=>s+row[i],power)
            state.sums[i]=count ? sum : 0
            state.mean[i]=count ? 10*Math.log10(sum/count) : NaN
        }
        if(hold>=0) {
            const age=state.age[i]||0
            let peak=state.peak[i]
            if(hold>0 && age+dt>hold)
                peak=decay ? peak-decay*Math.min(dt,age+dt-hold) : NaN
            if(valid && (!Number.isFinite(peak) || db>=peak)) {
                state.peak[i]=db
                state.age[i]=0
            } else {
                state.peak[i]=peak
                state.age[i]=age+dt
            }
        }
    }
    if(window) state.rows.push(next)
}
