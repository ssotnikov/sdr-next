var colors=["#ffbd54","#5ce2ff","#f494ed","#94d887","#b4a1ff","#ff897e","#80e8bf","#ffe49c"]
var modes=["AM","NFM","WFM"]
var widths=[12000,20000,170000]
function empty() {return {active:0,channels:[]}}
function valid(bank) {
    if(!bank || !Array.isArray(bank.channels) || bank.channels.length>colors.length) return false
    const used=new Set()
    for(const c of bank.channels) {
        if(!c || !Number.isInteger(c.id) || c.id<1 || c.id>colors.length || used.has(c.id) ||
            !Number.isSafeInteger(c.hz) || c.hz<=0 || c.hz>1000000000000 || !modes.includes(c.mode) ||
            !Number.isInteger(c.width) || c.width<100 || c.width>20000000 ||
            !Number.isInteger(c.volume) || c.volume<0 || c.volume>100 || typeof c.mute!=="boolean" ||
            typeof c.color!=="string" || !/^#[0-9a-f]{6}$/i.test(c.color)) return false
        used.add(c.id)
    }
    return used.size ? used.has(bank.active) : bank.active===0
}
function edit(bank,id,values) {
    const channels=bank.channels.slice()
    let active=bank.active
    if(!id) {
        if(channels.length>=colors.length) throw new Error("limit")
        active=1
        while(channels.some(c=>c.id===active)) ++active
        channels.push(Object.assign({color:colors[active-1],volume:70,mute:false},values,{id:active}))
    } else {
        const i=channels.findIndex(c=>c.id===id)
        if(i<0) throw new Error("missing")
        if(values) channels[i]=Object.assign({},channels[i],values,{id:id})
        else {
            channels.splice(i,1)
            if(active===id) active=channels.length ? channels[Math.min(i,channels.length-1)].id : 0
        }
    }
    const result={channels:channels,active:active}
    if(!valid(result)) throw new Error("input")
    return result
}
function commands(bank,rate,guard) {
    if(!valid(bank)) throw new Error("input")
    return bank.channels.map(c=>{
        const half=guard(c.mode,rate)
        if(half<0) throw new Error("rate")
        return {id:c.id,hz:c.hz,mode:c.mode,width:c.width,half:Math.max(c.width/2,half),
                gain:c.mute ? 0 : c.volume/100}
    })
}
function bounds(routes,rate) {
    let low=-Infinity,high=Infinity
    for(const c of routes) {
        low=Math.max(low,c.hz+c.half-rate/2)
        high=Math.min(high,c.hz-c.half+rate/2)
    }
    return {low:Math.ceil(low),high:Math.floor(high)}
}
function route(bank,center,rate,guard) {
    const routes=commands(bank,rate,guard)
    const range=bounds(routes,rate)
    const low=range.low,high=range.high
    for(const c of routes) c.offset=c.hz-center
    if(!Number.isFinite(center) || !(rate>0) || low>high || center<low || center>high)
        throw new Error("band")
    return routes
}
