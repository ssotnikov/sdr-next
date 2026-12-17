var keys={rx:"Space",open:"Ctrl+O",stop:"Esc",menu:"F10",panel:"Ctrl+K"}
var groups=["workspace","device","receive"]
function defaults(tuning) {
    return {version:1,keys:Object.assign({},keys),tuning:Object.assign({},tuning),workspace:[],device:[],receive:[]}
}
function normalize(input) {
    const parts=String(input).trim().toUpperCase().split("+").map(v=>v.trim())
    const key=parts.pop(), modifiers=["Ctrl","Alt","Shift"]
    const mods=modifiers.filter(m=>parts.includes(m.toUpperCase()))
    if(mods.length!==parts.length) return ""
    const special={SPACE:"Space",ESC:"Esc",ESCAPE:"Esc"}
    const value=Object.prototype.hasOwnProperty.call(special,key) ? special[key] :
        /^F([1-9]|1[0-9]|2[0-4])$/.test(key) || (mods.some(m=>m!=="Shift") && /^[A-Z0-9]$/.test(key)) ? key : ""
    return value ? mods.concat([value]).join("+") : ""
}
function shortcuts(map) {
    const used=["Alt+M","Alt+F4","Ctrl+C","Ctrl+V","Ctrl+X","Ctrl+A","Ctrl+Z","Ctrl+Y"]
    const result={}
    for(const k of Object.keys(keys)) {
        const v=normalize(map[k])
        if(!v) return {error:"key",action:k}
        if(used.includes(v)) return {error:"conflict",action:k,value:v}
        used.push(v)
        result[k]=v
    }
    return {value:result}
}
function validRecord(group,r) {
    if(!r || typeof r.name!=="string" || !r.name.trim() || r.name.length>48 || /[\x00-\x1f]/.test(r.name)) return false
    if(group==="device") return typeof r.sourceId==="string" && !!r.sourceId && r.sourceId.length<=512 &&
        Number.isFinite(r.rate) && r.rate>=48000 && r.rate<=20000000 && Number.isFinite(r.gain) &&
        Number.isFinite(r.ppm) && [0,1,2].includes(r.directSampling)
    if(group==="receive") return Number.isSafeInteger(r.center) && r.center>=0 &&
        Number.isSafeInteger(r.offset) && Math.abs(r.offset)<10000000 &&
        (r.tuning?.mode!=="OFFSET" || r.tuning.delta===r.offset) && typeof r.mode==="string" && !!r.mode &&
        Number.isFinite(r.squelch) && r.squelch>=-120 && r.squelch<=0
    return group==="workspace" && [0,1,2].includes(r.tab) && typeof r.right==="boolean" &&
        typeof r.analysis==="boolean" && Number.isFinite(r.width) && r.width>=255 && r.width<=430 &&
        Number.isFinite(r.span) && r.span>=.0005 && r.span<=1 &&
        Number.isFinite(r.position) && r.position>=0 && r.position<=1 &&
        r.display && r.display.version===1
}
function valid(doc,validTuning) {
    return doc && doc.version===1 && validTuning(doc.tuning) && doc.keys && !shortcuts(doc.keys).error &&
        groups.every(g=>Array.isArray(doc[g]) && doc[g].length<=12 &&
            doc[g].every((r,i)=>validRecord(g,r) && doc[g].findIndex(x=>x.name.toLowerCase()===r.name.toLowerCase())===i &&
              (g!=="receive" || validTuning(r.tuning))))
}
function edit(doc,group,name,row,replace) {
    if(!groups.includes(group)) return {error:"input"}
    const label=name.trim()
    const rows=doc[group].slice()
    const index=rows.findIndex(x=>x.name.toLowerCase()===label.toLowerCase())
    if(!row) {
        if(index<0) return {error:"missing"}
        rows.splice(index,1)
    } else {
        const entry=Object.assign({},row,{name:label})
        if(!validRecord(group,entry)) return {error:"input"}
        if(index>=0 && !replace) return {error:"duplicate"}
        if(index<0 && rows.length>=12) return {error:"limit"}
        rows[index<0?rows.length:index]=entry
    }
    const value=Object.assign({},doc)
    value[group]=rows
    return {value:value}
}
