// Version 1 stores absolute integer Hz. Exchange documents never contain history.
function empty() { return {format:1, entries:[], bands:[], history:[]} }

function requireFields(value,names) {
    if (!value || typeof value!=="object" || Array.isArray(value) ||
            Object.keys(value).length!==names.length ||
            !names.every(k=>Object.prototype.hasOwnProperty.call(value,k)))
        throw new Error("Invalid fields: "+names.join(", "))
}

function validHz(hz) { return Number.isSafeInteger(hz) && hz>0 && hz<=1000000000000 }
function validText(s,n) {
    return typeof s==="string" && s.length<=n && !/[\x00-\x1f\x7f]/.test(s)
}
function validate(doc) {
    requireFields(doc,["format","entries","bands","history"])
    if (doc.format!==1 || !Array.isArray(doc.entries) || doc.entries.length>2048 ||
            !Array.isArray(doc.bands) || doc.bands.length>256 ||
            !Array.isArray(doc.history) || doc.history.length>100) throw new Error("Invalid format or quota")
    const ids=new Set()
    for (const row of doc.entries.concat(doc.bands)) {
        if (!row || typeof row.id!=="string" || !/^[a-z0-9-]{1,64}$/.test(row.id) ||
            ids.has(row.id) || !validText(row.name,80) || !row.name.trim()) throw new Error("Invalid name or duplicate ID")
        ids.add(row.id)
    }
    for (const e of doc.entries) {
        requireFields(e,["id","name","hz","kind","group","comment"])
        if (!validHz(e.hz) || !["station","bookmark"].includes(e.kind) ||
            !validText(e.group,64) || !validText(e.comment,512)) throw new Error("Invalid entry "+e.id)
    }
    for (const b of doc.bands) {
        requireFields(b,["id","name","low","high"])
        if (!validHz(b.low) || !validHz(b.high) || b.high<=b.low) throw new Error("Invalid band "+b.id)
    }
    for (const h of doc.history) {
        requireFields(h,["hz","time"])
        if (!validHz(h.hz) || !Number.isSafeInteger(h.time) || h.time<0 || h.time>8640000000000000)
            throw new Error("Invalid history")
    }
    return doc
}
function edit(doc,key,id,item) {
    if (!["entries","bands"].includes(key)) throw new Error("Invalid collection")
    const next=Object.assign({},doc)
    const list=doc[key].slice()
    const index=list.findIndex(e=>e.id===id)
    if (id && index<0) throw new Error("Unknown ID")
    if (!item && index>=0) list.splice(index,1)
    else if (item && index>=0) list[index]=Object.assign({},item,{id:id})
    else if (item) list.push(item)
    else throw new Error("Missing item")
    next[key]=list
    return validate(next)
}
function confirmHz(doc,hz,time) {
    if (!validHz(hz) || (doc.history.length && doc.history[0].hz===hz)) return doc
    return validate(Object.assign({},doc,{history:[{hz:hz,time:time}].concat(doc.history.slice(0,99))}))
}
function exchange(doc) {
    validate(doc)
    return JSON.stringify({format:1,entries:doc.entries,bands:doc.bands})
}
function imported(doc,text) {
    const input=JSON.parse(text)
    requireFields(input,["format","entries","bands"])
    return validate(Object.assign({},input,{history:doc.history}))
}
function search(doc,query,kind,group) {
    const needle=query.trim().toLowerCase().replace(",",".")
    return doc.entries.filter(e=>(!kind || kind===e.kind) && (!group || group===e.group) &&
        [e.name,e.comment,e.group,String(e.hz),(e.hz/1e6).toFixed(6)].some(v=>v.toLowerCase().includes(needle)))
        .sort((a,b)=>a.hz-b.hz || a.name.localeCompare(b.name))
}
function project(doc,left,span,pixels) {
    if (!(span>0) || !(pixels>0)) return []
    const marks=[]
    function add(hz,label,kind) {
        const fraction=(hz-left)/span
        if (fraction>=0 && fraction<=1) marks.push({hz:hz,label:label,kind:kind,fraction:fraction})
    }
    for (const b of doc.bands) {
        add(b.low,b.name+" ▸","edge")
        add(b.high,"◂ "+b.name,"edge")
    }
    for (const e of doc.entries) add(e.hz,e.name,e.kind)
    marks.sort((a,b)=>a.fraction-b.fraction)
    let end=-1
    for (const m of marks) {
        const x=m.fraction*pixels
        m.show=x>=end
        if(m.show) end=x+128
    }
    return marks
}
