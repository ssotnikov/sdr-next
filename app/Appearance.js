var kinds = ["ui-theme","spectrum-style","waterfall-style","color-map"]
var keys = ["uiThemeId","spectrumStyleId","waterfallStyleId","colorMapId"]
var modes = ["dark","light","system"]
var maps = ["builtin:ocean","builtin:amber","builtin:next"]
var defaults = ["builtin:sdr-next","builtin:default","builtin:default","builtin:next"]
var classic = [
    {
        "format": 1,
        "kind": "spectrum-style",
        "id": "classic-teal",
        "name": "Classic Teal",
        "variants": {
            "dark": {
                "colors": {
                    "background": "#101c2c",
                    "grid": "#1b2837",
                    "labels": "#a5bbc8",
                    "trace": "#7ee4e0",
                    "traceFill": "#7ee4e000",
                    "cursor": "#72d5d2",
                    "readout": "#e8b979"
                }
            },
            "light": {
                "colors": {
                    "background": "#101c2c",
                    "grid": "#1b2837",
                    "labels": "#a5bbc8",
                    "trace": "#7ee4e0",
                    "traceFill": "#7ee4e000",
                    "cursor": "#72d5d2",
                    "readout": "#e8b979"
                }
            }
        }
    },
    {
        "format": 1,
        "kind": "ui-theme",
        "id": "classic-teal",
        "name": "Classic Teal",
        "variants": {
            "dark": {
                "colors": {
                    "bg0": "#16232f",
                    "bg1": "#1e303e",
                    "bg2": "#1e303e",
                    "bg3": "#2b3e4b",
                    "line": "#3d505d",
                    "lineControl": "#748c9c",
                    "ink": "#e2ebed",
                    "inkMuted": "#9baeb8",
                    "inkFaint": "#9baeb8",
                    "dial": "#72d5d2",
                    "dialHover": "#8be0dd",
                    "onDial": "#14232d",
                    "dialInk": "#72d5d2",
                    "dialSoft": "#1b4247",
                    "onVfo": "#14232d",
                    "focus": "#72d5d2",
                    "ok": "#72d5d2",
                    "warn": "#e8b979",
                    "danger": "#ffd7bf",
                    "rec": "#e8b979",
                    "okSoft": "#1b4247",
                    "warnSoft": "#3b3022",
                    "dangerSoft": "#49322b"
                }
            },
            "light": {
                "colors": {
                    "bg0": "#e7edf0",
                    "bg1": "#f7fafb",
                    "bg2": "#f7fafb",
                    "bg3": "#dde8ec",
                    "line": "#ccd4d8",
                    "lineControl": "#647a87",
                    "ink": "#182a35",
                    "inkMuted": "#4a626f",
                    "inkFaint": "#4a626f",
                    "dial": "#72d5d2",
                    "dialHover": "#8be0dd",
                    "onDial": "#14232d",
                    "dialInk": "#006b68",
                    "dialSoft": "#d8f2ef",
                    "onVfo": "#14232d",
                    "focus": "#006b68",
                    "ok": "#006b68",
                    "warn": "#805209",
                    "danger": "#6c3022",
                    "rec": "#805209",
                    "okSoft": "#d8f2ef",
                    "warnSoft": "#fff1d8",
                    "dangerSoft": "#f5dcd1"
                }
            }
        }
    },
    {
        "format": 1,
        "kind": "waterfall-style",
        "id": "classic-teal",
        "name": "Classic Teal",
        "variants": {
            "dark": {
                "colors": {
                    "background": "#101c2c",
                    "noData": "#101c2c",
                    "grid": "#1b2837",
                    "labels": "#a5bbc8",
                    "cursor": "#72d5d2"
                }
            },
            "light": {
                "colors": {
                    "background": "#101c2c",
                    "noData": "#101c2c",
                    "grid": "#1b2837",
                    "labels": "#a5bbc8",
                    "cursor": "#72d5d2"
                }
            }
        }
    }
]

