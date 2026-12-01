# logos_apply: как подключить настоящие логотипы (применяет контроллер после окончания сборки)

Новые файлы уже лежат: `gen/logos.py` (LOGOS = {id: [shadow.F ...]}), `gen/logos/glyphs/*.json` (данные),
`gen/logos_build.py` (пересборка из `gen/logos/src`), `gen/logos_sheet.py` (проверочный лист), `gen/logos/SOURCES.md`.
Источник глифа в apps.py получает новый префикс `lg:`.

## 1. gen/build_packs.py

```diff
 import shadow as sh, styles
 from apps import APPS
 from custom_glyphs import CUSTOM
+from logos import LOGOS
@@ def glyph(src):
     if kind == 'cx': return CUSTOM[key]
+    if kind == 'lg': return LOGOS[key]
     if kind == 'si': return [sh.F(sh.si_path(key))]
```

(build_repo.py/preview.py `glyph()` не используют — править не надо; если где-то ещё копия resolver'а — добавить тот же `lg`.)

## 2. gen/apps.py — заменить источник глифа (только третий аргумент)

| id | было | станет |
|---|---|---|
| yandexmusic | g:music_phones | lg:yandexmusic |
| worldoftanks | cx:tank | lg:worldoftanks |
| dolphinanty | cx:dolphin | lg:dolphinanty |
| pionex | g:pionex | lg:pionex |
| edrawmind | g:edrawmind | lg:edrawmind |
| anilibria | g:anime2 | lg:anilibria |
| anilibrix | g:anime | lg:anilibrix |
| taiga | cx:taiga | lg:taiga |
| wemod | cx:wemod | lg:wemod |
| gearup | cx:gearup | lg:gearup |
| r2modman | cx:mod | lg:r2modman |
| ds4windows | cx:gamepad | lg:ds4windows |
| afterburner | cx:afterburner | lg:afterburner |
| wintoys | cx:wintoys | lg:wintoys |
| eartrumpet | cx:volume | lg:eartrumpet |
| files | cx:files | lg:files |
| todo | cx:todo | lg:todo |
| start11 | cx:start | lg:start11 |
| forcedeleter | cx:trashbolt | lg:forcedeleter |
| craft | cx:craft | lg:craft |
| standardnotes | cx:notes | lg:standardnotes |
| redragon | cx:mouse | lg:redragon |

Остаются как есть (настоящий логотип не получилось свести к чистому моно-глифу): `nekobox` (cx:cat),
`nucleus` (cx:coop), `logicapture` (cx:webcam), `chatgpt` (si:openai — узел, пропущено).

Скрипт-однострочник (после окончания сборки, из корня c109):

```
venv/bin/python - <<'E'
import re
m = dict(yandexmusic='yandexmusic', worldoftanks='worldoftanks', dolphinanty='dolphinanty', pionex='pionex', edrawmind='edrawmind',
         anilibria='anilibria', anilibrix='anilibrix', taiga='taiga', wemod='wemod', gearup='gearup', r2modman='r2modman',
         ds4windows='ds4windows', afterburner='afterburner', wintoys='wintoys', eartrumpet='eartrumpet', files='files', todo='todo',
         start11='start11', forcedeleter='forcedeleter', craft='craft', standardnotes='standardnotes', redragon='redragon')
p = 'gen/apps.py'; s = open(p, encoding='utf-8').read()
for k, v in m.items():
    s, n = re.subn(rf"(app\('{k}', '[^']*', )'[a-z]+:[a-z0-9_]+'", rf"\1'lg:{v}'", s); assert n == 1, k
open(p, 'w', encoding='utf-8').write(s)
E
```

## 3. После применения

* Пересобрать паки; проверить `venv/bin/python -I gen/logos_sheet.py` (лист → work/logos_sheet.png).
* Глифы нормированы в 24x24 с полем 1 ед. (как SI), fill-rule evenodd, слой 0 (без `h`/`s` элементов), поэтому годятся для всех стилей и плиток.
* Прежние `g:`/`cx:` глифы можно не удалять (nekobox, nucleus, logicapture всё ещё на `cx:`); неиспользуемые `g:anime`, `g:anime2`, `g:music_phones`,
  `g:pionex`, `g:edrawmind` и соответствующие `cx:` можно убрать позже.
* Лицензии/источники — `gen/logos/SOURCES.md`; перед публикацией пака добавить в README пака строку про торговые марки.
