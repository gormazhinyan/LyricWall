<div align="center">

<img src="docs/hero.png" alt="LyricWall" width="100%">

<br><br>

![macOS](https://img.shields.io/badge/macOS-14%2B-8A5CF6?style=flat-square&logo=apple&logoColor=white) ![Swift](https://img.shields.io/badge/Swift-5-F05138?style=flat-square&logo=swift&logoColor=white) ![Metal](https://img.shields.io/badge/Metal-24%20сцены-E0457B?style=flat-square) ![Processors](https://img.shields.io/badge/Apple%20Silicon%20%7C%20Intel-3B2A6B?style=flat-square) ![Languages](https://img.shields.io/badge/EN%20%7C%20RU-FF8A5C?style=flat-square)

**Текст песни в такт музыке и живые обои для рабочего стола и Touch Bar**

[English](README.md) · Русский

</div>

<br>

<div align="center"><img src="docs/demo.gif" alt="Строки песни рядом с обложкой" width="760"></div>

## Что умеет

LyricWall узнаёт текущую песню из Spotify или Apple Music, находит текст с таймингом и показывает его на рабочем столе. Обои, панель и Touch Bar берут цвета у обложки альбома.

<table>
<tr>
<td width="50%" valign="top">

### 🎤 Текст
46 стилей: обложка со строками как в Apple Music, караоке, неон, бумажные билеты, «рыбий глаз» и другие. Свет проходит по каждому слову, пока его поют.

</td>
<td width="50%" valign="top">

### 🌌 Обои
24 живые сцены на Metal. Реагируют на музыку, показывают погоду в твоём городе, а вместо них можно поставить своё видео.

</td>
</tr>
<tr>
<td valign="top">

### 🎹 Touch Bar
Текст на панели с эквалайзерами, фонами и жестами. Рисуется в отдельном потоке, поэтому не дёргается, даже когда рабочий стол занят.

</td>
<td valign="top">

### 🌙 Заставка и клипы
Текст или видео можно сделать заставкой. Ещё есть запись клипов по 15 секунд, вертикально или горизонтально.

</td>
</tr>
</table>

## Стили текста

<div align="center"><img src="docs/styles.gif" alt="Стили текста" width="860"></div>

## Touch Bar

<div align="center"><img src="docs/touchbar.gif" alt="Touch Bar" width="860"></div>

| Жест | Что делает |
|---|---|
| Тап | Пауза и продолжить |
| Двойной тап | 10 секунд назад или вперёд |
| Свайп | Следующий или предыдущий трек |
| Зажать и вести | Перемотка под пальцем |
| Два пальца вести | Громкость |
| Два пальца, тап | Сдвиг текста на 0,1 с |

## Обои

Двенадцать сцен из 24, все в цветах одной обложки:

<div align="center"><img src="docs/wallpapers.png" alt="Обои" width="860"></div>

## Панель управления

Нажми на значок ноты в строке меню. Миниатюры обоев рисуются в цветах текущей песни, а стили текста оживают при наведении.

<div align="center"><img src="docs/panel.png" alt="Панель управления" width="860"></div>

## Сборка

Нужны macOS 14 или новее и Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/gormazhinyan/LyricWall.git
cd LyricWall
./build.sh
open LyricWall.app
```

Чтобы одно приложение работало и на Apple Silicon, и на Intel, собери его командой `./build.sh universal`.

<details>
<summary><b>Разрешения</b></summary>

| Разрешение | Зачем |
|---|---|
| Автоматизация: Spotify, Music | Узнать песню и управлять плеером |
| Запись экрана и системного звука | Реакция на звук и запись клипов |
| Универсальный доступ | Только для Яндекс Музыки |

Без сертификата сборка подписывается временной подписью, и macOS может заново спрашивать разрешения после каждой сборки. Приложение не заверено Apple, поэтому другой Mac предупредит о неизвестном разработчике.

</details>

<details>
<summary><b>Совместимость</b></summary>

| | Состояние |
|---|---|
| macOS 15, Intel | Работает, проверено на MacBook Pro 2016 года. Официально Apple не поддерживает macOS 15 на этой модели |
| Apple Silicon | Собирается, на настоящем Mac пока не проверено |
| macOS 14 | Собирается, на настоящем Mac пока не проверено. Для записи клипов нужна macOS 15 |
| macOS 13 и старее | Не поддерживается |

На Mac без Touch Bar его настройки скрыты.

</details>

<details>
<summary><b>YouTube и Яндекс Музыка</b></summary>

Одно расширение для Chrome, Edge, Brave, Opera, Яндекс Браузера, других браузеров на Chromium и Firefox 140 или новее. Видео на YouTube можно ставить на паузу, перематывать и переключать с Touch Bar. YouTube Music в коде поддержан, но пока не проверен.

1. В LyricWall открой вкладку «Ещё» и нажми «Расширение для YouTube в браузере». В Finder откроется папка Browser Extension.
2. **Браузеры на Chromium:** открой `chrome://extensions`, включи «Режим разработчика», нажми «Загрузить распакованное расширение» и выбери эту папку. После перезапуска браузера расширение останется.
3. **Firefox:** открой `about:debugging#/runtime/this-firefox`, нажми «Загрузить временное дополнение» и выбери `manifest.json` из этой папки. Неподписанные дополнения Firefox удаляет при перезапуске, поэтому для постоянной установки нужна копия с подписью Mozilla.

Расширение общается только с LyricWall на этом же Mac, по адресу `127.0.0.1:47831`. Сайты этим адресом пользоваться не могут.

Для Яндекс Музыки открой вкладку «Ещё» и нажми «Подключить Яндекс Музыку».

</details>

<details>
<summary><b>Сеть и личные данные</b></summary>

- Текст берётся с [LRCLIB](https://lrclib.net): туда отправляются название, исполнитель, альбом и длина песни.
- Погода берётся с [Open-Meteo](https://open-meteo.com), только если её включить: отправляется название города.
- Обложки загружаются из плеера или сервиса, где играет песня.

</details>

<details>
<summary><b>Ограничения</b></summary>

- Текст на Touch Bar использует закрытый интерфейс macOS, Apple может его изменить.
- Если включена обложка на экране блокировки, LyricWall меняет системные обои и возвращает твои при выходе. После принудительного завершения открой его и закрой обычным способом.
- Не у всех песен есть текст с таймингом.

</details>

<div align="center">
<br>
<img src="docs/icon.png" alt="" width="72">
<br>
<sub>Обложка, песня и строки на картинках придуманы для этой страницы. LyricWall не связан с Apple, Spotify и Яндексом.</sub>
</div>
