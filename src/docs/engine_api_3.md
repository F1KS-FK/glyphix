# Glyphix 3.0 — API движка (Engine.ps1) для нового GUI

Движок подключается точкой: `. .\Engine.ps1` (Windows PowerShell 5.1, без модулей). Всё ниже — функции этого файла. Тяжёлое (сеть, отрисовка, применение) — в фоне
через `Start-EngineJob` (как и раньше); результаты — обычные объекты. Журнал — `Set-EngineLogHandler { param($m) ... }` (строки «Рисую Red: 12/40», «Скачиваю …»).
Спецификация операций перекраски: `docs/variants_spec.md`; эталон: `gen/variants.py`; контрольные значения: `gen/variants_golden.json`.

## 1. Что нового в модели

* **Вариант** = пак-основа (`base`) + список операций `ops`. Базовый вариант (`ops = []`) — сам скачанный пак. Остальные рисуются на ПК из иконок пака-основы и
  только для нужных приложений. Пак 2.x = вариант без операций с тем же id (`Get-Variant shadow` работает, даже если в каталоге такого id нет).
* **План** (`Get-AppPlan`) — одна запись на приложение вместо списка ярлыков: ярлыки (Пуск, панель задач, рабочий стол, общие) и плитки Start11 одного приложения собраны вместе.
* **Режимы по приложению**, отдельно для иконки и плитки: `apply` (применить) | `skip` (не трогать) | `restore` (вернуть родную). Плюс `Source` — взять иконку
  этого приложения из другого варианта. Хранятся в `state.json` → `AppOverrides`.
* **Избранное** — упорядоченный список id вариантов (`state.json` → `Favorites`).

Папки данных (`%LOCALAPPDATA%\Glyphix`): `catalog\variants.json`, `catalog\previews\<id>.jpg`, `variants\<id>\<ключ>\{icons,tiles,tiles_noname}\…` (кэш отрисовки),
`applied\<id варианта>\<icon>.<sha8>.ico` (копии, на которые смотрят ярлыки), `start11\<id варианта>\…` (плитки), `auto\<id варианта>\…` (автоиконки). Для 2.x-паков
id варианта = id пака, пути прежние.

## 2. Каталог вариантов

