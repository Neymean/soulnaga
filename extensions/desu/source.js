// Desu (desu.uno) — русскоязычный каталог манги.
// Детали, главы и страницы берутся из JSON-API сайта, каталог и поиск — из HTML.
// Сайт просит не чаще 1 запроса в 2 секунды — соблюдаем.

const BASE = 'https://desu.uno';
const API = BASE + '/api/manga';

// ---------- ограничение частоты ----------

let nextSlot = 0;

async function throttle() {
  const delay = typeof env.throttleMs === 'number' ? env.throttleMs : 2000;
  const now = Date.now();
  const wait = Math.max(0, nextSlot - now);
  nextSlot = Math.max(now, nextSlot) + delay;
  if (wait > 0) await sleep(wait);
}

const XHR = { 'X-Requested-With': 'XMLHttpRequest', 'Referer': BASE + '/manga/' };

async function api(path) {
  await throttle();
  return http.getJSON(API + path, XHR);
}

// ---------- разбор HTML ----------

// "manga/secret-class.2273/" → "2273"
function idFromHref(href) {
  const clean = String(href || '').split('?')[0].replace(/\/+$/, '');
  const id = clean.substring(clean.lastIndexOf('.') + 1);
  return /^\d+$/.test(id) ? id : null;
}

function absolute(url) {
  if (!url) return null;
  if (url.startsWith('//')) return 'https:' + url;
  if (url.startsWith('/')) return BASE + url;
  return url;
}

function parseCatalog(page) {
  const items = [];
  for (const li of html.select(page, 'ol.memberList > li.memberListItem')) {
    const link = li.selectFirst('h3 a.animeTitle') || li.selectFirst('h3 a');
    if (!link) continue;
    const id = idFromHref(link.attr('href'));
    if (!id) continue;

    const avatar = li.selectFirst('a.avatar');
    const adult = avatar && /\bage_18_plus\b/.test(avatar.attr('class') || '');
    if (adult && !env.showAdult) continue;

    const original = link.text.trim();
    const russianEl = li.selectFirst('div.dimmed span');
    const russian = russianEl ? russianEl.text.trim() : '';

    const img = li.selectFirst('span.img');
    const style = img ? img.attr('style') || '' : '';
    const match = style.match(/url\(['"]?([^'")]+)/);

    items.push({ id, title: russian || original, cover: match ? absolute(match[1]) : null });
  }

  const pager = page.match(/Страница\s+(\d+)\s+из\s+(\d+)/);
  const hasMore = pager ? Number(pager[1]) < Number(pager[2]) : /Вперёд/.test(page);
  return { items, hasMore };
}

function parseSearch(fragment) {
  const items = [];
  for (const card of html.select(fragment, 'li.AniMangaSearchCard')) {
    const link = card.selectFirst('a.AniMangaSearchCard__link');
    if (!link) continue;
    const id = idFromHref(link.attr('href'));
    if (!id) continue;
    const titleEl = card.selectFirst('.AniMangaSearchCard__title');
    const subtitleEl = card.selectFirst('.AniMangaSearchCard__subtitle');
    const coverEl = card.selectFirst('img.AniMangaSearchCard__cover');
    const cover = coverEl ? (coverEl.attr('src') || '').replace('/covers/x120/', '/covers/preview/') : '';
    items.push({
      id,
      title: (titleEl && titleEl.text.trim()) || (subtitleEl && subtitleEl.text.trim()) || 'Без названия',
      cover: absolute(cover) || null,
    });
  }
  return { items, hasMore: false };
}

// ---------- маппинг API ----------

const KINDS = { manga: 'Манга', manhwa: 'Манхва', manhua: 'Маньхуа', comics: 'Комикс', one_shot: 'Ваншот' };

function statusOf(m) {
  if (m.trans_status === 'continued') return 'ongoing';
  if (m.trans_status === 'completed') return 'completed';
  if (m.status === 'ongoing') return 'ongoing';
  if (m.status === 'released') return 'completed';
  return null;
}

function describe(m) {
  const lines = [];
  if (m.russian && m.name && m.russian !== m.name) lines.push(m.name);
  if (m.score && m.score.value) lines.push(`★ ${m.score.value} (голосов: ${m.score.votes || 0})`);
  if (Array.isArray(m.synonyms) && m.synonyms.length) lines.push('Также: ' + m.synonyms.join(' / '));
  if (m.description) lines.push('', m.description);
  return lines.join('\n').trim() || null;
}

globalThis.source = {
  async browse({ query, page }) {
    if (query && query.trim()) {
      // Поиск сайт отдаёт одним списком, без страниц.
      if (page > 0) return { items: [], hasMore: false };
      await throttle();
      const res = await http.postForm(BASE + '/manga/search/', {
        q: query.trim(),
        type: 'manga',
        _xfToken: '',
        _xfRequestUri: '/manga/',
        _xfNoRedirect: '1',
        _xfResponseType: 'json',
      }, { 'X-Requested-With': 'XMLHttpRequest', 'X-Ajax-Referer': BASE + '/manga/' });
      if (!res.ok) throw new HttpError(res.status, BASE + '/manga/search/');
      return parseSearch(res.json().templateHtml || '');
    }

    await throttle();
    const params = { order_by: 'popular' };
    // Сайт сам умеет скрывать 18+ — иначе в «популярном» почти ничего не остаётся.
    if (!env.showAdult) params.status = 'no18plus';
    if (page > 0) params.page = page + 1;
    const url = `${BASE}/manga/?${buildQuery(params)}`;
    const res = await http.get(url);
    if (!res.ok) throw new HttpError(res.status, url);
    return parseCatalog(res.body);
  },

  async details({ id }) {
    const m = (await api(`/${id}/`)).manga;
    const tags = [];
    if (KINDS[m.kind]) tags.push(KINDS[m.kind]);
    if (m.content_rating && m.content_rating !== 'no') tags.push(m.content_rating.replace('_plus', '+'));
    for (const g of m.genres || []) if (g && g.name) tags.push(g.name);

    return {
      title: m.russian || m.name,
      cover: m.cover ? m.cover.preview : null,
      description: describe(m),
      authors: (m.authors || []).map(a => a.name).filter(Boolean),
      status: statusOf(m),
      tags,
    };
  },

  async chapters({ id }) {
    const list = (await api(`/${id}/chapters`)).chapters || [];
    return list
      .filter(c => c.is_readable !== false)
      .map(c => {
        const number = parseFloat(String(c.number).replace(',', '.'));
        return {
          id: String(c.id),
          number: isNaN(number) ? null : number,
          volume: c.volume ? String(c.volume) : null,
          title: c.title || null,
          lang: 'ru',
          scanlator: null,
          date: c.publish_date ? c.publish_date * 1000 : null,
        };
      });
  },

  async pages({ id, mangaId }) {
    const chapter = (await api(`/${mangaId}/chapters/${id}`)).chapter;
    return (chapter.pages || [])
      .slice()
      .sort((a, b) => (a.page || 0) - (b.page || 0))
      .map(p => p.url);
  },
};
