var triggers=["signal","lost","clock"]
var actions=["notify","mark","record","stop","scan"]
function draft() {
    return {name:"",enabled:false,trigger:"signal",action:"notify",low:0,high:1000000000000,
        threshold:-75,duration:0,delay:0,cooldown:30,bookmarks:false,at:"12:00",days:"1234567"}
}
function validate(r) {
    const base=draft()
    if(!r || Object.keys(r).length!==Object.keys(base).length ||
       !Object.keys(base).every(k=>typeof r[k]===typeof base[k]) ||
       !r.name.trim() || r.name!==r.name.trim() || r.name.length>48 || /[\x00-\x1f]/.test(r.name) ||
       !triggers.includes(r.trigger) || !actions.includes(r.action) ||
       !Number.isSafeInteger(r.low) || !Number.isSafeInteger(r.high) || r.low<0 || r.low>r.high ||
       r.high>1e12 || !Number.isFinite(r.threshold) || r.threshold< -160 || r.threshold>0 ||
       ![r.duration,r.delay,r.cooldown].every(v=>Number.isInteger(v) && v>=0 && v<=86400) ||
       !/^([01]\d|2[0-3]):[0-5]\d$/.test(r.at) || !/^[1-7]{1,7}$/.test(r.days) ||
       new Set(r.days).size!==r.days.length) throw new Error("input")
    return r
}
function check(rows) {
    if(!Array.isArray(rows) || rows.length>32) throw new Error("limit")
    const names=new Set()
    for(const r of rows) {
        validate(r)
        const name=r.name.toLowerCase()
        if(names.has(name)) throw new Error("duplicate")
        names.add(name)
    }
    for(const a of rows) for(const b of rows) {
        if(!a.enabled || !b.enabled || a===b || a.trigger!==b.trigger) continue
        const overlap=a.trigger==="clock" ? a.at===b.at && [...a.days].some(d=>b.days.includes(d))
            : a.low<=b.high && b.low<=a.high
        if(overlap && ((a.action==="record" && b.action==="stop") ||
            (a.action===b.action && a.delay===b.delay && a.duration===b.duration &&
             a.low===b.low && a.high===b.high && a.threshold===b.threshold && a.bookmarks===b.bookmarks)))
            throw new Error("conflict")
    }
    return rows
}
function imported(json) {
    const doc=JSON.parse(json)
    if(!doc || doc.version!==1 || !Array.isArray(doc.rules)) throw new Error("version")
    return check(doc.rules.map(r=>Object.assign({},validate(r),{enabled:false})))
}
function engine(){return {done:new Map(),last:new Map(),pending:new Map()}}
// Editing an unrelated rule must not replay a live signal or the current UTC minute.
function retain(state,before,after) {
    const unchanged=new Set(after.filter(r=>before.some(old=>JSON.stringify(old)===JSON.stringify(r))).map(r=>r.name))
    const next=engine()
    for(const field of ["last","done","pending"])
        for(const [key,value] of state[field])
            if(unchanged.has(JSON.parse(key)[0])) next[field].set(key,value)
    return next
}
function result(r,e,now,sim) {
    return {time:now,name:r.name,action:r.action,hz:e.hz,source:e.source,
        eventId:e.id,simulated:sim || e.source==="demo" || !["notify","mark"].includes(r.action)}
}
function matches(r,e,favorite) {
    if(r.trigger==="clock") return e.reason==="clock"
    if(r.trigger==="lost" ? e.reason!=="lost" : !["start","active"].includes(e.reason)) return false
    return e.hz>=r.low && e.hz<=r.high && e.peak>=r.threshold && e.elapsed>=r.duration*1000 &&
        (!r.bookmarks || favorite)
}
function drain(state,now) {
    const out=[]
    for(const [key,item] of state.pending) {
        if(now<item.due) continue
        state.pending.delete(key)
        const previous=state.last.get(key)
        if(previous!==undefined && now-previous<item.rule.cooldown*1000) continue
        state.last.set(key,now)
        out.push(result(item.rule,item.event,now,false))
    }
    return out
}
function evaluate(state,rules,e,now,favorite) {
    for(const r of rules) {
        if(!r.enabled) continue
        const key=JSON.stringify([r.name,e.source,e.channel])
        if(r.trigger==="signal" && !["start","active"].includes(e.reason)) {
            const item=state.pending.get(key)
            if(item && item.event.id===e.id) state.pending.delete(key)
        }
        if(state.done.get(key)===e.id || !matches(r,e,favorite)) continue
        state.done.set(key,e.id)
        if(!state.pending.has(key))
            state.pending.set(key,{rule:r,event:e,due:now+r.delay*1000})
    }
    return drain(state,now)
}
function tick(state,rules,now) {
    const date=new Date(now),at=date.toISOString().slice(11,16),day=String(date.getUTCDay() || 7)
    return evaluate(state,rules.filter(r=>r.trigger==="clock" && r.at===at && r.days.includes(day)),
        {reason:"clock",source:"utc",channel:0,hz:0,id:"utc-"+Math.floor(now/60000)},now,false)
}
function preview(rule,now) {
    validate(rule)
    return result(rule,{id:"preview",source:"demo",hz:rule.trigger==="clock"?0:rule.low || rule.high},now,true)
}
