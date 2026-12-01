# Источники логотипов (gen/logos/src, только данные; ничего оттуда не исполняется)

Все логотипы — торговые марки / авторские работы их владельцев. Используются как моно-силуэты для иконок
приложений (номинативное использование: иконка обозначает именно это приложение). Лицензия самого пака
(CC BY-NC-SA 4.0) на сами бренды не распространяется.

| ключ | файл в src/ | источник | лицензия / примечание |
|---|---|---|---|
| yandexmusic | yandexmusic_official.svg (старый yandexmusic.svg — устарел, оставлен для истории) | music.yandex.ru, `<link rel=icon type=image/svg+xml>` → yastatic-net.ru/s3/music-frontend-static/music/v4.1745.1/favicon.svg, проверено 2026-11-24; форма 12-лучевой звезды совпадает с логотипом, присланным владельцем (in/…yandex-music-new.png); используется только контур звезды, плитка отброшена | ТМ ООО «Яндекс»; актуальный знак после ребрендинга 12.2023 |
| worldoftanks | wot_pinned.svg | worldoftanks.eu, `<link rel=mask-icon>` (eu-wotp.wgcdn.co/.../safari-pinned-16x16.svg); для сравнения wot_touch.png | ТМ Wargaming; официальный моно-значок сайта |
| dolphinanty | dolphinanty_logo.svg (+ dolphinanty_fav.png) | dolphin-anty.com/wp-content/themes/dolphin/assets/img/logo-anty.svg, значок слева | ТМ Dolphin Anty; логотип с официального сайта |
| pionex | pionex_g.png | favicon pionex.com (apple-touch-icon 180 px, получен через google s2/favicons; прямой запрос к pionex.com закрыт Cloudflare 403) | ТМ Pionex; растр 180 px, трассирован potrace |
| edrawmind | edrawmind_sq.svg | neveragain.allstatics.com/2019/assets/icon/logo/edraw-mindmaster-square.svg (с edrawsoft.com/edrawmind) | ТМ Wondershare EdrawMind |
| anilibria | anilibria.png | github.com/anilibria/anilibria-winmaclinux, anilibria.iconset/icon_512x512.png | репозиторий GPL-3.0; логотип AniLibria — ТМ проекта |
| anilibrix | anilibrix.svg (+ anilibrix_256.png) | github.com/pavloniym/anilibrix, build/icons/app/anilibria.svg | репозиторий MIT; подпись «ANILIBRIA.TV» отброшена |
| taiga | taiga.png | github.com/erengy/taiga, src/resources/icons/taiga.png | репозиторий GPL-3.0; иконка проекта |
| wemod | wemod_logo.svg | wemod.com/static/images/wemod-logo-flat-*.svg (белый плоский логотип с официального сайта) | ТМ WeMod |
| gearup | gearup_icon.png | gearupbooster.com/res/homepage/img/icon-GearUP_*.png (72 px; логотип сайта) | ТМ GearUP Booster; растр 72 px — края сглажены (soft) |
| r2modman | r2_a.png | github.com/ebkr/r2modmanPlus, src/assets/icon/256x256.png (НЕ linux-512x512.png/favicon: там дефолтный логотип Quasar) | r2modman — MIT (код); иконка проекта |
| ds4windows | ds4windows.ico | github.com/schmaldeo/DS4Windows (актуальный форк Ryochan7), DS4Windows/Resources/DS4W.ico, кадр 256 | GPL-3.0 (код); иконка проекта |
| wintoys | wintoys_icon.png | иконка из Microsoft Store (apps.microsoft.com/detail/9p8ltpgcbzxd, store-images.s-microsoft.com, 512 px) | ТМ автора Wintoys; закрытый код |
| eartrumpet | eartrumpet.png | github.com/File-New-Project/EarTrumpet, EarTrumpet.Package/Assets/Square44x44Logo.targetsize-256.png | GitHub API: лицензия NOASSERTION (нестандартный текст LICENSE — проверить вручную); иконка проекта — ТМ EarTrumpet |
| files | si_files.svg | Simple Icons (cdn.jsdelivr.net/npm/simple-icons@latest/icons/files.svg) | CC0 (Simple Icons); ТМ Files Community |
| todo | todo.svg | Wikimedia Commons, «File:Microsoft To-Do icon.svg» | ТМ Microsoft; на Commons как простая геометрия |
| start11 | start11_v3.png | stardock.com/products/start11/images/top/s11-v3-icon-version.png (взяты только две стрелки, без плитки и бейджа «3.0») | ТМ Stardock |
| forcedeleter | wfd_icon.png | wisecleaner.com/static/img/product/wise-force-deleter/wiseforcedeleter_icon.png | ТМ WiseCleaner |
| craft | craft_g.png | favicon craft.do (192 px, google s2/favicons; craft.do/favicon.ico только 48 px) | ТМ Craft Docs |
| standardnotes | standardnotes_full.svg | github.com/standardnotes/app, packages/icons/src/Icons/ic-sn-logo-full.svg (взят только знак — 3 первых контура, без надписи) | AGPL-3.0 (код); знак — ТМ Standard Notes |
| redragon | si_redragon.svg | Simple Icons (icons/redragon.svg) | CC0 (Simple Icons); ТМ Redragon |
| afterburner | msi_af-icon.png | MSI, страница Afterburner (web.archive.org/web/20250103073230/https://www.msi.com/Landing/afterburner/graphics-cards → storage-asset.msi.com/event/2020/vga/AfterburnerNew/images2/af-icon.png) | ТМ MSI; значок «самолёт в треугольнике» |

## Отклонено (файлы оставлены в src/ для истории)

| ключ | почему |
|---|---|
| nucleus | иконка — атом из переплетающихся зелёных орбит с полутоновой «глубиной»; в моно превращается в кашу уже на 96 px (оверлап держится только на оттенках) |
| nekobox | иконка NekoBox — иллюстрация (девочка-кошка в коробке) с градиентами; в силуэт/контур не сводится, на 32 px пятно |
| logicapture | официального значка Logitech Capture получить не удалось (на сайте только общий логотип Logitech, в Commons/GitHub нет) |
| chatgpt | Simple Icons «openai» — это узел; как просил владелец, пропущено |
| dolphin (SI) | Simple Icons «dolphin» — эмулятор Dolphin, а не Dolphin Anty — не использован |

## Партия 2 (бывшие PACK_SKIP)

Файлы — в `src/`, только как данные; `fav_*.png` — иконки сайтов (Google s2/favicons, 144–256 px), оригинальные адреса — см. домен в таблице.

| ключ | файл | откуда | лицензия/примечание |
|---|---|---|---|
| plex | fav_plex.png | favicon plex.tv (256 px), взят только шеврон | ТМ Plex |
| capcut | cm_capcut.svg | Wikimedia Commons, «File:Capcut-icon.svg» | ТМ ByteDance; на Commons как простая геометрия |
| r6siege | fav_r6siege.png | favicon rainbow6.ubisoft.com | ТМ Ubisoft |
| rustgame | fav_rustgame.png | favicon rust.facepunch.com | ТМ Facepunch |
| warframe | fav_warframe.png | favicon warframe.com (Lotus) | ТМ Digital Extremes |
| thefinals | si_thefinals.svg | Simple Icons (icons/thefinals.svg) | CC0 (Simple Icons); ТМ Embark Studios |
| soundcloud | si_soundcloud.svg | Simple Icons | CC0; ТМ SoundCloud |
| arduino | si_arduino.svg | Simple Icons | CC0; ТМ Arduino |
| playnite | playnite_black.svg | github.com/JosefNemec/Playnite, media/playnite-logo-black.svg | MIT (код); знак — ТМ Playnite |
| hiddify | hiddify_logo.svg | github.com/hiddify/hiddify-app, assets/images/logo.svg | GPL-3.0 (код); знак — ТМ Hiddify |
| amnezia | amnezia_ctrl.svg | github.com/amnezia-vpn/amnezia-client, client/images/controls/amnezia.svg | GPL-3.0 (код); знак — ТМ Amnezia |
| sber | fav_sber.png | favicon sber.ru | ТМ ПАО Сбербанк |
| tbank | cm_tbank.svg | Wikimedia Commons, «File:T-Bank group logo.svg» | ТМ Т-Банк |
| ozon | fav_ozon.png | favicon ozon.ru | ТМ Ozon |
| wildberries | wb_touch.png | wildberries.ru/apple-touch-icon.png (192 px) | ТМ Wildberries |
| avito | fav_avito.png | favicon avito.ru (четыре точки) | ТМ Avito |
| rutube | cm_rutube_icon.svg | Wikimedia Commons, «File:Rutube icon.svg» | ТМ Rutube |
| vkmusic | fav_vkmusic.png | favicon music.vk.com | ТМ VK |
| yandexdisk | fav_yandexdisk.png | favicon disk.yandex.ru (96 px) | ТМ Яндекс |
| yabrowser | fav_yabrowser.png | favicon browser.yandex.ru | ТМ Яндекс |
| wps | fav_wps.png | favicon wps.com | ТМ Kingsoft |
| eset | fav_eset.png | favicon eset.com | ТМ ESET |
| happ | fav_happ.png | favicon happ.su | ТМ Happ |
| ableton | fav_ableton.png | favicon ableton.com | ТМ Ableton |
| moonlight | moonlight.svg | github.com/moonlight-stream/moonlight-qt, app/res/moonlight.svg | GPL-3.0 (код); знак — ТМ проекта |
| v2rayn | v2rayn.png | github.com/2dust/v2rayN, v2rayN.Desktop/v2rayN.png | GPL-3.0 (код) |
| outlinevpn | outline_icon.png | github.com/OutlineFoundation/outline-apps, client/resources/electron/icon.png | Apache-2.0 (код); знак — ТМ Outline/Jigsaw |
| clashverge | clashverge_284.png | github.com/clash-verge-rev/clash-verge-rev, src-tauri/icons/Square284x284Logo.png | GPL-3.0 (код) |
| worldofwarships | wows_167.png | worldofwarships.eu, apple_167.png (CDN wgcdn.co) | ТМ Wargaming |
| telemost | tm_180.png | telemost.yandex.ru apple-touch-icon-180 (yastatic.net) | ТМ Яндекс |
| aimp | aimp_180.png | aimp.ru/v2/theme/images/tile180.png (взят круглый знак, без подписи) | ТМ AIMP |
| parsec | fav_parsec.png | favicon parsec.app (взята только розовая рамка) | ТМ Parsec Cloud |

### Отклонено в партии 2

| ключ | почему |
|---|---|
| flstudio | апельсин-«клубника» в силуэте на 32 px — тёмное пятно без узнаваемых листьев |
| marvelrivals | favicon 48 px; жёлтая метка в моно превращается в абстрактную молнию |
| notepadpp | SI-хамелеон — тонкая графика, на 32 px кашица |
| vkvideo | красная плитка с «play» — в моно неотличима от обычной кнопки play |
| sunshine | завитки-«солнце» в силуэте — просто кольцо |
| hoyoplay | в моно остаётся простое кольцо без фирменного завитка |
| warthunder | самолёт + ромб — на 32 px слипаются |
| gosuslugi | favicon 64 px; полосы флага в моно пропадают |
| kaspersky | есть только favicon 16 px и словесный знак SI; Commons ограничил запросы (429) |
| overwatch | favicon 31 px — мало для чистой трассировки (Commons 429) |
| apex | SI/Commons — только словесный логотип; favicon — EA |
| cod, gta5, genshin, starrail, zzz, destiny2, diablo4, wow, hearthstone, poe, forza, tarkov, terraria, stardew, geometrydash, amongus, lethalcompany, eldenring, deadlock, mpchc, potplayer, handbrake, drweb | нет эмблемы в нужном качестве (словесные знаки, арт персонажей, цветные иллюстрации или favicon ≤64 px) |

## Аудит актуальности логотипов (2026-11-24)

Обновлено (старый → актуальный):

| ключ | файл в src/ | источник (дата проверки 2026-11-24) | заметки |
|---|---|---|---|
| yandexmusic | yandexmusic_official.svg | см. таблицу выше (music.yandex.ru favicon.svg) | было: старая круглая нота 2016 г. |
| max | max_fav.svg | max.ru/favicon.svg (официальный сайт мессенджера MAX); для сравнения max_touch.png | было: Simple Icons `max` — это НЕ мессенджер MAX (две окружности «8», HBO Max); моно = альфа-силуэт кольца-пузыря с хвостиком |
| docker | docker_mark_2026.svg | docker.com/app/uploads/brand/logo/docker-mark-ether.svg (ссылка из страницы docker.com); новая айдентика Docker 19–20.11.2026 (Commons «File:Docker logo 2026.svg») | было: Simple Icons `docker` (кит с контейнерами, до ребрендинга) |
| visualstudio | vs2026.svg | Wikimedia Commons «File:Visual Studio Icon 2026.svg» (иконка Visual Studio 2026, релиз 11.2025; тот же файл — в инфобоксе en.wikipedia «Visual Studio») | было: SI `visualstudio` (иконка 2019–2022) |
| word, excel, powerpoint, onenote, outlook, teams, onedrive | ms25_<имя>.svg | Wikimedia Commons: «Microsoft Office Word/Excel/PowerPoint (2025–present).svg», «Microsoft OneNote Icon (2025 - present).svg», «Microsoft Outlook Icon (2025–present).svg», «Microsoft Office Teams (2025–present).svg», «Microsoft OneDrive Icon (2025 - present).svg»; новые иконки Microsoft 365 («icons for the AI era», techcommunity.microsoft.com, 16.10.2025) | было: SI `microsoft*` (иконки 2018–2019). Моно: силуэт + плашка с буквой (буква вырезана, зазор вокруг плашки) + тонкие линии слоёв по градиентам (logos_build.py `_layered`) |

Проверено и подтверждено актуальным (без изменений): Яндекс Браузер, Яндекс Диск, Телемост, Rutube (favicon rutube v3), Сбер, Т-Банк (знак «щит T»), Ozon, Wildberries, Avito, VK, VK Музыка, Кинопоиск (знак 2021), Telegram, Discord, Chrome (2022), Firefox (2019), Edge, Opera / Opera GX (SVG «Opera 2026 icon» на Commons — та же форма «O»), Spotify, Steam, Epic, Battle.net, Ubisoft, EA, NVIDIA, JetBrains и все IDE (resources.jetbrains.com, квадраты PC/IJ/WS/RD/CL/DG), VS Code, Notion, Figma, Slack, Zoom, CapCut, OBS, WhatsApp, Viber, Signal, Cursor, Claude/ChatGPT/Perplexity/DeepSeek/Gemini, Windows Terminal и остальные Simple Icons (все 147 slug сверены с simple-icons@16.38.1 — совпадают).
Не обновлено: Apple Music (ребрендинг 21.10.2026: чёрно-белая иконка, нота осталась; векторного источника нет, силуэт ноты прежний).

## VPN / прокси-клиенты (2026-11-24, пак 2.6.0)

Все источники проверены в день добавления; у каждого клиента есть сборка под Windows. Моно-рецепты — `logos_build.py`, batch 4.

| ключ | файл в src/ | источник | exe / имя ярлыка | заметки |
|---|---|---|---|---|
| v2raytun | v2raytun_setup.png | иконка RT_ICON из официального установщика `v2RayTun-windows-x64-v3.9.13.exe` (github.com/LXST-CODE/v2RayTun, релиз windows-v3.9.13, 07.2026): чёрный круг с курсивным «V2»; совпадает с аватаром t.me/v2raytun и иконкой Google Play. Favicon сайта v2raytun.com («V2R» на плитке) отличается — не взят | v2RayTun.exe (Inno Setup, Flutter) | круг с вырезанным «V2» |
| throne | throne_256.png | github.com/throneproj/Throne, res/Throne.ico (256 px) | Throne.exe | наследник Nekoray; три «горы» разделены линиями слоёв |
| flclash | flclash.png | github.com/chen08209/FlClash, assets/images/icon.png (= windows/runner/resources/app_icon.ico) | FlClash.exe | силуэт трёх плашек |
| karing | karing_256.png | github.com/KaringX/karing, assets/images/app_icon_256.png | karing.exe | плитка с вырезанной «цепочкой» |
| clashparty | clashparty.png | github.com/mihomo-party-org/clash-party (бывший Mihomo Party), resources/icon.png | Clash Party.exe, AUMID party.mihomo.app | тёмный кот + пузырь; плитка отброшена; имя `mihomo` перенесено с clashverge сюда |
| nyanpasu | nyanpasu.svg | github.com/libnyanpasu/clash-nyanpasu, frontend/nyanpasu/src/assets/image/logo.svg | Clash Nyanpasu.exe, id moe.elaina.clash.nyanpasu | силуэт кота, глаза/рот вырезаны |
| guiforclash | guiforclash.png | github.com/GUI-for-Cores/GUI.for.Clash, build/appicon.png | GUI.for.Clash.exe (Wails) | силуэт, глаза вырезаны |
| guiforsingbox | guiforsingbox.png | github.com/GUI-for-Cores/GUI.for.SingBox, build/appicon.png | GUI.for.SingBox.exe | посылка: лента и рёбра граней вырезаны |
| invisibleman | invisibleman_256.png | github.com/InvisibleManVPN/InvisibleMan-XRayClient, InvisibleMan-XRay/Assets/Icon.ico | Invisible Man XRay.exe | круг с вырезанным «человеком в шляпе» |
| shadowsocks | shadowsocks_256.png | github.com/shadowsocks/shadowsocks-windows (ветка v4), shadowsocks-csharp/shadowsocks.ico | Shadowsocks.exe | бумажный самолётик; проект не обновляется с 02.2022, но клиент остаётся стандартным |
| koalaclash | koalaclash_384.png | github.com/coolcoala/koala-clash, resources/icon.png (v1.6.1, 11.2026) | Koala Clash.exe, appId com.koala-clash | голова коалы серым; лист и плитка отброшены |
| clashforwindows | clashforwindows.png | оригинальный репозиторий Fndroid удалён (2023); иконка из продолжения github.com/Z-Siqi/Clash-for-Windows_Chinese, app/main/dist/electron/static/imgs/logo.png (тот же знак: тёмно-синий кот) | Clash for Windows.exe | устаревший (legacy) клиент |
| nekobox | nekobox.png (уже был) | иконка NekoBox/nekoray (девочка-кошка в коробке; тот же арт в github.com/qr243vbi/nekobox, res/public/icon.png) | nekobox.exe / nekoray.exe | было `cx:cat`; теперь силуэт логотипа: ушки отделены зазором, лицо/помпон вырезаны, рёбра коробки линиями |

Проверено без изменений (актуальны): Hiddify (assets/images/logo.svg идентичен загруженному; в app_icon.ico тот же знак «Hi»), Clash Verge (Square284x284Logo.png совпадает с dev; розовый круг с котом), v2rayN (v2rayN.Desktop/v2rayN.png совпадает), Amnezia (client/images/controls/amnezia.svg совпадает; в app.ico тот же знак в тёмном круге), Outline (client/resources/electron/icon.png совпадает), Happ (иконка happ.su — тот же «H» с косыми разрезами).

Не добавлены: **sing-box** (SagerNet) — это консольное ядро, у проекта нет GUI под Windows и логотипа в exe; **Furious** — репозиторий LorenEteval удалён (остался форк 0xinf0, без релизов под Windows), иконка — стандартная «ракета» Bootstrap Icons, не фирменный знак.

Yandex Music (2026-11-24, правка): моно-глиф теперь «кольцо + звезда» (звезда 72 %, лучи не касаются кольца), а не одна звезда — в мелких кадрах .ico у остальных иконок есть круглый контур, а у звезды его не было.

