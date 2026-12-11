import { DatabaseSync } from "node:sqlite"
import { readFileSync, writeFileSync, renameSync, existsSync } from "node:fs"
import { homedir } from "node:os"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

const here = dirname(fileURLToPath(import.meta.url))
const dbPath = join(process.env.POWERDRILL_DB ?? join(homedir(), ".local", "share", "powerdrill"), "opencode.db")
const out = join(here, "status.json")
const cfgPath = join(here, "config.json")
const defaults = { dailyCredits: 1000, monthlyCredits: 0, refreshSeconds: 2, maxTasks: 6, contextLimit: 200000, burnWindowMinutes: 30 }

const loadConfig = () => {
  try {
    return { ...defaults, ...JSON.parse(readFileSync(cfgPath, "utf8")) }
  } catch {
    return defaults
  }
}

const short = (s, n) => {
  const t = String(s ?? "").replace(/\s+/g, " ").trim()
  return t.length > n ? t.slice(0, n - 1) + "…" : t
}

const describeInput = (input) => {
  if (!input || typeof input !== "object") return ""
  const v = input.description ?? input.command ?? input.path ?? input.filePath ?? input.url ?? input.query ?? input.pattern
  return v ? short(v, 60) : ""
}

const dayStart = (offsetDays = 0) => {
  const d = new Date()
  d.setHours(0, 0, 0, 0)
  d.setDate(d.getDate() + offsetDays)
  return d.getTime()
}
const monthStart = () => {
  const d = new Date()
  d.setDate(1)
  d.setHours(0, 0, 0, 0)
  return d.getTime()
}
const dayKey = (ms) => {
  const d = new Date(ms)
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`
}

const collect = (db, cfg) => {
  const now = Date.now()
  const sessions = db
    .prepare(
      `select id, title, parent_id, cost, time_created, time_updated, time_busy, time_idle, time_compacting
       from session_v2 where time_archived is null order by time_updated desc limit 30`,
    )
    .all()
  const isBusy = (s) => s.time_busy != null && (s.time_idle == null || s.time_busy > s.time_idle)
  const busySessions = sessions.filter(isBusy)

  // exact per-message accounting (last 31 days covers month + history)
  const since = Math.min(monthStart(), dayStart(-6))
  const msgs = db
    .prepare(
      `select session_id sid,
              json_extract(data,'$.time.completed') t,
              coalesce(json_extract(data,'$.cost'),0) c,
              coalesce(json_extract(data,'$.tokens.input'),0) ti,
              coalesce(json_extract(data,'$.tokens.output'),0) tout,
              coalesce(json_extract(data,'$.tokens.reasoning'),0) tr,
              coalesce(json_extract(data,'$.tokens.cache.read'),0) tcr,
              coalesce(json_extract(data,'$.tokens.cache.write'),0) tcw
       from session_message
       where type = 'assistant' and json_extract(data,'$.time.completed') >= ?
       order by t asc`,
    )
    .all(since)

  const tot = (m) => m.ti + m.tout + m.tr + m.tcr + m.tcw
  const today0 = dayStart()
  const month0 = monthStart()
  let usedToday = 0
  let usedMonth = 0
  let tokensToday = 0
  let burnCredits = 0
  let burnTokens = 0
  const burnFrom = now - cfg.burnWindowMinutes * 60000
  const hist = new Map()
  for (let i = 6; i >= 0; i--) hist.set(dayKey(dayStart(-i)), 0)
  for (const m of msgs) {
    if (m.t >= today0) {
      usedToday += m.c
      tokensToday += tot(m)
    }
    if (m.t >= month0) usedMonth += m.c
    if (m.t >= burnFrom) {
      burnCredits += m.c
      burnTokens += m.ti + m.tout + m.tr
    }
    const k = dayKey(m.t)
    if (hist.has(k)) hist.set(k, hist.get(k) + m.c)
  }
  const history = [...hist].map(([day, credits]) => ({ day, credits }))

  // burn rate: credits/hour over window, but window is clipped to activity span so a short burst isn't diluted too much
  const winMin = cfg.burnWindowMinutes
  const burnPerHour = (burnCredits / winMin) * 60
  const tokensPerMin = burnTokens / winMin

  const limit = cfg.dailyCredits
  const remaining = Math.max(0, limit - usedToday)
  const tomorrow0 = dayStart(1)
  const msToReset = tomorrow0 - now
  const fracDay = (now - today0) / 86400000
  const evenUse = limit * fracDay
  const hoursToEmpty = burnPerHour > 0 ? remaining / burnPerHour : null
  const willLastUntilReset = hoursToEmpty == null || hoursToEmpty * 3600000 >= msToReset
  const daily = {
    limit,
    used: usedToday,
    remaining,
    pct: limit > 0 ? remaining / limit : 0,
    msToReset,
    evenUse,
    ahead: usedToday - evenUse,
    hoursToEmpty,
    willLastUntilReset,
  }
  const monthly =
    cfg.monthlyCredits > 0
      ? { limit: cfg.monthlyCredits, used: usedMonth, remaining: Math.max(0, cfg.monthlyCredits - usedMonth) }
      : null

  // context size = most recent completed assistant message of the active (or latest) session
  const cur = busySessions[0] ?? sessions[0]
  let context = null
  let sessionTokens = null
  if (cur) {
    const last = msgs.filter((m) => m.sid === cur.id).pop()
    const used = last ? last.ti + last.tcr + last.tcw : 0
    context = { used, limit: cfg.contextLimit, pct: cfg.contextLimit > 0 ? used / cfg.contextLimit : 0 }
    const mine = msgs.filter((m) => m.sid === cur.id)
    sessionTokens = {
      session: short(cur.title, 40),
      credits: cur.cost,
      total: mine.reduce((a, m) => a + tot(m), 0),
      compacting: cur.time_compacting != null,
    }
  }

  // tasks
  const tasks = []
  for (const s of busySessions) {
    const elapsed = s.time_busy ? now - s.time_busy : 0
    const rows = db
      .prepare("select data from session_message where session_id = ? and type = 'assistant' order by seq desc limit 40")
      .all(s.id)
    let todos = null
    let running = null
    for (const r of rows) {
      let d
      try {
        d = JSON.parse(r.data)
      } catch {
        continue
      }
      for (const part of (d.content ?? []).slice().reverse()) {
        if (part.type !== "tool") continue
        if (!running && part.state?.status === "running") running = { name: part.name, input: part.state.input }
        if (!todos && /todo/i.test(part.name ?? "") && Array.isArray(part.state?.input?.todos)) todos = part.state.input.todos
      }
      if (running && todos) break
    }
    tasks.push({
      kind: "session",
      status: "running",
      text: short(s.title || s.id, 60),
      detail: running ? `${running.name} ${describeInput(running.input)}`.trim() : "думает…",
      elapsed,
    })
    if (todos) {
      for (const t of todos) {
        const st = t.status === "completed" ? "done" : t.status === "in_progress" ? "running" : t.status === "cancelled" ? "cancelled" : "pending"
        tasks.push({ kind: "todo", status: st, text: short(t.content ?? t.title ?? "", 60), detail: "", elapsed: 0 })
      }
    }
  }
  const jobs = db
    .prepare("select title, status, kind, time_created from job where status in ('running','pending','queued') order by time_updated desc limit 10")
    .all()
  for (const j of jobs)
    tasks.push({ kind: "job", status: "running", text: short(j.title || j.kind, 60), detail: j.kind ?? "", elapsed: j.time_created ? now - j.time_created : 0 })

  const sched = db.prepare("select name, next_due_at from schedule where status = 'active' order by next_due_at asc").all()
  const schedules = { count: sched.length, next: sched[0] ? { name: short(sched[0].name, 40), at: sched[0].next_due_at } : null }

  const recent = sessions.slice(0, 5).map((s) => ({ title: short(s.title || s.id, 44), credits: s.cost, updated: s.time_updated, busy: isBusy(s) }))
  const finished = sessions
    .filter((s) => s.time_idle != null && s.time_busy != null && s.time_idle >= s.time_busy && now - s.time_idle < 20000)
    .map((s) => ({ title: short(s.title || s.id, 44), at: s.time_idle }))

  return {
    updated: new Date().toISOString(),
    now,
    ok: true,
    busy: busySessions.length,
    daily,
    monthly,
    burn: { creditsPerHour: burnPerHour, tokensPerMin, windowMin: winMin },
    tokensToday,
    context,
    session: sessionTokens,
    history,
    tasks: tasks.slice(0, cfg.maxTasks),
    more: Math.max(0, tasks.length - cfg.maxTasks),
    schedules,
    recent,
    finished,
  }
}

const write = (obj) => {
  const tmp = out + ".tmp"
  writeFileSync(tmp, JSON.stringify(obj), "utf8")
  renameSync(tmp, out)
}

const tick = () => {
  const cfg = loadConfig()
  try {
    if (!existsSync(dbPath)) throw new Error("db not found: " + dbPath)
    const db = new DatabaseSync(dbPath, { readOnly: true })
    try {
      db.exec("pragma busy_timeout = 1500")
      write(collect(db, cfg))
    } finally {
      db.close()
    }
  } catch (e) {
    write({ ok: false, updated: new Date().toISOString(), error: short(e?.message ?? e, 120), tasks: [] })
  }
  setTimeout(tick, Math.max(1, cfg.refreshSeconds) * 1000)
}

tick()
