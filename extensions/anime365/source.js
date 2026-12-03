// Anime365 (smotret-anime) — огромная база аниме с озвучками и субтитрами, видео на своих серверах.
// Каталог открыт всем, а видео API отдаёт только после входа в аккаунт Anime365
// (в приложении: экран источника → кнопка «Войти»).

// Сайт переехал на .com: старый домен .ru отдаёт заглушку «Адрес сайта изменился» вместо картинок.
const BASE = 'https://smotret-anime.com';
const API = BASE + '/api';
const PAGE_SIZE = 24;

const KIND = { voice: 'Озвучка', sub: 'Субтитры', raw: 'Оригинал' };
const LANG = { ru: 'RU', en: 'EN', ja: 'JA' };

function titleOf(s) {
  const t = s.titles || {};
  return t.ru || t.romaji || t.en || s.title || 'Без названия';
}

/** Старые ссылки smotret-anime.ru / anime365.ru → актуальный домен. */
function fixHost(url) {
  if (!url) return null;
  return String(url).replace(/^https?:\/\/(www\.)?(smotret-anime\.ru|anime365\.ru)/, BASE);
}

function toItem(s) {
  return { id: String(s.id), title: titleOf(s), cover: fixHost(s.posterUrlSmall || s.posterUrl) };
}

async function api(path) {
  const res = await http.request({ url: API + path, headers: { Accept: 'application/json' } });
  let body = null;
  try { body = res.json(); } catch (e) { /* не JSON */ }
  if (body && body.error) {
    if (body.error.code === 403) {
      throw new Error('Войдите в аккаунт Anime365: откройте источник Anime365 и нажмите «Войти» (значок человечка).');
    }
    throw new Error('Anime365: ' + (body.error.message || 'ошибка ' + body.error.code));
  }
  if (!res.ok || !body) throw new HttpError(res.status, API + path);
  return body.data;
}

/** Подпись варианта: «Озвучка RU · AniLibria» */
function variantTitle(t) {
  const kind = KIND[t.typeKind] || t.typeKind || 'Вариант';
  const lang = LANG[t.typeLang] || (t.typeLang || '').toUpperCase();
  const authors = t.authorsSummary || (t.authorsList || []).join(', ') || 'без автора';
  return `${kind}${lang ? ' ' + lang : ''} · ${authors}`;
}

/** Чем меньше — тем выше в списке: русская озвучка, русские субтитры, английские, оригинал. */
function rank(t) {
  const lang = t.typeLang === 'ru' ? 0 : t.typeLang === 'en' ? 2 : 4;
  const kind = t.typeKind === 'voice' ? 0 : t.typeKind === 'sub' ? 1 : 2;
  return lang + kind;
}

function sortTranslations(list) {
  return list
    .filter(t => t.isActive !== 0)
    .sort((a, b) => rank(a) - rank(b) || (b.priority || 0) - (a.priority || 0));
}

function pickTranslation(sorted, variant, preferred) {
  if (variant) {
    const exact = sorted.find(t => String(t.id) === String(variant));
    if (exact) return exact;
  }
  if (preferred) {
    const byTitle = sorted.find(t => variantTitle(t) === preferred);
    if (byTitle) return byTitle;
    // та же команда, но, например, другой язык подписи
    const authors = preferred.split(' · ').slice(1).join(' · ');
    const byAuthors = authors && sorted.find(t => (t.authorsSummary || '') === authors);
    if (byAuthors) return byAuthors;
  }
  return sorted[0];
}

globalThis.source = {
  async browse({ query, page }) {
    const params = {
      limit: PAGE_SIZE,
      offset: page * PAGE_SIZE,
      fields: 'id,title,titles,posterUrl,posterUrlSmall,isHentai',
    };
    if (query && query.trim()) params.query = query.trim();
    const list = await api('/series?' + buildQuery(params));
    return {
      items: list.filter(s => env.showAdult || !s.isHentai).map(toItem),
      hasMore: list.length === PAGE_SIZE,
    };
  },

  async details({ id }) {
    const s = await api(`/series/${id}`);
    const tags = [];
    if (s.typeTitle) tags.push(s.typeTitle);
    if (s.season) tags.push(s.season);
    else if (s.year) tags.push(String(s.year));
    if (s.myAnimeListScore > 0) tags.push('MAL ★ ' + s.myAnimeListScore);
    for (const g of s.genres || []) if (g && g.title) tags.push(g.title);

    const descriptions = s.descriptions || [];
    let description = descriptions.length ? descriptions[0].value : '';
    const t = s.titles || {};
    const alt = t.romaji || t.en;
    if (alt && alt !== titleOf(s)) description = alt + '\n\n' + description;
    if (s.numberOfEpisodes > 0) description += `\n\nЭпизодов: ${s.numberOfEpisodes}`;

    return {
      title: titleOf(s),
      cover: fixHost(s.posterUrl || s.posterUrlSmall),
      description: description.trim() || null,
      authors: [],
      status: s.isAiring ? 'ongoing' : 'completed',
      tags,
    };
  },

  async episodes({ id }) {
    const s = await api(`/series/${id}?fields=id,episodes`);
    const active = (s.episodes || []).filter(e => e.isActive !== 0);
    // трейлеры прячем, если есть настоящие серии (иначе «Трейлер» встаёт как серия 1)
    const main = active.filter(e => e.episodeType !== 'preview');
    return (main.length ? main : active)
      .map(e => {
        const number = parseFloat(e.episodeInt);
        const label = e.episodeFull || '';
        // «ONA 1 серия», «Фильм» и т.п. — показываем, если это не просто «N серия»
        const plain = /^\d+(\.\d+)? серия$/.test(label);
        const date = e.firstUploadedDateTime ? Date.parse(e.firstUploadedDateTime.replace(' ', 'T') + '+03:00') : NaN;
        return {
          id: String(e.id),
          number: isNaN(number) ? null : number,
          title: e.episodeTitle || (plain ? null : label) || null,
          duration: null,
          date: isNaN(date) ? null : date,
        };
      });
  },

  async streams({ id, variant, preferredVariant }) {
    const episode = await api(`/episodes/${id}`);
    const sorted = sortTranslations(episode.translations || []);
    if (!sorted.length) throw new Error('Для этой серии пока нет переводов.');

    const chosen = pickTranslation(sorted, variant, preferredVariant);
    const embed = await api(`/translations/embed/${chosen.id}`);

    const streams = [];
    for (const s of embed.stream || []) {
      const url = (s.urls || [])[0];
      if (url) streams.push({ url, quality: s.height ? s.height + 'p' : 'Авто' });
    }
    if (!streams.length) throw new Error('Видео для этого перевода недоступно.');

    return {
      streams,
      variants: sorted.map(t => ({ id: String(t.id), title: variantTitle(t) })),
      variant: String(chosen.id),
      subtitles: chosen.typeKind === 'sub' ? fixHost(embed.subtitlesVttUrl) : null,
    };
  },
};
