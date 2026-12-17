var day = 86400000
function requireValue(ok, code) {
    if (!ok) throw new Error(code)
}
function tle(text) {
    const lines = text.trim().split(/\r?\n/)
    requireValue(lines.length === 2, "tle")
    lines.forEach((s,i) => {
        requireValue(s.length === 69 && s.startsWith((i+1)+" ") && /^\d{5}$/.test(s.slice(2,7)), "tle")
        let sum = 0
        for (const c of s.slice(0,68)) sum += c === "-" ? 1 : Number(c) || 0
        requireValue(String(sum%10) === s[68], "checksum")
    })
    const [a,b] = lines
    requireValue(a.slice(2,7) === b.slice(2,7) && /^\d{5}\.\d{8}$/.test(a.slice(18,32)) &&
        /^[ +-]\d{5}[+-]\d$/.test(a.slice(53,61)) && /^\d{7}$/.test(b.slice(26,33)), "tle")
    const year = Number(a.slice(18,20))
    const y = year < 57 ? 2000+year : 1900+year
    const n = Number(a.slice(20,32))
    requireValue(n >= 1 && n < 1+(Date.UTC(y+1,0,1)-Date.UTC(y,0,1))/day, "tle")
    for (const start of [8,17,34,43]) {
        const angle = b.slice(start,start+8).trim()
        requireValue(/^\d{1,3}\.\d{4}$/.test(angle) && Number(angle) <= (start === 8 ? 180 : 360), "tle")
    }
    const motion = b.slice(52,63).trim()
    requireValue(/^\d{1,2}\.\d{8}$/.test(motion) && +motion >= .1 && +motion < 18, "tle")
    return lines
}
function setup(input, lib, locator) {
    const lines = tle(input.tle)
    const p = locator(input.grid)
    requireValue(typeof input.name === "string" && input.name.trim() && input.name.length <= 64 &&
        !/[\x00-\x1f]/.test(input.name) && Number.isSafeInteger(input.hz) && input.hz > 0 &&
        input.hz <= 1e12 && Number.isFinite(input.mask) && input.mask >= 0 && input.mask < 90, "input")
    const record = lib.twoline2satrec(lines[0],lines[1])
    requireValue(!record.error && Number.isFinite(record.jdsatepoch), "orbit")
    return {lib:lib,record:record,epoch:Math.round((record.jdsatepoch-2440587.5)*day),
        site:{latitude:p.lat*Math.PI/180,longitude:p.lon*Math.PI/180,height:0},
        config:{name:input.name.trim(),tle:lines.join("\n"),hz:input.hz,grid:input.grid.trim().toUpperCase(),mask:input.mask}}
}
function look(ctx, time) {
    const lib = ctx.lib
    const jd = time/day+2440587.5
    const pos = lib.sgp4(ctx.record,(jd-ctx.record.jdsatepoch)*1440).position
    requireValue(pos && !ctx.record.error, "orbit")
    const a = lib.ecfToLookAngles(ctx.site,lib.eciToEcf(pos,lib.gstime(jd)))
    requireValue([a.azimuth,a.elevation,a.rangeSat].every(Number.isFinite), "orbit")
    return {time:time,az:a.azimuth*180/Math.PI,el:a.elevation*180/Math.PI,km:a.rangeSat}
}
function track(ctx,time) {
    const p = look(ctx,time)
    const rate = look(ctx,time+500).km-look(ctx,time-500).km
    p.shift = Math.round(-ctx.config.hz*rate/299792.458)
    p.visible = p.el >= ctx.config.mask
    return p
}
function start(ctx,now) {
    return {ctx:ctx,last:look(ctx,now),end:now+day,rise:0,peak:null,passes:[]}
}
function crossing(ctx,a,b,rising) {
    while (b-a>250) {
        const mid = Math.floor((a+b)/2)
        if ((look(ctx,mid).el >= ctx.config.mask) === rising) b = mid
        else a = mid
    }
    return b
}
// Bounded batches allow the UI to cancel between ticks.
function advance(job,count) {
    const ctx = job.ctx
    const mask = ctx.config.mask
    while (count-- > 0 && job.last.time < job.end) {
        const prev = job.last
        const next = look(ctx,Math.min(job.end,prev.time+15000))
        if (prev.el < mask && next.el >= mask) {
            job.rise = crossing(ctx,prev.time,next.time,true)
            job.peak = next
        }
        if (job.rise && next.el > job.peak.el) job.peak = next
        if (job.rise && next.el < mask) {
            const end = crossing(ctx,prev.time,next.time,false)
            let peak = job.peak
            for(let t = Math.max(job.rise,peak.time-15000); t < Math.min(end,job.peak.time+15000); t+=1000) {
                const p = look(ctx,t)
                if (p.el > peak.el) peak = p
            }
            job.passes.push({config:ctx.config,rise:job.rise,end:end,peak:peak.time,el:peak.el})
            job.rise = 0
        }
        job.last = next
    }
    return job.last.time >= job.end
}
function validate(doc,lib,locator) {
    requireValue(doc.version === 1 && Array.isArray(doc.plans) && doc.plans.length <= 128,"plan")
    requireValue(doc.config === null || (doc.config && typeof doc.config === "object"),"plan")
    const config = doc.config ? setup(doc.config,lib,locator).config : null
    const plans = []
    for (const row of doc.plans) {
        const cfg = setup(row.config,lib,locator).config
        requireValue([row.rise,row.peak,row.end].every(Number.isSafeInteger) && row.rise > 0 &&
            row.rise <= row.peak && row.peak < row.end && row.end-row.rise <= day && row.end < 8640000000000000 &&
            Number.isFinite(row.el) && row.el >= cfg.mask && row.el <= 90,"plan")
        plans.push({config:cfg,rise:row.rise,peak:row.peak,end:row.end,el:row.el})
    }
    return {version:1,config:config,plans:plans}
}
function add(plans,row) {
    requireValue(!plans.some(p => p.config.tle.slice(2,7) === row.config.tle.slice(2,7) &&
        p.config.grid === row.config.grid && p.rise < row.end && row.rise < p.end),"duplicate")
    requireValue(plans.length < 128,"plan")
    return plans.concat([row]).sort((a,b)=>a.rise-b.rise)
}
function readStore(backend,disabled,lib,locator) {
    requireValue(!disabled,"disabled")
    const file = backend.readCollection("satellites")
    requireValue(!file.error,"read")
    if (file.missing) return {version:1,config:null,plans:[]}
    return validate(JSON.parse(file.json),lib,locator)
}
function writeStore(backend,disabled,config,plans,lib,locator) {
    requireValue(!disabled,"disabled")
    const doc = validate({version:1,config:config,plans:plans},lib,locator)
    requireValue(!backend.writeCollection("satellites",JSON.stringify(doc)),"write")
    return doc
}
function due(plans,now,notified) {
    const active = []
    const alerts = []
    for(const row of plans) {
        if (row.rise-now > 60000 || row.end <= now) continue
        const key = row.config.tle.slice(2,7)+"-"+row.config.grid+"-"+row.rise
        active.push(key)
        if (!notified.includes(key)) alerts.push(row)
    }
    return {active:active,alerts:alerts}
}
function exportPlan(row) {
    return JSON.stringify({kind:"sdr-next-pass",version:1,pass:row,
        startUtc:new Date(row.rise).toISOString(),endUtc:new Date(row.end).toISOString()},null,2)
}
