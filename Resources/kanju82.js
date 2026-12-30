const CryptoJS = createCryptoJS()

const SITE = 'https://kanju82.com'
const HOST = 'kanju82.com'
const SIGN_KEY = '557d0e4ae929f438da6bd84412374e6086b8af09b3fed54bf22601d5bf8c54a0'
const UA = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

let sessionReady = false

let appConfig = {
    ver: 1,
    title: '看剧AI (kanju82)',
    site: SITE,
    tabs: [
        { name: '电影', ext: { kind: 'movie' } },
        { name: '电视剧', ext: { kind: 'series' } },
        { name: '动漫', ext: { kind: 'anime' } },
        { name: '综艺', ext: { kind: 'variety' } },
        { name: '短剧', ext: { kind: 'short_drama' } },
        { name: '纪录片', ext: { kind: 'documentary' } },
    ],
}

function randomHex32() {
    let out = ''
    const chars = '0123456789abcdef'
    for (let i = 0; i < 32; i++) {
        out += chars[Math.floor(Math.random() * 16)]
    }
    return out
}

function signedHeaders(method, pathAndQuery) {
    const ts = String(Date.now())
    const nonce = randomHex32()
    const msg = method.toUpperCase() + '\n' + pathAndQuery + '\n' + ts + '\n' + nonce
    const sig = CryptoJS.HmacSHA256(msg, SIGN_KEY).toString(CryptoJS.enc.Hex)
    return {
        'User-Agent': UA,
        'Referer': SITE + '/',
        'Origin': SITE,
        'X-AI-Movie-Site-Host': HOST,
        'x-ai-movie-timestamp': ts,
        'x-ai-movie-nonce': nonce,
        'x-ai-movie-signature': sig,
        'x-ai-movie-client-name': 'dianyingtiantang-frontend',
        'x-ai-movie-client-version': '1.0.0',
        'x-ai-movie-build-version': 'dianyingtiantang-v2026.12.27.4-fast-route-audit-cccdb3ae62b4-web',
        'x-ai-movie-protocol-version': '2026-07-05.library-v2.playback-v1',
    }
}

async function apiGet(pathAndQuery) {
    const url = SITE + pathAndQuery
    const res = await $fetch.get(url, { headers: signedHeaders('GET', pathAndQuery) })
    return typeof res.data === 'string' ? JSON.parse(res.data) : res.data
}

async function ensureAnonymousSession() {
    if (sessionReady) return
    try {
        const path = '/v1/users/anonymous'
        const headers = signedHeaders('POST', path)
        headers['Content-Type'] = 'application/json'
        await $fetch.post(SITE + path, '{}', { headers: headers })
        sessionReady = true
    } catch (_) {
        // Continue even if anonymous endpoint fails; URLSession retains cookies automatically if set
    }
}

function mapCards(cards) {
    const list = []
    if (!Array.isArray(cards)) return list
    cards.forEach((c) => {
        if (!c || !c.id) return
        let pic = c.poster_url || c.backdrop_url || c.carousel_url || ''
        if (pic.includes('placeholder-poster')) {
            pic = c.backdrop_url || c.carousel_url || pic
        }
        const remarks = c.remarks || c.episode_progress_text || (c.year ? String(c.year) : '')
        list.push({
            vod_id: String(c.id),
            vod_name: String(c.title || c.normalized_title || ''),
            vod_pic: pic,
            vod_remarks: String(remarks || ''),
            vod_pubdate: c.year ? String(c.year) : '',
            vod_actor: Array.isArray(c.actors) ? c.actors.join(', ') : '',
            vod_director: Array.isArray(c.directors) ? c.directors.join(', ') : '',
            ext: { id: String(c.id) },
        })
    })
    return list
}

async function getConfig() {
    return JSON.stringify(appConfig)
}

const kanjuFilterList = [
    {
        key: 'year',
        name: '年份',
        value: [
            { n: '全部', v: '' },
            { n: '2026', v: '2026' },
            { n: '2025', v: '2025' },
            { n: '2024', v: '2024' },
            { n: '2023', v: '2023' },
            { n: '2022', v: '2022' },
            { n: '2021', v: '2021' },
            { n: '2020', v: '2020' },
        ],
    },
    {
        key: 'area',
        name: '地区',
        value: [
            { n: '全部', v: '' },
            { n: '中国大陆', v: '中国大陆' },
            { n: '中国香港', v: '中国香港' },
            { n: '中国台湾', v: '中国台湾' },
            { n: '美国', v: '美国' },
            { n: '韩国', v: '韩国' },
            { n: '日本', v: '日本' },
            { n: '泰国', v: '泰国' },
            { n: '英国', v: '英国' },
        ],
    },
    {
        key: 'sort',
        name: '排序',
        value: [
            { n: '最新更新', v: 'latest_catalog' },
            { n: '热度优先', v: 'hot' },
        ],
    },
]