| Функция | Что делает |
|---|---|
| `Get-VariantCatalog [-Fallback]` | `{ Source: 'catalog'\|'fallback'; Updated; Sections[]; Variants[]; ById; BrandColors; BrandFlags }`. Секция: `{ Id; Title; Subtitle; Variants[] }`. Нет каталога / файл битый → запасной: каждый пак из `packs\index.json` = вариант без ops (одна секция «Паки»). Результат кэшируется по файлу. |
| `Get-Variant <id>` | Вариант: `{ Id; Title; Base; Ops[]; IsBase; UsesBrand; Preview; PreviewPath; Tags[]; SectionId; SectionTitle; Fallback }`. Нет в каталоге, но есть пак с таким id → вариант без ops. Нет совсем → `$null`. |
| `Get-VariantPreviewPath <id>` | Путь к JPEG-превью карточки (или `preview.png` пака), `$null` если файла нет. Добавляйте к карточке `Favorite` из `Get-Favorites`. |
| `Update-VariantCatalog [-BaseUrl] [-Index] [-NoPreviews]` | Качает `variants.json` (≤ 2 МБ) и превью (параллельно, JPEG-проверка). Те же повторы и зеркало jsDelivr, что у паков (jsDelivr на этом репозитории часто отвечает 403 — только запасной путь). Битый файл не принимается, более старый `updated` (отстающее зеркало) не заменяет локальный. Возвращает `{ Ok; Updated; Previews; Failed; Message }`, исключений не бросает. Вызывается из `Update-Packs` (результат — поле `Variants`), сбой каталога не делает `Update-Packs` неуспешным. |
| `Clear-VariantCache [-KeepKeys @{id=key}]` | Удаляет кэш отрисовки `variants\`; `Clear-PackCache` вызывает его, оставляя ключ применённого варианта. |

Если в `index.json` будет поле `variants_sha256`, каталог сверяется с ним. Варианты с неизвестной операцией (каталог новее приложения) пропускаются с записью в журнал.

## 3. Перекраска (C#, `GlyphixVariants`)

`Initialize-VariantsNative` компилирует один раз на процесс (мьютекс `Local\GlyphixVariantsCompile`, как у `Initialize-AutoNative`; ~5–8 с первый раз — прогрейте в фоне).

* **Ядро** (чистые байты RGBA, без System.Drawing/WPF; тестируется на Linux): `Recolor.Apply(rgba, Op[], tile, brandRgb)` — `gradient_map`, `brand_map` (min_l/max_l),
  `hue_rotate`, `saturate`, `brightness`, `contrast`, `gamma`, `mix`, `colorize`, `alpha`, `source:max`, `target: icons|tiles`; для плиток в конце A = 255. Ровно по спецификации
  (hue_rotate ±1). `Img.DecodePng/EncodePng/MakeIco/Resize` — чистый PNG (8/16 бит, типы 0/2/3/4/6), ICO (главный кадр = размер исходника, у паков 128 px; затем 64/48/40/32/24/20/16,
  усреднение по площади в предумноженном виде; для исходника 256 — 256 + …), `Batch` — параллельная отрисовка (до 8 потоков).
* **Слой кодеков JPEG** (`Codec`): на Windows — GDI+ (System.Drawing; декодирование JPEG/PNG → RGBA, JPEG q92). На Linux — заглушка (бросает NotSupported). Плитки `.png` в паках
  (допустимы) обрабатываются без кодека; выход плитки — того же формата, что вход.
* PowerShell-обёртки: `Invoke-VariantOps $rgba $ops 'icon'|'tile' '#RRGGBB'`, `ConvertTo-VariantOps $opsJson`, `Get-ClampedBrand '#111111' 0.38 0.85`.

## 4. Вариант как пак

`Resolve-VariantPack -VariantId <id> [-IconIds @(…)] [-Parts @('icons')] [-OnProgress { param($done,$total) }] [-NoSync]`

Возвращает объект, совместимый с конвейером применения (как элемент `Get-Packs`): `Id` (= id варианта), `Name`, `Version` (пака-основы), `Icons[]`
(`Id, Name, Group, IcoPath, PngPath, Names, Exes, TilePath, TileNoNamePath`), `Dir`, `Files`, `PartFiles`, `Ready`, `Synced` (повторно не обновляется), `Auto*` (из пака-основы), плюс
`BaseId`, `VariantId`, `Ops`, `CacheKey`, `Rendered` (сколько файлов нарисовано сейчас), `Failed[]` (`{ IconId; Kind; Error }`).

* Пак-основа качается через `Sync-PackForApply` (нет сети — работает из кэша; `-NoSync` — без сети вообще).
* `ops = []` → объект — сам пак (`Id` заменён на id варианта), ничего не рисуется.
* Иначе рисуются **только** `-IconIds` (по умолчанию все) и **только** части `-Parts`: `icons` (PNG + ICO), `png` (только PNG для превью), `tiles`, `noname`; `-Parts @()` — только описание
  (для сопоставления по именам). Параллельно; `-OnProgress` вызывается из вызывающего потока.
* Ключ кэша `CacheKey` = `sha256(версия отрисовки | пак-основа, версия, хэш pack.json | канонический JSON ops | хэш таблицы brand_colors, если ops используют {brand})[0..7]`.
  Файлы лежат в `variants\<id>\<ключ>\…`; тот же ключ — повторной отрисовки нет; обновился пак-основа или ops — новая папка (старые удаляет `Clear-VariantCache`).
* Бренд-варианты берут цвет из `brand_colors[iconId]`; для id без цвета — `mid` из auto.json пака, иначе `#7C5CFF`.
* **Автоиконки варианта**: к обычному результату автоиконки пака-основы (Stylize по auto.json) применяются операции варианта — иконке ops для icons, плитке (рисуется с качеством 100,
  потом перекрашивается и сохраняется q92) ops для tiles; `{brand}` = `mid` из auto.json. Ключ кэша автоиконки включает хэш ops (`Get-AutoVariantKey`); файлы — в `auto\<id варианта>\`.

## 5. План по приложениям

`Get-AppPlan -VariantId <id> [-Options @{…}] [-Shortcuts <список>] [-Candidates <список>] [-OnProgress]` → массив записей (по группе, затем по имени):

```
AppKey          'discord' | 'auto:<ключ имени>' (приложение без иконки в паке)
Name, IconId, Group, Rank, Auto
Variant         откуда иконка: Source или запрошенный вариант
Source          id варианта-источника (переопределение) или $null;  SourceMissing — у источника нет такой иконки
Before          IconLocation исходной иконки (из бэкапа, если мы её меняли); BeforeKind native|other; BeforeTarget — цель ярлыка (чтобы получить иконку оболочкой)
After           PNG новой иконки (при Render — уже нарисован);  AfterReady;  AfterTile / AfterTileReady
Locations       [ { Code; Label; Count } ], Code: Start, Taskbar, Desktop, CommonStart, CommonDesktop, Start11Tile (в этом порядке)
ShortcutCount, TileCount, Shortcuts[] (элементы Get-Matches), Tiles[] (элементы Get-Start11Matches)
IconState       native | ours:<id варианта> | other      (по папке applied\<id>\ / auto\<id>\; other — своя иконка не из папки приложения или наша изменена кем-то)
TileState       то же по значению CustomTiles (start11\<id>\)
IsCurrent       всё уже стоит из Variant
IconMode, TileMode   apply | skip | restore
```

`-Options`: `AllUsers`, `Tiles` (по умолчанию — есть Start11), `NoName`, `Auto` (по умолчанию — из настроек; нужен auto.json в паке), `Render` (рисовать PNG превью, по умолчанию да), `Sync` (докачать пак-основу).

Группировка: ярлыки и плитки с одной иконкой пака (или одним ключом имени у автоприложений) — одна запись. Пример: 5 ярлыков Discord + плитка = одна запись, 5 Locations-счётчиков.

## 6. Режимы, источник, избранное

* `Get-AppOverrides` → `{ <AppKey> = { Icon; Tile; Source } }` (только отличия от умолчания).
* `Set-AppOverride <AppKey> [-Icon apply|skip|restore] [-Tile …] [-Source <id>|'']` — меняет только заданное; всё по умолчанию → запись исчезает. Принимает и имена 2.x (Auto/Native/Off).
* Миграция 2.x: `AutoOverrides` (Native/Off) → `AppOverrides['auto:<ключ>']` один раз (флаг `AppOverridesMigrated`); прежний `Set-AutoOverride` пишет и туда, и в `AutoOverrides`.
* `Get-Favorites` → упорядоченный массив id; `Set-Favorite <id> <bool> [-Position n]` → новый список.
* `Get-AppliedVariantId` — применённый сейчас вариант (`state.json` → `Applied`: `PackId` (пак-основа), `VariantId`, `CacheKey`, …).

## 7. Применение и откат

* `Apply-Plan -VariantId <id> [-Plan …] [-Options …] [-RestartExplorer] [-NoReload] [-OnProgress]` — для `apply`: рисует нужное (по вариантам-источникам), применяет иконки (`Apply-Pack`) и плитки
  (`Apply-Start11Tiles`); для `restore`: возвращает родное из бэкапа (ярлыки и плитки); `skip` пропускает. Возвращает `{ Variant; Icons; Tiles; RestoredShortcuts; RestoredTiles; Skipped; Changed; Same; Failed; Rendered; RenderFailed }`.
  Ярлыки с источником получают иконку из `applied\<источник>\`, плитки — из `start11\<источник>\`.
* `Undo-Apps -AppKeys @('discord') [-Icon] [-Tile] [-NoReload] [-RestartExplorer]` — вернуть только эти приложения (без флагов — иконки и плитки). В записи бэкапа теперь хранится `AppKey`;
  записи до 3.0 находятся по плану (`-VariantId` или применённый). Остальной бэкап остаётся — потом полный `Undo-All` возвращает его. Общие ярлыки без прав администратора не трогаются (`CommonPending`).
  Возвращает `{ Restored; TilesRestored; Failed; CommonPending; Nothing; Hint }`. Низкоуровнево: `Restore-AppShortcuts -Paths …`, `Undo-Start11Tiles -Ids …`.
* Полный `Undo-All` / `Undo-Routed` / `Uninstall-App` — без изменений (Uninstall дополнительно убирает `variants\` и `catalog\`).
* Совместимость 2.x: `Get-Packs`, `Apply-Pack`, `Apply-Start11Tiles`, `Undo-*` работают как раньше; элементы могут нести `PackId` (иконка из другого варианта) и `ModeSet` (режимы уже учтены планом).

CLI (`Glyphix.ps1 -Cli`): `-Variants` (или `-List variants`) — каталог; `-List <вариант|пак>` — план; `-Apply <вариант|пак>`; `-UndoApp discord,telegram`; прежние `-Undo`, `-Update`, `-NoTiles` …

## 8. Плитки Start11 из закреплённых элементов

Start11 хранит закреплённые плитки в `HKCU\Software\Stardock\Start8\Start8.ini\GroupContents\<группа>` (`$PINNEDDEF$`, `GRP2001`…): значения `0`, `1`, … с данными `id|-1|3|1|…`.
id = текст до первого `|`; имя значения CustomTiles = id с `\` → `_`.

* `Get-PinnedTileIds` → `{ Id; TileName; Group; Index }` (пустые группы/значения, нечисловые имена и не-REG_SZ пропускаются); разбор — `ConvertFrom-PinnedData`.
* `Get-Start11Candidates` теперь добавляет **все** закреплённые id (`Source = 'pinned'`, `RawId`, `Pinned`); уже известные из Get-StartApps объединяются. Формы id: AUMID (`Telegram.TelegramDesktop`),
  `{KnownFolderId}\…\app.exe`, путь к `.lnk` (читается: имя, цель, AUMID — `Get-LnkInfo`), `Microsoft.AutoGenerated.{GUID}`, PWA `Chrome._crx_…`.
* Сопоставление: имя → exe → id (по `RawId`, с `\`) → цель `.lnk` (если это не wscript/cmd/powershell) → AUMID `.lnk`. Id, указывающий только на wscript/cmd/powershell, пропускается
  и пишется в журнал; `.lnk` через такой хост без AUMID сопоставляется только по имени и автоплиткой не становится.
* Закреплённый Glyphix (`…\User Pinned\StartMenu\Glyphix.lnk`, AUMID `F1KS.Glyphix`) получает плитку под ключом пути `.lnk` (и отдельно под `F1KS.Glyphix`, если он есть в Get-StartApps).
* Журнал: блок «Диагностика плитки Glyphix» (`Get-GlyphixTileDiagnostics`) — закреплённые id с glyph/wscript, записи Get-StartApps, AUMID ярлыков Glyphix, под какими id записана плитка.

## 9. Что проверено, а что нет

Тесты на Linux (`work/build/test_variants.ps1`, запускается из `test_engine.ps1`): все ops по golden-векторам (615 значений) и SHA-256 реальных PNG, каталог (скачивание, запасной вариант, битый/старый),
отрисовка и кэш, план и группировка, режимы и миграция, частичный откат, источник, избранное, GroupContents. **Только Windows, на Linux не запускалось**: слой кодеков GDI+ (JPEG плиток,
декодирование JPEG), `Get-LnkInfo` (WScript.Shell + IPropertyStore AUMID), автоплитки варианта (`RenderTile` → ops → JPEG), `Restore-AppShortcuts`/`Set-LinkIcon` на настоящих ярлыках,
`Get-S11SubKeyNames` на настоящем реестре, компиляция C# в Windows PowerShell 5.1 (код писался под C# 5).
