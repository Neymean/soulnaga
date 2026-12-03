# Расширения SoulNaga

Расширение — это JavaScript-файл, который учит приложение работать с конкретным сайтом.
Эта папка одновременно:
- вшита в приложение: расширения отсюда ставятся автоматически;
- служит **репозиторием**. Его можно добавить в приложении по ссылке на `index.json`, например
  `https://raw.githubusercontent.com/<user>/soulnaga/<branch>/extensions/index.json`.

## index.json

```json
{
  "name": "Название репозитория",
  "extensions": [
    {
      "id": "mysite",              // латиница, цифры, . _ -
      "name": "MySite",
      "version": 1,                // увеличивайте при каждом изменении — так приложение увидит обновление
      "lang": "ru",                // или "multi"
      "type": "manga",
      "nsfw": false,
      "description": "Короткое описание",
      "icon": "book",              // имя SF Symbol
      "script": "mysite/source.js",// путь относительно index.json
      "imageHeaders": { "Referer": "https://mysite.example/" }
    }
  ]
}
```

## Что должен объявить скрипт

```js
globalThis.source = {
  // query — строка или null (null = популярное), page — с 0
  async browse({ query, page }) {
    return { items: [{ id, title, cover }], hasMore: true };
  },
  // manga = { id, title, cover }
  async details(manga) {
    return { title, cover, description, authors: [], status: 'ongoing', tags: [] };
    // status: ongoing | completed | hiatus | cancelled
  },
  async chapters(manga) {
    return [{ id, number: 12.5, volume: '2', title, lang: 'ru', scanlator, date: 1700000000000 /* мс */ }];
  },
  // chapter = { id, mangaId, number }
  async pages(chapter) {
    return ['https://…/1.jpg', { url: 'https://…/2.jpg', headers: { Referer: '…' } }];
  },
};
```

### Аниме-расширение (`"type": "anime"`)

`browse` и `details` — такие же, а вместо глав и страниц:

```js
globalThis.source = {
  async browse({ query, page }) { /* … */ },
  async details(anime) { /* … */ },
  // anime = { id, title, cover }; порядок любой — приложение отсортирует по number
  async episodes(anime) {
    return [{ id, number: 1, title, thumbnail: 'https://…', duration: 1420 /* сек */, date: 1700000000000 }];
  },
  // episode = { id, animeId, number }
  async streams(episode) {
    return {
      streams: [{ url: 'https://…/master.m3u8', quality: '1080p', headers: { Referer: '…' } }],
      opening: { start: 5, stop: 95 },   // необязательно: кнопка «Пропустить опенинг»
      ending: null,
    };
    // можно вернуть просто массив потоков
    // необязательно — выбор озвучки/субтитров в плеере:
    //   variants: [{ id, title }], variant: 'id выбранного',
    //   subtitles: 'https://…/subs.vtt'   (WebVTT, приложение рисует их само)
    // при смене озвучки придёт episode.variant = id; episode.preferredVariant — название,
    // выбранное пользователем раньше (чтобы следующие серии шли с той же командой)
  },
};
```

Плеер — AVPlayer: HLS (`.m3u8`) и MP4. Страницы-встраивания (iframe-плееры) не подходят —
скрипт должен достать прямую ссылку на поток.

## Что доступно скрипту

| API | Описание |
|---|---|
| `http.request({ url, method, headers, body })` | Запрос. Возвращает `{ status, ok, url, headers, body, json() }` |
| `http.get(url, headers)` | GET-запрос |
| `http.getJSON(url, headers)` | GET с разбором JSON; при статусе не 2xx бросает ошибку |
| `http.postJSON(url, body, headers)` | POST с JSON (подходит для GraphQL) |
| `http.postForm(url, fields, headers)` | POST формы (`application/x-www-form-urlencoded`) |
| `html.select(htmlString, 'css')` | Список элементов: `.text`, `.html`, `.attr(name)`, `.select()`, `.selectFirst()` |
| `html.selectFirst(htmlString, 'css')` | Первый элемент или `null` |
| `html.parse(htmlString)` | Документ с методами `select` / `selectFirst` |
| `sleep(ms)` | Пауза (для ограничения частоты запросов) |
| `buildQuery({ a: 1, 'b[]': ['x', 'y'] })` | Собирает строку запроса `a=1&b%5B%5D=x&b%5B%5D=y` |
| `loginURL` в манифесте | Страница входа: в приложении появится кнопка «Войти», cookie подставляются в запросы автоматически |
| `env` | Настройки пользователя: `languages`, `showAdult`, `dataSaver`, `appVersion` |
| `console.log(...)` | Пишет в лог Xcode |

Скрипт работает в изолированной среде JavaScriptCore. У него нет доступа к файлам, DOM, `fetch` и `setTimeout`. Сеть доступна только через `http`, разбор HTML — через `html` (SwiftSoup, CSS-селекторы как в Jsoup).
Ошибку можно бросить обычным `throw new Error('текст')`, и пользователь увидит этот текст.

## Проверка

Чтобы расширение проверялось на CI, добавьте тест в `Tests/` по образцу `MangaDexExtensionTests.swift`:
скрипт запускается на заранее сохранённых ответах сервера, без сети.