async function getCards(ext) {
    ext = JSON.parse(ext)
    const kind = ext.kind || 'movie'
    const page = ext.page || 1
    const filters = ext.filters || {}
    let path = `/v1/browse/catalog?kind=${encodeURIComponent(kind)}&page=${page}&limit=30`
    if (filters.year) {
        path += `&year=${encodeURIComponent(filters.year)}`
    }
    if (filters.area) {
        path += `&area=${encodeURIComponent(filters.area)}`
    }
    if (filters.sort) {
        path += `&intent=${encodeURIComponent(filters.sort)}`
    }
    const json = await apiGet(path)
    return JSON.stringify({ list: mapCards(json.cards), filter: kanjuFilterList })
}

async function getTracks(ext) {
    ext = JSON.parse(ext)
    const id = ext.id
    const detail = await apiGet(`/v1/catalog/${encodeURIComponent(id)}`)
    const tracks = []
    const episodes = Array.isArray(detail.episodes) ? detail.episodes : []
    episodes.forEach((ep, idx) => {
        if (!ep) return
        const token = ep.token || ep.id || ''
        if (!token) return
        tracks.push({
            name: ep.title || `第${ep.number || idx + 1}集`,
            ext: { token: token, id: id },
        })
    })
    if (tracks.length === 0 && id) {
        tracks.push({
            name: detail.title || '正片',
            ext: { token: id, id: id },
        })
    }
    return JSON.stringify({ list: [{ title: '看剧AI线路', tracks }] })
}

function linePriorityScore(opt, label, url) {
    let score = 0
    const text = (label + ' ' + url).toUpperCase()
    if (opt.resolve_mode === 'direct') score += 50
    if (text.includes('4K') || text.includes('2160')) score += 100
    else if (text.includes('1080') || text.includes('蓝光') || text.includes('超清')) score += 70
    else if (text.includes('高清') || text.includes('720')) score += 40
    if (text.includes('海外') || text.includes('专享')) score += 30
    if (label.includes('无水印') || label.includes('西瓜') || text.includes('IQIYI') || label.includes('爱奇艺') || label.includes('红牛') || label.includes('索尼') || label.includes('暴风') || label.includes('非凡')) {
        score += 20
    }
    return score
}

async function getPlayinfo(ext) {
    ext = JSON.parse(ext)
    const token = ext.token || ext.id
    await ensureAnonymousSession()
    const pb = await apiGet(`/v1/playback/episodes/${encodeURIComponent(token)}`)
    const options = Array.isArray(pb.line_options) ? pb.line_options : []
    const candidates = []
    const seen = new Set()
    options.forEach((opt, idx) => {
        if (!opt || !opt.url) return
        const u = String(opt.url)
        const isDirect = opt.resolve_mode === 'direct' || opt.url_kind === 'm3u8' || opt.url_kind === 'mp4' || /\.(m3u8|mp4)(\?|$)/i.test(u)
        if (!isDirect || seen.has(u)) return
        seen.add(u)
        const rawLabel = String(opt.display_label || opt.label || opt.provider_name || `线路 ${idx + 1}`).trim()
        candidates.push({
            url: u,
            label: rawLabel,
            score: linePriorityScore(opt, rawLabel, u),
            order: idx,
        })
    })
    candidates.sort((a, b) => (b.score !== a.score ? b.score - a.score : a.order - b.order))
    if (candidates.length === 0 && pb.url) {
        candidates.push({ url: String(pb.url), label: '默认线路', score: 0, order: 0 })
    }
    return JSON.stringify({
        urls: candidates.map((c) => c.url),
        labels: candidates.map((c) => c.label),
    })
}

async function search(ext) {
    ext = JSON.parse(ext)
    const text = ext.text || ''
    const page = ext.page || 1
    if (!text) return JSON.stringify({ list: [] })
    const path = `/v1/browse/catalog?q=${encodeURIComponent(text)}&page=${page}&limit=20`
    const json = await apiGet(path)
    return JSON.stringify({ list: mapCards(json.cards) })
}