function copy(x) { return JSON.parse(JSON.stringify(x)) }
function selection(settings) {
    const s = settings.appearance
    const a = {format:1,mode:modes[settings.theme] || "dark"}
    if (s && s.format === 1 && modes.includes(s.mode)) a.mode = s.mode
    keys.forEach((key,i) => {
        a[key] = s && s.format === 1 && typeof s[key] === "string" ? s[key]
            : i === 3 ? maps[settings.palette] || maps[2] : defaults[i]
    })
    return a
}
function rgb(hex) { return "#" + hex.slice(-6) }
function style(i,id,name,dark,light) {
    return {format:1,kind:kinds[i],id:id,name:name,
        variants:{dark:{colors:dark},light:{colors:light}}}
}
function builtins(tokens,ocean) {
    function ui(base) {
        const c = {}
        for (const k of Object.keys(base.colors))
            if (k !== "trace" && k !== "traceFill") c[k] = rgb(base.colors[k])
        return c
    }
    const w = {background:"#0a0d10",noData:"#0a0d10",grid:"#26313c",labels:"#a1adb9",cursor:"#ffb224"}
    const result = [
        {"builtin:sdr-next":style(0,"sdr-next","SDR Next",ui(tokens.dark),ui(tokens.light))},
        {"builtin:default":style(1,"default","Default",
            {background:"#0a0d10",grid:"#26313c",labels:"#a1adb9",trace:"#8fd8ff",traceFill:"#8fd8ff33",cursor:"#ffb224",readout:"#ffb224"},
            {background:"#f4f6f8",grid:"#d6dde4",labels:"#4a5562",trace:"#0b5f8a",traceFill:"#0b5f8a26",cursor:"#ffb224",readout:"#8a4b00"})},
        {"builtin:default":style(2,"default","Default",w,copy(w))},
        {"builtin:next":{format:1,kind:kinds[3],id:"next",name:"Next",
            stops:tokens.dark.waterfall.stops.map(s=>({pos:s.pos,color:rgb(s.color)}))},
         "builtin:ocean":{format:1,kind:kinds[3],id:"ocean",name:"Ocean",colors:ocean},
         "builtin:amber":{format:1,kind:kinds[3],id:"amber",name:"Amber",colors:["#000000","#ffbf40"]}}
    ]
    classic.forEach(r=>result[kinds.indexOf(r.kind)]["builtin:"+r.id]=r)
    return result
}
function luminance(s) {
    const c = [1,3,5].map(i=>{
        const n = parseInt(s.slice(i,i+2),16)/255
        return n <= .04045 ? n/12.92 : Math.pow((n+.055)/1.055,2.4)
    })
    return .2126*c[0]+.7152*c[1]+.0722*c[2]
}
function contrast(a,b) {
    const x = luminance(a)+.05, y = luminance(b)+.05
    return Math.max(x/y,y/x)
}
function mix(a,b,t) {
    return "#"+[1,3,5].map(i=>{
        const x=parseInt(a.slice(i,i+2),16), y=parseInt(b.slice(i,i+2),16)
        return ("0"+Math.round(x+(y-x)*t).toString(16)).slice(-2)
    }).join("")
}
function stops(r) {
    return r.stops || r.colors.map((c,i)=>({pos:i/(r.colors.length-1),color:c}))
}
function strip(points,count,gamma) {
    if(gamma===undefined) gamma=1
    if(!Number.isFinite(gamma) || gamma<.3 || gamma>2 || !Number.isInteger(count) || count<2 || count>4096)
        throw new Error("Invalid preview parameters")
    let j=1
    const colors=[]
    for(let i=0;i<count;i++) {
        const t=Math.pow(i/(count-1),gamma)
        while(j<points.length-1 && t>points[j].pos) ++j
        const a=points[j-1], b=points[j]
        colors.push(mix(a.color,b.color,(t-a.pos)/(b.pos-a.pos)))
    }
    return colors
}
function resolve(catalog,selection) {
    return keys.map((k,i)=>{
        const id=selection[k], group=catalog[i]
        return Object.prototype.hasOwnProperty.call(group,id) ? group[id] : group[defaults[i]]
    })
}
function colors(base,r,mode) {
    const i=kinds.indexOf(r.kind)
    const merged=Object.assign({},base[i][defaults[i]].variants[mode].colors,r.variants[mode].colors)
    if(i===1 && merged.traceFill.length===7) merged.traceFill+="ff"
    return merged
}
function validate(base,r) {
    function check(ok,field) {
        if (!ok) throw new Error(String(r && r.kind)+"/"+String(r && r.id)+" · "+field)
    }
    function fields(obj,list,path) {
        check(obj && typeof obj==="object" && !Array.isArray(obj),path)
        Object.keys(obj).forEach(k=>check(list.includes(k),path+"."+k))
    }
    function color(c,path,fill) {
        check(typeof c==="string" && (fill ? /^#[0-9a-f]{6}([0-9a-f]{2})?$/i : /^#[0-9a-f]{6}$/i).test(c),path+" HEX")
    }
    check(r && r.format===1,"format")
    const i=kinds.indexOf(r.kind)
    check(i>=0,"kind")
    check(typeof r.id==="string" && /^[a-z0-9][a-z0-9-]{0,63}$/.test(r.id),"id")
    check(typeof r.name==="string" && r.name.trim() && !/[\u0000-\u001f\u007f]/.test(r.name) && Array.from(r.name).length<=80,"name")
    fields(r,["format","kind","id","name"].concat(i===3?["stops","colors"]:["variants"]),"resource")
    if(i===3) {
        check(("colors" in r)!==("stops" in r),"colors / stops")
        if("colors" in r) {
            check(Array.isArray(r.colors) && r.colors.length>=2 && r.colors.length<=4096,"colors [2..4096]")
            r.colors.forEach((c,n)=>color(c,"colors."+n))
        } else {
            check(Array.isArray(r.stops) && r.stops.length>=2 && r.stops.length<=64,"stops [2..64]")
            r.stops.forEach((s,n)=>{
                fields(s,["pos","color"],"stops."+n)
                check(Number.isFinite(s.pos) && (n===0?s.pos===0:s.pos>r.stops[n-1].pos)
                    && (n!==r.stops.length-1 || s.pos===1),"stops."+n+".pos [0..1]")
                color(s.color,"stops."+n)
            })
        }
        return i
    }
    fields(r.variants,["dark","light"],"variants")
    for(const mode of ["dark","light"]) {
        const v=r.variants[mode]
        fields(v,["colors"],mode)
        fields(v.colors,Object.keys(base[i][defaults[i]].variants[mode].colors),mode+".colors")
        for(const k of Object.keys(v.colors)) color(v.colors[k],mode+"."+k,k==="traceFill")
        const c=colors(base,r,mode)
        function pair(f,b,min) { check(contrast(c[f],c[b])>=min,mode+" "+f+"/"+b+" ≥ "+min) }
        if(i===0) {
            for(const b of ["bg0","bg1"]) {
                pair("ink",b,4.5)
                pair("inkMuted",b,4.5)
                pair("dialInk",b,4.5)
                pair("lineControl",b,3)
            }
            pair("onDial","dial",4.5)
        } else {
            pair("labels","background",4.5)
            if(i===1) {
                pair("readout","background",4.5)
                pair("trace","background",3)
                c.composite=mix(c.background,c.traceFill,parseInt(c.traceFill.slice(7),16)/255)
                pair("trace","composite",3)
            }
        }
    }
    return i
}
// JSON.parse keeps only the last duplicate. Walk the validated tokens to reject
// ambiguous input before either the catalog or the import path accepts it.
function parseResource(text) {
    if(typeof text!=="string" || text.length>262144) throw new Error("JSON size")
    const value=JSON.parse(text)
    const tokens=/"(?:\\.|[^"\\])*"\s*:?|[{}\[\]]/g
    const stack=[]
    let match
    while((match=tokens.exec(text))!==null) {
        const token=match[0]
        if(token==="{" || token==="[") {
            if(stack.length>=8) throw new Error("JSON depth > 8")
            stack.push(new Set())
        } else if(token==="}" || token==="]") stack.pop()
        else if(token.endsWith(":")) {
            const key=JSON.parse(token.slice(0,-1))
            const seen=stack[stack.length-1]
            if(seen.has(key)) throw new Error("Duplicate JSON key: "+key.slice(0,64))
            seen.add(key)
        }
    }
    return value
}
function channel(hex,index) {
    return parseInt(hex.slice(1+2*index,3+2*index),16)
}
function withChannel(hex,index,value) {
    if(!/^#[a-f0-9]{6}([a-f0-9]{2})?$/i.test(hex) || !Number.isInteger(index) ||
       index<0 || index>=(hex.length-1)/2 || !Number.isInteger(value) || value<0 || value>255)
        throw new Error("RGB / A 0–255")
    return hex.slice(0,1+2*index)+("0"+value.toString(16)).slice(-2)+hex.slice(3+2*index)
}
function qtHex(hex) {
    return hex.length===9 ? "#"+hex.slice(7)+hex.slice(1,7) : hex
}
function nearestPoint(points,pos) {
    if(!points.length || !Number.isFinite(pos)) return -1
    let lo=0,hi=points.length-1
    while(lo<hi) {
        const mid=Math.floor((lo+hi)/2)
        if(points[mid].pos<pos) lo=mid+1
        else hi=mid
    }
    return lo && pos-points[lo-1].pos<points[lo].pos-pos ? lo-1 : lo
}
function dragPosition(points,index,pos) {
    if(!Number.isFinite(pos) || index<=0 || index>=points.length-1) return null
    const a=points[index-1].pos,b=points[index+1].pos
    const step=Math.min(.0001,(b-a)/4)
    const next=Math.max(a+step,Math.min(b-step,Math.round(pos*10000)/10000))
    return next>a && next<b ? next : points[index].pos
}
function editMap(base,resource,index,action,pos) {
    const r=copy(resource)
    const points=stops(r)
    const last=points.length-1
    if(!Number.isInteger(index) || index<0 || index>last) throw new Error("Point index")
    if(action==="reverse") {
        if(r.colors) r.colors.reverse()
        else r.stops=points.reverse().map(p=>({pos:1-p.pos,color:p.color}))
        index=last-index
    } else if(!r.stops) throw new Error("Fixed color positions")
    else if(action==="add") {
        if(points.length>=64) throw new Error("Limit 64")
        const left=Math.min(index,last-1)
        const a=points[left],b=points[left+1]
        index=left+1
        points.splice(index,0,{pos:(a.pos+b.pos)/2,color:mix(a.color,b.color,.5)})
    } else if(index===0 || index===last) throw new Error("Fixed endpoint")
    else if(action==="remove") points.splice(index,1)
    else if(action==="move" && Number.isFinite(pos)) points[index].pos=pos
    else throw new Error("Position 0–100%")
    validate(base,r)
    return {resource:r,index:index}
}
function catalog(base,files,errors) {
    const result=base.map(g=>Object.assign({},g))
    for (const file of files) {
        try {
            if(file.error) throw new Error(file.error)
            const r=parseResource(file.json), i=validate(base,r), id="user:"+r.id
            if(file.directoryKind!==r.kind || result[i][id]) throw new Error(r.kind+"/"+id+" · folder / duplicate")
            result[i][id]=r
        } catch(e) { errors.push(String(e)) }
    }
    return result
}
