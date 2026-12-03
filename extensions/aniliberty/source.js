// AniLiberty (бывшая AniLibria) — русская озвучка аниме. Открытое API v1:
// https://aniliberty.top/api/docs/v1
// Ссылки на видео отдаём как есть (вместе с рекламными параметрами сервиса) — это их модель монетизации.

const BASE = 'https://aniliberty.top';
const API = BASE + '/api/v1';
const PAGE_SIZE = 24;

function abs(path) {
  if (!path) return null;
  if (path.startsWith('http')) return path;
  if (path.startsWith('//')) return 'https:' + path;
  return BASE + path;
}

function posterOf(r) {
  const p = r.poster || {};
  const o = p.optimized || {};
  return abs(o.preview || o.src || p.preview || p.src);
}

function toItem(r) {
  return { id: String(r.id), title: (r.name && r.name.main) || r.alias || 'Без названия', cover: posterOf(r) };
}

function ageFilter() {
  const all = ['R0_PLUS', 'R6_PLUS', 'R12_PLUS', 'R16_PLUS'];
  return env.showAdult ? all.concat(['R18_PLUS']) : all;
}

function window2(seg) {
  if (!seg || seg.start == null || seg.stop == null || seg.stop <= seg.start) return null;
  return { start: seg.start, stop: seg.stop };
}

globalThis.source = {
  async browse({ query, page }) {
    const params = {
      page: page + 1,
      limit: PAGE_SIZE,
      'f[sorting]': query ? 'RATING_DESC' : 'FRESH_AT_DESC',
      'f[age_ratings][]': ageFilter(),
    };
    if (query && query.trim()) params['f[search]'] = query.trim();
    const res = await http.getJSON(`${API}/anime/catalog/releases?${buildQuery(params)}`);
    const p = (res.meta && res.meta.pagination) || {};
    return {
      items: (res.data || []).map(toItem),
      hasMore: p.current_page != null ? p.current_page < p.total_pages : (res.data || []).length === PAGE_SIZE,
    };
  },

  async details({ id }) {
    const r = await http.getJSON(`${API}/anime/releases/${id}`);
    const tags = [];
    if (r.type && r.type.description) tags.push(r.type.description);
    if (r.year) tags.push(String(r.year));
    if (r.season && r.season.description) tags.push(r.season.description);
    if (r.age_rating && r.age_rating.label) tags.push(r.age_rating.label);
    for (const g of r.genres || []) if (g && g.name) tags.push(g.name);

    let description = r.description || '';
    if (r.name && r.name.english) description = r.name.english + '\n\n' + description;
    if (r.is_blocked_by_copyrights) description = '⚠️ Недоступно по требованию правообладателя.\n\n' + description;
    if (r.episodes_total) description += `\n\nЭпизодов: ${(r.episodes || []).length} из ${r.episodes_total}`;

    return {
      title: (r.name && r.name.main) || r.alias,
      cover: posterOf(r),
      description: description.trim() || null,
      authors: [],
      status: r.is_ongoing ? 'ongoing' : 'completed',
      tags,
    };
  },

  async episodes({ id }) {
    const r = await http.getJSON(`${API}/anime/releases/${id}`);
    return (r.episodes || []).map(e => {
      const prev = e.preview || {};
      const opt = prev.optimized || {};
      const date = e.published_at ? Date.parse(e.published_at) : NaN;
      return {
        id: String(e.id),
        number: typeof e.ordinal === 'number' ? e.ordinal : parseFloat(e.ordinal),
        title: e.name || null,
        thumbnail: abs(opt.preview || prev.preview || prev.src),
        duration: e.duration || null,
        date: isNaN(date) ? null : date,
      };
    });
  },

  async streams({ id }) {
    const e = await http.getJSON(`${API}/anime/releases/episodes/${id}`);
    const streams = [];
    if (e.hls_1080) streams.push({ url: e.hls_1080, quality: '1080p' });
    if (e.hls_720) streams.push({ url: e.hls_720, quality: '720p' });
    if (e.hls_480) streams.push({ url: e.hls_480, quality: '480p' });
    if (!streams.length) throw new Error('Для этой серии нет видео (возможно, недоступно в вашем регионе).');
    return { streams, opening: window2(e.opening), ending: window2(e.ending) };
  },
};
