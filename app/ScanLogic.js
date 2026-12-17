function defaults() {
    return {source:"demo",kind:"channels",low:14132000,high:14252000,step:10000,
            threshold:-75,dwell:300,hold:800,priority:"",exclude:""}
}
function hz(n) {return Number.isSafeInteger(n) && n>0 && n<=1000000000000}
function parse(text) {
    if(typeof text!=="string" || text.length>1024) throw new Error("input")
    const result=new Set()
    for(const part of text.split(/[,;\s]+/)) {
        if(!part) continue
        if(!/^\d+$/.test(part) || !hz(Number(part))) throw new Error("input")
        result.add(Number(part))
    }
    return result
}
function validate(c) {
    if(!c || !["demo","fft"].includes(c.source) || !["channels","bookmarks","range"].includes(c.kind) ||
       !hz(c.low) || !hz(c.high) || !hz(c.step) || c.high<c.low ||
       !Number.isFinite(c.threshold) || c.threshold>0 || c.threshold< -160 ||
       !Number.isInteger(c.dwell) || c.dwell<50 || c.dwell>60000 ||
       !Number.isInteger(c.hold) || c.hold<0 || c.hold>600000) throw new Error("input")
    parse(c.priority)
    parse(c.exclude)
}
function queue(c,channels,entries,center,rate) {
    validate(c)
    const priority=parse(c.priority),exclude=parse(c.exclude)
    const input=new Set()
    if(c.kind==="range") {
        const count=Math.floor((c.high-c.low)/c.step)+1
        if(count>4096) throw new Error("limit")
        for(let i=0;i<count;i++) input.add(c.low+i*c.step)
    } else {
        for(const row of c.kind==="channels" ? channels : entries)
            if(c.kind==="channels" || row.kind==="bookmark") input.add(row.hz)
    }
    const fast=[],regular=[]
    let skipped=0
    for(const f of input) {
        if(!hz(f) || exclude.has(f)) continue
        if(c.source==="fft" && (!(rate>0) || !Number.isFinite(center) || f<center-rate/2 || f>=center+rate/2)) {
            ++skipped
            continue
        }
        if(priority.has(f)) fast.push(f)
        else regular.push(f)
    }
    // At least two visits per priority channel if there are normal entries.
    // Spread normal entries between visits even for unequal group sizes.
    const list=[]
    if(!fast.length || !regular.length) list.push(...fast,...regular)
    else {
        const rounds=Math.max(2,Math.ceil(regular.length/fast.length))
        const total=rounds*fast.length
        let j=0
        for(let i=0;i<total;i++) {
            list.push(fast[i%fast.length])
            if(j<regular.length && i>=Math.floor(j*total/regular.length)) list.push(regular[j++])
        }
    }
    if(!list.length) throw new Error(skipped ? "outside" : "empty")
    return {list:list,skipped:skipped,center:center,rate:rate,config:Object.assign({},c)}
}
function start(plan) {
    return {plan:plan,index:0,phase:"search",paused:false,level:null,elapsed:0,last:null,hits:0,visits:0}
}
function advance(s) {
    return Object.assign({},s,{index:(s.index+1)%s.plan.list.length,phase:"search",level:null,
                              elapsed:0,last:null,visits:s.visits+1})
}
function pause(s) {return Object.assign({},s,{paused:!s.paused,last:null})}
function sample(s,db,ms) {
    if(s.paused || !Number.isFinite(ms)) return s
    if(!Number.isFinite(db)) return Object.assign({},s,{level:null,last:null})
    const c=s.plan.config
    if(s.last!==null && ms<=s.last) return s
    const dt=s.last===null ? 0 : ms-s.last
    const next=Object.assign({},s,{level:db,last:ms})
    if(db>=c.threshold) {
        if(s.phase==="search") ++next.hits
        next.phase="signal"
        next.elapsed=0
    } else if(s.phase==="search") {
        next.elapsed+=dt
        if(next.elapsed>=c.dwell) return advance(next)
    } else {
        next.phase="hold"
        next.elapsed=s.phase==="hold" ? s.elapsed+dt : 0
        if(next.elapsed>=c.hold) return advance(next)
    }
    return next
}
function level(data,hz,center,rate) {
    if(!data.length || !(rate>0) || hz<center-rate/2 || hz>=center+rate/2) return null
    const bin=Math.min(data.length-1,Math.round(((hz-center)/rate+.5)*data.length))
    return Number.isFinite(data[bin]) ? data[bin] : null
}
function simulate(s) {
    const f=s.plan.list[s.index]
    const phase=Math.sin(f*.0001+s.visits)
    return (s.visits%3===0 && s.phase==="search" ? -48 : -110)+phase*3
}
