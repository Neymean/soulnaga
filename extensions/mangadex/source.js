// MangaDex — официальное публичное API v5 (https://api.mangadex.org/docs/).
// Правила API: указывать MangaDex и группы-переводчики, не монетизировать контент, ~5 запросов/сек.

const API = 'https://api.mangadex.org';
const PAGE_SIZE = 30;
const MAX_WINDOW = 10000; // MangaDex не отдаёт выдачу дальше offset + limit > 10 000

function languages() {
  return Array.isArray(env.languages) ? env.languages : [];
}

function ratings() {
  return env.showAdult ? ['safe', 'suggestive', 'erotica'] : ['safe', 'suggestive'];
}

// Локализованные строки приходят как {"en": "..."}; пустые — как [].
function isMap(value) {
  return value && typeof value === 'object' && !Array.isArray(value);
}

function best(map, langs) {
  if (!isMap(map)) return null;
  for (const lang of langs.concat(['en'])) {
    if (map[lang]) return map[lang];
  }
  for (const key of Object.keys(map).sort()) {
    if (map[key]) return map[key];
  }
  return null;
}

// Для каждого языка по приоритету: основной заголовок, потом альтернативные
// (русское название обычно лежит в altTitles).
function titleOf(attrs, langs) {
  for (const lang of langs) {
    if (isMap(attrs.title) && attrs.title[lang]) return attrs.title[lang];
    for (const alt of attrs.altTitles || []) {
      if (isMap(alt) && alt[lang]) return alt[lang];
    }
  }
  return best(attrs.title, langs) || 'Без названия';
}

function coverOf(manga) {
  const rel = (manga.relationships || []).find(r => r.type === 'cover_art');
  const file = rel && rel.attributes && rel.attributes.fileName;
  return file ? `https://uploads.mangadex.org/covers/${manga.id}/${file}.256.jpg` : null;
}

function toItem(manga) {
  return { id: manga.id, title: titleOf(manga.attributes, languages()), cover: coverOf(manga) };
}

function toChapter(c) {
  const a = c.attributes;
  if (a.externalUrl) return null; // глава только на внешнем сайте
  if (a.pages === 0) return null;
  const number = a.chapter != null ? parseFloat(String(a.chapter).replace(',', '.')) : NaN;
  const group = (c.relationships || []).find(r => r.type === 'scanlation_group');
  const date = a.publishAt ? Date.parse(a.publishAt) : NaN;
  return {
    id: c.id,
    number: isNaN(number) ? null : number,
    volume: a.volume ? String(a.volume) : null,
    title: a.title || null,
    lang: a.translatedLanguage || null,
    scanlator: group && group.attributes ? group.attributes.name : null,
    date: isNaN(date) ? null : date,
  };
}

globalThis.source = {
  async browse({ query, page }) {
    const params = {
      limit: PAGE_SIZE,
      offset: page * PAGE_SIZE,
      'includes[]': ['cover_art'],
      'contentRating[]': ratings(),
      'availableTranslatedLanguage[]': languages(),
    };
    if (query && query.trim()) {
      params.title = query.trim();
      params['order[relevance]'] = 'desc';
    } else {
      params['order[followedCount]'] = 'desc';
    }
    const res = await http.getJSON(`${API}/manga?${buildQuery(params)}`);
    const loaded = res.offset + res.data.length;
    return {
      items: res.data.map(toItem),
      hasMore: res.data.length > 0 && loaded < res.total && loaded + PAGE_SIZE <= MAX_WINDOW,
    };
  },

  async details({ id }) {
    const query = buildQuery({ 'includes[]': ['cover_art', 'author', 'artist'] });
    const res = await http.getJSON(`${API}/manga/${id}?${query}`);
    const manga = res.data;
    const langs = languages();

    const people = [];
    for (const r of manga.relationships || []) {
      const name = r.attributes && r.attributes.name;
      if ((r.type === 'author' || r.type === 'artist') && name && !people.includes(name)) people.push(name);
    }

    return {
      title: titleOf(manga.attributes, langs),
      cover: coverOf(manga),
      description: best(manga.attributes.description, langs),
      authors: people,
      status: manga.attributes.status || null,
      tags: (manga.attributes.tags || []).map(t => best(t.attributes.name, langs)).filter(Boolean),
    };
  },

  async chapters({ id }) {
    const result = [];
    const limit = 500;
    let offset = 0;
    while (true) {
      const params = {
        limit,
        offset,
        'includes[]': ['scanlation_group'],
        'order[volume]': 'desc',
        'order[chapter]': 'desc',
        'translatedLanguage[]': languages(),
        'contentRating[]': ['safe', 'suggestive', 'erotica', 'pornographic'],
      };
      const res = await http.getJSON(`${API}/manga/${id}/feed?${buildQuery(params)}`);
      for (const c of res.data) {
        const chapter = toChapter(c);
        if (chapter) result.push(chapter);
      }
      offset += res.data.length;
      if (res.data.length === 0 || offset >= res.total || offset + limit > MAX_WINDOW) break;
    }
    return result;
  },

  async pages({ id }) {
    const res = await http.getJSON(`${API}/at-home/server/${id}`);
    const saver = !!env.dataSaver;
    const folder = saver ? 'data-saver' : 'data';
    const files = saver ? res.chapter.dataSaver : res.chapter.data;
    return files.map(file => `${res.baseUrl}/${folder}/${res.chapter.hash}/${file}`);
  },
};
