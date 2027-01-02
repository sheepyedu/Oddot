'use strict'
const { randomUUID } = require('node:crypto')
const { agentSources, accountCapabilities } = require('./connectors-catalog.cjs')
const sources = [...agentSources].filter((s) => s !== 'codex-remote')
const invalid = { status: 'denied', error: 'session_access_required' }
const stale = { status: 'stale', error: 'access_changed' }
const bad = { status: 'error', error: 'invalid_arguments' }

// Query only the already filtered committed generation. No session IDs, file
// names, arguments or capabilities from a different turn can open an account.
function makeLookup(connectors, active) {
  const refs = new Map(),
    pages = new Map()
  const scope = () => connectors.scopeFingerprint(sources)
  const grant = scope()
  return async function lookup(input = {}) {
    if (!active() || scope() !== grant) return stale
    if (!input || typeof input !== 'object' || Array.isArray(input)) return bad
    let state = { args: input, index: 0, offset: 0, skip: 0 }
    if (input.cursor !== undefined) {
      if (Object.keys(input).length !== 1) return bad
      state = pages.get(input.cursor)
      if (!state) return stale
    }
    const { args } = state
    const { ref, day, exact = false, query = '', source, around = 0 } = args
    if (
      Object.keys(args).some(
        (k) => !(ref ? ['ref', 'around'] : ['source', 'day', 'query', 'exact']).includes(k),
      ) ||
      typeof query !== 'string' ||
      query.length > 200 ||
      typeof exact !== 'boolean' ||
      !Number.isSafeInteger(around) ||
      around < 0 ||
      (source !== undefined && !sources.includes(source)) ||
      (!ref && !query.trim() && !day && !source) ||
      (exact && !query.trim())
    )
      return bad
    const target = ref && refs.get(ref)
    if (ref && !target) return stale
    let range = {}
    if (day !== undefined) {
      if (typeof day !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(day)) return bad
      const date = new Date(day + 'T00:00:00')
      if (!Number.isFinite(+date) || date.getDate() !== Number(day.slice(-2))) return bad
      range = { since: +date, until: date.setDate(date.getDate() + 1) }
    }
    const list = async () =>
      (await connectors.handle('list', { snapshot: true })).accounts.filter(
        (a) =>
          a.sessionRead &&
          sources.includes(a.source) &&
          accountCapabilities(a).home &&
          (!source || source === a.source) &&
          (!target || a.id === target.account),
      )
    const accounts = await list()
    const key = (rows) => JSON.stringify(rows.map((a) => [a.id, a.snapshot, a.lastSync]))
    const version = key(accounts)
    if (!active() || grant !== scope() || (state.version && state.version !== version)) return stale
    if (!accounts.length) return invalid
    const items = []
    let { index, offset, skip } = state
    if (target && !state.version) offset = around
    let checked = 0
    while (index < accounts.length && items.length < 5 && checked < 24) {
      const a = accounts[index]
      if (target && (a.snapshot !== target.snapshot || a.lastSync !== target.synced)) return stale
      const res = await connectors.handle('records', {
        ...range,
        account: a.id,
        query,
        session: target?.session,
        offset,
        limit: 5,
        desc: !target,
      })
      if (!active() || grant !== scope()) return stale
      let n = 0
      for (const row of res.records) {
        const sid = row.meta?.session
        const body = row.body || ''
        const hit = query ? body.toLowerCase().indexOf(query.toLowerCase()) : 0
        n++
        checked++
        if (
          typeof sid !== 'string' ||
          !sid ||
          (day && row.meta?.approximate) ||
          (!target && exact && hit < 0)
        ) {
          offset++
          continue
        }
        let token = ref
        if (!token) {
          token = randomUUID()
          refs.set(token, {
            session: sid,
            account: a.id,
            snapshot: a.snapshot,
            synced: a.lastSync,
          })
        }
        const begin = target ? skip : Math.max(0, hit - 100)
        const end = begin + (target ? 800 : 320)
        items.push({
          source: a.source,
          ref: token,
          project: row.title,
          role: row.mine === true ? 'user' : row.mine === false ? 'assistant' : 'unknown',
          time_ms: row.at,
          time_precision: row.meta?.approximate ? 'approximate' : 'message',
          match: hit < 0 ? 'locator' : 'original',
          excerpt: body.slice(begin, end),
          truncated: begin > 0 || end < body.length || body.length >= 128000,
        })
        if (target && end < body.length) {
          skip = end
          break
        }
        skip = 0
        offset++
        if (items.length >= 5) break
      }
      if (skip) break
      if (!n || offset >= res.total) {
        index++
        offset = 0
      }
    }
    if (version !== key(await list()) || !active() || grant !== scope()) return stale
    const more = index < accounts.length
    const result = {
      status: more ? 'partial' : 'ok',
      items,
      checked,
      coverage: 'filtered_cache_only',
    }
    if (more) {
      if (pages.size >= 16) pages.clear()
      result.cursor = randomUUID()
      pages.set(result.cursor, { args, index, offset, skip, version })
    }
    return result
  }
}
module.exports = { makeLookup }
